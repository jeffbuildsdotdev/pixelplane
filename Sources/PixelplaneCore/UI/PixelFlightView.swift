import AppKit

private extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// The full-desktop decorative overlay's content view. Draws nothing when
/// `widgetState == .empty` (spec: no idle "parked plane", the overlay is
/// only ever visible during an active flight's tracking window). Purely
/// decorative — the owning panel sets `ignoresMouseEvents = true`, so this
/// view never receives mouse events; see ControlButton.swift for the
/// separate small clickable surface that reaches the right-click menu.
///
/// Plane art is loaded from bundled PNGs (Art/sprite_delta.png,
/// Art/sprite_generic.png — 192x64 RGBA, nose pointing right), not drawn
/// from rect data. Replaces the earlier hand-drawn-rects sprite entirely
/// per the locked design (2026-08-23).
@MainActor
public final class PixelFlightView: NSView {
    /// Points per sprite pixel. Single named constant, trivial to bump —
    /// at 1.0 the 192px-wide PNG renders 192pt wide on screen.
    public static let SPRITE_SCALE: CGFloat = 1.0

    public var widgetState: WidgetState = .empty {
        didSet { needsDisplay = true }
    }

    /// Flyby sweep state, driven by FlybyDriver. While `isFlyby` is true,
    /// `draw(_:)` positions the plane by `flybyProgress` (an independent
    /// 0...1 clock covering `FlybyScheduler.duration`) instead of the
    /// flight's real route progress, and renders the label larger and on a
    /// backing plate so it reads clearly at the raised flyby level.
    private var isFlyby = false
    private var flybyProgress: Double = 0

    public func beginFlyby() {
        isFlyby = true
        flybyProgress = 0
        needsDisplay = true
    }

    public func updateFlyby(progress: Double) {
        flybyProgress = min(1, max(0, progress))
        needsDisplay = true
    }

    public func endFlyby() {
        isFlyby = false
        needsDisplay = true
    }

    public override var isFlipped: Bool { false }

    /// Drag-to-place hooks (2026-08-25 spec, MovePlaneController owns the
    /// mode/timeout/Preferences-writing logic; this view is deliberately
    /// dumb about WHY it's receiving mouse events — it just reports them).
    /// Both nil outside "Move Plane" mode, which is also the only time the
    /// owning OverlayPanel sets `ignoresMouseEvents = false` — so these
    /// only ever fire while the overlay is legitimately interactive.
    public var onDragMove: ((CGFloat) -> Void)?
    public var onDragMoveEnded: (() -> Void)?

    public override func mouseDragged(with event: NSEvent) {
        guard let onDragMove else { return }
        let locationInView = convert(event.locationInWindow, from: nil)
        // AppKit's y-up here (isFlipped == false): fractionFromTop is 0 at
        // the top edge, 1 at the bottom, mirroring
        // Preferences.flightAltitudeFraction's own documented convention.
        let fractionFromTop = min(1, max(0, 1 - locationInView.y / bounds.height))
        onDragMove(fractionFromTop)
    }

    public override func mouseUp(with event: NSEvent) {
        onDragMoveEnded?()
    }

    // The overlay panel never becomes key (canBecomeKey is always false —
    // see OverlayPanel), so without this, its first click while in "Move
    // Plane" mode would be swallowed as a plain "activate the window"
    // click rather than starting the drag.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let contrailColor = NSColor(hex: 0xffffff, alpha: 0.5)

    // Loaded once from the app bundle's Contents/Resources (build.sh copies
    // Art/*.png there). nil if missing/unreadable — draw(_:) then skips the
    // plane silently rather than crashing; the label and contrail are
    // skipped too, since they're positioned off the plane's origin.
    private static let deltaSprite: NSImage? = loadSprite(named: "sprite_delta")
    private static let genericSprite: NSImage? = loadSprite(named: "sprite_generic")

    // Climb (nose-up) poses, 192x102 — taller than the 64px level sprites
    // to hold the ~11° shear tilt. Selected via spritePose(_:); see
    // sprite(for:pose:) below. The matching *_descent.png assets are
    // bundled (build.sh copies them) but intentionally have no loader here
    // — SpritePose has no `.descent` case, so nothing would ever select
    // them. Reserved for a possible future use.
    private static let deltaClimbSprite: NSImage? = loadSprite(named: "sprite_delta_climb")
    private static let genericClimbSprite: NSImage? = loadSprite(named: "sprite_generic_climb")

