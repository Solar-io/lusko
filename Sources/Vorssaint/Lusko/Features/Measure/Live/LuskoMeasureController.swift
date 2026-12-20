// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1. One measuring session (docs/lusko/MEASURE.md §4.5, §5.1, §5.3).
// APP-ONLY, and deliberately thin: it owns the panels, monitors and the clipboard,
// turns every event into a `LuskoMeasureInput`, and executes the effect the pure
// `LuskoMeasureSession` returns. It decides nothing itself.
//
// Window configuration is upstream's capture surface's, which ships
// (`ScreenshotSelectionController.present`): a borderless, non-activating
// full-screen panel per display at the shielding level, never activating the app,
// key only so keys arrive.

import AppKit
import Carbon.HIToolbox

@MainActor
final class LuskoMeasureController {
    private var session: LuskoMeasureSession
    private var images: [UInt32: CGImage]
    /// M4: live mode photographs the pointer's display again once it rests (see `LuskoMeasureLiveRefresh`).
    private var refresher: LuskoMeasureLiveRefresh
    private var liveGeneration = 0
    private var buffers: [UInt32: LuskoPixelBuffer] = [:]
    private var panels: [LuskoMeasurePanel] = []
    private let onEnd: (LuskoMeasureController) -> Void
    private var ended = false
    /// M5: the session ended because B moved the held marks to the background.
    private(set) var enteredBackground = false
    private let openBanner: String?

    /// What this session still holds, in the order it was held (for background and restore).
    var heldMarks: [LuskoMeasureMark] { session.held.items.map(\.mark) }
    var displays: [LuskoMeasureDisplay] { session.displays }
    var units: LuskoRulerUnits { session.units }
    var sensitivity: Int { session.sensitivity }

    private var keyMonitor: Any?
    private var keyUpMonitor: Any?
    private var flagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var spaceObserver: NSObjectProtocol?

    /// Snap trims run off the main thread, one at a time; the newest request wins.
    private let snapQueue = DispatchQueue(label: "mixer.measure.snap", qos: .userInitiated)
    private var snapGeneration = 0
    /// The Shift object flood, likewise one at a time with the newest winning.
    private let objectQueue = DispatchQueue(label: "mixer.measure.object", qos: .userInitiated)
    private var objectGeneration = 0
    private let appearance: LuskoMeasureAppearance
    private let savePadding: Int
    private let saveOneX: Bool
    /// Builds the per-display pixel buffers, pointer display first.
    private let bufferQueue = DispatchQueue(label: "mixer.measure.buffers", qos: .userInitiated)

    private var banner: String?
    private var bannerGeneration = 0

    init(displays: [LuskoMeasureDisplay], images: [CGDirectDisplayID: CGImage],
         units: LuskoRulerUnits, sensitivity: Int, appearance: LuskoMeasureAppearance,
         live: Bool = false, savePadding: Int = LuskoMeasureSave.defaultPadding, saveOneX: Bool = false,
         initialMarks: [LuskoMeasureMark] = [], openBanner: String? = nil, backgroundEnabled: Bool = true,
         onEnd: @escaping (LuskoMeasureController) -> Void) {
        session = LuskoMeasureSession(displays: displays, units: units, sensitivity: sensitivity,
                                      showUnits: appearance.showUnits)
        session.backgroundEnabled = backgroundEnabled
        session.seed(initialMarks)
        self.openBanner = openBanner
        self.appearance = appearance
        self.images = images
        self.refresher = LuskoMeasureLiveRefresh(live: live)
        self.savePadding = savePadding
        self.saveOneX = saveOneX
        self.onEnd = onEnd
    }

    // MARK: Lifecycle

    func present() {
        for screen in NSScreen.screens {
            guard let display = session.display(id: screen.displayID),
                  let image = images[display.id] else { continue }
            let panel = LuskoMeasurePanel(screen: screen, display: display, image: image, live: refresher.live)
            panel.measureView.onInput = { [weak self] input in self?.send(input) }
            panels.append(panel)
        }
        guard !panels.isEmpty else {
            end()
            return
        }
        installMonitors()
        let pointer = NSEvent.mouseLocation
        send(.pointerMoved(pointer))
        panels.forEach { $0.orderFrontRegardless() }
        panelUnderPointer(pointer)?.makeKey()
        NSCursor.crosshair.set()
        buildBuffers(pointer: pointer)
        if let openBanner { flash(openBanner) }
    }

