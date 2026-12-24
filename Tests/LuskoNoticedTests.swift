// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: `./build.sh --test-suite=lusko-noticed`. The clock and calendar are fixed, the folder is a temporary
// one and the defaults are a throwaway suite, so nothing on this Mac is read or written.

import Carbon.HIToolbox
import Foundation

enum LuskoNoticedTests {
    static func run(_ suite: TestSuite) {
        eligibility(suite)
        excludedApps(suite)
        lines(suite)
        storedUnreadable(suite)
        thresholds(suite)
        notCounted(suite)
        answers(suite)
        making(suite)
        privacy(suite)
        noticingMoves(suite)
        moveRules(suite)
        ownMovesAndUndo(suite)
        announcing(suite)
        installing(suite)
        strings(suite)
    }

    // MARK: Fixtures

    private static let line = "Thanks for getting in touch"
    private static let day: TimeInterval = 24 * 3600

    private final class Fixture {
        var now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
        let folder: URL
        let defaults: UserDefaults
        let suiteName: String
        lazy var model = makeModel()

        init(typed: Bool = true, copied: Bool = true, master: Bool = true) {
            let name = "vorss.tests.noticed." + UUID().uuidString
            suiteName = name
            defaults = UserDefaults(suiteName: name)!
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName)
            defaults.set(master, forKey: LuskoNoticedDefaults.enabledKey)
            defaults.set(typed, forKey: LuskoNoticedDefaults.typedKey)
            defaults.set(copied, forKey: LuskoNoticedDefaults.copiedKey)
        }

        func makeModel() -> LuskoNoticedModel {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            return LuskoNoticedModel(store: LuskoNoticedStore(folder: folder), defaults: defaults, calendar: calendar,
                                     now: { [unowned self] in now })
        }

        @discardableResult
        func see(_ text: String, times: Int = 1, source: LuskoNoticedSource = .typed, app: String = "com.apple.mail",
                 secure: Bool = false) -> Bool {
            var made = false
            for _ in 0..<times where model.noticed(text, source: source, app: app, secureInput: secure) { made = true }
            return made
        }

        /// Four today, the fifth tomorrow.
        @discardableResult
        func suggest(_ text: String, source: LuskoNoticedSource = .typed) -> Bool {
            see(text, times: 4, source: source)
            now += LuskoNoticedTests.day
            return see(text, source: source)
        }

        /// Everything in the folder, as text.
        var onDisk: String {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.sorted().map { String(decoding: (try? Data(contentsOf: folder.appendingPathComponent($0))) ?? Data(),
                                               as: UTF8.self) }.joined(separator: "\n")
        }

