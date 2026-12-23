// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §9.2). Search: the query normaliser, the MATCH builder, the short-token path.
// TEST-LINKED.
//
// WHAT THE PERSON TYPES IS NEVER SQL AND NEVER FTS SYNTAX. Every token is folded exactly as upstream folds it, then becomes one quoted FTS5
// phrase (quotes doubled) inside ONE bound parameter. `"`, `*`, `-`, `:`, `NEAR`, `'` and the rest are just characters to look for.
// Trigram tokenising needs three characters, so a shorter token is matched with `instr` on the candidates (or, with nothing longer, on the
// newest 5,000 rows), which keeps today's "any substring" behaviour (`thub` finds `github`).
//
// Only `body` is indexed (first 32 KB, normalised). `item_rich` is never indexed (§3.5), and nothing here reads it.

import Foundation
import SQLite3

enum LuskoClipScope: Equatable, Sendable {
    /// Rows shown in History.
    case history
    /// Pinned rows, in or out of History.
    case pinned
    /// Every row, including those that live only through a collection.
    case all
    case collection(String)
}

/// A query split the way §9.2 describes.
struct LuskoClipSearchPlan: Equatable, Sendable {
    /// One bound parameter: each long token as a quoted phrase, all required. nil when every token is short.
    var match: String?
    /// Tokens of one or two characters, matched with `instr`.
    var shortTokens: [String]
    var isEmpty: Bool { match == nil && shortTokens.isEmpty }
}

enum LuskoClipSearch {
    /// How many of the newest rows a query of only short tokens scans.
    static let shortScanRows = 5_000
    static let defaultDeadline: TimeInterval = 0.15

    /// Upstream's own folding (case, diacritics, width, no locale), so the index and the query agree with today's search.
    static func normalized(_ text: String) -> String { ClipboardHistorySearch.normalized(text) }

    static func tokens(_ query: String) -> [String] {
        normalized(query).split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
    }

    /// One token as one FTS5 phrase. The only characters that need care inside a quoted phrase are the quotes, which are doubled.
    static func phrase(_ token: String) -> String {
        "\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func plan(_ query: String) -> LuskoClipSearchPlan {
        var longTokens: [String] = []
        var short: [String] = []
        for token in tokens(query) {
            if token.unicodeScalars.count >= 3 { longTokens.append(phrase(token)) } else { short.append(token) }
        }
        return LuskoClipSearchPlan(match: longTokens.isEmpty ? nil : longTokens.joined(separator: " "), shortTokens: short)
    }

    /// The text that goes into `items_fts`: the first 32 KB of the normalised body; file names for files; a label and the dimensions for images,
    /// then on the following lines the text read in them.
    static func indexText(kind: LuskoClipKind, body: String?, filePaths: [String], imageWidth: Int?, imageHeight: Int?, imageText: String? = nil) -> String {
        switch kind {
        case .text:
            return prefix(normalized(body ?? ""), utf8Bytes: LuskoClipSchema.indexedBytes)
        case .image:
            let size = imageWidth.flatMap { width in imageHeight.map { "\(width)x\($0)" } } ?? ""
            // Folded line by line: the line breaks tell the label from the text read, and one line of it from the next.
            let lines = ["image png \(size)"] + (imageText ?? "").split(separator: "\n").map(String.init)
            return prefix(lines.map(normalized).joined(separator: "\n"), utf8Bytes: LuskoClipSchema.indexedBytes)
        case .files:
            return prefix(normalized(filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: " ")), utf8Bytes: LuskoClipSchema.indexedBytes)
        }
    }

    /// At most `utf8Bytes` bytes, cut on a character boundary.
    static func prefix(_ text: String, utf8Bytes: Int) -> String {
        guard text.utf8.count > utf8Bytes else { return text }
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let size = String(text[index]).utf8.count
            if used + size > utf8Bytes { break }
            used += size
            end = text.index(after: index)
        }
        return String(text[..<end])
    }
}

extension LuskoClipStore {
    /// Rows matching `query`, best first: pinned, then the FTS5 rank, then newest. Runs under a deadline (150 ms by default); `cancelled` lets
    /// the caller drop a stale keystroke's work. An empty query is not a search: use `page`.
    func search(_ query: String, column: String? = nil, scope: LuskoClipScope = .history, limit: Int = 200,
                deadline: TimeInterval = LuskoClipSearch.defaultDeadline, cancelled: (() -> Bool)? = nil) throws -> [LuskoClipRow] {
        let plan = LuskoClipSearch.plan(query)
        guard !plan.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var clauses: [String] = []
        var binds: [FilerBind] = []
        Self.scopeClause(scope, &clauses, &binds)
        if let column { clauses.append("COALESCE(i.column_user, i.column_auto) = ?"); binds.append(.text(column)) }
        let shortClause = plan.shortTokens.map { _ in "instr(items_fts.body, ?) > 0" }
        let sql: String
        var values: [FilerBind] = []
        if let match = plan.match {
            sql = """
                SELECT \(Self.rowColumns) FROM items_fts JOIN items i ON i.rowid_alias = items_fts.rowid
                WHERE items_fts MATCH ?\((clauses + shortClause).map { " AND " + $0 }.joined())
                ORDER BY (i.pinned_at IS NULL), bm25(items_fts), i.last_copied_at DESC, i.id LIMIT ?
                """
            values = [.text(match)] + binds + plan.shortTokens.map { .text($0) } + [.int(Int64(limit))]
        } else {
            // Only short tokens: look through the newest rows rather than the whole table.
            sql = """
                SELECT \(Self.rowColumns) FROM (SELECT * FROM items i\(clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND "))
                  ORDER BY last_copied_at DESC, id LIMIT \(LuskoClipSearch.shortScanRows)) i
                JOIN items_fts ON items_fts.rowid = i.rowid_alias
                WHERE \(shortClause.joined(separator: " AND "))
                ORDER BY (i.pinned_at IS NULL), i.last_copied_at DESC, i.id LIMIT ?
                """
            values = binds + plan.shortTokens.map { .text($0) } + [.int(Int64(limit))]
        }
        var rows: [LuskoClipRow] = []
        try self.query(sql, values, deadline: Date().addingTimeInterval(deadline), cancelled: cancelled) { rows.append(Self.row($0)); return true }
        return rows
    }

