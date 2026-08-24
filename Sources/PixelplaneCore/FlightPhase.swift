import Foundation

/// Which segment of its journey a tracked flight is visually in right now.
/// Drives whether PixelFlightView shows a runway mini-scene (preDeparture,
/// landing, landed) or the plain progress-pinned crossing (cruise), and
/// which animation math applies. 2026-08-24 spec: runway mini-scenes for
/// takeoff/landing.
public enum FlightPhase: Equatable, Sendable {
    /// Before departure: plane parked at the departure runway, origin code
    /// on the sign. Replaces the old "floating at 0% progress" idle state.
    case preDeparture
    /// A short window right after departure: one-shot roll-and-climb
    /// animation, runway scene fading/sliding out.
    case takeoff
    /// Mid-flight: today's plain progress-pinned crossing, no scene.
    case cruise
    /// The window before estimated/actual arrival: runway scene appears at
    /// the destination side, plane descends an approach arc.
    case landing
    /// Through the post-arrival prune grace window: plane parked at the
    /// arrival runway, destination code, LANDED label.
    case landed
}

/// Timing constants for the runway scenes and their animations. Named
/// constants, single source of truth for anyone tuning the feel.
public enum RunwayScene {
    /// Length of the one-shot roll-and-climb takeoff animation. Short by
    /// design — it plays out during the flyby a departure status change
    /// already triggers (chipChangeTriggersFlyby), whose own redraws are
    /// what make an animation this brief look smooth despite
    /// FlightCoordinator's ~30s heartbeat cadence being far too coarse on
    /// its own. PixelFlightView samples this against a live `Date()` on
    /// every redraw rather than a `now` baked in once per heartbeat, so it
    /// advances smoothly across the flyby's fast redraws.
    public static let takeoffDuration: TimeInterval = 5

    /// How long before estimated/actual arrival the landing runway scene
    /// appears and the approach-and-touchdown descent begins. Ten minutes
    /// is comfortably sampled by the ~30s heartbeat on its own — unlike
    /// takeoff, landing doesn't need a fast timer to look continuous.
    public static let landingWindow: TimeInterval = 10 * 60

    /// Fraction of takeoffDuration spent rolling along the ground before
    /// the climb sub-phase starts (2026-08-24 vertical-profile spec). Was
    /// an inline `0.5` in PixelFlightView; promoted to a named constant so
    /// spritePose(_:) and the roll/climb split in draw(_:) share one
    /// source of truth.
    public static let takeoffRollFraction: Double = 0.5

    /// Fraction of the landing window (0 at window-open, 1 at touchdown)
    /// at which the plane is considered to be in its final flare — nose up
    /// for the last stretch into touchdown, matching how real jets pitch
    /// up just before the wheels touch. Set high enough to read as "just
    /// before touchdown" rather than general descent, but not so high that
    /// the ~30s ambient heartbeat is unlikely to ever sample it (0.92 of
    /// the 10-minute window is roughly the last 48 seconds).
    public static let landingFlareFraction: Double = 0.92
}

/// Vertical climb/descent profile for the plain progress-pinned cruise
/// crossing (2026-08-24 vertical-profile spec). Pure function of overall
/// flight progress alone, no phase or time coupling, so it's trivially
/// testable at the boundaries: climbs from runway height up to cruise
/// altitude over the first `climbFraction` of progress, holds level
/// through the middle, and symmetrically descends back to runway height
/// over the last `climbFraction`.
public enum CruiseVerticalProfile {
    /// Fraction of total flight progress spent climbing (and, mirrored,
    /// descending) around the cruise crossing's own vertical profile.
    public static let climbFraction: Double = 0.1

    /// 0 at runway height, 1 at cruise altitude, for a given overall
    /// flight progress (0...1).
    public static func altitudeFraction(progress: Double) -> Double {
        let p = min(1, max(0, progress))
        if p < climbFraction {
            return p / climbFraction
        }
        if p > 1 - climbFraction {
            return (1 - p) / climbFraction
        }
        return 1
    }
}

/// Which sprite pose (nose orientation) to draw. Deliberately has no
/// `.descent` case: the user's explicit aesthetic rule is that nose-down is
/// NEVER shown (looks morbid), so the descent PNGs stay bundled but
/// unwired — there is no code path that can select them, enforced by the
/// type itself rather than by a runtime check.
public enum SpritePose: Equatable, Sendable {
    case level
    case climb
}

