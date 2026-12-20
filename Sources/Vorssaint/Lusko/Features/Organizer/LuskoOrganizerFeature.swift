// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What is left of Organizer's own settings: the preference keys (the global shortcut among them) and where its old state sits. It was
// an AI file renamer and sorter, then part of Filer; Filer's engine replaced its runtime (docs/lusko/WPN-FILER-REBUILD.md Slice 12).
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary links.

import Carbon.HIToolbox
import Foundation

enum LuskoOrganizerDefaults {
    /// Master switch. On by default so installing the feature is enough.
    static let enabledKey = "mixer.organizer.enabled"
    /// Post a notification when files are ready to review or a batch finished.
    static let notifyKey = "mixer.organizer.notify"
    /// Hide the page entry and keep only the menu bar tool (the Settings page stays reachable).
    static let menuBarOnlyKey = "mixer.organizer.menuBarOnly"

    /// A menu bar icon of its own (Open Organizer, Ready to review, Pause). Off until the person turns it on.
    static let menuBarItemKey = "mixer.organizer.menuBarItem"
    /// A global shortcut that opens the Organizer window. Off until the person turns it on.
    static let hotkeyEnabledKey = "mixer.organizer.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.organizer.hotkey"

    /// Control-Option-Shift-Command-O: all four modifiers, the same shape as the Measure and Capture+ shortcuts.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_O), modifiers: [.control, .option, .shift, .command])

    static let allKeys = [enabledKey, notifyKey, menuBarOnlyKey, menuBarItemKey, hotkeyEnabledKey, hotkeyShortcutKey]

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`).
    static var registered: [String: Any] {
        [enabledKey: true, notifyKey: true, menuBarOnlyKey: false, menuBarItemKey: false, hotkeyEnabledKey: false,
         hotkeyShortcutKey: defaultHotkey.storageValue]
    }

    static func hotkeyEnabled(defaults: UserDefaults = .standard) -> Bool { (defaults.object(forKey: hotkeyEnabledKey) as? Bool) ?? false }

    /// The recorded shortcut, or the default when none is saved or it will not parse.
    static func hotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }
}
