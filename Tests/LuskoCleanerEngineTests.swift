// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the engine and the folder and file-type rules, on real scratch folders with an injected home. The Cleaner's own
// items go through the app's real `cleanSelected` against a scratch Trash; the person's files through a stand-in mover. One
// case uses a mounted disk image and the system's own Trash on it. Expected values are written out by hand.

import Darwin
import Foundation

enum LuskoCleanerEngineTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, @MainActor (TestSuite) -> Void)] = [
            ("typesAndWildcards", patterns),
            ("excludeAlwaysWins", excludeWins),
            ("includeNeverLiftsAProtection", protectedIncludes),
            ("unreadableRulesStopEverything", unreadable),
            ("wholeFoldersHonorExcludes", wholeFolders),
            ("rulesChangeWhatIsFound", rulesChangeScan),
            ("excludedSinceTheScanIsNotRemoved", excludedAfterScan),
            ("cleanerItemsExcludedSinceTheScanStay", junkExcludedAfterScan),
            ("trashWithAnExcludedFileIsNotEmptied", trashKept),
            ("oneJobLeavesTheOthers", oneJob),
            ("onlyReviewedRowsAreRemoved", reviewedOnly),
            ("theTrashIsMeasuredBeforeItIsErased", trashSize),
            ("lastCopyStaysAcrossJobs", lastCopy),
            ("changedSinceTheScanStays", changed),
            ("olderCleanupUndoesAfterRelaunch", undoOlder),
            ("journalKeepsTenAndTakesTheOldRecord", journal),
            ("noRecordNothingMoves", noRecord),
            ("finderMovesAreRechecked", recordingMover),
            ("ruleChangeHidesRowsAtOnce", hideAtOnce),
            ("includesOnlyNarrowWhatIsNotWalked", screenshots),
            ("findersAreHeldToTheRules", finders),
            ("aStoppedJobWasNotChecked", stopped),
            ("diskImageTrashAndUndo", diskImage),
            ("aTrashThatCannotBeReadIsEmptiedByFinder", unseenTrash),
        ]
        for (name, body) in cases {
            suite.run("LuskoCleanerEngineTests.\(name)") { MainActor.assumeIsolated { body(suite) } }
        }
    }

    // MARK: - Scratch

    private final class Box<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private struct Home {
        let path: String
        let rules = Box<LuskoCleanerRules?>(LuskoCleanerRules())
        init() {
            let base = NSTemporaryDirectory() + "lusko-engine-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: base + "/.Trash", withIntermediateDirectories: true)
            path = FilerDiscovery.realPath(base)
        }
        func full(_ relative: String) -> String { path + "/" + relative }
        @discardableResult
        func write(_ relative: String, bytes: Int = 8_192, like: String? = nil) -> String {
            let file = full(relative)
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent,
                                                     withIntermediateDirectories: true)
            let own = Data(((like ?? relative) + " ").utf8)
            var data = Data()
            while data.count < bytes { data += own }
            FileManager.default.createFile(atPath: file, contents: data.prefix(bytes))
            return file
        }
        func exists(_ relative: String) -> Bool { FilerDiscovery.exists(full(relative)) }
        func remove() { try? FileManager.default.removeItem(atPath: path) }
        var journal: LuskoCleanerJournal {
            LuskoCleanerJournal(folder: URL(fileURLWithPath: full(".data/cleanup-undo"), isDirectory: true),
                                legacy: URL(fileURLWithPath: full(".data/cleanup-undo.jsonl")))
        }
        func ruleSet(_ rules: LuskoCleanerRules) -> LuskoCleanerRuleSet { LuskoCleanerRuleSet(rules, home: path) }
    }

    private final class Mover: FilerMoving, @unchecked Sendable {
        let trashFolder: String
        var asked: [String] = []
        init(_ home: Home) { trashFolder = home.full(".Trash") }
        func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome { .refused("not used") }
        func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
            asked.append(request.fromPath)
            let to = trashFolder + "/" + UUID().uuidString + "-" + (request.fromPath as NSString).lastPathComponent
            guard rename(request.fromPath, to) == 0 else { return .failed("rename") }
            let op = LuskoRuleJournalOp(kind: .trash, from: request.fromPath, to: to, fileKey: LuskoRuleLiveProbe().fileKey(to))
            return .moved(FilerMoved(op: op, createdFolders: [], destination: to, sha: nil))
        }
    }

    /// The Cleaner's own items, removed by the app's real `cleanSelected`.
    @MainActor private final class Junk: LuskoCleanerOwnItems {
        let home: Home
        var listed: [(String, CleanerSupport.Category)] = []
        var scans = 0
        init(_ home: Home) { self.home = home }

        func scan(_ done: @escaping @MainActor ([LuskoCleanerFound], [CleanerSupport.Category: Int]) -> Void) {
            scans += 1
            done(listed.compactMap { relative, category in
                let path = home.full(relative)
                guard home.exists(relative) else { return nil }
                return LuskoCleanerFound(path: path, category: category, bytes: 10, detail: "com.example.gone",
                                         recommended: category == .logs, title: (relative as NSString).lastPathComponent)
            }, [:])
        }
        func stop() {}
        func clean(_ items: [LuskoCleanerFound], record: LuskoCleanupRecord,
                   done: @escaping @MainActor (LuskoCleanupCleanerNote, Set<String>) -> Void) {
            LuskoCleanupTests.CleanerState.FileManager.trash = home.full(".Trash")
            let cleaner = LuskoCleanupTests.Cleaner(record)
            let rules = home.rules, path = home.path
            cleaner.rules = { rules.value.map { LuskoCleanerRuleSet($0, home: path) } }
            cleaner.items = items.map {
                LuskoCleanupTests.CleanerState.Item(url: URL(fileURLWithPath: $0.path), category: $0.category)
            }
            cleaner.cleanSelected(escalate: true)
            CleanerScanFlowTests.Queue.drain()
            done(cleaner.lastPass, Set(items.map(\.path).filter { !FilerDiscovery.exists($0) }))
        }
    }

    @MainActor private struct Rig {
        let home: Home
        let junk: Junk
        let mover: Mover
        var environment: LuskoCleanerEnvironment

        init(_ home: Home) {
            self.home = home
            junk = Junk(home)
            mover = Mover(home)
            environment = LuskoCleanerEnvironment(junk: junk)
            let rules = home.rules
            environment.home = home.path
            environment.appSupport = home.full("OwnData")
            environment.loadRules = { rules.value }
            environment.saveRules = { rules.value = $0 }
            environment.journal = home.journal
            environment.runner = .inline
            environment.mover = mover
            environment.volumes = home.full("NoVolumes")
            environment.tune = { scan in
                scan.large.huge = 40_000
                scan.large.large = 40_000
                scan.duplicates.minimum = 4_000
            }
        }

        /// A new store on the same folders, as after a relaunch.
        func store() -> LuskoCleanerStore { LuskoCleanerStore(engine: LuskoCleanerEngine(environment)) }
    }

    @MainActor private static func items(_ store: LuskoCleanerStore, _ job: LuskoCleanerJob) -> [LuskoCleanerItem] {
        store.jobs[job]?.items ?? []
    }

    @MainActor private static func names(_ store: LuskoCleanerStore, _ job: LuskoCleanerJob) -> [String] {
        items(store, job).map { ($0.path! as NSString).lastPathComponent }.sorted()
    }

    @MainActor private static func ids(_ store: LuskoCleanerStore, _ job: LuskoCleanerJob, _ name: String...) -> Set<String> {
        Set(items(store, job).filter { name.contains(($0.path! as NSString).lastPathComponent) }.map(\.id))
    }

    private static func rules(include: [String] = ["~"], exclude: [String] = [], types: [String] = ["*"],
                              noTypes: [String] = []) -> LuskoCleanerRules {
        LuskoCleanerRules(includeFolders: include, excludeFolders: exclude, includeTypes: types, excludeTypes: noTypes)
    }

    // MARK: - Rules

    @MainActor private static func patterns(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for entry in ["iso", ".iso", "*.iso", "ISO"] {
            let set = home.ruleSet(rules(noTypes: [entry]))
            suite.expect(set.excludesFile(home.full("a/Disk.Iso")) && !set.excludesFile(home.full("a/disk.isox"))
                         && !set.excludesFile(home.full("a/iso")), "\(entry) means the iso extension")
        }
        let types = home.ruleSet(rules(noTypes: ["tar.gz", "jp*g", "m?v", "[x]"]))
        for (name, out) in [("b.tar.gz", true), ("b.gz", false), ("p.jpeg", true), ("p.jpg", true), ("p.jp.png", false),
                            ("f.mov", true), ("f.mooov", false), ("odd.[x]", true), ("odd.x", false)] {
            suite.expect(types.excludesFile(home.full(name)) == out, "type rules on \(name): excluded should be \(out)")
        }
        let folders = home.ruleSet(rules(exclude: ["node_modules", "*backup*", "~/Work/*/exports", "~/Photo?"]))
        for (name, out) in [("a/b/Node_Modules/x", true), ("a/node_modules", false), ("My Backups 2/f", true),
                            ("Work/one/exports/f", true), ("Work/one/two/exports/f", false), ("Work/exports/f", false),
                            ("Photos/f", true), ("Photo/f", false), ("Photoes/f", false)] {
            suite.expect(folders.excludesFile(home.full(name)) == out, "folder rules on \(name): excluded should be \(out)")
        }
        suite.expect(LuskoCleanerPattern.matches("caf?", LuskoCleanerPattern.fold("Café")), "? is one character, not one byte")
    }

    @MainActor private static func excludeWins(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Movies/keep/a.mov")
        home.write("Movies/b.mov")
        let set = home.ruleSet(rules(include: ["~/Movies", "~/Movies/keep"], exclude: ["~/Movies/keep"]))
        suite.expect(set.excludesFile(home.full("Movies/keep/a.mov")), "excluded although included by name")
        suite.expect(set.includesFile(home.full("Movies/b.mov")) && !set.excludesFile(home.full("Movies/b.mov")), "its neighbour is looked at")
        suite.expect(!set.includesFile(home.full("Documents/c.mov")), "nothing outside the include folders")
        suite.expect(set.roots == [home.full("Movies")], "one walk for nested includes: \(set.roots)")
        // Named through a link, the exclusion still covers where the files really are.
        try? FileManager.default.createSymbolicLink(atPath: home.full("shortcut"), withDestinationPath: home.full("Movies/keep"))
        suite.expect(home.ruleSet(rules(exclude: ["~/shortcut"])).excludesFile(home.full("Movies/keep/a.mov")), "a linked exclude holds")
    }

    @MainActor private static func protectedIncludes(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Code/app/.git/HEAD")
        home.write("Code/app/sub/f")
        let store = Rig(home).store()
        let closed = ["~/Library", "~/Library/Caches", "/", "/System", "/Applications", "~/Applications", "~/.ssh",
                      "~/Pictures/A.photoslibrary", "~/Code/app", "~/Code/app/sub", "~/x/node_modules", "/private/tmp", "~/../x"]
        let refused = store.setRules(rules(include: closed + ["~/Movies", "relative/path"]))
        suite.expect(Set(refused.keys) == Set(closed + ["relative/path"]), "refused: \(refused.keys.sorted())")
        suite.expect(store.rules.includeFolders == ["~/Movies"] && home.rules.value?.includeFolders == ["~/Movies"], "the rest is kept")
        suite.expect(home.ruleSet(rules(include: closed)).roots.isEmpty, "saved by hand, they are still not walked")
        let network: @Sendable (String) -> LuskoCleanerRootRefusal? = { _ in LuskoCleanerRuleSet.volumeRefusal(flags: 0) }
        suite.expect(LuskoCleanerRuleSet.refusal(entry: "/Volumes/Share/x", home: home.path, volume: network) == .network, "network disks")
        suite.expect(LuskoCleanerRuleSet.volumeRefusal(flags: UInt32(MNT_LOCAL)) == nil, "a local disk")
        // The gate holds even if a project got in.
        let gate = LuskoCleanupGate(home: home.path, appSupport: home.full("OwnData"), rules: home.ruleSet(rules()))
        if case .failure(let why) = gate.check(home.full("Code/app/sub/f")) { suite.expect(why == .protected, "a project file: \(why)") }
        else { suite.expect(false, "a project file passed the gate") }
    }

    @MainActor private static func unreadable(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        suite.expect(LuskoCleanerRules.decode("{nonsense") == nil && LuskoCleanerRules.decode(7) == nil, "junk is not rules")
        suite.expect(LuskoCleanerRules.decode(rules(exclude: ["a/b"]).saved) == nil, "an exclude nobody can act on")
        suite.expect(LuskoCleanerRules.decode("") == LuskoCleanerRules() && LuskoCleanerRules.decode(rules(noTypes: ["iso"]).saved)?.excludeTypes == ["iso"], "saved rules come back")
        home.write("Movies/big.mov", bytes: 100_000)
        home.write("Library/Logs/a.log")
        let rig = Rig(home)
        rig.junk.listed = [("Library/Logs/a.log", .logs)]
        let store = rig.store()
        store.scan([.large, .junk])
        let large = ids(store, .large, "big.mov"), junk = ids(store, .junk, "a.log")
        suite.expect(large.count == 1 && junk.count == 1, "found while the rules can be read")
        home.rules.value = nil
        store.clean(.large, reviewed: large)
        store.clean(.junk, reviewed: junk)
        suite.expect(home.exists("Movies/big.mov") && home.exists("Library/Logs/a.log"), "nothing is removed")
        store.scan([.large, .junk])
        for job in [LuskoCleanerJob.large, .junk] {
            if case .unavailable = store.jobs[job]?.phase {} else { suite.expect(false, "\(job) says it cannot look") }
            suite.expect(items(store, job).isEmpty, "\(job) lists nothing")
        }
        _ = store.setRules(rules())
        store.scan([.large])
        suite.expect(names(store, .large) == ["big.mov"], "reset rules work again")
    }

    @MainActor private static func wholeFolders(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Caches/app/deep/disk.iso")
        home.write("Library/Caches/plain/x.bin")
        let cache = home.full("Library/Caches/app")
        for (label, wanted) in [("above", rules(exclude: ["~/Library"])), ("equal", rules(exclude: ["~/Library/Caches/app"])),
                                ("inside", rules(exclude: ["deep"])), ("type", rules(noTypes: ["iso"]))] {
            suite.expect(home.ruleSet(wanted).keeps(cache), "an exclusion \(label) keeps the folder")
        }
        suite.expect(!home.ruleSet(rules(types: ["mov"], noTypes: ["iso"])).keeps(home.full("Library/Caches/plain")),
                     "include types do not narrow whole folders")
        chmod(home.full("Library/Caches/plain"), 0)
        suite.expect(home.ruleSet(rules(noTypes: ["iso"])).keeps(home.full("Library/Caches/plain")), "what cannot be listed is kept")
        chmod(home.full("Library/Caches/plain"), 0o755)
    }

    // MARK: - Engine

    @MainActor private static func rulesChangeScan(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["Movies/film.mov", "Movies/raw/take.mov", "Movies/disk.iso", "Documents/scan.pdf", "node_modules/x.mov"] {
            home.write(name, bytes: 100_000)
        }
        let rig = Rig(home)
        let store = rig.store()
        store.scan([.large])
        suite.expect(names(store, .large) == ["disk.iso", "film.mov", "scan.pdf", "take.mov"], "by default: \(names(store, .large))")
        _ = store.setRules(rules(include: ["~/Movies"], exclude: ["raw"], noTypes: ["*.iso"]))
        store.scan([.large])
        suite.expect(names(store, .large) == ["film.mov"], "with rules: \(names(store, .large))")
        suite.expect(store.jobs[.large]?.skippedByRules == 2, "the folder and the iso were hidden: \(store.jobs[.large]?.skippedByRules ?? -1)")
        _ = store.setRules(rules(types: ["pdf"]))
        store.scan([.large])
        suite.expect(names(store, .large) == ["scan.pdf"], "include types narrow: \(names(store, .large))")
    }

    @MainActor private static func excludedAfterScan(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Movies/keep/a.mov", bytes: 100_000)
        home.write("Movies/b.mov", bytes: 120_000)
        let rig = Rig(home)
        let store = rig.store()
        store.scan([.large])
        let reviewed = ids(store, .large, "a.mov", "b.mov")
        // Saved behind the store's back, as an imported backup would.
        home.rules.value = rules(exclude: ["~/Movies/keep"])
        store.clean(.large, reviewed: reviewed)
        suite.expect(home.exists("Movies/keep/a.mov") && !home.exists("Movies/b.mov"), "only the file the rules allow moved")
        suite.expect(rig.mover.asked == [home.full("Movies/b.mov")], "the mover never saw the excluded one: \(rig.mover.asked)")
        suite.expect(store.jobs[.large]?.last?.removed == 1
                     && store.jobs[.large]?.last?.left.map(\.reason) == [LuskoCleanerEngineStrings.enUS.excluded],
                     "and it says why: \(store.jobs[.large]?.last?.left ?? [])")
    }

    @MainActor private static func junkExcludedAfterScan(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Caches/app/disk.iso")
        home.write("Library/Logs/a.log")
        let rig = Rig(home)
        rig.junk.listed = [("Library/Caches/app", .caches), ("Library/Logs/a.log", .logs)]
        let store = rig.store()
        store.scan([.junk])
        let reviewed = Set(items(store, .junk).map(\.id))
        home.rules.value = rules(noTypes: ["iso"])
        store.clean(.junk, reviewed: reviewed)
        suite.expect(home.exists("Library/Caches/app/disk.iso") && !home.exists("Library/Logs/a.log"), "the folder holding an iso stayed")
        // The app's own clean refuses it too, whoever calls it.
        var moved = false
        rig.junk.clean([LuskoCleanerFound(path: home.full("Library/Caches/app"), category: .caches, bytes: 1, detail: "",
                                          recommended: true, title: "app")],
                       record: home.journal.newRecord(job: .junk).record) { _, gone in moved = !gone.isEmpty }
        suite.expect(!moved && home.exists("Library/Caches/app/disk.iso"), "cleanSelected asks the rules itself")
    }

    @MainActor private static func trashKept(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write(".Trash/old.iso")
        let rig = Rig(home)
        rig.junk.listed = [(".Trash", .trash)]
        let store = rig.store()
        store.scan([.trash])
        let reviewed = Set(items(store, .trash).map(\.id))
        home.rules.value = rules(noTypes: ["iso"])
        store.clean(.trash, reviewed: reviewed)
        suite.expect(home.exists(".Trash/old.iso"), "the Trash holding an excluded file is not emptied")
        rig.junk.clean([LuskoCleanerFound(path: home.full(".Trash"), category: .trash, bytes: 1, detail: "",
                                          recommended: false, title: "Trash")],
                       record: home.journal.newRecord(job: .trash).record) { _, _ in }
        suite.expect(home.exists(".Trash/old.iso"), "not by cleanSelected either")
        // Emptying takes every disk's Trash, so an excluded file in another disk's holds it back too.
        home.write("Volumes/Disk/.Trashes/\(getuid())/far.vmdk")
        let other = home.ruleSet(rules(noTypes: ["vmdk"]))
        suite.expect(!other.permits(home.full(".Trash"), emptying: true, volumes: home.full("Volumes"))
                     && other.permits(home.full(".Trash"), emptying: true, volumes: home.full("None")), "another disk's Trash counts")
        home.rules.value = rules()
        store.clean(.trash, reviewed: reviewed)
        suite.expect(!home.exists(".Trash/old.iso"), "without the rule it is emptied")
    }

    @MainActor private static func unseenTrash(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write(".Trash/old.iso")
        home.write("Library/Logs/a.log")
        let trash = home.full(".Trash")
        var rig = Rig(home)
        rig.junk.listed = [("Library/Logs/a.log", .logs)]
        let answer = Box(LuskoCleanerTrashAnswer.refused)
        let asked = Box(0)
        rig.environment.emptyTrash = {
            asked.value += 1
            if answer.value == .emptied {
                chmod(trash, 0o700)
                for name in (try? FileManager.default.contentsOfDirectory(atPath: trash)) ?? [] {
                    try? FileManager.default.removeItem(atPath: trash + "/" + name)
                }
            }
            return answer.value
        }
        let store = rig.store()
        store.scan([.junk])
        store.clean(.junk, reviewed: ids(store, .junk, "a.log"))
        suite.expect(store.passes.count == 1, "something of Lusko's is in the Trash: \(store.passes.count)")
        chmod(trash, 0o000)
        defer { chmod(trash, 0o700) }
        store.scan([.trash])
        suite.expect(store.jobs[.trash]?.phase == .needsAccess, "the Trash cannot be read")

        store.emptyTrashUnseen()
        suite.expect(asked.value == 1 && store.jobs[.trash]?.phase == .needsAccess
                     && store.jobs[.trash]?.notes == [LuskoCleanerEngineStrings.enUS.finderRefused],
                     "a refusal says which permission is missing: \(store.jobs[.trash]?.notes ?? [])")
        home.rules.value = rules(noTypes: ["vmdk"])
        store.emptyTrashUnseen()
        suite.expect(asked.value == 1, "with something to leave out that cannot be checked, Finder is not asked")
        home.rules.value = rules()

        answer.value = .emptied
        store.emptyTrashUnseen()
        suite.expect(asked.value == 2 && !home.exists(".Trash/old.iso") && store.jobs[.trash]?.phase == .ready,
                     "Finder emptied it")
        suite.expect(store.passes.isEmpty, "and Undo no longer offers what was erased")
    }

    @MainActor private static func seeded(_ home: Home) -> (Rig, LuskoCleanerStore) {
        home.write("Library/Logs/a.log")
        home.write("Library/Logs/b.log")
        home.write("Movies/big.mov", bytes: 100_000)
        home.write("Movies/big2.mov", bytes: 90_000)
        home.write("Documents/twin.bin", bytes: 20_000, like: "twin")
        home.write("Downloads/twin.bin", bytes: 20_000, like: "twin")
        let rig = Rig(home)
        rig.junk.listed = [("Library/Logs/a.log", .logs), ("Library/Logs/b.log", .logs)]
        let store = rig.store()
        store.scan([.junk, .large, .duplicates])
        return (rig, store)
    }

    @MainActor private static func trashSize(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write(".Trash/old.bin", bytes: 30_000)
        home.write("Movies/big.mov", bytes: 100_000)
        let rig = Rig(home)
        rig.junk.listed = [(".Trash", .trash)]
        let store = rig.store(), nav = LuskoCleanerNav()
        nav.scan([.trash, .large], store: store)
        let before = items(store, .trash).first?.bytes ?? 0, file = items(store, .large).first?.bytes ?? 0
        suite.expect(before > 0 && file > 0, "both are measured: \(before), \(file)")
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        suite.expect(items(store, .trash).first?.bytes == before + file, "what went in counts: \(items(store, .trash).first?.bytes ?? 0)")
        let scans = rig.junk.scans
        nav.go(.job(.trash), store: store)
        suite.expect(rig.junk.scans == scans + 1, "coming to the Trash measures it again")
        nav.go(.overview, store: store)
        nav.go(.job(.trash), store: store)
        suite.expect(rig.junk.scans == scans + 1, "once, while nothing else changed")
        let measured = items(store, .trash).first?.bytes ?? 0
        if let pass = store.passes.first { store.undo(pass.id) }
        suite.expect(home.exists("Movies/big.mov") && items(store, .trash).first?.bytes == max(0, measured - file), "an Undo takes it back out")
        nav.go(.job(.trash), store: store)
        suite.expect(rig.junk.scans == scans + 2, "and is measured too")
        rig.junk.listed = []
        store.scan([.trash])
        suite.expect(items(store, .trash).isEmpty, "an empty Trash has no row")
        rig.junk.listed = [(".Trash", .trash)]
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        suite.expect(!home.exists("Movies/big.mov") && items(store, .trash).first?.bytes == 10, "until something goes in: then it is measured by itself")
    }

    @MainActor private static func oneJob(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        store.setTicked(true, ids: ids(store, .large, "big.mov"), in: .large)
        store.setTicked(true, ids: Set(items(store, .duplicates).map(\.id)), in: .duplicates)
        let duplicates = items(store, .duplicates), junk = items(store, .junk)
        suite.expect(duplicates.count == 2 && duplicates.filter(\.ticked).count == 1, "one of the twins is ticked")
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        suite.expect(!home.exists("Movies/big.mov") && home.exists("Movies/big2.mov"), "that file moved")
        suite.expect(home.exists("Documents/twin.bin") && home.exists("Downloads/twin.bin") && home.exists("Library/Logs/a.log"),
                     "other jobs' ticks did not")
        suite.expect(items(store, .duplicates) == duplicates && items(store, .junk) == junk, "their rows and ticks are as before")
        suite.expect(names(store, .large) == ["big2.mov"] && store.jobs[.large]?.phase == .ready, "only the gone row left")
    }

    @MainActor private static func reviewedOnly(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        suite.expect(items(store, .junk).filter(\.ticked).count == 2 && !items(store, .large).contains(where: \.ticked), "safe groups start ticked")
        store.clean(.junk, reviewed: ids(store, .junk, "a.log"))
        suite.expect(!home.exists("Library/Logs/a.log") && home.exists("Library/Logs/b.log"), "ticked but not reviewed stays")
        store.clean(.large, reviewed: ids(store, .junk, "b.log"))
        suite.expect(home.exists("Library/Logs/b.log") && home.exists("Movies/big.mov"), "another job's ids remove nothing")
    }

    @MainActor private static func lastCopy(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        suite.expect(names(store, .duplicates) == ["twin.bin", "twin.bin"] && !names(store, .large).contains("twin.bin"), "one path, one job")
        let all = Set(items(store, .duplicates).map(\.id))
        store.clean(.duplicates, reviewed: all)
        suite.expect(home.exists("Documents/twin.bin") && home.exists("Downloads/twin.bin"), "a review of every copy moves none")
        store.clean(.duplicates, reviewed: ids(store, .duplicates, "twin.bin").filter { $0.contains("/Downloads/") })
        suite.expect(home.exists("Documents/twin.bin") && !home.exists("Downloads/twin.bin"), "the extra copy moved")
        suite.expect(items(store, .duplicates).isEmpty, "a group of one is no group")
        store.clean(.duplicates, reviewed: all)
        suite.expect(home.exists("Documents/twin.bin"), "and cannot be taken next")
    }

    @MainActor private static func changed(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        let reviewed = ids(store, .large, "big.mov")
        let junk = ids(store, .junk, "a.log")
        home.write("Movies/big.mov", bytes: 70_000)
        try? FileManager.default.removeItem(atPath: home.full("Library/Logs/a.log"))
        home.write("Library/Logs/a.log", bytes: 5)
        store.clean(.large, reviewed: reviewed)
        store.clean(.junk, reviewed: junk)
        suite.expect(home.exists("Movies/big.mov") && home.exists("Library/Logs/a.log"), "changed files stay")
        suite.expect(store.jobs[.large]?.last?.left.count == 1 && store.jobs[.junk]?.last?.left.count == 1, "with a reason")
        suite.expect(store.passes.isEmpty, "and no empty cleanup is listed")
    }

    @MainActor private static func undoOlder(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (rig, store) = seeded(home)
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        usleep(5_000)
        store.clean(.junk, reviewed: ids(store, .junk, "a.log"))
        suite.expect(store.passes.map(\.job) == [.junk, .large], "newest first: \(store.passes.map(\.job))")
        let again = rig.store()
        suite.expect(again.passes.map(\.job) == [.junk, .large] && again.passes.map(\.count) == [1, 1], "they survive a relaunch")
        again.undo(again.passes[1].id)
        suite.expect(home.exists("Movies/big.mov") && !home.exists("Library/Logs/a.log"), "the older one came back, only it")
        suite.expect(again.undoResult?.restored.count == 1 && again.passes.map(\.job) == [.junk], "and left the list")
        store.scan([.large])
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        store.undo(store.passes[0].id)
        suite.expect(names(store, .large) == ["big.mov", "big2.mov"] && !items(store, .large).contains(where: \.ticked),
                     "in the same session the row returns unticked")
    }

    @MainActor private static func journal(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let journal = home.journal
        let old = LuskoCleanupMoved(from: home.full("Movies/old.mov"), to: home.full(".Trash/old.mov"), bytes: 7)
        try? FileManager.default.createDirectory(atPath: home.full(".data"), withIntermediateDirectories: true)
        LuskoCleanupRecord(url: journal.legacy!).replace(with: [old])
        journal.importLegacy()
        suite.expect(journal.passes().map(\.bytes) == [7] && !home.exists(".data/cleanup-undo.jsonl"), "the old record is the first")
        for number in 1...11 {
            let pass = journal.newRecord(job: .large, date: Date(timeIntervalSinceNow: Double(number) * 10))
            pass.record.replace(with: [LuskoCleanupMoved(from: "/f\(number)", to: "/t\(number)", bytes: Int64(number * 100))])
        }
        journal.trim()
        suite.expect(journal.passes().map(\.bytes) == [1100, 1000, 900, 800, 700, 600, 500, 400, 300, 200], "ten kept: \(journal.passes().map(\.bytes))")
        journal.prune()
        suite.expect(journal.passes().isEmpty, "after emptying, what is gone is no longer offered")
    }

    @MainActor private static func noRecord(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        // A file where the folder should be, so no record can be written.
        home.write(".data/cleanup-undo", bytes: 1)
        store.clean(.large, reviewed: ids(store, .large, "big.mov"))
        store.clean(.junk, reviewed: ids(store, .junk, "a.log"))
        suite.expect(home.exists("Movies/big.mov") && home.exists("Library/Logs/a.log"), "nothing moves without a record")
        suite.expect(store.jobs[.junk]?.last?.left.map(\.reason) == [LuskoCleanupStrings.enUS.noRecord], "and it says so")
        // A record that looks writable and is not: the first move goes straight back and no other is tried.
        try? FileManager.default.createDirectory(atPath: home.full("stuck.jsonl"), withIntermediateDirectories: true)
        LuskoCleanupTests.CleanerState.FileManager.trash = home.full(".Trash")
        let cleaner = LuskoCleanupTests.Cleaner(LuskoCleanupRecord(url: URL(fileURLWithPath: home.full("stuck.jsonl"))))
        cleaner.items = ["Library/Logs/a.log", "Library/Logs/b.log"].map {
            LuskoCleanupTests.CleanerState.Item(url: URL(fileURLWithPath: home.full($0)))
        }
        cleaner.cleanSelected(escalate: true)
        CleanerScanFlowTests.Queue.drain()
        suite.expect(home.exists("Library/Logs/a.log") && home.exists("Library/Logs/b.log") && cleaner.phase == .done(freed: 0, failed: 2),
                     "the Cleaner's own clean puts it back and stops: \(cleaner.phase)")
    }

    @MainActor private static func recordingMover(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Work/app/build/out.iso")
        let folder = home.full("Work/app/build")
        let identity = LuskoCleanupStat.read(folder)!.identity
        let box = home.rules, path = home.path, trash = home.full(".Trash/build")
        func mover(_ record: LuskoCleanupRecord) -> LuskoCleanerRecordingMover {
            LuskoCleanerRecordingMover(record: record, rules: { box.value.map { LuskoCleanerRuleSet($0, home: path) } },
                                       words: .enUS, cleanup: .enUS,
                                       trashItem: { rename($0, trash) == 0 ? trash : nil })
        }
        let record = home.journal.newRecord(job: .projects).record
        home.rules.value = rules(noTypes: ["iso"])
        suite.expect(mover(record).trash(folder, expected: identity, bytes: 1, stillAllowed: { true }) != nil, "excluded content")
        home.rules.value = rules()
        suite.expect(mover(record).trash(folder, expected: identity, bytes: 1, stillAllowed: { false }) != nil, "no longer allowed")
        var other = identity
        other.inode += 1
        suite.expect(mover(record).trash(folder, expected: other, bytes: 1, stillAllowed: { true }) != nil, "not the folder scanned")
        home.rules.value = nil
        suite.expect(mover(record).trash(folder, expected: identity, bytes: 1, stillAllowed: { true }) != nil, "unreadable rules")
        home.rules.value = rules()
        suite.expect(home.exists("Work/app/build/out.iso"), "all of those left it")
        // The record breaks between the check and the write: the folder goes back.
        let broken = home.journal.newRecord(job: .projects).record
        let spoiling = LuskoCleanerRecordingMover(record: broken, rules: { LuskoCleanerRuleSet(LuskoCleanerRules(), home: path) },
                                                  words: .enUS, cleanup: .enUS, trashItem: { from in
            try? FileManager.default.createDirectory(at: broken.url, withIntermediateDirectories: true)
            return rename(from, trash) == 0 ? trash : nil
        })
        suite.expect(spoiling.trash(folder, expected: identity, bytes: 1, stillAllowed: { true }) == LuskoCleanupStrings.enUS.noRecord,
                     "a failed record is said")
        suite.expect(home.exists("Work/app/build/out.iso") && spoiling.movedPaths.isEmpty, "and the folder is back")
        suite.expect(mover(record).trash(folder, expected: identity, bytes: 1, stillAllowed: { true }) == nil && !home.exists("Work/app/build"),
                     "with everything in order it moves")
        suite.expect(record.load().map(\.from) == [folder], "and is recorded")
    }

    @MainActor private static func hideAtOnce(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let (_, store) = seeded(home)
        _ = store.setRules(rules(exclude: ["Downloads"], noTypes: ["log"]))
        suite.expect(items(store, .junk).isEmpty && items(store, .duplicates).isEmpty, "excluded rows leave at once")
        suite.expect(names(store, .large) == ["big.mov", "big2.mov"], "others stay")
        suite.expect(store.jobs[.junk]?.skippedByRules == 2, "counted: \(store.jobs[.junk]?.skippedByRules ?? -1)")
        _ = store.setRules(rules())
        suite.expect(store.jobs[.large]?.notes.contains(LuskoCleanerEngineStrings.enUS.scanAgain) == true, "asks for a scan")
    }

    @MainActor private static func screenshots(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Movies/x.png")
        suite.expect(home.ruleSet(rules()).permits("/Volumes/Shots/s.png", looked: true), "a screenshot folder elsewhere, by default")
        suite.expect(!home.ruleSet(rules(include: ["~/Movies"])).permits(home.full("Desktop/s.png"), looked: true), "narrowed away")
        suite.expect(home.ruleSet(rules(include: ["~/Movies"])).permits(home.full("Movies/x.png"), looked: true), "still included")
        suite.expect(home.ruleSet(rules(include: ["~/Movies"])).permits(home.full("Library/Caches/c")), "fixed places ignore includes")
    }

    private struct Finder: LuskoCleanerSource {
        var job: LuskoCleanerJob { .projects }
        var paths: [String]
        var cleaned: @Sendable ([String]) -> Void
        func scan(rules: LuskoCleanerRules, cancel: LuskoDUCancel,
                  found: ([LuskoCleanerItem]) -> Void) -> LuskoCleanerJobState.Phase {
            found(paths.map {
                LuskoCleanerItem(id: $0, job: .projects, section: "p", title: ($0 as NSString).lastPathComponent, detail: "",
                                 path: $0, identity: LuskoCleanupStat.read($0)?.identity, bytes: 1, ticked: true)
            })
            return .ready
        }
        func clean(_ items: [LuskoCleanerItem], mover: any LuskoCleanerMoving,
                   progress: (Int) -> Void) -> LuskoCleanerPassResult {
            cleaned(items.map(\.title))
            return LuskoCleanerPassResult(removed: 0, bytes: 0, left: items.map { .init(title: $0.title, reason: "no") })
        }
    }

    @MainActor private static func finders(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Code/a/target/x.bin")
        home.write("Code/b/target/disk.iso")
        let asked = Box<[[String]]>([])
        var rig = Rig(home)
        rig.environment.sources = [Finder(paths: [home.full("Code/a"), home.full("Code/b")],
                                          cleaned: { asked.value.append($0) })]
        home.rules.value = rules(noTypes: ["iso"])
        let store = rig.store()
        store.scan([.projects])
        suite.expect(names(store, .projects) == ["a"] && store.jobs[.projects]?.skippedByRules == 1, "not listed: \(names(store, .projects))")
        suite.expect(!items(store, .projects).contains(where: \.ticked), "nothing from a finder starts ticked")
        let reviewed = Set(items(store, .projects).map(\.id))
        home.rules.value = rules(exclude: ["a"])
        store.clean(.projects, reviewed: reviewed)
        suite.expect(asked.value.isEmpty && store.jobs[.projects]?.last?.left.count == 1, "nor handed to the finder to remove")
    }

    @MainActor private static func stopped(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Code/a/target/x.bin")
        let held = Box<[@Sendable () -> Void]>([])
        var rig = Rig(home)
        rig.environment.sources = [Finder(paths: [home.full("Code/a")], cleaned: { _ in })]
        rig.environment.runner = LuskoCleanerRunner(background: { held.value.append($0) },
                                                    main: { work in MainActor.assumeIsolated(work) })
        let store = rig.store()
        let jobs: Set<LuskoCleanerJob> = [.projects, .large, .photos]
        store.scan(jobs)
        store.stop()
        // What the cancelled scans still report when they unwind changes nothing.
        for work in held.value { work() }
        suite.expect(!held.value.isEmpty, "the scans were under way")
        for job in jobs {
            let state = store.jobs[job]
            suite.expect(state?.phase == .notScanned && state?.items.isEmpty == true && state?.notes.isEmpty == false,
                         "\(job.rawValue) was not checked: \(String(describing: state?.phase))")
        }
    }

    // MARK: - Another disk

    private static func hdiutil(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    @MainActor private static func diskImage(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let name = "LuskoTest-\(UUID().uuidString.prefix(8))"
        let image = home.full("disk.dmg"), volume = "/Volumes/\(name)"
        guard hdiutil(["create", "-size", "20m", "-fs", "APFS", "-volname", name, image]), hdiutil(["attach", image, "-nobrowse"]) else {
            suite.expect(false, "the disk image could not be made or mounted")
            return
        }
        defer { _ = hdiutil(["detach", volume, "-force"]) }
        FileManager.default.createFile(atPath: volume + "/far.mov", contents: Data(repeating: 7, count: 100_000))
        home.rules.value = rules(include: [volume])
        var rig = Rig(home)
        rig.environment.mover = FilerMover()
        let store = rig.store()
        store.scan([.large])
        suite.expect(items(store, .large).map(\.path) == [volume + "/far.mov"], "an include folder on another disk is walked: \(names(store, .large))")
        store.clean(.large, reviewed: Set(items(store, .large).map(\.id)))
        suite.expect(!FilerDiscovery.exists(volume + "/far.mov") && store.passes.count == 1,
                     "moved to that disk's Trash: \(store.jobs[.large]?.last?.left ?? [])")
        let again = rig.store()
        if let pass = again.passes.first { again.undo(pass.id) }
        suite.expect(FilerDiscovery.exists(volume + "/far.mov"), "and Undo brings it back: \(again.undoResult?.kept.map(\.reason) ?? [])")
    }
}
