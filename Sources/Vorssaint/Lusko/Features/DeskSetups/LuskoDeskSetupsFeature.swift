// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Desk setups: save which windows go where across the monitors and bring them back with a shortcut
// (docs/plans/ROADMAP-2026-12.md, section 1). The descriptor and the persisted names.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`). The `sync()` witness lives in `Live/`, the surfaces in `Surface/`.

import Carbon.HIToolbox
import Foundation

enum LuskoDeskSetupsFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "deskSetups",
        group: .windowsDock,
        symbolName: "macwindow.on.rectangle",
        title: "Desk setups",
        summary: "Saves which windows go where across your monitors, and brings it all back with one shortcut.",
        // No switch of its own: installing it is turning it on.
        enabledKeys: [],
        permissions: [.accessibility],
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "deskSetups",
        panelSectionID: "deskSetups",
        isInstanced: false)
}

enum LuskoDeskSetupsDefaults {
    static let openClosedAppsKey = "mixer.deskSetups.openClosedApps"
    static let openClosedAppsDefault = true

    static var registered: [String: Any] { [openClosedAppsKey: openClosedAppsDefault] }

    static func openClosedApps(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: openClosedAppsKey) as? Bool) ?? openClosedAppsDefault
    }

    /// Nine setups at most: one hot key id each (`QuickToolHotkey` 3700 to 3708).
    static let maximumSetups = 9
    static let firstHotkeyID: UInt32 = 3700
    /// The first setup saved gets this one; the others start without a shortcut.
    static let firstShortcut = GlobalShortcut(keyCode: Int64(kVK_ANSI_B), modifiers: [.control, .option, .command])

    /// The name the system-shortcut take-over knows a slot's hot key by.
    static func shortcutClaimKey(slot: Int) -> String { "mixer.deskSetups.shortcut.\(slot)" }
}
