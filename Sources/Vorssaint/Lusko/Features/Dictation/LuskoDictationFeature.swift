// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation as a Lusko feature. TEST-LINKED: names only what the test binary links. The `sync()` witness lives in
// `Live/LuskoDictationService.swift` and the settings page in `Surface/`, both app-only.
//
// The enable key is the hotkey switch (so Permissions names Dictation only while it is installed and on). Ships
// UNINSTALLED: the microphone ask should be made by a person who chose the feature.

import Foundation

enum LuskoDictationFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "dictation",
        group: .tools,
        symbolName: "mic.fill",
        title: LuskoDictationStrings.title,
        summary: LuskoDictationStrings.summary,
        enabledKeys: [LuskoDictationDefaults.hotkeyEnabledKey],
        // The microphone to listen, Accessibility to paste into other apps. Both asked lazily.
        permissions: [.microphone, .accessibility],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "dictation",
        panelSectionID: nil,
        isInstanced: false)
}
