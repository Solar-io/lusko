// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Strike window's Today record (Lusko app windows, docs/design/apps, "Strike"): the record and its counts, what it forgets and when,
// a fix set as a proof line, which apps the side panel lists, and the dev-only sample. Run with `./build.sh --test-suite=lusko-writer-today`
// (also called from LuskoWriterTests.run). Expected values are HARDCODED.
//
// Not covered here: the SwiftUI views, and the service's wiring of `forgetText` to pause, lock and the master switch, which needs a granted
// seat. The VM screenshots show the views; the wiring is three call sites in `LuskoWriterService.forgetLastFix`, beside the last fix's.

import Foundation

enum LuskoWriterTodayTests {
    static let caseNames = ["testTodayRecord", "testTodayForgets", "testProofLine", "testTodayApps", "testDevSample"]
    static let expectedCases = 5

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterTodayTests"
        suite.run("\(t).testTodayRecord") { todayRecord(suite) }
        suite.run("\(t).testTodayForgets") { todayForgets(suite) }
        suite.run("\(t).testProofLine") { proofLine(suite) }
        suite.run("\(t).testTodayApps") { todayApps(suite) }
        suite.run("\(t).testDevSample") { devSample(suite) }
        return caseNames.count
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2026-11-20 09:00 UTC.
    private static let morning = Date(timeIntervalSince1970: 1_795_165_200)

    private static func fix(_ before: String, _ after: String, _ words: [String] = [], app: String = "com.apple.mail", rewrite: Bool = false) -> LuskoWriterLastFix {
        LuskoWriterLastFix(before: before, line: after, changedWords: words, bundleID: app, isRewrite: rewrite)
    }

    private static func todayRecord(_ suite: TestSuite) {
        let name = "LuskoWriterTodayTests.testTodayRecord"
        var today = LuskoWriterToday()
        today.add(fix("Did you recieve it", "Did you receive it", ["recieve"]), at: morning, calendar: utc)
        today.add(fix("I need this now.", "Could we have this today?", rewrite: true), at: morning.addingTimeInterval(60), calendar: utc)
        today.add(fix("see you soon", "see you soon"), at: morning.addingTimeInterval(120), calendar: utc)
        suite.expect(today.records.count == 2 && today.fixes == 2 && today.rewrites == 1 && today.undone == 0,
                     "\(name): two fixes, one a rewrite; a fix that changed nothing is not one (\(today.fixes), \(today.rewrites))")
        suite.expect(today.records.map(\.isRewrite) == [true, false] && today.records[0].id > today.records[1].id, "\(name): newest first")
        suite.expect(today.records[1].kind == "Spelling" && today.records[0].kind == nil, "\(name): a word fix has a kind, a rewrite has none")
        suite.expect(today.records[1].changedWords == ["recieve"] && today.records[1].bundleID == "com.apple.mail", "\(name): the typed word and the app are kept")

        today.markUndone(at: morning.addingTimeInterval(180), calendar: utc)
        suite.expect(today.records.map(\.undone) == [true, false] && today.undone == 1, "\(name): an undo marks the newest fix, which stays listed")
        today.markUndone(at: morning.addingTimeInterval(200), calendar: utc)
        suite.expect(today.records.map(\.undone) == [true, true] && today.undone == 2, "\(name): a second undo marks the next one")
        today.markUndone(at: morning.addingTimeInterval(220), calendar: utc)
        suite.expect(today.undone == 2, "\(name): with nothing left to undo, nothing is counted")

        var full = LuskoWriterToday()
        for index in 0..<55 { full.add(fix("teh \(index)", "the \(index)", ["teh"]), at: morning.addingTimeInterval(Double(index)), calendar: utc) }
        suite.expect(LuskoWriterToday.maxRecords == 50 && full.records.count == 50 && full.fixes == 55,
                     "\(name): at most 50 fixes are held; the count goes on (\(full.records.count), \(full.fixes))")
        suite.expect(full.records.first?.proof.pieces.last == .kept(" 54") && full.records.last?.proof.pieces.last == .kept(" 5"),
                     "\(name): the oldest go first")

        let tomorrow = today.asOf(morning.addingTimeInterval(86_400), calendar: utc)
        suite.expect(tomorrow.records.isEmpty && tomorrow.fixes == 0 && tomorrow.undone == 0 && tomorrow.rewrites == 0,
                     "\(name): a new day starts empty")
        suite.expect(today.asOf(morning.addingTimeInterval(3_600), calendar: utc) == today, "\(name): later the same day, the same record")
        var next = today
        next.add(fix("teh", "the", ["teh"]), at: morning.addingTimeInterval(86_400), calendar: utc)
        suite.expect(next.records.count == 1 && next.fixes == 1 && next.undone == 0 && next.records[0].id > today.records[0].id,
                     "\(name): the first fix of a new day starts a new record, and ids never repeat")
    }

