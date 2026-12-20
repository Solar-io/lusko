// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-D. The SwiftUI half of a Lusko panel section, and the routing upstream's
// `MenuPanelView` calls into.
//
// WHY THIS IS A SECOND PROTOCOL rather than two more members on
// `LuskoFeatureKind` — the same reason `LuskoSettingsSurface` is:
// `LuskoFeatureKind` is compiled into the TEST binary, and a protocol carrying
// `-> AnyView` would drag SwiftUI, then every feature's view, then WebKit into
// a target that is supposed to answer questions about a descriptor without an
// application. So the DATA half is `Lusko/LuskoPanelSections.swift` and the
// SURFACE half is here, in `Lusko/Bridge/`, which `build.sh`'s `TEST_SOURCES`
// deliberately excludes.
//
// The cost of splitting is that a missing conformance is not as obviously
// wrong as a returned `nil`. It is paid back the same way: the descriptor's
// `panelSectionID` is a CLAIM, this file is the only thing that can satisfy
// it, and `--config-validate` compares the two in the real binary.
//
// THE SECTION CHROME IS NOT THE FEATURE'S JOB. A feature returns a BODY; this
// file wraps it in upstream's own `PanelSection`, which is what carries the
// collapsible header, the persisted collapsed state and the drag behaviour
// every other section in the panel has. A feature that built its own header
// would look right and behave differently, and nothing would catch it.

import SwiftUI

/// Implemented by a Lusko feature that contributes a menu panel section.
protocol LuskoPanelSurface {
    /// The section's CONTENT, without a header. `panelSectionID` is the
    /// feature's own name for the section, so a feature contributing more than
    /// one can tell them apart.
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView
}

extension LuskoRegistry {
    /// The feature that draws a section, if it really draws one.
    static func panelSurface(forID id: String) -> (any LuskoPanelSurface.Type)? {
        kind(forID: id) as? any LuskoPanelSurface.Type
    }

    /// Does the bridge really have a section view for this feature? The
    /// question `LuskoPanelIntegrity` asks, answered only where SwiftUI is
    /// linked.
    static func providesPanelSurface(_ id: String) -> Bool {
        panelSurface(forID: id) != nil
    }

    /// A `PanelSectionID` raw value → the section, wrapped in upstream's
    /// chrome.
    ///
    /// Returning a VISIBLE failure rather than `EmptyView` is deliberate, and
    /// it is the same call `settingsView(pageID:)` makes. An empty tab is the
    /// exact shape of "shipped and dead": the tab is there, the click works,
    /// and nothing happens. If this ever renders, it must be obvious in a
    /// screenshot.
    @MainActor
    @ViewBuilder
    static func panelView(sectionID: String, collapsible: Bool) -> some View {
        if let section = LuskoPanelSections.section(forSectionID: sectionID),
           let surface = panelSurface(forID: section.featureID),
           let panelID = PanelSectionID(rawValue: sectionID) {
            PanelSection(panelID, title: section.title, collapsible: collapsible) {
                surface.panelBody(panelSectionID: section.panelSectionID)
            }
        } else {
            LuskoMissingPanelSectionView(sectionID: sectionID)
        }
    }
}

/// What a panel section with no surface renders. See `panelView(sectionID:collapsible:)`.
struct LuskoMissingPanelSectionView: View {
    let sectionID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("This Lusko panel section has no view", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.red)
            Text("""
                The section id is "\(sectionID)". A feature declared it in its \
                descriptor's panelSectionID, but nothing in Lusko's panel bridge \
                answers for it. This is a bug in Lusko, not in your configuration. \
                `--config-validate` reports it too.
                """)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
