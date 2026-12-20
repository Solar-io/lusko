// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R3 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.3, gaps file §4.3). Which of the panel's three arrangements a width gets: side-by-side
// columns, one list under tabs, or the compact mixed list. A pure function of the width, the columns present, the person's lock and their History toggle,
// so a test can hold every threshold and the window only draws the answer. TEST-LINKED.
//
//   * COLUMNS need 760 and 150 points for every column. Collections is a permanent column of 168 and takes its share first.
//   * HISTORY FOLDS FIRST. When the columns would fall under 150 with History showing, History hides itself and the header glyph restores it, overriding the
//     fold until the next resize (`historyShown`).
//   * TABS from 320, or when the columns still do not fit. COMPACT under 320.

import Foundation

/// The person's Appearance lock (Automatic, Columns, Tabs, Compact).
enum LuskoClipViewLock: String, Equatable, Sendable {
    case automatic, columns, tabs, compact
}

enum LuskoClipPanelLayout: Equatable, Sendable {
    /// `visible` are the lists drawn, History first when it is drawn. `historyFolded` says History was present and made way.
    case columns(visible: [LuskoClipBrowserColumn], historyFolded: Bool)
    case tabs
    case compact

    /// The least width a column is given before the layout gives up on columns.
    static let minimumColumnWidth = 150.0
    /// The permanent Collections column.
    static let collectionsWidth = 168.0
    /// Below this the panel is the compact list.
    static let compactBelow = 320.0
    /// Below this the panel cannot hold columns at all.
    static let columnsFrom = 760.0

    /// `present` are the columns that have rows, History first (`LuskoClipBrowserModel.visibleColumns`). `historyShown` is the person's own toggle: true
    /// keeps History even where it would fold, false hides it, nil follows the width.
    static func make(width: Double, present: [LuskoClipBrowserColumn], lock: LuskoClipViewLock = .automatic, historyShown: Bool? = nil) -> LuskoClipPanelLayout {
        switch lock {
        case .compact: return .compact
        case .tabs: return .tabs
        case .columns: return .columns(visible: present.filter { $0 != .history || historyShown != false }, historyFolded: false)
        case .automatic: break
        }
        if width < compactBelow { return .compact }
        if width < columnsFrom { return .tabs }
        let types = present.filter { $0 != .history }
        let hasHistory = present.contains(.history)
        // With nothing at all there is one empty state, not a layout (§4.6).
        if present.isEmpty { return .columns(visible: [], historyFolded: false) }
        let room = width - collectionsWidth
        func fits(_ count: Int) -> Bool { count > 0 && room / Double(count) >= minimumColumnWidth }
        if historyShown == false {
            return fits(types.count) || types.isEmpty ? .columns(visible: types, historyFolded: hasHistory) : .tabs
        }
        if fits(types.count + (hasHistory ? 1 : 0)) { return .columns(visible: present, historyFolded: false) }
        if historyShown == true, fits(types.count) { return .columns(visible: present, historyFolded: false) }
        if hasHistory, fits(types.count) { return .columns(visible: types, historyFolded: true) }
        return .tabs
    }
}
