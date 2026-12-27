// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 5 (docs/lusko/WPN-FILER-REBUILD.md §0.2 and Slice 5's acceptance): approve, move, undo. Every case runs against real scratch folders under /tmp, never a
// real folder. Expected values are HARDCODED. The protections that stop data loss each have a named case, and Tests/LuskoFilerMutations.sh breaks each one and requires
// that case to fail: nothing overwrites, a changed file waits, a link is not followed, undo is checked by identity and never makes a folder, and nothing moves without a grant.

import CryptoKit
import Darwin
import Foundation

enum LuskoFilerMoveTests {
    static let caseNames = [
        "testOnlyApprovedRowsMoveByteIdentical", "testNothingOverwritesAnything", "testAChangedFileWaits", "testCopyLeavesTheSourceAsItWas", "testUndoRestoresEveryFile",
        "testUndoNeverMakesAFolderOrGuesses", "testMappingIsWrittenOnceAndNeverOverwritten", "testHostileDestinationsAreRefused", "testAKilledBatchIsSettledFromTheDisk",
        "testNothingMovesWithoutAGrant", "testTenFailuresStopARun", "testSkipSticksAndDropClears",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerMoveTests"
        suite.run("\(t).testOnlyApprovedRowsMoveByteIdentical") { approvedMove(suite) }
        suite.run("\(t).testNothingOverwritesAnything") { noOverwrite(suite) }
        suite.run("\(t).testAChangedFileWaits") { changedWaits(suite) }
        suite.run("\(t).testCopyLeavesTheSourceAsItWas") { copyMode(suite) }
        suite.run("\(t).testUndoRestoresEveryFile") { undoRestores(suite) }
        suite.run("\(t).testUndoNeverMakesAFolderOrGuesses") { undoBlocks(suite) }
        suite.run("\(t).testMappingIsWrittenOnceAndNeverOverwritten") { mapping(suite) }
        suite.run("\(t).testHostileDestinationsAreRefused") { hostile(suite) }
        suite.run("\(t).testAKilledBatchIsSettledFromTheDisk") { killed(suite) }
        suite.run("\(t).testNothingMovesWithoutAGrant") { needsAGrant(suite) }
        suite.run("\(t).testTenFailuresStopARun") { breaker(suite) }
        suite.run("\(t).testSkipSticksAndDropClears") { skips(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var watched: URL
        var out: URL
        var applier: FilerApplier
    }

    private static let grant = FilerGrant.person(FilerPersonCommands.approval(what: "a test"))

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-move-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let watched = dir.appendingPathComponent("watched", isDirectory: true), out = dir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, watched: watched, out: out, applier: FilerApplier(store: store))
    }

    private static func cleanup(_ env: Env) { try? FileManager.default.removeItem(at: env.dir) }

    private static func sha(_ path: String) -> String? { FilerDeepExtractor.sha256(path: path, size: Int64.max / 2, limit: Int64.max) }

