// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the part under the screens: words in every language, sizes and dates, what the numbers add up to, the
// review as the only door to a cleanup, colours that carry their text in every theme, and the rules, schedule and WhatsApp
// values. On sample data; nothing on disk is read or moved.

import Foundation

enum LuskoCleanerWindowTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, @MainActor (TestSuite) -> Void)] = [
            ("everyLanguageHasEveryWord", words),
            ("countsAgree", counts),
            ("sizesAgesAndTimes", sizes),
            ("theNumbersAddUp", facts),
            ("theFileMapFillsItsSpace", map),
            ("onlyAReviewCanClean", review),
            ("theLastCopyStays", lastCopy),
            ("theTrashIsItsOwnReview", trash),
            ("everyThemeCanBeRead", shades),
            ("jobsSayWhatTheyHold", jobs),
            ("newerJobsSayWhatTheyHold", newerJobs),
            ("foldersStandUnderTheirProject", projects),
            ("everyFolderSaysWhatBringsItBack", comesBack),
            ("browserDataStandsUnderItsBrowser", browsers),
            ("rulesGoInAndOut", rules),
            ("aScanCoversWhatIsOn", settings),
            ("whatsAppMovesOnlyWhatWasReviewed", whatsApp)
        ]
        for (name, body) in cases {
            suite.run("LuskoCleanerWindowTests.\(name)") { MainActor.assumeIsolated { body(suite) } }
        }
    }

    // MARK: Words

    private static func entries(_ language: AppLanguage) -> [String: String] {
        let own = Mirror(reflecting: LuskoCleanerStrings.localized(language)).children.map { ("", $0) }
        let newer = Mirror(reflecting: LuskoCleanerNewJobStrings.localized(language)).children.map { ("newer.", $0) }
        return Dictionary(uniqueKeysWithValues: (own + newer).compactMap { group, child in
            guard let key = child.label, let value = child.value as? String else { return nil }
            return (group + key, value)
        })
    }

    private static func placeholders(_ line: String) -> Set<String> {
        let pattern = #/%(?:\d\$)?@/#
        return Set(line.matches(of: pattern).map { String($0.output) })
    }

    @MainActor private static func words(_ suite: TestSuite) {
        let english = entries(.enUS)
        suite.expect(english.count > 340 && english.keys.contains("newer.dockerErase"), "the strings are read, \(english.count) of them")
        for language in AppLanguage.allCases {
            let own = entries(language)
            suite.expect(own.count == english.count, "\(language.rawValue) has every key")
            let forms: Int
            switch language {
            case .ru, .uk: forms = 3
            case .ja, .ko, .zhHans, .zhTW, .zhHK: forms = 1
            default: forms = 2
            }
            for (key, line) in english {
                let translated = own[key] ?? ""
                suite.expect(!translated.isEmpty, "\(language.rawValue).\(key) is empty")
                suite.expect(!translated.localizedCaseInsensitiveContains("vorssaint"), "\(language.rawValue).\(key) names Lusko")
                let all = translated.components(separatedBy: "|"), models = line.components(separatedBy: "|")
                if key == "units" {
                    suite.expect(all.count == 4, "\(language.rawValue) has KB, MB, GB and TB")
                } else if line.contains("|") {
                    suite.expect(all.count == forms, "\(language.rawValue).\(key) has \(forms) forms, not \(all.count)")
                } else {
                    // "yr" is the same for one and many in English, not in French.
                    suite.expect(all.count == 1 || all.count == forms, "\(language.rawValue).\(key) has 1 or \(forms) forms")
                }
                for (index, form) in all.enumerated() where key != "units" {
                    // The form for one may leave its number out where English does: "your last cleanup".
                    let model = index == 0 && all.count > 1 ? models[0] : models[models.count - 1]
                    suite.expect(placeholders(form) == placeholders(model), "\(language.rawValue).\(key) places \(placeholders(model)): \(form)")
                    suite.expect(form.components(separatedBy: "**").count == model.components(separatedBy: "**").count,
                                 "\(language.rawValue).\(key) marks the same bold part: \(form)")
                }
            }
        }
    }

    @MainActor private static func counts(_ suite: TestSuite) {
        let english = LuskoCleanerText(.enUS), russian = LuskoCleanerText(.ru), japanese = LuskoCleanerText(.ja)
        suite.expect(english.count(\.nItems, 1) == "1 item" && english.count(\.nItems, 24) == "24 items", "one and many")
        suite.expect(english.count(\.nItems, 0) == "0 items", "none is many")
        suite.expect(english.count(\.nFiles, 182_340) == "182,340 files", "thousands are grouped")
        let endings = [1, 2, 5, 11, 21, 112].map { russian.count(\.nItems, $0) }
        suite.expect(endings == ["1 объект", "2 объекта", "5 объектов", "11 объектов", "21 объект", "112 объектов"],
                     "Russian agrees by the last digits: \(endings)")
        suite.expect(!japanese.count(\.nItems, 3).contains("|"), "Japanese has one form")
        suite.expect(english.fill("%2$@ then %1$@", "a", "b") == "b then a", "a sentence may turn its parts round")
    }

    // MARK: Sizes and dates

    @MainActor private static func sizes(_ suite: TestSuite) {
        let english = LuskoCleanerText(.enUS), german = LuskoCleanerText(.de)
        let cases: [(Int64, String)] = [
            (0, "0 KB"), (300, "1 KB"), (12_000, "12 KB"), (900_000, "900 KB"), (999_600, "1.0 MB"), (4_100_000, "4.1 MB"),
            (412_000_000, "412 MB"), (999_700_000, "1.0 GB"), (19_400_000_000, "19.4 GB"), (166_200_000_000, "166 GB"),
            (2_000_000_000_000, "2.0 TB")]
        for (bytes, shown) in cases {
            suite.expect(english.size(bytes) == shown.replacingOccurrences(of: " ", with: "\u{a0}"), "\(bytes) is \(shown), not \(english.size(bytes))")
        }
        suite.expect(german.size(19_400_000_000) == "19,4\u{a0}GB", "German writes a comma")

        suite.expect(english.shortAge(days: 41) == "41 days" && english.shortAge(days: 304) == "10 months", "days, then months")
        suite.expect(english.shortAge(days: 425) == "1 yr 2 mo" && english.shortAge(days: 730) == "2 yr", "then years")
        suite.expect(english.longAge(days: 22) == "3 weeks" && english.longAge(days: 1010) == "2 years 9 months", "with room to say it")

        // macOS puts a thin space before AM and PM, which closes up in the large bold line of the Schedule screen.
        let nine = english.time(hour: 9, minute: 0)
        suite.expect(nine == "9:00\u{a0}AM", "a whole space before AM: \(nine.unicodeScalars.map { $0.value })")
        suite.expect(english.runs(weekly: true, weekday: 1, hour: 9, minute: 0) == "every Sunday at 9:00\u{a0}AM", "every week")
        suite.expect(german.time(hour: 21, minute: 30) == "21:30", "24 hours in German")
        let yesterday = Date(timeIntervalSinceNow: -86_400)
        suite.expect(english.moment(yesterday).hasPrefix("yesterday at "), "small inside a sentence: \(english.moment(yesterday))")
        suite.expect(english.nearDay(yesterday) == "Yesterday", "a capital on its own: \(english.nearDay(yesterday))")
        suite.expect(english.month("2026-10") == "October 2026" && english.month("other") == "other", "a month from its section")

        let runs = LuskoCleanerText.bolded("Cleans **every day**.")
        suite.expect(runs.map(\.text) == ["Cleans ", "every day", "."] && runs.map(\.bold) == [false, true, false], "bold parts")
        suite.expect(LuskoCleanerText.heading("Not moved:") == "Not moved", "a heading drops its colon")
    }

    // MARK: Numbers

    private static let old: [LuskoCleanerJob] = [.junk, .trash, .large, .duplicates, .photos, .screenshots, .backups, .leftovers]

    @MainActor private static func facts(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        let text = LuskoCleanerText(.enUS)
        func size(_ bytes: Int64) -> String { text.size(bytes).replacingOccurrences(of: "\u{a0}", with: " ") }
        suite.expect(size(LuskoCleanerFacts.sum(LuskoCleanerFacts.safeJunk(store.jobs))) == "19.4 GB", "the safe part of Junk")
        suite.expect(size(LuskoCleanerFacts.junkLeft(store.jobs)) == "19.4 GB", "Junk says its safe part while there is one")
        var cleanedStates = store.jobs
        cleanedStates[.junk]?.items.removeAll { $0.section != LuskoCleanerFacts.otherCaches }
        let others = LuskoCleanerFacts.sum(cleanedStates[.junk]?.items ?? [])
        suite.expect(others > 0 && LuskoCleanerFacts.junkLeft(cleanedStates) == others, "then the other caches that are left")
        cleanedStates[.junk]?.items = []
        suite.expect(LuskoCleanerFacts.junkLeft(cleanedStates) == 0, "and nothing once those are gone")
        suite.expect(size(LuskoCleanerFacts.bytes(.junk, store.jobs)) == "23.2 GB", "and all of it: \(size(LuskoCleanerFacts.bytes(.junk, store.jobs)))")
        suite.expect(size(LuskoCleanerFacts.bytes(.duplicates, store.jobs)) == "6.2 GB", "one copy of each does not count")
        suite.expect(size(LuskoCleanerFacts.lookTotal(store.jobs, jobs: old)) == "166 GB", "worth a look")

        guard let disk = LuskoCleanerFacts.disk(store.disk, store.jobs, jobs: old) else { return suite.expect(false, "a disk") }
        suite.expect(disk.used + disk.look + disk.trash + disk.safe + disk.free == disk.total, "the bar's parts are the disk")
        suite.expect(disk.isLow, "41.7 of 494 GB is low")
        suite.expect(!LuskoCleanerDisk(total: 100, free: 10).isLow, "a tenth is not")

        suite.expect(LuskoCleanerFacts.next(after: .large, store.jobs, jobs: old) == .junk, "Junk comes first")
        suite.expect(LuskoCleanerFacts.next(after: .junk, store.jobs, jobs: old) == .backups, "then the biggest")
        suite.expect(LuskoCleanerFacts.next(after: .junk, store.jobs, jobs: [.junk, .trash]) == nil, "never the Trash")
        suite.expect(LuskoCleanerFacts.next(after: .junk, LuskoCleanerStore(sample: .scanning).jobs, jobs: old) == nil,
                     "nor a job that is not ready")

        let partway = LuskoCleanerFacts.scanning(LuskoCleanerStore(sample: .partway).jobs, jobs: old)
        suite.expect(partway.first == .trash && partway.count == 6, "the job being looked at, then the ones waiting: \(partway)")
        suite.expect([0, 179, 180, 365, 730].map { LuskoCleanerFacts.ageStep(days: $0) } == [0, 0, 1, 2, 3], "four ages")
    }

    @MainActor private static func map(_ suite: TestSuite) {
        let sizes: [Int64] = [14_800, 12_200, 9_000, 8_900, 6_700, 5_100, 4_400, 3_200, 900, 40]
        let space = CGSize(width: 780, height: 240)
        let boxes = LuskoCleanerFacts.boxes(sizes, in: space)
        suite.expect(boxes.count == sizes.count && boxes.first?.origin == .zero, "a box each, the biggest at the top left")
        let area = boxes.reduce(0) { $0 + $1.width * $1.height }
        suite.expectClose(Double(area), 780 * 240, "the boxes fill the space", tol: 0.5)
        suite.expectClose(Double((boxes[0].width * boxes[0].height) / (boxes[3].width * boxes[3].height)), 14_800 / 8_900,
                          "a box is as big as its file", tol: 0.001)
        let bounds = CGRect(origin: .zero, size: space).insetBy(dx: -0.01, dy: -0.01)
        suite.expect(boxes.allSatisfy(bounds.contains), "none sticks out")
        for (index, box) in boxes.enumerated() {
            let overlap = boxes[(index + 1)...].contains { box.insetBy(dx: 0.05, dy: 0.05).intersects($0.insetBy(dx: 0.05, dy: 0.05)) }
            suite.expect(!overlap, "box \(index) lies on no other")
        }
        suite.expect(LuskoCleanerFacts.boxes([], in: space).isEmpty && LuskoCleanerFacts.boxes(sizes, in: .zero).count == sizes.count,
                     "no files and no room are both fine")
    }

    // MARK: The review

    @MainActor private static func ids(_ store: LuskoCleanerStore, _ job: LuskoCleanerJob, _ titles: String...) -> Set<String> {
        Set((store.jobs[job]?.items ?? []).filter { titles.contains($0.title) }.map(\.id))
    }

    @MainActor private static func review(_ suite: TestSuite) {
        let store = LuskoCleanerStore(), nav = LuskoCleanerNav()
        let before = store.jobs
        nav.clean(.junk, store: store)
        suite.expect(store.jobs == before, "Junk is ticked, but nothing goes without its review")
        nav.review(.large, store: store)
        suite.expect(nav.step(.large) == .list, "nothing ticked, nothing to review")

        let two = ids(store, .large, "wedding-4k-master.mov", "vm-backup-sonoma.tar")
        store.setTicked(true, ids: two, in: .large)
        nav.review(.large, store: store)
        suite.expect(nav.step(.large) == .review(two) && nav.route == .job(.large), "the review shows the ticked rows")

        // Ticked behind the review's back: not shown, so not cleaned.
        store.setTicked(true, ids: ids(store, .large, "drone-footage-lake.mov"), in: .large)
        store.setTicked(false, ids: ids(store, .large, "vm-backup-sonoma.tar"), in: .large)
        suite.expect(nav.reviewed(.large, store: store).count == 2, "an unticked row stays on the screen")
        let count = store.jobs[.large]?.items.count ?? 0
        nav.clean(.large, store: store)
        suite.expect(store.jobs[.large]?.last?.removed == 1 && store.jobs[.large]?.items.count == count - 1
            && ids(store, .large, "wedding-4k-master.mov").isEmpty, "only what was shown and still ticked went")
        suite.expect(nav.step(.large) == .result, "then the result")

        nav.go(.job(.large), store: store)
        suite.expect(nav.step(.large) == .list, "coming back shows the list")
        store.setTicked(true, ids: ids(store, .large, "drone-footage-lake.mov"), in: .large)
        nav.review(.large, store: store)
        nav.go(.overview, store: store)
        nav.go(.job(.large), store: store)
        nav.clean(.large, store: store)
        suite.expect(ids(store, .large, "drone-footage-lake.mov").count == 1, "a review that was left behind is closed")

        nav.review(.junk, only: ids(store, .junk, "Slack"), store: store)
        suite.expect(nav.reviewed(.junk, store: store).map(\.title) == ["Slack"], "a review of chosen rows")

        let scanning = LuskoCleanerStore(sample: .scanning)
        nav.review(.junk, only: ["anything"], store: scanning)
        nav.back(.junk)
        nav.review(.trash, store: scanning)
        suite.expect(nav.step(.trash) == .list, "no review while a job is scanning")
    }

    @MainActor private static func lastCopy(_ suite: TestSuite) {
        let store = LuskoCleanerStore(), nav = LuskoCleanerNav()
        let groups = LuskoCleanerFacts.groups(store.jobs[.duplicates]?.items ?? [])
        // The one to keep is ticked first, so ticking the extras has to turn it round.
        if let keeper = groups[0].keeper { store.setTicked(true, ids: [keeper.id], in: .duplicates) }
        nav.tickExtras(groups, in: .duplicates, store: store)
        let after = LuskoCleanerFacts.groups(store.jobs[.duplicates]?.items ?? [])
        suite.expect(after.count == 8 && after.allSatisfy { $0.going == $0.items.count - 1 }, "every extra copy is ticked")
        suite.expect(after.allSatisfy { group in group.keeper.map { !$0.ticked } ?? false }, "the suggested one stays")

        guard let keeper = after[0].keeper else { return suite.expect(false, "a group to keep one of") }
        suite.expect(nav.toast == nil, "nothing said yet")
        nav.tick(true, keeper, store: store, lastStays: "The last copy stays.")
        suite.expect(nav.toast == "The last copy stays." && store.jobs[.duplicates]?.items.first { $0.id == keeper.id }?.ticked == false,
                     "the last one cannot be ticked, and the window says why")
    }

    @MainActor private static func trash(_ suite: TestSuite) {
        let store = LuskoCleanerStore(), nav = LuskoCleanerNav()
        nav.review(.trash, store: store)
        suite.expect(nav.reviewed(.trash, store: store).count == 1, "opening the Trash's review is what ticks it")
        suite.expect(nav.reviewed(.trash, store: store).allSatisfy(\.permanent), "and it is the permanent one")
        nav.back(.trash)

        store.setTicked(true, ids: ids(store, .large, "wedding-4k-master.mov"), in: .large)
        nav.review(.large, store: store)
        let held = LuskoCleanerFacts.bytes(.trash, store.jobs)
        nav.clean(.large, store: store)
        guard let result = store.jobs[.large]?.last else { return suite.expect(false, "a result") }
        suite.expect(nav.trash(after: result, store: store) == held + result.bytes, "what went in is counted before a new scan")
        suite.expect(store.jobs[.trash]?.items.count == 1, "the Trash itself was left alone")
    }

    // MARK: Colours

    @MainActor private static func shades(_ suite: TestSuite) {
        let palettes = LuskoThemeID.lightChoices.map { ("\($0.rawValue) light", $0.palette(dark: false)) }
            + LuskoThemeID.darkChoices.map { ("\($0.rawValue) dark", $0.palette(dark: true)) }
        suite.expect(palettes.count == 10, "Lusko's two and the eight others")
        func reads(_ text: UInt32, _ ground: UInt32, _ what: String) {
            let ratio = LuskoContrast.ratio(text, ground)
            suite.expect(ratio >= 4.5, "\(what) is \(String(format: "%.2f", ratio)):1")
        }
        for (name, palette) in palettes {
            let shades = LuskoCleanerShades.of(palette)
            for (part, ground) in [("safe", shades.okSoft), ("careful", shades.warnSoft), ("permanent", shades.badSoft)] {
                reads(palette.ink, ground, "\(name): text on the \(part) wash")
                reads(palette.ink2, ground, "\(name): second text on the \(part) wash")
            }
            reads(palette.ok, shades.okSoft, "\(name): the good tag on its wash")
            reads(palette.warn, shades.warnSoft, "\(name): the careful mark on its wash")
            reads(palette.bad, shades.badSoft, "\(name): the permanent mark on its wash")
            reads(0xFFFFFF, shades.badFill, "\(name): the permanent button")
            suite.expect(shades.ages.count == 4 && shades.ageTexts.count == 4, "\(name): four ages")
            for (age, text) in zip(shades.ages, shades.ageTexts) { reads(text, age, "\(name): text on the file map") }
        }
    }

    // MARK: Jobs, rules and settings

    @MainActor private static func jobs(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        for language in AppLanguage.allCases {
            let text = LuskoCleanerText(language)
            suite.expect(LuskoCleanerJob.allCases.filter { LuskoCleanerJobWords.of($0, text, screenshotDays: 30) != nil } == old,
                         "\(language.rawValue): the eight jobs have words, the newer ones bring theirs")
            for job in old {
                let line = LuskoCleanerJobWords.of(job, text, screenshotDays: 30)?.say(store.jobs[job]?.items ?? []) ?? ""
                suite.expect(!line.isEmpty && !line.contains("%") && !line.contains("|"), "\(language.rawValue) \(job.rawValue): \(line)")
            }
        }
        let text = LuskoCleanerText(.enUS)
        func says(_ job: LuskoCleanerJob) -> String {
            LuskoCleanerJobWords.of(job, text, screenshotDays: 30)?.say(store.jobs[job]?.items ?? []) ?? ""
        }
        suite.expect(says(.large) == "12 files, 6 over a year old", says(.large))
        suite.expect(says(.backups).hasPrefix("3 backups, oldest 20"), says(.backups))
        suite.expect(says(.screenshots) == "22 not opened in 30 days", says(.screenshots))
        suite.expect(LuskoCleanerJobWords.of(.trash, text, screenshotDays: 30)?.risk == .permanent
            && LuskoCleanerJobWords.of(.junk, text, screenshotDays: 30)?.risk == .safe, "only Junk is safe, the Trash is permanent")
    }

    @MainActor private static func rules(_ suite: TestSuite) {
        let plain = LuskoCleanerRules()
        suite.expect(LuskoCleanerRuleList.lookIn.adding("  /Volumes/Media ", to: plain)?.includeFolders == ["~", "/Volumes/Media"],
                     "a folder joins Home")
        suite.expect(LuskoCleanerRuleList.onlyTypes.adding("mov", to: plain)?.includeTypes == ["mov"], "one type means only that type")
        suite.expect(LuskoCleanerRuleList.leaveOut.adding("   ", to: plain) == nil, "nothing typed, nothing added")
        var full = plain
        full.excludeTypes = ["ISO"]
        full.includeTypes = ["mov"]
        suite.expect(LuskoCleanerRuleList.leaveTypes.adding("iso", to: full) == nil, "already there")
        suite.expect(LuskoCleanerRuleList.leaveTypes.removing("ISO", from: full).excludeTypes.isEmpty, "a left-out type comes back")
        suite.expect(LuskoCleanerRuleList.onlyTypes.removing("mov", from: full).includeTypes == ["*"], "the last type falls back to all")
        suite.expect(LuskoCleanerRuleList.lookIn.isDefault("~", in: plain), "Home alone has nothing to remove")
        full.includeFolders = ["~", "/Volumes/Media"]
        suite.expect(!LuskoCleanerRuleList.lookIn.isDefault("~", in: full), "beside another folder it can go")
        suite.expect(LuskoCleanerRuleList.lookIn.removing("~", from: full).includeFolders == ["/Volumes/Media"], "which narrows the scan")
    }

    @MainActor private static func settings(_ suite: TestSuite) {
        let settings = LuskoCleanerSettings()
        suite.expect(settings.scanned(old) == Set(old) && settings.listed(old) == old, "everything by default")
        suite.expect(settings.schedule.frequency == .off && settings.schedule.next == nil, "and no schedule")
        var saved: [LuskoCleanerSettings.Options] = []
        var schedules: [LuskoCleanerSettings.Schedule] = []
        settings.live = .init(schedule: { schedules.append($0) }, options: { saved.append($0) }, ask: { _ in })
        settings.change(options: { $0.looksInFiles = false })
        settings.change(options: { $0.looksInFiles = false })
        suite.expect(saved.count == 1, "a change is saved once")
        suite.expect(settings.scanned(old) == [.junk, .trash, .screenshots, .backups, .leftovers], "the file jobs are left out")
        suite.expect(settings.scanned(LuskoCleanerJob.allCases) == [.junk, .trash, .screenshots, .backups, .leftovers, .docker, .browsers],
                     "installers and project folders are files too")
        settings.change(options: { $0.screenshotDays = 0 })
        suite.expect(!settings.scanned(old).contains(.screenshots) && !settings.listed(old).contains(.screenshots), "and screenshots")
        settings.change(schedule: { $0.frequency = .daily })
        suite.expect(settings.schedule.next.map { $0 > Date() } == true && schedules.last?.frequency == .daily, "a schedule has a next time")
        settings.show(options: .init())
        suite.expect(settings.options.looksInFiles && saved.count == 2, "what the services say is shown, not saved again")
    }

    @MainActor private static func whatsApp(_ suite: TestSuite) {
        func file(_ id: String, _ bytes: Int64, matches: Bool) -> LuskoCleanerWhatsApp.File {
            .init(id: id, name: id, kind: .image, date: Date(), bytes: bytes, matches: matches, ticked: matches)
        }
        let model = LuskoCleanerWhatsApp(files: [file("a", 5, matches: true), file("b", 7, matches: true), file("c", 9, matches: false)],
                                         rules: .init(on: true))
        var moved: [Set<String>] = []
        var daily: [Bool] = []
        var looks = 0
        model.live = .init(rules: { _ in }, filing: { _ in }, startDaily: { daily.append($0) }, scan: { looks += 1 }, tick: { _, _ in },
                           keep: { _, _ in }, tickByRules: {}, move: { moved.append($0) }, reveal: { _ in }, chooseFolder: {},
                           fileNow: {}, undoFiling: {})
        model.arrive()
        suite.expect(looks == 0, "a list with files in it is not read again under the ticks")
        model.move()
        suite.expect(moved.isEmpty, "nothing moves without its review")
        model.review()
        model.tick(true, "c")
        model.tick(false, "b")
        suite.expect(model.reviewed.map(\.id) == ["a", "b"], "the review keeps an unticked file and takes in no other")
        model.move()
        suite.expect(moved == [["a"]] && model.phase == .moving, "exactly what was shown and still ticked")
        model.show(phase: .ready, files: [file("b", 7, matches: true)], moved: .init(count: 1, bytes: 5, failed: 0))
        suite.expect(model.step == .result(.init(count: 1, bytes: 5, failed: 0)), "then the result")
        model.back()

        model.keep(true, "b")
        suite.expect(model.going.isEmpty && model.matching.isEmpty, "a kept file is left alone")
        model.tickByRules()
        suite.expect(model.going.isEmpty, "also by the rules")
        model.keep(false, "b")
        model.setDaily(true)
        suite.expect(model.step == .asking && daily.isEmpty, "files that match already are asked about first")
        model.startDaily(includingExisting: false)
        suite.expect(daily == [false] && model.rules.daily, "then the daily check is on")
        model.show(phase: .ready, files: [])
        looks = 0
        model.arrive()
        suite.expect(looks == 1, "an empty list is read again on arriving")
        model.change(rules: { $0.on = false })
        suite.expect(!model.rules.daily, "turning it off stops the daily check")
        model.arrive()
        suite.expect(looks == 1, "and not at all while it is off")
    }
    // MARK: Installers, project folders, Docker and browser data

    @MainActor private static func newerJobs(_ suite: TestSuite) {
        let newer: [LuskoCleanerJob] = [.installers, .projects, .docker, .browsers]
        for language in AppLanguage.allCases {
            let text = LuskoCleanerText(language)
            for job in LuskoCleanerJob.allCases {
                let own = LuskoCleanerJobWords.of(job, text, screenshotDays: 30), added = LuskoCleanerJobWords.newer(job, text)
                suite.expect((own == nil) == newer.contains(job) && (added == nil) != newer.contains(job), "\(job) has one set of words")
            }
        }
        let store = LuskoCleanerStore(), text = LuskoCleanerText(.enUS)
        func words(_ job: LuskoCleanerJob) -> LuskoCleanerJobWords? { .newer(job, text) }
        func say(_ job: LuskoCleanerJob) -> String { words(job)?.say(store.jobs[job]?.items ?? []) ?? "" }
        suite.expect(say(.installers) == "4 installers", say(.installers))
        suite.expect(say(.projects) == "4 folders, 3 projects", say(.projects))
        suite.expect(say(.docker) == "3 images", say(.docker))
        suite.expect(say(.browsers) == "3 browsers", say(.browsers))
        suite.expect(newer.map { words($0)?.risk == .permanent } == [false, false, true, true] && newer.map { words($0)?.erase != nil }
                        == [false, false, true, true], "what has no Undo says so in its own words")
        suite.expect(newer.allSatisfy { !(store.jobs[$0]?.items ?? []).contains(where: \.ticked) }, "nothing of them starts ticked")
        suite.expect(text.ticked("2 items", 0) == "**2 items** ticked", "no size is not 0 KB: \(text.ticked("2 items", 0))")
        suite.expect(text.ticked("2 items", 4_000_000) == "**2 items** ticked, 4.0\u{a0}MB", text.ticked("2 items", 4_000_000))
        let image = LuskoCleanerImageName("postgres:15 · 3b9c0a1d2e4f")
        suite.expect(image.name == "postgres:15" && image.number == "3b9c0a1d2e4f", "an image's number stands apart")
        suite.expect(LuskoCleanerImageName("a1b2c3").name == "a1b2c3" && LuskoCleanerImageName("a1b2c3").number.isEmpty, "or alone")
    }

    @MainActor private static func projects(_ suite: TestSuite) {
        let items = LuskoCleanerStore().jobs[.projects]?.items ?? []
        let projects = LuskoCleanerProject.all(items)
        suite.expect(projects.map(\.name) == ["parser", "MacTool", "shop-web"], "biggest first: \(projects.map(\.name))")
        suite.expect(projects.last?.items.map(LuskoCleanerProject.folder) == ["node_modules", ".next"], "and inside each")
        suite.expect(projects.map(\.isRecent) == [false, true, false], "the one in use says so")
        suite.expect(LuskoCleanerProject.quiet(items).map(LuskoCleanerProject.folder) == ["node_modules", ".next", "target"],
                     "one click leaves it out")
    }

    @MainActor private static func comesBack(_ suite: TestSuite) {
        let cases: [(String, [String], String?)] = [
            ("node_modules", ["package-lock.json"], "npm install"), ("node_modules", ["bun.lock"], "bun install"),
            ("node_modules", ["pnpm-lock.yaml"], "pnpm install"), ("node_modules", ["yarn.lock"], "yarn install"),
            (".next", ["bun.lockb"], "bun run build"), (".build", [], "swift build"), ("target", [], "cargo build"),
            ("Pods", [], "pod install"), ("build", [], nil), ("dist", [], nil), (".venv", [], "pip install"), ("env", ["uv.lock"], "uv sync"),
            ("venv", ["poetry.lock"], "poetry install")]
        for (folder, files, command) in cases {
            let said = LuskoCleanerProject.command(for: folder, has: files.contains)
            suite.expect(said == command, "\(folder) beside \(files) comes back with \(command ?? "its own build"), not \(said ?? "its own build")")
        }
    }

    @MainActor private static func browsers(_ suite: TestSuite) {
        let items = LuskoCleanerStore().jobs[.browsers]?.items ?? []
        let browsers = LuskoCleanerBrowserData.browsers(items)
        suite.expect(browsers.map(\.name) == ["Chrome", "Firefox", "Safari"], "one card each: \(browsers.map(\.name))")
        suite.expect(browsers.first?.profiles.map(\.id) == ["Default", "Profile 1"], "with its profiles")
        suite.expect(browsers.first?.profiles.first?.items.map(LuskoCleanerBrowserData.label) == ["History", "Tracking cookies"], "and data")
        suite.expect(browsers.map(\.isOpen) == [false, false, true], "an open one cannot be cleared")
        suite.expect(browsers.flatMap(\.items).count == items.count, "no row is lost")
        suite.expect(LuskoCleanerBrowserData.parts("browser:com.apple.Safari//history")?.data == "history"
                        && LuskoCleanerBrowserData.parts("/Users/x/file") == nil, "ids are read, paths are not")
    }
}
