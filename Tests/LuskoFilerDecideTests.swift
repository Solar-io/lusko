// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 4, what outlived Decide (docs/lusko/WPN-FILER-REBUILD.md §7 steps 5 and 6, §13 decisions 1, 3, 4, 5, 7, 14, 16): the path rewrite, rule storage, proposal
// storage and the Inbox's state layer, against real files and a real database. The Decide request, its reply checks, the catch-all table, the destination
// catalog and the idea paths were removed with their code in Slice 12; the organizer's own reply checks are in `LuskoFilerOrganizeTests`. Called from
// LuskoFilerTests.run (one registered suite, `lusko-filer`). Expected values are HARDCODED. Tests/LuskoFilerMutations.sh breaks each mechanism and names
// the test that must fail.

import Foundation
import SQLite3

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// A provider that answers in memory and keeps every request it was sent.
private final class DecideProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    var behavior: @Sendable (LuskoAIRequest, Int) throws -> LuskoAIResponse

    init(behavior: @escaping @Sendable (LuskoAIRequest, Int) throws -> LuskoAIResponse = DecideProvider.answerEverything) { self.behavior = behavior }

    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    var count: Int { requests.count }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let n = record(request)
        return try behavior(request, n)
    }

    private func record(_ request: LuskoAIRequest) -> Int { lock.lock(); defer { lock.unlock() }; seen.append(request); return seen.count }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }

    /// (id, name) of every FILE block in a request's user message.
    static func files(in request: LuskoAIRequest) -> [(id: String, name: String)] {
        let text = request.messages.last?.text ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"<<<FILE [0-9a-f]+ id="([^"]+)">>>\nname: "([^"]*)""#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let a = Range(m.range(at: 1), in: text), let b = Range(m.range(at: 2), in: text) else { return nil }
            return (String(text[a]), String(text[b]))
        }
    }

    /// Everything a provider is actually sent: every message and the schema. (Request metadata such as file names is never sent.)
    static func body(of request: LuskoAIRequest) -> String {
        var parts = request.messages.map(\.text)
        if let schema = request.schema, let data = try? JSONEncoder().encode(schema) { parts.append(String(decoding: data, as: UTF8.self)) }
        return parts.joined(separator: "\n")
    }

    static func reply(_ items: [[String: LuskoJSONValue]]) -> LuskoAIResponse {
        LuskoAIResponse(text: "", json: .object(["files": .array(items.map { .object($0) })]), modelUsed: "fake-model", usage: nil, elapsed: 0)
    }

    static func answer(id: String, outcome: String = "rule", rule: String = "r_inv", place: String = "d1", newFolder: String = "", name: String = "", sure: String = "sure",
                       why: String = "It says Invoice at the top.") -> [String: LuskoJSONValue] {
        ["id": .string(id), "outcome": .string(outcome), "rule": .string(rule), "place": .string(place), "newFolder": .string(newFolder), "name": .string(name),
         "sure": .string(sure), "why": .string(why)]
    }

    static let answerEverything: @Sendable (LuskoAIRequest, Int) throws -> LuskoAIResponse = { request, _ in
        reply(files(in: request).map { answer(id: $0.id) })
    }
}

enum LuskoFilerDecideTests {
    static let caseNames = [
        "testRewritingRealPathShapes", "testGroupingCountsInAllThreeModes", "testInboxSurvivesRelaunch", "testRuleStorageAndRulesState",
        "testNothingMoves", "testInboxFiveThousandRows", "testInboxScreenState", "testInboxRowLines",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerDecideTests"
        suite.run("\(t).testRewritingRealPathShapes") { rewriting(suite) }
        suite.run("\(t).testGroupingCountsInAllThreeModes") { groupingCounts(suite) }
        suite.run("\(t).testInboxSurvivesRelaunch") { relaunch(suite) }
        suite.run("\(t).testRuleStorageAndRulesState") { ruleStorage(suite) }
        suite.run("\(t).testNothingMoves") { nothingMoves(suite) }
        suite.run("\(t).testInboxFiveThousandRows") { fiveThousandRows(suite) }
        suite.run("\(t).testInboxScreenState") { screenState(suite) }
        suite.run("\(t).testInboxRowLines") { rowLines(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var files: URL
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: "/tmp/lusko-filer-decide-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let files = URL(fileURLWithPath: FilerDiscovery.realPath(dir.path)).appendingPathComponent("watched", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, files: files)
    }

    private static func cleanup(_ env: Env) { try? FileManager.default.removeItem(at: env.dir) }

    /// A real file in the watched folder, listed, read and described: the state Decide starts from.
    @discardableResult
    private static func described(_ e: Env, name: String, description: String, content: String = "file content", state: String = FilerReadState.content, wants: Bool = true,
                                  folder: String? = "f1", origin: String = "watched", modified: Date? = nil) -> FilerFileRow? {
        let url = e.files.appendingPathComponent(name)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: folder, origin: origin, arrival: wants, generation: e.store.beginScan())
        guard let row = e.store.row(path: url.path) else { return nil }
        if state == FilerReadState.content || state == FilerReadState.listing {
            try? e.store.saveDescription(id: row.id, FilerDescription(text: description), vector: nil, state: state, forHash: FilerExtractor.hash(size: row.size, modified: row.modified))
        } else {
            e.store.markRead(id: row.id, state: state, note: state == FilerReadState.unreadable ? "Password protected" : nil)
        }
        return e.store.row(id: row.id)
    }

    private static let fakeHome = "/Users/tester"
    private static let fakeAccount = "samtest-fixture"

    private static func providers(_ provider: DecideProvider?, local: Bool = true, chunk: Int = 10, perHour: Int = 500) -> FilerProviders {
        var p = FilerProviders(text: provider)
        p.name = "Fake"
        p.isLocal = local
        p.chunk = chunk
        p.perHour = perHour
        p.pauseOnBattery = false
        return p
    }

    private static let standardFolders = [fakeHome + "/Documents/Finance/Invoices", fakeHome + "/Documents/Finance/Taxes", fakeHome + "/Documents/Home/Receipts", fakeHome + "/Archive"]

    private static func config(rules: [FilerRule]? = nil, instructions: String? = nil) -> FilerConfig {
        var c = FilerConfig()
        c.instructions = instructions
        c.rules = rules ?? [FilerRule(id: "r_inv", kind: .filing, text: "Invoices go in Documents/Finance/Invoices.", folder: "~/Documents/Finance/Invoices"),
                            FilerRule(id: "r_tax", kind: .filing, text: "Tax papers go in Documents/Finance/Taxes.", folder: "~/Documents/Finance/Taxes"),
                            FilerRule(id: "r_name", kind: .naming, text: "Name receipts Vendor - Date.", example: "Hetzner - 2026-10-01.pdf")]
        return c
    }

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let result = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { result.value = await body(); done.signal() }
        done.wait()
        return result.value!
    }

