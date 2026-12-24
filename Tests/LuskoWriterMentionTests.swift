// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike never changes an @mention: chat apps lose the person it names. Every route that can change text is driven here, including the two
// where Strike does not see the `@` itself (the typing buffer starts after it, or the selection does). Expected values are HARDCODED, and
// each route has a control without the `@` that must still be fixed.

import AppKit
import Foundation

enum LuskoWriterMentionTests {
    static let expectedCases = 5

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterMentionTests"
        var cases = 0
        func named(_ name: String, _ body: (String) -> Void) {
            cases += 1
            suite.run("\(t).\(name)") { body("\(t).\(name)") }
        }
        named("testGluedMentionsAreProtected") { glued(suite, $0) }
        named("testAutomaticAfterTheBufferLostTheAt") { lostAt(suite, $0) }
        named("testEveryWriteRouteAsksTheField") { writes(suite, $0) }
        named("testManualSelectionInsideAMention") { manual(suite, $0) }
        named("testModelCannotChangeAMention") { model(suite, $0) }
        return cases
    }

    private static func spell() -> SimFlagging {
        SimFlagging(flagged: ["teh", "sma"], guesses: ["teh": ["the"], "sma": ["sam"]])
    }

    // MARK: 1. the text Strike is given holds the `@`

    private static func glued(_ suite: TestSuite, _ name: String) {
        var options = LuskoWriterPipelineOptions()
        options.useModel = false
        options.capitals = false
        // Plain, then glued to what a chat app or a quick typist puts in front of it.
        for text in ["@sma", "hi,@sma", "\u{FEFF}@sma", "\u{200B}@sma", "cc:@sma", "team\u{2014}@sma", "(@sma)", "@sma's", "@teh.sma:"] {
            let line = "ping \(text) today"
            let result = LuskoWriterPipeline.run(line, options: options, spell: spell(), engine: nil).text
            suite.expect(result == line, "\(name): left alone (\"\(result)\")")
        }
        let control = LuskoWriterPipeline.run("ping sma today", options: options, spell: spell(), engine: nil).text
        suite.expect(control == "ping sam today", "\(name): the same word without @ is fixed (\"\(control)\")")
    }

    // MARK: 2. typed into the simulated host, with the buffer cut after the `@`

    private static func typed(prefix: String, rest: String) -> String {
        let rig = SimRig(seed: 41, spell: spell())
        let gap = 0.060
        let keys = SimRig.keys(for: prefix, gaps: [gap], injectorStyle: false)
        rig.type(keys)
        // A mention menu takes focus: the tap forgets what was typed, the field keeps it.
        let at = 0.05 + gap * Double(keys.count) + 0.2
        rig.exec.schedule(after: at) { rig.tap.noteFocusChanged() }
        rig.type(SimRig.keys(for: rest, gaps: [gap], injectorStyle: false), startAfter: at + 0.2)
        rig.finish()
        return rig.host.string
    }

    private static func lostAt(_ suite: TestSuite, _ name: String) {
        let mention = typed(prefix: "thanks @", rest: "teh ")
        suite.expect(mention == "thanks @teh ", "\(name): the mention stays as typed (\"\(mention)\")")
        let control = typed(prefix: "thanks ", rest: "teh ")
        suite.expect(control == "thanks the ", "\(name): without @ the same keys are fixed (\"\(control)\")")
    }

    // MARK: 3. the three field writes

    private static func filled(_ text: String) -> SimRig {
        let rig = SimRig(seed: 43, enabled: false)
        rig.type(SimRig.keys(for: text, gaps: [0.010], injectorStyle: false), tapEnabled: false)
        rig.finish()
        return rig
    }

    private static func writes(_ suite: TestSuite, _ name: String) {
        for (lead, expected) in [("hi @", "hi @teh dog. "), ("hi ", "hi the dog. ")] {
            // by AX range, one word
            var rig = filled(lead + "teh dog. ")
            _ = rig.writer.writeWordByRange(bundleID: rig.bundle, pid: rig.pid, shadowText: "teh dog. ", wordRange: 0..<3,
                                            replacement: "the", fixedText: "the dog. ")
            rig.finish()
            suite.expect(rig.host.string == expected, "\(name): word write (\"\(rig.host.string)\")")
            // by keys (backspace and retype)
            rig = filled(lead + "teh dog. ")
            _ = rig.writer.writeKeyPlan(bundleID: rig.bundle, pid: rig.pid, shadowText: "teh dog. ", fixedText: "the dog. ")
            rig.finish()
            suite.expect(rig.host.string == expected, "\(name): key write (\"\(rig.host.string)\")")
            // a reviewed sentence
            rig = filled(lead + "teh dog. ")
            _ = rig.writer.writeSpan(bundleID: rig.bundle, pid: rig.pid, sentence: "teh dog. ", span: 0..<3, replacement: "the",
                                     probe: "dog. ", expectedStart: lead.utf16.count)
            rig.finish()
            suite.expect(rig.host.string == expected, "\(name): sentence write (\"\(rig.host.string)\")")
        }
        // Punctuation after a mention is not a change to it.
        suite.expect(!LuskoWriterText.altersProtectedToken(prefix: "thanks @sa", old: "", new: "?"), "\(name): an end mark may follow")
        suite.expect(LuskoWriterText.altersProtectedToken(prefix: "thanks @sa", old: "m", new: "ms"), "\(name): a letter may not")
    }

    // MARK: 4. Manual (and Manual rewrite, which reads the same target)

    private static func manual(_ suite: TestSuite, _ name: String) {
        let value = "ask @sma about teh plan"
        let selection = NSRange(location: 5, length: (value as NSString).length - 5)   // from "sma", after the @
        guard case .target(let target) = LuskoWriterManualScope.target(value: value, selection: selection, wholeFieldAllowed: true) else {
            suite.expect(false, "\(name): no target"); return
        }
        suite.expect(target.widened && target.text == "@sma about teh plan", "\(name): the @ is taken in (\"\(target.text)\")")
        var options = LuskoWriterPipelineOptions()
        options.useModel = false
        options.capitals = false
        let result = LuskoWriterPipeline.run(target.text, options: options, spell: spell(), engine: nil).text
        suite.expect(result == "@sma about the plan", "\(name): the mention stays, the typo is fixed (\"\(result)\")")
        guard case .target(let plain) = LuskoWriterManualScope.target(value: "ask sma now", selection: NSRange(location: 4, length: 3),
                                                                      wholeFieldAllowed: true) else {
            suite.expect(false, "\(name): no plain target"); return
        }
        suite.expect(!plain.widened && plain.text == "sma", "\(name): an ordinary selection is not widened (\"\(plain.text)\")")
    }

    // MARK: 5. a model answer

    private static func model(_ suite: TestSuite, _ name: String) {
        let domain = "vorss.tests.writer-mention"
        guard let defaults = UserDefaults(suiteName: domain) else { suite.expect(false, "\(name): no defaults"); return }
        let saved = LuskoWriterRules.store
        defaults.removePersistentDomain(forName: domain)
        LuskoWriterRules.store = defaults
        defer { LuskoWriterRules.store = saved; defaults.removePersistentDomain(forName: domain) }
        // Held with the protected-text rule on and off.
        for on in [true, false] {
            LuskoWriterRules.setOn(.protectedSpans, on)
            for changed in ["@samuel", "@Max", "sam"] {
                let review = LuskoWriterL2.reviewLoose(body: "ask @sam about teh plan", candidate: "ask \(changed) about the plan",
                                                       precedingText: "", mark: ".")
                suite.expect(review.text.hasPrefix("ask @sam about "), "\(name): \(changed), rule \(on) (\"\(review.text)\")")
            }
        }
        // The rewrite path: the model only ever sees a placeholder.
        let masked = LuskoWriterMasking.mask("tell hi,@sam the news")
        suite.expect(masked?.originals == ["hi,@sam"], "\(name): masked before the rewrite model (\(masked?.originals ?? []))")
    }
}
