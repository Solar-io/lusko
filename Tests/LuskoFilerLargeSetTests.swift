// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice M8, large sets (docs/lusko/WPN-FILER-REBUILD.md §0.9 "Large sets", acceptance 1 to 3): a set that does not fit one request goes in stages, every
// request is sized to the input setting, a stopped run carries on from its finished chunks, and a tidy reply merges folders in the rows. The replies are scripted, so
// a passing test says nothing about the model. Expected values are HARDCODED. Nothing here moves a file.

import Foundation

private final class StageProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    let behavior: @Sendable (String, LuskoAIRequest, [String]) -> LuskoJSONValue
    init(_ behavior: @escaping @Sendable (String, LuskoAIRequest, [String]) -> LuskoJSONValue) { self.behavior = behavior }
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func requests(stage: String) -> [LuskoAIRequest] { requests.filter { $0.trace.stage == stage } }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.lock(); seen.append(request); lock.unlock()
        let ids = StageProvider.ids(in: request)
        return LuskoAIResponse(text: "", json: behavior(request.trace.stage, request, ids), modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10, cachedInputTokens: 0), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }

    static func ids(in request: LuskoAIRequest) -> [String] {
        let text = request.messages.last?.text ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"<<<FILE [0-9a-f]+ id="([^"]+)">>>"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    /// What a request weighs, the way the runner counts it: its messages and its reply shape, four bytes a token.
    static func tokens(_ request: LuskoAIRequest) -> Int {
        let bytes = request.messages.reduce(0) { $0 + $1.text.utf8.count } + FilerCallRecorder.text(request.schema ?? .null).utf8.count
        return (bytes * 3 + 4) / 5
    }

    static func place(_ id: String, _ folder: String, _ name: String) -> LuskoJSONValue {
        .object(["id": .string(id), "do": "place", "place": "o1", "folder": .string(folder), "name": .string(name), "why": "scripted"])
    }
    static func files(_ rows: [LuskoJSONValue]) -> LuskoJSONValue { .object(["files": .array(rows)]) }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

enum LuskoFilerLargeSetTests {
    static let caseNames = ["testFiveThousandFilesInStages", "testAStoppedRunResumesWithoutRepeating", "testTidyMergesFoldersInTheRows", "testDesignAndTidyRepliesAreChecked", "testOneFileLargerThanTheSettingSaysSo", "testUnusableDesignReplySaysWhy", "testContextWindowSetsTheBatches"]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerLargeSetTests"
        suite.run("\(t).testFiveThousandFilesInStages") { fiveThousand(suite) }
        suite.run("\(t).testAStoppedRunResumesWithoutRepeating") { stoppedResumes(suite) }
        suite.run("\(t).testTidyMergesFoldersInTheRows") { tidyMerges(suite) }
        suite.run("\(t).testDesignAndTidyRepliesAreChecked") { repliesChecked(suite) }
        suite.run("\(t).testOneFileLargerThanTheSettingSaysSo") { oneBigRecord(suite) }
        suite.run("\(t).testUnusableDesignReplySaysWhy") { unusableDesign(suite) }
        suite.run("\(t).testContextWindowSetsTheBatches") { windowSetsBatches(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var out: URL
        var place: FilerPlace
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-large-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, out: out, place: FilerPlace(key: "o1", path: out.path))
    }

    private static func cleanup(_ env: Env) { try? FileManager.default.removeItem(at: env.dir) }

    /// `count` listed files (no disk behind them) with a stored record each.
    private static func files(_ e: Env, count: Int, recordCharacters: Int = 280, name: (Int) -> String = { "doc-\($0).txt" }) -> [FilerFileRow] {
        var facts: [FilerFileFacts] = []
        for i in 0..<count {
            facts.append(FilerFileFacts(path: e.dir.path + "/watched/" + name(i), name: name(i), ext: (name(i) as NSString).pathExtension, size: 1_000 + Int64(i), modified: 1_700_000_000 + Double(i), fileKey: "k\(i)", dataless: false))
        }
        _ = try? e.store.upsert(facts, folderID: "f1", generation: e.store.beginScan())
        let rows = e.store.rows(ids: Array(1...Int64(count)))
        for (i, row) in rows.enumerated() {
            let text = String(repeating: "Document \(i) about a thing. ", count: max(1, recordCharacters / 28))
            _ = try? e.store.saveRecord(FilerRecord(fileKey: row.fileKey, forHash: FilerExtractor.hash(size: row.size, modified: row.modified), readHash: "rh", state: "content", text: text,
                                                    date: "2026-07-22", dateFrom: "test", madeAt: 1))
        }
        return rows
    }

    private static func runner(_ e: Env, _ provider: any LuskoAIProvider, settings: FilerOrganizeSettings = FilerOrganizeSettings()) -> FilerPlanRunner {
        FilerPlanRunner(store: e.store, provider: provider, providerID: "fake", model: "fake-model", settings: settings, places: [e.place], promptText: "PROMPT {source} {output}",
                        promptID: "p_main", promptN: 1, tree: { _ in [] }, exists: { _ in false }, account: "samtest", home: "/Users/tester")
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private static func plan(_ r: FilerPlanRunner, _ rows: [FilerFileRow], existing: Int64? = nil, resume: Bool = false, cancel: @escaping @Sendable () -> Bool = { false }) -> FilerPlanResult {
        let result = Box<FilerPlanResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { result.value = await r.run(rows: rows, purpose: "folder", sourceName: "Downloads", outputName: "Out", existingRun: existing, resume: resume, isCancelled: cancel); done.signal() }
        done.wait()
        return result.value ?? .failed("no result")
    }

    /// Eight top folders, three below each, by the file's number: a tree no single request designed.
    private static func scripted(tidy: [LuskoJSONValue] = []) -> StageProvider {
        StageProvider { stage, _, ids in
            switch stage {
            case "design":
                return .object(["folders": .array((0..<8).flatMap { top in (0..<3).map { LuskoJSONValue.object(["place": "o1", "folder": .string("Top-\(top)/Sub-\($0)"), "about": "scripted"]) } })])
            case "tidy":
                return .object(["merge": .array(tidy)])
            default:
                return StageProvider.files(ids.map { id in
                    let n = Int(id) ?? 0
                    return StageProvider.place(id, "Top-\(n % 8)/Sub-\(n % 3)", "renamed-\(id).txt")
                })
            }
        }
    }

    // MARK: 7. the model's window, not only the setting, sets the batches

    /// A set of 100 files with about 500 tokens of record each (the 2026-11-25 run: 53,219 tokens in, and a 65,536 window that its reply ran out of) is
    /// not sent as one request. Every request holds its input and its reply inside the window, and each batch's reply limit follows its size.
    private static func windowSetsBatches(_ suite: TestSuite) {
        guard let e = env("window") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 100, recordCharacters: 2_000)
        let provider = scripted()
        provider.info.contextTokens = 65_536
        let result = plan(runner(e, provider), rows)
        guard case .planned(_, let planned, _) = result else { suite.expect(false, "the set is planned: \(result)"); return }
        suite.expect(planned.count == 100 && planned.allSatisfy { $0.problem == nil }, "a row for every file, none waiting (\(planned.count))")
        suite.expect(provider.requests(stage: "organize").isEmpty, "no single request held the whole set")
        let assign = provider.requests(stage: "assign")
        suite.expect(assign.count >= 2, "the assign pass took \(assign.count) batches")
        let over = provider.requests.filter { StageProvider.tokens($0) + $0.maxOutputTokens > 65_536 * 7 / 10 }
        suite.expect(over.isEmpty, "every request's input and reply fit 70% of the window (45,875): \(over.count) over, largest input \(provider.requests.map { StageProvider.tokens($0) }.max() ?? 0)")
        suite.expect(provider.requests.allSatisfy { $0.contextTokens == 65_536 }, "every request carries the window it was sized for")
        suite.expect(assign.allSatisfy { $0.maxOutputTokens <= 3_000 + 500 * $0.fileCount }, "each batch's reply limit is 3,000 plus 500 a file, not the 32,000 ceiling: \(assign.map { $0.maxOutputTokens })")
    }

    // MARK: 1. 5,000 files, every request inside the budget

    private static func fiveThousand(_ suite: TestSuite) {
        guard let e = env("five") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 5_000)
        suite.expect(rows.count == 5_000, "5,000 listed files with a record each")
        let provider = scripted(tidy: [.object(["place": "o1", "from": "Top-1/Sub-0", "to": "Top-1/Sub-1"])])
        let settings = FilerOrganizeSettings()
        let result = plan(runner(e, provider, settings: settings), rows)
        guard case .planned(let runID, let planned, _) = result else { suite.expect(false, "a plan was made: \(result)"); return }
        suite.expect(planned.count == 5_000, "a row for every file (\(planned.count))")
        suite.expect(planned.allSatisfy { $0.destination != nil || $0.problem != nil }, "and every row has a destination or a stated reason")
        suite.expect(e.store.planRows(runID: runID).count == 5_000, "all 5,000 rows are stored")
        let design = provider.requests(stage: "design"), assign = provider.requests(stage: "assign"), tidy = provider.requests(stage: "tidy")
        suite.expect(provider.requests(stage: "organize").isEmpty, "no single all-in-one request was made for a set this size")
        suite.expect(design.count >= 2 && assign.count >= 2, "design (\(design.count)) and assign (\(assign.count)) each took several requests")
        suite.expect(tidy.count == 1, "and tidy took one (\(tidy.count))")
        let biggest = provider.requests.map(StageProvider.tokens).max() ?? 0
        suite.expect(biggest <= settings.inputTokens, "every request is inside the input setting of \(settings.inputTokens): the biggest is \(biggest)")
        // Every request's reply limit is at most the ceiling, and a design or assign request's is sized to its files (a tidy reply is sized to the folders).
        suite.expect(provider.requests.allSatisfy { $0.timeout == 900 && $0.maxOutputTokens <= 32_000 && ($0.trace.stage == "tidy" || $0.trace.stage == "design" || $0.maxOutputTokens <= 3_000 + 500 * $0.fileCount) },
                     "timeout and reply limit come from the settings on every stage")
        suite.expect(design.allSatisfy { $0.maxOutputTokens == 8_000 }, "a design reply has the same 8,000 tokens whatever the files in its request: \(Set(design.map(\.maxOutputTokens)).sorted())")
        var assigned = Set<String>()
        var repeated = 0
        for request in assign { for id in StageProvider.ids(in: request) { if !assigned.insert(id).inserted { repeated += 1 } } }
        suite.expect(assigned.count == 5_000 && repeated == 0, "assign asked about each file once: \(assigned.count) files, \(repeated) repeats")
        suite.expect(provider.requests.allSatisfy { $0.trace.runID == runID }, "every request belongs to the run")
        let info = e.store.planRun(id: runID)
        suite.expect(info?.state == "done" && info?.tokensIn == 100 * provider.requests.count, "the run is done and carries the tokens of every stage: \(String(describing: info?.tokensIn))")
        // Tidy merged Top-1/Sub-0 into Top-1/Sub-1.
        suite.expect(!planned.contains { $0.folder == "Top-1/Sub-0" } && planned.filter { $0.folder == "Top-1/Sub-1" }.count > 0, "the scripted tidy merged a folder in the rows")
        suite.expect(planned.allSatisfy { $0.problem == nil }, "and no row has a problem")
        suite.expect(e.store.meta("plandesign:\(runID)") == nil, "the saved design is dropped when the run is done")
    }

    // MARK: 2. stopped, then resumed

    private static func stoppedResumes(_ suite: TestSuite) {
        guard let e = env("resume") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 1_200)
        var settings = FilerOrganizeSettings()
        settings.inputTokens = 30_000
        let first = scripted()
        let assignsSeen = Counter()
        let wrapped = StageProvider { stage, request, ids in
            if stage == "assign" { _ = assignsSeen.next() }
            return first.behavior(stage, request, ids)
        }
        // Stop after the third assign chunk, as a kill would: the check before the fourth request says stop.
        let stop: @Sendable () -> Bool = { assignsSeen.value >= 3 }
        let started = plan(runner(e, wrapped, settings: settings), rows, cancel: stop)
        guard case .failed = started else { suite.expect(false, "a stopped run does not report a plan: \(started)"); return }
        let runs = e.store.planRuns(purpose: "folder")
        guard let run = runs.first else { suite.expect(false, "the run is stored"); return }
        suite.expect(run.state == "stopped", "the run says stopped (\(run.state))")
        let finished = Set(e.store.planRows(runID: run.id).map { String($0.fileID) })
        let firstAssign = wrapped.requests(stage: "assign")
        suite.expect(firstAssign.count == 3, "three assign chunks ran before the stop (\(firstAssign.count))")
        suite.expect(finished.count == firstAssign.reduce(0) { $0 + StageProvider.ids(in: $1).count } && finished.count > 0 && finished.count < 1_200, "and exactly their rows are kept (\(finished.count) of 1,200)")
        // Carry on, as a relaunch would: a new runner, the same run.
        let second = scripted()
        let resumed = plan(runner(e, second, settings: settings), rows, existing: run.id, resume: true)
        guard case .planned(let runID, let planned, _) = resumed else { suite.expect(false, "the run finishes: \(resumed)"); return }
        suite.expect(runID == run.id && planned.count == 1_200, "the same run, now with all 1,200 rows")
        var asked = Set<String>()
        for request in second.requests(stage: "assign") { asked.formUnion(StageProvider.ids(in: request)) }
        suite.expect(asked.isDisjoint(with: finished), "no finished chunk was asked again (\(asked.intersection(finished).count) repeats)")
        suite.expect(asked.count + finished.count == 1_200, "and the rest were all asked once: \(asked.count) + \(finished.count)")
        suite.expect(second.requests(stage: "design").isEmpty, "the design was kept, not made again")
        suite.expect(e.store.planRun(id: run.id)?.state == "done", "the run is done")
    }

    // MARK: 3. tidy

    private static func plannedRow(_ id: Int64, _ folder: String, _ name: String, in place: FilerPlace) -> FilerPlanRow {
        var row = FilerPlanRow(fileID: id, fromPath: "/x/\(name)", originalName: name, doing: .place, placeKey: place.key, folder: folder, name: name)
        if case .success(let found) = FilerRelativePath.destination(place: place, folder: folder.isEmpty ? [] : folder.split(separator: "/").map(String.init), name: name) {
            row.directory = found.directory
            row.destination = found.path
        }
        row.planned = [FilerPlannedAction(kind: "file", values: ["place": place.key, "folder": folder])]
        return row
    }

    private static func tidyMerges(_ suite: TestSuite) {
        let place = FilerPlace(key: "o1", path: "/tmp/lusko-tidy-out")
        let rows = [plannedRow(1, "Trips/Paris", "a.jpg", in: place), plannedRow(2, "Trips/Paris-2026", "b.jpg", in: place), plannedRow(3, "Trips/Paris-2026/Day-1", "c.jpg", in: place),
                    plannedRow(4, "Tax", "d.pdf", in: place)]
        let merge = FilerFolderMerge(place: "o1", from: "Trips/Paris-2026", to: "Trips/Paris")
        let result = FilerTidy.apply([merge], to: rows, places: [place])
        suite.expect(result.applied == [merge], "the merge is applied")
        suite.expect(result.rows.map(\.folder) == ["Trips/Paris", "Trips/Paris", "Trips/Paris/Day-1", "Tax"], "two folders are one in the rows, a folder below keeps its tail: \(result.rows.map(\.folder))")
        suite.expect(result.rows[1].destination == "/tmp/lusko-tidy-out/Trips/Paris/b.jpg" && result.rows[2].directory == "/tmp/lusko-tidy-out/Trips/Paris/Day-1", "with the destination worked out again")
        suite.expect(result.rows[1].planned.first?.values["folder"] == "Trips/Paris", "and the row's file action says the same folder")
        suite.expect(result.rows[0] == rows[0] && result.rows[3] == rows[3], "other rows are untouched")
        // Two files with one name: the merge is skipped whole, not forced.
        let clash = [plannedRow(1, "A", "same.jpg", in: place), plannedRow(2, "B", "SAME.JPG", in: place), plannedRow(3, "B", "other.jpg", in: place)]
        let skipped = FilerTidy.apply([FilerFolderMerge(place: "o1", from: "B", to: "A")], to: clash, places: [place])
        suite.expect(skipped.applied.isEmpty && skipped.rows == clash, "a merge that would put two files on one name is skipped, nothing changes")
        // A merge that would climb out of the place, or name another place, does nothing.
        let hostile = FilerTidy.apply([FilerFolderMerge(place: "o1", from: "A", to: "../../etc"), FilerFolderMerge(place: "o9", from: "A", to: "B")], to: clash, places: [place])
        suite.expect(hostile.applied.isEmpty && hostile.rows == clash, "a merge into a folder outside the place, or in a place that is not there, does nothing")
        // A row that waits does not move with its folder.
        var waiting = rows
        waiting[1].problem = "Waits."
        waiting[1].doing = .hold
        let held = FilerTidy.apply([merge], to: waiting, places: [place])
        suite.expect(held.rows[1] == waiting[1], "a row that waits stays as it is")
        // The pack arithmetic.
        suite.expect(FilerStagePack.count(costs: [10, 10, 10, 10], from: 0, base: 5, budget: 30, cap: 0) == 2, "pack: 5 + 10 + 10 fits 30, the third does not")
        suite.expect(FilerStagePack.count(costs: [10, 10, 10, 10], from: 1, base: 5, budget: 100, cap: 2) == 2, "pack: a file cap holds")
        suite.expect(FilerStagePack.count(costs: [50], from: 0, base: 5, budget: 30, cap: 0) == 0, "pack: a first file that alone does not fit is zero")
        // Through the runner: the tidy reply is read and applied.
        guard let e = env("tidy") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let many = files(e, count: 300, recordCharacters: 2_000)
        var small = FilerOrganizeSettings()
        small.inputTokens = 20_000
        let provider = scripted(tidy: [.object(["place": "o1", "from": "Top-1/Sub-0", "to": "Top-1/Sub-1"]), .object(["place": "o1", "from": "No-Such-Folder", "to": "Top-2"])])
        guard case .planned(_, let planned, _) = plan(runner(e, provider, settings: small), many) else { suite.expect(false, "a plan"); return }
        suite.expect(provider.requests(stage: "assign").count >= 2, "this set took several assign chunks under a 20,000 token setting (\(provider.requests(stage: "assign").count))")
        // Files 1...300 were scripted into Top-(n % 8)/Sub-(n % 3): the ones for Top-1 with Sub-0 or Sub-1 end in Top-1/Sub-1.
        let intoOne = (1...300).filter { $0 % 8 == 1 && $0 % 3 != 2 }.count
        suite.expect(planned.filter { $0.folder == "Top-1/Sub-0" }.isEmpty && planned.filter { $0.folder == "Top-1/Sub-1" }.count == intoOne && intoOne == 26, "Top-1/Sub-0 is gone from the rows and its \(intoOne) files are with Top-1/Sub-1")
        suite.expect(planned.filter { $0.folder == "Top-2" }.isEmpty, "a merge from a folder the plan does not use is dropped")
        var off = small
        off.tidyFolders = false
        let provider2 = scripted(tidy: [.object(["place": "o1", "from": "Top-1/Sub-0", "to": "Top-1/Sub-1"])])
        guard case .planned(_, let untidied, _) = plan(runner(e, provider2, settings: off), many) else { suite.expect(false, "a plan without tidy"); return }
        suite.expect(provider2.requests(stage: "tidy").isEmpty && untidied.contains { $0.folder == "Top-1/Sub-0" }, "with tidy off no tidy request is made and the folders stay")
    }

    // MARK: 4. replies are checked

    private static func repliesChecked(_ suite: TestSuite) {
        let places = [FilerPlace(key: "o1", path: "/tmp/lusko-design-out")]
        let reply: LuskoJSONValue = .object(["folders": .array([
            .object(["place": "o1", "folder": "Good/Deep/Tree", "about": "fine"]),
            .object(["place": "o1", "folder": "good/deep/tree", "about": "the same folder again"]),
            .object(["place": "o1", "folder": "../../etc", "about": "climbs"]),
            .object(["place": "o1", "folder": "/etc", "about": "absolute"]),
            .object(["place": "o1", "folder": ".hidden", "about": "hidden"]),
            .object(["place": "o2", "folder": "Elsewhere", "about": "a place that is not there"]),
            .object(["place": "o1", "folder": "", "about": "no folder"]),
            .object(["place": "o1", "about": "no folder key"]),
            .string("not an object"),
        ])])
        let designed = FilerStageParse.design(reply, places: places)
        suite.expect(designed.map(\.folder) == ["Good/Deep/Tree"], "a design keeps the plain folder once and drops the rest: \(designed.map(\.folder))")
        suite.expect(FilerStageParse.design(.string("x"), places: places).isEmpty && FilerStageParse.design(nil, places: places).isEmpty, "a reply that is not a design is empty")
        let tidy: LuskoJSONValue = .object(["merge": .array([
            .object(["place": "o1", "from": "A", "to": "B"]),
            .object(["place": "o1", "from": "a", "to": "B"]),
            .object(["place": "o1", "from": "Unknown", "to": "B"]),
            .object(["place": "o1", "from": "A", "to": "../x"]),
            .object(["place": "o1", "from": "A", "to": "A"]),
            .object(["place": "o1", "from": "", "to": "B"]),
            .object(["place": "o9", "from": "A", "to": "B"]),
        ])])
        let merges = FilerStageParse.merges(tidy, places: places, known: ["o1\u{1}a"])
        suite.expect(merges.count == 2 && merges.allSatisfy { $0.from == "A" || $0.from == "a" } && merges.allSatisfy { $0.to == "B" }, "a tidy reply keeps merges from known folders into plain ones: \(merges)")
        // Through a run: a design with a hostile folder does not stop the plan, and a hostile assign still becomes a problem row.
        guard let e = env("checked") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 400, recordCharacters: 2_000)
        var small = FilerOrganizeSettings()
        small.inputTokens = 15_000
        let provider = StageProvider { stage, _, ids in
            switch stage {
            case "design": return .object(["folders": .array([.object(["place": "o1", "folder": "../../etc"]), .object(["place": "o1", "folder": "Real"])])])
            case "tidy": return .object(["merge": .array([])])
            default: return StageProvider.files(ids.map { id in Int(id)! % 50 == 0 ? StageProvider.place(id, "../../etc", "x.txt") : StageProvider.place(id, "Real", "n-\(id).txt") })
            }
        }
        guard case .planned(_, let planned, _) = plan(runner(e, provider, settings: small), rows) else { suite.expect(false, "a plan"); return }
        suite.expect(planned.count == 400, "every file has a row")
        let bad = planned.filter { $0.problem != nil }
        suite.expect(bad.count == 8 && bad.allSatisfy { $0.destination == nil && $0.doing == .hold }, "the eight hostile answers are problem rows with no destination (\(bad.count))")
        suite.expect(planned.filter { $0.problem == nil }.allSatisfy { $0.destination?.hasPrefix(e.out.path + "/Real/") == true && $0.folder == "Real" }, "and the rest stay in the place")
        suite.expect(provider.requests.filter { $0.trace.stage == "design" }.allSatisfy { StageProvider.ids(in: $0).count > 0 }, "the design stage was given files to look at")
    }

    // MARK: 6. a design reply that cannot be used says what was wrong

    /// Every design request fails the way a reply does when its JSON does not fit the schema (the provider wrapper's words); nothing else is asked.
    private final class DesignFails: LuskoAIProvider, @unchecked Sendable {
        var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
        func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
            if request.trace.stage == "design" { throw LuskoAIError.badOutput("$.folders must be array") }
            return LuskoAIResponse(text: "", json: StageProvider.files([]), modelUsed: "fake-model", usage: nil, elapsed: 0.1)
        }
        func test() async -> Result<String, LuskoAIError> { .success("ok") }
        func listModels() async throws -> [String] { [] }
    }

    private static func unusableDesign(_ suite: TestSuite) {
        guard let e = env("design") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 200)
        var small = FilerOrganizeSettings()
        small.inputTokens = 4_000
        let result = plan(runner(e, DesignFails(), settings: small), rows)
        guard case .failed(let why) = result else { suite.expect(false, "an unusable design reply stops the run: \(result)"); return }
        suite.expect(why.contains("folder design reply") && why.contains("did not match the expected shape: $.folders must be array"), "the message names the reply and what was wrong: \(why)")
    }

    // MARK: 5. a record bigger than the setting

    private static func oneBigRecord(_ suite: TestSuite) {
        guard let e = env("big") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = files(e, count: 60, recordCharacters: 400)
        // File 30 has a record far larger than the setting.
        let big = rows[30]
        _ = try? e.store.saveRecord(FilerRecord(fileKey: big.fileKey, forHash: FilerExtractor.hash(size: big.size, modified: big.modified), readHash: "rh2", state: "content",
                                                text: String(repeating: "enormous ", count: 6_000), madeAt: 5))
        var small = FilerOrganizeSettings()
        small.inputTokens = 6_000
        let provider = scripted()
        guard case .planned(_, let planned, _) = plan(runner(e, provider, settings: small), rows) else { suite.expect(false, "a plan"); return }
        suite.expect(planned.count == 60, "every file has a row")
        let held = planned.filter { $0.fileID == big.id }.first
        suite.expect(held?.doing == .hold && held?.problem == "This file's record is larger than a request has room for (6000 tokens in a 32768-token window), so it was not sent.", "the big file waits, with the reason: \(String(describing: held?.problem))")
        suite.expect(planned.filter { $0.problem == nil }.count == 59, "the other 59 are placed")
        suite.expect(provider.requests.allSatisfy { StageProvider.tokens($0) <= 6_000 }, "no request went over the setting")
        suite.expect(!provider.requests.contains { $0.messages.last?.text.contains(String(repeating: "enormous ", count: 40)) == true }, "and the big record was not sent, cut or whole")
        suite.expect(provider.requests(stage: "design").contains { $0.messages.last?.text.contains(String(repeating: "enormous ", count: 10)) == true }, "though its short digest was in the design request")
    }
}
