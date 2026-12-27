// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §3, §4, §6, §9). The store: one SQLite file (system SQLite3, FTS5 trigram) of
// everything the Clipboard Organizer keeps. TEST-LINKED; no network code, and it NEVER reads a pasteboard (§1.2).
//
// THE STORE IS SENSITIVE DATA, so the file is protected the way `LuskoOrganizerIndex.swift` protects its index, and a little more:
//   * Its folder is `0700`, the database `0600`, opened with NOFOLLOW; a link or special file in its place is refused. `clips.sqlite` and
//     `images/` are excluded from backups.
//   * `secure_delete` is on and so is FTS5's own `secure-delete`; the journal is a rollback journal (a WAL keeps old pages until a checkpoint).
//     That clears the live file. It does not wipe old APFS blocks, so the words are "removed from the database", never "securely erased".
//   * A database from a NEWER build is refused and left alone. One that fails `quick_check` is MOVED to `clips.unreadable-<time>.sqlite`,
//     never deleted, and a fresh store takes its place.
//   * Every query is parameterised, and a search runs under a deadline.
//   * Nothing about a row is ever logged.
//
// Deleting 50 or more rows takes the bulk path (§9.1): FTS `secure-delete` is switched off for the delete, the index is optimised, the switch
// is put back, then the file is vacuumed. Row by row with it on, deleting 25,000 rows took 302 s; this takes 1.7 s.
//
// The column a row is filed under and the classifier version are plain values handed in; the set of columns belongs to the classifier.

import CryptoKit
import Foundation
import SQLite3

final class LuskoClipStore: @unchecked Sendable {
    static let fileName = "clips.sqlite"
    static let bulkDeleteThreshold = 50
    /// One rich flavour (RTF or HTML) is kept whole or not at all, up to this size (§3.5).
    static let maxFlavourBytes = 8 * 1_024 * 1_024

    let directory: URL
    let imagesDirectory: URL
    /// Set when a database that failed its check was moved aside while opening.
    private(set) var quarantinedFile: URL?
    var db: OpaquePointer?
    let lock = NSRecursiveLock()
    private var depth = 0
    /// Told after every change to a collection or a membership, so `collections.json` can follow (§4.2). It only schedules; it never does work.
    var onCollectionsChanged: (() -> Void)?
    /// What was saved before an update. Every removal here reaches it too; nil in the test binary.
    var recoveryPaths = LuskoRecoveryPaths.live

    var databaseURL: URL { directory.appendingPathComponent(Self.fileName) }

    init(directory: URL) throws {
        // The folders above are the system's (/var is a link to /private/var); only the file itself must not be one.
        try LuskoOrganizerSecureFile.makePrivateDirectory(directory)
        self.directory = LuskoOrganizerSecureFile.realDirectory(directory)
        imagesDirectory = self.directory.appendingPathComponent("images", isDirectory: true)
        try LuskoOrganizerSecureFile.makePrivateDirectory(imagesDirectory)
        try open()
        Self.excludeFromBackup(imagesDirectory)
    }

    deinit { close() }

    // MARK: Connection

    private func open() throws {
        var info = stat()
        if lstat(databaseURL.path, &info) == 0, (info.st_mode & S_IFMT) != S_IFREG { throw LuskoClipError.refused("the clip database is a link or a special file") }
        try connect()
        let version: Int64
        do {
            version = try scalar("PRAGMA user_version") ?? 0
        } catch {
            // Not a database at all.
            try quarantine()
            try connect()
            try prepare(existingVersion: 0)
            return
        }
        if version > Int64(LuskoClipSchema.version) {
            close()
            throw LuskoClipError.newerSchema(found: Int(version), supported: Int(LuskoClipSchema.version))
        }
        if version != 0, (try? text("PRAGMA quick_check")) != "ok" {
            try quarantine()
            try connect()
            try prepare(existingVersion: 0)
            return
        }
        try prepare(existingVersion: version)
    }