    // MARK: acceptance 1: what the model is sent

    // MARK: decision 1's rewriting

    private static func rewriting(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testRewritingRealPathShapes"
        let table: [(input: String, expected: String)] = [
            ("Receipts go in ~/Documents/Home/Receipts.", "Receipts go in [a folder on this Mac]."),
            ("Put them in /Users/tester/Documents/Finance please", "Put them in [a folder on this Mac] please"),
            ("Scans are saved to file:///Users/tester/Desktop/Scans and then filed", "Scans are saved to [a folder on this Mac] and then filed"),
            ("Backups live on /Volumes/Backup/Taxes", "Backups live on [a folder on this Mac]"),
            ("Quoted \"~/My Documents/Taxes\" stays one folder", "Quoted \"[a folder on this Mac]\" stays one folder"),
            ("iCloud is ~/Library/Mobile Documents/com~apple~CloudDocs/Taxes now", "iCloud is [a folder on this Mac] Documents/comappleCloudDocs/Taxes now"),
            ("samtest-fixture means me, SamTest-Fixture too", "[me] means me, [me] too"),
            ("samtest-fixtures and mysamtest-fixture are other words", "samtest-fixtures and mysamtest-fixture are other words"),
            ("home is /Users/tester", "home is [a folder on this Mac]"),
            ("about ~100 files", "about 100 files"),
            ("Finance documents go in Documents/Finance, invoices under Invoices", "Finance documents go in Documents/Finance, invoices under Invoices"),
            ("K&D quotes go in Documents/K&D/Quotes", "K&D quotes go in Documents/K&D/Quotes"),
            ("", ""),
        ]
        for row in table {
            let got = FilerModelText.rewrite(row.input, account: fakeAccount, home: fakeHome)
            suite.expect(got == row.expected, "\(name): \"\(row.input)\" became \"\(got)\", expected \"\(row.expected)\"")
        }
        // Whatever a sentence looks like, none of the located shapes survive.
        let nasty = "~/a /Users/x/y /Library/z file:///q ~root/u C:\\Users\\x ~/ /Users/tester/Documents/Finance and ~/Documents/K&D/Quotes"
        let out = FilerModelText.rewrite(nasty, account: fakeAccount, home: fakeHome)
        suite.expect(!out.contains("~") && !out.contains("/Users/") && !out.contains("file://") && !out.contains(fakeHome), "\(name): a sentence full of path shapes is clean: \(out)")
    }

    // MARK: acceptance 2: replies that are not to be trusted

    // MARK: acceptance 3: grouping

    private static func proposalFixture(_ e: Env) -> [(name: String, bucket: FilerBucket, certainty: FilerCertainty, dir: String?, newName: String?)] {
        let h = fakeHome
        return [
            ("look-1.pdf", .look, .unsure, h + "/Documents/Finance/Taxes", "2025 Fidelity 1099-DIV.pdf"),
            ("look-2.pdf", .look, .unsure, nil, nil),
            ("unread-1.pdf", .notRead, .unread, nil, nil),
            ("arch-1.txt", .archive, .none, h + "/Archive/October 2026", nil),
            ("arch-2.txt", .archive, .none, h + "/Archive/October 2026", nil),
            ("arch-3.txt", .archive, .none, h + "/Archive/October 2026", nil),
            ("inv-1.pdf", .file, .sure, h + "/Documents/Finance/Invoices", "2026-03 ACME Corp.pdf"),
            ("inv-2.pdf", .file, .sure, h + "/Documents/Finance/Invoices", nil),
            ("inv-3.pdf", .file, .sure, h + "/Documents/Finance/Invoices", nil),
            ("inv-4.pdf", .file, .fair, h + "/Documents/Finance/Invoices", nil),
            ("inv-5.pdf", .file, .fair, h + "/Documents/Finance/Invoices", nil),
            ("tax-1.pdf", .file, .sure, h + "/Documents/Finance/Taxes", nil),
            ("tax-2.pdf", .file, .sure, h + "/Documents/Finance/Taxes", nil),
            ("tax-3.pdf", .file, .sure, h + "/Documents/Finance/Taxes", nil),
            ("kd-1.pdf", .file, .sure, h + "/Documents/K&D/Quotes", nil),
            ("kd-2.pdf", .file, .sure, h + "/Documents/K&D/Quotes", nil),
            ("kd-3.pdf", .file, .sure, h + "/Documents/K&D/Quotes", nil),
            ("kd-4.pdf", .file, .fair, h + "/Documents/K&D/Quotes", nil),
            ("shot-1.png", .file, .sure, h + "/Pictures/Screenshots", nil),
            ("shot-2.png", .file, .sure, h + "/Pictures/Screenshots", nil),
        ]
    }

