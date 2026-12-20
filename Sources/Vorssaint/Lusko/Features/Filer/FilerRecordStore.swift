// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The `record` table (docs/lusko/WPN-FILER-REBUILD.md §0.10): what deep read learned about one file, keyed by the file, its content state and the
// read settings. TEST-LINKED: Foundation and SQLite via `FilerStore`. A record is reused across runs: the same file, read the same way, is never
// asked about again.

import Foundation
import SQLite3

struct FilerRecord: Equatable, Sendable {
    var id: Int64 = 0
    var fileKey: String
    /// `FilerExtractor.hash`: size and modification time, as read.
    var forHash: String
    /// `FilerDeepReadSettings.readHash`: the settings, reading prompt and model it was read with.
    var readHash: String
    var contentSHA: String?
    /// `content`, `listing`, `name_only` or `unreadable`.
    var state: String
    var text: String
    var date = ""
    var dateFrom = ""
    var attention: [String] = []
    var fields: [String: String] = [:]
    /// The facts that were sent with it, as lines.
    var facts = ""
    var readNote = ""
    var model = ""
    var tokensIn: Int?
    var tokensOut: Int?
    var elapsed = 0.0
    var madeAt = 0.0
}

extension FilerStore {
    @discardableResult
    func saveRecord(_ r: FilerRecord) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        func opt(_ n: Int?) -> FilerBind { n.map { .int(Int64($0)) } ?? .null }
        try run("""
            INSERT INTO record(file_key, for_hash, read_hash, content_sha, state, text, date, date_from, attention, fields, facts, read_note, model, tokens_in, tokens_out, elapsed, made_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_key, for_hash, read_hash) DO UPDATE SET content_sha = excluded.content_sha, state = excluded.state, text = excluded.text,
              date = excluded.date, date_from = excluded.date_from, attention = excluded.attention, fields = excluded.fields, facts = excluded.facts,
              read_note = excluded.read_note, model = excluded.model, tokens_in = excluded.tokens_in, tokens_out = excluded.tokens_out,
              elapsed = excluded.elapsed, made_at = excluded.made_at
            """, [.text(r.fileKey), .text(r.forHash), .text(r.readHash), r.contentSHA.map { .text($0) } ?? .null, .text(r.state), .text(r.text), .text(r.date), .text(r.dateFrom),
                  .text(Self.json(r.attention)), .text(Self.jsonObject(r.fields)), .text(r.facts), .text(r.readNote), .text(r.model), opt(r.tokensIn), opt(r.tokensOut),
                  .real(r.elapsed), .real(r.madeAt)])
        return try scalar("SELECT id FROM record WHERE file_key = ? AND for_hash = ? AND read_hash = ?", [.text(r.fileKey), .text(r.forHash), .text(r.readHash)]) ?? 0
    }

    func record(fileKey: String, forHash: String, readHash: String) -> FilerRecord? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerRecord?
        try? query("SELECT id, file_key, for_hash, read_hash, content_sha, state, text, date, date_from, attention, fields, facts, read_note, model, tokens_in, tokens_out, elapsed, made_at FROM record WHERE file_key = ? AND for_hash = ? AND read_hash = ?",
                   [.text(fileKey), .text(forHash), .text(readHash)]) { s in
            func optInt(_ i: Int32) -> Int? { sqlite3_column_type(s, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, i)) }
            found = FilerRecord(id: sqlite3_column_int64(s, 0), fileKey: Self.text(s, 1), forHash: Self.text(s, 2), readHash: Self.text(s, 3),
                                contentSHA: sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : Self.text(s, 4), state: Self.text(s, 5), text: Self.text(s, 6),
                                date: Self.text(s, 7), dateFrom: Self.text(s, 8), attention: Self.strings(Self.text(s, 9)), fields: Self.stringObject(Self.text(s, 10)),
                                facts: Self.text(s, 11), readNote: Self.text(s, 12), model: Self.text(s, 13), tokensIn: optInt(14), tokensOut: optInt(15),
                                elapsed: sqlite3_column_double(s, 16), madeAt: sqlite3_column_double(s, 17))
            return false
        }
        return found
    }

    /// Removes the records of every listed file with this extension.
    func forgetRecords(ofExtension ext: String) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("DELETE FROM record WHERE file_key IN (SELECT file_key FROM file WHERE ext = ?)", [.text(ext)])
    }

    func recordCount() -> Int { Int((try? scalar("SELECT COUNT(*) FROM record")) ?? 0) }

    static func jsonObject(_ fields: [String: String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(fields)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func stringObject(_ json: String) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8))) ?? [:]
    }
}
