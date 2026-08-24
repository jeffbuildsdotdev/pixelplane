import Foundation

/// Owns the flight queue, polling, mock-mode fallback, and the persisted
/// per-flight cache, publishing a single `WidgetState` for the UI layer to
/// render. Mirrors notchplay's MediaCoordinator: source-agnostic state plus
/// an `onUpdate` callback the UI subscribes to, no Combine/SwiftUI needed.
///
/// Queue model (replaces the original single-tracked-flight design): at most
/// one flight is "selected" per tick (see QueueLogic.selectFromQueue), and
/// only that one is fetched/polled — this is what keeps API quota bounded
/// even with several flights queued.
@MainActor
public final class FlightCoordinator {
    private let client = AeroDataBoxClient()
    private var timer: Timer?
    /// Per-flight last-fetch timestamps, keyed by `queueKey`. Intentionally
    /// in-memory only (not persisted): on relaunch every queued flight looks
    /// never-fetched, which is exactly the "one fetch on track/launch"
    /// guarantee applied per-flight.
    private var lastFetchByKey: [String: Date] = [:]
    private var isFetching = false
    /// Set when the most recent fetch for this key failed, so the display
    /// can show a "stale" dot against otherwise-valid cached data. Cleared
    /// on the next successful fetch for that key. In-memory only, same
    /// reasoning as lastFetchByKey.
    private var fetchFailedForKey: String?

    private let heartbeatInterval: TimeInterval = 30

    public private(set) var state: WidgetState
    public var onUpdate: (() -> Void)?

    public init() {
        state = Self.initialState()
    }

    public func start() {
        recomputeAndFetchIfNeeded()
        let timer = Timer(timeInterval: heartbeatInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recomputeAndFetchIfNeeded() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Adds to the queue (spec: "Track Flight…" now ADDS rather than
    /// replacing). No-op if the same designator+date is already queued.
    public func addFlight(designator: String, date: String) {
        let flight = QueuedFlight(designator: designator, date: date)
        var queue = Preferences.flightQueue
        guard !queue.contains(where: { queueKey($0) == queueKey(flight) }) else { return }
        queue.append(flight)
        Preferences.flightQueue = queue
        log("[Coordinator] queued \(designator) \(date)")
        recomputeAndFetchIfNeeded(forceFetchKey: queueKey(flight))
    }

    /// Current queue, for "Manage Flights…" to list.
    public func queueSnapshot() -> [QueuedFlight] {
        Preferences.flightQueue
    }

    /// Removes one entry from the persisted queue (not from config.json —
    /// see QueueLogic.reconcileQueue's doc comment for why that's one-way).
    public func removeFlight(_ flight: QueuedFlight) {
        var queue = Preferences.flightQueue
        queue.removeAll { queueKey($0) == queueKey(flight) }
        Preferences.flightQueue = queue
        var cache = Preferences.cachedFlightsByKey
        cache.removeValue(forKey: queueKey(flight))
        Preferences.cachedFlightsByKey = cache
        log("[Coordinator] removed \(flight.designator) \(flight.date)")
        recomputeAndFetchIfNeeded()
    }

    public func refreshNow() {
        if let key = currentSelectionKey() {
            recomputeAndFetchIfNeeded(forceFetchKey: key)
        } else {
            recomputeAndFetchIfNeeded()
        }
    }

    private func currentSelectionKey() -> String? {
        guard case .selected(let flight) = selectFromQueue(queue: Preferences.flightQueue, now: Date(), cachedByKey: Preferences.cachedFlightsByKey) else { return nil }
        return queueKey(flight)
    }

    private static func initialState() -> WidgetState {
        let now = Date()
        if ConfigStore.readAPIKey() == nil {
            return .flying(makeDisplayState(from: MockData.demoFlight(now: now), now: now, isStale: false))
        }
        let queue = Preferences.flightQueue
        let cache = Preferences.cachedFlightsByKey
        guard case .selected(let candidate) = selectFromQueue(queue: queue, now: now, cachedByKey: cache),
              let cached = cache[queueKey(candidate)],
              let (departure, arrival) = cached.activeWindowTimes,
              PollScheduler.isActive(now: now, scheduledDeparture: departure, revisedOrEstimatedArrival: arrival) else { return .empty }
        return .flying(makeDisplayState(from: cached, now: now, isStale: false))
    }

    private func recomputeAndFetchIfNeeded(forceFetchKey: String? = nil) {
        let now = Date()

        // Config is re-read on every tick (not cached at launch) so a key
        // dropped into config.json after launch is picked up on the next
        // heartbeat, no restart needed. Mock mode bypasses the queue
        // entirely, exactly as in the original single-flight design.
        guard let apiKey = ConfigStore.readAPIKey() else {
            state = .flying(makeDisplayState(from: MockData.demoFlight(now: now), now: now, isStale: false))
            onUpdate?()
            return
        }

        var queue = reconcileQueue(existing: Preferences.flightQueue, fromConfig: ConfigStore.readFlights())
        var cache = Preferences.cachedFlightsByKey

        let survivors = pruneLandedFlights(queue: queue, now: now, cachedByKey: cache)
        if survivors.count != queue.count {
            let dropped = Set(queue.map(queueKey)).subtracting(survivors.map(queueKey))
            for key in dropped { cache.removeValue(forKey: key) }
            queue = survivors
            Preferences.cachedFlightsByKey = cache
        }
        Preferences.flightQueue = queue

        guard case .selected(let candidate) = selectFromQueue(queue: queue, now: now, cachedByKey: cache) else {
            state = .empty
            onUpdate?()
            return
        }

        let key = queueKey(candidate)
        let cachedFlight = cache[key]
        var isActiveNow = false
        if let cachedFlight, let (departure, arrival) = cachedFlight.activeWindowTimes {
            isActiveNow = PollScheduler.isActive(now: now, scheduledDeparture: departure, revisedOrEstimatedArrival: arrival)
        }

        if isActiveNow, let cachedFlight {
            state = .flying(makeDisplayState(from: cachedFlight, now: now, isStale: fetchFailedForKey == key))
        } else {
            state = .empty
        }
        onUpdate?()

        let due = forceFetchKey == key || PollScheduler.isFetchDue(now: now, lastFetch: lastFetchByKey[key], isActive: isActiveNow)
        guard due, !isFetching else { return }
        isFetching = true
        lastFetchByKey[key] = now
        Task { [weak self] in
            await self?.performFetch(candidate: candidate, key: key, apiKey: apiKey)
        }
    }

    private func performFetch(candidate: QueuedFlight, key: String, apiKey: String) async {
        defer { isFetching = false }
        do {
            let flights = try await client.fetchFlightStatus(designator: candidate.designator, dateLocal: candidate.date, apiKey: apiKey)
            if let leg = selectLeg(from: flights, trackedDateLocal: candidate.date) {
                var cache = Preferences.cachedFlightsByKey
                cache[key] = leg
                Preferences.cachedFlightsByKey = cache
                fetchFailedForKey = nil
                log("[Fetch] \(candidate.designator) \(candidate.date) ok, status=\(leg.status)")
            } else {
                fetchFailedForKey = key
                log("[Fetch] \(candidate.designator) \(candidate.date): empty response")
            }
        } catch {
            fetchFailedForKey = key
            log("[Fetch] \(candidate.designator) \(candidate.date) failed: \(error)")
        }
        recomputeAndFetchIfNeeded()
    }
}
