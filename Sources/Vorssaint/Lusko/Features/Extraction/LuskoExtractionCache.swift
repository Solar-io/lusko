// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §2.1 step 2). Extraction results cached under
// `organizer/cache/`, keyed by the file's identity AND version (`fileKey|factsHash`) AND the budget tag, so an
// edited file, or a changed text budget, is extracted again and an unchanged file is not (a re-run of a large
// folder is fast). The key is hashed: no file name appears on disk. Test-linked; the directory is injected.

import CryptoKit
import Foundation

struct LuskoExtractionCache: Sendable {
    let directory: URL

    init(directory: URL) { self.directory = directory }

    static func key(fileKey: String, factsHash: String, tag: String) -> String {
        SHA256.hash(data: Data("\(fileKey)|\(factsHash)|\(tag)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func url(_ key: String) -> URL { directory.appendingPathComponent(key + ".json") }

    func load(_ key: String) -> LuskoExtractedContent? {
        guard let data = try? Data(contentsOf: url(key)) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoExtractedContent.self, from: data)
    }

    func store(_ content: LuskoExtractedContent, key: String) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(content) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(key), options: .atomic)
    }

    var entryCount: Int { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.count }

    /// Drops entries not used for `age` seconds.
    func prune(olderThan age: TimeInterval, now: Date = Date()) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for file in files where file.pathExtension == "json" {
            if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(modified) > age {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
