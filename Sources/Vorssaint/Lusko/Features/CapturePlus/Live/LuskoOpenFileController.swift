// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Open File, Open With and a file dropped on the Dock icon
// (matrix row C16, docs/lusko/WPG-SHOTTR.md section 22). APP-ONLY.
//
// Three doors, one funnel: the Settings "Open image" button and the editor's
// tools menu call `chooseAndOpen()`; Finder's Open With and the Dock call
// `open(urls:)` through upstream's `application(_:open:)`. Every path goes
// through `LuskoOpenFile.plan`, which applies the image check and the cap, and
// the editor opens through upstream's own `editImage(at:)`.

import AppKit
import UniformTypeIdentifiers

@MainActor
enum LuskoOpenFileController {
    /// An open panel for images, then `open(urls:)`.
    static func chooseAndOpen() {
        guard LuskoCapturePlusService.shared.isInstalled else {
            QuickToolHUD.show(icon: "photo", message: LuskoCapturePlusStrings.openNotInstalled)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = LuskoCapturePlusStrings.openMessage
        panel.prompt = LuskoCapturePlusStrings.openPrompt
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { open(urls: panel.urls) }
        }
    }

    /// Opens each image in the editor. Safe to call with anything: non-file URLs
    /// are ignored, and the rest pass the same checks as the AppleScript command.
    static func open(urls: [URL]) {
        // mixer:// links arrive here with no files; they are not an image open.
        guard urls.contains(where: \.isFileURL) else { return }
        guard LuskoCapturePlusService.shared.isInstalled else {
            QuickToolHUD.show(icon: "photo", message: LuskoCapturePlusStrings.openNotInstalled)
            return
        }
        let plan = LuskoOpenFile.plan(paths: urls.filter(\.isFileURL).map(\.path), home: NSHomeDirectory(),
                                      facts: LuskoCaptureAutomation.facts(of:))
        for path in plan.accepted {
            ScreenshotService.shared.editImage(at: URL(fileURLWithPath: path))
        }
        if plan.skippedOverCap > 0 {
            QuickToolHUD.show(icon: "photo.on.rectangle", message: String(
                format: LuskoCapturePlusStrings.openSkippedFormat,
                plan.accepted.count, plan.skippedOverCap, LuskoOpenFile.maxFilesAtOnce))
        } else if plan.rejected > 0 {
            NSSound.beep()
            QuickToolHUD.show(icon: "exclamationmark.triangle", message: String(
                format: LuskoCapturePlusStrings.openRejectedFormat, plan.rejected))
        }
    }
}
