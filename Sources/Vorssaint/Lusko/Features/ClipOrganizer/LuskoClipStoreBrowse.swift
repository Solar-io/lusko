// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §9.3, §10.2, §10.4). The reads and the one reorder the browser needs beyond what the store
// already offered: a collection in its own order, a count per column, and where a file row's files are. TEST-LINKED.
//
// A collection is shown in the order the person gave it (`sort_key`), so it pages by that key and the membership id, never by an offset; every other
// list pages by `(last_copied_at, id)` in `LuskoClipStore.page`.

import Foundation
import SQLite3

/// A row of a collection: the row, and what only the membership knows.
struct LuskoClipMember: Equatable, Sendable {
    var row: LuskoClipRow
    var membershipID: String
    /// A snippet's name.
    var title: String?
    var sortKey: Double
    var confirmed: Bool
}

/// The keyset position inside a collection.
struct LuskoClipMemberCursor: Equatable, Sendable {
    var sortKey: Double
    var membershipID: String
}

/// One column's Clear, planned (see `columnClearPlan`).
struct LuskoClipColumnClear: Equatable, Sendable {
    var ids: [String]
    var deleted: Int
    var keptInCollections: Int
    var pinned: Int
    var upstreamIDs: [String: String]
}

extension LuskoClipStore {
    /// A page of one collection in the person's order, after `cursor`.
    func collectionPage(_ collectionID: String, column: String? = nil, after cursor: LuskoClipMemberCursor? = nil, limit: Int = 200) throws -> [LuskoClipMember] {
        lock.lock(); defer { lock.unlock() }
        var clauses = ["m.collection_id = ?", "m.deleted_at IS NULL"]
        var binds: [FilerBind] = [.text(collectionID)]
        if let column { clauses.append("COALESCE(i.column_user, i.column_auto) = ?"); binds.append(.text(column)) }
        if let cursor {
            clauses.append("(m.sort_key > ? OR (m.sort_key = ? AND m.id > ?))")
            binds += [.real(cursor.sortKey), .real(cursor.sortKey), .text(cursor.membershipID)]
        }
        var out: [LuskoClipMember] = []
        try query("""
            SELECT \(Self.rowColumns), \(Self.memberColumns) FROM collection_items m JOIN items i ON i.id = m.item_id
            WHERE \(clauses.joined(separator: " AND ")) ORDER BY m.sort_key, m.id LIMIT ?
            """, binds + [.int(Int64(limit))], deadline: nil) {
            out.append(LuskoClipMember(row: Self.row($0), membershipID: Self.text($0, MemberField.membershipID) ?? "", title: Self.text($0, MemberField.title),
                                       sortKey: Self.real($0, MemberField.sortKey) ?? 0, confirmed: (Self.int($0, MemberField.confirmed) ?? 0) != 0))
            return true
        }
        return out
    }

    /// What a Clear through `cutoff` would do, counted without doing it (§6.3): rows deleted, rows that leave History because a collection holds them, and pinned
    /// rows that stay. It reads the same plan `clear(throughCopiedAt:)` carries out, so the number shown is the number removed.
    func clearPreview(throughCopiedAt cutoff: Date) throws -> (deleted: Int, keptInCollections: Int, pinned: Int) {
        let rows = try candidates()
        let plan = LuskoClipRetention.plan(.clear(cutoff: cutoff.timeIntervalSince1970), rows)
        let pinned = rows.filter { $0.inHistory && $0.lastCopiedAt <= cutoff.timeIntervalSince1970 && $0.pinned }.count
        return (plan.delete.count, plan.leaveHistory.count, pinned)
    }

    /// What clearing one column would do (R3, §3.4): the rows to take out of History, how many of them a collection keeps, how many pins stay, and the upstream
    /// entry each row still has. Pinned rows stay, and a confirmed collection row leaves History but not its collection, exactly as a full Clear treats them.
    func columnClearPlan(column: String, throughCopiedAt cutoff: Date) throws -> LuskoClipColumnClear {
        let candidates = try candidates()
        lock.lock(); defer { lock.unlock() }
        var inColumn = Set<String>()
        var upstream: [String: String] = [:]
        try query("SELECT id, upstream_id, in_upstream FROM items WHERE COALESCE(column_user, column_auto) = ?", [.text(column)], deadline: nil) { s in
            guard let id = Self.text(s, 0) else { return true }
            inColumn.insert(id)
            if sqlite3_column_int64(s, 2) != 0, let held = Self.text(s, 1) { upstream[id] = held }
            return true
        }
        let rows = candidates.filter { inColumn.contains($0.id) }
        let plan = LuskoClipRetention.plan(.clear(cutoff: cutoff.timeIntervalSince1970), rows)
        let ids = plan.delete + plan.leaveHistory
        let going = Set(ids)
        return LuskoClipColumnClear(ids: ids, deleted: plan.delete.count, keptInCollections: plan.leaveHistory.count,
                                    pinned: rows.filter { $0.inHistory && $0.lastCopiedAt <= cutoff.timeIntervalSince1970 && $0.pinned }.count,
                                    upstreamIDs: upstream.filter { going.contains($0.key) })
    }

