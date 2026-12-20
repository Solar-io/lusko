// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §3.3, §3.4, §4.2). Collections, memberships, snippets and the portable
// `collections.json`. TEST-LINKED.
//
// A collection item is any kind of row; a SNIPPET is a text membership with a title, on a row with `origin = 'snippet'` and `in_history = 0`.
// Editing a snippet never rewrites history: it finds or creates the row for the new text and repoints the membership (§3.3).
// Collections and memberships carry UUIDs, `updated_at` and `deleted_at` tombstones and fractional sort keys, so a later sync could merge
// them (§3.4). A tombstone lasts only as long as the item does: deleting the item itself removes its memberships outright, because a
// membership may not outlive the row it points at.

import Foundation
import SQLite3

extension LuskoClipStore {
    // MARK: Collections

    @discardableResult
    func createCollection(name: String, id: String = UUID().uuidString, now: Date = Date()) throws -> String {
        lock.lock(); defer { lock.unlock() }
        let next = (try scalar("SELECT COALESCE(MAX(sort_key), 0) + 1 FROM collections") ?? 1)
        let stamp = now.timeIntervalSince1970
        try run("INSERT OR IGNORE INTO collections(id, name, sort_key, created_at, updated_at) VALUES(?,?,?,?,?)",
                [.text(id), .text(name), .real(Double(next)), .real(stamp), .real(stamp)])
        onCollectionsChanged?()
        return id
    }

    func renameCollection(_ id: String, to name: String, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE collections SET name = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL", [.text(name), .real(now.timeIntervalSince1970), .text(id)])
        onCollectionsChanged?()
    }

