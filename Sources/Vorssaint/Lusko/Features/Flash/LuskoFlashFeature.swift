// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. Flash as a Lusko feature (docs/plans/LUSKO_FLASH_DESIGN.md §5). Ships
// UNINSTALLED: the owner opts in from the hub, like Cloud Mount.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob): names only what the test binary links.
// `Live/` and `Surface/` are app-only. `settingsPageID` is a CLAIM that
// `Surface/LuskoFlashSurface.swift` makes good (`LuskoSettingsSurface`); `--config-validate` in
// the real app fails if the conformance goes missing. v1 has no panel section: the flow lives
// on its Settings page.

import Foundation

enum LuskoFlashFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "flash",
        group: .tools,
        symbolName: "externaldrive.badge.plus",
        title: LuskoFlashStrings.title,
        summary: LuskoFlashStrings.summary,
        // No enable key and no permission of its own. Writing a drive is an explicit user action
        // that asks for the administrator password every time.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "flash",
        panelSectionID: nil,
        isInstanced: false)
}
