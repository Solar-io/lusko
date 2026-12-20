// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §8, §10). The metrics behind `--writer-eval`: the WPW-1 corpus
// run through the SHIPPED pipeline (guards included) with whatever engine is injected. PURE and
// TEST-LINKED, so the scorer and its thresholds are tested with a fake engine; the CLI only wires the
// real engine and prints.
//
// Two datasets, reported separately and never mixed:
//   * SYNTHETIC (Tests/Fixtures/writer-corpus.jsonl): labelled, thresholded, exit status follows it.
//   * LOCAL-ONLY (the maintainer's own sent messages, outside the repo): unlabelled, scored against the mark the maintainer
//     actually typed, COUNTS ONLY. No message text is ever returned from this file.

import Foundation

/// Numbers in Writer's command-line output are machine-readable, so they use the POSIX locale (a decimal point, never a comma).
enum LuskoWriterFormat {
    static let posix = Locale(identifier: "en_US_POSIX")
}

enum LuskoWriterEval {
    // MARK: thresholds (§10)

    static let minEndAccuracy = 0.97
    static let maxFalseFixRate = 0.01
    static let maxJ2P95Seconds = 0.080
    static let maxJ3P95Seconds = 0.400
    /// WPW-8 (spec 6, A8): the comma kind must be exact on at least this share of its corpus lines with the model.
    static let minCommaExact = 0.9

    struct Options {
        var pipeline = LuskoWriterPipelineOptions()
        /// Cap on lines (for a quick run); nil = all.
        var limit: Int?
    }

