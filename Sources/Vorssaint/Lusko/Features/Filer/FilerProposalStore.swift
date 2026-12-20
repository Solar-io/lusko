// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Filer would do with a file, kept across relaunch (`proposal` in docs/lusko/WPN-FILER-REBUILD.md §6.2). TEST-LINKED.
//
// A proposal is a SENTENCE about a file: a new name, a folder, a bucket, a certainty and a reason. It is never an action. Nothing in this file
// moves, renames, trashes or opens anything, and there is no function here, or anywhere in Slice 4, that turns a proposal into one.
//
// One open proposal per file (a unique index). A re-check replaces the open row IN PLACE, keeping a name or folder the person chose by hand.

import Foundation
import SQLite3

struct FilerProposal: Equatable, Identifiable, Sendable {
    var id: Int64
    var fileID: Int64
    var state: String
    var bucket: FilerBucket
    var outcome: String?
    var certainty: FilerCertainty
    var ruleID: String?
    /// The person's own sentence, as written (it stays on this Mac; the model got a rewritten copy).
    var ruleText: String?
    /// The new name, or nil when the file keeps its name.
    var newName: String?
    var destKey: String?
    /// The folder, expanded. Local only: no request carries it.
    var destDir: String?
    var newFolder: Bool
    var why: String
    var rulesetHash: String
    /// The file as it was when decided (size and modification time): a later slice refuses to move a file that no longer matches.
    var forHash: String
    var finalPath: String?
    var nameEdited: Bool
    var destEdited: Bool
    var problem: String?
    var createdAt: Double
    var updatedAt: Double
    // From the file and its description:
    var fileName: String
    var ext: String
    var size: Int64
    var folderID: String?
    var origin: String
    var added: Double
    var modified: Double
    var description: String
    var readState: String
    /// Where the file is now, for the inspector's picture. Local only: no request carries it.
    var path = ""
    /// The engine that made it (§0.10): the place's key, the folder inside it, `move` or `copy`, the kinds the row used (JSON), the group the reply named and the run it came from.
    /// Empty for a proposal Decide made.
    var destPlace = ""
    var destRel = ""
    var op = ""
    var actions = ""
    var group = ""
    var runID: Int64?
}

/// What Decide hands the store to keep.
struct FilerProposalInput: Equatable, Sendable {
    var fileID: Int64
    var bucket: FilerBucket
    var outcome: String?
    var certainty: FilerCertainty
    var ruleID: String?
    var ruleText: String?
    var newName: String?
    var destKey: String?
    var destDir: String?
    var newFolder: Bool
    var why: String
    var rulesetHash: String
    var forHash: String
    var problem: String?
    var destPlace: String? = nil
    var destRel: String? = nil
    var op: String? = nil
    var actions: String? = nil
    var group: String? = nil
    var runID: Int64? = nil
    /// A Trash candidate that is too new to list: kept as `waiting`, which Inbox never shows (Slice 9, decision 5).
    var waiting = false
}

extension FilerStore {
    static let proposalColumns = """
        p.id, p.file_id, p.state, p.bucket, p.outcome, p.sure, p.rule_id, p.rule_text, p.new_name, p.dest_key, p.dest_dir, p.new_folder, COALESCE(p.why, ''), \
        COALESCE(p.ruleset_hash, ''), p.for_hash, p.final_path, p.name_edited, p.dest_edited, p.problem, COALESCE(p.created_at, 0), COALESCE(p.updated_at, 0), \
        f.name, f.ext, f.size, f.folder_id, f.origin, f.added, f.modified, COALESCE((SELECT text FROM description WHERE file_id = f.id), ''), f.read_state, f.path, \
        COALESCE(p.dest_place, ''), COALESCE(p.dest_rel, ''), COALESCE(p.op, ''), COALESCE(p.actions, ''), COALESCE(p.grp, ''), p.run_id
        """

