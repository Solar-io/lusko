// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R12 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R12, G07, G08, G15). What the search band's ⋯ holds. TEST-LINKED, so a test can hold the list;
// `Surface/LuskoClipSearchBand.swift` only draws it, with the same system menu a row uses.
//
//   * EVERYTHING THE OLD TOOLBAR AND ITS `+` DID IS REACHABLE FROM HERE: Add Items, New Snippet in a collection, New Collection, Organize Recent Items, Clear, Settings and
//     Close. Search has the band, Preview has Space, ⌥ and the row's menu, and Keep open moved here from the strip, beside the pin glyph (§3.8).
//   * THE STRIP'S KEY HINTS MOVED HERE (G08). A chord stands beside each action that has one, and Keyboard Shortcuts lists the ones a row answers to.
//   * A CLEAR NAMES WHAT IT WILL TAKE. A list narrowed by a search or a collection shows a part of what a column clear would delete, so it offers none. Clear History always stays.

import Foundation

enum LuskoClipPanelMenu {
    enum Entry: Equatable {
        case organizeRecent(running: Bool)
        case addItems, newSnippet, newCollection
        case keepOpen(on: Bool)
        /// Hide or Show History, in Column View.
        case toggleHistory(showing: Bool)
        case clearColumn(LuskoClipBrowserColumn)
        case clearHistory
        case shortcuts
        case settings
        case close
        case separator
    }

    /// What the menu's shape depends on.
    struct Facts: Equatable {
        var collectionOpen = false
        var aiOffered = false
        var aiRunning = false
        var keepOpen = false
        /// Whether History is on screen, or nil where the panel is not in Column View or has no History to hide.
        var historyShowing: Bool?
        /// The list a Clear would empty on its own, when that is not History.
        var clearable: LuskoClipBrowserColumn?
    }

    static func entries(_ facts: Facts) -> [Entry] {
        var out: [Entry] = []
        if facts.aiOffered { out += [.organizeRecent(running: facts.aiRunning), .separator] }
        out.append(.addItems)
        if facts.collectionOpen { out.append(.newSnippet) }
        out += [.newCollection, .separator, .keepOpen(on: facts.keepOpen)]
        if let showing = facts.historyShowing { out.append(.toggleHistory(showing: showing)) }
        out.append(.separator)
        if let column = facts.clearable { out.append(.clearColumn(column)) }
        return out + [.clearHistory, .separator, .shortcuts, .settings, .close]
    }
}

extension LuskoClipBrowserModel {
    /// The list a column Clear would empty: the focused one, while it shows all it holds. In a search or a collection it shows a part of that, and a Clear beside it would read as
    /// "delete what I see". History's own Clear is the whole store's (§3.4).
    var clearableColumn: LuskoClipBrowserColumn? {
        guard source == .history, query.isEmpty, focus == .list else { return nil }
        return focusedColumn
    }
}

// The menu's words, in the title case of a macOS menu, as the row's menu has them.
extension LuskoClipStrings {
    static let menuOrganizeRecent = "Organize Recent Items"
    static let menuAddItems = "Add Items…"
    static let menuNewSnippet = "New Snippet"
    static let menuNewCollection = "New Collection"
    static let menuKeepPanelOpen = "Keep Panel Open"
    static func menuClearColumn(_ title: String) -> String { "Clear \(title)…" }
    static let menuClearHistory = "Clear History…"
    static let menuKeyboardShortcuts = "Keyboard Shortcuts"
    static let menuAllShortcuts = "All Shortcuts…"
    static let menuSettings = "Organizer Settings…"
    static let menuClosePanel = "Close Panel"
    /// The header's Clear, which is one word on hover.
    static func clearColumnHelp(_ title: String) -> String { "Clear \(title)" }
}
