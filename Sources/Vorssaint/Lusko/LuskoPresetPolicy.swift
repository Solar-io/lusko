// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WHAT A FEATURES-HUB PRESET MAY DO TO A LUSKO FEATURE: NOTHING.
//
// Upstream's presets are a SHAPE — `FeatureRuntime.apply(_:)` hands
// `preset.features` to `replaceAvailable(with:enabling:)`, which installs every
// case in the set and UNINSTALLS every case outside it. A preset is a fixed
// list written in `Core/FeaturePresets.swift`, and it cannot name a Lusko
// feature, so before this policy existed one press of Essential took every
// Lusko feature out of the app: its hub row went, its Settings page left the
// sidebar, and its services tore down. That is upstream deciding our features
// are not installed, which is not a decision a preset gets to make.
//
// THE OTHER HALF, WHICH IS EASY TO GET BACKWARDS: this does NOT pin our
// features on. The user's own per-feature hub toggle goes through
// `FeatureRuntime.setAvailable(_:_:)`, which this file does not touch at all —
// a Lusko feature installs and uninstalls by hand exactly like an upstream one.
// What a preset does is COPY WHATEVER THE USER ALREADY CHOSE, in both
// directions: installed stays installed, uninstalled stays uninstalled.
//
// Not covered, deliberately: the hub's install-all / uninstall-all buttons
// (`setAllAvailable`). Those name no shape — they are an unambiguous "every
// feature", our features included — so they are left alone and behave for a
// Lusko feature exactly as they do for an upstream one.

import Foundation

enum LuskoPresetPolicy {
    /// Every `AppFeature` case `LuskoRegistry` claims.
    ///
    /// Built from the registry rather than written out again, so a feature
    /// appended to `LuskoRegistry.all` is covered by this policy on the same
    /// line that registers it.
    static func registeredFeatures() -> Set<AppFeature> {
        var features: Set<AppFeature> = []
        for id in LuskoRegistry.claimedIDs {
            guard let feature = AppFeature(rawValue: id) else { continue }
            features.insert(feature)
        }
        return features
    }

    /// The set a preset press actually installs.
    ///
    /// It is the preset's own set for every upstream feature — so a preset
    /// still does its whole job — with each Lusko feature forced to the value
    /// it ALREADY has in `defaults`. `replaceAvailable` writes
    /// `selected.contains(feature)` to every case's availability key, so a
    /// Lusko feature being in this set exactly when it is currently available
    /// is what makes the write a no-op for it.
    ///
    /// Removing as well as inserting matters: insertion alone would leave a
    /// Lusko feature the user uninstalled to be silently reinstalled by the
    /// next preset press, which is the same disrespect in the other direction.
    static func selection(for presetFeatures: Set<AppFeature>,
                          in defaults: UserDefaults = .standard) -> Set<AppFeature> {
        var selected = presetFeatures
        for feature in registeredFeatures() {
            if feature.isAvailable(in: defaults) {
                selected.insert(feature)
            } else {
                selected.remove(feature)
            }
        }
        return selected
    }
}
