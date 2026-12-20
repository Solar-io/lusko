// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R2 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.6, §5, S8, S15). The store's first upgrade, version 1 to version 2, and the backup it
// leaves behind. TEST-LINKED. This is shipped user data: build 3637 has real stores, so the order here is the whole safety argument.
//
//   1. `open()` has already proved `user_version == 1` and `quick_check == ok`.
//   2. A private copy of the file is made with `VACUUM INTO` (`clips.pre-v1.sqlite`: `0600`, excluded from backup), then READ BACK: it must report
//      version 1 and the same number of rows. If any of that fails, nothing has been changed. The store does not open, upstream's window opens,
//      Settings says why, and the next launch tries again.
//   3. ONE `BEGIN IMMEDIATE`: add the columns, set the pin order, fill every text row's excerpt, swap the indexes, set `user_version = 2`, `COMMIT`.
//      Any error rolls the lot back, so the file is still version 1 and still the same file.
//
// THE BACKUP IS A FULL COPY OF EVERY ROW, and a Clear is promised to leave no trace (§13.1 criterion 6). So it is deleted by any Clear, by a
// retention pass that removed a row, by Erase everything and by Remove stored formatting (S15), and it expires after seven days regardless.

import Foundation
import SQLite3

extension LuskoClipStore {
    /// Test seam: called after each upgrade step completes with its name (`backup`, `columns`, `pins`, `excerpt`, `indexes`). A throw there is a
    /// failure at that point. nil in production.
    static var upgradeStepHook: ((String) throws -> Void)?

    // MARK: The upgrade

    func upgrade(from version: Int64) throws {
        guard version == 1 else { throw LuskoClipError.upgradeFailed("no upgrade path from version \(version)") }
        try makeUpgradeBackup(ofVersion: 1)
        try upgradeFromV1()
    }

