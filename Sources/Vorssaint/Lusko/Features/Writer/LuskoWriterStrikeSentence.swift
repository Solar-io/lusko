// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 7, decision 5). PURE and TEST-LINKED. Two jobs:
//
//   1. `lastSentence`: the UTF-16 range of the sentence the caret has just finished (text ending `.`, `?` or `!`, then the caret,
//      optionally with trailing spaces). The automatic rewrite (L3) works on this range only; it never touches an unfinished one.
//   2. `segments`: the red line for a REWRITTEN sentence. It runs from the first letter to the last letter of the sentence, left to
//      right, one segment per visual line, in reading order. The glyph rects come from a `LuskoWriterSentenceGlyphSource` (AX
//      bounds in the app; a fake in tests), so nothing here reads a field. A sentence whose glyph rects cannot all be read gets NO
//      line (never a guessed one). Because the range is the sentence alone, a line cannot reach a neighbouring sentence.
//
// The sweep is shared out over the whole sentence: `sweepSeconds` is ~180 ms per 12 words, capped at 360 ms, all tunable through
// `LuskoWriterStrikeLine` (the line's own tuning still applies to thickness, hold and fade). Nothing here logs.

import CoreGraphics
import Foundation

/// Reads the on-screen rect of one UTF-16 code unit of the field's text (AX `AXBoundsForRange` over a one-unit range, in the app).
protocol LuskoWriterSentenceGlyphSource {
    func glyphRect(atUTF16 index: Int) -> CGRect?
}

enum LuskoWriterStrikeSentence {
    /// the maintainer's starting values (plan section 7, decision 5). Measured behaviour overrides them (decision 6).
    static let sweepPerWords = 12
    static let sweepPerWordsSeconds: TimeInterval = 0.180
    static let sweepCapSeconds: TimeInterval = 0.360

    // MARK: 1. the sentence

    /// UTF-16 range of the last finished sentence in `line`, from its first character (leading spaces skipped) to the end mark.
    /// Nil when the line does not end a sentence, or the sentence has no letters.
    static func lastSentence(in line: String) -> Range<Int>? {
        let units = Array(line.utf16)
        var end = units.count
        while end > 0, isSpace(units[end - 1]) { end -= 1 }
        guard end > 0, isEndMark(units[end - 1]) else { return nil }
        // The sentence starts after the previous end mark (or at the start of the line).
        var start = end - 1
        while start > 0, !isEndMark(units[start - 1]) { start -= 1 }
        while start < end, isSpace(units[start]) { start += 1 }
        guard start < end, units[start..<end].contains(where: isLetterUnit) else { return nil }
        return start..<end
    }

    // MARK: 2. the line

    /// One visual line of the sentence: the x span from its first letter to its last.
    struct Segment: Equatable {
        var minX: CGFloat
        var maxX: CGFloat
        /// The rect the segment sits on (the first letter's), for its height and vertical position.
        var rect: CGRect
    }

    /// The segments of the sentence at `range` (UTF-16, in `text`), or nil when no line may be drawn: a letter with no rect, or
    /// a rect that is not sane. Leading and trailing non-letters are not part of the line.
    static func segments(text: String, range: Range<Int>, glyphs: LuskoWriterSentenceGlyphSource) -> [Segment]? {
        let units = Array(text.utf16)
        guard range.lowerBound >= 0, range.upperBound <= units.count, range.lowerBound < range.upperBound else { return nil }
        guard let first = (range.lowerBound..<range.upperBound).first(where: { isLetterUnit(units[$0]) }),
              let last = (range.lowerBound..<range.upperBound).last(where: { isLetterUnit(units[$0]) }) else { return nil }

        var result: [Segment] = []
        for index in first...last where isLetterUnit(units[index]) {
            guard let rect = glyphs.glyphRect(atUTF16: index), LuskoWriterStrikeLine.sane(rect) else { return nil }
            if let current = result.last, sameVisualLine(current.rect, rect) {
                result[result.count - 1] = Segment(minX: min(current.minX, rect.minX), maxX: max(current.maxX, rect.maxX), rect: current.rect)
            } else {
                result.append(Segment(minX: rect.minX, maxX: rect.maxX, rect: rect))
            }
        }
        return result
    }

    /// How long the sweep takes for a sentence of `words` words: 180 ms per 12 words, capped at 360 ms.
    static func sweepSeconds(words: Int) -> TimeInterval {
        let scaled = sweepPerWordsSeconds * Double(max(words, 1)) / Double(sweepPerWords)
        return min(max(scaled, sweepPerWordsSeconds), sweepCapSeconds)
    }

    /// The share of the sweep each segment gets, by its width (a wrapped sentence sweeps as one stroke).
    static func sweepShares(_ segments: [Segment], words: Int) -> [TimeInterval] {
        LuskoWriterStrikeLine.sweepShares(widths: segments.map { $0.maxX - $0.minX }, total: sweepSeconds(words: words))
    }

    // MARK: 3. the automatic rewrite's policy

    /// Which profiles may land a rewrite without a key. NONE by default (decision 9: larger changes ask first, Improve included);
    /// the per-profile 'apply without a key' switch is the only way a profile lands one unasked.
    static func autoApplies(_ profile: LuskoWriterProfile) -> Bool { false }

    /// The person's per-profile switch when they have set one (`setting`), else the default above.
    static func autoApplies(_ profile: LuskoWriterProfile, setting: Bool?) -> Bool { setting ?? autoApplies(profile) }

    /// The code the stats and `writer status` record for a rewrite that did not land. Nil when it did (a rewrite is not a skip).
    static func skipCode(_ outcome: LuskoWriterRewriteOutcome) -> String? {
        switch outcome {
        case .rewritten: return nil
        case .unchanged(let why): return why.rawValue
        case .rejected(let reason): return reason.rawValue
        }
    }

    // MARK: helpers

    /// Two glyph rects are on one visual line when their vertical centres are within half a line height.
    static func sameVisualLine(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midY - b.midY) < min(a.height, b.height) * 0.5
    }

    static func isLetterUnit(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
    }

    static func isEndMark(_ unit: UInt16) -> Bool { unit == 0x2E || unit == 0x3F || unit == 0x21 }

    static func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0xA0 }
}
