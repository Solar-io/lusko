// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1. Measure as a Lusko feature (docs/lusko/MEASURE.md §3).
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary
// links. The `sync()` witness lives in `Live/LuskoMeasureService.swift` and the
// settings page in `Surface/`, both app-only.
//
// The enable key is the hotkey switch. Listing it matters twice: upstream's
// Permissions tab then names Measure as a Screen Recording user only while it is
// installed AND its hotkey is on (the same shape as Float's), and a clean
// install turns it on at first install.

import Foundation

enum LuskoMeasureFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "measure",
        group: .tools,
        symbolName: "ruler",
        title: LuskoMeasureStrings.title,
        summary: LuskoMeasureStrings.summary,
        enabledKeys: [LuskoMeasureDefaults.hotkeyEnabledKey],
        // Screen Recording is how the screen is photographed. Asked lazily, by
        // the first press of the hotkey, never at install.
        permissions: [.screenRecording],
        energy: .idle,
        // Ships UNINSTALLED: the Screen Recording ask should be made by a person
        // who chose the feature.
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "measure",
        // The menu panel section (and so the free menu bar tool): "Measure screen" and units.
        panelSectionID: "measure",
        isInstanced: false)
}
