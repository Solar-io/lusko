// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI as a Lusko feature: its descriptor, its persisted preferences and its shortcut's default. TEST-LINKED (Foundation and Carbon key
// codes only). Ships UNINSTALLED: it reads selected text in other apps, which is asked for by a person who chose the feature. Every key is
// registered (`registered`), so it travels with SettingsBackup. The shortcut switch is the feature's one enable key.

import Carbon.HIToolbox
import Foundation

enum LuskoAskAIFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "askAI",
        group: .tools,
        symbolName: "text.bubble",
        title: LuskoAskAIStrings.en.title,
        summary: LuskoAskAIStrings.en.summary,
        enabledKeys: [LuskoAskAIDefaults.hotkeyEnabledKey],
        // Accessibility reads the selection and does the Replace. Nothing else is asked for.
        permissions: [.accessibility],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "askAI",
        panelSectionID: nil,
        isInstanced: false)
}

enum LuskoAskAIDefaults {
    static let hotkeyEnabledKey = "mixer.askAI.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.askAI.hotkey"
    /// The language Translate last used, as a code from `LuskoAskAIPolicy.languages`; "" is Lusko's own language.
    static let languageKey = "mixer.askAI.language"

    static let allKeys = [hotkeyEnabledKey, hotkeyShortcutKey, languageKey]

    /// The name Lusko gives this shortcut when it names a conflict (`LuskoShortcutOwners`).
    static let shortcutOwnerTitle = "Ask AI"

    /// Control-Option-Command-A. No Lusko default uses it.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_A), modifiers: [.control, .option, .command])

    static var registered: [String: Any] {
        [hotkeyEnabledKey: true,
         hotkeyShortcutKey: defaultHotkey.storageValue,
         languageKey: ""]
    }

    static func hotkeyEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hotkeyEnabledKey) as? Bool ?? true
    }

    static func hotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }

    /// The language Translate starts with: the last one chosen, else German in a German app and English otherwise.
    static func translationLanguage(german: Bool, defaults: UserDefaults = .standard) -> String {
        let stored = defaults.string(forKey: languageKey) ?? ""
        if LuskoAskAIPolicy.languages.contains(where: { $0.code == stored }) { return stored }
        return german ? "de" : "en"
    }
}
