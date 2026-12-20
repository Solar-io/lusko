// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Camera & Mic, as a Lusko feature (docs/lusko/WPE-CAMERA-MIC.md §4.1).
//
// Becoming a feature costs the three things WPA-ADAPTER §2.2 names: the
// `cameraMic` case appended to `AppFeature` (U1, an in-place edit of a line that
// is already ours), one appended line in `LuskoRegistry.all`, and these files.
//
// THIS FILE IS TEST-LINKED (build.sh's `Features/*/*.swift`, U2), so it may name
// only what the test binary links. The `sync()` witness that attaches the live
// IOKit / CoreAudio adapters belongs in `Live/LuskoCameraMicLive.swift`, which
// is app-only; until that exists the protocol's no-op default applies, which is
// exactly right for a feature whose surfaces still say "coming soon".

import Foundation

enum LuskoCameraMicFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "cameraMic",
        group: .tools,
        symbolName: "web.camera.fill",
        title: LuskoCameraMicStrings.title,
        summary: LuskoCameraMicStrings.summary,
        // Owner question Q6, option (c), confirmed 2026-10-10: the camera
        // and microphone permissions sit behind ONE enable key. Upstream's
        // `AppFeature.activeFeatures(using:)` counts a feature with enable keys
        // as a permission user only while one of them is on, so Camera & Mic
        // is listed as a camera / microphone user only while its capture
        // functions (Fix my color, the meter, the mic check) are switched on —
        // and upstream's FeatureCatalogTests "the camera preview is the only
        // on-demand camera user" / "the recorder uses microphone access only
        // when that optional source is on" (:1471-1476) keep passing with no
        // upstream edit. With `enabledKeys: []` they fail (§11 Q6). UVC
        // re-apply needs no TCC grant and does not depend on this key.
        enabledKeys: [LuskoCameraMicKeys.captureEnabled],
        permissions: [.camera, .microphone],
        // At rest the feature owns notification registrations and nothing else.
        energy: .idle,
        // Ships UNINSTALLED. The owner opts in from the hub.
        availableByDefault: false,
        // MUST equal the feature id. `LuskoRegistry.settingsView(pageID:)`
        // resolves a page id through `splitPageID`, which treats it as a feature
        // id (WPD-GUI-EVIDENCE §2(a)).
        settingsPageID: "cameraMic",
        // One "Camera & Mic" panel section (owner decision Q5, 2026-10-10).
        panelSectionID: "cameraMic",
        isInstanced: false)
}
