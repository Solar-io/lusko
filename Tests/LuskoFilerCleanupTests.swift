// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Slice 12, remove the old code (docs/lusko/WPN-FILER-REBUILD.md §9): what replaced what was removed. The old Organizer index and cache are cleared and nothing
// else is; `--filer-status` and `--filer-undo` stand in for the `--rules-*` and `--organizer-*` flags; the Inbox's Change list comes from the templates' places;
// and the old `folderRules` / `organizer` sections of config.json come back out exactly as they went in (that case is in `LuskoRulesModelTests`, suite
// `lusko-rules`). Called from LuskoFilerTests.run. Expected values are HARDCODED.

import Foundation

enum LuskoFilerCleanupTests {
    static let caseNames = ["testOldIndexAndCacheAreClearedAndNothingElse", "testStatusAndUndoFromAShell", "testChangeListComesFromTemplatePlaces", "testNotReadRowOnlyForAnUnreadableFile"]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerCleanupTests"
        suite.run("\(t).testOldIndexAndCacheAreClearedAndNothingElse") { oldData(suite) }
        suite.run("\(t).testStatusAndUndoFromAShell") { shell(suite) }
        suite.run("\(t).testChangeListComesFromTemplatePlaces") { changeList(suite) }
        suite.run("\(t).testNotReadRowOnlyForAnUnreadableFile") { notRead(suite) }
        return caseNames.count
    }

    private static func scratch(_ label: String) -> URL {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-cleanup-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func write(_ url: URL, _ text: String) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: the old index and cache

    private static func oldData(_ suite: TestSuite) {
        let name = "LuskoFilerCleanupTests.testOldIndexAndCacheAreClearedAndNothingElse"
        let container = scratch("old")
        defer { try? FileManager.default.removeItem(at: container) }
        let organizer = container.appendingPathComponent("organizer")
        write(organizer.appendingPathComponent("index/index.sqlite"), "text read out of a person's files")
        write(organizer.appendingPathComponent("index/index.sqlite-wal"), "more of it")
        write(organizer.appendingPathComponent("cache/abc.json"), "extracted text")
        write(organizer.appendingPathComponent("ledger.json"), "{}")
        write(organizer.appendingPathComponent("journal/2026-10.jsonl"), "{}")
        write(container.appendingPathComponent("config.json"), #"{"schemaVersion":1,"organizer":{"smartFolders":[]}}"#)
        write(container.appendingPathComponent("filer/filer.sqlite"), "library")
        let removed = FilerOldData.clear(container: container)
        suite.expect(removed == ["index", "cache"], "\(name): both folders are reported removed, in that order (\(removed))")
        suite.expect(!FilerDiscovery.exists(organizer.path + "/index") && !FilerDiscovery.exists(organizer.path + "/cache"), "\(name): and are gone, with what was in them")
        suite.expect(FilerDiscovery.exists(organizer.path + "/ledger.json") && FilerDiscovery.exists(organizer.path + "/journal/2026-10.jsonl"), "\(name): the Organizer ledger and journal are left")
        suite.expect((try? String(contentsOf: container.appendingPathComponent("config.json"), encoding: .utf8)) == #"{"schemaVersion":1,"organizer":{"smartFolders":[]}}"#, "\(name): config.json is byte for byte as it was")
        suite.expect(FilerDiscovery.exists(container.path + "/filer/filer.sqlite"), "\(name): Filer's own folder is untouched")
        suite.expect(FilerOldData.clear(container: container).isEmpty, "\(name): a second pass finds nothing and says so")
        // A link in the place of a folder is removed as the link; where it points is never entered.
        let elsewhere = scratch("elsewhere")
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        write(elsewhere.appendingPathComponent("keep.txt"), "not Organizer's")
        try? FileManager.default.createSymbolicLink(at: organizer.appendingPathComponent("index"), withDestinationURL: elsewhere)
        suite.expect(FilerOldData.clear(container: container) == ["index"], "\(name): a link named index is removed")
        suite.expect(FilerDiscovery.exists(elsewhere.path + "/keep.txt"), "\(name): and the folder it pointed at is not touched")
        suite.expect(FilerOldData.clear(container: scratch("none").appendingPathComponent("missing")).isEmpty, "\(name): a container with no organizer folder is fine")
    }

    // MARK: --filer-status and --filer-undo

    private static func shell(_ suite: TestSuite) {
        let name = "LuskoFilerCleanupTests.testStatusAndUndoFromAShell"
        let dir = scratch("cli")
        defer { try? FileManager.default.removeItem(at: dir) }
        suite.expect(FilerCLI.handles(["Lusko", "--filer-status"]) && FilerCLI.handles(["Lusko", "--filer-undo", "7"]) && !FilerCLI.handles(["Lusko", "--organizer-status"]) && !FilerCLI.handles(["Lusko", "--rules-undo"]),
                     "\(name): the two new flags are handled and the old ones are not")
        let missing = FilerCLI.execute(arguments: ["--filer-status"], directory: dir.appendingPathComponent("filer"))
        suite.expect(missing.code == 0 && missing.output == "Filer: nothing recorded yet.", "\(name): with no record there is nothing to report and no folder is made (\(missing.output))")
        suite.expect(!FilerDiscovery.exists(dir.path + "/filer"), "\(name): and asking did not create the record")
        let filerDirectory = dir.appendingPathComponent("filer", isDirectory: true)
        let watched = dir.appendingPathComponent("watched", isDirectory: true), out = dir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: filerDirectory) else { suite.expect(false, "\(name): the store opens"); return }
        let url = watched.appendingPathComponent("a.txt")
        write(url, "alpha bytes")
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { suite.expect(false, "\(name): facts"); return }
        _ = try? store.upsert([facts], folderID: "f1", generation: store.beginScan())
        guard let row = store.row(path: url.path) else { suite.expect(false, "\(name): the file is listed"); return }
        let request = FilerMoveRequest(fileID: row.id, fromPath: row.path, fileKey: facts.fileKey, forHash: FilerExtractor.hash(size: facts.size, modified: facts.modified),
                                       contentSHA: FilerDeepExtractor.sha256(path: row.path, size: Int64.max / 2, limit: Int64.max), placePath: out.path, folder: "Kept", name: "a.txt", op: .move, shaLimit: 2_147_483_648)
        let item = FilerApplyItem(request: request, name: "a.txt", description: "A test file.", placeName: "out", folderID: "f1")
        let result = FilerApplier(store: store).apply([item], grant: .person(FilerPersonCommands.approval(what: "a test")), title: "Approved 1 file", source: "test")
        suite.expect(result.moved == [row.id] && FilerDiscovery.exists(out.path + "/Kept/a.txt") && !FilerDiscovery.exists(url.path), "\(name): fixture: the file moved")
        store.close()

        let status = FilerCLI.execute(arguments: ["--filer-status"], directory: filerDirectory)
        suite.expect(status.code == 0 && status.output.hasPrefix("Filer: 1 file in the Library, 0 described, "), "\(name): status opens with the Library counts: \(status.output)")
        suite.expect(status.output.contains("run \(result.runID) ") && status.output.contains(": 1 of 1 done (Approved 1 file)"), "\(name): and lists the run with what it did: \(status.output)")

        let missingRun = FilerCLI.execute(arguments: ["--filer-undo", "9999"], directory: filerDirectory)
        suite.expect(missingRun.code == 1 && missingRun.output == "No run with id 9999.", "\(name): a run that does not exist is named, with a failing code (\(missingRun.output))")
        suite.expect(FilerDiscovery.exists(out.path + "/Kept/a.txt"), "\(name): and nothing was put back")

        let undone = FilerCLI.execute(arguments: ["--filer-undo"], directory: filerDirectory)
        suite.expect(undone.code == 0 && undone.output.hasPrefix("Put back 1 file of run \(result.runID) (Approved 1 file)."), "\(name): undo with no argument puts back the newest run: \(undone.output)")
        suite.expect(FilerDiscovery.exists(url.path) && !FilerDiscovery.exists(out.path + "/Kept/a.txt"), "\(name): the file is where it was")
        suite.expect((try? String(contentsOf: url, encoding: .utf8)) == "alpha bytes", "\(name): with its bytes")
        let again = FilerCLI.execute(arguments: ["--filer-undo"], directory: filerDirectory)
        suite.expect(again.code == 0 && again.output == "Nothing to undo.", "\(name): a second undo has nothing to do (\(again.output))")
        let named = FilerCLI.execute(arguments: ["--filer-undo", "\(result.runID)"], directory: filerDirectory)
        suite.expect(named.code == 0 && named.output == "That run has nothing left to undo.", "\(name): naming the run says it is already undone (\(named.output))")
    }

    // MARK: the Change list

    private static func changeList(_ suite: TestSuite) {
        let name = "LuskoFilerCleanupTests.testChangeListComesFromTemplatePlaces"
        var config = FilerConfig()
        var one = FilerTemplate(id: "t1", name: "One", prompt: .init(id: "p"))
        one.places = [FilerTemplate.Place(id: "p1", path: "~/Documents/Finance"), FilerTemplate.Place(id: "p2", path: "/Volumes/Backup/Taxes")]
        var two = FilerTemplate(id: "t2", name: "Two", prompt: .init(id: "p"))
        two.places = [FilerTemplate.Place(id: "p3", path: "/Users/tester/Documents/Finance/"), FilerTemplate.Place(id: "p4", path: "~/Pictures")]
        config.templates = [one, two]
        let list = FilerDestinationChoices.entries(config: config, home: "/Users/tester", exists: { $0 != "/Volumes/Backup/Taxes" })
        suite.expect(list.map(\.path) == ["/Users/tester/Documents/Finance", "/Volumes/Backup/Taxes", "/Users/tester/Pictures"], "\(name): every place once, in template order, with ~ expanded (\(list.map(\.path)))")
        suite.expect(list.map(\.label) == ["Finance", "Taxes", "Pictures"], "\(name): labelled by the folder's own name, never a path (\(list.map(\.label)))")
        suite.expect(list.map(\.key) == ["d1", "d2", "d3"] && list.allSatisfy { $0.depth == 0 && !$0.isArchiveRoot }, "\(name): keys d1 to d3, flat")
        suite.expect(list.map(\.exists) == [true, false, true], "\(name): a place that is not on disk says so, so choosing it proposes a new folder (\(list.map(\.exists)))")
        suite.expect(FilerDestinationChoices.entries(config: FilerConfig(), home: "/Users/tester").isEmpty, "\(name): no templates, no places, an empty list (\"Choose…\" still takes any folder)")
        var many = FilerTemplate(id: "t3", name: "Many", prompt: .init(id: "p"))
        many.places = (1...230).map { FilerTemplate.Place(id: "p\($0)", path: "/tmp/place-\($0)") }
        config.templates = [many]
        suite.expect(FilerDestinationChoices.entries(config: config, home: "/Users/tester", exists: { _ in true }).count == FilerDestinationChoices.maxEntries && FilerDestinationChoices.maxEntries == 200,
                     "\(name): the offer stops at 200")
    }

    // MARK: the Not read row

    private static func notRead(_ suite: TestSuite) {
        let name = "LuskoFilerCleanupTests.testNotReadRowOnlyForAnUnreadableFile"
        let dir = scratch("notread")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer")) else { suite.expect(false, "\(name): store"); return }
        let url = dir.appendingPathComponent("locked.pdf")
        write(url, "x")
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { suite.expect(false, "\(name): facts"); return }
        _ = try? store.upsert([facts], folderID: "f1", generation: store.beginScan())
        guard let listed = store.row(path: url.path) else { suite.expect(false, "\(name): listed"); return }
        suite.expect(FilerProposalComposer.notRead(row: listed, rulesetHash: "h") == nil, "\(name): a file that was never marked unreadable gets no row here")
        store.markRead(id: listed.id, state: FilerReadState.unreadable, note: "Password protected")
        guard let locked = store.row(id: listed.id), let input = FilerProposalComposer.notRead(row: locked, rulesetHash: "h") else { suite.expect(false, "\(name): the row exists"); return }
        suite.expect(input.bucket == .notRead && input.certainty == .unread && input.outcome == nil && input.destDir == nil && input.newName == nil && input.problem == nil, "\(name): Not read, unread, no destination and no new name")
        suite.expect(input.why == "Password protected It was not read, so nothing is proposed.", "\(name): the reason is the note and the fixed sentence: \(input.why)")
        store.markRead(id: listed.id, state: FilerReadState.unreadable, note: nil)
        suite.expect(FilerProposalComposer.notRead(row: store.row(id: listed.id)!, rulesetHash: "h")?.why == "Filer could not read this file. It was not read, so nothing is proposed.", "\(name): with no note it says so in plain words")
    }
}
