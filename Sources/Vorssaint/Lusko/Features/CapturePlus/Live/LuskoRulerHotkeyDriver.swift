// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. The screen-ruler hotkey (docs/lusko/WPG-SHOTTR.md §4.4): freeze
// the display under the pointer and open it straight into the inspector with the
// ruler on. APP-ONLY.
//
// Same mechanism as Float's hotkeys and upstream's quick tools (`QuickToolHotkey`,
// a Carbon hot key, so no Input Monitoring or Accessibility grant). It is NOT a
// `GlobalShortcutRole`, because a role costs a marked line in each of upstream's
// exhaustive switches; the price is that upstream's recorder cannot warn about a
// clash with a role it does not know. The settings row checks the other roles
// itself (`GlobalShortcutRole.conflict`).
//
// Off by default. Nothing is registered unless Capture+ is installed AND the
// user turned the hotkey on. `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoRulerHotkeyDriver {
    static let shared = LuskoRulerHotkeyDriver()

    /// Hot key ids are per-process; 3100-3102 are Float's, 10-80, 200+ and 1700+
    /// upstream's.
    private let hotkey = QuickToolHotkey(id: 3200)
    private var capturing = false

    /// True when the last `sync` could not register the combination (another app
    /// has it). The settings page says so.
    private(set) var registrationFailed = false

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoRulerHotkeyDriver.shared.perform() } }
    }

    func sync(active: Bool) {
        let on = active && LuskoRulerDefaults.hotkeyEnabled()
        registrationFailed = !hotkey.sync(enabled: on,
                                          shortcut: LuskoRulerDefaults.hotkey(),
                                          storageKey: LuskoRulerDefaults.hotkeyShortcutKey)
    }

    func perform() {
        guard LuskoCapturePlusService.shared.isInstalled, !capturing else { return }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            return
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main,
              screen.displayID != 0 else {
            QuickToolHUD.show(icon: "ruler", message: LuskoRulerStrings.captureFailed)
            return
        }
        let displayID = screen.displayID
        let scale = screen.backingScaleFactor
        capturing = true
        Task { @MainActor [weak self] in
            // Our own windows are left out, so a second press does not measure
            // the first inspector.
            let image = await ScreenshotCaptureEngine.captureDisplay(
                displayID, includePointer: false, hideVorssaintWindows: true, protectedWindowIDs: [])
            self?.capturing = false
            guard let image else {
                QuickToolHUD.show(icon: "ruler", message: LuskoRulerStrings.captureFailed)
                return
            }
            LuskoInspectorWindowController.open(image: image, scale: scale, startWithRuler: true)
        }
    }
}
