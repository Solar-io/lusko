// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1. The single owner of Measure's runtime state. APP-ONLY.
// `sync()` is upstream's binding contract verbatim: idempotent, lazy, main
// thread (docs/lusko/MEASURE.md §3.2, §4.2).
//
// This file is also `LuskoMeasureFeature`'s `sync()` witness, so
// `LuskoRegistry.bindings` reaches it with no upstream FeatureRuntime edit.
// Uninstalling the feature calls `sync()` with `isInstalled == false`, which
// unregisters the hotkey and ends an open session.

import AppKit
import os

extension LuskoMeasureFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoMeasureService.shared.sync() }
    }
}

@MainActor
final class LuskoMeasureService: ObservableObject {
    static let shared = LuskoMeasureService()

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "LuskoMeasure")

    private var controller: LuskoMeasureController?
    /// M5: held marks kept on screen over live content, click-through.
    private var background: LuskoMeasureBackgroundController?
    /// How many marks the background overlay holds (the settings page shows it).
    @Published private(set) var backgroundCount = 0
    /// True between the hotkey press and the first frame: the screen is being photographed.
    private var capturing = false

    private init() {}

    var isInstalled: Bool { AppFeature.measure.isAvailable }

    var isMeasuring: Bool { controller != nil || capturing }

    func sync() {
        LuskoMeasureHotkeyDriver.shared.sync(active: isInstalled)
        if !isInstalled {
            endSession()
            clearBackground()
        }
    }

    private var state: LuskoMeasureLifecycle.State {
        if controller != nil { return .interactive }
        return background != nil ? .background : .idle
    }

    /// The hotkey and the "Measure now" button: open the overlay, close it when it is
    /// already open, or (M5) bring the background marks back to be edited.
    func toggle() {
        switch LuskoMeasureLifecycle.hotkey(in: state) {
        case .close: endSession()
        case .open, .resume: start()
        }
    }

    /// AppleScript `start measuring`: opens the overlay only when nothing is measuring, so a second
    /// call never closes it (unlike the hotkey, which toggles).
    func startIfIdle() {
        if !isMeasuring { toggle() }
    }

    func endSession() {
        controller?.end()
        controller = nil
    }

    /// Removes the marks kept in the background, and the saved session with them (the
    /// settings button; also what turning Measure off does).
    func clearBackground() {
        guard let current = background else { return }
        background = nil
        backgroundCount = 0
        current.end()
        LuskoMeasureRestoreStore.clear()
    }

    /// Called whenever an interactive session ends, for any reason: B moves its marks to
    /// the background; either way they are saved for restore, or forgotten, as the setting says.
    private func sessionEnded(_ ended: LuskoMeasureController) {
        if controller === ended { controller = nil }
        let marks = ended.heldMarks
        LuskoMeasureRestoreStore.apply(
            LuskoMeasureRestore.persistAction(restoreEnabled: LuskoMeasureDefaults.restoreSession(),
                                              markCount: marks.count),
            displays: ended.displays, marks: marks)
        guard ended.enteredBackground, isInstalled, !marks.isEmpty else { return }
        let overlay = LuskoMeasureBackgroundController(
            displays: ended.displays, marks: marks, units: ended.units, sensitivity: ended.sensitivity,
            appearance: LuskoMeasureDefaults.appearance()) { [weak self] done in
                MainActor.assumeIsolated {
                    guard let self, self.background === done else { return }
                    self.background = nil
                    self.backgroundCount = 0
                }
            }
        background = overlay
        backgroundCount = marks.count
        overlay.present()
    }

    private func start() {
        guard isInstalled, !capturing, controller == nil,
              !ScreenshotSelectionController.isSessionOnScreen else { return }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            return
        }
        let pressed = DispatchTime.now().uptimeNanoseconds
        capturing = true
        Task { @MainActor [weak self] in
            // Before any panel of ours exists, so nothing of ours is in the picture.
            let images = await ScreenshotCaptureEngine.captureAllDisplays(
                includePointer: false, hideVorssaintWindows: true, protectedWindowIDs: [])
            guard let self else { return }
            self.capturing = false
            let displays = Self.displays(for: images)
            guard self.isInstalled, self.controller == nil, !displays.isEmpty else {
                if self.isInstalled, self.controller == nil {
                    QuickToolHUD.show(icon: "ruler", message: LuskoMeasureStrings.captureFailed)
                }
                return
            }
            // Marks kept in the background come back first; else, with the setting on, the last session.
            let initial = LuskoMeasureRestore.startMarks(
                background: self.background.map { ($0.displays, $0.marks) },
                saved: LuskoMeasureDefaults.restoreSession() ? LuskoMeasureRestoreStore.load() : nil,
                restoreEnabled: LuskoMeasureDefaults.restoreSession(), current: displays)
            if let kept = self.background {
                // Resuming: the click-through copy goes away, the interactive overlay takes over.
                self.background = nil
                self.backgroundCount = 0
                kept.end()
            }
            let controller = LuskoMeasureController(
                displays: displays, images: images,
                units: LuskoMeasureDefaults.units(), sensitivity: LuskoMeasureDefaults.sensitivity(),
                appearance: LuskoMeasureDefaults.appearance(),
                live: !LuskoMeasureDefaults.freeze(),
                savePadding: LuskoMeasureDefaults.savePadding(),
                saveOneX: LuskoMeasureDefaults.saveOneX(),
                initialMarks: initial.marks,
                openBanner: initial.source == .restored ? LuskoMeasureStrings.restored(initial.marks.count) : nil,
                backgroundEnabled: LuskoMeasureDefaults.background()) { [weak self] ended in
                    MainActor.assumeIsolated { self?.sessionEnded(ended) }
                }
            self.controller = controller
            controller.present()
            let millis = Double(DispatchTime.now().uptimeNanoseconds - pressed) / 1_000_000
            Self.log.info("overlay on \(displays.count) display(s) after \(millis, format: .fixed(precision: 0)) ms")
        }
    }

    /// One `LuskoMeasureDisplay` per screen that came back from the capture.
    /// Frames and ids come from `NSScreen`; the scale from the image actually
    /// captured, so a scaled display mode still maps points to the right pixels.
    private static func displays(for images: [CGDirectDisplayID: CGImage]) -> [LuskoMeasureDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let image = images[screen.displayID] else { return nil }
            let scale = LuskoMeasureGeometry.effectiveScale(imageWidth: image.width,
                                                            frameWidth: Double(screen.frame.width),
                                                            backingScale: Double(screen.backingScaleFactor))
            return LuskoMeasureDisplay(id: screen.displayID, frame: screen.frame, scale: scale,
                                       pixelWidth: image.width, pixelHeight: image.height)
        }
    }
}
