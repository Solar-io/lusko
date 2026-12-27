// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Renamer: the rules, the preview and, above all, the run. The run is tested on REAL temp folders through the
// shipped `LuskoRenamerDisk`: collisions, swaps, chains, a case-only change, a folder renamed together with
// what is inside it, a failure injected half way (everything is put back) and undo. Expected values are
// written out by hand.

import Foundation

enum LuskoRenamerTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoRenamerTests.testFindReplace") { findReplace(suite) }
        suite.run("LuskoRenamerTests.testRegexAndBadPattern") { regex(suite) }
        suite.run("LuskoRenamerTests.testCaseAddTextNumberingDate") { casePrefixNumberDate(suite) }
        suite.run("LuskoRenamerTests.testExtensionsAreKeptUnlessOptedIn") { extensions(suite) }
        suite.run("LuskoRenamerTests.testPreviewRefusesBadNamesAndCollisions") { previewProblems(suite) }
        suite.run("LuskoRenamerTests.testChainAndSwapPreview") { chainAndSwapPreview(suite) }
        suite.run("LuskoRenamerTests.testRenamesRealFilesAndKeepsContent") { realRename(suite) }
        suite.run("LuskoRenamerTests.testSwapAndChain") { swapAndChain(suite) }
        suite.run("LuskoRenamerTests.testCaseOnlyRename") { caseOnly(suite) }
        suite.run("LuskoRenamerTests.testNeverOverwrites") { neverOverwrites(suite) }
        suite.run("LuskoRenamerTests.testFolderAndItsContents") { nested(suite) }
        suite.run("LuskoRenamerTests.testFailureHalfWayRollsEverythingBack") { rollback(suite) }
        suite.run("LuskoRenamerTests.testFailedRollbackIsReported") { failedRollback(suite) }
        suite.run("LuskoRenamerTests.testUndoRestoresExactNames") { undo(suite) }
        suite.run("LuskoRenamerTests.testUndoRefusesWhenSomethingChanged") { undoChanged(suite) }
        suite.run("LuskoRenamerTests.testUndoStore") { undoStore(suite) }
        suite.run("LuskoRenamerTests.testFinderListKeepsANewlineInsideOnePath") { finderList(suite) }
    }

    // MARK: Helpers

    private static let disk = LuskoRenamerDisk()
    private static let noon = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00 UTC
    private static let utc = TimeZone(identifier: "UTC")!

    private static func item(_ path: String, dir: Bool = false, package: Bool = false,
                             created: Date? = nil, modified: Date? = nil) -> LuskoRenamerItem {
        LuskoRenamerItem(path: path, isDirectory: dir, isPackage: package, created: created, modified: modified)
    }

    private static func names(_ items: [LuskoRenamerItem], _ rules: LuskoRenamerRules) -> [String] {
        (try? LuskoRenamerNamer.names(for: items, rules: rules, now: noon, timeZone: utc)) ?? ["<error>"]
    }

    private static func tempDir() -> String {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("lusko-renamer-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return (path as NSString).resolvingSymlinksInPath
    }

    /// Files whose content is their own original name, so a rename that mixed two files up shows.
    @discardableResult
    private static func make(_ dir: String, _ names: [String]) -> [String] {
        names.map { name in
            let path = (dir as NSString).appendingPathComponent(name)
            try? name.write(toFile: path, atomically: true, encoding: .utf8)
            return path
        }
    }

    private static func realItem(_ path: String) -> LuskoRenamerItem {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return item(path, dir: isDir.boolValue)
    }

    private static func listing(_ dir: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
    }

    private static func content(_ dir: String, _ name: String) -> String? {
        try? String(contentsOfFile: (dir as NSString).appendingPathComponent(name), encoding: .utf8)
    }

    private static func plan(_ dir: String, _ files: [String], _ rules: LuskoRenamerRules) -> LuskoRenamerPlan {
        LuskoRenamerPlanner.make(items: files.map { realItem((dir as NSString).appendingPathComponent($0)) },
                                 rules: rules, now: noon, timeZone: utc, fileSystem: disk)
    }

    private static func replace(_ find: String, _ with: String) -> LuskoRenamerRules {
        var r = LuskoRenamerRules()
        r.findEnabled = true
        r.find = find
        r.replace = with
        return r
    }

    /// A disk that fails the Nth move (1-based) and every move listed in `alsoFailing` by destination name.
    private final class FlakyDisk: LuskoRenamerFileSystem {
        var moves = 0
        let failAt: Int
        var failRollbackTo: Set<String> = []
        private var failing = false
        init(failAt: Int) { self.failAt = failAt }
        func fileID(atPath path: String) -> LuskoRenamerFileID? { LuskoRenamerTests.disk.fileID(atPath: path) }
        func move(from: String, to: String) throws {
            moves += 1
            if moves == failAt { failing = true; throw LuskoRenamerFSError(code: EACCES) }
            if failing, failRollbackTo.contains((to as NSString).lastPathComponent) {
                throw LuskoRenamerFSError(code: EIO)
            }
            try LuskoRenamerTests.disk.move(from: from, to: to)
        }
    }

    // MARK: Rules

    private static func findReplace(_ suite: TestSuite) {
        let items = [item("/d/IMG_001.jpg"), item("/d/Img_002.JPG")]
        suite.expect(names(items, replace("IMG", "Photo")) == ["Photo_001.jpg", "Photo_002.JPG"],
                     "renamer: plain find is case-insensitive by default and keeps each extension")
        var strict = replace("IMG", "Photo")
        strict.matchCase = true
        suite.expect(names(items, strict) == ["Photo_001.jpg", "Img_002.JPG"],
                     "renamer: match case replaces only the exact text")
        suite.expect(names([item("/d/a.b.c.txt")], replace(".", "-")) == ["a-b-c.txt"],
                     "renamer: plain find treats a dot as a dot, not a wildcard, and spares the extension")
        suite.expect(names([item("/d/x.txt")], replace("", "y")) == ["x.txt"],
                     "renamer: an empty find changes nothing")
        var off = replace("x", "y")
        off.findEnabled = false
        suite.expect(names([item("/d/x.txt")], off) == ["x.txt"], "renamer: a switched-off find changes nothing")
    }

    private static func regex(_ suite: TestSuite) {
        var r = replace("(\\d+)-(\\d+)", "$2-$1")
        r.useRegex = true
        suite.expect(names([item("/d/12-34 report.pdf")], r) == ["34-12 report.pdf"],
                     "renamer: a regex replacement can reorder capture groups")
        var anchored = replace("^", "NEW_")
        anchored.useRegex = true
        suite.expect(names([item("/d/a.txt")], anchored) == ["NEW_a.txt"], "renamer: a regex anchor adds at the start")
        var bad = replace("(unclosed", "x")
        bad.useRegex = true
        let planned = LuskoRenamerPlanner.make(items: [item("/d/a.txt")], rules: bad, fileSystem: disk)
        suite.expect(planned.ruleError != nil && !planned.canRun && planned.changedCount == 0,
                     "renamer: an invalid pattern is reported and blocks the run")
    }

    private static func casePrefixNumberDate(_ suite: TestSuite) {
        var r = LuskoRenamerRules()
        r.caseMode = .upper
        suite.expect(names([item("/d/hello world.txt")], r) == ["HELLO WORLD.txt"],
                     "renamer: upper case leaves the extension alone")
        r.caseMode = .title
        suite.expect(names([item("/d/hello world.txt")], r) == ["Hello World.txt"], "renamer: title case")
        r.caseMode = .lower
        suite.expect(names([item("/d/HELLO.TXT")], r) == ["hello.TXT"], "renamer: lower case keeps the extension's case")

        var add = LuskoRenamerRules()
        add.prefix = "2027_"
        add.suffix = "_final"
        suite.expect(names([item("/d/plan.md")], add) == ["2027_plan_final.md"],
                     "renamer: prefix and suffix go around the stem, before the extension")

        var n = LuskoRenamerRules()
        n.numberingEnabled = true
        n.numberStart = 7
        n.numberStep = 5
        n.numberPadding = 3
        let three = [item("/d/a.txt"), item("/d/b.txt"), item("/d/c.txt")]
        suite.expect(names(three, n) == ["a 007.txt", "b 012.txt", "c 017.txt"],
                     "renamer: numbering starts at 7, steps by 5, pads to 3 digits, goes after the name")
        n.numberPosition = .before
        n.numberSeparator = "_"
        suite.expect(names(three, n) == ["007_a.txt", "012_b.txt", "017_c.txt"],
                     "renamer: numbering can go before the name with its own separator")

        var d = LuskoRenamerRules()
        d.dateEnabled = true
        d.dateSource = .today
        suite.expect(names([item("/d/a.txt")], d) == ["2027-01-15 a.txt"], "renamer: today's date in yyyy-MM-dd, before")
        d.dateSource = .modified
        d.dateFormat = "yyyyMMdd"
        d.datePosition = .after
        d.dateSeparator = "-"
        let modified = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14 22:13 UTC
        suite.expect(names([item("/d/a.txt", modified: modified)], d) == ["a-20231114.txt"],
                     "renamer: the modified date, own format, after the name")
        d.dateSource = .created
        suite.expect(names([item("/d/a.txt")], d) == ["a.txt"], "renamer: an item with no created date skips the date step")
    }

    private static func extensions(_ suite: TestSuite) {
        var r = replace("txt", "md")
        suite.expect(names([item("/d/txt notes.txt")], r) == ["md notes.txt"],
                     "renamer: by default the extension is out of reach of find and replace")
        r.includeExtension = true
        suite.expect(names([item("/d/txt notes.txt")], r) == ["md notes.md"],
                     "renamer: with the opt-in the extension is part of the name")
        suite.expect(names([item("/d/.bashrc")], replace("bash", "zsh")) == [".zshrc"],
                     "renamer: a dotfile has no extension to split off")
        suite.expect(names([item("/d/v1.2 release", dir: true)], replace("release", "final")) == ["v1.2 final"],
                     "renamer: a plain folder is renamed whole")
        suite.expect(names([item("/d/Tool.app", dir: true, package: true)], replace("Tool", "Tool 2")) == ["Tool 2.app"],
                     "renamer: a package keeps its .app")
        var up = LuskoRenamerRules()
        up.caseMode = .upper
        suite.expect(names([item("/d/README")], up) == ["README"], "renamer: a name with no dot is only a stem")
    }

    // MARK: Preview

    private static func previewProblems(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a.txt", "b.txt", "taken.txt", "x.txt"])

        func problems(_ rules: LuskoRenamerRules, _ files: [String] = ["a.txt"]) -> [[LuskoRenamerProblem]] {
            plan(dir, files, rules).entries.map(\.problems)
        }
        var empty = LuskoRenamerRules()
        empty.findEnabled = true
        empty.useRegex = true
        empty.find = ".*"
        empty.replace = ""
        empty.includeExtension = true
        suite.expect(problems(empty) == [[.emptyName]], "renamer: a name that would be empty is refused")
        suite.expect(problems(replace("a", "x/y")) == [[.badCharacter("/")]], "renamer: a slash is refused")
        suite.expect(problems(replace("a", "x:y")) == [[.badCharacter(":")]], "renamer: a colon is refused")
        suite.expect(problems(replace("a", String(repeating: "z", count: 300))) == [[.tooLong(304)]],
                     "renamer: a name over 255 bytes is refused with its length")
        suite.expect(problems(replace("a", "taken")) == [[.alreadyExists]],
                     "renamer: a name already taken on disk by something outside the batch is refused")

        // Two items become the same name.
        var same = LuskoRenamerRules()
        same.findEnabled = true
        same.useRegex = true
        same.find = "^[ab]"
        same.replace = "n"
        let collide = plan(dir, ["a.txt", "b.txt"], same)
        suite.expect(collide.entries.map(\.problems) == [[.duplicateInBatch], [.duplicateInBatch]] && !collide.canRun,
                     "renamer: two items that would get one name are both refused and the run is blocked")
        // The same, differing only in case.
        var caseClash = LuskoRenamerRules()
        caseClash.findEnabled = true
        caseClash.useRegex = true
        caseClash.find = "^a"
        caseClash.replace = "B"
        let clash = plan(dir, ["a.txt", "b.txt"], caseClash)
        suite.expect(clash.entries.map(\.problems) == [[.duplicateInBatch], []] && !clash.canRun,
                     "renamer: a new name that differs only in case from another item's name counts as the same name")

        let none = plan(dir, ["a.txt"], LuskoRenamerRules())
        suite.expect(none.changedCount == 0 && !none.canRun, "renamer: nothing to change cannot run")
    }

    /// Rules that rename 1.txt, 2.txt, 3.txt to 2.txt, 3.txt, 4.txt (or 2 and 1 for a swap).
    private static func numbersOnly(start: Int, step: Int) -> LuskoRenamerRules {
        var r = LuskoRenamerRules()
        r.findEnabled = true
        r.useRegex = true
        r.find = "^.*$"
        r.replace = ""
        r.numberingEnabled = true
        r.numberStart = start
        r.numberStep = step
        r.numberSeparator = ""
        return r
    }

    private static func chainAndSwapPreview(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["1.txt", "2.txt", "3.txt"])
        let shifted = plan(dir, ["1.txt", "2.txt", "3.txt"], numbersOnly(start: 2, step: 1))
        suite.expect(shifted.entries.map(\.newName) == ["2.txt", "3.txt", "4.txt"] && shifted.canRun,
                     "renamer: a shift onto names that items are leaving is allowed, \(shifted.entries.map(\.problems))")
        let swapped = plan(dir, ["1.txt", "2.txt"], numbersOnly(start: 2, step: -1))
        suite.expect(swapped.entries.map(\.newName) == ["2.txt", "1.txt"] && swapped.canRun,
                     "renamer: a swap by rules is allowed")
        // The same shift when the item holding 2.txt is NOT in the batch: refused.
        let blocked = plan(dir, ["1.txt"], numbersOnly(start: 2, step: 1))
        suite.expect(blocked.entries.map(\.problems) == [[.alreadyExists]] && !blocked.canRun,
                     "renamer: a name held by an item that is not leaving is refused")
    }

    // MARK: Run, on real files

    private static func realRename(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["IMG_1.jpg", "IMG_2.jpg", "notes.txt"])
        let p = plan(dir, ["IMG_1.jpg", "IMG_2.jpg"], replace("IMG", "Photo"))
        suite.expect(p.canRun && p.changedCount == 2, "renamer: a clean preview can run")
        let outcome = LuskoRenamerRunner.run(p, fileSystem: disk, now: noon)
        guard case .done(let record) = outcome else { suite.expect(false, "renamer: run failed: \(outcome)"); return }
        suite.expect(listing(dir) == ["Photo_1.jpg", "Photo_2.jpg", "notes.txt"],
                     "renamer: the files are renamed and the others untouched, found \(listing(dir))")
        suite.expect(content(dir, "Photo_1.jpg") == "IMG_1.jpg" && content(dir, "Photo_2.jpg") == "IMG_2.jpg",
                     "renamer: each file kept its own content")
        suite.expect(record.count == 2, "renamer: the record has the two renames")
        if case .failed(let refused) = LuskoRenamerRunner.run(plan(dir, ["notes.txt"], LuskoRenamerRules()), fileSystem: disk) {
            suite.expect(refused.rolledBack && listing(dir) == ["Photo_1.jpg", "Photo_2.jpg", "notes.txt"],
                         "renamer: a plan with nothing to do is refused and touches nothing")
        } else {
            suite.expect(false, "renamer: a plan with nothing to do ran")
        }
    }

    private static func swapAndChain(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a.txt", "b.txt", "c.txt"])
        // a -> b, b -> a: built by hand, since rules cannot say it. The planner treats names held by leaving
        // items as free; the runner does it through temporary names.
        let swapPlan = LuskoRenamerPlan(entries: [
            LuskoRenamerEntry(item: realItem(dir + "/a.txt"), newName: "b.txt", problems: []),
            LuskoRenamerEntry(item: realItem(dir + "/b.txt"), newName: "a.txt", problems: []),
        ], ruleError: nil)
        let swapped = LuskoRenamerRunner.run(swapPlan, fileSystem: disk, now: noon)
        suite.expect({ if case .done = swapped { return true } else { return false } }(), "renamer: a swap succeeds, \(swapped)")
        suite.expect(content(dir, "a.txt") == "b.txt" && content(dir, "b.txt") == "a.txt",
                     "renamer: after a swap each name holds the other file's content")
        suite.expect(listing(dir) == ["a.txt", "b.txt", "c.txt"], "renamer: no temporary name is left behind, \(listing(dir))")

        // Chain: a -> b, b -> c, c -> d.
        let chain = LuskoRenamerPlan(entries: [
            LuskoRenamerEntry(item: realItem(dir + "/a.txt"), newName: "b.txt", problems: []),
            LuskoRenamerEntry(item: realItem(dir + "/b.txt"), newName: "c.txt", problems: []),
            LuskoRenamerEntry(item: realItem(dir + "/c.txt"), newName: "d.txt", problems: []),
        ], ruleError: nil)
        let before = ["a.txt": content(dir, "a.txt"), "b.txt": content(dir, "b.txt"), "c.txt": content(dir, "c.txt")]
        _ = LuskoRenamerRunner.run(chain, fileSystem: disk, now: noon)
        suite.expect(listing(dir) == ["b.txt", "c.txt", "d.txt"], "renamer: a chain shifts every name, \(listing(dir))")
        suite.expect(content(dir, "b.txt") == before["a.txt"]! && content(dir, "c.txt") == before["b.txt"]!
                     && content(dir, "d.txt") == before["c.txt"]!, "renamer: a chain keeps every file's content")

        // The same through the rules and the preview: 1 and 2 trade places.
        let dir2 = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir2) }
        make(dir2, ["1.txt", "2.txt"])
        let viaRules = plan(dir2, ["1.txt", "2.txt"], numbersOnly(start: 2, step: -1))
        _ = LuskoRenamerRunner.run(viaRules, fileSystem: disk, now: noon)
        suite.expect(content(dir2, "2.txt") == "1.txt" && content(dir2, "1.txt") == "2.txt" && listing(dir2) == ["1.txt", "2.txt"],
                     "renamer: a swap made by rules ends with the two files traded, \(listing(dir2))")
    }

    private static func caseOnly(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["report.txt", "Notes.txt"])
        var r = LuskoRenamerRules()
        r.caseMode = .upper
        let p = plan(dir, ["report.txt", "Notes.txt"], r)
        suite.expect(p.entries.map(\.problems) == [[], []] && p.canRun,
                     "renamer: a case-only change is not a collision with itself, \(p.entries.map(\.problems))")
        let outcome = LuskoRenamerRunner.run(p, fileSystem: disk, now: noon)
        suite.expect({ if case .done = outcome { return true } else { return false } }(), "renamer: case-only run, \(outcome)")
        suite.expect(listing(dir) == ["NOTES.txt", "REPORT.txt"], "renamer: the names changed case on disk, \(listing(dir))")
        suite.expect(content(dir, "REPORT.txt") == "report.txt", "renamer: the content followed the case change")
    }

    private static func neverOverwrites(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a.txt", "b.txt"])
        // The move primitive itself refuses.
        var threw = false
        do { try disk.move(from: dir + "/a.txt", to: dir + "/b.txt") } catch { threw = true }
        suite.expect(threw && content(dir, "b.txt") == "b.txt" && content(dir, "a.txt") == "a.txt",
                     "renamer: the disk move refuses to replace an existing file")

        // The runner re-checks after the preview: a file appears at the target between preview and run.
        let p = plan(dir, ["a.txt"], replace("a", "zz"))
        suite.expect(p.canRun, "renamer: (setup) the preview was clean")
        make(dir, ["zz.txt"])
        let outcome = LuskoRenamerRunner.run(p, fileSystem: disk, now: noon)
        guard case .failed(let failure) = outcome else { suite.expect(false, "renamer: ran onto an existing file"); return }
        suite.expect(failure.rolledBack && listing(dir) == ["a.txt", "b.txt", "zz.txt"] && content(dir, "zz.txt") == "zz.txt",
                     "renamer: the run is refused untouched when the target appeared, found \(listing(dir))")
    }

    private static func nested(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let folder = dir + "/old name"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        make(folder, ["old file.txt"])
        let items = [item(folder, dir: true), item(folder + "/old file.txt")]
        let p = LuskoRenamerPlanner.make(items: items, rules: replace("old", "new"), now: noon, timeZone: utc, fileSystem: disk)
        suite.expect(p.canRun && p.levels.count == 2 && p.levels[0].first?.from == folder + "/old file.txt",
                     "renamer: the item inside a folder moves before the folder does")
        let outcome = LuskoRenamerRunner.run(p, fileSystem: disk, now: noon)
        suite.expect({ if case .done = outcome { return true } else { return false } }(), "renamer: nested run, \(outcome)")
        suite.expect(listing(dir) == ["new name"] && listing(dir + "/new name") == ["new file.txt"],
                     "renamer: folder and its file are both renamed, \(listing(dir)) \(listing(dir + "/new name"))")
        if case .done(let record) = outcome {
            let undone = LuskoRenamerRunner.undo(record, fileSystem: disk, now: noon)
            suite.expect({ if case .done = undone { return true } else { return false } }(), "renamer: nested undo, \(undone)")
            suite.expect(listing(dir) == ["old name"] && listing(dir + "/old name") == ["old file.txt"],
                         "renamer: undo restores the folder and the file, \(listing(dir)) \(listing(dir + "/old name"))")
        }
    }

    private static func rollback(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a1.txt", "a2.txt", "a3.txt", "a4.txt"])
        let p = plan(dir, ["a1.txt", "a2.txt", "a3.txt", "a4.txt"], replace("a", "b"))
        suite.expect(p.canRun && p.changedCount == 4, "renamer: (setup) four renames")
        let flaky = FlakyDisk(failAt: 3)
        let outcome = LuskoRenamerRunner.run(p, fileSystem: flaky, now: noon)
        guard case .failed(let failure) = outcome else { suite.expect(false, "renamer: the injected failure did not fail the run"); return }
        suite.expect(failure.rolledBack && failure.stuck.isEmpty, "renamer: a failure half way is fully rolled back, \(failure)")
        suite.expect(listing(dir) == ["a1.txt", "a2.txt", "a3.txt", "a4.txt"],
                     "renamer: every original name is back after the failure, found \(listing(dir))")
        suite.expect(["a1.txt", "a2.txt", "a3.txt", "a4.txt"].allSatisfy { content(dir, $0) == $0 },
                     "renamer: every file still has its own content after the rollback")
        suite.expect(failure.message.contains("a3") || failure.message.contains("Could not rename"),
                     "renamer: the failure message names what failed, \(failure.message)")
        suite.expect(failure.logLine.hasPrefix("A rename failed: ") && failure.logLine.hasSuffix("No names are left changed.")
                        && !failure.logLine.contains(".txt") && !failure.logLine.contains(dir),
                     "renamer: the log line says why without a file name, \(failure.logLine)")

        // A failure in the middle of a swap (while going through temporary names) is put back too.
        make(dir, [])
        let swapPlan = LuskoRenamerPlan(entries: [
            LuskoRenamerEntry(item: realItem(dir + "/a1.txt"), newName: "a2.txt", problems: []),
            LuskoRenamerEntry(item: realItem(dir + "/a2.txt"), newName: "a1.txt", problems: []),
        ], ruleError: nil)
        let swapFlaky = FlakyDisk(failAt: 4)  // both go to temp names, the first comes out, the second fails
        let swapOutcome = LuskoRenamerRunner.run(swapPlan, fileSystem: swapFlaky, now: noon)
        guard case .failed(let swapFailure) = swapOutcome else { suite.expect(false, "renamer: swap failure not reported"); return }
        suite.expect(swapFailure.rolledBack && listing(dir) == ["a1.txt", "a2.txt", "a3.txt", "a4.txt"]
                     && content(dir, "a1.txt") == "a1.txt" && content(dir, "a2.txt") == "a2.txt",
                     "renamer: a swap that fails after the first file moved is put back, found \(listing(dir))")
    }

    private static func failedRollback(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a1.txt", "a2.txt", "a3.txt"])
        let p = plan(dir, ["a1.txt", "a2.txt", "a3.txt"], replace("a", "b"))
        let flaky = FlakyDisk(failAt: 3)
        flaky.failRollbackTo = ["a2.txt"]  // putting a2 back fails too
        let outcome = LuskoRenamerRunner.run(p, fileSystem: flaky, now: noon)
        guard case .failed(let failure) = outcome else { suite.expect(false, "renamer: expected a failure"); return }
        suite.expect(!failure.rolledBack && failure.stuck == [LuskoRenamerMove(from: dir + "/b2.txt", to: dir + "/a2.txt")],
                     "renamer: a rollback that cannot finish says exactly which item is stuck, \(failure.stuck)")
        suite.expect(listing(dir) == ["a1.txt", "a3.txt", "b2.txt"] && failure.message.contains("1 item"),
                     "renamer: everything else was put back, found \(listing(dir))")
        suite.expect(content(dir, "b2.txt") == "a2.txt", "renamer: the stuck file kept its content")
        suite.expect(failure.logLine.hasSuffix("1 item(s) could not be put back.") && !failure.logLine.contains(".txt"),
                     "renamer: the log counts what is stuck, \(failure.logLine)")
    }

    private static func undo(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["Alpha.TXT", "beta.txt", "gamma.txt"])
        var r = LuskoRenamerRules()
        r.caseMode = .upper
        r.numberingEnabled = true
        r.numberPadding = 2
        let p = plan(dir, ["Alpha.TXT", "beta.txt", "gamma.txt"], r)
        guard case .done(let record) = LuskoRenamerRunner.run(p, fileSystem: disk, now: noon) else {
            suite.expect(false, "renamer: undo setup run failed"); return
        }
        suite.expect(listing(dir) == ["ALPHA 01.TXT", "BETA 02.txt", "GAMMA 03.txt"], "renamer: (setup) renamed, \(listing(dir))")
        let undone = LuskoRenamerRunner.undo(record, fileSystem: disk, now: noon)
        suite.expect({ if case .done = undone { return true } else { return false } }(), "renamer: undo ran, \(undone)")
        suite.expect(listing(dir) == ["Alpha.TXT", "beta.txt", "gamma.txt"],
                     "renamer: undo restores the exact original names, case included, found \(listing(dir))")
        suite.expect(content(dir, "Alpha.TXT") == "Alpha.TXT" && content(dir, "gamma.txt") == "gamma.txt",
                     "renamer: undo gives every file back its own name")

        // Undo of a swap.
        let dir2 = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir2) }
        make(dir2, ["a.txt", "b.txt"])
        let swapPlan = LuskoRenamerPlan(entries: [
            LuskoRenamerEntry(item: realItem(dir2 + "/a.txt"), newName: "b.txt", problems: []),
            LuskoRenamerEntry(item: realItem(dir2 + "/b.txt"), newName: "a.txt", problems: []),
        ], ruleError: nil)
        guard case .done(let swapRecord) = LuskoRenamerRunner.run(swapPlan, fileSystem: disk, now: noon) else {
            suite.expect(false, "renamer: swap setup failed"); return
        }
        _ = LuskoRenamerRunner.undo(swapRecord, fileSystem: disk, now: noon)
        suite.expect(content(dir2, "a.txt") == "a.txt" && content(dir2, "b.txt") == "b.txt" && listing(dir2) == ["a.txt", "b.txt"],
                     "renamer: undoing a swap swaps back, \(listing(dir2))")
    }

    private static func undoChanged(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        make(dir, ["a.txt", "b.txt"])
        guard case .done(let record) = LuskoRenamerRunner.run(plan(dir, ["a.txt", "b.txt"], replace("a", "x")),
                                                              fileSystem: disk, now: noon) else {
            suite.expect(false, "renamer: undo-refusal setup failed"); return
        }
        checkUndoRefusal(suite, dir, record)
    }

    private static func checkUndoRefusal(_ suite: TestSuite, _ dir: String, _ record: LuskoRenamerRecord) {
        // Someone takes the original name of the renamed file in the meantime.
        let taken = record.levels.flatMap { $0 }.first!
        try? "squatter".write(toFile: taken.from, atomically: true, encoding: .utf8)
        let before = listing(dir)
        let outcome = LuskoRenamerRunner.undo(record, fileSystem: disk, now: noon)
        guard case .failed(let failure) = outcome else { suite.expect(false, "renamer: undo replaced a file"); return }
        suite.expect(listing(dir) == before && (try? String(contentsOfFile: taken.from, encoding: .utf8)) == "squatter",
                     "renamer: undo refuses, touches nothing and replaces nothing, \(failure.message)")
    }

    private static func finderList(_ suite: TestSuite) {
        let list = NSAppleEventDescriptor.list()
        list.insert(NSAppleEventDescriptor(string: "/Users/x/two\nlines.txt"), at: 1)
        suite.expect(LuskoRenamerFinderList.paths(from: list) == ["/Users/x/two\nlines.txt"],
                     "renamer: one Finder path whose name holds a newline stays exactly one path")
        list.insert(NSAppleEventDescriptor(string: "/Users/x/b.txt"), at: 2)
        suite.expect(LuskoRenamerFinderList.paths(from: list) == ["/Users/x/two\nlines.txt", "/Users/x/b.txt"],
                     "renamer: a Finder list keeps its order and its elements")
        suite.expect(LuskoRenamerFinderList.paths(from: NSAppleEventDescriptor.list()).isEmpty,
                     "renamer: an empty Finder selection is no paths")
    }

    private static func undoStore(_ suite: TestSuite) {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = LuskoRenamerUndoStore(fileURL: URL(fileURLWithPath: dir + "/sub/last-batch.json"))
        suite.expect(store.load() == nil, "renamer: no stored batch to begin with")
        let record = LuskoRenamerRecord(date: Date(timeIntervalSince1970: 1_800_000_000),
                                        levels: [[LuskoRenamerMove(from: "/x/a b.txt", to: "/x/é.txt")]])
        try? store.save(record)
        suite.expect(store.load() == record, "renamer: the stored batch comes back exactly")
        let second = LuskoRenamerRecord(date: Date(timeIntervalSince1970: 1_800_000_100),
                                        levels: [[LuskoRenamerMove(from: "/x/é.txt", to: "/x/c.txt")]])
        try? store.save(second)
        suite.expect(store.load() == second, "renamer: the newest batch is undone first")
        try? store.remove(LuskoRenamerRecord(date: Date(timeIntervalSince1970: 1_800_000_200),
                                             levels: [[LuskoRenamerMove(from: "/x/never", to: "/x/stored")]]))
        suite.expect(store.load() == second, "renamer: undoing a batch that was never stored drops nothing")
        try? store.remove(second)
        suite.expect(store.load() == record, "renamer: the batch before it is still there")
        try? store.remove(record)
        suite.expect(store.load() == nil, "renamer: nothing left to undo")
        try? Data("damaged".utf8).write(to: store.fileURL)
        try? store.save(second)
        let folder = store.fileURL.deletingLastPathComponent()
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .first { $0.hasPrefix("unreadable-") }
        suite.expect(kept.flatMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) } == "damaged",
                     "renamer: a history that cannot be read is kept, not written over")
        suite.expect(store.load() == second, "renamer: and the new batch is stored")
    }
}
