import Foundation

/// Budget guard for AeroDataBox's free-tier 600 units/month: a flight only
/// polls while "active" — from 3h before scheduled departure until 30 min
/// after actual/estimated arrival. Outside that window there is one fetch
/// (on track/launch) and then the widget goes idle until the window opens.
public enum PollScheduler {
    public static let activePollInterval: TimeInterval = 5 * 60
    static let preDepartureWindow: TimeInterval = 3 * 60 * 60
    static let postArrivalWindow: TimeInterval = 30 * 60

    public static func isActive(now: Date, scheduledDeparture: Date, revisedOrEstimatedArrival: Date) -> Bool {
        let start = scheduledDeparture.addingTimeInterval(-preDepartureWindow)
        let end = revisedOrEstimatedArrival.addingTimeInterval(postArrivalWindow)
        return now >= start && now <= end
    }

    /// Whether a fetch is due right now, given when the last one happened.
    /// `lastFetch == nil` (never fetched) is always due — that's the
    /// "one fetch on track/launch" guarantee. Inside the active window,
    /// fetches are due every `activePollInterval`. Outside it, a fetch is
    /// only due if none has happened yet.
    public static func isFetchDue(now: Date, lastFetch: Date?, isActive: Bool) -> Bool {
        guard let lastFetch else { return true }
        guard isActive else { return false }
        return now.timeIntervalSince(lastFetch) >= activePollInterval
    }
}
