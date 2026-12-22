// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Filer as a Lusko feature. The descriptor keeps the id `folderRules` from when this was the rules engine, so an install's place
// in the hub and the panel survives (docs/lusko/WPN-FILER-REBUILD.md §4.1). The runtime (`sync()`) and the panel and settings
// surfaces live with Filer (`Filer/Live/FilerService.swift`, `Filer/Surface/FilerSurface.swift`).
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary links.
//
// The enable key is the master switch. It is separate from the hub install flag so a person can
// leave Filer installed (its page and panel section visible) and still stop all watching.

import Foundation

enum LuskoRulesFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "folderRules",
        group: .clipboardFiles,
        symbolName: "folder.badge.gearshape",
        title: "Filer",
        summary: "Sorts and renames the files in folders you choose. You write the rules and an overall prompt; the AI reads each file, including what is inside it, and proposes where it goes and what it is called. Every proposal is a preview you approve unless you switch Auto on for that folder, every run can be undone, and nothing is ever deleted; the Trash is as far as it goes. This is Organizer, which Filer holds; its AI part stays off until you turn it on and choose a provider.",
        enabledKeys: [LuskoRulesDefaults.enabledKey],
        // Folders such as Downloads, Desktop and Documents ask on first use. Nothing is read
        // until a folder is chosen.
        permissions: [.filesAndFolders],
        // Event driven (FSEvents); nothing polls.
        energy: .idle,
        // Ships UNINSTALLED: a feature that moves files should be chosen by the person it moves them for.
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "folderRules",
        panelSectionID: "folderRules",
        isInstanced: false)
}

enum LuskoRulesDefaults {
    /// Master switch. On by default so installing the feature is enough.
    static let enabledKey = "mixer.rules.enabled"
    /// Post a notification when a live rule acted.
    static let notifyKey = "mixer.rules.notify"

    static let allKeys = [enabledKey, notifyKey]

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`).
    static var registered: [String: Any] {
        [enabledKey: true, notifyKey: true]
    }
}
