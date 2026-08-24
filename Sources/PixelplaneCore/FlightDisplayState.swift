import Foundation

/// Everything the pixel-art view needs to render one flight, derived once
/// per update from a `FlightContract` so the view itself stays dumb (no
/// AeroDataBox-shape knowledge, no date math).
public struct FlightDisplayState: Equatable, Sendable {
    public struct AirportTime: Equatable, Sendable {
        public let code: String
        /// "HH:mm" scheduled local time, if known.
        public let scheduledHHmm: String?
        /// "HH:mm" revised (estimated/actual) local time, only set when it
        /// differs from scheduled — the view struck-through/dims scheduled
        /// and shows this instead when present.
        public let revisedHHmm: String?

        public init(code: String, scheduledHHmm: String?, revisedHHmm: String?) {
            self.code = code
            self.scheduledHHmm = scheduledHHmm
            self.revisedHHmm = revisedHHmm
        }
    }

    public let flightNumber: String
    public let origin: AirportTime
    public let destination: AirportTime
    public let progress: Double
    public let chip: StatusChip
    public let isStale: Bool
    /// Which runway-scene phase to render (2026-08-24 spec). See
    /// FlightPhase.swift.
    public let phase: FlightPhase
    /// The Date driving `phase`'s animation math, sampled fresh against a
    /// live `Date()` at draw time rather than baked in: departure anchor
    /// for `.preDeparture`/`.takeoff`, arrival anchor for
    /// `.landing`/`.landed`. nil for `.cruise` (no scene, no animation).
    public let phaseAnchor: Date?

    public init(flightNumber: String, origin: AirportTime, destination: AirportTime, progress: Double, chip: StatusChip, isStale: Bool, phase: FlightPhase = .cruise, phaseAnchor: Date? = nil) {
        self.flightNumber = flightNumber
        self.origin = origin
        self.destination = destination
        self.progress = progress
        self.chip = chip
        self.isStale = isStale
        self.phase = phase
        self.phaseAnchor = phaseAnchor
    }
}

public enum WidgetState: Equatable, Sendable {
    /// No flight in its active window right now — the full-screen overlay
    /// draws nothing (spec: "not visible/drawing at all when no flight is
    /// active", the idle "parked plane" concept from the corner-card design
    /// was dropped).
    case empty
    case flying(FlightDisplayState)
}

/// Builds the view-ready display state from a decoded flight leg.
public func makeDisplayState(from flight: FlightContract, now: Date, isStale: Bool) -> FlightDisplayState {
    let chip = statusChip(for: flight)

    func airportTime(_ movement: FlightAirportMovementContract) -> FlightDisplayState.AirportTime {
        let code = movement.airport.iata ?? movement.airport.icao ?? "???"
        let scheduled = movement.scheduledTime?.localHHmm
        let revised = movement.revisedTime?.localHHmm
        let revisedIfDifferent = (revised != nil && revised != scheduled) ? revised : nil
        return .init(code: code, scheduledHHmm: scheduled, revisedHHmm: revisedIfDifferent)
    }

    let departureDate = flight.departure.revisedTime?.utcDate ?? flight.departure.scheduledTime?.utcDate ?? now
    let arrivalDate = flight.arrival.revisedTime?.utcDate ?? flight.arrival.scheduledTime?.utcDate ?? now
    let progress = flightProgress(now: now, departure: departureDate, arrival: arrivalDate)

    // Phase timing uses bestKnownTime (prefers runwayTime, the actual
    // event) rather than the revisedTime-or-scheduledTime pair progress
    // uses above — takeoff/landing animations should key off the real
    // departure/arrival once known, not a possibly-stale estimate. Falls
    // back to the progress anchors when bestKnownTime can't be determined
    // (e.g. no departure data at all yet).
    let phaseDeparture = flight.departure.bestKnownTime ?? departureDate
    let phaseArrival = flight.arrival.bestKnownTime ?? arrivalDate
    let phase = flightPhase(now: now, departure: phaseDeparture, arrival: phaseArrival, status: flight.status)
    let phaseAnchor: Date?
    switch phase {
    case .preDeparture, .takeoff:
        phaseAnchor = phaseDeparture
    case .landing, .landed:
        phaseAnchor = phaseArrival
    case .cruise:
        phaseAnchor = nil
    }

    return FlightDisplayState(
        flightNumber: flight.number,
        origin: airportTime(flight.departure),
        destination: airportTime(flight.arrival),
        progress: progress,
        chip: chip,
        isStale: isStale,
        phase: phase,
        phaseAnchor: phaseAnchor
    )
}
