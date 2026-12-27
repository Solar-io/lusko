// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup scan: the gate, the walk, large and old files, the Trash pass and Undo, on real scratch folders with an injected
// home. Trash calls go through a stand-in mover that moves into a scratch `.Trash`; one case uses the account's real Trash
// with files it made itself. Expected values are written out by hand.

import Combine
import Darwin
import CoreText
import Foundation
import ImageIO

enum LuskoCleanupTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("gateRefusesSystemLibraryAndOwnData", gateSystem),
            ("gateRefusesPackagesWithoutTheirApp", gatePackages),
            ("gateRefusesPlaceholders", gatePlaceholders),
            ("scanThreadsNeverDownload", threadsNeverDownload),
            ("gateRefusesLinks", gateLinks),
            ("gateRefusesHardLinks", gateHardLinks),
            ("gateRefusesOtherVolumes", gateVolumes),
            ("gateRefusesLockedHiddenAndUnfinished", gateLockedHidden),
            ("gateRunsAgainBeforeTrash", gateRunsAgain),
            ("emptyTrashNeverMixes", emptyTrashNeverMixes),
            ("nothingNewStartsTicked", nothingStartsTicked),
            ("accessTimeIsIgnored", accessTime),
            ("largeAndOldThresholds", thresholds),
            ("walkSkipsWhatItMust", walkSkips),
            ("walkStopKeepsWhatItFound", walkStop),
            ("walkLeavesMediaLibraries", walkMediaLibraries),
            ("oneRowPerPath", oneRowPerPath),
            ("changedFileIsLeftAlone", changedFile),
            ("undoRecordSurvivesARelaunch", recordSurvives),
            ("unrecordedFileGoesBack", unrecordedGoesBack),
            ("undoNeverOverwrites", undoNeverOverwrites),
            ("undoSaysTrashWasEmptied", undoEmptied),
            ("undoAsksFinderWhenMacOSBlocks", undoFinder),
            ("scheduleNeverReachesFileFinders", scheduleNeverReaches),
            ("realTrashRoundTrip", realTrash),
            ("cleanerItemsAreUndoneAfterARelaunch", cleanerUndone),
            ("cleanerUndoNeverOverwrites", cleanerNeverOverwrites),
            ("scheduledCleanIsInUndo", scheduledUndo),
            ("scheduledCleanLeavesTheRecord", scheduledLeavesRecord),
            ("administratorItemsAreNotOfferedBack", administratorItems),
            ("unrecordedCleanOffersNoUndo", unrecordedClean),
            ("filesJoinTheCleanersRecord", filesJoinCleaner),
            ("emptiedTrashIsNoLongerOffered", emptiedTrash),
            ("everyLanguageHasTheWords", words),
            ("similarGroupsDoNotChain", similarNoChain),
            ("similarNeedsCaptureDate", similarCaptureDate),
            ("similarNeedsNearbyTime", similarNearbyTime),
            ("similarLeavesPairsAlone", similarPairs),
            ("similarSuggestsTheBiggest", similarSuggests),
            ("similarReadsAndComparesRealPhotos", similarReal),
            ("similarLeavesDocumentsOut", similarDocuments),
            ("lastBoxCannotBeTicked", lastBox),
            ("wholeGroupIsRefused", wholeGroup),
            ("keeperGoneOrChangedStopsGroup", keeperGone),
            ("keeperLostDuringMoveIsUndone", keeperLostDuringMove),
            ("oneScanFeedsEveryFinder", oneScan),
            ("differentMiddleIsNotADuplicate", differentMiddle),
            ("readErrorIsNeverAMatch", readError),
            ("cancelStopsHashing", cancelStops),
            ("clonesAreNeverOffered", clones),
            ("resourceForksAndLinksAreNotCompared", notCompared),
            ("duplicatesSuggestTheOriginal", suggestedCopy),
            ("changedCopyIsLeftAlone", changedCopy),
            ("identicalLooseFilesLeaveOne", looseCopies),
        ]
        for (name, body) in cases { suite.run("LuskoCleanupTests.\(name)") { body(suite) } }
    }

    // MARK: - Scratch home

    private struct Home {
        let path: String
        init() {
            let base = NSTemporaryDirectory() + "lusko-cleanup-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
            path = FilerDiscovery.realPath(base)
        }
        func full(_ relative: String) -> String { path + "/" + relative }
        @discardableResult
        func write(_ relative: String, bytes: Int = 8_192) -> String {
            let file = full(relative)
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let own = Data((relative + " ").utf8)
            var data = Data()
            while data.count < bytes { data += own }
            FileManager.default.createFile(atPath: file, contents: data.prefix(bytes))
            return file
        }
        func remove() { try? FileManager.default.removeItem(atPath: path) }
        func gate(inspect: (@Sendable (String) -> LuskoCleanupStat?)? = nil) -> LuskoCleanupGate {
            LuskoCleanupGate(home: path, appSupport: full("OwnData"), inspect: inspect ?? { LuskoCleanupStat.read($0) })
        }
        var record: LuskoCleanupRecord { LuskoCleanupRecord(url: URL(fileURLWithPath: full(".record/cleanup-undo.jsonl"))) }
        /// A finder with thresholds a scratch file can meet.
        func finder(now: Date = Date()) -> LuskoLargeOldFiles {
            LuskoLargeOldFiles(huge: 40_000, large: 4_000, gate: gate(), now: now)
        }
        func row(_ path: String) -> LuskoCleanupRow? {
            guard let stat = LuskoCleanupStat.read(path) else { return nil }
            return LuskoCleanupRow(path: path, identity: stat.identity, bytes: stat.allocated, days: nil, synced: false)
        }
        func rows(_ relatives: [String]) -> [LuskoCleanupRow] { relatives.compactMap { row(full($0)) } }
    }

    /// Moves into `<home>/.Trash`, as the system call would, and remembers what it was asked.
    private final class StandInMover: FilerMoving, @unchecked Sendable {
        let trashFolder: String
        var asked: [String] = []
        var forbidden: [Bool] = []
        var fail: Set<String> = []
        /// Run after each move, with how many have been asked for.
        var afterMove: (Int) -> Void = { _ in }
        init(_ home: Home) {
            trashFolder = home.full(".Trash")
            try? FileManager.default.createDirectory(atPath: trashFolder, withIntermediateDirectories: true)
        }
        func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome { .refused("not used") }
        func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
            asked.append(request.fromPath)
            forbidden.append(LuskoCleanupThreads.downloadsForbidden)
            if fail.contains((request.fromPath as NSString).lastPathComponent) { return .failed("no") }
            let to = trashFolder + "/" + UUID().uuidString + "-" + (request.fromPath as NSString).lastPathComponent
            guard rename(request.fromPath, to) == 0 else { return .failed("rename") }
            let op = LuskoRuleJournalOp(kind: .trash, from: request.fromPath, to: to, fileKey: LuskoRuleLiveProbe().fileKey(to))
            afterMove(asked.count)
            return .moved(FilerMoved(op: op, createdFolders: [], destination: to, sha: nil))
        }
    }

    private static var approval: PersonApproval { FilerPersonCommands.approval(what: "a test") }

    private static func refusal(_ gate: LuskoCleanupGate, _ path: String, expected: LuskoCleanupIdentity? = nil) -> LuskoCleanupRefusal? {
        if case .failure(let why) = gate.check(path, expected: expected) { return why }
        return nil
    }

    private static func exists(_ path: String) -> Bool { FilerDiscovery.exists(path) }

    // MARK: - The gate

    private static func gateSystem(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let gate = home.gate()
        let ordinary = home.write("Documents/film.mov")
        suite.expect(refusal(gate, ordinary) == nil, "an ordinary file in home passes: \(String(describing: refusal(gate, ordinary)))")
        suite.expect(refusal(gate, "/private/etc/hosts") == .system, "a system file is refused")
        suite.expect(refusal(gate, home.write("Library/Caches/x.bin")) == .system, "~/Library is refused")
        suite.expect(refusal(gate, home.write("Library/Mobile Documents/x.bin")) == .system, "iCloud Drive inside ~/Library is refused too")
        suite.expect(refusal(gate, home.write("Applications/x.bin")) == .system, "~/Applications is refused")
        suite.expect(refusal(gate, home.write("OwnData/store.db")) == .system, "Lusko's own data is refused")
    }

    private static func gatePackages(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let gate = home.gate()
        for path in ["Pictures/Catalog.lrdata/previews.db", "Pictures/Old.aplibrary/Masters/a.jpg", "Pictures/Mine.migratedphotolibrary/database/p.db",
                     "Movies/Cut.imovielibrary/event/clip.mov", "Pictures/Cat.lrlibrary/c.lrcat", "Pictures/Early.photolibrary/iPhoto.db"] {
            suite.expect(refusal(gate, home.write(path)) == .package, "nothing inside a library is offered: \(path)")
        }
        suite.expect(refusal(gate, home.write("Documents/Plain.folder/a.bin")) == nil, "a dot in a folder name alone is not a package")
    }

    private static func gatePlaceholders(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/cloud.mov")
        let inside = home.write("Documents/Cloudy/inner.mov")
        let folder = home.full("Documents/Cloudy")
        let gate = home.gate(inspect: { path in
            var stat = LuskoCleanupStat.read(path)
            if path == file || path == folder { stat?.flags |= 0x4000_0000 }
            return stat
        })
        suite.expect(refusal(gate, file) == .cloudOnly, "a cloud-only file is refused")
        suite.expect(refusal(gate, inside) == .cloudOnly, "a file in a cloud-only folder is refused")
    }

    private static func threadsNeverDownload(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Documents/a.bin")
        home.write("Downloads/b.bin")
        final class Seen: @unchecked Sendable {
            let lock = NSLock()
            var values: [Bool] = []
            func add(_ value: Bool) { lock.lock(); values.append(value); lock.unlock() }
        }
        let seen = Seen()
        let done = DispatchSemaphore(value: 0)
        let path = home.path
        // A thread of its own, so no earlier case has set the caller's policy.
        Thread.detachNewThread {
            _ = LuskoCleanupWalk.run(home: path, cancel: LuskoDUCancel(), onWorker: { seen.add(LuskoCleanupThreads.downloadsForbidden) },
                                     visit: { _ in })
            done.signal()
        }
        done.wait()
        suite.expect(seen.values == [true, true, true], "the caller's thread and both folder threads refuse downloads: \(seen.values)")
    }

    private static func gateLinks(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let real = home.write("Documents/real.bin")
        let link = home.full("Documents/alias.bin")
        try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        try? FileManager.default.createSymbolicLink(atPath: home.full("Shortcut"), withDestinationPath: home.full("Documents"))
        let gate = home.gate()
        suite.expect(refusal(gate, link) == .link, "a link is refused: \(String(describing: refusal(gate, link)))")
        suite.expect(refusal(gate, home.full("Shortcut/real.bin")) == .link, "a file reached through a linked folder is refused")
    }

    private static func gateHardLinks(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/one.bin")
        suite.expect(Darwin.link(file, home.full("Documents/two.bin")) == 0, "the hard link was made")
        suite.expect(refusal(home.gate(), file) == .hardLink, "a file with two names is refused")
    }

    private static func gateVolumes(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/elsewhere.bin")
        let gate = home.gate(inspect: { path in
            var stat = LuskoCleanupStat.read(path)
            if path == file { stat?.device += 1 }
            return stat
        })
        suite.expect(refusal(gate, file) == .otherVolume, "a file on another volume is refused")
    }

    private static func gateLockedHidden(_ suite: TestSuite) {
        let home = Home()
        let locked = home.write("Documents/locked.bin")
        defer {
            _ = chflags(locked, 0)
            home.remove()
        }
        suite.expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0, "the file was locked")
        let gate = home.gate()
        suite.expect(refusal(gate, locked) == .protected, "a locked file is refused")
        suite.expect(refusal(gate, home.write("Documents/.hidden.bin")) == .hidden, "a hidden file is refused")
        suite.expect(refusal(gate, home.write(".cache/a.bin")) == .hidden, "a file in a hidden folder is refused")
        suite.expect(refusal(gate, home.write("Downloads/x.crdownload")) == .hidden, "an unfinished download is refused")
        suite.expect(refusal(gate, home.full("Documents/never.bin")) == .gone, "a missing file is gone")
        suite.expect(refusal(gate, home.full("Documents")) == .notAFile, "a folder is not offered")
    }

    // MARK: - The pass

    private static func gateRunsAgain(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/film.mov")
        let rows = home.rows(["Documents/film.mov"])
        suite.expect(rows.count == 1 && Darwin.link(file, home.full("Documents/other.mov")) == 0, "a second name appears after the scan")
        let mover = StandInMover(home)
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover).run(rows, emptiesTrash: false, approval: approval)
        suite.expect(mover.asked.isEmpty && result.moved.isEmpty && exists(file), "it is not moved: \(mover.asked)")
        suite.expect(result.left == [LuskoCleanupLeft(path: file, reason: .refused(.hardLink))], "and the reason is given: \(result.left)")
    }

    private static func emptyTrashNeverMixes(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/film.mov")
        let mover = StandInMover(home)
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover)
            .run(home.rows(["Documents/film.mov"]), emptiesTrash: true, approval: approval)
        suite.expect(result.refused == .emptiesTrash, "a pass that also empties the Trash is refused")
        suite.expect(mover.asked.isEmpty && exists(file), "and nothing moves")
    }

    private static func changedFile(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Documents/a.bin")
        home.write("Documents/b.bin")
        home.write("Documents/c.bin")
        let rows = home.rows(["Documents/a.bin", "Documents/b.bin", "Documents/c.bin"])
        home.write("Documents/a.bin", bytes: 9_000)
        let mover = StandInMover(home)
        mover.fail = ["b.bin"]
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover).run(rows, emptiesTrash: false, approval: approval)
        suite.expect(result.left == [LuskoCleanupLeft(path: home.full("Documents/a.bin"), reason: .refused(.changed)),
                                     LuskoCleanupLeft(path: home.full("Documents/b.bin"), reason: .moveFailed)], "both are left: \(result.left)")
        suite.expect(result.moved.map(\.from) == [home.full("Documents/c.bin")], "and a failure does not stop the pass")
        suite.expect(mover.forbidden == [true, true], "the pass thread refuses downloads")
    }

    private static func recordSurvives(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a", "b", "c"] { home.write("Documents/\(name).bin") }
        let engine = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: StandInMover(home))
        _ = engine.run(home.rows(["Documents/a.bin", "Documents/b.bin"]), emptiesTrash: false, approval: approval)
        // A new value reading the same file, as after a relaunch.
        suite.expect(home.record.load().map(\.name) == ["a.bin", "b.bin"], "both moves are on disk")
        var info = stat()
        suite.expect(lstat(home.record.url.path, &info) == 0 && info.st_mode & 0o777 == 0o600, "the record is private")
        _ = engine.run([LuskoCleanupRow(path: home.full("Documents/gone.bin"), identity: home.rows(["Documents/c.bin"])[0].identity,
                                         bytes: 1, days: nil, synced: false)], emptiesTrash: false, approval: approval)
        suite.expect(home.record.load().map(\.name) == ["a.bin", "b.bin"], "a pass that moves nothing keeps the last Undo")
        _ = engine.run(home.rows(["Documents/c.bin"]), emptiesTrash: false, approval: approval)
        suite.expect(home.record.load().map(\.name) == ["c.bin"], "the next pass replaces it")
        let undone = LuskoCleanupUndo(record: home.record).run()
        suite.expect(undone.restored.map(\.name) == ["c.bin"] && undone.kept.isEmpty && exists(home.full("Documents/c.bin")), "and Undo puts it back")
        suite.expect(home.record.load().isEmpty, "nothing is left to undo")
        let unwritable = LuskoCleanupRecord(url: URL(fileURLWithPath: "/System/nowhere/cleanup-undo.jsonl"))
        let mover = StandInMover(home)
        let refused = LuskoCleanupTrash(gate: home.gate(), record: unwritable, mover: mover).run(home.rows(["Documents/c.bin"]), emptiesTrash: false, approval: approval)
        suite.expect(refused.refused == .noRecord && mover.asked.isEmpty, "no record, no move")
    }

    /// The record stops being writable once the pass is under way, as on a full disk: at the first move, then at the second.
    private static func unrecordedGoesBack(_ suite: TestSuite) {
        for breaksAt in [1, 2] {
            let home = Home()
            defer { home.remove() }
            let names = ["Documents/a.bin", "Documents/b.bin", "Documents/c.bin"]
            for name in names { home.write(name) }
            let record = home.record, mover = StandInMover(home)
            mover.afterMove = { count in
                guard count == breaksAt else { return }
                try? FileManager.default.removeItem(at: record.url)
                try? FileManager.default.createDirectory(at: record.url, withIntermediateDirectories: true)
            }
            let result = LuskoCleanupTrash(gate: home.gate(), record: record, mover: mover)
                .run(home.rows(names), emptiesTrash: false, approval: approval)
            suite.expect(mover.asked.count == breaksAt, "nothing is tried after move \(breaksAt): \(mover.asked)")
            suite.expect(result.moved.map(\.name) == ["a.bin", "b.bin", "c.bin"].prefix(breaksAt - 1).map { $0 }, "only recorded files count as moved: \(result.moved.map(\.name))")
            suite.expect(names.dropFirst(breaksAt - 1).allSatisfy { exists(home.full($0)) }, "the file Undo could not list is back in its place")
            suite.expect(result.left.map(\.reason) == Array(repeating: .noRecord, count: 4 - breaksAt), "and each says why: \(result.left)")
        }
    }

    // MARK: - Undo

    private static func moved(_ home: Home, _ names: [String]) -> [LuskoCleanupMoved] {
        for name in names { home.write(name) }
        return LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: StandInMover(home))
            .run(home.rows(names), emptiesTrash: false, approval: approval).moved
    }

    private static func undoNeverOverwrites(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let entries = moved(home, ["Documents/taken.bin", "Documents/swapped.bin"])
        suite.expect(entries.count == 2, "both were moved")
        guard entries.count == 2 else { return }
        home.write("Documents/taken.bin", bytes: 11)
        // Another file now has that name in the Trash.
        home.write("other.bin", bytes: 22)
        _ = rename(home.full("other.bin"), entries[1].to)
        let result = LuskoCleanupUndo(record: home.record).run()
        suite.expect(result.kept.map(\.reason) == [.occupied, .replaced], "both are left with their reason: \(result.kept.map(\.reason))")
        suite.expect(LuskoCleanupStat.read(entries[0].from)?.size == 11 && exists(entries[0].to), "neither file at the taken place changed")
        suite.expect(!exists(entries[1].from) && exists(entries[1].to), "a stranger's file is not moved out of the Trash")
        suite.expect(home.record.load().count == 2, "both can be tried again")
    }

    private static func undoEmptied(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let entries = moved(home, ["Documents/emptied.bin", "Old/nested.bin", "Documents/fine.bin"])
        suite.expect(entries.count == 3, "all were moved")
        guard entries.count == 3 else { return }
        _ = unlink(entries[0].to)
        _ = rmdir(home.full("Old"))
        let result = LuskoCleanupUndo(record: home.record).run()
        suite.expect(result.restored.map(\.name) == ["fine.bin"] && exists(entries[2].from), "what can be restored is")
        suite.expect(result.kept.map(\.reason) == [.emptied, .folderGone(home.full("Old"))], "each of the others says why: \(result.kept.map(\.reason))")
        suite.expect(!exists(home.full("Old")) && exists(entries[1].to), "a missing folder is never made again")
        suite.expect(home.record.load().map(\.name) == ["nested.bin"], "only what can still come back stays listed")
    }

    private static func undoFinder(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        suite.expect(moved(home, ["Documents/a.bin"]).count == 1, "moved")
        let refuse: @Sendable (String, String) throws -> Void = { _, _ in throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)) }
        let refused = LuskoCleanupUndo(record: home.record, move: refuse, finder: { _, _ in .failure("no") }).run()
        suite.expect(refused.kept.map(\.reason) == [.blocked] && home.record.load().count == 1, "a refusal by both is said and kept")
        let asked = LuskoCleanupUndo(record: home.record, move: refuse, finder: { from, to in rename(from, to) == 0 ? .restored : .failure("no") }).run()
        suite.expect(asked.restored.count == 1 && exists(home.full("Documents/a.bin")), "Finder is asked when macOS refuses")
    }

    // MARK: - Finding

    private static func rows(_ home: Home, now: Date = Date(), finder: LuskoLargeOldFiles? = nil) -> [LuskoCleanupRow] {
        let finder = finder ?? home.finder(now: now)
        final class Found: @unchecked Sendable { var rows: [LuskoCleanupRow] = [] }
        let found = Found()
        _ = LuskoCleanupWalk.run(home: home.path, cancel: LuskoDUCancel(), visit: { file in
            if let row = finder.row(for: file) { found.rows.append(row) }
        })
        return found.rows
    }

    private static func nothingStartsTicked(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Documents/huge.bin", bytes: 60_000)
        home.write("Movies/bigger.bin", bytes: 90_000)
        var list = LuskoCleanupList()
        list.add(rows(home))
        suite.expect(list.rows.map(\.name) == ["bigger.bin", "huge.bin"], "both are listed, largest first: \(list.rows.map(\.name))")
        suite.expect(list.rows.allSatisfy { !$0.include } && list.chosen(excluding: []).isEmpty, "nothing starts ticked")
        list.setInclude(true, path: home.full("Documents/huge.bin"))
        list.add(rows(home))
        suite.expect(list.chosen(excluding: []).map(\.name) == ["huge.bin"], "a tick survives later results")
    }

    private static func accessTime(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("Documents/read-today.bin", bytes: 8_192)
        // 400 days from now, when the file was read a moment ago and nothing else happened to it.
        let later = Date().addingTimeInterval(400 * 86_400)
        var times = [timeval(tv_sec: Int(later.timeIntervalSince1970), tv_usec: 0), timeval(tv_sec: Int(Date().timeIntervalSince1970), tv_usec: 0)]
        suite.expect(utimes(file, &times) == 0, "the access time was set")
        let found = rows(home, now: later)
        suite.expect(found.map(\.name) == ["read-today.bin"], "reading a file does not make it new: \(found.map(\.name))")
        suite.expect((399...401).contains(found.first?.days ?? 0), "it is 400 days untouched: \(String(describing: found.first?.days))")
        suite.expect(FilerTrashSignalReader.writeAttribute(path: file, date: later), "an app opens it")
        suite.expect(rows(home, now: later).isEmpty, "the last-opened attribute does make it new")
    }

    private static func thresholds(_ suite: TestSuite) {
        let finder = LuskoLargeOldFiles(gate: Home().gate())
        suite.expect(finder.qualifies(bytes: 1_000_000_000, days: nil), "1 GB is listed whatever its age")
        suite.expect(!finder.qualifies(bytes: 999_999_999, days: 179), "just under 1 GB and recent is not")
        suite.expect(finder.qualifies(bytes: 100_000_000, days: 180), "100 MB untouched for 180 days is")
        suite.expect(!finder.qualifies(bytes: 100_000_000, days: 179), "179 days is not old")
        suite.expect(!finder.qualifies(bytes: 99_999_999, days: 999), "under 100 MB is never listed")
        suite.expect(!finder.qualifies(bytes: 500_000_000, days: nil), "no date means not old")
        var list = LuskoCleanupList()
        let identity = LuskoCleanupIdentity(device: 1, inode: 1, size: 1, modifiedSeconds: 0, modifiedNanos: 0)
        list.add((1...205).map { LuskoCleanupRow(path: "/h/\($0)", identity: identity, bytes: Int64($0), days: nil, synced: false) })
        suite.expect(list.rows.count == 200 && list.rows.first?.bytes == 205 && list.rows.last?.bytes == 6, "the 200 largest are shown")
    }

    private static func walkSkips(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for path in ["top.bin", "Documents/kept.bin", "Documents/Deep/er/kept2.bin", "Library/no.bin", "Applications/no.bin", ".hidden/no.bin",
                     "Documents/.no.bin", "Pictures/A.photoslibrary/no.bin", "Pictures/B.lrdata/no.bin", "Code/proj/no.bin", "Code/proj/sub/no.bin",
                     "Code/web/node_modules/no.bin", "Code/notes/kept3.bin"] {
            home.write(path)
        }
        home.write("Code/proj/.git/HEAD")
        // A dotfiles repository in home itself must not hide everything.
        home.write(".git/HEAD")
        let outside = Home()
        defer { outside.remove() }
        outside.write("no.bin")
        try? FileManager.default.createSymbolicLink(atPath: home.full("Documents/away"), withDestinationPath: outside.path)
        let closed = home.full("Downloads/closed")
        home.write("Downloads/closed/no.bin")
        _ = chmod(closed, 0)
        defer { _ = chmod(closed, 0o700) }
        final class Seen: @unchecked Sendable { var paths: [String] = [] }
        let seen = Seen()
        let prefix = home.path.count + 1
        let result = LuskoCleanupWalk.run(home: home.path, cancel: LuskoDUCancel(), visit: { seen.paths.append(String($0.path.dropFirst(prefix))) })
        suite.expect(seen.paths.sorted() == ["Code/notes/kept3.bin", "Documents/Deep/er/kept2.bin", "Documents/kept.bin", "top.bin"],
                     "only the visible, ordinary files are seen: \(seen.paths.sorted())")
        suite.expect(result.denied == ["Downloads/closed"] && !result.stopped && result.stalled.isEmpty, "a refused folder is named: \(result.denied)")
    }

    private static func walkMediaLibraries(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for path in ["Music/Music/Media/no.m4a", "Music/iTunes/no.m4a", "Movies/TV/no.mov",
                     "Music/demos/kept.aif", "Movies/kept.mov", "Documents/Music/Music/kept.m4a"] {
            home.write(path)
        }
        final class Seen: @unchecked Sendable { var paths: [String] = [] }
        let seen = Seen()
        let prefix = home.path.count + 1
        _ = LuskoCleanupWalk.run(home: home.path, cancel: LuskoDUCancel(), visit: { seen.paths.append(String($0.path.dropFirst(prefix))) })
        suite.expect(seen.paths.sorted() == ["Documents/Music/Music/kept.m4a", "Movies/kept.mov", "Music/demos/kept.aif"],
                     "Apple's music and TV libraries are not opened, so macOS does not ask for Apple Music: \(seen.paths.sorted())")
    }

    private static func walkStop(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for index in 0..<20 { home.write("Documents/\(index).bin") }
        home.write("Movies/later.bin")
        let cancel = LuskoDUCancel()
        final class Seen: @unchecked Sendable { var names: [String] = [] }
        let seen = Seen()
        let result = LuskoCleanupWalk.run(home: home.path, cancel: cancel, visit: {
            seen.names.append(($0.path as NSString).lastPathComponent)
            cancel.cancel()
        })
        suite.expect(seen.names.count == 1 && result.stopped, "Stop ends the walk and keeps what was found: \(seen.names)")
    }

    private static func oneRowPerPath(_ suite: TestSuite) {
        let identity = LuskoCleanupIdentity(device: 1, inode: 1, size: 1, modifiedSeconds: 0, modifiedNanos: 0)
        var list = LuskoCleanupList()
        list.add(["/h/a", "/h/dir/b", "/h/dirx/c"].map { LuskoCleanupRow(path: $0, identity: identity, bytes: 1, days: nil, synced: false) })
        for row in list.rows { list.setInclude(true, path: row.path) }
        suite.expect(list.chosen(excluding: ["/h/a", "/h/dir"]).map(\.path) == ["/h/dirx/c"],
                     "what the Cleaner lists, or holds, is neither shown nor cleaned here")
    }

    // MARK: - The Cleaner's own items

    /// What `JunkCleaner.cleanSelected` reads and calls. The function itself is the app's; only the Mac around it is replaced,
    /// and every move goes into a scratch `.Trash`.
    class CleanerState {
        typealias DispatchQueue = CleanerScanFlowTests.Queue
        typealias Phase = CleanerScanFlowTests.Phase
        struct Item {
            let url: URL
            var category = CleanerSupport.Category.caches
            var size: Int64 = 10
            var include = true
            var detail = ""
        }
        struct FileManager {
            static var `default`: FileManager { FileManager() }
            static var trash = ""
            /// Names the system call refuses, as it does for a root-owned item.
            static var refused: Set<String> = []
            func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
                let to = Self.trash + "/" + UUID().uuidString + "-" + url.lastPathComponent
                guard !Self.refused.contains(url.lastPathComponent), rename(url.path, to) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
                }
                resultingItemURL?.pointee = URL(fileURLWithPath: to) as NSURL
            }
            func fileExists(atPath path: String) -> Bool { FilerDiscovery.exists(path) }
            func moveItem(at: URL, to: URL) throws { try Foundation.FileManager.default.moveItem(at: at, to: to) }
        }
        @Published var phase = Phase.results
        var items: [Item] = []
        var lastPass = LuskoCleanupCleanerNote()
        var undoRecord: LuskoCleanupRecord
        var scheduledRecord: LuskoCleanupRecord?
        var rules: @Sendable () -> LuskoCleanerRuleSet? = { LuskoCleanerRuleSet(LuskoCleanerRules(), home: "/") }
        init(_ record: LuskoCleanupRecord) { undoRecord = record }
        static func installedBundleIDs() -> Set<String> { [] }
        static func mayRemove(_ item: Item, installed: Set<String>) -> Bool { true }
        static func bootoutUserAgent(_ url: URL) {}
        static func emptyTrash() -> Bool {
            let names = (try? Foundation.FileManager.default.contentsOfDirectory(atPath: FileManager.trash)) ?? []
            for name in names { try? Foundation.FileManager.default.removeItem(atPath: FileManager.trash + "/" + name) }
            return true
        }
        static func trashViaFinder(_ urls: [URL]) {
            for url in urls { _ = rename(url.path, FileManager.trash + "/finder-" + url.lastPathComponent) }
        }
    }

    private static func clean(_ home: Home, _ names: [String], person: Bool = true, record: LuskoCleanupRecord? = nil,
                              emptying: Bool = false) -> Cleaner {
        CleanerState.FileManager.trash = home.full(".Trash")
        try? Foundation.FileManager.default.createDirectory(atPath: home.full(".Trash"), withIntermediateDirectories: true)
        let cleaner = Cleaner(record ?? home.record)
        cleaner.items = names.map { CleanerState.Item(url: URL(fileURLWithPath: home.full($0))) }
        if emptying { cleaner.items.append(CleanerState.Item(url: URL(fileURLWithPath: home.full(".Trash")), category: .trash)) }
        cleaner.cleanSelected(escalate: person)
        CleanerScanFlowTests.Queue.drain()
        return cleaner
    }

    @MainActor private static func scheduledUndo(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let journal = LuskoCleanerJournal(folder: URL(fileURLWithPath: home.full(".data/cleanup-undo"), isDirectory: true))
        var environment = LuskoCleanerEnvironment(junk: NoJunk())
        environment.home = home.path
        environment.journal = journal
        environment.runner = .inline
        let open = LuskoCleanerEngine(environment)  // the window, already on screen
        home.write("Library/Logs/auto.log")
        CleanerState.FileManager.trash = home.full(".Trash")
        try? Foundation.FileManager.default.createDirectory(atPath: home.full(".Trash"), withIntermediateDirectories: true)
        let cleaner = Cleaner(home.record)
        cleaner.items = [CleanerState.Item(url: URL(fileURLWithPath: home.full("Library/Logs/auto.log")))]
        let pass = journal.newRecord(job: .junk)
        cleaner.scheduledRecord = pass.record
        cleaner.cleanSelected(escalate: false)
        CleanerScanFlowTests.Queue.drain()
        NotificationCenter.default.post(name: LuskoCleanerJournal.changed, object: nil)
        suite.expect(open.passes.map(\.id) == [pass.id], "the automatic cleanup is listed: \(open.passes.count)")
        _ = journal.undo(pass.id)
        suite.expect(exists(home.full("Library/Logs/auto.log")), "and can be put back")
    }

    @MainActor private final class NoJunk: LuskoCleanerOwnItems {
        func scan(_ done: @escaping @MainActor ([LuskoCleanerFound], [CleanerSupport.Category: Int]) -> Void) {}
        func stop() {}
        func clean(_ items: [LuskoCleanerFound], record: LuskoCleanupRecord,
                   done: @escaping @MainActor (LuskoCleanupCleanerNote, Set<String>) -> Void) {}
    }

    private static func contents(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    private static func put(_ home: Home, _ relative: String, _ text: String) {
        home.write(relative)
        try? text.write(toFile: home.full(relative), atomically: false, encoding: .utf8)
    }

    private static func cleanerUndone(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        put(home, "Library/Caches/app/data.bin", "cached")
        put(home, "Library/Caches/app/inner/deep.log", "logged")
        put(home, "Library/LaunchAgents/old.plist", "agent")
        // The log inside the folder goes first, so Undo has to bring the folder back before it.
        let names = ["Library/Caches/app/inner/deep.log", "Library/Caches/app", "Library/LaunchAgents/old.plist"]
        let cleaner = clean(home, names)
        suite.expect(cleaner.phase == .done(freed: 30, failed: 0), "all three went: \(cleaner.phase)")
        suite.expect(cleaner.lastPass == LuskoCleanupCleanerNote(recorded: 3), "and are recorded: \(cleaner.lastPass)")
        suite.expect(names.allSatisfy { !exists(home.full($0)) }, "they left their places")
        // A new record value reads the same file, as after a relaunch.
        suite.expect(home.record.load().map(\.from) == names.map { home.full($0) }, "with the places they came from")
        let undone = LuskoCleanupUndo(record: home.record).run()
        suite.expect(undone.restored.map(\.from) == names.map { home.full($0) } && undone.kept.isEmpty,
                     "Undo puts all back: \(undone.kept.map(\.reason))")
        suite.expect(contents(home.full("Library/Caches/app/data.bin")) == "cached"
                     && contents(home.full("Library/Caches/app/inner/deep.log")) == "logged"
                     && contents(home.full("Library/LaunchAgents/old.plist")) == "agent", "where they were, as they were")
    }

    private static func cleanerNeverOverwrites(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        put(home, "Library/Caches/app/data.bin", "old")
        put(home, "Library/Logs/a.log", "old log")
        _ = clean(home, ["Library/Caches/app", "Library/Logs/a.log"])
        // The app ran again and made both anew.
        put(home, "Library/Caches/app/data.bin", "new")
        put(home, "Library/Logs/a.log", "new log")
        let undone = LuskoCleanupUndo(record: home.record).run()
        suite.expect(undone.restored.isEmpty && undone.kept.map(\.reason) == [.occupied, .occupied], "both are left: \(undone.kept.map(\.reason))")
        suite.expect(contents(home.full("Library/Caches/app/data.bin")) == "new" && contents(home.full("Library/Logs/a.log")) == "new log",
                     "what is there now is untouched")
    }

    private static func scheduledLeavesRecord(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Logs/mine.log")
        home.write("Library/Logs/later.log")
        _ = clean(home, ["Library/Logs/mine.log"])
        let before = contents(home.record.url.path)
        suite.expect(before?.contains("mine.log") == true, "the person's clean is recorded")
        let scheduled = clean(home, ["Library/Logs/later.log"], person: false)
        suite.expect(scheduled.phase == .done(freed: 10, failed: 0) && !exists(home.full("Library/Logs/later.log")), "it still cleans")
        suite.expect(scheduled.lastPass == LuskoCleanupCleanerNote(), "with no Undo to offer: \(scheduled.lastPass)")
        suite.expect(contents(home.record.url.path) == before, "and the person's record is as it was")
        // Nor does a scheduled clean that macOS partly refuses ask Finder.
        home.write("Library/Logs/root.log")
        CleanerState.FileManager.refused = ["root.log"]
        defer { CleanerState.FileManager.refused = [] }
        let refused = clean(home, ["Library/Logs/root.log"], person: false)
        suite.expect(refused.phase == .done(freed: 0, failed: 1) && exists(home.full("Library/Logs/root.log")), "it stays in place")
        suite.expect(contents(home.record.url.path) == before, "and the record is still as it was")
    }

    private static func administratorItems(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Logs/earlier.log")
        home.write("Library/Logs/mine.log")
        home.write("Library/LaunchDaemons/root.plist")
        home.write("Library/LaunchDaemons/root2.plist")
        CleanerState.FileManager.refused = ["root.plist", "root2.plist"]
        defer { CleanerState.FileManager.refused = [] }
        let mixed = clean(home, ["Library/LaunchDaemons/root.plist", "Library/Logs/mine.log"])
        suite.expect(mixed.lastPass == LuskoCleanupCleanerNote(recorded: 1, administrator: 1), "the result counts it: \(mixed.lastPass)")
        suite.expect(home.record.load().map(\.name) == ["mine.log"], "only what can be put back is listed")
        let only = clean(home, ["Library/LaunchDaemons/root2.plist"])
        suite.expect(only.lastPass == LuskoCleanupCleanerNote(administrator: 1), "nothing recorded: \(only.lastPass)")
        suite.expect(home.record.load().isEmpty, "and Undo does not offer the pass before as if it were this one")
    }

    private static func unrecordedClean(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Logs/a.log")
        home.write("Library/Logs/b.log")
        home.write("Documents/film.mov")
        let unwritable = LuskoCleanupRecord(url: URL(fileURLWithPath: "/System/nowhere/cleanup-undo.jsonl"))
        let cleaner = clean(home, ["Library/Logs/a.log", "Library/Logs/b.log"], record: unwritable)
        suite.expect(exists(home.full("Library/Logs/a.log")) && exists(home.full("Library/Logs/b.log"))
                     && cleaner.phase == .done(freed: 0, failed: 2), "with no record there is no Undo, so neither moves: \(cleaner.phase)")
        // Even with a record that works again, the files of the same pass stay where they are.
        let mover = StandInMover(home)
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover)
            .run(home.rows(["Documents/film.mov"]), emptiesTrash: false, approval: approval, after: LuskoCleanupCleanerNote(unrecorded: 2))
        suite.expect(result.refused == .noRecord && mover.asked.isEmpty && exists(home.full("Documents/film.mov")), "no file is moved")
    }

    private static func filesJoinCleaner(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Logs/earlier.log")
        _ = clean(home, ["Library/Logs/earlier.log"])
        home.write("Library/Logs/a.log")
        home.write("Documents/film.mov")
        let cleaner = clean(home, ["Library/Logs/a.log"])
        _ = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: StandInMover(home))
            .run(home.rows(["Documents/film.mov"]), emptiesTrash: false, approval: approval, after: cleaner.lastPass)
        suite.expect(home.record.load().map(\.name) == ["a.log", "film.mov"], "one record for the pass: \(home.record.load().map(\.name))")
        let undone = LuskoCleanupUndo(record: home.record).run()
        suite.expect(undone.restored.count == 2 && exists(home.full("Library/Logs/a.log")) && exists(home.full("Documents/film.mov")),
                     "and one Undo: \(undone.kept.map(\.reason))")
    }

    private static func emptiedTrash(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Library/Logs/a.log")
        _ = clean(home, ["Library/Logs/a.log"])
        let emptied = clean(home, [], emptying: true)
        suite.expect(emptied.lastPass == LuskoCleanupCleanerNote(), "emptying has no Undo: \(emptied.lastPass)")
        suite.expect(home.record.load().isEmpty, "and what it erased is no longer offered")
        home.write("Library/Logs/b.log")
        let both = clean(home, ["Library/Logs/b.log"], emptying: true)
        suite.expect(both.lastPass.recorded == 1 && home.record.load().map(\.name) == ["b.log"], "what moved after emptying can be undone")
    }

    // MARK: - Similar photos

    /// A small picture drawn from `seed`: the same seed and shift give the same picture. Seed 0 is fine text-like stripes,
    /// which look nothing like the shapes.
    private static func photo(_ home: Home, _ relative: String, seed: UInt64, shift: CGFloat = 0, width: Int = 640,
                              taken: String? = "2026:05:01 12:00:00") {
        var state = seed
        func next() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return CGFloat(state >> 40) / CGFloat(1 << 24)
        }
        let height = width * 3 / 4
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.scaleBy(x: CGFloat(width) / 640, y: CGFloat(width) / 640)
        context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        if seed == 0 {
            for row in 0..<48 {
                context.setFillColor(gray: 0, alpha: 1)
                context.fill(CGRect(x: 0, y: CGFloat(row) * 10, width: 640, height: 4))
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: CGFloat(row) * 10 + 4, width: 640, height: 6))
            }
        }
        for index in 0..<(seed == 0 ? 0 : 40) {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
            let box = CGRect(x: next() * 560 + shift, y: next() * 400 + shift, width: 30 + next() * 180, height: 30 + next() * 140)
            if index % 2 == 0 { context.fill(box) } else { context.fillEllipse(in: box) }
        }
        let file = home.write(relative, bytes: 0)
        guard let image = context.makeImage(),
              let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: file) as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        var properties: [CFString: Any] = [:]
        if let taken { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
        CGImageDestinationAddImage(out, image, properties as CFDictionary)
        _ = CGImageDestinationFinalize(out)
    }

    private static func candidates(_ home: Home) -> [LuskoCleanupFile] {
        final class Seen: @unchecked Sendable { var files: [LuskoCleanupFile] = [] }
        let seen = Seen()
        _ = LuskoCleanupWalk.run(home: home.path, cancel: LuskoDUCancel(), visit: { seen.files.append($0) })
        return seen.files.sorted { $0.path < $1.path }
    }

    /// A finder whose reading and comparing are made up: `taken` is seconds by file name, `apart` distances by "a|b".
    private static func similarFinder(_ home: Home, taken: [String: TimeInterval], pixels: [String: Int] = [:],
                                      apart: [String: Float]) -> LuskoSimilarPhotos {
        var finder = LuskoSimilarPhotos(gate: home.gate())
        finder.info = { path in
            let name = (path as NSString).lastPathComponent
            return taken[name].map { LuskoPhotoInfo(captured: Date(timeIntervalSince1970: $0), pixels: pixels[name] ?? 100) }
        }
        finder.feature = { path in (path as NSString).lastPathComponent as NSString }
        finder.isDocument = { _ in false }
        finder.distance = { first, second in
            let names = [first, second].compactMap { $0 as? String }.sorted()
            return apart[names.joined(separator: "|")] ?? 1
        }
        return finder
    }

    private static func names(_ groups: [LuskoCleanupGroup]) -> [[String]] { groups.map { $0.rows.map(\.name) } }

    private static func similar(_ home: Home, _ finder: LuskoSimilarPhotos) -> [[String]] {
        names(finder.groups(candidates(home), cancel: LuskoDUCancel()))
    }

    private static func similarNoChain(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a", "b", "c"] { home.write("Pictures/\(name).jpg") }
        let finder = similarFinder(home, taken: ["a.jpg": 0, "b.jpg": 1, "c.jpg": 2],
                                   apart: ["a.jpg|b.jpg": 0.2, "b.jpg|c.jpg": 0.2, "a.jpg|c.jpg": 0.5])
        let found = similar(home, finder)
        suite.expect(found == [["a.jpg", "b.jpg"]], "c is close to b but not to a, so it does not join: \(found)")
        let edge = similarFinder(home, taken: ["a.jpg": 0, "b.jpg": 1], apart: ["a.jpg|b.jpg": 0.35])
        suite.expect(similar(home, edge) == [["a.jpg", "b.jpg"]], "0.35 is still alike")
        let over = similarFinder(home, taken: ["a.jpg": 0, "b.jpg": 1], apart: ["a.jpg|b.jpg": 0.351])
        suite.expect(similar(home, over).isEmpty, "and anything over it is not")
    }

    private static func similarCaptureDate(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        photo(home, "Pictures/dated-1.jpg", seed: 1)
        photo(home, "Pictures/dated-2.jpg", seed: 1)
        // Saved in the same instant, so their file dates are side by side.
        photo(home, "Pictures/saved-1.jpg", seed: 2, taken: nil)
        photo(home, "Pictures/saved-2.jpg", seed: 2, taken: nil)
        var finder = LuskoSimilarPhotos(gate: home.gate())
        finder.feature = { _ in "same" as NSString }
        finder.distance = { _, _ in 0 }
        let found = similar(home, finder)
        suite.expect(found.map { $0.sorted() } == [["dated-1.jpg", "dated-2.jpg"]], "only photos with a capture date: \(found)")
    }

    private static func similarNearbyTime(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a", "b", "c"] { home.write("Pictures/\(name).jpg") }
        let all: [String: Float] = ["a.jpg|b.jpg": 0, "a.jpg|c.jpg": 0, "b.jpg|c.jpg": 0]
        let found = similar(home, similarFinder(home, taken: ["a.jpg": 0, "b.jpg": 600, "c.jpg": 1_201], apart: all))
        suite.expect(found == [["a.jpg", "b.jpg"]], "ten minutes apart is near, more is not: \(found)")
        let chain = similar(home, similarFinder(home, taken: ["a.jpg": 0, "b.jpg": 400, "c.jpg": 800], apart: all))
        suite.expect(chain == [["a.jpg", "b.jpg"]], "every photo is within ten minutes of every other: \(chain)")
    }

    private static func similarPairs(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let pictures = ["raw", "live", "edit", "side", "plain1", "plain2"]
        for name in pictures { home.write("Pictures/\(name).jpg") }
        for other in ["raw.DNG", "live.MOV", "edit.aae", "side.jpg.xmp", "plain1.txt"] { home.write("Pictures/" + other) }
        var finder = similarFinder(home, taken: Dictionary(uniqueKeysWithValues: pictures.map { ("\($0).jpg", 0) }), apart: [:])
        finder.distance = { _, _ in 0 }
        let found = similar(home, finder)
        suite.expect(found == [["plain1.jpg", "plain2.jpg"]], "a photo with a RAW, MOV, AAE or XMP beside it is left out: \(found)")
    }

    private static func similarSuggests(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Pictures/few.jpg", bytes: 30_000)
        home.write("Pictures/light.jpg", bytes: 10_000)
        home.write("Pictures/heavy.jpg", bytes: 20_000)
        var finder = similarFinder(home, taken: ["few.jpg": 0, "light.jpg": 1, "heavy.jpg": 2],
                                   pixels: ["few.jpg": 10, "light.jpg": 500, "heavy.jpg": 500], apart: [:])
        finder.distance = { _, _ in 0 }
        let groups = finder.groups(candidates(home), cancel: LuskoDUCancel())
        suite.expect(names(groups) == [["heavy.jpg", "light.jpg", "few.jpg"]], "most pixels, then largest file: \(names(groups))")
        suite.expect(groups.first?.suggested == home.full("Pictures/heavy.jpg"), "the first is the suggestion")
        suite.expect(groups.first?.rows.allSatisfy { !$0.include } == true, "and nothing starts ticked")
    }

    private static func similarReal(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        photo(home, "Pictures/first.jpg", seed: 7)
        photo(home, "Pictures/second.jpg", seed: 7, shift: 4, width: 600, taken: "2026:05:01 12:00:03")
        photo(home, "Pictures/other.jpg", seed: 0, taken: "2026:05:01 12:00:05")
        photo(home, "Pictures/much-later.jpg", seed: 7, taken: "2026:05:01 12:30:00")
        let info = LuskoSimilarPhotos.info(home.full("Pictures/second.jpg"))
        suite.expect(info?.pixels == 270_000, "the size is read: \(String(describing: info))")
        let prints = ["first", "second", "other"].compactMap { LuskoSimilarPhotos.featurePrint(home.full("Pictures/\($0).jpg")) }
        suite.expect(prints.count == 3, "Vision reads them")
        if prints.count == 3 {
            let near = LuskoSimilarPhotos.distance(prints[0], prints[1]) ?? 9
            let far = LuskoSimilarPhotos.distance(prints[0], prints[2]) ?? 0
            suite.expect(near <= 0.35 && far > 0.35, "a second shot is close, another picture is not: \(near) \(far)")
        }
        let found = similar(home, LuskoSimilarPhotos(gate: home.gate()))
        suite.expect(found == [["first.jpg", "second.jpg"]], "one group, the bigger one first: \(found)")
    }

    /// A white page with these lines typed on it, as a camera would save it.
    private static func page(_ home: Home, _ relative: String, _ lines: [String]) {
        guard let context = CGContext(data: nil, width: 1600, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        for (index, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 120, y: 1050 - CGFloat(index) * 90)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        let file = home.write(relative, bytes: 0)
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: file) as CFURL, "public.jpeg" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyExifDictionary:
            [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 12:00:00"]] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    private static func similarDocuments(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        page(home, "Pictures/letter.jpg", ["City Hospital, Department of Cardiology", "Dear patient, your appointment",
                                           "has been moved to Monday morning.", "Please bring your insurance card",
                                           "and a list of your medicines.", "With kind regards, Dr. Example"])
        page(home, "Pictures/rental.jpg", ["Residential Rental Agreement", "This agreement is made between",
                                           "the landlord and the tenant for", "the flat on the second floor.",
                                           "The monthly rent is due on", "the first day of every month."])
        photo(home, "Pictures/scene-1.jpg", seed: 7)
        photo(home, "Pictures/scene-2.jpg", seed: 7, shift: 3)
        // Too few words to count as text: two tenants' agreements that are almost all paper.
        page(home, "Pictures/tenant-a.jpg", ["Rental Agreement", "Tenant: A. Example"])
        page(home, "Pictures/tenant-b.jpg", ["Rental Agreement", "Tenant: B. Sample"])
        page(home, "Pictures/blank.jpg", [])
        // Every picture looks like every other, so only reading them tells a page from a scene.
        var finder = LuskoSimilarPhotos(gate: home.gate())
        finder.distance = { _, _ in 0 }
        let found = similar(home, finder).map { $0.sorted() }
        suite.expect(found == [["scene-1.jpg", "scene-2.jpg"]], "pages of text are in no group: \(found)")
    }

    // MARK: - Groups

    private static func group(_ home: Home, _ relatives: [String], ticked: Set<String> = []) -> LuskoCleanupGroup {
        for relative in relatives where !exists(home.full(relative)) { home.write(relative) }
        var rows = home.rows(relatives)
        for index in rows.indices { rows[index].include = ticked.contains(relatives[index]) }
        return LuskoCleanupGroup(rows: rows)
    }

    private static func pass(_ home: Home, _ groups: [LuskoCleanupGroup], rows: [LuskoCleanupRow] = [],
                             mover: StandInMover) -> LuskoCleanupPassResult {
        LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover)
            .run(rows, groups: groups, emptiesTrash: false, approval: approval)
    }

    private static func lastBox(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        var groups = LuskoCleanupGroups()
        groups.add([group(home, ["Pictures/a.jpg", "Pictures/b.jpg", "Pictures/c.jpg"])])
        let paths = ["a", "b", "c"].map { home.full("Pictures/\($0).jpg") }
        suite.expect(groups.chosen(excluding: []).isEmpty, "nothing starts ticked")
        for path in paths { groups.setInclude(true, path: path) }
        suite.expect(groups.groups[0].rows.map(\.include) == [true, true, false], "the last box does not tick")
        suite.expect(!groups.canTick(paths[2]) && groups.canTick(paths[0]), "and says so, while a tick can be taken off")
        groups.selectExtras()
        suite.expect(groups.groups[0].rows.map(\.include) == [false, true, true], "Select extras keeps the suggested one")
        // The Cleaner takes the suggested file: one of what is left still stays.
        var others = groups
        for path in paths { others.setInclude(false, path: path) }
        others.selectExtras(excluding: [paths[0]])
        suite.expect(others.visible(excluding: [paths[0]]).first?.rows.map(\.include) == [false, true], "one shown file stays")
        others.setInclude(true, path: paths[1], excluding: [paths[0]])
        suite.expect(others.groups[0].rows.map(\.include) == [false, false, true], "a file that is not shown is no survivor")
        suite.expect(groups.visible(excluding: [paths[0], paths[1]]).isEmpty, "one file alone is no group")
    }

    private static func wholeGroup(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let all = group(home, ["Pictures/a.jpg", "Pictures/b.jpg"], ticked: ["Pictures/a.jpg", "Pictures/b.jpg"])
        let mover = StandInMover(home)
        let result = pass(home, [all], mover: mover)
        suite.expect(mover.asked.isEmpty && exists(home.full("Pictures/a.jpg")) && exists(home.full("Pictures/b.jpg")), "nothing moves")
        suite.expect(result.left.map(\.reason) == [.lastCopy, .lastCopy], "because one has to stay: \(result.left.map(\.reason))")
        // A file of a group cannot slip past as a file on its own.
        let one = group(home, ["Pictures/a.jpg", "Pictures/b.jpg"], ticked: ["Pictures/b.jpg"])
        let slipped = pass(home, [one], rows: home.rows(["Pictures/a.jpg"]), mover: mover)
        suite.expect(slipped.moved.map(\.name) == ["b.jpg"] && exists(home.full("Pictures/a.jpg")), "it stays: \(slipped.moved.map(\.name))")
        // Nor may the file to keep be the file to move under another row.
        var twice = group(home, ["Pictures/a.jpg", "Pictures/a.jpg"])
        twice.rows[1].include = true
        let asked = mover.asked.count
        suite.expect(pass(home, [twice], mover: mover).moved.isEmpty && mover.asked.count == asked, "one file is not two copies")
    }

    private static func keeperGone(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let gone = group(home, ["Pictures/keep.jpg", "Pictures/extra.jpg"], ticked: ["Pictures/extra.jpg"])
        _ = unlink(home.full("Pictures/keep.jpg"))
        let mover = StandInMover(home)
        let result = pass(home, [gone], mover: mover)
        suite.expect(mover.asked.isEmpty && result.left.map(\.reason) == [.keeperLost], "with no file to keep nothing moves: \(mover.asked)")

        let changed = group(home, ["Pictures/k2.jpg", "Pictures/x2.jpg"], ticked: ["Pictures/x2.jpg"])
        home.write("Pictures/k2.jpg", bytes: 3)
        suite.expect(pass(home, [changed], mover: mover).moved.isEmpty && exists(home.full("Pictures/x2.jpg")), "nor with a changed one")

        let spare = group(home, ["Pictures/k3.jpg", "Pictures/m3.jpg", "Pictures/x3.jpg"], ticked: ["Pictures/x3.jpg"])
        _ = unlink(home.full("Pictures/k3.jpg"))
        suite.expect(pass(home, [spare], mover: mover).moved.map(\.name) == ["x3.jpg"], "the next unticked file is kept instead")
    }

    private static func keeperLostDuringMove(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let names = ["Pictures/keep.jpg", "Pictures/one.jpg", "Pictures/two.jpg"]
        let found = group(home, names, ticked: ["Pictures/one.jpg", "Pictures/two.jpg"])
        let mover = StandInMover(home)
        let keeper = home.full("Pictures/keep.jpg")
        mover.afterMove = { _ in _ = unlink(keeper) }
        let result = pass(home, [found], mover: mover)
        suite.expect(mover.asked.count == 1, "the group stops at once: \(mover.asked)")
        suite.expect(exists(home.full("Pictures/one.jpg")) && exists(home.full("Pictures/two.jpg")), "the file just moved is put back")
        suite.expect(result.moved.isEmpty && result.left.map(\.reason) == [.keeperLost, .keeperLost], "and both say why: \(result.left.map(\.reason))")
        suite.expect(home.record.load().isEmpty, "nothing is offered to Undo")
    }

    // MARK: - Duplicates

    private static func put(_ home: Home, _ relative: String, data: Data) -> String {
        let file = home.write(relative, bytes: 0)
        FileManager.default.createFile(atPath: file, contents: data)
        return file
    }

    private static func block(_ byte: UInt8, _ count: Int = 300_000) -> Data { Data(repeating: byte, count: count) }

    private static func duplicates(_ home: Home, _ change: (inout LuskoDuplicateFinder) -> Void = { _ in }) -> [LuskoCleanupGroup] {
        var finder = LuskoDuplicateFinder(gate: home.gate())
        finder.minimum = 1_000
        change(&finder)
        var groups: [LuskoCleanupGroup] = []
        finder.find(candidates(home), cancel: LuskoDUCancel(), found: { groups += $0 })
        return groups.sorted { $0.id < $1.id }
    }

    private static func differentMiddle(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        var other = block(1)
        other[150_000] = 2
        _ = put(home, "Documents/a.bin", data: block(1))
        _ = put(home, "Documents/b.bin", data: other)
        suite.expect(LuskoCleanupHash.ends(home.full("Documents/a.bin"), cancel: LuskoDUCancel())
                     == LuskoCleanupHash.ends(home.full("Documents/b.bin"), cancel: LuskoDUCancel()), "both ends are the same")
        suite.expect(duplicates(home).isEmpty, "a different middle is not a copy")
        _ = put(home, "Documents/c.bin", data: block(1))
        suite.expect(names(duplicates(home)) == [["a.bin", "c.bin"]], "the whole file decides: \(names(duplicates(home)))")
        _ = put(home, "Documents/d.bin", data: block(1, 999))
        _ = put(home, "Documents/e.bin", data: block(1, 999))
        suite.expect(duplicates(home).count == 1, "files under the smallest size are not compared")
        suite.expect(LuskoDuplicateFinder.minimumBytes == 1_000_000, "which is 1 MB")
    }

    private static func readError(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        // Two files that share their first 1 MB and differ after it, on a disk that fails there.
        var other = block(1, 2_000_000)
        other[1_500_000] = 2
        let first = put(home, "Documents/a.bin", data: block(1, 2_000_000))
        let second = put(home, "Documents/b.bin", data: other)
        let failing: LuskoCleanupHash.Read = { descriptor, buffer, count in
            guard lseek(descriptor, 0, SEEK_CUR) < 1_048_576 else {
                errno = EIO
                return -1
            }
            return Darwin.read(descriptor, buffer, count)
        }
        suite.expect(LuskoCleanupHash.full(first, cancel: LuskoDUCancel(), read: failing) == nil
                     && LuskoCleanupHash.full(second, cancel: LuskoDUCancel(), read: failing) == nil, "a failed read gives nothing")
        suite.expect(duplicates(home) { $0.read = failing }.isEmpty, "so the two are never copies")
        let short: LuskoCleanupHash.Read = { _, _, _ in 0 }
        suite.expect(LuskoCleanupHash.full(first, cancel: LuskoDUCancel(), read: short) == nil, "nor does a file that ends early")
        suite.expect(LuskoCleanupHash.full(home.write("abc.txt", bytes: 0), cancel: LuskoDUCancel())
                     == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "SHA-256 of nothing")
    }

    private static func cancelStops(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = put(home, "Documents/a.bin", data: block(1, 5_000_000))
        final class Count: @unchecked Sendable { var reads = 0 }
        let count = Count(), cancel = LuskoDUCancel()
        let stopping: LuskoCleanupHash.Read = { descriptor, buffer, size in
            count.reads += 1
            cancel.cancel()
            return Darwin.read(descriptor, buffer, size)
        }
        suite.expect(LuskoCleanupHash.full(file, cancel: cancel, read: stopping) == nil && count.reads == 1,
                     "Stop ends the reading at the next 1 MB: \(count.reads)")
    }

    private static func clones(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let original = put(home, "Documents/original.bin", data: block(3))
        let clone = home.full("Documents/clone.bin")
        suite.expect(clonefile(original, clone, 0) == 0, "a clone was made")
        var found = duplicates(home)
        suite.expect(found.count == 1 && found.first?.rows.map(\.offered) == [false, false], "clones are shown and not offered: \(found)")
        suite.expect(found.first?.reclaimable == 0, "nothing would be freed")
        _ = put(home, "Pictures/separate.bin", data: block(3))
        found = duplicates(home)
        let offered = found.first?.rows.filter(\.offered).map(\.name)
        suite.expect(offered == ["separate.bin"], "a copy with its own space is offered: \(String(describing: offered))")
        var groups = LuskoCleanupGroups()
        groups.add(found)
        groups.setInclude(true, path: clone)
        groups.selectExtras()
        suite.expect(groups.groups.first?.rows.filter(\.include).map(\.name) == ["separate.bin"], "a clone never ticks")
    }

    private static func notCompared(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a", "b", "c"] { _ = put(home, "Documents/\(name).bin", data: block(4)) }
        suite.expect(setxattr(home.full("Documents/c.bin"), XATTR_RESOURCEFORK_NAME, "fork", 4, 0, 0) == 0, "a resource fork was added")
        try? FileManager.default.createSymbolicLink(atPath: home.full("Documents/link.bin"), withDestinationPath: home.full("Documents/a.bin"))
        _ = put(home, "Pictures/Mine.photoslibrary/d.bin", data: block(4))
        _ = put(home, "Library/e.bin", data: block(4))
        suite.expect(names(duplicates(home)) == [["a.bin", "b.bin"]], "only ordinary files are compared: \(names(duplicates(home)))")
    }

    private static func suggestedCopy(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        // Written newest first, so that the dates below and not the order decide.
        for (index, path) in ["Downloads/report.bin", "Documents/report copy.bin", "Documents/report (2).bin",
                              "Documents/newer.bin", "Documents/older.bin"].enumerated() {
            let file = put(home, path, data: block(5))
            var times = [timeval(tv_sec: 1_000_000 - index * 1_000, tv_usec: 0), timeval(tv_sec: 1_000_000 - index * 1_000, tv_usec: 0)]
            if path == "Downloads/report.bin" { times = [timeval(tv_sec: 5, tv_usec: 0), timeval(tv_sec: 5, tv_usec: 0)] }
            suite.expect(utimes(file, &times) == 0, "dated")
        }
        let found = duplicates(home).first?.rows.map(\.name)
        suite.expect(found == ["older.bin", "newer.bin", "report (2).bin", "report copy.bin", "report.bin"],
                     "outside Downloads, not named a copy, then oldest: \(String(describing: found))")
    }

    private static func changedCopy(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        // Same size and date afterwards, so only reading the file again can tell.
        func rewrite(_ path: String, _ byte: UInt8) {
            let stat = LuskoCleanupStat.read(path)!
            let handle = FileHandle(forWritingAtPath: path)!
            try? handle.write(contentsOf: block(byte))
            try? handle.close()
            var times = [timeval(tv_sec: stat.modifiedSeconds, tv_usec: Int32(stat.modifiedNanos / 1_000)),
                         timeval(tv_sec: stat.modifiedSeconds, tv_usec: Int32(stat.modifiedNanos / 1_000))]
            _ = utimes(path, &times)
        }
        func copies(_ folder: String, _ names: [String], ticked: Set<String>) -> LuskoCleanupGroup {
            for name in names {
                let file = put(home, "\(folder)/\(name)", data: block(6))
                var times = [timeval(tv_sec: 1_000_000, tv_usec: 0), timeval(tv_sec: 1_000_000, tv_usec: 0)]
                _ = utimes(file, &times)
            }
            var found = duplicates(home).first { $0.rows[0].path.hasPrefix(home.full(folder) + "/") }!
            for index in found.rows.indices { found.rows[index].include = ticked.contains(found.rows[index].name) }
            try? FileManager.default.createDirectory(atPath: home.full(".done"), withIntermediateDirectories: true)
            return found
        }
        let mover = StandInMover(home)

        let changedKeeper = copies("One", ["keep.bin", "x.bin"], ticked: ["x.bin"])
        rewrite(home.full("One/keep.bin"), 7)
        var result = pass(home, [changedKeeper], mover: mover)
        suite.expect(mover.asked.isEmpty && result.left.map(\.reason) == [.keeperLost],
                     "a changed keeper stops its group: \(mover.asked) \(result.left)")
        try? FileManager.default.removeItem(atPath: home.full("One"))

        let spare = copies("Two", ["k1.bin", "k2.bin", "x.bin"], ticked: ["x.bin"])
        rewrite(home.full("Two/k1.bin"), 7)
        suite.expect(pass(home, [spare], mover: mover).moved.map(\.name) == ["x.bin"], "the next unticked copy is kept instead")
        try? FileManager.default.removeItem(atPath: home.full("Two"))

        let changedExtra = copies("Three", ["keep.bin", "x.bin"], ticked: ["x.bin"])
        rewrite(home.full("Three/x.bin"), 7)
        result = pass(home, [changedExtra], mover: mover)
        suite.expect(result.moved.isEmpty && result.left.map(\.reason) == [.refused(.changed)],
                     "a file that is no longer a copy stays: \(result.left)")
        try? FileManager.default.removeItem(atPath: home.full("Three"))

        // The keeper changes while the other copy is being read, after it was chosen.
        let racing = copies("Four", ["keep.bin", "x.bin"], ticked: ["x.bin"])
        let keeper = home.full("Four/keep.bin"), extra = home.full("Four/x.bin")
        var trash = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover)
        let real = trash.hash
        trash.hash = { path in
            let value = real(path)
            if path == extra { try? FileManager.default.removeItem(atPath: keeper) }
            return value
        }
        let asked = mover.asked.count
        result = trash.run([], groups: [racing], emptiesTrash: false, approval: approval)
        suite.expect(mover.asked.count == asked && exists(extra) && result.left.map(\.reason) == [.keeperLost],
                     "the keeper is looked at again just before the move: \(result.left)")
    }

    private static func looseCopies(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a", "b", "c"] { _ = put(home, "Documents/\(name).bin", data: block(8)) }
        _ = put(home, "Documents/d.bin", data: block(9))
        let mover = StandInMover(home)
        let rows = home.rows(["Documents/a.bin", "Documents/b.bin", "Documents/c.bin", "Documents/d.bin"])
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record, mover: mover)
            .run(rows, emptiesTrash: false, approval: approval)
        suite.expect(result.moved.map(\.name) == ["a.bin", "b.bin", "d.bin"] && exists(home.full("Documents/c.bin")),
                     "one of a set of copies stays even when the scan never compared them: \(result.moved.map(\.name))")
        suite.expect(result.left.map(\.reason) == [.lastCopy], "and says why: \(result.left)")
    }

    // MARK: - The whole scan

    private static func oneScan(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Movies/huge.bin", bytes: 60_000)
        photo(home, "Pictures/first.jpg", seed: 7)
        photo(home, "Pictures/second.jpg", seed: 7, shift: 4)
        final class Seen: @unchecked Sendable {
            var forbidden: [Bool] = []
            var large: [String] = []
            var groups: [[String]] = []
            var copies: [[String]] = []
        }
        let seen = Seen()
        let done = DispatchSemaphore(value: 0)
        // Two copies, which are also photos: listed as duplicates and nowhere else.
        photo(home, "Pictures/same.jpg", seed: 33)
        _ = copyfile(home.full("Pictures/same.jpg"), home.full("Documents-same.jpg"), nil, copyfile_flags_t(COPYFILE_DATA))
        var scan = LuskoCleanupScan(home: home.path, gate: home.gate())
        scan.duplicates.minimum = 1_000
        scan.large = home.finder()
        scan.large.huge = 50_000
        scan.large.large = 50_000
        let read = scan.similar.feature
        scan.similar.feature = { path in
            seen.forbidden.append(LuskoCleanupThreads.downloadsForbidden)
            return read(path)
        }
        let ready = scan
        // A thread of its own, so no earlier case has set the caller's policy.
        Thread.detachNewThread {
            ready.run(cancel: LuskoDUCancel(), onWorker: { seen.forbidden.append(LuskoCleanupThreads.downloadsForbidden) }) { event in
                switch event {
                case let .walking(rows, _): seen.large += rows.map(\.name)
                case let .walked(rows, _): seen.large += rows.map(\.name)
                case let .duplicates(groups): seen.copies += names(groups).map { $0.sorted() }
                case let .similar(groups): seen.groups += names(groups).map { $0.sorted() }
                default: break
                }
            }
            done.signal()
        }
        done.wait()
        suite.expect(seen.large == ["huge.bin"], "large files are found: \(seen.large)")
        suite.expect(seen.copies == [["Documents-same.jpg", "same.jpg"]], "copies are found: \(seen.copies)")
        suite.expect(seen.groups == [["first.jpg", "second.jpg"]], "and photos from the same walk: \(seen.groups)")
        suite.expect(seen.forbidden.count >= 7 && seen.forbidden.allSatisfy { $0 }, "no thread that reads may download: \(seen.forbidden)")
    }

    // MARK: - Around the edges

    private static func scheduleNeverReaches(_ suite: TestSuite) {
        typealias Flow = CleanerScanFlowTests
        let cleaner = Flow.Scanner.shared
        defer {
            Flow.Queue.pending = []
            Flow.Scanner.scanned = []
            Flow.Scanner.LuskoCleanerStore.starts = 0
            cleaner.reset()
        }
        cleaner.reset()
        for attended in [false, true] {
            cleaner.scan(attended: attended)
            Flow.Queue.drain()
            cleaner.reset()
        }
        suite.expect(!Flow.Scanner.scanned.isEmpty, "the Cleaner's scan ran")
        suite.expect(Flow.Scanner.LuskoCleanerStore.starts == 0, "and never started the file scan")
    }

    private static func realTrash(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let name = "lusko-cleanup-test-\(UUID().uuidString).bin"
        let file = home.write("Documents/" + name)
        let result = LuskoCleanupTrash(gate: home.gate(), record: home.record).run(home.rows(["Documents/" + name]), emptiesTrash: false, approval: approval)
        suite.expect(result.moved.count == 1 && result.left.isEmpty, "the system call moved it: \(result.left)")
        suite.expect(!exists(file) && result.moved.first.map { FilerTrashPolicy.isInATrash($0.to) && exists($0.to) } == true, "it is in a Trash")
        let undone = LuskoCleanupUndo(record: home.record, finder: { _, _ in .failure("not in a test") }).run()
        suite.expect(undone.restored.count == 1 && LuskoCleanupStat.read(file)?.size == 8_192, "and it comes back: \(undone.kept.map(\.reason))")
        if undone.restored.isEmpty, let left = result.moved.first { _ = unlink(left.to) }
    }

    private static func words(_ suite: TestSuite) {
        func fields(_ language: AppLanguage) -> [(String, String)] {
            Mirror(reflecting: LuskoCleanupStrings.localized(language)).children.map { ($0.label ?? "", $0.value as? String ?? "") }
        }
        func holes(_ text: String) -> [String] {
            ["%@", "%1$@", "%2$@"].map { "\($0):\(text.components(separatedBy: $0).count - 1)" }
        }
        let english = fields(.enUS)
        suite.expect(english.count == 40, "every word is read: \(english.count)")
        for language in AppLanguage.allCases {
            let own = fields(language)
            for (mine, theirs) in zip(own, english) {
                suite.expect(!mine.1.isEmpty && holes(mine.1) == holes(theirs.1), "\(language.rawValue) \(mine.0) keeps the blanks of the English")
                if language != .enUS { suite.expect(mine.1 != theirs.1, "\(language.rawValue) \(mine.0) is translated") }
            }
        }
    }
}
