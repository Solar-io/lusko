// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's press-and-hold hotkey. APP-ONLY. Same mechanism as Measure's and Float's (`QuickToolHotkey`, a Carbon hot
// key: no Input Monitoring or Accessibility grant), plus its key-up. Not a `GlobalShortcutRole`, so no marked line in
// upstream's exhaustive switches; the settings row checks the other roles itself.
//
// Nothing is registered unless Dictation is installed AND its hotkey switch is on. `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoDictationHotkeyDriver {
    static let shared = LuskoDictationHotkeyDriver()

    /// Hot key ids are per-process; 3600 is Dictation's (Organizer 3400, Writer 3500-3503).
    private let hotkey = QuickToolHotkey(id: 3600)

    /// True when the last `sync` could not register the combination (another app has it).
    private(set) var registrationFailed = false

    /// The same hotkey when it is a lone modifier (right Command...): a Carbon hot key cannot be one, so this watches the
    /// key itself. At most one of the two is live at a time.
    private let modifierMonitor = LuskoModifierKeyMonitor()

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoDictationService.shared.hotkeyPressed() } }
        hotkey.onRelease = { MainActor.assumeIsolated { LuskoDictationService.shared.hotkeyReleased() } }
        modifierMonitor.onPress = { LuskoDictationService.shared.hotkeyPressed() }
        modifierMonitor.onRelease = { LuskoDictationService.shared.hotkeyReleased() }
        modifierMonitor.onCancel = { LuskoDictationService.shared.hotkeyCancelled() }
        modifierMonitor.onTap = { LuskoDictationService.shared.hotkeyTapped() }
    }

    func sync(active: Bool) {
        let on = active && LuskoDictationDefaults.hotkeyEnabled()
        let shortcut = LuskoDictationDefaults.hotkey()
        if let key = shortcut.modifierKey {
            hotkey.unregister()
            modifierMonitor.configure(key: on ? key : nil)
            registrationFailed = false
            return
        }
        modifierMonitor.configure(key: nil)
        registrationFailed = !hotkey.sync(enabled: on,
                                          shortcut: shortcut,
                                          storageKey: LuskoDictationDefaults.hotkeyShortcutKey)
    }
}
