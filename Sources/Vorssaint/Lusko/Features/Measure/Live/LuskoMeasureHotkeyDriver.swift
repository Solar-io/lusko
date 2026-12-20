// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1. The Measure hotkey (docs/lusko/MEASURE.md §3.1). APP-ONLY.
//
// Same mechanism as the Capture+ ruler's and Float's (`QuickToolHotkey`, a Carbon
// hot key: no Input Monitoring or Accessibility grant). It is NOT a
// `GlobalShortcutRole`, because a role costs a marked line in each of upstream's
// exhaustive switches; the settings row checks the other roles itself
// (`GlobalShortcutRole.conflict`).
//
// Nothing is registered unless Measure is installed AND its hotkey switch is on.
// `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoMeasureHotkeyDriver {
    static let shared = LuskoMeasureHotkeyDriver()

    /// Hot key ids are per-process; 3100-3102 are Float's, 3200 the Capture+
    /// ruler's, 3300 is Measure's, 10-80, 200+ and 1700+ upstream's.
    private let hotkey = QuickToolHotkey(id: 3300)

    /// True when the last `sync` could not register the combination (another app
    /// has it). The settings page says so.
    private(set) var registrationFailed = false

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoMeasureService.shared.toggle() } }
    }

    func sync(active: Bool) {
        let on = active && LuskoMeasureDefaults.hotkeyEnabled()
        registrationFailed = !hotkey.sync(enabled: on,
                                          shortcut: LuskoMeasureDefaults.hotkey(),
                                          storageKey: LuskoMeasureDefaults.hotkeyShortcutKey)
    }
}
