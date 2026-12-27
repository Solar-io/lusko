// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the contract: what the screens are promised by the store, on its sample data, and the rules key in settings
// backup. Nothing on disk is read or moved.

import Foundation

enum LuskoCleanerContractTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, @MainActor (TestSuite) -> Void)] = [
            ("sampleStates", states),
            ("cleaningOneJobLeavesTheOthers", oneJob),
            ("lastCopyCannotBeTickedOrCleaned", lastCopy),
            ("undoBringsAPassBack", undo),
            ("permanentItemsOfferNoUndo", permanent),
            ("protectedIncludeIsRefused", refusal),
            ("rulesTravelInBackup", backup),
        ]
        for (name, body) in cases {
            suite.run("LuskoCleanerContractTests.\(name)") { MainActor.assumeIsolated { body(suite) } }
        }
    }

    @MainActor private static func ids(_ store: LuskoCleanerStore, _ job: LuskoCleanerJob,
                                       where match: (LuskoCleanerItem) -> Bool = { _ in true }) -> Set<String> {
        Set((store.jobs[job]?.items ?? []).filter(match).map(\.id))
    }

    @MainActor private static func states(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        for job in LuskoCleanerJob.allCases {
            let items = store.jobs[job]?.items ?? []
            suite.expect(!items.isEmpty, "\(job.rawValue) has sample rows")
            suite.expect(Set(items.map(\.id)).count == items.count && items.allSatisfy { $0.job == job },
                         "\(job.rawValue) rows are its own, with distinct ids")
            if job != .junk { suite.expect(!items.contains(where: \.ticked), "\(job.rawValue) starts unticked") }
        }
        let before = LuskoCleanerStore(sample: .beforeScan)
        suite.expect(before.jobs[.junk]?.phase == .notScanned && before.passes.isEmpty, "before a scan there is nothing")
        before.scan([.junk])
        suite.expect(before.jobs[.junk]?.phase == .ready && before.jobs[.large]?.phase == .notScanned,
                     "a scan of one job fills only that job")
        let scanning = LuskoCleanerStore(sample: .scanning)
        scanning.stop()
        suite.expect(scanning.jobs[.junk]?.phase == .ready, "Stop ends a scan")
        suite.expect(LuskoCleanerStore(sample: .needsAccess).jobs[.backups]?.phase == .needsAccess, "locked backups")
    }

    @MainActor private static func oneJob(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        let large = ids(store, .large) { $0.title == "wedding-4k-master.mov" }
        store.setTicked(true, ids: large, in: .large)
        let others = store.jobs.filter { $0.key != .junk }
        let count = store.jobs[.junk]?.items.count ?? 0
        let reviewed = ids(store, .junk) { $0.title == "Slack" }
        // An id from another job in the reviewed set must not reach that job.
        store.clean(.junk, reviewed: reviewed.union(large))
        suite.expect(large.count == 1 && store.jobs[.junk]?.items.count == count - 1, "exactly the reviewed row left")
        suite.expect(store.jobs[.junk]?.last == LuskoCleanerPassResult(removed: 1, bytes: 734_000_000, left: []),
                     "the result says what went")
        suite.expect(store.jobs.filter { $0.key != .junk } == others, "other jobs keep their results and ticks")
    }

    @MainActor private static func lastCopy(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        let group = ids(store, .duplicates) { $0.section == "d0" }
        store.setTicked(true, ids: group, in: .duplicates)
        let rows = store.jobs[.duplicates]?.items.filter { $0.section == "d0" } ?? []
        suite.expect(rows.filter(\.ticked).count == 2, "two of three copies can be ticked")
        suite.expect(rows.first { !$0.ticked }.map { !$0.canTick && $0.marks.contains(.suggestedKeep) } == true,
                     "the suggested copy stays, and its box is off")
        let photos = ids(store, .photos) { $0.section == "Bike" }
        store.clean(.photos, reviewed: photos)
        suite.expect(store.jobs[.photos]?.last?.removed == 1 && store.jobs[.photos]?.last?.left.count == 1,
                     "a whole group reviewed still keeps one")
        suite.expect(ids(store, .photos) { $0.section == "Bike" }.isEmpty, "a group of one is no longer listed")
    }

    @MainActor private static func undo(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        suite.expect(store.passes.count == 3, "the sample lists past cleanups")
        let all = ids(store, .photos)
        store.clean(.photos, reviewed: ids(store, .photos) { $0.title == "bike0b.jpg" })
        store.clean(.junk, reviewed: ids(store, .junk) { $0.title == "Slack" })
        suite.expect(store.passes.count == 5 && store.passes.first?.job == .junk, "newest first")
        guard store.passes.count == 5 else { return }
        store.undo(store.passes[1].id)
        suite.expect(ids(store, .photos) == all, "the older pass came back, with its group")
        suite.expect(store.undoResult?.restored.count == 1 && store.passes.count == 4, "one file restored, pass gone")
        suite.expect(ids(store, .junk) { $0.title == "Slack" }.isEmpty, "the newer pass stays cleaned")
    }

    @MainActor private static func permanent(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        let passes = store.passes
        store.clean(.trash, reviewed: ids(store, .trash))
        suite.expect(store.passes == passes, "emptying the Trash offers no Undo")
        suite.expect(store.disk?.free == 51_540_000_000, "and frees the space")
        store.scan([.trash])
        suite.expect(store.jobs[.trash]?.items.isEmpty == true, "a rescan does not bring it back")
    }

    @MainActor private static func refusal(_ suite: TestSuite) {
        let store = LuskoCleanerStore()
        var rules = LuskoCleanerRules()
        rules.includeFolders = ["~", "~/Library/Caches", "/Volumes/Media"]
        rules.excludeFolders = ["~/Library"]
        let refused = store.setRules(rules)
        suite.expect(Array(refused.keys) == ["~/Library/Caches"], "only the protected include is refused")
        suite.expect(store.rules.includeFolders == ["~", "/Volumes/Media"] && store.rules.excludeFolders == ["~/Library"],
                     "the rest is taken")
    }

    @MainActor private static func backup(_ suite: TestSuite) {
        suite.expect(Defaults.registeredDefaults[DefaultsKey.cleanerRules] as? String == "", "no rules saved by default")
        var rules = LuskoCleanerRules()
        rules.excludeTypes = ["iso"]
        let saved = (try? JSONEncoder().encode(rules)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let file = SettingsBackupSupport.payload(appVersion: "test") { $0 == DefaultsKey.cleanerRules ? saved : nil }
        let restored = SettingsBackupSupport.sanitizedSettings(from: file)?[DefaultsKey.cleanerRules] as? String
        suite.expect(restored.flatMap { try? JSONDecoder().decode(LuskoCleanerRules.self, from: Data($0.utf8)) } == rules,
                     "the rules survive export and import")
        suite.expect(!SettingsBackupSupport.valueLooksRight(DefaultsKey.cleanerRules, 42), "a wrong shape is refused")
    }
}