    func end() {
        guard !ended else { return }
        ended = true
        snapGeneration += 1
        objectGeneration += 1
        bannerGeneration += 1
        liveGeneration += 1
        [keyMonitor, keyUpMonitor, flagsMonitor, globalKeyMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        keyMonitor = nil
        keyUpMonitor = nil
        flagsMonitor = nil
        globalKeyMonitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        buffers = [:]
        NSCursor.arrow.set()
        onEnd(self)
    }

    private func panelUnderPointer(_ point: CGPoint) -> LuskoMeasurePanel? {
        panels.first { NSMouseInRect(point, $0.frame, false) } ?? panels.first
    }

    // MARK: Pixels

    /// Copies every capture into an sRGB buffer on a background queue, the
    /// display under the pointer first, so the first hover there is quick.
    private func buildBuffers(pointer: CGPoint) {
        var order = session.displays.map(\.id)
        if let first = LuskoMeasureGeometry.display(containing: pointer, in: session.displays)?.id,
           let index = order.firstIndex(of: first) {
            order.swapAt(0, index)
        }
        for id in order {
            guard let image = images[id] else { continue }
            bufferQueue.async { [weak self] in
                let buffer = LuskoPixelBuffer(image: image)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, !self.ended, let buffer else { return }
                        self.buffers[id] = buffer
                        self.refresh()
                    }
                }
            }
        }
    }

    // MARK: Events

    private func installMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.window is LuskoMeasurePanel else { return event }
            // Plain values out of the event first: it is not Sendable.
            let code = Int(event.keyCode)
            let characters = event.charactersIgnoringModifiers ?? ""
            let flags = event.modifierFlags
            let repeating = event.isARepeat
            MainActor.assumeIsolated {
                guard let self else { return }
                if code == kVK_Escape {
                    self.send(.escape)
                    return
                }
                // Delete removes the held mark under the pointer, Option-Delete all of
                // them; a held key must not keep deleting the next one.
                if code == kVK_Delete || code == kVK_ForwardDelete {
                    if !repeating { self.send(.delete(option: flags.contains(.option))) }
                    return
                }
                // Space (held during a drag) slides the area instead of resizing it; a
                // repeat is the same press.
                if code == kVK_Space {
                    if !repeating { self.send(.space(down: true)) }
                    return
                }
                // Arrow keys nudge the measuring point and may repeat.
                if let step = Self.arrowStep(code) {
                    self.send(.arrow(dx: step.dx, dy: step.dy, shift: flags.contains(.shift)))
                    return
                }
                // Holding U or M must not flicker or re-copy; the sensitivity keys repeat.
                if repeating, characters != ".", characters != "," { return }
                self.send(.key(characters: characters,
                               command: flags.contains(.command),
                               option: flags.contains(.option),
                               control: flags.contains(.control)))
            }
            // Swallowed either way: nothing else in the app wants these keys,
            // and an unhandled one would beep.
            return nil
        }
        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            guard event.window is LuskoMeasurePanel else { return event }
            let code = Int(event.keyCode)
            MainActor.assumeIsolated {
                if code == kVK_Space { self?.send(.space(down: false)) }
            }
            return nil
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard event.window is LuskoMeasurePanel else { return event }
            let command = event.modifierFlags.contains(.command)
            let shift = event.modifierFlags.contains(.shift)
            MainActor.assumeIsolated { self?.send(.flagsChanged(command: command, shift: shift)) }
            return event
        }
        // Esc still closes when key focus has gone to another app.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard Int(event.keyCode) == kVK_Escape else { return }
            MainActor.assumeIsolated { self?.send(.escape) }
        }
        // The geometry is stale after either: end rather than measure wrong pixels.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            })
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            }
    }

    /// Left, right, down, up. y grows downward, as in the capture's pixels.
    private static func arrowStep(_ code: Int) -> (dx: Int, dy: Int)? {
        switch code {
        case kVK_LeftArrow: return (-1, 0)
        case kVK_RightArrow: return (1, 0)
        case kVK_DownArrow: return (0, 1)
        case kVK_UpArrow: return (0, -1)
        default: return nil
        }
    }

    /// The one entry point: feed the pure session, execute what it answers.
    private func send(_ input: LuskoMeasureInput) {
        guard !ended else { return }
        if LuskoMeasureLiveRefresh.isActivity(input) { perform(refresher.activity()) }
        let effect = session.handle(input) { [buffers] in buffers[$0] }
        switch effect {
        case .nothing:
            break
        case .redraw:
            refresh()
        case .persist:
            LuskoMeasureDefaults.save(units: session.units, sensitivity: session.sensitivity)
            refresh()
        case .close:
            end()
        case .copy(let text):
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            flash("\(LuskoMeasureStrings.copied): \(text)")
        case .snapRequest(let displayID, let rect):
            refresh()
            requestSnap(displayID: displayID, rect: rect)
        case .objectRequest(let displayID, let x, let y):
            refresh()
            requestObject(displayID: displayID, x: x, y: y)
        case .export(let action, let displayID, let marks):
            export(action, displayID: displayID, marks: marks)
        case .flash(let text):
            flash(text)
        case .background:
            // The service reads the held marks and puts them on the click-through overlay.
            enteredBackground = true
            end()
        }
    }

    // MARK: Live mode (M4)

    /// Executes the refresher's answer: one delayed call, or one capture.
    private func perform(_ action: LuskoMeasureLiveRefresh.Action) {
        switch action {
        case .none:
            break
        case .schedule(let token, let after):
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.ended else { return }
                    self.perform(self.refresher.settled(token: token))
                }
            }
        case .capture:
            recapturePointerDisplay()
        }
    }

    /// Photographs the display the pointer is on again, with every window of ours left
    /// out (`hideVorssaintWindows`, so the transparent panels are not in the picture),
    /// then swaps in the new image and buffer and tells the session the content changed.
    private func recapturePointerDisplay() {
        guard let id = session.pointer?.displayID ?? session.displays.first?.id,
              let display = session.display(id: id) else {
            perform(refresher.finished())
            return
        }
        liveGeneration += 1
        let generation = liveGeneration
        Task { @MainActor [weak self] in
            let image = await ScreenshotCaptureEngine.captureDisplay(
                id, includePointer: false, hideVorssaintWindows: true, protectedWindowIDs: [])
            guard let self, !self.ended, generation == self.liveGeneration else { return }
            // A different size means the display changed under us: keep the old picture.
            guard let image, image.width == display.pixelWidth, image.height == display.pixelHeight else {
                self.perform(self.refresher.finished())
                return
            }
            self.bufferQueue.async { [weak self] in
                let buffer = LuskoPixelBuffer(image: image)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, !self.ended else { return }
                        self.images[id] = image
                        if let buffer { self.buffers[id] = buffer }
                        self.send(.contentRefreshed)
                        self.perform(self.refresher.finished())
                    }
                }
            }
        }
    }

    // MARK: Saving an image (M4)

    private func export(_ action: LuskoMeasureSaveAction, displayID: UInt32, marks: [LuskoMeasureMark]) {
        guard let display = session.display(id: displayID), let source = images[displayID],
              let plan = LuskoMeasureSave.plan(marks: marks, display: display,
                                               padding: savePadding, oneX: saveOneX) else {
            flash(LuskoMeasureStrings.imageFailed)
            return
        }
        // Capture+ must be asked BEFORE the picture is made: with no destination there is
        // nothing to do with it.
        var destination: LuskoDestination?
        if action == .send {
            let service = LuskoCapturePlusService.shared
            let destinations = service.config.destinations
            switch LuskoMeasureSave.sendDecision(capturePlusInstalled: service.isInstalled,
                                                 destinationCount: destinations.count) {
            case .notInstalled: flash(LuskoMeasureStrings.sendNotInstalled); return
            case .noDestination: flash(LuskoMeasureStrings.sendNoDestination); return
            case .send: destination = destinations.first
            }
        }
        let held = marks.enumerated().map { index, mark in
            LuskoMeasureHeldRender(id: index,
                                   shape: LuskoMeasureShapeRender(mark: mark, labels: session.labels(for: mark)),
                                   hovered: false, badgeHot: false)
        }
        let render = LuskoMeasureRender(held: held,
                                        dimensions: session.dimensions(on: displayID) { [buffers] in buffers[$0] },
                                        appearance: appearance)
        guard let image = LuskoMeasureExport.image(plan: plan, source: source, display: display, render: render) else {
            flash(LuskoMeasureStrings.imageFailed)
            return
        }
        switch action {
        case .file:
            if let url = LuskoMeasureExport.writePNG(image, scale: plan.outputScale) {
                flash("\(LuskoMeasureStrings.imageSaved): \(url.lastPathComponent)")
            } else {
                flash(LuskoMeasureStrings.saveFailed)
            }
        case .clipboard:
            LuskoMeasureExport.copyToPasteboard(image, scale: plan.outputScale)
            flash(LuskoMeasureStrings.imageCopied)
        case .send:
            guard let destination else { return }
            LuskoCapturePlusService.shared.send(LuskoSendSource(image: image, scale: CGFloat(plan.outputScale)),
                                                to: destination) { [weak self] outcome in
                MainActor.assumeIsolated {
                    switch outcome {
                    case .failed: self?.flash(LuskoMeasureStrings.sendFailed)
                    case .saved, .uploaded: self?.flash(LuskoMeasureStrings.sentOK)
                    }
                }
            }
        }
    }

    /// Floods the object at one pixel off the main thread. Until the answer lands
    /// the hover run stays on screen.
    private func requestObject(displayID: UInt32, x: Int, y: Int) {
        guard let buffer = buffers[displayID] else { return }
        objectGeneration += 1
        let generation = objectGeneration
        let sensitivity = session.sensitivity
        objectQueue.async { [weak self] in
            let bounds = LuskoMeasureObject.bounds(buffer, at: (x, y), sensitivity: sensitivity)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, generation == self.objectGeneration else { return }
                    self.send(.objectResolved(displayID: displayID, x: x, y: y,
                                              sensitivity: sensitivity, bounds: bounds))
                }
            }
        }
    }

    private func requestSnap(displayID: UInt32, rect: LuskoPixelRect) {
        // No buffer yet: the raw drag stays on screen and the next drag asks again.
        guard let buffer = buffers[displayID] else { return }
        snapGeneration += 1
        let generation = snapGeneration
        let sensitivity = session.sensitivity
        snapQueue.async { [weak self] in
            let snapped = LuskoMeasureSnap.measured(buffer, drag: rect, mode: .snap, sensitivity: sensitivity)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Latest request wins: an older answer describes a rectangle that is gone.
                    guard let self, generation == self.snapGeneration else { return }
                    self.send(.snapResolved(displayID: displayID, raw: rect, snapped: snapped))
                }
            }
        }
    }

    /// A short confirmation drawn by the overlay itself (an HUD window sits
    /// below the shielding level and would never be seen).
    private func flash(_ text: String) {
        banner = text
        bannerGeneration += 1
        let generation = bannerGeneration
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, generation == self.bannerGeneration else { return }
                self.banner = nil
                self.refresh()
            }
        }
    }

    // MARK: Drawing

    private func refresh() {
        let mark = session.currentMark { [buffers] in buffers[$0] }
        // A hover run reads as one pill; a box reads as a width above and a height beside.
        let current = mark.map { LuskoMeasureShapeRender(mark: $0, labels: session.labels(for: $0)) }
        let target = session.heldTarget()
        var badgeHot: Int?
        if case .badge(let id)? = target { badgeHot = id }
        // The count pill goes on the display the pointer is on (the first one with no pointer).
        let pillDisplay = session.pointer?.displayID ?? panels.first?.measureDisplay.id
        for panel in panels {
            let id = panel.measureDisplay.id
            let onThis = mark?.displayID == id
            let held = session.held.items.filter { $0.mark.displayID == id }.map { item in
                LuskoMeasureHeldRender(id: item.id,
                                       shape: LuskoMeasureShapeRender(mark: item.mark,
                                                                      labels: session.labels(for: item.mark)),
                                       hovered: target?.id == item.id,
                                       badgeHot: badgeHot == item.id)
            }
            panel.measureView.render = LuskoMeasureRender(
                current: onThis ? current : nil,
                held: held,
                pill: pillDisplay == id ? session.heldPillText : nil,
                // The confirmation shows on the display the measurement is on.
                banner: (mark?.displayID ?? panels.first?.measureDisplay.id) == id ? banner : nil,
                dimensions: session.dimensions(on: id) { [buffers] in buffers[$0] },
                crosshair: session.crosshair && session.pointer?.displayID == id ? session.pointer : nil,
                appearance: appearance)
        }
    }
}
