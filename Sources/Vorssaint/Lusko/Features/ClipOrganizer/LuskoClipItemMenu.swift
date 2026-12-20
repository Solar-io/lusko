// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R8 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8, §3.10, G32, S11). What a row's menu holds, the same from ⋯, a right-click and ⌘K. TEST-LINKED, so a test can
// hold the list; `Surface/LuskoClipColumnList.swift` only draws it.
//
//   * EVERY BUTTON OF THE OLD PREVIEW PANE IS HERE, because a pointer cannot reach a card that goes when it leaves the row: Paste, Plain text, Copy, Pin, Add to Collection, Delete,
//     and Never Send to AI. The menu adds Accept and Dismiss for a waiting proposal, which `LuskoClipProposalMark` makes possible by carrying the proposal's id.
//   * WHAT DOES NOT APPLY IS NOT SHOWN. A row with no other version has no second paste, and a label is only for a pin, because it goes when the pin goes (§3.6).
//   * A BATCH GETS THE ACTIONS THAT ACT ON A BATCH, and none that are about one row.

import AppKit

/// A waiting proposal, as a row knows it: where it would go, for the caption, and which proposal, for Accept and Dismiss.
struct LuskoClipProposalMark: Equatable, Sendable {
    var id: String
    var name: String
}

enum LuskoClipItemMenu {
    enum Entry: Equatable {
        case paste
        case pasteBatch(Int)
        /// The row's other version: its text without the stored formatting.
        case pastePlain
        /// The link as it was copied, trackers included.
        case pasteOriginal
        case copy
        case preview
        case acceptProposal(id: String, name: String)
        case dismissProposal(id: String)
        case pin, unpin
        case addLabel, editLabel
        case addToCollection
        case moveToColumn
        /// A colour in another format (R10, G46): `index` is its place in the enabled list, which is its key, and `text` is what it would paste.
        case pasteColor(index: Int, family: LuskoClipColorFamily, text: String)
        case customizeFormats
        /// A Code row the person says is writing: it moves to Text and stays (R11, G50).
        case treatAsText
        case edit
        case suggest
        case neverSendToAI(on: Bool)
        case delete, removeFromCollection
        case separator
    }

    /// What the menu's shape depends on.
    struct Facts: Equatable {
        var row: LuskoClipRow
        var inCollection = false
        /// How many rows the menu acts on: the batch when the row is in one, otherwise 1.
        var batchCount = 1
        var aiOffered = false
        var aiNever = false
        var proposal: LuskoClipProposalMark?
        /// Pasting a link sends the cleaned address, so the original is the other version.
        var cleaning = false
        /// The enabled colour formats in order (`LuskoClipColorFormats.enabled`). Only a colour row's menu uses them.
        var colorFormats: [LuskoClipColorFamily] = []
    }

    static func entries(_ facts: Facts) -> [Entry] {
        let row = facts.row
        let pinned = row.pinnedAt != nil
        let text = row.kind == .text
        var out: [Entry] = []
        if facts.batchCount > 1 {
            out += [.pasteBatch(facts.batchCount), .copy, .separator, pinned ? .unpin : .pin, .addToCollection, .moveToColumn]
            if facts.aiOffered, text { out.append(.suggest) }
        } else {
            out.append(.paste)
            if row.hasRich {
                out.append(.pastePlain)
            } else if facts.cleaning, row.column == LuskoClipColumn.link.rawValue {
                out.append(.pasteOriginal)
            }
            out += [.copy, .preview, .separator]
            // A colour offers itself in each enabled format, computed from the text as it is now; a row filed under Colors that is not one has nothing to convert.
            if row.column == LuskoClipColumn.color.rawValue, text, let color = LuskoClipColorParser.parse(row.preview) {
                for (index, found) in LuskoClipColorConvert.rows(color, formats: facts.colorFormats).enumerated() { out.append(.pasteColor(index: index, family: found.family, text: found.text)) }
                out += [.customizeFormats, .separator]
            }
            if let proposal = facts.proposal { out += [.acceptProposal(id: proposal.id, name: proposal.name), .dismissProposal(id: proposal.id), .separator] }
            out.append(pinned ? .unpin : .pin)
            if pinned { out.append(row.pinLabel == nil ? .addLabel : .editLabel) }
            out += [.addToCollection, .moveToColumn]
            if row.column == LuskoClipColumn.code.rawValue { out.append(.treatAsText) }
            if facts.inCollection { out.append(.edit) }
            if facts.aiOffered, text { out += [.suggest, .neverSendToAI(on: facts.aiNever)] }
        }
        return out + [.separator, facts.inCollection ? .removeFromCollection : .delete]
    }
}

extension LuskoClipBrowserModel {
    /// Whether the row is kept from the AI, without reading its body: the flag is all a menu needs.
    func aiNever(_ id: String) -> Bool { store.aiNever(id: id) }

    /// The menu's Preview: the card this row would get from Space, whatever the selection was doing.
    func openCard(on id: String, in column: LuskoClipBrowserColumn) {
        prepareAction(on: id, in: column)
        showCard(LuskoClipPreviewTarget(id: id, column: column, trigger: .keyboard))
    }
}

// The menu's words, in the title case of a macOS menu.
extension LuskoClipStrings {
    static let menuPastePlain = "Paste as Plain Text"
    static let menuPasteOriginal = "Paste Original Link"
    static let menuAddToCollection = "Add to Collection…"
    static let menuMoveToColumn = "Move to Column"
    static let menuRemoveFromCollection = "Remove from Collection"
    static let menuSuggest = "Suggest a Collection"
    static let menuNeverSendToAI = "Never Send to AI"
    static let menuDismissProposal = "Dismiss Proposal"
    static func menuAcceptProposal(_ name: String) -> String { "Accept → \(name)" }
    static let detailFolder = "Folder"
    static let detailProposed = "Proposed"
    static let detailAI = "AI"
    static let detailAINever = "Never sent"
}
