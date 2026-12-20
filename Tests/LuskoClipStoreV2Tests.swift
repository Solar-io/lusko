// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R2 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.6, §6.2: RM6 to RM13, RM26; criterion 22). Store version 2: the upgrade from a build 3637
// file, its backup, the excerpt, pins, and the reads the column panel needs. Run with `./build.sh --test-suite=lusko-clip`; the mutation record is
// `Tests/LuskoClipMutations.sh`. The version 1 file is built from `v1DDL` below, a LITERAL copy of the schema at 583a9c09. It is never read from
// `LuskoClipSchema`, or the upgrade test would prove nothing. Expectations are hand-worked values.

import Combine
import Foundation
import SQLite3

enum LuskoClipStoreV2Tests {
    /// Registered by `LuskoClipStoreTests.run`, which counts them in its `expectedCases`.
    static let cases: [(String, (TestSuite) -> Void)] = [
        ("ClipExcerpt.shape", excerptShape),
        ("ClipStore.insertWritesExcerpt", insertWritesExcerpt),
        ("ClipStore.upgradeKeepsEverything", upgradeKeepsEverything),
        ("ClipStore.upgradedSchemaEqualsFresh", upgradedSchemaEqualsFresh),
        ("ClipStore.upgradeInterruptedLeavesTheOldFile", upgradeInterruptedLeavesTheOldFile),
        ("ClipStore.upgradeKeepsPinOrder", upgradeKeepsPinOrder),
        ("ClipStore.backupFailureLeavesTheOldFile", backupFailureLeavesTheOldFile),
        ("ClipStore.upgradeFailureIsRecorded", upgradeFailureIsRecorded),
        ("ClipStore.clearRemovesBackup", clearRemovesBackup),
        ("ClipStore.backupIsPrivate", backupIsPrivate),
        ("ClipStore.everyRemovalPathRemovesBackup", everyRemovalPathRemovesBackup),
        ("ClipStore.aPersonDeletingRowsRemovesBackup", aPersonDeletingRowsRemovesBackup),
        ("ClipStore.backupExpiresAfterSevenDays", backupExpiresAfterSevenDays),
        ("ClipMirror.editReplacesExcerpt", editReplacesExcerpt),
        ("ClipStore.membershipFieldsStayPut", membershipFieldsStayPut),
        ("ClipStore.columnPageUsesItsIndex", columnPageUsesItsIndex),
        ("ClipStore.presenceAndListPage", presenceAndListPage),
        ("ClipStore.pinsListAndMove", pinsListAndMove),
        ("ClipStore.labelFollowsThePin", labelFollowsThePin),
        ("ClipSearch.groupedHoldsPerColumnLimit", groupedHoldsPerColumnLimit),
        ("ClipSearch.groupedFillsHistory", groupedFillsHistory),
        ("ClipSearch.groupedOperatorsAreLiteral", groupedOperatorsAreLiteral),
        ("ClipStore.statusLineNamesSchemaAndBackup", statusLineNamesSchemaAndBackup),
        ("ClipStore.upgradeRunsOffTheMainThread", upgradeRunsOffTheMainThread),
    ]

    private static let base = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: The version 1 schema, literal

    /// Copied by hand from `LuskoClipSchema.ddl` at 583a9c09, the schema build 3637 shipped.
    private static let v1DDL = #"""
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);

CREATE TABLE items(
  rowid_alias INTEGER PRIMARY KEY,
  id TEXT NOT NULL UNIQUE,
  upstream_id TEXT,
  in_upstream INTEGER NOT NULL DEFAULT 0,
  in_history INTEGER NOT NULL DEFAULT 1,
  origin TEXT NOT NULL,
  kind TEXT NOT NULL,
  column_auto TEXT NOT NULL,
  column_user TEXT,
  classifier_version INTEGER NOT NULL,
  content_hash TEXT NOT NULL,
  body TEXT,
  preview TEXT NOT NULL,
  file_paths TEXT,
  image_name TEXT,
  image_width INTEGER, image_height INTEGER,
  color_rgba TEXT, clean_url TEXT,
  source_bundle_id TEXT,
  first_copied_at REAL NOT NULL, last_copied_at REAL NOT NULL, last_pasted_at REAL,
  copy_count INTEGER NOT NULL DEFAULT 1,
  pinned_at REAL,
  has_rich INTEGER NOT NULL DEFAULT 0,
  ai_never INTEGER NOT NULL DEFAULT 0,
  UNIQUE(kind, content_hash)
);
CREATE INDEX items_history ON items(in_history, last_copied_at DESC, id);
CREATE INDEX items_column  ON items(in_history, column_auto, last_copied_at DESC, id);
CREATE INDEX items_upstream ON items(upstream_id);

CREATE VIRTUAL TABLE items_fts USING fts5(body, tokenize = 'trigram');

CREATE TABLE item_rich(
  item_id TEXT PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
  rtf BLOB, html BLOB,
  bytes INTEGER NOT NULL,
  content_hash TEXT NOT NULL,
  captured_at REAL NOT NULL,
  CHECK (rtf IS NOT NULL OR html IS NOT NULL)
);
CREATE INDEX item_rich_age ON item_rich(captured_at);

CREATE TABLE collections(
  id TEXT PRIMARY KEY, name TEXT NOT NULL, sort_key REAL NOT NULL,
  ai_hint TEXT, ai_excluded INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL, updated_at REAL NOT NULL, deleted_at REAL
);
CREATE TABLE collection_items(
  id TEXT PRIMARY KEY, collection_id TEXT NOT NULL REFERENCES collections(id),
  item_id TEXT NOT NULL REFERENCES items(id),
  title TEXT,
  sort_key REAL NOT NULL,
  added_by TEXT NOT NULL,
  confirmed INTEGER NOT NULL,
  created_at REAL NOT NULL, updated_at REAL NOT NULL, deleted_at REAL
);
CREATE UNIQUE INDEX collection_items_live ON collection_items(collection_id, item_id) WHERE deleted_at IS NULL;

