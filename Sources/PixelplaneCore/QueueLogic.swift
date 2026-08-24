import Foundation

/// Dedup/lookup key for a queued flight: designator (case-insensitive) plus
/// date. Shared by the persisted queue, the per-flight cache, and
/// config-file reconciliation so all three agree on identity.
public func queueKey(_ flight: QueuedFlight) -> String {
    "\(flight.designator.uppercased())|\(flight.date)"
}

/// Merges `fromConfig` (the `flights` array just re-read from config.json)
/// into `existing` (the persisted queue), appending any entry not already
/// present by `queueKey`. One-directional: this is what makes "edit
/// config.json to bulk-preload flights" work, but it means a flight removed
/// via "Manage Flights…" reappears on the next tick if it is still listed
/// in the file — removing it from the file too is what actually drops it
/// for good.
public func reconcileQueue(existing: [QueuedFlight], fromConfig: [QueuedFlight]) -> [QueuedFlight] {
    var result = existing
    var seenKeys = Set(existing.map(queueKey))
    for entry in fromConfig {
        let key = queueKey(entry)
        guard !seenKeys.contains(key) else { continue }
        seenKeys.insert(key)
        result.append(entry)
    }
    return result
}

/// Drops queue entries that are past their active window's far edge
/// (arrival + `PollScheduler.postArrivalWindow`) AND have cached data
/// proving it (no cached data yet -> never prune; there's nothing to judge
/// "landed" against). A flight is shown as LANDED for the remainder of its
/// active window before this removes it on the following tick, matching
/// "show LANDED briefly, then remove."
///
/// Arrival preference is runwayTime (actual touchdown) over revisedTime
/// (estimate) over scheduledTime, same reasoning as
/// `FlightContract.activeWindowTimes` in FlightLogic.swift: revisedTime can
/// go stale once a flight lands, which is what let DL176 (2026-08-24) keep
/// polling 40+ minutes after it actually arrived — the prune check was
/// judging "landed" against a pre-landing estimate instead of the real
/// arrival time.
public func pruneLandedFlights(queue: [QueuedFlight], now: Date, cachedByKey: [String: FlightContract]) -> [QueuedFlight] {
    queue.filter { flight in
        guard let cached = cachedByKey[queueKey(flight)] else { return true }
        guard let arrival = cached.arrival.bestKnownTime else { return true }
        return now <= arrival.addingTimeInterval(PollScheduler.postArrivalWindow)
    }
}

public enum QueueSelection: Equatable, Sendable {
    case none
    case selected(QueuedFlight)
}

/// Picks which single queued flight the coordinator fetches/renders this
/// tick. A flight whose cached data proves it's inside its active window
/// right now wins outright (first such match, queue order). Otherwise picks
/// the earliest-dated entry — "nearest in the future" by construction, since
/// past entries without active-window proof are rare (they'd normally have
/// been pruned already) and date-ascending still puts them first to fetch
/// and resolve.
public func selectFromQueue(queue: [QueuedFlight], now: Date, cachedByKey: [String: FlightContract]) -> QueueSelection {
    for flight in queue {
        guard let cached = cachedByKey[queueKey(flight)], let (departure, arrival) = cached.activeWindowTimes else { continue }
        if PollScheduler.isActive(now: now, scheduledDeparture: departure, revisedOrEstimatedArrival: arrival) {
            return .selected(flight)
        }
    }
    guard let next = queue.min(by: { $0.date < $1.date }) else { return .none }
    return .selected(next)
}
