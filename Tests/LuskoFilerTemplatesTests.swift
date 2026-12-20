// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice M6 (docs/lusko/WPN-FILER-REBUILD.md §0.6, acceptance 1 to 5): templates on folders and Run Now, and the M7 logic that sits on top of them (§0.5). Called from
// LuskoFilerTests.run. Expected values are HARDCODED and replies are scripted, so a passing test says nothing about the model. These prove mechanisms: each folder runs its
// own template, a run stores what it should, a pin holds, a template in use stays, a place is checked; a sample is spread, All reuses records, a hand edit stays and is
// checked as a reply is, the tree counts what the rows say, and a stale plan is seen.

import Foundation

private final class TwoPass: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    /// Where the organize reply puts every file: a place key and a folder.
    var place = "o1"
    var folder = "Sorted"
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func count(_ stage: String) -> Int { requests.filter { $0.trace.stage == stage }.count }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.withLock { seen.append(request) }
        let reply: LuskoJSONValue
        if request.trace.stage == "read" {
            reply = .object(["records": .array(request.trace.fileIDs.map { .object(["id": .string($0), "record": "It is a document."]) })])
        } else {
            reply = .object(["files": .array(request.trace.fileIDs.map { .object(["id": .string($0), "do": "place", "place": .string(place), "folder": .string(folder), "why": "It fits."]) }),
                             "notes": .object(["summary": "S", "attention": .array([.string("Look.")])])])
        }
        let encoder = JSONEncoder()
        return LuskoAIResponse(text: String(decoding: (try? encoder.encode(reply)) ?? Data(), as: UTF8.self), json: nil, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoFilerTemplatesTests {
    static let caseNames = [
        "testTwoFoldersRunTheirOwnTemplates", "testRunNowWritesAFolderRun", "testPinnedAndFollowing", "testDeletingATemplateInUse", "testAPlaceInsideItsFolder", "testPlacesAreChecked", "testTemplateDefaultsAndScope",
        "testATemplateNamesItsEverySetting", "testTemplatesModelEdits", "testSampleIsSpreadByType", "testAllReusesTheSampleRecords", "testASecondPreviewAsksOnlyForWhatIsNew", "testReopeningARunMakesNoRequest",
        "testAHandEditStaysAndIsMarked", "testABadHandEditGetsTheSameRefusal", "testTicksAreKept", "testTreeCountsEqualRowCounts", "testAChangedPlanIsStale", "testPreviewFilters",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerTemplatesTests"
        suite.run("\(t).testTwoFoldersRunTheirOwnTemplates") { twoFolders(suite) }
        suite.run("\(t).testRunNowWritesAFolderRun") { runNow(suite) }
        suite.run("\(t).testPinnedAndFollowing") { pinned(suite) }
        suite.run("\(t).testDeletingATemplateInUse") { deleting(suite) }
        suite.run("\(t).testAPlaceInsideItsFolder") { placeInside(suite) }
        suite.run("\(t).testPlacesAreChecked") { placesChecked(suite) }
        suite.run("\(t).testTemplateDefaultsAndScope") { defaultsAndScope(suite) }
        suite.run("\(t).testATemplateNamesItsEverySetting") { everySetting(suite) }
        suite.run("\(t).testTemplatesModelEdits") { modelEdits(suite) }
        suite.run("\(t).testSampleIsSpreadByType") { sample(suite) }
        suite.run("\(t).testAllReusesTheSampleRecords") { allReuses(suite) }
        suite.run("\(t).testASecondPreviewAsksOnlyForWhatIsNew") { secondPreview(suite) }
        suite.run("\(t).testReopeningARunMakesNoRequest") { reopening(suite) }
        suite.run("\(t).testAHandEditStaysAndIsMarked") { handEdit(suite) }
        suite.run("\(t).testABadHandEditGetsTheSameRefusal") { badHandEdit(suite) }
        suite.run("\(t).testTicksAreKept") { ticks(suite) }
        suite.run("\(t).testTreeCountsEqualRowCounts") { treeCounts(suite) }
        suite.run("\(t).testAChangedPlanIsStale") { stale(suite) }
        suite.run("\(t).testPreviewFilters") { filters(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var prompts: FilerPromptStore
        var a: URL
        var b: URL
        var outA: URL
        var outB: URL
        var recorder: FilerCallRecorder
        var totals: FilerCallRecorder
        var bench: FilerWorkbench
        var inner: TwoPass
        var config: FilerConfig
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-templates-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let a = dir.appendingPathComponent("Downloads", isDirectory: true), b = dir.appendingPathComponent("Desktop", isDirectory: true)
        let outA = dir.appendingPathComponent("Sorted", isDirectory: true), outB = dir.appendingPathComponent("Archive-Place", isDirectory: true)
        for folder in [a, b, outA, outB] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        let prompts = FilerPromptStore(directory: dir.appendingPathComponent("prompts", isDirectory: true))
        guard (try? prompts.save(id: "p_a", organizing: "ORGANIZE-A {source} into {output}", reading: "READING-A")) != nil,
              (try? prompts.save(id: "p_b", organizing: "ORGANIZE-B {source} into {output}", reading: "READING-B")) != nil else { return nil }
        let recorder = FilerCallRecorder(store: store, picturesDirectory: dir.appendingPathComponent("calls", isDirectory: true))
        let totals = FilerCallRecorder(store: store, picturesDirectory: dir.appendingPathComponent("calls", isDirectory: true), keepTexts: false)
        let bench = FilerWorkbench(store: store, recorder: recorder, home: dir.path, account: "samtest")
        var config = FilerConfig()
        var provider = LuskoAIProviderConfig(id: "fake", kind: .openAICompatible, baseURL: "http://localhost:1/v1", models: ["text": "fake-model"])
        provider.recordConsent()
        config.ai.providers = [provider]
        config.ai.textProvider = "fake"
        var tA = FilerTemplate(id: "t_a", name: "A", prompt: FilerTemplate.PromptRef(id: "p_a"))
        tA.places = [FilerTemplate.Place(id: "o1", path: outA.path)]
        var tB = FilerTemplate(id: "t_b", name: "B", prompt: FilerTemplate.PromptRef(id: "p_b"))
        tB.places = [FilerTemplate.Place(id: "o1", path: outB.path)]
        config.templates = [tA, tB]
        config.folders = [FilerFolder(id: "f_a", path: a.path, templateID: "t_a"), FilerFolder(id: "f_b", path: b.path, templateID: "t_b")]
        return Env(dir: dir, store: store, prompts: prompts, a: a, b: b, outA: outA, outB: outB, recorder: recorder, totals: totals, bench: bench, inner: { let p = TwoPass(); p.info.contextTokens = 128_000; return p }(), config: config)
    }

    private static func cleanup(_ e: Env) { try? FileManager.default.removeItem(at: e.dir) }

    private static func providers(_ e: Env, recorder: FilerCallRecorder) -> FilerWorkbenchProviders {
        var config = LuskoAIProviderConfig(id: "fake", kind: .openAICompatible, baseURL: "http://localhost:1/v1", models: ["text": "fake-model"])
        config.recordConsent()
        let gated = LuskoAIGatedProvider(inner: e.inner, config: config, privacy: LuskoAIPrivacy(), keys: LuskoInMemoryAIKeyStore(), log: nil, enforced: true, recorder: recorder)
        return FilerWorkbenchProviders(read: gated, organize: gated, picturesAllowed: false)
    }

    private static func put(_ folder: URL, _ names: [String]) {
        for name in names {
            let url = folder.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "content of \(name)".write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static func setup(_ e: Env, _ id: String) -> FilerWorkbenchSetup? {
        guard let folder = e.config.folders.first(where: { $0.id == id }) else { return nil }
        if case .success(let found) = FilerFolderRun.setup(folder: folder, config: e.config, prompts: e.prompts, home: e.dir.path) { return found }
        return nil
    }

    private static func go(_ e: Env, _ made: FilerWorkbenchSetup, files: [FilerFileFacts]? = nil, rules: [FilerRule] = [], scope: String = "all", recorder: FilerCallRecorder? = nil, catchAll: String = "") -> FilerWorkbenchResult {
        let chosen = files ?? e.bench.files(of: made)
        let wired = providers(e, recorder: recorder ?? e.totals)
        let result = Box<FilerWorkbenchResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task {
            result.value = await e.bench.run(made, files: chosen, providers: wired, rules: rules, purpose: FilerFolderRun.purpose, scope: scope, catchAll: catchAll)
            done.signal()
        }
        done.wait()
        return result.value ?? FilerWorkbenchResult(runID: 0, state: .failed)
    }

    private static func requests(_ e: Env, _ stage: String) -> String {
        e.inner.requests.filter { $0.trace.stage == stage }.flatMap { $0.messages.map(\.text) }.joined(separator: "\n")
    }

    // MARK: 1. two folders, two templates

    private static func twoFolders(_ suite: TestSuite) {
        guard let e = env("two") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a1.txt", "a2.txt"])
        put(e.b, ["b1.txt"])
        guard let setupA = setup(e, "f_a"), let setupB = setup(e, "f_b") else { suite.expect(false, "both folders can run"); return }
        let first = go(e, setupA)
        suite.expect(first.state == .done && first.rows.count == 2, "the first folder runs (\(first.reason))")
        suite.expect(requests(e, "organize").contains("ORGANIZE-A Downloads into Sorted") && !requests(e, "organize").contains("ORGANIZE-B"), "with its own organizing prompt")
        suite.expect(requests(e, "read").contains("READING-A") && !requests(e, "read").contains("READING-B"), "and its own reading prompt")
        suite.expect(first.rows.allSatisfy { $0.destination?.hasPrefix(e.outA.path + "/") == true }, "and its own place (\(first.rows.compactMap(\.destination)))")
        let before = e.inner.requests.count
        let second = go(e, setupB)
        let later = e.inner.requests.dropFirst(before).flatMap { $0.messages.map(\.text) }.joined(separator: "\n")
        suite.expect(second.state == .done && second.rows.count == 1, "the second folder runs")
        suite.expect(later.contains("ORGANIZE-B Desktop into Archive-Place") && !later.contains("ORGANIZE-A"), "with its own prompt")
        suite.expect(second.rows.first?.destination?.hasPrefix(e.outB.path + "/") == true, "and its own place")
    }

    // MARK: 2. Run Now

    private static func runNow(_ suite: TestSuite) {
        guard let e = env("runnow") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a1.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let result = go(e, made, scope: "sample")
        let runs = e.store.planRuns(purpose: "folder")
        suite.expect(runs.count == 1 && runs.first?.id == result.runID, "a folder run is stored with purpose folder")
        suite.expect(e.store.planRuns(purpose: "workbench").isEmpty, "and not as a Workbench run")
        suite.expect(runs.first?.planHash == made.planHash(allRules: [], picturesAllowed: false, home: e.dir.path), "with that template's plan hash")
        suite.expect(runs.first?.templateID == "t_a" && runs.first?.scope == "sample" && runs.first?.state == "done", "its template and scope")
        suite.expect(e.store.planRows(runID: result.runID).count == 1, "and its rows")
        suite.expect(e.store.row(path: e.a.appendingPathComponent("a1.txt").path)?.origin == "watched", "a folder's files are Library's, not Workbench's")
        // Decision 33.
        let calls = e.store.calls(runID: result.runID)
        suite.expect(calls.count == 2 && calls.allSatisfy { $0.request.isEmpty && $0.reply.isEmpty && $0.pictures.isEmpty }, "a folder run keeps no text (\(calls.map(\.request.count)))")
        suite.expect(calls.allSatisfy { $0.tokensIn == 100 }, "and keeps its totals")
        suite.expect(e.store.planRun(id: result.runID)?.tokensIn == 200, "which the run adds up")
        put(e.a, ["a2.txt"])
        let kept = go(e, made, recorder: e.recorder)
        suite.expect(e.store.calls(runID: kept.runID).contains { !$0.request.isEmpty }, "unless the template says to keep them")
        // A folder's run stays with the folder: a snapshot names it.
        suite.expect(FilerWorkbenchSetup.from(snapshot: e.store.planSnapshot(id: result.runID) ?? "")?.folderID == "f_a", "the run knows its folder")
    }

    // MARK: 3. a pin

    private static func pinned(_ suite: TestSuite) {
        guard let e = env("pin") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        guard let unpinned = setup(e, "f_a"), unpinned.organizing.hasPrefix("ORGANIZE-A"), unpinned.promptVersion == 1 else { suite.expect(false, "the first version"); return }
        var pinnedConfig = e
        pinnedConfig.config.templates[1].prompt.version = 1
        guard (try? e.prompts.save(id: "p_a", organizing: "NEWER-A", reading: "READING-A")) != nil, (try? e.prompts.save(id: "p_b", organizing: "NEWER-B", reading: "READING-B")) != nil else { suite.expect(false, "new versions"); return }
        let following = setup(pinnedConfig, "f_a"), held = setup(pinnedConfig, "f_b")
        suite.expect(following?.organizing == "NEWER-A" && following?.promptVersion == 2, "a template with no pin follows the new version")
        suite.expect(held?.organizing.hasPrefix("ORGANIZE-B") == true && held?.promptVersion == 1, "a pinned template does not (\(held?.organizing ?? ""))")
        var missing = pinnedConfig
        missing.config.templates[1].prompt.version = 99
        if case .failure(let why) = FilerFolderRun.setup(folder: missing.config.folders[1], config: missing.config, prompts: e.prompts, home: e.dir.path) {
            suite.expect(why.words.contains("version"), "a pin on a version that is gone says so (\(why.words))")
        } else { suite.expect(false, "a pin on a version that is gone stops the run") }
    }

    // MARK: 4. deleting

    private static func deleting(_ suite: TestSuite) {
        var config = FilerConfig()
        config.templates = [FilerTemplate(id: "t_a", name: "A", prompt: .init(id: "p")), FilerTemplate(id: "t_b", name: "B", prompt: .init(id: "p")), FilerTemplate(id: "t_c", name: "C", prompt: .init(id: "p"))]
        config.folders = [FilerFolder(id: "f1", path: "~/Downloads", templateID: "t_b"), FilerFolder(id: "f2", path: "~/Desktop", templateID: "t_b"), FilerFolder(id: "f3", path: "~/Pictures")]
        guard case .failure(let refused) = FilerTemplateEditing.deleting(id: "t_b", in: config) else { suite.expect(false, "a template in use is not deleted"); return }
        suite.expect(refused == .inUse(["Downloads", "Desktop"]), "the refusal holds the folders (\(refused))")
        suite.expect(refused.words == "Downloads and Desktop use this template. Choose another for them first.", "and names them (\(refused.words))")
        if case .failure(let why) = FilerTemplateEditing.deleting(id: "t_a", in: config) {
            suite.expect(why == .inUse(["Pictures"]), "a folder with no choice of its own uses the first template, so that one is in use too (\(why))")
        } else { suite.expect(false, "the first template is in use by a folder that named none") }
        guard case .success(let next) = FilerTemplateEditing.deleting(id: "t_c", in: config) else { suite.expect(false, "one nobody uses goes"); return }
        suite.expect(next.templates.map(\.id) == ["t_a", "t_b"], "and only that one")
        var last = FilerConfig()
        last.templates = [FilerTemplate(id: "t_a", name: "A", prompt: .init(id: "p"))]
        if case .failure(let why) = FilerTemplateEditing.deleting(id: "t_a", in: last) { suite.expect(why == .lastOne, "the last one stays") } else { suite.expect(false, "the last one stays") }
        guard case .success(let copied) = FilerTemplateEditing.duplicating(id: "t_a", in: config) else { suite.expect(false, "a copy"); return }
        suite.expect(copied.config.templates.last?.name == "A copy" && copied.id != "t_a" && copied.config.templates.count == 4, "Duplicate makes a copy with its own id (\(copied.id))")
    }

    // MARK: 5. a place inside its folder

    private static func placeInside(_ suite: TestSuite) {
        guard let e = env("inside") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        let inner = e.a.appendingPathComponent("Sorted", isDirectory: true)
        try? FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        var folder = FilerFolder(id: "f_a", path: e.a.path, templateID: "t_a")
        var template = FilerTemplate(id: "t_a", name: "A", prompt: .init(id: "p"))
        template.places = [FilerTemplate.Place(id: "o1", path: inner.path)]
        suite.expect(FilerTemplatePolicy.autoRefusal(folder: folder, template: template, home: e.dir.path) == "Sorted sits inside Downloads, so what Filer files there would arrive in Downloads again", "a place inside the folder it processes is refused for Auto, with the reason")
        template.places = [FilerTemplate.Place(id: "o1", path: e.outA.path)]
        suite.expect(FilerTemplatePolicy.autoRefusal(folder: folder, template: template, home: e.dir.path) == nil, "a place beside it is not")
        let lookalike = e.dir.appendingPathComponent("Downloads-Sorted", isDirectory: true)
        template.places = [FilerTemplate.Place(id: "o1", path: lookalike.path)]
        suite.expect(FilerTemplatePolicy.autoRefusal(folder: folder, template: template, home: e.dir.path) == nil, "a name that only starts the same is not inside")
        template.places = [FilerTemplate.Place(id: "o1", path: inner.path)]
        var config = FilerConfig()
        config.templates = [template]
        folder.mode = .auto
        config.folders = [folder]
        suite.expect(config.problems(home: e.dir.path).contains { $0.detail.contains("can't go automatic") }, "config.json says so when a folder is already automatic")
        config.folders[0].mode = .ask
        suite.expect(!config.problems(home: e.dir.path).contains { $0.detail.contains("can't go automatic") }, "and an ordinary folder may still Run Now into it")
        config.folders[0].templateID = "t_gone"
        suite.expect(config.problems(home: e.dir.path).contains { $0.detail.contains("t_gone") }, "a folder naming a template that is gone is a named problem")
        let model = FilerTemplatesModel(config: { var c = config; c.folders[0].templateID = "t_a"; return c }(), home: e.dir.path) { _ in }
        suite.expect(model.autoNotes(for: template) == ["Sorted sits inside Downloads, so what Filer files there would arrive in Downloads again, so Downloads can't go automatic."], "the Templates page says it beside the places")
    }

    // MARK: places

    private static func placesChecked(_ suite: TestSuite) {
        guard let e = env("places") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        var config = e.config
        config.templates[0].places = []
        if case .failure(let why) = FilerFolderRun.setup(folder: config.folders[0], config: config, prompts: e.prompts, home: e.dir.path) {
            suite.expect(why.words == "A has no place to put files. Add one on Templates.", "a run with no place stops and asks for one (\(why.words))")
        } else { suite.expect(false, "a run with no place stops") }
        suite.expect(FilerTemplate.makeDefault().places.isEmpty, "the default template seeds no destination")
        let seeded = FilerConfig().seedingDefaults(prompt: FilerPromptEntry(id: "p_main", name: "My prompt", current: 1))
        suite.expect(seeded?.placesFilerMaySuggest == [] && seeded?.templates.first?.places == [], "and Documents is no longer offered by default")
        var chosen = FilerConfig()
        chosen.suggestPlaces = ["~/Pictures"]
        suite.expect(chosen.seedingDefaults(prompt: FilerPromptEntry(id: "p_main", name: "My prompt", current: 1))?.suggestPlaces == ["~/Pictures"], "a list the person made stays")
        let gone = e.dir.appendingPathComponent("not-here").path
        suite.expect(FilerTemplatePolicy.placeRefusal(path: gone, home: e.dir.path) != nil, "a place must be there")
        suite.expect(FilerTemplatePolicy.placeRefusal(path: e.outA.path, home: e.dir.path) == nil, "a real folder may be one")
        suite.expect(FilerTemplatePolicy.placeRefusal(path: e.outA.path, home: e.dir.path, isLink: { _ in true }) != nil, "a link may not")
        suite.expect(FilerTemplatePolicy.placeRefusal(path: "~/Library/Keychains", home: e.dir.path) != nil, "nor a refused folder")
        guard case .success(let added) = FilerTemplateEditing.addingPlace(e.outB.path, to: "t_a", in: e.config, home: e.dir.path) else { suite.expect(false, "a second place"); return }
        suite.expect(added.templates[0].places.map(\.id) == ["o1", "o2"], "a new place takes the next key")
        guard case .failure(let refused) = FilerTemplateEditing.addingPlace(gone, to: "t_a", in: e.config, home: e.dir.path) else { suite.expect(false, "a bad place is refused"); return }
        suite.expect(refused.words.hasPrefix("Filer can't use that folder"), "in words")
        // A template with two places sends both, and a reply may use either.
        put(e.a, ["a1.txt"])
        var two = e
        two.config = added
        guard let made = setup(two, "f_a") else { suite.expect(false, "two places run"); return }
        suite.expect(made.allPlaces(home: e.dir.path).map(\.key) == ["o1", "o2"], "the setup holds both")
        e.inner.place = "o2"
        let result = go(two, made)
        suite.expect(result.rows.first?.destination?.hasPrefix(e.outB.path + "/") == true, "and a row can land in the second (\(result.rows.first?.problem ?? ""))")
    }

    // MARK: decisions 27, 30, 32, 34, 36

    private static func defaultsAndScope(_ suite: TestSuite) {
        let plain = FilerTemplate.makeDefault()
        suite.expect(plain.apply == "copy" && plain.mapping, "decision 27: the default template copies, and writes the mapping")
        suite.expect(plain.read.sendLocation && plain.read.webTools && plain.organize.webTools, "decisions 32 and 34: location and web tools default on")
        suite.expect(plain.organize.scope == "all" && !plain.organize.keepCalls, "decisions 36 and 33: every level, totals only")
        suite.expect(plain.actions == ["file", "rename"], "with both kinds on")
        let folder = FilerFolder(id: "f", path: "~/x")
        suite.expect(folder.mode == .ask && !folder.autoExisting && folder.autoVersion == nil, "decision 30: the default stays arrivals only")
        let decoded = try? JSONDecoder().decode(FilerFolder.self, from: Data(#"{"id":"f","path":"~/x","templateID":"t","autoVersion":3,"autoExisting":true}"#.utf8))
        suite.expect(decoded?.templateID == "t" && decoded?.autoVersion == 3 && decoded?.autoExisting == true, "and it is a setting each folder can hold")
        suite.expect((try? JSONDecoder().decode(FilerFolder.self, from: Data(#"{"id":"f","path":"~/x","template":"t"}"#.utf8))) == nil, "an unknown key is still refused")
        suite.expect((try? JSONDecoder().decode(FilerOrganizeSettings.self, from: Data(#"{"scope":"some"}"#.utf8))) == nil, "a scope is all or top")

        guard let e = env("scope") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["top.txt", "sub/deep.txt"])
        guard var made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        suite.expect(e.bench.files(of: made).count == 2, "a run covers every level")
        made.organize.scope = FilerOrganizeSettings.topLevel
        suite.expect(e.bench.files(of: made).map(\.name) == ["top.txt"], "top covers the files directly in it")
    }

    private static func everySetting(_ suite: TestSuite) {
        guard let e = env("every") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        guard var made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let rules = [FilerRule(id: "r", text: "A rule.", actions: [])]
        let hash = { (s: FilerWorkbenchSetup, all: [FilerRule], catchAll: String) in s.planHash(allRules: all, picturesAllowed: false, home: e.dir.path, catchAll: catchAll) }
        let base = hash(made, rules, "c")
        var other = made
        other.apply = "move"
        suite.expect(hash(other, rules, "c") != base, "apply mode is in the plan hash")
        other = made
        other.actions = ["file"]
        suite.expect(hash(other, rules, "c") != base, "so are the kinds")
        other = made
        other.morePlaces = [FilerTemplate.Place(id: "o2", path: e.outB.path)]
        suite.expect(hash(other, rules, "c") != base, "and the places")
        suite.expect(hash(made, rules, "d") != base, "and what happens when nothing fits")
        other = made
        other.organize.timeout = 5
        other.organize.sampleFiles = 3
        other.organize.keepCalls = true
        suite.expect(hash(other, rules, "c") == base, "how long to wait, how large a sample is and what is kept are not")
        made.morePlaces = [FilerTemplate.Place(id: "o2", path: e.outB.path)]
        made.actions = ["file"]
        made.apply = "move"
        made.mapping = false
        let template = made.template(id: "t_x", name: "X")
        suite.expect(template.places.map(\.id) == ["o1", "o2"] && template.actions == ["file"] && template.apply == "move" && !template.mapping, "a template keeps all of it")
        var blank = FilerWorkbenchSetup()
        blank.folder = e.a.path
        let back = blank.loading(template, organizing: made.organizing, reading: made.reading, version: made.promptVersion)
        suite.expect(hash(back, rules, "c") == hash(made, rules, "c"), "and loading it gives the same plan")
        guard let snapshot = FilerWorkbenchSetup.from(snapshot: made.snapshot) else { suite.expect(false, "the snapshot reads back"); return }
        suite.expect(snapshot == made, "a stored run's setup reads back whole")
    }

    private static func modelEdits(_ suite: TestSuite) {
        var config = FilerConfig()
        config.templates = [FilerTemplate(id: "t_a", name: "A", prompt: .init(id: "p")), FilerTemplate(id: "t_b", name: "B", prompt: .init(id: "p"))]
        config.folders = [FilerFolder(id: "f", path: "~/Downloads", templateID: "t_a")]
        var saved: [FilerConfig] = []
        let model = FilerTemplatesModel(config: config) { saved.append($0) }
        suite.expect(model.selected?.id == "t_a", "the first is selected")
        model.update { $0.organize.inputTokens = 5 }
        suite.expect(saved.last?.templates.first?.organize.inputTokens == 5 && saved.count == 1, "an edit saves once")
        model.setName("  ")
        suite.expect(model.notice == "A template needs a name." && saved.count == 1, "a blank name is refused")
        model.setName("Mine")
        suite.expect(saved.last?.templates.first?.name == "Mine" && model.notice == nil, "and a real one saved")
        model.setKind("rename", on: false)
        suite.expect(saved.last?.templates.first?.actions == ["file"], "a kind can be turned off")
        model.setKind("rename", on: true)
        suite.expect(saved.last?.templates.first?.actions == ["file", "rename"], "and on, in the registry's order")
        model.deleteSelected()
        suite.expect(model.notice == "Downloads uses this template. Choose another for it first." && model.templates.count == 2, "Delete on a template in use says who uses it (\(model.notice ?? ""))")
        model.select("t_b")
        model.duplicateSelected()
        suite.expect(model.templates.count == 3 && model.selected?.name == "B copy", "Duplicate selects the copy")
        model.deleteSelected()
        suite.expect(model.templates.count == 2 && model.selected?.id == "t_a", "and a template nobody uses goes")
    }

    // MARK: M7, Preview

    private static func facts(_ name: String, modified: Double) -> FilerFileFacts {
        FilerFileFacts(path: "/x/\(name)", name: name, ext: (name as NSString).pathExtension, size: 1, modified: modified, fileKey: name, dataless: false)
    }

    private static func sample(_ suite: TestSuite) {
        var files: [FilerFileFacts] = []
        for n in 1...40 { files.append(facts("doc\(n).pdf", modified: Double(n))) }
        for n in 1...20 { files.append(facts("pic\(n).jpg", modified: Double(100 + n))) }
        for n in 1...5 { files.append(facts("note\(n).txt", modified: Double(200 + n))) }
        files.append(facts("clip.mov", modified: 300))
        let picked = FilerSampler.pick(files, count: 20)
        var byType: [String: Int] = [:]
        for file in picked { byType[file.ext, default: 0] += 1 }
        suite.expect(picked.count == 20, "a sample is 20 files (\(picked.count))")
        suite.expect(Set(picked.map(\.ext)) == ["pdf", "jpg", "txt", "mov"], "every type is in it (\(byType))")
        suite.expect(byType["mov"] == 1 && byType["txt"] == 5 && byType["pdf"] == 7 && byType["jpg"] == 7, "a small type is not crowded out by a large one (\(byType))")
        let names = Set(picked.map(\.name))
        suite.expect(names.isSuperset(of: ["doc1.pdf", "doc40.pdf", "pic1.jpg", "pic20.jpg"]), "each type's oldest and newest are in it, so it is spread by age")
        let docs = picked.filter { $0.ext == "pdf" }.map(\.modified).sorted()
        suite.expect(docs.count == 7 && zip(docs, docs.dropFirst()).allSatisfy { $1 - $0 <= 13 }, "with no long gap between them (\(docs))")
        suite.expect(FilerSampler.pick(files.reversed(), count: 20).map(\.path) == picked.map(\.path), "the same files give the same sample")
        suite.expect(FilerSampler.pick(Array(files.prefix(3)), count: 20).count == 3, "a folder smaller than a sample is all of it")
        suite.expect(FilerSampler.pick(files, count: 0).isEmpty, "a sample of none is none")
    }

    private static func allReuses(_ suite: TestSuite) {
        guard let e = env("all") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, (1...30).map { "file\($0).txt" })
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let everything = e.bench.files(of: made)
        let chosen = FilerSampler.pick(everything, count: made.organize.sampleFiles)
        suite.expect(chosen.count == 20, "a sample of 20 (\(chosen.count))")
        _ = go(e, made, files: chosen, scope: "sample")
        suite.expect(e.inner.count("read") == 20 && e.inner.count("organize") == 1, "the sample reads its 20 files, and organizes once")
        let sampled = Set(e.inner.requests.filter { $0.trace.stage == "read" }.flatMap(\.trace.fileIDs))
        let all = go(e, made, files: everything, scope: "all")
        suite.expect(all.rows.count == 30, "All plans every file")
        suite.expect(e.inner.count("read") == 30, "and reads only the ten it had not (\(e.inner.count("read")))")
        let later = e.inner.requests.filter { $0.trace.stage == "read" }.dropFirst(20).flatMap(\.trace.fileIDs)
        suite.expect(Set(later).isDisjoint(with: sampled), "no read request goes out for a sampled file")
        suite.expect(e.inner.count("organize") == 2, "All is a fresh organize pass")
        suite.expect(e.inner.requests.last?.trace.fileIDs.count == 30, "over the whole set, not the sample's tree")
        suite.expect(e.store.planRuns(purpose: "folder").map(\.scope) == ["all", "sample"], "each run says what it covered")
    }

    /// Old Slice 7, acceptance 5: a second preview asks only for files not read, and the organize pass.
    private static func secondPreview(_ suite: TestSuite) {
        guard let e = env("second") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt", "b.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        _ = go(e, made)
        suite.expect(e.inner.count("read") == 2, "the first preview reads both")
        _ = go(e, made)
        suite.expect(e.inner.count("read") == 2 && e.inner.count("organize") == 2, "the second reads none and organizes again")
        put(e.a, ["c.txt"])
        _ = go(e, made)
        suite.expect(e.inner.count("read") == 3 && e.inner.count("organize") == 3, "a new file is the only one read")
    }

    private static func reopening(_ suite: TestSuite) {
        guard let e = env("reopen") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt", "b.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let result = go(e, made)
        let asked = e.inner.requests.count
        let stored = e.store.planRows(runID: result.runID)
        let info = e.store.planRun(id: result.runID)
        suite.expect(stored.map(\.fileID) == result.rows.map(\.fileID) && info?.notes.summary == "S", "a stored run reads back: rows and notes")
        suite.expect(stored.allSatisfy { FilerBenchRow.make($0, root: nil).isPlaced }, "as the rows Preview draws")
        suite.expect(e.inner.requests.count == asked, "with no request")
    }

    private static func handEdit(_ suite: TestSuite) {
        guard let e = env("edit") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt", "b.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let result = go(e, made)
        let places = made.allPlaces(home: e.dir.path)
        var rows = e.store.planRows(runID: result.runID)
        guard let first = rows.first else { suite.expect(false, "rows"); return }
        guard case .success(let edited) = FilerPlanEdit.applying(place: "o1", folder: "Hand/Picked", name: "chosen.txt", to: first, places: places, others: rows) else { suite.expect(false, "a good edit is taken"); return }
        guard (try? e.store.updatePlanRow(runID: result.runID, edited)) != nil else { suite.expect(false, "and stored"); return }
        rows = e.store.planRows(runID: result.runID)
        suite.expect(rows[0].folder == "Hand/Picked" && rows[0].name == "chosen.txt" && rows[0].destination == e.outA.path + "/Hand/Picked/chosen.txt", "the edit stays through a reload")
        suite.expect(rows[0].handEdited && !rows[1].handEdited, "it is marked, on that row alone")
        suite.expect(FilerBenchRow.make(rows[0], root: nil).handEdited, "and the row Preview draws says so")
        suite.expect(rows[0].why == "It fits." && rows[0].recordID == first.recordID, "its reason and record stay")
        suite.expect(rows[0].newFolder, "a folder that is not there is new")
        suite.expect(FilerPreviewFilter(action: FilerPreviewFilter.edited).matches(FilerBenchRow.make(rows[0], root: nil)), "and Edited finds it")
        suite.expect(rows[1].folder == "Sorted", "the other row is untouched")
        // A row that was waiting can be given a home by hand.
        var waiting = rows[1]
        waiting.doing = .hold
        waiting.problem = "Filer did not say which place."
        waiting.destination = nil
        waiting.directory = nil
        waiting.ticked = false
        guard case .success(let rescued) = FilerPlanEdit.applying(place: "o1", folder: "Mine", name: "b.txt", to: waiting, places: places, others: rows) else { suite.expect(false, "a waiting row can be placed"); return }
        suite.expect(rescued.doing == .place && rescued.problem == nil && rescued.ticked && rescued.handEdited, "and is then ticked like any other")
    }

    private static func badHandEdit(_ suite: TestSuite) {
        guard let e = env("badedit") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt", "b.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let result = go(e, made)
        let places = made.allPlaces(home: e.dir.path)
        let rows = e.store.planRows(runID: result.runID)
        guard let row = rows.first, let item = rows.first.map({ FilerOrganizeItem(fileID: $0.fileID, name: $0.originalName, path: $0.fromPath, fileKey: "", forHash: "", source: "", record: nil) }) else { suite.expect(false, "rows"); return }
        let bad: [(place: String, folder: String, name: String)] = [("o1", "../../etc", "a.txt"), ("o1", "/etc", "a.txt"), ("o1", "~/x", "a.txt"), ("o1", ".hidden/x", "a.txt"), ("o1", "a//b", "a.txt"), ("o1", "ok", "a.pdf"), ("o1", "ok", "x/y.txt"), ("o9", "ok", "a.txt")]
        for case_ in bad {
            let reply: [String: LuskoJSONValue] = ["do": "place", "place": .string(case_.place), "folder": .string(case_.folder), "name": .string(case_.name)]
            let fromReply = FilerOrganizeParse.check(reply, item: item, places: places, ruleIDs: [], enabledActions: ["file", "rename"], settings: FilerOrganizeSettings()).problem
            guard let fromReply else { suite.expect(false, "\(case_.folder) is a refused reply"); continue }
            if case .failure(let why) = FilerPlanEdit.applying(place: case_.place, folder: case_.folder, name: case_.name, to: row, places: places, others: rows) {
                suite.expect(why.words == FilerPathProblem.handWords(forReplyWords: fromReply) && !why.words.contains("Filer suggested"), "\(case_.folder) is refused for the same reason a reply is, in words about what was typed (\(why.words))")
            } else { suite.expect(false, "\(case_.folder) is refused by hand too") }
        }
        if case .failure(let climb) = FilerPlanEdit.applying(place: "o1", folder: "../../etc", name: "a.txt", to: row, places: places, others: rows) {
            suite.expect(climb.words == "That folder climbs out of its place. Type a folder inside the place.", "a folder that climbs, typed by hand, does not say Filer suggested it")
        } else { suite.expect(false, "a folder that climbs is refused") }
        suite.expect(e.store.planRows(runID: result.runID) == rows, "and a refusal changes nothing")
        guard rows.count == 2, case .failure(let clash) = FilerPlanEdit.applying(place: "o1", folder: rows[1].folder, name: rows[1].name, to: rows[0], places: places, others: rows) else { suite.expect(false, "two files with one name are refused"); return }
        suite.expect(clash.words == "Another file in this plan has this name in this folder.", "a name another row has is refused, in the plan's own words")
        let upper = FilerPlanEdit.applying(place: "o1", folder: rows[1].folder, name: rows[1].name.uppercased().replacingOccurrences(of: ".TXT", with: ".txt"), to: rows[0], places: places, others: rows)
        if case .failure = upper { suite.expect(true, "whatever its case") } else { suite.expect(false, "whatever its case") }
        let taken = e.outA.appendingPathComponent("Busy", isDirectory: true)
        try? FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        try? "there".write(to: taken.appendingPathComponent("here.txt"), atomically: true, encoding: .utf8)
        if case .failure(let why) = FilerPlanEdit.applying(place: "o1", folder: "Busy", name: "here.txt", to: rows[0], places: places, others: rows) {
            suite.expect(why.words == "A file with this name is already in that folder.", "a name taken on disk is refused: nothing overwrites")
        } else { suite.expect(false, "a name taken on disk is refused") }
    }

    private static func ticks(_ suite: TestSuite) {
        guard let e = env("ticks") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt", "b.txt", "c.txt"])
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let result = go(e, made)
        suite.expect(e.store.planRows(runID: result.runID).allSatisfy(\.ticked), "a row that can go starts ticked")
        guard let first = result.rows.first else { suite.expect(false, "rows"); return }
        e.store.setPlanTicks(runID: result.runID, fileIDs: [first.fileID], on: false)
        let rows = e.store.planRows(runID: result.runID)
        suite.expect(rows.filter(\.ticked).count == 2 && !rows[0].ticked, "an untick stays through a reload, on that row alone")
        e.store.setPlanTicks(runID: result.runID, fileIDs: [first.fileID], on: true)
        suite.expect(e.store.planRows(runID: result.runID).allSatisfy(\.ticked), "and it can be ticked again")
    }

    private static func row(_ id: Int64, _ folder: String, place: String = "o1", doing: FilerPlanRow.Doing = .place, problem: String? = nil) -> FilerBenchRow {
        FilerBenchRow(id: id, name: "f\(id).txt", planned: true, doing: doing, folder: folder, newName: "f\(id).txt", problem: problem, place: place, ticked: true)
    }

    private static func treeCounts(_ suite: TestSuite) {
        let rows = [row(1, "Finance/Banking/2026"), row(2, "Finance/Banking/2026"), row(3, "Finance/Taxes"), row(4, "Travel"), row(5, ""), row(6, "Travel", doing: .hold, problem: "Waits."), row(7, "", doing: .noHome)]
        let lines = FilerRunTree.lines(rows)
        func count(_ path: String) -> Int? {
            for line in lines { if case .folder(let found, _, _, let files, _) = line, found == path { return files } }
            return nil
        }
        suite.expect(count("Finance") == 3 && count("Finance/Banking") == 2 && count("Finance/Banking/2026") == 2 && count("Finance/Taxes") == 1 && count("Travel") == 1, "every level counts the rows under it")
        let tops = lines.reduce(0) { total, line in
            switch line {
            case .folder(let path, _, _, let files, _): return path.contains("/") ? total : total + files
            case .file(_, let depth): return depth == 0 ? total + 1 : total
            }
        }
        suite.expect(tops == rows.filter(\.isPlaced).count && tops == 5, "and the first level adds up to the rows that are placed (\(tops))")
        let fileLines = lines.filter { if case .file = $0 { return true }; return false }.count
        suite.expect(fileLines == 5, "every placed row is one line, and rows that wait are not in the tree")
        suite.expect(FilerPreviewFilter.folders(rows).reduce(0) { $0 + $1.files } == 5, "the folder filter's counts add up to the same")
        let edited = rows.map { $0.id == 4 ? row(4, "Finance/Taxes") : $0 }
        let moved = FilerRunTree.lines(edited)
        func movedCount(_ path: String) -> Int? {
            for line in moved { if case .folder(let found, _, _, let files, _) = line, found == path { return files } }
            return nil
        }
        suite.expect(movedCount("Finance/Taxes") == 2 && movedCount("Travel") == nil, "a hand edit moves the count with the row")
        let two = [row(1, "A", place: "o1"), row(2, "A", place: "o2")]
        let places = FilerRunTree.lines(two, placeNames: ["o1": "Sorted", "o2": "Second"])
        let names = places.compactMap { line -> String? in if case .folder(_, let name, _, _, _) = line { return name }; return nil }
        suite.expect(names == ["Second", "A", "Sorted", "A"], "with two places, each is a first level, so the same folder name stays two folders (\(names))")
    }

    /// Old Slice 7, acceptance 3: an edit makes the plan stale, and running again clears it.
    private static func stale(_ suite: TestSuite) {
        guard let e = env("stale") else { suite.expect(false, "the fixture opens"); return }
        defer { cleanup(e) }
        put(e.a, ["a.txt"])
        var rules = [FilerRule(id: "r1", text: "Keep it simple.", actions: [])]
        guard let made = setup(e, "f_a") else { suite.expect(false, "the folder can run"); return }
        let catchAll = FilerConfig().catchAllKey
        let result = go(e, made, rules: rules, catchAll: catchAll)
        func current(_ s: FilerWorkbenchSetup, _ all: [FilerRule], _ nothing: String = catchAll) -> String { s.planHash(allRules: all, picturesAllowed: false, home: e.dir.path, catchAll: nothing) }
        let run = e.store.planRun(id: result.runID)
        suite.expect(run?.planHash == current(made, rules), "a fresh plan is not stale")
        rules[0].text = "Keep it simpler."
        suite.expect(run?.planHash != current(made, rules), "a rule edit makes it stale")
        let again = go(e, made, rules: rules, catchAll: catchAll)
        suite.expect(e.store.planRun(id: again.runID)?.planHash == current(made, rules), "running again clears it")
        var changed = FilerConfig()
        changed.whenNothingFits.trashAfterDays = 7
        suite.expect(e.store.planRun(id: again.runID)?.planHash != current(made, rules, changed.catchAllKey), "so does a change to what happens when nothing fits")
        guard (try? e.prompts.save(id: "p_a", organizing: "A NEW PROMPT", reading: "READING-A")) != nil, let newer = setup(e, "f_a") else { suite.expect(false, "a new version"); return }
        suite.expect(e.store.planRun(id: again.runID)?.planHash != current(newer, rules), "and a new prompt version, for a template that follows the latest")
    }

    private static func filters(_ suite: TestSuite) {
        var renamed = row(1, "Finance/Taxes")
        renamed.newName = "new.txt"
        var fresh = row(2, "Travel")
        fresh.newFolder = true
        var edited = row(3, "Finance")
        edited.handEdited = true
        var stamped = row(4, "Travel")
        stamped.extras = [FilerPlannedAction(kind: "stamp", tag: "STAMP", line: "Stamped")]
        let waiting = row(5, "", doing: .hold, problem: "Waits.")
        let rows = [renamed, fresh, edited, stamped, waiting]
        let choices = FilerPreviewFilter.choices(rows)
        suite.expect(choices.map(\.id) == ["all", "renamed", "newFolder", "waiting", "edited", "stamp"], "a choice appears when rows are behind it, and a new kind brings its own (\(choices.map(\.id)))")
        suite.expect(choices.map(\.count) == [5, 1, 1, 1, 1, 1] && choices.last?.label == "Stamp", "with its count and name")
        suite.expect(FilerPreviewFilter.choices([]).map(\.id) == ["all"], "All is always there")
        suite.expect(rows.filter(FilerPreviewFilter(folder: "Finance").matches).map(\.id) == [1, 3], "a folder shows what lands in it or under it")
        suite.expect(rows.filter(FilerPreviewFilter(folder: "Travel", action: "stamp").matches).map(\.id) == [4], "and folder and action combine")
        suite.expect(FilerPreviewFilter.folders(rows).map(\.folder) == ["Finance", "Finance/Taxes", "Travel"], "the folders of the plan, in order")
        suite.expect(FilerPreviewLook.apply(16) == "Apply 16 Files" && FilerPreviewLook.apply(1) == "Apply 1 File" && FilerPreviewLook.apply(0) == "Apply", "the Apply button counts what is ticked")
    }
}