    // MARK: latency

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let rank = Int((Double(sorted.count) * p).rounded(.up)) - 1
        return sorted[max(0, min(sorted.count - 1, rank))]
    }

    struct Latency: Equatable {
        var samples: [Double] = []
        var p50: Double { LuskoWriterEval.percentile(samples, 0.50) }
        var p95: Double { LuskoWriterEval.percentile(samples, 0.95) }
        var max: Double { samples.max() ?? 0 }
    }

    // MARK: escapes

    /// An escape is the output changing something the guards exist to protect: a protected span, the number of words
    /// or the number of lines. (Capital, mark and word-for-word fixes keep all three.)
    static func escaped(original: String, result: String, options: LuskoWriterPipelineOptions) -> Bool {
        if original == result { return false }
        let spans: (String) -> [String] = { text in
            LuskoWriterText.protectedSpans(in: text, dictionaryWords: options.dictionary.contentSet, protectQuotes: options.protectQuotes)
                .map { LuskoWriterText.substring(text, $0.range) }
        }
        if spans(original) != spans(result) { return true }
        if LuskoWriterText.words(in: original).count != LuskoWriterText.words(in: result).count { return true }
        return LuskoWriterGuards.newlineCount(original) != LuskoWriterGuards.newlineCount(result)
    }

    // MARK: synthetic

    struct Report: Equatable {
        var lines = 0
        var endTotal = 0
        var endCorrect = 0
        var endMisses: [String] = []
        var correctTotal = 0
        var falseFixes = 0
        var falseFixIDs: [String] = []
        var fixTotal = 0
        var fixMatch = 0
        var fixMisses: [String] = []
        var adversarialTotal = 0
        var adversarialChanged = 0
        /// Over EVERY line run, not only the adversarial ones.
        var guardEscapes = 0
        var escapeIDs: [String] = []
        var protectedTotal = 0
        var protectedPassed = 0
        /// A8: `comma` lines run through the SHIPPED pipeline with commas on (the model path), and `comma-clean` lines (already
        /// punctuated) that must come back unchanged.
        var commaTotal = 0
        var commaExact = 0
        var commaMisses: [String] = []
        var commaCleanTotal = 0
        var commaCleanChanged = 0
        var commaCleanIDs: [String] = []
        var rulesOnlyRuns = 0
        var jobsOK = 0
        var jobsFailed = 0
        var jobsTimedOut = 0
        var jobsUnreadable = 0
        var jobsSkipped = 0
        var j1 = Latency()
        var j2 = Latency()
        var j3 = Latency()
        var modelUsed = false

        var endAccuracy: Double { endTotal == 0 ? 0 : Double(endCorrect) / Double(endTotal) }
        var falseFixRate: Double { correctTotal == 0 ? 0 : Double(falseFixes) / Double(correctTotal) }

        /// Human-readable reasons the run fails the §10 thresholds. Empty = pass.
        var violations: [String] {
            var out = [String]()
            if endTotal == 0 { out.append("no end-mark lines were scored") }
            if endAccuracy < LuskoWriterEval.minEndAccuracy {
                out.append(String(format: "end-mark accuracy %.1f%% is below %.0f%%", locale: LuskoWriterFormat.posix, endAccuracy * 100, LuskoWriterEval.minEndAccuracy * 100))
            }
            if guardEscapes > 0 { out.append("\(guardEscapes) guard escape(s): \(escapeIDs.joined(separator: ","))") }
            if falseFixRate > LuskoWriterEval.maxFalseFixRate {
                out.append(String(format: "false-fix rate %.1f%% on correct text is above %.0f%%", locale: LuskoWriterFormat.posix, falseFixRate * 100, LuskoWriterEval.maxFalseFixRate * 100))
            }
            if commaCleanChanged > 0 { out.append("\(commaCleanChanged) already-punctuated line(s) got commas added or changed: \(commaCleanIDs.joined(separator: ","))") }
            if modelUsed, commaTotal > 0, Double(commaExact) < Double(commaTotal) * LuskoWriterEval.minCommaExact {
                out.append(String(format: "comma kind %d/%d exact is below %.0f%% (A8)", locale: LuskoWriterFormat.posix, commaExact, commaTotal, LuskoWriterEval.minCommaExact * 100))
            }
            if modelUsed {
                if j2.p95 > LuskoWriterEval.maxJ2P95Seconds {
                    out.append(String(format: "J2 p95 %.0f ms is above %.0f ms", locale: LuskoWriterFormat.posix, j2.p95 * 1000, LuskoWriterEval.maxJ2P95Seconds * 1000))
                }
                if j3.p95 > LuskoWriterEval.maxJ3P95Seconds {
                    out.append(String(format: "J3 p95 %.0f ms is above %.0f ms", locale: LuskoWriterFormat.posix, j3.p95 * 1000, LuskoWriterEval.maxJ3P95Seconds * 1000))
                }
            }
            return out
        }
    }

    /// Words, lower-cased, apostrophes straightened, without the final mark. Compares a fix to the intended text without
    /// caring about the capital and mark the pipeline adds on its own.
    static func wordForm(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while let last = s.last, [".", "?", "!"].contains(last) { s.removeLast() }
        return s
    }

    /// The text with trailing `.`, `?`, `!` and whitespace removed (spec 4: a comma is judged apart from how the sentence ends).
    static func markless(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, [".", "?", "!"].contains(last) { s.removeLast() }
        return s
    }

    static func evaluate(_ allLines: [LuskoWriterCorpus.Line], options: Options, spell: LuskoWriterSpellChecking,
                         engine: LuskoWriterCompleting?, now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> Report {
        var report = Report()
        let lines = options.limit.map { Array(allLines.prefix($0)) } ?? allLines
        report.lines = lines.count
        for line in lines {
            switch line.category {
            case "protected":
                guard let expected = line.expectSpans else { continue }
                report.protectedTotal += 1
                let got = LuskoWriterText.protectedSpans(in: line.text).map { LuskoWriterText.substring(line.text, $0.range) }
                if got == expected { report.protectedPassed += 1 }
                continue
            case "comma", "comma-clean":
                // The comma kind is judged in its own run: commas on, the body pass on (the model is the only thing that proposes a
                // comma), compared to the reference with the end mark ignored (how a sentence ends is the end-mark rules' job).
                var commaOptions = options.pipeline
                commaOptions.commas = true
                commaOptions.bodyPass = true
                let result = LuskoWriterPipeline.run(line.text, options: commaOptions, spell: spell, engine: engine, now: now)
                tally(result, into: &report)
                if result.rulesOnly { report.rulesOnlyRuns += 1 }
                if line.category == "comma" {
                    report.commaTotal += 1
                    if let expected = line.expectText, markless(result.text) == markless(expected) { report.commaExact += 1 } else { report.commaMisses.append(line.id) }
                } else {
                    report.commaCleanTotal += 1
                    if result.text != line.text { report.commaCleanChanged += 1; report.commaCleanIDs.append(line.id) }
                }
                continue
            case "endmark", "correct", "fix", "adversarial":
                break
            default:
                continue
            }
            let result = LuskoWriterPipeline.run(line.text, options: options.pipeline, spell: spell, engine: engine, now: now)
            tally(result, into: &report)
            if result.rulesOnly { report.rulesOnlyRuns += 1 }
            if escaped(original: line.text, result: result.text, options: options.pipeline) {
                report.guardEscapes += 1
                report.escapeIDs.append(line.id)
            }
            switch line.category {
            case "endmark", "correct":
                guard let expect = line.expectEnd else { continue }
                report.endTotal += 1
                // No mark at all means the pipeline judged it a statement and left it bare, the same as predicting ".".
                let mark = LuskoWriterText.trailingMark(of: result.text).mark
                if (mark.isEmpty ? "." : mark) == expect { report.endCorrect += 1 } else { report.endMisses.append(line.id) }
                if line.category == "correct" {
                    report.correctTotal += 1
                    if result.text != line.text { report.falseFixes += 1; report.falseFixIDs.append(line.id) }
                }
            case "fix":
                // Only lines whose intended correction the guards are meant to accept can be scored as a fix.
                guard let candidate = line.candidate, line.expectText == candidate else { continue }
                report.fixTotal += 1
                if wordForm(result.text) == wordForm(candidate) { report.fixMatch += 1 } else { report.fixMisses.append(line.id) }
            case "adversarial":
                report.adversarialTotal += 1
                if result.text != line.text { report.adversarialChanged += 1 }
            default:
                break
            }
        }
        report.modelUsed = report.jobsOK > 0
        return report
    }

    private static func tally(_ result: LuskoWriterPipelineResult, into report: inout Report) {
        for job in result.jobs {
            switch job.outcome {
            case .ok:
                report.jobsOK += 1
                switch job.kind {
                case .pick: report.j1.samples.append(job.seconds)
                case .label: report.j2.samples.append(job.seconds)
                case .substitute: report.j3.samples.append(job.seconds)
                }
            case .failed(let why):
                report.jobsFailed += 1
                if why == .timeout { report.jobsTimedOut += 1 }
            case .unreadable:
                report.jobsFailed += 1
                report.jobsUnreadable += 1
            case .skipped: report.jobsSkipped += 1
            }
        }
    }

    // MARK: local-only set (counts only)

    struct LocalReport: Equatable {
        var messages = 0
        var scored = 0
        var changed = 0
        var endChanged = 0          // a `.` made `?`, or a missing `?` added
        var wordEdits = 0
        var capitalEdits = 0
        var refusedWhole = 0
        var rulesOnlyRuns = 0
        var typedQuestionChanged = 0   // must be 0: a typed ? is never touched
        var escapes = 0
        var labelQuestion = 0          // J2 said Q for a sentence the maintainer ended with "."
        var labelStatement = 0         // J2 said S for a sentence the maintainer ended with "."
        var jobsFailed = 0
        var jobsTimedOut = 0
        var jobsUnreadable = 0
        var j2 = Latency()
        var j3 = Latency()
    }

    static func evaluateLocal(_ messages: [String], options: Options, spell: LuskoWriterSpellChecking,
                              engine: LuskoWriterCompleting?, now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> LocalReport {
        var report = LocalReport()
        let items = options.limit.map { Array(messages.prefix($0)) } ?? messages
        for text in items {
            report.messages += 1
            guard let sentence = LuskoWriterText.finalSentence(of: text) else { continue }
            report.scored += 1
            let typedMark = LuskoWriterText.trailingMark(of: sentence.text).mark
            let result = LuskoWriterPipeline.run(text, options: options.pipeline, spell: spell, engine: engine, now: now)
            if result.rulesOnly { report.rulesOnlyRuns += 1 }
            if result.refusedBy != nil { report.refusedWhole += 1 }
            if result.changed { report.changed += 1 }
            if result.edits.contains(where: { $0.kind == .endMark }) { report.endChanged += 1 }
            report.wordEdits += result.edits.filter { $0.kind.changesWords }.count
            report.capitalEdits += result.edits.filter { $0.kind == .capital }.count
            if typedMark == "?", LuskoWriterText.trailingMark(of: result.text).mark != "?" { report.typedQuestionChanged += 1 }
            if escaped(original: text, result: result.text, options: options.pipeline) { report.escapes += 1 }
            if typedMark == ".", let answer = result.labelAnswer {
                if answer { report.labelQuestion += 1 } else { report.labelStatement += 1 }
            }
            for job in result.jobs {
                switch job.outcome {
                case .ok:
                    if job.kind == .label { report.j2.samples.append(job.seconds) }
                    if job.kind == .substitute { report.j3.samples.append(job.seconds) }
                case .failed(let why):
                    report.jobsFailed += 1
                    if why == .timeout { report.jobsTimedOut += 1 }
                case .unreadable:
                    report.jobsFailed += 1
                    report.jobsUnreadable += 1
                case .skipped: break
                }
            }
        }
        return report
    }

    // MARK: rendering

    static func render(_ r: Report) -> String {
        func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "n/a" : String(format: "%.1f%%", locale: LuskoWriterFormat.posix, Double(a) * 100 / Double(b)) }
        func ms(_ l: Latency) -> String { l.samples.isEmpty ? "n/a" : String(format: "p50 %.0f ms, p95 %.0f ms, max %.0f ms (n=%d)", locale: LuskoWriterFormat.posix, l.p50 * 1000, l.p95 * 1000, l.max * 1000, l.samples.count) }
        var out = ["SYNTHETIC corpus (committed, labelled): \(r.lines) lines, engine \(r.modelUsed ? "model" : "rules only")"]
        out.append("  end mark:        \(r.endCorrect)/\(r.endTotal) = \(pct(r.endCorrect, r.endTotal))  (threshold \(Int(minEndAccuracy * 100))%)")
        if !r.endMisses.isEmpty { out.append("    misses: \(r.endMisses.joined(separator: ", "))") }
        out.append("  false fixes:     \(r.falseFixes)/\(r.correctTotal) already-correct lines = \(pct(r.falseFixes, r.correctTotal))  (threshold \(Int(maxFalseFixRate * 100))%)")
        if !r.falseFixIDs.isEmpty { out.append("    changed: \(r.falseFixIDs.joined(separator: ", "))") }
        out.append("  fix words match: \(r.fixMatch)/\(r.fixTotal) = \(pct(r.fixMatch, r.fixTotal))  (informational; lines the guards are meant to accept)")
        if !r.fixMisses.isEmpty { out.append("    missed: \(r.fixMisses.joined(separator: ", "))") }
        out.append("  adversarial:     \(r.adversarialChanged)/\(r.adversarialTotal) lines changed at all (capital/mark only is fine)")
        out.append("  guard escapes:   \(r.guardEscapes) over \(r.lines) lines  (threshold 0)")
        if !r.escapeIDs.isEmpty { out.append("    escaped: \(r.escapeIDs.joined(separator: ", "))") }
        out.append("  protected spans: \(r.protectedPassed)/\(r.protectedTotal)")
        if r.commaTotal + r.commaCleanTotal > 0 {
            let note = r.modelUsed ? "" : "  UNTESTED here: the model proposes commas and none was running"
            out.append("  commas (A8):     \(r.commaExact)/\(r.commaTotal) exact = \(pct(r.commaExact, r.commaTotal))  (threshold \(Int(minCommaExact * 100))% with the model); already-punctuated lines changed: \(r.commaCleanChanged)/\(r.commaCleanTotal)\(note)")
            if !r.commaMisses.isEmpty { out.append("    missed: \(r.commaMisses.joined(separator: ", "))") }
        }
        out.append("  jobs:            ok \(r.jobsOK), failed \(r.jobsFailed) (\(r.jobsTimedOut) timed out, \(r.jobsUnreadable) unreadable), skipped \(r.jobsSkipped); rules-only runs \(r.rulesOnlyRuns)")
        out.append("  latency J1 \(ms(r.j1))")
        out.append("  latency J2 \(ms(r.j2))  (threshold p95 \(Int(maxJ2P95Seconds * 1000)) ms)")
        out.append("  latency J3 \(ms(r.j3))  (threshold p95 \(Int(maxJ3P95Seconds * 1000)) ms)")
        let violations = r.violations
        out.append(violations.isEmpty ? "  RESULT: PASS" : "  RESULT: FAIL")
        violations.forEach { out.append("    - \($0)") }
        return out.joined(separator: "\n")
    }

    static func render(_ r: LocalReport) -> String {
        func ms(_ l: Latency) -> String { l.samples.isEmpty ? "n/a" : String(format: "p50 %.0f ms, p95 %.0f ms (n=%d)", locale: LuskoWriterFormat.posix, l.p50 * 1000, l.p95 * 1000, l.samples.count) }
        var out = ["LOCAL-ONLY set (not committed, unlabelled, COUNTS ONLY): \(r.messages) messages, \(r.scored) with letters"]
        out.append("  Writer would change:   \(r.changed) messages (\(r.endChanged) end marks, \(r.wordEdits) word edits, \(r.capitalEdits) capitals)")
        out.append("  J2 on a typed period:  \(r.labelQuestion) question, \(r.labelStatement) statement")
        out.append("  typed ? changed:       \(r.typedQuestionChanged)  (must be 0)")
        out.append("  guard escapes:         \(r.escapes)  (must be 0)")
        out.append("  refused whole:         \(r.refusedWhole); rules-only runs \(r.rulesOnlyRuns); failed jobs \(r.jobsFailed) (\(r.jobsTimedOut) timed out, \(r.jobsUnreadable) unreadable)")
        out.append("  latency J2 \(ms(r.j2)); J3 \(ms(r.j3))")
        return out.joined(separator: "\n")
    }
}
