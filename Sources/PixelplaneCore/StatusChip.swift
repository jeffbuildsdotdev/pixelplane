import Foundation

/// The pixel-bordered status chip shown on the widget. Colors are assigned
/// in the UI layer (NSColor); this enum is the pure classification.
public enum StatusChip: Equatable, Sendable {
    case onTime
    case delayed(minutes: Int)
    case boarding
    case departed
    case enRoute
    case landed
    case cancelled
    /// Not in the spec's listed chip set, added to keep the FlightStatus
    /// switch below exhaustive: landed at an airport other than the tracked
    /// destination.
    case diverted
    /// Fetch failed and there is no cached data to fall back to (or no
    /// flight has ever been successfully fetched).
    case noData

    public var label: String {
        switch self {
        case .onTime: return "ON TIME"
        case .delayed(let minutes): return "DELAYED +\(minutes)M"
        case .boarding: return "BOARDING"
        case .departed: return "DEPARTED"
        case .enRoute: return "EN ROUTE"
        case .landed: return "LANDED"
        case .cancelled: return "CANCELLED"
        case .diverted: return "DIVERTED"
        case .noData: return "NO DATA"
        }
    }
}

/// Derives the chip from a flight's AeroDataBox status plus its own
/// departure delay. `FlightStatus.delayed`, `.expected`, `.checkIn` and
/// `.unknown` (no live status coverage for this airport, per AeroDataBox
/// docs) don't carry the delay in the status enum itself — the delay comes
/// from comparing departure.scheduledTime to departure.revisedTime, which is
/// why the delay classification runs regardless of the reported status
/// whenever the flight hasn't progressed past boarding yet.
public func statusChip(for flight: FlightContract) -> StatusChip {
    switch flight.status {
    case .boarding, .gateClosed:
        return .boarding
    case .departed:
        return .departed
    case .enRoute, .approaching:
        return .enRoute
    case .arrived:
        return .landed
    case .canceled, .canceledUncertain:
        return .cancelled
    case .diverted:
        return .diverted
    case .delayed, .expected, .checkIn, .unknown:
        let scheduled = flight.departure.scheduledTime?.utcDate
        let revised = flight.departure.revisedTime?.utcDate
        guard let scheduled else { return .onTime }
        let delay = classifyDelay(scheduled: scheduled, revisedOrActual: revised)
        return delay.isDelayed ? .delayed(minutes: delay.minutes) : .onTime
    }
}
