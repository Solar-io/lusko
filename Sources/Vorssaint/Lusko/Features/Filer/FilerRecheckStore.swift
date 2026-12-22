// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What a re-check reads and writes in the library (docs/lusko/WPN-FILER-REBUILD.md Slice 8, decision 16). TEST-LINKED: Foundation and SQLite via `FilerStore`.
//
// Three small things, none of which moves a file: the open proposals a re-check may look at, the one write a re-check makes to a proposal (a guarded replace that gives up
// when the row changed under it), and a person's own words for what a file is (a corrected record).

import Foundation
import SQLite3

/// An open proposal a re-check may ask about again.
struct FilerRecheckCandidate: Sendable {
    var file: FilerFileRow
    var proposalID: Int64
    /// The plan hash of the run that made the proposal. Empty when it came from before runs were kept.
    var madeUnder: String
    /// The person changed its name or folder by hand.
    var touched: Bool
}

/// What saving a corrected description came to.
enum FilerCorrection: Equatable, Sendable {
    case saved(text: String)
    case refused(String)
}

extension FilerStore {
    /// Most characters of a description the person writes. The same as the most a read keeps of one, so a corrected description is searched and shown as a read one is.
    static let correctionCharacters = 1_000

    /// Open proposals whose file Filer has read and the person has not skipped. Trash proposals are Swift's and wait for a click, and a "not read" row has nothing to check, so
    /// neither is listed. `fileID` narrows it to one file.
    func openProposalsToRecheck(fileID: Int64? = nil) -> [FilerRecheckCandidate] {
        lock.lock(); defer { lock.unlock() }
        var found: [FilerRecheckCandidate] = []
        let only = fileID == nil ? "" : "AND f.id = ?"
        try? query("""
            SELECT \(Self.columns("f")), p.id, COALESCE(r.plan_hash, ''), p.name_edited, p.dest_edited
            FROM proposal p JOIN file f ON f.id = p.file_id LEFT JOIN preview_run r ON r.id = p.run_id
            WHERE p.state = 'open' AND p.bucket NOT IN ('trash', 'not_read') AND f.skipped_at IS NULL AND f.origin NOT IN ('bench', 'filed')
              AND f.read_state IN ('content', 'listing', 'name_only') \(only)
            ORDER BY p.id
            """, fileID.map { [.int($0)] } ?? []) { s in
            found.append(FilerRecheckCandidate(file: Self.fileRow(s), proposalID: sqlite3_column_int64(s, 15), madeUnder: Self.text(s, 16),
                                              touched: sqlite3_column_int64(s, 17) != 0 || sqlite3_column_int64(s, 18) != 0))
            return true
        }
        return found
    }

