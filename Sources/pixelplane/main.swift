import Foundation
import AppKit
import PixelplaneCore

log("pixelplane launched, pid=\(ProcessInfo.processInfo.processIdentifier)")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let coordinator = FlightCoordinator()

let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
let overlayView = PixelFlightView(frame: NSRect(origin: .zero, size: screenFrame.size))
let overlayPanel = OverlayPanel(view: overlayView)

let controlButtonView = ControlButtonView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
let controlButtonPanel = ControlButtonPanel(view: controlButtonView)

let flightsWindow = FlightsWindow()

let flybyDriver = FlybyDriver(panel: overlayPanel, view: overlayView)
let movePlaneController = MovePlaneController(panel: overlayPanel, view: overlayView)

let dateOnlyFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.calendar = Calendar(identifier: .gregorian)
    return f
}()

flightsWindow.flightsProvider = { coordinator.queueSnapshot() }
flightsWindow.onRemove = { flight in coordinator.removeFlight(flight) }
flightsWindow.onTrack = { designator, date in
    coordinator.addFlight(designator: designator, date: dateOnlyFormatter.string(from: date))
}
flightsWindow.onRefreshNow = { coordinator.refreshNow() }
flightsWindow.onBackgroundPlaneChanged = { overlayView.needsDisplay = true }

controlButtonView.onOpenFlights = { flightsWindow.show() }
controlButtonView.onFlybyNow = { flybyDriver.triggerNow() }
controlButtonView.onMovePlane = { movePlaneController.begin() }
controlButtonView.onQuit = { NSApp.terminate(nil) }

coordinator.onUpdate = {
    overlayView.widgetState = coordinator.state
    flybyDriver.update(state: coordinator.state)
}
overlayView.widgetState = coordinator.state
flybyDriver.update(state: coordinator.state)

// Multi-monitor fix (2026-08-24): both panels used to compute their frame
// once, at launch, from whichever screen was main then — an absolute
// coordinate valid for exactly one screen arrangement. Re-resolving "main"
// (see ScreenUtil.swift) and repositioning/resizing on every arrangement
// change is what keeps the button in its corner and the overlay covering
// the right screen after a display is plugged in, unplugged, or made
// primary.
NotificationCenter.default.addObserver(
    forName: NSApplication.didChangeScreenParametersNotification,
    object: nil,
    queue: .main
) { _ in
    Task { @MainActor in
        guard let screen = pixelplaneMainScreen() else {
            log("[ScreenChange] no main screen resolved, skipping reposition")
            return
        }
        log("[ScreenChange] didChangeScreenParametersNotification, mainScreen.frame=\(screen.frame)")
        overlayPanel.resize(toMain: screen)
        controlButtonPanel.reposition(toMain: screen)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        overlayPanel.orderFrontRegardless()
        controlButtonPanel.orderFrontRegardless()
        coordinator.start()
    }
}
let appDelegate = AppDelegate()
app.delegate = appDelegate

app.run()