    /// The column a row filed under, by the entry upstream holds for it. nil when the store has no such row.
    func column(ofUpstream upstreamID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return try? text("SELECT COALESCE(column_user, column_auto) FROM items WHERE upstream_id = ? LIMIT 1", [.text(upstreamID)])
    }

    /// The paths a file row refers to, for the rows named. A row that is not a file row is absent.
    func filePaths(forRows ids: [String]) -> [String: [String]] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: [String]] = [:]
        for chunk in Self.chunks(ids) {
            try? query("SELECT id, file_paths FROM items WHERE kind = 'files' AND id IN (\(Self.marks(chunk.count)))", chunk.map { .text($0) }, deadline: nil) {
                guard let id = Self.text($0, 0) else { return true }
                out[id] = Self.text($0, 1).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
                return true
            }
        }
        return out
    }

    /// Which collections hold these rows, by name, in the person's order of collections (§10.2). A row in none is absent. Bounded by the page it is asked about.
    func collectionNames(forRows ids: [String]) -> [String: [String]] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: [String]] = [:]
        for chunk in Self.chunks(ids) {
            try? query("""
                SELECT m.item_id, c.name FROM collection_items m JOIN collections c ON c.id = m.collection_id AND c.deleted_at IS NULL
                WHERE m.deleted_at IS NULL AND m.item_id IN (\(Self.marks(chunk.count))) ORDER BY c.sort_key, c.id
                """, chunk.map { .text($0) }, deadline: nil) {
                if let id = Self.text($0, 0), let name = Self.text($0, 1) { out[id, default: []].append(name) }
                return true
            }
        }
        return out
    }

    /// Moves a membership so it sits just before `before` (the end when nil), by giving it a fractional key between its new neighbours (§3.4).
    func moveMembership(_ membershipID: String, before targetID: String?, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        guard let collection = try text("SELECT collection_id FROM collection_items WHERE id = ? AND deleted_at IS NULL", [.text(membershipID)]) else { return }
        try move(table: "collection_items", id: membershipID, before: targetID, scope: "collection_id = ? AND deleted_at IS NULL", scopeBinds: [.text(collection)], now: now)
    }

    /// The same for the collection list (§10.2: reorder).
    func moveCollection(_ id: String, before targetID: String?, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try move(table: "collections", id: id, before: targetID, scope: "deleted_at IS NULL", scopeBinds: [], now: now)
    }

    /// A snippet's name, or none.
    func setMembershipTitle(_ membershipID: String, to title: String?, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE collection_items SET title = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL", [title.map { .text($0) } ?? .null, .real(now.timeIntervalSince1970), .text(membershipID)])
        onCollectionsChanged?()
    }

    // MARK: Reads for the column panel (R2, §3.4, §3.6)

    /// Which columns hold at least one row in `scope`, by `EXISTS` probes and not a `GROUP BY`: at 50,000 rows that is 0.02 ms against 18 ms, and the panel
    /// shows no counts. An unpinned probe rides `items_list` and a pinned one rides `items_pins`, so neither scans.
    func presence(scope: LuskoClipScope = .history) throws -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        var clauses: [String] = []
        var binds: [FilerBind] = []
        Self.scopeClause(scope, &clauses, &binds)
        let base = clauses.map { $0 + " AND " }.joined()
        let here = "COALESCE(i.column_user, i.column_auto) = ?"
        var found = Set<String>()
        for column in LuskoClipColumn.allCases {
            let sql = "SELECT EXISTS(SELECT 1 FROM items i WHERE \(base)i.pinned_at IS NULL AND \(here)) OR EXISTS(SELECT 1 FROM items i WHERE \(base)i.pinned_at IS NOT NULL AND \(here))"
            let values = binds + [.text(column.rawValue)] + binds + [.text(column.rawValue)]
            if try scalar(sql, values) == 1 { found.insert(column.rawValue) }
        }
        return found
    }

    /// The pinned rows of a column (all columns when nil) in the person's order, `pin_sort` then `id`.
    func pins(column: String? = nil, scope: LuskoClipScope = .history, limit: Int = 200) throws -> [LuskoClipRow] {
        lock.lock(); defer { lock.unlock() }
        var clauses = ["i.pinned_at IS NOT NULL"]
        var binds: [FilerBind] = []
        Self.scopeClause(scope, &clauses, &binds)
        if let column { clauses.append("COALESCE(i.column_user, i.column_auto) = ?"); binds.append(.text(column)) }
        var rows: [LuskoClipRow] = []
        try query("SELECT \(Self.rowColumns) FROM items i WHERE \(clauses.joined(separator: " AND ")) ORDER BY i.pin_sort, i.id LIMIT ?",
                  binds + [.int(Int64(limit))], deadline: nil) { rows.append(Self.row($0)); return true }
        return rows
    }

    /// One keyset page of a column's UNPINNED rows, newest first. `page()` stays for the mixed list; this is the run under a column's pins.
    func listPage(column: String? = nil, scope: LuskoClipScope = .history, after cursor: LuskoClipCursor? = nil, limit: Int = 60) throws -> [LuskoClipRow] {
        lock.lock(); defer { lock.unlock() }
        return try pageRows(column: column, scope: scope, extra: "i.pinned_at IS NULL", after: cursor, limit: limit)
    }

    /// A pin's typed label (R2, §3.6). Only a pinned row takes one, an empty or blank label takes it away, and it is cut to `maxPinLabelCharacters`.
    /// It lives and dies with the pin: unpinning, or a pinned row leaving History, clears it (RM26).
    func setPinLabel(_ id: String, to label: String?) throws {
        lock.lock(); defer { lock.unlock() }
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let value: FilerBind = trimmed.isEmpty ? .null : .text(String(trimmed.prefix(LuskoClipSchema.maxPinLabelCharacters)))
        try run("UPDATE items SET pin_label = ? WHERE id = ? AND pinned_at IS NOT NULL", [value, .text(id)])
    }

    /// Moves a pin so it sits just before `before` (the end when nil). Pin order is ONE global key, `pin_sort`: a pin placed before another goes
    /// between that pin and whatever is just above it in the whole list, so it lands in the right place among its own column's pins and History follows.
    func movePin(_ id: String, before targetID: String?) throws {
        lock.lock(); defer { lock.unlock() }
        try move(table: "items", keyColumn: "pin_sort", id: id, before: targetID, scope: "pinned_at IS NOT NULL", scopeBinds: [], now: Date(), stamp: false, notify: false)
    }

    private func move(table: String, keyColumn: String = "sort_key", id: String, before targetID: String?, scope: String, scopeBinds: [FilerBind], now: Date,
                      stamp: Bool = true, notify: Bool = true) throws {
        func key(_ row: String) throws -> Double? {
            var found: Double?
            try query("SELECT \(keyColumn) FROM \(table) WHERE id = ? AND \(scope)", [.text(row)] + scopeBinds, deadline: nil) {
                if sqlite3_column_type($0, 0) != SQLITE_NULL { found = sqlite3_column_double($0, 0) }
                return false
            }
            return found
        }
        guard try key(id) != nil else { return }
        var fresh: Double
        if let targetID, targetID != id, let target = try key(targetID) {
            var before: Double?
            try query("SELECT max(\(keyColumn)) FROM \(table) WHERE \(scope) AND id <> ? AND \(keyColumn) < ?", scopeBinds + [.text(id), .real(target)], deadline: nil) {
                if sqlite3_column_type($0, 0) != SQLITE_NULL { before = sqlite3_column_double($0, 0) }
                return false
            }
            fresh = before.map { ($0 + target) / 2 } ?? target - 1
            if let before, !(fresh > before && fresh < target) {
                // The gap cannot be halved again: whole numbers, then the same move.
                try renumber(table: table, keyColumn: keyColumn, scope: scope, scopeBinds: scopeBinds)
                try move(table: table, keyColumn: keyColumn, id: id, before: targetID, scope: scope, scopeBinds: scopeBinds, now: now, stamp: stamp, notify: notify)
                return
            }
        } else if targetID == id {
            return
        } else {
            fresh = ((try scalar("SELECT COALESCE(MAX(\(keyColumn)), 0) + 1 FROM \(table) WHERE \(scope)", scopeBinds)).map(Double.init) ?? 1)
        }
        if stamp {
            try run("UPDATE \(table) SET \(keyColumn) = ?, updated_at = ? WHERE id = ?", [.real(fresh), .real(now.timeIntervalSince1970), .text(id)])
        } else {
            try run("UPDATE \(table) SET \(keyColumn) = ? WHERE id = ?", [.real(fresh), .text(id)])
        }
        if notify { onCollectionsChanged?() }
    }

    /// Whole-number keys again, in the current order: only when halving the gap would stop making a distinct number.
    private func renumber(table: String, keyColumn: String, scope: String, scopeBinds: [FilerBind]) throws {
        var ids: [String] = []
        try query("SELECT id FROM \(table) WHERE \(scope) ORDER BY \(keyColumn), id", scopeBinds, deadline: nil) {
            if let id = Self.text($0, 0) { ids.append(id) }
            return true
        }
        try transaction {
            for (index, id) in ids.enumerated() { try run("UPDATE \(table) SET \(keyColumn) = ? WHERE id = ?", [.real(Double(index + 1)), .text(id)]) }
        }
    }
}
