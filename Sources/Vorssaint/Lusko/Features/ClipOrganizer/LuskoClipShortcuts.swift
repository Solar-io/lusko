// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R13 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R13, G61, gaps file §4.7). The list of the panel's keys that Settings shows and the ⋯ menu shortens. TEST-LINKED.
//
// A line is not a description of a chord. It IS one: a press and the command it must give, so a test puts every line through `LuskoClipKeys.command`, and what a line shows is worked
// out from the same press. The list cannot promise a key the panel does not answer. The window's keys stay fixed (S21), so nothing here records one.

import AppKit
import Carbon.HIToolbox

enum LuskoClipShortcuts {
    struct Line: Equatable {
        var title: String
        var press: LuskoClipKeyPress
        var command: LuskoClipCommand
        /// Where one line stands for several keys, the words for all of them.
        var shownAs: String?
        /// In the ⋯ menu's short list as well.
        var isHint = false
    }

    struct Group: Equatable {
        var title: String
        var lines: [Line]
    }

    private static func line(_ title: String, _ code: Int, _ modifiers: NSEvent.ModifierFlags = [], key: String? = nil, gives command: LuskoClipCommand, shownAs: String? = nil,
                             hint: Bool = false) -> Line {
        Line(title: title, press: LuskoClipKeyPress(keyCode: UInt16(code), modifiers: modifiers, key: key), command: command, shownAs: shownAs, isHint: hint)
    }

    static let groups: [Group] = [
        Group(title: "Paste", lines: [
            line("Paste", kVK_Return, gives: .activate(plain: false), hint: true),
            line("Paste plain text, or the original link", kVK_Return, .option, gives: .activate(plain: true), hint: true),
            line("Copy without pasting", kVK_Return, .shift, gives: .copyOnly, hint: true),
            line("Paste the Nth item of the list", kVK_ANSI_1, .command, key: "1", gives: .pasteNth(1), shownAs: "⌘1 to ⌘9"),
        ]),
        Group(title: "Move", lines: [
            line("Up and down a list", kVK_DownArrow, gives: .move(1), shownAs: "↑ ↓"),
            line("Next and previous column", kVK_Tab, gives: .nextColumn, shownAs: "⇥  ⇧⇥  ← →"),
            line("Jump to a column", kVK_ANSI_1, .option, key: "1", gives: .jumpColumn(1), shownAs: "⌥1 to ⌥8"),
            line("Go to Collections", kVK_ANSI_L, .command, key: "l", gives: .focusCollections),
        ]),
        Group(title: "Items", lines: [
            line("Item menu", kVK_ANSI_K, .command, key: "k", gives: .itemMenu, hint: true),
            line("Preview", kVK_Space, gives: .preview, hint: true),
            line("Pin", kVK_ANSI_P, .option, key: "p", gives: .pin, hint: true),
            line("Label a pin", kVK_ANSI_L, [.command, .option], key: "l", gives: .labelPin),
            line("Add to a collection", kVK_ANSI_S, .command, key: "s", gives: .fileSelection, hint: true),
            line("Edit", kVK_ANSI_E, .command, key: "e", gives: .edit),
            line("Select one more", kVK_Return, .command, gives: .toggleSelected),
            line("Select all", kVK_ANSI_A, .command, key: "a", gives: .selectAll),
            line("Delete", kVK_Delete, .option, gives: .delete),
        ]),
        Group(title: "Panel", lines: [
            line("New snippet, in a collection", kVK_ANSI_N, .command, key: "n", gives: .newSnippet),
            line("Add items", kVK_ANSI_O, .command, key: "o", gives: .addItems),
            line("Show or hide History", kVK_ANSI_H, [.command, .option], key: "h", gives: .toggleHistoryColumn),
            line("List or grid", kVK_ANSI_G, [.command, .option], key: "g", gives: .toggleGrid),
            line("Keep the panel open", kVK_ANSI_P, [.command, .option], key: "p", gives: .keepPanelOpen),
            line("Clear the column", kVK_Delete, [.option, .shift], gives: .clearColumn),
            line("Clear history", kVK_Delete, [.command, .option], gives: .clear),
            line("Back out, then close", kVK_Escape, gives: .escape),
        ]),
    ]

    static var lines: [Line] { groups.flatMap(\.lines) }
    static var hints: [Line] { lines.filter(\.isHint) }

    /// What the key table asks of the moment a line is read in: a panel with a few columns, a selection showing, and nothing typed.
    static let context = LuskoClipKeys.Context(selectionIsVisible: true, columnCount: 4)

    /// A press as the menu bar writes it: ⌃⌥⇧⌘, then the key. Worked out from the press, so the words cannot leave the key behind.
    static func glyphs(_ press: LuskoClipKeyPress) -> String {
        var text = ""
        if press.modifiers.contains(.control) { text += "⌃" }
        if press.modifiers.contains(.option) { text += "⌥" }
        if press.modifiers.contains(.shift) { text += "⇧" }
        if press.modifiers.contains(.command) { text += "⌘" }
        return text + key(press)
    }

    private static func key(_ press: LuskoClipKeyPress) -> String {
        switch Int(press.keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "Space"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "Esc"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: return press.key?.uppercased() ?? ""
        }
    }

    static func shown(_ line: Line) -> String { line.shownAs ?? glyphs(line.press) }
}