    /// One search answered for every list at once (R2, §3.4). Ids first: one pass ranks the hits twice, once overall for History and once inside each
    /// column, and only the winners' rows are then read. At 50,000 rows and a very common word that is 49 ms against 90 for seven separate searches.
    /// The person's text goes through `LuskoClipSearch.plan` exactly as in `search`: one quoted phrase per token inside one bound parameter, never SQL
    /// and never FTS syntax. `columns` are the lists on screen; a row in any other column can still reach History. `perColumn` bounds every list,
    /// History included.
    func searchGrouped(_ query: String, columns: [String], scope: LuskoClipScope = .history, perColumn: Int = 60,
                       deadline: TimeInterval = LuskoClipSearch.defaultDeadline, cancelled: (() -> Bool)? = nil) throws -> LuskoClipGroupedSearch {
        let plan = LuskoClipSearch.plan(query)
        guard !plan.isEmpty else { return LuskoClipGroupedSearch() }
        lock.lock(); defer { lock.unlock() }
        let limitDate = Date().addingTimeInterval(deadline)
        var clauses: [String] = []
        var binds: [FilerBind] = []
        Self.scopeClause(scope, &clauses, &binds)
        let shortClause = plan.shortTokens.map { _ in "instr(items_fts.body, ?) > 0" }
        let hits: String
        var values: [FilerBind]
        if let match = plan.match {
            hits = """
                SELECT i.id AS id, COALESCE(i.column_user, i.column_auto) AS col, (i.pinned_at IS NULL) AS unp, bm25(items_fts) AS rk, i.last_copied_at AS lc
                FROM items_fts JOIN items i ON i.rowid_alias = items_fts.rowid
                WHERE items_fts MATCH ?\((clauses + shortClause).map { " AND " + $0 }.joined())
                """
            values = [.text(match)] + binds + plan.shortTokens.map { .text($0) }
        } else {
            hits = """
                SELECT i.id AS id, COALESCE(i.column_user, i.column_auto) AS col, (i.pinned_at IS NULL) AS unp, 0.0 AS rk, i.last_copied_at AS lc
                FROM (SELECT * FROM items i\(clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND "))
                  ORDER BY last_copied_at DESC, id LIMIT \(LuskoClipSearch.shortScanRows)) i
                JOIN items_fts ON items_fts.rowid = i.rowid_alias
                WHERE \(shortClause.joined(separator: " AND "))
                """
            values = binds + plan.shortTokens.map { .text($0) }
        }
        let inColumns = columns.isEmpty ? "" : " OR (rc <= ? AND col IN (\(Self.marks(columns.count))))"
        values += [.int(Int64(perColumn))] + (columns.isEmpty ? [] : [.int(Int64(perColumn))] + columns.map { .text($0) })
        var winners: [(id: String, column: String, inColumn: Int64, overall: Int64)] = []
        try self.query("""
            SELECT id, col, rc, ra FROM (
              SELECT id, col, row_number() OVER (PARTITION BY col ORDER BY unp, rk, lc DESC, id) AS rc,
                              row_number() OVER (ORDER BY unp, rk, lc DESC, id) AS ra FROM (\(hits)))
            WHERE ra <= ?\(inColumns) ORDER BY ra
            """, values, deadline: limitDate, cancelled: cancelled) {
            winners.append((Self.text($0, 0) ?? "", Self.text($0, 1) ?? "", sqlite3_column_int64($0, 2), sqlite3_column_int64($0, 3)))
            return true
        }
        var rows: [String: LuskoClipRow] = [:]
        for chunk in Self.chunks(Array(Set(winners.map(\.id)))) {
            try self.query("SELECT \(Self.rowColumns) FROM items i WHERE i.id IN (\(Self.marks(chunk.count)))", chunk.map { .text($0) }, deadline: limitDate, cancelled: cancelled) {
                let row = Self.row($0)
                rows[row.id] = row
                return true
            }
        }
        var result = LuskoClipGroupedSearch()
        result.history = winners.filter { $0.overall <= Int64(perColumn) }.compactMap { rows[$0.id] }
        let wanted = Set(columns)
        for column in wanted {
            let ranked = winners.filter { $0.column == column && $0.inColumn <= Int64(perColumn) }.sorted { $0.inColumn < $1.inColumn }
            result.columns[column] = ranked.compactMap { rows[$0.id] }
        }
        return result
    }

    static func scopeClause(_ scope: LuskoClipScope, _ clauses: inout [String], _ binds: inout [FilerBind]) {
        switch scope {
        case .history: clauses.append("i.in_history = 1")
        case .pinned: clauses.append("i.pinned_at IS NOT NULL")
        case .all: break
        case .collection(let id):
            clauses.append("i.id IN (SELECT item_id FROM collection_items WHERE collection_id = ? AND deleted_at IS NULL)")
            binds.append(.text(id))
        }
    }
}