        deinit {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: Which text

    private static func eligibility(_ suite: TestSuite) {
        let offered = [line, "  \(line)  ", "someone@example.com", "https://example.com/booking", "www.example.org",
                       "example.org/pricing", "1600 Pennsylvania Avenue NW, Washington, DC 20500"]
        for text in offered {
            suite.expect(LuskoNoticedRules.eligibleLine(text) != nil, "noticed: \(text) is worth offering")
        }
        let refused = [
            "short 1", String(repeating: "word ", count: 41), "two lines\nof text here", "Supercalifragilistic", "Tr0ub4dor&3xyz",
            "12345 67890", "4111 1111 1111 1111", "my card is 4111-1111-1111-1111", "call me on 555 123 4567",
            "Your code is 482913", "verification 482 913 for you", "482913 482914",
            "password = hunter2hunter", "use sk-abcdefghijklmnopqrstuvwx today",
            "https://example.com/reset?token=abcdef123456", "https://me:secretpw@example.com/x",
            "export HF_TOKEN=hf_AbCdEfGhIjKlMnOp", "DB_PASS=Winter-is-coming for staging",
        ]
        for text in refused {
            suite.expect(LuskoNoticedRules.eligibleLine(text) == nil, "noticed: \(text) is never offered")
        }
        suite.expect(LuskoNoticedRules.trigger(for: line, existing: []) == ";tfgi", "noticed: initials as the trigger")
        suite.expect(LuskoNoticedRules.trigger(for: "someone@example.com", existing: []) == ";email", "noticed: ;email")
        suite.expect(LuskoNoticedRules.trigger(for: line, existing: [TextSnippet(trigger: ";tfgi", replacement: "x")]) == ";tfgi2",
                     "noticed: a taken trigger is numbered")
    }

    private static func excludedApps(_ suite: TestSuite) {
        for app in ["com.1password.1password", "com.apple.keychainaccess", "com.apple.Terminal", "com.microsoft.rdc.macos",
                    "com.parallels.desktop.console", "cloud.noet.lusko", "com.example.added"] {
            suite.expect(LuskoNoticedRules.isExcluded(app, added: ["com.example.added"]), "noticed: \(app) is never looked at")
        }
        for app in ["com.termius-dmg.mac", "com.termius.mac", "com.raphaelamorim.rio", "dev.commandline.waveterm",
                    "com.lemonmojo.RoyalTSX.App", "com.vandyke.SecureCRT"] {
            suite.expect(LuskoNoticedRules.isExcluded(app, added: []), "noticed: the terminal \(app) is never looked at")
        }
        suite.expect(!LuskoNoticedRules.isExcluded("com.apple.mail", added: []), "noticed: Mail is looked at")
    }

    // MARK: Keys into lines

    private static func lines(_ suite: TestSuite) {
        func input(_ keyCode: Int, _ characters: String = "", command: Bool = false, option: Bool = false,
                   own: Bool = false, snippet: Bool = false) -> LuskoNoticedLine.Input {
            LuskoNoticedLine.input(keyCode: keyCode, characters: characters, command: command, control: false,
                                   option: option, own: own, snippetTyping: snippet)
        }
        suite.expect(input(kVK_ANSI_A, "a") == .text("a") && input(kVK_Return, "\r") == .end && input(kVK_Tab, "\t") == .end,
                     "noticed: letters type, Return and Tab end the line")
        suite.expect(input(kVK_LeftArrow, "\u{F702}") == .discard && input(kVK_ANSI_V, "v", command: true) == .discard
                     && input(kVK_Delete, option: true) == .discard && input(kVK_ANSI_A, "a", snippet: true) == .discard,
                     "noticed: arrows, shortcuts, word delete and snippet typing throw the line away")
        suite.expect(input(kVK_Tab, "\t", command: true) == .ignore && input(kVK_ANSI_A, "a", own: true) == .ignore
                     && input(kVK_F15, "\u{F712}") == .ignore,
                     "noticed: Command-Tab, Lusko's own keys and function keys change nothing")

        /// The finished lines after typing `steps` into one app.
        func finished(_ steps: [LuskoNoticedLine.Input], blockedAt: Int? = nil) -> [String] {
            var collector = LuskoNoticedLine()
            return steps.enumerated().compactMap { index, step in
                collector.take(step, app: "a", blocked: index == blockedAt)?.text
            }
        }
        suite.expect(finished([.text("helo"), .backspace, .text("lo there"), .end]) == ["hello there"],
                     "noticed: backspace edits the line")
        suite.expect(finished([.text("before "), .discard, .text("after"), .end]) == ["after"],
                     "noticed: what was thrown away is gone")
        suite.expect(finished([.text("abc"), .text("secret"), .text("def"), .end], blockedAt: 1) == ["def"],
                     "noticed: a key under secure input or in an excluded app keeps nothing")
        suite.expect(finished([.text(String(repeating: "x", count: 201)), .text("tail"), .end]).isEmpty,
                     "noticed: a line over 200 characters is dropped whole")
        var collector = LuskoNoticedLine()
        _ = collector.take(.text("typed in mail"), app: "com.apple.mail", blocked: false)
        let left = collector.finish()
        suite.expect(left?.text == "typed in mail" && left?.app == "com.apple.mail" && collector.buffer.isEmpty,
                     "noticed: leaving an app ends the line, credited to that app")

        // Focus can jump into a password field mid-line with no click, Tab or Return. Those keys are asked about too,
        // so a switch of app afterwards keeps nothing of them.
        var jumped = LuskoNoticedLine()
        for (typed, inPasswordField) in [("bob", false), ("hunter2", true)] {
            for letter in typed {
                let input = LuskoNoticedLine.Input.text(String(letter))
                _ = jumped.take(input, app: "a", blocked: input.asksAboutField && inPasswordField)
            }
        }
        suite.expect(jumped.finish() == nil, "noticed: nothing typed into a password field reached mid-line is kept")
    }

    // MARK: Privacy

    private static func storedUnreadable(_ suite: TestSuite) {
        let it = Fixture()
        it.see(line, times: 4)
        it.now += day
        let before = it.onDisk
        suite.expect(before.contains("counting") && it.model.ledger.counting.count == 1,
                     "noticed: the line is being counted on disk")
        suite.expect(!before.contains(line) && !before.contains("Thanks") && !before.contains("touch"),
                     "noticed: the typed text is not in the stored files before it is a suggestion")
        for name in ["ledger.json", "key"] {
            let mode = try? FileManager.default.attributesOfItem(atPath: it.folder.appendingPathComponent(name).path)[.posixPermissions]
            suite.expect((mode as? NSNumber)?.intValue == 0o600, "noticed: \(name) is readable only by its owner")
        }
        suite.expect(it.see(line), "noticed: the fifth time, on a second day, suggests")
        suite.expect(it.onDisk.contains(line), "noticed: a suggestion holds the text")
        suite.expect(it.makeModel().ledger.suggestions.map(\.offer) == [.snippet(text: line)],
                     "noticed: the suggestion survives a relaunch")
        it.model.never(it.model.ledger.suggestions[0].id)
        suite.expect(!it.onDisk.contains(line), "noticed: an answered suggestion leaves no text behind")
        it.model.forgetEverything()
        suite.expect(it.onDisk.isEmpty && it.model.ledger == LuskoNoticedLedger(), "noticed: forget everything")
    }

    // MARK: When it counts

    private static func thresholds(_ suite: TestSuite) {
        let oneDay = Fixture()
        suite.expect(!oneDay.see(line, times: 12) && oneDay.model.ledger.suggestions.isEmpty,
                     "noticed: any number of times on one day is not enough")

        let four = Fixture()
        four.see(line, times: 3)
        four.now += day
        suite.expect(!four.see(line), "noticed: four times is not enough")
        suite.expect(four.see(line), "noticed: the fifth is")
        four.see(line, times: 4)
        suite.expect(four.model.ledger.suggestions.map(\.count) == [9], "noticed: the count goes on")

        let old = Fixture()
        old.see(line, times: 4)
        old.now += 31 * day
        suite.expect(!old.see(line), "noticed: sightings older than 30 days do not count")

        let copies = Fixture()
        suite.expect(copies.suggest(line, source: .copied) && copies.model.ledger.suggestions.map(\.source) == [.copied],
                     "noticed: copied text is suggested too")
    }

    private static func notCounted(_ suite: TestSuite) {
        let it = Fixture()
        it.see(line, times: 6, secure: true)
        it.see(line, times: 6, app: "com.1password.1password")
        it.defaults.set(["com.example.private"], forKey: LuskoNoticedDefaults.excludedAppsKey)
        it.see(line, times: 6, app: "com.example.private")
        suite.expect(it.model.ledger == LuskoNoticedLedger() && it.onDisk.isEmpty,
                     "noticed: secure input and excluded apps are not counted")
        it.see(line)
        suite.expect(it.model.ledger.counting.count == 1, "noticed: the same line elsewhere is counted")

        for (fixture, name) in [(Fixture(master: false), "master"), (Fixture(typed: false), "source")] {
            fixture.see(line, times: 6)
            suite.expect(fixture.model.ledger == LuskoNoticedLedger(), "noticed: nothing is counted with the \(name) switch off")
        }

        let covered = Fixture()
        covered.defaults.set(TextSnippetSupport.encode([TextSnippet(trigger: ";x", replacement: "Hello. \(line).")]),
                             forKey: DefaultsKey.textSnippets)
        covered.see(line, times: 6)
        suite.expect(covered.model.ledger == LuskoNoticedLedger(), "noticed: a line a snippet covers is ignored")
    }

    // MARK: Answers

    private static func answers(_ suite: TestSuite) {
        let never = Fixture()
        never.suggest(line)
        never.model.never(never.model.ledger.suggestions[0].id)
        never.now += 40 * day
        suite.expect(!never.suggest(line) && !never.suggest(line, source: .copied) && never.model.ledger.suggestions.isEmpty,
                     "noticed: Never keeps it gone")

        let later = Fixture()
        later.suggest(line)
        later.model.notNow(later.model.ledger.suggestions[0].id)
        suite.expect(!later.onDisk.contains(line), "noticed: Not now keeps no text")
        later.now += 13 * day
        suite.expect(!later.see(line, times: 8), "noticed: nothing for 14 days")
        later.now += 2 * day
        suite.expect(later.see(line), "noticed: asked again the next time after that")

        let streak = Fixture()
        for (index, text) in ["first repeated line", "second repeated line", "third repeated line"].enumerated() {
            suite.expect(streak.model.ledger.sourcesToAskAbout.isEmpty, "noticed: no question after \(index) Nevers")
            streak.suggest(text)
            streak.model.never(streak.model.ledger.suggestions[0].id)
        }
        suite.expect(streak.model.ledger.sourcesToAskAbout == [.typed], "noticed: three Nevers in a row ask about the source")
        streak.model.answerStreak(.typed, switchOff: true)
        suite.expect(streak.model.ledger.sourcesToAskAbout.isEmpty
                     && !LuskoNoticedDefaults.isWatching(.typed, in: streak.defaults)
                     && LuskoNoticedDefaults.isWatching(.copied, in: streak.defaults),
                     "noticed: saying yes switches that source off only")
    }

    private static func making(_ suite: TestSuite) {
        let it = Fixture()
        it.suggest(line)
        let suggestion = it.model.ledger.suggestions[0]
        let draft = it.model.draft(for: suggestion)
        suite.expect(draft.trigger == ";tfgi" && draft.replacement == line && draft.enabled, "noticed: Make it fills the snippet in")
        it.model.reconcile()
        suite.expect(it.model.ledger.suggestions.count == 1, "noticed: closing the editor without saving keeps the suggestion")

        let stored = TextSnippetSupport.update(it.defaults, key: DefaultsKey.textSnippets) { $0.append(draft) } ?? []
        let match = TextSnippetSupport.expansionMatch(buffer: ";tfgi", expansion: .afterDelimiter,
                                                      snippets: TextSnippetSupport.expandable(stored), swallowed: "")
        suite.expect(match?.snippet.replacement == line, "noticed: the saved snippet expands from its trigger")
        it.model.reconcile()
        suite.expect(it.model.ledger.suggestions.isEmpty && !it.onDisk.contains(line), "noticed: saving it answers the suggestion")

        suite.expect(draft.name == line, "noticed: a short line names its snippet whole")
        let long = Fixture()
        let address = "Please send the invoice to finance@example.com"
        long.suggest(address)
        suite.expect(long.model.draft(for: long.model.ledger.suggestions[0]).name == "Please send the invoice to finance@exam…",
                     "noticed: a long line's snippet name is cut with an ellipsis")

        let edited = Fixture()
        edited.suggest(line)
        var changed = edited.model.draft(for: edited.model.ledger.suggestions[0])
        changed.replacement = "Something reworded"
        _ = TextSnippetSupport.update(edited.defaults, key: DefaultsKey.textSnippets) { $0.append(changed) }
        edited.model.reconcile()
        suite.expect(edited.model.ledger.suggestions.isEmpty, "noticed: saving a reworded snippet answers it too")
    }

    private static func announcing(_ suite: TestSuite) {
        let it = Fixture()
        let second = "another repeated line"
        it.see(line, times: 4)
        it.see(second, times: 4)
        it.now += day
        it.see(line)
        suite.expect(it.model.takeAnnouncement(secureInput: true) == nil, "noticed: no notification under secure input")
        suite.expect(it.model.takeAnnouncement(secureInput: false) != nil, "noticed: one afterwards")
        it.see(second)
        suite.expect(it.model.ledger.suggestions.count == 2, "noticed: a second suggestion the same day")
        suite.expect(it.model.takeAnnouncement(secureInput: false) == nil, "noticed: at most one notification a day")
        it.now += day
        suite.expect(it.model.takeAnnouncement(secureInput: false) != nil, "noticed: the next day it may say so")
    }

    private static func privacy(_ suite: TestSuite) {
        for text in ["my password is bluebird", "Passwords live in the drawer", "the passphrase is correct horse",
                     "keep this secret please", "the door PIN is changing", "send me the token today", "Home WiFi name here",
                     "our wi-fi is down", "key: under the mat", "Das Passwort ist Sommer", "Kennwort fürs Büro",
                     "WLAN im Gästezimmer", "das bleibt geheim bitte", "Schlüssel: unter der Matte"] {
            suite.expect(LuskoNoticedRules.eligibleLine(text) == nil, "noticed: \(text) is never offered")
        }
        suite.expect(LuskoNoticedRules.eligibleLine("the keynote starts soon") != nil
                     && LuskoNoticedRules.eligibleLine("spinning up the pinboard") != nil, "noticed: whole words only")

        let old = Fixture()
        old.suggest(line)
        old.now += 29 * day
        old.model.reconcile()
        suite.expect(old.model.ledger.suggestions.count == 1, "noticed: an unanswered suggestion is kept 29 days")
        old.now += 2 * day
        old.model.reconcile()
        suite.expect(old.model.ledger.suggestions.isEmpty && !old.onDisk.contains(line),
                     "noticed: after 30 days it goes, with its text")
        let relaunched = Fixture()
        relaunched.suggest(line)
        relaunched.now += 31 * day
        suite.expect(relaunched.makeModel().ledger.suggestions.isEmpty && !relaunched.onDisk.contains(line),
                     "noticed: and at the next launch")

        var front = LuskoNoticedFrontApps()
        _ = front.take(front: "com.apple.Terminal")
        front.activated("com.apple.mail")
        suite.expect(front.take(front: "com.apple.mail").contains("com.apple.Terminal"),
                     "noticed: the app just left still counts for the copy")
        suite.expect(front.take(front: "com.apple.mail") == ["com.apple.mail"], "noticed: and not after that")

        let ignored = Fixture()
        ignored.defaults.set(["com.example.ignored"], forKey: DefaultsKey.clipboardHistoryIgnoredApps)
        ignored.see(line, times: 6, app: "com.example.ignored")
        suite.expect(ignored.model.ledger == LuskoNoticedLedger(), "noticed: clipboard ignored apps are never typed-counted")

        for app in ["com.microsoft.VSCode", "com.jetbrains.intellij", "dev.zed.Zed", "com.todesktop.230313mzl4w4u92"] {
            suite.expect(LuskoNoticedRules.isExcluded(app, added: []), "noticed: \(app) is never looked at")
        }
    }

    // MARK: Moved files

    /// A home folder of its own with Downloads and Taxes. Arrival dates are the file system's.
    private final class Home {
        let root: URL
        let store: URL
        let defaults: UserDefaults
        let suiteName = "vorss.tests.noticed." + UUID().uuidString
        var downloads: String { LuskoNoticedFiles.realPath(root.path) + "/Downloads" }
        var taxes: String { LuskoNoticedFiles.realPath(root.path) + "/Taxes" }
        /// Ahead of the clock, so a file just written has settled.
        var now = Date().addingTimeInterval(60)
        /// Nil: the file system's own arrival date.
        var arrived: Date?
        lazy var model = makeModel()

        init() {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName)
            store = root.appendingPathComponent(".store")
            defaults = UserDefaults(suiteName: suiteName)!
            defaults.set(true, forKey: LuskoNoticedDefaults.enabledKey)
            defaults.set(true, forKey: LuskoNoticedDefaults.movedKey)
            defaults.set(["~/Downloads"], forKey: LuskoNoticedDefaults.fromFoldersKey)
            for name in ["Downloads", "Taxes", ".hidden"] {
                try? FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }

        func makeModel() -> LuskoNoticedModel {
            LuskoNoticedModel(store: LuskoNoticedStore(folder: store), defaults: defaults, now: { [unowned self] in now },
                              home: root.path, added: { [unowned self] path in
                                  arrived ?? (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey]))?
                                      .addedToDirectoryDate
                              })
        }

