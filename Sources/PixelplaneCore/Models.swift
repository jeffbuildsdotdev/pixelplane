import Foundation

// Response shape verified against the AeroDataBox direct-API OpenAPI spec at
// https://doc.aerodatabox.com/docs/openapi-direct-v1.json (fetched 2026-08-23),
// components.schemas.FlightContract / FlightAirportMovementContract /
// ListingAirportContract / DateTimeContract / FlightStatus. Only the fields
// pixelplane renders are modeled; unknown fields are ignored by JSONDecoder
// by default (no `additionalProperties` enforcement on decode).

/// A timestamp reported in both UTC and the airport's local wall-clock time.
/// `local` is what the widget displays (spec: show the airport's local time);
/// `utc` is what progress/delay math uses, since it is unambiguous.
public struct DateTimeContract: Codable, Equatable, Sendable {
    public let utc: String?
    public let local: String?

    public init(utc: String?, local: String?) {
        self.utc = utc
        self.local = local
    }
}

public struct AirportContract: Codable, Equatable, Sendable {
    public let icao: String?
    public let iata: String?
    public let name: String?
    public let timeZone: String?

    public init(icao: String?, iata: String?, name: String?, timeZone: String?) {
        self.icao = icao
        self.iata = iata
        self.name = name
        self.timeZone = timeZone
    }
}

public struct FlightAirportMovementContract: Codable, Equatable, Sendable {
    public let airport: AirportContract
    public let scheduledTime: DateTimeContract?
    public let revisedTime: DateTimeContract?
    public let runwayTime: DateTimeContract?
    public let terminal: String?
    public let gate: String?

    public init(
        airport: AirportContract,
        scheduledTime: DateTimeContract?,
        revisedTime: DateTimeContract?,
        runwayTime: DateTimeContract? = nil,
        terminal: String? = nil,
        gate: String? = nil
    ) {
        self.airport = airport
        self.scheduledTime = scheduledTime
        self.revisedTime = revisedTime
        self.runwayTime = runwayTime
        self.terminal = terminal
        self.gate = gate
    }
}

/// AeroDataBox's FlightStatus enum, verbatim (see FlightContract.status in the spec).
public enum FlightStatus: String, Codable, Equatable, Sendable {
    case unknown = "Unknown"
    case expected = "Expected"
    case enRoute = "EnRoute"
    case checkIn = "CheckIn"
    case boarding = "Boarding"
    case gateClosed = "GateClosed"
    case departed = "Departed"
    case delayed = "Delayed"
    case approaching = "Approaching"
    case arrived = "Arrived"
    case canceled = "Canceled"
    case diverted = "Diverted"
    case canceledUncertain = "CanceledUncertain"
}

public struct FlightContract: Codable, Equatable, Sendable {
    public let number: String
    public let status: FlightStatus
    public let departure: FlightAirportMovementContract
    public let arrival: FlightAirportMovementContract

    public init(number: String, status: FlightStatus, departure: FlightAirportMovementContract, arrival: FlightAirportMovementContract) {
        self.number = number
        self.status = status
        self.departure = departure
        self.arrival = arrival
    }
}

/// Picks the leg matching the tracked date when the API returns several
/// (a designator can match multiple legs, e.g. codeshares or repeated
/// numbers across days); falls back to the first leg otherwise.
public func selectLeg(from flights: [FlightContract], trackedDateLocal: String) -> FlightContract? {
    if let match = flights.first(where: { $0.departure.scheduledTime?.local?.hasPrefix(trackedDateLocal) == true }) {
        return match
    }
    return flights.first
}
