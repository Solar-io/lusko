// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike never changes what a chat app reads as syntax: #channels, /commands, :emoji: codes, code, links, addresses and paths. Expected
// values are HARDCODED, and the same word without the symbol must still be fixed.

import AppKit
import Foundation

enum LuskoWriterChatSyntaxTests {
    static let expectedCases = 3

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterChatSyntaxTests"
        var cases = 0
        func named(_ name: String, _ body: (String) -> Void) {
            cases += 1
            suite.run("\(t).\(name)") { body("\(t).\(name)") }
        }
        named("testTokensInTheTextAreLeftAlone") { whole(suite, $0) }
        named("testAutomaticAfterTheBufferLostTheSymbol") { lost(suite, $0) }
        named("testManualSelectionAfterTheSymbol") { manual(suite, $0) }
        return cases
    }

    private static func spell() -> SimFlagging {
        SimFlagging(flagged: ["teh"], guesses: ["teh": ["the"]])
    }

    private static var rulesOnly: LuskoWriterPipelineOptions {
        var options = LuskoWriterPipelineOptions()
        options.useModel = false
        options.capitals = false
        return options
    }

    private static func whole(_ suite: TestSuite, _ name: String) {
        for token in ["#teh", "hi,#teh", "\u{FEFF}#teh", "(#teh)", "/teh", ":teh:", "(:teh:)", "hi:teh:", ":teh::teh:", "+:teh:", ":teh",
                      "`teh`", "https://teh.com/teh", "me@teh.com", "~/teh", "C:\\teh\\teh", "\\\\srv\\teh"] {
            let line = "ping \(token) today"
            let result = LuskoWriterPipeline.run(line, options: rulesOnly, spell: spell(), engine: nil).text
            suite.expect(result == line, "\(name): left alone (\"\(result)\")")
        }
        // Formatting marks, quotes and a colon after a word are prose.
        for (line, fixed) in [("*teh* plan", "*the* plan"), (">teh plan", ">the plan"), ("note: teh plan", "note: the plan"),
                              ("at 10:30 teh plan", "at 10:30 the plan")] {
            let result = LuskoWriterPipeline.run(line, options: rulesOnly, spell: spell(), engine: nil).text
            suite.expect(result == fixed, "\(name): prose is fixed (\"\(result)\")")
        }
    }

    // A suggestion menu takes focus: the tap forgets what was typed, the field keeps it.
    private static func typed(prefix: String, rest: String) -> String {
        let rig = SimRig(seed: 41, spell: spell())
        let gap = 0.060
        let keys = SimRig.keys(for: prefix, gaps: [gap], injectorStyle: false)
        rig.type(keys)
        let at = 0.05 + gap * Double(keys.count) + 0.2
        rig.exec.schedule(after: at) { rig.tap.noteFocusChanged() }
        rig.type(SimRig.keys(for: rest, gaps: [gap], injectorStyle: false), startAfter: at + 0.2)
        rig.finish()
        return rig.host.string
    }

    private static func lost(_ suite: TestSuite, _ name: String) {
        for prefix in ["go #", "go /", "go :", "#", "/", ":", "go `", "go ```", "go https://", "go ~/", "go C:\\", "go #x-"] {
            let result = typed(prefix: prefix, rest: "teh ")
            suite.expect(result == prefix + "teh ", "\(name): stays as typed (\"\(result)\")")
        }
        for prefix in ["go ", "go (", "go *"] {
            let result = typed(prefix: prefix, rest: "teh ")
            suite.expect(result == prefix + "the ", "\(name): prose is still fixed (\"\(result)\")")
        }
    }

    private static func manual(_ suite: TestSuite, _ name: String) {
        for symbol in ["#", "/", ":"] {
            let value = "ask \(symbol)teh about teh plan"
            let selection = NSRange(location: 5, length: (value as NSString).length - 5)
            guard case .target(let target) = LuskoWriterManualScope.target(value: value, selection: selection, wholeFieldAllowed: true) else {
                suite.expect(false, "\(name): no target"); return
            }
            let result = LuskoWriterPipeline.run(target.text, options: rulesOnly, spell: spell(), engine: nil).text
            suite.expect(target.widened && result == "\(symbol)teh about the plan", "\(name): the \(symbol) token stays (\"\(result)\")")
        }
    }
}
