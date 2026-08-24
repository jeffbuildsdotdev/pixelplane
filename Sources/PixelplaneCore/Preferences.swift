import Foundation
import CoreGraphics

/// One entry in the flight queue: a designator plus the tracked date. Same
/// shape as the `flights` array in `~/.config/pixelplane/config.json` (see
/// Config.swift), so the config file and the persisted queue decode with
/// the same type.
public struct QueuedFlight: Codable, Equatable, Sendable {
    /// Flight designator as entered, e.g. "DL1234".
    public let designator: String
    /// "YYYY-MM-DD", the tracked departure/arrival date.
    public let date: String

    public init(designator: String, date: String) {
        self.designator = designator
        self.date = date
    }
}

/// Maps the OLD three-stop `FlightAltitude` enum's stored raw value to its
/// equivalent fraction (2026-08-25 drag-to-place spec: replaces the
/// High/Middle/Low picker with free vertical drag — see "Move Plane" in the
/// control button menu). Pure and public so it's directly testable: the
/// migration only needs to run once per install, but it has to be exactly
/// right that one time, since a wrong mapping would silently relocate
/// whatever position someone had already dialed in. `nil`/unrecognized
/// falls back to the old default ("high"'s fraction, 0.13) — the same
/// fallback the old `FlightAltitude.flightAltitude` property used for
/// "never set."
public func migrateAltitudeFraction(storedRawValue: String?) -> CGFloat {
    switch storedRawValue {
    case "high": return 0.13
    case "middle": return 0.5
    case "low": return 0.85
    default: return 0.13
    }
}

public enum Preferences {
    public static let suiteName = "com.jhfranco.pixelplane"
    private static let flightQueueKey = "flightQueue"
    private static let cachedFlightsKey = "cachedFlightsByKey"
    /// Old three-stop enum's key — read once for migration, never written
    /// again after the drag-to-place spec landed.
    private static let legacyFlightAltitudeKey = "flightAltitude"
    private static let flightAltitudeFractionKey = "flightAltitudeFraction"
    private static let flybyIntervalKey = "flybyInterval"
    private static let backgroundPlaneEnabledKey = "backgroundPlaneEnabled"

    // See NotchplayCore/Preferences.swift for why suiteName-first (not
    // .standard) matters here too: .standard only resolves to pixelplane's
    // own domain from inside the real pixelplane.app process; `swift test`'s
    // own test-runner process has a different identity and would otherwise
    // read/write the wrong domain.
    public static var defaults: UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }

    /// The persisted flight queue. Source of truth for what's tracked;
    /// reconciled against config.json's `flights` array on each poll tick
    /// (see FlightCoordinator) so file edits get picked up live, but
    /// removals via "Manage Flights…" only affect this, not the file — see
    /// README for that asymmetry.
    public static var flightQueue: [QueuedFlight] {
        get {
            guard let data = defaults.data(forKey: flightQueueKey) else { return [] }
            return (try? JSONDecoder().decode([QueuedFlight].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: flightQueueKey)
            } else {
                defaults.removeObject(forKey: flightQueueKey)
            }
            defaults.synchronize()
        }
    }

    /// Last successfully decoded leg for each queued flight, keyed by
    /// `queueKey(_:)`. Kept per-flight (not a single slot) so the queue can
    /// hold several upcoming flights while only one is actively polled.
    public static var cachedFlightsByKey: [String: FlightContract] {
        get {
            guard let data = defaults.data(forKey: cachedFlightsKey) else { return [:] }
            return (try? JSONDecoder().decode([String: FlightContract].self, from: data)) ?? [:]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: cachedFlightsKey)
            } else {
                defaults.removeObject(forKey: cachedFlightsKey)
            }
            defaults.synchronize()
        }
    }

    /// Vertical position of the flight path: fraction of screen height,
    /// measured from the TOP, where the path's vertical center sits
    /// (2026-08-25 spec: replaces the three-stop High/Middle/Low picker
    /// with drag-to-place — see MovePlaneController). Defaults to 0.13
    /// ("high": clears typical window title bars and toolbars near the
    /// top) when nothing has ever been stored under EITHER key. Falls back
    /// to migrating the OLD enum's stored value the first time this reads
    /// after upgrading — every subsequent read/write uses this key
    /// exclusively, and the legacy key is never written again.
    public static var flightAltitudeFraction: CGFloat {
        get {
            if defaults.object(forKey: flightAltitudeFractionKey) != nil {
                return CGFloat(defaults.double(forKey: flightAltitudeFractionKey))
            }
            return migrateAltitudeFraction(storedRawValue: defaults.string(forKey: legacyFlightAltitudeKey))
        }
        set {
            defaults.set(Double(newValue), forKey: flightAltitudeFractionKey)
            defaults.synchronize()
        }
    }

    /// How often the periodic (non-status-change) flyby fires (2026-08-25
    /// spec: "Flyby" submenu, Every 5/15/30/60 Minutes or Off). Defaults to
    /// `.fifteen`, matching the old fixed 15-minute constant this replaces.
    /// `.off` only silences the PERIODIC check — status-change flybys
    /// (chipChangeTriggersFlyby) route through FlybyDriver independently of
    /// this setting and always fire, per spec.
    public static var flybyInterval: FlybyInterval {
        get {
            guard let raw = defaults.string(forKey: flybyIntervalKey), let value = FlybyInterval(rawValue: raw) else {
                return .fifteen
            }
            return value
        }
        set {
            defaults.set(newValue.rawValue, forKey: flybyIntervalKey)
            defaults.synchronize()
        }
    }

    /// Whether the ambient (non-flyby) plane renders at all (2026-08-25
    /// spec: "Background plane" toggle). Defaults to true, matching the
    /// app's behavior before this setting existed — the plane is always
    /// visible ambiently unless the user explicitly turns it off in favor
    /// of flyby-only sightings.
    public static var backgroundPlaneEnabled: Bool {
        get {
            guard defaults.object(forKey: backgroundPlaneEnabledKey) != nil else { return true }
            return defaults.bool(forKey: backgroundPlaneEnabledKey)
        }
        set {
            defaults.set(newValue, forKey: backgroundPlaneEnabledKey)
            defaults.synchronize()
        }
    }
}