    private static func fillInbox(_ e: Env) -> FilerInboxModel {
        for item in proposalFixture(e) {
            guard let row = described(e, name: item.name, description: "Fixture file \(item.name).", wants: false) else { continue }
            _ = try? e.store.saveProposal(FilerProposalInput(fileID: row.id, bucket: item.bucket, outcome: item.bucket == .archive ? "no_rule" : "rule", certainty: item.certainty, ruleID: nil,
                                                           ruleText: item.bucket == .archive ? "When nothing fits: archive to a dated folder." : "Fixture rule.", newName: item.newName, destKey: nil,
                                                           destDir: item.dir, newFolder: false, why: "Because.", rulesetHash: "h1", forHash: "x", problem: nil))
        }
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: fakeHome)
        model.reload()
        return model
    }

    private static func groupingCounts(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testGroupingCountsInAllThreeModes"
        guard let e = env("grouping") else { suite.expect(false, "\(name): the store must open"); return }
        defer { cleanup(e) }
        let model = fillInbox(e)
        func shape(_ mode: FilerInboxMode) -> [String] {
            model.setMode(mode)
            return model.sections.map { "\($0.id)|\($0.prefix)|\($0.leaf)|\($0.count)|\($0.summary)|\($0.canApprove)|\($0.visible.count)|\($0.moreLabel ?? "-")" }
        }
        suite.expect(model.total == 20 && model.needLook == 3 && model.subtitle == "20 files, 3 need a look", "\(name): 20 open proposals, 3 need a look (\(model.subtitle))")
        suite.expect(model.sureCount == 11 && model.sureLabel == "Approve 11 Sure" && !model.noSure, "\(name): 11 are Sure (\(model.sureLabel))")
        suite.expect(shape(.folder) == [
            "look||Needs a look|3|Filer has a guess but won’t act on it alone|false|2|Show 1 more",
            "archive:Archive/October 2026|Archive/|October 2026|3|No rule fits. From Ask me folders, so these wait for you|true|3|-",
            "dest:Documents/Finance/Invoices|Documents/Finance/|Invoices|5|3 Sure, 2 Fairly sure|true|4|Show 1 more",
            "dest:Documents/Finance/Taxes|Documents/Finance/|Taxes|3|3 Sure|true|3|-",
            "dest:Documents/K&D/Quotes|Documents/K&D/|Quotes|4|3 Sure, 1 Fairly sure|true|4|-",
            "dest:Pictures/Screenshots|Pictures/|Screenshots|2|2 Sure|true|2|-",
        ], "\(name): By folder: \(shape(.folder))")
        suite.expect(shape(.certainty) == [
            "c-unsure||Unsure|2|Review and approve|false|2|-",
            "c-none||No rule fits|3|Review and approve|true|3|-",
            "c-unread||Not read|1|Review and approve|false|1|-",
            "c-fair||Fairly sure|3|3 Fairly sure|true|3|-",
            "c-sure||Sure|11|11 Sure|true|0|-",
        ], "\(name): By how sure: \(shape(.certainty))")
        suite.expect(shape(.all) == ["all||All files|20|11 Sure, 3 Fairly sure|true|20|-"] && model.sections.first?.approveLabel == "Approve 17", "\(name): All files: \(shape(.all)); its Approve counts the 17 that can be approved in bulk, not the 3 that need a look")
        // Open and Show more.
        model.setMode(.certainty)
        model.toggleOpen("c-sure")
        suite.expect(model.sections.last?.visible.count == 4 && model.sections.last?.moreLabel == "Show 7 more", "\(name): opening Sure shows its peek of 4 and \"Show 7 more\" (\(model.sections.last?.moreLabel ?? "nil"))")
        model.showMore("c-sure")
        suite.expect(model.sections.last?.visible.count == 11 && model.sections.last?.moreLabel == nil, "\(name): Show more uncovers the rest")
        // Selection: Select all ticks what can be ticked, never Needs a look or a not-read row.
        model.setMode(.folder)
        model.toggleAll(in: "dest:Documents/Finance/Invoices")
        model.toggleAll(in: "look")
        suite.expect(model.checkedCount == 5 && model.approveCheckedLabel == "Approve 5" && model.skipCheckedLabel == "Skip 5", "\(name): Select all in Invoices ticks 5; Needs a look ticks none (\(model.checkedCount))")
        if let look = model.sections.first(where: { $0.id == "look" })?.rowIDs.first { model.toggleChecked(look) }
        suite.expect(model.checkedCount == 5, "\(name): a Needs a look row cannot be ticked by hand either")
        model.toggleAll(in: "dest:Documents/Finance/Invoices")
        suite.expect(model.checkedCount == 0, "\(name): Select all again clears them")
        // The layer cannot approve or skip.
        suite.expect(!model.approveEnabled && !model.skipEnabled && model.disabledNote == FilerInboxCopy.disabledNote, "\(name): Approve and Skip are disabled, with a note")
        // A row, as the inspector shows it.
        model.setMode(.all)
        let row = model.sections.first?.visible.first(where: { $0.file == "inv-1.pdf" })
        suite.expect(row?.nameLabel == "2026-03 ACME Corp.pdf" && row?.keepsName == false && row?.destination == "Documents/Finance/Invoices" && row?.word == "Sure" && row?.ext == "PDF" && row?.from == "Downloads",
                     "\(name): a row carries its new name, folder, certainty word and source (\(row?.nameLabel ?? "nil"), \(row?.destination ?? "nil"))")
        let kept = model.sections.first?.visible.first(where: { $0.file == "inv-2.pdf" })
        suite.expect(kept?.nameLabel == "Keeps its name" && kept?.keepsName == true, "\(name): a row that keeps its name says so")
    }

    // MARK: what the screens add to the layer

    /// Select all, the section boxes and the selection line, on the same hand-written fixture as the grouping test.
    private static func screenState(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testInboxScreenState"
        guard let e = env("screen") else { suite.expect(false, "\(name): the store must open"); return }
        defer { cleanup(e) }
        let model = fillInbox(e)
        let invoices = "dest:Documents/Finance/Invoices", taxes = "dest:Documents/Finance/Taxes"
        suite.expect(!model.allChecked && !model.isAllChecked(sectionID: invoices), "\(name): nothing is ticked at first")
        model.toggleEverything()
        suite.expect(model.checkedCount == 17 && model.allChecked, "\(name): Select all ticks the 17 that can be ticked, in every section (\(model.checkedCount))")
        suite.expect(model.selectionLabel == "17 selected, not the 3 that need a look", "\(name): the line says what was left out (\(model.selectionLabel))")
        suite.expect(model.isAllChecked(sectionID: invoices) && !model.isAllChecked(sectionID: "look"), "\(name): Invoices' box is on; Needs a look has none to tick")
        model.toggleEverything()
        suite.expect(model.checkedCount == 0 && !model.allChecked, "\(name): Select all again clears them (\(model.checkedCount))")
        model.toggleAll(in: taxes)
        suite.expect(model.selectionLabel == "3 selected" && model.isAllChecked(sectionID: taxes) && !model.isAllChecked(sectionID: invoices) && !model.allChecked,
                     "\(name): a part selection says only its count (\(model.selectionLabel))")
        model.toggleEverything()
        suite.expect(model.checkedCount == 17, "\(name): Select all over a part selection finishes it, it does not clear it (\(model.checkedCount))")
        model.clearChecked()
        model.setMode(.all)
        let all = model.sections.first
        suite.expect(all?.rowIDs.count == 20 && all?.eligibleIDs.count == 17, "\(name): All files holds 20 rows and 17 of them can be ticked (\(all?.eligibleIDs.count ?? -1))")
        model.toggleAll(in: "all")
        suite.expect(model.isAllChecked(sectionID: "all") && model.checkedCount == 17, "\(name): the box of a mixed section is on once every row that can be ticked is ticked")
        // The file's path reaches the row for the inspector's picture, from the store.
        let row = model.sections.first?.visible.first(where: { $0.file == "inv-1.pdf" })
        suite.expect(row?.path.hasSuffix("/watched/inv-1.pdf") == true, "\(name): a row knows where its file is (\(row?.path ?? "nil"))")
    }

    private static func fixtureRow(file: String = "Scan_0047.pdf", description: String = "A scanned form.", newName: String? = "2025 Fidelity 1099-DIV.pdf", destination: String = "Documents/Finance/Taxes",
                                   isNew: Bool = false, rule: String = "Finance documents go in Documents/Finance.", certainty: FilerCertainty = .sure, bucket: FilerBucket = .file, why: String = "It is a tax form.",
                                   problem: String? = nil, nameEdited: Bool = false, destEdited: Bool = false, onlyName: Bool = false) -> FilerInboxRow {
        FilerInboxRow(id: 1, fileID: 1, file: file, ext: "PDF", description: description, newName: newName, nameLabel: newName ?? FilerInboxCopy.keepsName, keepsName: newName == nil, destination: destination,
                      destinationIsNew: isNew, rule: rule, certainty: certainty, word: certainty.word, bucket: bucket, why: why, problem: problem, from: "Downloads", when: "today", sizeText: "2.1 MB",
                      nameEdited: nameEdited, destEdited: destEdited, canCheck: bucket == .file || bucket == .archive, onlyName: onlyName)
    }

    /// Which line a row and the inspector carry, for every state the handover lists.
    private static func rowLines(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testInboxRowLines"
        // The certainty rail: hardcoded from the board's cert().
        suite.expect(FilerCertainty.sure.cap == .top && FilerCertainty.fair.cap == .middle && FilerCertainty.unsure.cap == .bottomHollow && FilerCertainty.none.cap == .none && FilerCertainty.unread.cap == .none,
                     "\(name): the mark sits high for Sure, level for Fairly sure, low and hollow for Unsure, and is absent otherwise")
        suite.expect(FilerCertainty.unsure.warns && FilerCertainty.unread.warns && !FilerCertainty.sure.warns && !FilerCertainty.fair.warns && !FilerCertainty.none.warns, "\(name): Unsure and Not read are in the warning color")
        // The destination line.
        suite.expect(!FilerInboxLook.showsDestination(fixtureRow(), mode: .folder), "\(name): By folder does not repeat the group's folder on a plain row")
        suite.expect(!FilerInboxLook.showsDestination(fixtureRow(isNew: true), mode: .folder), "\(name): a New folder row in its own group leaves that to the group's title")
        suite.expect(FilerInboxLook.showsDestination(fixtureRow(isNew: true, bucket: .look), mode: .folder), "\(name): in Needs a look, where folders differ, the row says it")
        let shared = FilerInboxLayout.sections(rows: [fixtureRow(isNew: true)], destinations: [1: "/h/Documents/K&D/Contracts"], mode: .folder, openOverride: [:], limits: [:], home: "/h")
        let existing = FilerInboxLayout.sections(rows: [fixtureRow()], destinations: [1: "/h/Documents/K&D/Quotes"], mode: .folder, openOverride: [:], limits: [:], home: "/h")
        let look = FilerInboxLayout.sections(rows: [fixtureRow(isNew: true, bucket: .look)], destinations: [:], mode: .folder, openOverride: [:], limits: [:], home: "/h")
        suite.expect(shared.first?.destinationIsNew == true && existing.first?.destinationIsNew == false && look.first?.destinationIsNew == false,
                     "\(name): a folder's group says New folder when its folder is new; Needs a look is not a folder")
        suite.expect(FilerInboxLook.showsDestination(fixtureRow(destEdited: true), mode: .folder), "\(name): a folder chosen by hand is shown even By folder")
        suite.expect(FilerInboxLook.showsDestination(fixtureRow(), mode: .certainty) && FilerInboxLook.showsDestination(fixtureRow(), mode: .all), "\(name): the other two modes always show it")
        suite.expect(!FilerInboxLook.showsDestination(fixtureRow(destination: ""), mode: .all), "\(name): nothing proposed, nothing shown")
        // The line under the name.
        suite.expect(FilerInboxLook.detail(fixtureRow()) == "A scanned form.", "\(name): the description comes first")
        suite.expect(FilerInboxLook.detail(fixtureRow(description: "", certainty: .unread, bucket: .notRead, why: "Password protected. It was not read, so nothing is proposed.")) == "Password protected. It was not read, so nothing is proposed.",
                     "\(name): a file that was not read says why, in Filer's words")
        suite.expect(FilerInboxLook.detail(fixtureRow(description: "", onlyName: true)) == "Only its name and type were used.", "\(name): a file read by name alone says so")
        suite.expect(FilerInboxLook.detail(fixtureRow(description: "")) == nil, "\(name): no made-up line when there is nothing to say")
        // "What's in it" in the inspector: the reason a file was not read belongs under Why here, not here.
        suite.expect(FilerInboxLook.contents(fixtureRow()) == "A scanned form.", "\(name): the inspector shows the description")
        suite.expect(FilerInboxLook.contents(fixtureRow(description: "", certainty: .unread, bucket: .notRead)) == "Filer has no description of this file.", "\(name): a file not read has none")
        suite.expect(FilerInboxLook.contents(fixtureRow(description: "", onlyName: true)) == "Only its name and type were used.", "\(name): a file read by name says so there too")
        // The rule line.
        suite.expect(FilerInboxLook.ruleLine(fixtureRow()) == "Finance documents go in Documents/Finance.", "\(name): a row shows the rule that decided it")
        suite.expect(FilerInboxLook.ruleLine(fixtureRow(problem: "Filer picked a folder that is not in your list.")) == nil, "\(name): a row with a problem says the problem instead")
        suite.expect(FilerInboxLook.ruleLine(fixtureRow(rule: "")) == nil, "\(name): no rule, no empty line")
        // The inspector.
        suite.expect(FilerInboxLook.shownName(fixtureRow()) == "2025 Fidelity 1099-DIV.pdf" && FilerInboxLook.shownName(fixtureRow(newName: nil)) == "Scan_0047.pdf", "\(name): the name field holds the new name, or the file's own")
        suite.expect(FilerInboxLook.wasLine(fixtureRow()) == "Was Scan_0047.pdf" && FilerInboxLook.wasLine(fixtureRow(newName: nil)) == "Keeps its name", "\(name): the line under the name")
        suite.expect(FilerInboxLook.originLine(fixtureRow()) == "2.1 MB · Downloads, today", "\(name): size, source and day (\(FilerInboxLook.originLine(fixtureRow())))")
        suite.expect(FilerInboxLook.handEdit(fixtureRow()) == nil, "\(name): an untouched row has no hand-edit mark")
        suite.expect(FilerInboxLook.handEdit(fixtureRow(nameEdited: true)) == "You changed the name. Re-checks keep it.", "\(name): a renamed row says so")
        suite.expect(FilerInboxLook.handEdit(fixtureRow(destEdited: true)) == "You chose the folder. Re-checks keep it.", "\(name): a re-foldered row says so")
        suite.expect(FilerInboxLook.handEdit(fixtureRow(nameEdited: true, destEdited: true)) == "You changed the name and folder. Re-checks keep them.", "\(name): both are named")
        suite.expect(FilerInboxLook.isPicture(ext: "PNG") && FilerInboxLook.isPicture(ext: "HEIC") && !FilerInboxLook.isPicture(ext: "PDF") && !FilerInboxLook.isPicture(ext: ""), "\(name): pictures get the picture tile")
        // Large counts read as the sidebar's count reads.
        suite.expect(FilerInboxLayout.plural(5_000) == "5,000 files" && FilerInboxLayout.plural(1) == "1 file", "\(name): counts carry their separator (\(FilerInboxLayout.plural(5_000)))")
        // The layouts that change with the window, hardcoded on purpose.
        suite.expect(FilerWindowRules.inspectorIsOverlay(windowWidth: 1_079) && !FilerWindowRules.inspectorIsOverlay(windowWidth: 1_080), "\(name): the inspector is a column from 1,080 wide")
        suite.expect(FilerWindowRules.rulesPaneHidden(windowWidth: 1_059) && !FilerWindowRules.rulesPaneHidden(windowWidth: 1_060), "\(name): Rules keeps its pane from 1,060 wide")
        suite.expect(FilerDevTimingPath.path(environment: [FilerDevTimingPath.environmentKey: "/tmp/t.jsonl"], isDeveloperBuild: true) == "/tmp/t.jsonl", "\(name): a developer build times when asked")
        suite.expect(FilerDevTimingPath.path(environment: [FilerDevTimingPath.environmentKey: "/tmp/t.jsonl"], isDeveloperBuild: false) == nil, "\(name): a release build never does")
        suite.expect(FilerDevTimingPath.path(environment: [FilerDevTimingPath.environmentKey: "relative.jsonl"], isDeveloperBuild: true) == nil, "\(name): only an absolute path")
    }

    // MARK: acceptance 4: relaunch

    /// One open proposal per name, as the organizer saves them: a file rule for the invoices and the tax paper, "no rule fits" for the notes.
    private static func propose(_ e: Env, names: [String]) {
        for n in names {
            guard let row = e.store.row(path: e.files.appendingPathComponent(n).path) else { continue }
            let note = n.hasSuffix(".txt")
            let tax = n.contains("tax")
            let dir = fakeHome + (tax ? "/Documents/Finance/Taxes" : "/Documents/Finance/Invoices")
            _ = try? e.store.saveProposal(FilerProposalInput(fileID: row.id, bucket: note ? .look : .file, outcome: note ? "no_rule" : "rule", certainty: note ? .unsure : .sure,
                                                           ruleID: note ? nil : (tax ? "r_tax" : "r_inv"), ruleText: note ? nil : "Fixture rule.", newName: nil, destKey: nil,
                                                           destDir: note ? nil : dir, newFolder: false, why: note ? "Nothing covers a note." : "It matches.", rulesetHash: "h1",
                                                           forHash: FilerExtractor.hash(size: row.size, modified: row.modified), problem: nil))
        }
    }

    private static func relaunch(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testInboxSurvivesRelaunch"
        guard let e = env("relaunch") else { suite.expect(false, "\(name): the store must open"); return }
        defer { cleanup(e) }
        let names = ["a-invoice.pdf", "b-invoice.pdf", "c-invoice.pdf", "d-tax.pdf", "e-note.txt", "f-note.txt"]
        for n in names { described(e, name: n, description: "A document called \(n).") }
        propose(e, names: names)
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: fakeHome)
        model.reload()
        suite.expect(model.total == 6, "\(name): six proposals (\(model.total) rows)")
        // Hand edits.
        let invoice = model.row(id: e.store.openProposals().first { $0.fileName == "a-invoice.pdf" }?.id ?? 0)
        let tax = model.row(id: e.store.openProposals().first { $0.fileName == "d-tax.pdf" }?.id ?? 0)
        suite.expect(invoice != nil && tax != nil, "\(name): the rows to edit exist")
        suite.expect(model.rename(invoice?.id ?? 0, to: "2026-03 ACME Corp.pdf") && model.changeDestination(tax?.id ?? 0, to: "~/Documents/Home/Receipts"), "\(name): a rename and a folder change are accepted")
        suite.expect(!model.rename(invoice?.id ?? 0, to: "x.exe") && model.notice == "That name changes the file's type.", "\(name): a rename that changes the type is refused in words, and the words are about what the person typed (\(model.notice ?? "nil"))")
        suite.expect(!model.rename(invoice?.id ?? 0, to: "a/b.pdf") && model.notice == "That name cannot be used.", "\(name): so is one that cannot be a file's name (\(model.notice ?? "nil"))")
        model.clearNotice()
        suite.expect(model.notice == nil, "\(name): the reason goes when the person walks away from the edit")
        let stampBefore = e.store.openProposals().map { "\($0.fileName)|\($0.newName ?? "-")|\($0.destDir ?? "-")|\($0.bucket.rawValue)|\($0.certainty.rawValue)|\($0.why)|\($0.nameEdited)|\($0.destEdited)|\($0.rulesetHash)" }.sorted()
        // Relaunch: close everything, open the same directory again, new objects, a provider that counts.
        let directory = e.store.directory
        e.store.close()
        guard let reopened = try? FilerStore(directory: directory) else { suite.expect(false, "\(name): the store reopens"); return }
        let again = Env(dir: e.dir, store: reopened, files: e.files)
        let inbox = FilerInboxModel(store: reopened, folderNames: { ["f1": "Downloads"] }, home: fakeHome)
        inbox.reload()
        let stampAfter = reopened.openProposals().map { "\($0.fileName)|\($0.newName ?? "-")|\($0.destDir ?? "-")|\($0.bucket.rawValue)|\($0.certainty.rawValue)|\($0.why)|\($0.nameEdited)|\($0.destEdited)|\($0.rulesetHash)" }.sorted()
        suite.expect(stampBefore == stampAfter && inbox.total == 6, "\(name): every row is exactly as it was, edits included (\(inbox.total) rows)")
        let renamed = inbox.sections.flatMap(\.rowIDs).compactMap { inbox.row(id: $0) }.first { $0.file == "a-invoice.pdf" }
        let moved = inbox.sections.flatMap(\.rowIDs).compactMap { inbox.row(id: $0) }.first { $0.file == "d-tax.pdf" }
        suite.expect(renamed?.nameLabel == "2026-03 ACME Corp.pdf" && renamed?.nameEdited == true && moved?.destination == "Documents/Home/Receipts" && moved?.destEdited == true,
                     "\(name): the edited name and folder are still there, marked as hand edits")
        // A decision that was already on its way when the person edited (a late save) does not overwrite the edit either.
        if let aID = invoice?.id, let aProposal = reopened.proposal(id: aID), let tID = tax?.id, let tProposal = reopened.proposal(id: tID) {
            for late in [aProposal, tProposal] {
                _ = try? reopened.saveProposal(FilerProposalInput(fileID: late.fileID, bucket: .file, outcome: "rule", certainty: .fair, ruleID: "r_inv", ruleText: "late", newName: "late-name.pdf", destKey: "d1",
                                                                destDir: fakeHome + "/Documents/Finance/Invoices", newFolder: false, why: "A late answer.", rulesetHash: "late", forHash: late.forHash, problem: nil))
            }
            let a = reopened.proposal(id: aID), t = reopened.proposal(id: tID)
            suite.expect(a?.newName == "2026-03 ACME Corp.pdf" && a?.why == "A late answer." && t?.destDir == fakeHome + "/Documents/Home/Receipts" && t?.newName == "late-name.pdf",
                         "\(name): a late save changes the reason, and a name nobody edited, but not the name or folder the person chose (\(a?.newName ?? "nil"), \(t?.destDir ?? "nil"))")
            // put the rows back as they were for the re-check below
            _ = try? reopened.saveProposal(FilerProposalInput(fileID: aProposal.fileID, bucket: aProposal.bucket, outcome: aProposal.outcome, certainty: aProposal.certainty, ruleID: aProposal.ruleID, ruleText: aProposal.ruleText,
                                                            newName: aProposal.newName, destKey: aProposal.destKey, destDir: aProposal.destDir, newFolder: aProposal.newFolder, why: aProposal.why, rulesetHash: aProposal.rulesetHash,
                                                            forHash: aProposal.forHash, problem: nil))
            _ = try? reopened.saveProposal(FilerProposalInput(fileID: tProposal.fileID, bucket: tProposal.bucket, outcome: tProposal.outcome, certainty: tProposal.certainty, ruleID: tProposal.ruleID, ruleText: tProposal.ruleText,
                                                            newName: tProposal.newName, destKey: tProposal.destKey, destDir: tProposal.destDir, newFolder: tProposal.newFolder, why: tProposal.why, rulesetHash: tProposal.rulesetHash,
                                                            forHash: tProposal.forHash, problem: nil))
        }
        let kept = reopened.openProposals()
        suite.expect(kept.first { $0.fileName == "a-invoice.pdf" }?.newName == "2026-03 ACME Corp.pdf" && kept.first { $0.fileName == "d-tax.pdf" }?.destDir == fakeHome + "/Documents/Home/Receipts",
                     "\(name): the hand edits are still there after the late saves were put back")
        suite.expect(kept.count == 6, "\(name): no row was added or lost (\(kept.count))")
        suite.expect(Set(try! FileManager.default.contentsOfDirectory(atPath: again.files.path)) == Set(names), "\(name): no file moved or changed name")
    }

    // MARK: provider failure, rate and backlog

    // MARK: the catch-all table

    // MARK: which files get a proposal, and what the catch-alls make of the rest

    // MARK: the reason on an Archive row

    // MARK: a new folder under a folder that does not exist yet

    // MARK: one big folder must not crowd out the rest

    // MARK: the destination catalog

    // MARK: rules

    private static func ruleStorage(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testRuleStorageAndRulesState"
        suite.expect(FilerRuleEditing.inferFolder(from: "Receipts go in Documents/Home/Receipts.") == "~/Documents/Home/Receipts"
                     && FilerRuleEditing.inferFolder(from: "K&D quotes, drawings and contracts go in Documents/K&D.") == "~/Documents/K&D"
                     && FilerRuleEditing.inferFolder(from: "Software projects go in Developer.") == nil
                     && FilerRuleEditing.inferFolder(from: "Use /Users/tester/x or https://a.b/c/d or ../up/x or ~/../etc") == nil
                     && FilerRuleEditing.inferFolder(from: "Put music in ~/Music/Albums, please") == "~/Music/Albums" && FilerRuleEditing.inferFolder(from: "Projects go in ~/Developer.") == "~/Developer"
                     && FilerRuleEditing.inferFolder(from: "Screenshots go in (Pictures/Screenshots), please") == "~/Pictures/Screenshots", "\(name): a folder written into a sentence is read as ~/ only when it is plain words with a slash")
        var config = FilerConfig()
        var changes: [FilerConfig] = []
        let model = FilerRulesModel(config: config, now: { Date(timeIntervalSince1970: 1_792_000_000) }, save: { changes.append($0) })
        let invoice = model.addRule(kind: .filing, text: "  Invoices go in Documents/Finance/Invoices.  ")
        let naming = model.addRule(kind: .naming, text: "Name receipts Vendor - Date.", example: "Hetzner - 2026-10-01.pdf")
        suite.expect(invoice != nil && naming != nil && changes.count == 2 && model.state.ruleCount == 2 && model.state.onCount == 2, "\(name): two rules added and saved (\(changes.count) saves)")
        suite.expect(model.state.filing.first?.text == "Invoices go in Documents/Finance/Invoices." && model.state.filing.first?.folderChip == "Documents/Finance/Invoices" && model.state.naming.first?.example == "Hetzner - 2026-10-01.pdf",
                     "\(name): the sentence is trimmed, the folder is read from it and shows as a chip, the example is kept")
        suite.expect(changes.last?.rules.first?.folder == "~/Documents/Finance/Invoices" && changes.last?.rules.last?.folder == nil, "\(name): only a filing rule has a folder")
        let hash = model.config.rulesetHash
        suite.expect(model.setRule(id: invoice ?? "", on: false) && model.config.rulesetHash != hash && model.state.onCount == 1, "\(name): turning a rule off changes the ruleset")
        let offHash = model.config.rulesetHash
        suite.expect(model.editRule(id: invoice ?? "", text: "Something else entirely in Documents/Other.") && model.config.rulesetHash == offHash, "\(name): editing a rule that is off does not (the hash covers rules that are on)")
        suite.expect(model.setRule(id: invoice ?? "", on: true) && model.editRule(id: invoice ?? "", folder: .some("~/Documents/Elsewhere")) && model.state.filing.first?.folderChip == "Documents/Elsewhere", "\(name): the folder chip can be changed")
        suite.expect(!model.editRule(id: invoice ?? "", folder: .some("relative/folder")) && model.notice == "Filer can't use that folder: the folder must start with / or ~." || model.notice?.hasPrefix("Filer can't use that folder") == true, "\(name): a folder that is not absolute is refused in words (\(model.notice ?? "nil"))")
        suite.expect(model.addRule(kind: .filing, text: "   ") == nil && model.notice == "Write a sentence first.", "\(name): an empty sentence is refused")
        suite.expect(model.addRule(kind: .filing, text: String(repeating: "x", count: 4_001)) == nil && model.notice == "That is too long. Keep a rule to a sentence or two.", "\(name): 4,001 characters is too long")
        suite.expect(!model.editRule(id: "r_nope", text: "x") && model.notice == "That rule is not there any more.", "\(name): an unknown rule is refused")
        suite.expect(model.setInstructions("K&D means my countertop business.") && model.state.instructions == "K&D means my countertop business." && model.setInstructions("   ") && model.state.instructions == "",
                     "\(name): instructions are stored and cleared")
        suite.expect(!model.setInstructions(String(repeating: "y", count: 2_001)) && model.notice == "That is too long. Keep a rule to a sentence or two.", "\(name): instructions have a cap")
        suite.expect(!model.setNoRule(.trash) && model.notice == "Trash is set up from its own sheet, so a misread can't throw things away." && model.config.whenNothingFits.noRule == .archive,
                     "\(name): Trash cannot be chosen for No rule fits from a plain setting")
        suite.expect(model.setUnsure(.archive) && model.state.unsureChoices.map(\.chosen) == [false, true] && model.state.unsureChoices.map(\.label) == ["Stay in Inbox", "Archive folder"], "\(name): Filer is unsure: Stay in Inbox or Archive folder")
        suite.expect(model.state.noRuleChoices.map(\.label) == ["Archive", "Trash…"] && model.state.noRuleChoices.map(\.enabled) == [true, false], "\(name): No rule fits: Archive, and Trash… visible but not takeable here")
        suite.expect(model.state.archivePath == "~/Archive/" + FilerCatchAll.archiveFolderName(pattern: "MMMM yyyy", date: Date(timeIntervalSince1970: 1_792_000_000)), "\(name): the Archive line names this month's folder")
        suite.expect(model.removeRule(id: naming ?? "") && model.state.naming.isEmpty && model.state.ruleCount == 1, "\(name): a rule can be removed")
        // The cap.
        config = FilerConfig()
        for i in 0..<FilerRuleEditing.maxRules { config.rules.append(FilerRule(id: "r\(i)", kind: .filing, text: "Rule \(i).")) }
        if case .failure(let why) = FilerRuleEditing.adding(kind: .filing, text: "One more", to: config) { suite.expect(why == .tooMany, "\(name): the 101st rule is refused") } else { suite.expect(false, "\(name): the 101st rule is refused") }
        let ids = Set((0..<200).map { _ in FilerRuleEditing.newID(existing: config.rules) })
        suite.expect(ids.count == 200 && ids.allSatisfy { $0.hasPrefix("r_") && $0.count == 8 }, "\(name): ids are r_ and six characters, and distinct")
        // Fresh storage: nothing from Organizer is read; a config with no filer rules is simply empty.
        suite.expect(FilerConfig().rules.isEmpty && FilerConfig().instructions == nil, "\(name): rule storage starts fresh")
    }

    // MARK: the real-results harness

    // MARK: nothing moves

    private static func nothingMoves(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testNothingMoves"
        guard let e = env("nomove") else { suite.expect(false, "\(name): the store must open"); return }
        defer { cleanup(e) }
        for i in 1...8 { described(e, name: "n\(i).pdf", description: "Doc \(i).", content: "content \(i)") }
        func snapshot() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: e.files.path)) ?? []).sorted().map { name in
                let path = e.files.path + "/" + name
                let attrs = try? FileManager.default.attributesOfItem(atPath: path)
                return "\(name)|\(attrs?[.size] ?? 0)|\((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")"
            }
        }
        let before = snapshot()
        let sandbox = Array(Set(["/tmp", NSHomeDirectory()]))
        _ = sandbox
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: fakeHome)
        propose(e, names: (1...8).map { "n\($0).pdf" })
        model.reload()
        suite.expect(model.total == 8, "\(name): eight proposals exist")
        for section in model.sections { for id in section.rowIDs { model.toggleChecked(id) } }
        model.toggleAll(in: model.sections.first?.id ?? "")
        _ = model.rename(model.sections.first?.rowIDs.first ?? 0, to: "other.pdf")
        _ = model.changeDestination(model.sections.first?.rowIDs.first ?? 0, to: "~/Documents/Home/Receipts")
        suite.expect(snapshot() == before, "\(name): after deciding, ticking, renaming and changing folders, every file is exactly as it was (names, sizes, content)")
        suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.Trash")) ?? []).allSatisfy { !$0.hasPrefix("n") || !$0.hasSuffix(".pdf") }, "\(name): and nothing went to the Trash")
        suite.expect(((try? e.store.scalar("SELECT COUNT(*) FROM run")) ?? -1) == 0 && ((try? e.store.scalar("SELECT COUNT(*) FROM run_file")) ?? -1) == 0
                     && ((try? e.store.scalar("SELECT COUNT(*) FROM proposal WHERE state <> 'open'")) ?? -1) == 0, "\(name): no run, no moved or skipped proposal exists")
        // A tripwire on the code itself: the Slice 4 sources name no file operation. (A weak guard: it reads text. The case above is the real one.)
        let slice4 = ["FilerModelText", "FilerDestinations", "FilerCatchAll", "FilerProposalComposer", "FilerProposalStore", "FilerInbox", "FilerRules", "FilerRulesModel"]
        let forbidden = ["moveItem", "trashItem", "removeItem", "replaceItem", "copyItem", "createSymbolicLink", "createDirectory", "NSWorkspace", "Darwin.rename", "renamex_np", "unlink(", "FileHandle(forWriting"]
        var offences: [String] = []
        for file in slice4 {
            let path = "Sources/Vorssaint/Lusko/Features/Filer/\(file).swift"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { offences.append("\(file): unreadable"); continue }
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for word in forbidden where line.contains(word) { offences.append("\(file): \(word)") }
            }
        }
        suite.expect(offences.isEmpty, "\(name): none of the Slice 4 sources names a file operation (\(offences))")
    }

    // MARK: Slice 4A: Filer uses its own judgment

    // MARK: the layer's own cost

    private static func fiveThousandRows(_ suite: TestSuite) {
        let name = "LuskoFilerDecideTests.testInboxFiveThousandRows"
        guard let e = env("five") else { suite.expect(false, "\(name): the store must open"); return }
        defer { cleanup(e) }
        var facts: [FilerFileFacts] = []
        for i in 0..<5_000 {
            facts.append(FilerFileFacts(path: e.files.path + "/doc-\(i).pdf", name: "doc-\(i).pdf", ext: "pdf", size: 1_000 + Int64(i), modified: 1_700_000_000 + Double(i), fileKey: "k\(i)", dataless: false))
        }
        _ = try? e.store.upsert(facts, folderID: "f1", generation: e.store.beginScan())
        let buckets: [FilerBucket] = [.file, .file, .file, .file, .archive, .look]
        let certainties: [FilerCertainty] = [.sure, .sure, .fair, .sure, .none, .unsure]
        let folders = (0..<40).map { fakeHome + "/Documents/Folder\($0)" }
        let rows = e.store.rows(ids: Array(1...5_000))
        let loadStart = Date()
        for (index, row) in rows.enumerated() {
            let kind = index % 6
            _ = try? e.store.saveProposal(FilerProposalInput(fileID: row.id, bucket: buckets[kind], outcome: "rule", certainty: certainties[kind], ruleID: nil, ruleText: "A rule.", newName: index % 5 == 0 ? "new-\(index).pdf" : nil,
                                                           destKey: nil, destDir: kind == 4 ? fakeHome + "/Archive/October 2026" : (kind == 5 ? nil : folders[index % 40]), newFolder: false, why: "Because.", rulesetHash: "h",
                                                           forHash: "x", problem: nil))
        }
        print("inbox-layer: filling 5,000 proposals took \(String(format: "%.2f", Date().timeIntervalSince(loadStart))) s")
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: fakeHome)
        func timed(_ label: String, _ work: () -> Void) -> Double {
            let start = Date()
            work()
            let took = Date().timeIntervalSince(start)
            print("inbox-layer: \(label): \(String(format: "%.3f", took)) s")
            return took
        }
        let load = timed("load 5,000 rows and group by folder") { model.reload() }
        let toCertainty = timed("switch to By how sure") { model.setMode(.certainty) }
        let toAll = timed("switch to All files") { model.setMode(.all) }
        let back = timed("switch to By folder") { model.setMode(.folder) }
        let more = timed("Show more in one group") { if let id = model.sections.first(where: { $0.moreLabel != nil })?.id { model.showMore(id) } }
        let ticked = timed("Select all in one group") { if let id = model.sections.first(where: { $0.canApprove && $0.count > 100 })?.id { model.toggleAll(in: id) } }
        let renamed = timed("rename one row (write + reload)") { _ = model.rename(model.sections.first(where: { $0.canApprove })?.rowIDs.first ?? 0, to: "hand-edited.pdf") }
        suite.expect(model.total == 5_000 && model.needLook == 833, "\(name): 5,000 rows, 833 need a look (\(model.total), \(model.needLook))")
        suite.expect(load < 0.75 && toCertainty < 0.75 && toAll < 0.75 && back < 0.75 && more < 0.75 && ticked < 0.75 && renamed < 0.75, "\(name): no step takes 0.75 s (load \(load), modes \(toCertainty) \(toAll) \(back), more \(more), tick \(ticked), rename \(renamed))")
        model.setMode(.all)
        suite.expect(model.sections.first?.count == 5_000 && model.sections.first?.visible.count == 40, "\(name): All files holds 5,000 and draws 40 at a time")
    }
}
