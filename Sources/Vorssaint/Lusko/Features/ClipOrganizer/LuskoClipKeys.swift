// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §10.3). The chord table: which key is which `LuskoClipCommand`. Pure, so a test can press every
// chord of §10.3 and the window only forwards what this returns. TEST-LINKED.
//
// Upstream's chords are kept wherever one exists (`ClipboardHistoryNavigation`, `ClipboardHistoryEscape`, `ClipboardHistoryBatch`,
// `ClipboardHistoryPreview`), so the window feels the same. Every other key returns nil and goes to the search field: "just type".

import AppKit
import Carbon.HIToolbox

struct LuskoClipKeyPress: Equatable {
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags
    /// `charactersIgnoringModifiers`, lower case.
    var key: String?
}

enum LuskoClipKeys {
    /// What the keys' meaning depends on.
    struct Context: Equatable {
        var batchCount = 0
        var queryIsEmpty = true
        var selectionIsVisible = false
        /// The pointer is over a row. Space previews that row, as it does in Finder, so no arrow key is needed first.
        var pointerIsOverRow = false
        /// A Space card is open. Space closes it whatever the pointer or the selection are doing, so a card can always be dismissed.
        var cardIsOpen = false
        var pickerOpen = false
        var formOpen = false
        /// How many tiles a row of the Media or Colors grid holds, 0 for a list. In a grid ↑ ↓ move by a row, and ← → by a tile while the search is empty.
        var gridColumns = 0
        /// How many stops Tab walks: the columns on screen and Collections.
        var columnCount = 1
        /// Where the highlighted tile sits in its row of the focused grid (R7), so ← and → can cross to the next column at its edge.
        var gridEdge: LuskoClipGridEdge = []
    }

    static func command(_ press: LuskoClipKeyPress, _ context: Context) -> LuskoClipCommand? {
        let mods = press.modifiers.intersection([.command, .option, .control, .shift])
        let code = Int(press.keyCode)
        if code == kVK_Escape { return .escape }
        // A form owns its keys (Return saves, Tab moves between its fields); only Esc leaves it.
        if context.formOpen { return nil }
        let tilesMove = context.gridColumns > 0 && context.queryIsEmpty
        // A grid walks its tiles with ← and →, and crosses to the neighbouring column from the tile at its edge (R7).
        if context.columnCount > 1, tilesMove, mods.isEmpty {
            if code == kVK_LeftArrow, context.gridEdge.contains(.leading) { return .previousColumn }
            if code == kVK_RightArrow, context.gridEdge.contains(.trailing) { return .nextColumn }
        }
        // ← and → cross to the neighbouring column while the search is empty (a grid walks its tiles instead, and the caret keeps them otherwise).
        if context.columnCount > 1, context.gridColumns == 0, context.queryIsEmpty, mods.isEmpty {
            if code == kVK_LeftArrow { return .previousColumn }
            if code == kVK_RightArrow { return .nextColumn }
        }
        if let step = ClipboardHistoryNavigation.step(keyCode: press.keyCode, modifiers: mods, key: press.key, layout: tilesMove ? .cards : .list) {
            let sideways = code == kVK_LeftArrow || code == kVK_RightArrow
            return .move(context.gridColumns > 1 && !sideways ? step * context.gridColumns : step)
        }
        let command = mods == [.command], option = mods == [.option]
        switch code {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if mods.isEmpty { return .activate(plain: false) }
            if option { return .activate(plain: true) }
            if mods == [.shift] { return .copyOnly }
            if command { return .toggleSelected }
            return nil
        case kVK_Tab:
            if context.pickerOpen { return nil }
            if mods.isEmpty { return .nextColumn }
            if mods == [.shift] { return .previousColumn }
            return nil
        case kVK_Space:
            return mods.isEmpty && ClipboardHistoryPreview.handlesSpace(selectionIsVisible: context.selectionIsVisible || context.pointerIsOverRow || context.cardIsOpen, hasModifiers: false) ? .preview : nil
        case kVK_Delete, kVK_ForwardDelete:
            if option { return .delete }
            if mods == [.option, .command] { return .clear }
            if mods == [.option, .shift] { return .clearColumn }
            if command, ClipboardHistoryBatch.listOwnsDeleteShortcut(batchCount: context.batchCount) { return .delete }
            return nil
        default:
            break
        }
        guard let key = press.key, key.count == 1 else { return nil }
        // The panel's chords (R7). ⌥ with a letter types a character on some layouts (⌥L is @ on a German one), so these take ⌘ as well.
        if mods == [.command, .option] {
            switch key {
            case "l": return .labelPin
            case "h": return .toggleHistoryColumn
            case "g": return .toggleGrid
            case "p": return .keepPanelOpen
            default: break
            }
        }
        if option {
            if key == "p" { return .pin }
            // A digit with no column behind it is still the window's: the model ignores it, where passing it on would type "§" or "¶" into the search field.
            if let n = Int(key), (1...9).contains(n) { return .jumpColumn(n <= min(context.columnCount, 8) ? n : 99) }
            return nil
        }
        if command {
            if let n = Int(key), (1...9).contains(n) { return .pasteNth(n) }
            switch key {
            case "l": return .focusCollections
            case "s": return .fileSelection
            case "n": return .newSnippet
            case "o": return .addItems
            case "e": return .edit
            case "a": return ClipboardHistoryBatch.listOwnsSelectAllShortcut(batchCount: context.batchCount, queryIsEmpty: context.queryIsEmpty) ? .selectAll : nil
            case "c": return ClipboardHistoryBatch.listOwnsCopyShortcut(batchCount: context.batchCount) ? .copyOnly : nil
            // The highlighted row's menu. The filing picker holds the keys while it is up.
            case "k": return context.pickerOpen ? nil : .itemMenu
            default: return nil
            }
        }
        return nil
    }

    /// Whether a command is the window's to take, given what holds the keyboard. A composing input method always wins (Return confirms its candidate, Esc drops it),
    /// and a multi-line editor keeps its editing keys; Esc still leaves it. The search field is a field editor, so it leaves every chord to the window.
    static func claims(_ command: LuskoClipCommand, composing: Bool, isFieldEditor: Bool, isEditable: Bool) -> Bool {
        if composing { return false }
        return !ClipboardHistoryFocus.textViewOwnsKeys(isComposing: false, isFieldEditor: isFieldEditor, isEditable: isEditable) || command == .escape
    }
}
