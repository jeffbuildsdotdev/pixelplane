import AppKit

/// Which screen "main" means for pixelplane's overlay and control button:
/// explicitly `NSScreen.screens.first`, the screen currently carrying the
/// menu bar (System Settings > Displays > arrangement — the screen the
/// white menu-bar strip sits on). Deliberately NOT `NSScreen.main`, whose
/// Apple-documented behavior is "the screen containing the key window, or
/// screen 0 if there is no key window": every pixelplane panel overrides
/// `canBecomeKey` to `false`, so that fallback always applies today anyway,
/// but resolving it explicitly here means correctness doesn't silently
/// depend on that invariant holding forever.
///
/// The plane and the control button both live on this screen. Callers must
/// re-resolve it on every placement/reposition rather than caching the
/// result — see the multi-monitor bug this fixes (2026-08-24): both panels
/// used to compute their frame once at launch from whichever screen was
/// main then, so plugging in or unplugging an external display (which can
/// resize or renumber screen 0) left them positioned for a screen that no
/// longer matched.
@MainActor
public func pixelplaneMainScreen() -> NSScreen? {
    NSScreen.screens.first
}
