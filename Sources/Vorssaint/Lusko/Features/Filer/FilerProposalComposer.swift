// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The row Inbox shows for a file that could not be read (docs/lusko/WPN-FILER-REBUILD.md §7 step 6). PURE and TEST-LINKED.
//
// A file that failed to read never goes to a provider, so the organizer settles it here at once: a "Not read" row with its reason and no
// destination. Every other row comes from the organizer's checked reply (`FilerOrganizer`). What comes out is a `FilerProposalInput`: words
// to show, never an action.

import Foundation

enum FilerProposalComposer {
    /// The "Not read" row for an unreadable file, or nil for any other.
    static func notRead(row: FilerFileRow, rulesetHash: String) -> FilerProposalInput? {
        guard row.readState == FilerReadState.unreadable else { return nil }
        let note = row.readNote.isEmpty ? LuskoToolWords.text("Filer could not read this file.") : LuskoToolWords.stored(row.readNote)
        return FilerProposalInput(fileID: row.id, bucket: .notRead, outcome: nil, certainty: .unread, ruleID: nil, ruleText: nil, newName: nil, destKey: nil,
                                  destDir: nil, newFolder: false, why: note + LuskoToolWords.text(" It was not read, so nothing is proposed."), rulesetHash: rulesetHash,
                                  forHash: FilerExtractor.hash(size: row.size, modified: row.modified), problem: nil)
    }
}
