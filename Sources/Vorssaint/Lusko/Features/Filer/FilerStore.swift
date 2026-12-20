// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// `filer/filer.sqlite`: what Filer learns and does (docs/lusko/WPN-FILER-REBUILD.md §6.2). The ONLY SQLite access in Filer. PURE and
// TEST-LINKED: Foundation and SQLite3. It holds no business rule, only rows and bounded, parameterised queries.
//
//   * The folder is `0700`, the file `0600`, opened NOFOLLOW (a link in its place is refused), `secure_delete` on so removed names are
//     overwritten, `trusted_schema` off, WAL so a reader never blocks the worker.
//   * Slice 2 writes only the `file` table (and its name index) and `meta`. The other tables of §6.2 are created now so the schema is
//     one version, but nothing reads or writes them yet.
//   * A scan that did not finish forgets nothing: `endScan(complete: false)` removes no row. Only a COMPLETE scan may drop the rows
//     it did not see, and a file the person moved away is then gone from Library without a second log.

import Foundation
import SQLite3

enum FilerStoreError: Error, Equatable, CustomStringConvertible {
    case cannotOpen(String)
    case refused(String)
    case sql(String)
    case full(Int)

    var description: String {
        switch self {
        case .cannotOpen(let why): return "cannot open the Filer library: \(why)"
        case .refused(let why): return "refused: \(why)"
        case .sql(let why): return "Filer library error: \(why)"
        case .full(let cap): return "Library is full (\(cap) files)"
        }
    }
}

/// What a scan or an event learned about one file. No content: names and stat only.
struct FilerFileFacts: Equatable, Sendable {
    var path: String
    var name: String
    var ext: String
    var size: Int64
    var modified: Double
    var fileKey: String
    /// Stored only in iCloud (`SF_DATALESS`). Listed by name, never read (decision 10).
    var dataless: Bool
}

struct FilerFileRow: Equatable, Identifiable, Sendable {
    var id: Int64
    var fileKey: String
    var path: String
    var origin: String
    var folderID: String?
    var name: String
    var ext: String
    var size: Int64
    var modified: Double
    var added: Double
    var readState: String
    var dataless: Bool
    /// Why a file was not (fully) read, in words for Library ("Password protected"). Empty when there is nothing to say.
    var readNote = ""
    /// What the model said the file is, or empty when it has not been described. Text only.
    var description = ""
    /// A new arrival or a drop (the person is waiting for a decision), as opposed to Library backlog.
    var wantsDecision = false
    /// It was here before its folder was watched, and a person asked for places for it (decision 3): not an arrival, which Auto cares about (decision 30).
    var isExisting = false
}

/// What the Describe stage learned about one file. Everything here is text or numbers that were checked and capped; nothing in it can
/// name an action, a path or a destination.
struct FilerDescription: Equatable, Sendable {
    var text: String
    /// `person` once a person edits it (later slice); `ai` for the model, `local` for fields found on this Mac without a provider.
    var source = "ai"
    var fields: [String: String] = [:]
    var model: String?
}

enum FilerSearch {
    private static let stopWords: Set<String> = ["the", "a", "an", "of", "from", "to", "for", "and", "or", "in", "on", "at", "by", "with", "my", "me", "that", "this", "those",
                                                 "these", "is", "was", "are", "were", "it", "its", "i", "you", "he", "she", "they", "we", "who", "which", "what", "where", "when",
                                                 "about", "some", "any", "one", "file", "files", "document", "documents", "thing", "stuff", "got", "get", "have", "had"]

    /// The words of a question that carry meaning (stop words dropped), at most eight, in order.
    static func significantWords(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 && !stopWords.contains($0) && seen.insert($0).inserted }.prefix(8).map { $0 }
    }

    /// An FTS5 query that matches a description or name containing ANY of the significant words (each a prefix), for a question whose words
    /// do not all appear anywhere ("the invoice from the countertop guy"). Best matches (most words, rarest words) rank first.
    static func relaxedQuery(_ text: String) -> String? {
        let words = significantWords(text)
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " OR ")
    }

    /// An FTS5 query for what a person typed: every word must match, the last as a prefix. Words are cut at anything that is not a
    /// letter or digit, so no FTS syntax (quotes, `*`, `NEAR`, column filters) can reach the engine. nil when nothing searchable remains.
    static func matchQuery(_ text: String) -> String? {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).prefix(8)
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " ")
    }
}

final class FilerStore: @unchecked Sendable {
    static let fileName = "filer.sqlite"
    /// Version 2 (docs/lusko/WPN-FILER-REBUILD.md §0.10) adds `record`, `ai_call` and the columns Preview, Workbench and the organize pass need.
    /// A version 1 library is migrated in place, after a dated copy of the file.
    static let schemaVersion: Int32 = 2
    /// "Library is full": 200,000 files (§6.2), stated rather than silently dropped.
    static let maxFiles = 200_000

