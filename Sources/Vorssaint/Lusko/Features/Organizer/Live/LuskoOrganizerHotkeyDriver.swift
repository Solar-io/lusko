// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.6 (PLAN §8: "opened from ... a hotkey"). The global shortcut that opens the Organizer window. APP-ONLY.
//
// The same mechanism as Measure's, Float's and Capture+'s (`QuickToolHotkey`, a Carbon hot key: no Input Monitoring or
// Accessibility grant). It is not a `GlobalShortcutRole` (a role costs a marked line in each of upstream's exhaustive
// switches); the settings row checks the other roles itself. Nothing is registered unless Organizer is installed AND the
// person turned the shortcut on (it is OFF by default). `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoOrganizerHotkeyDriver {
    static let shared = LuskoOrganizerHotkeyDriver()

    /// Hot key ids are per-process; 3100-3102 are Float's, 3200-3201 Capture+'s, 3300 Measure's, 3400 is Organizer's, and
    /// 10-80, 200+ and 1700+ are upstream's.
    private let hotkey = QuickToolHotkey(id: 3400)

    /// True when the last `sync` could not register the combination (another app has it). The settings page says so.
    private(set) var registrationFailed = false

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { FilerFeature.openWindow() } }
    }

    func sync(active: Bool) {
        let on = active && LuskoOrganizerDefaults.hotkeyEnabled()
        registrationFailed = !hotkey.sync(enabled: on, shortcut: LuskoOrganizerDefaults.hotkey(),
                                          storageKey: LuskoOrganizerDefaults.hotkeyShortcutKey)
        if registrationFailed { LuskoAppLog.shared.addOnce("filer", "The Organizer shortcut could not be registered; another app may have it.") }
    }
}
