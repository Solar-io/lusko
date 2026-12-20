// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice M5 (docs/lusko/WPN-FILER-REBUILD.md §0.3, acceptance 1 to 5): rules that say what they do, with `file` and `rename` as the first action kinds. Called from
// LuskoFilerTests.run. Expected values are HARDCODED and replies are scripted, so a passing test says nothing about the model. These prove mechanisms: an old rule loads,
// a rule that is off leaves the request, a kind that is off is neither offered nor accepted, a new kind is one type, and a run with no rules still proposes for every file.

import Foundation

/// A kind that exists only here, to show a new kind needs one type and one registry entry.
enum FilerStampAction: FilerActionKind {
    static let id = "stamp"
    static let title = "Stamp"
    static let note = "Stamps a file."
    static let unattended = false
    static let ruleFields = [FilerActionField(key: "ink", label: "Ink", hint: "red")]
    static var replySchema: [String: LuskoJSONValue] { ["stamp": LuskoAISchema.string()] }
    static let replyShape = #""stamp": "<word>""#
    static func promptLine(_ context: FilerRunContext) -> String { #"To stamp it: "stamp" is the word to stamp."# }
    static func isUsed(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Bool { !(reply["stamp"]?.stringValue ?? "").isEmpty }
    static func check(_ reply: LuskoJSONValue, _ context: FilerRunContext) -> Result<FilerPlannedAction, FilerActionProblem> {
        let word = reply["stamp"]?.stringValue ?? ""
        if word == "BAD" { return .failure(FilerActionProblem(words: "That stamp cannot be used.")) }
        return .success(FilerPlannedAction(kind: id, tag: "STAMP", line: "Stamped \(word)", values: ["stamp": word]))
    }
    static func ruleLine(_ action: FilerRuleAction) -> String { "Stamp it in \(action.values["ink"] ?? "black")" }
}

private final class ScriptedRun: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    var entry: @Sendable (String) -> [String: LuskoJSONValue]
    init(_ entry: @escaping @Sendable (String) -> [String: LuskoJSONValue]) { self.entry = entry }
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let ids = request.trace.fileIDs
        lock.withLock { seen.append(request) }
        let json: LuskoJSONValue = .object(["files": .array(ids.map { id in .object(["id": .string(id)].merging(entry(id)) { _, new in new }) }), "notes": .object(["summary": "S"])])
        return LuskoAIResponse(text: "", json: json, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoFilerActionsTests {
    static let caseNames = [
        "testExistingRulesLoadWithTheirTextAndFolder", "testARuleTurnedOffLeavesTheRequest", "testAKindNotEnabledIsNotOffered", "testANewKindIsOneType", "testNoRulesStillProposesForEveryFile",
        "testUnknownActionsAreNamedErrors", "testRulesAreSavedWithActions", "testInstructionsBecomeARuleOnce",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerActionsTests"
        suite.run("\(t).testExistingRulesLoadWithTheirTextAndFolder") { existingRules(suite) }
        suite.run("\(t).testARuleTurnedOffLeavesTheRequest") { ruleOff(suite) }
        suite.run("\(t).testAKindNotEnabledIsNotOffered") { kindOff(suite) }
        suite.run("\(t).testANewKindIsOneType") { newKind(suite) }
        suite.run("\(t).testNoRulesStillProposesForEveryFile") { noRules(suite) }
        suite.run("\(t).testUnknownActionsAreNamedErrors") { unknown(suite) }
        suite.run("\(t).testRulesAreSavedWithActions") { saving(suite) }
        suite.run("\(t).testInstructionsBecomeARuleOnce") { instructions(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var files: URL
        var place: FilerPlace
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-actions-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let files = dir.appendingPathComponent("watched", isDirectory: true), out = dir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, files: files, place: FilerPlace(key: "o1", path: out.path))
    }

    private static func cleanup(_ e: Env) { try? FileManager.default.removeItem(at: e.dir) }

    private static func file(_ e: Env, _ name: String) -> FilerFileRow? {
        let url = e.files.appendingPathComponent(name)
        try? "content".write(to: url, atomically: true, encoding: .utf8)
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f1", generation: e.store.beginScan())
        guard let row = e.store.row(path: url.path) else { return nil }
        _ = try? e.store.saveRecord(FilerRecord(fileKey: row.fileKey, forHash: FilerExtractor.hash(size: row.size, modified: row.modified), readHash: "rh", state: FilerReadState.content, text: "A document.", madeAt: 1))
        return row
    }

    private static func plan(_ e: Env, _ provider: ScriptedRun, _ rows: [FilerFileRow], rules: [FilerRule] = [], actions: [String] = FilerTemplate.defaultActions,
                             registry: FilerActionRegistry = .standard) -> (rows: [FilerPlanRow], runID: Int64) {
        let runner = FilerPlanRunner(store: e.store, provider: provider, providerID: "fake", model: "fake-model", places: [e.place], promptText: "PROMPT", rules: rules, enabledActions: actions, registry: registry,
                                     tree: { _ in [] }, account: "samtest", home: "/Users/tester")
        let result = Box<FilerPlanResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { result.value = await runner.run(rows: rows, purpose: "workbench", sourceName: "Downloads", outputName: "Sorted"); done.signal() }
        done.wait()
        if case .planned(let id, let planned, _)? = result.value { return (planned, id) }
        return ([], 0)
    }

    private static func schemaFields(_ value: LuskoJSONValue?) -> Set<String> {
        Set(value?["properties"]?["files"]?["items"]?["properties"]?.objectValue?.keys.map { $0 } ?? [])
    }

    private static func text(_ request: LuskoAIRequest?) -> String { request?.messages.map(\.text).joined(separator: "\n") ?? "" }

    // MARK: 1. an existing rule loads

    private static func existingRules(_ suite: TestSuite) {
        let json = #"""
        {"rules": [{"id": "f1", "kind": "filing", "text": "Receipts go in Documents/Home/Receipts.", "folder": "~/Documents/Home/Receipts"},
                   {"id": "n1", "kind": "naming", "text": "Name receipts Vendor - Date.", "example": "Home Depot - 2026-10-02.pdf", "on": false},
                   {"id": "f2", "kind": "filing", "text": "Software projects go in Developer."}]}
        """#
        guard let config = try? JSONDecoder().decode(FilerConfig.self, from: Data(json.utf8)) else { suite.expect(false, "the old shape decodes"); return }
        suite.expect(config.rules.map(\.text) == ["Receipts go in Documents/Home/Receipts.", "Name receipts Vendor - Date.", "Software projects go in Developer."], "the sentences are intact")
        suite.expect(config.rules.map(\.kind) == [.filing, .naming, .filing] && config.rules.map(\.on) == [true, false, true], "as are what each rule is and whether it is on")
        suite.expect(config.rules[0].folder == "~/Documents/Home/Receipts" && config.rules[1].example == "Home Depot - 2026-10-02.pdf" && config.rules[2].folder == nil, "the folder and example are intact")
        suite.expect(config.rules[0].actions == [FilerRuleAction(kind: "file", values: ["folder": "~/Documents/Home/Receipts"])], "a folder is a file action (\(config.rules[0].actions))")
        suite.expect(config.rules[1].actions == [FilerRuleAction(kind: "rename", values: ["example": "Home Depot - 2026-10-02.pdf"])], "an example is a rename action")
        guard let data = try? JSONEncoder().encode(config), let again = try? JSONDecoder().decode(FilerConfig.self, from: data) else { suite.expect(false, "it saves and loads"); return }
        suite.expect(again.rules == config.rules, "saved in the new shape, it loads the same")
        suite.expect(String(decoding: data, as: UTF8.self).contains(#""actions""#), "and it is the new shape that was saved")
        suite.expect(again.rulesetHash == config.rulesetHash, "Decide's hash does not change, so nothing is re-checked for this")
        let plain = FilerRule(id: "r_a1", text: "Receipts sit with the project they paid for.", actions: [FilerRuleAction(kind: "file", values: ["place": "o1", "folder": "Home-Improvement"]), FilerRuleAction(kind: "rename", values: ["example": "2026-07-22_Vendor_Item_11290-USD.pdf"])])
        let shape = #"{"id": "r_a1", "text": "Receipts sit with the project they paid for.", "on": true, "actions": [{"kind": "file", "place": "o1", "folder": "Home-Improvement"}, {"kind": "rename", "example": "2026-07-22_Vendor_Item_11290-USD.pdf"}]}"#
        suite.expect((try? JSONDecoder().decode(FilerRule.self, from: Data(shape.utf8))) == plain, "the plan's own rule reads as written")
        let state = FilerRulesState(config: config)
        suite.expect(state.rows.map(\.id) == ["f1", "n1", "f2"], "filing and naming are one list, in order")
        suite.expect(state.rows[0].chips == [FilerRuleChip(kind: "file", text: "Documents/Home/Receipts")] && state.rows[1].chips == [FilerRuleChip(kind: "rename", text: "Home Depot - 2026-10-02.pdf")], "each row has its action chips")
    }

    // MARK: 2. a rule that is off

    private static func ruleOff(_ suite: TestSuite) {
        guard let e = env("off") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let row = file(e, "a.txt") else { suite.expect(false, "row"); return }
        let provider = ScriptedRun { _ in ["do": "place", "place": "o1", "folder": "Docs"] }
        let on = FilerRule(id: "r1", text: "KEEP-THIS-RULE sentence", actions: [FilerRuleAction(kind: "file", values: ["folder": "/Users/tester/Documents/Home"]), FilerRuleAction(kind: "rename", values: ["example": "Vendor-example.pdf"])])
        var off = FilerRule(id: "r2", text: "DROP-THIS-RULE sentence", actions: [])
        off.on = false
        _ = plan(e, provider, [row], rules: [on, off])
        let sent = text(provider.requests.first)
        suite.expect(sent.contains("KEEP-THIS-RULE") && !sent.contains("DROP-THIS-RULE"), "the rule that is on goes and the one that is off does not")
        suite.expect(sent.contains("Name it like Vendor-example.pdf") && sent.contains("File it in"), "what a rule asks for goes with it")
        suite.expect(!sent.contains("/Users/tester"), "a folder in a rule is rewritten like every sentence of the person's: no account in the request")
        var setup = FilerWorkbenchSetup()
        setup.ruleIDs = nil
        suite.expect(setup.rules(from: [on, off]).map(\.id) == ["r1"], "a run's rules are the ones that are on")
        let before = FilerPlanHash.make(promptText: "p", rules: [on, off], actions: [], places: [], provider: "x", model: "m", settings: FilerOrganizeSettings())
        var edited = on
        edited.actions = [FilerRuleAction(kind: "file", values: ["folder": "Elsewhere"])]
        suite.expect(FilerPlanHash.make(promptText: "p", rules: [edited, off], actions: [], places: [], provider: "x", model: "m", settings: FilerOrganizeSettings()) != before, "a rule's actions are part of the plan")
    }

    // MARK: 3. a kind that is off

    private static func kindOff(_ suite: TestSuite) {
        let both = FilerOrganizePrompt.schema()
        suite.expect(schemaFields(both).isSuperset(of: ["place", "folder", "name"]), "with both kinds on the schema has their fields (\(schemaFields(both).sorted()))")
        let noRename = FilerOrganizePrompt.schema(kinds: FilerActionRegistry.standard.enabled(["file"]))
        suite.expect(!schemaFields(noRename).contains("name") && schemaFields(noRename).contains("place"), "a kind that is off is not in the schema")
        let noFile = FilerOrganizePrompt.schema(kinds: FilerActionRegistry.standard.enabled(["rename"]))
        suite.expect(!schemaFields(noFile).contains("place") && !schemaFields(noFile).contains("folder") && schemaFields(noFile).contains("name"), "for File too")
        let frame = FilerRequestFrame.system(for: .organize, nonce: "n", webTools: false, kinds: FilerActionRegistry.standard.enabled(["file"]))
        suite.expect(frame.contains(#""place""#) && !frame.contains("To rename it") && !frame.contains(#""name""#), "and it is not in the frame")

        guard let e = env("kindoff") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt"), let b = file(e, "b.txt") else { suite.expect(false, "rows"); return }
        let renames = ScriptedRun { id in id == String(a.id) ? ["do": "place", "place": "o1", "folder": "Docs", "name": "new-name.txt"] : ["do": "place", "place": "o1", "folder": "Docs"] }
        let planned = plan(e, renames, [a, b], actions: ["file"]).rows
        suite.expect(planned.count == 2 && planned[0].problem == "Filer used an action that is not turned on." && planned[0].doing == .hold, "a reply that renames with Rename off becomes a problem row")
        suite.expect(planned[1].problem == nil && planned[1].doing == .place, "and the row beside it survives")
        let sent = renames.requests.first
        suite.expect(!schemaFields(sent?.schema).contains("name") && schemaFields(sent?.schema).contains("place"), "the request a run sends offers only the kinds that are on (\(schemaFields(sent?.schema).sorted()))")
        suite.expect(!(sent?.messages.first?.text ?? "").contains("To rename it"), "in its frame too")
        let files = ScriptedRun { _ in ["do": "place", "place": "o1", "folder": "Docs", "name": "x.txt"] }
        let refused = plan(e, files, [a], actions: ["rename"]).rows
        suite.expect(refused.first?.problem == "Filer used an action that is not turned on.", "a reply that files with File off becomes a problem row")
        let named = ScriptedRun { _ in ["do": "place", "place": "o1", "folder": "Docs", "actions": .array([.string("stamp")])] }
        suite.expect(plan(e, named, [a]).rows.first?.problem == "Filer used an action that is not turned on.", "so does one that only names a kind that is off")
        let nowhere = ScriptedRun { _ in ["do": "place"] }
        suite.expect(plan(e, nowhere, [a], actions: ["rename"]).rows.first?.problem == "This template has File turned off, so this file has nowhere to go.", "with File off nothing leaves a place: the row says so")
        let holds = ScriptedRun { _ in ["do": "hold", "why": "Unsure"] }
        suite.expect(plan(e, holds, [a], actions: []).rows.first?.problem == nil, "leaving a file for the person needs no kind at all")
    }

    // MARK: 4. a new kind is one type

    private static func newKind(_ suite: TestSuite) {
        let registry = FilerActionRegistry.standard.adding(FilerStampAction.self)
        let on = registry.enabled(["file", "rename", "stamp"])
        suite.expect(schemaFields(FilerOrganizePrompt.schema(kinds: on)).contains("stamp"), "it appears in the schema")
        suite.expect(FilerRequestFrame.system(for: .organize, nonce: "n", webTools: false, kinds: on).contains(#"To stamp it: "stamp""#), "and the frame")
        suite.expect(!schemaFields(FilerOrganizePrompt.schema(kinds: registry.enabled(["file", "rename"]))).contains("stamp"), "and is gone when a template leaves it off")
        guard let e = env("newkind") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        guard let a = file(e, "a.txt"), let b = file(e, "b.txt") else { suite.expect(false, "rows"); return }
        let provider = ScriptedRun { id in id == String(a.id) ? ["do": "place", "place": "o1", "folder": "Docs", "stamp": "PAID"] : ["do": "place", "place": "o1", "folder": "Docs", "stamp": "BAD"] }
        let (planned, runID) = plan(e, provider, [a, b], actions: ["file", "rename", "stamp"], registry: registry)
        suite.expect(planned.first?.problem == nil && planned.first?.planned.contains { $0.kind == "stamp" } == true, "its reply field becomes a checked action")
        suite.expect(planned.last?.problem == "That stamp cannot be used.", "and it refuses for itself")
        let stored = e.store.planRows(runID: runID)
        let shown = stored.map { FilerBenchRow.make($0, root: nil) }
        suite.expect(shown.first?.extras == [FilerPlannedAction(kind: "stamp", tag: "STAMP", line: "Stamped PAID", values: ["stamp": "PAID"])], "the row Preview draws shows it, from the store (\(shown.first?.extras ?? []))")
        suite.expect(shown.first?.isPlaced == true, "and the file action beside it still places the row")
        let offRun = ScriptedRun { _ in ["do": "place", "place": "o1", "folder": "Docs", "stamp": "PAID"] }
        suite.expect(plan(e, offRun, [a], actions: ["file", "rename"], registry: registry).rows.first?.problem == "Filer used an action that is not turned on.", "off, its field is refused like any other")
        let rule = FilerRule(id: "r", text: "Stamp paid bills.", actions: [FilerRuleAction(kind: "stamp", values: ["ink": "red"])])
        let line = FilerOrganizePrompt.user(items: [], promptText: "p", rules: [rule], places: [], chosenSoFar: [], nonce: "0123abcd", today: Date(), account: "x", home: "/h", registry: registry)
        suite.expect(line.contains("Stamp it in red"), "and a rule's action reads through the kind")
        suite.expect(FilerStampAction.unattended == false && FilerFileAction.unattended && FilerRenameAction.unattended, "a kind says whether it may run unattended")
    }

    // MARK: 5. no rules

    private static func noRules(_ suite: TestSuite) {
        guard let e = env("norules") else { suite.expect(false, "the store opens"); return }
        defer { cleanup(e) }
        let rows = ["a.txt", "b.pdf", "c.txt", "d.md"].compactMap { file(e, $0) }
        suite.expect(rows.count == 4, "four rows")
        let provider = ScriptedRun { id in ["do": "place", "place": "o1", "folder": .string("Sorted/\(id)"), "why": "It fits."] }
        let planned = plan(e, provider, rows).rows
        suite.expect(planned.count == 4 && planned.allSatisfy { $0.doing == .place && $0.problem == nil && $0.destination != nil }, "a run with no rules proposes for every file")
        suite.expect(!text(provider.requests.first).contains("RULES from the person"), "and its request holds no rules section")
    }

    // MARK: named errors

    private static func unknown(_ suite: TestSuite) {
        func fails(_ json: String, _ word: String) -> Bool {
            do { _ = try JSONDecoder().decode(FilerConfig.self, from: Data(json.utf8)); return false } catch { return "\(error)".contains(word) }
        }
        suite.expect(fails(#"{"rules": [{"id": "r", "text": "t", "actions": [{"kind": "shell"}]}]}"#, "shell"), "an unknown kind on a rule is an error that names it")
        suite.expect(fails(#"{"rules": [{"id": "r", "text": "t", "actions": [{"kind": "file", "command": "rm"}]}]}"#, "command"), "so is a field a kind does not have")
        suite.expect(fails(#"{"rules": [{"id": "r", "text": "t", "actions": [{"folder": "x"}]}]}"#, "kind"), "and an action with no kind")
        suite.expect(fails(#"{"templates": [{"id": "t", "name": "n", "prompt": {"id": "p"}, "actions": ["shell"]}]}"#, "shell"), "and an unknown kind in a template")
        suite.expect(fails(#"{"rules": [{"id": "r", "kind": "trash", "text": "t"}]}"#, "trash"), "the first shape is as strict as it was")
    }

    // MARK: the sheet

    private static func saving(_ suite: TestSuite) {
        var saved: [FilerConfig] = []
        let model = FilerRulesModel(config: FilerConfig()) { saved.append($0) }
        let id = model.addSentence("Keep tax papers for seven years.")
        suite.expect(id != nil && model.state.rows.first?.actions == [] && model.state.rows.first?.chips == [], "a sentence with no folder in it asks for nothing: it only guides")
        let named = model.addSentence("Receipts go in Documents/Home/Receipts.")
        suite.expect(model.state.rows.last?.chips == [FilerRuleChip(kind: "file", text: "Documents/Home/Receipts")] && named != nil, "a sentence that names a folder gets its chip")
        let actions = [FilerRuleAction(kind: "file", values: ["folder": "Home/Receipts", "place": " "]), FilerRuleAction(kind: "rename", values: ["example": "Vendor - Date.pdf"])]
        suite.expect(model.saveRule(id: id, text: "Receipts sit with the project.", actions: actions) == id, "the sheet saves a sentence and its actions")
        suite.expect(saved.last?.rules.first?.text == "Receipts sit with the project." && saved.last?.rules.first?.actions.first?.values == ["folder": "Home/Receipts"], "an empty field is left out")
        suite.expect(saved.last?.rules.first?.example == "Vendor - Date.pdf" && model.state.rows.first?.chips.count == 2, "and both actions show")
        let count = saved.count
        suite.expect(model.saveRule(id: id, text: "x", actions: [FilerRuleAction(kind: "file", values: ["folder": "../../etc"])]) == nil && saved.count == count, "a folder that climbs is refused and nothing changes")
        suite.expect(model.notice?.contains("climbs") == true && model.notice?.contains("Filer suggested") == false, "in words for the person who typed it (\(model.notice ?? ""))")
        suite.expect(model.saveRule(id: nil, text: "x", actions: [FilerRuleAction(kind: "file", values: ["folder": "~/Library/Secret"])]) == nil, "a refused folder is refused here too")
        suite.expect(model.saveRule(id: nil, text: "x", actions: [FilerRuleAction(kind: "shell")]) == nil, "and an unknown kind")
        suite.expect(model.saveRule(id: nil, text: "  ", actions: []) == nil && model.notice == "Write a sentence first.", "a rule is a sentence")
        let fresh = model.saveRule(id: nil, text: "A new rule.", actions: [FilerRuleAction(kind: "rename")])
        suite.expect(fresh != nil && model.state.rows.count == 3, "a new rule is added")
        suite.expect(String(repeating: "x", count: 4_000).count <= FilerRuleEditing.maxTextCharacters && FilerRuleEditing.maxRules == 1_000, "the limits are the plan's: 4,000 characters and 1,000 rules")
    }

    private static func instructions(_ suite: TestSuite) {
        var config = FilerConfig()
        config.instructions = "K&D means my countertop business."
        let entry = FilerPromptEntry(id: "p_main", name: "My prompt", current: 1)
        guard let seeded = config.seedingDefaults(prompt: entry) else { suite.expect(false, "something to write"); return }
        suite.expect(seeded.instructions == nil && seeded.rules.first?.text == "K&D means my countertop business." && seeded.rules.first?.actions == [], "instructions become a rule with no actions")
        suite.expect(seeded.seedingDefaults(prompt: entry) == nil, "once")
    }
}
