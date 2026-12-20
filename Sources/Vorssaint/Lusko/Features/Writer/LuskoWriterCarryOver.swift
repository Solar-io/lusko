// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// STRIKE_LATENCY follow-up to A1 and A2. PURE and TEST-LINKED: Foundation only.
//
//   * `LuskoWriterCarryOver`: a fix is carried over an edit that did not touch its sentence. The review read the field, the model took a
//     while, and by the write the text before the sentence had changed (the person went back and fixed a word, the host rewrote something
//     above): the sentence is still there, unchanged, only further along. It is found again by its text and written at its new place.
//     A sentence the edit touched, or that cannot be told from another copy of itself, is not written: it is reviewed again from a fresh read.
//   * `LuskoWriterReviewCache`: the model's answer for a sentence, kept by the sentence text and everything that shapes the answer, so
//     reviewing the same sentence again (a retry, a re-trigger, another field) does not ask the model again.
//
// Ideas only from Meboki's fix list and sentence cache (a fix shifts with an edit that missed its sentence; a result is reused for the same
// sentence); none of its code is used.

import Foundation

enum LuskoWriterCarryOver {
    /// How many units before the sentence must read the same as when it was read: an edit that reaches into them touches the word
    /// next to the sentence, and the sentence is reviewed again instead.
    static let neighbourUnits = 16

    /// Where the sentence is now (UTF-16, absolute in the field), or nil when it must not be written.
    /// `read` is the text before the caret as the review read it and where that text starts; `now` is the same, read just before the write.
    /// Nil unless: the sentence appears exactly once in `now`, and the units before it (up to `neighbourUnits`, never none) are as they were.
    static func relocate(sentence: String, expectedStart: Int, read: (text: String, start: Int), now: (text: String, start: Int)) -> Int? {
        let s = Array(sentence.utf16), old = Array(read.text.utf16), new = Array(now.text.utf16)
        guard !s.isEmpty else { return nil }
        let oldAt = expectedStart - read.start
        // The sentence must have been where the review says, in the text it read.
        guard oldAt >= 1, oldAt + s.count <= old.count, Array(old[oldAt..<(oldAt + s.count)]) == s else { return nil }
        var found: Int?
        var i = 0
        while i + s.count <= new.count {
            if new[i] == s[0], Array(new[i..<(i + s.count)]) == s {
                if found != nil { return nil }
                found = i
            }
            i += 1
        }
        guard let at = found else { return nil }
        let next = now.start + at
        guard next != expectedStart else { return nil }
        let neighbours = min(neighbourUnits, oldAt)
        guard at >= neighbours, Array(old[(oldAt - neighbours)..<oldAt]) == Array(new[(at - neighbours)..<at]) else { return nil }
        return next
    }
}

/// An LRU of the model's answers by sentence. Memory only: the answers hold the person's text, so nothing here is written to disk.
struct LuskoWriterReviewCache {
    static let capacity = 256

    struct Key: Hashable {
        var units: [UInt16]
        var shape: String
    }

    private var order = [Key]()
    private var answers = [Key: LuskoWriterReviewResult]()

    static func key(sentence: String, shape: String) -> Key { Key(units: Array(sentence.utf16), shape: shape) }

    /// Everything besides the sentence that decides the answer: the settings that reach the rules and the guards, the prompt, and the words
    /// the person has reverted or ignored. The dictionary has no part here; a change to it empties the cache.
    static func shape(dialect: String, commas: Bool, capitals: Bool, fallbackRules: Bool, prompt: String, reverted: Set<String>) -> String {
        var hasher = Hasher()
        hasher.combine(prompt)
        for word in reverted.sorted() { hasher.combine(word) }
        return "\(dialect)|\(commas)|\(capitals)|\(fallbackRules)|\(hasher.finalize())"
    }

    /// A answer that came from the model and went through the guards. A rules-only answer (no engine, a failed call, a reply that did not
    /// parse) is not kept: the model may be there next time.
    static func isKeepable(_ result: LuskoWriterReviewResult) -> Bool { result.modelCalled && !result.rulesOnly }

    mutating func result(for key: Key) -> LuskoWriterReviewResult? {
        guard let found = answers[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return found
    }

    mutating func store(_ result: LuskoWriterReviewResult, for key: Key) {
        guard Self.isKeepable(result) else { return }
        order.removeAll { $0 == key }
        order.append(key)
        answers[key] = result
        while order.count > Self.capacity { answers[order.removeFirst()] = nil }
    }

    mutating func remove(_ key: Key) {
        order.removeAll { $0 == key }
        answers[key] = nil
    }

    mutating func removeAll() {
        order = []
        answers = [:]
    }

    var count: Int { order.count }
}
