// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 2 (docs/lusko/WPN-FILER-REBUILD.md §6, §7 steps 1 and 2): the config, the store, discovery and the engine, run against REAL
// folders, a REAL database and REAL FSEvents. Called from LuskoFilerTests.run (so it is one registered suite, `lusko-filer`). Expected
// values are HARDCODED. Tests/LuskoFilerMutations.sh breaks each mechanism and names the test that must fail.

import Foundation

private extension URL {
    /// This path spelled as FSEvents spells it (`/private/tmp/...`), for a path whose last component may not exist yet.
    var realPathURL: URL {
        URL(fileURLWithPath: FilerDiscovery.realPath(deletingLastPathComponent().path)).appendingPathComponent(lastPathComponent)
    }
}

enum LuskoFilerLibraryTests {
    static let caseNames = [
        "testConfigDecoding", "testRulesetHash", "testFolderPolicy", "testSearchQuery", "testStoreBasics", "testStoreIsPrivate",
        "testPartialScanForgetsNothing", "testCompleteScanForgetsWhatIsGone", "testSecureDeleteUnderWAL", "testDiscovery",
        "testEngineSeesNewFile", "testEngineDropsMovedFile", "testCreatedWhileQuitFoundByReconcile", "testCreatedWhileQuitFoundByReplay",
        "testUnreadableSubfolderForgetsNothing", "testWatcherReplaysSinceWhen", "testPausedFolderIsNotWatched", "testRemovedFolderLeavesLibrary", "testASilentFolderIsGivenUp", "testAStuckFolderDoesNotHoldTheEngine",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerLibraryTests"
        suite.run("\(t).testConfigDecoding") { configDecoding(suite) }
        suite.run("\(t).testRulesetHash") { rulesetHash(suite) }
        suite.run("\(t).testFolderPolicy") { folderPolicy(suite) }
        suite.run("\(t).testSearchQuery") { searchQuery(suite) }
        suite.run("\(t).testStoreBasics") { storeBasics(suite) }
        suite.run("\(t).testStoreIsPrivate") { storeIsPrivate(suite) }
        suite.run("\(t).testPartialScanForgetsNothing") { partialScanForgetsNothing(suite) }
        suite.run("\(t).testCompleteScanForgetsWhatIsGone") { completeScanForgetsWhatIsGone(suite) }
        suite.run("\(t).testSecureDeleteUnderWAL") { secureDeleteUnderWAL(suite) }
        suite.run("\(t).testDiscovery") { discovery(suite) }
        suite.run("\(t).testEngineSeesNewFile") { engineSeesNewFile(suite) }
        suite.run("\(t).testEngineDropsMovedFile") { engineDropsMovedFile(suite) }
        suite.run("\(t).testCreatedWhileQuitFoundByReconcile") { createdWhileQuit(suite, replayOnly: false) }
        suite.run("\(t).testCreatedWhileQuitFoundByReplay") { createdWhileQuit(suite, replayOnly: true) }
        suite.run("\(t).testUnreadableSubfolderForgetsNothing") { unreadableSubfolderForgetsNothing(suite) }
        suite.run("\(t).testWatcherReplaysSinceWhen") { watcherReplaysSinceWhen(suite) }
        suite.run("\(t).testPausedFolderIsNotWatched") { pausedFolderIsNotWatched(suite) }
        suite.run("\(t).testRemovedFolderLeavesLibrary") { removedFolderLeavesLibrary(suite) }
        suite.run("\(t).testASilentFolderIsGivenUp") { silentFolder(suite) }
        suite.run("\(t).testAStuckFolderDoesNotHoldTheEngine") { stuckEngine(suite) }
        return caseNames.count
    }

    // MARK: helpers

