// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §4.1 layer 1, §5.5). PURE and TEST-LINKED: Foundation only.
//
// A key plan is the minimal SUFFIX edit between the text the shadow buffer holds and the fixed text:
// `deleteCount` backspaces, then `insert` typed. It is counted in Characters (grapheme clusters) because that
// is what one Backspace removes, and it never splits one. `inverse` is the plan that undoes it (§5.5).

import Foundation

struct LuskoWriterKeyPlan: Equatable {
    /// Backspaces to send.
    let deleteCount: Int
    /// The text those backspaces remove (what the shadow holds at the end), kept so the plan can be checked
    /// against the buffer, and so the inverse can type it back.
    let removed: String
    /// The text typed after the backspaces.
    let insert: String
    /// WPW-7 delta (spec 2.2), Charm's `delete=6 type=6 keep=1 typedAhead=1`: of the characters this plan deletes and retypes,
    /// how many are the boundary characters kept as they were, and how many are letters the person typed ahead of the fix.
    /// Both are 0 for a plan that is just a suffix edit.
    var keep = 0
    var typedAhead = 0

    /// Characters typed (the `type` of Charm's four numbers).
    var typeCount: Int { insert.count }

    var isNoOp: Bool { deleteCount == 0 && insert.isEmpty }

    /// Key-downs the typed path posts: one per backspace and one per chunk of the text (`TextSnippetService.postExpansion`
    /// sends at most 20 UTF-16 units per event and never splits a surrogate pair). The hold waits for the tap to see this many
    /// (I-K). An upper bound when the poster trims the backspaces for an inline completion; the wait is bounded either way.
    var keyDownCount: Int {
        let units = Array(insert.utf16)
        var chunks = 0
        var index = 0
        while index < units.count {
            var end = min(index + 20, units.count)
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            index = end
            chunks += 1
        }
        return deleteCount + chunks
    }

    /// The plan that restores the text this one replaced.
    var inverse: LuskoWriterKeyPlan {
        LuskoWriterKeyPlan(deleteCount: insert.count, removed: insert, insert: removed)
    }

    /// The text after the plan, or nil if `text` does not end with what the plan deletes.
    func applied(to text: String) -> String? {
        guard LuskoWriterKeyPlanner.sameScalars(String(text.suffix(deleteCount)), removed),
              text.count >= deleteCount else { return nil }
        return String(text.dropLast(deleteCount)) + insert
    }
}

enum LuskoWriterKeyPlanner {
    /// A fix is a few words at the end of a line. More backspaces than this is not a fix, it is a rewrite.
    static let maxDeletes = 400

    enum Refusal: Error, Equatable {
        case noChange
        /// The result (or what it replaces) holds a newline or another control character: a key plan types
        /// text, it does not press Return.
        case controlCharacters
        case tooManyDeletes
    }

    /// Unicode scalar equality, not canonical equivalence: `e` + combining acute is NOT the same bytes as the
    /// precomposed `é`, and a key plan has to send the right ones.
    static func sameScalars(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    static func plan(from before: String, to after: String) -> Result<LuskoWriterKeyPlan, Refusal> {
        if sameScalars(before, after) { return .failure(.noChange) }
        let old = Array(before)
        let new = Array(after)
        var prefix = 0
        while prefix < old.count, prefix < new.count, sameScalars(String(old[prefix]), String(new[prefix])) {
            prefix += 1
        }
        let removed = String(old[prefix...])
        let insert = String(new[prefix...])
        guard !hasControlCharacters(removed), !hasControlCharacters(insert) else { return .failure(.controlCharacters) }
        let deleteCount = old.count - prefix
        guard deleteCount <= maxDeletes else { return .failure(.tooManyDeletes) }
        return .success(LuskoWriterKeyPlan(deleteCount: deleteCount, removed: removed, insert: insert))
    }

    /// A word fix when the person already typed `typedAhead` more letters after the boundary: the plan deletes the word, the
    /// boundary and the typed-ahead letters and retypes the fixed word, the boundary and the SAME typed-ahead letters, so they
    /// survive. `before` and `after` are the buffer without the typed-ahead letters.
    static func planCarryingTypedAhead(from before: String, to after: String, keep: Int, typedAhead: String) -> Result<LuskoWriterKeyPlan, Refusal> {
        switch plan(from: before + typedAhead, to: after + typedAhead) {
        case .failure(let refusal): return .failure(refusal)
        case .success(var made):
            made.keep = keep
            made.typedAhead = typedAhead.count
            return .success(made)
        }
    }

    static func hasControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F || ($0.value >= 0x80 && $0.value < 0xA0) }
    }
}
