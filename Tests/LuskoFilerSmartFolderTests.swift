// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Smart Folders kept (Slice 12, Max: "Keep Smart Folders"): the ones saved by the old Organizer, in config.json's `organizer.smartFolders` as they were written at 026d0ea3,
// are read, pinned to the panel, run over Filer's own Library, and edited without losing any other key. Called from LuskoFilerTests.run. Expected values are HARDCODED.

import Foundation

enum LuskoFilerSmartFolderTests {
    static let caseNames = ["testPinsAndResultsFromAnOldConfig", "testFiltersAndTheirGaps", "testSaveEditRemoveKeepEveryOtherKey"]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerSmartFolderTests"
        suite.run("\(t).testPinsAndResultsFromAnOldConfig") { oldConfig(suite) }
        suite.run("\(t).testFiltersAndTheirGaps") { filters(suite) }
        suite.run("\(t).testSaveEditRemoveKeepEveryOtherKey") { editing(suite) }
        return caseNames.count
    }

    /// A config.json as the old Organizer wrote it: four Smart Folders (three pinned), the rest of its section, and a key from a newer build.
    private static let oldConfig = """
        {"schemaVersion":1,"futureKey":{"keep":[1,2,3]},"organizer":{"watchFolders":[{"path":"~/Downloads"}],"index":{"enabled":true},"smartFolders":[
          {"id":"s1","title":"Big invoices","pinned":true,"query":{"docType":"invoice","vendor":"K&D","minAmount":500}},
          {"id":"s2","title":"Countertop words","pinned":true,"query":{"text":"countertop"}},
          {"id":"s3","title":"All PDFs","pinned":false,"query":{"ext":"pdf"}},
          {"id":"s4","title":"Year 2025","pinned":true,"query":{"dateFrom":"2025-01-01","dateTo":"2025-12-31"}}]}}
        """

    private struct Env { var dir: URL; var store: FilerStore; var files: URL }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: "/tmp/lusko-filer-smart-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let files = URL(fileURLWithPath: FilerDiscovery.realPath(dir.path)).appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, files: files)
    }

    @discardableResult
    private static func seed(_ e: Env, _ name: String, _ description: String?, _ fields: [String: String] = [:]) -> FilerFileRow? {
        let url = e.files.appendingPathComponent(name)
        try? "contents of \(name)".write(to: url, atomically: true, encoding: .utf8)
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f", generation: e.store.beginScan())
        guard let row = e.store.row(path: url.path) else { return nil }
        if let description {
            try? e.store.saveDescription(id: row.id, FilerDescription(text: description, fields: fields), vector: nil, state: FilerReadState.content, forHash: "x")
        }
        return row
    }

    /// Four invoices, a receipt and a file nothing is known about.
    private static func library(_ label: String) -> Env? {
        guard let e = env(label) else { return nil }
        seed(e, "invoice-kd.pdf", "Invoice from K&D Countertops for the kitchen", ["kind": "Invoice", "who": "K&D Countertops", "date": "2025-06-10", "amount": "$1,250.00 USD"])
        seed(e, "invoice-small.pdf", "Invoice from K&D Countertops for the sink", ["kind": "Invoice", "who": "K&D Countertops", "date": "2025-07-01T09:00:00Z", "amount": "120.00 USD"])
        seed(e, "receipt-hd.txt", "Receipt from Home Depot for paint", ["kind": "Receipt", "who": "Home Depot", "date": "2024-12-31", "amount": "45.10 USD"])
        seed(e, "notes.txt", nil)
        return e
    }

    private static func names(_ folder: FilerSmartFolder, _ e: Env, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        FilerSmartFolders.results(of: folder, store: e.store, embedder: nil, exists: exists).map(\.name).sorted()
    }

    private static func folders(_ json: String) -> [FilerSmartFolder] {
        guard let document = try? LuskoConfigDocument(serialized: Data(json.utf8)) else { return [] }
        return FilerSmartFolders.read(document.extras)
    }

    // MARK: pins and results

    private static func oldConfig(_ suite: TestSuite) {
        let name = "LuskoFilerSmartFolderTests.testPinsAndResultsFromAnOldConfig"
        let saved = folders(oldConfig)
        suite.expect(saved.map(\.id) == ["s1", "s2", "s3", "s4"], "\(name): all four saved Smart Folders are read, in order (\(saved.map(\.id)))")
        suite.expect(FilerSmartFolders.pinned(saved).map(\.title) == ["Big invoices", "Countertop words", "Year 2025"], "\(name): the panel pins the three pinned ones, in the person's order")
        suite.expect(saved.first?.query.minAmount == 500 && saved.first?.query.docType == "invoice" && saved.first?.query.vendor == "K&D", "\(name): the query fields come through")
        let panelSix = (1...8).map { FilerSmartFolder(id: "p\($0)", title: "P\($0)", pinned: true, query: FilerSmartQuery(text: "x")) }
        suite.expect(FilerSmartFolders.pinned(panelSix).count == 5, "\(name): the panel shows five pins at most")

        guard let e = library("old") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        suite.expect(names(saved[0], e) == ["invoice-kd.pdf"], "\(name): Big invoices shows the one invoice over 500 (\(names(saved[0], e)))")
        suite.expect(names(saved[1], e) == ["invoice-kd.pdf", "invoice-small.pdf"], "\(name): Countertop words shows both countertop invoices (\(names(saved[1], e)))")
        suite.expect(names(saved[2], e) == ["invoice-kd.pdf", "invoice-small.pdf"], "\(name): All PDFs shows both PDFs (\(names(saved[2], e)))")
        suite.expect(names(saved[3], e) == ["invoice-kd.pdf", "invoice-small.pdf"], "\(name): Year 2025 shows the two 2025 files, and not the one dated 2024-12-31 (\(names(saved[3], e)))")
        // A file that is gone from disk is not listed.
        try? FileManager.default.removeItem(at: e.files.appendingPathComponent("invoice-small.pdf"))
        suite.expect(names(saved[2], e) == ["invoice-kd.pdf"], "\(name): a file deleted since it was read is left out (\(names(saved[2], e)))")
    }

    // MARK: filters

    private static func filters(_ suite: TestSuite) {
        let name = "LuskoFilerSmartFolderTests.testFiltersAndTheirGaps"
        guard let e = library("filters") else { suite.expect(false, "\(name): the store must open"); return }
        defer { try? FileManager.default.removeItem(at: e.dir) }
        func run(_ q: FilerSmartQuery) -> [String] { names(FilerSmartFolder(id: "x", title: "x", query: q), e) }
        suite.expect(run(FilerSmartQuery(docType: "receipt")) == ["receipt-hd.txt"], "\(name): type matches Filer's kind, ignoring case")
        suite.expect(run(FilerSmartQuery(vendor: "home depot")) == ["receipt-hd.txt"], "\(name): company matches the party Filer recorded")
        suite.expect(run(FilerSmartQuery(person: "home depot")) == ["receipt-hd.txt"], "\(name): GAP: person looks in the same single party field, so a company name matches a person filter")
        suite.expect(run(FilerSmartQuery(maxAmount: 100)) == ["receipt-hd.txt"], "\(name): at most 100 is the 45.10 receipt only; a file with no amount does not match")
        suite.expect(run(FilerSmartQuery(minAmount: 100, maxAmount: 1_250)) == ["invoice-kd.pdf", "invoice-small.pdf"], "\(name): amounts read through the dollar sign and the comma, both ends inclusive")
        suite.expect(run(FilerSmartQuery(dateFrom: "2025-07-01")) == ["invoice-small.pdf"], "\(name): a timestamped date counts by its day")
        suite.expect(run(FilerSmartQuery(ext: ".TXT")) == ["notes.txt", "receipt-hd.txt"], "\(name): extension ignores case and a leading dot, and needs no description")
        suite.expect(run(FilerSmartQuery(folder: e.files.path)).count == 4 && run(FilerSmartQuery(folder: e.files.path + "/nowhere")).isEmpty, "\(name): folder keeps files under it")
        suite.expect(run(FilerSmartQuery(docType: "invoice", maxAmount: 200)) == ["invoice-small.pdf"], "\(name): filters combine")
        suite.expect(FilerSmartFolders.amount(of: "EUR 1,234.50") == 1234.5 && FilerSmartFolders.amount(of: "n/a") == nil, "\(name): an amount reads past a currency word, and words alone are no amount")
        suite.expect(FilerSmartFolders.valid([FilerSmartFolder(id: "e", title: "empty", query: FilerSmartQuery())]).isEmpty, "\(name): a query that asks for nothing is not run")
    }

    // MARK: writing back

    private static func editing(_ suite: TestSuite) {
        let name = "LuskoFilerSmartFolderTests.testSaveEditRemoveKeepEveryOtherKey"
        guard var document = try? LuskoConfigDocument(serialized: Data(oldConfig.utf8)) else { suite.expect(false, "\(name): the old config must load"); return }
        let added = FilerSmartFolder(id: FilerSmartFolders.uniqueID(existing: FilerSmartFolders.read(document.extras).map(\.id)), title: "Paint", query: FilerSmartQuery(text: "paint"))
        suite.expect(added.id == "s5", "\(name): the next id is s5 (\(added.id))")
        suite.expect(FilerSmartFolders.save(added, into: &document.extras), "\(name): a new Smart Folder is saved")
        var renamed = FilerSmartFolders.read(document.extras)[0]
        renamed.title = "Large invoices"
        renamed.pinned = false
        suite.expect(FilerSmartFolders.save(renamed, into: &document.extras), "\(name): an existing one is replaced by id")
        suite.expect(FilerSmartFolders.remove(id: "s3", from: &document.extras) && !FilerSmartFolders.remove(id: "nope", from: &document.extras), "\(name): remove takes the named one and only it")
        // Through a real write and read of the file's bytes.
        guard let bytes = try? document.serialized(), let again = try? LuskoConfigDocument(serialized: bytes) else { suite.expect(false, "\(name): the edited config must serialise and reload"); return }
        let now = FilerSmartFolders.read(again.extras)
        suite.expect(now.map(\.id) == ["s1", "s2", "s4", "s5"], "\(name): list after the edits is s1 s2 s4 s5 (\(now.map(\.id)))")
        suite.expect(now[0].title == "Large invoices" && !now[0].pinned && now[0].query.minAmount == 500, "\(name): the edit kept the query")
        suite.expect(FilerSmartFolders.pinned(now).map(\.id) == ["s2", "s4"], "\(name): unpinning takes it out of the panel")
        let organizer = again.extras["organizer"]?.objectValue
        suite.expect(organizer?["watchFolders"] != nil && organizer?["index"]?.objectValue?["enabled"]?.boolValue == true, "\(name): the rest of the organizer section is untouched")
        suite.expect(again.extras["futureKey"] == .object(["keep": .array([.int(1), .int(2), .int(3)])]), "\(name): a key from a newer build is untouched")
        // An entry this build cannot read is skipped on screen and stays in the file.
        let odd = #"{"schemaVersion":1,"organizer":{"smartFolders":[{"id":"bad","title":"Bad","query":{"dateFrom":"last week"}},{"id":"ok","title":"Ok","query":{"ext":"pdf"}}]}}"#
        guard var strange = try? LuskoConfigDocument(serialized: Data(odd.utf8)) else { suite.expect(false, "\(name): the odd config must load"); return }
        suite.expect(FilerSmartFolders.read(strange.extras).map(\.id) == ["ok"], "\(name): an unreadable entry is not shown")
        _ = FilerSmartFolders.remove(id: "ok", from: &strange.extras)
        suite.expect(strange.extras["organizer"]?.objectValue?["smartFolders"]?.arrayValue?.count == 1, "\(name): and is kept in the file")
    }
}