/// Pure pose selection (2026-08-24 vertical-profile spec), testable
/// without AppKit. `subPhaseProgress` is 0...1 within the current phase's
/// own short animation and is only consulted for `.takeoff` (roll vs.
/// climb-out) and `.landing` (approach descent vs. final flare); it's
/// ignored for `.preDeparture`, `.cruise`, and `.landed`, where `progress`
/// (or nothing) is what matters.
///
/// Rules: climb sprite (nose-up) during the cruise crossing's own climbing
/// segment and during takeoff's climb-out; level sprite during the cruise
/// crossing's descending segment (downward motion already conveys descent,
/// per the no-nose-down rule) and during the landing approach; climb
/// sprite again at the landing flare (final approach through touchdown),
/// matching how real jets flare nose-up just before the wheels touch.
public func spritePose(phase: FlightPhase, progress: Double, subPhaseProgress: Double) -> SpritePose {
    switch phase {
    case .preDeparture, .landed:
        return .level
    case .takeoff:
        return subPhaseProgress > RunwayScene.takeoffRollFraction ? .climb : .level
    case .cruise:
        return progress < CruiseVerticalProfile.climbFraction ? .climb : .level
    case .landing:
        return subPhaseProgress >= RunwayScene.landingFlareFraction ? .climb : .level
    }
}

/// Display label for the overlay's status text (2026-08-24 phase-vocabulary
/// spec): driven by `FlightPhase` rather than `StatusChip.label`, since
/// "BOARDING" / "DEPARTED" / "ON TIME" describe the chip's own timeline
/// (still used for e.g. flyby-trigger detection) while the on-screen label
/// now reads off the plane's visual phase instead. Delay is folded in as a
/// suffix rather than replacing the base text; `CANCELLED` still wins
/// outright over everything else.
public func phaseLabel(phase: FlightPhase, chip: StatusChip) -> String {
    if chip == .cancelled {
        return "CANCELLED"
    }
    let base: String
    switch phase {
    case .preDeparture, .landed: base = "AT GATE"
    case .takeoff: base = "TAKING OFF"
    case .cruise: base = "EN ROUTE"
    case .landing: base = "LANDING"
    }
    if case .delayed(let minutes) = chip {
        return "\(base) +\(minutes)M"
    }
    return base
}

/// Whether `PixelFlightView.draw(_:)` should render anything in the CURRENT
/// tick, given the "Background plane" toggle (2026-08-25 spec: when off,
/// the plane only appears during flybys, not ambiently). Pure so the
/// predicate is testable without AppKit. Flybys are deliberately
/// UNAFFECTED by this toggle — a status-change or scheduled flyby always
/// shows the full sweep (sprite, label, contrail) regardless of the
/// setting; the toggle only gates the ambient (non-flyby) draw path. Today
/// that sweep never includes a runway scene either way (the isFlyby branch
/// in draw(_:) always skips the phase switch that sets `runway`), so this
/// toggle doesn't change what a flyby shows — only whether the plane is
/// ALSO visible between flybys.
public func shouldRenderAmbientPlane(backgroundPlaneEnabled: Bool, isFlyby: Bool) -> Bool {
    backgroundPlaneEnabled || isFlyby
}

/// Pure phase selection: given the current time and a flight's best-known
/// departure/arrival anchors and reported status, which phase is it in
/// right now? Stateless and idempotent — safe to call every tick, no
/// "have we already shown this" memory required. Every phase is itself a
/// bounded, re-derivable time window (or, for `.landed`, an unbounded one
/// with a clear start condition), so recomputing from scratch each call
/// always gives the right answer.
///
/// `status == .arrived` (or `now` already past the arrival anchor, in case
/// status hasn't caught up yet) wins outright over every other signal —
/// landed is landed. Otherwise: before the departure anchor is
/// `.preDeparture`, UNLESS the reported status already says the flight is
/// airborne (`.departed`/`.enRoute`/`.approaching`) despite a stale
/// departure anchor, in which case time-since-departure is treated as zero
/// rather than negative. The first `takeoffDuration` after departure is
/// `.takeoff`; the last `landingWindow` before arrival (or an
/// `.approaching` status at any time) is `.landing`; everything between is
/// `.cruise`.
public func flightPhase(now: Date, departure: Date, arrival: Date, status: FlightStatus) -> FlightPhase {
    if status == .arrived || now >= arrival {
        return .landed
    }

    let airborneByStatus: Bool
    switch status {
    case .departed, .enRoute, .approaching:
        airborneByStatus = true
    default:
        airborneByStatus = false
    }

    if now < departure && !airborneByStatus {
        return .preDeparture
    }

    let sinceDeparture = max(0, now.timeIntervalSince(departure))
    if sinceDeparture < RunwayScene.takeoffDuration {
        return .takeoff
    }

    let untilArrival = arrival.timeIntervalSince(now)
    if untilArrival <= RunwayScene.landingWindow || status == .approaching {
        return .landing
    }

    return .cruise
}
