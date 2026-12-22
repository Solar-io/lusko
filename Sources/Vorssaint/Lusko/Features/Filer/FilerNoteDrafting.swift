// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// From plan rows to note drafts, and from approved rows to the drafts that may be made (docs/lusko/WPN-FILER-REBUILD.md Slice 5A). TEST-LINKED: Foundation and SQLite via `FilerStore`.
//
// `draft` reads each file of a group on this Mac, keeps out what must not leave it (`FilerNoteHeldBack`), asks the Write step for the note and keeps the result, so the row can show the
// title, folder, text and pictures BEFORE approval. `selected` is the other half: which drafts an approval covers. A note is one decision for all its files, so it is made only when
// every file in it was approved, and otherwise it waits with that said. Neither half acts: `FilerNoteApplier` does, with a grant.

import Foundation

/// The notes an approval covers: the drafts of the run the rows came from, the files that were approved, and the grant that lets a note be made.
struct FilerNoteJob: Sendable {
    var drafts: [FilerNoteDraft]
    var approved: Set<Int64>
    var grant: FilerGrant
}

enum FilerNoteDrafting {
    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "avi", "webm"]
    static let textExtensions: Set<String> = ["txt", "md", "markdown", "csv", "tsv", "json", "yaml", "yml", "xml", "html", "htm", "log", "rtf", "swift", "py", "js", "ts", "sh"]

    /// What Swift knows of one file: the library's row, what the deep read recorded, and the file's own text when it is a plain text file.
    static func file(id: Int64, store: FilerStore, settings: FilerSyncSettings) -> FilerNoteFile? {
        guard let row = store.row(id: id) else { return nil }
        let record = store.latestRecord(fileKey: row.fileKey)
        var text = ""
        if textExtensions.contains(row.ext.lowercased()), !row.dataless, let handle = FileHandle(forReadingAtPath: row.path) {
            defer { try? handle.close() }
            let data = (try? handle.read(upToCount: max(0, settings.textCharacters) * 4)) ?? Data()
            text = String(decoding: data, as: UTF8.self)
        }
        return FilerNoteFile(fileID: id, name: row.name, path: row.path, bytes: row.size, isPicture: pictureExtensions.contains(row.ext.lowercased()),
                             isVideo: videoExtensions.contains(row.ext.lowercased()), recordText: record?.text ?? row.description, fields: record?.fields ?? [:], fileText: text)
    }

    /// Composes and keeps a draft for every note the rows ask for, and returns the rows with each note's line replaced by what the draft says.
    /// A note that cannot be made yet turns its rows into rows that wait, with the reason; the files themselves are not touched.
    static func draft(rows: [FilerPlanRow], runID: Int64, store: FilerStore, writer: FilerNoteWriter, connector: (any FilerSyncConnecting)?) async -> [FilerPlanRow] {
        let groups = FilerNoteGroups.groups(from: rows)
        guard !groups.isEmpty else { return rows }
        let folders = connector == nil ? nil : (try? await connector?.listFolders())
        var drafts: [FilerNoteDraft] = []
        for group in groups {
            let files = group.fileIDs.compactMap { file(id: $0, store: store, settings: writer.settings) }
            drafts.append(await writer.draft(group: group, files: files, runID: runID, folders: folders, framesFolder: store.directory.appendingPathComponent("note-frames", isDirectory: true)))
        }
        store.saveNoteDrafts(drafts, runID: runID)
        return annotate(rows, with: drafts)
    }

    /// The rows after their drafts exist.
    static func annotate(_ rows: [FilerPlanRow], with drafts: [FilerNoteDraft]) -> [FilerPlanRow] {
        rows.map { original in
            var row = original
            guard let index = row.planned.firstIndex(where: { $0.kind == FilerSyncNoteAction.id }), let draft = drafts.first(where: { $0.fileIDs.contains(row.fileID) }) else { return row }
            if let held = draft.held.first(where: { $0.fileID == row.fileID }) {
                row.planned[index].line = String(format: LuskoToolWords.text("Kept out of the synced note: %@"), "\(held.why)")
                row.planned[index].values["draft"] = draft.id
                return row
            }
            row.planned[index].line = draft.summaryLine
            row.planned[index].values["draft"] = draft.id
            if let problem = draft.problem, row.problem == nil {
                row.problem = String(format: LuskoToolWords.text("synced note: %@"), "\(problem)")
                row.ticked = false
            }
            return row
        }
    }

    /// The files whose own move waits because their note was not made. A note that exists, even one missing some pictures, does not hold its file back: the file is the
    /// mover's business and the note's gaps are reported. Nothing is half done without a word: the same outcomes put the reason on the file's row.
    static func blocked(by outcomes: [FilerNoteOutcome]) -> Set<Int64> {
        Set(outcomes.filter { !$0.exists }.flatMap(\.fileIDs))
    }

    /// The drafts an approval covers. `approved` is the files a person approved (or, in an Auto folder, the gate let through).
    static func selected(drafts: [FilerNoteDraft], approved: Set<Int64>) -> (ready: [FilerNoteDraft], waits: [FilerNoteOutcome]) {
        var ready: [FilerNoteDraft] = []
        var waits: [FilerNoteOutcome] = []
        for draft in drafts {
            let members = Set(draft.members.map(\.fileID))
            let touched = members.intersection(approved)
            if touched.isEmpty { continue }
            if touched.count < members.count {
                waits.append(FilerNoteOutcome(draftID: draft.id, kind: .waits, noteID: nil, fileIDs: Array(touched),
                                              words: String(format: LuskoToolWords.text("The note \"%@\" holds %@ files, and only %@ were approved. Approve them all to make it."), "\(draft.title)", "\(members.count)", "\(touched.count)")))
                continue
            }
            ready.append(draft)
        }
        return (ready, waits)
    }
}

extension FilerStore {
    /// Adds the note's words to a proposal's reason, so Inbox shows what the note will say.
    func appendProposalNote(fileID: Int64, words: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET why = why || ?, updated_at = ? WHERE file_id = ? AND state = 'open'", [.text("\n\n" + words), .real(now), .int(fileID)])
    }
}
