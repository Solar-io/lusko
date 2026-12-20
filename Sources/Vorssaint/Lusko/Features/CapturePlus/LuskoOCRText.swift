// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Removing the line breaks from recognised text (matrix row T2,
// docs/lusko/WPG-SHOTTR.md section 22).
//
// TEST-LINKED and PURE (Foundation only).
//
// Upstream's Screen OCR already has a "remove line breaks" switch, but it joins
// EVERY line, so two paragraphs run together. This is the rule for text copied
// from the editor and for the thumbnail's OCR button:
//
//   * a run of lines is one paragraph and is joined with single spaces;
//   * a blank line (only whitespace) ends a paragraph and is kept, as exactly one
//     blank line however many there were;
//   * a word broken with a hyphen at a line end ("exam-" then "ple") is mended
//     to "example" only when the hyphen follows a letter and the next line starts
//     with a lowercase letter, so "well-" then "Known" and a list dash are kept;
//   * no space is put between two CJK characters (kana, Han, CJK punctuation),
//     which are written without spaces; Hangul keeps its spaces;
//   * leading and trailing whitespace of every line is dropped.

import Foundation

enum LuskoOCRText {
    static func joinLines(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var paragraphs: [String] = []
        var current: [String] = []
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !current.isEmpty {
                    paragraphs.append(join(current))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paragraphs.append(join(current)) }
        return paragraphs.joined(separator: "\n\n")
    }

    private static func join(_ lines: [String]) -> String {
        var result = lines[0]
        for line in lines.dropFirst() {
            if mendsHyphen(result, next: line) {
                result.removeLast()
                result.append(line)
            } else if let last = result.unicodeScalars.last, let first = line.unicodeScalars.first,
                      isTightScript(last), isTightScript(first) {
                result.append(line)
            } else {
                result.append(" ")
                result.append(line)
            }
        }
        return result
    }

    /// "exam-" + "ple": a hyphen after a letter, then a line starting lowercase.
    private static func mendsHyphen(_ before: String, next: String) -> Bool {
        guard before.hasSuffix("-"), let beforeHyphen = before.dropLast().last,
              beforeHyphen.isLetter, let first = next.first else { return false }
        return first.isLetter && first.isLowercase
    }

    // Kana, Han and CJK punctuation. Hangul is deliberately out: Korean keeps
    // its word spaces.
    private static func isTightScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFF01...0xFF9F, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}
