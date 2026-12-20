// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Float as a Lusko feature (docs/lusko/WPF-FLOAT.md §3, §5).
//
// Becoming a feature costs: the `float` case appended to `AppFeature`, one line
// in `LuskoRegistry.all`, and these files. The doc's third upstream touch (a
// `FeatureRuntime.bindings` arm) is NOT needed in this tree:
// `LuskoRegistry.bindings` is built from `all` and merged into upstream's
// dictionary, so the `sync()` witness in `Live/LuskoFloatService.swift` is the
// binding. Uninstalling still tears every stream down through it.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test
// binary links. The `sync()` witness lives in `Live/`, which is app-only.
//
// `isInstanced` is false on purpose. In this tree "instanced" means one MENU BAR
// ITEM per row (`LuskoFeatureInstance.wantsStatusItem`); floats are panels and
// own no status item. The per-window instance concept lives in
// `LuskoFloatRecord` and `LuskoFloatService`.

import Foundation

/// UserDefaults keys the feature owns. Namespaced away from upstream's.
enum LuskoFloatKeys {
    static let prefix = "mixer.float"

    /// The feature's one enable key. Because it is listed in the descriptor,
    /// upstream's Permissions tab lists Float as a Screen Recording user only
    /// while it is on, which keeps upstream's FeatureCatalogTests (the set of
    /// on-demand Screen Recording users) passing with no upstream edit.
    /// Upstream's install path switches it on at first install.
    static let enabled = "\(prefix).enabled"

    /// Bundle ids of credential-holding apps the user has allowed (§4.7).
    static let allowedSensitiveApps = "\(prefix).allowedSensitiveApps"

    /// Allow floating windows on a display that is mirroring (§4.7).
    static let allowMirroring = "\(prefix).allowMirroring"

    /// The switch for the three global hotkeys. Off until the user turns it on.
    static let hotkeysEnabled = "\(prefix).hotkeysEnabled"

    /// Minutes a NEW float lives before it is released; 0 is off.
    static let defaultUnpinMinutes = "\(prefix).defaultUnpinMinutes"
}

enum LuskoFloatFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "float",
        group: .windowsDock,
        symbolName: "pip",
        title: LuskoFloatStrings.title,
        summary: LuskoFloatStrings.summary,
        enabledKeys: [LuskoFloatKeys.enabled],
        // Screen Recording is mandatory; Accessibility is optional and asked
        // lazily by "Raise source" only, so it is not declared here.
        permissions: [.screenRecording],
        // Live streams run on a timer-less callback but only while a float is
        // showing something that changes.
        energy: .periodic,
        // Ships UNINSTALLED (owner decision Q1, 2026-10-11): the Screen
        // Recording ask should be made by a person who chose the feature.
        availableByDefault: false,
        settingsPageID: "float",
        panelSectionID: "float",
        isInstanced: false)
}