    /// The one write a re-check makes to a proposal: the open row `id` is replaced in place. It does nothing, and says so, when the row is no longer open (approved, skipped,
    /// replaced), when its file was skipped, or, with `leavingHandEdits`, when the person has since changed its name or folder. The check and the write happen under one lock,
    /// so a skip or an edit that lands while the provider was answering is never undone. Without `leavingHandEdits` (a corrected description) a name or folder the person
    /// chose is kept, as `saveProposal` always does.
    @discardableResult
    func replaceOpenProposal(_ input: FilerProposalInput, expecting id: Int64, leavingHandEdits: Bool, now: Double = Date().timeIntervalSince1970) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let current = proposal(id: id), current.state == "open", current.fileID == input.fileID else { return false }
        if ((try? scalar("SELECT COUNT(*) FROM file WHERE id = ? AND skipped_at IS NOT NULL", [.int(input.fileID)])) ?? 0) > 0 { return false }
        if leavingHandEdits, current.nameEdited || current.destEdited { return false }
        return (try? saveProposal(input, now: now)) != nil
    }

    // MARK: corrected records

    /// A person's own words for what a file is, kept in place of Filer's. It replaces the text of every record made of this version of the file, whatever read it, so the next
    /// organize pass is given it; the description Library and the Inbox show and search; and the search index. It changes nothing else about a record. The file changing, or
    /// its being read again, never silently drops it (see `correctedText`).
    func correctRecord(fileID: Int64, text: String, now: Double = Date().timeIntervalSince1970, embedder: (any LuskoEmbedding)? = LuskoLocalEmbedding()) -> FilerCorrection {
        let words = Self.cleanedCorrection(text)
        guard !words.isEmpty else { return .refused(LuskoToolWords.text("Write what this file is, or leave it as it is.")) }
        guard words.count <= Self.correctionCharacters else { return .refused(String(format: LuskoToolWords.text("That is %@ characters. Keep it to %@ or fewer."), "\(words.count.formatted())", "\(Self.correctionCharacters.formatted())")) }
        // Before the lock: the first vector after launch loads the model.
        let vector = row(id: fileID).flatMap { embedder?.vector(for: $0.name + ". " + words) }
        let blob: FilerBind = vector.map { v in .blob(v.withUnsafeBufferPointer { Data(buffer: $0) }) } ?? .null
        lock.lock(); defer { lock.unlock() }
        guard let file = row(id: fileID) else { return .refused(LuskoToolWords.text("Filer can't find that file any more.")) }
        if file.readState == FilerReadState.unreadable { return .refused(LuskoToolWords.text("Filer could not read this file, so there is nothing to correct. Skip it, or move it yourself.")) }
        let forHash = FilerExtractor.hash(size: file.size, modified: file.modified)
        guard ((try? scalar("SELECT COUNT(*) FROM record WHERE file_key = ? AND for_hash = ?", [.text(file.fileKey), .text(forHash)])) ?? 0) > 0 else {
            return .refused(LuskoToolWords.text("Filer has not read this version of the file yet, so it has nothing to correct."))
        }
        do {
            try exec("BEGIN")
            do {
                try run("UPDATE record SET text = ? WHERE file_key = ? AND for_hash = ?", [.text(words), .text(file.fileKey), .text(forHash)])
                try run("""
                    INSERT INTO description(file_id, text, source, fields, vec, for_hash, described_at, edited_at) VALUES(?, ?, ?, '{}', ?, ?, ?, ?)
                    ON CONFLICT(file_id) DO UPDATE SET text = excluded.text, source = excluded.source, vec = excluded.vec, for_hash = excluded.for_hash, edited_at = excluded.edited_at
                    """, [.int(fileID), .text(words), .text(Self.editedSource), blob, .text(forHash), .real(now), .real(now)])
                try run("DELETE FROM file_fts WHERE rowid = ?", [.int(fileID)])
                try run("INSERT INTO file_fts(rowid, name, description, body) VALUES(?, ?, ?, '')", [.int(fileID), .text(file.name), .text(words)])
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
            scrubLegacyIndex()
        } catch {
            return .refused(LuskoToolWords.text("That change could not be saved."))
        }
        return .saved(text: words)
    }

    /// `description.source` of a description the person wrote.
    static let editedSource = "edited"

    /// The person's words for this version of the file, or nil when it has none (or they were written for another version of the file). A read consults this before it
    /// writes, so reading a corrected file again keeps what the person said.
    func correctedText(fileID: Int64, forHash: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        var found: String?
        try? query("SELECT text FROM description WHERE file_id = ? AND source = ? AND for_hash = ?", [.int(fileID), .text(Self.editedSource), .text(forHash)]) { found = Self.text($0, 0); return false }
        return found
    }

    /// The files whose description is the person's own, for the Inbox to say so.
    func correctedDescriptionFileIDs() -> Set<Int64> {
        lock.lock(); defer { lock.unlock() }
        var found = Set<Int64>()
        try? query("SELECT file_id FROM description WHERE source = ?", [.text(Self.editedSource)]) { found.insert(sqlite3_column_int64($0, 0)); return true }
        return found
    }

    /// The person's text, kept as they wrote it: controls and unsafe characters out, lines kept, ends trimmed.
    static func cleanedCorrection(_ raw: String) -> String {
        let kept = raw.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !LuskoOrganizerNames.isUnsafe($0) }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
