// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions. The three Float hotkeys as `GlobalShortcutRole`s.
//
// PURE and TEST-LINKED. Upstream's `GlobalShortcutRole` has a handful of
// exhaustive switches; every arm Float adds there is ONE line that delegates
// here (each marked `LUSKO:`), so the facts live in a file of ours and a rebase
// only has to keep a few one-liners.
//
// OFF BY DEFAULT. The shortcuts have a default combination (a role must), but
// nothing is registered until the user turns on "Global hotkeys" on the Float
// page: `LuskoFloatKeys.hotkeysEnabled` is false in `defaults` below, and the
// Float feature itself ships uninstalled. The chosen combinations use the
// control-option-command layer upstream reserves for its own shortcuts, on keys
// no other role or window-layout action uses (F, X, and shift-X).

import Carbon.HIToolbox
import Foundation

enum LuskoFloatHotkeyAction: CaseIterable, Sendable {
    case pin
    case release
    case releaseAll
}

enum LuskoFloatHotkeys {
    static func action(for role: GlobalShortcutRole) -> LuskoFloatHotkeyAction? {
        switch role {
        case .floatPin: return .pin
        case .floatRelease: return .release
        case .floatReleaseAll: return .releaseAll
        default: return nil
        }
    }

    static func role(for action: LuskoFloatHotkeyAction) -> GlobalShortcutRole {
        switch action {
        case .pin: return .floatPin
        case .release: return .floatRelease
        case .releaseAll: return .floatReleaseAll
        }
    }

    static func storageKey(for role: GlobalShortcutRole) -> String {
        switch action(for: role) {
        case .pin?: return "\(LuskoFloatKeys.prefix).hotkey.pin"
        case .release?: return "\(LuskoFloatKeys.prefix).hotkey.release"
        case .releaseAll?, nil: return "\(LuskoFloatKeys.prefix).hotkey.releaseAll"
        }
    }

    static func defaultShortcut(for role: GlobalShortcutRole) -> GlobalShortcut {
        switch action(for: role) {
        case .pin?:
            return GlobalShortcut(keyCode: Int64(kVK_ANSI_F), modifiers: [.control, .option, .command])
        case .release?:
            return GlobalShortcut(keyCode: Int64(kVK_ANSI_X), modifiers: [.control, .option, .command])
        case .releaseAll?, nil:
            return GlobalShortcut(keyCode: Int64(kVK_ANSI_X),
                                  modifiers: [.control, .option, .shift, .command])
        }
    }

    static func title(for role: GlobalShortcutRole) -> String {
        switch action(for: role) {
        case .pin?: return LuskoFloatStrings.hotkeyPin
        case .release?: return LuskoFloatStrings.hotkeyRelease
        case .releaseAll?, nil: return LuskoFloatStrings.hotkeyReleaseAll
        }
    }

    /// All three follow the one switch plus the feature's own enable key, so a
    /// switched-off or uninstalled Float registers nothing.
    static var requiredEnableKeys: [String] {
        [LuskoFloatKeys.hotkeysEnabled, LuskoFloatKeys.enabled]
    }

    /// Merged into `Defaults.registeredDefaults` (one marked line there), so
    /// upstream's "every role ships a registered default" check sees them.
    static var defaults: [String: Any] {
        var values: [String: Any] = [LuskoFloatKeys.hotkeysEnabled: false,
                                     LuskoFloatKeys.defaultUnpinMinutes: 0]
        for action in LuskoFloatHotkeyAction.allCases {
            let role = role(for: action)
            values[storageKey(for: role)] = defaultShortcut(for: role).storageValue
        }
        return values
    }
}
