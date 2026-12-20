// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4 (matrix row A3). The "capture window" hotkey's persisted
// settings. TEST-LINKED: Foundation and Carbon key codes only. Same arrangement
// as the ruler hotkey (`LuskoRulerDefaults`): our own UserDefaults keys, off by
// default, a default combination no role uses.

import Carbon.HIToolbox
import Foundation

enum LuskoCaptureDefaults {
    static let windowHotkeyEnabledKey = "mixer.capturePlus.windowHotkeyEnabled"
    static let windowHotkeyShortcutKey = "mixer.capturePlus.windowHotkey"

    /// Control-Option-Shift-Command-W.
    static let defaultWindowHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_W),
                                                    modifiers: [.control, .option, .shift, .command])

    static func windowHotkeyEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: windowHotkeyEnabledKey)
    }

    /// The recorded shortcut, or the default when none is saved or it will not parse.
    static func windowHotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: windowHotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) }
            ?? defaultWindowHotkey
    }

    /// Whether the hotkey should be registered: Capture+ installed AND the user
    /// turned it on. Pure so a test can pin both halves.
    static func windowHotkeyActive(installed: Bool, enabled: Bool) -> Bool { installed && enabled }
}
