import Foundation

/// Client for the AeroDataBox "Flight Status (single day)" endpoint, reached
/// via RapidAPI. AeroDataBox's own direct-gateway API is listed as
/// "coming soon" on their pricing page (confirmed 2026-08-23), so pixelplane
/// goes through RapidAPI's free Basic plan instead — same underlying data,
/// different gateway/auth.
///
/// Verified against https://doc.aerodatabox.com/docs/openapi-rapidapi-v1.json
/// (fetched 2026-08-23): `servers[0].url` is the RapidAPI gateway host below,
/// and `components.securitySchemes` requires both `X-RapidAPI-Key` (the
/// subscriber's key) and `X-RapidAPI-Host` (always the literal gateway host).
/// The path template and response schema (`FlightContract`) are identical to
/// the direct API's `openapi-direct-v1.json` — RapidAPI is a thin proxy in
/// front of the same service.
public enum AeroDataBoxError: Error, Sendable {
    case invalidURL
    case httpError(Int)
}

public struct AeroDataBoxClient: Sendable {
    private static let host = "aerodatabox.p.rapidapi.com"
    private let baseURL = URL(string: "https://aerodatabox.p.rapidapi.com")!

    public init() {}

    /// - Parameters:
    ///   - designator: flight number, IATA or ICAO, e.g. "DL1234" (spaces/case don't matter per the docs).
    ///   - dateLocal: "YYYY-MM-DD", the tracked date.
    ///   - apiKey: the subscriber's RapidAPI key for the AeroDataBox listing.
    public func fetchFlightStatus(designator: String, dateLocal: String, apiKey: String) async throws -> [FlightContract] {
        let trimmed = designator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let encodedDesignator = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw AeroDataBoxError.invalidURL
        }
        let path = "flights/number/\(encodedDesignator)/\(dateLocal)"
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw AeroDataBoxError.invalidURL
        }
        // withAircraftImage/withLocation/withFlightPlan default to false already
        // (per the schema), set explicitly to spell out that pixelplane never
        // opts into the extra-quota fields. dateLocalRole=Both is the documented
        // default (matches either a departure or arrival on this date).
        components.queryItems = [
            URLQueryItem(name: "dateLocalRole", value: "Both"),
            URLQueryItem(name: "withAircraftImage", value: "false"),
            URLQueryItem(name: "withLocation", value: "false"),
            URLQueryItem(name: "withFlightPlan", value: "false"),
        ]
        guard let url = components.url else { throw AeroDataBoxError.invalidURL }

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-RapidAPI-Key")
        request.setValue(Self.host, forHTTPHeaderField: "X-RapidAPI-Host")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AeroDataBoxError.httpError(code)
        }
        return try JSONDecoder().decode([FlightContract].self, from: data)
    }
}
