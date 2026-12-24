// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Which Lusko feature holds a global shortcut. The features that are not upstream `GlobalShortcutRole`s (Strike, Organizer,
// Capture+, Ruler, Measure, Dictation) keep their own preference keys, so `GlobalShortcutRole.conflict` cannot see them. This
// list is the one place that names them, so a message can say "Strike" instead of "another app" and a test can prove the
// shipped defaults never collide. Tests: ./build.sh --test-suite=lusko-shortcut-defaults.

import Foundation

struct LuskoShortcutOwner {
    let title: String
    /// The switch that turns the feature's shortcut on.
    let enabledKey: String
    let storageKey: String
    let defaultShortcut: GlobalShortcut
    /// For a shortcut that is on by default: the install flag without which it holds nothing.
    var installedKey: String? = nil
}

enum LuskoShortcutOwners {
    static let all: [LuskoShortcutOwner] = [
        LuskoShortcutOwner(title: LuskoMeetingDefaults.shortcutOwnerTitle, enabledKey: LuskoMeetingDefaults.hotkeyEnabledKey,
                           storageKey: LuskoMeetingDefaults.hotkeyShortcutKey, defaultShortcut: LuskoMeetingDefaults.defaultHotkey),
        LuskoShortcutOwner(title: "Strike (fix)", enabledKey: LuskoWriterDefaults.enabledKey,
                           storageKey: LuskoWriterDefaults.hotkeyKey, defaultShortcut: LuskoWriterDefaults.defaultHotkey),
        LuskoShortcutOwner(title: "Strike (rewrite)", enabledKey: LuskoWriterDefaults.enabledKey,
                           storageKey: LuskoWriterDefaults.rewriteHotkeyKey, defaultShortcut: LuskoWriterDefaults.defaultRewriteHotkey),
        LuskoShortcutOwner(title: "Organizer", enabledKey: LuskoOrganizerDefaults.hotkeyEnabledKey,
                           storageKey: LuskoOrganizerDefaults.hotkeyShortcutKey, defaultShortcut: LuskoOrganizerDefaults.defaultHotkey),
        LuskoShortcutOwner(title: "Capture+ window capture", enabledKey: LuskoCaptureDefaults.windowHotkeyEnabledKey,
                           storageKey: LuskoCaptureDefaults.windowHotkeyShortcutKey, defaultShortcut: LuskoCaptureDefaults.defaultWindowHotkey),
        LuskoShortcutOwner(title: "Ruler", enabledKey: LuskoRulerDefaults.hotkeyEnabledKey,
                           storageKey: LuskoRulerDefaults.hotkeyShortcutKey, defaultShortcut: LuskoRulerDefaults.defaultHotkey),
        LuskoShortcutOwner(title: "Measure", enabledKey: LuskoMeasureDefaults.hotkeyEnabledKey,
                           storageKey: LuskoMeasureDefaults.hotkeyShortcutKey, defaultShortcut: LuskoMeasureDefaults.defaultHotkey),
        LuskoShortcutOwner(title: "Dictation", enabledKey: LuskoDictationDefaults.hotkeyEnabledKey,
                           storageKey: LuskoDictationDefaults.hotkeyShortcutKey, defaultShortcut: LuskoDictationDefaults.defaultHotkey),
        LuskoShortcutOwner(title: LuskoAskAIDefaults.shortcutOwnerTitle, enabledKey: LuskoAskAIDefaults.hotkeyEnabledKey,
                           storageKey: LuskoAskAIDefaults.hotkeyShortcutKey, defaultShortcut: LuskoAskAIDefaults.defaultHotkey),
        LuskoShortcutOwner(title: LuskoTimeZonesDefaults.shortcutOwnerTitle, enabledKey: LuskoTimeZonesDefaults.hotkeyEnabledKey,
                           storageKey: LuskoTimeZonesDefaults.hotkeyShortcutKey, defaultShortcut: LuskoTimeZonesDefaults.defaultHotkey),
        LuskoShortcutOwner(title: LuskoShareShieldDefaults.shortcutOwnerTitle, enabledKey: LuskoShareShieldDefaults.hotkeyEnabledKey,
                           storageKey: LuskoShareShieldDefaults.hotkeyShortcutKey, defaultShortcut: LuskoShareShieldDefaults.defaultHotkey,
                           installedKey: AppFeature.shareShield.availabilityKey),
    ]

    /// The title of the Lusko feature that currently holds `shortcut` (its saved value, or its default when nothing is saved, with the
    /// feature's shortcut switched on), or nil.
    /// Desk setups keeps one shortcut per saved setup, in its file, not one preference key.
    static func holder(of shortcut: GlobalShortcut, defaults: UserDefaults = .standard,
                       deskSetups: [LuskoDeskSetup] = LuskoDeskSetupsStore().load()) -> String? {
        if defaults.bool(forKey: AppFeature.deskSetups.availabilityKey),
           let setup = LuskoDeskSetupsStore.holder(of: shortcut, in: deskSetups) {
            return "\(LuskoDeskSetupsFeature.descriptor.title) (\(setup.name))"
        }
        return all.first { owner in
            guard defaults.bool(forKey: owner.enabledKey),
                  owner.installedKey.map({ defaults.bool(forKey: $0) }) ?? true else { return false }
            let saved = defaults.string(forKey: owner.storageKey).flatMap { GlobalShortcut(storageValue: $0) }
            return (saved ?? owner.defaultShortcut) == shortcut
        }?.title
    }
}
