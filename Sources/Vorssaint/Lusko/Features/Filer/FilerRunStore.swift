// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Filer did, kept across relaunch (`run` and `run_file` in docs/lusko/WPN-FILER-REBUILD.md §6.2). TEST-LINKED: Foundation and SQLite via `FilerStore`.
//
// A file's row is written `planned` BEFORE the move and `done` after, so a run that was cut short can be settled from the disk on the next start. The journal entry
// `LuskoRuleUndo.decide` needs lives in `run_file.tx` as JSON, next to the request that made it. There is no second log, and whether a file can be put back is worked
// out when History is drawn, never stored.

import Foundation
import SQLite3

/// What `run_file.tx` holds.
struct FilerRunFileTx: Codable, Equatable, Sendable {
    var request: FilerMoveRequest
    /// The journal of what really happened. nil while planned, and for a file that did not move.
    var journal: LuskoRuleTransaction?
    /// Folders the move made, shallowest first, so Undo can list the empty ones.
    var createdFolders: [String] = []
    /// The place's display name, for History.
    var placeName = ""
    /// The watched folder the file came from, so Undo can make it a watched file again.
    var folderID: String?
    /// For a row that is a synced note (`op` is `note`): the note, so Undo can archive it.
    var sync: FilerNoteTx?

    /// `thunk` is the name this was stored under, so saved History still reads.
    private enum CodingKeys: String, CodingKey { case request, journal, createdFolders, placeName, folderID, sync = "thunk" }

    var encoded: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func decode(_ text: String) -> FilerRunFileTx? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(FilerRunFileTx.self, from: Data(text.utf8))
    }
}

struct FilerRunInfo: Equatable, Identifiable, Sendable {
    var id: Int64
    /// `approved`, `automatic`, `dropped` or `redo`.
    var kind: String
    var title: String
    /// A watched folder's id for an automatic run; otherwise the words the run was started from.
    var source: String
    var startedAt: Double
    var finishedAt: Double?
    var files = 0
    var done = 0
    var failed = 0
    var undone = 0
    /// Of `done` and `undone`, the rows that are synced notes, how many of those are archived, and of `failed` the notes that were not made.
    var notes = 0
    var notesUndone = 0
    var notesFailed = 0
    /// Undone files Redo could take again. A note is not made twice, and the Trash needs a fresh click.
    var redoable = 0
}

struct FilerRunFile: Equatable, Identifiable, Sendable {
    var id: Int64
    var runID: Int64
    var fileID: Int64
    var name: String
    var description: String
    var fromPath: String
    var toPath: String
    var op: String
    /// `planned`, `done`, `failed` or `undone`.
    var state: String
    var tx: String
    var note: String
    var at: Double

    var decoded: FilerRunFileTx? { FilerRunFileTx.decode(tx) }
}

