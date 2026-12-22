// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One settings page per tool. Upstream draws the tools of a page (the eight
// quick tools, the ten mouse tools) as one long page and scrolls to the one
// that was clicked; Lusko's lazy form cannot scroll to a section it has not
// built yet, so several of them landed on their neighbour. These pages now
// draw only the tool they were opened for, as Energy does.
// Tests: ./build.sh --test-suite=lusko-nav.

import Foundation

enum LuskoToolPage {
    /// The pages that hold several tools and draw one of them at a time.
    static let pages: [SettingsPage] = [.quickTools, .clipboard, .cutPaste, .mouse, .dock, .windowLayout]

    /// The tool a page is open for, nil for the whole page. The page's own
    /// title in a search result names no tool, so it opens the one whose name
    /// the page carries; "Mouse" is nobody's, and keeps its overview.
    static func focus(_ destination: FeatureSettingsDestination,
                      isAvailable: (AppFeature) -> Bool = { $0.isAvailable }) -> SettingsSectionAnchor? {
        if let anchor = destination.sectionAnchor { return anchor }
        let named: AppFeature?
        switch destination.page {
        case .quickTools: named = .quickLauncher
        case .clipboard: named = .clipboardHistory
        case .cutPaste: named = .finderCutPaste
        case .dock: named = .dockPreview
        default: named = nil
        }
        return named.flatMap { isAvailable($0) ? $0.settingsDestination.sectionAnchor : nil }
    }

    /// Whether a page open for `focus` draws this tool. No focus draws them
    /// all, except on the window layout page: that is Window layout's own page,
    /// and Maximize only shares it.
    static func shows(_ feature: AppFeature, focus: SettingsSectionAnchor?) -> Bool {
        let own = feature.settingsDestination
        if focus == nil, own.page != .windowLayout { return true }
        return own.sectionAnchor == focus
    }
}
