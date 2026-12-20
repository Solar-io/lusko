// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Library search (docs/lusko/WPN-FILER-REBUILD.md §8, Library board): by words first (names and descriptions, through the store's index) and
// then BY MEANING, so "the invoice from the countertop guy" finds "Invoice from K&D Countertops" though no word matches. The meaning half uses
// the description vectors the describer saved, computed on this Mac with `NLEmbedding`: the query never leaves it (the cloud "why it came up"
// of decision 11 is a later slice). TEST-LINKED.

import Foundation

struct FilerSearchResult: Equatable, Sendable {
    /// Rows whose words matched, then rows that matched only by meaning.
    var rows: [FilerFileRow]
    /// Index in `rows` where the meaning-only matches start (`rows.count` when there are none).
    var relatedStart: Int
}

enum FilerLibrarySearch {
    /// Cosine similarity a description must reach to count as related. Measured on this Mac's NLEmbedding with ten descriptions: the right file
    /// scored 0.40-0.52 for a paraphrase and unrelated ones 0.1-0.35.
    static let minimumSimilarity: Float = 0.38
    static let maxRelated = 20

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        var sum: Float = 0
        for index in a.indices { sum += a[index] * b[index] }
        return sum
    }

    static func search(store: FilerStore, text: String, embedder: (any LuskoEmbedding)?, folderID: String? = nil, limit: Int = 200,
                       minimumSimilarity: Float = FilerLibrarySearch.minimumSimilarity) -> FilerSearchResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = store.list(query: trimmed, folderID: folderID, limit: limit)
        var rows = words
        let relatedStart = rows.count
        guard !trimmed.isEmpty else { return FilerSearchResult(rows: rows, relatedStart: relatedStart) }
        // A question whose words do not ALL appear anywhere still finds the files that have its significant words.
        var have = Set(words.map(\.id))
        for row in store.listRelaxed(text: trimmed, folderID: folderID, limit: maxRelated) where have.insert(row.id).inserted { rows.append(row) }
        guard let embedder, let query = embedder.vector(for: trimmed) else { return FilerSearchResult(rows: rows, relatedStart: relatedStart) }
        var scored: [(id: Int64, score: Float)] = []
        for entry in store.vectors() where !have.contains(entry.id) {
            let score = dot(query, entry.vector)
            if score >= minimumSimilarity { scored.append((entry.id, score)) }
        }
        scored.sort { $0.score > $1.score }
        let ids = scored.prefix(maxRelated).map(\.id)
        for row in store.rows(ids: ids) where folderID == nil || row.folderID == folderID { rows.append(row) }
        return FilerSearchResult(rows: rows, relatedStart: relatedStart)
    }
}