    private static func loadSprite(named name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            log("[Sprite] failed to load \(name).png from bundle resources")
            return nil
        }
        return image
    }

    // Cached once, same reasoning as the sprites above — NOT recreated on
    // every draw. Crash fix (2026-08-24, pid 23670, 05:07:42 .ips report):
    // drawLabel used to call `NSFont.monospacedSystemFont(ofSize:weight:)`
    // fresh on every single draw. That's cheap at ambient's low redraw rate
    // (one draw per ~30s heartbeat tick), but a flyby redraws at up to
    // 30fps for 20 seconds straight — ~600 fresh NSFont/NSAttributedString
    // objects per sweep. After a few flybys in a short window, that churn
    // crashed inside CoreText's internal attribute-dictionary handling
    // (`TAttributes::ApplyFont` -> `-[NSDictionary
    // initWithDictionary:copyItems:]`: "attempt to insert nil object from
    // objects[0]", surfaced via `NSAttributedString.size()` in drawLabel).
    // Nothing we pass is ever nil — this is CoreText's own internal state
    // going bad under high-frequency font churn — so the fix is to stop
    // generating that churn, not to chase the nil. Caching removes it at
    // the source regardless of the exact CoreText-internal mechanism.
    private static let ambientLabelFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
    private static let flybyLabelFont = NSFont.monospacedSystemFont(ofSize: 20, weight: .bold)

    // Runway mini-scene (2026-08-24 spec): rects only, no orientation trap
    // like the plane sprite. Sign font is cached for the same reason the
    // label fonts above are — see that comment. drawRunwayScene is only
    // ever called from the non-flyby branch of draw(_:), so it never runs
    // at the flyby's fast redraw rate; a fresh NSAttributedString per
    // ambient-cadence draw (~once per 30s heartbeat) is the same safe
    // pattern drawLabel always used at that frequency.
    private static let runwayMarginX: CGFloat = 24
    private static let runwayRollDistance: CGFloat = 70
    private static let runwayClimbArcHeight: CGFloat = 16
    private static let runwayWidth: CGFloat = 150
    private static let runwayHeight: CGFloat = 8
    private static let grassHeight: CGFloat = 4
    /// Small gap between the plane's belly and the top of the asphalt.
    private static let runwayBellyGap: CGFloat = 4

    /// How far the runway scene (asphalt/grass/tower/trees) and the
    /// plane's parked/touchdown position sit from the SCREEN's own left or
    /// right edge (2026-08-24 clipping fix — review found the departure
    /// tower's code board half off the left edge and the arrival tower's
    /// clipped on the right). Single source of truth for both
    /// drawRunwayScene's box position and draw(_:)'s ground-state
    /// originX, so the plane always lines up with the box regardless of
    /// this value.
    static let sceneEdgeInset: CGFloat = 32

    /// How far the tower's stalk sits from the runway box's own outer
    /// (threshold) edge — small, since sceneEdgeInset already does the
    /// screen-safety work; this just keeps the tower from sitting exactly
    /// on top of the threshold marks.
    private static let towerOffsetFromRunwayEdge: CGFloat = 10

    /// Minimum clearance kept between the status label's text and the
    /// screen's left/right edges (2026-08-24 clipping fix — the takeoff
    /// label used to start off-screen). Smaller than sceneEdgeInset: the
    /// label isn't part of the runway scene, it just needs to stay
    /// readable.
    private static let labelEdgeMargin: CGFloat = 10

    /// Fixed vertical gap kept between the label's text and the bottom of
    /// the grass strip whenever a runway scene is on screen (2026-08-24
    /// clipping fix — the label used to render overlapping the asphalt/
    /// grass and become half-illegible). The label moves below the whole
    /// scene rather than above it, since the tower can extend well above
    /// the plane and "above the scene" would risk clipping the top edge
    /// at high altitude settings.
    static let labelSceneGap: CGFloat = 8

    /// How far below cruise altitude (flightPathY) the cruise crossing
    /// starts/ends — its "runway height" — while CruiseVerticalProfile
    /// climbs it up to/back down from level (2026-08-24 vertical-profile
    /// spec). Deliberately larger than runwayClimbArcHeight's small
    /// takeoff/landing bump: this is a slower, ambiently-visible rise
    /// across the first/last 10% of the whole flight's progress, not a
    /// quick flourish, so it reads as a real climb rather than a wobble.
    private static let cruiseClimbDropPx: CGFloat = 60
    private static let runwayAsphaltColor = NSColor(hex: 0x2a2a2a)
    private static let runwayGrassColor = NSColor(hex: 0x4a5a3a)
    private static let runwaySignBackground = NSColor(hex: 0x1a1a1a)
    private static let runwaySignTextColor = NSColor(hex: 0xf5a623) // same amber as the delayed chip
    private static let signFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)

    // Control tower: stalk + windowed cab, code board on top (2026-08-24
    // spec, replaces the old free-floating sign board — same cached amber
    // font/color, just repositioned above the tower).
    private static let towerStalkWidth: CGFloat = 6
    private static let towerStalkHeight: CGFloat = 14
    private static let towerCabWidth: CGFloat = 16
    private static let towerCabHeight: CGFloat = 10
    private static let towerConcreteColor = NSColor(hex: 0x5a5a5a)
    private static let towerCabFrameColor = NSColor(hex: 0x6a6a6a)
    private static let towerWindowLitColor = NSColor(hex: 0xf5a623) // same amber family as the sign
    private static let towerWindowDarkColor = NSColor(hex: 0x1c2430)
    private static let towerSignWidth: CGFloat = 44
    private static let towerSignHeight: CGFloat = 18

    // Trees: 3 small pines in the buffer strip between the screen edge and
    // the runway box's own outer edge (2026-08-24 layout-fix pass —
    // previously beyond the box's INBOARD edge, which put them under the
    // parked plane's fuselage; the outer buffer is clear of both the plane
    // and the tower, and reads naturally as perimeter greenery). Sparse by
    // design (user has rejected visual clutter before): tower + trees, max.
    // Sized to actually read as trees (three narrowing tiers + trunk,
    // ~11pt tall) rather than the earlier 2-3px dots review flagged as
    // noise — still short enough to clear the label, which now sits below
    // the grass strip with a fixed gap (see labelSceneGap) rather than
    // sharing the plane's own row.
    private static let treeCount = 3
    private static let treeSpacingX: CGFloat = 10
    private static let treeTrunkColor = NSColor(hex: 0x3a2e22)
    private static let treeFoliageLight = NSColor(hex: 0x5a6f45)
    private static let treeFoliageDark = NSColor(hex: 0x3a4a2e)

    /// Vertical offset (points) added to a level-sprite-equivalent originY
    /// to get the correct originY for the climb sprite, so the fuselage's
    /// visual centerline stays put across a pose switch despite the climb
    /// PNG being taller (192x102 vs 192x64, extra canvas for the ~11°
    /// shear tilt). Measured empirically (alpha-weighted vertical centroid
    /// of the plane silhouette, same for both liveries): the level
    /// sprite's centroid sits 27.18pt above its own bottom edge; the climb
    /// sprite's sits 46.25pt above its own bottom edge. Negative because
    /// the climb sprite needs to be drawn lower (relative to its own
    /// origin) for its centroid to land on the same screen Y.
    private static let climbPoseOriginYAdjustment: CGFloat = -(46.25 - 27.18)

    // Not private: bounds-testing (2026-08-24 clipping-fix pass) needs to
    // reference the same side enum the layout math below uses, from the
    // test target via @testable import. Internal is still module-private —
    // this isn't part of PixelplaneCore's public API.
    enum RunwaySide {
        case left, right
    }

    // MARK: - Pure layout math (2026-08-24 clipping-fix pass)
    //
    // Exposed as `static func` — no view/window instance needed — so the
    // test suite can assert every ground-state rect stays on screen at
    // both edges without instantiating a live NSView. These are the SAME
    // constants (sceneEdgeInset, runwayMarginX, runwayWidth, tower
    // dimensions) draw(_:)/drawRunwayScene/drawControlTower use, so there
    // is exactly one source of truth for "does this fit on screen" rather
    // than the layout math and the bounds tests drifting apart.

    /// The plane's parked (preDeparture) or touchdown (landed) X origin —
    /// inset sceneEdgeInset from the screen edge, then runwayMarginX
    /// further inboard of the runway box's own near edge.
    static func groundOriginX(side: RunwaySide, boundsWidth: CGFloat, spriteWidthPx: CGFloat) -> CGFloat {
        switch side {
        case .left:
            return sceneEdgeInset + runwayMarginX
        case .right:
            return boundsWidth - sceneEdgeInset - runwayMarginX - spriteWidthPx
        }
    }

    /// The runway box's own X-extent (asphalt/grass/threshold/tower).
    static func runwaySceneXRange(side: RunwaySide, boundsWidth: CGFloat) -> ClosedRange<CGFloat> {
        let runwayX = runwaySceneOriginX(side: side, boundsWidth: boundsWidth)
        return runwayX...(runwayX + runwayWidth)
    }

    static func runwaySceneOriginX(side: RunwaySide, boundsWidth: CGFloat) -> CGFloat {
        side == .left ? sceneEdgeInset : boundsWidth - sceneEdgeInset - runwayWidth
    }

    /// The tower's code board's X-extent — the widest single element in
    /// the tower, so the one most at risk of clipping.
    static func towerSignXRange(side: RunwaySide, boundsWidth: CGFloat) -> ClosedRange<CGFloat> {
        let runwayX = runwaySceneOriginX(side: side, boundsWidth: boundsWidth)
        let stalkCenterX = side == .left
            ? runwayX + towerOffsetFromRunwayEdge + towerStalkWidth / 2
            : runwayX + runwayWidth - towerOffsetFromRunwayEdge - towerStalkWidth / 2
        let half = towerSignWidth / 2
        return (stalkCenterX - half)...(stalkCenterX + half)
    }

    /// Clamps a label's raw (plane-centered) x so its full width stays
    /// within [labelEdgeMargin, boundsWidth - labelEdgeMargin].
    static func clampedLabelX(rawX: CGFloat, labelWidth: CGFloat, boundsWidth: CGFloat) -> CGFloat {
        min(max(rawX, labelEdgeMargin), boundsWidth - labelWidth - labelEdgeMargin)
    }

    /// Bottom edge of the grass strip for a given cruise-altitude Y —
    /// shared by drawRunwayScene (the actual grass rect) and drawLabel
    /// (the label's below-grass fallback position), so they can't drift
    /// out of sync.
    static func grassBottomY(flightPathY: CGFloat) -> CGFloat {
        let runwayY = flightPathY - runwayHeight - runwayBellyGap
        return runwayY - grassHeight
    }

    /// Designator prefix "DL" -> Delta livery, anything else -> generic;
    /// `pose` then picks the level or climb variant of that livery. Both
    /// variants of a livery are the same 192pt wide, so callers can safely
    /// compute X positioning once against either.
    private func sprite(for flightNumber: String, pose: SpritePose) -> NSImage? {
        let normalized = flightNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let isDelta = normalized.hasPrefix("DL")
        switch pose {
        case .level:
            return isDelta ? Self.deltaSprite : Self.genericSprite
        case .climb:
            // Falls back to the level sprite if the climb PNG failed to
            // load, rather than drawing nothing.
            return (isDelta ? Self.deltaClimbSprite : Self.genericClimbSprite) ?? (isDelta ? Self.deltaSprite : Self.genericSprite)
        }
    }

    /// Label color: cancelled/diverted/no-data keep their fixed colors;
    /// delayed overrides to amber regardless of phase (spec: "amber when
    /// delayed"); otherwise the phase's own normal color.
    private func labelColor(phase: FlightPhase, chip: StatusChip) -> NSColor {
        switch chip {
        case .cancelled, .diverted:
            return NSColor(hex: 0xff5555)
        case .delayed:
            return NSColor(hex: 0xf5a623)
        case .noData:
            return NSColor(hex: 0x8c8c8c)
        case .onTime, .boarding, .departed, .enRoute, .landed:
            return phaseColor(phase)
        }
    }

    private func phaseColor(_ phase: FlightPhase) -> NSColor {
        switch phase {
        case .preDeparture, .landed:
            return NSColor(hex: 0x3dd189) // at gate: same green "nominal" color the old onTime/landed chips used
        case .takeoff, .cruise, .landing:
            return NSColor(hex: 0x4aa8ff) // in motion: same blue the old boarding/departed/enRoute chips used
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    public override func draw(_ dirtyRect: NSRect) {
        guard case .flying(let flight) = widgetState, let levelImage = sprite(for: flight.flightNumber, pose: .level) else { return }
        // "Background plane" toggle (2026-08-25 spec): gates the AMBIENT
        // path only — see shouldRenderAmbientPlane's doc comment for why
        // flybys are unaffected.
        guard shouldRenderAmbientPlane(backgroundPlaneEnabled: Preferences.backgroundPlaneEnabled, isFlyby: isFlyby) else { return }

        let scale = Self.SPRITE_SCALE
        // Width is the same (192pt) for the level and climb variants of a
        // livery, so it's safe to compute once here and reuse for every
        // pose's X positioning below.
        let spriteWidthPx = levelImage.size.width * scale
        let levelHeightPx = levelImage.size.height * scale

        // Cruising altitude: user-controlled (Flights window "Altitude"
        // picker), persisted, read fresh every draw so a change applies
        // live with no relaunch. fractionFromTop=0 would put the sprite's
        // vertical center at the very top edge; converting to this view's
        // bottom-up y here. flightPathY is where the sprite's BOTTOM edge
        // sits when parked/grounded — the runway scene sits just below it.
        // Always measured against the level sprite's height: it's the
        // steady-state pose, and the climb pose's taller canvas is
        // reconciled separately via climbPoseOriginYAdjustment below.
        let fractionFromTop = Preferences.flightAltitudeFraction
        let flightPathY = bounds.height * (1 - fractionFromTop) - levelHeightPx / 2

        var originX: CGFloat
        var originY = flightPathY
        var showContrail = true
        var runway: (side: RunwaySide, code: String, alpha: CGFloat)?
        var pose: SpritePose = .level

        if isFlyby {
            // The flyby sweep always wins over phase-specific positioning:
            // full-width crossing driven by its own clock (flybyProgress),
            // independent of route progress AND of the runway-scene phase
            // (spec: "Scenes render in whatever z-state the overlay is in
            // — no special casing" refers to ambient-vs-flyby WINDOW
            // LEVEL, which this code never branches on; the flyby SWEEP
            // itself is an orthogonal, pre-existing animation that has
            // always overridden route-progress positioning the same way).
            originX = -spriteWidthPx + CGFloat(flybyProgress) * (bounds.width + 2 * spriteWidthPx)
        } else {
            switch flight.phase {
            case .preDeparture:
                originX = Self.groundOriginX(side: .left, boundsWidth: bounds.width, spriteWidthPx: spriteWidthPx)
                showContrail = false
                runway = (.left, flight.origin.code, 1)

            case .takeoff:
                // Roll phase (0...takeoffRollFraction of takeoffDuration):
                // along the ground, scene fully visible. Climb phase
                // (takeoffRollFraction...1): continues toward the
                // off-screen-left cruise entry point with a short
                // rise-and-level arc, scene fading out.
                let t = phaseProgress(anchor: flight.phaseAnchor, duration: RunwayScene.takeoffDuration)
                let rollEnd = RunwayScene.takeoffRollFraction
                pose = spritePose(phase: .takeoff, progress: flight.progress, subPhaseProgress: t)
                let rollStartX = Self.groundOriginX(side: .left, boundsWidth: bounds.width, spriteWidthPx: spriteWidthPx)
                if t <= rollEnd {
                    let rollT = t / rollEnd
                    originX = rollStartX + CGFloat(rollT) * Self.runwayRollDistance
                    runway = (.left, flight.origin.code, 1)
                } else {
                    let climbT = (t - rollEnd) / (1 - rollEnd)
                    let rollEndX = rollStartX + Self.runwayRollDistance
                    let climbEndX = -spriteWidthPx // matches cruise's off-screen-left start
                    originX = rollEndX + CGFloat(climbT) * (climbEndX - rollEndX)
                    originY = flightPathY + Self.runwayClimbArcHeight * CGFloat(sin(climbT * .pi))
                    runway = (.left, flight.origin.code, CGFloat(1 - climbT))
                }

            case .cruise:
                // Left edge (off-screen) to right edge (off-screen) as
                // progress goes 0...1, nose pointing right (the sprite's
                // native orientation) — spec: "left-to-right or
                // right-to-left doesn't matter, pick one." Vertical
                // position now follows CruiseVerticalProfile instead of
                // sitting flat at flightPathY: climbs up to cruise
                // altitude over the first 10% of progress, descends back
                // down over the last 10% (2026-08-24 vertical-profile
                // spec).
                originX = -spriteWidthPx + CGFloat(flight.progress) * (bounds.width + 2 * spriteWidthPx)
                let altitudeFraction = CruiseVerticalProfile.altitudeFraction(progress: flight.progress)
                originY = flightPathY - (1 - CGFloat(altitudeFraction)) * Self.cruiseClimbDropPx
                pose = spritePose(phase: .cruise, progress: flight.progress, subPhaseProgress: 0)

            case .landing:
                // Continuous descent over the full landingWindow (10 min),
                // sampled fine at the ~30s heartbeat cadence — no fast
                // timer needed, unlike takeoff's much shorter window.
                let t = landingProgress(arrivalAnchor: flight.phaseAnchor)
                let approachStartX = bounds.width + spriteWidthPx // matches cruise's off-screen-right end
                let touchdownX = Self.groundOriginX(side: .right, boundsWidth: bounds.width, spriteWidthPx: spriteWidthPx)
                originX = approachStartX + CGFloat(t) * (touchdownX - approachStartX)
                originY = flightPathY + Self.runwayClimbArcHeight * CGFloat(sin(t * .pi)) * 0.4
                let fadeInFraction = 0.2
                runway = (.right, flight.destination.code, CGFloat(min(1, t / fadeInFraction)))
                pose = spritePose(phase: .landing, progress: flight.progress, subPhaseProgress: t)

            case .landed:
                originX = Self.groundOriginX(side: .right, boundsWidth: bounds.width, spriteWidthPx: spriteWidthPx)
                showContrail = false
                runway = (.right, flight.destination.code, 1)
            }
        }

        if let runway {
            drawRunwayScene(side: runway.side, code: runway.code, flightPathY: flightPathY, alpha: runway.alpha)
        }

        // Resolve the actual pose-selected image now that the phase switch
        // (or the flyby branch, always .level) has decided the pose. When
        // it's .climb, originY (computed above against the level sprite's
        // convention) is nudged so the taller PNG's fuselage centerline
        // still lands on the same screen Y — see
        // climbPoseOriginYAdjustment's doc comment.
        let image = isFlyby ? levelImage : (sprite(for: flight.flightNumber, pose: pose) ?? levelImage)
        let spriteHeightPx = image.size.height * scale
        if pose == .climb {
            originY += Self.climbPoseOriginYAdjustment
        }

        if showContrail {
            drawContrail(planeOriginX: originX, planeOriginY: originY, spriteHeightPx: spriteHeightPx)
        }

        NSGraphicsContext.current?.imageInterpolation = .none
        image.draw(in: NSRect(x: originX, y: originY, width: spriteWidthPx, height: spriteHeightPx))

        drawLabel(flight, planeOriginX: originX, planeOriginY: originY, spriteWidthPx: spriteWidthPx, flightPathY: flightPathY, sceneActive: runway != nil)
    }

    private func phaseProgress(anchor: Date?, duration: TimeInterval) -> Double {
        guard let anchor else { return 0 }
        return min(1, max(0, Date().timeIntervalSince(anchor) / duration))
    }

    /// Fraction of RunwayScene.landingWindow elapsed, 0 at window-open (10
    /// min out) to 1 at touchdown (arrivalAnchor reached).
    private func landingProgress(arrivalAnchor: Date?) -> Double {
        guard let arrivalAnchor else { return 0 }
        let remaining = arrivalAnchor.timeIntervalSince(Date())
        return min(1, max(0, 1 - remaining / RunwayScene.landingWindow))
    }

    private func drawRunwayScene(side: RunwaySide, code: String, flightPathY: CGFloat, alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        let runwayHeight = Self.runwayHeight
        let grassHeight = Self.grassHeight
        let runwayY = flightPathY - runwayHeight - Self.runwayBellyGap
        let runwayX = Self.runwaySceneOriginX(side: side, boundsWidth: bounds.width)

        NSGraphicsContext.current?.shouldAntialias = false

        Self.runwayGrassColor.withAlphaComponent(0.8 * alpha).setFill()
        NSRect(x: runwayX, y: runwayY - grassHeight, width: Self.runwayWidth, height: grassHeight).fill()

        Self.runwayAsphaltColor.withAlphaComponent(0.9 * alpha).setFill()
        NSRect(x: runwayX, y: runwayY, width: Self.runwayWidth, height: runwayHeight).fill()

        // Dashed centerline.
        NSColor.white.withAlphaComponent(0.7 * alpha).setFill()
        let dashWidth: CGFloat = 8
        let dashGap: CGFloat = 6
        let centerlineY = runwayY + runwayHeight / 2 - 1
        var dashX = runwayX + 4
        while dashX < runwayX + Self.runwayWidth - 4 {
            NSRect(x: dashX, y: centerlineY, width: dashWidth, height: 2).fill()
            dashX += dashWidth + dashGap
        }

        // Threshold bars at the end nearer the screen edge.
        let thresholdX = side == .left ? runwayX + 4 : runwayX + Self.runwayWidth - 8
        for i in 0..<3 {
            let barY = runwayY + 1 + CGFloat(i) * 2.5
            NSRect(x: thresholdX, y: barY, width: 4, height: 1.5).fill()
        }

        NSGraphicsContext.current?.shouldAntialias = true

        drawControlTower(side: side, code: code, runwayX: runwayX, runwayY: runwayY, runwayHeight: runwayHeight, alpha: alpha)
        drawTrees(side: side, runwayX: runwayX, runwayY: runwayY, grassHeight: grassHeight, alpha: alpha)
    }

    /// Stalk + windowed cab + amber code board on top, replacing the old
    /// free-floating sign (2026-08-24 spec). Positioned near the runway
    /// box's own outer (threshold) edge, comfortably on-screen because the
    /// box itself is inset from the screen edge by sceneEdgeInset — see
    /// towerSignXRange, which the bounds tests check against both screen
    /// edges.
    private func drawControlTower(side: RunwaySide, code: String, runwayX: CGFloat, runwayY: CGFloat, runwayHeight: CGFloat, alpha: CGFloat) {
        let stalkX = side == .left
            ? runwayX + Self.towerOffsetFromRunwayEdge
            : runwayX + Self.runwayWidth - Self.towerOffsetFromRunwayEdge - Self.towerStalkWidth
        let stalkY = runwayY + runwayHeight + 2 // small gap above the asphalt, matches the old sign's gap
        let stalkRect = NSRect(x: stalkX, y: stalkY, width: Self.towerStalkWidth, height: Self.towerStalkHeight)
        let cabX = stalkRect.midX - Self.towerCabWidth / 2
        let cabRect = NSRect(x: cabX, y: stalkRect.maxY, width: Self.towerCabWidth, height: Self.towerCabHeight)

        NSGraphicsContext.current?.shouldAntialias = false
        Self.towerConcreteColor.withAlphaComponent(0.9 * alpha).setFill()
        stalkRect.fill()
        Self.towerCabFrameColor.withAlphaComponent(0.9 * alpha).setFill()
        cabRect.fill()
        // Windows: a dark glass band over a lit-amber band reads as a cab
        // full of panes without drawing each one individually.
        Self.towerWindowDarkColor.withAlphaComponent(0.9 * alpha).setFill()
        NSRect(x: cabRect.minX + 2, y: cabRect.minY + 2, width: cabRect.width - 4, height: 3).fill()
        Self.towerWindowLitColor.withAlphaComponent(0.8 * alpha).setFill()
        NSRect(x: cabRect.minX + 2, y: cabRect.minY + 5, width: cabRect.width - 4, height: 2).fill()
        NSGraphicsContext.current?.shouldAntialias = true

        let signRect = NSRect(
            x: cabRect.midX - Self.towerSignWidth / 2,
            y: cabRect.maxY + 3,
            width: Self.towerSignWidth,
            height: Self.towerSignHeight
        )
        Self.runwaySignBackground.withAlphaComponent(0.85 * alpha).setFill()
        NSBezierPath(roundedRect: signRect, xRadius: 2, yRadius: 2).fill()

        let attributed = NSAttributedString(
            string: code,
            attributes: [.font: Self.signFont, .foregroundColor: Self.runwaySignTextColor.withAlphaComponent(alpha)]
        )
        let textSize = attributed.size()
        attributed.draw(at: NSPoint(x: signRect.midX - textSize.width / 2, y: signRect.midY - textSize.height / 2))
    }

    /// 3 small pines in the buffer strip between the screen edge and the
    /// runway box's own outer edge — never on the box itself, and never
    /// under the parked plane (2026-08-24 layout-fix pass: review flagged
    /// the previous placement, beyond the box's inboard edge, as both
    /// unrecognizable at 2-3px tall and liable to sit under the fuselage).
    /// Each tree is a trunk plus three narrowing foliage tiers, ~11pt
    /// tall — a real silhouette, not a dot.
    private func drawTrees(side: RunwaySide, runwayX: CGFloat, runwayY: CGFloat, grassHeight: CGFloat, alpha: CGFloat) {
        NSGraphicsContext.current?.shouldAntialias = false
        let grassBottomY = runwayY - grassHeight
        for i in 0..<Self.treeCount {
            let offset = Self.treeSpacingX * CGFloat(i) + Self.treeSpacingX / 2
            let baseX = side == .left ? runwayX - offset : runwayX + Self.runwayWidth + offset

            // Small grass hummock so the tree still reads as rooted in
            // grass despite standing just outside the runway's own strip.
            Self.runwayGrassColor.withAlphaComponent(0.8 * alpha).setFill()
            NSRect(x: baseX - 4, y: grassBottomY, width: 8, height: grassHeight).fill()

            Self.treeTrunkColor.withAlphaComponent(0.9 * alpha).setFill()
            NSRect(x: baseX - 1, y: grassBottomY, width: 2, height: 2).fill()

            // Three stacked, narrowing tiers read as a small pine from a
            // distance. Alternating the two muted greens keeps three trees
            // in a row from reading as one flat block.
            let foliageColor = i % 2 == 0 ? Self.treeFoliageLight : Self.treeFoliageDark
            foliageColor.withAlphaComponent(0.85 * alpha).setFill()
            NSRect(x: baseX - 4, y: grassBottomY + 2, width: 8, height: 3).fill()
            NSRect(x: baseX - 3, y: grassBottomY + 5, width: 6, height: 3).fill()
            NSRect(x: baseX - 2, y: grassBottomY + 8, width: 4, height: 3).fill()
        }
        NSGraphicsContext.current?.shouldAntialias = true
    }

    private func drawContrail(planeOriginX: CGFloat, planeOriginY: CGFloat, spriteHeightPx: CGFloat) {
        let contrailY = planeOriginY + spriteHeightPx * 0.42
        let dotSize: CGFloat = 3
        let dotCount = 7
        let spacing: CGFloat = 9
        NSGraphicsContext.current?.shouldAntialias = false
        for i in 1...dotCount {
            let alpha = max(0, 0.5 - Double(i) * 0.07)
            contrailColor.withAlphaComponent(alpha).setFill()
            let x = planeOriginX - CGFloat(i) * spacing
            NSRect(x: x, y: contrailY, width: dotSize, height: dotSize).fill()
        }
        NSGraphicsContext.current?.shouldAntialias = true
    }

    private func drawLabel(_ flight: FlightDisplayState, planeOriginX: CGFloat, planeOriginY: CGFloat, spriteWidthPx: CGFloat, flightPathY: CGFloat, sceneActive: Bool) {
        // Phase-based status vocabulary (2026-08-24 spec): the label text
        // follows flight.phase (AT GATE / TAKING OFF / EN ROUTE / LANDING)
        // rather than StatusChip.label, with delay folded in as a suffix
        // and CANCELLED still overriding everything — see phaseLabel(_:_:).
        let text = "\(flight.flightNumber)  \(flight.origin.code) \u{2192} \(flight.destination.code)  \(phaseLabel(phase: flight.phase, chip: flight.chip))"
        // Prominent during a flyby (spec): bigger and on a backing plate so
        // it still reads clearly while the overlay is raised and sweeping,
        // not just the quiet ambient-level size. Font is cached (see
        // ambientLabelFont/flybyLabelFont above) — do not switch this back
        // to constructing NSFont here.
        let font = isFlyby ? Self.flybyLabelFont : Self.ambientLabelFont
        var color = labelColor(phase: flight.phase, chip: flight.chip)
        if flight.isStale { color = color.withAlphaComponent(0.6) }
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let size = attributed.size()
        let rawX = planeOriginX + spriteWidthPx / 2 - size.width / 2
        // Clamped fully on-screen regardless of phase (2026-08-24 clipping
        // fix): the takeoff label used to start off-screen-left as the
        // plane climbed out toward its off-screen cruise entry point.
        let x = Self.clampedLabelX(rawX: rawX, labelWidth: size.width, boundsWidth: bounds.width)
        let y: CGFloat
        if isFlyby {
            y = planeOriginY - 28
        } else if sceneActive {
            // Guaranteed clearance from the runway scene (2026-08-24
            // clipping fix): review found the label rendering overlapping
            // the asphalt/grass and going half-illegible whenever the
            // plane was at runway height. Below the whole scene with a
            // fixed gap, not above it — the tower can extend well above
            // the plane, and "above" would risk clipping the screen's top
            // edge at high altitude settings.
            y = max(0, Self.grassBottomY(flightPathY: flightPathY) - Self.labelSceneGap - size.height)
        } else {
            // Below the plane, not above: at the new default "high"
            // altitude the plane already sits close to the top edge/menu
            // bar, so a label above it would crowd or clip. Below has
            // headroom at every altitude. Only reached in cruise, where
            // there's no scene to collide with.
            y = planeOriginY - 20
        }
        if isFlyby {
            let padding: CGFloat = 6
            let plateRect = NSRect(x: x - padding, y: y - padding / 2, width: size.width + padding * 2, height: size.height + padding)
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: plateRect, xRadius: 4, yRadius: 4).fill()
        }
        attributed.draw(at: NSPoint(x: x, y: y))
    }
}