extension FilerStore {
    func setRunTitle(id: Int64, title: String) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE run SET title = ? WHERE id = ?", [.text(title), .int(id)])
    }

    @discardableResult
    func createRun(kind: String, title: String, source: String, rulesetHash: String = "", now: Double = Date().timeIntervalSince1970) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO run(kind, title, source, ruleset_hash, started_at) VALUES(?, ?, ?, ?, ?)", [.text(kind), .text(title), .text(source), .text(rulesetHash), .real(now)])
        return try scalar("SELECT last_insert_rowid()") ?? 0
    }

    func finishRun(id: Int64, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE run SET finished_at = ? WHERE id = ?", [.real(now), .int(id)])
    }

    @discardableResult
    func addRunFile(runID: Int64, fileID: Int64, name: String, description: String, fromPath: String, toPath: String, op: String, tx: FilerRunFileTx, state: String = "planned",
                    note: String = "", now: Double = Date().timeIntervalSince1970) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("""
            INSERT INTO run_file(run_id, file_id, name, description, from_path, to_path, op, state, tx, note, at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.int(runID), .int(fileID), .text(name), .text(description), .text(fromPath), .text(toPath), .text(op), .text(state), .text(tx.encoded), .text(note), .real(now)])
        return try scalar("SELECT last_insert_rowid()") ?? 0
    }

    func settleRunFile(id: Int64, state: String, tx: FilerRunFileTx? = nil, note: String = "", toPath: String? = nil, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE run_file SET state = ?, note = ?, at = ? WHERE id = ?", [.text(state), .text(note), .real(now), .int(id)])
        if let tx { _ = try? run("UPDATE run_file SET tx = ? WHERE id = ?", [.text(tx.encoded), .int(id)]) }
        if let toPath { _ = try? run("UPDATE run_file SET to_path = ? WHERE id = ?", [.text(toPath), .int(id)]) }
    }

    private static let runFileColumns = "id, run_id, COALESCE(file_id, 0), COALESCE(name, ''), COALESCE(description, ''), COALESCE(from_path, ''), COALESCE(to_path, ''), COALESCE(op, ''), state, COALESCE(tx, ''), COALESCE(note, ''), COALESCE(at, 0)"

    private static func runFile(_ s: OpaquePointer) -> FilerRunFile {
        FilerRunFile(id: sqlite3_column_int64(s, 0), runID: sqlite3_column_int64(s, 1), fileID: sqlite3_column_int64(s, 2), name: text(s, 3), description: text(s, 4), fromPath: text(s, 5),
                     toPath: text(s, 6), op: text(s, 7), state: text(s, 8), tx: text(s, 9), note: text(s, 10), at: sqlite3_column_double(s, 11))
    }

    func runFiles(runID: Int64) -> [FilerRunFile] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerRunFile] = []
        try? query("SELECT \(Self.runFileColumns) FROM run_file WHERE run_id = ? ORDER BY id", [.int(runID)]) { out.append(Self.runFile($0)); return true }
        return out
    }

    func runFile(id: Int64) -> FilerRunFile? {
        lock.lock(); defer { lock.unlock() }
        var out: FilerRunFile?
        try? query("SELECT \(Self.runFileColumns) FROM run_file WHERE id = ?", [.int(id)]) { out = Self.runFile($0); return false }
        return out
    }

    /// Files whose move was written down and never settled: the app stopped inside them.
    func plannedRunFiles() -> [FilerRunFile] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerRunFile] = []
        try? query("SELECT \(Self.runFileColumns) FROM run_file WHERE state = 'planned' ORDER BY id", []) { out.append(Self.runFile($0)); return true }
        return out
    }

    func runs(limit: Int = 200) -> [FilerRunInfo] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerRunInfo] = []
        try? query("""
            SELECT r.id, COALESCE(r.kind, ''), COALESCE(r.title, ''), COALESCE(r.source, ''), COALESCE(r.started_at, 0), r.finished_at,
                   (SELECT COUNT(*) FROM run_file WHERE run_id = r.id AND op <> 'mapping'),
                   (SELECT COUNT(*) FROM run_file WHERE run_id = r.id AND op <> 'mapping' AND state = 'done'),
                   (SELECT COUNT(*) FROM run_file WHERE run_id = r.id AND op <> 'mapping' AND state = 'failed'),
                   (SELECT COUNT(*) FROM run_file WHERE run_id = r.id AND op <> 'mapping' AND state = 'undone')
            FROM run r ORDER BY r.id DESC LIMIT ?
            """, [.int(Int64(limit))]) { s in
            out.append(FilerRunInfo(id: sqlite3_column_int64(s, 0), kind: Self.text(s, 1), title: Self.text(s, 2), source: Self.text(s, 3), startedAt: sqlite3_column_double(s, 4),
                                    finishedAt: sqlite3_column_type(s, 5) == SQLITE_NULL ? nil : sqlite3_column_double(s, 5), files: Int(sqlite3_column_int64(s, 6)),
                                    done: Int(sqlite3_column_int64(s, 7)), failed: Int(sqlite3_column_int64(s, 8)), undone: Int(sqlite3_column_int64(s, 9))))
            return true
        }
        // Notes and Trash are told apart once, not for every run.
        var counts: [Int64: [String: Int]] = [:]
        try? query("SELECT run_id, op, state, COUNT(*) FROM run_file WHERE op IN ('note', 'trash') GROUP BY run_id, op, state", []) { s in
            counts[sqlite3_column_int64(s, 0), default: [:]][Self.text(s, 1) + "." + Self.text(s, 2)] = Int(sqlite3_column_int64(s, 3))
            return true
        }
        for index in out.indices {
            let found = counts[out[index].id] ?? [:]
            out[index].notesUndone = found["note.undone"] ?? 0
            out[index].notes = (found["note.done"] ?? 0) + out[index].notesUndone
            out[index].notesFailed = found["note.failed"] ?? 0
            out[index].redoable = out[index].undone - out[index].notesUndone - (found["trash.undone"] ?? 0)
        }
        return out
    }

    func runInfo(id: Int64) -> FilerRunInfo? { runs(limit: 100_000).first { $0.id == id } }

    /// Moves a folder's automatic runs made since `since`: what the hourly limit counts.
    func automaticMoves(folderID: String, since: Double) -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("""
            SELECT COUNT(*) FROM run_file f JOIN run r ON r.id = f.run_id WHERE r.kind = 'automatic' AND r.source = ? AND f.state IN ('done', 'undone') AND f.at >= ?
            """, [.text(folderID), .real(since)])) ?? 0)
    }

    // MARK: Library after a move

    /// A moved file stays in Library under its new path (§6.2): its row follows it, and it is `filed` now. A copy adds the copy's own row and leaves the original's.
    func fileMoved(fileID: Int64, destination: String, op: FilerOp, now: Double = Date().timeIntervalSince1970) {
        guard let facts = FilerDiscovery.facts(forPath: destination) else { return }
        lock.lock(); defer { lock.unlock() }
        switch op {
        case .move:
            _ = try? run("DELETE FROM file WHERE path = ? AND id != ?", [.text(destination), .int(fileID)])
            _ = try? run("""
                UPDATE file SET path = ?, name = ?, ext = ?, file_key = ?, size = ?, modified = ?, origin = 'filed', folder_id = NULL, wants_decision = 0 WHERE id = ?
                """, [.text(destination), .text(facts.name), .text(facts.ext), .text(facts.fileKey), .int(facts.size), .real(facts.modified), .int(fileID)])
        case .copy:
            _ = try? run("UPDATE file SET wants_decision = 0 WHERE id = ?", [.int(fileID)])
            _ = try? run("""
                INSERT OR IGNORE INTO file(file_key, path, origin, folder_id, name, ext, size, modified, added, read_state, dataless, wants_decision, first_seen, last_seen_gen)
                SELECT ?, ?, 'filed', NULL, ?, ?, ?, ?, ?, read_state, 0, 0, ?, 0 FROM file WHERE id = ?
                """, [.text(facts.fileKey), .text(destination), .text(facts.name), .text(facts.ext), .int(facts.size), .real(facts.modified), .real(now), .real(now), .int(fileID)])
        }
    }

    /// Undo put the file back: its row follows it to where it is, and it is a watched file again if it came from one.
    func fileRestored(fileID: Int64, path: String, folderID: String?, op: FilerOp) {
        lock.lock(); defer { lock.unlock() }
        switch op {
        case .move:
            guard let facts = FilerDiscovery.facts(forPath: path) else { return }
            _ = try? run("DELETE FROM file WHERE path = ? AND id != ?", [.text(path), .int(fileID)])
            _ = try? run("""
                UPDATE file SET path = ?, name = ?, ext = ?, file_key = ?, size = ?, modified = ?, origin = CASE WHEN ? IS NULL THEN 'dropped' ELSE 'watched' END, folder_id = ?, wants_decision = 0 WHERE id = ?
                """, [.text(path), .text(facts.name), .text(facts.ext), .text(facts.fileKey), .int(facts.size), .real(facts.modified), folderID.map { .text($0) } ?? .null,
                      folderID.map { .text($0) } ?? .null, .int(fileID)])
        case .copy:
            // The copy was sent to the Trash: Library forgets the row that listed it.
            _ = try? run("DELETE FROM file WHERE path = ? AND origin = 'filed'", [.text(path)])
        }
    }

    // MARK: proposals and Preview rows after a move

    func markPlanRowMoved(runID: Int64, fileID: Int64, moved: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE preview_row SET moved = ? WHERE run_id = ? AND file_id = ?", [.int(moved ? 1 : 0), .int(runID), .int(fileID)])
    }

    func setPlanRowProblem(runID: Int64, fileID: Int64, problem: String) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE preview_row SET problem = ?, ticked = 0 WHERE run_id = ? AND file_id = ?", [.text(problem), .int(runID), .int(fileID)])
    }

    func movedPlanRowIDs(runID: Int64) -> Set<Int64> {
        lock.lock(); defer { lock.unlock() }
        var out = Set<Int64>()
        try? query("SELECT file_id FROM preview_row WHERE run_id = ? AND moved = 1", [.int(runID)]) { out.insert(sqlite3_column_int64($0, 0)); return true }
        return out
    }

    /// A proposal that could not be carried out says why on its own row: it is in Needs a look now, with the reason, and Approve is off until the folder is run again.
    func setProposalProblem(id: Int64, words: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET problem = ?, bucket = 'look', updated_at = ? WHERE id = ? AND state = 'open'", [.text(words), .real(now), .int(id)])
    }

    /// Why an Auto folder left a proposal for the person, added to the row's reason.
    func noteProposalWait(id: Int64, words: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET why = why || ? , updated_at = ? WHERE id = ? AND state = 'open'", [.text("\n\nWaits for you: " + words), .real(now), .int(id)])
    }

    /// A file dropped on Filer is a request: a skip on it ends, and it wants a decision again, even when Filer already knew it and it has not changed.
    func reopenDropped(path: String) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET state = 'superseded' WHERE state = 'skipped' AND file_id IN (SELECT id FROM file WHERE path = ?)", [.text(path)])
        _ = try? run("UPDATE file SET skipped_at = NULL, wants_decision = 1 WHERE path = ?", [.text(path)])
    }

    /// Skip: the file does not come back after a rescan or a relaunch until it is dropped on Filer again.
    func skipFile(id: Int64, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE file SET skipped_at = ?, wants_decision = 0 WHERE id = ?", [.real(now), .int(id)])
        _ = try? run("UPDATE proposal SET state = 'skipped', updated_at = ? WHERE file_id = ? AND state = 'open'", [.real(now), .int(id)])
    }
}