    let directory: URL
    var db: OpaquePointer?
    let lock = NSRecursiveLock()
    private var generation: Int64 = 0
    /// The first SQLite version with FTS5's `secure-delete` command (3.42.0).
    static let ftsSecureDeleteMinimum: Int32 = 3_042_000
    /// Whether this runtime scrubs deleted index entries by itself. False on an older runtime, and in tests that force the legacy path.
    private(set) var ftsSecureDelete = false
    private let forceLegacyFTS: Bool
    static var sqliteVersion: String { String(cString: sqlite3_libversion()) }

    var databaseURL: URL { directory.appendingPathComponent(Self.fileName) }

    private let migrationDate: Date

    init(directory: URL, forceLegacyFTS: Bool = false, migrationDate: Date = Date()) throws {
        self.forceLegacyFTS = forceLegacyFTS
        self.migrationDate = migrationDate
        try LuskoOrganizerSecureFile.makePrivateDirectory(directory)
        self.directory = LuskoOrganizerSecureFile.realDirectory(directory)
        try open()
    }

    deinit { close() }

    // MARK: connection

    private func open() throws {
        var info = stat()
        if lstat(databaseURL.path, &info) == 0, (info.st_mode & S_IFMT) != S_IFREG { throw FilerStoreError.refused("the Filer library file is a link or a special file") }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let why = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            if let handle { sqlite3_close(handle) }
            throw FilerStoreError.cannotOpen(why)
        }
        db = handle
        chmod(databaseURL.path, 0o600)
        sqlite3_busy_timeout(handle, 5_000)
        try exec("PRAGMA secure_delete = ON")
        try exec("PRAGMA journal_mode = WAL")
        try exec("PRAGMA synchronous = NORMAL")
        try exec("PRAGMA trusted_schema = OFF")
        let version = try scalar("PRAGMA user_version") ?? 0
        if version > Int64(Self.schemaVersion) || version < 0 { close(); throw FilerStoreError.refused("the Filer library is from another version") }
        if version == 0 { try createSchema(); try migrateToVersion2(copyFirst: false) }
        else if version == 1 {
            do { try migrateToVersion2(copyFirst: true) } catch { close(); throw error }
        }
        // FTS5's secure-delete command exists from SQLite 3.42. macOS 14 shipped older runtimes first (see FilerStore.ftsSecureDeleteMinimum),
        // where the command is an error: there deletes are scrubbed by merging the index instead (`scrubLegacyIndex`).
        ftsSecureDelete = !forceLegacyFTS && sqlite3_libversion_number() >= Self.ftsSecureDeleteMinimum
            && (try? exec("INSERT INTO file_fts(file_fts, rank) VALUES('secure-delete', 1)")) != nil
        // The -wal and -shm files hold the same names as the database: keep them private too.
        chmod(databaseURL.path + "-wal", 0o600)
        chmod(databaseURL.path + "-shm", 0o600)
        generation = try scalar("SELECT COALESCE(MAX(last_seen_gen), 0) FROM file") ?? 0
    }

    /// The version 1 schema, kept whole so a version 1 library can be built in a test and the migration proved against it.
    static let schemaVersion1 = """
        BEGIN;
        CREATE TABLE file(
          id INTEGER PRIMARY KEY, file_key TEXT NOT NULL, path TEXT NOT NULL UNIQUE,
          origin TEXT NOT NULL, folder_id TEXT,
          name TEXT, ext TEXT, size INTEGER, modified REAL, added REAL, facts_hash TEXT,
          read_state TEXT NOT NULL, read_note TEXT, dataless INTEGER DEFAULT 0, wants_decision INTEGER DEFAULT 0,
          skipped_at REAL, first_seen REAL, last_seen_gen INTEGER, hops TEXT);
        CREATE INDEX file_key_i ON file(file_key);
        CREATE INDEX file_folder_i ON file(folder_id, modified);
        CREATE TABLE description(
          file_id INTEGER PRIMARY KEY REFERENCES file(id) ON DELETE CASCADE,
          text TEXT NOT NULL, source TEXT NOT NULL, fields TEXT, body TEXT, vec BLOB,
          for_hash TEXT NOT NULL, model TEXT, described_at REAL, edited_at REAL);
        CREATE VIRTUAL TABLE file_fts USING fts5(name, description, body);
        CREATE TABLE ruleset(hash TEXT PRIMARY KEY, json TEXT NOT NULL, created_at REAL);
        CREATE TABLE proposal(
          id INTEGER PRIMARY KEY, file_id INTEGER NOT NULL REFERENCES file(id),
          state TEXT NOT NULL, bucket TEXT NOT NULL, outcome TEXT, sure TEXT,
          rule_id TEXT, rule_text TEXT, new_name TEXT, dest_key TEXT, dest_dir TEXT, new_folder INTEGER,
          why TEXT, ruleset_hash TEXT, for_hash TEXT NOT NULL, final_path TEXT,
          name_edited INTEGER DEFAULT 0, dest_edited INTEGER DEFAULT 0, problem TEXT, created_at REAL, updated_at REAL);
        CREATE UNIQUE INDEX one_open ON proposal(file_id) WHERE state = 'open';
        CREATE TABLE preview_run(
          id INTEGER PRIMARY KEY, ruleset_hash TEXT NOT NULL, scope TEXT, size TEXT,
          provider TEXT, model TEXT, created_at REAL, state TEXT);
        CREATE TABLE preview_row(
          run_id INTEGER REFERENCES preview_run(id) ON DELETE CASCADE, file_id INTEGER, file_key TEXT,
          for_hash TEXT, from_path TEXT, new_name TEXT, dest_dir TEXT, final_path TEXT, new_folder INTEGER,
          bucket TEXT, sure TEXT, rule_id TEXT, why TEXT, description TEXT, problem TEXT,
          ticked INTEGER, moved INTEGER DEFAULT 0, PRIMARY KEY(run_id, file_id));
        CREATE TABLE run(
          id INTEGER PRIMARY KEY, kind TEXT NOT NULL, title TEXT, source TEXT, ruleset_hash TEXT, started_at REAL, finished_at REAL);
        CREATE TABLE run_file(
          id INTEGER PRIMARY KEY, run_id INTEGER REFERENCES run(id), file_id INTEGER,
          name TEXT, description TEXT, from_path TEXT, to_path TEXT, op TEXT,
          state TEXT NOT NULL, tx TEXT, note TEXT, at REAL);
        CREATE TABLE suggestion(
          id INTEGER PRIMARY KEY, kind TEXT, text TEXT, folder TEXT, evidence TEXT,
          hash TEXT UNIQUE, state TEXT, created_at REAL);
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
        PRAGMA user_version = 1;
        COMMIT;
        """

    private func createSchema() throws { try exec(Self.schemaVersion1) }

    /// The columns and tables version 2 adds. One transaction, so a failure leaves version 1 as it was.
    static let migrationToVersion2 = """
        BEGIN;
        CREATE TABLE record(
          id INTEGER PRIMARY KEY, file_key TEXT NOT NULL, for_hash TEXT NOT NULL, read_hash TEXT NOT NULL,
          content_sha TEXT, state TEXT NOT NULL,
          text TEXT NOT NULL, date TEXT, date_from TEXT, attention TEXT, fields TEXT, facts TEXT,
          read_note TEXT, model TEXT, tokens_in INTEGER, tokens_out INTEGER, elapsed REAL, made_at REAL,
          UNIQUE(file_key, for_hash, read_hash));
        ALTER TABLE preview_run ADD COLUMN purpose TEXT;
        ALTER TABLE preview_run ADD COLUMN template_id TEXT;
        ALTER TABLE preview_run ADD COLUMN prompt_id TEXT;
        ALTER TABLE preview_run ADD COLUMN prompt_n INTEGER;
        ALTER TABLE preview_run ADD COLUMN plan_hash TEXT;
        ALTER TABLE preview_run ADD COLUMN snapshot TEXT;
        ALTER TABLE preview_run ADD COLUMN notes TEXT;
        ALTER TABLE preview_run ADD COLUMN tree TEXT;
        ALTER TABLE preview_run ADD COLUMN tokens_in INTEGER;
        ALTER TABLE preview_run ADD COLUMN tokens_out INTEGER;
        ALTER TABLE preview_run ADD COLUMN tokens_cached INTEGER;
        ALTER TABLE preview_run ADD COLUMN elapsed REAL;
        ALTER TABLE preview_run ADD COLUMN finished_at REAL;
        ALTER TABLE preview_run ADD COLUMN compared_to INTEGER;
        ALTER TABLE preview_row ADD COLUMN record_id INTEGER;
        ALTER TABLE preview_row ADD COLUMN dest_place TEXT;
        ALTER TABLE preview_row ADD COLUMN dest_rel TEXT;
        ALTER TABLE preview_row ADD COLUMN op TEXT;
        ALTER TABLE preview_row ADD COLUMN actions TEXT;
        ALTER TABLE preview_row ADD COLUMN grp TEXT;
        ALTER TABLE preview_row ADD COLUMN held INTEGER DEFAULT 0;
        ALTER TABLE preview_row ADD COLUMN date TEXT;
        ALTER TABLE preview_row ADD COLUMN date_from TEXT;
        ALTER TABLE preview_row ADD COLUMN hand_edited INTEGER DEFAULT 0;
        ALTER TABLE proposal ADD COLUMN dest_place TEXT;
        ALTER TABLE proposal ADD COLUMN dest_rel TEXT;
        ALTER TABLE proposal ADD COLUMN op TEXT;
        ALTER TABLE proposal ADD COLUMN actions TEXT;
        ALTER TABLE proposal ADD COLUMN grp TEXT;
        ALTER TABLE proposal ADD COLUMN run_id INTEGER;
        CREATE TABLE ai_call(
          id INTEGER PRIMARY KEY, run_id INTEGER REFERENCES preview_run(id) ON DELETE CASCADE,
          stage TEXT NOT NULL,
          file_ids TEXT, provider TEXT, model TEXT, request TEXT, pictures TEXT, reply TEXT, tools TEXT,
          tokens_in INTEGER, tokens_out INTEGER, tokens_cached INTEGER, elapsed REAL,
          outcome TEXT, error TEXT, at REAL);
        CREATE INDEX ai_call_run_i ON ai_call(run_id);
        PRAGMA user_version = 2;
        COMMIT;
        """

    /// Where the dated copy of a version 1 library goes: `filer.sqlite.v1-20261101-120000`.
    func backupURL(at date: Date) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return directory.appendingPathComponent("\(Self.fileName).v1-\(format.string(from: date))")
    }

    /// Version 1 to 2. With `copyFirst`, the library file is copied (after the WAL is folded in) before anything changes; if the copy cannot be
    /// made the migration does not run and the library stays version 1. Rollback is that copy.
    private func migrateToVersion2(copyFirst: Bool) throws {
        if copyFirst {
            try exec("PRAGMA wal_checkpoint(TRUNCATE)")
            let target = backupURL(at: migrationDate)
            do {
                // `copyItem` refuses to replace anything, so a file or folder already at that name fails the copy rather than being overwritten.
                try FileManager.default.copyItem(at: databaseURL, to: target)
                chmod(target.path, 0o600)
            } catch {
                throw FilerStoreError.refused("the Filer library could not be copied before it was upgraded, so it was not upgraded (\(error))")
            }
        }
        try exec(Self.migrationToVersion2)
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if let db { sqlite3_close(db); self.db = nil }
    }

    // MARK: plumbing

    private func fail(_ context: String) -> FilerStoreError {
        .sql("\(context): \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")")
    }

    func exec(_ sql: String) throws {
        guard let db else { throw FilerStoreError.sql("the Filer library is closed") }
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let why = message.map { String(cString: $0) } ?? "failed"
            sqlite3_free(message)
            throw FilerStoreError.sql(why)
        }
    }

    func scalar(_ sql: String, _ values: [FilerBind] = []) throws -> Int64? {
        var found: Int64?
        try query(sql, values) { statement in found = sqlite3_column_int64(statement, 0); return false }
        return found
    }

    static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    func bind(_ statement: OpaquePointer?, _ values: [FilerBind]) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .int(let number): sqlite3_bind_int64(statement, index, number)
            case .real(let number): sqlite3_bind_double(statement, index, number)
            case .blob(let data): _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient) }
            case .null: sqlite3_bind_null(statement, index)
            }
        }
    }

    @discardableResult
    func run(_ sql: String, _ values: [FilerBind] = []) throws -> Int {
        guard let db else { throw FilerStoreError.sql("the Filer library is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw fail("prepare") }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw fail("step") }
        return Int(sqlite3_changes(db))
    }

    func query(_ sql: String, _ values: [FilerBind] = [], _ row: (OpaquePointer) -> Bool) throws {
        guard let db else { throw FilerStoreError.sql("the Filer library is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw fail("prepare") }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { if let statement, !row(statement) { return }; continue }
            if code == SQLITE_DONE { return }
            throw fail("step")
        }
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    /// The columns of a Library row, for the table aliased `a`. The description is a sub-select so one query serves every list.
    static func columns(_ a: String) -> String {
        "\(a).id, \(a).file_key, \(a).path, \(a).origin, \(a).folder_id, \(a).name, \(a).ext, \(a).size, \(a).modified, \(a).added, "
        + "\(a).read_state, \(a).dataless, COALESCE(\(a).read_note, ''), COALESCE((SELECT text FROM description WHERE file_id = \(a).id), ''), \(a).wants_decision"
    }

    static func fileRow(_ s: OpaquePointer) -> FilerFileRow {
        FilerFileRow(id: sqlite3_column_int64(s, 0), fileKey: text(s, 1), path: text(s, 2), origin: text(s, 3),
                     folderID: sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : text(s, 4), name: text(s, 5), ext: text(s, 6),
                     size: sqlite3_column_int64(s, 7), modified: sqlite3_column_double(s, 8), added: sqlite3_column_double(s, 9),
                     readState: text(s, 10), dataless: sqlite3_column_int64(s, 11) != 0, readNote: text(s, 12), description: text(s, 13),
                     wantsDecision: sqlite3_column_int64(s, 14) != 0, isExisting: sqlite3_column_int64(s, 14) == 2)
    }

    // MARK: meta

    func meta(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        var value: String?
        try? query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { value = Self.text($0, 0); return false }
        return value
    }

    func setMeta(_ key: String, _ value: String?) {
        lock.lock(); defer { lock.unlock() }
        if let value { _ = try? run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)]) }
        else { _ = try? run("DELETE FROM meta WHERE key = ?", [.text(key)]) }
    }

    // MARK: scans

    /// Starts a scan: the generation every row it sees is stamped with. Events that arrive while it runs are stamped with the same one,
    /// so the scan's end cannot forget a file an event just added.
    func beginScan() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        generation += 1
        return generation
    }

    /// The generation of the scan most recently begun. An event's upsert uses it, so a running scan's end cannot forget the file.
    var currentGeneration: Int64 { lock.lock(); defer { lock.unlock() }; return generation }

    /// Every folder id that has rows (a folder removed from config.json while Lusko was quit still has them).
    func folderIDs() -> [String] {
        lock.lock(); defer { lock.unlock() }
        var ids: [String] = []
        try? query("SELECT DISTINCT folder_id FROM file WHERE folder_id IS NOT NULL") { ids.append(Self.text($0, 0)); return true }
        return ids
    }

    /// Inserts or updates what a scan or event learned about files in watched folder `folderID`. Returns how many rows were new.
    /// Runs as one transaction, so a batch of thousands is one write.
    @discardableResult
    func upsert(_ files: [FilerFileFacts], folderID: String?, origin: String = "watched", arrival: Bool = false, generation gen: Int64,
                now: Double = Date().timeIntervalSince1970) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db else { throw FilerStoreError.sql("the Filer library is closed") }
        if files.isEmpty { return 0 }
        try exec("BEGIN")
        var inserted = 0
        do {
            var lookup: OpaquePointer?, insert: OpaquePointer?, update: OpaquePointer?, ftsInsert: OpaquePointer?, ftsDelete: OpaquePointer?
            defer { [lookup, insert, update, ftsInsert, ftsDelete].forEach { sqlite3_finalize($0) } }
            guard sqlite3_prepare_v2(db, "SELECT id, name, folder_id FROM file WHERE path = ?", -1, &lookup, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, """
                    INSERT INTO file(file_key, path, origin, folder_id, name, ext, size, modified, added, read_state, dataless, first_seen, last_seen_gen, wants_decision)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, 'new', ?, ?, ?, ?)
                    """, -1, &insert, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, """
                    UPDATE file SET file_key = ?, folder_id = COALESCE(?, folder_id), origin = CASE WHEN origin = 'bench' THEN ? ELSE origin END,
                        name = ?, ext = ?, dataless = ?, last_seen_gen = ?,
                        read_state = CASE WHEN size != ? OR ABS(modified - ?) > 0.001 THEN 'new' ELSE read_state END,
                        size = ?, modified = ?,
                        wants_decision = CASE WHEN ? AND (size != ? OR ABS(modified - ?) > 0.001) THEN 1 ELSE wants_decision END WHERE id = ?
                    """, -1, &update, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "INSERT INTO file_fts(rowid, name, description, body) VALUES(?, ?, '', '')", -1, &ftsInsert, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "DELETE FROM file_fts WHERE rowid = ?", -1, &ftsDelete, nil) == SQLITE_OK
            else { throw fail("prepare") }

            func step(_ statement: OpaquePointer?, _ values: [FilerBind]) -> Int32 {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                bind(statement, values)
                return sqlite3_step(statement)
            }

            for file in files {
                var existing: (id: Int64, name: String, folder: String?)?
                sqlite3_reset(lookup); sqlite3_clear_bindings(lookup)
                bind(lookup, [.text(file.path)])
                if sqlite3_step(lookup) == SQLITE_ROW {
                    existing = (sqlite3_column_int64(lookup, 0), Self.text(lookup!, 1), sqlite3_column_type(lookup, 2) == SQLITE_NULL ? nil : Self.text(lookup!, 2))
                }
                if let existing {
                    guard step(update, [.text(file.fileKey), folderID.map { .text($0) } ?? .null, .text(origin), .text(file.name), .text(file.ext), .int(file.dataless ? 1 : 0), .int(gen),
                                        .int(file.size), .real(file.modified), .int(file.size), .real(file.modified), .int(arrival ? 1 : 0), .int(file.size), .real(file.modified),
                                        .int(existing.id)]) == SQLITE_DONE
                    else { throw fail("update") }
                    if existing.name != file.name {
                        _ = step(ftsDelete, [.int(existing.id)])
                        guard step(ftsInsert, [.int(existing.id), .text(file.name)]) == SQLITE_DONE else { throw fail("fts") }
                    }
                } else {
                    guard step(insert, [.text(file.fileKey), .text(file.path), .text(origin), folderID.map { .text($0) } ?? .null, .text(file.name), .text(file.ext), .int(file.size),
                                        .real(file.modified), .real(now), .int(file.dataless ? 1 : 0), .real(now), .int(gen), .int(arrival ? 1 : 0)]) == SQLITE_DONE
                    else { throw fail("insert") }
                    let id = sqlite3_last_insert_rowid(db)
                    guard step(ftsInsert, [.int(id), .text(file.name)]) == SQLITE_DONE else { throw fail("fts") }
                    inserted += 1
                }
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
        return inserted
    }

    /// Ends a scan of `folderID`. Only a COMPLETE scan drops the rows it did not see (files the person moved or deleted); a scan that was
    /// cancelled, hit an unreadable folder, ran out of room or lost the folder forgets NOTHING. Returns how many rows were dropped.
    @discardableResult
    func endScan(folderID: String, generation gen: Int64, complete: Bool) throws -> Int {
        guard complete else { return 0 }
        return try deleteRows(where: "folder_id = ? AND origin = 'watched' AND last_seen_gen < ?", [.text(folderID), .int(gen)])
    }

    /// Drops the row at `path`, and every row under it when it was a folder.
    @discardableResult
    func remove(path: String, includingChildren: Bool) throws -> Int {
        var removed = try deleteRows(where: "path = ? AND origin = 'watched'", [.text(path)])
        if includingChildren {
            let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            removed += try deleteRows(where: "path LIKE ? ESCAPE '\\' AND origin = 'watched'", [.text(escaped + "/%")])
        }
        return removed
    }

    /// A file sent to the Trash leaves Library.
    @discardableResult
    func removeFile(id: Int64) throws -> Int { try deleteRows(where: "id = ?", [.int(id)]) }

    /// Stops watching a folder: its rows leave Library. Files on disk are untouched.
    @discardableResult
    func removeFolder(_ folderID: String) throws -> Int {
        try deleteRows(where: "folder_id = ? AND origin = 'watched'", [.text(folderID)])
    }

    private func deleteRows(where clause: String, _ values: [FilerBind]) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN")
        do {
            try run("DELETE FROM file_fts WHERE rowid IN (SELECT id FROM file WHERE \(clause))", values)
            try run("DELETE FROM description WHERE file_id IN (SELECT id FROM file WHERE \(clause))", values)
            let removed = try run("DELETE FROM file WHERE \(clause)", values)
            try exec("COMMIT")
            scrubLegacyIndex()
            return removed
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// On a runtime without FTS5 secure-delete, deleted names and descriptions linger in the index's old segments until they are merged.
    /// Merging rewrites them, and `secure_delete` overwrites the pages that held them. A no-op where the runtime does it itself.
    func scrubLegacyIndex() {
        guard !ftsSecureDelete else { return }
        _ = try? exec("INSERT INTO file_fts(file_fts) VALUES('optimize')")
    }

    /// FTS5 merges small index segments by itself ("automerge"), which also rewrites deleted entries away. A test turns that off (0) to make the
    /// scrub of a deleted description depend only on what Filer does about it.
    func setFTSAutomerge(_ value: Int) { lock.lock(); defer { lock.unlock() }; _ = try? exec("INSERT INTO file_fts(file_fts, rank) VALUES('automerge', \(value))") }

    // MARK: reading and describing

    /// Files that still need reading, the person's own first (a drop), then new arrivals, then Library backlog, newest first within each.
    /// `excludingFolders` are paused. Bounded by `limit`.
    func readCandidates(limit: Int, excludingFolders: [String] = [], backlog: Bool = true, arrivals: Bool = true) -> [FilerFileRow] {
        lock.lock(); defer { lock.unlock() }
        var rows: [FilerFileRow] = []
        var clause = "f.read_state IN ('new', 'waiting') AND f.origin != 'bench'"
        var binds: [FilerBind] = []
        if !excludingFolders.isEmpty {
            clause += " AND (f.folder_id IS NULL OR f.folder_id NOT IN (\(excludingFolders.map { _ in "?" }.joined(separator: ", "))))"
            binds += excludingFolders.map { .text($0) }
        }
        if !arrivals { clause += " AND f.wants_decision = 0" }
        if !backlog { clause += " AND (f.origin = 'dropped' OR f.wants_decision > 0)" }
        try? query("""
            SELECT \(Self.columns("f")) FROM file f WHERE \(clause)
            ORDER BY CASE WHEN f.origin = 'dropped' THEN 0 WHEN f.wants_decision > 0 THEN 1 ELSE 2 END, f.modified DESC, f.id DESC LIMIT ?
            """, binds + [.int(Int64(max(1, min(limit, 1_000))))]) { rows.append(Self.fileRow($0)); return true }
        return rows
    }

    /// How many files wait to be read (not counting those of paused folders when they are named).
    func unreadCount(excludingFolders: [String] = []) -> Int {
        lock.lock(); defer { lock.unlock() }
        var clause = "read_state IN ('new', 'waiting') AND origin != 'bench'"
        var binds: [FilerBind] = []
        if !excludingFolders.isEmpty {
            clause += " AND (folder_id IS NULL OR folder_id NOT IN (\(excludingFolders.map { _ in "?" }.joined(separator: ", "))))"
            binds = excludingFolders.map { .text($0) }
        }
        return Int((try? scalar("SELECT COUNT(*) FROM file WHERE \(clause)", binds)) ?? 0)
    }

    func count(readState: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("SELECT COUNT(*) FROM file WHERE read_state = ? AND origin != 'bench'", [.text(readState)])) ?? 0)
    }

    func row(id: Int64) -> FilerFileRow? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerFileRow?
        try? query("SELECT \(Self.columns("f")) FROM file f WHERE f.id = ?", [.int(id)]) { found = Self.fileRow($0); return false }
        return found
    }

    /// Sets how far a file has been read, without a description (not read, name only, still waiting).
    func markRead(id: Int64, state: String, note: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE file SET read_state = ?, read_note = ? WHERE id = ?", [.text(state), note.map { .text($0) } ?? .null, .int(id)])
    }

    /// Saves a description: the text, its fields and its vector, the index of names and descriptions, and the read state, in one transaction.
    /// `forHash` names the file as it was when it was read (size and modification time), so a changed file is read again.
    func saveDescription(id: Int64, _ description: FilerDescription, vector: [Float]?, state: String, forHash: String, at now: Double = Date().timeIntervalSince1970) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN")
        do {
            let fields = (try? JSONSerialization.data(withJSONObject: description.fields, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let blob: FilerBind = vector.map { v in .blob(v.withUnsafeBufferPointer { Data(buffer: $0) }) } ?? .null
            try run("""
                INSERT INTO description(file_id, text, source, fields, vec, for_hash, model, described_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(file_id) DO UPDATE SET text = excluded.text, source = excluded.source, fields = excluded.fields, vec = excluded.vec,
                    for_hash = excluded.for_hash, model = excluded.model, described_at = excluded.described_at
                """, [.int(id), .text(description.text), .text(description.source), .text(fields), blob, .text(forHash),
                      description.model.map { .text($0) } ?? .null, .real(now)])
            try run("UPDATE file SET read_state = ?, read_note = NULL WHERE id = ?", [.text(state), .int(id)])
            var name = ""
            try query("SELECT name FROM file WHERE id = ?", [.int(id)]) { name = Self.text($0, 0); return false }
            try run("DELETE FROM file_fts WHERE rowid = ?", [.int(id)])
            try run("INSERT INTO file_fts(rowid, name, description, body) VALUES(?, ?, ?, '')", [.int(id), .text(name), .text(description.text)])
            try exec("COMMIT")
            scrubLegacyIndex()
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// What `forHash` the saved description of a file was made from, or nil when it has none.
    func descriptionHash(id: Int64) -> String? {
        lock.lock(); defer { lock.unlock() }
        var found: String?
        try? query("SELECT for_hash FROM description WHERE file_id = ?", [.int(id)]) { found = Self.text($0, 0); return false }
        return found
    }

    /// The description of a file, or nil.
    func description(id: Int64) -> FilerDescription? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerDescription?
        try? query("SELECT text, source, fields, model FROM description WHERE file_id = ?", [.int(id)]) { s in
            let fields = (try? JSONSerialization.jsonObject(with: Data(Self.text(s, 2).utf8))) as? [String: String] ?? [:]
            found = FilerDescription(text: Self.text(s, 0), source: Self.text(s, 1), fields: fields, model: sqlite3_column_type(s, 3) == SQLITE_NULL ? nil : Self.text(s, 3))
            return false
        }
        return found
    }

    /// Every stored description vector (file id and unit-length floats), at most `limit`, newest description first. Used by search by meaning.
    func vectors(limit: Int = 20_000) -> [(id: Int64, vector: [Float])] {
        lock.lock(); defer { lock.unlock() }
        var out: [(Int64, [Float])] = []
        try? query("SELECT file_id, vec FROM description WHERE vec IS NOT NULL ORDER BY described_at DESC LIMIT ?", [.int(Int64(limit))]) { s in
            let count = Int(sqlite3_column_bytes(s, 1))
            guard count > 0, count % MemoryLayout<Float>.size == 0, let raw = sqlite3_column_blob(s, 1) else { return true }
            let floats = Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: count / MemoryLayout<Float>.size))
            out.append((sqlite3_column_int64(s, 0), floats))
            return true
        }
        return out
    }

    /// Rows by id, in the order given.
    func rows(ids: [Int64]) -> [FilerFileRow] {
        guard !ids.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var byID: [Int64: FilerFileRow] = [:]
        try? query("SELECT \(Self.columns("f")) FROM file f WHERE f.id IN (\(ids.map { _ in "?" }.joined(separator: ", ")))", ids.map { .int($0) }) {
            let row = Self.fileRow($0)
            byID[row.id] = row
            return true
        }
        return ids.compactMap { byID[$0] }
    }

    /// Files whose description was made from an older version of the file than the one on disk now.
    func staleDescriptionCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("""
            SELECT COUNT(*) FROM file f JOIN description d ON d.file_id = f.id WHERE f.read_state IN ('new', 'waiting') AND f.origin != 'bench'
            """)) ?? 0)
    }

    // MARK: reads

    func count(folderID: String? = nil) -> Int {
        lock.lock(); defer { lock.unlock() }
        if let folderID { return Int((try? scalar("SELECT COUNT(*) FROM file WHERE folder_id = ?", [.text(folderID)])) ?? 0) }
        return Int((try? scalar("SELECT COUNT(*) FROM file WHERE origin != 'bench'")) ?? 0)
    }

    func row(path: String) -> FilerFileRow? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerFileRow?
        try? query("SELECT \(Self.columns("f")) FROM file f WHERE f.path = ?", [.text(path)]) { found = Self.fileRow($0); return false }
        return found
    }

    /// The newest `added` time of a folder's files (when Filer first saw its latest file), or nil when it has none.
    func latestAdded(folderID: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        var value: Double?
        try? query("SELECT MAX(added) FROM file WHERE folder_id = ?", [.text(folderID)]) {
            if sqlite3_column_type($0, 0) != SQLITE_NULL { value = sqlite3_column_double($0, 0) }
            return false
        }
        return value
    }

    /// Newest files first when `query` is empty; otherwise the files whose NAME matches every word of it (the last as a prefix), then,
    /// if none do, names that contain the text. Bounded by `limit`.
    func list(query: String?, folderID: String? = nil, limit: Int, offset: Int = 0) -> [FilerFileRow] {
        lock.lock(); defer { lock.unlock() }
        let limit = max(1, min(limit, 1_000))
        var rows: [FilerFileRow] = []
        let folderClause = folderID == nil ? "" : " AND f.folder_id = ?"
        let folderBind: [FilerBind] = folderID.map { [.text($0)] } ?? []
        let columns = Self.columns("f")
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            try? self.query("SELECT \(columns) FROM file f WHERE f.origin != 'bench'\(folderClause) ORDER BY f.modified DESC, f.id DESC LIMIT ? OFFSET ?",
                            folderBind + [.int(Int64(limit)), .int(Int64(offset))]) { rows.append(Self.fileRow($0)); return true }
            return rows
        }
        if let match = FilerSearch.matchQuery(trimmed) {
            try? self.query("""
                SELECT \(columns) FROM file_fts JOIN file f ON f.id = file_fts.rowid
                WHERE file_fts MATCH ? AND f.origin != 'bench'\(folderClause) ORDER BY rank, f.modified DESC LIMIT ? OFFSET ?
                """, [.text(match)] + folderBind + [.int(Int64(limit)), .int(Int64(offset))]) { rows.append(Self.fileRow($0)); return true }
        }
        if rows.isEmpty && offset == 0 {
            let escaped = trimmed.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            try? self.query("SELECT \(columns) FROM file f WHERE f.name LIKE ? ESCAPE '\\' AND f.origin != 'bench'\(folderClause) ORDER BY f.modified DESC LIMIT ?",
                            [.text("%" + escaped + "%")] + folderBind + [.int(Int64(limit))]) { rows.append(Self.fileRow($0)); return true }
        }
        return rows
    }

    /// Files whose name or description contains ANY significant word of `text`, best match first (see `FilerSearch.relaxedQuery`).
    func listRelaxed(text: String, folderID: String? = nil, limit: Int) -> [FilerFileRow] {
        guard let match = FilerSearch.relaxedQuery(text) else { return [] }
        lock.lock(); defer { lock.unlock() }
        var rows: [FilerFileRow] = []
        let folderClause = folderID == nil ? "" : " AND f.folder_id = ?"
        let folderBind: [FilerBind] = folderID.map { [.text($0)] } ?? []
        try? query("""
            SELECT \(Self.columns("f")) FROM file_fts JOIN file f ON f.id = file_fts.rowid
            WHERE file_fts MATCH ? AND f.origin != 'bench'\(folderClause) ORDER BY rank LIMIT ?
            """, [.text(match)] + folderBind + [.int(Int64(max(1, min(limit, 1_000))))]) { rows.append(Self.fileRow($0)); return true }
        return rows
    }

    /// Files already filed (a move or a copy of Filer's) under `paths` that are alike `text`, best match first. The fit pass shows them beside an arrival, so the model sees what is next
    /// door. Local text search over names and descriptions: a record carries no vector.
    func filedNeighbours(text: String, underPaths paths: [String], limit: Int) -> [FilerFileRow] {
        guard limit > 0, !paths.isEmpty, let match = FilerSearch.relaxedQuery(text) else { return [] }
        lock.lock(); defer { lock.unlock() }
        var rows: [FilerFileRow] = []
        let clause = paths.map { _ in "f.path LIKE ? ESCAPE '\\'" }.joined(separator: " OR ")
        let binds: [FilerBind] = paths.map { path in
            let escaped = (path.hasSuffix("/") ? path : path + "/").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            return .text(escaped + "%")
        }
        try? query("""
            SELECT \(Self.columns("f")) FROM file_fts JOIN file f ON f.id = file_fts.rowid
            WHERE file_fts MATCH ? AND f.origin = 'filed' AND (\(clause)) ORDER BY rank LIMIT ?
            """, [.text(match)] + binds + [.int(Int64(min(limit, 100)))]) { rows.append(Self.fileRow($0)); return true }
        return rows
    }

    /// Folds the write-ahead log into the database file (so a reader of the file, or a scrub test, sees everything).
    func checkpoint() {
        lock.lock(); defer { lock.unlock() }
        _ = try? exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func databaseBytes() -> Int64 {
        var info = stat()
        return lstat(databaseURL.path, &info) == 0 ? Int64(info.st_size) : 0
    }
}