    private static func tempDirectory(_ label: String) -> URL {
        let url = URL(fileURLWithPath: "/tmp/lusko-filer-test-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ url: URL, _ text: String = "x") {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func waitFor(_ seconds: Double, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return condition()
    }

    private static func facts(_ path: String, key: String = "1:1") -> FilerFileFacts {
        FilerFileFacts(path: path, name: (path as NSString).lastPathComponent, ext: (path as NSString).pathExtension, size: 10, modified: 100, fileKey: key, dataless: false)
    }

    private static func makeStore(_ label: String) -> (FilerStore, URL)? {
        let dir = tempDirectory(label)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return (store, dir)
    }

    private static func engineConfig(_ folders: [FilerFolder]) -> FilerConfig {
        var config = FilerConfig()
        config.folders = folders
        return config
    }

    // MARK: config

    private static func configDecoding(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testConfigDecoding"
        func decode(_ json: String) -> Result<FilerConfig, Error> {
            Result { try (try JSONDecoder().decode(LuskoJSONValue.self, from: Data(json.utf8))).decoded(as: FilerConfig.self) }
        }
        let full = """
        {"instructions":"K&D is my business.","rules":[{"id":"r_a1","kind":"filing","text":"Receipts go in Receipts.","folder":"~/Documents/Receipts","on":true}],
         "whenNothingFits":{"unsure":"inbox","noRule":"archive","archiveFolder":"~/Archive","archivePattern":"MMMM yyyy","trashAfterDays":30},
         "folders":[{"id":"f_dl","path":"~/Downloads","mode":"ask","paused":false}],"read":{"filesPerHour":500,"pauseOnBattery":true}}
        """
        if case .success(let config) = decode(full) {
            suite.expect(config.folders == [FilerFolder(id: "f_dl", path: "~/Downloads")], "\(name): a folder decodes to ask mode, not paused")
            suite.expect(config.rules.count == 1 && config.rules[0].kind == .filing && config.rules[0].on, "\(name): a filing rule decodes")
            suite.expect(config.whenNothingFits.archivePattern == "MMMM yyyy" && config.read.filesPerHour == 500, "\(name): the defaults in section 6.1 decode")
        } else {
            suite.expect(false, "\(name): the section 6.1 example must decode")
        }
        if case .success(let empty) = decode("{}") {
            suite.expect(empty == FilerConfig() && empty.folders.isEmpty, "\(name): an empty section is the default config")
        } else { suite.expect(false, "\(name): {} must decode") }
        for (label, json) in [("a typo in a folder", #"{"folders":[{"id":"a","path":"/x","pausd":true}]}"#),
                              ("an unknown key", #"{"folderz":[]}"#),
                              ("a mode that does not exist", #"{"folders":[{"id":"a","path":"/x","mode":"yolo"}]}"#),
                              ("a rule kind that does not exist", #"{"rules":[{"id":"r","kind":"delete","text":"t"}]}"#)] {
            if case .failure = decode(json) { suite.expect(true, "\(name): \(label) is refused") } else { suite.expect(false, "\(name): \(label) must be refused") }
        }
        // Through the real document: a good section round-trips, a bad one is kept verbatim and reported.
        let good = Data(#"{"schemaVersion":1,"filer":{"folders":[{"id":"f","path":"/tmp/x"}]}}"#.utf8)
        if let document = try? LuskoConfigDocument(serialized: good) {
            suite.expect(document.filer?.folders.first?.id == "f", "\(name): the document reads the filer key")
            let again = (try? document.serialized()).flatMap { try? LuskoConfigDocument(serialized: $0) }
            suite.expect(again?.filer == document.filer, "\(name): the filer key survives a write and a read")
        } else { suite.expect(false, "\(name): the document must load") }
        let bad = Data(#"{"schemaVersion":1,"filer":{"folders":[{"id":"f","path":"/tmp/x","oops":1}]}}"#.utf8)
        if let document = try? LuskoConfigDocument(serialized: bad) {
            suite.expect(document.filer == nil && document.filerEntry != nil, "\(name): an unreadable filer section is kept, not run")
            suite.expect(document.filerProblems.count == 1 && document.filerProblems[0].severity == .error, "\(name): and reported as one error")
            if case .object(let object) = document.document, case .object(let kept)? = object["filer"] {
                suite.expect(kept["folders"] != nil, "\(name): saving writes the unreadable section back verbatim")
            } else { suite.expect(false, "\(name): the unreadable section must be written back") }
        } else { suite.expect(false, "\(name): the document with a bad filer key must still load") }
    }

    private static func rulesetHash(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testRulesetHash"
        var config = FilerConfig()
        let empty = config.rulesetHash
        suite.expect(empty.count == 64, "\(name): a SHA-256 in hex")
        config.folders = [FilerFolder(id: "f", path: "/tmp/a")]
        suite.expect(config.rulesetHash == empty, "\(name): watched folders are not part of the ruleset")
        var rule = try? JSONDecoder().decode(FilerRule.self, from: Data(#"{"id":"r1","kind":"filing","text":"Receipts go in Receipts."}"#.utf8))
        guard rule != nil else { suite.expect(false, "\(name): a rule must decode"); return }
        config.rules = [rule!]
        let one = config.rulesetHash
        suite.expect(one != empty, "\(name): a rule that is on changes the hash")
        rule!.text = "Invoices go in Invoices."
        config.rules = [rule!]
        suite.expect(config.rulesetHash != one, "\(name): editing a rule's text changes the hash")
        rule!.on = false
        config.rules = [rule!]
        suite.expect(config.rulesetHash == empty, "\(name): a rule that is off is not part of the ruleset")
        config.instructions = "K&D means my business."
        suite.expect(config.rulesetHash != empty, "\(name): the instructions are part of it")
    }

    private static func folderPolicy(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testFolderPolicy"
        let notLink: (String) -> Bool = { _ in false }
        suite.expect(FilerFolderPolicy.refusal(path: "relative/path", isLink: notLink) != nil, "\(name): a relative path is refused")
        suite.expect(FilerFolderPolicy.refusal(path: "/System/Library", isLink: notLink) != nil, "\(name): a system folder is refused")
        suite.expect(FilerFolderPolicy.refusal(path: "/", isLink: notLink) != nil, "\(name): the root is refused")
        suite.expect(FilerFolderPolicy.refusal(path: "~", isLink: notLink) != nil, "\(name): the whole home folder is refused")
        suite.expect(FilerFolderPolicy.refusal(path: "/tmp/x/y", isLink: notLink) == nil, "\(name): an ordinary folder is allowed")
        suite.expect(FilerFolderPolicy.refusal(path: "/tmp/x/y", isLink: { $0 == "/tmp/x/y" })?.contains("link") == true, "\(name): a link is refused and named")
        let existing = [FilerFolder(id: "f_a", path: "/tmp/a")]
        suite.expect(FilerFolderPolicy.addRefusal(path: "/tmp/a", existing: existing, isLink: notLink)?.contains("already covered") == true, "\(name): the same folder twice is refused")
        suite.expect(FilerFolderPolicy.addRefusal(path: "/tmp/a/inner", existing: existing, isLink: notLink) != nil, "\(name): a folder inside a watched one is refused")
        suite.expect(FilerFolderPolicy.addRefusal(path: "/tmp/ab", existing: existing, isLink: notLink) == nil, "\(name): a sibling that shares a prefix is allowed")
        suite.expect(FilerFolderPolicy.newID(for: "~/Downloads", existing: []) == "f_downloads", "\(name): ids are readable")
        suite.expect(FilerFolderPolicy.newID(for: "/x/Downloads", existing: [FilerFolder(id: "f_downloads", path: "/y")]) == "f_downloads2", "\(name): and unique")
    }

    private static func searchQuery(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testSearchQuery"
        suite.expect(FilerSearch.matchQuery("ACME invoice") == "\"acme\"* \"invoice\"*", "\(name): every word is quoted and a prefix")
        suite.expect(FilerSearch.matchQuery("  ") == nil && FilerSearch.matchQuery("\"*()") == nil, "\(name): nothing searchable is no query")
        suite.expect(FilerSearch.matchQuery("a\" OR name:b*") == "\"a\"* \"or\"* \"name\"* \"b\"*", "\(name): FTS syntax is turned into plain words")
        suite.expect(FilerSearch.matchQuery("1 2 3 4 5 6 7 8 9 10")?.split(separator: " ").count == 8, "\(name): at most eight words")
    }

    // MARK: store

    private static func storeBasics(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testStoreBasics"
        guard let (store, dir) = makeStore("basics") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        let gen = store.beginScan()
        let inserted = (try? store.upsert([facts("/r/ACME-invoice_2026.pdf", key: "1:1"), facts("/r/sub/holiday photo.jpg", key: "1:2"), facts("/r/notes.txt", key: "1:3")],
                                          folderID: "f", generation: gen)) ?? -1
        suite.expect(inserted == 3 && store.count() == 3 && store.count(folderID: "f") == 3, "\(name): three new files, three rows")
        suite.expect((try? store.upsert([facts("/r/notes.txt", key: "1:3")], folderID: "f", generation: gen)) == 0 && store.count() == 3, "\(name): the same path again is an update, not a row")
        suite.expect(store.list(query: nil, limit: 10).count == 3, "\(name): the list shows all three")
        suite.expect(store.list(query: "acme", limit: 10).map(\.name) == ["ACME-invoice_2026.pdf"], "\(name): a word of the name finds it")
        suite.expect(store.list(query: "inv", limit: 10).map(\.name) == ["ACME-invoice_2026.pdf"], "\(name): a prefix finds it")
        suite.expect(store.list(query: "holiday photo", limit: 10).map(\.name) == ["holiday photo.jpg"], "\(name): two words find a name with a space")
        suite.expect(store.list(query: "oto.j", limit: 10).map(\.name) == ["holiday photo.jpg"], "\(name): text inside a word falls back to a contains match")
        suite.expect(store.list(query: "zebra", limit: 10).isEmpty, "\(name): nothing matches nothing")
        // A rename: the old name stops matching, the new one matches.
        _ = try? store.upsert([facts("/r/notes.txt", key: "1:3")], folderID: "f", generation: gen)
        _ = try? store.remove(path: "/r/notes.txt", includingChildren: false)
        _ = try? store.upsert([facts("/r/minutes.txt", key: "1:3")], folderID: "f", generation: gen)
        suite.expect(store.list(query: "notes", limit: 10).isEmpty && store.list(query: "minutes", limit: 10).count == 1, "\(name): a renamed file is found by its new name only")
        // Folders: removing a folder's path drops what is under it.
        suite.expect((try? store.remove(path: "/r/sub", includingChildren: true)) == 1 && store.count() == 2, "\(name): removing a folder removes the files inside it")
        suite.expect((try? store.remove(path: "/r/sub%", includingChildren: true)) == 0, "\(name): a % in a path is not a wildcard")
        store.setMeta("k", "v")
        suite.expect(store.meta("k") == "v" && store.meta("missing") == nil, "\(name): meta reads back")
        store.setMeta("k", nil)
        suite.expect(store.meta("k") == nil, "\(name): and clears")
        let top = store.list(query: nil, limit: 1)
        suite.expect(top.count == 1 && top[0].readState == "new" && top[0].origin == "watched", "\(name): a listed file is new and unread")
    }

    private static func storeIsPrivate(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testStoreIsPrivate"
        guard let (store, dir) = makeStore("private") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try? store.upsert([facts("/r/a.txt")], folderID: "f", generation: store.beginScan())
        var info = stat()
        suite.expect(stat(store.directory.path, &info) == 0 && (info.st_mode & 0o777) == 0o700, "\(name): the folder is 0700")
        suite.expect(stat(store.databaseURL.path, &info) == 0 && (info.st_mode & 0o777) == 0o600, "\(name): the database is 0600")
        suite.expect(stat(store.databaseURL.path + "-wal", &info) == 0 && (info.st_mode & 0o777) == 0o600, "\(name): so is the write-ahead log")
        store.close()
        // A link in the database's place is refused, never followed.
        let linkDir = dir.appendingPathComponent("linked", isDirectory: true)
        try? FileManager.default.createDirectory(at: linkDir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("elsewhere.sqlite")
        FileManager.default.createFile(atPath: target.path, contents: nil)
        symlink(target.path, linkDir.appendingPathComponent(FilerStore.fileName).path)
        suite.expect((try? FilerStore(directory: linkDir)) == nil, "\(name): a link in place of the database is refused")
    }

    private static func partialScanForgetsNothing(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testPartialScanForgetsNothing"
        guard let (store, dir) = makeStore("partial") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = store.beginScan()
        _ = try? store.upsert([facts("/r/a.txt", key: "1:1"), facts("/r/b.txt", key: "1:2"), facts("/r/c.txt", key: "1:3")], folderID: "f", generation: first)
        _ = try? store.endScan(folderID: "f", generation: first, complete: true)
        suite.expect(store.count() == 3, "\(name): three files after a complete first scan")
        // A second scan sees only a.txt, then stops early (cancelled, an unreadable folder, a vanished root).
        let second = store.beginScan()
        _ = try? store.upsert([facts("/r/a.txt", key: "1:1")], folderID: "f", generation: second)
        let dropped = (try? store.endScan(folderID: "f", generation: second, complete: false)) ?? -1
        suite.expect(dropped == 0, "\(name): a scan that stopped early drops 0 rows (dropped \(dropped))")
        suite.expect(store.count() == 3 && store.row(path: "/r/b.txt") != nil && store.row(path: "/r/c.txt") != nil, "\(name): b and c are still in Library")
    }

    private static func completeScanForgetsWhatIsGone(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testCompleteScanForgetsWhatIsGone"
        guard let (store, dir) = makeStore("complete") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = store.beginScan()
        _ = try? store.upsert([facts("/r/a.txt", key: "1:1"), facts("/r/b.txt", key: "1:2")], folderID: "f", generation: first)
        _ = try? store.upsert([facts("/q/z.txt", key: "1:9")], folderID: "g", generation: first)
        _ = try? store.endScan(folderID: "f", generation: first, complete: true)
        let second = store.beginScan()
        _ = try? store.upsert([facts("/r/a.txt", key: "1:1")], folderID: "f", generation: second)
        let dropped = (try? store.endScan(folderID: "f", generation: second, complete: true)) ?? -1
        suite.expect(dropped == 1 && store.row(path: "/r/b.txt") == nil && store.row(path: "/r/a.txt") != nil, "\(name): a complete scan drops the file it did not see")
        suite.expect(store.row(path: "/q/z.txt") != nil, "\(name): another folder's files are left alone")
        suite.expect(store.list(query: "b", limit: 10).allSatisfy { $0.name != "b.txt" }, "\(name): and the dropped name stops matching")
        // An event that lands while a scan runs carries the scan's generation, so the scan's end cannot forget it.
        let third = store.beginScan()
        _ = try? store.upsert([facts("/r/new.txt", key: "1:7")], folderID: "f", generation: store.currentGeneration)
        _ = try? store.endScan(folderID: "f", generation: third, complete: true)
        suite.expect(store.row(path: "/r/new.txt") != nil && store.row(path: "/r/a.txt") == nil, "\(name): an event during a scan survives it, and a.txt (unseen) goes")
    }

    private static func secureDeleteUnderWAL(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testSecureDeleteUnderWAL"
        guard let (store, dir) = makeStore("scrub") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        let secret = "Confidential-Zebra-Merger-Plan.pdf"
        _ = try? store.upsert([facts("/r/\(secret)")], folderID: "f", generation: store.beginScan())
        store.checkpoint()
        func bytes() -> Data { (try? Data(contentsOf: store.databaseURL)) ?? Data() }
        let needle = Data("zebra".utf8)   // the index keeps terms one at a time and in lower case
        suite.expect(bytes().range(of: needle) != nil, "\(name): the name is in the database file after a checkpoint (the probe can see it)")
        _ = try? store.remove(path: "/r/\(secret)", includingChildren: false)
        store.checkpoint()
        suite.expect(bytes().range(of: needle) == nil, "\(name): after a delete and a checkpoint the name is gone from the file")
        let wal = (try? Data(contentsOf: URL(fileURLWithPath: store.databaseURL.path + "-wal"))) ?? Data()
        suite.expect(wal.range(of: needle) == nil, "\(name): and from the write-ahead log")
    }

    // MARK: discovery

    private static func discovery(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testDiscovery"
        let dir = tempDirectory("disc")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.realPathURL
        write(root.appendingPathComponent("a.txt"))
        write(root.appendingPathComponent("sub/deeper/b.pdf"))
        write(root.appendingPathComponent(".hidden"))
        write(root.appendingPathComponent(".git/config"))
        write(root.appendingPathComponent("movie.mp4.crdownload"))
        write(root.appendingPathComponent("Thing.app/Contents/Info.plist"))
        write(root.appendingPathComponent("other.txt"))
        symlink(root.appendingPathComponent("a.txt").path, root.appendingPathComponent("link-to-a").path)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("emptyfolder"), withIntermediateDirectories: true)
        var seen: [String] = []
        let result = FilerDiscovery.scan(root: root.path) { seen += $0.map { String($0.path.dropFirst(root.path.count + 1)) } }
        suite.expect(Set(seen) == ["a.txt", "sub/deeper/b.pdf", "other.txt"], "\(name): all levels, no hidden, no link, no unfinished download, no package inside, no folders (got \(seen.sorted()))")
        suite.expect(result.complete && result.files == 3, "\(name): and the scan says it saw everything")
        suite.expect(FilerDiscovery.count(root: root.path).count == 3, "\(name): the Add Folder count agrees")
        let one = FilerDiscovery.facts(forPath: root.appendingPathComponent("a.txt").path)
        suite.expect(one?.name == "a.txt" && one?.ext == "txt" && one?.size == 1 && one?.fileKey.contains(":") == true, "\(name): facts carry name, extension, size and identity")
        suite.expect(FilerDiscovery.facts(forPath: root.appendingPathComponent("link-to-a").path) == nil, "\(name): a link is not a file")
        suite.expect(FilerDiscovery.facts(forPath: root.appendingPathComponent("sub").path) == nil, "\(name): a folder is not an item")
        suite.expect(FilerDiscovery.facts(forPath: root.appendingPathComponent(".git/config").path, inside: root.path) == nil, "\(name): an event inside a hidden folder is refused")
        suite.expect(FilerDiscovery.facts(forPath: root.appendingPathComponent("Thing.app/Contents/Info.plist").path, inside: root.path) == nil, "\(name): an event inside a package is refused")
        suite.expect(FilerDiscovery.facts(forPath: root.appendingPathComponent("sub/deeper/b.pdf").path, inside: root.path) != nil, "\(name): an event for a deep file is accepted")
        // Stopped early.
        var asked = 0
        let stopped = FilerDiscovery.scan(root: root.path, cancelled: { asked += 1; return asked > 2 }) { _ in }
        suite.expect(!stopped.complete && stopped.reason != nil, "\(name): a cancelled scan says it did not finish")
        let missing = FilerDiscovery.scan(root: root.path + "/nowhere") { _ in }
        suite.expect(!missing.complete && missing.files == 0, "\(name): a folder that is not there is an incomplete scan, not an empty one")
        let capped = FilerDiscovery.scan(root: root.path, cap: 2) { _ in }
        suite.expect(!capped.complete && capped.reason?.contains("full") == true, "\(name): a scan past the library's limit says Library is full")
    }

    // MARK: a folder that stops answering

    /// A walk stuck inside the kernel cannot be interrupted: here a semaphore that nobody signals until the end stands in for a permission prompt nobody answers.
    private static func silentFolder(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testASilentFolderIsGivenUp"
        let root = tempDirectory("stall")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Documents")
        for index in 0..<3 { write(folder.appendingPathComponent("f\(index).txt")) }
        let stuck = DispatchSemaphore(value: 0)
        let started = Date()
        var handed = 0
        let result = FilerDiscovery.scan(root: folder.path, stallAfter: 0.3, gate: { _ = stuck.wait(timeout: .now() + 6) }) { handed += $0.count }
        let took = Date().timeIntervalSince(started)
        suite.expect(result.stalled && !result.complete, "\(name): a folder that never answers ends the scan, incomplete")
        suite.expect(took < 5, "\(name): it does not wait for ever (\(took) s)")
        suite.expect(result.reason?.contains("Documents") == true && result.reason?.contains("permission") == true, "\(name): the message names the folder and the likely cause (\(result.reason ?? ""))")
        stuck.signal()
        Thread.sleep(forTimeInterval: 0.2)
        suite.expect(handed == 0, "\(name): what the stuck walk finds afterwards goes nowhere")

        // The same scan, not stuck, is the ordinary scan: every file arrives on this thread.
        var seen = 0
        let fine = FilerDiscovery.scan(root: folder.path, stallAfter: 5) { seen += $0.count }
        suite.expect(fine.complete && !fine.stalled && fine.files == 3 && seen == 3, "\(name): a folder that answers is scanned whole (\(seen))")
        let capped = FilerDiscovery.scan(root: folder.path, cap: 2, stallAfter: 5) { _ in }
        suite.expect(!capped.complete && capped.reason?.contains("full") == true, "\(name): the file limit still holds")
        var asked = 0
        let stopped = FilerDiscovery.scan(root: folder.path, stallAfter: 5, gate: { Thread.sleep(forTimeInterval: 0.3) }, cancelled: { asked += 1; return true }) { _ in }
        suite.expect(!stopped.complete && !stopped.stalled && stopped.reason == "stopped before it finished", "\(name): Stop still stops")
        struct Refused: Error {}
        let refused = FilerDiscovery.scan(root: folder.path, stallAfter: 5) { _ in throw Refused() }
        suite.expect(!refused.complete && !refused.stalled, "\(name): a store that refuses still ends it")

        // The limit is on silence. A job that keeps showing life runs past it.
        let long = FilerStallGuard.run(stallAfter: 1.0) { sign -> Int in
            for _ in 0..<20 { Thread.sleep(forTimeInterval: 0.08); sign.beat() }
            return 20
        }
        suite.expect(long.value == 20 && !long.stalled, "\(name): a long job that keeps moving is not cut off")

        // The folder inside a place, for the same reason.
        let place = FilerPlace(key: "o1", path: folder.path)
        suite.expect(FilerPlaceTree.folders(in: place, limit: 10, stallAfter: 5) != nil, "\(name): a place that answers lists")
        suite.expect(FilerDiscovery.stallWords(path: "/Users/x/Documents", seconds: 60).hasPrefix("Filer waited 60 seconds for Documents"), "\(name): the words")

        // The setting.
        let settings = try? JSONDecoder().decode(FilerReadSettings.self, from: Data(#"{"folderTimeout": 90}"#.utf8))
        suite.expect(settings?.folderTimeout == 90, "\(name): the timeout is a setting")
        suite.expect((try? JSONDecoder().decode(FilerReadSettings.self, from: Data("{}".utf8)))?.folderTimeout == 60, "\(name): 60 seconds until it is set")
    }

    /// The one that was seen: a background job stuck on ~/Documents for ever. The folder says why on Watched, the other folder is still looked at, and Filer can still stop.
    private static func stuckEngine(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testAStuckFolderDoesNotHoldTheEngine"
        guard let (store, dir) = makeStore("stuck") else { suite.expect(false, "\(name): store"); return }
        defer { store.close(); try? FileManager.default.removeItem(at: dir) }
        let root = URL(fileURLWithPath: FilerDiscovery.realPath(dir.path))
        let stuckFolder = root.appendingPathComponent("Documents"), fine = root.appendingPathComponent("Downloads")
        write(stuckFolder.appendingPathComponent("a.txt"))
        write(fine.appendingPathComponent("b.txt"))
        let engine = FilerEngine(store: store, latency: 0.05, eventDebounce: 0.02, home: "/nowhere")
        let stuck = DispatchSemaphore(value: 0)
        engine.scanGate = { path in if path.hasSuffix("/Documents") { _ = stuck.wait(timeout: .now() + 15) } }
        var config = FilerConfig()
        config.read.folderTimeout = 0.3
        config.folders = [FilerFolder(id: "f_docs", path: stuckFolder.path), FilerFolder(id: "f_down", path: fine.path)]
        engine.apply(config)
        let saidSo = waitFor(5) { engine.snapshot.folders.first { $0.id == "f_docs" }?.problem?.contains("Documents") == true }
        suite.expect(saidSo, "\(name): the folder's line says what happened, by name (\(engine.snapshot.folders.first?.problem ?? "nothing"))")
        suite.expect(waitFor(5) { store.count(folderID: "f_down") == 1 }, "\(name): the other folder is still looked at")
        let stopped = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { engine.stop(); stopped.signal() }
        suite.expect(stopped.wait(timeout: .now() + 5) == .success, "\(name): and Filer can still stop")
        stuck.signal()
    }

    // MARK: engine

    private static func engineSeesNewFile(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testEngineSeesNewFile"
        guard let (store, dir) = makeStore("engine1") else { suite.expect(false, "\(name): the store must open"); return }
        let folder = dir.appendingPathComponent("watched", isDirectory: true).realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        write(folder.appendingPathComponent("first.txt"))
        let engine = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { engine.stop() }
        engine.apply(engineConfig([FilerFolder(id: "f", path: folder.path)]))
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 1 }, "\(name): the existing file is listed after the first scan")
        let started = Date()
        write(folder.appendingPathComponent("drop/second.txt"))
        let appeared = waitFor(5) { store.row(path: folder.appendingPathComponent("drop/second.txt").path) != nil }
        suite.expect(appeared, "\(name): a file dropped into a subfolder is in Library within 5 s (took \(String(format: "%.2f", Date().timeIntervalSince(started))) s)")
        let snapshot = engine.snapshot
        suite.expect(snapshot.folders.first?.watching == true && snapshot.folders.first?.files == 2 && snapshot.totalFiles == 2, "\(name): the snapshot says watching, two files")
        suite.expect(snapshot.folders.first?.lastScanComplete == true, "\(name): and that the scan saw the whole folder")
    }

    private static func engineDropsMovedFile(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testEngineDropsMovedFile"
        guard let (store, dir) = makeStore("engine2") else { suite.expect(false, "\(name): the store must open"); return }
        let folder = dir.appendingPathComponent("watched", isDirectory: true).realPathURL
        let elsewhere = dir.appendingPathComponent("elsewhere", isDirectory: true).realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        write(folder.appendingPathComponent("keep.txt"))
        write(folder.appendingPathComponent("moveme.txt"))
        let engine = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { engine.stop() }
        engine.apply(engineConfig([FilerFolder(id: "f", path: folder.path)]))
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 2 }, "\(name): two files listed")
        try? FileManager.default.moveItem(at: folder.appendingPathComponent("moveme.txt"), to: elsewhere.appendingPathComponent("moveme.txt"))
        suite.expect(waitFor(5) { store.row(path: folder.appendingPathComponent("moveme.txt").path) == nil }, "\(name): a file moved out of the folder leaves Library")
        suite.expect(store.row(path: folder.appendingPathComponent("keep.txt").path) != nil, "\(name): its neighbour stays")
        // A file removed while no event arrives (the engine is stopped) goes at the next complete scan.
        engine.stop()
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("keep.txt"))
        let again = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { again.stop() }
        again.reconcileOnStart = true
        again.apply(engineConfig([FilerFolder(id: "f", path: folder.path)]))
        again.drain()
        suite.expect(waitFor(5) { store.count() == 0 }, "\(name): a file deleted while Lusko was quit is dropped by the launch scan")
    }

    /// `replayOnly` turns the launch scan off, so only the journal replay (`sinceWhen`) can find the file; otherwise the saved event id is
    /// removed, so only the launch scan can.
    private static func createdWhileQuit(_ suite: TestSuite, replayOnly: Bool) {
        let name = "LuskoFilerLibraryTests.testCreatedWhileQuitFoundBy\(replayOnly ? "Replay" : "Reconcile")"
        guard let (store, dir) = makeStore(replayOnly ? "quit2" : "quit1") else { suite.expect(false, "\(name): the store must open"); return }
        let folder = dir.appendingPathComponent("watched", isDirectory: true).realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        write(folder.appendingPathComponent("before.txt"))
        let config = engineConfig([FilerFolder(id: "f", path: folder.path)])
        let first = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        first.apply(config)
        first.drain()
        suite.expect(waitFor(5) { store.count() == 1 }, "\(name): one file before the quit")
        // Give FSEvents a real event so there is an id to remember.
        write(folder.appendingPathComponent("warmup.txt"))
        suite.expect(waitFor(5) { store.count() == 2 }, "\(name): and a second so an event id exists")
        first.stop()
        suite.expect(store.meta("fsevents.f") != nil, "\(name): the quit saved the newest event id")
        // The app is quit. A file is made.
        write(folder.appendingPathComponent("while-quit.txt"))
        Thread.sleep(forTimeInterval: 0.6)   // let FSEvents' journal record it
        if !replayOnly { store.setMeta("fsevents.f", nil) }
        let second = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        second.reconcileOnStart = !replayOnly
        defer { second.stop() }
        let launched = Date()
        second.apply(config)
        let found = waitFor(10) { store.row(path: folder.appendingPathComponent("while-quit.txt").path) != nil }
        suite.expect(found, "\(name): a file made while quit is in Library within 10 s of launch (\(String(format: "%.2f", Date().timeIntervalSince(launched))) s)")
        suite.expect(store.count() == 3, "\(name): and nothing was listed twice (\(store.count()) rows)")
    }

    private static func unreadableSubfolderForgetsNothing(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testUnreadableSubfolderForgetsNothing"
        guard let (store, dir) = makeStore("unreadable") else { suite.expect(false, "\(name): the store must open"); return }
        let folder = dir.appendingPathComponent("watched", isDirectory: true).realPathURL
        defer {
            chmod(folder.appendingPathComponent("locked").path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        write(folder.appendingPathComponent("open.txt"))
        write(folder.appendingPathComponent("locked/inside.txt"))
        let engine = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { engine.stop() }
        let config = engineConfig([FilerFolder(id: "f", path: folder.path)])
        engine.apply(config)
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 2 }, "\(name): both files listed while the subfolder is readable")
        chmod(folder.appendingPathComponent("locked").path, 0o000)
        engine.rescan(folderID: "f")
        engine.drain()
        suite.expect(waitFor(5) { engine.snapshot.folders.first?.lastScanComplete == false }, "\(name): a scan that could not read a subfolder reports itself incomplete")
        suite.expect(store.row(path: folder.appendingPathComponent("locked/inside.txt").path) != nil && store.count() == 2, "\(name): the files inside it are still in Library (\(store.count()) rows)")
        suite.expect(engine.snapshot.folders.first?.problem?.contains("Nothing was removed") == true, "\(name): and the page says nothing was removed")
        chmod(folder.appendingPathComponent("locked").path, 0o755)
        engine.rescan(folderID: "f")
        engine.drain()
        suite.expect(waitFor(5) { engine.snapshot.folders.first?.lastScanComplete == true }, "\(name): once it is readable again the scan is complete")
    }

    private static func watcherReplaysSinceWhen(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testWatcherReplaysSinceWhen"
        let dir = tempDirectory("replay").realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        let queue = DispatchQueue(label: "test.replay")
        final class Log: @unchecked Sendable { var paths: [String] = []; let lock = NSLock(); func add(_ p: [String]) { lock.lock(); paths += p; lock.unlock() }; var all: [String] { lock.lock(); defer { lock.unlock() }; return paths } }
        let log = Log()
        let first = LuskoRuleFolderWatcher(path: dir.path, queue: queue, latency: 0.2, onEvents: { log.add($0.map(\.path)) })
        suite.expect(first.start(), "\(name): the watcher starts")
        write(dir.appendingPathComponent("one.txt"))
        suite.expect(waitFor(5) { log.all.contains(dir.appendingPathComponent("one.txt").path) }, "\(name): a new file is reported with its path")
        let id = queue.sync { first.latestEventID }
        suite.expect(id > 0, "\(name): the watcher remembers the newest event id (\(id))")
        first.stop()
        write(dir.appendingPathComponent("two.txt"))
        Thread.sleep(forTimeInterval: 0.6)
        let second = Log()
        let replay = LuskoRuleFolderWatcher(path: dir.path, queue: queue, latency: 0.2, sinceWhen: id, onEvents: { second.add($0.map(\.path)) })
        suite.expect(replay.start(), "\(name): a watcher starts from the saved id")
        suite.expect(waitFor(5) { second.all.contains(dir.appendingPathComponent("two.txt").path) }, "\(name): and is told about the file made while none was running")
        suite.expect(!second.all.contains(dir.appendingPathComponent("one.txt").path), "\(name): but not about the one before the saved id")
        replay.stop()
        let fresh = Log()
        let now = LuskoRuleFolderWatcher(path: dir.path, queue: queue, latency: 0.2, onEvents: { fresh.add($0.map(\.path)) })
        _ = now.start()
        Thread.sleep(forTimeInterval: 0.8)
        suite.expect(fresh.all.isEmpty, "\(name): a watcher with no saved id replays nothing")
        now.stop()
    }

    private static func pausedFolderIsNotWatched(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testPausedFolderIsNotWatched"
        guard let (store, dir) = makeStore("paused") else { suite.expect(false, "\(name): the store must open"); return }
        let folder = dir.appendingPathComponent("watched", isDirectory: true).realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        write(folder.appendingPathComponent("a.txt"))
        let engine = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { engine.stop() }
        engine.apply(engineConfig([FilerFolder(id: "f", path: folder.path, paused: true)]))
        engine.drain()
        suite.expect(engine.snapshot.folders.first?.paused == true && engine.snapshot.folders.first?.watching == false, "\(name): a paused folder is not watched")
        write(folder.appendingPathComponent("b.txt"))
        Thread.sleep(forTimeInterval: 1.0)
        suite.expect(store.count() == 0, "\(name): and nothing is listed while it is paused")
        engine.apply(engineConfig([FilerFolder(id: "f", path: folder.path, paused: false)]))
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 2 }, "\(name): resuming lists everything, including what arrived while paused")
        engine.setPaused(true)
        engine.drain()
        suite.expect(engine.snapshot.paused && engine.snapshot.folders.first?.watching == false && store.meta("paused") == "1", "\(name): Pause All stops the watching and is remembered")
        engine.setPaused(false)
        engine.drain()
        suite.expect(engine.snapshot.folders.first?.watching == true && store.meta("paused") == nil, "\(name): Resume All starts it again")
    }

    private static func removedFolderLeavesLibrary(_ suite: TestSuite) {
        let name = "LuskoFilerLibraryTests.testRemovedFolderLeavesLibrary"
        guard let (store, dir) = makeStore("removed") else { suite.expect(false, "\(name): the store must open"); return }
        let one = dir.appendingPathComponent("one", isDirectory: true).realPathURL
        let two = dir.appendingPathComponent("two", isDirectory: true).realPathURL
        defer { try? FileManager.default.removeItem(at: dir) }
        write(one.appendingPathComponent("a.txt"))
        write(two.appendingPathComponent("b.txt"))
        let engine = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { engine.stop() }
        engine.apply(engineConfig([FilerFolder(id: "one", path: one.path), FilerFolder(id: "two", path: two.path)]))
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 2 }, "\(name): two folders, two files")
        engine.apply(engineConfig([FilerFolder(id: "two", path: two.path)]))
        engine.drain()
        suite.expect(waitFor(5) { store.count() == 1 && store.row(path: one.appendingPathComponent("a.txt").path) == nil }, "\(name): a folder taken out of the config leaves Library")
        suite.expect(FileManager.default.fileExists(atPath: one.appendingPathComponent("a.txt").path), "\(name): its files on disk are untouched")
        // Removed from config.json while Lusko was quit: the rows are still in the database at the next start.
        engine.stop()
        let later = FilerEngine(store: store, latency: 0.2, eventDebounce: 0.1)
        defer { later.stop() }
        later.apply(engineConfig([]))
        later.drain()
        suite.expect(waitFor(5) { store.count() == 0 }, "\(name): rows of a folder removed while Lusko was quit go at the next start")
    }
}
