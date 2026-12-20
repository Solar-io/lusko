// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R2 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.6). The `excerpt` column: up to three lines from the head of a text row and two from
// its tail, so a card can show how a long text begins and ends without a row ever carrying the whole body (§9.3). Pure and Foundation only,
// TEST-LINKED.
//
// Rules, each one pinned by `ClipExcerpt.shape`:
//   * Blank lines at the very top and bottom are not part of the text. Blank lines inside it are kept, because a Code card needs its line breaks.
//   * Each line is cut to 100 characters, with no ellipsis added. The whole excerpt is cut to 500 characters.
//   * Five lines or fewer: all of them. More: the first three, a line holding only `…` where the middle was, then the last two. A `…` line
//     marks the gap so a card never shows two lines as if they were neighbours.
//   * One pass over the body in constant memory, so a body at the one-million-character limit costs a scan and not a copy.

import Foundation

enum LuskoClipExcerpt {
    static let headLines = 3
    static let tailLines = 2
    static let lineCharacters = 100
    static let totalCharacters = 500
    static let gapMarker = "…"

    /// nil for anything that is not a text row.
    static func make(kind: LuskoClipKind, body: String?) -> String? {
        guard kind == .text, let body else { return nil }
        return make(body: body)
    }

    static func make(body: String) -> String {
        var scanner = LineScanner()
        for scalar in body.unicodeScalars { scanner.feed(scalar) }
        scanner.finish()
        return scanner.excerpt()
    }

    /// Reads scalars once. Keeps the first five logical lines, and the last non-blank line with the line just above it.
    private struct LineScanner {
        /// A line is held at twice its limit and cut by character when it is finished, so a cluster is never split mid-way.
        private static let scalarBudget = 200

        private var current = String.UnicodeScalarView()
        private var currentScalars = 0
        private var currentBlank = true
        private var previousCR = false

        private var index = -1
        private var firstNonBlank: Int?
        private var lastNonBlank = -1
        private var head: [String] = []
        private var previous = ""
        private var tail: (above: String, last: String)?

        mutating func feed(_ scalar: Unicode.Scalar) {
            let isBreak = Self.isLineBreak(scalar)
            if isBreak {
                // \r\n is one break.
                if scalar == "\n", previousCR { previousCR = false; return }
                previousCR = scalar == "\r"
                endLine()
                return
            }
            previousCR = false
            if currentScalars < Self.scalarBudget { current.append(scalar); currentScalars += 1 }
            if currentBlank, !Self.isBlank(scalar) { currentBlank = false }
        }

        mutating func finish() { endLine() }

        private mutating func endLine() {
            index += 1
            let blank = currentBlank
            let text = blank ? "" : Self.cut(String(current))
            if !blank {
                if firstNonBlank == nil { firstNonBlank = index }
                lastNonBlank = index
                tail = (previous, text)
            }
            // Lines above the first non-blank one are not part of the text.
            if firstNonBlank != nil, head.count < LuskoClipExcerpt.headLines + LuskoClipExcerpt.tailLines { head.append(blank ? "" : text) }
            previous = text
            current = String.UnicodeScalarView()
            currentScalars = 0
            currentBlank = true
        }

        func excerpt() -> String {
            guard let first = firstNonBlank else { return "" }
            let count = lastNonBlank - first + 1
            var lines: [String]
            if count <= LuskoClipExcerpt.headLines + LuskoClipExcerpt.tailLines {
                lines = Array(head.prefix(count))
            } else if let tail {
                lines = Array(head.prefix(LuskoClipExcerpt.headLines)) + [LuskoClipExcerpt.gapMarker] + [tail.above, tail.last]
            } else {
                lines = Array(head.prefix(LuskoClipExcerpt.headLines))
            }
            // The line above the last one can be a blank line, which stays: it is inside the text.
            return String(lines.joined(separator: "\n").prefix(LuskoClipExcerpt.totalCharacters))
        }

        private static func cut(_ line: String) -> String { String(line.prefix(LuskoClipExcerpt.lineCharacters)) }

        private static func isBlank(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isWhitespace }

        private static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: return true
            default: return false
            }
        }
    }
}
