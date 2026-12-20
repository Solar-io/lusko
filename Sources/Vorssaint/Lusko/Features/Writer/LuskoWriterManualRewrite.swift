// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 6, Hotkey row, and section 7 decision 1). PURE and TEST-LINKED. The
// MANUAL rewrite of a piece of text (the selection, the paragraph, or the whole field; the scope is chosen by the existing Manual
// scope rules, not here). The text is split into sentences, the sentences are rewritten in chunks of at most three, and each chunk
// goes through the RW1 rewriter (pre-gate, masking, guards, post-gate). A chunk the rewriter does not change is kept as typed.
//
// The split is LOSSLESS: `chunks(text).joined() == text`, so whitespace, line breaks and paragraph structure are never lost. A newline
// always ends a chunk, so a rewrite never spans two paragraphs.

import Foundation

enum LuskoWriterManualRewrite {
    /// Sentences per model chunk (plan section 7: chunking of at most three sentences).
    static let sentencesPerChunk = 3

    /// The sentence pieces of `text`. A piece ends after an end mark and the spaces that follow it, or at a line break. Every piece is
    /// kept, so the pieces joined give `text` back exactly.
    static func pieces(_ text: String) -> [String] {
        let chars = Array(text)
        var pieces: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { pieces.append(current) }
            current = ""
        }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            current.append(c)
            if c.isNewline {
                flush()
                i += 1
                continue
            }
            if ".?!".contains(c), i + 1 == chars.count || chars[i + 1].isWhitespace {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace, !chars[j].isNewline {
                    current.append(chars[j])
                    j += 1
                }
                flush()
                i = j
                continue
            }
            i += 1
        }
        flush()
        return pieces
    }

    /// The chunks to rewrite: up to `sentencesPerChunk` sentence pieces each. A whitespace-only piece (a line break) is its own chunk
    /// and ends the chunk before it. Lossless: the chunks joined give `text` back.
    static func chunks(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var count = 0
        for piece in pieces(text) {
            if piece.allSatisfy(\.isWhitespace) {
                if !current.isEmpty { out.append(current) }
                current = ""
                count = 0
                out.append(piece)
                continue
            }
            if count == sentencesPerChunk {
                out.append(current)
                current = ""
                count = 0
            }
            current += piece
            count += 1
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Rewrites `text` chunk by chunk. `isCancelled` is checked between chunks; a cancelled run keeps the rest as it was.
    static func rewrite(_ text: String, profile: LuskoWriterProfile, engine: LuskoWriterCompleting?, dictionaryWords: Set<String>,
                        isCancelled: () -> Bool = { false }) -> LuskoWriterManualFixResult {
        let rewriter = LuskoWriterRewriter(engine: engine)
        var out = ""
        var edits = 0
        var lines = 0
        var modelCalls = 0
        var same = 0
        var refused = 0
        var codes: [String] = []
        for chunk in chunks(text) {
            let (leading, core, trailing) = split(chunk)
            guard !core.isEmpty, LuskoWriterText.hasLetters(core), !isCancelled() else {
                out += chunk
                continue
            }
            lines += 1
            let request = LuskoWriterRewriteRequest(sentence: core, key: "manual", caret: nil, profile: profile,
                                                    dictionaryWords: dictionaryWords, context: nil)
            let outcome = rewriter.rewrite(request, live: { LuskoWriterRewriteLiveState(sentence: core, caret: nil) })
            switch outcome {
            case .rewritten(let rewritten, _, _):
                modelCalls += 1
                edits += 1
                out += leading + rewritten + trailing
            case .unchanged(.modelUnchanged):
                modelCalls += 1
                same += 1
                out += chunk
            case .unchanged:
                out += chunk
            case .rejected(let why):
                // A sentence the model could not or would not rewrite is NOT "nothing to change": say so, with a code (never text).
                out += chunk
                if let code = refusalCode(why) {
                    refused += 1
                    codes.append(code)
                    if why != .engineUnavailable { modelCalls += 1 }
                }
            }
        }
        // Rewrites shorten and reword on purpose, so the word-loss check of the fix path does not apply; the RW1 guards decided.
        var result = LuskoWriterManualFixResult(text: out, edits: edits, lines: lines, rulesOnlyLines: max(0, lines - modelCalls),
                                                timedOut: false, cancelled: isCancelled())
        result.refusedSentences = refused
        result.refusalCodes = codes
        result.modelReturnedSame = same
        return result
    }

    /// The reason class a rejected sentence is reported under (see `LuskoWriterManualController.reasonClass`); nil for a rejection that
    /// is not worth a message (nothing to rewrite, a trivial edit the gate dropped, a cancelled or stale job).
    static func refusalCode(_ why: LuskoWriterRewriteReject) -> String? {
        switch why {
        case .engineUnavailable, .engineTimeout, .engineBadResponse, .replyEmpty: return "engine-failed"
        case .replyFrame, .replyMarkup: return "reply-frame"
        case .leakage, .structure, .placeholders, .newFact, .negation, .length, .question, .exclamation, .hedge, .contextEcho, .injection:
            return why.rawValue
        case .unmaskable, .notRewritable, .profileDisabled, .stale, .cancelled, .duplicateInFlight, .trivialEdit, .featuresWorse: return nil
        }
    }

    /// (leading whitespace, the sentence, trailing whitespace).
    static func split(_ chunk: String) -> (String, String, String) {
        let trimmedStart = chunk.drop(while: { $0.isWhitespace })
        let leading = String(chunk.prefix(chunk.count - trimmedStart.count))
        let core = String(trimmedStart.reversed().drop(while: { $0.isWhitespace }).reversed())
        let trailing = String(chunk.suffix(chunk.count - leading.count - core.count))
        return (leading, core, trailing)
    }
}
