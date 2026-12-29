// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slices M1 and M4 (docs/lusko/WPN-FILER-REBUILD.md §0.4, §0.8): the logic behind the Prompt page and Workbench. Called from LuskoFilerTests.run. Expected
// values are HARDCODED, replies are scripted, and a passing test says nothing about the model. These prove mechanisms: nothing changes on disk, a request is
// kept byte for byte, a rerun that only reorganizes makes one request, a comparison counts what a fixture says it should, a template gives back the same plan.

import CryptoKit
import Foundation

/// Answers both passes the way a model would, and goes through the real gate, so the recorder sees what it sees in the app.
private final class ScriptedBench: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    private var replies: [String] = []
    /// The folder every file is given in the organize reply, by file name. A name not here goes to "Other".
    var folders: [String: String] = [:]
    var names: [String: String] = [:]
    var why = "It fits there."
    /// Asked before each read: true cancels from then on.
    var onRead: (@Sendable (Int) -> Void)?

    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    var sentReplies: [String] { lock.lock(); defer { lock.unlock() }; return replies }
    func count(_ stage: String) -> Int { requests.filter { $0.trace.stage == stage }.count }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let reads = requests.filter { $0.trace.stage == "read" }.count
        if request.trace.stage == "read" { onRead?(reads) }
        let value: LuskoJSONValue
        if request.trace.stage == "read" {
            value = .object(["records": .array(request.trace.fileIDs.map { .object(["id": .string($0), "record": .string("Read as \(ReplyStamp.stamp(request)) for \($0)"), "date": "2026-07-22", "dateFrom": "the document"]) })])
        } else {
            let text = request.messages.last?.text ?? ""
            var entries: [LuskoJSONValue] = []
            for id in request.trace.fileIDs {
                let name = ReplyStamp.name(of: id, in: text)
                entries.append(.object(["id": .string(id), "do": "place", "place": "o1", "folder": .string(folders[name] ?? "Other"), "name": .string(names[name] ?? name), "why": .string(why)]))
            }
            value = .object(["files": .array(entries), "notes": .object(["summary": "A summary.", "attention": .array([.string("Look at this.")])])])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reply = String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
        lock.lock(); seen.append(request); replies.append(reply); lock.unlock()
        return LuskoAIResponse(text: reply, json: nil, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: request.trace.stage == "read" ? 100 : 900, outputTokens: 20, cachedInputTokens: 5), elapsed: 0.25)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

private enum ReplyStamp {
    /// Which reading prompt made a record, read off the request.
    static func stamp(_ request: LuskoAIRequest) -> String {
        let text = request.messages.last?.text ?? ""
        return text.contains("READING-B") ? "B" : "A"
    }

