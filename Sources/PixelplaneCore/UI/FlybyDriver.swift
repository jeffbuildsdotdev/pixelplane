import AppKit

/// Drives the overlay between its two presentation states for an active
/// flight (2026-08-24 spec, replaces the earlier always-on-top design):
/// "ambient" most of the time (`OverlayPanel.ambientLevel`, plane at its
/// true route-progress position), and "flyby" periodically or immediately
/// on a status change (`OverlayPanel.flybyLevel`, plane sweeping the full
/// screen width over `FlybyScheduler.duration`, independent of route
/// progress). Timing constants and the pure "is a flyby due" / "did the
/// status change" logic live in FlybyScheduler.swift; this class owns only
/// the AppKit side — window level and the sweep's per-frame ticking.
///
/// Fed by `update(state:)` on every `FlightCoordinator.onUpdate` (main.swift
/// wiring) rather than owning its own long-period timer for the periodic
/// check — that keeps the 15-minute check riding the coordinator's existing
/// ~30s heartbeat/fetch-driven update cadence instead of adding a second,
/// redundant clock. The 20-second sweep itself DOES need its own fast timer
/// (`flybyTickTimer`), since nothing else in the app ticks that often.
@MainActor
public final class FlybyDriver {
    private let panel: OverlayPanel
    private let view: PixelFlightView

    private var isActive = false
    private var lastChip: StatusChip?
    private var lastFlyby: Date?
    private var flybyTickTimer: Timer?

    /// Frame rate for the sweep's own clock. Not a spec constant. Lowered
    /// from 1/30 to 1/15 as part of the 2026-08-24 crash fix (see
    /// PixelFlightView's ambientLabelFont/flybyLabelFont comment for the
    /// actual root cause — this halves the redraw-driven CoreText work per
    /// sweep as a belt-and-suspenders margin, on top of the font caching
    /// that removes the churn that crashed it). Still smooth for a
    /// 20-second cross-screen sweep.
    private static let tickInterval: TimeInterval = 1.0 / 15.0

    public init(panel: OverlayPanel, view: PixelFlightView) {
        self.panel = panel
        self.view = view
    }

    /// Triggers a flyby immediately, bypassing the periodic-due and
    /// status-change checks — the "Flyby Now" control-button menu item. A
    /// no-op if there's no active flight to sweep (view draws nothing while
    /// `widgetState == .empty`, so the raise-and-sweep would be invisible
    /// anyway) or if a sweep is already in progress.
    public func triggerNow() {
        guard isActive, shouldStartFlyby(isAlreadyRunning: flybyTickTimer != nil) else { return }
        beginFlyby(now: Date())
    }

    public func update(state: WidgetState) {
        guard case .flying(let flight) = state else {
            deactivate()
            return
        }

        let now = Date()
        if !isActive {
            isActive = true
            lastFlyby = now // periodic clock starts counting from activation
        }

        let statusChanged = chipChangeTriggersFlyby(previous: lastChip, current: flight.chip)
        lastChip = flight.chip

        guard shouldStartFlyby(isAlreadyRunning: flybyTickTimer != nil) else {
            // Already mid-sweep: the overlay is already raised and visible,
            // so a fresh status change doesn't need to interrupt/restart it.
            // See shouldStartFlyby's doc comment for why this is the
            // correct policy, not just the convenient one.
            return
        }
        if statusChanged || FlybyScheduler.isDue(now: now, lastFlyby: lastFlyby, interval: Preferences.flybyInterval.seconds) {
            beginFlyby(now: now)
        }
    }

    private func deactivate() {
        guard isActive || flybyTickTimer != nil else { return }
        isActive = false
        lastChip = nil
        lastFlyby = nil
        flybyTickTimer?.invalidate()
        flybyTickTimer = nil
        view.endFlyby()
        panel.level = OverlayPanel.ambientLevel
    }

    private func beginFlyby(now: Date) {
        lastFlyby = now
        panel.level = OverlayPanel.flybyLevel
        view.beginFlyby()
        log("[Flyby] began at \(now)")

        let start = now
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= FlybyScheduler.duration {
                    self.flybyTickTimer?.invalidate()
                    self.finishFlyby()
                } else {
                    self.view.updateFlyby(progress: elapsed / FlybyScheduler.duration)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        flybyTickTimer = timer
    }

    private func finishFlyby() {
        flybyTickTimer = nil
        view.endFlyby()
        panel.level = OverlayPanel.ambientLevel
        log("[Flyby] ended")
    }
}
