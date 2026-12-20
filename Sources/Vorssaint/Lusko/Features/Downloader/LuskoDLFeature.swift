// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slices D1 + D2. The Downloader as a Lusko feature (docs/lusko/WPI-DOWNLOADER.md §3.1).
// Ships UNINSTALLED: the owner opts in from the hub, like Cloud Mount.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob): names only what the test binary links.
// `Live/` and `Surface/` are app-only.
//
// `settingsPageID` and `panelSectionID` are CLAIMS (D3). `Surface/LuskoDLSurface.swift` makes both
// good (`LuskoSettingsSurface`, `LuskoPanelSurface`); `--config-validate` fails in the real app if
// either conformance goes missing.
//
// `sync()` is the witness in `Live/LuskoDLService.swift`, which the test binary does not link.

import Foundation

enum LuskoDLFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "downloader",
        group: .tools,
        symbolName: "arrow.down.circle",
        title: LuskoDLStrings.title,
        summary: LuskoDLStrings.summary,
        // No enable key and no permission of its own. A download is an explicit user action.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "downloader",
        panelSectionID: "downloader",
        isInstanced: false)
}
