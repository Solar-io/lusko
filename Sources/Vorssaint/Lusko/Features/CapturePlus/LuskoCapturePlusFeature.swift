// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G. Capture+ as a Lusko feature (docs/lusko/WPG-SHOTTR.md §4.1, §6).
//
// Becoming a feature costs: the `capturePlus` case appended to `AppFeature`
// (U1, an in-place edit of the line that is already ours), one line in
// `LuskoRegistry.all` (U2), and these files. The doc's third upstream touch
// (U3, a `FeatureRuntime.bindings` arm) is NOT needed in this tree:
// `LuskoRegistry.bindings` is built from `all` and merged into upstream's
// dictionary, so the `sync()` witness in `Live/LuskoCapturePlusService.swift`
// is the binding. Uninstalling still reaches it, which is what puts upstream's
// share switches back.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test
// binary links. `Live/` and `Surface/` are app-only.
//
// No panel section (`panelSectionID: nil`): in G0/G1 there is nothing to show
// in the menu panel. A later slice that has something (the inspector entry)
// adds one and the matching `LuskoPanelSurface` conformance.

import Foundation

/// UserDefaults keys the feature owns. Namespaced away from upstream's.
enum LuskoCapturePlusKeys {
    static let prefix = "mixer.capturePlus"
}

enum LuskoCapturePlusFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "capturePlus",
        group: .tools,
        symbolName: "camera.viewfinder",
        title: LuskoCapturePlusStrings.title,
        summary: LuskoCapturePlusStrings.summary,
        // G0/G1 declare no enable key and no permission: the feature adds a
        // destination menu to screenshot surfaces upstream already owns and
        // asks for nothing the screenshot feature does not already ask for.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        // Ships UNINSTALLED. The owner opts in from the hub.
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "capturePlus",
        panelSectionID: nil,
        isInstanced: false)
}

/// The questions upstream's own views ask Capture+. Kept to one place so the
/// two settings edits (U6) are each a single `if`.
enum LuskoCapturePlus {
    /// True while Capture+ is installed and the owner has not turned the hiding
    /// off. Upstream's two share toggles are not drawn while this is true, and
    /// `LuskoShareGate` keeps both switches off.
    static var hidesUpstreamShare: Bool {
        hides(installed: AppFeature.capturePlus.isAvailable,
              config: LuskoCapturePlusConfig(document: LuskoConfigStore.shared.document))
    }

    /// The decision itself, on plain values so a test can pin it.
    static func hides(installed: Bool, config: LuskoCapturePlusConfig) -> Bool {
        installed && config.hideUpstreamShare
    }
}