    private func upgradeFromV1() throws {
        lock.lock(); defer { lock.unlock() }
        do {
            try exec("BEGIN IMMEDIATE")
            do {
                for statement in LuskoClipSchema.upgradeColumns { try exec(statement) }
                try Self.upgradeStepHook?("columns")
                try exec(LuskoClipSchema.upgradePinOrder)
                try Self.upgradeStepHook?("pins")
                try fillExcerpts()
                try Self.upgradeStepHook?("excerpt")
                for statement in LuskoClipSchema.upgradeIndexes { try exec(statement) }
                try Self.upgradeStepHook?("indexes")
                try exec("PRAGMA user_version = \(LuskoClipSchema.version)")
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        } catch {
            if case LuskoClipError.upgradeFailed = error { throw error }
            throw LuskoClipError.upgradeFailed("the upgrade was rolled back: \(Self.reason(error))")
        }
    }

    /// Every text row's `excerpt`, one row at a time so memory holds one body however many rows there are. `NOT INDEXED` matters: without it the planner walks the (kind, hash) index and sorts, once per row, which is quadratic (182 s at 50,000 rows).
    private func fillExcerpts() throws {
        guard let db else { throw LuskoClipError.sql("the store is closed") }
        var select: OpaquePointer?
        var update: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid_alias, body FROM items NOT INDEXED WHERE rowid_alias > ? AND kind = 'text' AND body IS NOT NULL ORDER BY rowid_alias LIMIT 1", -1, &select, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "UPDATE items SET excerpt = ? WHERE rowid_alias = ?", -1, &update, nil) == SQLITE_OK else {
            sqlite3_finalize(select); sqlite3_finalize(update)
            throw fail("prepare")
        }
        defer { sqlite3_finalize(select); sqlite3_finalize(update) }
        var after: Int64 = 0
        while true {
            sqlite3_reset(select)
            sqlite3_bind_int64(select, 1, after)
            let code = sqlite3_step(select)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw fail("step") }
            let rowid = sqlite3_column_int64(select, 0)
            let body = sqlite3_column_text(select, 1).map { String(cString: $0) } ?? ""
            sqlite3_reset(update)
            sqlite3_bind_text(update, 1, LuskoClipExcerpt.make(body: body), -1, Self.transient)
            sqlite3_bind_int64(update, 2, rowid)
            guard sqlite3_step(update) == SQLITE_DONE else { throw fail("step") }
            after = rowid
        }
    }

    // MARK: The backup

    static func backupFileName(version: Int) -> String { "clips.pre-v\(version).sqlite" }

    /// `clips.pre-v<N>.sqlite`, and nothing else.
    static func isUpgradeBackupName(_ name: String) -> Bool {
        guard name.hasPrefix("clips.pre-v"), name.hasSuffix(".sqlite") else { return false }
        let middle = name.dropFirst("clips.pre-v".count).dropLast(".sqlite".count)
        return !middle.isEmpty && middle.allSatisfy { $0.isASCII && $0.isNumber }
    }

    func upgradeBackups() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter(Self.isUpgradeBackupName).sorted().map { directory.appendingPathComponent($0) }
    }

    var upgradeBackupPresent: Bool { !upgradeBackups().isEmpty }

    /// Deletes every upgrade backup. Called by every path that promises removal (S15). Returns how many files went.
    @discardableResult
    func removeUpgradeBackups() -> Int {
        var removed = 0
        for url in upgradeBackups() {
            // A copy made by VACUUM INTO has no journal, but a crash while it was being written could leave one.
            unlink(url.path + "-journal")
            if unlink(url.path) == 0 { removed += 1 }
        }
        return removed
    }

    /// Deletes the backups older than `maxAge`, by the time the file was written.
    @discardableResult
    func expireUpgradeBackups(now: Date = Date(), maxAge: TimeInterval = LuskoClipSchema.backupMaxAge) -> Int {
        var removed = 0
        for url in upgradeBackups() {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            let written = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            guard now.timeIntervalSince1970 - written > maxAge else { continue }
            unlink(url.path + "-journal")
            if unlink(url.path) == 0 { removed += 1 }
        }
        return removed
    }

    private func makeUpgradeBackup(ofVersion version: Int) throws {
        let url = directory.appendingPathComponent(Self.backupFileName(version: version))
        do {
            // A leftover from an earlier attempt. `VACUUM INTO` refuses a file that is there.
            for stale in [url.path + "-journal", url.path] where unlink(stale) != 0 && errno != ENOENT {
                throw LuskoClipError.upgradeFailed("an earlier backup could not be removed")
            }
            let rows = try scalar("SELECT count(*) FROM items") ?? -1
            do { try run("VACUUM INTO ?", [.text(url.path)]) } catch {
                throw LuskoClipError.upgradeFailed("the backup could not be made: \(Self.reason(error))")
            }
            chmod(url.path, 0o600)
            Self.excludeFromBackup(url)
            guard Self.backupReadsBack(url, version: Int64(version), rows: rows) else {
                throw LuskoClipError.upgradeFailed("the backup did not read back as the file it copied")
            }
            try Self.upgradeStepHook?("backup")
        } catch {
            // Never leave a half-made copy of every row behind.
            unlink(url.path + "-journal")
            unlink(url.path)
            throw error
        }
    }

    /// Opens the copy read-only on its own connection and checks what matters: it is a database, it is the old version, and it holds every row.
    private static func backupReadsBack(_ url: URL, version: Int64, rows: Int64) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        defer { sqlite3_close(handle) }
        func number(_ sql: String) -> Int64? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int64(statement, 0) : nil
        }
        return number("PRAGMA user_version") == version && number("SELECT count(*) FROM items") == rows
    }

    /// A few words for `last-problem.json` and the log: a SQLite message, never a row's content.
    static func reason(_ error: Error) -> String {
        if case let LuskoClipError.sql(why) = error { return String(why.prefix(100)) }
        if case let LuskoClipError.upgradeFailed(why) = error { return String(why.prefix(100)) }
        return String(String(describing: error).prefix(100))
    }
}
