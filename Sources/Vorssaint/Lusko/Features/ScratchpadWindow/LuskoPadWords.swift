// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The word count in the pad's bottom bar (docs/design/apps, Scratchpad).
// Foundation-only so the self-test runner covers it.

import Foundation

enum LuskoPadWords {
    /// Words the way a reader counts them: Markdown marks on their own (`-`,
    /// `[x]`, `#`, `>`, `1.`) are not words, anything with a letter or digit is.
    static func count(_ text: String) -> Int {
        var words = 0
        for token in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            let isMarkOnly = token.allSatisfy { !$0.isLetter && !$0.isNumber }
            let isListNumber = token.count > 1 && token.last == "." && token.dropLast().allSatisfy(\.isNumber)
            let isTaskBox = token == "[x]" || token == "[X]"
            if !isMarkOnly, !isListNumber, !isTaskBox { words += 1 }
        }
        return words
    }

    static func label(_ text: String) -> String {
        let n = count(text)
        return n == 1 ? "1 word" : "\(n) words"
    }
}
