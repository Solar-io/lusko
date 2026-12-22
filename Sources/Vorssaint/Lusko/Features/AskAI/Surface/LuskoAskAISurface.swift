// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The `LuskoSettingsSurface` conformance for Ask AI, and its one settings page: the shortcut, the model line (with its button to AI
// Models, where agreement is given) and the Translate language. APP-ONLY. Lusko's usual Form look, as Dictation's page has.

import SwiftUI

extension LuskoAskAIFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoAskAISettingsPage())
    }
}

struct LuskoAskAISettingsPage: View {
    @AppStorage(LuskoAskAIDefaults.hotkeyEnabledKey) private var enabled = true
    @AppStorage(LuskoAskAIDefaults.hotkeyShortcutKey) private var shortcutRaw = LuskoAskAIDefaults.defaultHotkey.storageValue
    @AppStorage(LuskoAskAIDefaults.languageKey) private var language = ""
    @State private var conflict: String?

    private let words = LuskoAskAIStrings.current

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words.enabledToggle)
                        Text(words.enabledDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Spacer()
                    ShortcutRecorderButton(
                        shortcut: GlobalShortcut(storageValue: shortcutRaw) ?? LuskoAskAIDefaults.defaultHotkey,
                        isEnabled: enabled,
                        waitingTitle: L10n.shared.s.shortcutPressKeys,
                        allowsModifierKey: false,
                        invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                        captureAction: save)
                        .frame(width: 140)
                    Button(words.shortcutReset) {
                        shortcutRaw = LuskoAskAIDefaults.defaultHotkey.storageValue
                        conflict = nil
                    }
                }
                if let conflict {
                    Text(conflict).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text(words.shortcutHeader)
            }

            Section {
                LuskoAIModelLineView(tool: .askAI, identifier: "askAI.model")
            } header: {
                Text(words.modelHeader)
            }

            Section {
                Picker(words.translateLanguage, selection: $language) {
                    ForEach(LuskoAskAIPolicy.languages, id: \.code) { item in
                        Text(words.languageName(item.code)).tag(item.code)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func save(_ shortcut: GlobalShortcut) {
        if GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) != nil
            || (LuskoShortcutOwners.holder(of: shortcut).map { $0 != LuskoAskAIDefaults.shortcutOwnerTitle } ?? false) {
            conflict = words.shortcutConflict
            return
        }
        conflict = nil
        shortcutRaw = shortcut.storageValue
    }
}
