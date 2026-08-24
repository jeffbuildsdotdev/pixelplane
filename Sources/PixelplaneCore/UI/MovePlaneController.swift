import AppKit

/// Drives the "Move Plane" drag-to-place interaction (2026-08-25 spec,
/// replaces the High/Middle/Low altitude picker): briefly makes the
/// click-through overlay interactive so the user can drag the flight path
/// vertically (x stays progress-driven — see PixelFlightView.draw(_:), this
/// only ever writes Preferences.flightAltitudeFraction), then restores
/// click-through immediately on mouse-up, Escape, or a no-interaction
/// timeout. Click-through is a hard invariant of this app — the overlay is
/// purely decorative and must never eat a click meant for whatever's
/// underneath — so every exit path funnels through `end(save:)`, which
/// unconditionally restores `ignoresMouseEvents = true` before returning.
@MainActor
public final class MovePlaneController {
    /// How long move mode stays active without any mouse interaction
    /// before it auto-cancels back to click-through. Not a spec number —
    /// long enough that a moment's hesitation mid-drag doesn't lock the
    /// user out, short enough that a forgotten session doesn't leave the
    /// overlay interactive (and therefore able to eat clicks) for the rest
    /// of the day.
    public static let interactionTimeout: TimeInterval = 30

    private let panel: OverlayPanel
    private let view: PixelFlightView

    private var isActive = false
    private var originalFraction: CGFloat = 0
    private var timeoutTimer: Timer?
    private var escapeMonitor: Any?

    public init(panel: OverlayPanel, view: PixelFlightView) {
        self.panel = panel
        self.view = view
    }

    public var isMoveModeActive: Bool { isActive }

    /// Enters move mode: makes the overlay interactive, remembers the
    /// pre-drag position (so Escape has something to restore), and wires
    /// up the view's drag hooks plus an app-wide Escape monitor. A local
    /// key-event monitor is required rather than overriding keyDown(_:) on
    /// the view — the overlay panel never becomes key (see
    /// OverlayPanel.canBecomeKey), so it would never receive key events
    /// through the normal responder chain regardless of first-responder
    /// status.
    public func begin() {
        guard !isActive else { return }
        isActive = true
        originalFraction = Preferences.flightAltitudeFraction
        panel.ignoresMouseEvents = false
        NSCursor.resizeUpDown.set()

        view.onDragMove = { [weak self] fraction in
            guard let self else { return }
            Preferences.flightAltitudeFraction = fraction
            self.view.needsDisplay = true
            self.resetTimeout()
        }
        view.onDragMoveEnded = { [weak self] in
            self?.end(save: true)
        }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isActive, event.keyCode == 53 else { return event } // 53 == Escape
            self.end(save: false)
            return nil // swallow so Escape doesn't propagate anywhere else
        }
        resetTimeout()
        log("[MovePlane] began, originalFraction=\(originalFraction)")
    }

    private func resetTimeout() {
        timeoutTimer?.invalidate()
        timeoutTimer = Timer.scheduledTimer(withTimeInterval: Self.interactionTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                // Re-lock but keep whatever position was last dragged to
                // (already live-written by onDragMove) rather than
                // reverting — the only way to hit this with an actual
                // change pending is dragging then holding perfectly still
                // without releasing for interactionTimeout, and silently
                // discarding that drag would be more surprising than
                // keeping it. See moveModeShouldReLock's doc comment for
                // the underlying invariant this enforces.
                self?.end(save: true)
            }
        }
    }

    /// Exits move mode. `save == false` (Escape) restores the fraction
    /// captured at `begin()`; `save == true` (mouse-up or timeout) leaves
    /// Preferences as-is, since onDragMove already wrote every intermediate
    /// position live. Either way, `panel.ignoresMouseEvents = true` runs
    /// unconditionally — this is the one line that matters for the
    /// click-through invariant, and every caller reaches it.
    private func end(save: Bool) {
        guard isActive else { return }
        isActive = false
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
        view.onDragMove = nil
        view.onDragMoveEnded = nil
        if !save {
            Preferences.flightAltitudeFraction = originalFraction
            view.needsDisplay = true
        }
        panel.ignoresMouseEvents = true
        NSCursor.arrow.set()
        log("[MovePlane] ended, saved=\(save)")
    }
}

/// Pure statement of the re-lock invariant MovePlaneController's timeout
/// Timer enforces (2026-08-25 spec: "never leave the overlay interactive
/// indefinitely") — exposed as a standalone function so the invariant is
/// directly testable without instantiating a real NSPanel/Timer. A
/// `Timer.scheduledTimer(withTimeInterval: timeout, ...)` that gets reset
/// on every interaction satisfies this by construction: it fires (and
/// MovePlaneController re-locks) once `timeout` seconds pass with no reset,
/// which is exactly what this predicate states.
public func moveModeShouldReLock(secondsSinceLastInteraction: TimeInterval, timeout: TimeInterval) -> Bool {
    secondsSinceLastInteraction >= timeout
}
