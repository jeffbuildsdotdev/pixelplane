import AppKit

/// The single "Flights" window: queued-flight list (with remove buttons) on
/// top, an inline add form (designator + date + Track) below it, and a
/// settings strip at the bottom. Replaces the separate TrackFlightWindow +
/// ManageFlightsWindow — a consolidation per the user's request, same
/// NSWindowController + NSStackView pattern as before, not a redesign.
///
/// Settings strip (2026-08-25 consolidation pass): the control button menu
/// shrank to four items — Refresh Now, the Flyby interval picker, and the
/// Background Plane toggle moved here instead, compact and using the same
/// NSStackView style as the rest of the window (no new window chrome).
@MainActor
public final class FlightsWindow: NSWindowController {
    public var flightsProvider: (() -> [QueuedFlight])?
    public var onRemove: ((QueuedFlight) -> Void)?
    public var onTrack: ((String, Date) -> Void)?
    public var onRefreshNow: (() -> Void)?
    /// Fired when the Background Plane checkbox changes, after Preferences
    /// is already updated — caller just needs to trigger a redraw. The
    /// Flyby interval picker doesn't need an equivalent: it only affects
    /// future scheduling, not any currently-visible pixels.
    public var onBackgroundPlaneChanged: (() -> Void)?

    private let listStack = NSStackView()
    private let designatorField = NSTextField()
    private let datePicker = NSDatePicker()
    private let flybyIntervalPopup = NSPopUpButton()
    private let backgroundPlaneCheckbox = NSButton(checkboxWithTitle: "Background plane", target: nil, action: nil)
    /// Stored (not a buildContent() local) so reloadList() can re-measure
    /// and resize the window every time the flight count changes, not just
    /// once at construction — see resizeToFitContent()'s doc comment.
    private let outerStack = NSStackView()

    /// Fixed window width; height is derived from the content's own fitting
    /// size — see buildContent()'s tail.
    private static let contentWidth: CGFloat = 340