    private static func optionalText(_ s: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_type(s, column) == SQLITE_NULL ? nil : text(s, column)
    }

    private static func proposalRow(_ s: OpaquePointer) -> FilerProposal {
        FilerProposal(id: sqlite3_column_int64(s, 0), fileID: sqlite3_column_int64(s, 1), state: text(s, 2),
                      bucket: FilerBucket(rawValue: text(s, 3)) ?? .look, outcome: optionalText(s, 4),
                      certainty: FilerCertainty(rawValue: text(s, 5)) ?? .unsure, ruleID: optionalText(s, 6), ruleText: optionalText(s, 7),
                      newName: optionalText(s, 8), destKey: optionalText(s, 9), destDir: optionalText(s, 10), newFolder: sqlite3_column_int64(s, 11) != 0,
                      why: text(s, 12), rulesetHash: text(s, 13), forHash: text(s, 14), finalPath: optionalText(s, 15),
                      nameEdited: sqlite3_column_int64(s, 16) != 0, destEdited: sqlite3_column_int64(s, 17) != 0, problem: optionalText(s, 18),
                      createdAt: sqlite3_column_double(s, 19), updatedAt: sqlite3_column_double(s, 20),
                      fileName: text(s, 21), ext: text(s, 22), size: sqlite3_column_int64(s, 23), folderID: optionalText(s, 24), origin: text(s, 25),
                      added: sqlite3_column_double(s, 26), modified: sqlite3_column_double(s, 27), description: text(s, 28), readState: text(s, 29), path: text(s, 30),
                      destPlace: text(s, 31), destRel: text(s, 32), op: text(s, 33), actions: text(s, 34), group: text(s, 35),
                      runID: sqlite3_column_type(s, 36) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 36))
    }

    func proposals(_ clause: String, _ values: [FilerBind] = []) -> [FilerProposal] {
        lock.lock(); defer { lock.unlock() }
        var found: [FilerProposal] = []
        try? query("SELECT \(Self.proposalColumns) FROM proposal p JOIN file f ON f.id = p.file_id \(clause)", values) { found.append(Self.proposalRow($0)); return true }
        return found
    }

    /// Every open proposal, newest decision first. The Inbox reads this and groups it in memory.
    func openProposals(limit: Int = 100_000) -> [FilerProposal] {
        proposals("WHERE p.state = 'open' ORDER BY p.id DESC LIMIT ?", [.int(Int64(limit))])
    }

    func openProposalCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("SELECT COUNT(*) FROM proposal WHERE state = 'open'")) ?? 0)
    }

    func proposal(id: Int64) -> FilerProposal? { proposals("WHERE p.id = ?", [.int(id)]).first }
    func openProposal(fileID: Int64) -> FilerProposal? { proposals("WHERE p.state = 'open' AND p.file_id = ?", [.int(fileID)]).first }

    /// Saves a decision. A file with an open proposal has it REPLACED in place (same id, so a selection survives), except that a name or a
    /// folder the person chose by hand is kept (decision 16): ticking or selecting never counts, only an edit does.
    @discardableResult
    func saveProposal(_ input: FilerProposalInput, now: Double = Date().timeIntervalSince1970) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let existing = proposals("WHERE p.state = 'open' AND p.file_id = ?", [.int(input.fileID)]).first
        var newName = input.newName, destKey = input.destKey, destDir = input.destDir, newFolder = input.newFolder
        var nameEdited = false, destEdited = false
        if let existing {
            if existing.nameEdited { newName = existing.newName; nameEdited = true }
            if existing.destEdited { destKey = existing.destKey; destDir = existing.destDir; newFolder = existing.newFolder; destEdited = true }
        }
        let finalPath = Self.finalPath(destDir: destDir, newName: newName, fileName: existingName(fileID: input.fileID))
        let values: [FilerBind] = [.text(input.bucket.rawValue), input.outcome.map { .text($0) } ?? .null, .text(input.certainty.rawValue),
                                   input.ruleID.map { .text($0) } ?? .null, input.ruleText.map { .text($0) } ?? .null, newName.map { .text($0) } ?? .null,
                                   destKey.map { .text($0) } ?? .null, destDir.map { .text($0) } ?? .null, .int(newFolder ? 1 : 0), .text(input.why),
                                   .text(input.rulesetHash), .text(input.forHash), finalPath.map { .text($0) } ?? .null,
                                   .int(nameEdited ? 1 : 0), .int(destEdited ? 1 : 0), input.problem.map { .text($0) } ?? .null]
        let engine: [FilerBind] = [input.destPlace.map { .text($0) } ?? .null, input.destRel.map { .text($0) } ?? .null, input.op.map { .text($0) } ?? .null, input.actions.map { .text($0) } ?? .null,
                                   input.group.map { .text($0) } ?? .null, input.runID.map { .int($0) } ?? .null]
        if input.waiting {
            // Too new for Trash: nothing is open for the file, and the daily check lists it once old enough.
            try run("UPDATE proposal SET state = 'superseded', updated_at = ? WHERE file_id = ? AND state IN ('open', 'waiting')", [.real(now), .int(input.fileID)])
            try run("""
                INSERT INTO proposal(state, bucket, outcome, sure, rule_id, rule_text, new_name, dest_key, dest_dir, new_folder, why, ruleset_hash, for_hash, final_path,
                  name_edited, dest_edited, problem, dest_place, dest_rel, op, actions, grp, run_id, created_at, updated_at, file_id)
                VALUES('waiting', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, values + engine + [.real(now), .real(now), .int(input.fileID)])
            return sqlite3_last_insert_rowid(db)
        }
        if let existing {
            try run("""
                UPDATE proposal SET bucket = ?, outcome = ?, sure = ?, rule_id = ?, rule_text = ?, new_name = ?, dest_key = ?, dest_dir = ?, new_folder = ?, why = ?,
                  ruleset_hash = ?, for_hash = ?, final_path = ?, name_edited = ?, dest_edited = ?, problem = ?, dest_place = ?, dest_rel = ?, op = ?, actions = ?, grp = ?, run_id = ?, updated_at = ? WHERE id = ?
                """, values + engine + [.real(now), .int(existing.id)])
            return existing.id
        }
        try run("""
            INSERT INTO proposal(state, bucket, outcome, sure, rule_id, rule_text, new_name, dest_key, dest_dir, new_folder, why, ruleset_hash, for_hash, final_path,
              name_edited, dest_edited, problem, dest_place, dest_rel, op, actions, grp, run_id, created_at, updated_at, file_id)
            VALUES('open', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, values + engine + [.real(now), .real(now), .int(input.fileID)])
        return sqlite3_last_insert_rowid(db)
    }

    private func existingName(fileID: Int64) -> String {
        var name = ""
        try? query("SELECT name FROM file WHERE id = ?", [.int(fileID)]) { name = Self.text($0, 0); return false }
        return name
    }

    /// Where the file would end up: the folder and the name, joined. nil when there is no folder (nothing proposed).
    static func finalPath(destDir: String?, newName: String?, fileName: String) -> String? {
        guard let destDir, !destDir.isEmpty else { return nil }
        return (destDir as NSString).appendingPathComponent(newName ?? fileName)
    }

    /// The person changed the name by hand (nil or the file's own name: "keeps its name"). The row now keeps it across re-checks.
    func setName(proposalID: Int64, name: String?, now: Double = Date().timeIntervalSince1970) throws {
        lock.lock(); defer { lock.unlock() }
        guard let current = proposal(id: proposalID), current.state == "open" else { return }
        let kept = (name == nil || name == current.fileName) ? nil : name
        try run("UPDATE proposal SET new_name = ?, name_edited = 1, final_path = ?, updated_at = ? WHERE id = ?",
                [kept.map { .text($0) } ?? .null, Self.finalPath(destDir: current.destDir, newName: kept, fileName: current.fileName).map { .text($0) } ?? .null, .real(now), .int(proposalID)])
    }

    /// The person chose another folder by hand. `key` is its catalog key when it has one. The row keeps the choice across re-checks.
    func setDestination(proposalID: Int64, key: String?, dir: String, newFolder: Bool, now: Double = Date().timeIntervalSince1970) throws {
        lock.lock(); defer { lock.unlock() }
        guard let current = proposal(id: proposalID), current.state == "open" else { return }
        try run("UPDATE proposal SET dest_key = ?, dest_dir = ?, new_folder = ?, dest_edited = 1, final_path = ?, updated_at = ? WHERE id = ?",
                [key.map { .text($0) } ?? .null, .text(dir), .int(newFolder ? 1 : 0),
                 Self.finalPath(destDir: dir, newName: current.newName, fileName: current.fileName).map { .text($0) } ?? .null, .real(now), .int(proposalID)])
    }

    /// Closes a file's open proposal without a replacement (`superseded` is the only state this slice writes).
    func closeProposal(fileID: Int64, state: String = "superseded", now: Double = Date().timeIntervalSince1970) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE proposal SET state = ?, updated_at = ? WHERE file_id = ? AND state = 'open'", [.text(state), .real(now), .int(fileID)])
    }

    // MARK: what is waiting for a decision

    /// Files that want a decision and have none: read (or unreadable), no open proposal, not skipped. A drop first, then new arrivals, newest first.
    func decisionCandidates(limit: Int, offset: Int = 0, unreadable: Bool = false) -> [FilerFileRow] {
        lock.lock(); defer { lock.unlock() }
        var found: [FilerFileRow] = []
        let states = unreadable ? "('unreadable')" : "('content', 'listing', 'name_only')"
        try? query("""
            SELECT \(Self.columns("f")) FROM file f
            WHERE f.wants_decision > 0 AND f.skipped_at IS NULL AND f.read_state IN \(states)
              AND NOT EXISTS (SELECT 1 FROM proposal p WHERE p.file_id = f.id AND p.state IN ('open', 'moved'))
            ORDER BY CASE WHEN f.origin = 'dropped' THEN 0 ELSE 1 END, f.modified DESC, f.id DESC LIMIT ? OFFSET ?
            """, [.int(Int64(limit)), .int(Int64(offset))]) { found.append(Self.fileRow($0)); return true }
        return found
    }

    /// Files that want an organize pass: arrivals and drops (and files a folder was asked to propose for), read or not, that no open or moved proposal covers and nobody skipped.
    /// A drop first, then the newest. Files whose reading failed for good (`unreadable`) are a separate list: they need no provider.
    func arrivalCandidates(limit: Int, offset: Int = 0, unreadable: Bool = false) -> [FilerFileRow] {
        lock.lock(); defer { lock.unlock() }
        var found: [FilerFileRow] = []
        let states = unreadable ? "= 'unreadable'" : "<> 'unreadable'"
        try? query("""
            SELECT \(Self.columns("f")) FROM file f
            WHERE f.wants_decision > 0 AND f.skipped_at IS NULL AND f.read_state \(states) AND f.origin NOT IN ('bench', 'filed')
              AND NOT EXISTS (SELECT 1 FROM proposal p WHERE p.file_id = f.id AND p.state IN ('open', 'moved'))
            ORDER BY CASE WHEN f.origin = 'dropped' THEN 0 ELSE 1 END, f.modified DESC, f.id DESC LIMIT ? OFFSET ?
            """, [.int(Int64(limit)), .int(Int64(offset))]) { found.append(Self.fileRow($0)); return true }
        return found
    }

    func arrivalPendingCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("""
            SELECT COUNT(*) FROM file f WHERE f.wants_decision > 0 AND f.skipped_at IS NULL AND f.origin NOT IN ('bench', 'filed')
              AND NOT EXISTS (SELECT 1 FROM proposal p WHERE p.file_id = f.id AND p.state IN ('open', 'moved'))
            """)) ?? 0)
    }

    /// Open proposals decided under another ruleset and not touched by hand: the re-check's work. Nothing is read; nothing moves.
    func recheckCandidates(currentHash: String, limit: Int, offset: Int = 0) -> [FilerFileRow] {
        lock.lock(); defer { lock.unlock() }
        var found: [FilerFileRow] = []
        try? query("""
            SELECT \(Self.columns("f")) FROM file f JOIN proposal p ON p.file_id = f.id
            WHERE p.state = 'open' AND p.bucket <> 'not_read' AND COALESCE(p.ruleset_hash, '') <> ? AND p.name_edited = 0 AND p.dest_edited = 0
              AND f.skipped_at IS NULL AND f.read_state IN ('content', 'listing', 'name_only')
            ORDER BY p.id DESC LIMIT ? OFFSET ?
            """, [.text(currentHash), .int(Int64(limit)), .int(Int64(offset))]) { found.append(Self.fileRow($0)); return true }
        return found
    }

    func decisionPendingCount(currentHash: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let fresh = (try? scalar("""
            SELECT COUNT(*) FROM file f WHERE f.wants_decision > 0 AND f.skipped_at IS NULL AND f.read_state IN ('content', 'listing', 'name_only', 'unreadable')
              AND NOT EXISTS (SELECT 1 FROM proposal p WHERE p.file_id = f.id AND p.state IN ('open', 'moved'))
            """)) ?? 0
        let stale = (try? scalar("""
            SELECT COUNT(*) FROM proposal p JOIN file f ON f.id = p.file_id WHERE p.state = 'open' AND p.bucket <> 'not_read' AND COALESCE(p.ruleset_hash, '') <> ?
              AND p.name_edited = 0 AND p.dest_edited = 0 AND f.skipped_at IS NULL AND f.read_state IN ('content', 'listing', 'name_only')
            """, [.text(currentHash)])) ?? 0
        return Int(fresh + stale)
    }

    /// The file has been looked at: it is not a candidate again until it changes. (A file that gets no open proposal, such as one too new for
    /// Trash, must not be asked about again and again.)
    func markDecided(fileID: Int64) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE file SET wants_decision = 0 WHERE id = ?", [.int(fileID)])
    }

    /// Decision 3: the person ticked "Also propose places for the files here", so the files already in the folder, directly in it, want a decision too.
    /// Done once per folder (a meta key), so un-ticking later or re-scanning never repeats it.
    @discardableResult
    func proposeExisting(folderID: String, folderPath: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let key = "proposed:\(folderID)"
        guard meta(key) == nil else { return 0 }
        var ids: [Int64] = []
        try? query("SELECT id, path FROM file WHERE folder_id = ? AND skipped_at IS NULL", [.text(folderID)]) { s in
            if (Self.text(s, 1) as NSString).deletingLastPathComponent == folderPath { ids.append(sqlite3_column_int64(s, 0)) }
            return true
        }
        // 2, not 1: a file that was here before the folder was watched is not an arrival, and Auto tells them apart (decision 30).
        for id in ids { _ = try? run("UPDATE file SET wants_decision = 2 WHERE id = ?", [.int(id)]) }
        setMeta(key, "1")
        return ids.count
    }

    // MARK: rulesets

    /// Remembers what a ruleset hash stood for, so a proposal's `ruleset_hash` can be explained later.
    func saveRuleset(hash: String, json: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("INSERT OR IGNORE INTO ruleset(hash, json, created_at) VALUES(?, ?, ?)", [.text(hash), .text(json), .real(now)])
    }

    func rulesetJSON(hash: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        var json: String?
        try? query("SELECT json FROM ruleset WHERE hash = ?", [.text(hash)]) { json = Self.text($0, 0); return false }
        return json
    }
}
