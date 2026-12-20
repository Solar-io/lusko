// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §3.1). The AI activity log: one metadata-only JSONL
// record per request, exportable as JSON or CSV. NO file content, no prompt, no reply, no key. File names
// only when "log file names" is on. Test-linked; the directory is injected.

import Foundation

struct LuskoAIActivityRecord: Codable, Equatable, Sendable {
    var at: Date
    var batchID: String?
    var provider: String
    var model: String
    /// "text" or "vision".
    var kind: String
    var files: Int
    var bytesSent: Int
    var imagesSent: Int
    var imageMaxSide: Int?
    var elapsed: Double
    /// "ok" or "error".
    var outcome: String
    var error: String?
    var fileNames: [String]?
}

struct LuskoAIActivityLog: Sendable {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    private static func fileName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM"
        return f.string(from: date) + ".jsonl"
    }

    func append(_ record: LuskoAIActivityRecord) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var line = try? encoder.encode(record) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.fileName(for: record.at))
        if !FileManager.default.fileExists(atPath: url.path) { try? line.write(to: url, options: .atomic); return }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    /// Records, oldest first. Lines that do not parse are skipped.
    func records() -> [LuskoAIActivityRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var all: [LuskoAIActivityRecord] = []
        for file in files.filter({ $0.pathExtension == "jsonl" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let record = try? decoder.decode(LuskoAIActivityRecord.self, from: Data(line.utf8)) { all.append(record) }
            }
        }
        return all
    }

    func exportJSON() -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(records())) ?? Data("[]".utf8)
    }

    func exportCSV() -> String {
        /// A spreadsheet runs a cell that starts with = + - @ (or a tab or CR) as a formula, and a file name or an
        /// error is attacker-controlled text. A leading apostrophe makes it plain text. Fields with a comma, quote or
        /// line break (\r too) are quoted.
        func cell(_ raw: String) -> String {
            let text = (raw.first.map { "=+-@\t\r".contains($0) } ?? false) ? "'" + raw : raw
            return text.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        let iso = ISO8601DateFormatter()
        var lines = ["at,batchID,provider,model,kind,files,bytesSent,imagesSent,imageMaxSide,elapsed,outcome,error,fileNames"]
        for r in records() {
            lines.append([iso.string(from: r.at), r.batchID ?? "", r.provider, r.model, r.kind, String(r.files), String(r.bytesSent), String(r.imagesSent),
                          r.imageMaxSide.map(String.init) ?? "", LuskoAIFormat.seconds(r.elapsed, digits: 2), r.outcome, r.error ?? "",
                          (r.fileNames ?? []).joined(separator: "; ")].map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