    public init() {
        // Height is NOT a hand-picked constant (2026-08-25 fix): a guess —
        // 320, then 430 once the settings strip landed — kept silently
        // drifting out of sync with whatever buildContent() actually
        // needed, most recently leaving a large dead band below the
        // settings strip. buildContent() measures the real content's
        // fitting height and resizes the window to match before this
        // initializer returns, so a future row added resizes the window
        // along with it instead of re-breaking this silently. Starts at a
        // nominal placeholder height purely because NSWindow requires
        // *some* initial size.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 1),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Flights"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent()
        window.center() // after buildContent()'s resize, not before — centering against the placeholder height would leave it off-center once the real height applies.
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        let queueLabel = NSTextField(labelWithString: "Queued flights")
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6

        let separator = NSBox()
        separator.boxType = .separator

        let addLabel = NSTextField(labelWithString: "Add a flight")
        designatorField.placeholderString = "DL1234"
        designatorField.translatesAutoresizingMaskIntoConstraints = false
        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = [.yearMonthDay]
        datePicker.dateValue = Date()
        datePicker.translatesAutoresizingMaskIntoConstraints = false
        let trackButton = NSButton(title: "Track", target: self, action: #selector(handleTrack))
        trackButton.keyEquivalent = "\r"
        trackButton.bezelStyle = .rounded

        let addStack = NSStackView(views: [designatorField, datePicker, trackButton])
        addStack.orientation = .horizontal
        addStack.spacing = 6

        // Altitude picker removed (2026-08-25 spec): the High/Middle/Low
        // enum is gone in favor of free drag-to-place, via "Move Plane" in
        // the control button menu — see MovePlaneController.

        let settingsSeparator = NSBox()
        settingsSeparator.boxType = .separator

        let settingsLabel = NSTextField(labelWithString: "Settings")

        flybyIntervalPopup.removeAllItems()
        flybyIntervalPopup.addItems(withTitles: FlybyInterval.allCases.map(\.displayName))
        flybyIntervalPopup.selectItem(withTitle: Preferences.flybyInterval.displayName)
        flybyIntervalPopup.target = self
        flybyIntervalPopup.action = #selector(handleFlybyIntervalChanged)
        let flybyRow = NSStackView(views: [NSTextField(labelWithString: "Flyby"), flybyIntervalPopup])
        flybyRow.orientation = .horizontal
        flybyRow.spacing = 6

        backgroundPlaneCheckbox.target = self
        backgroundPlaneCheckbox.action = #selector(handleBackgroundPlaneChanged)
        backgroundPlaneCheckbox.state = Preferences.backgroundPlaneEnabled ? .on : .off

        let refreshNowButton = NSButton(title: "Refresh Now", target: self, action: #selector(handleRefreshNow))
        refreshNowButton.bezelStyle = .rounded

        // Two rows, not one (2026-08-25): all three controls on a single
        // horizontal row ran well past the window's 340pt width. Splitting
        // keeps every row comfortably inside it without widening the
        // window — "Flyby" gets its own row since its popup is the widest
        // single control here.
        let settingsRow2 = NSStackView(views: [backgroundPlaneCheckbox, refreshNowButton])
        settingsRow2.orientation = .horizontal
        settingsRow2.spacing = 12

        for view in [queueLabel, listStack, separator, addLabel, addStack, settingsSeparator, settingsLabel, flybyRow, settingsRow2] {
            outerStack.addArrangedSubview(view)
        }
        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 10
        outerStack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        outerStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(outerStack)
        NSLayoutConstraint.activate([
            outerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            outerStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            separator.leadingAnchor.constraint(equalTo: outerStack.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: outerStack.trailingAnchor),
            settingsSeparator.leadingAnchor.constraint(equalTo: outerStack.leadingAnchor),
            settingsSeparator.trailingAnchor.constraint(equalTo: outerStack.trailingAnchor),
            designatorField.widthAnchor.constraint(equalToConstant: 100),
        ])

        // flightsProvider is always nil this early (main.swift sets it
        // right after construction, before the first show()), so this
        // first reloadList() seeds the empty-state placeholder ("No
        // flights queued.") and sizes the window for it — but every LATER
        // reloadList() (see its own tail) re-fits the window too, so a
        // real queue with rows doesn't leave the settings strip pushed off
        // the bottom the way sizing only once here did.
        reloadList()
    }

    /// Resizes the window to exactly fit outerStack's current natural size
    /// (2026-08-25 fix). Called from reloadList() — every time, not just
    /// once at construction — so the window keeps hugging its content as
    /// the flight count changes, instead of staying sized for whatever was
    /// true the one time it happened to be measured (the bug this fixes:
    /// the window was sized for the EMPTY list placeholder, so any real
    /// queued flight pushed the settings strip below the window's bottom
    /// edge).
    private func resizeToFitContent() {
        guard let contentView = window?.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        window?.setContentSize(NSSize(width: Self.contentWidth, height: outerStack.fittingSize.height))
    }

    public func show() {
        reloadList()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(designatorField)
    }

    private func reloadList() {
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let flights = flightsProvider?() ?? []
        if flights.isEmpty {
            listStack.addArrangedSubview(NSTextField(labelWithString: "No flights queued."))
        }
        for flight in flights {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            let label = NSTextField(labelWithString: "\(flight.designator)  \(flight.date)")
            label.widthAnchor.constraint(equalToConstant: 200).isActive = true
            let removeButton = NSButton(title: "Remove", target: self, action: #selector(handleRemove(_:)))
            removeButton.bezelStyle = .rounded
            removeButton.tag = flights.firstIndex(of: flight) ?? -1
            row.addArrangedSubview(label)
            row.addArrangedSubview(removeButton)
            listStack.addArrangedSubview(row)
        }
        resizeToFitContent()
    }

    @objc private func handleRemove(_ sender: NSButton) {
        let flights = flightsProvider?() ?? []
        guard sender.tag >= 0, sender.tag < flights.count else { return }
        onRemove?(flights[sender.tag])
        reloadList()
    }

    @objc private func handleTrack() {
        let designator = designatorField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !designator.isEmpty else { return }
        onTrack?(designator, datePicker.dateValue)
        designatorField.stringValue = ""
        datePicker.dateValue = Date()
        reloadList()
    }

    @objc private func handleFlybyIntervalChanged() {
        guard let title = flybyIntervalPopup.selectedItem?.title,
              let interval = FlybyInterval.allCases.first(where: { $0.displayName == title }) else { return }
        Preferences.flybyInterval = interval
    }

    @objc private func handleBackgroundPlaneChanged() {
        Preferences.backgroundPlaneEnabled = backgroundPlaneCheckbox.state == .on
        onBackgroundPlaneChanged?()
    }

    @objc private func handleRefreshNow() { onRefreshNow?() }
}
