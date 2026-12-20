// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. Cloud Mount as a Lusko feature (docs/lusko/WPH-CLOUD-MOUNT.md
// §7.1). Ships UNINSTALLED. The owner opts in from the hub, like Capture+.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob): names only what the test
// binary links. `Live/` and `Surface/` are app-only.
//
// `settingsPageID` and `panelSectionID` are CLAIMS (H5). `Surface/LuskoCloudMountSurface.swift`
// makes both good (`LuskoSettingsSurface`, `LuskoPanelSurface`); `--config-validate`
// fails in the real app if either conformance goes missing. The page id equals the
// feature id, the rule `LuskoCameraMicFeature` set.
//
// `sync()` is the witness in `Live/LuskoCloudMountService.swift` (H2), which the test
// binary does not link. It starts NOTHING: installed, it only adopts a leftover rcd;
// uninstalled, it stops one. The daemon starts when H3/H4 ask for it (§6.2).

import Foundation

enum LuskoCloudMountFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "cloudMount",
        group: .tools,
        symbolName: "externaldrive.connected.to.line.below",
        title: LuskoCloudMountStrings.title,
        summary: LuskoCloudMountStrings.summary,
        // No enable key and no permission of its own. Mounting is an explicit user action.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        // Ships UNINSTALLED. The owner opts in from the hub.
        availableByDefault: false,
        settingsPageID: "cloudMount",
        panelSectionID: "cloudMount",
        isInstanced: false)
}
