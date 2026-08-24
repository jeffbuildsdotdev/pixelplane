import Foundation

/// `~/.config/pixelplane/config.json`, shape `{"apiKey": "..."}`. The key is
/// a RapidAPI key for the AeroDataBox listing (rapidapi.com, free Basic
/// plan) — see README for signup. Read fresh on every poll (not cached at
/// launch) so a newly added key is picked up without restarting the app.
public struct PixelplaneConfig: Codable, Sendable {
    public let apiKey: String?
    /// Bulk-preloaded upcoming flights, e.g.
    /// `{"designator": "DL1178", "date": "2026-08-24"}`. Reconciled into the
    /// persisted queue on every poll tick (see QueueLogic.reconcileQueue).
    public let flights: [QueuedFlight]?
}

public enum ConfigStore {
    public static var configPath: String {
        NSHomeDirectory() + "/.config/pixelplane/config.json"
    }

    private static func readConfig() -> PixelplaneConfig? {
        guard let data = FileManager.default.contents(atPath: configPath) else { return nil }
        return try? JSONDecoder().decode(PixelplaneConfig.self, from: data)
    }

    /// nil when the file is missing, unreadable, malformed, or the key is
    /// blank — any of which puts pixelplane in mock mode.
    public static func readAPIKey() -> String? {
        guard let config = readConfig() else { return nil }
        let key = config.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (key?.isEmpty == false) ? key : nil
    }

    /// Empty when the file is missing, unreadable, malformed, or has no
    /// `flights` array — reconciliation is then a no-op.
    public static func readFlights() -> [QueuedFlight] {
        readConfig()?.flights ?? []
    }
}