    private static func todayForgets(_ suite: TestSuite) {
        let name = "LuskoWriterTodayTests.testTodayForgets"
        var today = LuskoWriterToday()
        let paragraph = String(repeating: "This sentence is only padding for a long paragraph. ", count: 6) + "We think teh plan works. "
            + String(repeating: "And more padding follows it here. ", count: 6)
        today.add(fix(paragraph, paragraph.replacingOccurrences(of: "teh", with: "the"), ["teh"]), at: morning, calendar: utc)
        let kept = today.records[0].proof.pieces.map { piece -> String in
            switch piece { case .kept(let text), .struck(let text), .added(let text): return text }
        }.joined()
        suite.expect(paragraph.count > 500 && kept.count < 110,
                     "\(name): a record keeps the words around the change, never the whole line (\(kept.count) of \(paragraph.count) characters)")
        suite.expect(!kept.contains("This sentence") && !kept.contains("here. And"), "\(name): the rest of the paragraph is not held (\(kept))")

        let lock = morning.addingTimeInterval(600)
        today.forgetText(at: lock)
        suite.expect(today.records.isEmpty && today.fixes == 1 && today.forgottenAt == lock,
                     "\(name): pause, lock and off forget the text and keep the count, and say when")
        today.forgetText(at: lock.addingTimeInterval(60))
        suite.expect(today.forgottenAt == lock, "\(name): forgetting nothing moves nothing")
        today.add(fix("teh", "the", ["teh"]), at: lock.addingTimeInterval(120), calendar: utc)
        suite.expect(today.records.count == 1 && today.fixes == 2, "\(name): fixes after a lock are listed again")
        suite.expect(today.asOf(morning.addingTimeInterval(86_400), calendar: utc).forgottenAt == nil, "\(name): a new day has nothing forgotten")
    }

    private static func proofLine(_ suite: TestSuite) {
        let name = "LuskoWriterTodayTests.testProofLine"
        typealias P = LuskoWriterProofLine
        let word = P.make(before: "Running late, I\u{2019}ll be there arround 7.", after: "Running late, I\u{2019}ll be there around 7.", rewrite: false)
        suite.expect(word.pieces == [.kept("Running late, I\u{2019}ll be there "), .struck("arround"), .added("around"), .kept(" 7.")],
                     "\(name): the kept words, the struck word, what it became (\(word.pieces))")
        suite.expect(word.spoken == "\u{201C}arround\u{201D} to \u{201C}around\u{201D}. Running late, I\u{2019}ll be there around 7.",
                     "\(name): VoiceOver hears the change first (\(word.spoken))")

        let marks = P.make(before: "Sounds good see you at 7", after: "Sounds good, see you at 7.", rewrite: false)
        suite.expect(marks.pieces == [.kept("Sounds good"), .added(","), .kept(" see you at 7"), .added(".")],
                     "\(name): marks added in place, nothing struck (\(marks.pieces))")

        let rewrite = P.make(before: "I need this done today, no excuses.", after: "Could we get this finished today?", rewrite: true)
        suite.expect(rewrite.pieces == [.struck("I need this done today, no excuses."), .added("Could we get this finished today?")],
                     "\(name): a rewrite strikes the sentence whole, then the new one")

        let lines = P.make(before: "first line\nsecnd line", after: "first line\nsecond line", rewrite: false)
        suite.expect(lines.pieces == [.kept("first line "), .struck("secnd"), .added("second"), .kept(" line")], "\(name): line breaks read as spaces (\(lines.pieces))")

        let long = P.make(before: String(repeating: "word ", count: 30) + "teh end", after: String(repeating: "word ", count: 30) + "the end", rewrite: false)
        if case .kept(let lead) = long.pieces.first {
            suite.expect(lead.hasPrefix("\u{2026}") && lead.count <= P.context + 1 && lead.hasSuffix("word "),
                         "\(name): long context is cut from a word start, after an ellipsis (\(lead))")
        } else {
            suite.expect(false, "\(name): a long line still starts with kept words (\(long.pieces))")
        }
        suite.expect(P.head("one two three four", 10) == "one two\u{2026}" && P.tail("one two three four", 10) == "\u{2026}three four",
                     "\(name): cuts land on word ends (\(P.head("one two three four", 10)), \(P.tail("one two three four", 10)))")
        suite.expect(P.head("short", 9) == "short" && P.tail("short", 9) == "short", "\(name): a short run is left alone")
    }

