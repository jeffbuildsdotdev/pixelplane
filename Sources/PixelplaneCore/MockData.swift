import Foundation

/// Mock mode's built-in demo flight, used whenever no API key is configured
/// (spec: `~/.config/pixelplane/config.json` missing or empty). DL1178
/// MCO->ATL, computed relative to "now" so the widget always shows a
/// departed-40-minutes-ago, 15-minutes-late flight in EN ROUTE + DELAYED —
/// deterministic regardless of when the app happens to launch.
public enum MockData {
    // nonisolated(unsafe): see FlightLogic.swift's FlightDateParsing for why
    // a configure-once, read-only-after formatter is safe here.
    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func demoFlight(now: Date = Date()) -> FlightContract {
        let delayMinutes = 15.0
        let departedMinutesAgo = 40.0
        let scheduledFlightMinutes = 90.0

        let departureScheduled = now.addingTimeInterval(-(departedMinutesAgo + delayMinutes) * 60)
        let departureActual = now.addingTimeInterval(-departedMinutesAgo * 60)
        let arrivalScheduled = departureScheduled.addingTimeInterval(scheduledFlightMinutes * 60)
        let arrivalEstimated = departureActual.addingTimeInterval(scheduledFlightMinutes * 60)

        func dt(_ date: Date) -> DateTimeContract {
            let s = iso.string(from: date)
            return DateTimeContract(utc: s, local: s)
        }

        return FlightContract(
            number: "DL1178",
            status: .enRoute,
            departure: FlightAirportMovementContract(
                airport: AirportContract(icao: "KMCO", iata: "MCO", name: "Orlando Intl", timeZone: "America/New_York"),
                scheduledTime: dt(departureScheduled),
                revisedTime: dt(departureActual),
                runwayTime: dt(departureActual),
                terminal: "B",
                gate: "73"
            ),
            arrival: FlightAirportMovementContract(
                airport: AirportContract(icao: "KATL", iata: "ATL", name: "Hartsfield-Jackson Atlanta Intl", timeZone: "America/New_York"),
                scheduledTime: dt(arrivalScheduled),
                revisedTime: dt(arrivalEstimated),
                runwayTime: nil,
                terminal: nil,
                gate: nil
            )
        )
    }
}
