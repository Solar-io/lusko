// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Test doubles the Filer suites share. They lived in Organizer's index tests until Slice 12 removed the index.

import Foundation

/// A deterministic embedder: words of one group land on one dimension, any other word on a dimension of its own (hashed).
struct IndexFakeEmbedder: LuskoEmbedding {
    var isLocal: Bool { true }
    static let groups: [[String]] = [["electric", "electricity", "power", "utility", "kilowatt"], ["holiday", "vacation", "trip", "beach"], ["invoice", "bill", "payment"]]

    /// A stable bucket for a word (FNV-1a; `hashValue` is different in every process, which would make a ranking test flaky).
    static func bucket(_ word: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in word.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return Int(hash % 400)
    }

    func vector(for text: String) -> [Float]? {
        var v = [Float](repeating: 0, count: LuskoEmbeddingMath.dimension)
        let words = text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        guard !words.isEmpty else { return nil }
        for word in words {
            if let group = Self.groups.firstIndex(where: { $0.contains(word) }) { v[group] += 1 }
            else { v[16 + Self.bucket(word)] += 1 }
        }
        return LuskoEmbeddingMath.normalized(v)
    }
}
