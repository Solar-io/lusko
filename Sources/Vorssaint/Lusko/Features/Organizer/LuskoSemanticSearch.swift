// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, Phase 5 (docs/lusko/PLAN-AI-ORGANIZER.md §5). Meaning-based search over the local index: keyword matches (FTS5, ranked by
// bm25) fused with on-device sentence-embedding similarity. TEST-LINKED; reads the index, never changes a file.
//
// LOCAL BY DEFAULT, AND LOCAL ONLY. The embedding is `NLEmbedding.sentenceEmbedding` from the NaturalLanguage framework: computed on this
// Mac, with no network. There is no cloud embedding in this build and no model is ever asked about a query, so a search string never
// leaves the machine (the config has no value that could turn that on, see `LuskoIndexEmbeddings`). `LuskoEmbedding.isLocal` is part
// of the contract so a future provider-backed embedding has to declare itself and pass the consent gate (`LuskoAIGate`).
//
// THE GUARDS (each has a named test and a mutation)
//   * A QUERY IS DATA. It is cut to 200 characters and turned into quoted FTS5 terms made only of letters and digits; it is never part of
//     the SQL text. FTS operators (AND, OR, NOT, NEAR, "*", quotes, parentheses, column filters) in it are plain words.
//   * Every query runs under a deadline (2 s); a slow one stops and says so.
//   * A DELETED OR MOVED FILE IS NEVER RETURNED. Each hit is checked against the file system as it is returned (still a regular file, at
//     that path, with the same file identity). One that fails is removed from the index on the spot and not shown. The index itself catches
//     up at the next sweep; this check means the stale window for a result is zero.
//   * At most 100 results.

import Foundation
import NaturalLanguage

protocol LuskoEmbedding: Sendable {
    /// True when the vector is computed on this Mac and nothing is sent anywhere.
    var isLocal: Bool { get }
    /// A unit-length vector of `LuskoEmbeddingMath.dimension` numbers, or nil when the text has no usable embedding.
    func vector(for text: String) -> [Float]?
}

/// On-device sentence embeddings (English). Thread safe; the model is loaded once, on first use.
struct LuskoLocalEmbedding: LuskoEmbedding {
    var isLocal: Bool { true }

    private final class Model: @unchecked Sendable {
        let lock = NSLock()
        let embedding: NLEmbedding?
        init() { embedding = NLEmbedding.sentenceEmbedding(for: .english) }
    }

    private static let model = Model()
    static let maxInputCharacters = 2_500

    /// Is the system model there? (It can be missing on a Mac that never downloaded the language assets.)
    static var isAvailable: Bool { model.embedding != nil }

    func vector(for text: String) -> [Float]? {
        let trimmed = String(text.prefix(Self.maxInputCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let embedding = Self.model.embedding else { return nil }
        let raw: [Double]? = Self.model.lock.withLock { embedding.vector(for: trimmed) }
        guard let raw, raw.count == LuskoEmbeddingMath.dimension else { return nil }
        return LuskoEmbeddingMath.normalized(raw.map { Float($0) })
    }
}

enum LuskoEmbeddingMath {
    /// How many numbers a sentence embedding has.
    static let dimension = 512

    /// Unit length; nil for a zero or non-finite vector.
    static func normalized(_ values: [Float]) -> [Float]? {
        guard values.allSatisfy(\.isFinite) else { return nil }
        let length = values.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard length > 0, length.isFinite else { return nil }
        return values.map { $0 / length }
    }
}
