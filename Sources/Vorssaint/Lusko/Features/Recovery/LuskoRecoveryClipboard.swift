// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A clip that leaves history leaves the copies saved before an update too, so it can neither be read there nor come back through
// go back. Clear and Erase drop the whole clipboard (`removeClipboard`); this takes out single clips. TEST-LINKED.
// docs/lusko/RECOVERABILITY.md, "Clipboard privacy".

import Foundation
import SQLite3

/// What the history file held when it was last written, to tell which clips have left it since.
struct LuskoClipboardLedger {
    private var known: [UUID: (content: String, text: String)] = [:]

    private static func content(_ entry: ClipboardHistoryEntry) -> String {
        ([entry.text, entry.imageFile ?? ""] + entry.filePaths).joined(separator: "\u{0}")
    }

    /// The ids that are gone, or whose content was replaced, since the last call. The first call only remembers.
    mutating func departed(_ entries: [ClipboardHistoryEntry]) -> Set<String> {
        departedClips(entries).ids
    }

    /// `departed`, with the texts that no entry holds any more.
    mutating func departedClips(_ entries: [ClipboardHistoryEntry]) -> (ids: Set<String>, texts: [String]) {
        let now = Dictionary(entries.map { ($0.id, (content: Self.content($0), text: $0.text)) }, uniquingKeysWith: { first, _ in first })
        let gone = known.filter { now[$0.key]?.content != $0.value.content }
        known = now
        let live = Set(entries.map(\.text))
        return (Set(gone.map(\.key.uuidString)), gone.map(\.value.text).filter { !live.contains($0) })
    }
}

extension LuskoRecovery {
    /// One change to the saved clipboard. Rows are the Organizer's ids; history ids are the history file's (the rows' `upstream_id`).
    struct ClipRemoval {
        var historyIDs: Set<String> = []
        var rowIDs: Set<String> = []
        /// The history ids name rows too: true while no Organizer is running to say what happens to its own rows.
        var rowsByHistoryID = false
        /// Rows that left History and stay in their collections.
        var leftHistory: Set<String> = []
        /// "Remove stored formatting".
        var formatting = false

        var isEmpty: Bool { historyIDs.isEmpty && rowIDs.isEmpty && leftHistory.isEmpty && !formatting }
    }

    static let clipboardLock = NSLock()

    /// Where a go back builds the data folder; after a lost power it can hold the newer one.
    static func goBackFolder(_ paths: LuskoRecoveryPaths) -> URL {
        paths.appSupport.appendingPathComponent(".\(paths.bundleID).lusko-goback", isDirectory: true)
    }

    /// Takes clips out of every backup, complete or not. A copy that cannot be edited loses its whole clipboard instead.
    static func forget(_ removal: ClipRemoval, paths: LuskoRecoveryPaths? = .live) {
        guard let paths, !removal.isEmpty else { return }
        clipboardLock.lock(); defer { clipboardLock.unlock() }
        for folder in folders(paths) {
            do {
                try forgetPreferenceHistory(removal.historyIDs, at: folder.appendingPathComponent("preferences.plist"))
                try forget(removal, data: folder.appendingPathComponent("data", isDirectory: true))
            } catch {
                NSLog("Lusko: a clip could not be taken out of a backup, so its clipboard was removed: %@", error.localizedDescription)
                dropClipboard(in: folder)
            }
        }
        let staged = goBackFolder(paths)
        guard exists(staged) else { return }
        do { try forget(removal, data: staged) } catch { removeClipboardStores(in: staged) }
    }

    static func removeClipboardStores(in data: URL) {
        for store in clipboardStores { try? FileManager.default.removeItem(at: data.appendingPathComponent(store)) }
    }

