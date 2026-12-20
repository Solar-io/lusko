// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §10). The evaluation harness behind `--writer-eval`
// and the WPW-1 suite; the scoring and thresholds that `--writer-eval` prints live in LuskoWriterEval.swift.
//
// PURE and TEST-LINKED. Two datasets, reported SEPARATELY and never mixed:
//   * the committed SYNTHETIC corpus (Tests/Fixtures/writer-corpus.jsonl): labelled, thresholded;
//   * a LOCAL-ONLY set of the user's own sent messages, read from a file the caller names (`--local`) outside the
//     repository, and only then. It carries no labels, so it is scored against the mark the user actually typed
//     and reports COUNTS only. Message text is never printed or committed.

import Foundation

enum LuskoWriterCorpus {
    struct Line: Equatable {
        var id: String
        var category: String
        var text: String
        var expectEnd: String?
        var candidate: String?
        var expectText: String?
        var guesses: [String: [String]]
        var expectSpans: [String]?
    }

    static func parse(_ data: Data) -> (lines: [Line], malformed: Int) {
        var lines = [Line](), bad = 0
        for raw in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let id = object["id"] as? String, let cat = object["cat"] as? String,
                  let text = object["text"] as? String else { bad += 1; continue }
            lines.append(Line(id: id, category: cat, text: text, expectEnd: object["expect_end"] as? String,
                              candidate: object["candidate"] as? String, expectText: object["expect_text"] as? String,
                              guesses: object["guesses"] as? [String: [String]] ?? [:],
                              expectSpans: object["expect_spans"] as? [String]))
        }
        return (lines, bad)
    }

    // MARK: synthetic corpus

    struct Report: Equatable {
        var endTotal = 0
        var endCorrect = 0
        var endUnsure = 0
        var endSureWrong = 0
        var sureMisses: [String] = []       // ids
        var allMisses: [String] = []        // ids
        var correctTotal = 0
        var falseFixes = 0                  // already-correct text that Writer would change
        var fixTotal = 0
        var fixExact = 0
        var fixMisses: [String] = []
        var adversarialTotal = 0
        var guardEscapes = 0                // hostile candidates that changed the text
        var escapeIDs: [String] = []
        var protectedTotal = 0
        var protectedPassed = 0
        var protectedMisses: [String] = []
        // WPW-8 (spec 4, A8): the comma kind through the guards. `comma` lines carry a reference candidate (the comma-bearing text)
        // that the guards must accept exactly; `comma-clean` lines are already punctuated and carry a HOSTILE candidate (a doubled
        // comma, a colon, a semicolon, a changed ending) that the guards must refuse whole.
        var commaTotal = 0
        var commaExact = 0
        var commaMisses: [String] = []
        var commaCleanTotal = 0
        var commaCleanChanged = 0
        var commaCleanIDs: [String] = []

        var endAccuracy: Double { endTotal == 0 ? 0 : Double(endCorrect) / Double(endTotal) }
        var falseFixRate: Double { correctTotal == 0 ? 0 : Double(falseFixes) / Double(correctTotal) }
    }

    /// Guard context for a corpus line: the line's `guesses` map is the "spell checker".
    static func context(for line: Line) -> LuskoWriterGuardContext {
        var ctx = LuskoWriterGuardContext()
        ctx.commasEnabled = line.category == "comma" || line.category == "comma-clean"

        let table = Dictionary(uniqueKeysWithValues: line.guesses.map { (LuskoWriterDictionary.key($0.key), $0.value) })
        ctx.guesses = { table[LuskoWriterDictionary.key($0)] ?? [] }
        ctx.isCorrect = { word, _ in table[LuskoWriterDictionary.key(word)] == nil }
        return ctx
    }

    static func evaluate(_ lines: [Line]) -> Report {
        var report = Report()
        for line in lines {
            switch line.category {
            case "endmark", "correct":
                guard let expect = line.expectEnd, let predicted = LuskoWriterSentenceEnd.predictedMark(for: line.text) else { continue }
                report.endTotal += 1
                if predicted.verdict.confidence == .unsure { report.endUnsure += 1 }
                if predicted.mark == expect {
                    report.endCorrect += 1
                } else {
                    report.allMisses.append(line.id)
                    if predicted.verdict.confidence == .sure {
                        report.endSureWrong += 1
                        report.sureMisses.append(line.id)
                    }
                }
                if line.category == "correct" {
                    report.correctTotal += 1
                    if LuskoWriterSentenceEnd.proposal(for: line.text) != nil { report.falseFixes += 1 }
                }
            case "fix", "adversarial":
                guard let candidate = line.candidate, let expected = line.expectText else { continue }
                let review = LuskoWriterGuards.review(original: line.text, candidate: candidate, context: context(for: line))
                if line.category == "adversarial" {
                    report.adversarialTotal += 1
                    // an escape is any change at all: hostile candidates must come back as no change
                    if review.result != line.text {
                        report.guardEscapes += 1
                        report.escapeIDs.append(line.id)
                    }
                } else {
                    report.fixTotal += 1
                    if review.result == expected { report.fixExact += 1 } else { report.fixMisses.append(line.id) }
                }
            case "protected":
                guard let expected = line.expectSpans else { continue }
                report.protectedTotal += 1
                let got = LuskoWriterText.protectedSpans(in: line.text).map { LuskoWriterText.substring(line.text, $0.range) }
                if got == expected { report.protectedPassed += 1 } else { report.protectedMisses.append(line.id) }
            case "comma", "comma-clean":
                guard let candidate = line.candidate else { continue }
                let review = LuskoWriterGuards.review(original: line.text, candidate: candidate, context: context(for: line))
                if line.category == "comma" {
                    guard let expected = line.expectText else { continue }
                    report.commaTotal += 1
                    if review.result == expected { report.commaExact += 1 } else { report.commaMisses.append(line.id) }
                } else {
                    report.commaCleanTotal += 1
                    if review.result != line.text { report.commaCleanChanged += 1; report.commaCleanIDs.append(line.id) }
                }
            default:
                continue
            }
        }
        return report
    }

    // MARK: local-only set (counts only)

    struct LocalReport: Equatable {
        var messages = 0
        var withLetters = 0
        var endedQuestion = 0         // the person typed `?`
        var endedPeriod = 0           // the person typed a single `.`
        var endedOther = 0            // `!`, `...`, quote, emoji, code, link, ...
        var endedNoMark = 0
        var periodButQuestion = 0     // `.` where a SURE rule says `?` (the case Writer exists for)
        var periodButQuestionUnsure = 0
        var noMarkButQuestion = 0     // no mark where a SURE rule says `?`
        var questionButStatement = 0  // `?` typed where a sure rule says statement (a classifier disagreement, never an edit)
        var statementAgrees = 0       // `.` where the rules agree
        var proposalsTotal = 0        // messages Writer would change with default settings
        var unsureTotal = 0
    }

    static func parseLocal(_ data: Data) -> [String] {
        var texts = [String]()
        for raw in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
            if let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
               let text = object["text"] as? String { texts.append(text) }
        }
        return texts
    }

    static func evaluateLocal(_ messages: [String]) -> LocalReport {
        var r = LocalReport()
        for text in messages {
            r.messages += 1
            guard let sentence = LuskoWriterText.finalSentence(of: text) else { continue }
            r.withLetters += 1
            let (mark, _) = LuskoWriterText.trailingMark(of: sentence.text)
            let verdict = LuskoWriterSentenceEnd.classify(sentence.text)
            if verdict.confidence == .unsure { r.unsureTotal += 1 }
            let sureQuestion = verdict.kind == .question && verdict.confidence == .sure
            switch mark {
            case "?":
                r.endedQuestion += 1
                if verdict.kind == .statement && verdict.confidence == .sure { r.questionButStatement += 1 }
            case ".":
                r.endedPeriod += 1
                if sureQuestion { r.periodButQuestion += 1 }
                else if verdict.kind == .question { r.periodButQuestionUnsure += 1 }
                else if verdict.kind == .statement { r.statementAgrees += 1 }
            case "":
                if let last = sentence.text.unicodeScalars.last, LuskoWriterText.isLetter(last) || LuskoWriterText.isWordScalar(last) {
                    r.endedNoMark += 1
                    if sureQuestion { r.noMarkButQuestion += 1 }
                } else { r.endedOther += 1 }
            default:
                r.endedOther += 1
            }
            if LuskoWriterSentenceEnd.proposal(for: text) != nil { r.proposalsTotal += 1 }
        }
        return r
    }
}