    private static func mtime(_ path: String) -> timespec? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mtimespec : nil
    }

    private static func setTime(_ path: String, _ time: timespec) {
        var times = [time, time]
        _ = utimensat(AT_FDCWD, path, &times, 0)
    }

    private static func write(_ url: URL, _ content: String) { try? content.write(to: url, atomically: true, encoding: .utf8) }

    private static func exists(_ path: String) -> Bool { FilerDiscovery.exists(path) }

    /// New bytes in the SAME file (same inode), so only the contents and the time can show it.
    private static func overwriteInPlace(_ path: String, _ content: String) {
        guard let handle = FileHandle(forWritingAtPath: path) else { return }
        try? handle.truncate(atOffset: 0)
        try? handle.write(contentsOf: Data(content.utf8))
        try? handle.close()
    }

    /// A real file in `directory`, listed in Library as a watched file.
    @discardableResult
    private static func file(_ e: Env, _ name: String, _ content: String, in directory: URL? = nil) -> FilerFileRow? {
        let url = (directory ?? e.watched).appendingPathComponent(name)
        write(url, content)
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f1", generation: e.store.beginScan())
        return e.store.row(path: url.path)
    }

    private static func request(_ e: Env, _ row: FilerFileRow, folder: String, name: String? = nil, op: FilerOp = .move, shaLimit: Int64 = 2_147_483_648) -> FilerMoveRequest {
        let facts = FilerDiscovery.facts(forPath: row.path)
        return FilerMoveRequest(fileID: row.id, fromPath: row.path, fileKey: facts?.fileKey ?? "", forHash: facts.map { FilerExtractor.hash(size: $0.size, modified: $0.modified) } ?? "",
                                contentSHA: sha(row.path), placePath: e.out.path, folder: folder, name: name ?? row.name, op: op, shaLimit: shaLimit)
    }

    private static func item(_ request: FilerMoveRequest) -> FilerApplyItem {
        FilerApplyItem(request: request, name: (request.fromPath as NSString).lastPathComponent, description: "A test file.", placeName: "out", folderID: "f1")
    }

    // MARK: 1. only approved rows move, byte identical, to exactly the shown path

    private static func approvedMove(_ suite: TestSuite) {
        guard let e = env("approved") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt", "alpha bytes"), let b = file(e, "b.txt", "bravo bytes"), let c = file(e, "c.txt", "charlie bytes") else { suite.expect(false, "three files"); return }
        let before = (sha(a.path), sha(b.path), sha(c.path))
        let cTime = mtime(c.path)
        // Only a and b are approved. c is not part of the request, so nothing can happen to it.
        let result = e.applier.apply([item(request(e, a, folder: "Home/Roof/2026", name: "A-renamed.txt")), item(request(e, b, folder: ""))], grant: grant, title: "Approved 2 files", source: "test")
        suite.expect(result.moved == [a.id, b.id] && result.refused.isEmpty && result.failed.isEmpty && !result.stoppedEarly, "both approved files moved: \(result)")
        let shown = e.out.path + "/Home/Roof/2026/A-renamed.txt"
        suite.expect(exists(shown) && !exists(a.path), "a is at exactly the path that was shown, and gone from where it was")
        suite.expect(sha(shown) == before.0 && sha(e.out.path + "/b.txt") == before.1, "and both are byte identical (SHA-256)")
        suite.expect(exists(c.path) && sha(c.path) == before.2 && mtime(c.path)?.tv_sec == cTime?.tv_sec && mtime(c.path)?.tv_nsec == cTime?.tv_nsec, "the file that was not approved is untouched, bytes and time")
        let run = e.store.runInfo(id: result.runID)
        suite.expect(run?.kind == "approved" && run?.title == "Approved 2 files" && run?.files == 2 && run?.done == 2 && run?.finishedAt != nil, "the run is recorded: \(String(describing: run))")
        let rows = e.store.runFiles(runID: result.runID)
        suite.expect(rows.map(\.state) == ["done", "done"] && rows[0].toPath == shown && rows[0].fromPath == a.path && rows[0].op == "move", "with each file's from, to and state")
        suite.expect(rows[0].decoded?.createdFolders == [e.out.path + "/Home", e.out.path + "/Home/Roof", e.out.path + "/Home/Roof/2026"] && rows[1].decoded?.createdFolders == [], "a three-level tree was made, level by level, and noted")
        suite.expect(rows[0].decoded?.journal?.ops.first?.kind == .move && rows[0].decoded?.journal?.ops.first?.to == shown, "and the journal says what really happened")
        let moved = e.store.row(id: a.id)
        suite.expect(moved?.path == shown && moved?.origin == "filed" && moved?.name == "A-renamed.txt" && moved?.folderID == nil, "Library follows the file to its new path: \(String(describing: moved?.path))")
        // Nothing moves with no request at all.
        suite.expect(e.applier.apply([], grant: grant, title: "nothing", source: "test").moved.isEmpty && exists(c.path), "an empty approval moves nothing")
    }

    // MARK: 2. never overwrites

    private static func noOverwrite(_ suite: TestSuite) {
        guard let e = env("overwrite") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        write(e.out.appendingPathComponent("x.txt"), "THE ORIGINAL THAT MUST SURVIVE")
        write(e.out.appendingPathComponent("y.txt"), "ANOTHER THAT MUST SURVIVE")
        try? FileManager.default.createDirectory(at: e.out.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        write(e.out.appendingPathComponent("Docs/z.txt"), "A THIRD THAT MUST SURVIVE")
        guard let x = file(e, "x.txt", "an intruder with the same name"), let y = file(e, "yy.txt", "intruder two"), let z = file(e, "zz.txt", "intruder three") else { suite.expect(false, "files"); return }
        let result = e.applier.apply([item(request(e, x, folder: "")), item(request(e, y, folder: "", name: "Y.TXT")), item(request(e, z, folder: "Docs", name: "z.txt"))], grant: grant, title: "t", source: "test")
        suite.expect(result.moved.isEmpty, "nothing moved onto an existing name, in either case: \(result)")
        suite.expect(result.refused[x.id] == FilerPlanner.nameTaken && result.refused[z.id] == FilerPlanner.nameTaken, "the answer says why, in words: \(result.refused)")
        let line = FilerLog.apply(result) ?? ""
        suite.expect(line == "3 file(s) did not move. \(FilerPlanner.nameTaken)", "the log counts them and says why once: \(line)")
        suite.expect((try? String(contentsOfFile: e.out.path + "/x.txt", encoding: .utf8)) == "THE ORIGINAL THAT MUST SURVIVE", "the file that was there still has its bytes")
        suite.expect((try? String(contentsOfFile: e.out.path + "/y.txt", encoding: .utf8)) == "ANOTHER THAT MUST SURVIVE", "also when the name differs only in case")
        suite.expect((try? String(contentsOfFile: e.out.path + "/Docs/z.txt", encoding: .utf8)) == "A THIRD THAT MUST SURVIVE", "and one inside a folder")
        suite.expect(exists(x.path) && exists(z.path) && exists(e.watched.path + "/yy.txt"), "and the files that were to move are where they were")
        suite.expect(e.store.runFiles(runID: result.runID).allSatisfy { $0.state == "failed" && !$0.note.isEmpty }, "each is recorded as not moved, with its reason")
        // The mover is also safe to call again with the same request: still nothing is replaced.
        let again = FilerMover().apply(request(e, x, folder: ""), grant: grant)
        if case .refused(let words) = again { suite.expect(words == FilerPlanner.nameTaken, "the mover alone refuses too") } else { suite.expect(false, "the mover alone refuses too: \(again)") }
    }

    // MARK: 3. a changed file waits

    private static func changedWaits(_ suite: TestSuite) {
        guard let e = env("changed") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        // Contents changed, size and time put back: only the SHA-256 can tell.
        guard let a = file(e, "a.txt", "AAAA contents"), let b = file(e, "b.txt", "BBBB contents"), let c = file(e, "c.txt", "CCCC contents"), let d = file(e, "d.txt", "DDDD contents") else { suite.expect(false, "files"); return }
        let ra = request(e, a, folder: "Out"), rb = request(e, b, folder: "Out"), rc = request(e, c, folder: "Out"), rd = request(e, d, folder: "Out")
        let originalTime = mtime(a.path)!
        overwriteInPlace(a.path, "XXXX contents")                         // same length
        setTime(a.path, originalTime)
        suite.expect(FilerDiscovery.facts(forPath: a.path).map { FilerExtractor.hash(size: $0.size, modified: $0.modified) } == ra.forHash, "the fixture really keeps size and time (so only the SHA can catch it)")
        overwriteInPlace(b.path, "BBBB contents, now longer")             // size changed
        try? FileManager.default.removeItem(atPath: c.path)               // replaced by another file with the very same bytes: a new identity
        write(URL(fileURLWithPath: c.path), "CCCC contents")
        setTime(c.path, mtime(d.path)!)
        try? FileManager.default.removeItem(atPath: d.path)               // gone
        let result = e.applier.apply([item(ra), item(rb), item(rc), item(rd)], grant: grant, title: "t", source: "test")
        suite.expect(result.moved.isEmpty, "none of the four moved: \(result)")
        suite.expect(result.refused[a.id] == FilerMover.contentWords, "same size and time, other bytes: refused by SHA-256 (\(result.refused[a.id] ?? "nil"))")
        suite.expect(result.refused[b.id] == FilerMover.changedWords, "another size: refused by identity")
        suite.expect(result.refused[c.id] == FilerMover.changedWords || result.refused[c.id] == FilerMover.contentWords, "another file under the same name: refused")
        suite.expect(result.refused[d.id] == FilerPlanner.sourceGone, "gone: refused")
        suite.expect(!exists(e.out.path + "/Out"), "no folder was made for any of them")
        suite.expect((try? String(contentsOfFile: a.path, encoding: .utf8)) == "XXXX contents", "and the changed file is exactly as it now is")
        // A file over the limit is checked by identity, size and time only, and the row says so by being allowed.
        guard let big = file(e, "big.bin", "123456789") else { suite.expect(false, "big"); return }
        let limited = e.applier.apply([item(request(e, big, folder: "Big", shaLimit: 4))], grant: grant, title: "t", source: "test")
        suite.expect(limited.moved == [big.id] && exists(e.out.path + "/Big/big.bin"), "over the SHA limit, identity stands in")
    }

    // MARK: 4. copy

    private static func copyMode(_ suite: TestSuite) {
        guard let e = env("copy") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "lusko-filer-test-\(UUID().uuidString.prefix(8)).txt", "copy me exactly") else { suite.expect(false, "file"); return }
        let originalSHA = sha(a.path), originalTime = mtime(a.path)
        let result = e.applier.apply([item(request(e, a, folder: "Copies/Here", op: .copy))], grant: grant, title: "Copied 1 file", source: "test")
        let copy = e.out.path + "/Copies/Here/" + a.name
        suite.expect(result.moved == [a.id] && exists(copy), "the copy is at the shown path")
        suite.expect(sha(a.path) == originalSHA && mtime(a.path)?.tv_sec == originalTime?.tv_sec && mtime(a.path)?.tv_nsec == originalTime?.tv_nsec, "the source is byte and time identical after a copy")
        suite.expect(sha(copy) == originalSHA, "and the copy holds the same bytes")
        let row = e.store.row(path: a.path)
        suite.expect(row?.path == a.path && row?.origin == "watched" && e.store.row(path: copy)?.origin == "filed", "Library keeps the original where it is and lists the copy as filed")
        let rows = e.store.runFiles(runID: result.runID)
        suite.expect(rows.first?.op == "copy" && rows.first?.decoded?.journal?.ops.first?.kind == .copy, "the run says it was a copy")
        let report = e.applier.undo(runID: result.runID)
        suite.expect(report.restored == 1 && report.trashed.count == 1 && !exists(copy), "undo sends the copy to the Trash: \(report)")
        suite.expect(exists(a.path) && sha(a.path) == originalSHA, "and the original is untouched")
        suite.expect(report.trashed.first.map { exists($0) } == true, "the copy is in the Trash")
        if let trashed = report.trashed.first { try? FileManager.default.removeItem(atPath: trashed) }     // the test's own copy
        suite.expect(e.store.row(path: copy) == nil, "Library forgot the copy")
    }

    // MARK: 5. undo

    private static func undoRestores(_ suite: TestSuite) {
        guard let e = env("undo") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt", "alpha"), let b = file(e, "b.txt", "bravo"), let c = file(e, "c.txt", "charlie") else { suite.expect(false, "files"); return }
        let shas = [a.path: sha(a.path), b.path: sha(b.path), c.path: sha(c.path)]
        let result = e.applier.apply([item(request(e, a, folder: "One/Two/Three")), item(request(e, b, folder: "One/Two/Three", name: "B2.txt")), item(request(e, c, folder: "Other"))], grant: grant, title: "t", source: "test")
        suite.expect(result.moved.count == 3, "three moved")
        let report = e.applier.undo(runID: result.runID)
        suite.expect(report.restored == 3 && report.blocked.isEmpty, "undo restores every file: \(report)")
        for path in [a.path, b.path, c.path] { suite.expect(exists(path) && sha(path) == shas[path] ?? nil, "\((path as NSString).lastPathComponent) is back with its bytes (SHA-256)") }
        suite.expect(!exists(e.out.path + "/One/Two/Three/a.txt") && !exists(e.out.path + "/Other/c.txt"), "and is not left at the destination")
        suite.expect(e.store.runFiles(runID: result.runID).allSatisfy { $0.state == "undone" }, "each row says undone")
        suite.expect(e.store.row(id: a.id)?.path == a.path && e.store.row(id: a.id)?.origin == "watched" && e.store.row(id: a.id)?.folderID == "f1", "Library has them as watched files again")
        suite.expect(Set(report.emptyFolders) == Set([e.out.path + "/One/Two/Three", e.out.path + "/Other"]), "the empty folders the run made are listed, not removed (One and One/Two still hold a folder): \(report.emptyFolders)")
        suite.expect(FilerDiscovery.isDirectory(e.out.path + "/One/Two/Three") && FilerDiscovery.isDirectory(e.out.path + "/Other"), "and are still there")
        suite.expect(e.applier.undo(runID: result.runID).restored == 0, "a second undo has nothing to do")
        // Redo moves them again, by the same checks.
        let items = e.applier.redoItems(runID: result.runID)
        suite.expect(items.count == 3, "redo has the three files")
        let redone = e.applier.apply(items, grant: grant, title: "Redo", source: "test", kind: "redo")
        suite.expect(redone.moved.count == 3 && sha(e.out.path + "/One/Two/Three/a.txt") == shas[a.path] ?? nil && sha(e.out.path + "/Other/c.txt") == shas[c.path] ?? nil, "redo puts them back, byte identical: \(redone)")
        suite.expect(e.store.runInfo(id: redone.runID)?.kind == "redo", "as a run of its own")
    }

    private static func undoBlocks(_ suite: TestSuite) {
        guard let e = env("blocked") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let w1 = e.watched.appendingPathComponent("w1"), w2 = e.watched.appendingPathComponent("w2"), w3 = e.watched.appendingPathComponent("w3"), w4 = e.watched.appendingPathComponent("w4")
        for w in [w1, w2, w3, w4] { try? FileManager.default.createDirectory(at: w, withIntermediateDirectories: true) }
        guard let ok = file(e, "ok.txt", "fine", in: w1), let gone = file(e, "gone.txt", "folder deleted", in: w2), let taken = file(e, "taken.txt", "name reused", in: w3),
              let swapped = file(e, "swapped.txt", "replaced", in: w4) else { suite.expect(false, "files"); return }
        let result = e.applier.apply([ok, gone, taken, swapped].map { item(request(e, $0, folder: "Filed")) }, grant: grant, title: "t", source: "test")
        suite.expect(result.moved.count == 4, "four moved")
        // The origin folder of one is deleted; another's name is taken by a different file; the last is replaced where it was put.
        try? FileManager.default.removeItem(at: w2)
        write(URL(fileURLWithPath: taken.path), "SOMEONE ELSE'S FILE")
        let swappedAt = e.out.path + "/Filed/swapped.txt"
        try? FileManager.default.removeItem(atPath: swappedAt)
        write(URL(fileURLWithPath: swappedAt), "a different file under the same name")
        let report = e.applier.undo(runID: result.runID)
        suite.expect(report.restored == 1 && exists(ok.path), "only the file that could be put back was: \(report.restored)")
        suite.expect(report.blocked.count == 3, "three are blocked, each reported: \(report.blocked)")
        let missing = report.blocked.first { $0.missingFolder != nil }
        suite.expect(missing?.missingFolder == w2.path && missing?.words == "Can't put this back: the folder w2 is gone.", "the deleted folder is named: \(String(describing: missing))")
        suite.expect(!exists(w2.path), "and it was NOT made again")
        suite.expect(exists(e.out.path + "/Filed/gone.txt"), "the file stays where the run put it")
        suite.expect((try? String(contentsOfFile: taken.path, encoding: .utf8)) == "SOMEONE ELSE'S FILE" && exists(e.out.path + "/Filed/taken.txt"), "a name taken in the meantime is never replaced, and the filed file stays")
        suite.expect((try? String(contentsOfFile: swappedAt, encoding: .utf8)) == "a different file under the same name" && !exists(swapped.path), "a file that is not the one the run put there is left alone")
        suite.expect(report.blocked.contains { $0.words.contains("something is already at \(taken.path)") }, "the name taken is reported by the identity check, with the path it found: \(report.blocked.map(\.words))")
        suite.expect(report.blocked.contains { $0.words.contains("is not the one this run moved") }, "and the file that was replaced is reported as not the one the run moved")
        suite.expect(e.store.runFiles(runID: result.runID).filter { $0.state == "done" }.count == 3, "the blocked ones are still 'done', so Undo can be tried again")
        let status = e.applier.undoStatus(of: e.store.runFiles(runID: result.runID).first { $0.name == "gone.txt" }!)
        suite.expect(status == "Can't put this back: the folder w2 is gone.", "History can say so before Undo is pressed")
    }

    // MARK: 6. mapping.txt

    private static func mapping(_ suite: TestSuite) {
        guard let e = env("mapping") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt", "alpha"), let b = file(e, "b.txt", "bravo") else { suite.expect(false, "files"); return }
        var notes = FilerPlanNotes()
        notes.summary = "Two files in two folders."
        notes.attention = ["A page is missing."]
        let job = FilerMappingJob(placeKey: "o1", placePath: e.out.path, notes: notes, reasons: [a.id: "It is an alpha."])
        let first = e.applier.apply([item(request(e, a, folder: "Alpha"))], grant: grant, title: "t", source: "test", mapping: job)
        let path1 = e.out.path + "/mapping.txt"
        suite.expect(first.mappingPath == path1 && exists(path1), "mapping.txt is written in the place")
        let text = (try? String(contentsOfFile: path1, encoding: .utf8)) ?? ""
        suite.expect(text.contains("SUMMARY\nTwo files in two folders.") && text.contains("- A page is missing.") && text.contains("a.txt -> out/Alpha/a.txt") && text.contains("why: It is an alpha."), "written from the run: \(text)")
        let before = sha(path1)
        let second = e.applier.apply([item(request(e, b, folder: "Bravo"))], grant: grant, title: "t", source: "test", mapping: job)
        suite.expect(second.mappingPath == e.out.path + "/mapping-2.txt" && exists(e.out.path + "/mapping-2.txt"), "a second run writes mapping-2.txt")
        suite.expect(sha(path1) == before, "and never overwrites the first")
        // A mapping.txt that somebody else made is not replaced either.
        write(e.out.appendingPathComponent("mapping-3.txt"), "MINE")
        guard let c = file(e, "c.txt", "charlie") else { return }
        let third = e.applier.apply([item(request(e, c, folder: "Charlie"))], grant: grant, title: "t", source: "test", mapping: job)
        suite.expect(third.mappingPath == e.out.path + "/mapping-4.txt" && (try? String(contentsOfFile: e.out.path + "/mapping-3.txt", encoding: .utf8)) == "MINE", "a file already named so is stepped over, not replaced")
        // Undo Run sends the list to the Trash with the rest.
        let report = e.applier.undo(runID: first.runID)
        suite.expect(report.restored >= 1 && !exists(path1) && exists(e.out.path + "/mapping-2.txt"), "undoing the first run takes its list away and leaves the second's")
        report.trashed.forEach { try? FileManager.default.removeItem(atPath: $0) }
        // No list when none was asked for, and none when nothing moved.
        guard let d = file(e, "d.txt", "delta") else { return }
        let none = e.applier.apply([item(request(e, d, folder: "D"))], grant: grant, title: "t", source: "test")
        suite.expect(none.mappingPath == nil && !exists(e.out.path + "/mapping.txt"), "no mapping when the run did not ask for one")
    }

    // MARK: 7. hostile destinations

    private static func hostile(_ suite: TestSuite) {
        guard let e = env("hostile") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let elsewhere = e.dir.appendingPathComponent("elsewhere", isDirectory: true)
        try? FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(atPath: e.out.path + "/link", withDestinationPath: elsewhere.path)
        write(e.out.appendingPathComponent("plainfile"), "I am a file, not a folder")
        guard let a = file(e, "a.txt", "alpha") else { suite.expect(false, "file"); return }
        let table: [(folder: String, name: String)] = [("../escape", "a.txt"), ("..", "a.txt"), ("/etc", "a.txt"), ("~/x", "a.txt"), (".hidden", "a.txt"), ("ok", ".a.txt"), ("a//b", "a.txt"), ("ok", "x/y.txt"),
                                                      ("ok", "a.pdf"), ("link", "a.txt"), ("link/deeper/still", "a.txt"), ("plainfile", "a.txt"), ("plainfile/sub", "a.txt"), (String(repeating: "d/", count: 600), "a.txt")]
        for (folder, name) in table {
            let outcome = FilerMover().apply(request(e, a, folder: folder, name: name), grant: grant)
            if case .refused = outcome { suite.expect(true, "refused: \(folder.prefix(20)) / \(name)") } else { suite.expect(false, "\(folder.prefix(20)) / \(name) must be refused, got \(outcome)") }
        }
        suite.expect(exists(a.path) && (try? FileManager.default.contentsOfDirectory(atPath: elsewhere.path))?.isEmpty == true, "the file is where it was and nothing reached the folder behind the link")
        suite.expect((try? FileManager.default.contentsOfDirectory(atPath: e.out.path).sorted()) == ["link", "plainfile"], "and nothing was made in the place")
        // The place itself is a link.
        try? FileManager.default.createSymbolicLink(atPath: e.dir.path + "/placelink", withDestinationPath: e.out.path)
        var viaLink = request(e, a, folder: "X")
        viaLink.placePath = e.dir.path + "/placelink"
        if case .refused(let words) = FilerMover().apply(viaLink, grant: grant) { suite.expect(words == FilerPlanner.placeGone, "a place that is a link is refused") } else { suite.expect(false, "a place that is a link is refused") }
        // A source that is a link is not a file Filer moves.
        try? FileManager.default.createSymbolicLink(atPath: e.watched.path + "/sym.txt", withDestinationPath: a.path)
        var sym = request(e, a, folder: "X")
        sym.fromPath = e.watched.path + "/sym.txt"
        if case .refused(let words) = FilerMover().apply(sym, grant: grant) { suite.expect(words == FilerPlanner.sourceGone, "a link as the source is refused") } else { suite.expect(false, "a link as the source is refused") }
        suite.expect(exists(a.path) && !exists(e.out.path + "/X"), "and nothing moved")
        // Onto itself.
        var same = request(e, a, folder: "")
        same.placePath = e.watched.path
        if case .refused(let words) = FilerMover().apply(same, grant: grant) { suite.expect(words == FilerPlanner.alreadyThere, "a file is not moved onto itself") } else { suite.expect(false, "a file is not moved onto itself") }
        // The plain case still works, so the refusals above are about the destination and not about the fixture.
        let fine = FilerMover().apply(request(e, a, folder: "Fine/Here"), grant: grant)
        if case .moved = fine { suite.expect(exists(e.out.path + "/Fine/Here/a.txt"), "a plain destination in the same place moves") } else { suite.expect(false, "a plain destination moves: \(fine)") }
    }

    // MARK: 8. killed mid-batch

    private static func killed(_ suite: TestSuite) {
        guard let e = env("killed") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let moved = file(e, "moved.txt", "moved before the kill"), let notMoved = file(e, "notmoved.txt", "still here"), let lost = file(e, "lost.txt", "who knows"),
              let copied = file(e, "copied.txt", "copied before the kill") else { suite.expect(false, "files"); return }
        // Each is written 'planned', as the applier does, and then the process "dies": only the first and the last get as far as the disk.
        var rows: [Int64] = []
        for (row, op) in [(moved, FilerOp.move), (notMoved, .move), (lost, .move), (copied, .copy)] {
            let req = request(e, row, folder: "Sorted", op: op)
            let id = (try? e.store.addRunFile(runID: (try? e.store.createRun(kind: "approved", title: "t", source: "test")) ?? 0, fileID: row.id, name: row.name, description: "", fromPath: req.fromPath, toPath: req.destination,
                                              op: op.rawValue, tx: FilerRunFileTx(request: req, folderID: "f1"))) ?? 0
            rows.append(id)
        }
        suite.expect(e.store.plannedRunFiles().count == 4, "four files are written planned")
        _ = FilerMover().apply(request(e, moved, folder: "Sorted"), grant: grant)
        _ = FilerMover().apply(request(e, copied, folder: "Sorted", op: .copy), grant: grant)
        try? FileManager.default.removeItem(atPath: lost.path)
        // Relaunch.
        let settled = FilerApplier(store: e.store).settleInterrupted()
        suite.expect(settled == 4 && e.store.plannedRunFiles().isEmpty, "every planned file is settled on the next start (\(settled))")
        let states = rows.compactMap { e.store.runFile(id: $0) }
        suite.expect(states.map(\.state) == ["done", "failed", "failed", "done"], "each is what the disk says: \(states.map(\.state))")
        suite.expect(states[0].note.contains("found where it should be") && states[1].note == "Lusko closed before this moved. It is still where it was.", "with the reason in words: \(states.map(\.note))")
        suite.expect(states[2].note.contains("could not be told"), "a file that is nowhere says it cannot be told")
        suite.expect(e.store.row(id: moved.id)?.path == e.out.path + "/Sorted/moved.txt" && exists(notMoved.path), "Library follows the one that moved, and the one that did not stays")
        // What was settled can be undone like any other.
        let report = FilerApplier(store: e.store).undo(runID: states[0].runID)
        suite.expect(report.restored >= 1 && exists(moved.path), "a settled file can be undone: \(report)")
        report.trashed.forEach { try? FileManager.default.removeItem(atPath: $0) }
    }

    // MARK: 9. nothing moves without a grant

    private static func needsAGrant(_ suite: TestSuite) {
        let root = "Sources/Vorssaint/Lusko/Features/Filer"
        var all: [String] = []
        for sub in ["", "/Live", "/Surface"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root + sub)) ?? []
            all += names.filter { $0.hasSuffix(".swift") }.map { "\(sub.isEmpty ? "" : String(sub.dropFirst()) + "/")\($0)" }
        }
        suite.expect(all.count > 60, "the scan sees the Filer sources (\(all.count))")
        func code(_ file: String) -> String {
            let raw = (try? String(contentsOfFile: root + "/" + file, encoding: .utf8)) ?? ""
            return raw.split(separator: "\n", omittingEmptySubsequences: false).filter { let t = $0.trimmingCharacters(in: .whitespaces); return !t.hasPrefix("//") }.joined(separator: "\n")
        }
        func users(_ word: String) -> [String] { all.filter { code($0).contains(word) }.sorted() }
        suite.expect(users(".moveItem(") == ["FilerApplier.swift", "FilerMover.swift"], "moveItem is called by the mover and by undo, nowhere else: \(users(".moveItem("))")
        suite.expect(users(".copyItem(") == ["FilerMover.swift", "FilerStore.swift"], "copyItem by the mover, and by the store for the dated copy of its own library file: \(users(".copyItem("))")
        suite.expect(users(".trashItem(") == ["FilerApplier.swift", "FilerMover.swift"], "and the Trash by the mover (a bad copy) and by undo (a copy it made): \(users(".trashItem("))")
        suite.expect(users(".replaceItem(").isEmpty && users("LuskoRuleExecutor").isEmpty, "nothing replaces an item, and the old executor is not used")
        for file in ["FilerMover.swift", "FilerApplier.swift"] {
            for word in [".removeItem(", "unlink(", "rmdir(", "remove(", "NSWorkspace", "Process("] { suite.expect(!code(file).contains(word), "\(file) has no \(word)") }
        }
        suite.expect(users("PersonApproval(") == ["FilerGrant.swift"], "a PersonApproval is made in FilerGrant.swift only: \(users("PersonApproval("))")
        suite.expect(users("FilerPersonCommands.approval(") == ["Live/FilerApplyCommands.swift", "Live/FilerTrashCommands.swift"], "and only a screen's command asks for one: \(users("FilerPersonCommands.approval("))")
        suite.expect(users("FolderAutoGrant(") == ["FilerAutoGate.swift"], "a FolderAutoGrant is made by the gate only: \(users("FolderAutoGrant("))")
        for file in ["FilerOrganizeParse.swift", "FilerOrganizePrompt.swift", "FilerPlanRunner.swift", "FilerPlanStages.swift", "FilerDeepReader.swift", "FilerWorkbench.swift", "FilerOrganizer.swift", "FilerActions.swift"] {
            let text = code(file)
            suite.expect(!text.isEmpty, "\(file) was read")
            for word in ["FilerMover", "FilerApplier", "FilerMoving", "FilerGrant", "PersonApproval", "FolderAutoGrant"] { suite.expect(!text.contains(word), "\(file) holds no \(word): a reply has no way to a move") }
        }
        // The applier cannot be asked to move without a grant: this call is the only shape there is, and it takes one.
        guard let e = env("grant") else { suite.expect(false, "env"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt", "alpha") else { return }
        let result = e.applier.apply([item(request(e, a, folder: "X"))], grant: .person(FilerPersonCommands.approval(what: "Approved 1 file")), title: "t", source: "s")
        suite.expect(result.moved == [a.id] && e.store.runInfo(id: result.runID)?.kind == "approved", "a person's grant files the run as approved")
    }

    // MARK: 10. ten failures in a row

    private final class Scripted: FilerMoving, @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        let outcome: @Sendable (Int) -> FilerMoveOutcome
        init(_ outcome: @escaping @Sendable (Int) -> FilerMoveOutcome) { self.outcome = outcome }
        var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
        func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome {
            lock.lock(); calls += 1; let n = calls; lock.unlock()
            return outcome(n)
        }
    }

    private static func breaker(_ suite: TestSuite) {
        guard let e = env("breaker") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let items = (1...15).compactMap { file(e, "f\($0).txt", "x\($0)") }.map { item(request(e, $0, folder: "F")) }
        suite.expect(items.count == 15, "fifteen requests")
        let failing = Scripted { _ in .failed("The disk said no.") }
        let stopped = FilerApplier(store: e.store, mover: failing).apply(items, grant: grant, title: "t", source: "s")
        suite.expect(stopped.stoppedEarly && failing.count == 10 && stopped.failed.count == 10 && stopped.notAttempted == 5, "ten failures in a row end the run: \(failing.count) tried, \(stopped.notAttempted) left alone")
        // Refusals touch nothing, so they do not count.
        let refusing = Scripted { _ in .refused("No.") }
        let refused = FilerApplier(store: e.store, mover: refusing).apply(items, grant: grant, title: "t", source: "s")
        suite.expect(!refused.stoppedEarly && refusing.count == 15 && refused.refused.count == 15, "fifteen refusals do not stop a run")
        // A success in between starts the count again.
        let mixed = Scripted { n in n % 6 == 0 ? .moved(FilerMoved(op: LuskoRuleJournalOp(kind: .move, from: "/a", to: "/b", fileKey: "k"), createdFolders: [], destination: "/b", sha: nil)) : .failed("no") }
        let reset = FilerApplier(store: e.store, mover: mixed).apply(items, grant: grant, title: "t", source: "s")
        suite.expect(!reset.stoppedEarly && mixed.count == 15, "a success resets the count: \(mixed.count) tried")
        // Stop keeps what is done.
        let calls = Scripted { _ in .refused("x") }
        let flag = Scripted { _ in .refused("x") }
        _ = flag
        let cut = FilerApplier(store: e.store, mover: calls).apply(items, grant: grant, title: "t", source: "s", isCancelled: { calls.count >= 4 })
        suite.expect(cut.stoppedEarly && calls.count == 4 && cut.notAttempted == 11, "Stop ends a run between files: \(calls.count) tried")
    }

    // MARK: 11. skips

    private static func skips(_ suite: TestSuite) {
        guard let e = env("skip") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt", "alpha") else { suite.expect(false, "file"); return }
        _ = try? e.store.saveProposal(FilerProposalInput(fileID: a.id, bucket: .file, outcome: nil, certainty: .none, ruleID: nil, ruleText: nil, newName: nil, destKey: nil, destDir: e.out.path, newFolder: false,
                                                         why: "w", rulesetHash: "h", forHash: "x", problem: nil))
        e.store.skipFile(id: a.id)
        suite.expect(e.store.openProposalCount() == 0 && e.store.proposal(id: 1)?.state == "skipped", "a skipped file's proposal is closed as skipped")
        // A rescan that sees the file again does not bring it back.
        guard let facts = FilerDiscovery.facts(forPath: a.path) else { return }
        _ = try? e.store.upsert([facts], folderID: "f1", arrival: true, generation: e.store.beginScan())
        write(URL(fileURLWithPath: a.path), "alpha, edited")
        guard let changed = FilerDiscovery.facts(forPath: a.path) else { return }
        _ = try? e.store.upsert([changed], folderID: "f1", arrival: true, generation: e.store.beginScan())
        suite.expect(e.store.arrivalCandidates(limit: 10).isEmpty, "a skipped file does not come back after a rescan, even when it changed")
        // Dropping it is asking again.
        e.store.reopenDropped(path: a.path)
        suite.expect(e.store.arrivalCandidates(limit: 10).map(\.id) == [a.id], "dropping it on Filer clears the skip")
        suite.expect(e.store.proposal(id: 1)?.state == "superseded", "and the old skipped row is out of the way")
        // A file Filer already knows and has no decision pending for (read before, unchanged, never skipped) is asked about again when dropped.
        guard let b = file(e, "b.txt", "beta") else { suite.expect(false, "file b"); return }
        suite.expect(!e.store.arrivalCandidates(limit: 10).map(\.id).contains(b.id), "a known file wants no decision before it is dropped")
        e.store.reopenDropped(path: b.path)
        suite.expect(e.store.arrivalCandidates(limit: 10).map(\.id).contains(b.id), "dropping a known, unchanged file asks about it again")
    }
}
