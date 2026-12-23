// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What was said in a recording, word by word with times. It knows nothing about how captions look, so other tools that need word
// times can use it. Kept as a file in the take; each reading writes a new one, so undo can go back to the one before. TEST-LINKED.

import Foundation

struct RecorderTranscript: Codable, Equatable {
    struct Word: Codable, Equatable {
        /// As the engine gave it, with its leading space where the language has one.
        var text: String
        var start: Double
        var end: Double
    }

    var language: String
    var words: [Word]

    func words(from first: Int, count: Int) -> [Word] {
        guard first >= 0, count > 0, first < words.count else { return [] }
        return Array(words[first..<min(words.count, first + count)])
    }

    static func joined(_ words: [Word]) -> String {
        words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Lines

    /// Two rows of text.
    static let lineLimit = 70
    static let longestLine = 6.0
    static let pause = 0.6
    /// How long a line stays after its last word, when nothing follows at once.
    static let hold = 0.4

    /// Lines break after a sentence, at a pause, and before two rows or six seconds are full (at a comma when there is one late
    /// enough to use).
    func captionLines() -> [RecorderCaptions.Line] {
        var groups: [Range<Int>] = []
        var first = 0
        for index in words.indices.dropFirst() {
            let previous = words[index - 1]
            if Self.endsSentence(previous.text) || words[index].start - previous.end >= Self.pause {
                groups.append(first..<index)
                first = index
            } else if Self.width(words[first...index]) > Self.lineLimit || words[index].end - words[first].start > Self.longestLine {
                var cut = index
                for candidate in stride(from: index, to: first, by: -1)
                where Self.endsClause(words[candidate - 1].text) && Self.width(words[first..<candidate]) >= Self.lineLimit / 2 {
                    cut = candidate
                    break
                }
                groups.append(first..<cut)
                first = cut
            }
        }
        if first < words.count { groups.append(first..<words.count) }

        return groups.enumerated().map { order, group in
            let start = words[group.lowerBound].start
            let last = words[group.upperBound - 1].end
            let next = order + 1 < groups.count ? words[groups[order + 1].lowerBound].start : Double.greatestFiniteMagnitude
            let end = max(start + RecorderCaptions.minimumLength, min(last + Self.hold, max(last, next)))
            return RecorderCaptions.Line(start: start, end: end, firstWord: group.lowerBound, wordCount: group.count)
        }
    }

    /// Characters as they take room: East Asian characters are twice as wide.
    private static func width(_ words: ArraySlice<Word>) -> Int {
        joined(Array(words)).unicodeScalars.reduce(0) { $0 + ($1.value >= 0x2E80 ? 2 : 1) }
    }

    static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".?!…。？！".contains(last)
    }

    private static func endsClause(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return ",;:，、；：".contains(last)
    }

    // MARK: - Edges

    /// Engines give words that touch each other. Each edge moves to the quiet point nearest to it, at most `reach` away.
    /// `loudness` holds one value per `step` seconds.
    func snapped(toQuietIn loudness: [Float], step: Double, reach: Double = 0.12) -> RecorderTranscript {
        guard step > 0, !loudness.isEmpty else { return self }
        // A value stands for the stretch after it starts, so it is judged at that stretch's middle.
        func middle(_ index: Int) -> Double { (Double(index) + 0.5) * step }
        func quiet(near time: Double) -> Double {
            let low = max(0, Int(((time - reach) / step).rounded(.up)))
            let high = min(loudness.count - 1, Int(((time + reach) / step).rounded(.down)) - 1)
            guard low <= high else { return time }
            let limit = (loudness[low...high].min() ?? 0) * 1.5 + 0.001
            let here = Int(time / step)
            if loudness.indices.contains(here), loudness[here] <= limit { return time }
            let best = (low...high).filter { loudness[$0] <= limit }.min { abs(middle($0) - time) < abs(middle($1) - time) }
            return best.map(middle) ?? time
        }
        var next = self
        for index in words.indices {
            let touchesPrevious = index > 0 && abs(words[index].start - words[index - 1].end) < 0.02
            var start = touchesPrevious ? next.words[index - 1].end : quiet(near: words[index].start)
            if index > 0 { start = max(start, next.words[index - 1].end) }
            next.words[index].start = start
            next.words[index].end = max(start + 0.02, quiet(near: words[index].end))
        }
        return next
    }

    // MARK: - The file in the take

    static func newFileName() -> String { "words-\(UUID().uuidString).json" }

    /// Names this app writes, so a document cannot point outside its own take.
    static func isFileName(_ name: String) -> Bool {
        name.hasPrefix("words-") && name.hasSuffix(".json") && !name.contains("/") && !name.contains("..") && name.count <= 64
    }

    func write(named name: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(name)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The transcript a document's captions use. A file never changes once written, so the last one read is kept.
    static func load(for captions: RecorderCaptions, in folder: URL) -> RecorderTranscript? {
        guard let name = captions.transcript, isFileName(name) else { return nil }
        let url = folder.appendingPathComponent(name)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached, cached.url == url { return cached.transcript }
        guard let data = try? Data(contentsOf: url),
              let transcript = try? JSONDecoder().decode(RecorderTranscript.self, from: data) else { return nil }
        cached = (url, transcript)
        return transcript
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cached: (url: URL, transcript: RecorderTranscript)?
}
