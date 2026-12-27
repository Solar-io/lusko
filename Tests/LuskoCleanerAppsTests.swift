// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Uninstall, Startup and Disk Usage inside Cleaner, the part under the screens: the order and the ages of installed apps,
// what a startup row is called and whether it may be switched, the list System Events gives, and what Cleaner's rules leave
// out of a scan. Expected values are written out by hand; the scan runs on a temp tree.

import Foundation

enum LuskoCleanerAppsTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, @MainActor (TestSuite) -> Void)] = [
            ("everyLanguageHasEveryWord", words),
            ("appsStandInOrder", order),
            ("noRecordIsNotNeverOpened", noRecord),
            ("agesStepWhereTheyShould", ages),
            ("startupItemsHaveNames", names),
            ("onlyYourOwnItemsSwitch", switches),
            ("startupItemsStandInSections", sections),
            ("systemEventsListIsRead", loginApps),
            ("appsWithTheirOwnHelperAreFound", helpers),
            ("diskUsageLeavesOutWhatIsExcluded", exclusions),
            ("excludedItemsStay", kept)
        ]
        for (name, body) in cases {
            suite.run("LuskoCleanerAppsTests.\(name)") { MainActor.assumeIsolated { body(suite) } }
        }
    }

    // MARK: Words

    private static func entries(_ language: AppLanguage) -> [String: String] {
        Dictionary(uniqueKeysWithValues: Mirror(reflecting: LuskoCleanerAppsStrings.localized(language)).children.compactMap {
            guard let key = $0.label, let value = $0.value as? String else { return nil }
            return (key, value)
        })
    }

    private static func placeholders(_ line: String) -> [String] {
        let pattern = #/%(?:\d\$)?@/#
        return line.matches(of: pattern).map { String($0.output) }.sorted()
    }

    @MainActor private static func words(_ suite: TestSuite) {
        let english = entries(.enUS)
        suite.expect(english.count == 60, "the strings are read, \(english.count) of them")
        for language in AppLanguage.allCases {
            let own = entries(language)
            let forms: Int
            switch language {
            case .ru, .uk: forms = 3
            case .ja, .ko, .zhHans, .zhTW, .zhHK: forms = 1
            default: forms = 2
            }
            for (key, line) in english {
                let translated = own[key] ?? ""
                suite.expect(!translated.isEmpty, "\(language.rawValue).\(key) is empty")
                let all = translated.components(separatedBy: "|"), models = line.components(separatedBy: "|")
                suite.expect(all.count == (line.contains("|") ? forms : 1), "\(language.rawValue).\(key) has \(all.count) forms")
                for form in all {
                    suite.expect(placeholders(form) == placeholders(models[0]), "\(language.rawValue).\(key) places the same: \(form)")
                    suite.expect(form.components(separatedBy: "**").count == models[0].components(separatedBy: "**").count,
                                 "\(language.rawValue).\(key) marks the same bold part: \(form)")
                }
            }
        }
        let text = LuskoCleanerText(.enUS)
        suite.expect(text.counted(text.a.starts, 1) == "1 thing starts with your Mac", "one")
        suite.expect(text.counted(text.a.starts, 7) == "7 things start with your Mac", "many")
        suite.expect(LuskoCleanerText(.ru).counted(LuskoCleanerText(.ru).a.leftOut, 22).contains("22"), "Russian puts the count in")
    }

    // MARK: Installed apps

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static func ago(_ days: Double) -> LuskoInstalledApp.Opened { .on(now.addingTimeInterval(-days * 86_400)) }
    private static func app(_ name: String, _ opened: LuskoInstalledApp.Opened, _ bytes: Int64?) -> LuskoInstalledApp {
        LuskoInstalledApp(id: "/Applications/\(name).app", name: name, bundleID: "com.sample.\(name.lowercased())", opened: opened,
                          bytes: bytes)
    }

    private static let shelf = [
        app("Notes 10", ago(3), 50), app("Atlas", .noRecord, 900), app("Notes 2", ago(3), 50), app("Baker", ago(800), 200),
        app("Cello", .now, nil), app("Delta", ago(200), 4_000), app("Ember", ago(400), nil)
    ]

    @MainActor private static func order(_ suite: TestSuite) {
        func names(_ sort: LuskoAppSort) -> [String] { LuskoAppShelf.sorted(shelf, by: sort).map(\.name) }
        suite.expect(names(.opened) == ["Baker", "Ember", "Delta", "Notes 2", "Notes 10", "Cello", "Atlas"],
                     "longest unopened first, what is open now, then no record: \(names(.opened))")
        suite.expect(names(.size) == ["Delta", "Atlas", "Baker", "Notes 2", "Notes 10", "Cello", "Ember"],
                     "biggest first, not measured yet last: \(names(.size))")
        suite.expect(names(.name) == ["Atlas", "Baker", "Cello", "Delta", "Ember", "Notes 2", "Notes 10"],
                     "by name, 2 before 10: \(names(.name))")
        suite.expect(LuskoAppShelf.matching(shelf, "  NOTES ").count == 2, "a search ignores case and spaces around it")
        suite.expect(LuskoAppShelf.matching(shelf, "com.sample.atlas").map(\.name) == ["Atlas"], "a search finds a bundle id")
        suite.expect(LuskoAppShelf.matching(shelf, " ").count == shelf.count, "an empty search shows everything")
    }

    @MainActor private static func noRecord(_ suite: TestSuite) {
        let text = LuskoCleanerText(.enUS)
        suite.expect(text.opened(.noRecord, now: now) == "No record", "missing data says so: \(text.opened(.noRecord, now: now))")
        for language in AppLanguage.allCases {
            suite.expect(!LuskoCleanerText(language).opened(.noRecord, now: now).isEmpty, "\(language.rawValue) says it too")
        }
        suite.expect(!LuskoAppShelf.unopened(shelf, now: now).contains { $0.opened == .noRecord }, "no record never counts as unopened")
        suite.expect(LuskoAppShelf.unopened(shelf, now: now).map(\.name).sorted() == ["Baker", "Delta", "Ember"], "half a year counts")
        suite.expect(text.opened(.now, now: now) == "Open now", "running")
        suite.expect(text.opened(ago(0.4), now: now) == "Today", "less than a day")
        suite.expect(text.opened(.on(now.addingTimeInterval(9_000)), now: now) == "Today", "a date ahead of the clock is today")
        suite.expect(text.opened(ago(41), now: now) == "41 days ago", "days: \(text.opened(ago(41), now: now))")
        suite.expect(text.opened(ago(425), now: now) == "1 yr 2 mo ago", "years: \(text.opened(ago(425), now: now))")
    }

    @MainActor private static func ages(_ suite: TestSuite) {
        let steps: [(Double, LuskoAppAge)] = [
            (0, .recent), (179.9, .recent), (180, .halfYear), (364.9, .halfYear), (365, .oneYear), (729.9, .oneYear), (730, .twoYears)]
        for (days, age) in steps {
            suite.expect(LuskoAppShelf.age(ago(days), now: now) == age, "\(days) days is \(age)")
        }
        suite.expect(LuskoAppShelf.age(.now, now: now) == .recent && LuskoAppShelf.age(.noRecord, now: now) == .noRecord, "the rest")
        let groups = LuskoAppShelf.groups(shelf, now: now)
        suite.expect(groups.map(\.age) == [.twoYears, .oneYear, .halfYear, .recent, .noRecord], "groups, longest first")
        suite.expect(groups.reduce(0) { $0 + $1.apps.count } == shelf.count, "every app is in one group")
        suite.expect(groups.map(\.bytes) == [200, 0, 4_000, 100, 900], "a group adds up what is measured: \(groups.map(\.bytes))")
        suite.expect(LuskoAppShelf.groups([], now: now).isEmpty, "no apps, no groups")
        // 1, 1, 1, 3 apps, then one without a record.
        func rows(_ columns: Int) -> [[LuskoAppAge]] { LuskoAppShelf.rows(groups, columns: columns).map { $0.map(\.age) } }
        suite.expect(rows(6) == [[.twoYears, .oneYear, .halfYear, .recent], [.noRecord]], "all fit in six columns: \(rows(6))")
        suite.expect(rows(5) == [[.twoYears, .oneYear, .halfYear], [.recent], [.noRecord]], "a group is never split: \(rows(5))")
        suite.expect(rows(2) == [[.twoYears, .oneYear], [.halfYear], [.recent], [.noRecord]], "more apps than columns: \(rows(2))")
        suite.expect(rows(1).count == 5 && LuskoAppShelf.rows([], columns: 4).isEmpty, "one column, or nothing")
        suite.expect(LuskoAppAge.noRecord.shade == nil && LuskoAppAge.twoYears.shade == 3 && LuskoAppAge.recent.shade == 0,
                     "the longest wait has the strongest colour, no record has none")
    }

    // MARK: Startup

    private static let home = "/Users/me"
    private static func item(_ label: String, _ scope: LuskoLaunchItem.Scope = .yourAgents, missing: Bool = false, owner: String? = nil,
                             atLoad: Bool = true, always: Bool = false, disabledInFile: Bool = false, loaded: Bool = true,
                             disabled: Bool = false) -> LuskoLaunchItem {
        let folder = scope == .yourAgents ? "\(home)/Library/LaunchAgents" : scope == .allUsersAgents ? "/Library/LaunchAgents" : "/Library/LaunchDaemons"
        return LuskoLaunchItem(
            label: label, plistPath: "\(folder)/\(label).plist", scope: scope, program: "/usr/local/bin/x", programMissing: missing,
            ownerApp: owner, runAtLoad: atLoad, keepAlive: always, disabledInPlist: disabledInFile, isLoaded: loaded, runningPID: nil,
            launchdDisabled: disabled)
    }
    private static func row(_ item: LuskoLaunchItem) -> LuskoStartupRow { LuskoStartup.row(item, uid: 501, home: home) }

    @MainActor private static func names(_ suite: TestSuite) {
        let labels = [
            ("com.sample.folder-sync", "folder-sync"), ("com.docker.helper", "docker helper"), ("com.oldvendor.updater", "oldvendor updater"),
            ("com.google.keystone.agent", "keystone agent"), ("cloud.noet.backup.nightly", "backup nightly"), ("syncthing", "syncthing"),
            ("local.thing", "local.thing")]
        for (label, shown) in labels {
            suite.expect(LuskoStartup.title(label: label) == shown, "\(label) is \(LuskoStartup.title(label: label))")
        }
        suite.expect(row(item("com.docker.helper", owner: "Docker")).title == "Docker", "the app's name goes first")
        suite.expect(row(item("com.docker.helper", owner: "")).title == "docker helper", "an empty name is none")
    }

    @MainActor private static func switches(_ suite: TestSuite) {
        suite.expect(row(item("com.sample.sync")).canSwitch, "your own item")
        suite.expect(!row(item("com.sample.sync", .allUsersAgents)).canSwitch, "for everyone: only to look at")
        suite.expect(!row(item("com.sample.sync", .allUsersDaemons)).canSwitch, "a daemon: only to look at")
        suite.expect(!row(item("com.apple.something")).canSwitch, "Apple's: only to look at")
        suite.expect(row(item("com.sample.sync")).isOn, "loaded is on")
        suite.expect(!row(item("com.sample.sync", loaded: false, disabled: true)).isOn, "turned off is off")
        suite.expect(!row(item("com.sample.sync", disabledInFile: true, loaded: false)).isOn, "off in its file is off")
        suite.expect(row(item("com.sample.sync", disabledInFile: true, loaded: true)).isOn, "off in its file, loaded anyway")
        suite.expect(row(item("com.sample.sync", loaded: false)).isOn, "not loaded yet, but it will be at login")
    }

    @MainActor private static func sections(_ suite: TestSuite) {
        let rows = [
            row(item("com.sample.zeta")), row(item("com.sample.alpha", always: true)), row(item("com.sample.timer", atLoad: false)),
            row(item("com.sample.old", missing: true)), row(item("com.google.keystone.agent", .allUsersAgents)),
            row(item("com.sample.resting", loaded: false, disabled: true))]
        let parts = LuskoStartup.sections(rows)
        suite.expect(parts.map(\.section) == [.gone, .login, .needed, .locked], "sections in order")
        suite.expect(parts[1].rows.map(\.title) == ["alpha", "resting", "zeta"], "by name: \(parts[1].rows.map(\.title))")
        suite.expect(rows[1].when == .always && rows[0].when == .login && rows[2].when == .needed, "when each starts")
        suite.expect(LuskoStartup.starting(rows) == 4, "on and at login: \(LuskoStartup.starting(rows))")
        suite.expect(LuskoStartup.sections([]).isEmpty, "nothing, no sections")
        suite.expect(LuskoStartup.section(row(item("com.sample.gone", .allUsersAgents, missing: true))) == .locked,
                     "a leftover for everyone is still only to look at")
    }

    @MainActor private static func loginApps(_ suite: TestSuite) {
        let told = LuskoLoginApp.parse("Raycast\t/Applications/Raycast.app/\nbroken line\nAtlas\t/Applications/Atlas.app\n\t/Applications/No Name.app\n"
                                       + "Raycast\t/Applications/Raycast.app\nCloud\tmissing value\n")
        suite.expect(told.map(\.name) == ["Atlas", "No Name", "Raycast"], "read, once each, by name: \(told.map(\.name))")
        suite.expect(told.last?.path == "/Applications/Raycast.app", "without the slash at the end")
        suite.expect(LuskoLoginApp.parse("").isEmpty, "an empty list")
        suite.expect(!LuskoLoginApp.script.contains("delete") && !LuskoLoginApp.script.contains("make "), "the question only reads")
    }

    @MainActor private static func helpers(_ suite: TestSuite) {
        let carriers = [
            LuskoLoginApp.Carrier(name: "Vault", path: "/Applications/Vault.app", labels: ["com.vault.launcher"]),
            LuskoLoginApp.Carrier(name: "Idle", path: "/Applications/Idle.app", labels: ["com.idle.launcher"]),
            LuskoLoginApp.Carrier(name: "Known", path: "/Applications/Known.app", labels: ["com.known.agent"])]
        let found = LuskoLoginApp.helping(carriers, loaded: ["com.vault.launcher", "com.known.agent"], listed: ["com.known.agent"])
        suite.expect(found == [LuskoLoginApp(name: "Vault", path: "/Applications/Vault.app", helper: "com.vault.launcher")],
                     "only a loaded helper without a row of its own: \(found)")
        let both = LuskoLoginApp.joined([LuskoLoginApp(name: "Vault", path: "/Applications/Vault.app"),
                                         LuskoLoginApp(name: "Zed", path: "/Applications/Zed.app")],
                                        found + [LuskoLoginApp(name: "Mint", path: "/Applications/Mint.app", helper: "com.mint")])
        suite.expect(both.map(\.name) == ["Mint", "Vault", "Zed"], "both lists as one: \(both.map(\.name))")
    }

    // MARK: Disk Usage

    private static func tree() -> String {
        let base = NSTemporaryDirectory() + "lusko-cleaner-du-\(UUID().uuidString)"
        for (rel, bytes) in [("Movies/a.mov", 4_000), ("Movies/b.txt", 500), ("Models/big.gguf", 9_000), ("Models/deep/c.gguf", 700), ("top.mov", 60)] {
            let path = base + "/" + rel
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path, contents: Data(count: bytes))
        }
        return URL(fileURLWithPath: base).resolvingSymlinksInPath().path
    }

    @MainActor private static func exclusions(_ suite: TestSuite) {
        let root = tree()
        defer { try? FileManager.default.removeItem(atPath: root) }
        func scan(_ rules: LuskoCleanerRules?) -> LuskoDUResult {
            var options = LuskoDUScanOptions()
            options.home = "/nonexistent-home"
            options.leavesOut = rules.flatMap { LuskoDURules.leavesOut(LuskoCleanerRuleSet($0, home: root), root: root) }
            return LuskoDUScanner(root: root, options: options, cancel: LuskoDUCancel(), onProgress: nil).run()
        }
        let all = scan(nil)
        suite.expect(all.tree.bytes == 14_260 && all.leftOut == 0, "its own window counts everything: \(all.tree.bytes)")
        let folder = scan(LuskoCleanerRules(excludeFolders: ["~/Models"]))
        suite.expect(folder.tree.bytes == 4_560 && folder.leftOut == 1, "a folder is left out once: \(folder.tree.bytes), \(folder.leftOut)")
        suite.expect(LuskoDU.findNode(folder.tree, "Models") == nil, "and is not shown")
        let type = scan(LuskoCleanerRules(excludeTypes: ["*.gguf"]))
        suite.expect(type.tree.bytes == 4_560 && type.leftOut == 2, "a type leaves each file out: \(type.tree.bytes), \(type.leftOut)")
        suite.expect(LuskoDURules.leavesOut(LuskoCleanerRuleSet(LuskoCleanerRules(), home: root), root: root) == nil, "no exclusions, no questions")
        // Which folder to look through is chosen on the screen, so the include list has no say.
        let include = scan(LuskoCleanerRules(includeFolders: ["~/Movies"], includeTypes: ["*.txt"]))
        suite.expect(include.tree.bytes == 14_260 && include.leftOut == 0, "the include list does not count here")
        // Folders macOS would ask about stay closed, and the result names them.
        var options = LuskoDUScanOptions()
        options.home = root
        options.alsoClosed = ["Models"]
        let closed = LuskoDUScanner(root: root, options: options, cancel: LuskoDUCancel(), onProgress: nil).run()
        suite.expect(closed.tree.bytes == 4_560 && closed.notOpened == ["Models"], "kept closed: \(closed.tree.bytes), \(closed.notOpened)")
    }

    @MainActor private static func kept(_ suite: TestSuite) {
        let root = tree()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let rules = LuskoCleanerRuleSet(LuskoCleanerRules(excludeFolders: ["~/Models/deep"], excludeTypes: ["*.txt"]), home: root)
        suite.expect(LuskoDURules.keeps(rules, root + "/Models/deep", isFolder: true), "the excluded folder")
        suite.expect(LuskoDURules.keeps(rules, root + "/Models", isFolder: true), "a folder with an excluded one in it")
        suite.expect(LuskoDURules.keeps(rules, root + "/Movies", isFolder: true), "a folder with an excluded file in it")
        suite.expect(LuskoDURules.keeps(rules, root + "/Movies/b.txt", isFolder: false), "an excluded file")
        suite.expect(!LuskoDURules.keeps(rules, root + "/Movies/a.mov", isFolder: false), "any other file may go")
        suite.expect(!LuskoDURules.keeps(rules, root + "/Models/big.gguf", isFolder: false), "beside the excluded folder too")
        suite.expect(LuskoDURules.named("/System/Volumes/Data/Users/x/a") == "/Users/x/a" && LuskoDURules.named("/Users/x") == "/Users/x",
                     "the data volume's longer path is the same place")
    }
}
