// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8: the dictionary, the built-in and forced corrections, the capability badge and auto-switch reason, the panel
// section's model, the undo rules the panel adds (a longer window, the AX element), the "Add to dictionary" offer, the unload
// setting and the privacy canary (docs/lusko/WPW-WRITER.md §8, §9). Run with `./build.sh --test-suite=lusko-writer` (called from
// LuskoWriterTests.run). Expected values are HARDCODED. Tests/LuskoWriterPanelMutations.sh breaks each mechanism and names the
// test that must fail.
//
// Not covered here, because it needs a person at a granted seat: the SwiftUI views themselves, the panel's Undo against a real
// app, and the typing path. `--config-validate` (Tools/lusko-writer-live-check.sh I-B) checks the page and panel claims, and
// I-U..I-W in the live check cover the dictionary and the canary against the real app.

import AppKit
import Foundation

enum LuskoWriterPanelTests {
    static let caseNames = [
        "testBuiltInTableShape", "testForcedPrecedence", "testForcedAppliesWithoutModel", "testDictionaryWordNeverEdited",
        "testDictionaryStore", "testDictionaryOffer", "testAppStatusAndRows", "testPanelModel", "testPanelUndoRules",
        "testUnloadSetting", "testPrivacyCanary",
    ]
    static let expectedCases = 11

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterPanelTests"
        suite.run("\(t).testBuiltInTableShape") { builtInTableShape(suite) }
        suite.run("\(t).testForcedPrecedence") { forcedPrecedence(suite) }
        suite.run("\(t).testForcedAppliesWithoutModel") { forcedAppliesWithoutModel(suite) }
        suite.run("\(t).testDictionaryWordNeverEdited") { dictionaryWordNeverEdited(suite) }
        suite.run("\(t).testDictionaryStore") { dictionaryStore(suite) }
        suite.run("\(t).testDictionaryOffer") { dictionaryOffer(suite) }
        suite.run("\(t).testAppStatusAndRows") { appStatusAndRows(suite) }
        suite.run("\(t).testPanelModel") { panelModel(suite) }
        suite.run("\(t).testPanelUndoRules") { panelUndoRules(suite) }
        suite.run("\(t).testUnloadSetting") { unloadSetting(suite) }
        suite.run("\(t).testPrivacyCanary") { privacyCanary(suite) }
        return caseNames.count
    }

    // MARK: fakes

    /// Flags a set of words and returns a fixed guess table.
    private final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        var table: [String: [String]]
        init(flagged: Set<String>, table: [String: [String]]) { self.flagged = flagged; self.table = table }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            table[LuskoWriterText.substring(text, range).lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { !flagged.contains(word.lowercased()) }
    }

    /// The checker as macOS answers it for three typos that each have SEVERAL guesses.
    private static func severalGuesses() -> FakeSpell {
        FakeSpell(flagged: ["teh", "recieve", "finishs"],
                  table: ["teh": ["the", "ten", "tea"], "recieve": ["receive", "relieve", "deceive"],
                          "finishs": ["finish", "finishes", "finished"]])
    }

    private static func rulesOnly(builtIn: Bool = true) -> LuskoWriterPipelineOptions {
        var o = LuskoWriterPipelineOptions()
        o.useModel = false
        o.bodyPass = false
        o.dictionary.setBuiltInEnabled(builtIn)
        return o
    }

    private static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-writer-panel-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: the built-in table

    private static func parseTSV(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }
    }

    private static func builtInTableShape(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testBuiltInTableShape"
        let table = LuskoWriterBuiltInCorrections.table
        suite.expect(table.count >= 50_000, "\(name): the table loaded from Resources/Writer has at least 50,000 entries (\(table.count))")

        // The words the spec names, spelled out. `finishs` has several checker guesses and the first one is wrong; the table says `finishes`.
        suite.expect(table["teh"] == "the" && table["recieve"] == "receive" && table["definately"] == "definitely"
                        && table["seperate"] == "separate" && table["tommorow"] == "tomorrow" && table["reciept"] == "receipt"
                        && table["untill"] == "until" && table["finishs"] == "finishes",
                     "\(name): teh, recieve, definately, seperate, tommorow, reciept, untill and finishs are in the table")
        suite.expect(table["dont"] == "don't" && table["youre"] == "you're" && table["oclock"] == "o'clock" && table["arent"] == "aren't",
                     "\(name): the supplement's contractions are in the table and win over the generated entries")
        // Real words and ambiguous guesses never are.
        suite.expect(["cant", "wont", "form", "its", "lets", "were", "well", "hell", "ill", "alot", "the", "receive"].allSatisfy { table[$0] == nil },
                     "\(name): real words and multi-candidate entries stay out of the table")

        // The shipped file, read as the filter wrote it.
        let folder = URL(fileURLWithPath: "Resources/Writer", isDirectory: true)
        let generated = (try? String(contentsOf: folder.appendingPathComponent("typo-corrections.tsv"), encoding: .utf8)) ?? ""
        let extra = (try? String(contentsOf: folder.appendingPathComponent("typo-corrections-extra.tsv"), encoding: .utf8)) ?? ""
        let pairs = parseTSV(generated) + parseTSV(extra)
        suite.expect(pairs.count >= 50_000, "\(name): the data files read back (\(pairs.count) pairs)")
        let froms = pairs.map { $0.0 }
        suite.expect(Set(parseTSV(generated).map { $0.0 }).count == parseTSV(generated).count, "\(name): no misspelling is listed twice in the generated file")
        suite.expect(Set(pairs.map { $0.1 }).isDisjoint(with: Set(froms)), "\(name): no correction is itself a misspelling (no chains, no loops)")
        let invalid = pairs.filter { !($0.0 == $0.0.lowercased() && LuskoWriterDictionary.isValidWord($0.0)
                                        && LuskoWriterDictionary.isValidWord($0.1) && LuskoWriterDictionary.key($0.0) != LuskoWriterDictionary.key($0.1)) }
        suite.expect(invalid.isEmpty, "\(name): every entry is a lower-case word to a different valid word (\(invalid.prefix(3)))")

        // The licence trail ships beside the data.
        let header = generated.split(separator: "\n").prefix(6).joined(separator: "\n")
        let notice = (try? String(contentsOf: folder.appendingPathComponent("typo-corrections-NOTICE.txt"), encoding: .utf8)) ?? ""
        suite.expect(header.contains("MIT") && header.contains("6b8efd7d5053b68013e0193357a79011aa648ce2") && header.contains("no list of real misspellings"),
                     "\(name): the table's header carries its source commit and licence")
        suite.expect(notice.contains("MIT License") && notice.contains("6b8efd7d5053b68013e0193357a79011aa648ce2")
                        && notice.contains("CC BY 3.0") && notice.contains("SCOWL") && notice.contains("no codespell data is used"),
                     "\(name): the notice names the source, its licences and that no Wikipedia or codespell data is used")

        // A key the macOS word list knows is a real word and must not be here, except the ones the keep list names.
        let keep = Set(((try? String(contentsOfFile: "Tools/lusko-writer-typos-keep.txt", encoding: .utf8)) ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") })
        let systemWords = Set(((try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)) ?? "").split(separator: "\n").map { $0.lowercased() })
        suite.expect(systemWords.count > 100_000, "\(name): precondition: the system word list is there")
        let realWords = parseTSV(generated).map { $0.0 }.filter { systemWords.contains($0) && !keep.contains($0) }
        suite.expect(realWords.isEmpty, "\(name): no misspelling is a word in /usr/share/dict/words outside the keep list (\(realWords.prefix(5)))")

        // The real system checker, on a spread of the table (every 20th entry) and on every supplement entry: each misspelling
        // is flagged and each correction is a word, in US and UK. A table entry that is a real word would silently rewrite
        // correct text.
        let real = LuskoWriterSystemSpellChecker()
        // Typos the macOS list accepts: only a forced entry can fix them, so the "flagged" rule below cannot hold for them.
        let acceptedBySystem: Set<String> = ["whaat"]
        suite.expect(acceptedBySystem.allSatisfy { real.isCorrect($0, dialect: .enUS) && table[$0] != nil },
                     "\(name): each system-accepted typo really is accepted by NSSpellChecker and is in the table")
        var sample = pairs.enumerated().filter { $0.offset % 20 == 0 }.map { $0.element } + parseTSV(extra).filter { !acceptedBySystem.contains($0.0) }
        sample += ["teh", "recieve", "definately", "seperate", "tommorow", "reciept", "untill", "finishs"].map { ($0, table[$0] ?? "") }
        let notFlagged = sample.map { $0.0 }.filter { real.isCorrect($0, dialect: .enUS) && real.isCorrect($0, dialect: .enGB) }
        suite.expect(notFlagged.isEmpty, "\(name): NSSpellChecker flags every sampled misspelling (not flagged: \(notFlagged.prefix(5)))")
        // Abbreviations whose verdict depends on the Mac: US English refuses "approx", and only a loaded British dictionary takes it.
        let abbreviations: Set<String> = ["approx"]
        suite.expect(abbreviations.isSubset(of: Set(pairs.map { $0.1 })), "\(name): each excused abbreviation is still a correction in the table")
        let badTargets = sample.map { $0.1 }.filter {
            !abbreviations.contains($0) && !real.isCorrect($0, dialect: .enUS) && !real.isCorrect($0, dialect: .enGB)
        }
        if TestSuite.isCI && !badTargets.isEmpty {
            // The runner's system dictionary lacks words ours has; the table is still checked against /usr/share/dict above.
            suite.skip("\(name): NSSpellChecker accepts every sampled correction, not on the CI runner whose dictionary refused \(Set(badTargets).sorted())")
        } else {
            suite.expect(badTargets.isEmpty, "\(name): NSSpellChecker accepts every sampled correction (refused: \(badTargets.prefix(5)))")
        }
        suite.expect(LuskoWriterBuiltInCorrections.lookup("TEH") == "the" && LuskoWriterBuiltInCorrections.lookup("Recieve") == "receive"
                        && LuskoWriterBuiltInCorrections.lookup("hello") == nil, "\(name): the lookup is exact and ignores case")

        // parse(): the loader refuses what the filter would never write.
        let crafted = "# comment\nteh\tthe\nTEH\tthe\nbad word\tx\nself\tself\none\ttwo\ttwo\nchain\tstep\nstep\tend\nok\tfine\nnotab\n"
        let parsed = LuskoWriterBuiltInCorrections.parse(crafted)
        suite.expect(parsed == ["teh": "the", "step": "end", "ok": "fine"],
                     "\(name): parse keeps valid lower-case pairs and drops comments, upper case, spaces, self-maps, three columns and chains (got \(parsed))")

        // load(): the first directory that has the generated file wins, and the supplement beats it.
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("a", isDirectory: true), second = dir.appendingPathComponent("b", isDirectory: true)
        for d in [first, second] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try? "teh\tthe\nfoo\tbar\n".write(to: first.appendingPathComponent("typo-corrections.tsv"), atomically: true, encoding: .utf8)
        try? "foo\tbaz\n".write(to: first.appendingPathComponent("typo-corrections-extra.tsv"), atomically: true, encoding: .utf8)
        try? "other\tthing\n".write(to: second.appendingPathComponent("typo-corrections.tsv"), atomically: true, encoding: .utf8)
        let missing = dir.appendingPathComponent("missing", isDirectory: true)
        suite.expect(LuskoWriterBuiltInCorrections.load(directories: [missing, first, second]) == ["teh": "the", "foo": "baz"],
                     "\(name): the first folder with the file wins and the supplement beats the generated entry")
        suite.expect(LuskoWriterBuiltInCorrections.load(directories: [missing]).isEmpty, "\(name): no file means an empty table, not a crash")
        let dirs = LuskoWriterBuiltInCorrections.searchDirectories(environment: ["LUSKO_WRITER_TYPOS_DIR": "/tmp/x"],
                                                                   bundleResources: URL(fileURLWithPath: "/App/Contents/Resources"), workingDirectory: "/repo")
        suite.expect(dirs.map { $0.path } == ["/tmp/x", "/App/Contents/Resources/Writer", "/repo/Resources/Writer"],
                     "\(name): folders are searched override, bundle, working directory (got \(dirs.map { $0.path }))")
    }

    // MARK: precedence

    private static func forcedPrecedence(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testForcedPrecedence"
        var d = LuskoWriterDictionary()
        suite.expect(d.forcedCorrection(for: "teh") == "the" && d.forcedCorrection(for: "Teh") == "The" && d.forcedCorrection(for: "TEH") == "THE",
                     "\(name): the built-in table applies by default and carries the case")
        suite.expect(d.forcedCorrection(for: "finishs") == "finishes" && d.forcedCorrection(for: "hello") == nil, "\(name): `finishs` is in the table with its one correction; other words have none")

        var own = LuskoWriterDictionary()
        suite.expect(own.addForced(from: "teh", to: "tea") && own.forcedCorrection(for: "teh") == "tea",
                     "\(name): the person's own correction beats the built-in one")

        var kept = LuskoWriterDictionary()
        kept.add("teh")
        suite.expect(kept.forcedCorrection(for: "teh") == nil && kept.forcedCorrection(for: "Teh") == nil,
                     "\(name): a word in the dictionary is never rewritten, even one the table knows")

        var off = LuskoWriterDictionary()
        off.setBuiltInEnabled(false)
        suite.expect(off.forcedCorrection(for: "teh") == nil, "\(name): the switch turns the whole table off")
        suite.expect(off.addForced(from: "gonna", to: "going") && off.forcedCorrection(for: "gonna") == "going",
                     "\(name): the person's own corrections still work with the table off")

        off.add("Frobnicate")
        let back = off.encoded().map(LuskoWriterDictionary.decode)
        suite.expect(back == off && back?.builtInEnabled == false, "\(name): the switch survives a save and a load")
        let legacy = Data("{\"words\":[\"ok\"],\"forced\":{\"gonna\":\"going\"}}".utf8)
        let loaded = LuskoWriterDictionary.decode(legacy)
        suite.expect(loaded.builtInEnabled && loaded.words == ["ok"] && loaded.forcedCorrection(for: "teh") == "the",
                     "\(name): a file written before the switch existed keeps the table on")
    }

    // MARK: forced corrections need no model

    private static func forcedAppliesWithoutModel(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testForcedAppliesWithoutModel"
        let spell = severalGuesses()

        // Pipeline (Manual, Return and T2 all end here): several guesses, no engine.
        let on = LuskoWriterPipeline.run("We think teh plan works.", options: rulesOnly(), spell: spell, engine: nil)
        suite.expect(on.text == "We think the plan works." && on.edits.count == 1, "\(name): `teh` is fixed with no model although the checker has three guesses (got \(on.text))")
        let off = LuskoWriterPipeline.run("We think teh plan works.", options: rulesOnly(builtIn: false), spell: spell, engine: nil)
        suite.expect(off.text == "We think the plan works.", "\(name): with the table off and no model, the one guess that clearly beats the other two (a swap of two letters) is still written (got \(off.text))")
        let cased = LuskoWriterPipeline.run("Teh plan works.", options: rulesOnly(), spell: spell, engine: nil)
        suite.expect(cased.text == "The plan works.", "\(name): the capital is carried (got \(cased.text))")
        let finishes = LuskoWriterPipeline.run("We think the cat finishs it.", options: rulesOnly(), spell: spell, engine: nil)
        suite.expect(finishes.text == "We think the cat finishes it.", "\(name): `finishs`, whose first checker guess is wrong, takes the table's `finishes` (got \(finishes.text))")
        let contraction = LuskoWriterPipeline.run("We dont know.", options: rulesOnly(), spell: FakeSpell(flagged: [], table: [:]), engine: nil)
        suite.expect(contraction.text == "We don't know.", "\(name): a forced contraction passes the guards and needs no flag from the checker (got \(contraction.text))")

        // Automatic: the word boundary.
        var auto = rulesOnly()
        auto.dictionary.setBuiltInEnabled(true)
        if case .apply(let fix) = LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: auto) {
            suite.expect(fix.fixedLine == "the ", "\(name): Automatic fixes `teh ` at once (got \(fix.fixedLine))")
        } else {
            suite.expect(false, "\(name): Automatic did not apply `teh ` with three guesses and the table on")
        }
        var autoOff = rulesOnly(builtIn: false)
        autoOff.dictionary.setBuiltInEnabled(false)
        if case .ask = LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: autoOff) {
            suite.expect(true, "")
        } else {
            suite.expect(false, "\(name): with the table off, three guesses are a question for the model")
        }

        // The real macOS checker, rules only, all four of the plan's typos at once.
        let long = "We recieve teh message and definately plan to arrive tommorow, so please keep the whole afternoon free for it."
        let real = LuskoWriterPipeline.run(long, options: rulesOnly(), spell: LuskoWriterSystemSpellChecker(), engine: nil)
        suite.expect(real.text == "We receive the message and definitely plan to arrive tomorrow, so please keep the whole afternoon free for it.",
                     "\(name): the real checker, no model, all four of the plan's typos: \(real.text)")
        let crowded = LuskoWriterPipeline.run("We recieve teh message definately tommorow.", options: rulesOnly(), spell: LuskoWriterSystemSpellChecker(), engine: nil)
        suite.expect(crowded.text == "We receive the message definitely tomorrow." && crowded.rejected.isEmpty,
                     "\(name): four table typos in six words all land: the edit budget G2 is for model rewrites, not the typo table (guard audit D3): \(crowded.text)")

        // Manual, through the controller over a scripted field.
        let field = LuskoWriterManualTests.FakeField("We think teh plan works.", selection: NSRange(location: 0, length: 24))
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        let ax = LuskoWriterAX(backend: field, clock: { clock.now })
        let adapter = LuskoWriterAXManualField(ax: ax, book: book, bundleID: { "com.apple.TextEdit" }, frontmost: { 4242 })
        var env = LuskoWriterManualEnvironment(settings: LuskoWriterSettings(), spell: spell, engine: nil)
        env.now = { clock.now }
        let outcome = LuskoWriterManualController(field: adapter, paste: nil, env: env).run(bundleID: "com.apple.TextEdit", pid: 4242, started: clock.now)
        suite.expect(outcome.isFixed && field.text as String == "We think the plan works.", "\(name): Manual fixes it too (\(outcome), \(field.text))")
    }

    private final class Clock { var now: TimeInterval = 100 }

    // MARK: a dictionary word is never edited (acceptance 1)

    private static func dictionaryWordNeverEdited(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testDictionaryWordNeverEdited"
        let real = LuskoWriterSystemSpellChecker()
        suite.expect(!real.misspelledRanges(in: "zorbnick", dialect: .enUS).isEmpty, "\(name): precondition: the system checker flags the made-up word")
        var withWord = rulesOnly()
        withWord.dictionary.add("Zorbnick")
        withWord.dictionary.add("recieve")
        for text in ["We like zorbnick a lot.", "We like ZORBNICK a lot.", "We like Zorbnick a lot.", "We recieve it."] {
            let result = LuskoWriterPipeline.run(text, options: withWord, spell: real, engine: nil)
            suite.expect(result.text == text && result.edits.isEmpty, "\(name): `\(text)` is left exactly as typed (got \(result.text))")
        }
        // The same word without the dictionary entry IS touched, so the check above can fail.
        let without = LuskoWriterPipeline.run("We recieve it.", options: rulesOnly(), spell: real, engine: nil)
        suite.expect(without.text == "We receive it.", "\(name): without the entry the same text is fixed (got \(without.text))")

        // Automatic and Manual honour it too.
        suite.expect(LuskoWriterAutomatic.plan(line: "recieve ", spell: real, options: withWord) == .nothing,
                     "\(name): Automatic leaves a dictionary word alone")
        let field = LuskoWriterManualTests.FakeField("We recieve it.", selection: NSRange(location: 0, length: 14))
        let clock = Clock()
        let adapter = LuskoWriterAXManualField(ax: LuskoWriterAX(backend: field, clock: { clock.now }),
                                               book: LuskoWriterCapabilityBook(clock: { clock.now }),
                                               bundleID: { "com.apple.TextEdit" }, frontmost: { 4242 })
        var env = LuskoWriterManualEnvironment(settings: LuskoWriterSettings(), spell: real, engine: nil)
        env.dictionary = withWord.dictionary
        env.now = { clock.now }
        let outcome = LuskoWriterManualController(field: adapter, paste: nil, env: env).run(bundleID: "com.apple.TextEdit", pid: 4242, started: clock.now)
        suite.expect(field.text as String == "We recieve it.", "\(name): Manual leaves it alone (\(outcome), \(field.text))")
    }

    // MARK: the store

    private static func dictionaryStore(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testDictionaryStore"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = LuskoWriterDictionaryStore.fileURL(container: dir)
        suite.expect(url.path.hasSuffix("/writer/dictionary.json"), "\(name): the file lives in writer/dictionary.json")

        let store = LuskoWriterDictionaryStore(url: url)
        var changes = 0
        store.onChange = { changes += 1 }
        suite.expect(store.snapshot == LuskoWriterDictionary() && store.revision == 0, "\(name): a missing file is an empty dictionary")
        suite.expect(store.add("Frobnicate") && store.addForced(from: "gonna", to: "going") && store.setBuiltIn(false),
                     "\(name): three edits are accepted")
        suite.expect(changes == 3 && store.revision == 3, "\(name): each accepted edit is reported once (changes \(changes), revision \(store.revision))")
        suite.expect(!store.add("frobnicate") && !store.add("two words") && !store.setBuiltIn(false) && changes == 3,
                     "\(name): a repeat, an invalid word and a no-op switch change nothing and report nothing")

        let again = LuskoWriterDictionaryStore(url: url)
        suite.expect(again.snapshot.words == ["Frobnicate"] && again.snapshot.forcedCorrection(for: "gonna") == "going"
                        && !again.snapshot.builtInEnabled, "\(name): a new store reads what was saved")
        suite.expect(store.remove("FROBNICATE") && store.removeForced(from: "gonna") && !store.removeForced(from: "gonna"),
                     "\(name): removing is case-insensitive and removing twice is a no-op")

        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let dirAttributes = (try? FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)) ?? [:]
        suite.expect((attributes[.posixPermissions] as? Int) == 0o600 && (dirAttributes[.posixPermissions] as? Int) == 0o700,
                     "\(name): the file is private (0600) in a private folder (0700)")

        // An edit made by something else is picked up by reload().
        let outside = LuskoWriterDictionaryStore(url: url)
        _ = outside.add("Quuxlet")
        store.reload()
        suite.expect(store.snapshot.contains("quuxlet") && changes >= 4, "\(name): reload() sees an edit made elsewhere and reports it")

        // A save that fails puts the old dictionary back and says so.
        let blocker = dir.appendingPathComponent("blocker")
        FileManager.default.createFile(atPath: blocker.path, contents: Data("x".utf8))
        let broken = LuskoWriterDictionaryStore(url: LuskoWriterDictionaryStore.fileURL(container: blocker))
        suite.expect(!broken.add("Frobnicate") && !broken.snapshot.contains("frobnicate") && broken.revision == 0,
                     "\(name): a failed save is reported and leaves the dictionary as it was")

        // A hand-edited or damaged file goes through the validators.
        let hostile = dir.appendingPathComponent("hostile", isDirectory: true)
        let hostileURL = LuskoWriterDictionaryStore.fileURL(container: hostile)
        try? FileManager.default.createDirectory(at: hostileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("{\"words\":[\"ok\",\"bad word\"],\"forced\":{\"a\":\"b\",\"b\":\"a\"},\"builtIn\":false}".utf8).write(to: hostileURL)
        let loaded = LuskoWriterDictionaryStore(url: hostileURL).snapshot
        suite.expect(loaded.words == ["ok"] && loaded.forcedPairs.count == 1 && !loaded.builtInEnabled, "\(name): a damaged file cannot smuggle in a bad entry")
        try? Data("not json".utf8).write(to: hostileURL)
        suite.expect(LuskoWriterDictionaryStore(url: hostileURL).snapshot == LuskoWriterDictionary(), "\(name): garbage is an empty dictionary")
    }

    // MARK: the offer

    private static func dictionaryOffer(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testDictionaryOffer"
        let empty = LuskoWriterDictionary()
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["Teh"], ignoredBefore: [], ignoredAfter: ["teh"], dictionary: empty) == "Teh",
                     "\(name): the word that just joined the ignore list is offered, as typed")
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["teh"], ignoredBefore: ["teh"], ignoredAfter: ["teh"], dictionary: empty) == nil,
                     "\(name): a word that was already on the list is not offered again")
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["teh"], ignoredBefore: [], ignoredAfter: [], dictionary: empty) == nil,
                     "\(name): nothing is offered after a first revert")
        var has = LuskoWriterDictionary()
        has.add("teh")
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["teh"], ignoredBefore: [], ignoredAfter: ["teh"], dictionary: has) == nil,
                     "\(name): a word already in the dictionary is not offered")
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["x y", "ok"], ignoredBefore: [], ignoredAfter: ["x y", "ok"], dictionary: empty) == "ok",
                     "\(name): a word the dictionary cannot hold is skipped for the next one")
        suite.expect(LuskoWriterDictionaryOffer.candidates(changedWords: ["teh", "Teh", "recieve", "two words", "its"], dictionary: has) == ["recieve", "its"],
                     "\(name): the panel offers each changeable word once, never one already stored or invalid")
        suite.expect(LuskoWriterDictionaryOffer.candidates(changedWords: ["recieve", "Recieve", "RECIEVE", "its"], dictionary: empty) == ["recieve", "its"],
                     "\(name): the same word typed in three cases is offered once")
        suite.expect(LuskoWriterDictionaryOffer.candidates(changedWords: [], dictionary: empty).isEmpty, "\(name): no changed words, no choices")
    }

    // MARK: Apps table

    private static func appStatusAndRows(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testAppStatusAndRows"
        var cap = LuskoWriterCapability()
        suite.expect(LuskoWriterAppStatus.status(for: cap) == LuskoWriterAppStatus(badge: nil, autoSwitchReason: nil), "\(name): an app Strike has learned nothing about has no badge")
        cap.axWrite = .yes
        suite.expect(LuskoWriterAppStatus.status(for: cap).badge == .ax && LuskoWriterCapabilityBadge.ax.title == "AX", "\(name): a verified AX write is AX")
        cap.axWrite = .no; cap.axRead = .yes
        suite.expect(LuskoWriterAppStatus.status(for: cap).badge == .keys && LuskoWriterCapabilityBadge.keys.title == "Keys", "\(name): readable but not writable is Keys")
        var keysOnly = LuskoWriterCapability()
        keysOnly.keysVerified = 2
        suite.expect(LuskoWriterAppStatus.status(for: keysOnly).badge == .keys, "\(name): verified keystroke writes are Keys")
        cap.downgradeReason = "3 failed fixes in 10 minutes: the edit did not read back as written (3x)"
        let switched = LuskoWriterAppStatus.status(for: cap)
        suite.expect(switched.badge == .paste && LuskoWriterCapabilityBadge.paste.title == "Paste" && switched.isAutoSwitched
                        && switched.autoSwitchReason == "Manual (auto-switched): 3 failed fixes in 10 minutes: the edit did not read back as written (3x)",
                     "\(name): a downgraded app is Paste with the reason spelled out (\(switched))")

        // Three failures in ten minutes switch the app, the book lists it, and Reset clears it.
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        for _ in 0..<3 { book.recordFailure("com.example.Slow", .axTimeout) }
        book.recordFailure("com.example.Fine", .axTimeout)
        book.recordAXRead("com.example.Other", works: true)
        suite.expect(book.downgradedBundleIDs == ["com.example.Slow"], "\(name): the book lists only the app it switched")
        let rows = LuskoWriterAppRules.rows(userRules: [:], ownBundleID: "cloud.noet.lusko", autoSwitched: book.downgradedBundleIDs, globalDefault: .automatic)
        suite.expect(rows.last?.pattern == "com.example.Slow" && rows.last?.origin == .autoSwitched,
                     "\(name): the Apps table gets a row for it, after the others")
        let covered = LuskoWriterAppRules.rows(userRules: ["com.example.Slow": .sentenceEnd], ownBundleID: "cloud.noet.lusko",
                                               autoSwitched: ["com.example.Slow", "com.apple.TextEdit*", "com.1password.1password"], globalDefault: .automatic)
        suite.expect(covered.filter { $0.pattern == "com.example.Slow" }.count == 1 && covered.last?.origin == .custom,
                     "\(name): an app that already has a row does not get a second one")
        suite.expect(!covered.contains { $0.pattern == "com.apple.TextEdit*" || ($0.pattern == "com.1password.1password" && $0.origin == .autoSwitched) },
                     "\(name): prefixes and password managers never get an auto-switched row")
        book.reset("com.example.Slow")
        suite.expect(book.downgradedBundleIDs.isEmpty, "\(name): Reset lifts the switch")
        // Picking a mode on an auto-switched app lifts the downgrade (it sits on top of the person's rule); a healthy app is untouched.
        for _ in 0..<3 { book.recordFailure("com.example.Pick", .axTimeout) }
        suite.expect(book.downgradedBundleIDs == ["com.example.Pick"], "\(name): a second app is switched")
        suite.expect(book.liftDowngrade("com.example.Pick") && book.downgradedBundleIDs.isEmpty, "\(name): picking a mode lifts the switch")
        for _ in 0..<3 { book.recordFailure("com.example.Pick", .axTimeout) }
        suite.expect(book.downgradedBundleIDs.isEmpty, "\(name): and it stays lifted for the session")
        suite.expect(!book.liftDowngrade("com.example.Fine"), "\(name): an app that was never switched has nothing to lift")
        suite.expect(LuskoWriterAppRules.rows(userRules: [:], ownBundleID: "cloud.noet.lusko").allSatisfy { $0.origin != .autoSwitched },
                     "\(name): with nothing switched the table is what it was")
    }

    // MARK: the panel

    private static func panelInput(app: String? = "com.apple.Notes", name: String? = "Notes",
                                   mode: LuskoWriterMode = .automatic, source: LuskoWriterModeSource = .globalDefault) -> LuskoWriterPanelModel.Input {
        var input = LuskoWriterPanelModel.Input()
        if let app {
            input.appBundleID = app
            input.appName = name
            input.resolution = LuskoWriterResolution(mode: mode, source: source)
        }
        input.timeText = { _ in "3:42 PM" }
        return input
    }

    private static func panelModel(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testPanelModel"
        let on = LuskoWriterPanelModel.make(panelInput())
        suite.expect(on.tone == .on && on.headline == "Strike is on" && on.detail == "Automatic in Notes" && on.pauseTitle == "Pause 1 h" && !on.isPaused,
                     "\(name): on, with the app and its mode (\(on.headline) / \(on.detail ?? "nil"))")
        suite.expect(on.modeChoices == [.automatic, .sentenceEnd, .manual, .off], "\(name): the quick switch offers the four ordinary modes")

        var paused = panelInput()
        paused.paused = true
        paused.pausedUntil = Date(timeIntervalSince1970: 0)
        let p = LuskoWriterPanelModel.make(paused)
        suite.expect(p.tone == .paused && p.headline == "Paused until 3:42 PM" && p.pauseTitle == "Resume" && p.isPaused, "\(name): paused says until when and offers Resume (\(p.headline))")

        var off = panelInput()
        off.enabled = false
        off.lastFix = LuskoWriterLastFix(before: "We think teh plan works.", line: "We think the plan works.", changedWords: ["teh"], bundleID: "com.apple.Notes")
        let o = LuskoWriterPanelModel.make(off)
        suite.expect(o.tone == .off && o.headline == "Strike is off" && o.modeChoices.isEmpty && o.lastFix == nil, "\(name): off shows no switch and no last fix")

        var access = panelInput()
        access.accessibilityGranted = false
        let a = LuskoWriterPanelModel.make(access)
        suite.expect(a.tone == .needsAccess && a.headline == "Strike needs Accessibility", "\(name): without Accessibility it says so")

        let locked = LuskoWriterPanelModel.make(panelInput(app: "com.1password.1password", name: "1Password", mode: .off, source: .lockedPasswordManager))
        suite.expect(locked.detail == "Always off in 1Password" && locked.modeChoices.isEmpty, "\(name): a password manager is always off and has no switch (\(locked.detail ?? "nil"))")
        let terminal = LuskoWriterPanelModel.make(panelInput(app: "com.apple.Terminal", name: "Terminal", mode: .off, source: .shippedDefault))
        suite.expect(terminal.modeChoices == [.off, .endingOnly], "\(name): a terminal may only be Off or Ending only")
        let secure = LuskoWriterPanelModel.make(panelInput(mode: .off, source: .secureInput))
        suite.expect(secure.detail == "Off while a password field is active" && secure.modeChoices.isEmpty, "\(name): a secure field says so")
        let downgraded = LuskoWriterPanelModel.make(panelInput(mode: .manual, source: .autoDowngrade))
        suite.expect(downgraded.detail == "Manual in Notes (switched automatically)" && downgraded.modeChoices.isEmpty && downgraded.modeNote != nil,
                     "\(name): an auto-switched app says why and points to Strike's settings (\(downgraded.detail ?? "nil"))")
        let none = LuskoWriterPanelModel.make(panelInput(app: nil))
        suite.expect(none.detail == "Switch to an app to see how Strike behaves there." && none.modeChoices.isEmpty, "\(name): before any app, a hint")

        // The last fix: undo only while it is allowed, dictionary choices only for words not yet stored.
        var fixed = panelInput()
        fixed.lastFix = LuskoWriterLastFix(before: "We think teh plan works.", line: "We think the plan works.", changedWords: ["teh", "recieve"], bundleID: "com.apple.Notes")
        fixed.undoAvailable = true
        fixed.dictionary.add("recieve")
        let f = LuskoWriterPanelModel.make(fixed)
        suite.expect(f.lastFix == LuskoWriterPanelModel.LastFixCard(title: "Fixed: We think the plan works.", before: "We think teh plan works.", after: "We think the plan works.", canUndo: true, addWords: ["teh"], kind: "Spelling"),
                     "\(name): the last fix shows its line, Undo, and the one word still to add (\(String(describing: f.lastFix)))")
        fixed.undoAvailable = false
        // A fix above the last sentence: the note names the sentence that changed, not the untouched tail.
        var earlier = panelInput()
        earlier.lastFix = LuskoWriterLastFix(before: "She have three apple. I recieved your letter yesterday. Its to late for the bus.",
                                             line: "She have three apple. I received your letter yesterday. Its to late for the bus.",
                                             changedWords: ["recieved"], bundleID: "com.apple.TextEdit")
        let card = LuskoWriterPanelModel.make(earlier).lastFix
        suite.expect(card?.title == "Fixed: I received your letter yesterday." && card?.before == "I recieved your letter yesterday."
                        && card?.after == "I received your letter yesterday.",
                     "\(name): a fix in an earlier sentence is announced with that sentence (\(String(describing: card)))")
        let long = "We recieve the parcel before noon on most days of the week, and after that nobody is at the desk until Monday"
        suite.expect(LuskoWriterStrings.hudFixed(long.replacingOccurrences(of: "recieve", with: "receive"), from: long)
                        == "Fixed: We receive the parcel before noon on most days of the week,\u{2026}",
                     "\(name): a change early in a long sentence stays in the excerpt")
        suite.expect(LuskoWriterStrings.hudFixed("Is it done?", from: "is it done") == "Fixed: Is it done?",
                     "\(name): a single sentence reads as before")
        suite.expect(LuskoWriterPanelModel.make(fixed).lastFix?.canUndo == false, "\(name): Undo goes away when the rules say so")

        var engine = panelInput()
        suite.expect(LuskoWriterPanelModel.make(engine).engineLine == "Rules only. Download the language model in Lusko settings, AI Models, to make fixes smarter.", "\(name): no helper, rules only")
        engine.helperPresent = true
        suite.expect(LuskoWriterPanelModel.make(engine).engineLine == "Rules only until the language model is downloaded.", "\(name): helper but no model")
        engine.modelReady = true
        suite.expect(LuskoWriterPanelModel.make(engine).engineLine == "Language model ready", "\(name): model ready, not loaded")
        engine.engineLoaded = true
        suite.expect(LuskoWriterPanelModel.make(engine).engineLine == "Language model loaded", "\(name): model loaded")
    }

    // MARK: undo: the panel's window and the AX element

    private static func panelUndoRules(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testPanelUndoRules"
        func record(at: TimeInterval = 100, words: [String] = ["teh"], element: Int? = nil) -> LuskoWriterUndoRecord {
            LuskoWriterUndoRecord(pid: 7, bundleID: "com.apple.Notes", method: .keyPlan, before: "teh ", after: "the ", anchor: 4,
                                  at: at, changedWords: words, elementID: element)
        }
        var book = LuskoWriterUndoBook()
        book.store(record())
        suite.expect(book.canUndoFromPanel(now: 130, pid: 7) && !book.shouldIntercept(now: 130, pid: 7),
                     "\(name): 30 s after a fix the panel may undo it and Cmd-Z may not")
        suite.expect(book.canUndoFromPanel(now: 160, pid: 7) && !book.canUndoFromPanel(now: 160.5, pid: 7),
                     "\(name): the panel's window is 60 s")
        suite.expect(!book.canUndoFromPanel(now: 130, pid: 8), "\(name): another app in front: no undo")
        book.noteKey()
        suite.expect(!book.canUndoFromPanel(now: 105, pid: 7), "\(name): a key or click since the fix ends it")

        var panel = LuskoWriterUndoBook()
        panel.store(record())
        suite.expect(panel.takeForPanel(now: 130, pid: 7)?.before == "teh " && panel.record == nil, "\(name): the panel takes the record once")
        panel.store(record())
        _ = panel.takeForPanel(now: 130, pid: 7)
        suite.expect(panel.ignoredWords.isEmpty, "\(name): two reverts from the panel do not suppress a word")
        panel.store(record())
        _ = panel.takeForPanel(now: 130, pid: 7)
        suite.expect(panel.ignoredWords == ["teh"], "\(name): the third revert of a word, from the panel, puts it on the ignore list")
        panel.store(record())
        suite.expect(panel.takeForPanel(now: 161, pid: 7) == nil && panel.record != nil, "\(name): too late: nothing is taken")

        // The AX element (§5.5).
        suite.expect(LuskoWriterUndoBook.elementMatches(record: 41, current: 41), "\(name): the same element may be undone")
        suite.expect(!LuskoWriterUndoBook.elementMatches(record: 41, current: 42), "\(name): another element is refused")
        suite.expect(!LuskoWriterUndoBook.elementMatches(record: 41, current: nil), "\(name): an element that cannot be read is refused")
        suite.expect(LuskoWriterUndoBook.elementMatches(record: nil, current: 42) && LuskoWriterUndoBook.elementMatches(record: nil, current: nil),
                     "\(name): a record with no element id imposes nothing")

        // The identity comes from the AX layer: equal for the same element, different for another, and it asks nothing forbidden.
        let field = LuskoWriterManualTests.FakeField("hello")
        let ax = LuskoWriterAX(backend: field)
        let first = ax.focusedElementID(pid: 7, budget: 0.5)
        let second = ax.focusedElementID(pid: 7, budget: 0.5)
        suite.expect(first != nil && first == second, "\(name): the same focused element has the same id")
        let other = LuskoWriterManualTests.FakeField("hello")
        suite.expect(first != LuskoWriterAX(backend: other).focusedElementID(pid: 7, budget: 0.5), "\(name): another element has another id")
        field.hasFocus = false
        suite.expect(ax.focusedElementID(pid: 7, budget: 0.5) == nil, "\(name): no focused element, no id")
        suite.expect(field.roleRequests == 0 && ax.refusedRequests == 0, "\(name): asking which element has focus names no role attribute")
    }

    // MARK: the unload setting

    private static func unloadSetting(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testUnloadSetting"
        let suiteName = "vorss.tests.lusko-writer.panel.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): no defaults suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        suite.expect(LuskoWriterSettings.load(from: defaults).unloadAfter == 900, "\(name): the default is 15 minutes")
        defaults.set(300, forKey: "mixer.writer.unloadAfterSeconds")
        suite.expect(LuskoWriterSettings.load(from: defaults).unloadAfter == 300, "\(name): a picker value is honoured")
        defaults.set(0, forKey: "mixer.writer.unloadAfterSeconds")
        suite.expect(LuskoWriterSettings.load(from: defaults).unloadAfter == nil, "\(name): 0 keeps the model loaded")
        defaults.set(7, forKey: "mixer.writer.unloadAfterSeconds")
        suite.expect(LuskoWriterSettings.load(from: defaults).unloadAfter == 900, "\(name): a value the picker never offers falls back to the default (15 minutes)")
        defaults.set("soon", forKey: "mixer.writer.unloadAfterSeconds")
        suite.expect(LuskoWriterSettings.load(from: defaults).unloadAfter == 900, "\(name): a wrong type falls back to the default")
        suite.expect(LuskoWriterDefaults.unloadChoices == [60, 120, 300, 600, 900, 0] && LuskoWriterDefaults.allKeys.contains("mixer.writer.unloadAfterSeconds"),
                     "\(name): the choices and the key are as designed")
        let engine = LuskoWriterEngineLifecycle(modelPresent: true, idleSeconds: nil)
        suite.expect(engine.idleSeconds == nil, "\(name): the lifecycle takes nil as never unload")
    }

    // MARK: privacy (§9)

    private static func privacyCanary(_ suite: TestSuite) {
        let name = "LuskoWriterPanelTests.testPrivacyCanary"
        let canary = "zq7canaryfx-4f1e9b"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Text goes through the pipeline, the capability learner and the dictionary store; then every file and every encoding
        // the pure layer can produce is searched for it.
        let line = "We recieve \(canary) and teh rest of it today, thanks a lot for waiting on this one."
        let result = LuskoWriterPipeline.run(line, options: rulesOnly(), spell: LuskoWriterSystemSpellChecker(), engine: nil)
        suite.expect(result.text.contains(canary) && result.text.contains("receive") && result.text.contains(" the rest"),
                     "\(name): the canary text was really processed and fixed around it (\(result.text))")
        let book = LuskoWriterCapabilityBook()
        for reason in [LuskoWriterFailureReason.axMismatch, .axTimeout, .axWriteRejected] { book.recordFailure("com.example.App", reason) }
        book.recordKeysVerified("com.example.App")
        let store = LuskoWriterDictionaryStore(url: LuskoWriterDictionaryStore.fileURL(container: dir))
        _ = store.add("Frobnicate")
        _ = store.addForced(from: "gonna", to: "going")

        var sinks = [String]()
        sinks.append(book.encoded().flatMap { String(data: $0, encoding: .utf8) } ?? "")
        sinks.append(store.snapshot.encoded().flatMap { String(data: $0, encoding: .utf8) } ?? "")
        sinks.append(LuskoWriterCapabilityBook.reasonText(book.capability(for: "com.example.App").failures))
        let files = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        for file in files { if let data = try? Data(contentsOf: file) { sinks.append(String(decoding: data, as: UTF8.self)) } }
        suite.expect(sinks.count >= 4 && sinks.allSatisfy { !$0.contains(canary) && !$0.contains("recieve") },
                     "\(name): no capability file, dictionary file or status text carries what was typed (\(sinks.count) sinks searched)")
        suite.expect(sinks.contains { $0.contains("frobnicate") || $0.contains("Frobnicate") },
                     "\(name): the dictionary file holds the person's own word, which is the one thing it is for")

        // The panel shows at most one line, cut to 60 characters, and only for as long as the fix is the last one.
        var input = LuskoWriterPanelModel.Input()
        input.lastFix = LuskoWriterLastFix(before: line, line: line, changedWords: ["recieve"], bundleID: "com.example.App")
        let title = LuskoWriterPanelModel.make(input).lastFix?.title ?? ""
        suite.expect(title.hasPrefix("Fixed: \u{2026}") && title.count <= "Fixed: ".count + 61 && !title.contains("We recieve"),
                     "\(name): the panel cuts the last fix to a readable tail (\(title.count) characters)")
        input.enabled = false
        suite.expect(LuskoWriterPanelModel.make(input).lastFix == nil, "\(name): and shows nothing when Strike is off")
    }
}
