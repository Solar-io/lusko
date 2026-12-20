// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The call recorder (docs/lusko/WPN-FILER-REBUILD.md §0.8, decision 33). TEST-LINKED: Foundation, SQLite via `FilerStore`, the AI client.
//
// Every underlying request goes into `ai_call` exactly as it was sent, with its exact reply, tokens, time and the web tools the model used.
// A repair retry is its own row. Pictures are kept as sent, one file each, in a private folder (`0600`), and removed by overwriting first.
// This DELIBERATELY holds file text, which the rest of the library never does, so it exists only when a recorder is given to the AI gate.

import Foundation
import SQLite3

struct FilerCallRow: Equatable, Sendable {
    var id: Int64
    var runID: Int64?
    var stage: String
    var fileIDs: [String]
    var provider: String
    var model: String
    /// The request as JSON: messages (role, text, picture file names), schema, output limit, web tools.
    var request: String
    var pictures: [String]
    var reply: String
    /// Web tools the model used, as JSON `[{"name","input"}]`.
    var tools: String
    var tokensIn: Int?
    var tokensOut: Int?
    var tokensCached: Int?
    var elapsed: Double
    var outcome: String
    var error: String
    var at: Double
}

extension FilerStore {
    @discardableResult
    func addCall(_ call: FilerCallRow) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        func opt(_ n: Int?) -> FilerBind { n.map { .int(Int64($0)) } ?? .null }
        try run("""
            INSERT INTO ai_call(run_id, stage, file_ids, provider, model, request, pictures, reply, tools, tokens_in, tokens_out, tokens_cached, elapsed, outcome, error, at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [call.runID.map { .int($0) } ?? .null, .text(call.stage), .text(Self.json(call.fileIDs)), .text(call.provider), .text(call.model), .text(call.request),
                  .text(Self.json(call.pictures)), .text(call.reply), .text(call.tools), opt(call.tokensIn), opt(call.tokensOut), opt(call.tokensCached),
                  .real(call.elapsed), .text(call.outcome), .text(call.error), .real(call.at)])
        return try scalar("SELECT last_insert_rowid()") ?? 0
    }

    private static func callColumns(texts: Bool) -> String {
        "SELECT id, run_id, stage, file_ids, provider, model, \(texts ? "request" : "''"), pictures, \(texts ? "reply" : "''"), tools, tokens_in, tokens_out, tokens_cached, elapsed, outcome, error, at FROM ai_call WHERE "
    }

    private static func callRow(_ s: OpaquePointer) -> FilerCallRow {
        func optInt(_ i: Int32) -> Int? { sqlite3_column_type(s, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, i)) }
        return FilerCallRow(id: sqlite3_column_int64(s, 0), runID: sqlite3_column_type(s, 1) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 1),
                            stage: text(s, 2), fileIDs: strings(text(s, 3)), provider: text(s, 4), model: text(s, 5),
                            request: text(s, 6), pictures: strings(text(s, 7)), reply: text(s, 8), tools: text(s, 9),
                            tokensIn: optInt(10), tokensOut: optInt(11), tokensCached: optInt(12), elapsed: sqlite3_column_double(s, 13),
                            outcome: text(s, 14), error: text(s, 15), at: sqlite3_column_double(s, 16))
    }

    /// The recorded calls of one run, oldest first. `nil` is the calls that belong to no run. Without `texts` the request and reply are left empty:
    /// a run can hold hundreds of megabytes of them, and a list needs none.
    func calls(runID: Int64?, texts: Bool = true) -> [FilerCallRow] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerCallRow] = []
        try? query(Self.callColumns(texts: texts) + (runID == nil ? "run_id IS NULL" : "run_id = ?") + " ORDER BY id", runID.map { [.int($0)] } ?? []) { out.append(Self.callRow($0)); return true }
        return out
    }

    /// One call with its exact request and reply.
    func call(id: Int64) -> FilerCallRow? {
        lock.lock(); defer { lock.unlock() }
        var found: FilerCallRow?
        try? query(Self.callColumns(texts: true) + "id = ?", [.int(id)]) { found = Self.callRow($0); return false }
        return found
    }

    /// Every kept call that was about file `id`, newest first. A file's record can be reused from an earlier run, so its read call is found this way.
    func calls(fileID id: Int64) -> [FilerCallRow] {
        lock.lock(); defer { lock.unlock() }
        var out: [FilerCallRow] = []
        // The ids are a JSON list of strings, so the quotes make this an exact match for one id. The texts are left out, as for a list.
        try? query(Self.callColumns(texts: false) + "file_ids LIKE ? ORDER BY id DESC", [.text("%\"\(id)\"%")]) { out.append(Self.callRow($0)); return true }
        return out
    }

    /// Removes the calls of a run and returns the picture file names they held, for the caller to scrub.
    func deleteCalls(runID: Int64?) -> [String] {
        let rows = calls(runID: runID, texts: false)
        lock.lock(); defer { lock.unlock() }
        _ = try? run("DELETE FROM ai_call WHERE " + (runID == nil ? "run_id IS NULL" : "run_id = ?"), runID.map { [.int($0)] } ?? [])
        return rows.flatMap(\.pictures)
    }

    static func json(_ strings: [String]) -> String {
        (try? JSONEncoder().encode(strings)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    static func strings(_ json: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
    }
}

final class FilerCallRecorder: LuskoAICallRecording, @unchecked Sendable {
    let store: FilerStore
    let picturesDirectory: URL
    /// False keeps tokens and time only: no text, no picture (decision 33, folder runs).
    let keepTexts: Bool

    init(store: FilerStore, picturesDirectory: URL, keepTexts: Bool = true) {
        self.store = store
        self.picturesDirectory = picturesDirectory
        self.keepTexts = keepTexts
    }

    func record(_ call: LuskoAICallRecord) {
        guard keepTexts else {
            _ = try? store.addCall(FilerCallRow(id: 0, runID: call.runID, stage: call.stage, fileIDs: call.fileIDs, provider: call.provider, model: call.model, request: "", pictures: [], reply: "", tools: "[]",
                                                tokensIn: call.usage?.inputTokens, tokensOut: call.usage?.outputTokens, tokensCached: call.usage?.cachedInputTokens,
                                                elapsed: call.elapsed, outcome: call.outcome, error: "", at: call.at.timeIntervalSince1970))
            return
        }
        var pictureNames: [String] = []
        var messages: [LuskoJSONValue] = []
        for message in call.messages {
            var names: [LuskoJSONValue] = []
            for image in message.images {
                if let name = savePicture(image) { pictureNames.append(name); names.append(.string(name)) }
            }
            messages.append(.object(["role": .string(message.role.rawValue), "text": .string(message.text), "pictures": .array(names)]))
        }
        var request: [String: LuskoJSONValue] = ["messages": .array(messages), "maxOutputTokens": .int(call.maxOutputTokens), "webTools": .bool(call.webTools)]
        if let schema = call.schema { request["schema"] = schema }
        let tools = call.toolUses.map { LuskoJSONValue.object(["name": .string($0.name), "input": .string($0.input)]) }
        let row = FilerCallRow(id: 0, runID: call.runID, stage: call.stage, fileIDs: call.fileIDs, provider: call.provider, model: call.model,
                               request: Self.text(.object(request)), pictures: pictureNames, reply: call.replyText, tools: Self.text(.array(tools)),
                               tokensIn: call.usage?.inputTokens, tokensOut: call.usage?.outputTokens, tokensCached: call.usage?.cachedInputTokens,
                               elapsed: call.elapsed, outcome: call.outcome, error: call.error ?? "", at: call.at.timeIntervalSince1970)
        _ = try? store.addCall(row)
    }

    /// Deletes a run's calls and overwrites each picture with zeros before removing it.
    func deleteCalls(runID: Int64?) {
        for name in store.deleteCalls(runID: runID) where !name.contains("/") {
            let url = picturesDirectory.appendingPathComponent(name)
            if let handle = try? FileHandle(forWritingTo: url) {
                let size = (try? handle.seekToEnd()) ?? 0
                try? handle.seek(toOffset: 0)
                try? handle.write(contentsOf: Data(count: Int(size)))
                try? handle.synchronize()
                try? handle.close()
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func pictureData(_ name: String) -> Data? {
        guard !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return try? LuskoOrganizerSecureFile.read(picturesDirectory.appendingPathComponent(name), maxBytes: 64 * 1024 * 1024)
    }

    private func savePicture(_ image: LuskoAIImage) -> String? {
        let name = UUID().uuidString.lowercased() + (image.mediaType == "image/png" ? ".png" : ".jpg")
        do { try LuskoOrganizerSecureFile.write(image.data, to: picturesDirectory.appendingPathComponent(name)) } catch { return nil }
        return name
    }

    static func text(_ value: LuskoJSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
