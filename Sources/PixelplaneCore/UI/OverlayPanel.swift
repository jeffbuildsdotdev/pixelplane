import AppKit
import CoreGraphics

/// The full-desktop decorative overlay: covers the main screen, fully
/// transparent, click-through, never focusable. Replaces the original
/// corner-card `WidgetPanel` design entirely (final spec, 2026-08-23).
///
/// `level`: hybrid ambient/flyby presentation (spec, 2026-08-24) replaced
/// the earlier always-`.statusBar` design, which sat on top of every app
/// window at all times. Default is `ambientLevel` — above the wallpaper,
/// below ordinary app windows — and FlybyDriver briefly raises it to
/// `flybyLevel` for a full-width sweep, on a timer and on flight status
/// changes. See FlybyDriver.swift for the switching logic.
@MainActor
public final class OverlayPanel: NSPanel {
    /// Fallback when no desktop-widget windows are found on screen (e.g.
    /// the user has no picture widgets placed, or a future macOS renames
    /// the widget host process) — the OLD fixed level, one above
    /// `desktopIconWindow`. This is also exactly the level that caused the
    /// 2026-08-25 bug: desktop picture widgets (macOS Sonoma+) render ABOVE
    /// `desktopIconWindow` themselves, so a plane fixed one level above the
    /// ICONS still sat one level BELOW the widgets.
    private static let fallbackAmbientLevelRawValue = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1

    /// Enumerates on-screen windows via `CGWindowListCopyWindowInfo` and
    /// returns the highest `kCGWindowLayer` owned by the desktop-widget
    /// host, or nil if none are on screen. Empirically, macOS Sonoma+ hosts
    /// desktop picture widgets in the same process as Notification Center
    /// (`kCGWindowOwnerName == "Notification Center"`), at a window layer
    /// of its own — NOT the Notification Center flyout panel itself, which
    /// is a normal-ish layer (21 on this machine) and excluded here by the
    /// `layer < 0` filter, since every desktop-tier window (icons,
    /// wallpaper, widgets) sits at a huge negative `CGWindowLevel`.
    /// Discovered empirically rather than hardcoded because Apple hasn't
    /// published this as stable API, and the exact value could drift
    /// across macOS versions — re-deriving it at each launch is what makes
    /// the fix robust to that drift instead of guessing a constant.
    private static func discoverDesktopWidgetLayer() -> Int? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: AnyObject]] else {
            return nil
        }
        let widgetLayers = info.compactMap { window -> Int? in
            guard let owner = window[kCGWindowOwnerName as String] as? String,
                  owner == "Notification Center",
                  let layer = window[kCGWindowLayer as String] as? Int,
                  layer < 0 else {
                return nil
            }
            return layer
        }
        return widgetLayers.max()
    }

    /// Desktop level: above the wallpaper AND above desktop picture widgets,
    /// below every ordinary app window (2026-08-25 z-order fix). Widgets
    /// render one CGWindowLevel above `desktopIconWindow` themselves (see
    /// discoverDesktopWidgetLayer's doc comment), which is exactly what the
    /// old fixed "+1 over desktopIconWindow" level missed — the plane sat
    /// one level BELOW them. `min(_, -1)` is a defensive floor, not
    /// expected to ever bind given real observed values (desktop-tier
    /// layers run around -2^31): it guarantees this can never accidentally
    /// land at or above `NSWindow.Level.normal` (0) even if some future
    /// macOS reports a widget layer close to zero.
    public static let ambientLevel: NSWindow.Level = {
        if let widgetLayer = discoverDesktopWidgetLayer() {
            let raw = min(widgetLayer + 1, -1)
            log("[OverlayPanel] discovered desktop widget layer=\(widgetLayer) (owner=\"Notification Center\"), placing ambientLevel at \(raw)")
            return NSWindow.Level(rawValue: raw)
        }
        log("[OverlayPanel] no desktop widget windows found on screen, falling back to ambientLevel=\(fallbackAmbientLevelRawValue)")
        return NSWindow.Level(rawValue: fallbackAmbientLevelRawValue)
    }()
    /// Flyby level: raised above ordinary app windows so the sweep is
    /// actually visible, same level the overlay used to sit at permanently.
    public static let flybyLevel = NSWindow.Level.statusBar

    public init(view: PixelFlightView) {
        let screen = pixelplaneMainScreen()
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.ambientLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // Purely decorative: never blocks a click on whatever's underneath.
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        contentView = view
        setFrame(frame, display: true)
        log("[OverlayPanel] frame=\(self.frame) ignoresMouseEvents=\(self.ignoresMouseEvents) level=\(self.level.rawValue) isVisible-after-init=\(self.isVisible)")
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// Resizes the overlay (and its content view) to cover `screen` fully.
    /// Called at launch-equivalent frame already, and again on
    /// `NSApplication.didChangeScreenParametersNotification` — see
    /// ScreenUtil.swift for why the notion of "main screen" needs
    /// re-resolving rather than reusing whatever screen was main at launch.
    public func resize(toMain screen: NSScreen) {
        setFrame(screen.frame, display: true)
        contentView?.frame = NSRect(origin: .zero, size: screen.frame.size)
        contentView?.needsDisplay = true
        log("[OverlayPanel] resized to frame=\(self.frame) mainScreen=\(screen.frame)")
    }
}