    private func connect() throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let why = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            if let handle { sqlite3_close(handle) }
            throw LuskoClipError.cannotOpen(why)
        }
        db = handle
        chmod(databaseURL.path, 0o600)
        sqlite3_busy_timeout(handle, 2_000)
    }

    /// The per-connection settings. They run only once the file has proved to be a database of ours, because on a file that is not one
    /// even a PRAGMA fails, and that failure must reach the check in `open()` and not abort it.
    private func prepare(existingVersion: Int64) throws {
        try exec("PRAGMA secure_delete = ON")
        try exec("PRAGMA trusted_schema = OFF")
        try exec("PRAGMA foreign_keys = ON")
        try exec("PRAGMA temp_store = MEMORY")
        try exec("PRAGMA cache_size = -2048")
        try exec("PRAGMA journal_mode = DELETE")
        try exec("PRAGMA synchronous = NORMAL")
        if existingVersion == 0 {
            try createSchema()
        } else if existingVersion < Int64(LuskoClipSchema.version) {
            do { try upgrade(from: existingVersion) } catch { close(); throw error }
        }
        // A bulk delete that was interrupted could have left the FTS switch off. It is checked on every open, and a SQLite without it cannot
        // keep the promise of §4.1, so the store refuses to open and upstream's window stays.
        do { try exec(LuskoClipSchema.ftsSecureDeleteOn) } catch { close(); throw LuskoClipError.unsupportedSQLite("FTS5 secure-delete") }
        guard ftsSecureDeleteEnabled() else { close(); throw LuskoClipError.unsupportedSQLite("FTS5 secure-delete") }
        chmod(databaseURL.path, 0o600)
        Self.excludeFromBackup(databaseURL)
        expireUpgradeBackups()
    }

    private func createSchema() throws {
        try exec("BEGIN IMMEDIATE")
        do {
            do { try exec(LuskoClipSchema.ddl) } catch let LuskoClipError.sql(why) where why.lowercased().contains("tokenizer") || why.lowercased().contains("fts5") {
                throw LuskoClipError.unsupportedSQLite(why)
            }
            try exec(LuskoClipSchema.ftsSecureDeleteOn)
            try exec("PRAGMA user_version = \(LuskoClipSchema.version)")
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            close()
            throw error
        }
    }

    /// Moves a database that cannot be read, and its journal, to `clips.unreadable-<time>.sqlite`. Never a delete.
    private func quarantine() throws {
        close()
        let stamp = Self.stampFormatter.string(from: Date())
        var target = directory.appendingPathComponent("clips.unreadable-\(stamp).sqlite")
        var suffix = 1
        while FileManager.default.fileExists(atPath: target.path) {
            target = directory.appendingPathComponent("clips.unreadable-\(stamp)-\(suffix).sqlite"); suffix += 1
        }
        guard rename(databaseURL.path, target.path) == 0 else { throw LuskoClipError.refused("could not move the unreadable database aside") }
        // A leftover journal belongs to the old file; applied to the new one it would corrupt it.
        let journal = databaseURL.path + "-journal"
        var leftover = stat()
        if lstat(journal, &leftover) == 0 { _ = rename(journal, target.path + "-journal") }
        chmod(target.path, 0o600)
        quarantinedFile = target
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }()

    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if let db { sqlite3_close(db) }
        db = nil
    }

    /// Whether FTS5 will overwrite the text of a row it deletes. Read from the setting stored in the file itself.
    func ftsSecureDeleteEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (try? scalar("SELECT CAST(v AS INTEGER) FROM items_fts_config WHERE k = 'secure-delete'")) == 1
    }

    /// The status line's counts, over this connection. See `LuskoClipStatus.inProcess`.
    func fillStatus(_ status: inout LuskoClipStatus) {
        lock.lock(); defer { lock.unlock() }
        func count(_ sql: String) -> Int { Int((try? scalar(sql)) ?? 0) }
        status.schema = count("PRAGMA user_version")
        status.items = count("SELECT count(*) FROM items")
        status.inHistory = count("SELECT count(*) FROM items WHERE in_history = 1")
        status.inUpstream = count("SELECT count(*) FROM items WHERE in_upstream = 1")
        status.collections = count("SELECT count(*) FROM collections WHERE deleted_at IS NULL")
        status.richRows = count("SELECT count(*) FROM item_rich")
        status.reviewItems = count("SELECT count(*) FROM ai_proposals WHERE status IN ('pending', 'filed')")
    }

    func schemaVersion() -> Int { lock.lock(); defer { lock.unlock() }; return Int((try? scalar("PRAGMA user_version")) ?? 0) }

    // MARK: Small SQL helpers (internal, so the extensions in the other files can use them)

    func fail(_ context: String) -> LuskoClipError {
        LuskoClipError.sql("\(context): \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")")
    }

    func exec(_ sql: String) throws {
        guard let db else { throw LuskoClipError.sql("the store is closed") }
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let why = message.map { String(cString: $0) } ?? "failed"
            sqlite3_free(message)
            throw LuskoClipError.sql(why)
        }
    }

    func scalar(_ sql: String, _ values: [FilerBind] = []) throws -> Int64? {
        var found: Int64?
        try query(sql, values, deadline: nil) { found = sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : sqlite3_column_int64($0, 0); return false }
        return found
    }

    func text(_ sql: String, _ values: [FilerBind] = []) throws -> String? {
        var found: String?
        try query(sql, values, deadline: nil) { found = Self.text($0, 0); return false }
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

    /// Runs a statement that returns no rows; the number of rows it changed.
    @discardableResult
    func run(_ sql: String, _ values: [FilerBind] = []) throws -> Int {
        guard let db else { throw LuskoClipError.sql("the store is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw fail("prepare") }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw fail("step") }
        return Int(sqlite3_changes(db))
    }

    private final class DeadlineBox {
        let deadline: Date
        let cancelled: (() -> Bool)?
        init(_ deadline: Date, _ cancelled: (() -> Bool)?) { self.deadline = deadline; self.cancelled = cancelled }
    }

    /// Runs a query, under a deadline when one is given, and hands each row to `row` (return false to stop).
    func query(_ sql: String, _ values: [FilerBind], deadline: Date?, cancelled: (() -> Bool)? = nil, _ row: (OpaquePointer) -> Bool) throws {
        guard let db else { throw LuskoClipError.sql("the store is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw fail("prepare") }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        var holder: Unmanaged<DeadlineBox>?
        if let deadline {
            holder = Unmanaged.passRetained(DeadlineBox(deadline, cancelled))
            sqlite3_progress_handler(db, 2_000, { context in
                guard let context else { return 0 }
                let box = Unmanaged<DeadlineBox>.fromOpaque(context).takeUnretainedValue()
                return Date() > box.deadline || box.cancelled?() == true ? 1 : 0
            }, holder?.toOpaque())
        }
        defer { if deadline != nil { sqlite3_progress_handler(db, 0, nil, nil); holder?.release() } }
        if let deadline, Date() > deadline { throw LuskoClipError.timedOut }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { if let statement, !row(statement) { return }; continue }
            if code == SQLITE_DONE { return }
            if code == SQLITE_INTERRUPT { throw LuskoClipError.timedOut }
            throw fail("step")
        }
    }

    /// One transaction; nested calls join the outer one.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if depth > 0 { return try body() }
        try exec("BEGIN IMMEDIATE")
        depth += 1
        defer { depth -= 1 }
        do {
            let value = try body()
            try exec("COMMIT")
            return value
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    static func int(_ statement: OpaquePointer, _ column: Int32) -> Int64? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_int64(statement, column)
    }

    static func real(_ statement: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }

    static func chunks<T>(_ values: [T], size: Int = 400) -> [[T]] {
        stride(from: 0, to: values.count, by: size).map { Array(values[$0..<min($0 + size, values.count)]) }
    }

    static func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }

    // MARK: Hashes

    static func contentHash(text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
    static func contentHash(bytes: Data) -> String { hex(SHA256.hash(data: bytes)) }
    static func contentHash(paths: [String]) -> String { hex(SHA256.hash(data: Data(paths.joined(separator: "\n").utf8))) }
    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    // MARK: Rows

    /// The columns every list, search and collection read selects, in this order. Every reader takes a field by NAME, from here, so a column
    /// added to the end can never shift what a later reader sees (R2, RM10).
    enum RowField: Int32, CaseIterable {
        case id, kind, column, preview, imageName, imageWidth, imageHeight, sourceBundleID, lastCopiedAt, pinnedAt, inHistory, inUpstream, hasRich, copyCount,
             cleanURL, colorRGBA, excerpt, pinLabel, codeLanguage

        var sql: String {
            switch self {
            case .id: return "i.id"
            case .kind: return "i.kind"
            case .column: return "COALESCE(i.column_user, i.column_auto)"
            case .preview: return "i.preview"
            case .imageName: return "i.image_name"
            case .imageWidth: return "i.image_width"
            case .imageHeight: return "i.image_height"
            case .sourceBundleID: return "i.source_bundle_id"
            case .lastCopiedAt: return "i.last_copied_at"
            case .pinnedAt: return "i.pinned_at"
            case .inHistory: return "i.in_history"
            case .inUpstream: return "i.in_upstream"
            case .hasRich: return "i.has_rich"
            case .copyCount: return "i.copy_count"
            case .cleanURL: return "i.clean_url"
            case .colorRGBA: return "i.color_rgba"
            case .excerpt: return "i.excerpt"
            case .pinLabel: return "i.pin_label"
            case .codeLanguage: return "i.code_language"
            }
        }
    }

    /// What `item(id:)` selects after the row fields.
    enum ItemField: Int32, CaseIterable {
        case origin, contentHash, body, filePaths, upstreamID, columnAuto, columnUser, classifierVersion, firstCopiedAt, lastPastedAt, aiNever

        var sql: String {
            switch self {
            case .origin: return "i.origin"
            case .contentHash: return "i.content_hash"
            case .body: return "i.body"
            case .filePaths: return "i.file_paths"
            case .upstreamID: return "i.upstream_id"
            case .columnAuto: return "i.column_auto"
            case .columnUser: return "i.column_user"
            case .classifierVersion: return "i.classifier_version"
            case .firstCopiedAt: return "i.first_copied_at"
            case .lastPastedAt: return "i.last_pasted_at"
            case .aiNever: return "i.ai_never"
            }
        }
    }

    /// What `collectionPage` selects after the row fields.
    enum MemberField: Int32, CaseIterable {
        case membershipID, title, sortKey, confirmed

        var sql: String {
            switch self {
            case .membershipID: return "m.id"
            case .title: return "m.title"
            case .sortKey: return "m.sort_key"
            case .confirmed: return "m.confirmed"
            }
        }
    }

    static let rowColumns = RowField.allCases.map(\.sql).joined(separator: ", ")
    /// Where the fields that follow `rowColumns` start.
    static let rowFieldCount = Int32(RowField.allCases.count)
    static let itemColumns = ItemField.allCases.map(\.sql).joined(separator: ", ")
    static let memberColumns = MemberField.allCases.map(\.sql).joined(separator: ", ")

    static func text(_ s: OpaquePointer, _ field: RowField) -> String? { text(s, field.rawValue) }
    static func text(_ s: OpaquePointer, _ field: ItemField) -> String? { text(s, rowFieldCount + field.rawValue) }
    static func text(_ s: OpaquePointer, _ field: MemberField) -> String? { text(s, rowFieldCount + field.rawValue) }
    static func real(_ s: OpaquePointer, _ field: ItemField) -> Double? { real(s, rowFieldCount + field.rawValue) }
    static func int(_ s: OpaquePointer, _ field: ItemField) -> Int64? { int(s, rowFieldCount + field.rawValue) }
    static func real(_ s: OpaquePointer, _ field: MemberField) -> Double? { real(s, rowFieldCount + field.rawValue) }
    static func int(_ s: OpaquePointer, _ field: MemberField) -> Int64? { int(s, rowFieldCount + field.rawValue) }

    static func row(_ s: OpaquePointer) -> LuskoClipRow {
        func int(_ field: RowField) -> Int64? { Self.int(s, field.rawValue) }
        func real(_ field: RowField) -> Double? { Self.real(s, field.rawValue) }
        var row = LuskoClipRow(id: text(s, .id) ?? "", kind: LuskoClipKind(rawValue: text(s, .kind) ?? "") ?? .text, column: text(s, .column) ?? "", preview: text(s, .preview) ?? "",
                            imageName: text(s, .imageName), imageWidth: int(.imageWidth).map(Int.init), imageHeight: int(.imageHeight).map(Int.init),
                            sourceBundleID: text(s, .sourceBundleID), lastCopiedAt: Date(timeIntervalSince1970: real(.lastCopiedAt) ?? 0),
                            pinnedAt: real(.pinnedAt).map { Date(timeIntervalSince1970: $0) }, inHistory: (int(.inHistory) ?? 0) != 0, inUpstream: (int(.inUpstream) ?? 0) != 0,
                            hasRich: (int(.hasRich) ?? 0) != 0, copyCount: Int(int(.copyCount) ?? 0), cleanURL: text(s, .cleanURL), colorRGBA: text(s, .colorRGBA),
                            excerpt: text(s, .excerpt), pinLabel: text(s, .pinLabel), codeLanguage: text(s, .codeLanguage))
        // A Code row carries its syntax runs (R11): the excerpt only, at most 500 characters, scanned here on the store queue and never on a draw.
        if row.column == LuskoClipColumn.code.rawValue, let excerpt = row.excerpt, !excerpt.isEmpty {
            let language = LuskoClipCodeOptions.autoDetect() ? (row.codeLanguage ?? LuskoClipCodeTokens.guess(excerpt)) : nil
            row.codeLanguage = language
            row.codeTokens = LuskoClipCodeTokens.lines(excerpt: excerpt, language: language)
        }
        return row
    }

    func count(inHistoryOnly: Bool = false) -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar(inHistoryOnly ? "SELECT count(*) FROM items WHERE in_history = 1" : "SELECT count(*) FROM items")) ?? 0)
    }

    func databaseBytes() -> Int64 {
        var info = stat()
        return lstat(databaseURL.path, &info) == 0 ? Int64(info.st_size) : 0
    }

    /// A page of rows, newest first, after `cursor`: keyset on `(last_copied_at, id)`, never an offset (§9.3).
    func page(column: String? = nil, scope: LuskoClipScope = .history, after cursor: LuskoClipCursor? = nil, limit: Int = 200) throws -> [LuskoClipRow] {
        lock.lock(); defer { lock.unlock() }
        // History shows its pinned rows first (§7.1). Two keyset runs that need no new index: the pinned rows (few), then the rest, each by
        // `(last_copied_at DESC, id)`. The cursor says which run it is in, so no row is lost or repeated at a page boundary.
        guard scope == .history else { return try pageRows(column: column, scope: scope, extra: nil, after: cursor, limit: limit) }
        var rows: [LuskoClipRow] = []
        if cursor?.pinned != false {
            rows = try pageRows(column: column, scope: scope, extra: "i.pinned_at IS NOT NULL", after: cursor, limit: limit)
        }
        if rows.count < limit {
            let rest = cursor?.pinned == false ? cursor : nil
            rows += try pageRows(column: column, scope: scope, extra: "i.pinned_at IS NULL", after: rest, limit: limit - rows.count)
        }
        return rows
    }

    /// One keyset run. The caller holds the lock.
    func pageRows(column: String?, scope: LuskoClipScope, extra: String?, after cursor: LuskoClipCursor?, limit: Int) throws -> [LuskoClipRow] {
        let statement = pageStatement(column: column, scope: scope, extra: extra, after: cursor, limit: limit)
        var rows: [LuskoClipRow] = []
        try query(statement.sql, statement.binds, deadline: nil) { rows.append(Self.row($0)); return true }
        return rows
    }

    /// The statement of one keyset run, built in ONE place so `listPagePlan` explains exactly what `pageRows` runs.
    private func pageStatement(column: String?, scope: LuskoClipScope, extra: String?, after cursor: LuskoClipCursor?, limit: Int) -> (sql: String, binds: [FilerBind]) {
        var clauses: [String] = []
        var binds: [FilerBind] = []
        Self.scopeClause(scope, &clauses, &binds)
        if let extra { clauses.append(extra) }
        if let column { clauses.append("COALESCE(i.column_user, i.column_auto) = ?"); binds.append(.text(column)) }
        if let cursor {
            clauses.append("(i.last_copied_at < ? OR (i.last_copied_at = ? AND i.id > ?))")
            binds += [.real(cursor.lastCopiedAt), .real(cursor.lastCopiedAt), .text(cursor.id)]
        }
        return ("SELECT \(Self.rowColumns) FROM items i\(clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")) ORDER BY i.last_copied_at DESC, i.id LIMIT ?",
                binds + [.int(Int64(limit))])
    }

    /// SQLite's own account of how `listPage` reads a column, one line per step. For the one test that has to tell an index from a scan, which no result can.
    func listPagePlan(column: String, scope: LuskoClipScope = .history) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        let statement = pageStatement(column: column, scope: scope, extra: "i.pinned_at IS NULL", after: nil, limit: 60)
        var lines: [String] = []
        try query("EXPLAIN QUERY PLAN " + statement.sql, statement.binds, deadline: nil) { lines.append(Self.text($0, 3) ?? ""); return true }
        return lines
    }

    func item(id: String) -> LuskoClipItem? {
        lock.lock(); defer { lock.unlock() }
        var found: LuskoClipItem?
        try? query("SELECT \(Self.rowColumns), \(Self.itemColumns) FROM items i WHERE i.id = ?", [.text(id)], deadline: nil) { s in
            let paths = Self.text(s, ItemField.filePaths).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            found = LuskoClipItem(row: Self.row(s), origin: LuskoClipOrigin(rawValue: Self.text(s, ItemField.origin) ?? "") ?? .capture,
                                  contentHash: Self.text(s, ItemField.contentHash) ?? "", body: Self.text(s, ItemField.body), filePaths: paths,
                                  upstreamID: Self.text(s, ItemField.upstreamID), columnAuto: Self.text(s, ItemField.columnAuto) ?? "",
                                  columnUser: Self.text(s, ItemField.columnUser), classifierVersion: Int(Self.int(s, ItemField.classifierVersion) ?? 0),
                                  firstCopiedAt: Date(timeIntervalSince1970: Self.real(s, ItemField.firstCopiedAt) ?? 0),
                                  lastPastedAt: Self.real(s, ItemField.lastPastedAt).map { Date(timeIntervalSince1970: $0) },
                                  aiNever: (Self.int(s, ItemField.aiNever) ?? 0) != 0)
            return false
        }
        return found
    }

    func itemID(upstreamID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return try? text("SELECT id FROM items WHERE upstream_id = ? LIMIT 1", [.text(upstreamID)])
    }

    // MARK: Writing a row

    /// Adds a row, or finds the one with the same `(kind, content_hash)`: re-copying aged-out content lands on the same row, bumping
    /// `last_copied_at` and `copy_count` (§3.2). A row added for a collection only (`inHistory == false`) that already exists is left as it is.
    @discardableResult
    func upsert(_ item: LuskoClipNewItem) throws -> LuskoClipUpsert {
        if let body = item.body, body.count > LuskoClipSchema.maxBodyCharacters { throw LuskoClipError.tooLarge }
        return try transaction {
            if let existing = try text("SELECT id FROM items WHERE kind = ? AND content_hash = ?", [.text(item.kind.rawValue), .text(item.contentHash)]) {
                if item.inHistory {
                    try run("""
                        UPDATE items SET last_copied_at = max(last_copied_at, ?1), copy_count = copy_count + 1, in_history = 1,
                          upstream_id = COALESCE(?2, upstream_id), in_upstream = CASE WHEN ?3 = 1 THEN 1 ELSE in_upstream END,
                          pin_sort = CASE WHEN pinned_at IS NULL AND ?4 IS NOT NULL THEN -max(last_copied_at, ?1) ELSE pin_sort END,
                          pinned_at = COALESCE(pinned_at, ?4), source_bundle_id = COALESCE(?5, source_bundle_id) WHERE id = ?6
                        """, [.real(item.copiedAt.timeIntervalSince1970), item.upstreamID.map { .text($0) } ?? .null, .int(item.inUpstream ? 1 : 0),
                              item.pinnedAt.map { .real($0.timeIntervalSince1970) } ?? .null, item.sourceBundleID.map { .text($0) } ?? .null, .text(existing)])
                }
                if let read = item.imageText, !read.isEmpty { try setImageText(rowID: existing, text: read) }
                return LuskoClipUpsert(id: existing, inserted: false)
            }
            let id = UUID().uuidString
            let paths = String(data: (try? JSONEncoder().encode(item.filePaths)) ?? Data("[]".utf8), encoding: .utf8)
            let when = item.copiedAt.timeIntervalSince1970
            // The guess is made once, as the row is added, from the same excerpt a card draws (R11).
            let codeLanguage = item.column == LuskoClipColumn.code.rawValue ? LuskoClipExcerpt.make(kind: item.kind, body: item.body).flatMap(LuskoClipCodeTokens.guess) : nil
            try run("""
                INSERT INTO items(id, upstream_id, in_upstream, in_history, origin, kind, column_auto, classifier_version, content_hash, body, preview, file_paths,
                  image_name, image_width, image_height, color_rgba, clean_url, source_bundle_id, first_copied_at, last_copied_at, pinned_at, excerpt, pin_sort, code_language)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [.text(id), item.upstreamID.map { .text($0) } ?? .null, .int(item.inUpstream ? 1 : 0), .int(item.inHistory ? 1 : 0), .text(item.origin.rawValue),
                      .text(item.kind.rawValue), .text(item.column), .int(Int64(item.classifierVersion)), .text(item.contentHash), item.body.map { .text($0) } ?? .null,
                      .text(String(item.preview.prefix(LuskoClipSchema.previewCharacters))), paths.map { .text($0) } ?? .null, item.imageName.map { .text($0) } ?? .null,
                      item.imageWidth.map { .int(Int64($0)) } ?? .null, item.imageHeight.map { .int(Int64($0)) } ?? .null, item.colorRGBA.map { .text($0) } ?? .null,
                      item.cleanURL.map { .text($0) } ?? .null, item.sourceBundleID.map { .text($0) } ?? .null, .real(when), .real(when),
                      item.pinnedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                      LuskoClipExcerpt.make(kind: item.kind, body: item.body).map { .text($0) } ?? .null,
                      item.pinnedAt == nil ? .null : .real(-when), codeLanguage.map { .text($0) } ?? .null])
            guard let db else { throw LuskoClipError.sql("closed") }
            let rowid = sqlite3_last_insert_rowid(db)
            let indexed = LuskoClipSearch.indexText(kind: item.kind, body: item.body, filePaths: item.filePaths, imageWidth: item.imageWidth, imageHeight: item.imageHeight,
                                                    imageText: item.imageText)
            try run("INSERT INTO items_fts(rowid, body) VALUES(?,?)", [.int(rowid), .text(indexed)])
            return LuskoClipUpsert(id: id, inserted: true)
        }
    }

    func setPinned(_ id: String, at date: Date?) throws {
        lock.lock(); defer { lock.unlock() }
        // The pin's place and label belong to the pin: a new pin takes `-last_copied_at`, which is today's visible order, and unpinning takes both away.
        try run("""
            UPDATE items SET pinned_at = ?1, pin_sort = CASE WHEN ?1 IS NULL THEN NULL ELSE COALESCE(pin_sort, -last_copied_at) END,
              pin_label = CASE WHEN ?1 IS NULL THEN NULL ELSE pin_label END WHERE id = ?2
            """, [date.map { .real($0.timeIntervalSince1970) } ?? .null, .text(id)])
    }

    /// The person's own column wins over the classifier's; nil takes it back.
    func setUserColumn(_ id: String, _ column: String?) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET column_user = ? WHERE id = ?", [column.map { .text($0) } ?? .null, .text(id)])
    }

    func reclassify(_ id: String, column: String, version: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET column_auto = ?, classifier_version = ? WHERE id = ?", [.text(column), .int(Int64(version)), .text(id)])
    }

    func markPasted(_ id: String, at date: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET last_pasted_at = ? WHERE id = ?", [.real(date.timeIntervalSince1970), .text(id)])
    }

    // MARK: Images

    /// Text read in an image after its row was made: the row's index entry is written again. Deleting the row takes it with it.
    func setImageText(upstreamID: String, text: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard let id = itemID(upstreamID: upstreamID) else { return }
        try transaction { try setImageText(rowID: id, text: text) }
    }

    /// Call inside a transaction. Does nothing for a row that is not an image.
    private func setImageText(rowID: String, text: String) throws {
        guard let item = item(id: rowID), item.row.kind == .image,
              let rowid = try scalar("SELECT rowid_alias FROM items WHERE id = ?", [.text(rowID)]) else { return }
        let indexed = LuskoClipSearch.indexText(kind: .image, body: nil, filePaths: [], imageWidth: item.row.imageWidth,
                                                imageHeight: item.row.imageHeight, imageText: text)
        try run("DELETE FROM items_fts WHERE rowid = ?", [.int(rowid)])
        try run("INSERT INTO items_fts(rowid, body) VALUES(?,?)", [.int(rowid), .text(indexed)])
    }

    /// What was read in an image row, as the index folded it; nil when nothing was.
    func imageText(id: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        let indexed = try? text("SELECT body FROM items_fts WHERE rowid = (SELECT rowid_alias FROM items WHERE id = ? AND kind = 'image')", [.text(id)])
        guard let indexed, let line = indexed.firstIndex(of: "\n") else { return nil }
        return String(indexed[indexed.index(after: line)...])
    }

    /// The file name an image is stored under, which must be a bare name: nothing here follows a path out of `images/`.
    static func isSafeImageName(_ name: String) -> Bool {
        !name.isEmpty && name == (name as NSString).lastPathComponent && !name.hasPrefix(".") && !name.contains("/")
    }

    func imageURL(_ name: String) -> URL? { Self.isSafeImageName(name) ? imagesDirectory.appendingPathComponent(name) : nil }

    /// Writes PNG bytes as `images/<sha256>.png` (private, atomic) and returns the name and the hash.
    func storeImage(pngData: Data) throws -> (name: String, hash: String) {
        let hash = Self.contentHash(bytes: pngData)
        let name = hash + ".png"
        if let url = imageURL(name) { try LuskoOrganizerSecureFile.write(pngData, to: url) }
        return (name, hash)
    }

    /// Removes the image file of every name in `names` that no row references any more.
    private func releaseImages(_ names: Set<String>) {
        for name in names {
            guard (try? scalar("SELECT count(*) FROM items WHERE image_name = ?", [.text(name)])) == 0, let url = imageURL(name) else { continue }
            LuskoOrganizerSecureFile.remove(url)
        }
    }

    /// Removes every file in `images/` that no row names (used after an erase).
    func sweepImages() {
        lock.lock(); defer { lock.unlock() }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: imagesDirectory.path)) ?? []
        releaseImages(Set(names))
    }

    // MARK: Removing rows

    /// Physically removes rows with everything that hangs off them: the text index, memberships, proposals, the rich payload (by
    /// `ON DELETE CASCADE`, which is why `foreign_keys` is on) and any image no other row uses. 50 rows or more take the bulk path.
    @discardableResult
    func purge(_ ids: [String]) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return 0 }
        // The saved copies first: after a crash in between, the clip is still here to delete again.
        var saved = LuskoRecovery.ClipRemoval(rowIDs: Set(unique))
        for chunk in Self.chunks(unique) {
            try query("SELECT upstream_id FROM items WHERE upstream_id IS NOT NULL AND id IN (\(Self.marks(chunk.count)))",
                      chunk.map { .text($0) }, deadline: nil) { if let id = Self.text($0, 0) { saved.historyIDs.insert(id.uppercased()) }; return true }
        }
        LuskoRecovery.forget(saved, paths: recoveryPaths)
        LuskoBackupScrub.record(.init(ids: saved.historyIDs, texts: try bodies(unique), collections: true), paths: recoveryPaths)
        let bulk = unique.count >= Self.bulkDeleteThreshold
        var names = Set<String>()
        var removed = 0
        var memberships = 0
        if bulk { try exec("BEGIN IMMEDIATE"); depth += 1 }
        do {
            if bulk { try exec(LuskoClipSchema.ftsSecureDeleteOff) }
            removed = try deleteRows(unique, collectingImages: &names, memberships: &memberships, inTransaction: !bulk)
            if bulk {
                try exec("INSERT INTO items_fts(items_fts) VALUES('optimize')")
                try exec(LuskoClipSchema.ftsSecureDeleteOn)
                try exec("COMMIT"); depth -= 1
            }
        } catch {
            if bulk { try? exec("ROLLBACK"); depth -= 1 }
            throw error
        }
        releaseImages(names)
        if bulk { try exec("VACUUM"); chmod(databaseURL.path, 0o600) }
        // A row held by a collection went, and its membership with it.
        if memberships > 0 { onCollectionsChanged?() }
        return removed
    }

    /// The text of the rows `ids`.
    func bodies(_ ids: [String]) throws -> [String] {
        var found: [String] = []
        for chunk in Self.chunks(ids) {
            try query("SELECT body FROM items WHERE body IS NOT NULL AND id IN (\(Self.marks(chunk.count)))",
                      chunk.map { .text($0) }, deadline: nil) { if let body = Self.text($0, 0) { found.append(body) }; return true }
        }
        return found
    }

    private func deleteRows(_ ids: [String], collectingImages names: inout Set<String>, memberships: inout Int, inTransaction: Bool) throws -> Int {
        var collected = Set<String>()
        var members = 0
        defer { names.formUnion(collected); memberships += members }
        let work: () throws -> Int = {
            var removed = 0
            for chunk in Self.chunks(ids) {
                let binds = chunk.map { FilerBind.text($0) }
                let marks = Self.marks(chunk.count)
                try self.query("SELECT DISTINCT image_name FROM items WHERE image_name IS NOT NULL AND id IN (\(marks))", binds, deadline: nil) {
                    if let name = Self.text($0, 0) { collected.insert(name) }
                    return true
                }
                try self.run("DELETE FROM ai_proposals WHERE item_id IN (\(marks))", binds)
                members += try self.run("DELETE FROM collection_items WHERE item_id IN (\(marks))", binds)
                try self.run("DELETE FROM items_fts WHERE rowid IN (SELECT rowid_alias FROM items WHERE id IN (\(marks)))", binds)
                removed += try self.run("DELETE FROM items WHERE id IN (\(marks))", binds)
            }
            return removed
        }
        return inTransaction ? try transaction(work) : try work()
    }

    // MARK: Retention, clear

    func candidates(withImageSizes: Bool = false) throws -> [LuskoClipCandidate] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipCandidate] = []
        var images: [Int: String] = [:]
        try query("""
            SELECT i.id, i.last_copied_at, i.pinned_at IS NOT NULL,
              EXISTS(SELECT 1 FROM collection_items m WHERE m.item_id = i.id AND m.deleted_at IS NULL AND m.confirmed = 1),
              EXISTS(SELECT 1 FROM collection_items m WHERE m.item_id = i.id AND m.deleted_at IS NULL AND m.confirmed = 0),
              i.in_history, i.in_upstream, COALESCE(r.bytes, 0), COALESCE(r.captured_at, 0), i.image_name
            FROM items i LEFT JOIN item_rich r ON r.item_id = i.id
            """, [], deadline: nil) { s in
            if withImageSizes, let name = Self.text(s, 9) { images[out.count] = name }
            out.append(LuskoClipCandidate(id: Self.text(s, 0) ?? "", lastCopiedAt: sqlite3_column_double(s, 1), pinned: sqlite3_column_int64(s, 2) != 0,
                                          confirmedMember: sqlite3_column_int64(s, 3) != 0, unconfirmedMember: sqlite3_column_int64(s, 4) != 0,
                                          inHistory: sqlite3_column_int64(s, 5) != 0, inUpstream: sqlite3_column_int64(s, 6) != 0,
                                          richBytes: sqlite3_column_int64(s, 7), richCapturedAt: sqlite3_column_double(s, 8)))
            return true
        }
        for (index, name) in images {
            var info = stat()
            if let url = imageURL(name), lstat(url.path, &info) == 0 { out[index].imageBytes = Int64(info.st_size) }
        }
        return out
    }

    /// Carries out a plan from `LuskoClipRetention`.
    @discardableResult
    func apply(_ plan: LuskoClipPlan) throws -> LuskoClipRemoval {
        lock.lock(); defer { lock.unlock() }
        var removal = LuskoClipRemoval()
        // Only a Clear or a delete leaves rows here, and both take the entry out of upstream's list too: what stays in a collection is no longer upstream's.
        if !plan.leaveHistory.isEmpty {
            LuskoRecovery.forget(.init(leftHistory: Set(plan.leaveHistory)), paths: recoveryPaths)
            try transaction {
                for chunk in Self.chunks(plan.leaveHistory) {
                    removal.keptInCollections += try run("UPDATE items SET in_history = 0, in_upstream = 0, pinned_at = NULL, pin_sort = NULL, pin_label = NULL WHERE id IN (\(Self.marks(chunk.count)))", chunk.map { .text($0) })
                }
            }
        }
        if !plan.dropRich.isEmpty {
            try transaction {
                for chunk in Self.chunks(plan.dropRich) {
                    let binds = chunk.map { FilerBind.text($0) }
                    removal.richDropped += try run("DELETE FROM item_rich WHERE item_id IN (\(Self.marks(chunk.count)))", binds)
                    try run("UPDATE items SET has_rich = 0 WHERE id IN (\(Self.marks(chunk.count)))", binds)
                }
            }
        }
        removal.deleted = try purge(plan.delete)
        return removal
    }

    /// Clear (§6.3): every unprotected row copied at or before `cutoff`, including rows beyond upstream's cap. Pinned rows stay; a
    /// confirmed collection item leaves History and stays in its collection.
    @discardableResult
    func clear(throughCopiedAt cutoff: Date) throws -> LuskoClipRemoval {
        let removal = try apply(LuskoClipRetention.plan(.clear(cutoff: cutoff.timeIntervalSince1970), try candidates()))
        // The upgrade backup holds every row as it was. A Clear that left it would leave the words it cleared (S15).
        removeUpgradeBackups()
        return removal
    }

    /// The person deleted these rows from History.
    @discardableResult
    func deleteFromHistory(_ ids: [String]) throws -> LuskoClipRemoval {
        let removal = try apply(LuskoClipRetention.plan(.deleteFromHistory(ids: Set(ids)), try candidates()))
        // A person deleted a row, one or many: the upgrade backup would hold its words for up to seven days (S15).
        if removal.deleted > 0 { removeUpgradeBackups() }
        return removal
    }

    /// Runs every retention event of §6.1 that a time or a size triggers.
    @discardableResult
    func applyRetention(days: Int, historyLimit: Int = LuskoClipRetention.defaultHistoryLimit, maxImageBytes: Int64 = LuskoClipRetention.defaultMaxImageBytes,
                        maxRichBytes: Int64 = LuskoClipRetention.defaultMaxRichBytes, now: Date = Date()) throws -> LuskoClipRemoval {
        var total = LuskoClipRemoval()
        func add(_ part: LuskoClipRemoval) { total.deleted += part.deleted; total.keptInCollections += part.keptInCollections; total.richDropped += part.richDropped }
        if let cutoff = LuskoClipRetention.cutoff(days: days, now: now) { add(try apply(LuskoClipRetention.plan(.retentionDays(cutoff: cutoff), try candidates()))) }
        add(try apply(LuskoClipRetention.plan(.historyLimit(historyLimit), try candidates())))
        add(try apply(LuskoClipRetention.plan(.imageBudget(bytes: maxImageBytes), try candidates(withImageSizes: true))))
        add(try apply(LuskoClipRetention.plan(.richBudget(bytes: maxRichBytes), try candidates())))
        // A pass that took a row out also takes the backup that still holds it (S15), and an old backup goes whether or not anything was removed.
        if total.deleted > 0 { removeUpgradeBackups() } else { expireUpgradeBackups(now: now) }
        return total
    }

    /// Settings, Erase everything: every row goes, pinned and collection items too. Collection names stay.
    @discardableResult
    func eraseEverything() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var ids: [String] = []
        try query("SELECT id FROM items", [], deadline: nil) { if let id = Self.text($0, 0) { ids.append(id) }; return true }
        let removed = try purge(ids)
        sweepImages()
        removeUpgradeBackups()
        return removed
    }

    // MARK: Rich text

    /// Keeps the RTF and HTML bytes of an item that already exists and still has this content hash. Never creates or revives a row: a
    /// payload for a row that was deleted in the meantime, or whose text changed, is discarded and this returns false. A flavour over 8 MB
    /// is dropped whole, never cut, since a truncated RTF or HTML document is corrupt.
    @discardableResult
    func attachRich(itemID: String, rtf: Data?, html: Data?, contentHash: String, capturedAt: Date = Date()) throws -> Bool {
        let rtf = rtf.flatMap { $0.count <= Self.maxFlavourBytes ? $0 : nil }
        let html = html.flatMap { $0.count <= Self.maxFlavourBytes ? $0 : nil }
        guard rtf != nil || html != nil else { return false }
        return try transaction {
            let changed = try run("""
                INSERT OR REPLACE INTO item_rich(item_id, rtf, html, bytes, content_hash, captured_at)
                SELECT ?, ?, ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM items WHERE id = ? AND content_hash = ?)
                """, [.text(itemID), rtf.map { .blob($0) } ?? .null, html.map { .blob($0) } ?? .null, .int(Int64((rtf?.count ?? 0) + (html?.count ?? 0))),
                      .text(contentHash), .real(capturedAt.timeIntervalSince1970), .text(itemID), .text(contentHash)])
            guard changed > 0 else { return false }
            try run("UPDATE items SET has_rich = 1 WHERE id = ?", [.text(itemID)])
            return true
        }
    }

    func rich(forItem id: String) -> (rtf: Data?, html: Data?)? {
        lock.lock(); defer { lock.unlock() }
        var found: (Data?, Data?)?
        try? query("SELECT rtf, html FROM item_rich WHERE item_id = ?", [.text(id)], deadline: nil) { s in
            func blob(_ column: Int32) -> Data? {
                guard sqlite3_column_type(s, column) == SQLITE_BLOB, let bytes = sqlite3_column_blob(s, column) else { return nil }
                return Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, column)))
            }
            found = (blob(0), blob(1))
            return false
        }
        return found
    }

    /// Settings, "Remove stored formatting": every RTF and HTML payload goes and every row stays, plain text and all. Pinned and collection rows too,
    /// because the person asked for exactly this. A large removal vacuums so the file shrinks and the bytes are not left in free pages.
    @discardableResult
    func removeAllRich() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        LuskoRecovery.forget(.init(formatting: true), paths: recoveryPaths)
        let removed = try transaction { () -> Int in
            let count = try run("DELETE FROM item_rich")
            try run("UPDATE items SET has_rich = 0 WHERE has_rich = 1")
            return count
        }
        if removed >= Self.bulkDeleteThreshold { try exec("VACUUM"); chmod(databaseURL.path, 0o600) }
        // The backup keeps every payload this just removed.
        removeUpgradeBackups()
        return removed
    }

    func richBytesTotal() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        return (try? scalar("SELECT COALESCE(SUM(bytes), 0) FROM item_rich")) ?? 0
    }

    func richCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("SELECT count(*) FROM item_rich")) ?? 0)
    }
}