        @discardableResult
        func write(_ name: String, in folder: String? = nil, _ text: String = "x") -> String {
            let path = (folder ?? downloads) + "/" + name
            FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
            return path
        }

        func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

        func has(_ name: String, in folder: String) -> Bool { LuskoNoticedFiles.exists(folder + "/" + name) }

        /// The person moves files from Downloads, one look before and one after.
        func personMoves(_ names: [String], to folder: String? = nil) {
            names.forEach { write($0) }
            model.lookAtFolders()
            for name in names {
                try? FileManager.default.moveItem(atPath: downloads + "/" + name, toPath: (folder ?? taxes) + "/" + name)
            }
            model.lookAtFolders()
        }

        /// Two looks: a new file has to be unchanged between them.
        func lookTwice() {
            model.lookAtFolders()
            model.lookAtFolders()
        }

        /// A rule from four moved invoices, made a few seconds ago by the files' clock.
        func rule(auto: Bool = false) {
            personMoves((1...4).map { "invoice-\($0).pdf" })
            guard let suggestion = model.ledger.suggestions.first else { return }
            now = Date().addingTimeInterval(-5)
            model.makeRule(suggestion)
            now = Date().addingTimeInterval(60)
            if auto, let id = model.book.rules.first?.id { model.setAuto(id, true) }
        }

