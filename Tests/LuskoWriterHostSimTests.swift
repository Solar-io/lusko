// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure, STEP 1: the simulated host (Tests/LuskoWriterHostSim.swift) drives the REAL tap brain, flow, writer and hold
// machine through scripted keystrokes. The pass rule is the oracle: the final field text equals the same keys typed with Strike OFF plus
// only the edits Strike logged (nothing lost, duplicated or reordered). Expected values are HARDCODED. Tests/LuskoWriterCoreMutations.sh
// restores each OLD bug and names the case that must fail.
//
// What this cannot show: that the real CGEvent tap, the window server's ordering or a real app's AX behave like the model. The live harness
// (Tools/lusko-writer-live-harness.sh) covers those.

import AppKit
import Foundation

enum LuskoWriterHostSimTests {
    static let caseNames = [
        "testSimHostAndOracleSelfTest", "testSimFixesATypoAcrossHostSettings", "testSimSilentlySwappedDocument",
        "testSimHostAutocapitalisesTheFirstWord", "testSimFuzz", "testSimHostAutocorrectIsNotFought", "testSimSlowHostAndSlowChecker",
        "testSimReturnAndSentenceEnd", "testSimWebKitLikeLagKeepsTheCaretAtTheEnd",
    ]
    static var expectedCases: Int { caseNames.count }
    /// Sessions in the seeded fuzz (the review asks for 5000 or more).
    static let fuzzSessions = 5000

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterHostSimTests"
        suite.run("\(t).testSimHostAndOracleSelfTest") { selfTest(suite) }
        suite.run("\(t).testSimFixesATypoAcrossHostSettings") { acrossHostSettings(suite) }
        suite.run("\(t).testSimSilentlySwappedDocument") { swappedDocument(suite) }
        suite.run("\(t).testSimHostAutocapitalisesTheFirstWord") { hostAutocapital(suite) }
        suite.run("\(t).testSimFuzz") { fuzz(suite) }
        suite.run("\(t).testSimHostAutocorrectIsNotFought") { hostAutocorrect(suite) }
        suite.run("\(t).testSimSlowHostAndSlowChecker") { slowHost(suite) }
        suite.run("\(t).testSimReturnAndSentenceEnd") { returnAndSentenceEnd(suite) }
        suite.run("\(t).testSimWebKitLikeLagKeepsTheCaretAtTheEnd") { webKitLikeLag(suite) }
        return caseNames.count
    }

    /// An OLD bug the harness reproduces and a later step must fix. Asserted to FAIL until then, which shows the harness can fail; when the
    /// step lands the condition holds, this check trips, and the case is moved to a hard `expect`.
    static func knownOpen(_ suite: TestSuite, _ step: String, _ holds: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        suite.expect(!holds, "known-open (\(step)) now passes, make it a hard check: \(what)", file: file, line: line)
    }

    // MARK: running a script

    struct Outcome {
        var on: String
        var off: String
        var fixes: [(before: String, after: String, words: [String])]
        var downgraded: Bool
        var failureCount: Int
        var verdict: SimOracle.Verdict
        var rig: SimRig
    }

    /// Types `text` twice on the same host: once with Strike on, once off. `between` runs on the Strike-on rig at the given times.
    static func session(seed: UInt64, text: String, gaps: [TimeInterval], host: SimHost.Config, injector: Bool = false,
                        between: [(at: TimeInterval, run: (SimRig) -> Void)] = []) -> Outcome {
        let on = SimRig(seed: seed, host: host)
        if ProcessInfo.processInfo.environment["LUSKO_SIM_TRACE"] == String(seed) { on.host.trace = [] }
        on.type(SimRig.keys(for: text, gaps: gaps, injectorStyle: injector))
        for item in between { on.exec.schedule(after: item.at) { item.run(on) } }
        on.finish()
        if let trace = on.host.trace { print("  trace seed \(seed): \"\(text)\"\n    " + trace.joined(separator: "\n    ")) }
        let off = SimRig(seed: seed, host: host, enabled: false)
        off.type(SimRig.keys(for: text, gaps: gaps, injectorStyle: injector), tapEnabled: false)
        for item in between { off.exec.schedule(after: item.at) { item.run(off) } }
        off.finish()
        let verdict = SimOracle.judge(strikeOff: off.host.string, strikeOn: on.host.string, fixes: on.fixLog)
        let capability = on.book.capability(for: on.bundle)
        return Outcome(on: on.host.string, off: off.host.string, fixes: on.fixLog, downgraded: on.book.isDowngraded(on.bundle),
                       failureCount: capability.failures.count, verdict: verdict, rig: on)
    }

    private static let steady = [0.060]

    // MARK: 1. the harness itself can fail

    private static func selfTest(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimHostAndOracleSelfTest"
        // The host: lag, autocapitalise, autocorrect.
        var cfg = SimHost.Config()
        cfg.autocapitalise = true
        cfg.autocorrect = ["hte": "the"]
        cfg.lag = 0.030
        let off = SimRig(seed: 1, host: cfg, enabled: false)
        off.type(SimRig.keys(for: "so hte dog. it ran", gaps: [0.010], injectorStyle: false), tapEnabled: false)
        off.finish()
        suite.expect(off.host.string == "So the dog. It ran", "\(name): the host capitalises and autocorrects (\"\(off.host.string)\")")

        // The oracle passes a faithful run and names a dropped key and a reordered pair.
        let ok = SimOracle.judge(strikeOff: "we saw teh dog ", strikeOn: "we saw the dog ", fixes: [("we saw teh ", "we saw the ", ["teh"])])
        suite.expect(ok.ok, "\(name): a logged fix is explained (\(ok.detail))")
        let lost = SimOracle.judge(strikeOff: "we saw teh dog ", strikeOn: "we saw the do ", fixes: [("we saw teh ", "we saw the ", ["teh"])])
        suite.expect(!lost.ok, "\(name): a lost key is a violation")
        let swapped = SimOracle.judge(strikeOff: "we saw teh dog ", strikeOn: "we saw the odg ", fixes: [("we saw teh ", "we saw the ", ["teh"])])
        suite.expect(!swapped.ok, "\(name): a reordered pair is a violation")
        let unlogged = SimOracle.judge(strikeOff: "we saw teh dog ", strikeOn: "we saw the dog ", fixes: [])
        suite.expect(!unlogged.ok, "\(name): an edit Strike did not log is a violation")

        // A host fault, run through the oracle end to end: a dropped event with Strike OFF differs from the same script with it ON.
        var plain = SimHost.Config()
        plain.lag = 0.005
        let a = SimRig(seed: 2, host: plain)
        a.type(SimRig.keys(for: "we saw the dog ", gaps: steady, injectorStyle: false))
        a.exec.schedule(after: 0.5) { a.host.dropNext = true }
        a.finish()
        let b = SimRig(seed: 2, host: plain, enabled: false)
        b.type(SimRig.keys(for: "we saw the dog ", gaps: steady, injectorStyle: false), tapEnabled: false)
        b.finish()
        let dropped = SimOracle.judge(strikeOff: b.host.string, strikeOn: a.host.string, fixes: a.fixLog)
        suite.expect(!dropped.ok && a.host.string.count == b.host.string.count - 1, "\(name): a key the host drops is caught (\(a.host.string.count) vs \(b.host.string.count))")
    }

    // MARK: 2. a typo is fixed across the host's settings

    private static func acrossHostSettings(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimFixesATypoAcrossHostSettings"
        var cells = 0
        for autocap in [false, true] {
            for autocorrect in [false, true] {
                for lag in [0.002, 0.040] {
                    var cfg = SimHost.Config()
                    cfg.autocapitalise = autocap
                    cfg.autocorrect = autocorrect ? ["hte": "the"] : [:]
                    cfg.lag = lag
                    let o = session(seed: 7, text: "we saw teh dog and then we went home ", gaps: steady, host: cfg)
                    cells += 1
                    let cell = "autocap \(autocap) autocorrect \(autocorrect) lag \(lag)"
                    suite.expect(o.verdict.ok, "\(name): \(cell): \(o.verdict.detail)")
                    let expected = autocap ? "We saw the dog and then we went home " : "we saw the dog and then we went home "
                    suite.expect(o.on == expected, "\(name): \(cell): the typo is fixed (\"\(o.on)\")")
                    suite.expect(!o.downgraded && o.failureCount == 0, "\(name): \(cell): nothing is counted against the app (\(o.failureCount))")
                }
            }
        }
        suite.expect(cells == 8, "\(name): eight host cells ran (\(cells))")
    }

    // MARK: 3. a new document appears with no event

    private static func swappedDocument(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimSilentlySwappedDocument"
        var cfg = SimHost.Config()
        cfg.autocapitalise = true
        // The first document is typed in; the host then swaps to a fresh one WITHOUT any event; the second is typed in.
        let first = "we saw teh dog and "
        let second = "then teh cat sat down "
        let gap = 0.060
        let rig = SimRig(seed: 11, host: cfg)
        if ProcessInfo.processInfo.environment["LUSKO_SIM_TRACE"] == "11" { rig.host.trace = [] }
        let keys1 = SimRig.keys(for: first, gaps: [gap], injectorStyle: false)
        let keys2 = SimRig.keys(for: second, gaps: [gap], injectorStyle: false)
        rig.type(keys1)
        let swapAt = 0.05 + gap * Double(keys1.count) + 0.4
        rig.exec.schedule(after: swapAt) { rig.host.swapDocument() }
        rig.type(keys2, startAfter: swapAt + 0.4)
        rig.finish()
        if rig.host.trace != nil { print("  skips \(rig.flow.skipLog.map { String(format: "%.3f %@", $0.at - 1000, $0.reason.rawValue) })") }
        if let trace = rig.host.trace { print("  trace seed 11:\n    " + trace.joined(separator: "\n    ")) }
        // Was an OLD BUG (reproduced in STEP 1): the shadow still held the first document's typing, so the field did not end with it and
        // the word step skipped; the typo in the new document stayed. The per-field session (STEP 2) ends the old session at the boundary.
        suite.expect(rig.host.string == "Then the cat sat down ", "\(name): the typo in the NEW document is fixed (\"\(rig.host.string)\")")
        suite.expect(rig.host.string.hasPrefix("Then ") && rig.host.string.hasSuffix(" cat sat down "), "\(name): nothing was lost either way (\"\(rig.host.string)\")")
        let capability = rig.book.capability(for: rig.bundle)
        suite.expect(!rig.book.isDowngraded(rig.bundle), "\(name): not downgraded by one swap (\(capability.failures.count) failures)")
    }

    // MARK: 4. the host capitalises the first word

    private static func hostAutocapital(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimHostAutocapitalisesTheFirstWord"
        var cfg = SimHost.Config()
        cfg.autocapitalise = true
        let o = session(seed: 3, text: "teh dog ran ", gaps: steady, host: cfg)
        suite.expect(o.on == "The dog ran ", "\(name): the first word is fixed and keeps the host's capital (\"\(o.on)\")")
        suite.expect(o.verdict.ok && o.failureCount == 0, "\(name): clean (\(o.verdict.detail), \(o.failureCount) failures)")
    }

    // MARK: 5. the seeded fuzz

    static let typoWords = ["teh", "recieve", "definately", "seperate", "occured", "untill", "wierd", "becuase", "adn", "thier"]
    static let plainWords = ["we", "saw", "the", "dog", "in", "park", "and", "then", "went", "home", "so", "it", "was", "good", "i", "like", "red", "cats"]

    struct FuzzCase {
        var seed: UInt64
        var text: String
        var gaps: [TimeInterval]
        var host: SimHost.Config
        var injector: Bool
        var swapAfterWords: Int?
    }

    static func makeCase(seed: UInt64) -> FuzzCase {
        var rng = SimRandom(seed: seed)
        var words = [String]()
        for _ in 0..<(5 + rng.int(8)) { words.append(rng.chance(0.3) ? rng.pick(typoWords) : rng.pick(plainWords)) }
        let text = words.joined(separator: " ") + " "
        var gaps = [TimeInterval]()
        for _ in 0..<64 {
            let roll = rng.unit()
            gaps.append(roll < 0.15 ? 0.008 + rng.unit() * 0.022 : (roll < 0.85 ? 0.040 + rng.unit() * 0.080 : 0.150 + rng.unit() * 0.100))
        }
        var host = SimHost.Config()
        host.autocapitalise = rng.chance(0.5)
        if rng.chance(0.3) { host.autocorrect = ["hte": "the", "adn": "and"] }
        host.lag = 0.001 + rng.unit() * 0.060
        host.lagJitter = rng.chance(0.5) ? rng.unit() * 0.040 : 0
        host.axLatency = 0.001 + rng.unit() * 0.007
        return FuzzCase(seed: seed, text: text, gaps: gaps, host: host, injector: rng.chance(0.3), swapAfterWords: nil)
    }

    private static func fuzz(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimFuzz"
        var violations = [UInt64: String]()
        var downgrades = 0
        var counted = 0
        var fixed = 0
        for i in 0..<fuzzSessions {
            let seed = UInt64(1000 + i)
            let c = makeCase(seed: seed)
            let o = session(seed: seed, text: c.text, gaps: c.gaps, host: c.host, injector: c.injector)
            if !o.verdict.ok { violations[seed] = o.verdict.detail }
            if o.downgraded { downgrades += 1 }
            if o.failureCount > 0 { counted += 1 }
            if !o.fixes.isEmpty { fixed += 1 }
        }
        suite.expect(fuzzSessions >= 5000, "\(name): at least 5000 sessions ran")
        suite.expect(fixed > fuzzSessions / 4, "\(name): the sessions really fixed typos (\(fixed) of \(fuzzSessions))")
        for seed in violations.keys.sorted().prefix(5) { print("  sim fuzz violation seed \(seed): \(violations[seed] ?? "")") }
        // OLD BUG (reproduced): a re-sync seeds the shadow from a field that is a key behind, dropping that key; the next write then
        // deletes the wrong characters. STEP 3 (one write transaction, plan on the field) fixes it. The seeds below are the ones the
        // current code corrupts; any OTHER seed that fails is a new bug and fails here at once.
        // STEP 3 (one write transaction): the corruption and the benign-mismatch classes the first fuzz reproduced are gone.
        for seed in violations.keys.sorted().prefix(5) { print("  sim fuzz violation seed \(seed): \(violations[seed] ?? "")") }
        suite.expect(violations.isEmpty, "\(name): zero lost, duplicated or reordered keys over \(fuzzSessions) sessions (\(violations.count) violations, seeds \(violations.keys.sorted().prefix(5)))")
        suite.expect(counted == 0, "\(name): nothing counted against the app by a benign mismatch (\(counted) sessions counted)")
        suite.expect(downgrades == 0, "\(name): no session ended downgraded (\(downgrades))")
        print("  sim fuzz: sessions \(fuzzSessions), fixed \(fixed), oracle violations \(violations.count), failures counted in \(counted), downgrades \(downgrades)")
    }

    // MARK: 6. the host's own autocorrect (coexistence policy)

    private static func hostAutocorrect(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimHostAutocorrectIsNotFought"
        var cfg = SimHost.Config()
        cfg.autocorrect = ["teh": "the"]
        let rig = SimRig(seed: 5, host: cfg)
        rig.type(SimRig.keys(for: "so teh dog ran ", gaps: steady, injectorStyle: false))
        rig.finish()
        suite.expect(rig.host.string == "so the dog ran ", "\(name): the host fixed it and Strike left it alone (\"\(rig.host.string)\")")
        suite.expect(rig.injector.postedCount == 0 && rig.host.axWrites == 0, "\(name): Strike wrote nothing (keys \(rig.injector.postedCount), AX writes \(rig.host.axWrites))")
        let capability = rig.book.capability(for: rig.bundle)
        suite.expect(capability.failures.isEmpty && !rig.book.isDowngraded(rig.bundle), "\(name): and nothing was counted against the app (\(capability.failures.count))")
        suite.expect(rig.flow.skipLog.contains { $0.reason == .hostAlreadyFixed }, "\(name): the skip says why: \(rig.flow.skipLog.map { $0.reason.rawValue })")

        // Period substitution and smart quotes are host typography too: the keys that follow are not lost, nothing is counted.
        var typo = SimHost.Config()
        typo.periodSubstitution = true
        typo.smartQuotes = true
        typo.autocapitalise = true
        let o = session(seed: 6, text: "we dont like teh rain  it's wet ", gaps: steady, host: typo)
        suite.expect(o.verdict.ok, "\(name): host period substitution and smart quotes: \(o.verdict.detail)")
        suite.expect(o.failureCount == 0 && !o.downgraded, "\(name): and nothing is counted (\(o.failureCount))")
    }

    // MARK: 7. a loaded machine: slow AX, a trailing field, a slow spell checker

    private static func slowHost(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimSlowHostAndSlowChecker"
        var cfg = SimHost.Config()
        cfg.axLatency = 0.040      // every AX answer takes 40 ms: the old 150 ms budget was gone after four calls
        cfg.lag = 0.120            // and the field trails the keys by 120 ms
        let o = session(seed: 8, text: "we saw teh dog and then we went home ", gaps: [0.20], host: cfg)
        suite.expect(o.on == "we saw the dog and then we went home ", "\(name): the fix is waited for, not dropped (\"\(o.on)\")")
        suite.expect(o.verdict.ok && o.failureCount == 0, "\(name): clean (\(o.verdict.detail), \(o.failureCount) failures)")

        // A spell checker that needs 100 ms a call (the 20 ms skip used to drop the whole word, table words included).
        var plain = SimHost.Config()
        plain.autocapitalise = true
        let rig = SimRig(seed: 9, host: plain, spellDelay: 0.100)
        rig.type(SimRig.keys(for: "Whaat is your name ", gaps: [0.30], injectorStyle: false))
        rig.finish()
        suite.expect(rig.host.string == "What is your name ", "\(name): a table word survives a slow checker (\"\(rig.host.string)\")")

        // Every skip carries a reason code: a host so slow that the patience runs out says so, and counts nothing.
        var glacial = SimHost.Config()
        glacial.lag = 2.0
        let g = SimRig(seed: 10, host: glacial)
        g.type(SimRig.keys(for: "we saw teh dog and ", gaps: [0.10], injectorStyle: false))
        g.finish()
        suite.expect(g.host.string == "we saw teh dog and ", "\(name): nothing is written to a field that never catches up (\"\(g.host.string)\")")
        suite.expect(g.flow.skipLog.contains { $0.reason == .fieldLagging } && g.book.capability(for: g.bundle).failures.isEmpty,
                     "\(name): the skip is coded fieldLagging and not counted: \(g.flow.skipLog.map { $0.reason.rawValue })")
    }

    // MARK: 8. Return and the end mark

    private static func returnAndSentenceEnd(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimReturnAndSentenceEnd"
        var cfg = SimHost.Config()
        cfg.autocapitalise = true
        let o = session(seed: 12, text: "i went to teh store\n", gaps: steady, host: cfg)
        print("  sim return scenario: \"\(o.on)\" (off \"\(o.off)\") failures \(o.failureCount)")
        suite.expect(o.on.hasSuffix("\n") && o.on.filter({ $0 == "\n" }).count == 1, "\(name): the Return arrives exactly once, last (\"\(o.on)\")")
        suite.expect(o.on.hasPrefix("I went to the store"), "\(name): the held Return's line is fixed first (\"\(o.on)\")")
        suite.expect(o.failureCount == 0 && !o.downgraded, "\(name): nothing counted")
    }

    // MARK: 9. a WebKit-like host: AX selection writes on their own route, keys that trail by longer than the write's patience

    /// Typing goes on through a sentence end (solar.io, in Safari-like editors: the caret was taken to fix the sentence and handed back late, so
    /// the next words landed in the wrong place). The host applies keys after `lag`, in order, and an AX selection write after its own lag,
    /// ordered against nothing. Whatever the timing, the text is the typed text with the sentence fixed or left alone, never scrambled, and
    /// the caret is at the end when it is all in.
    private static func webKitLikeLag(_ suite: TestSuite) {
        let name = "LuskoWriterHostSimTests.testSimWebKitLikeLagKeepsTheCaretAtTheEnd"
        let typed = "we saw teh dog. and then we ran home "
        let fixedText = "we saw the dog. and then we ran home "
        var fixed = 0, scrambled = [String](), misplaced = [String]()
        let lags: [TimeInterval] = [0.02, 0.08, 0.2, 0.35, 0.6, 0.9]
        for (i, lag) in lags.enumerated() {
            for (j, selectionLag) in [0.0, 0.05, 0.3].enumerated() {
                var cfg = SimHost.Config()
                cfg.axMode = .chromiumLike
                cfg.lag = lag
                cfg.lagJitter = lag / 3
                cfg.axSelectionLag = selectionLag
                var s = LuskoWriterSettings()
                s.t2Enabled = false
                let rig = SimRig(seed: UInt64(900 + i * 10 + j), host: cfg, settings: s, mode: .sentence)
                rig.writer.frontmostPID = { [pid = rig.pid] in pid }
                rig.writer.secureInputActive = { false }
                rig.writer.appExcluded = { _ in false }
                rig.writer.keyWriteApp = { _ in true }
                rig.type(SimRig.keys(for: typed, gaps: [0.07], injectorStyle: false), startAfter: 0.05)
                rig.finish()
                let result = rig.host.string
                if result == fixedText { fixed += 1 } else if result != typed { scrambled.append("lag \(lag)/\(selectionLag): \"\(result)\"") }
                if rig.host.selection.location != rig.host.string.utf16.count || rig.host.selection.length != 0 {
                    misplaced.append("lag \(lag)/\(selectionLag): caret \(rig.host.selection) in \(rig.host.string.utf16.count)")
                }
            }
        }
        suite.expect(scrambled.isEmpty, "\(name): the text is the typed text, fixed or left alone, never scrambled (\(scrambled.prefix(3)))")
        suite.expect(misplaced.isEmpty, "\(name): the caret is at the end once everything is in (\(misplaced.prefix(3)))")
        suite.expect(fixed >= 6, "\(name): and the sentence is really fixed in the runs the host keeps up with (\(fixed) of \(lags.count * 3))")
    }
}