    static func name(of id: String, in text: String) -> String {
        guard let from = text.range(of: "id=\"\(id)\">>>"), let start = text.range(of: "name: \"", range: from.upperBound..<text.endIndex), let end = text.range(of: "\"", range: start.upperBound..<text.endIndex) else { return "" }
        return String(text[start.upperBound..<end.lowerBound])
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoFilerWorkbenchTests {
    static let caseNames = [
        "testWorkbenchChangesNothingOnDisk", "testEveryCallIsKeptByteForByte", "testOrganizeEditMakesOneRequest", "testRecordsMatchTheReadSettings", "testCompareCounts",
        "testTemplateGivesTheSamePlan", "testBenchFilesStayOutOfLibrary", "testLastTwentyRunsAreKept", "testStopKeepsWhatIsDone", "testTreeCountsAreTheRows", "testEstimateAndConfirm",
        "testNumbersStayInsideTheirCeilings", "testHeadlines", "testWordDiff", "testUnsavedDraft", "testDefaultsAreSeededOnce", "testWorkbenchHoldsNoMover", "testAStuckFolderIsNamedAndNothingIsSent",
        "testNamesAndDatesOnlyMakesNoReadRequest", "testDatesAreWrittenUnambiguously", "testNamesAndDatesOnlyTravelsWithTheTemplate",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerWorkbenchTests"
        suite.run("\(t).testWorkbenchChangesNothingOnDisk") { nothingChanges(suite) }
        suite.run("\(t).testEveryCallIsKeptByteForByte") { exactCalls(suite) }
        suite.run("\(t).testOrganizeEditMakesOneRequest") { oneRequest(suite) }
        suite.run("\(t).testRecordsMatchTheReadSettings") { rightRecords(suite) }
        suite.run("\(t).testCompareCounts") { compareCounts(suite) }
        suite.run("\(t).testTemplateGivesTheSamePlan") { templates(suite) }
        suite.run("\(t).testBenchFilesStayOutOfLibrary") { stayOut(suite) }
        suite.run("\(t).testLastTwentyRunsAreKept") { retention(suite) }
        suite.run("\(t).testStopKeepsWhatIsDone") { stopKeeps(suite) }
        suite.run("\(t).testTreeCountsAreTheRows") { tree(suite) }
        suite.run("\(t).testEstimateAndConfirm") { estimate(suite) }
        suite.run("\(t).testNumbersStayInsideTheirCeilings") { numbers(suite) }
        suite.run("\(t).testHeadlines") { headlines(suite) }
        suite.run("\(t).testWordDiff") { wordDiff(suite) }
        suite.run("\(t).testUnsavedDraft") { draft(suite) }
        suite.run("\(t).testDefaultsAreSeededOnce") { seeded(suite) }
        suite.run("\(t).testWorkbenchHoldsNoMover") { noMover(suite) }
        suite.run("\(t).testAStuckFolderIsNamedAndNothingIsSent") { stuckFolder(suite) }
        suite.run("\(t).testNamesAndDatesOnlyMakesNoReadRequest") { namesOnlyRun(suite) }
        suite.run("\(t).testDatesAreWrittenUnambiguously") { datesInTheBlock(suite) }
        suite.run("\(t).testNamesAndDatesOnlyTravelsWithTheTemplate") { namesOnlyTemplate(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var source: URL
        var output: URL
        var recorder: FilerCallRecorder
        var bench: FilerWorkbench
        var inner: ScriptedBench
        var providers: FilerWorkbenchProviders
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-bench-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let source = dir.appendingPathComponent("Everything", isDirectory: true), output = dir.appendingPathComponent("Sorted", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        let recorder = FilerCallRecorder(store: store, picturesDirectory: dir.appendingPathComponent("calls", isDirectory: true))
        let inner = ScriptedBench()
        var config = LuskoAIProviderConfig(id: "fake", kind: .openAICompatible, baseURL: "http://localhost:1/v1", models: ["text": "fake-model"])
        config.recordConsent()
        let gated = LuskoAIGatedProvider(inner: inner, config: config, privacy: LuskoAIPrivacy(), keys: LuskoInMemoryAIKeyStore(), log: nil, enforced: true, recorder: recorder)
        let bench = FilerWorkbench(store: store, recorder: recorder, home: dir.path, account: "samtest")
        return Env(dir: dir, store: store, source: source, output: output, recorder: recorder, bench: bench, inner: inner, providers: FilerWorkbenchProviders(read: gated, organize: gated, picturesAllowed: false))
    }

    private static func cleanup(_ e: Env) { try? FileManager.default.removeItem(at: e.dir) }

    private static func setup(_ e: Env) -> FilerWorkbenchSetup {
        var made = FilerWorkbenchSetup()
        made.folder = e.source.path
        made.output = e.output.path
        made.organizing = "ORGANIZE {source} into {output}"
        made.reading = "READING-A"
        made.providerID = "fake"
        made.readModel = "fake-model"
        made.pictureModel = "fake-model"
        made.organizeModel = "fake-model"
        made.read.concurrent = 1
        return made
    }

    @discardableResult
    private static func write(_ e: Env, _ name: String, _ content: String = "some words") -> URL {
        let url = e.source.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func run(_ e: Env, _ made: FilerWorkbenchSetup, rules: [FilerRule] = [], isCancelled: @escaping @Sendable () -> Bool = { false }) -> FilerWorkbenchResult {
        let box = Box<FilerWorkbenchResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        let files = e.bench.files(of: made)
        Task { box.value = await e.bench.run(made, files: files, providers: e.providers, rules: rules, isCancelled: isCancelled); done.signal() }
        done.wait()
        return box.value ?? FilerWorkbenchResult(runID: 0, state: .failed, reason: "no result")
    }

    private static func snapshot(_ root: URL) -> [String] {
        var entries: [String] = []
        let manager = FileManager.default
        if let walker = manager.enumerator(at: root, includingPropertiesForKeys: nil, options: []) {
            for case let url as URL in walker {
                let attributes = (try? manager.attributesOfItem(atPath: url.path)) ?? [:]
                let isDirectory = (attributes[.type] as? FileAttributeType) == .typeDirectory
                var digest = ""
                if !isDirectory, let data = try? Data(contentsOf: url) { digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
                entries.append("\(url.path.dropFirst(root.path.count))|\(isDirectory ? "d" : "f")|\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(digest)")
            }
        }
        return entries.sorted()
    }

    // MARK: M4 acceptance 1

    private static func nothingChanges(_ suite: TestSuite) {
        guard let e = env("nothing") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        write(e, "a.txt", "alpha")
        write(e, "deep/down/b.txt", "bravo")
        write(e, "c.txt", "charlie")
        e.inner.folders = ["a.txt": "New/Deep/Tree", "b.txt": "New/Other", "c.txt": "New"]
        e.inner.names = ["a.txt": "2026-07-22_Alpha.txt"]
        let before = (source: snapshot(e.source), output: snapshot(e.output))
        suite.expect(before.source.count == 5 && before.output.isEmpty, "the fixture is three files in two folders and an empty output (got \(before.source.count), \(before.output.count))")
        let result = run(e, setup(e))
        suite.expect(result.state == .done && result.rows.count == 3, "the run made a plan for every file (\(result.state), \(result.rows.count) rows, \(result.reason))")
        suite.expect(result.rows.filter { $0.problem == nil && $0.doing == .place }.count == 3, "every row is placed")
        suite.expect(result.rows.first { $0.originalName == "a.txt" }?.folder == "New/Deep/Tree" && result.rows.first { $0.originalName == "a.txt" }?.name == "2026-07-22_Alpha.txt", "the plan is what the reply said")
        suite.expect(snapshot(e.source) == before.source, "every file in scope is unchanged: same entries, times and SHA-256")
        suite.expect(snapshot(e.output) == before.output, "the output place has no new entry, not even the proposed tree")
        suite.expect(FileManager.default.contentsOfDirectory(atPathOrEmpty: e.output.path).isEmpty, "the output is still empty")
    }

    // MARK: M4 acceptance 2

    private static func exactCalls(_ suite: TestSuite) {
        guard let e = env("exact") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        write(e, "a.txt", "alpha words")
        write(e, "b.txt", "bravo words")
        let result = run(e, setup(e))
        let calls = e.store.calls(runID: result.runID)
        suite.expect(calls.count == 3, "two reads and one organize were kept against the run (got \(calls.count))")
        suite.expect(calls.count == e.inner.requests.count, "every request the provider saw was kept (\(e.inner.requests.count))")
        guard calls.count == 3, e.inner.requests.count == 3 else { return }
        for (index, sent) in e.inner.requests.enumerated() {
            let shown = FilerCallView(request: calls[index].request)
            suite.expect(shown.messages.map(\.text) == sent.messages.map(\.text), "call \(index): the messages on screen are the bytes that were sent")
            suite.expect(calls[index].reply == e.inner.sentReplies[index], "call \(index): the reply is the bytes that came back")
            suite.expect(calls[index].tokensCached == 5 && calls[index].tokensOut == 20, "call \(index): tokens are kept")
            suite.expect(calls[index].elapsed >= 0, "call \(index): time is kept")
        }
        suite.expect(calls.map(\.stage) == ["read", "read", "organize"], "the stages are in order: \(calls.map(\.stage))")
        let shownAll = FilerCallView(request: calls[2].request).shown
        suite.expect(e.store.calls(runID: result.runID, texts: false).allSatisfy { $0.request.isEmpty && $0.reply.isEmpty } && e.store.call(id: calls[2].id) == calls[2], "a list carries no text, and one call carries all of it")
        suite.expect(shownAll.hasPrefix("SYSTEM\n\n") && shownAll.contains("\n\nUSER\n\n") && shownAll.contains("REPLY SHAPE"), "the request shows every part of what was sent")
        let row = e.store.row(path: e.source.appendingPathComponent("a.txt").path)
        let forFile = e.store.calls(fileID: row?.id ?? -1)
        suite.expect(forFile.map(\.stage) == ["organize", "read"], "a file finds its own read and the organize call, and not the other file's read: \(forFile.map(\.stage))")
        let totals = FilerPassTotals.all(calls)
        suite.expect(totals.map(\.stage) == ["read", "organize"] && totals[0].requests == 2 && totals[0].tokensIn == 200 && totals[1].tokensIn == 900, "totals are by pass: \(totals)")
        let info = e.store.planRun(id: result.runID)
        suite.expect(info?.tokensIn == 1_100 && info?.tokensOut == 60 && info?.state == "done" && info?.purpose == "workbench", "the run's own totals cover both passes (\(info?.tokensIn ?? -1))")
        suite.expect(FilerWorkbenchSetup.from(snapshot: e.store.planSnapshot(id: result.runID) ?? "") == setup(e), "the run keeps what it was set up with")
    }

    // MARK: M4 acceptance 3

    private static func oneRequest(_ suite: TestSuite) {
        guard let e = env("one") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        for index in 0..<4 { write(e, "f\(index).txt", "file number \(index)") }
        var made = setup(e)
        _ = run(e, made)
        suite.expect(e.inner.count("read") == 4 && e.inner.count("organize") == 1, "the first run reads four files and organizes once (\(e.inner.count("read")), \(e.inner.count("organize")))")
        made.organizing = "A DIFFERENT ORGANIZING PROMPT {output}"
        let second = run(e, made)
        suite.expect(second.state == .done, "the second run finished")
        suite.expect(e.inner.count("read") == 4, "a change to the organizing prompt alone reads nothing again (\(e.inner.count("read")))")
        suite.expect(e.inner.count("organize") == 2, "and makes one request")
        suite.expect(e.store.calls(runID: second.runID).count == 1, "one call is kept for that run")
        made.reading = "READING-B"
        _ = run(e, made)
        suite.expect(e.inner.count("read") == 8, "a change to the reading prompt reads every file again (\(e.inner.count("read")))")
    }

    /// A → B → A. Going back to a reading prompt reuses its records, so "the newest record" would be the wrong one.
    private static func rightRecords(_ suite: TestSuite) {
        guard let e = env("records") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        write(e, "a.txt", "alpha")
        var made = setup(e)
        _ = run(e, made)
        made.reading = "READING-B"
        let onB = run(e, made)
        suite.expect(onB.rows.first?.summary.hasPrefix("Read as B") == true, "the second run is planned from B's record: \(onB.rows.first?.summary ?? "")")
        made.reading = "READING-A"
        let reads = e.inner.count("read")
        let backOnA = run(e, made)
        suite.expect(e.inner.count("read") == reads, "going back reuses A's record")
        suite.expect(backOnA.rows.first?.summary.hasPrefix("Read as A") == true, "and the plan is made from A's record, not the newest one: \(backOnA.rows.first?.summary ?? "")")
    }

    // MARK: M4 acceptance 4

    private static func info(_ id: Int64, in tokens: Int, out: Int, _ seconds: Double) -> FilerPlanRunInfo {
        FilerPlanRunInfo(id: id, purpose: "workbench", templateID: "", promptID: "", promptN: nil, planHash: "", provider: "", model: "", state: "done", fileCount: "", notes: FilerPlanNotes(), tree: [],
                         tokensIn: tokens, tokensOut: out, tokensCached: 0, elapsed: seconds, createdAt: 0, finishedAt: nil)
    }

    private static func planned(_ id: Int64, _ key: String, _ name: String, folder: String, new: String, why: String = "same", doing: FilerPlanRow.Doing = .place, problem: String? = nil) -> FilerPlanRow {
        FilerPlanRow(fileID: id, fileKey: key, fromPath: "/src/\(name)", originalName: name, doing: doing, placeKey: "o1", folder: folder, name: new, why: why, problem: problem)
    }

    private static func compareCounts(_ suite: TestSuite) {
        let before = [
            planned(1, "k1", "a.txt", folder: "Finance/2025", new: "a.txt"),                     // moved
            planned(2, "k2", "b.txt", folder: "Finance", new: "b.txt"),                          // renamed
            planned(3, "k3", "c.txt", folder: "Finance", new: "c.txt"),                          // moved and renamed
            planned(4, "k4", "d.txt", folder: "Manuals", new: "d.txt", why: "old reason"),       // reason only
            planned(5, "k5", "e.txt", folder: "Manuals", new: "e.txt"),                          // unchanged
            planned(6, "k6", "f.txt", folder: "Trips/Utah", new: "f.txt"),                       // now waits
            planned(7, "k7", "gone.txt", folder: "Old", new: "gone.txt"),                        // missing from the later run
        ]
        let after = [
            planned(1, "k1", "a.txt", folder: "Finance/2026", new: "a.txt"),
            planned(2, "k2", "b.txt", folder: "Finance", new: "2026 b.txt"),
            planned(3, "k3", "c.txt", folder: "Taxes", new: "2026 c.txt"),
            planned(4, "k4", "d.txt", folder: "Manuals", new: "d.txt", why: "new reason"),
            planned(5, "k5", "e.txt", folder: "Manuals", new: "e.txt"),
            planned(6, "k6", "f.txt", folder: "", new: "f.txt", doing: .hold),
            planned(8, "k8", "h.txt", folder: "Manuals", new: "h.txt"),                          // new in the later run
        ]
        let compare = FilerRunCompare.make(before: before, after: after, beforeRun: info(13, in: 47_000, out: 9_000, 120), afterRun: info(14, in: 48_204, out: 8_900, 117))
        suite.expect(compare.moved == 3, "moved: a, c and the one that now waits (got \(compare.moved))")
        suite.expect(compare.renamed == 2, "renamed: b and c (got \(compare.renamed))")
        suite.expect(compare.reasonChanged == 1, "a new reason with the same place: d (got \(compare.reasonChanged))")
        suite.expect(compare.unchanged == 1, "unchanged: e (got \(compare.unchanged))")
        suite.expect(compare.added == 1 && compare.removed == 1, "one new file and one left out (\(compare.added), \(compare.removed))")
        suite.expect(compare.newFolders == ["Finance/2026", "Taxes"], "new folders: \(compare.newFolders)")
        suite.expect(compare.missingFolders == ["Finance/2025", "Old", "Trips", "Trips/Utah"], "folders gone, every level: \(compare.missingFolders)")
        suite.expect(compare.changedFiles == 6, "six files differ, each once (got \(compare.changedFiles))")
        suite.expect(compare.items.first { $0.name == "c.txt" }?.changes == [.moved, .renamed], "a file can be moved and renamed")
        suite.expect(compare.items.first { $0.name == "f.txt" }?.after == "Waits for you", "a row with no destination says so")
        suite.expect(compare.items.first { $0.name == "a.txt" }?.before == "Finance/2025/a.txt", "before is the old folder and name")
        suite.expect(compare.tokensIn == (47_000, 48_204) || (compare.tokensIn.before == 47_000 && compare.tokensIn.after == 48_204), "tokens in, both runs")
        suite.expect(FilerBenchLook.delta(47_000, 48_204) == "48,204 (+1,204)" && FilerBenchLook.delta(9_000, 8_900) == "8,900 (-100)" && FilerBenchLook.delta(5, 5) == "5", "a number with its change")
        suite.expect(FilerBenchLook.changes(compare) == "Since run 13: 3 moved, 2 renamed, 1 with a new reason, 1 new.", "the line under the headline: \(FilerBenchLook.changes(compare) ?? "")")
        let same = FilerRunCompare.make(before: before, after: before, beforeRun: info(13, in: 1, out: 1, 1), afterRun: info(14, in: 1, out: 1, 1))
        suite.expect(same.changedFiles == 0 && same.unchanged == 7 && same.newFolders.isEmpty && FilerBenchLook.changes(same) == "Same plan as run 13.", "two equal runs differ in nothing")
    }

    // MARK: M4 acceptance 5

    private static func templates(_ suite: TestSuite) {
        guard let e = env("template") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        var made = setup(e)
        made.organizeModel = "opus"
        made.readModel = "haiku"
        made.read = made.read.applying(preset: "full")
        made.read.videoFrames = 13
        made.read.webTools = false
        made.organize.inputTokens = 250_000
        made.promptVersion = 3
        let rules = [FilerRule(id: "r1", kind: .filing, text: "Receipts go with the job."), FilerRule(id: "r2", kind: .naming, text: "Dates first.", on: false)]
        let before = made.planHash(allRules: rules, picturesAllowed: true, home: e.dir.path)
        let template = made.template(id: "t_x", name: "Tuned")
        suite.expect(template.places == [FilerTemplate.Place(id: "o1", path: e.output.path)] && template.apply == "copy" && template.mapping, "a template keeps its place, and copies by default")

        // Through config.json's strict decoder, as a saved template really travels.
        var config = FilerConfig()
        config.templates = [template]
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(config), let decoded = try? JSONDecoder().decode(FilerConfig.self, from: data), let loaded = decoded.templates.first else { suite.expect(false, "the template survives config.json"); return }
        suite.expect(loaded == template, "the template reads back equal")
        var blank = FilerWorkbenchSetup()
        blank.folder = "/somewhere/else"
        blank.providerID = "other"
        let back = blank.loading(loaded, organizing: made.organizing, reading: made.reading, version: 3)
        suite.expect(back.planHash(allRules: rules, picturesAllowed: true, home: e.dir.path) == before, "loading it gives the same plan_hash")
        suite.expect(back.folder == "/somewhere/else", "a template does not carry a source")
        var changed = back
        changed.organize.inputTokens += 1
        suite.expect(changed.planHash(allRules: rules, picturesAllowed: true, home: e.dir.path) != before, "and the hash can tell: one number changes it")
        var reading = back
        reading.read.textBytes += 1
        suite.expect(reading.planHash(allRules: rules, picturesAllowed: true, home: e.dir.path) != before, "read settings are part of it")

        let bad = #"{"id":"t","name":"n","prompt":{"id":"p"},"sneaky":1}"#
        suite.expect((try? JSONDecoder().decode(FilerTemplate.self, from: Data(bad.utf8))) == nil, "an unknown key in a template is an error, as in the rest of config.json")
        let badApply = #"{"id":"t","name":"n","prompt":{"id":"p"},"apply":"delete"}"#
        suite.expect((try? JSONDecoder().decode(FilerTemplate.self, from: Data(badApply.utf8))) == nil, "apply can only be copy or move")
        let preset = #"{"preset":"light","videoFrames":5}"#
        let read = try? JSONDecoder().decode(FilerDeepReadSettings.self, from: Data(preset.utf8))
        suite.expect(read?.textBytes == 8_192 && read?.videoFrames == 5 && read?.presetName == FilerDeepReadSettings.customPreset, "a preset fills the numbers and any number can differ")
        suite.expect(FilerDeepReadSettings().presetName == "deep" && FilerDeepReadSettings().applying(preset: "full").presetName == "full", "the presets are named back")
        suite.expect(FilerDeepReadSettings().applying(preset: "full").webTools, "a preset does not turn web tools off")
    }

    // MARK: bench files

    private static func stayOut(_ suite: TestSuite) {
        guard let e = env("library") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let url = write(e, "a.txt", "alpha words here")
        _ = run(e, setup(e))
        guard let row = e.store.row(path: url.path) else { suite.expect(false, "the row exists"); return }
        suite.expect(row.origin == "bench", "a file outside Library is a bench row (\(row.origin))")
        suite.expect(e.store.list(query: nil, limit: 100).isEmpty, "Library does not list it")
        suite.expect(e.store.list(query: "a", limit: 100).isEmpty && e.store.listRelaxed(text: "alpha words", limit: 100).isEmpty, "search does not find it")
        suite.expect(e.store.count() == 0, "Library's count does not include it")
        e.store.markRead(id: row.id, state: FilerReadState.new)
        suite.expect(e.store.readCandidates(limit: 10).isEmpty && e.store.unreadCount() == 0, "the reader's queue does not take it")
        suite.expect(e.store.count(readState: FilerReadState.new) == 0, "and it is not counted as waiting")

        // Watching the folder later brings it into Library.
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { suite.expect(false, "facts"); return }
        _ = try? e.store.upsert([facts], folderID: "f1", generation: e.store.beginScan())
        suite.expect(e.store.row(path: url.path)?.origin == "watched" && e.store.list(query: nil, limit: 100).count == 1, "a watched folder takes the row over")
        // And Workbench reading a Library file leaves it in Library.
        _ = try? e.store.upsert([facts], folderID: nil, origin: "bench", generation: e.store.currentGeneration)
        suite.expect(e.store.row(path: url.path)?.origin == "watched", "Workbench never takes a file out of Library")
    }

    // MARK: retention

    private static func retention(_ suite: TestSuite) {
        guard let e = env("keep") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        write(e, "a.txt", "alpha")
        var made = setup(e)
        var ids: [Int64] = []
        // A picture on the first run's call, to see it scrubbed with the run.
        for index in 0..<21 {
            made.organizing = "ORGANIZE \(index) {output}"
            ids.append(run(e, made).runID)
            if index == 0 {
                try? e.store.addCall(FilerCallRow(id: 0, runID: ids[0], stage: "read", fileIDs: [], provider: "", model: "", request: "", pictures: ["kept.jpg"], reply: "", tools: "[]", tokensIn: nil, tokensOut: nil, tokensCached: nil, elapsed: 0, outcome: "ok", error: "", at: 0))
                try? LuskoOrganizerSecureFile.write(Data([1, 2, 3]), to: e.dir.appendingPathComponent("calls/kept.jpg"))
            }
        }
        let kept = e.store.planRuns(purpose: "workbench", limit: 100).map(\.id)
        suite.expect(kept.count == 20, "twenty runs are kept (got \(kept.count))")
        suite.expect(kept.first == ids.last && !kept.contains(ids[0]) && kept.contains(ids[1]), "the oldest one left")
        suite.expect(e.store.calls(runID: ids[0]).isEmpty && e.store.planRows(runID: ids[0]).isEmpty, "its calls and rows left with it")
        suite.expect(!FileManager.default.fileExists(atPath: e.dir.appendingPathComponent("calls/kept.jpg").path), "and its pictures")
        suite.expect(!e.store.calls(runID: ids[1]).isEmpty, "a kept run keeps its calls")
        suite.expect(e.store.row(path: e.source.appendingPathComponent("a.txt").path) != nil, "a file a kept run names stays")
        e.bench.clearRuns()
        suite.expect(e.store.planRuns(purpose: "workbench", limit: 100).isEmpty && e.store.calls(runID: ids[1]).isEmpty, "Clear Test Runs empties them")
        suite.expect(e.store.row(path: e.source.appendingPathComponent("a.txt").path) == nil && e.store.recordCount() == 0, "and what was read from a file Library does not list")
    }

    // MARK: Stop

    private static func stopKeeps(_ suite: TestSuite) {
        guard let e = env("stop") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        for index in 0..<6 { write(e, "f\(index).txt", "file number \(index)") }
        let stop = Box(false)
        e.inner.onRead = { reads in if reads >= 2 { stop.value = true } }
        let first = run(e, setup(e), isCancelled: { stop.value })
        suite.expect(first.state == .stopped, "Stop ends the run as stopped (\(first.state))")
        suite.expect(e.inner.count("organize") == 0, "nothing was organized")
        suite.expect(first.reason.hasPrefix("Stopped after reading "), "it says how far it got: \(first.reason)")
        let info = e.store.planRun(id: first.runID)
        suite.expect(info?.state == "stopped" && info?.notes.stopped == first.reason, "the stored run says so")
        let reads = e.inner.count("read")
        suite.expect(reads < 6 && reads >= 2, "some files were read and some were not (\(reads))")
        e.inner.onRead = nil
        let second = run(e, setup(e))
        suite.expect(second.state == .done && second.rows.count == 6, "the next run finishes")
        suite.expect(e.inner.count("read") == 6, "and reads only what was left (\(e.inner.count("read")))")
    }

    // MARK: rows and the tree

    private static func tree(_ suite: TestSuite) {
        func row(_ id: Int64, _ folder: String, _ name: String, problem: String? = nil, doing: FilerPlanRow.Doing = .place) -> FilerBenchRow {
            FilerBenchRow(id: id, name: name, planned: true, doing: doing, folder: folder, newName: name, problem: problem)
        }
        let rows = [row(1, "Finance/Taxes/2025", "a.pdf"), row(2, "Finance/Taxes/2025", "b.pdf"), row(3, "Finance/Taxes", "c.pdf"), row(4, "Finance", "d.pdf"), row(5, "Manuals", "e.pdf"), row(6, "", "f.pdf"),
                    row(7, "", "g.pdf", problem: "Filer suggested a folder that climbs out of its place."), row(8, "", "h.pdf", doing: .hold)]
        let lines = FilerRunTree.lines(rows)
        func files(_ path: String, in list: [FilerRunTree.Line]) -> Int? {
            for line in list { if case .folder(let at, _, _, let count, _) = line, at == path { return count } }
            return nil
        }
        suite.expect(files("Finance", in: lines) == 4 && files("Finance/Taxes", in: lines) == 3 && files("Finance/Taxes/2025", in: lines) == 2 && files("Manuals", in: lines) == 1, "every level counts everything under it")
        let shownFiles = lines.filter { if case .file = $0 { return true }; return false }.count
        suite.expect(shownFiles == 6, "the tree holds every placed file and no waiting one (got \(shownFiles))")
        suite.expect(lines.first?.id == "d:Finance" && lines.last?.id == "f:6", "folders come first, depth first, then files at that level: \(lines.map(\.id))")
        let folded = FilerRunTree.lines(rows, folded: ["Finance/Taxes"])
        suite.expect(files("Finance/Taxes", in: folded) == 3 && files("Finance/Taxes/2025", in: folded) == nil, "a folded folder keeps its count and hides what is under it")
        suite.expect(FilerRunTree.allFolders(rows) == ["Finance", "Finance/Taxes", "Finance/Taxes/2025", "Manuals"], "Fold All names every folder")
        suite.expect(FilerBenchRow.folder(of: "/src/a/b/c.txt", root: "/src") == "a/b" && FilerBenchRow.folder(of: "/src/c.txt", root: "/src") == "" && FilerBenchRow.folder(of: "/x/y/c.txt", root: nil) == "y", "a file's place in its source")
        suite.expect(FilerWorkbench.sourceLabel(path: "/src/Everything/a/b/c.txt", root: "/src/Everything", rootName: "Everything") == "Everything/a/b", "the label sent is folder names under the source, with no path above it")
        suite.expect(FilerWorkbench.sourceLabel(path: "/src/Everything/c.txt", root: "/src/Everything", rootName: "Everything") == "Everything", "the top of the source is its name")
        suite.expect(FilerWorkbench.sourceLabel(path: "/Users/tester/Docs/c.txt", root: nil, rootName: "Chosen files") == "Docs", "a chosen file gives its folder's name, never a path")
    }

    // MARK: estimate and confirm

    private static func estimate(_ suite: TestSuite) {
        func fact(_ name: String, _ size: Int64, _ ext: String) -> FilerFileFacts { FilerFileFacts(path: "/s/\(name)", name: name, ext: ext, size: size, modified: 1, fileKey: name, dataless: false) }
        var made = FilerWorkbenchSetup()
        made.organizing = String(repeating: "x", count: 400)     // 100 tokens
        made.reading = String(repeating: "y", count: 40)         // 10 tokens
        made.read.textBytes = 4_000
        made.read.concurrent = 2
        made.read.imageSide = 1_000                              // 1,000 tokens a picture
        let files = [fact("a.txt", 2_000, "txt"), fact("b.txt", 40_000, "txt"), fact("c.jpg", 5_000_000, "jpg"), fact("d.pdf", 800, "pdf")]
        let fresh = FilerWorkbenchEstimate.make(files: files, setup: made, picturesAllowed: true, pace: .init(secondsPerRead: 10, secondsPerOrganizeFile: 45), hasRecord: { $0.name == "d.pdf" })
        suite.expect(fresh.files == 4 && fresh.reused == 1 && fresh.toRead == 3 && fresh.readRequests == 3 && fresh.organizeRequests == 1, "one file reused, three to read: \(fresh)")
        // Reading: (310 + 500) + (310 + 1000) + (310 + 1000). Organizing: 400 + 4 × (1000 + 60), at the record setting of 4,000 characters.
        suite.expect(fresh.tokensIn == 3_430 + 4_640, "input is the two passes added (got \(fresh.tokensIn))")
        // Three reads at 10 s, two at once; then one organize request of 45 s, timed on an earlier run. Not a per-file figure.
        suite.expect(fresh.seconds == 3 * 10 / 2 + 4 * 45, "time is measured reads shared between two, plus the measured organize time of each file (got \(String(describing: fresh.seconds)))")
        let unmeasured = FilerWorkbenchEstimate.make(files: files, setup: made, picturesAllowed: true, hasRecord: { $0.name == "d.pdf" })
        suite.expect(unmeasured.seconds == nil && unmeasured.line.contains("time not measured yet"), "with no timed run the time is not guessed: \(unmeasured.line)")
        let noPictures = FilerWorkbenchEstimate.make(files: files, setup: made, picturesAllowed: false, hasRecord: { _ in false })
        suite.expect(noPictures.tokensIn < fresh.tokensIn + 2_000, "without consent a picture adds no tokens")
        var batched = made
        batched.read.filesPerRequest = 3
        suite.expect(FilerWorkbenchEstimate.make(files: files, setup: batched, picturesAllowed: true, hasRecord: { _ in false }).readRequests == 2, "files per request sets the request count, rounded up")
        let reread = FilerWorkbenchEstimate.make(files: files, setup: made, picturesAllowed: true, hasRecord: { _ in true }, recordCharacters: { _ in 400 })
        suite.expect(reread.toRead == 0 && reread.readRequests == 0 && reread.tokensIn == 400 + 4 * 160, "with everything read, only the organize pass counts: \(reread.tokensIn)")
        suite.expect(reread.line.contains("All read already.") && reread.line.contains("1 request,"), "the line says it: \(reread.line)")
        suite.expect(FilerWorkbenchEstimate.make(files: [], setup: made, picturesAllowed: false, hasRecord: { _ in false }).line == "No files yet.", "an empty set says so")
        suite.expect(FilerWorkbenchEstimate.time(30) == "under a minute" && FilerWorkbenchEstimate.time(70) == "about a minute" && FilerWorkbenchEstimate.time(200) == "about 3 minutes", "time is spoken")

        var web = made
        web.read.webTools = true
        web.organize.webTools = true
        suite.expect(FilerWorkbenchCopy.web(web, provider: .openAICompatible) == "Web search and fetch are off.", "the confirmation does not claim web tools a provider lacks")
        suite.expect(FilerWorkbenchCopy.web(web, provider: .claudeCLI) == "Web search and fetch are on.", "Claude Code has them")

        // Two files took 60 s to organize, design and assign together: 30 s a file, however many requests a later run is split into.
        func call(_ stage: String, _ ids: [String], _ elapsed: Double) -> FilerCallRow {
            FilerCallRow(id: 0, runID: 1, stage: stage, fileIDs: ids, provider: "p", model: "m", request: "", pictures: [], reply: "", tools: "[]",
                         tokensIn: nil, tokensOut: nil, tokensCached: nil, elapsed: elapsed, outcome: "ok", error: "", at: 0)
        }
        let pace = FilerWorkbenchEstimate.Pace(calls: [call("design", ["1", "2"], 20), call("assign", ["1", "2"], 40)])
        let hundred = (0..<100).map { fact("m\($0).txt", 100, "txt") }
        let scaled = FilerWorkbenchEstimate.make(files: hundred, setup: made, picturesAllowed: false, pace: pace, hasRecord: { _ in true })
        suite.expect(scaled.seconds == 3_000, "100 files at the measured 30 s each (got \(String(describing: scaled.seconds)))")

        // A 1,250-file set. The estimate must not promise a time no run has measured (it said "about 52 minutes" for a run that took 45 seconds),
        // and a set too large for one request is staged, not counted as one request.
        let many = (0..<1_250).map { fact("n\($0).txt", 3_000, "txt") }
        var staged = made
        staged.organize.inputTokens = 20_000
        let big = FilerWorkbenchEstimate.make(files: many, setup: staged, picturesAllowed: false, hasRecord: { _ in true }, recordCharacters: { _ in 4_000 })
        suite.expect(big.organizeRequests > 1, "a set too large for one request is staged, not one request (\(big.organizeRequests))")
        suite.expect(!big.line.contains("minute"), "and no time is promised before a run has measured one: \(big.line)")

        let scope = FilerWorkbenchEstimate.Scope(paths: ["/a"], providerID: "p", picturesAllowed: true)
        suite.expect(reread.needsConfirm(scope: scope, confirmed: nil), "the first run of a set always confirms")
        suite.expect(!reread.needsConfirm(scope: scope, confirmed: scope), "a rerun that only reorganizes goes straight on")
        suite.expect(fresh.needsConfirm(scope: scope, confirmed: scope), "a run that reads files confirms again")
        var other = scope
        other.providerID = "q"
        suite.expect(reread.needsConfirm(scope: other, confirmed: scope), "another provider confirms again")
        other = scope
        other.picturesAllowed = false
        suite.expect(reread.needsConfirm(scope: other, confirmed: scope), "changing what pictures do confirms again")
        other = scope
        other.paths = ["/a", "/b"]
        suite.expect(reread.needsConfirm(scope: other, confirmed: scope), "other files confirm again")
    }

    // MARK: a folder that stops answering

    private static func stuckFolder(_ suite: TestSuite) {
        guard let e = env("stuck") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        try? "text".write(to: e.source.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let bench = FilerWorkbench(store: e.store, recorder: e.recorder, home: e.dir.path, account: "samtest", folderTimeout: { 0.3 })
        let stuck = DispatchSemaphore(value: 0)
        let listing = bench.listing(of: setup(e), gate: { _ = stuck.wait(timeout: .now() + 6) })
        suite.expect(listing.problem?.contains("Everything") == true && listing.files.isEmpty, "the source's name is in the reason, and no files are claimed (\(listing.problem ?? "none"))")
        stuck.signal()
        suite.expect(bench.listing(of: setup(e)).problem == nil && bench.listing(of: setup(e)).files.count == 1, "a folder that answers lists")

        // A place that stops answering ends the run with its name, before anything is sent.
        let runner = FilerPlanRunner(store: e.store, provider: e.inner, providerID: "fake", model: "fake-model", places: [FilerPlace(key: "o1", path: e.output.path)], promptText: "P", tree: { _ in nil }, folderTimeout: 60)
        let result = Box<FilerPlanResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { result.value = await runner.run(rows: [], purpose: "workbench", sourceName: "S", outputName: "O"); done.signal() }
        done.wait()
        if case .failed(let why)? = result.value { suite.expect(why.contains("Sorted") && why.contains("60 seconds"), "the place is named (\(why))") } else { suite.expect(false, "a stuck place fails the run") }
        suite.expect(e.inner.requests.isEmpty, "and nothing was sent")
    }

    // MARK: numbers

    private static func numbers(_ suite: TestSuite) {
        let defaults = FilerWorkbenchSetup()
        suite.expect(FilerBenchNumber.all.count == 35, "every budget is a control (\(FilerBenchNumber.all.count))")
        suite.expect(Set(FilerBenchNumber.all.map(\.id)).count == FilerBenchNumber.all.count, "ids are unique")
        for number in FilerBenchNumber.all {
            let value = number.get(defaults)
            suite.expect(number.range.contains(value), "\(number.id): the default \(value) is inside \(number.range)")
            var copy = defaults
            number.apply(number.range.upperBound + 1_000, to: &copy)
            suite.expect(number.get(copy) == number.range.upperBound, "\(number.id): held at its ceiling")
            number.apply(number.range.lowerBound - 1_000, to: &copy)
            suite.expect(number.get(copy) == number.range.lowerBound, "\(number.id): held at its floor")
            suite.expect(!number.help.isEmpty, "\(number.id): says what it does")
        }
        func ceiling(_ id: String) -> Int? { FilerBenchNumber.all.first { $0.id == id }?.range.upperBound }
        suite.expect(ceiling("textKB") == 1_024 && ceiling("videoFrames") == 1_000 && ceiling("concurrent") == 8 && ceiling("recordCharacters") == 16_000 && ceiling("reasonCharacters") == 2_000 && ceiling("readTimeout") == 1_800 && ceiling("organizeTimeout") == 1_800,
                     "the ceilings are the plan's")
        var kb = defaults
        FilerBenchNumber.all.first { $0.id == "textKB" }?.apply(128, to: &kb)
        suite.expect(kb.read.textBytes == 131_072, "text is typed in KB and kept in bytes")
        suite.expect(defaults.read.webTools && defaults.organize.webTools && defaults.read.sendLocation && defaults.sendPictures, "what limits the AI defaults to open")
    }

    // MARK: words

    private static func headlines(_ suite: TestSuite) {
        func row(_ id: Int64, _ folder: String, problem: String? = nil) -> FilerBenchRow { FilerBenchRow(id: id, name: "n", planned: true, doing: .place, folder: folder, newName: "n", problem: problem) }
        suite.expect(FilerBenchLook.headline([row(1, "A"), row(2, "A"), row(3, "B")]) == "3 files: 3 placed in 2 folders.", "all placed")
        suite.expect(FilerBenchLook.headline([row(1, "A"), row(2, "A", problem: "no")]) == "2 files: 1 placed in 1 folder, 1 waits for you.", "one waits")
        suite.expect(FilerBenchLook.headline([row(1, "A"), row(2, "A", problem: "no"), row(3, "A", problem: "no")]) == "3 files: 1 placed in 1 folder, 2 wait for you.", "two wait")
        suite.expect(FilerBenchLook.headline([FilerBenchRow(id: 1, name: "n", read: .read)]) == "1 file read. Nothing was organized.", "a stopped run")
        suite.expect(FilerBenchLook.duration(44) == "44 s" && FilerBenchLook.duration(117) == "1 min 57 s", "time")
        var waiting = FilerBenchRow(id: 1, name: "n", planned: true, doing: .hold)
        suite.expect(waiting.waitWords == "Left for you to decide." && FilerBenchFilter.waiting.matches(waiting) && !FilerBenchFilter.changed.matches(waiting), "a hold with no problem")
        waiting.doing = .noHome
        suite.expect(waiting.waitWords == "Filer found no home for this file.", "no home")
        waiting.changes = [.moved]
        suite.expect(FilerBenchFilter.changed.matches(waiting), "a changed row is found by the filter")
    }

    // MARK: Prompt page

    private static func wordDiff(_ suite: TestSuite) {
        let old = "Review every file and folder in this directory.\nUse descriptive names."
        let new = "Review every file in this directory.\nUse short descriptive names, please."
        let lines = FilerPromptText.wordDiff(old, new)
        func rebuilt(_ keep: (FilerPromptText.Line) -> String?) -> String { lines.compactMap(keep).joined() }
        suite.expect(rebuilt { if case .same(let t) = $0 { return t }; if case .added(let t) = $0 { return t }; return nil } == new, "same and added words give the new text back exactly")
        suite.expect(rebuilt { if case .same(let t) = $0 { return t }; if case .removed(let t) = $0 { return t }; return nil } == old, "same and removed words give the old text back exactly")
        suite.expect(lines.contains(.removed("and ")) || lines.contains(.removed("and folder ")) || lines.contains { if case .removed(let t) = $0 { return t.contains("folder") }; return false }, "a dropped word is marked: \(lines)")
        let oneWord = FilerPromptText.wordDiff(String(repeating: "word ", count: 200) + "old", String(repeating: "word ", count: 200) + "new")
        suite.expect(oneWord.count == 3, "one changed word in one long paragraph marks one word, not the paragraph (\(oneWord.count) pieces)")
        suite.expect(FilerPromptText.wordDiff("same text", "same text") == [.same("same text")], "no change is one piece")
        suite.expect(FilerPromptText.wordDiff("", "new") == [.added("new")], "from nothing, all added")
        suite.expect(FilerPromptText.words("a  b\nc") == ["a", "  ", "b", "\n", "c"], "words and spaces both stay")
    }

    private static func draft(_ suite: TestSuite) {
        let dir = URL(fileURLWithPath: "/tmp/lusko-filer-draft-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FilerPromptStore(directory: dir)
        guard let first = try? FilerPromptModel(store: store) else { suite.expect(false, "the model opens"); return }
        first.organizing += " and one more line"
        first.keepDraft()
        suite.expect((try? store.versions(id: FilerDefaultPrompt.id)) == [1], "a draft is not a version")
        guard let second = try? FilerPromptModel(store: store) else { suite.expect(false, "the model reopens"); return }
        suite.expect(second.organizing.hasSuffix(" and one more line") && second.isDirty, "unsaved typing comes back after a quit")
        second.revert()
        suite.expect(!second.isDirty && store.draft(id: FilerDefaultPrompt.id) == nil, "Revert goes back to the saved text and clears the draft")
        second.reading = "new reading"
        second.keepDraft()
        suite.expect(store.draft(id: FilerDefaultPrompt.id) != nil, "the draft is there")
        _ = try? second.save(note: "tuned")
        suite.expect(store.draft(id: FilerDefaultPrompt.id) == nil && second.latest?.n == 2 && second.latest?.note == "tuned", "Save makes the version and clears the draft")
        second.keepDraft()
        suite.expect(store.draft(id: FilerDefaultPrompt.id) == nil, "nothing unsaved, nothing kept")
        suite.expect(second.wordDiff(2, reading: true).contains(.added("new ")) || !second.wordDiff(2, reading: true).isEmpty, "the reading diff is the reading text")
        suite.expect(second.wordDiff(2, reading: false) == [.same(second.organizing)], "and the organizing text did not change")
        second.organizing = "zebra"
        suite.expect(second.wordDiff(2, reading: false, againstEditor: true).contains(.added("zebra")), "a version can be compared with the editor")
        _ = try? second.restore(1)
        suite.expect(second.latest?.n == 3 && second.latest?.reading == FilerDefaultPrompt.reading && !second.isDirty, "Restore is a new version, and the editor shows it")
    }

    private static func seeded(_ suite: TestSuite) {
        let entry = FilerPromptEntry(id: FilerDefaultPrompt.id, name: FilerDefaultPrompt.name, current: 1)
        let empty = FilerConfig()
        guard let once = empty.seedingDefaults(prompt: entry) else { suite.expect(false, "a new config is seeded"); return }
        suite.expect(once.prompts == [entry] && once.templates.count == 1, "the prompt and one template are added")
        let template = once.templates[0]
        suite.expect(template.id == "t_main" && template.prompt == FilerTemplate.PromptRef(id: "p_main") && template.prompt.version == nil && template.places.isEmpty, "the default follows the latest prompt and seeds no place")
        suite.expect(template.apply == "copy", "and copies (decision 27)")
        suite.expect(once.seedingDefaults(prompt: entry) == nil, "once: a seeded config writes nothing")
        var edited = once
        edited.prompts[0].current = 7
        edited.templates = [FilerTemplate(id: "t_mine", name: "Mine", prompt: .init(id: "p_main", version: 2))]
        suite.expect(edited.seedingDefaults(prompt: entry) == nil, "a person's own entries are left alone")
        suite.expect(FilerTemplate.newID(name: "My tuned one!", existing: []) == "t_mytunedone" && FilerTemplate.newID(name: "Main", existing: [FilerTemplate(id: "t_main", name: "x", prompt: .init(id: "p"))]) == "t_main2", "template ids are readable and unique")
        var doubled = FilerConfig()
        doubled.templates = [FilerTemplate(id: "t", name: "a", prompt: .init(id: "p")), FilerTemplate(id: "t", name: "b", prompt: .init(id: "p"))]
        suite.expect(doubled.problems(appSupport: nil).contains { $0.scope == "filer.templates[t]" }, "two templates with one id are a config problem")
    }

    // MARK: names and dates only

    private static func stamped(_ e: Env, _ name: String, created: Double, modified: Double, _ content: String) {
        write(e, name, content)
        try? FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: created), .modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: e.source.appendingPathComponent(name).path)
    }

    /// Three copies of one budget made on different days. No reader runs, nothing of the files' content is sent, each block carries its dates, and the reply
    /// that files the newest in Latest and the older ones by creation day is a plan the apply step can carry out (a new folder, two levels deep).
    private static func namesOnlyRun(_ suite: TestSuite) {
        guard let e = env("namesonly") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let march = 1_772_000_000.0, may = 1_778_000_000.0, july = 1_784_000_000.0
        stamped(e, "Budget.txt", created: march, modified: july, "SECRET-CONTENT-NEWEST")
        stamped(e, "Budget (1).txt", created: may, modified: may + 10, "SECRET-CONTENT-MIDDLE")
        stamped(e, "Budget (2).txt", created: march, modified: march + 10, "SECRET-CONTENT-OLDEST")
        var made = setup(e)
        made.read.namesOnly = true
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        e.inner.folders = ["Budget.txt": "Latest", "Budget (1).txt": "Archive/" + day.string(from: Date(timeIntervalSince1970: may)), "Budget (2).txt": "Archive/" + day.string(from: Date(timeIntervalSince1970: march))]
        let result = run(e, made)
        suite.expect(result.state == .done, "the run finished: \(result.reason)")
        suite.expect(result.readRequests == 0 && e.inner.count("read") == 0, "no read request was made (\(e.inner.count("read")))")
        suite.expect(e.inner.count("organize") == 1 && e.inner.requests.count == 1, "the organize pass is the only request (\(e.inner.requests.count))")
        suite.expect(e.store.calls(runID: result.runID).allSatisfy { $0.stage == "organize" } && e.store.calls(runID: result.runID).count == 1, "and the only call the run kept")
        let text = e.inner.requests.first?.messages.last?.text ?? ""
        suite.expect(!text.contains("SECRET-CONTENT"), "nothing from inside a file is in the request")
        suite.expect(text.contains("read: not read (names and dates only)") && !text.contains("read: not read yet"), "each block says it was not read, and why")
        suite.expect(text.contains("created: " + FilerFileDates.stamp(Date(timeIntervalSince1970: may))), "the middle copy's created date is in its block")
        suite.expect(text.contains("modified: " + FilerFileDates.stamp(Date(timeIntervalSince1970: july))), "the newest copy's modified date is in its block")
        suite.expect(text.contains("size: 21 bytes"), "and its size")
        suite.expect(text.range(of: #"created: \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{4}"#, options: .regularExpression) != nil, "dates are local date, time and offset")
        suite.expect(text.range(of: #"The time now is \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{4}"#, options: .regularExpression) != nil, "the request says what time it is, so an age can be worked out")
        let rows = Dictionary(uniqueKeysWithValues: result.rows.map { ($0.originalName, $0) })
        suite.expect(rows["Budget.txt"]?.folder == "Latest" && rows["Budget.txt"]?.newFolder == true, "the newest is placed in Latest, a new folder")
        let archived = rows["Budget (1).txt"]
        suite.expect(archived?.folder == "Archive/" + day.string(from: Date(timeIntervalSince1970: may)) && archived?.doing == .place && archived?.newFolder == true && archived?.destination != nil,
                     "an older copy is placed in Archive/YYYY-MM-DD under the output, with a destination the apply step can use: \(String(describing: archived?.why))")
        suite.expect(archived?.destination?.hasPrefix(e.output.path + "/Archive/") == true, "inside the output folder")
        suite.expect(result.rows.allSatisfy { $0.problem == nil }, "no row has a problem")
        // The default stays as it was: a run that is not names-only sends no dates.
        var normal = setup(e)
        normal.read.namesOnly = false
        let again = run(e, normal)
        suite.expect(again.state == .done, "the ordinary run finished: \(again.reason)")
        let normalText = e.inner.requests.last?.messages.last?.text ?? ""
        suite.expect(e.inner.count("read") == 3 && !normalText.contains("\ncreated: ") && !normalText.contains("\nmodified: ") && !normalText.contains("The time now is"), "an ordinary run still reads, and its blocks carry no created or modified line of their own (\(e.inner.count("read")) reads)")
    }

    private static func datesInTheBlock(_ suite: TestSuite) {
        let utc = TimeZone(identifier: "UTC") ?? .current, chicago = TimeZone(identifier: "America/Chicago") ?? .current
        let instant = Date(timeIntervalSince1970: 1_790_000_000)  // 2026-09-21 14:13:20 UTC
        suite.expect(FilerFileDates.stamp(instant, zone: utc) == "2026-09-21 14:13:20 +0000", "UTC stamp: \(FilerFileDates.stamp(instant, zone: utc))")
        suite.expect(FilerFileDates.stamp(instant, zone: chicago) == "2026-09-21 09:13:20 -0500", "local stamp with its offset: \(FilerFileDates.stamp(instant, zone: chicago))")
        var item = FilerOrganizeItem(fileID: 5, name: "Budget.txt", path: "/x/Budget.txt", fileKey: "k", forHash: "h", source: "Everything", record: nil)
        let plain = FilerOrganizePrompt.itemLines(item, nonce: "n", account: "u", home: "/h", zone: utc).joined(separator: "\n")
        suite.expect(plain.contains("read: not read yet") && !plain.contains("created:") && !plain.contains("size:"), "with no dates a block is what it was")
        item.dates = FilerFileDates(created: instant, modified: instant.addingTimeInterval(3_600), size: 1_234)
        let lines = FilerOrganizePrompt.itemLines(item, nonce: "n", account: "u", home: "/h", zone: utc)
        suite.expect(lines.contains("created: 2026-09-21 14:13:20 +0000") && lines.contains("modified: 2026-09-21 15:13:20 +0000") && lines.contains("size: 1234 bytes"), "created, modified and size: \(lines)")
        suite.expect(lines.contains("read: not read (names and dates only)"), "and the read line says why there is no record")
        item.dates?.created = nil
        suite.expect(FilerOrganizePrompt.itemLines(item, nonce: "n", account: "u", home: "/h", zone: utc).contains("created: unknown"), "a volume with no creation date says unknown")
    }

    private static func namesOnlyTemplate(_ suite: TestSuite) {
        var made = FilerWorkbenchSetup()
        suite.expect(!made.read.namesOnly, "off by default")
        let before = made.readHash(picturesAllowed: true)
        made.read.namesOnly = true
        suite.expect(made.readHash(picturesAllowed: true) != before, "a names-and-dates plan is not the plan a read run made")
        made.read.namesOnly = false
        suite.expect(made.readHash(picturesAllowed: true) == before, "and with it off the read hash is the one every stored record already has")
        made.read.namesOnly = true
        let template = made.template(id: "t", name: "Work")
        suite.expect(template.read.namesOnly, "a template keeps it")
        suite.expect(FilerWorkbenchSetup().loading(template, organizing: "o", reading: "r", version: 1).read.namesOnly, "and loading it turns it on")
        let encoded = (try? JSONEncoder().encode(template.read)).flatMap { try? JSONDecoder().decode(FilerDeepReadSettings.self, from: $0) }
        suite.expect(encoded?.namesOnly == true, "it survives config.json")
        suite.expect((try? JSONDecoder().decode(FilerDeepReadSettings.self, from: Data("{}".utf8)))?.namesOnly == false, "a template saved before it existed loads with it off")
        let files = [FilerFileFacts(path: "/x/a.txt", name: "a.txt", ext: "txt", size: 10, modified: 1, fileKey: "k1", dataless: false)]
        let estimate = FilerWorkbenchEstimate.make(files: files, setup: made, picturesAllowed: true, hasRecord: { _ in false })
        suite.expect(estimate.readRequests == 0 && estimate.toRead == 0 && estimate.organizeRequests == 1 && estimate.line.contains("Names and dates only"), "the estimate counts no reads: \(estimate.line)")
        suite.expect(!estimate.needsConfirm(scope: .init(paths: ["/x/a.txt"], providerID: "p", picturesAllowed: true), confirmed: .init(paths: ["/x/a.txt"], providerID: "p", picturesAllowed: true)), "and a confirmed set is not asked about again")
    }

    // MARK: the scan

    /// Workbench moves nothing by construction. A text scan over everything it is made of: no type that can act on a file, and no call that can.
    private static func noMover(_ suite: TestSuite) {
        let root = "Sources/Vorssaint/Lusko/Features/Filer/"
        let files = ["FilerWorkbench.swift", "FilerRunRows.swift", "FilerTemplate.swift", "Live/FilerWorkbenchModel.swift", "Surface/FilerWorkbenchView.swift", "Surface/FilerWorkbenchPanes.swift", "Surface/FilerPromptView.swift", "Surface/FilerTextViews.swift",
                     "FilerActions.swift", "FilerOrganizeParse.swift", "Surface/FilerRulesView.swift", "FilerTemplates.swift", "Surface/FilerTemplatesView.swift", "FilerPreview.swift",
                     "Live/FilerPreviewModel.swift", "Surface/FilerPreviewView.swift", "Surface/FilerRunPanes.swift"]
        let refused = ["FilerMover", "FilerPlanner", "LuskoRuleExecutor", "PersonApproval", "FolderAutoGrant", ".moveItem(", ".copyItem(", ".removeItem(", ".trashItem(", ".createDirectory(", ".replaceItem(",
                       "rename(", "unlink(", "Process(", "NSWorkspace"]
        var scanned = 0
        for file in files {
            guard let raw = try? String(contentsOfFile: root + file, encoding: .utf8) else { suite.expect(false, "\(file) can be read"); continue }
            scanned += 1
            // Comments may name what is not here. Code may not.
            let code = raw.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }.joined(separator: "\n")
            for word in refused { suite.expect(!code.contains(word), "\(file) holds no \(word)") }
        }
        suite.expect(scanned == files.count, "every file was scanned (\(scanned))")
    }
}

private extension FileManager {
    func contentsOfDirectory(atPathOrEmpty path: String) -> [String] { (try? contentsOfDirectory(atPath: path)) ?? [] }
}
