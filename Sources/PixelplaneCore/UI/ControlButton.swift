import AppKit

/// The full-desktop overlay (OverlayPanel) sets `ignoresMouseEvents = true`
/// so it never blocks a click on real content — which also means it can
/// never show a right-click menu itself. ControlButton is the small,
/// separate, ordinary (non-ignoring) panel that carries the menu the
/// original corner-card widget used to host directly. Not in the
/// coordinator's spec verbatim — resolves the gap it left (see build
/// report) with the smallest footprint that keeps those actions reachable.
///
/// Deliberately exactly four items (2026-08-25 consolidation pass — the
/// user found the prior 8-item menu, with a Flyby submenu and a Background
/// Plane toggle inline, cluttered): "Flights & Settings…" (opens
/// FlightsWindow, which now also carries Refresh Now, the Flyby interval
/// picker, and the Background Plane checkbox — see FlightsWindow.swift),
/// "Flyby Now", "Move Plane", "Quit".
@MainActor
public final class ControlButtonView: NSView {
    public var onOpenFlights: (() -> Void)?
    public var onFlybyNow: (() -> Void)?
    public var onMovePlane: (() -> Void)?
    public var onQuit: (() -> Void)?

    private let bgColor = NSColor(calibratedWhite: 0.1, alpha: 0.85)

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.width / 2
        layer?.backgroundColor = bgColor.cgColor
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    public override func draw(_ dirtyRect: NSRect) {
        let glyph = NSAttributedString(
            string: "\u{2708}",
            attributes: [
                .font: NSFont.systemFont(ofSize: bounds.height * 0.55),
                .foregroundColor: NSColor(calibratedWhite: 0.85, alpha: 1),
            ]
        )
        let size = glyph.size()
        glyph.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2 - 1))
    }

    public override func mouseDown(with event: NSEvent) { showMenu() }
    public override func rightMouseDown(with event: NSEvent) { showMenu() }

    /// Exactly four items, in order — see the type's doc comment for why
    /// Refresh Now, the Flyby submenu, and Background Plane moved to
    /// FlightsWindow's settings strip instead of living here.
    public static let itemTitles = ["Flights & Settings\u{2026}", "Flyby Now", "Move Plane", "Quit"]

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: Self.itemTitles[0], action: #selector(handleOpenFlights), keyEquivalent: "")
        menu.addItem(withTitle: Self.itemTitles[1], action: #selector(handleFlybyNow), keyEquivalent: "")
        menu.addItem(withTitle: Self.itemTitles[2], action: #selector(handleMovePlane), keyEquivalent: "")
        menu.addItem(withTitle: Self.itemTitles[3], action: #selector(handleQuit), keyEquivalent: "")
        for item in menu.items where item.action != nil {
            item.target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }

    @objc private func handleOpenFlights() { onOpenFlights?() }
    @objc private func handleFlybyNow() { onFlybyNow?() }
    @objc private func handleMovePlane() { onMovePlane?() }
    @objc private func handleQuit() { onQuit?() }
}

/// Small fixed-position panel hosting ControlButtonView. Bottom-right
/// corner, not draggable, not persisted — the original corner-card's
/// drag-to-move/position-persistence made sense for a card the user looks
/// at; this is just a menu handle, kept deliberately minimal.
///
/// Multi-monitor bug (2026-08-24): the origin used to be computed once, at
/// `init`, from whichever screen was main at that moment, then never
/// touched again. That's an absolute coordinate valid for exactly one
/// screen arrangement — plugging in an external display (a different
/// `visibleFrame` size, sometimes a renumbered screen 0) left the button
/// sitting wherever bottom-right-of-the-original-screen happened to land on
/// the new one, which read as "mid-screen." Fix: origin is a function of
/// the CURRENT main screen, recomputed via `reposition(toMain:)` — called
/// once at construction and again on
/// `NSApplication.didChangeScreenParametersNotification` (see main.swift) —
/// never persisted or reused across arrangements.
@MainActor
public final class ControlButtonPanel: NSPanel {
    private static let size: CGFloat = 28
    private static let margin: CGFloat = 16

    public init(view: ControlButtonView) {
        let screen = pixelplaneMainScreen()
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = Self.origin(for: screenFrame)
        super.init(
            contentRect: NSRect(origin: origin, size: NSSize(width: Self.size, height: Self.size)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        contentView = view
        log("[ControlButtonPanel] placed frame=\(self.frame) mainScreen.visibleFrame=\(screenFrame)")
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    private static func origin(for screenFrame: NSRect) -> NSPoint {
        NSPoint(x: screenFrame.maxX - Self.size - Self.margin, y: screenFrame.minY + Self.margin)
    }

    /// Recomputes the button's bottom-right corner from `screen`'s CURRENT
    /// `visibleFrame`. Called on every screen-parameters change so the
    /// button never carries a coordinate stale from a prior arrangement.
    public func reposition(toMain screen: NSScreen) {
        let screenFrame = screen.visibleFrame
        setFrameOrigin(Self.origin(for: screenFrame))
        log("[ControlButtonPanel] repositioned frame=\(self.frame) mainScreen.visibleFrame=\(screenFrame)")
    }
}
