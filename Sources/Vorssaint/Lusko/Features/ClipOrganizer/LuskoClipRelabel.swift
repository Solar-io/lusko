// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §1.2 G45, §3.9). The background relabel: rows classified under an older `LuskoClipClassifier.version` are classified again. Before this
// nothing ran it (`needsRelabel` had no caller), so a rule change reached only what was copied afterwards. TEST-LINKED.
//
//   * 500 ROWS PER STORE-QUEUE JOB, and the next job is queued BEHIND whatever is already waiting. The store queue is serial, so a capture that lands while a relabel runs waits for one batch, not for
//     the library. (RM28, `ClipClassify.relabelYields`.)
//   * THE PERSON'S COLUMN STANDS. A relabel writes `column_auto` and nothing else about the column: `column_user` is never read or written here, and the list shows `COALESCE(column_user, column_auto)`.
//     So a row the person filed under Code stays under Code when the classifier now says Colors, and takes the new answer back if they choose Automatic. (RM28, `ClipClassify.relabelKeepsUserColumn`.)
//   * THE ROW ADVANCES ONLY WHEN IT IS WRITTEN. The update is `WHERE classifier_version < version`, so a row a capture just wrote at the current version is not overwritten, and a pass stopped halfway
//     (quit, crash) resumes from the first row still behind on the next launch.
//   * A row that no longer reads as the same kind of thing (a colour that is now a link, say) also gets its `clean_url` and `color_rgba` set from the new answer, so the card and the swatch agree with the column.

import Foundation

struct LuskoClipRelabelTotals: Equatable, Sendable {
    var jobs = 0
    var scanned = 0
    var written = 0
}

enum LuskoClipRelabel {
    static let batchSize = 500

    /// One job: the next `batch` rows behind `version` after `cursor`, classified and written. Store queue. Returns where to resume, or nil when no row is left behind.
    static func step(store: LuskoClipStore, after cursor: Int64, version: Int = LuskoClipClassifier.version, batch: Int = batchSize,
                     rules: URLCleaning.Rules = .none) throws -> (next: Int64?, scanned: Int, written: Int) {
        let rows = try store.relabelRows(below: version, after: cursor, limit: batch)
        guard let last = rows.last else { return (nil, 0, 0) }
        var writes: [LuskoClipStore.RelabelWrite] = []
        for row in rows {
            let input = LuskoClipClassifyInput(kind: ClipboardHistoryEntryKind(rawValue: row.kind) ?? .text, text: row.text ?? "", filePaths: row.filePaths)
            let result = LuskoClipClassifier.classify(input, rules: rules)
            var rgba: String?
            if result.column == .color, input.kind == .text, let color = LuskoClipColorParser.swatch(row.text ?? "") {
                rgba = String(format: "%.4f,%.4f,%.4f,%.4f", locale: Locale(identifier: "en_US_POSIX"), color.red, color.green, color.blue, color.alpha)
            }
            writes.append(LuskoClipStore.RelabelWrite(id: row.id, column: result.column.rawValue, cleanURL: result.cleanURL, colorRGBA: rgba))
        }
        let written = try store.applyRelabel(writes, version: version)
        return (rows.count < batch ? nil : last.rowid, rows.count, written)
    }

    /// Runs the whole pass as a chain of jobs on `queue`, each queued after the last finishes, so anything else on the queue runs between two of them. Call from any thread.
    static func start(store: LuskoClipStore, queue: DispatchQueue, version: Int = LuskoClipClassifier.version, batch: Int = batchSize,
                      rules: @escaping () -> URLCleaning.Rules = { .none }, progress: ((LuskoClipRelabelTotals) -> Void)? = nil, finished: ((LuskoClipRelabelTotals) -> Void)? = nil) {
        var totals = LuskoClipRelabelTotals()
        func job(after cursor: Int64) {
            queue.async {
                guard let outcome = try? step(store: store, after: cursor, version: version, batch: batch, rules: rules()) else { finished?(totals); return }
                totals.jobs += 1
                totals.scanned += outcome.scanned
                totals.written += outcome.written
                progress?(totals)
                if let next = outcome.next { job(after: next) } else { finished?(totals) }
            }
        }
        job(after: 0)
    }
}

extension LuskoClipStore {
    struct RelabelRow {
        let rowid: Int64
        let id: String
        let kind: String
        /// The first 16 KB of a text row, which is all the classifier reads.
        let text: String?
        let filePaths: [String]
    }

    struct RelabelWrite: Equatable {
        let id: String
        let column: String
        let cleanURL: String?
        let colorRGBA: String?
    }

    func relabelRows(below version: Int, after rowid: Int64, limit: Int) throws -> [RelabelRow] {
        lock.lock(); defer { lock.unlock() }
        var rows: [RelabelRow] = []
        try query("""
            SELECT rowid, id, kind, COALESCE(substr(body, 1, 16384), preview), file_paths FROM items
            WHERE classifier_version < ?1 AND rowid > ?2 ORDER BY rowid LIMIT ?3
            """, [.int(Int64(version)), .int(rowid), .int(Int64(limit))], deadline: nil) { s in
            let paths = Self.text(s, 4).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            rows.append(RelabelRow(rowid: Self.int(s, 0) ?? 0, id: Self.text(s, 1) ?? "", kind: Self.text(s, 2) ?? "text", text: Self.text(s, 3), filePaths: paths))
            return true
        }
        return rows
    }

    /// Writes the new automatic answers in one transaction. Never touches `column_user`. A row already at `version` or beyond is left as it is.
    @discardableResult
    func applyRelabel(_ writes: [RelabelWrite], version: Int) throws -> Int {
        try transaction {
            var written = 0
            for write in writes {
                written += try run("""
                    UPDATE items SET column_auto = ?1, classifier_version = ?2, clean_url = ?3, color_rgba = ?4 WHERE id = ?5 AND classifier_version < ?2
                    """, [.text(write.column), .int(Int64(version)), write.cleanURL.map { .text($0) } ?? .null, write.colorRGBA.map { .text($0) } ?? .null, .text(write.id)])
            }
            return written
        }
    }
}
