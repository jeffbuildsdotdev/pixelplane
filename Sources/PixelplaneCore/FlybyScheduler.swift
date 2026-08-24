import Foundation

/// Timing constants and pure trigger logic for the overlay's ambient/flyby
/// presentation (2026-08-24 spec, replaces the earlier always-on-top
/// design). Kept AppKit-free and testable; the actual NSWindow.level
/// switching and sweep animation live in FlybyDriver (UI/FlybyDriver.swift).
public enum FlybyScheduler {
    /// Wall-clock length of one flyby sweep, edge to edge across the screen.
    public static let duration: TimeInterval = 20

    /// Whether the periodic flyby is due, given the user's configured
    /// interval (2026-08-25 spec: "Flyby" submenu — Every 5/15/30/60
    /// Minutes or Off — replaces the old fixed 15-minute constant).
    /// `interval == nil` (the "Off" setting, see FlybyInterval.seconds)
    /// means periodic flybys never fire; this function governs ONLY that
    /// periodic check — status-change flybys (chipChangeTriggersFlyby)
    /// route through a separate call in FlybyDriver and always fire
    /// regardless of this setting. `lastFlyby == nil` (never happened yet)
    /// counts as due whenever a periodic interval IS configured, mirroring
    /// PollScheduler.isFetchDue's "never fetched = due" convention — in
    /// practice FlybyDriver always seeds `lastFlyby` to the activation time
    /// before this is ever evaluated, so this only matters for direct
    /// callers/tests.
    public static func isDue(now: Date, lastFlyby: Date?, interval: TimeInterval?) -> Bool {
        guard let interval else { return false }
        guard let lastFlyby else { return true }
        return now.timeIntervalSince(lastFlyby) >= interval
    }
}

/// User-selectable periodic flyby cadence (2026-08-25 spec), shown as a
/// "Flyby" submenu in the control button's menu and persisted via
/// `Preferences.flybyInterval`.
public enum FlybyInterval: String, CaseIterable, Codable, Sendable {
    case five, fifteen, thirty, sixty, off

    /// Seconds for `FlybyScheduler.isDue`'s `interval` parameter — nil for
    /// `.off`, meaning "never due periodically."
    public var seconds: TimeInterval? {
        switch self {
        case .five: return 5 * 60
        case .fifteen: return 15 * 60
        case .thirty: return 30 * 60
        case .sixty: return 60 * 60
        case .off: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .five: return "Every 5 Minutes"
        case .fifteen: return "Every 15 Minutes"
        case .thirty: return "Every 30 Minutes"
        case .sixty: return "Every 60 Minutes"
        case .off: return "Off"
        }
    }
}

/// Whether moving from `previous` to `current` is a status change that
/// should trigger an immediate flyby (spec examples: on-time->delayed,
/// delay-minutes change, departed, landed). `StatusChip.delayed` carries its
/// minute count, so plain inequality already covers a delay-minutes change
/// alongside every other transition; `previous == nil` (first observation
/// for a newly-active flight) never triggers on its own.
public func chipChangeTriggersFlyby(previous: StatusChip?, current: StatusChip) -> Bool {
    guard let previous else { return false }
    return previous != current
}

/// Re-entrancy policy for starting a flyby (2026-08-24, hardened while
/// investigating the pid-23670 crash): a flyby already in progress blocks
/// any new trigger — periodic, status-change, or "Flyby Now" — from
/// starting another one. Ignoring the new trigger is the simpler correct
/// option; restarting mid-sweep would need to reconcile whatever partial
/// visual state (raised window level, in-flight sweep position) the
/// unfinished one left behind, for no real benefit since the running sweep
/// already makes the overlay fully visible. FlybyDriver routes every
/// trigger path through this instead of inlining the check three times.
///
/// This was NOT the pid-23670 crash's cause — the log shows each flyby's
/// "began"/"ended" pair was already cleanly sequential, never overlapping,
/// because `flybyTickTimer` was already checked (just inline, not through
/// a named, tested function) before this fix. Hardened and centralized
/// anyway per the crash investigation's request, and to make the
/// invariant testable on its own.
public func shouldStartFlyby(isAlreadyRunning: Bool) -> Bool {
    !isAlreadyRunning
}
