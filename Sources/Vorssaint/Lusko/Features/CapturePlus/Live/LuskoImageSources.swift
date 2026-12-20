// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. Where "the other picture" comes from for Add Capture and the
// before/after GIF (matrix rows C14, E20; docs/lusko/WPG-SHOTTR.md section 23).
// APP-ONLY.
//
// Four sources, all of them pictures Lusko can already read: the clipboard, a file
// the person chooses, an entry from the screenshot history, or a NEW area capture.
// The new capture takes the next picture the selection overlay confirms through
// `LuskoCaptureHook.takeNext`, so it never reaches the default action (no
// thumbnail, no auto-save, no editor). If the person cancels, a watchdog (the same
// rule scripted captures use) clears the hook so the NEXT ordinary capture is not
// taken by mistake.

import AppKit

@MainActor
enum LuskoImageSources {
    enum Source {
        case clipboard
        case file
        case history(RecentCaptureEntry)
        case newCapture
    }

    /// The most recent screenshots in the history, newest first.
    static func recentScreenshots(limit: Int = 8) -> [RecentCaptureEntry] {
        Array(RecentCaptureService.shared.entries.filter { $0.kind == .screenshot }.prefix(limit))
    }

    /// Reads the picture and calls `completion` once on the main thread (nil: no
    /// picture, with the reason already shown to the person).
    static func load(_ source: Source, completion: @escaping (LuskoSendSource?) -> Void) {
        switch source {
        case .clipboard:
            guard let image = NSImage(pasteboard: NSPasteboard.general),
                  let capture = ScreenshotService.imageCapture(from: image) else {
                QuickToolHUD.show(icon: "doc.on.clipboard", message: LuskoCapturePlusStrings.sourceNoClipboard)
                completion(nil)
                return
            }
            completion(LuskoSendSource(image: capture.image, scale: capture.scale))
        case .file:
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.image]
            panel.message = LuskoCapturePlusStrings.sourceFileMessage
            panel.prompt = LuskoCapturePlusStrings.openPrompt
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let url = panel.url else { completion(nil); return }
            guard let image = NSImage(contentsOf: url), let capture = ScreenshotService.imageCapture(from: image) else {
                QuickToolHUD.show(icon: "exclamationmark.triangle", message: LuskoCapturePlusStrings.sourceUnreadable)
                completion(nil)
                return
            }
            completion(LuskoSendSource(image: capture.image, scale: capture.scale))
        case .history(let entry):
            guard let capture = RecentCaptureService.shared.loadScreenshot(entry) else {
                QuickToolHUD.show(icon: "exclamationmark.triangle", message: LuskoCapturePlusStrings.sourceUnreadable)
                completion(nil)
                return
            }
            completion(LuskoSendSource(image: capture.image, scale: capture.scale))
        case .newCapture:
            takeNewCapture(completion)
        }
    }

    // MARK: New capture

    private static var watchdog: Timer?

    private static func takeNewCapture(_ completion: @escaping (LuskoSendSource?) -> Void) {
        guard LuskoScreenshotTool.ready, Permissions.shared.screenRecording else {
            if LuskoScreenshotTool.ready { Permissions.shared.requestScreenRecording() }
            QuickToolHUD.show(icon: "exclamationmark.triangle", message: LuskoCapturePlusStrings.sourceNeedsPermission)
            completion(nil)
            return
        }
        guard LuskoCaptureHook.takeNext == nil else {
            QuickToolHUD.show(icon: "camera.viewfinder", message: LuskoCapturePlusStrings.sourceAlreadyWaiting)
            completion(nil)
            return
        }
        LuskoCaptureHook.takeNext = { image, scale in
            DispatchQueue.main.async {
                stopWatching()
                completion(LuskoSendSource(image: image, scale: scale))
            }
        }
        let userDelay = ScreenshotSupport.sanitizedDelay(UserDefaults.standard.integer(forKey: DefaultsKey.screenshotDelay))
        var rule = LuskoCaptureWatchdog(idleLimit: LuskoCaptureWatchdog.idleLimit(kind: .area, userDelaySeconds: userDelay),
                                        overallLimit: 600)
        let started = Date()
        watchdog = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                let active = ScreenshotSelectionController.isSessionOnScreen
                    || QuickToolHUD.currentScrollingWindowNumber != nil
                guard LuskoCaptureHook.takeNext != nil else { stopWatching(); return }   // the picture arrived
                if rule.observe(active: active, elapsed: Date().timeIntervalSince(started)) != .keepWaiting {
                    LuskoCaptureHook.takeNext = nil
                    stopWatching()
                    completion(nil)
                }
            }
        }
        RunLoop.main.add(watchdog!, forMode: .common)
        ScreenshotService.shared.capture()
    }

    private static func stopWatching() {
        watchdog?.invalidate()
        watchdog = nil
    }
}