    func collections() throws -> [LuskoClipCollection] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipCollection] = []
        try query("""
            SELECT c.id, c.name, c.sort_key, c.ai_hint, c.ai_excluded,
              (SELECT count(*) FROM collection_items m WHERE m.collection_id = c.id AND m.deleted_at IS NULL)
            FROM collections c WHERE c.deleted_at IS NULL ORDER BY c.sort_key, c.id
            """, [], deadline: nil) {
            out.append(LuskoClipCollection(id: Self.text($0, 0) ?? "", name: Self.text($0, 1) ?? "", sortKey: sqlite3_column_double($0, 2), aiHint: Self.text($0, 3),
                                           aiExcluded: sqlite3_column_int64($0, 4) != 0, itemCount: Int(sqlite3_column_int64($0, 5))))
            return true
        }
        return out
    }

    /// How many items exist ONLY in this collection: the number the confirmation before deleting it names (§6.1).
    func itemsOnlyIn(collection id: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("""
            SELECT count(*) FROM collection_items m JOIN items i ON i.id = m.item_id
            WHERE m.collection_id = ? AND m.deleted_at IS NULL AND i.in_history = 0 AND i.pinned_at IS NULL
              AND NOT EXISTS (SELECT 1 FROM collection_items o WHERE o.item_id = m.item_id AND o.collection_id <> m.collection_id AND o.deleted_at IS NULL)
            """, [.text(id)])) ?? 0)
    }

    /// Tombstones the collection and its memberships, then removes whatever nothing holds any more.
    @discardableResult
    func deleteCollection(_ id: String, now: Date = Date()) throws -> LuskoClipRemoval {
        lock.lock(); defer { lock.unlock() }
        let stamp = now.timeIntervalSince1970
        var held: [String] = []
        try transaction {
            try query("SELECT item_id FROM collection_items WHERE collection_id = ? AND deleted_at IS NULL", [.text(id)], deadline: nil) { if let item = Self.text($0, 0) { held.append(item) }; return true }
            try run("UPDATE collection_items SET deleted_at = ?, updated_at = ? WHERE collection_id = ? AND deleted_at IS NULL", [.real(stamp), .real(stamp), .text(id)])
            try run("UPDATE collections SET deleted_at = ?, updated_at = ? WHERE id = ?", [.real(stamp), .real(stamp), .text(id)])
        }
        onCollectionsChanged?()
        let removal = LuskoClipRemoval(deleted: try pruneOrphans(held))
        // Deleting a collection deletes the snippets only it held; the upgrade backup would keep their words (S15).
        if removal.deleted > 0 { removeUpgradeBackups() }
        return removal
    }

    // MARK: Memberships

    /// Files `itemID` in `collectionID`. A second filing of the same pair updates the first instead of adding another.
    @discardableResult
    func addToCollection(itemID: String, collectionID: String, title: String? = nil, addedBy: String = "user", confirmed: Bool = true, now: Date = Date()) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        guard try scalar("SELECT count(*) FROM collections WHERE id = ? AND deleted_at IS NULL", [.text(collectionID)]) == 1,
              try scalar("SELECT count(*) FROM items WHERE id = ?", [.text(itemID)]) == 1 else { return nil }
        let stamp = now.timeIntervalSince1970
        if let live = try text("SELECT id FROM collection_items WHERE collection_id = ? AND item_id = ? AND deleted_at IS NULL", [.text(collectionID), .text(itemID)]) {
            try run("UPDATE collection_items SET title = COALESCE(?, title), confirmed = max(confirmed, ?), updated_at = ? WHERE id = ?",
                    [title.map { .text($0) } ?? .null, .int(confirmed ? 1 : 0), .real(stamp), .text(live)])
            onCollectionsChanged?()
            return live
        }
        let id = UUID().uuidString
        let order = (try scalar("SELECT COALESCE(MAX(sort_key), 0) + 1 FROM collection_items WHERE collection_id = ?", [.text(collectionID)]) ?? 1)
        try run("INSERT INTO collection_items(id, collection_id, item_id, title, sort_key, added_by, confirmed, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
                [.text(id), .text(collectionID), .text(itemID), title.map { .text($0) } ?? .null, .real(Double(order)), .text(addedBy), .int(confirmed ? 1 : 0), .real(stamp), .real(stamp)])
        onCollectionsChanged?()
        return id
    }

    /// Accepts an AI proposal: the filing becomes the person's own and starts to protect the row.
    func confirmMembership(itemID: String, collectionID: String, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE collection_items SET confirmed = 1, updated_at = ? WHERE item_id = ? AND collection_id = ? AND deleted_at IS NULL",
                [.real(now.timeIntervalSince1970), .text(itemID), .text(collectionID)])
        onCollectionsChanged?()
    }

    /// Takes the item out of the collection. The row goes too when nothing else holds it.
    @discardableResult
    func removeFromCollection(itemID: String, collectionID: String, now: Date = Date()) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let stamp = now.timeIntervalSince1970
        try run("UPDATE collection_items SET deleted_at = ?, updated_at = ? WHERE item_id = ? AND collection_id = ? AND deleted_at IS NULL",
                [.real(stamp), .real(stamp), .text(itemID), .text(collectionID)])
        onCollectionsChanged?()
        let removed = try pruneOrphans([itemID])
        // The row went with its last filing: the upgrade backup would keep its words (S15).
        if removed > 0 { removeUpgradeBackups() }
        return removed
    }

    func memberships(in collectionID: String) throws -> [LuskoClipMembership] {
        lock.lock(); defer { lock.unlock() }
        var out: [LuskoClipMembership] = []
        try query("SELECT id, collection_id, item_id, title, sort_key, added_by, confirmed FROM collection_items WHERE collection_id = ? AND deleted_at IS NULL ORDER BY sort_key, id",
                  [.text(collectionID)], deadline: nil) {
            out.append(LuskoClipMembership(id: Self.text($0, 0) ?? "", collectionID: Self.text($0, 1) ?? "", itemID: Self.text($0, 2) ?? "", title: Self.text($0, 3),
                                           sortKey: sqlite3_column_double($0, 4), addedBy: Self.text($0, 5) ?? "", confirmed: sqlite3_column_int64($0, 6) != 0))
            return true
        }
        return out
    }

    /// Removes rows that live only through a collection (`in_history = 0`) and have no live membership left.
    private func pruneOrphans(_ ids: [String]) throws -> Int {
        var orphans: [String] = []
        for chunk in Self.chunks(ids) {
            try query("""
                SELECT id FROM items WHERE id IN (\(Self.marks(chunk.count))) AND in_history = 0
                  AND NOT EXISTS (SELECT 1 FROM collection_items m WHERE m.item_id = items.id AND m.deleted_at IS NULL)
                """, chunk.map { .text($0) }, deadline: nil) { if let id = Self.text($0, 0) { orphans.append(id) }; return true }
        }
        return try purge(orphans)
    }

    // MARK: Snippets

    /// A typed snippet: a text row that lives only through the collection, with a title.
    @discardableResult
    func createSnippet(title: String, text: String, collectionID: String, column: String, classifierVersion: Int, now: Date = Date()) throws -> String? {
        let item = Self.snippetItem(text: text, column: column, classifierVersion: classifierVersion, now: now)
        let row = try upsert(item)
        return try addToCollection(itemID: row.id, collectionID: collectionID, title: title, addedBy: "user", confirmed: true, now: now)
    }

    /// Editing a snippet's text finds or creates the row for the new text and repoints the membership; the old row is untouched
    /// unless nothing holds it any more.
    func editSnippet(membershipID: String, text: String, column: String, classifierVersion: Int, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        guard let old = try self.text("SELECT item_id FROM collection_items WHERE id = ? AND deleted_at IS NULL", [.text(membershipID)]) else { return }
        let row = try upsert(Self.snippetItem(text: text, column: column, classifierVersion: classifierVersion, now: now, inHistory: false))
        try run("UPDATE collection_items SET item_id = ?, updated_at = ? WHERE id = ?", [.text(row.id), .real(now.timeIntervalSince1970), .text(membershipID)])
        onCollectionsChanged?()
        if old != row.id { _ = try pruneOrphans([old]) }
    }

    private static func snippetItem(text: String, column: String, classifierVersion: Int, now: Date, inHistory: Bool = false) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .snippet, kind: .text, column: column, classifierVersion: classifierVersion, contentHash: contentHash(text: text), body: text,
                         preview: String(text.prefix(LuskoClipSchema.previewCharacters)), copiedAt: now, inHistory: inHistory)
    }

    // MARK: collections.json

    struct PortableItem: Codable, Equatable {
        var membershipID: String, title: String?, sortKey: Double, addedBy: String, confirmed: Bool
        var kind: String, column: String, classifierVersion: Int, contentHash: String
        var text: String?, filePaths: [String], imageName: String?
    }
    struct PortableCollection: Codable, Equatable {
        var id: String, name: String, sortKey: Double, items: [PortableItem]
    }
    struct PortableFile: Codable, Equatable {
        var version = 1
        var collections: [PortableCollection]
    }

    /// The portable copy of every collection, its memberships and its text (§4.2). Plain text only: rich payloads are not part of it.
    func exportCollections() throws -> Data {
        lock.lock(); defer { lock.unlock() }
        var out: [PortableCollection] = []
        for collection in try collections() {
            var items: [PortableItem] = []
            try query("""
                SELECT m.id, m.title, m.sort_key, m.added_by, m.confirmed, i.kind, COALESCE(i.column_user, i.column_auto), i.classifier_version, i.content_hash,
                       i.body, i.file_paths, i.image_name
                FROM collection_items m JOIN items i ON i.id = m.item_id WHERE m.collection_id = ? AND m.deleted_at IS NULL ORDER BY m.sort_key, m.id
                """, [.text(collection.id)], deadline: nil) { s in
                let paths = Self.text(s, 10).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
                items.append(PortableItem(membershipID: Self.text(s, 0) ?? "", title: Self.text(s, 1), sortKey: sqlite3_column_double(s, 2), addedBy: Self.text(s, 3) ?? "user",
                                          confirmed: sqlite3_column_int64(s, 4) != 0, kind: Self.text(s, 5) ?? "text", column: Self.text(s, 6) ?? "",
                                          classifierVersion: Int(sqlite3_column_int64(s, 7)), contentHash: Self.text(s, 8) ?? "", text: Self.text(s, 9), filePaths: paths, imageName: Self.text(s, 11)))
                return true
            }
            out.append(PortableCollection(id: collection.id, name: collection.name, sortKey: collection.sortKey, items: items))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(PortableFile(collections: out))
    }

    /// Writes `collections.json` next to the database: private, atomic, through the same helper as every other state file.
    func writeCollectionsFile() throws {
        try LuskoOrganizerSecureFile.write(try exportCollections(), to: directory.appendingPathComponent("collections.json"))
    }

    /// Rebuilds collections from a portable copy (after a quarantine, or a restore). Existing rows with the same content are reused.
    @discardableResult
    func importCollections(_ data: Data, now: Date = Date()) throws -> LuskoClipImportedCollections {
        guard let file = try? JSONDecoder().decode(PortableFile.self, from: data), file.version == 1 else { throw LuskoClipError.refused("not a collections file") }
        lock.lock(); defer { lock.unlock() }
        var count = 0
        try transaction {
            for collection in file.collections {
                try createCollection(name: collection.name, id: collection.id, now: now)
                for item in collection.items {
                    guard let kind = LuskoClipKind(rawValue: item.kind) else { continue }
                    let new = LuskoClipNewItem(origin: .import, kind: kind, column: item.column, classifierVersion: item.classifierVersion, contentHash: item.contentHash, body: item.text,
                                               preview: String((item.text ?? item.filePaths.first ?? "").prefix(LuskoClipSchema.previewCharacters)), filePaths: item.filePaths,
                                               imageName: item.imageName, copiedAt: now, inHistory: false)
                    let row = try upsert(new)
                    if try addToCollection(itemID: row.id, collectionID: collection.id, title: item.title, addedBy: item.addedBy, confirmed: item.confirmed, now: now) != nil { count += 1 }
                }
            }
        }
        return LuskoClipImportedCollections(collections: file.collections.count, items: count)
    }
}

/// What an import brought back: collections and, separately, the items filed in them.
struct LuskoClipImportedCollections: Equatable, Sendable {
    var collections: Int
    var items: Int
}
