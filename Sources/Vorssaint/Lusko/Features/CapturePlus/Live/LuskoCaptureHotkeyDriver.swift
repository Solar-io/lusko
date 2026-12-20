// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4 (matrix row A3). The "capture a window" hotkey: the frontmost
// window, through Lusko's ordinary capture route (so the person's own default
// action applies). APP-ONLY.
//
// Same mechanism as the ruler hotkey: a Carbon hot key through `QuickToolHotkey`
// (no Input Monitoring or Accessibility grant), not a `GlobalShortcutRole`. Off
// by default; nothing is registered unless Capture+ is installed AND the user
// turned it on. This is the person pressing a key, not a script, so it is not
// behind the scripting switch.
//
// The doc's "reverse scrolling" hotkey is not here: reverse scrolling is slice
// G7, and a hotkey for a mode that does not exist would be a dead key.

import AppKit

@MainActor
final class LuskoCaptureHotkeyDriver {
    static let shared = LuskoCaptureHotkeyDriver()

    /// 3200 is the ruler's; 3100-3102 are Float's.
    private let hotkey = QuickToolHotkey(id: 3201)

    /// True when the last `sync` could not register the combination.
    private(set) var registrationFailed = false

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoCaptureAutomation.shared.captureFrontmostWindowFromHotkey() } }
    }

    func sync(active: Bool) {
        let on = LuskoCaptureDefaults.windowHotkeyActive(installed: active,
                                                         enabled: LuskoCaptureDefaults.windowHotkeyEnabled())
        registrationFailed = !hotkey.sync(enabled: on,
                                          shortcut: LuskoCaptureDefaults.windowHotkey(),
                                          storageKey: LuskoCaptureDefaults.windowHotkeyShortcutKey)
    }
}