CREATE TABLE ai_proposals(
  id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id),
  collection_id TEXT, new_name TEXT, confidence REAL NOT NULL, reason TEXT,
  model TEXT NOT NULL, created_at REAL NOT NULL, status TEXT NOT NULL
);
"""#

    // MARK: Helpers

    private static func tempDirectory() -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-v2-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A temporary `clipboard-organizer` folder, removed afterwards.
    private static func withFolder(_ body: (URL) -> Void) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        body(directory)
    }

    private static func withStore(_ suite: TestSuite, _ body: (LuskoClipStore, URL) -> Void) {
        withFolder { directory in
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "a store opens in a new folder"); return }
            body(store, directory)
            store.close()
        }
    }

    private static func q(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }

    private static func rawExec(_ file: URL, _ sql: String) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open(file.path, &handle) == SQLITE_OK else { sqlite3_close(handle); return false }
        defer { sqlite3_close(handle) }
        return sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    /// Every column of every row as text; NULL is `<null>`.
    private static func rawRows(_ file: URL, _ sql: String) -> [[String]] {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(handle); return [["<unopenable>"]] }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [["<bad sql>"]] }
        defer { sqlite3_finalize(statement) }
        var out: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "<null>" })
        }
        return out
    }

    private static func scalar(_ file: URL, _ sql: String) -> String { rawRows(file, sql).first?.first ?? "<none>" }

    private static func sha(_ url: URL) -> String { (try? Data(contentsOf: url)).map { LuskoClipStore.contentHash(bytes: $0) } ?? "unreadable" }

    private static func fileContains(_ url: URL, _ needle: String) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return data.range(of: Data(needle.utf8)) != nil
    }

    private static func anyFileContains(in directory: URL, _ needle: String) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.contains { fileContains(directory.appendingPathComponent($0), needle) }
    }

    private static func mode(_ url: URL) -> Int {
        var info = stat()
        return lstat(url.path, &info) == 0 ? Int(info.st_mode & 0o777) : -1
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The columns build 3637 had, for comparing a file before and after.
    private static let v1Columns = """
        rowid_alias, id, upstream_id, in_upstream, in_history, origin, kind, column_auto, column_user, classifier_version, content_hash, body, preview, file_paths, \
        image_name, image_width, image_height, color_rgba, clean_url, source_bundle_id, first_copied_at, last_copied_at, last_pasted_at, copy_count, pinned_at, \
        has_rich, ai_never
        """

    // MARK: A version 1 file with one of everything

    private struct V1Row {
        var id: String
        var kind = "text"
        var column = "text"
        var body: String?
        var lastCopied: Double
        var pinned: Double?
        var inHistory = 1
        var origin = "capture"
        var filePaths: String?
        var imageName: String?
        var cleanURL: String?
        var color: String?
        var hasRich = 0
        var fts: String
    }

    private static func insertV1(_ file: URL, _ row: V1Row) -> Bool {
        func opt(_ text: String?) -> String { text.map(q) ?? "NULL" }
        let preview = q(String((row.body ?? row.id).prefix(160)).replacingOccurrences(of: "\n", with: " "))
        let sql = """
            INSERT INTO items(id, in_upstream, in_history, origin, kind, column_auto, classifier_version, content_hash, body, preview, file_paths, image_name, image_width, image_height,
              color_rgba, clean_url, first_copied_at, last_copied_at, pinned_at, has_rich)
            VALUES(\(q(row.id)), 1, \(row.inHistory), \(q(row.origin)), \(q(row.kind)), \(q(row.column)), 1, \(q("hash-" + row.id)), \(opt(row.body)), \(preview), \(opt(row.filePaths)),
              \(opt(row.imageName)), \(row.imageName == nil ? "NULL" : "40"), \(row.imageName == nil ? "NULL" : "30"), \(opt(row.color)), \(opt(row.cleanURL)),
              \(row.lastCopied), \(row.lastCopied), \(row.pinned.map { String($0) } ?? "NULL"), \(row.hasRich));
            INSERT INTO items_fts(rowid, body) VALUES(last_insert_rowid(), \(q(row.fts)));
            """
        return rawExec(file, sql)
    }

    /// Makes `clips.sqlite` in `directory` exactly as build 3637 would have left it, with the rows listed in the comments.
    @discardableResult
    private static func makeV1(_ directory: URL) -> URL {
        let file = directory.appendingPathComponent("clips.sqlite")
        let t = base.timeIntervalSince1970
        var ok = rawExec(file, v1DDL + "\nINSERT INTO items_fts(items_fts, rank) VALUES('secure-delete', 1);\nPRAGMA user_version = 1;")
        let nine = (1...9).map { "l\($0)" }.joined(separator: "\n")
        let rows = [
            V1Row(id: "t-needle", body: "first line zzbackupneedle\nsecond line", lastCopied: t + 10, fts: "first line zzbackupneedle\nsecond line"),
            V1Row(id: "p-1", body: "pin one", lastCopied: t + 300, pinned: t + 300, fts: "pin one"),
            V1Row(id: "p-2", body: "pin two", lastCopied: t + 100, pinned: t + 100, fts: "pin two"),
            V1Row(id: "p-3", body: "pin three", lastCopied: t + 200, pinned: t + 200, fts: "pin three"),
            V1Row(id: "code-1", column: "code", body: nine, lastCopied: t + 50, fts: nine),
            V1Row(id: "img-1", kind: "image", column: "media", lastCopied: t + 60, imageName: "img.png", fts: "image png 40x30"),
            V1Row(id: "files-1", kind: "files", column: "file", lastCopied: t + 70, filePaths: "[\"/a/b.txt\"]", fts: "b.txt"),
            V1Row(id: "link-1", column: "link", body: "https://example.org/x?utm_source=a", lastCopied: t + 80, cleanURL: "https://example.org/x", hasRich: 1,
                  fts: "https://example.org/x?utm_source=a"),
            V1Row(id: "color-1", column: "color", body: "#ff0000", lastCopied: t + 90, color: "1.0000,0.0000,0.0000,1.0000", fts: "#ff0000"),
            V1Row(id: "snip-1", body: "snippet text", lastCopied: t + 5, inHistory: 0, origin: "snippet", fts: "snippet text"),
        ]
        for row in rows { ok = insertV1(file, row) && ok }
        ok = rawExec(file, """
            INSERT INTO item_rich(item_id, rtf, html, bytes, content_hash, captured_at) VALUES('link-1', x'7b5c72746631', NULL, 6, 'hash-link-1', \(t));
            INSERT INTO collections(id, name, sort_key, created_at, updated_at) VALUES('c1', 'Work', 1, \(t), \(t));
            INSERT INTO collection_items(id, collection_id, item_id, title, sort_key, added_by, confirmed, created_at, updated_at)
              VALUES('m1', 'c1', 'snip-1', 'Sign-off', 2.5, 'user', 1, \(t), \(t));
            INSERT INTO ai_proposals(id, item_id, collection_id, confidence, model, created_at, status) VALUES('prop-1', 't-needle', 'c1', 0.9, 'm', \(t), 'pending');
            """) && ok
        precondition(ok, "the version 1 fixture is built")
        return file
    }

    private static let history = ["p-1", "p-3", "p-2", "color-1", "link-1", "files-1", "img-1", "code-1", "t-needle"]

    // MARK: ClipExcerpt

    private static func excerptShape(_ suite: TestSuite) {
        func make(_ body: String) -> String { LuskoClipExcerpt.make(body: body) }
        suite.expect(LuskoClipExcerpt.make(kind: .image, body: "x") == nil && LuskoClipExcerpt.make(kind: .files, body: "x") == nil && LuskoClipExcerpt.make(kind: .text, body: nil) == nil,
                     "an image, a file row and a missing body have no excerpt")
        suite.expect(make("") == "" && make("  \n\t\n") == "", "a body of blanks is an empty excerpt")
        suite.expect(make("a") == "a", "one line")
        suite.expect(make("a\nb\nc\nd\ne") == "a\nb\nc\nd\ne", "five lines are all kept")
        suite.expect(make("1\n2\n3\n4\n5\n6") == "1\n2\n3\n…\n5\n6", "six lines: three, the gap marker, two")
        suite.expect(make("1\n2\n3\n4\n5\n6\n7\n8\n9") == "1\n2\n3\n…\n8\n9", "nine lines: three, the gap marker, two")
        suite.expect(make("\n\nx\ny\n\n") == "x\ny", "blank lines at the top and bottom are not text")
        suite.expect(make("a\n\nb") == "a\n\nb", "a blank line inside is kept")
        suite.expect(make("a\r\nb\r\nc") == "a\nb\nc", "CRLF is one break")
        suite.expect(make("a\u{2028}b") == "a\nb", "a line separator breaks")
        suite.expect(make("  indented\n    more") == "  indented\n    more", "indentation is kept")
        suite.expect(make("a\nb\nc\nd\ne\nf\n\ng") == "a\nb\nc\n…\n\ng", "a blank line above the last line stays")
        suite.expect(make(String(repeating: "x", count: 150)) == String(repeating: "x", count: 100), "a line is cut at 100 characters, with no ellipsis")
        let wide = (0..<5).map { String(repeating: String(UnicodeScalar(UInt8(97 + $0))), count: 100) }.joined(separator: "\n")
        suite.expect(make(wide).count == 500 && make(wide).hasPrefix(String(repeating: "a", count: 100) + "\n"), "the 500-character cut keeps the head, got \(make(wide).count) characters")
        suite.expect(make(String(repeating: "y", count: 1_000_000)) == String(repeating: "y", count: 100), "a body at the million-character limit is one scan")
    }

    private static func insertWritesExcerpt(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            func item(_ body: String, kind: LuskoClipKind = .text) -> LuskoClipNewItem {
                LuskoClipNewItem(origin: .capture, kind: kind, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: body + kind.rawValue), body: kind == .text ? body : nil,
                                 preview: body, copiedAt: base, upstreamID: UUID().uuidString)
            }
            let text = (try? store.upsert(item("1\n2\n3\n4\n5\n6\n7")))?.id ?? ""
            let image = (try? store.upsert(item("pic", kind: .image)))?.id ?? ""
            suite.expect(store.item(id: text)?.row.excerpt == "1\n2\n3\n…\n6\n7", "a text row stores its excerpt")
            suite.expect(store.item(id: image)?.row.excerpt == nil, "an image row has none")
        }
    }

    // MARK: Criterion 22: a build 3637 store opens, with everything, once

    private static func upgradeKeepsEverything(_ suite: TestSuite) {
        withFolder { directory in
            let file = makeV1(directory)
            suite.expect(scalar(file, "PRAGMA user_version") == "1" && scalar(file, "SELECT count(*) FROM pragma_table_info('items') WHERE name = 'excerpt'") == "0",
                         "the fixture is a version 1 file without the new columns")
            let before = rawRows(file, "SELECT \(v1Columns) FROM items ORDER BY id")
            let richBefore = rawRows(file, "SELECT item_id, hex(rtf), bytes FROM item_rich")
            suite.expect(before.count == 10, "ten rows to carry across, got \(before.count)")
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "the version 1 file opens and upgrades"); return }
            suite.expect(store.schemaVersion() == 2, "it is version 2 now")
            let page = (try? store.page(scope: .history, limit: 50)) ?? []
            suite.expect(page.map(\.id) == history, "the old window's order is unchanged: pins newest first, then the rest, got \(page.map(\.id))")
            suite.expect((try? store.pins())?.map(\.id) == ["p-1", "p-3", "p-2"], "the pins keep their order")
            suite.expect(page.first(where: { $0.id == "code-1" })?.excerpt == "l1\nl2\nl3\n…\nl8\nl9", "a code row gets its excerpt")
            suite.expect(page.first(where: { $0.id == "t-needle" })?.excerpt == "first line zzbackupneedle\nsecond line", "a text row gets its excerpt")
            suite.expect(page.first(where: { $0.id == "img-1" })?.excerpt == nil && page.first(where: { $0.id == "files-1" })?.excerpt == nil, "images and files get none")
            suite.expect(((try? store.search("zzbackupneedle")) ?? []).map(\.id) == ["t-needle"], "search finds the same row")
            suite.expect(store.upgradeBackupPresent, "a backup was made")
            store.close()

            suite.expect(rawRows(file, "SELECT \(v1Columns) FROM items ORDER BY id") == before, "every old column of every row is unchanged")
            suite.expect(rawRows(file, "SELECT item_id, hex(rtf), bytes FROM item_rich") == richBefore, "the rich payload is unchanged")
            suite.expect(scalar(file, "SELECT title || '/' || sort_key || '/' || confirmed FROM collection_items WHERE id = 'm1'") == "Sign-off/2.5/1", "the membership is unchanged")
            suite.expect(scalar(file, "SELECT status || '/' || item_id FROM ai_proposals") == "pending/t-needle", "the proposal is unchanged")
            suite.expect(scalar(file, "SELECT count(*) FROM items_fts") == "10", "the text index has every row")

            let backup = directory.appendingPathComponent("clips.pre-v1.sqlite")
            suite.expect(scalar(backup, "PRAGMA user_version") == "1" && scalar(backup, "SELECT count(*) FROM items") == "10", "the backup is the old file")
            suite.expect(scalar(backup, "SELECT count(*) FROM pragma_table_info('items') WHERE name = 'excerpt'") == "0", "and has no new column")

            // A second start changes nothing.
            let after = rawRows(file, "SELECT * FROM items ORDER BY id")
            let backupHash = sha(backup)
            guard let again = try? LuskoClipStore(directory: directory) else { suite.expect(false, "the second start opens"); return }
            again.close()
            suite.expect(rawRows(file, "SELECT * FROM items ORDER BY id") == after, "a second start leaves every row as it was")
            suite.expect(sha(backup) == backupHash, "and does not remake the backup")
        }
    }

    private static func schemaFacts(_ file: URL) -> [[String]] {
        var out = rawRows(file, "SELECT type, name, tbl_name FROM sqlite_master ORDER BY type, name")
        out += rawRows(file, "SELECT cid, name, type, \"notnull\", dflt_value, pk FROM pragma_table_info('items')")
        out += rawRows(file, "SELECT name, \"unique\", partial FROM pragma_index_list('items') ORDER BY name")
        for index in ["items_history", "items_list", "items_pins", "items_upstream"] {
            out += rawRows(file, "SELECT '\(index)', seqno, cid, name, desc, key FROM pragma_index_xinfo('\(index)') ORDER BY seqno")
        }
        return out
    }

    private static func upgradedSchemaEqualsFresh(_ suite: TestSuite) {
        withFolder { upgradedDirectory in
            makeV1(upgradedDirectory)
            guard let upgraded = try? LuskoClipStore(directory: upgradedDirectory) else { suite.expect(false, "upgrade opens"); return }
            upgraded.close()
            withStore(suite) { fresh, freshDirectory in
                fresh.close()
                let a = schemaFacts(upgradedDirectory.appendingPathComponent("clips.sqlite"))
                let b = schemaFacts(freshDirectory.appendingPathComponent("clips.sqlite"))
                suite.expect(a == b, "an upgraded file and a new one have the same tables, columns and indexes")
                suite.expect(a.contains(["index", "items_list", "items"]) && a.contains(["index", "items_pins", "items"]) && !a.contains(["index", "items_column", "items"]),
                             "items_list and items_pins exist and items_column is gone")
                suite.expect(a.count > 40, "the comparison covered \(a.count) facts")
            }
        }
    }

    // MARK: RM6: all or nothing

    private static func upgradeInterruptedLeavesTheOldFile(_ suite: TestSuite) {
        withFolder { directory in
            let file = makeV1(directory)
            let before = sha(file)
            LuskoClipStore.upgradeStepHook = { step in if step == "columns" { throw LuskoClipError.sql("injected after the columns were added") } }
            defer { LuskoClipStore.upgradeStepHook = nil }
            var failure: LuskoClipError?
            do { _ = try LuskoClipStore(directory: directory) } catch { failure = error as? LuskoClipError }
            LuskoClipStore.upgradeStepHook = nil
            if case .upgradeFailed? = failure { suite.expect(true, "the open is refused as an upgrade failure") } else { suite.expect(false, "the open is refused as an upgrade failure, got \(String(describing: failure))") }
            suite.expect(scalar(file, "PRAGMA user_version") == "1", "the file is still version 1")
            suite.expect(scalar(file, "SELECT count(*) FROM pragma_table_info('items') WHERE name IN ('excerpt','pin_label','pin_sort','code_language')") == "0", "none of the new columns is in it")
            suite.expect(scalar(file, "SELECT count(*) FROM sqlite_master WHERE name IN ('items_column','items_list','items_pins')") == "1", "only the old index is in it")
            suite.expect(sha(file) == before, "and it is byte for byte the file it was")
            suite.expect(!exists(directory.appendingPathComponent("clips.sqlite-journal")), "no journal is left behind")
            guard let retry = try? LuskoClipStore(directory: directory) else { suite.expect(false, "the next launch retries and succeeds"); return }
            suite.expect(retry.schemaVersion() == 2 && retry.count() == 10, "the retry upgrades all ten rows")
            retry.close()
        }
    }

    // MARK: RM7: pin order

    private static func upgradeKeepsPinOrder(_ suite: TestSuite) {
        withFolder { directory in
            let file = makeV1(directory)
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            store.close()
            suite.expect(rawRows(file, "SELECT id, pin_sort FROM items WHERE pinned_at IS NOT NULL ORDER BY id") == [["p-1", "-1700000300.0"], ["p-2", "-1700000100.0"], ["p-3", "-1700000200.0"]],
                         "pin_sort is minus the last copy time")
            suite.expect(rawRows(file, "SELECT id FROM items WHERE pin_sort IS NOT NULL ORDER BY pin_sort, id") == [["p-1"], ["p-3"], ["p-2"]], "so the order is the old visible one")
            suite.expect(scalar(file, "SELECT count(*) FROM items WHERE pinned_at IS NULL AND pin_sort IS NOT NULL") == "0", "an unpinned row has no pin_sort")
        }
    }

    // MARK: Failure: the backup cannot be made

    private static func backupFailureLeavesTheOldFile(_ suite: TestSuite) {
        withFolder { directory in
            let file = makeV1(directory)
            let before = sha(file)
            // A directory with something in it where the backup goes: it cannot be removed and VACUUM INTO cannot write there.
            let obstacle = directory.appendingPathComponent("clips.pre-v1.sqlite", isDirectory: true)
            try? FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true)
            try? Data("x".utf8).write(to: obstacle.appendingPathComponent("keep"))
            var failure: LuskoClipError?
            do { _ = try LuskoClipStore(directory: directory) } catch { failure = error as? LuskoClipError }
            if case .upgradeFailed? = failure { suite.expect(true, "the store does not open") } else { suite.expect(false, "the store does not open, got \(String(describing: failure))") }
            suite.expect(sha(file) == before && scalar(file, "PRAGMA user_version") == "1", "the file is unchanged and still version 1")
            suite.expect(scalar(file, "SELECT count(*) FROM pragma_table_info('items') WHERE name = 'excerpt'") == "0", "with no new column")
            // A backup that cannot be read back is also a refusal, and leaves no half copy.
            try? FileManager.default.removeItem(at: obstacle)
            LuskoClipStore.upgradeStepHook = { step in if step == "backup" { throw LuskoClipError.sql("injected after the backup") } }
            defer { LuskoClipStore.upgradeStepHook = nil }
            do { _ = try LuskoClipStore(directory: directory) } catch { failure = error as? LuskoClipError }
            LuskoClipStore.upgradeStepHook = nil
            suite.expect(!exists(directory.appendingPathComponent("clips.pre-v1.sqlite")) && sha(file) == before, "a failure right after the backup removes the copy and leaves the file alone")
        }
    }

    private static func upgradeFailureIsRecorded(_ suite: TestSuite) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LuskoClipPaths(container: root)
        try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        makeV1(paths.directory)
        let obstacle = paths.directory.appendingPathComponent("clips.pre-v1.sqlite", isDirectory: true)
        try? FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: obstacle.appendingPathComponent("keep"))
        let subject = PassthroughSubject<ClipboardHistoryEntry, Never>()
        let entries = CurrentValueSubject<[ClipboardHistoryEntry], Never>([])
        let engine = LuskoClipEngine(paths: paths)
        defer { engine.stop() }
        engine.start(entries: entries, captured: subject, snapshot: { entries.value }, routes: LuskoClipRoutes(), openInline: true)
        if case LuskoClipError.upgradeFailed? = engine.openError { suite.expect(true, "the engine reports an upgrade failure") } else { suite.expect(false, "the engine reports an upgrade failure, got \(String(describing: engine.openError))") }
        suite.expect(engine.store == nil, "no store, so upstream's window opens")
        suite.expect(LuskoClipProblemLog.read(from: paths)?.kind == .upgrade, "last-problem.json has kind upgrade")
        suite.expect((LuskoClipProblemLog.read(from: paths)?.detail ?? "").contains("backup"), "and says it was the backup")
    }

    // MARK: RM8: the backup is private and does not outlive a removal

    private static func clearRemovesBackup(_ suite: TestSuite) {
        withFolder { directory in
            let file = makeV1(directory)
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            defer { store.close() }
            let backup = directory.appendingPathComponent("clips.pre-v1.sqlite")
            suite.expect(fileContains(backup, "zzbackupneedle"), "BEFORE the Clear the needle is in the backup")
            suite.expect(fileContains(file, "zzbackupneedle"), "and in the store")
            _ = try? store.clear(throughCopiedAt: base.addingTimeInterval(1_000))
            suite.expect(store.item(id: "t-needle") == nil, "the Clear removed the row")
            suite.expect(!exists(backup), "the backup is gone")
            suite.expect(!anyFileContains(in: directory, "zzbackupneedle"), "no file in the folder holds the needle")
        }
    }

    private static func backupIsPrivate(_ suite: TestSuite) {
        withFolder { directory in
            makeV1(directory)
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            defer { store.close() }
            let backup = directory.appendingPathComponent("clips.pre-v1.sqlite")
            suite.expect(mode(backup) == 0o600, "the backup is 0600, got \(String(mode(backup), radix: 8))")
            suite.expect((try? backup.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true, "and excluded from backup")
            suite.expect(mode(directory) == 0o700, "in a 0700 folder")
        }
    }

    private static func everyRemovalPathRemovesBackup(_ suite: TestSuite) {
        func upgraded(_ body: (LuskoClipStore, URL) -> Void) {
            withFolder { directory in
                makeV1(directory)
                guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
                defer { store.close() }
                body(store, directory.appendingPathComponent("clips.pre-v1.sqlite"))
            }
        }
        upgraded { store, backup in
            suite.expect(exists(backup), "a backup to start with")
            _ = try? store.eraseEverything()
            suite.expect(!exists(backup), "Erase everything removes it")
        }
        upgraded { store, backup in
            _ = try? store.removeAllRich()
            suite.expect(!exists(backup), "Remove stored formatting removes it")
        }
        upgraded { store, backup in
            let removal = try? store.applyRetention(days: 30, now: base.addingTimeInterval(40 * 86_400))
            suite.expect((removal?.deleted ?? 0) > 0 && !exists(backup), "a retention pass that deleted a row removes it, deleted \(removal?.deleted ?? -1)")
        }
        upgraded { store, backup in
            let removal = try? store.applyRetention(days: 0, historyLimit: 100, now: base)
            suite.expect(removal?.deleted == 0 && exists(backup), "a retention pass that deleted nothing leaves it")
        }
    }

    /// S15: a person deleting rows (one, a batch, a collection's snippets) takes the upgrade backup, which holds the same words. Deleting nothing does not.
    private static func aPersonDeletingRowsRemovesBackup(_ suite: TestSuite) {
        func upgraded(_ needle: String, _ body: (LuskoClipStore, URL) -> Void) {
            withFolder { directory in
                makeV1(directory)
                guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
                defer { store.close() }
                let backup = directory.appendingPathComponent("clips.pre-v1.sqlite")
                suite.expect(fileContains(backup, needle), "BEFORE the delete the needle \(needle) is in the backup")
                body(store, backup)
            }
        }
        upgraded("zzbackupneedle") { store, backup in
            let removal = try? store.deleteFromHistory(["t-needle"])
            suite.expect(removal?.deleted == 1 && store.item(id: "t-needle") == nil, "the row is gone")
            suite.expect(!exists(backup) && !anyFileContains(in: backup.deletingLastPathComponent(), "zzbackupneedle"), "and so is the backup holding it")
        }
        upgraded("zzbackupneedle") { store, backup in
            let removal = try? store.deleteFromHistory(["t-needle", "p-1", "code-1"])
            suite.expect(removal?.deleted ?? 0 > 0 && !exists(backup), "a batch delete removes it too, deleted \(removal?.deleted ?? -1)")
        }
        upgraded("zzbackupneedle") { store, backup in
            let removal = try? store.deleteFromHistory(["no-such-row"])
            suite.expect(removal?.deleted == 0 && exists(backup), "deleting nothing leaves it")
        }
        upgraded("snippet text") { store, backup in
            _ = try? store.deleteCollection("c1")
            suite.expect(store.item(id: "snip-1") == nil && !exists(backup), "deleting the collection takes its only snippet and the backup")
        }
        upgraded("snippet text") { store, backup in
            _ = try? store.removeFromCollection(itemID: "snip-1", collectionID: "c1")
            suite.expect(store.item(id: "snip-1") == nil && !exists(backup), "removing the snippet from its collection takes the backup")
        }
    }

    private static func backupExpiresAfterSevenDays(_ suite: TestSuite) {
        withFolder { directory in
            makeV1(directory)
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            defer { store.close() }
            let backup = directory.appendingPathComponent("clips.pre-v1.sqlite")
            suite.expect(store.expireUpgradeBackups(now: Date().addingTimeInterval(6 * 86_400)) == 0 && exists(backup), "at six days it stays")
            suite.expect(store.expireUpgradeBackups(now: Date().addingTimeInterval(8 * 86_400)) == 1 && !exists(backup), "at eight days it goes")
        }
    }

    // MARK: RM9: an edit replaces the excerpt

    private static func editReplacesExcerpt(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let entry = ClipboardHistoryEntry(text: "head\nb\nc\nd\ne\nf\nzzoldtail one\nzzoldtail two", copiedAt: base)
            let applier = LuskoClipApplier(store: store, upstreamImages: nil)
            applier.apply([.capture(entry)])
            let id = store.itemID(upstreamID: entry.id.uuidString) ?? ""
            suite.expect(store.item(id: id)?.row.excerpt?.contains("zzoldtail two") == true, "BEFORE the edit the old tail is in the excerpt")
            var edited = entry
            edited.text = "head\nb\nc\nd\ne\nf\nzznewtail one\nzznewtail two"
            applier.apply([.edited(edited)])
            let after = store.item(id: id)
            suite.expect(after?.body?.contains("zznewtail two") == true, "the edit reached the body")
            suite.expect(after?.row.excerpt == "head\nb\nc\n…\nzznewtail one\nzznewtail two", "the excerpt is the new one, got \(String(describing: after?.row.excerpt))")
        }
    }

    // MARK: RM10: named offsets

    private static func membershipFieldsStayPut(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let item = LuskoClipNewItem(origin: .snippet, kind: .text, column: "code", classifierVersion: 7, contentHash: LuskoClipStore.contentHash(text: "body of it"), body: "body of it",
                                        preview: "body of it", cleanURL: "https://x.test/c", copiedAt: base.addingTimeInterval(11), upstreamID: "up-1", inUpstream: true)
            let id = (try? store.upsert(item))?.id ?? ""
            try? store.setUserColumn(id, "text")
            try? store.markPasted(id, at: base.addingTimeInterval(99))
            try? store.setAINever(id, true)
            let collection = (try? store.createCollection(name: "C")) ?? ""
            let membership = (try? store.addToCollection(itemID: id, collectionID: collection, title: "Greeting", confirmed: false)) ?? nil
            let found = store.item(id: id)
            suite.expect(found?.origin == .snippet && found?.contentHash == LuskoClipStore.contentHash(text: "body of it") && found?.body == "body of it", "origin, hash and body")
            suite.expect(found?.upstreamID == "up-1" && found?.columnAuto == "code" && found?.columnUser == "text" && found?.classifierVersion == 7, "upstream id, both columns, classifier version")
            suite.expect(found?.firstCopiedAt == base.addingTimeInterval(11) && found?.lastPastedAt == base.addingTimeInterval(99) && found?.aiNever == true, "first copied, last pasted, never-AI")
            suite.expect(found?.row.column == "text" && found?.row.cleanURL == "https://x.test/c" && found?.row.excerpt == "body of it", "and the row fields before them")
            let members = (try? store.collectionPage(collection)) ?? []
            suite.expect(members.count == 1 && members.first?.membershipID == membership && members.first?.title == "Greeting" && members.first?.sortKey == 1 && members.first?.confirmed == false,
                         "membership id, title, sort key 1 and unconfirmed, got \(String(describing: members.first))")
            suite.expect(members.first?.row.id == id && members.first?.row.excerpt == "body of it", "with its row")
            let files = LuskoClipNewItem(origin: .capture, kind: .files, column: "file", classifierVersion: 1, contentHash: "hf", body: nil, preview: "f", filePaths: ["/a/b", "/c/d"], copiedAt: base)
            let fileID = (try? store.upsert(files))?.id ?? ""
            suite.expect(store.item(id: fileID)?.filePaths == ["/a/b", "/c/d"], "file paths come from their own field")
        }
    }

    // MARK: RM11: the column page rides its index

    private static func columnPageUsesItsIndex(_ suite: TestSuite) {
        func check(_ store: LuskoClipStore, _ label: String) {
            let plan = ((try? store.listPagePlan(column: "code")) ?? []).joined(separator: " | ")
            suite.expect(plan.contains("USING INDEX items_list") || plan.contains("USING COVERING INDEX items_list"), "\(label): a column's page uses items_list, plan: \(plan)")
            suite.expect(!plan.contains("SCAN i") && !plan.contains("TEMP B-TREE"), "\(label): no scan and no sort, plan: \(plan)")
        }
        withStore(suite) { fresh, _ in check(fresh, "a new store") }
        withFolder { directory in
            makeV1(directory)
            guard let upgraded = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            check(upgraded, "an upgraded store")
            upgraded.close()
        }
    }

    // MARK: Reads for the panel

    private static func presenceAndListPage(_ suite: TestSuite) {
        withFolder { directory in
            makeV1(directory)
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "upgrade opens"); return }
            defer { store.close() }
            suite.expect((try? store.presence()) == ["text", "code", "link", "file", "media", "color"], "every column has a row in History, pinned-only text counted")
            try? store.setUserColumn("color-1", "text")
            suite.expect((try? store.presence()) == ["text", "code", "link", "file", "media"], "a column that lost its only row is absent")
            try? store.setPinned("code-1", at: base)
            suite.expect((try? store.presence())?.contains("code") == true, "a column whose only row is pinned is present")
            suite.expect((try? store.presence(scope: .collection("c1"))) == ["text"], "a collection scope sees the snippet that History does not")
            let first = (try? store.listPage(scope: .history, limit: 2)) ?? []
            suite.expect(first.map(\.id) == ["color-1", "link-1"], "the unpinned run starts with the newest, pins left out, got \(first.map(\.id))")
            let next = (try? store.listPage(scope: .history, after: first.last.map { LuskoClipCursor(row: $0) }, limit: 10)) ?? []
            suite.expect(next.map(\.id) == ["files-1", "img-1", "t-needle"], "the next page continues by keyset, got \(next.map(\.id))")
            suite.expect(((try? store.listPage(column: "link", limit: 10)) ?? []).map(\.id) == ["link-1"], "a column page holds only that column")
        }
    }

    private static func pinsListAndMove(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            var ids: [String] = []
            for n in 0..<4 {
                let item = LuskoClipNewItem(origin: .capture, kind: .text, column: n < 2 ? "text" : "code", classifierVersion: 1, contentHash: "h\(n)", body: "b\(n)", preview: "b\(n)",
                                            copiedAt: base.addingTimeInterval(Double(n)), pinnedAt: base.addingTimeInterval(Double(n)), upstreamID: UUID().uuidString)
                ids.append((try? store.upsert(item))?.id ?? "")
            }
            func order(_ column: String? = nil) -> [String] { ((try? store.pins(column: column)) ?? []).map(\.id) }
            suite.expect(order() == [ids[3], ids[2], ids[1], ids[0]], "new pins sit by last copy, newest first")
            suite.expect(order("code") == [ids[3], ids[2]] && order("text") == [ids[1], ids[0]], "a column lists its own pins")
            try? store.movePin(ids[0], before: ids[3])
            suite.expect(order() == [ids[0], ids[3], ids[2], ids[1]], "a pin moved before another lands there, History follows")
            try? store.movePin(ids[0], before: nil)
            suite.expect(order() == [ids[3], ids[2], ids[1], ids[0]], "before nothing means the end")
            for _ in 0..<80 {
                let now = order()
                try? store.movePin(now[3], before: now[1])
            }
            suite.expect(order() == [ids[3], ids[1], ids[0], ids[2]], "eighty moves into the same gap, past where halving runs out, still keep the order, got \(order().count)")
            let loose = (try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: "loose", body: "loose", preview: "loose", copiedAt: base,
                                                            upstreamID: UUID().uuidString)))?.id ?? ""
            try? store.movePin(loose, before: ids[0])
            suite.expect(!order().contains(loose), "an unpinned row is not moved into the pins")
            try? store.setPinned(loose, at: base.addingTimeInterval(100))
            suite.expect(order().first == loose, "a row pinned later takes its place by last copy time")
        }
    }

    // MARK: RM26: the label belongs to the pin

    private static func labelFollowsThePin(_ suite: TestSuite) {
        withFolder { directory in
            guard let store = try? LuskoClipStore(directory: directory) else { suite.expect(false, "a store opens"); return }
            defer { store.close() }
            let file = directory.appendingPathComponent("clips.sqlite")
            func item(_ n: String) -> LuskoClipNewItem {
                LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: n, body: n, preview: n, copiedAt: base, pinnedAt: base, upstreamID: UUID().uuidString)
            }
            let a = (try? store.upsert(item("a")))?.id ?? ""
            try? store.setPinLabel(a, to: "  Weekly report  ")
            suite.expect((try? store.pins())?.first?.pinLabel == "Weekly report", "a label is trimmed and shown on the pin")
            try? store.setPinLabel(a, to: String(repeating: "z", count: 300))
            suite.expect((try? store.pins())?.first?.pinLabel?.count == 100, "and cut to 100 characters")
            try? store.setPinLabel(a, to: "Weekly report")
            try? store.setPinned(a, at: nil)
            suite.expect(store.item(id: a)?.row.pinLabel == nil && scalar(file, "SELECT pin_label || pin_sort FROM items WHERE id = '\(a)'") == "<null>", "unpinning takes the label and the place away")
            try? store.setPinned(a, at: base)
            suite.expect(store.item(id: a)?.row.pinLabel == nil, "pinning again does not bring the old label back")
            try? store.setPinLabel(a, to: "Again")
            try? store.setPinLabel(a, to: "   ")
            suite.expect(store.item(id: a)?.row.pinLabel == nil, "a blank label clears it")
            let loose = (try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: "l", body: "l", preview: "l", copiedAt: base, upstreamID: UUID().uuidString)))?.id ?? ""
            try? store.setPinLabel(loose, to: "nope")
            suite.expect(store.item(id: loose)?.row.pinLabel == nil, "an unpinned row takes no label")
            // A pinned row that a collection keeps leaves History and its pin with it.
            let kept = (try? store.upsert(item("kept")))?.id ?? ""
            try? store.setPinLabel(kept, to: "Pinned and filed")
            let collection = (try? store.createCollection(name: "K")) ?? ""
            _ = try? store.addToCollection(itemID: kept, collectionID: collection)
            _ = try? store.deleteFromHistory([kept])
            suite.expect(store.item(id: kept)?.row.inHistory == false && store.item(id: kept)?.row.pinnedAt == nil, "the filed row survived, out of History and unpinned")
            suite.expect(scalar(file, "SELECT count(*) FROM items WHERE id = '\(kept)' AND (pin_label IS NOT NULL OR pin_sort IS NOT NULL)") == "0", "and its label and place are gone")
        }
    }

    // MARK: RM12, RM13: one search for every list

    private static func textRow(_ store: LuskoClipStore, _ body: String, column: String, at offset: Double) -> String {
        (try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: column, classifierVersion: 1, contentHash: "h-" + body, body: body, preview: body,
                                            copiedAt: base.addingTimeInterval(offset), upstreamID: UUID().uuidString)))?.id ?? ""
    }

    private static func groupedHoldsPerColumnLimit(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let t = (1...5).map { textRow(store, "alpha-t\($0)", column: "text", at: Double($0)) }
            let c = (1...3).map { textRow(store, "alpha-c\($0)", column: "code", at: Double(10 + $0)) }
            let result = try? store.searchGrouped("alpha", columns: ["text", "code"], perColumn: 2)
            suite.expect(result?.columns["text"]?.map(\.id) == [t[4], t[3]], "text holds its newest two of five, got \(String(describing: result?.columns["text"]?.count))")
            suite.expect(result?.columns["code"]?.map(\.id) == [c[2], c[1]], "code holds its newest two of three")
            suite.expect(result?.history.count == 2 && result?.history.map(\.id) == [c[2], c[1]], "History holds two as well")
            let wide = try? store.searchGrouped("alpha", columns: ["text", "code"], perColumn: 60)
            suite.expect(wide?.columns["text"]?.count == 5 && wide?.columns["code"]?.count == 3 && wide?.history.count == 8, "with room, every hit is returned: 5, 3 and 8")
        }
    }

    private static func groupedFillsHistory(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let t = textRow(store, "beta-text", column: "text", at: 1)
            let l = textRow(store, "beta-link", column: "link", at: 2)
            let f = textRow(store, "beta-file", column: "file", at: 3)
            let result = try? store.searchGrouped("beta", columns: ["text"], perColumn: 60)
            suite.expect(result?.history.map(\.id) == [f, l, t], "History is the best of every column, even those not on screen, got \(String(describing: result?.history.count))")
            suite.expect(result?.columns["text"]?.map(\.id) == [t] && result?.columns["link"] == nil, "only the named column has its own list")
            suite.expect((try? store.searchGrouped("", columns: ["text"]))?.history.isEmpty == true, "an empty query finds nothing")
            suite.expect((try? store.searchGrouped("zz", columns: ["text"]))?.history.isEmpty == true, "a short token that matches nothing finds nothing")
            let short = try? store.searchGrouped("be", columns: ["text"])
            suite.expect(short?.history.count == 3, "a two-character token matches as a substring, got \(String(describing: short?.history.count))")
            let pinned = (try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: "h-beta-pin", body: "beta-pin!", preview: "beta-pin!",
                                                           copiedAt: base, pinnedAt: base, upstreamID: UUID().uuidString)))?.id ?? ""
            suite.expect((try? store.searchGrouped("beta", columns: ["text"]))?.history.first?.id == pinned, "a pinned hit comes first")
        }
    }

    private static func groupedOperatorsAreLiteral(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let quote = textRow(store, "say \"hello\" now", column: "text", at: 1)
            let star = textRow(store, "star*field here", column: "text", at: 2)
            let near = textRow(store, "go a NEAR b stop", column: "text", at: 3)
            let tick = textRow(store, "it's fine", column: "text", at: 4)
            func ids(_ query: String) -> [String]? { (try? store.searchGrouped(query, columns: ["text"]))?.history.map(\.id) }
            suite.expect(ids("say \"hello") == [quote], "an unbalanced quote is text, got \(String(describing: ids("say \"hello")))")
            suite.expect(ids("star*field") == [star], "a star is text")
            suite.expect(ids("a NEAR b") == [near], "NEAR is a word")
            suite.expect(ids("fine'") == [], "a quote after a word is looked for, and it is not there")
            suite.expect(ids("it's") == [tick], "an apostrophe is text")
            suite.expect(ids("x OR y") != nil && ids("-hello") != nil && ids("col:hello") != nil, "OR, a minus and a column filter are text and raise nothing")
        }
    }

    // MARK: --config-validate

    private static func statusLineNamesSchemaAndBackup(_ suite: TestSuite) {
        let root = LuskoOrganizerSecureFile.realDirectory(tempDirectory())
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LuskoClipPaths(container: root)
        try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        makeV1(paths.directory)
        let defaults = UserDefaults(suiteName: "com.vorssaint.tests.mixer-clip-v2-\(UUID().uuidString)") ?? .standard
        suite.expect(LuskoClipStatus.read(paths: paths, defaults: defaults).line.contains(" schema=1 ") && LuskoClipStatus.read(paths: paths, defaults: defaults).line.contains(" backup=absent "),
                     "before the upgrade: schema=1 backup=absent")
        guard let store = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "upgrade opens"); return }
        store.close()
        let line = LuskoClipStatus.read(paths: paths, defaults: defaults).line
        suite.expect(line.contains(" schema=2 ") && line.contains(" backup=present "), "after: schema=2 backup=present, got \(line)")
        try? FileManager.default.removeItem(at: paths.directory.appendingPathComponent("clips.pre-v1.sqlite"))
        suite.expect(LuskoClipStatus.read(paths: paths, defaults: defaults).line.contains(" backup=absent "), "and absent again once it is gone")
    }

    // MARK: The upgrade at size, off the main thread

    /// 2,000 rows by default so the suite stays quick; `LUSKO_CLIP_UPGRADE_ROWS=50000` is the measurement the plan asks for.
    private static func upgradeRunsOffTheMainThread(_ suite: TestSuite) {
        let rows = Int(ProcessInfo.processInfo.environment["LUSKO_CLIP_UPGRADE_ROWS"] ?? "") ?? 2_000
        withFolder { directory in
            let file = makeV1(directory)
            suite.expect(rawExec(file, "DELETE FROM collection_items; DELETE FROM ai_proposals; DELETE FROM item_rich; DELETE FROM items; DELETE FROM items_fts;"), "the small fixture is emptied")
            var handle: OpaquePointer?
            guard sqlite3_open(file.path, &handle) == SQLITE_OK else { suite.expect(false, "the file opens"); return }
            sqlite3_exec(handle, "BEGIN", nil, nil, nil)
            var insert: OpaquePointer?
            var index: OpaquePointer?
            sqlite3_prepare_v2(handle, """
                INSERT INTO items(id, in_upstream, in_history, origin, kind, column_auto, classifier_version, content_hash, body, preview, first_copied_at, last_copied_at, pinned_at)
                VALUES(?1, 1, 1, 'capture', 'text', ?2, 1, ?1, ?3, ?4, ?5, ?5, ?6)
                """, -1, &insert, nil)
            sqlite3_prepare_v2(handle, "INSERT INTO items_fts(rowid, body) VALUES(last_insert_rowid(), ?1)", -1, &index, nil)
            let columns = ["text", "text", "text", "code", "link", "file"]
            for n in 0..<rows {
                let body = "row \(n) lorem ipsum dolor sit amet\nsecond line of row \(n)\nthird line consectetur adipiscing elit sed do eiusmod tempor"
                sqlite3_reset(insert)
                sqlite3_bind_text(insert, 1, "r\(n)", -1, LuskoClipStore.transient)
                sqlite3_bind_text(insert, 2, columns[n % 6], -1, LuskoClipStore.transient)
                sqlite3_bind_text(insert, 3, body, -1, LuskoClipStore.transient)
                sqlite3_bind_text(insert, 4, String(body.prefix(100)), -1, LuskoClipStore.transient)
                sqlite3_bind_double(insert, 5, 1_700_000_000 + Double(n))
                if n % 500 == 0 { sqlite3_bind_double(insert, 6, 1_700_000_000 + Double(n)) } else { sqlite3_bind_null(insert, 6) }
                sqlite3_step(insert)
                sqlite3_reset(index)
                sqlite3_bind_text(index, 1, body, -1, LuskoClipStore.transient)
                sqlite3_step(index)
            }
            sqlite3_finalize(insert); sqlite3_finalize(index)
            sqlite3_exec(handle, "COMMIT", nil, nil, nil)
            sqlite3_close(handle)
            suite.expect(scalar(file, "SELECT count(*) FROM items") == "\(rows)", "\(rows) rows in the version 1 file")

            let done = DispatchSemaphore(value: 0)
            var steps: [String] = []
            let origin = ProcessInfo.processInfo.systemUptime
            LuskoClipStore.upgradeStepHook = { step in steps.append("\(step)=\(String(format: "%.2f", ProcessInfo.processInfo.systemUptime - origin))") }
            defer { LuskoClipStore.upgradeStepHook = nil }
            var elapsed = 0.0
            var onMain = true
            var opened: LuskoClipStore?
            DispatchQueue(label: "mixer.clip.upgrade-test", qos: .utility).async {
                onMain = Thread.isMainThread
                let started = ProcessInfo.processInfo.systemUptime
                opened = try? LuskoClipStore(directory: directory)
                elapsed = ProcessInfo.processInfo.systemUptime - started
                done.signal()
            }
            var ticks = 0
            while done.wait(timeout: .now()) == .timedOut {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                ticks += 1
            }
            print("clip-upgrade-timing rows=\(rows) seconds=\(String(format: "%.3f", elapsed)) mainThreadTicks=\(ticks) steps(s since start)=\(steps.joined(separator: " "))")
            suite.expect(!onMain, "the upgrade ran off the main thread")
            suite.expect(opened?.schemaVersion() == 2 && opened?.count() == rows, "every row came through")
            suite.expect(elapsed < 2.0, "the upgrade of \(rows) rows took \(elapsed) s, over the 2 s budget")
            suite.expect(ticks >= 1, "the main run loop kept turning meanwhile")
            suite.expect(scalar(directory.appendingPathComponent("clips.sqlite"), "SELECT count(*) FROM items WHERE kind = 'text' AND excerpt IS NULL") == "0", "every text row has an excerpt")
            opened?.close()
        }
    }
}
