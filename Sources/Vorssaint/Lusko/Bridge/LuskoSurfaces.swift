// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The SwiftUI half of a Lusko feature, and the routing upstream's Settings
// window calls into.
//
// WHY THIS IS A SECOND PROTOCOL rather than two more members on
// `LuskoFeatureKind`:
//
// `LuskoFeatureKind` is compiled into the TEST binary, which links a small,
// explicit subset of upstream's sources (`build.sh`'s `TEST_SOURCES`). A
// protocol carrying `-> AnyView` would drag SwiftUI, and then every feature's
// view, and then WebKit, into a test target that is supposed to be able to
// answer questions about a descriptor without an application. So the DATA half
// is pure and the SURFACE half lives here.
//
// The cost of splitting is the one the plan named: a missing conformance is
// not as obviously wrong as a returned `nil`. That cost is paid back in
// `LuskoRegistryIntegrity`: the descriptor's `settingsPageID` is a CLAIM, this
// file is the only thing that can satisfy it, and `--config-validate` compares
// the two in the real binary. A feature that declares a page it does not have
// fails loudly — which is strictly stronger than a nil nobody checks.

import SwiftUI

/// Implemented by a Lusko feature that has a Settings page.
protocol LuskoSettingsSurface {
    /// The page body. `instanceID` is `LuskoFeatureInstance.soleID` for a
    /// single-instance feature, and the record's own id for an instanced one.
    @MainActor
    static func settingsView(instanceID: String) -> AnyView
}

extension LuskoRegistry {
    /// Every registered feature that actually provides a Settings view.
    static func settingsSurface(forID id: String) -> (any LuskoSettingsSurface.Type)? {
        kind(forID: id) as? any LuskoSettingsSurface.Type
    }

    /// Does the bridge really have a view for this feature? The question
    /// `LuskoRegistryIntegrity` asks, answered only where SwiftUI is linked.
    /// Asked by PAGE id, because that is what Settings opens: a feature whose
    /// page id differs from its id (`luskoConfig` / `config`) must resolve.
    static func providesSettingsSurface(_ pageID: String) -> Bool {
        guard let resolved = resolveSettingsPage(pageID) else { return false }
        return settingsSurface(forID: resolved.featureID) != nil
    }

    /// `SettingsPage.mixer(pageID)` → a view.
    ///
    /// Returning a VISIBLE failure rather than `EmptyView` is deliberate. An
    /// empty detail pane is the exact shape of "shipped and dead": the row is
    /// there, the click works, and nothing happens. If this ever renders, it
    /// must be obvious in a screenshot.
    @MainActor
    @ViewBuilder
    static func settingsView(pageID: String) -> some View {
        if let resolved = resolveSettingsPage(pageID),
           let surface = settingsSurface(forID: resolved.featureID) {
            surface.settingsView(instanceID: resolved.instance)
        } else {
            LuskoMissingSurfaceView(pageID: pageID)
        }
    }
}

/// What a page with no surface renders. See `settingsView(pageID:)`.
struct LuskoMissingSurfaceView: View {
    let pageID: String

    var body: some View {
        Form {
            Section {
                Label("This Lusko page has no view", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text("""
                    The page id is "\(pageID)". A feature declared it in its \
                    descriptor's settingsPageID, but nothing in Lusko's surface \
                    bridge answers for it. This is a bug in Lusko, not in your \
                    configuration. `--config-validate` reports it too.
                    """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.mixer)
    }
}