    /// The history without `ids`, or nil when it holds none of them.
    private static func history(_ data: Data, without ids: Set<String>) throws -> (data: Data, kept: [[String: Any]])? {
        guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw Failure(message: "The saved clipboard history could not be read.")
        }
        let kept = entries.filter { !ids.contains(($0["id"] as? String ?? "").uppercased()) }
        guard kept.count < entries.count else { return nil }
        return (try JSONSerialization.data(withJSONObject: kept), kept)
    }

    /// The history of builds that kept it in the preferences, while it has not moved to its file.
    private static func forgetPreferenceHistory(_ ids: Set<String>, at url: URL) throws {
        guard !ids.isEmpty, exists(url) else { return }
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        guard var domain = plist as? [String: Any], let blob = domain[DefaultsKey.clipboardHistoryEntries] as? Data,
              let changed = try history(blob, without: ids) else { return }
        domain[DefaultsKey.clipboardHistoryEntries] = changed.data
        try PropertyListSerialization.data(fromPropertyList: domain, format: .binary, options: 0).write(to: url, options: .atomic)
    }

    private static func forget(_ removal: ClipRemoval, data: URL) throws {
        let file = data.appendingPathComponent("ClipboardHistory.json")
        if !removal.historyIDs.isEmpty, exists(file),
           let changed = try history(Data(contentsOf: file), without: removal.historyIDs) {
            try changed.data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let used = Set(changed.kept.compactMap { $0["imageFile"] as? String })
            let images = data.appendingPathComponent("ClipboardImages", isDirectory: true)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? [] where !used.contains(name) {
                try FileManager.default.removeItem(at: images.appendingPathComponent(name))
            }
        }
        let organizer = data.appendingPathComponent("clipboard-organizer", isDirectory: true)
        guard exists(organizer) else { return }
        // Other copies of the same words: upgrade and set-aside databases, and the collection exports.
        for name in try FileManager.default.contentsOfDirectory(atPath: organizer.path)
        where name.hasPrefix("clips.pre-v") || name.hasPrefix("clips.unreadable-") || name.hasPrefix("collections") {
            try FileManager.default.removeItem(at: organizer.appendingPathComponent(name))
        }
        let database = organizer.appendingPathComponent(LuskoClipStore.fileName)
        // SQLite's NOFOLLOW refuses a link anywhere in the path, such as /var.
        if exists(database) {
            try forget(removal, database: LuskoOrganizerSecureFile.realDirectory(organizer).appendingPathComponent(LuskoClipStore.fileName))
        }
    }

    private static func forget(_ removal: ClipRemoval, database: URL) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        func failure() -> Failure { Failure(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open") }
        guard sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { throw failure() }

        @discardableResult
        func run(_ sql: String, _ values: [String] = []) throws -> [[String]] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
            defer { sqlite3_finalize(statement) }
            for (index, value) in values.enumerated() {
                sqlite3_bind_text(statement, Int32(index + 1), value, -1, LuskoClipStore.transient)
            }
            var rows: [[String]] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    rows.append((0..<sqlite3_column_count(statement)).map { LuskoClipStore.text(statement!, $0) ?? "" })
                case SQLITE_DONE: return rows
                default: throw failure()
                }
            }
        }
        /// The saved rows whose `column` is one of `values`.
        func rows(_ column: String, _ values: Set<String>) throws -> Set<String> {
            var found = Set<String>()
            for chunk in LuskoClipStore.chunks(Array(values)) {
                let marks = LuskoClipStore.marks(chunk.count)
                for row in try run("SELECT id FROM items WHERE \(column) IN (\(marks))", chunk) { found.insert(row[0]) }
            }
            return found
        }

        try run("PRAGMA secure_delete = ON")
        try run("PRAGMA foreign_keys = ON")
        var delete = try rows("id", removal.rowIDs)
        if removal.rowsByHistoryID { delete.formUnion(try rows("upstream_id", removal.historyIDs)) }
        var leave = Set<String>()
        for id in try rows("id", removal.leftHistory) {
            // Saved before it was filed: without a confirmed filing nothing would hold it.
            let held = try run("SELECT 1 FROM collection_items WHERE item_id = ? AND deleted_at IS NULL AND confirmed = 1", [id])
            if held.isEmpty { delete.insert(id) } else { leave.insert(id) }
        }
        let bulk = delete.count >= LuskoClipStore.bulkDeleteThreshold
        var images = Set<String>()
        try run("BEGIN IMMEDIATE")
        // Gone from the history file and kept by the Organizer: not for its next launch to read as a delete.
        for chunk in LuskoClipStore.chunks(Array(removal.historyIDs)) {
            try run("UPDATE items SET in_upstream = 0 WHERE upstream_id IN (\(LuskoClipStore.marks(chunk.count)))", chunk)
        }
        for id in leave {
            try run("UPDATE items SET in_history = 0, in_upstream = 0, pinned_at = NULL, pin_sort = NULL, pin_label = NULL WHERE id = ?", [id])
        }
        if bulk { try run(LuskoClipSchema.ftsSecureDeleteOff) }
        for chunk in LuskoClipStore.chunks(Array(delete)) {
            let marks = LuskoClipStore.marks(chunk.count)
            for row in try run("SELECT image_name FROM items WHERE image_name IS NOT NULL AND id IN (\(marks))", chunk) { images.insert(row[0]) }
            try run("DELETE FROM ai_proposals WHERE item_id IN (\(marks))", chunk)
            try run("DELETE FROM collection_items WHERE item_id IN (\(marks))", chunk)
            try run("DELETE FROM item_rich WHERE item_id IN (\(marks))", chunk)
            try run("DELETE FROM items_fts WHERE rowid IN (SELECT rowid_alias FROM items WHERE id IN (\(marks)))", chunk)
            try run("DELETE FROM items WHERE id IN (\(marks))", chunk)
        }
        if bulk {
            try run("INSERT INTO items_fts(items_fts) VALUES('optimize')")
            try run(LuskoClipSchema.ftsSecureDeleteOn)
        }
        if removal.formatting {
            try run("DELETE FROM item_rich")
            try run("UPDATE items SET has_rich = 0 WHERE has_rich = 1")
        }
        try run("COMMIT")
        if bulk || removal.formatting { try run("VACUUM") }
        for name in images where LuskoClipStore.isSafeImageName(name) {
            guard try run("SELECT 1 FROM items WHERE image_name = ?", [name]).isEmpty else { continue }
            try? FileManager.default.removeItem(at: database.deletingLastPathComponent().appendingPathComponent("images/" + name))
        }
    }
}