        deinit {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func noticingMoves(_ suite: TestSuite) {
        let home = Home()
        home.personMoves(["invoice-may.pdf", "acme invoice 2.pdf", "Invoice_3.pdf"])
        suite.expect(home.model.ledger.suggestions.isEmpty, "noticed: three moves are not enough")
        let counted = String(decoding: (try? Data(contentsOf: home.store.appendingPathComponent("ledger.json"))) ?? Data(), as: UTF8.self)
        suite.expect(counted.contains("files") && !counted.contains("invoice") && !counted.contains("Taxes"),
                     "noticed: counted moves hold no name or folder")
        home.personMoves(["invoice (4).pdf"])
        let expected = LuskoNoticedMove(from: home.downloads, to: home.taxes, ext: "pdf", word: "invoice")
        suite.expect(home.model.ledger.suggestions.map(\.offer) == [.moveRule(expected)] && home.model.ledger.suggestions.map(\.count) == [4],
                     "noticed: four PDFs from Downloads to Taxes are offered as a rule (got \(home.model.ledger.suggestions))")
        suite.expect(home.model.book.rules.isEmpty, "noticed: nothing is made before a yes")
        suite.expect(home.model.ledger.suggestions.first.map(LuskoNoticedStrings.en.count)
                     == "You've moved 4 PDF files from Downloads to Taxes. Want Lusko to do it?",
                     "noticed: the offer says what was moved where")

        let other = Home()
        other.personMoves(["a.pdf", "b.txt", "c.pdf", "d.jpg"])
        other.personMoves(["e.pdf"], to: LuskoNoticedFiles.realPath(other.root.path) + "/.hidden")
        other.write("rename.pdf")
        other.model.lookAtFolders()
        try? FileManager.default.moveItem(atPath: other.downloads + "/rename.pdf", toPath: other.downloads + "/renamed.pdf")
        other.model.lookAtFolders()
        suite.expect(other.model.ledger.suggestions.isEmpty && other.model.ledger.counting.count == 3,
                     "noticed: kinds count apart; a hidden folder and a rename are not counted")
        other.personMoves(["f.pdf", "g.pdf"])
        suite.expect(other.model.ledger.suggestions.first?.offer == .moveRule(LuskoNoticedMove(from: other.downloads, to: other.taxes, ext: "pdf")),
                     "noticed: with no shared word the rule is the file type")

        let off = Home()
        off.defaults.set(false, forKey: LuskoNoticedDefaults.movedKey)
        off.personMoves(["a.pdf", "b.pdf", "c.pdf", "d.pdf"])
        suite.expect(off.model.ledger == LuskoNoticedLedger() && off.model.watchedFolders.isEmpty,
                     "noticed: nothing is watched with the files switch off")

        // Moves made while a switch was off are not counted when it goes on again. `reconcile` is what the switch calls.
        for key in [LuskoNoticedDefaults.movedKey, LuskoNoticedDefaults.enabledKey] {
            let paused = Home()
            let names = ["a.pdf", "b.pdf", "c.pdf", "d.pdf"]
            names.forEach { paused.write($0) }
            paused.model.lookAtFolders()
            paused.defaults.set(false, forKey: key)
            paused.model.reconcile()
            for name in names {
                try? FileManager.default.moveItem(atPath: paused.downloads + "/" + name, toPath: paused.taxes + "/" + name)
            }
            paused.defaults.set(true, forKey: key)
            paused.model.reconcile()
            paused.model.lookAtFolders()
            suite.expect(paused.model.ledger == LuskoNoticedLedger(), "noticed: moves made with \(key) off are not counted")
        }
    }

    private static func moveRules(_ suite: TestSuite) {
        // A browser holds a download's name with an empty file while the bytes go to another one.
        let placeholder = Home()
        placeholder.rule(auto: true)
        placeholder.write("invoice-download.pdf", "")
        placeholder.lookTwice()
        suite.expect(placeholder.has("invoice-download.pdf", in: placeholder.downloads), "noticed: an empty file is not moved")
        placeholder.write("invoice-download.pdf", "done")
        placeholder.lookTwice()
        suite.expect(placeholder.has("invoice-download.pdf", in: placeholder.taxes), "noticed: it is moved once it has content")

        // Saving a file the way apps do, by swapping a new one in under the same name, is not an arrival.
        func save(_ path: String) -> Bool {
            let old = LuskoNoticedFiles.inode(path)
            try? Data("saved".utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            return LuskoNoticedFiles.inode(path) != old
        }
        let saved = Home()
        saved.write("invoice-old.pdf")
        saved.rule(auto: true)
        saved.lookTwice()
        suite.expect(save(saved.downloads + "/invoice-old.pdf"), "noticed: an atomic save is a new inode")
        saved.lookTwice()
        suite.expect(saved.has("invoice-old.pdf", in: saved.downloads), "noticed: saving a file that was there does not move it")
        // Saved while Lusko was not running.
        _ = save(saved.downloads + "/invoice-old.pdf")
        saved.model = saved.makeModel()
        saved.lookTwice()
        suite.expect(saved.has("invoice-old.pdf", in: saved.downloads), "noticed: nor does a save made while Lusko was quit")
        // Once it is gone, a file of the same name is a new one.
        try? FileManager.default.removeItem(atPath: saved.downloads + "/invoice-old.pdf")
        saved.model.lookAtFolders()
        saved.write("invoice-old.pdf")
        saved.lookTwice()
        suite.expect(saved.has("invoice-old.pdf", in: saved.taxes), "noticed: a later file of that name is moved")

        let resaved = Home()
        resaved.rule()
        resaved.write("invoice-5.pdf")
        resaved.lookTwice()
        _ = save(resaved.downloads + "/invoice-5.pdf")
        resaved.lookTwice()
        suite.expect(resaved.model.book.waiting.count == 1, "noticed: a file saved while asked about is still asked about")
        resaved.model.book.waiting.first.map { resaved.model.moveWaiting($0.id) }
        suite.expect(resaved.has("invoice-5.pdf", in: resaved.taxes), "noticed: and yes still moves it")

        // Two rules that match one file: the one that asks keeps it.
        let two = Home()
        two.rule()
        let archive = LuskoNoticedFiles.realPath(two.root.path) + "/Archive"
        try? FileManager.default.createDirectory(atPath: archive, withIntermediateDirectories: true)
        two.personMoves((1...4).map { "invoice-\($0 + 10).pdf" }, to: archive)
        two.now = Date().addingTimeInterval(-5)
        two.model.ledger.suggestions.first.map(two.model.makeRule)
        two.now = Date().addingTimeInterval(60)
        two.model.book.rules.last.map { two.model.setAuto($0.id, true) }
        two.write("invoice-20.pdf")
        two.lookTwice()
        two.lookTwice()
        suite.expect(two.model.book.rules.map(\.auto) == [false, true] && two.model.book.waiting.count == 1
                     && two.has("invoice-20.pdf", in: two.downloads),
                     "noticed: a second rule does not move a file the first is asking about")

        let ask = Home()
        ask.write("invoice-before.pdf")
        ask.rule()
        suite.expect(ask.model.book.rules.map(\.auto) == [false] && ask.model.ledger.suggestions.isEmpty,
                     "noticed: Make it makes a rule that asks")
        // Even if the file system calls it new, a file there when the rule was made stays.
        ask.arrived = Date().addingTimeInterval(30)
        ask.lookTwice()
        suite.expect(ask.model.book.waiting.isEmpty, "noticed: a file that was there before the rule is not offered")
        ask.arrived = nil
        ask.write("invoice-5.pdf")
        ask.write("holiday.pdf")
        ask.write("invoice.txt")
        ask.lookTwice()
        suite.expect(ask.model.book.waiting.map(\.path) == [ask.downloads + "/invoice-5.pdf"] && ask.has("invoice-5.pdf", in: ask.downloads)
                     && !ask.has("invoice-5.pdf", in: ask.taxes),
                     "noticed: the next such file is asked about and not moved without a yes")
        // The day's suggestion notice does not silence a rule's question, and each file is asked about aloud once.
        suite.expect(ask.model.takeWaitingAnnouncement(secureInput: false)?.path == ask.downloads + "/invoice-5.pdf"
                     && ask.model.takeWaitingAnnouncement(secureInput: false) == nil,
                     "noticed: a rule's question is announced once, outside the one a day")
        ask.model.moveWaiting(ask.model.book.waiting.first?.id ?? "")
        suite.expect(ask.has("invoice-5.pdf", in: ask.taxes) && !ask.has("invoice-5.pdf", in: ask.downloads) && ask.model.book.moved.count == 1,
                     "noticed: the yes moves it and lists it")

        let old = Home()
        old.rule(auto: true)
        old.arrived = Date().addingTimeInterval(-3600)
        old.write("invoice-old.pdf")
        old.lookTwice()
        suite.expect(old.has("invoice-old.pdf", in: old.downloads) && old.model.book.waiting.isEmpty && old.model.book.moved.isEmpty,
                     "noticed: a file that arrived before the rule is left alone")

        let auto = Home()
        auto.rule(auto: true)
        auto.write("invoice-5.pdf")
        auto.model.lookAtFolders()
        suite.expect(auto.has("invoice-5.pdf", in: auto.downloads), "noticed: a new file is left until it stops changing")
        auto.model.lookAtFolders()
        suite.expect(auto.has("invoice-5.pdf", in: auto.taxes) && auto.model.book.moved.count == 1, "noticed: then moved on its own")
        suite.expect(auto.makeModel().book == auto.model.book, "noticed: rules and moves survive a relaunch")

        auto.write("invoice-6.pdf", in: auto.taxes, "theirs")
        auto.write("invoice-6.pdf", "mine")
        auto.lookTwice()
        suite.expect(auto.read(auto.taxes + "/invoice-6.pdf") == "theirs" && auto.read(auto.downloads + "/invoice-6.pdf") == "mine"
                     && auto.model.book.waiting.map(\.problem) == [.taken] && auto.model.book.moved.count == 1,
                     "noticed: a move never replaces a file")
        auto.model.moveWaiting(auto.model.book.waiting.first?.id ?? "")
        suite.expect(auto.read(auto.taxes + "/invoice-6.pdf") == "theirs" && auto.read(auto.downloads + "/invoice-6.pdf") == "mine",
                     "noticed: asking again does not replace it either")

        let typeOnly = Home()
        typeOnly.personMoves(["a.pdf", "b.pdf", "c.pdf", "d.pdf"])
        if let suggestion = typeOnly.model.ledger.suggestions.first { typeOnly.model.makeRule(suggestion) }
        typeOnly.model.setAuto(typeOnly.model.book.rules.first?.id ?? "", true)
        suite.expect(typeOnly.model.book.rules.map(\.auto) == [false], "noticed: a rule for a whole file type stays on Ask")
        typeOnly.model.removeRule(typeOnly.model.book.rules.first?.id ?? "")
        suite.expect(typeOnly.model.book.rules.isEmpty, "noticed: a rule can be removed")
    }

    private static func ownMovesAndUndo(_ suite: TestSuite) {
        let home = Home()
        home.rule(auto: true)
        home.write("invoice-5.pdf", "five")
        home.lookTwice()
        home.model.lookAtFolders()
        suite.expect(home.model.ledger.counting.isEmpty && home.model.ledger.suggestions.isEmpty && home.model.book.moved.count == 1,
                     "noticed: Lusko's own move is not counted as the person's")
        let id = home.model.book.moved.first?.id ?? ""
        home.write("invoice-5.pdf", "new one")
        home.model.undo(id)
        suite.expect(home.read(home.downloads + "/invoice-5.pdf") == "new one" && home.read(home.taxes + "/invoice-5.pdf") == "five"
                     && home.model.book.moved.first?.problem == .taken,
                     "noticed: undo never replaces a file")
        try? FileManager.default.removeItem(atPath: home.downloads + "/invoice-5.pdf")
        home.model.undo(id)
        suite.expect(home.read(home.downloads + "/invoice-5.pdf") == "five" && !home.has("invoice-5.pdf", in: home.taxes)
                     && home.model.book.moved.isEmpty, "noticed: undo puts the file back")
        home.lookTwice()
        suite.expect(home.has("invoice-5.pdf", in: home.downloads), "noticed: a file put back is not moved again")

        home.model.forgetEverything()
        suite.expect(home.model.book.rules.count == 1 && home.model.book.moved.isEmpty, "noticed: Forget everything keeps the rules")
        home.defaults.set(false, forKey: LuskoNoticedDefaults.enabledKey)
        home.write("invoice-7.pdf")
        home.lookTwice()
        suite.expect(home.has("invoice-7.pdf", in: home.downloads), "noticed: rules stop with the master switch off")
    }

    // MARK: Installing

    private static func installing(_ suite: TestSuite) {
        suite.expect(!LuskoNoticedFeature.descriptor.availableByDefault, "noticed: ships not installed")
        let it = Fixture(typed: false, copied: false, master: false)
        it.defaults.removePersistentDomain(forName: it.suiteName)
        AppFeature.noticed.enableOnFirstInstall(in: it.defaults, savedValues: [:])
        for key in [LuskoNoticedDefaults.enabledKey, LuskoNoticedDefaults.typedKey, LuskoNoticedDefaults.copiedKey] {
            suite.expect(!it.defaults.bool(forKey: key), "noticed: installing leaves \(key) off")
            suite.expect(LuskoRegistry.preferenceDefaults[key] == nil, "noticed: \(key) stays out of the settings backup")
        }
        func usesAccessibility(_ on: Set<String>) -> Bool {
            AppFeature.activeFeatures(using: .accessibility, isAvailable: { $0 == .noticed }, boolFor: { on.contains($0) },
                                      stringFor: { _ in nil }).contains(.noticed)
        }
        suite.expect(AppFeature.activeFeatures(using: .filesAndFolders, isAvailable: { $0 == .noticed },
                                               boolFor: { _ in true }, stringFor: { _ in nil }) == [.noticed],
                     "noticed: moved files use Files and Folders")
        suite.expect(usesAccessibility([LuskoNoticedDefaults.enabledKey, LuskoNoticedDefaults.typedKey])
                     && !usesAccessibility([LuskoNoticedDefaults.enabledKey, LuskoNoticedDefaults.copiedKey]),
                     "noticed: only typing needs Accessibility")
    }

    private static func strings(_ suite: TestSuite) {
        let pairs = zip(Mirror(reflecting: LuskoNoticedStrings.en).children, Mirror(reflecting: LuskoNoticedStrings.de).children)
        var checked = 0
        for (english, german) in pairs {
            let en = english.value as? String ?? "", de = german.value as? String ?? ""
            checked += 1
            suite.expect(!en.isEmpty && !de.isEmpty && en.contains("%@") == de.contains("%@"),
                         "noticed: \(english.label ?? "?") is written in both languages")
        }
        suite.expect(checked == 75, "noticed: all 75 strings were walked (got \(checked))")
    }
}
