// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Text for deep read within a budget (docs/lusko/WPN-FILER-REBUILD.md §0.9). PURE and TEST-LINKED: Foundation only.
//
// A text that fits the budget goes whole. A longer one goes as its head, spaced samples and its tail, each gap marked, and the model is told
// how much was left out, so it can say "I only saw part of this". The file is read with seeks, so a 2 GB log is never loaded to be sampled.

import Foundation

enum FilerTextSampler {
    struct Sample: Equatable, Sendable {
        var text: String
        var totalBytes: Int
        var skippedBytes: Int
        var sampled: Bool

        /// One sentence for the model, or empty when everything is there.
        var statement: String {
            sampled ? "The file is \(totalBytes) bytes. \(skippedBytes) bytes were left out: the start, spaced samples and the end are shown, and each gap is marked." : ""
        }
    }

    /// The byte ranges to read: all of it, or head (40%), `spread` equal samples through the middle (the rest after the tail's 20%) and tail.
    static func segments(total: Int, budget: Int, spread: Int = 4) -> [Range<Int>] {
        guard total > 0, budget > 0 else { return [] }
        if total <= budget { return [0..<total] }
        let head = budget * 40 / 100, tail = budget * 20 / 100
        let sampleBytes = max(0, budget - head - tail) / max(1, spread)
        var out: [Range<Int>] = [0..<head]
        let middleStart = head, middleEnd = total - tail
        if sampleBytes > 0, middleEnd - middleStart > sampleBytes * spread {
            let gap = (middleEnd - middleStart - sampleBytes * spread) / (spread + 1)
            for i in 0..<spread {
                let start = middleStart + gap * (i + 1) + sampleBytes * i
                out.append(start..<(start + sampleBytes))
            }
        }
        out.append((total - tail)..<total)
        return out
    }

    /// Text from bytes, with a partial character at either edge of a cut dropped.
    static func decode(_ data: Data, cutAtStart: Bool, cutAtEnd: Bool) -> String {
        var bytes = data
        if cutAtStart { while let first = bytes.first, first & 0xC0 == 0x80 { bytes.removeFirst() } }
        var text = String(decoding: bytes, as: UTF8.self)
        if cutAtEnd { while text.last == "\u{FFFD}" { text.removeLast() } }
        return text
    }

    /// Samples bytes already in memory.
    static func sample(_ data: Data, budget: Int) -> Sample {
        sample(total: data.count, budget: budget) { range in data.subdata(in: range) }
    }

    /// Samples a file by seeking. nil when it cannot be opened.
    static func sample(path: String, budget: Int) -> Sample? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return sample(total: Int(info.st_size), budget: budget) { range in
            try? handle.seek(toOffset: UInt64(range.lowerBound))
            return (try? handle.read(upToCount: range.count)) ?? Data()
        }
    }

    private static func sample(total: Int, budget: Int, read: (Range<Int>) -> Data) -> Sample {
        let ranges = segments(total: total, budget: budget)
        guard ranges.count > 1 || ranges.first.map({ $0.count < total }) == true else {
            let whole = ranges.first.map(read) ?? Data()
            return Sample(text: decode(whole, cutAtStart: false, cutAtEnd: false), totalBytes: total, skippedBytes: 0, sampled: false)
        }
        var pieces: [String] = []
        var previousEnd = 0
        var shown = 0
        for range in ranges {
            if range.lowerBound > previousEnd { pieces.append("[… \(range.lowerBound - previousEnd) bytes left out …]") }
            let piece = decode(read(range), cutAtStart: range.lowerBound > 0, cutAtEnd: range.upperBound < total)
            pieces.append(piece)
            shown += range.count
            previousEnd = range.upperBound
        }
        return Sample(text: pieces.joined(separator: "\n"), totalBytes: total, skippedBytes: max(0, total - shown), sampled: true)
    }

    /// The same idea for text that is already a string (a PDF's pages joined, an Office file's text), by characters: head, samples, tail.
    static func sample(string: String, budgetBytes: Int) -> Sample {
        let data = Data(string.utf8)
        return sample(data, budget: budgetBytes)
    }
}