    private static func todayApps(_ suite: TestSuite) {
        let name = "LuskoWriterTodayTests.testTodayApps"
        func entry(_ pattern: String, _ name: String, _ origin: LuskoWriterAppRules.Row.Origin, mode: LuskoWriterMode = .automatic,
                   switched: Bool = false) -> LuskoWriterAppsEntry {
            LuskoWriterAppsEntry(pattern: pattern, name: name, mode: mode, origin: origin, badge: nil,
                                 autoSwitchReason: switched ? "Manual (auto-switched)" : nil, chromium: false)
        }
        let entries = [
            entry("com.1password.1password", "1Password", .locked, mode: .off),
            entry("com.apple.mail", "Mail", .installed),
            entry("com.apple.MobileSMS", "Messages", .installed),
            entry("com.apple.Terminal", "Terminal", .shipped, mode: .endingOnly),
            entry("com.example.gone", "com.example.gone", .shipped, mode: .off),
            entry("com.example.mine", "Mine", .custom, mode: .manual),
            entry("com.tinyspeck.slackmacgap", "Slack", .autoSwitched, switched: true),
            entry("com.apple.dt.Xcode", "Xcode", .shipped, mode: .off),
            entry("com.jetbrains.*", "com.jetbrains.*", .shipped, mode: .off),
        ]
        let picked = LuskoWriterTodayApps.pick(entries, first: ["com.apple.MobileSMS", "com.jetbrains.intellij", "com.apple.MobileSMS", "com.apple.mail"])
        suite.expect(picked.map(\.name) == ["Messages", "com.jetbrains.*", "Mail", "Mine", "Slack", "1Password", "Terminal"],
                     "\(name): the app you were in and today's apps, then your own and switched rules, then installed apps, 7 in all (\(picked.map(\.name)))")
        suite.expect(!picked.contains { $0.pattern == "com.example.gone" }, "\(name): an app this Mac does not have is not listed")
        let few = LuskoWriterTodayApps.pick(entries, first: [], limit: 3)
        suite.expect(few.map(\.name) == ["Mine", "Slack", "1Password"], "\(name): with no app yet, the person's own rules lead (\(few.map(\.name)))")
    }

    private static func devSample(_ suite: TestSuite) {
        let name = "LuskoWriterTodayTests.testDevSample"
        let arg = [LuskoWriterToday.devSampleArgument]
        suite.expect(LuskoWriterToday.devSampleArgument == "--strike-dev-sample", "\(name): the launch argument")
        suite.expect(LuskoWriterToday.devSample(arguments: arg, isDeveloperBuild: false, now: morning, calendar: utc) == nil,
                     "\(name): a release build ignores the argument")
        suite.expect(LuskoWriterToday.devSample(arguments: [], isDeveloperBuild: true, now: morning, calendar: utc) == nil,
                     "\(name): a developer build without it starts empty")
        guard let sample = LuskoWriterToday.devSample(arguments: arg, isDeveloperBuild: true, now: morning, calendar: utc) else {
            suite.expect(false, "\(name): a developer build with the argument gets the sample")
            return
        }
        suite.expect(sample.records.count == 5 && sample.fixes == 5 && sample.undone == 1 && sample.rewrites == 1,
                     "\(name): five fixes, one undone, one rewrite (\(sample.fixes), \(sample.undone), \(sample.rewrites))")
        suite.expect(sample.records.map(\.undone) == [false, false, true, false, false] && sample.records[3].isRewrite,
                     "\(name): the Mail fix is the undone one and the Notes fix the rewrite")
    }
}
