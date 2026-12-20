// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Plans as stored rows (docs/lusko/WPN-FILER-REBUILD.md §0.5, §0.10): a run in `preview_run` and one `preview_row` per file. TEST-LINKED:
// Foundation and SQLite via `FilerStore`. These are rows of a PROPOSAL. Nothing here, or anything that reads them in this slice, moves a file.

import Foundation
import SQLite3

struct FilerPlanTreeEntry: Codable, Equatable, Sendable {
    var place: String
    var folder: String
    var files: Int
}

/// What `preview_row.actions` holds: the kinds a reply named, and what each kind made of the row.
struct FilerRowActions: Codable {
    var named: [String] = []
    var planned: [FilerPlannedAction] = []

    static func decode(_ text: String) -> FilerRowActions {
        let data = Data(text.utf8)
        if var found = try? JSONDecoder().decode(FilerRowActions.self, from: data) {
            found.named = found.named.map(FilerActionRegistry.canonical)
            for index in found.planned.indices { found.planned[index].kind = FilerActionRegistry.canonical(found.planned[index].kind) }
            return found
        }
        // The first runs kept a bare list of names.
        return FilerRowActions(named: ((try? JSONDecoder().decode([String].self, from: data)) ?? []).map(FilerActionRegistry.canonical))
    }

    var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

struct FilerPlanRunInfo: Equatable, Sendable {
    var id: Int64
    var purpose: String
    var templateID: String
    var promptID: String
    var promptN: Int?
    var planHash: String
    var provider: String
    var model: String
    var state: String
    var fileCount: String
    var notes: FilerPlanNotes
    var tree: [FilerPlanTreeEntry]
    var tokensIn: Int
    var tokensOut: Int
    var tokensCached: Int
    var elapsed: Double
    var createdAt: Double
    var finishedAt: Double?
    /// `sample` or `all`.
    var scope = "all"
}

extension FilerStore {
    @discardableResult
    func createPlanRun(purpose: String, scope: String = "all", templateID: String = "", promptID: String = "", promptN: Int? = nil, planHash: String, snapshot: String, fileCount: Int,
                       provider: String, model: String, now: Double = Date().timeIntervalSince1970) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("""
            INSERT INTO preview_run(ruleset_hash, scope, size, provider, model, created_at, state, purpose, template_id, prompt_id, prompt_n, plan_hash, snapshot)
            VALUES(?, ?, ?, ?, ?, ?, 'running', ?, ?, ?, ?, ?, ?)
            """, [.text(planHash), .text(scope), .text(String(fileCount)), .text(provider), .text(model), .real(now), .text(purpose), .text(templateID), .text(promptID),
                  promptN.map { .int(Int64($0)) } ?? .null, .text(planHash), .text(snapshot)])
        return try scalar("SELECT last_insert_rowid()") ?? 0
    }

