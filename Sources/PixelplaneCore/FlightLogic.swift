import Foundation

/// Progress along the route as a 0...1 fraction. Before departure -> 0,
/// after arrival -> 1, clamped either side of a degenerate window
/// (arrival <= departure).
public func flightProgress(now: Date, departure: Date, arrival: Date) -> Double {
    guard arrival > departure else { return 0 }
    let total = arrival.timeIntervalSince(departure)
    let elapsed = now.timeIntervalSince(departure)
    return min(1, max(0, elapsed / total))
}

public struct DelayInfo: Equatable, Sendable {
    public let isDelayed: Bool
    /// estimated/actual minus scheduled, in minutes. Positive = later than
    /// scheduled. Populated even when `isDelayed` is false, so callers that
    /// want the raw drift (not just the classification) still have it.
    public let minutes: Int
}

/// Classifies a scheduled-vs-revised time pair. A revised time at least 5
/// minutes later than scheduled counts as delayed; anything closer (early
/// arrivals included) counts as on time. `revisedOrActual == nil` (no
/// revision reported yet) is on time by definition — there is nothing to
/// compare against.
public func classifyDelay(scheduled: Date, revisedOrActual: Date?) -> DelayInfo {
    guard let revisedOrActual else { return DelayInfo(isDelayed: false, minutes: 0) }
    let diffMinutes = Int((revisedOrActual.timeIntervalSince(scheduled) / 60).rounded())
    return DelayInfo(isDelayed: diffMinutes >= 5, minutes: diffMinutes)
}

/// AeroDataBox's `local`/`utc` date-time strings, parsed against the ACTUAL
/// live response shape, not the OpenAPI spec's bare `format: date-time`
/// (which reads as standard `T`-separated ISO8601 but is not what the
/// service returns). Confirmed 2026-08-24 against a real fetch for
/// DL2569/2026-08-24: `utc: "2026-08-24 12:25Z"`, `local: "2026-08-24
/// 08:25-04:00"` — space-separated, no seconds, offset as `Z` or `±HH:mm`.
/// The original `T`-separated formats are tried too (kept for the test
/// fixture and as forward-compatibility in case the service's shape
/// changes), but the space-separated form is what production traffic
/// actually needs. See FlightLogicTests for the regression: parsing this
/// silently failing fed a `?? now` fallback that made every cached flight
/// look permanently "departing right now," which polled every 5 minutes
/// through the night for a flight departing the next morning.
enum FlightDateParsing {
    // nonisolated(unsafe): these formatter instances are configured once
    // here and only ever used for read-only `date(from:)` calls afterward —
    // the standard safe pattern for a shared, non-Sendable-by-declaration
    // formatter.
    private static func makeFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    // DateFormatter is Sendable (unlike ISO8601DateFormatter below), so no
    // nonisolated(unsafe) needed here.
    static let spaceSeparatedNoSeconds = makeFormatter("yyyy-MM-dd HH:mmXXXXX")
    static let spaceSeparatedWithSeconds = makeFormatter("yyyy-MM-dd HH:mm:ssXXXXX")
    nonisolated(unsafe) static let withFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let whole: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string else { return nil }
        return spaceSeparatedNoSeconds.date(from: string)
            ?? spaceSeparatedWithSeconds.date(from: string)
            ?? withFractional.date(from: string)
            ?? whole.date(from: string)
    }
}

public extension FlightContract {
    /// (scheduledDeparture, revisedOrEstimatedArrival) for active-window
    /// checks. nil when the departure time can't be determined — callers
    /// must treat that as "unknown, so not active" rather than fabricating
    /// "now" as the departure. That fabrication is exactly the bug fixed
    /// alongside this property: a date-parse failure made a flight look
    /// permanently "departing right now," which polled it every 5 minutes
    /// all night for a flight departing the next morning.
    var activeWindowTimes: (departure: Date, arrival: Date)? {
        guard let departure = self.departure.scheduledTime?.utcDate else { return nil }
        // Prefer runwayTime (the actual touchdown time) over revisedTime (an
        // ESTIMATE) once the API reports one. AeroDataBox can stop updating
        // revisedTime once a flight lands, so an early landing leaves
        // revisedTime pointing at a pre-landing estimate well after the real
        // touchdown — this was the DL176 prune bug (2026-08-24): fetches
        // kept firing 40+ minutes past actual arrival because the active
        // window was computed off the stale estimate instead of the real
        // arrival time. See pruneLandedFlights in QueueLogic.swift, which
        // has the same preference for the same reason.
        let arrival = arrival.bestKnownTime ?? departure
        return (departure, arrival)
    }
}

public extension FlightAirportMovementContract {
    /// Best-known time for this movement: the actual (`runwayTime`) if
    /// reported, else the current estimate (`revisedTime`), else the
    /// original schedule. Same preference order used by
    /// `activeWindowTimes` above and by `pruneLandedFlights`
    /// (QueueLogic.swift, 2026-08-24 DL176 fix) — `revisedTime` can go
    /// stale/frozen relative to what actually happened once an event has
    /// occurred. Also used by `flightPhase` (FlightPhase.swift) to time the
    /// takeoff/landing runway-scene animations against the most accurate
    /// anchor available.
    var bestKnownTime: Date? {
        runwayTime?.utcDate ?? revisedTime?.utcDate ?? scheduledTime?.utcDate
    }
}

public extension DateTimeContract {
    /// Parses `utc` into a `Date`, for progress/delay math.
    var utcDate: Date? { FlightDateParsing.parse(utc) }

    /// The literal wall-clock "HH:mm" the airport-local string carries, read
    /// directly off the string rather than reparsed through a TimeZone
    /// conversion — this is deliberately "what the API said the local time
    /// is", not a recomputation that could drift if the airport's Olson zone
    /// is missing or wrong. Handles both the real API's space separator
    /// ("2026-08-24 08:25-04:00") and the `T`-separated form from the test
    /// fixture.
    var localHHmm: String? {
        guard let local else { return nil }
        let separatorIndex = local.firstIndex(of: "T") ?? local.firstIndex(of: " ")
        guard let separatorIndex else { return nil }
        let after = local[local.index(after: separatorIndex)...]
        guard after.count >= 5 else { return nil }
        return String(after.prefix(5))
    }
}