    func finishPlanRun(id: Int64, state: String, notes: FilerPlanNotes, tree: [FilerPlanTreeEntry], tokensIn: Int, tokensOut: Int, tokensCached: Int, elapsed: Double,
                       now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var noteValues: [String: LuskoJSONValue] = ["summary": .string(notes.summary), "attention": .array(notes.attention.map { .string($0) })]
        if !notes.stopped.isEmpty { noteValues["stopped"] = .string(notes.stopped) }
        let notesJSON = (try? encoder.encode(noteValues)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let treeJSON = (try? encoder.encode(tree)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        _ = try? run("UPDATE preview_run SET state = ?, notes = ?, tree = ?, tokens_in = ?, tokens_out = ?, tokens_cached = ?, elapsed = ?, finished_at = ? WHERE id = ?",
                     [.text(state), .text(notesJSON), .text(treeJSON), .int(Int64(tokensIn)), .int(Int64(tokensOut)), .int(Int64(tokensCached)), .real(elapsed), .real(now), .int(id)])
    }

    private static let runColumns = """
        SELECT id, COALESCE(purpose, ''), COALESCE(template_id, ''), COALESCE(prompt_id, ''), prompt_n, COALESCE(plan_hash, ''), COALESCE(provider, ''), COALESCE(model, ''),
               COALESCE(state, ''), COALESCE(size, ''), COALESCE(notes, '{}'), COALESCE(tree, '[]'), COALESCE(tokens_in, 0), COALESCE(tokens_out, 0), COALESCE(tokens_cached, 0),
               COALESCE(elapsed, 0), COALESCE(created_at, 0), finished_at, COALESCE(scope, 'all')
        FROM preview_run
        """

    private static func runInfo(_ s: OpaquePointer) -> FilerPlanRunInfo {
        let notesValue = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text(s, 10).utf8))
        let tree = (try? JSONDecoder().decode([FilerPlanTreeEntry].self, from: Data(text(s, 11).utf8))) ?? []
        return FilerPlanRunInfo(id: sqlite3_column_int64(s, 0), purpose: text(s, 1), templateID: text(s, 2), promptID: text(s, 3),
                                promptN: sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 4)), planHash: text(s, 5), provider: text(s, 6),
                                model: text(s, 7), state: text(s, 8), fileCount: text(s, 9),
                                notes: FilerPlanNotes(summary: notesValue?["summary"]?.stringValue ?? "", attention: (notesValue?["attention"]?.arrayValue ?? []).compactMap { $0.stringValue },
                                                      stopped: notesValue?["stopped"]?.stringValue ?? ""),
                                tree: tree, tokensIn: Int(sqlite3_column_int64(s, 12)), tokensOut: Int(sqlite3_column_int64(s, 13)), tokensCached: Int(sqlite3_column_int64(s, 14)),
                                elapsed: sqlite3_column_double(s, 15), createdAt: sqlite3_column_double(s, 16),
                                finishedAt: sqlite3_column_type(s, 17) == SQLITE_NULL ? nil : sqlite3_column_double(s, 17), scope: text(s, 18))
    }

    func planRun(id: Int64) -> FilerPlanRunInfo? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerPlanRunInfo?
        try? query(Self.runColumns + " WHERE id = ?", [.int(id)]) { found = Self.runInfo($0); return false }
        return found
    }

    /// The runs made for `purpose`, newest first.
    func planRuns(purpose: String, limit: Int = 1_000) -> [FilerPlanRunInfo] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerPlanRunInfo] = []
        try? query(Self.runColumns + " WHERE purpose = ? ORDER BY id DESC LIMIT ?", [.text(purpose), .int(Int64(max(1, limit)))]) { out.append(Self.runInfo($0)); return true }
        return out
    }

    /// What a run was set up with: the JSON the run stored when it began.
    func planSnapshot(id: Int64) -> String? {
        lock.lock(); defer { lock.unlock() }
        var found: String?
        try? query("SELECT snapshot FROM preview_run WHERE id = ?", [.int(id)]) { found = Self.text($0, 0); return false }
        return found
    }

    /// A run that stopped or failed carries on: it is running again, with the rows it already has.
    func reopenPlanRun(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE preview_run SET state = 'running', finished_at = NULL WHERE id = ?", [.int(id)])
    }

    /// Removes a run and its rows. Its calls are `deleteCalls`'s job, because their pictures must be scrubbed first.
    func deletePlanRun(id: Int64) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("DELETE FROM preview_row WHERE run_id = ?", [.int(id)])
        _ = try? run("DELETE FROM preview_run WHERE id = ?", [.int(id)])
    }

    /// Workbench's own file rows that no kept run names any more leave the library, with what was read from them. A file a watched folder also
    /// lists has joined Library by then (`upsert` changes its origin), so it stays.
    func forgetUnusedBenchFiles() {
        lock.lock(); defer { lock.unlock() }
        let unused = "SELECT id FROM file WHERE origin = 'bench' AND id NOT IN (SELECT file_id FROM preview_row)"
        _ = try? exec("BEGIN")
        _ = try? run("DELETE FROM record WHERE file_key IN (SELECT file_key FROM file WHERE id IN (\(unused)))")
        _ = try? run("DELETE FROM file_fts WHERE rowid IN (\(unused))")
        _ = try? run("DELETE FROM description WHERE file_id IN (\(unused))")
        _ = try? run("DELETE FROM file WHERE id IN (\(unused))")
        _ = try? exec("COMMIT")
        scrubLegacyIndex()
    }

    func savePlanRows(runID: Int64, _ rows: [FilerPlanRow]) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN")
        do {
            for row in rows {
                try run("""
                    INSERT OR REPLACE INTO preview_row(run_id, file_id, file_key, for_hash, from_path, new_name, dest_dir, final_path, new_folder, bucket, sure, rule_id, why, description,
                      problem, ticked, moved, record_id, dest_place, dest_rel, op, actions, grp, held, date, date_from, hand_edited)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, 'plan', ?, ?, ?, ?, ?, ?)
                    """, [.int(runID), .int(row.fileID), .text(row.fileKey), .text(row.forHash), .text(row.fromPath), .text(row.name), row.directory.map { .text($0) } ?? .null,
                          row.destination.map { .text($0) } ?? .null, .int(row.newFolder ? 1 : 0), .text(row.doing.rawValue), .text(row.sure), .text(Self.json(row.rules)),
                          .text(row.why), .text(row.summary), row.problem.map { .text($0) } ?? .null, .int(row.ticked ? 1 : 0),
                          row.recordID.map { .int($0) } ?? .null, .text(row.placeKey), .text(row.folder), .text(FilerRowActions(named: row.actions, planned: row.planned).encoded), .text(row.group),
                          .int(row.doing == .hold ? 1 : 0), .text(row.date), .text(row.dateFrom), .int(row.handEdited ? 1 : 0)])
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// A row after a person changed it. Its reason, record and date stay.
    func updatePlanRow(runID: Int64, _ row: FilerPlanRow) throws {
        lock.lock(); defer { lock.unlock() }
        try run("""
            UPDATE preview_row SET new_name = ?, dest_dir = ?, final_path = ?, new_folder = ?, bucket = ?, problem = ?, ticked = ?, dest_place = ?, dest_rel = ?, actions = ?, held = ?, hand_edited = ?
            WHERE run_id = ? AND file_id = ?
            """, [.text(row.name), row.directory.map { .text($0) } ?? .null, row.destination.map { .text($0) } ?? .null, .int(row.newFolder ? 1 : 0), .text(row.doing.rawValue),
                  row.problem.map { .text($0) } ?? .null, .int(row.ticked ? 1 : 0), .text(row.placeKey), .text(row.folder), .text(FilerRowActions(named: row.actions, planned: row.planned).encoded),
                  .int(row.doing == .hold ? 1 : 0), .int(row.handEdited ? 1 : 0), .int(runID), .int(row.fileID)])
    }

    func setPlanTicks(runID: Int64, fileIDs: [Int64], on: Bool) {
        lock.lock(); defer { lock.unlock() }
        _ = try? exec("BEGIN")
        for id in fileIDs { _ = try? run("UPDATE preview_row SET ticked = ? WHERE run_id = ? AND file_id = ?", [.int(on ? 1 : 0), .int(runID), .int(id)]) }
        _ = try? exec("COMMIT")
    }

    func planRows(runID: Int64) -> [FilerPlanRow] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerPlanRow] = []
        try? query("""
            SELECT file_id, COALESCE(file_key, ''), COALESCE(for_hash, ''), COALESCE(from_path, ''), COALESCE(new_name, ''), dest_dir, final_path, COALESCE(new_folder, 0), COALESCE(bucket, ''),
                   COALESCE(sure, ''), COALESCE(rule_id, '[]'), COALESCE(why, ''), COALESCE(description, ''), problem, record_id, COALESCE(dest_place, ''), COALESCE(dest_rel, ''),
                   COALESCE(actions, '[]'), COALESCE(grp, ''), COALESCE(date, ''), COALESCE(date_from, ''), COALESCE(ticked, 0), COALESCE(hand_edited, 0)
            FROM preview_row WHERE run_id = ? ORDER BY file_id
            """, [.int(runID)]) { s in
            let from = Self.text(s, 3)
            let actions = FilerRowActions.decode(Self.text(s, 17))
            out.append(FilerPlanRow(fileID: sqlite3_column_int64(s, 0), fileKey: Self.text(s, 1), forHash: Self.text(s, 2), fromPath: from, originalName: (from as NSString).lastPathComponent,
                                    recordID: sqlite3_column_type(s, 14) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 14), doing: FilerPlanRow.Doing(rawValue: Self.text(s, 8)) ?? .hold,
                                    placeKey: Self.text(s, 15), folder: Self.text(s, 16), name: Self.text(s, 4), directory: sqlite3_column_type(s, 5) == SQLITE_NULL ? nil : Self.text(s, 5),
                                    destination: sqlite3_column_type(s, 6) == SQLITE_NULL ? nil : Self.text(s, 6), newFolder: sqlite3_column_int64(s, 7) != 0, why: Self.text(s, 11),
                                    group: Self.text(s, 18), rules: Self.strings(Self.text(s, 10)), actions: actions.named, planned: actions.planned, sure: Self.text(s, 9), date: Self.text(s, 19),
                                    dateFrom: Self.text(s, 20), summary: Self.text(s, 12), problem: sqlite3_column_type(s, 13) == SQLITE_NULL ? nil : Self.text(s, 13),
                                    ticked: sqlite3_column_int64(s, 21) != 0, handEdited: sqlite3_column_int64(s, 22) != 0))
            return true
        }
        return out
    }

    /// The newest record made for a file, whatever settings it was read with.
    func latestRecord(fileKey: String) -> FilerRecord? {
        lock.lock(); defer { lock.unlock() }
        var identity: (forHash: String, readHash: String)?
        try? query("SELECT for_hash, read_hash FROM record WHERE file_key = ? ORDER BY made_at DESC, id DESC LIMIT 1", [.text(fileKey)]) { s in
            identity = (Self.text(s, 0), Self.text(s, 1)); return false
        }
        guard let identity else { return nil }
        return record(fileKey: fileKey, forHash: identity.forHash, readHash: identity.readHash)
    }
}
