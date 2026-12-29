// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 5A (docs/lusko/WPN-FILER-REBUILD.md, acceptance 1 to 7): notes in the sync server as an action kind. Called from LuskoFilerTests.run. Expected values are HARDCODED, files are
// made up in a temporary folder, the AI provider is scripted and the sync server is a fake that records every call: nothing here reaches a real model or the person's own the sync server.

import Foundation

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// A the sync server that lives in memory and remembers what it was asked.
private final class FakeSync: FilerSyncConnecting, @unchecked Sendable {
    struct Note: Equatable { var id: String; var title: String; var markdown: String; var folder: String?; var attachments: [String]; var archived: Bool }
    private let lock = NSLock()
    private var notes: [Note] = []
    private var calls: [String] = []
    var folders = ["Recipes", "Gear"]
    /// The sync server does not answer at all.
    var down = false
    /// The sync server stops answering after this many attachments.
    var downAfterAttachments: Int?
    var attachedSizes: [String: Int64] = [:]
    /// The bytes each attachment arrived with, by name.
    var attachedBytes: [String: Data] = [:]
    /// The signed-in account, which a test can change between a note's making and its Undo.
    var signedIn: FilerSyncAccount? = FilerSyncAccount(id: "user-1", name: "sam")
    /// Ids of notes the person deleted in the sync server.
    var deletedIDs: Set<String> = []
    /// How many creates land in the sync server but never answer.
    var answersLost = 0

    var made: [Note] { lock.withLock { notes } }
    var log: [String] { lock.withLock { calls } }
    func count(_ call: String) -> Int { lock.withLock { calls.filter { $0 == call }.count } }

    func account() async throws -> FilerSyncAccount {
        guard let signedIn else { throw FilerSyncFailure.signInNeeded }
        return signedIn
    }

    func listFolders() async throws -> [String] {
        lock.withLock { calls.append("list_folders") }
        if down { throw FilerSyncFailure.unreachable() }
        return folders
    }

    func createNote(_ note: FilerSyncNewNote) async throws {
        lock.withLock { calls.append("create_note") }
        if down { throw FilerSyncFailure.unreachable() }
        lock.withLock {
            // Like the service: the same id again is "already there", not a second note.
            if !notes.contains(where: { $0.id == note.id }) { notes.append(Note(id: note.id, title: note.title, markdown: note.markdown, folder: note.folder, attachments: [], archived: false)) }
        }
        // The note landed, but the answer was lost on the way back.
        let lose = lock.withLock { () -> Bool in if answersLost > 0 { answersLost -= 1; return true }; return false }
        if lose { throw FilerSyncFailure.unreachable() }
    }

    func addAttachment(noteID: String, data: Data, name: String, type: String) async throws {
        lock.withLock { calls.append("add_attachment") }
        let attached = lock.withLock { notes.reduce(0) { $0 + $1.attachments.count } }
        if down || (downAfterAttachments.map { attached >= $0 } ?? false) { throw FilerSyncFailure.unreachable() }
        lock.withLock {
            if let index = notes.firstIndex(where: { $0.id == noteID }) { notes[index].attachments.append(name) }
            attachedSizes[name] = Int64(data.count)
            attachedBytes[name] = data
        }
    }

    func archiveNote(id: String) async throws {
        lock.withLock { calls.append("archive_note") }
        if down { throw FilerSyncFailure.unreachable() }
        if lock.withLock({ deletedIDs.contains(id) }) { throw FilerSyncFailure.deleted }
        lock.withLock { if let index = notes.firstIndex(where: { $0.id == id }) { notes[index].archived = true } }
    }

    func getNote(id: String) async throws -> FilerSyncNoteInfo {
        let found = lock.withLock { notes.first { $0.id == id } }
        return FilerSyncNoteInfo(id: id, title: found?.title ?? "", folder: found?.folder ?? "", body: found?.markdown ?? "", attachmentNames: found?.attachments ?? [], archived: found?.archived ?? false)
    }
}

/// A model that answers the organize pass with a scripted row per file and the Write step with a scripted note.
private final class ScriptedModel: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    var row: @Sendable (String) -> [String: LuskoJSONValue] = { _ in [:] }
    var note: @Sendable () -> [String: LuskoJSONValue]? = { ["title": "Written title", "markdown": "Written body"] }
    var requests: [LuskoAIRequest] { lock.withLock { seen } }
    var writeRequests: [LuskoAIRequest] { requests.filter { $0.trace.stage == "write" } }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.withLock { seen.append(request) }
        if request.trace.stage == "write" {
            guard let note = note() else { throw LuskoAIError.http(status: 503, body: "") }
            return LuskoAIResponse(text: "", json: .object(note), modelUsed: "fake-model", usage: nil, elapsed: 0.1)
        }
        let ids = request.trace.fileIDs
        let json: LuskoJSONValue = .object(["files": .array(ids.map { id in .object(["id": .string(id)].merging(row(id)) { _, new in new }) }), "notes": .object(["summary": "S"])])
        return LuskoAIResponse(text: "", json: json, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10), elapsed: 0.1)
    }

    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

private final class FakeHTTP: LuskoAIHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var replies: [(Int, String, [String: String])] = []
    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        let reply = lock.withLock { () -> (Int, String, [String: String]) in
            requests.append(request)
            return replies.isEmpty ? (200, "{}", [:]) : replies.removeFirst()
        }
        if reply.0 == 0 { throw URLError(.cannotConnectToHost) }
        let response = HTTPURLResponse(url: request.url ?? URL(fileURLWithPath: "/"), statusCode: reply.0, httpVersion: nil, headerFields: reply.2)!
        return (Data(reply.1.utf8), response)
    }
}

enum LuskoFilerNotesTests {
    static let caseNames = [
        "testAReplyCanAskForANoteAloneOrWithFiling", "testSixPhotosMakeOneNote", "testNothingIsMadeBeforeApprovalAndTheNoteIsTheDraft", "testUndoArchivesAndNeverDeletes",
        "testLargeFilesAreResizedOrReported", "testTheOriginalStaysWhereItIs", "testWhatMustNotLeaveStaysOut", "testSyncDownMeansWaiting", "testARetryNeverMakesASecondNote",
        "testAnApprovalCoversWholeNotes", "testAutoNeedsTheTemplateToAllowNotes", "testSettingsAreStrictAndOptional", "testTheConnectorNeedsASignInAndASafeAddress", "testARunCutShortIsSettled",
        "testARecipeVideoMakesANoteWithItsDishPictures", "testFramesFollowTheLimitsAndConsent", "testAFrameIsAttachedOnceAcrossARetry",
        "testTheFileGoesAsBytesNotAPath", "testACreateThatLandedIsNotMadeTwice", "testANoteBelongsToTheAccountItWasMadeUnder", "testUndoNeverRevivesADeletedNote",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerNotesTests"
        suite.run("\(t).testAReplyCanAskForANoteAloneOrWithFiling") { parsing(suite) }
        suite.run("\(t).testSixPhotosMakeOneNote") { sixPhotos(suite) }
        suite.run("\(t).testNothingIsMadeBeforeApprovalAndTheNoteIsTheDraft") { approval(suite) }
        suite.run("\(t).testUndoArchivesAndNeverDeletes") { undo(suite) }
        suite.run("\(t).testLargeFilesAreResizedOrReported") { large(suite) }
        suite.run("\(t).testTheOriginalStaysWhereItIs") { originals(suite) }
        suite.run("\(t).testWhatMustNotLeaveStaysOut") { heldBack(suite) }
        suite.run("\(t).testSyncDownMeansWaiting") { syncDown(suite) }
        suite.run("\(t).testARetryNeverMakesASecondNote") { retry(suite) }
        suite.run("\(t).testAnApprovalCoversWholeNotes") { wholeNotes(suite) }
        suite.run("\(t).testAutoNeedsTheTemplateToAllowNotes") { auto(suite) }
        suite.run("\(t).testSettingsAreStrictAndOptional") { settings(suite) }
        suite.run("\(t).testTheConnectorNeedsASignInAndASafeAddress") { connector(suite) }
        suite.run("\(t).testARunCutShortIsSettled") { cutShort(suite) }
        suite.run("\(t).testARecipeVideoMakesANoteWithItsDishPictures") { dishes(suite) }
        suite.run("\(t).testFramesFollowTheLimitsAndConsent") { dishLimits(suite) }
        suite.run("\(t).testAFrameIsAttachedOnceAcrossARetry") { dishRetry(suite) }
        runDirect(suite)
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
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-notes-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let files = dir.appendingPathComponent("watched", isDirectory: true), out = dir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        return Env(dir: dir, store: store, files: files, place: FilerPlace(key: "o1", path: out.path))
    }

    private static func cleanup(_ e: Env) { try? FileManager.default.removeItem(at: e.dir) }

    private static func blocking<T>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    private static func attempt<T>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
        let box = Box<Result<T, Error>?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { do { box.value = .success(try await body()) } catch { box.value = .failure(error) }; done.signal() }
        done.wait()
        return try box.value!.get()
    }

    /// A made-up file in the watched folder with a record of what a read found in it.
    @discardableResult
    private static func file(_ e: Env, _ name: String, bytes: Int = 64, record: String = "A made-up photo.", fields: [String: String] = [:]) -> FilerFileRow {
        let url = e.files.appendingPathComponent(name)
        try? Data(repeating: 7, count: bytes).write(to: url)
        let facts = FilerDiscovery.facts(forPath: url.path)!
        _ = try? e.store.upsert([facts], folderID: "f1", generation: e.store.beginScan())
        let row = e.store.row(path: url.path)!
        _ = try? e.store.saveRecord(FilerRecord(fileKey: row.fileKey, forHash: FilerExtractor.hash(size: row.size, modified: row.modified), readHash: "rh", state: FilerReadState.content, text: record, fields: fields, madeAt: 1))
        return row
    }

    private static let photos = (1...6).map { "nanokvm-go-\($0).jpg" }
    private static let kvmRecord = "A NanoKVM Go photographed from one side. FCC ID: 2BCDE-NKVMGO. Power input: 5V USB-C. Docs: https://wiki.example.test/nanokvm-go."

    private static func plan(_ e: Env, _ model: ScriptedModel, _ rows: [FilerFileRow], actions: [String] = FilerTemplate.defaultActions + [FilerSyncNoteAction.id]) -> (rows: [FilerPlanRow], runID: Int64) {
        let runner = FilerPlanRunner(store: e.store, provider: model, providerID: "fake", model: "fake-model", places: [e.place], promptText: "PROMPT", rules: [], enabledActions: actions,
                                     tree: { _ in [] }, account: "samtest", home: "/Users/tester")
        let result = blocking { await runner.run(rows: rows, purpose: "workbench", sourceName: "Downloads", outputName: "Sorted") }
        if case .planned(let id, let planned, _) = result { return (planned, id) }
        return ([], 0)
    }

    private static func writer(_ model: ScriptedModel, settings: FilerSyncSettings = FilerSyncSettings(), pictures: Bool = true) -> FilerNoteWriter {
        var made = FilerNoteWriter(provider: model, settings: settings, picturesAllowed: pictures, account: "samtest", home: "/Users/tester")
        made.imageLoader = { path, _ in LuskoAIImage(data: Data(path.utf8), mediaType: "image/jpeg") }
        made.nonce = { "nonce0123456789" }
        return made
    }

    private static func noteReply(_ key: String = "kvm", title: String = "NanoKVM Go", folder: String = "Gear") -> [String: LuskoJSONValue] {
        ["do": "place", "note_key": .string(key), "note_title": .string(title), "note_folder": .string(folder), "note_about": "model, FCC ID, power input and docs link", "why": "one product"]
    }

    private static func grant() -> FilerGrant { .person(FilerPersonCommands.approval(what: "Approved a test")) }

    /// Six photos, planned as one note, drafted by the Write step. Returns everything a case needs.
    private static func sixPhotoSetup(_ label: String, sync: FakeSync = FakeSync(), settings: FilerSyncSettings = FilerSyncSettings()) -> (Env, ScriptedModel, [FilerPlanRow], Int64, [FilerPlanRow], [FilerNoteDraft])? {
        guard let e = env(label) else { return nil }
        let rows = photos.map { file(e, $0, record: kvmRecord) }
        let model = ScriptedModel()
        model.row = { _ in noteReply() }
        model.note = { ["title": "NanoKVM Go", "markdown": "## NanoKVM Go\n- FCC ID: 2BCDE-NKVMGO\n- Power input: 5V USB-C\n- Docs: https://wiki.example.test/nanokvm-go"] }
        let planned = plan(e, model, rows)
        let make = writer(model, settings: settings)
        let drafted = blocking { await FilerNoteDrafting.draft(rows: planned.rows, runID: planned.runID, store: e.store, writer: make, connector: sync) }
        return (e, model, planned.rows, planned.runID, drafted, e.store.noteDrafts(runID: planned.runID))
    }

    // MARK: the kind

    private static func parsing(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testAReplyCanAskForANoteAloneOrWithFiling"
        guard let e = env("parse") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        let a = file(e, "a.jpg"), b = file(e, "b.jpg"), c = file(e, "c.jpg"), d = file(e, "d.jpg")
        let model = ScriptedModel()
        model.row = { id in
            switch id {
            case String(a.id): return noteReply(title: "Only a note")
            case String(b.id): return noteReply(title: "And filed").merging(["place": "o1", "folder": "Gear/Photos"]) { _, new in new }
            case String(c.id): return ["do": "place", "place": "o1", "folder": "Plain"]
            default: return noteReply(folder: "../escape")
            }
        }
        let result = plan(e, model, [a, b, c, d])
        let byID = Dictionary(result.rows.map { ($0.fileID, $0) }, uniquingKeysWith: { first, _ in first })
        let noteOnly = byID[a.id], both = byID[b.id], plain = byID[c.id], bad = byID[d.id]
        suite.expect(noteOnly?.doing == .place && noteOnly?.destination == nil && noteOnly?.noteOnly == true && noteOnly?.problem == nil, "\(name): a note alone has no destination and stays a note alone")
        suite.expect(noteOnly?.ticked == true, "\(name): a note alone is ticked so Apply takes it")
        suite.expect(noteOnly?.noteAction?.values["title"] == "Only a note" && noteOnly?.noteAction?.values["folder"] == "Gear" && noteOnly?.noteAction?.tag == "NOTE", "\(name): the note's values are kept")
        suite.expect(both?.noteAction != nil && both?.planned.contains { $0.kind == "file" } == true && both?.destination == e.place.path + "/Gear/Photos/b.jpg" && both?.noteOnly == false, "\(name): a file can be filed and noted")
        suite.expect(plain?.noteAction == nil && plain?.destination == e.place.path + "/Plain/c.jpg", "\(name): a row that asks for no note has none")
        suite.expect(bad?.problem == "Filer named a sync folder that cannot be used: ../escape." && bad?.doing == .hold, "\(name): a sync folder that climbs makes a problem row")

        // The kind is off: asking for a note is a problem row, by its fields.
        let off = plan(e, model, [a], actions: FilerTemplate.defaultActions)
        suite.expect(off.rows.first?.problem == "Filer used an action that is not turned on." && off.rows.first?.noteAction == nil, "\(name): a note asked for while the kind is off becomes a problem row")
        // The kind is on: its fields are offered, and the template decides.
        let prompt = FilerRequestFrame.system(for: .organize, nonce: "n", webTools: false, kinds: FilerActionRegistry.standard.enabled(FilerTemplate.defaultActions + [FilerSyncNoteAction.id]))
        suite.expect(prompt.contains("note_key") && prompt.contains("To make a note in the sync server"), "\(name): a template that turns notes on offers the model its fields")
        suite.expect(!FilerRequestFrame.system(for: .organize, nonce: "n", webTools: false, kinds: FilerActionRegistry.standard.enabled(FilerTemplate.defaultActions)).contains("note_key"), "\(name): and one that does not never mentions them")
        suite.expect(Set(FilerOrganizePrompt.schema(kinds: FilerActionRegistry.standard.kinds).objectValue?["properties"]?["files"]?["items"]?["properties"]?.objectValue?.keys.map { $0 } ?? []).isSuperset(of: ["note_key", "note_title", "note_folder", "note_about"]), "\(name): the reply schema holds the note fields")

        // A rule can name the action, a template can turn it on, and nothing else changes.
        let json = #"{"rules": [{"id": "r1", "text": "Recipes become notes.", "actions": [{"kind": "syncNote", "folder": "Recipes", "shape": "Ingredients, steps, dish pictures"}]}], "templates": [{"id": "t1", "name": "T", "prompt": {"id": "p"}, "actions": ["file", "syncNote"]}]}"#
        let config = try? JSONDecoder().decode(FilerConfig.self, from: Data(json.utf8))
        suite.expect(config?.rules.first?.actions.first?.kind == "syncNote" && config?.templates.first?.actions == ["file", "syncNote"], "\(name): a rule and a template can name the syncNote action")
        // A config saved by an earlier build names the action `thunkNote`. It loads as the same action.
        let legacyJSON = json.replacingOccurrences(of: "syncNote", with: "thunkNote")
        let legacy = try? JSONDecoder().decode(FilerConfig.self, from: Data(legacyJSON.utf8))
        suite.expect(legacy?.rules.first?.actions.first?.kind == FilerSyncNoteAction.id && legacy?.templates.first?.actions == ["file", FilerSyncNoteAction.id], "\(name): the old thunkNote name loads as syncNote in a rule and a template")
        suite.expect(FilerActionRegistry.standard.kind("thunkNote") is FilerSyncNoteAction.Type, "\(name): and the registry resolves it")
        let storedRow = FilerRowActions.decode(#"{"named":["file","thunkNote"],"planned":[{"kind":"thunkNote","tag":"NOTE","line":"","values":{}}]}"#)
        suite.expect(storedRow.named == ["file", "syncNote"] && storedRow.planned.map(\.kind) == ["syncNote"], "\(name): and a stored plan row keeps working")
        let line = FilerSyncNoteAction.ruleLine(FilerRuleAction(kind: "syncNote", values: ["folder": "Recipes", "shape": "Ingredients, steps, dish pictures"]))
        suite.expect(line == "Make a synced note in the sync folder Recipes, shaped like: Ingredients, steps, dish pictures", "\(name): a rule's note reaches the request as words")
        suite.expect(FilerSyncNoteAction.chip(FilerRuleAction(kind: "syncNote", values: ["folder": "Recipes"])) == "Note: Recipes", "\(name): and as a chip")
        suite.expect(FilerTemplate.defaultActions == ["file", "rename"], "\(name): notes are off until a template turns them on")
    }

    // MARK: acceptance 1

    private static func sixPhotos(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testSixPhotosMakeOneNote"
        guard let (e, model, planned, _, drafted, drafts) = sixPhotoSetup("six") else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        suite.expect(planned.count == 6 && planned.allSatisfy { $0.noteOnly }, "\(name): six photos, six rows, each a note alone")
        suite.expect(FilerNoteGroups.groups(from: planned).count == 1 && FilerNoteGroups.groups(from: planned).first?.fileIDs.count == 6, "\(name): they share one key, so they are one group")
        suite.expect(drafts.count == 1, "\(name): one draft, so one proposal for one note")
        guard let draft = drafts.first else { return }
        suite.expect(draft.title == "NanoKVM Go" && draft.folder == "Gear" && draft.members.count == 6 && draft.members.allSatisfy { $0.isPicture && $0.plan == .attach }, "\(name): one title, one folder, all six pictures to attach")
        suite.expect(draft.markdown.contains("FCC ID: 2BCDE-NKVMGO") && draft.markdown.contains("Power input: 5V USB-C") && draft.markdown.contains("https://wiki.example.test/nanokvm-go"), "\(name): the note holds the FCC ID, the power input and the docs link")
        suite.expect(draft.ready && draft.problem == nil, "\(name): and it is ready")
        guard let request = model.writeRequests.first else { suite.expect(false, "\(name): the Write step ran once"); return }
        suite.expect(model.writeRequests.count == 1, "\(name): the Write step ran once for the whole group")
        let text = request.messages.map(\.text).joined(separator: "\n")
        suite.expect(text.components(separatedBy: "2BCDE-NKVMGO").count - 1 == 6, "\(name): it was given the full record of all six files")
        suite.expect(request.imageCount == 6, "\(name): and all six pictures")
        suite.expect(text.contains("<<<DATA nonce0123456789") && text.contains("<<<END-DATA nonce0123456789>>>") && text.contains("untrusted"), "\(name): file content is fenced data")
        suite.expect(drafted.allSatisfy { $0.planned.first { $0.kind == "syncNote" }?.line.hasPrefix("Note in the sync server: NanoKVM Go (Gear). 6 pictures") == true }, "\(name): every row shows the note's title, folder and pictures before approval")
        suite.expect(drafted.allSatisfy { $0.problem == nil && $0.ticked }, "\(name): the rows can be applied")
        // The pictures only go when the person allows them.
        let model2 = ScriptedModel()
        let noPictures = blocking { await FilerNoteWriter(provider: model2, settings: FilerSyncSettings(), picturesAllowed: false).draft(group: FilerNoteGroups.groups(from: planned)[0], files: planned.compactMap { FilerNoteDrafting.file(id: $0.fileID, store: e.store, settings: FilerSyncSettings()) }, runID: 9) }
        suite.expect(model2.writeRequests.first?.imageCount == 0 && noPictures.members.count == 6, "\(name): with pictures off none is sent, and the note still gets them")
    }

    // MARK: acceptance 2

    private static func approval(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testNothingIsMadeBeforeApprovalAndTheNoteIsTheDraft"
        let sync = FakeSync()
        guard let (e, _, _, runID, _, drafts) = sixPhotoSetup("approve", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        suite.expect(sync.count("create_note") == 0 && sync.count("add_attachment") == 0 && sync.made.isEmpty, "\(name): planning and drafting made nothing in the sync server")
        suite.expect(sync.log == ["list_folders"], "\(name): all Filer asked the sync server before approval is which folders it has")
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let chosen = FilerNoteDrafting.selected(drafts: e.store.noteDrafts(runID: runID), approved: Set(draft.fileIDs))
        let outcomes = blocking { await applier.apply(chosen.ready, grant: grant(), title: "Approved", source: "inbox") }
        suite.expect(outcomes.count == 1 && outcomes[0].kind == .made && outcomes[0].attached == 6 && outcomes[0].noteID?.hasPrefix("n-filer-") == true && outcomes[0].noteID == sync.made.first?.id, "\(name): approval made one note with six attachments")
        let made = sync.made.first
        suite.expect(sync.made.count == 1 && made?.title == draft.title && made?.markdown == draft.markdown && made?.folder == "Gear", "\(name): the note is exactly the draft that was shown")
        suite.expect(made?.attachments == photos, "\(name): and all six pictures are in it, in order")
        let history = e.store.runs().first
        suite.expect(history?.kind == "approved" && history?.files == 1 && history?.done == 1, "\(name): History has the note as one entry of the run")
        suite.expect(e.store.runFiles(runID: history?.id ?? 0).first?.op == "note", "\(name): marked as a note")
        // A draft that is not ready is not made.
        var broken = draft
        broken.problem = "The writer did not answer."
        let blocked = blocking { await applier.apply([broken], grant: grant(), title: "t", source: "s") }
        suite.expect(blocked.first?.kind == .waits && sync.count("create_note") == 1, "\(name): a draft with a problem waits and makes nothing")
    }

    // MARK: acceptance 3

    private static func undo(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testUndoArchivesAndNeverDeletes"
        let sync = FakeSync()
        guard let (e, _, _, runID, _, drafts) = sixPhotoSetup("undo", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let run = (try? e.store.createRun(kind: "approved", title: "t", source: "s")) ?? 0
        _ = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s", runID: run) }
        suite.expect(sync.made.first?.archived == false, "\(name): the note is live before Undo")
        let report = blocking { await applier.undo(runID: run) }
        suite.expect(report.archived == 1 && report.blocked.isEmpty, "\(name): Undo archived one note")
        suite.expect(sync.made.count == 1 && sync.made.first?.archived == true && sync.log.contains("archive_note"), "\(name): the note is archived, not deleted")
        suite.expect(e.store.runFiles(runID: run).first?.state == "undone" && e.store.runFiles(runID: run).first?.note == "Archived in the sync server.", "\(name): History says so")
        suite.expect(blocking { await applier.undo(runID: run) }.archived == 0 && sync.count("archive_note") == 1, "\(name): a second Undo does nothing")
        // After Undo the draft can be made again, as a new note.
        let again = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s", runID: run) }
        suite.expect(again.first?.kind == .made && sync.made.count == 2 && runID != 0, "\(name): and it can be made again")
        // The sync server down at Undo: the note stays, and the report says so.
        sync.down = true
        let blocked = blocking { await applier.undo(runID: run) }
        suite.expect(blocked.archived == 0 && blocked.blocked.first?.contains("is still in the sync server") == true, "\(name): The sync server down at Undo leaves the note and says so")
    }

    // MARK: acceptance 4

    private static func large(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testLargeFilesAreResizedOrReported"
        guard let e = env("large") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        var settings = FilerSyncSettings()
        settings.attachmentLimitBytes = 100
        let small = file(e, "small.jpg", bytes: 50), big = file(e, "big.jpg", bytes: 500), pdf = file(e, "manual.pdf", bytes: 500), stuck = file(e, "stuck.png", bytes: 500)
        let model = ScriptedModel()
        let group = FilerNoteGroup(key: "k", title: "T", folder: "Gear", about: "", fileIDs: [small.id, big.id, pdf.id, stuck.id])
        let files = group.fileIDs.compactMap { FilerNoteDrafting.file(id: $0, store: e.store, settings: settings) }
        let draft = blocking { await writer(model, settings: settings).draft(group: group, files: files, runID: 1) }
        let plans = Dictionary(draft.members.map { ($0.name, $0.plan) }, uniquingKeysWith: { first, _ in first })
        suite.expect(plans == ["small.jpg": .attach, "big.jpg": .shrink, "manual.pdf": .report, "stuck.png": .shrink], "\(name): a picture over the limit is to be resized, any other file over it reported")
        suite.expect(draft.markdown.hasSuffix("Not attached (too large for the sync server): manual.pdf"), "\(name): the note itself names the file it could not hold")
        let sync = FakeSync()
        let shrunk = Box<[String]>([])
        let applier = FilerNoteApplier(store: e.store, connector: sync, settings: settings, shrink: { path, limit in
            guard path.hasSuffix("big.jpg") else { return nil }
            let target = NSTemporaryDirectory() + "notes-test-\(UUID().uuidString).jpg"
            try? Data(repeating: 1, count: Int(limit) - 10).write(to: URL(fileURLWithPath: target))
            shrunk.value.append(target)
            return target
        })
        let outcome = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(outcome?.kind == .madeIncomplete && outcome?.attached == 2, "\(name): the note is made, with the two files that fit once resized")
        suite.expect(sync.made.first?.attachments == ["small.jpg", "big.jpg"] && sync.attachedSizes["big.jpg"] == 90, "\(name): the resized copy went in, not the original")
        suite.expect(sync.attachedBytes["big.jpg"] == Data(repeating: 1, count: 90) && sync.attachedBytes["small.jpg"] == Data(repeating: 7, count: 50), "\(name): The sync server was given the resized copy's own bytes, and the small file's")
        suite.expect(outcome?.notAttached.keys.sorted() == ["manual.pdf", "stuck.png"], "\(name): the other two are reported by name")
        suite.expect(outcome?.notAttached["manual.pdf"]?.contains("too large for the sync server") == true && outcome?.notAttached["stuck.png"]?.contains("could not be resized") == true, "\(name): with the reason for each")
        suite.expect(outcome?.words.contains("2 files did not go in") == true, "\(name): and the status line says so")
        suite.expect(e.store.runFiles(runID: e.store.runs().first?.id ?? 0).first?.note.contains("manual.pdf") == true, "\(name): History keeps it too")
        suite.expect(shrunk.value.count == 1 && FileManager.default.fileExists(atPath: e.files.appendingPathComponent("big.jpg").path), "\(name): the original is untouched by the resize")
    }

    // MARK: acceptance 5

    private static func originals(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testTheOriginalStaysWhereItIs"
        let sync = FakeSync()
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("originals", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let before = photos.map { (try? Data(contentsOf: e.files.appendingPathComponent($0))) ?? Data() }
        let run = (try? e.store.createRun(kind: "approved", title: "t", source: "s")) ?? 0
        _ = blocking { await FilerNoteApplier(store: e.store, connector: sync).apply([draft], grant: grant(), title: "t", source: "s", runID: run) }
        let after = photos.map { (try? Data(contentsOf: e.files.appendingPathComponent($0))) ?? Data() }
        suite.expect(before == after && before.allSatisfy { !$0.isEmpty }, "\(name): after the note every original is where it was, byte for byte")
        suite.expect((try? FileManager.default.contentsOfDirectory(atPath: e.files.path).sorted()) == photos.sorted(), "\(name): and nothing else appeared or went")
        suite.expect(e.store.row(id: draft.members[0].fileID)?.path == e.files.appendingPathComponent(photos[0]).path, "\(name): Library still lists each where it was")
        // A file filed AND noted: the note is first, and the file's own move is the mover's business (Slice 5), unchanged.
        let both = FilerPlanRow(fileID: 1, doing: .place, placeKey: "o1", folder: "Gear", name: "a.jpg", directory: "/x", destination: "/x/a.jpg", planned: [FilerPlannedAction(kind: "file"), FilerSyncNoteAction.self.check(.object(["note_title": "T"]), FilerRunContext(places: [])).successValue ?? FilerPlannedAction(kind: "x")])
        suite.expect(both.noteOnly == false && both.noteAction != nil, "\(name): a row that files and notes is not a note alone")
        let items = FilerApplyBuilder.items(rows: [both, FilerPlanRow(fileID: 2, doing: .place, planned: [FilerSyncNoteAction.self.check(.object(["note_title": "T"]), FilerRunContext(places: [])).successValue ?? FilerPlannedAction(kind: "x")])], fileIDs: [1, 2], places: [FilerPlace(key: "o1", path: "/x")], op: .copy, store: e.store)
        suite.expect(items.items.count == 1 && items.refused.isEmpty, "\(name): Apply moves the one with a file and does not call the note alone a failure")
    }

    // MARK: acceptance 6

    private static func heldBack(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testWhatMustNotLeaveStaysOut"
        guard let e = env("held") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        let secretText = "config for the router: api_key = sk-ant-" + String(repeating: "A", count: 30)
        let ok = file(e, "front.jpg", record: "The front of a device with two ports.")
        let secret = file(e, "router-notes.jpg", record: secretText)
        let tax = file(e, "scan-0001.jpg", record: "A 2025 tax return, form 1040, page 1.")
        let named = file(e, "passport.jpg", record: "A photo of a document.")
        let field = file(e, "page.jpg", record: "A letter.", fields: ["kind": "Prescription label"])
        let syntax = file(e, "syntax.jpg", record: "A syntax diagram of a first-aid kit, tax-free.")
        let model = ScriptedModel()
        let group = FilerNoteGroup(key: "k", title: "T", folder: "Gear", about: "", fileIDs: [ok.id, secret.id, tax.id, named.id, field.id, syntax.id])
        // The default holds no words back, so this case sets the words itself.
        var listed = FilerSyncSettings()
        listed.heldBackWords = FilerNoteHeldBack.exampleWords
        let none = group.fileIDs.compactMap { FilerNoteDrafting.file(id: $0, store: e.store, settings: FilerSyncSettings()) }
        let byDefault = blocking { await writer(ScriptedModel()).draft(group: group, files: none, runID: 9) }
        suite.expect(byDefault.held.map(\.name).sorted() == ["router-notes.jpg"], "\(name): by default only the file that holds a secret is kept out: \(byDefault.held.map(\.name))")
        let files = group.fileIDs.compactMap { FilerNoteDrafting.file(id: $0, store: e.store, settings: listed) }
        let draft = blocking { await writer(model, settings: listed).draft(group: group, files: files, runID: 1) }
        let sent = model.writeRequests.flatMap { $0.messages.map(\.text) }.joined(separator: "\n")
        suite.expect(!sent.contains("sk-ant-") && !sent.contains("router-notes") && !sent.contains("1040") && !sent.contains("scan-0001") && !sent.contains("passport") && !sent.contains("Prescription"), "\(name): nothing held back is in the request: not its text, not its name")
        suite.expect(sent.contains("front.jpg") && sent.contains("syntax.jpg"), "\(name): the others are")
        suite.expect(draft.held.map(\.name).sorted() == ["page.jpg", "passport.jpg", "router-notes.jpg", "scan-0001.jpg"], "\(name): four files are held, and the draft names them")
        suite.expect(draft.held.first { $0.name == "router-notes.jpg" }?.why == FilerNoteHeldBack.secret && draft.held.first { $0.name == "scan-0001.jpg" }?.why == FilerNoteHeldBack.medicalTaxID, "\(name): each with its reason")
        suite.expect(draft.members.map(\.name).sorted() == ["front.jpg", "syntax.jpg"] && model.writeRequests.first?.imageCount == 2, "\(name): only the two others are attached or shown as pictures")
        suite.expect(draft.summaryLine.contains("4 kept out"), "\(name): the row says how many were kept out")
        let sync = FakeSync()
        _ = blocking { await FilerNoteApplier(store: e.store, connector: sync).apply([draft], grant: grant(), title: "t", source: "s") }
        suite.expect(sync.made.first?.attachments.sorted() == ["front.jpg", "syntax.jpg"] && !(sync.made.first?.markdown.contains("passport") ?? true), "\(name): and none of them reaches the note or the sync server")
        // Everything held: no request at all.
        let model2 = ScriptedModel()
        let nothing = blocking { await writer(model2, settings: listed).draft(group: group, files: files.filter { $0.name != "front.jpg" && $0.name != "syntax.jpg" }, runID: 2) }
        suite.expect(model2.requests.isEmpty && nothing.problem?.hasPrefix("Every file for this note was kept on this Mac") == true && !nothing.ready, "\(name): a note with nothing left to write from sends nothing")
        // The list is the person's to change.
        var mine = FilerSyncSettings()
        mine.heldBackWords = ["router"]
        let custom = blocking { await writer(ScriptedModel(), settings: mine).draft(group: group, files: [FilerNoteDrafting.file(id: tax.id, store: e.store, settings: mine)!, FilerNoteDrafting.file(id: ok.id, store: e.store, settings: mine)!], runID: 3) }
        suite.expect(custom.held.isEmpty && custom.members.count == 2, "\(name): the words are a setting: with the person's own list the tax return is not held by words")
        suite.expect(FilerNoteHeldBack.reason(name: "x.txt", texts: ["Form W-2 2025, passport"], words: nil) == nil && FilerNoteHeldBack.defaultWords.isEmpty, "\(name): with no list set nothing is held by words")
        // Words, not fragments.
        suite.expect(FilerNoteHeldBack.reason(name: "syntax.txt", texts: ["the first one"], words: FilerNoteHeldBack.exampleWords) == nil, "\(name): 'tax' in 'syntax' and 'irs' in 'first' hold nothing")
        suite.expect(FilerNoteHeldBack.reason(name: "x.txt", texts: ["Form W-2 2025"], words: FilerNoteHeldBack.exampleWords) == FilerNoteHeldBack.medicalTaxID, "\(name): but 'W-2' does")
    }

    // MARK: acceptance 7

    private static func syncDown(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testSyncDownMeansWaiting"
        let sync = FakeSync()
        guard let (e, _, _, runID, _, drafts) = sixPhotoSetup("down", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        sync.down = true
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let outcome = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(outcome?.kind == .waits && outcome?.words == "The sync server did not answer, so nothing was made." && outcome?.exists == false, "\(name): the row waits and says the sync server did not answer")
        suite.expect(sync.made.isEmpty && sync.count("add_attachment") == 0, "\(name): nothing was made, so nothing is half-made")
        let row = e.store.runFiles(runID: e.store.runs().first?.id ?? 0).first
        suite.expect(row?.state == "failed" && row?.note == "The sync server did not answer, so nothing was made.", "\(name): History keeps the failure in words")
        suite.expect(applier.made(draftID: draft.id)?.created == false, "\(name): the note is written down as not yet made, so a retry sends the same one")
        // Not signed in: the same, with the way out, and nothing is asked of the sync server.
        sync.down = false
        sync.signedIn = nil
        let waiting = blocking { await FilerNoteApplier(store: e.store, connector: sync).apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(waiting?.kind == .waits && waiting?.words == FilerSyncFailure.signInNeeded.words && sync.made.isEmpty, "\(name): signed out it waits and says to sign in")
        sync.signedIn = FilerSyncAccount(id: "user-1", name: "sam")
        // The write step's own provider down: the draft has a problem, the rows wait, nothing is sent to the sync server.
        guard let setup = sixPhotoSetup("writerdown", sync: FakeSync()) else { return }
        defer { cleanup(setup.0) }
        let model = ScriptedModel()
        model.row = { _ in noteReply() }
        model.note = { nil }
        let planned = plan(setup.0, model, photos.map { setup.0.store.row(path: setup.0.files.appendingPathComponent($0).path)! })
        let rows = blocking { await FilerNoteDrafting.draft(rows: planned.rows, runID: planned.runID, store: setup.0.store, writer: writer(model), connector: nil) }
        suite.expect(rows.allSatisfy { $0.problem == "synced note: The writer did not answer: it is unavailable (503)." && !$0.ticked }, "\(name): a writer that does not answer makes every row wait with the reason, unticked")
        suite.expect(setup.0.store.noteDrafts(runID: planned.runID).first?.ready == false, "\(name): the draft is not ready")
        _ = runID
    }

    private static func retry(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testARetryNeverMakesASecondNote"
        let sync = FakeSync()
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("retry", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        sync.downAfterAttachments = 2
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let first = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(first?.kind == .madeIncomplete && first?.attached == 2 && first?.notAttached.count == 4, "\(name): The sync server stops after two pictures: the note exists, and four are reported")
        suite.expect(first?.words.contains("did not go in") == true && first?.exists == true, "\(name): the status line says the note is incomplete")
        suite.expect(sync.made.count == 1 && sync.made.first?.attachments == Array(photos.prefix(2)), "\(name): The sync server has one note with two pictures")
        let row = e.store.runFiles(runID: e.store.runs().first?.id ?? 0).first
        suite.expect(row?.state == "done" && row?.note.contains("did not go in") == true, "\(name): History has it as made, with the missing files in its note")
        sync.downAfterAttachments = nil
        let second = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(second?.kind == .made && second?.attached == 6 && sync.count("create_note") == 1 && sync.made.count == 1, "\(name): the retry finishes the same note and makes no second one")
        suite.expect(sync.made.first?.attachments == photos, "\(name): each picture is in it once, in order")
        let third = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(third?.kind == .made && sync.count("add_attachment") == 7 && sync.count("create_note") == 1, "\(name): doing it again adds nothing (3 tries before the sync server stopped, 4 after, none now)")
    }

    // MARK: a note is one decision

    private static func wholeNotes(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testAnApprovalCoversWholeNotes"
        guard let (e, _, _, runID, _, drafts) = sixPhotoSetup("whole"), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let ids = draft.fileIDs
        let all = FilerNoteDrafting.selected(drafts: drafts, approved: Set(ids))
        suite.expect(all.ready.count == 1 && all.waits.isEmpty, "\(name): every file approved makes the note")
        let some = FilerNoteDrafting.selected(drafts: drafts, approved: Set(ids.prefix(4)))
        suite.expect(some.ready.isEmpty && some.waits.count == 1 && some.waits[0].fileIDs.count == 4 && some.waits[0].words.contains("holds 6 files, and only 4 were approved"), "\(name): some of them waits, and says why")
        let none = FilerNoteDrafting.selected(drafts: drafts, approved: [])
        suite.expect(none.ready.isEmpty && none.waits.isEmpty, "\(name): none approved is not mentioned")
        suite.expect(e.store.noteDraft(runID: runID, fileID: ids[3])?.key == "kvm" && e.store.noteDraft(runID: runID, key: "kvm")?.id == "\(runID):kvm", "\(name): a file finds its note's draft")
        // A file whose note was not made does not move; one whose note exists does, even when the note lacks a picture.
        let outcomes = [FilerNoteOutcome(draftID: "a", kind: .waits, noteID: nil, fileIDs: [1, 2], words: "w"), FilerNoteOutcome(draftID: "b", kind: .failed, noteID: nil, fileIDs: [3], words: "f"),
                        FilerNoteOutcome(draftID: "c", kind: .madeIncomplete, noteID: "n", fileIDs: [4], words: "m"), FilerNoteOutcome(draftID: "d", kind: .made, noteID: "n2", fileIDs: [5], words: "ok")]
        suite.expect(FilerNoteDrafting.blocked(by: outcomes) == [1, 2, 3], "\(name): a file waits when its note was not made, and goes on when the note exists")
        let other = FilerNoteDrafting.selected(drafts: drafts, approved: [9_999])
        suite.expect(other.ready.isEmpty && other.waits.isEmpty, "\(name): a file that is in no note is not a note's business")
        // Two products on one counter are two notes.
        let rows = [FilerPlanRow(fileID: 1, doing: .place, planned: [noteAction("a", "A")]), FilerPlanRow(fileID: 2, doing: .place, planned: [noteAction("b", "B")]),
                    FilerPlanRow(fileID: 3, doing: .place, planned: [noteAction("A", "")]), FilerPlanRow(fileID: 4, doing: .place, planned: [noteAction("", "Solo")]), FilerPlanRow(fileID: 5, doing: .place, planned: [noteAction("", "Solo")])]
        let groups = FilerNoteGroups.groups(from: rows)
        suite.expect(groups.map(\.key) == ["a", "b", "file:4", "file:5"] && groups[0].fileIDs == [1, 3] && groups[0].title == "A", "\(name): files group by key regardless of case, and a file with none is a note of its own")
    }

    private static func noteAction(_ key: String, _ title: String) -> FilerPlannedAction {
        FilerPlannedAction(kind: "syncNote", tag: "NOTE", line: "", values: ["key": key, "title": title, "folder": "", "about": ""])
    }

    // MARK: Auto

    private static func auto(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testAutoNeedsTheTemplateToAllowNotes"
        var folder = FilerFolder(id: "f1", path: "/tmp/watch")
        folder.mode = .auto
        let place = FilerPlace(key: "o1", path: "/tmp/out")
        func input(_ row: FilerPlanRow) -> FilerAutoGate.Input {
            var made = FilerAutoGate.Input(folder: folder, row: row, places: [place])
            made.runPlanHash = "h"; made.folderPlanHash = "h"; made.readState = FilerReadState.content
            return made
        }
        let noteOnly = FilerPlanRow(fileID: 1, doing: .place, planned: [noteAction("k", "T")])
        var both = FilerPlanRow(fileID: 2, doing: .place, placeKey: "o1", folder: "A", name: "a.jpg", directory: "/tmp/out/A", destination: "/tmp/out/A/a.jpg", planned: [FilerPlannedAction(kind: "file"), noteAction("k", "T")])
        both.actions = ["file", "syncNote"]
        var withTemplate = input(noteOnly)
        withTemplate.autoKinds = ["syncNote"]
        suite.expect(FilerAutoGate.decide(input(noteOnly)) == .failure(.actionNeedsYou("syncNote")), "\(name): by default a note waits for a person")
        suite.expect(FilerAutoGate.allows(withTemplate) != nil, "\(name): the template's setting lets a note alone through")
        var bothAllowed = input(both)
        bothAllowed.autoKinds = ["syncNote"]
        suite.expect(FilerAutoGate.decide(input(both)) == .failure(.actionNeedsYou("syncNote")) && FilerAutoGate.allows(bothAllowed) != nil, "\(name): and a file that is filed and noted")
        // The setting changes only the note: every other condition still holds.
        var paused = withTemplate
        paused.filerPaused = true
        var unread = withTemplate
        unread.readState = FilerReadState.nameOnly
        var changed = withTemplate
        changed.folderPlanHash = "other"
        var problem = bothAllowed
        problem.row.problem = "synced note: The writer did not answer."
        var elsewhere = bothAllowed
        elsewhere.row.directory = "/etc"
        elsewhere.row.destination = "/etc/a.jpg"
        suite.expect(FilerAutoGate.decide(paused) == .failure(.paused) && FilerAutoGate.decide(unread) == .failure(.notRead) && FilerAutoGate.decide(changed) == .failure(.planChanged), "\(name): paused, unread and changed plans still wait")
        suite.expect(FilerAutoGate.decide(problem) == .failure(.rowHasProblem) && FilerAutoGate.decide(elsewhere) == .failure(.outsideThePlaces), "\(name): a note whose draft failed waits, and a file outside the places still does")
        var settings = FilerOrganizeSettings()
        suite.expect(settings.autoNotes == false, "\(name): the template's setting is off until the person turns it on")
        settings.autoNotes = true
        let round = (try? JSONDecoder().decode(FilerOrganizeSettings.self, from: JSONEncoder().encode(settings)))
        suite.expect(round?.autoNotes == true, "\(name): and it is kept")
        // The kind itself still says it waits, so a template that never heard of the setting cannot be surprised.
        suite.expect(FilerSyncNoteAction.unattended == false, "\(name): the kind is not unattended on its own")
    }

    // MARK: settings

    private static func settings(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testSettingsAreStrictAndOptional"
        let none = try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"rules": []}"#.utf8))
        suite.expect(none?.sync == nil, "\(name): a config that never set the sync server up has no sync section")
        suite.expect(!String(decoding: (try? JSONEncoder().encode(none ?? FilerConfig())) ?? Data(), as: UTF8.self).contains("\"sync\""), "\(name): and saving it adds none")
        let set = try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"thunk": {"syncURL": "https://sync.example.ts.net:5552", "url": "https://old.example.test/mcp", "keyAccount": "old-key", "defaultFolder": "Inbox", "attachmentLimitBytes": 1000, "heldBackWords": ["router"], "writePrompt": "Write plainly."}}"#.utf8))
        suite.expect(set?.sync?.syncURL == "https://sync.example.ts.net:5552" && set?.sync?.defaultFolder == "Inbox" && set?.sync?.attachmentLimitBytes == 1000 && set?.sync?.heldBackWords == ["router"] && set?.sync?.writePrompt == "Write plainly.", "\(name): every setting is read")
        suite.expect(set?.sync?.signInURL == "" && set?.sync?.enabled == false && set?.sync?.picturesPerNote == 12 && set?.sync?.attachmentLimitBytes != 20 * 1_024 * 1_024, "\(name): and the others keep their defaults")
        suite.expect(FilerSyncSettings().attachmentLimitBytes == 20 * 1_024 * 1_024 && FilerSyncSettings().heldBackWords == nil, "\(name): the sync server's own 20 MB cap is the default")
        let typo = try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"thunk": {"adress": "x"}}"#.utf8))
        suite.expect(typo == nil, "\(name): a misspelled key is a named error")
        let entry = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(#"{"thunk": {"adress": "x"}}"#.utf8))
        suite.expect(entry != nil, "\(name): (the document itself still parses, so the section is kept as typed)")
        let round = (try? JSONDecoder().decode(FilerConfig.self, from: JSONEncoder().encode(set ?? FilerConfig())))
        suite.expect(round == set, "\(name): a saved config reads back the same")
    }

    // MARK: the connector

    private static func connector(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testTheConnectorNeedsASignInAndASafeAddress"
        func client(_ address: String, signedIn: Bool, http: FakeHTTP) -> FilerSyncClient {
            FilerSyncClient(address: address, auth: LuskoFilerSyncDirectTests.auth(signedIn: signedIn, http: FakeHTTP()), transport: http)
        }
        let failed = Box<FilerSyncFailure?>(nil)
        let note = FilerSyncNewNote(id: "n-filer-1", updated: 1, title: "T", markdown: "B", folder: nil)
        // No address.
        let none = FakeHTTP()
        do { try attempt { try await client("", signedIn: true, http: none).createNote(note) } } catch { failed.value = error as? FilerSyncFailure }
        suite.expect(failed.value == FilerSyncFailure.notSetUp && none.requests.isEmpty, "\(name): with no address it says the sync server is not set up and sends nothing")
        // Not signed in: a note waits with the way out.
        let out = FakeHTTP()
        failed.value = nil
        do { _ = try attempt { try await client("https://sync2.example.ts.net:5552", signedIn: false, http: out).listFolders() } } catch { failed.value = error as? FilerSyncFailure }
        suite.expect(failed.value == FilerSyncFailure.signInNeeded && out.requests.isEmpty, "\(name): signed out, nothing is sent and the words say to sign in")
        // The bearer token only goes to https on a .ts.net host or this Mac.
        for address in ["http://sync.example.ts.net:5552", "http://sync.example.com", "https://user:pw@sync.example.ts.net"] {
            let http = FakeHTTP()
            failed.value = nil
            do { _ = try attempt { try await client(address, signedIn: true, http: http).listFolders() } } catch { failed.value = error as? FilerSyncFailure }
            suite.expect(failed.value?.kind == .refused && http.requests.isEmpty, "\(name): \(address) is refused before anything is sent")
        }
        let local = FakeHTTP()
        local.replies = [(200, #"{"ok":true,"rev":0,"more":false,"notes":[],"folders":[]}"#, [:])]
        let folders = try? attempt { try await client("http://127.0.0.1:5560", signedIn: true, http: local).listFolders() }
        suite.expect(folders == [] && local.requests.count == 1 && local.requests[0].url?.absoluteString == "http://127.0.0.1:5560/sync?since=0&limit=500", "\(name): this Mac over plain http is allowed, and the first read is /sync from the start")
        suite.expect(local.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer access-1", "\(name): the access token is sent as a bearer")
        // A the sync server that cannot be reached.
        let down = FakeHTTP()
        down.replies = [(0, "", [:])]
        failed.value = nil
        do { _ = try attempt { try await client("https://sync.example.ts.net", signedIn: true, http: down).listFolders() } } catch { failed.value = error as? FilerSyncFailure }
        suite.expect(failed.value == FilerSyncFailure.unreachable(), "\(name): a the sync server that cannot be reached is 'did not answer'")
        // Somebody else's note is never written to.
        let other = FakeHTTP()
        failed.value = nil
        do { try attempt { try await client("https://sync.example.ts.net", signedIn: true, http: other).archiveNote(id: "n-someone-else") } } catch { failed.value = error as? FilerSyncFailure }
        suite.expect(failed.value?.kind == .refused && other.requests.isEmpty, "\(name): an id Filer did not make is refused before anything is sent")
    }

    // MARK: a run cut short

    private static func cutShort(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testARunCutShortIsSettled"
        let sync = FakeSync()
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("cut", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        // Lusko closes after the sync server made the note and before its pictures: the id was kept the moment the sync server gave it.
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let rowAfterCreate = Box<FilerRunFile?>(nil)
        applier.afterCreate = { _ in rowAfterCreate.value = e.store.plannedRunFiles().first }
        _ = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }
        suite.expect(rowAfterCreate.value?.op == "note" && rowAfterCreate.value?.state == "planned" && rowAfterCreate.value?.decoded?.sync?.noteID == sync.made.first?.id && sync.made.first?.id.hasPrefix("n-filer-") == true, "\(name): the id and a planned row exist before the pictures start")
        // Put the row back to what the app left, and settle it as the next start does.
        if let row = rowAfterCreate.value { e.store.settleRunFile(id: row.id, state: "planned", tx: row.decoded) }
        suite.expect(FilerApplier(store: e.store).settleInterrupted() == 1, "\(name): one planned row is settled")
        let kept = e.store.runFile(id: rowAfterCreate.value?.id ?? 0)
        suite.expect(kept?.state == "done" && kept?.note.contains("The note is in the sync server and may be missing some") == true, "\(name): a note that exists is kept as made, and Undo can archive it")
        // Before the sync server answered: nothing is known, and the words say to look.
        let run = (try? e.store.createRun(kind: "approved", title: "t", source: "s")) ?? 0
        var tx = FilerRunFileTx(request: FilerMoveRequest(fileID: 0, fromPath: "", fileKey: "", forHash: "", contentSHA: nil, placePath: "The sync server", folder: "", name: "n", op: .copy))
        tx.sync = FilerNoteTx(draftID: "d", noteID: nil, title: "Lost note", folder: "", fileIDs: [])
        let id = (try? e.store.addRunFile(runID: run, fileID: 0, name: "Lost note", description: "", fromPath: "", toPath: "The sync server", op: "note", tx: tx)) ?? 0
        suite.expect(FilerApplier(store: e.store).settleInterrupted() == 1 && e.store.runFile(id: id)?.state == "failed", "\(name): a note with no id is a failure")
        suite.expect(e.store.runFile(id: id)?.note == "Lusko closed while this note was being made. Check the sync server for \"Lost note\" before making it again.", "\(name): that says to look in the sync server before trying again")
        // Files-only runs still settle from the disk, as before.
        suite.expect(FilerApplier(store: e.store).settleInterrupted() == 0, "\(name): and nothing is settled twice")
    }

    // MARK: Slice 5C, frames of a video in a note

    /// A renderer that returns made-up frames: frame N is the bytes "frame-N" with the words in `texts[N]`.
    private final class FakeFrames: FilerRendering, @unchecked Sendable {
        let texts: [String]
        private let lock = NSLock()
        private(set) var asked = 0
        init(texts: [String]) { self.texts = texts }
        func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { sceneFrames(path: path, count: count, probes: 0, side: side, quality: quality, timeout: timeout) }
        func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
        func sceneFrames(path: String, count: Int, probes: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
            lock.withLock { asked += 1 }
            return texts.prefix(count).enumerated().map { FilerShot(jpeg: Data("frame-\($0.offset + 1)".utf8), label: "frame at \(($0.offset + 1) * 10) s", text: $0.element) }
        }
    }

    private static let spokenRecipe = "what is said: add 200 g spaghetti to salted water, cook 9 minutes, toss with garlic and chilli."

    /// A recipe video planned as a note, drafted by a Write step that names `picks`.
    private static func dishSetup(_ label: String, picks: [LuskoJSONValue], texts: [String] = ["", "", "plated spaghetti", "", "a close up of the dish", ""], pictures: Bool = true,
                                  settings: FilerSyncSettings = FilerSyncSettings(), video: String = "pasta.mp4") -> (Env, ScriptedModel, FakeFrames, FilerNoteDraft, FakeSync)? {
        guard let e = env(label) else { return nil }
        let row = file(e, video, bytes: 2_048, record: spokenRecipe)
        let model = ScriptedModel()
        model.row = { _ in noteReply("pasta",title: "Garlic spaghetti", folder: "Recipes") }
        model.note = { ["title": "Garlic spaghetti", "markdown": "## Ingredients\n- spaghetti, 200 g\n- amounts for the rest: not stated\n\n## Steps\n1. Cook 9 minutes.", "frames": .array(picks)] }
        let planned = plan(e, model, [row])
        var make = writer(model, settings: settings, pictures: pictures)
        let frames = FakeFrames(texts: texts)
        make.renderer = frames
        let sync = FakeSync()
        _ = blocking { await FilerNoteDrafting.draft(rows: planned.rows, runID: planned.runID, store: e.store, writer: make, connector: sync) }
        guard let draft = e.store.noteDrafts(runID: planned.runID).first else { cleanup(e); return nil }
        return (e, model, frames, draft, sync)
    }

    private static func dishes(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testARecipeVideoMakesANoteWithItsDishPictures"
        guard let (e, model, frames, draft, sync) = dishSetup("dish", picks: [.int(5), .int(3), .int(5), .int(99), .int(0)]) else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        suite.expect(draft.ready && draft.title == "Garlic spaghetti" && draft.markdown.contains("amounts for the rest: not stated"), "\(name): the video makes one note with the text the Write step wrote")
        suite.expect(draft.frames.map(\.number) == [5, 3], "\(name): the frames named are kept in the order named; a repeat, a number that is not offered and 0 are dropped")
        suite.expect(draft.frames.map(\.name) == ["pasta-frame-5.jpg", "pasta-frame-3.jpg"], "\(name): they are named after the video")
        suite.expect(draft.frames.allSatisfy { FileManager.default.contents(atPath: $0.path) == Data("frame-\($0.number)".utf8) }, "\(name): each is a real picture file holding that frame's bytes")
        suite.expect(draft.summaryLine.contains("2 pictures") && draft.summaryLine.contains("pasta.mp4, frame at 50 s"), "\(name): the row says which frames the note will show")
        suite.expect(sync.made.isEmpty && sync.count("create_note") == 0, "\(name): nothing is made in the sync server before approval")
        let request = model.writeRequests.first
        let sent = request?.messages.map(\.text).joined(separator: "\n") ?? ""
        suite.expect(frames.asked == 1 && request?.messages.last?.images.count == 6, "\(name): with pictures on, the six offered frames went to the Write step as pictures")
        suite.expect(sent.contains("frame 3: pasta.mp4, frame at 30 s") && sent.contains("words on screen: plated spaghetti") && sent.contains("\"frames\""), "\(name): they are offered by number with the words found in them, and the reply may name them")
        suite.expect(sent.contains("not stated") && sent.contains("spaghetti to salted water"), "\(name): the instructions say what to do with what is not stated, and the spoken recipe is in the request")
        // Approval makes the note: the video and the two frames go in, each once.
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let outcome = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(outcome?.kind == .made && outcome?.attached == 3 && sync.made.first?.attachments == ["pasta.mp4", "pasta-frame-5.jpg", "pasta-frame-3.jpg"], "\(name): the note has the video then the chosen frames")
        // Undo archives it.
        let report = blocking { await applier.undo(runID: e.store.runs().first?.id ?? 0) }
        suite.expect(report.archived == 1 && sync.made.first?.archived == true, "\(name): Undo archives the note")
    }

    private static func dishLimits(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testFramesFollowTheLimitsAndConsent"
        var one = FilerSyncSettings()
        one.framesPerNote = 1
        if let (e, _, _, draft, _) = dishSetup("limit", picks: [.int(4), .int(2)], settings: one) {
            suite.expect(draft.frames.map(\.number) == [4], "\(name): framesPerNote caps the frames kept, best first")
            cleanup(e)
        } else { suite.expect(false, "\(name): setup 1") }
        var few = FilerSyncSettings()
        few.candidateFrames = 3
        if let (e, model, _, draft, _) = dishSetup("few", picks: [.int(1), .int(6)], settings: few) {
            suite.expect(model.writeRequests.first?.messages.last?.images.count == 3 && draft.frames.map(\.number) == [1], "\(name): candidateFrames caps how many are offered, so frame 6 does not exist")
            cleanup(e)
        } else { suite.expect(false, "\(name): setup 2") }
        // Pictures off: no frame leaves this Mac, the words found in them still do, and the note can still show them.
        if let (e, model, _, draft, _) = dishSetup("nopics", picks: [.int(5)], pictures: false) {
            let request = model.writeRequests.first
            let sent = request?.messages.map(\.text).joined(separator: "\n") ?? ""
            suite.expect(request?.messages.allSatisfy { $0.images.isEmpty } == true, "\(name): with pictures off, no picture is sent")
            suite.expect(sent.contains("words on screen: a close up of the dish") && draft.frames.map(\.number) == [5], "\(name): the words in the frames are offered and the note still gets the frame it names")
            cleanup(e)
        } else { suite.expect(false, "\(name): setup 3") }
        // A frame whose words look like a credential is never offered and never kept.
        let secret = "wifi: api_key = sk-ant-" + String(repeating: "B", count: 30)
        if let (e, model, _, draft, _) = dishSetup("secret", picks: [.int(2)], texts: ["", secret, "plated spaghetti", ""]) {
            let request = model.writeRequests.first
            let sent = request?.messages.map(\.text).joined(separator: "\n") ?? ""
            suite.expect(!sent.contains("sk-ant-") && request?.messages.last?.images.count == 3, "\(name): the frame with a credential in it is not sent, words or picture")
            suite.expect(draft.frames.map(\.number) == [2] && draft.frames.first?.label.contains("frame at 30 s") == true, "\(name): numbers are those of the frames that were offered, so the note holds the third moment, not the second")
            cleanup(e)
        } else { suite.expect(false, "\(name): setup 4") }
        // No video, no frames: the renderer is not asked and the reply has no frames field.
        guard let e = env("novideo") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        let photo = file(e, "dish.jpg", record: "A made-up photo.")
        let model = ScriptedModel()
        model.row = { _ in noteReply("d",title: "Dish", folder: "Recipes") }
        let planned = plan(e, model, [photo])
        var make = writer(model)
        let frames = FakeFrames(texts: ["a", "b"])
        make.renderer = frames
        _ = blocking { await FilerNoteDrafting.draft(rows: planned.rows, runID: planned.runID, store: e.store, writer: make, connector: FakeSync()) }
        let draft = e.store.noteDrafts(runID: planned.runID).first
        suite.expect(frames.asked == 0 && draft?.frames.isEmpty == true && model.writeRequests.first?.messages.last?.text.contains("FRAMES of the video") == false, "\(name): a note with no video asks for no frames")
        suite.expect(model.writeRequests.first?.schema == FilerNoteWriter.schema, "\(name): and its reply schema is the one it had before")
    }

    private static func dishRetry(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testAFrameIsAttachedOnceAcrossARetry"
        guard let (e, _, _, draft, sync) = dishSetup("dishretry", picks: [.int(3), .int(5)]) else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        sync.downAfterAttachments = 2
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let first = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(first?.kind == .madeIncomplete && first?.attached == 2 && first?.notAttached.keys.sorted() == ["pasta-frame-5.jpg"], "\(name): The sync server stops after the video and one frame: the note exists and the missing frame is named")
        sync.downAfterAttachments = nil
        let second = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(second?.kind == .made && sync.made.count == 1 && sync.made[0].attachments == ["pasta.mp4", "pasta-frame-3.jpg", "pasta-frame-5.jpg"], "\(name): the retry adds only the missing frame to the same note")
        // A draft kept before frames existed still reads.
        let old = #"{"id":"1:a","runID":1,"key":"a","title":"T","folder":"","markdown":"M","members":[],"held":[]}"#
        let decoded = try? JSONDecoder().decode(FilerNoteDraft.self, from: Data(old.utf8))
        suite.expect(decoded?.frames.isEmpty == true, "\(name): a draft without frames still reads")
    }
}

private extension Result {
    var successValue: Success? { if case .success(let value) = self { return value }; return nil }
}

// MARK: The sync server by direct upload (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.5), at the applier

/// A service that answers like the sync server's for the calls a new note makes, and keeps what it was sent.
private final class NoteRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var made: Set<String> = []
    private var rev = 10
    func handle(_ seen: DirectScriptedHTTP.Seen) -> (Int, Data)? {
        func ok(_ extra: String = "") -> (Int, Data) { lock.withLock { rev += 1 }; return (200, Data(#"{"ok":true,"rev":\#(lock.withLock { rev })\#(extra)}"#.utf8)) }
        switch (seen.method, seen.path) {
        case ("GET", "/note"): return lock.withLock { made.contains(seen.query["id"] ?? "") } ? (200, Data(#"{"ok":true,"updated":1,"deleted":0,"archived":0}"#.utf8)) : (404, Data(#"{"ok":false}"#.utf8))
        case ("GET", "/sync"): return (200, Data(#"{"ok":true,"rev":9,"more":false,"notes":[],"folders":[]}"#.utf8))
        case ("PUT", "/note"):
            if let id = LuskoFilerSyncDirectTests.json(seen.body)["id"]?.stringValue { lock.withLock { _ = made.insert(id) } }
            return ok()
        default: return ok()
        }
    }
}

extension LuskoFilerNotesTests {

    fileprivate static func runDirect(_ suite: TestSuite) {
        let t = "LuskoFilerNotesTests"
        suite.run("\(t).testTheFileGoesAsBytesNotAPath") { bytesNotPath(suite) }
        suite.run("\(t).testACreateThatLandedIsNotMadeTwice") { landedNotTwice(suite) }
        suite.run("\(t).testANoteBelongsToTheAccountItWasMadeUnder") { accountPin(suite) }
        suite.run("\(t).testUndoNeverRevivesADeletedNote") { undoDeleted(suite) }
    }

    private static func bytesNotPath(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testTheFileGoesAsBytesNotAPath"
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("bytes"), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        // Six files of random bytes at known paths.
        var expected: [String: String] = [:]
        for photo in photos {
            let bytes = Data((0..<1_500).map { _ in UInt8.random(in: 0...255) })
            try? bytes.write(to: e.files.appendingPathComponent(photo))
            expected[photo] = LuskoFilerSyncDirectTests.sha(bytes)
        }
        let router = NoteRouter()
        let http = DirectScriptedHTTP { router.handle($0) }
        let sync = FilerSyncClient(address: "http://127.0.0.1:5599", auth: LuskoFilerSyncDirectTests.auth(signedIn: true, http: DirectScriptedHTTP()), transport: http)
        let outcome = blocking { await FilerNoteApplier(store: e.store, connector: sync).apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(outcome?.kind == .made && outcome?.attached == 6, "\(name): the note is made with six attachments")
        let uploads = http.seen.filter { $0.method == "PUT" && $0.path == "/att" }
        suite.expect(uploads.count == 6, "\(name): six files were uploaded")
        let sent = Dictionary(uploads.map { ($0.query["name"] ?? "", LuskoFilerSyncDirectTests.sha($0.body)) }, uniquingKeysWith: { first, _ in first })
        suite.expect(sent == expected, "\(name): each PUT /att body is exactly its file's bytes (SHA-256 equal)")
        let path = e.files.path
        let leaked = http.seen.contains { seen in
            seen.url.absoluteString.contains(path) || seen.headers.values.contains { $0.contains(path) } || seen.body.range(of: Data(path.utf8)) != nil
        }
        suite.expect(!path.isEmpty && !leaked, "\(name): the file's path appears in no request's URL, headers or body")
        suite.expect(uploads.allSatisfy { $0.headers["Content-Type"] == "application/octet-stream" && ($0.headers["Authorization"] ?? "").hasPrefix("Bearer ") }, "\(name): raw bytes with the bearer token")
    }

    private static func landedNotTwice(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testACreateThatLandedIsNotMadeTwice"
        let sync = FakeSync()
        sync.answersLost = 1
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("landed", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let first = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(first?.kind == .waits && sync.made.count == 1 && sync.attachedSizes.isEmpty, "\(name): the create landed but its answer was lost: the row waits and nothing else went in")
        let kept = applier.made(draftID: draft.id)
        suite.expect(kept?.created == false && kept?.noteID == sync.made.first?.id && kept?.updated != nil, "\(name): the id and stamp were written down before the first try")
        let second = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(second?.kind == .made && second?.attached == 6 && sync.made.count == 1 && sync.made[0].id == kept?.noteID && sync.count("create_note") == 2, "\(name): the retry sends the same note and finishes it: one note, same id")
        suite.expect(e.store.runs().reduce(0) { $0 + e.store.runFiles(runID: $1.id).count } == 1, "\(name): and History has one row for it")
        // The app stops after the id is written down and before the sync server is asked.
        guard let (e2, _, _, _, _, drafts2) = sixPhotoSetup("stopped"), let draft2 = drafts2.first else { return }
        defer { cleanup(e2) }
        let sync2 = FakeSync()
        sync2.down = true
        let applier2 = FilerNoteApplier(store: e2.store, connector: sync2)
        applier2.beforeCreate = { _ in }
        _ = blocking { await applier2.apply([draft2], grant: grant(), title: "t", source: "s") }
        if let row = e2.store.runFiles(runID: e2.store.runs().first?.id ?? 0).first { e2.store.settleRunFile(id: row.id, state: "planned", tx: row.decoded) }
        suite.expect(FilerApplier(store: e2.store).settleInterrupted() == 1, "\(name): a planned note row is settled on the next start")
        let row = e2.store.runFiles(runID: e2.store.runs().first?.id ?? 0).first
        suite.expect(row?.state == "failed" && row?.note.contains("sends the same note, so there is never a second one") == true, "\(name): and says that making it again sends the same note")
        sync2.down = false
        let again = blocking { await applier2.apply([draft2], grant: grant(), title: "t", source: "s") }.first
        suite.expect(again?.kind == .made && sync2.made.count == 1, "\(name): making it again makes it once")
    }

    private static func accountPin(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testANoteBelongsToTheAccountItWasMadeUnder"
        let sync = FakeSync()
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("pin", sync: sync), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let made = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(made?.kind == .made, "\(name): made under user-1")
        let run = e.store.runs().first?.id ?? 0
        suite.expect(e.store.runFiles(runID: run).first?.decoded?.sync?.userID == "user-1" && e.store.runFiles(runID: run).first?.decoded?.sync?.userName == "sam", "\(name): History keeps the account on the note")
        sync.signedIn = FilerSyncAccount(id: "user-2", name: "other")
        let undo = blocking { await applier.undo(runID: run) }
        suite.expect(undo.archived == 0 && undo.blocked.count == 1 && undo.blocked[0].contains("belongs to the sync server account sam") && undo.blocked[0].contains("signed in as other"), "\(name): Undo under another account refuses, and says which account the note belongs to")
        suite.expect(sync.count("archive_note") == 0 && sync.made.first?.archived == false, "\(name): and archived nothing")
        let retry = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(retry?.kind == .failed && retry?.words.contains("belongs to the sync server account sam") == true && sync.count("create_note") == 1 && sync.count("add_attachment") == 6, "\(name): a retry under another account refuses and sends nothing")
        sync.signedIn = FilerSyncAccount(id: "user-1", name: "sam")
        let back = blocking { await applier.undo(runID: run) }
        suite.expect(back.archived == 1 && sync.made.first?.archived == true, "\(name): back under the right account, Undo archives it")
        // A note that was deleted in the sync server: Undo reports it, writes nothing, and is done with it.
        guard let (e2, _, _, _, _, drafts2) = sixPhotoSetup("pin-gone", sync: sync), let draft2 = drafts2.first else { return }
        defer { cleanup(e2) }
        let second = FilerNoteApplier(store: e2.store, connector: sync)
        _ = blocking { await second.apply([draft2], grant: grant(), title: "t", source: "s") }
        let id = sync.made.last?.id ?? ""
        sync.deletedIDs.insert(id)
        let gone = blocking { await second.undo(runID: e2.store.runs().first?.id ?? 0) }
        suite.expect(gone.archived == 0 && gone.alreadyGone == 1 && gone.blocked.isEmpty && sync.made.last?.archived == false, "\(name): a note the person deleted is reported, not archived, and not an error")
        suite.expect(e2.store.runFiles(runID: e2.store.runs().first?.id ?? 0).first?.state == "undone" && e2.store.runFiles(runID: e2.store.runs().first?.id ?? 0).first?.note == "Already deleted in the sync server.", "\(name): History says so")
    }

    private static func undoDeleted(_ suite: TestSuite) {
        let name = "LuskoFilerNotesTests.testUndoNeverRevivesADeletedNote"
        guard let svc = SyncServiceHarness.start() else { SyncServiceHarness.reportUnavailable(suite, name); return }
        defer { svc.stop() }
        guard let (e, _, _, _, _, drafts) = sixPhotoSetup("undo-deleted"), let draft = drafts.first else { suite.expect(false, "\(name): setup"); return }
        defer { cleanup(e) }
        let http = DirectScriptedHTTP()
        let sync = LuskoFilerSyncDirectTests.makeSync(svc, http: http)
        let applier = FilerNoteApplier(store: e.store, connector: sync)
        let made = blocking { await applier.apply([draft], grant: grant(), title: "t", source: "s") }.first
        suite.expect(made?.kind == .made && made?.attached == 6, "\(name): the note is made in the real service with six pictures")
        let id = made?.noteID ?? ""
        suite.expect(id.hasPrefix("n-filer-") && (LuskoFilerSyncDirectTests.rows(svc)[id]?["deleted"]?.intValue ?? 1) == 0, "\(name): under an id of Filer's own")
        // The person deletes it in the sync server, then presses Undo.
        _ = LuskoFilerSyncDirectTests.raw("DELETE", svc.address + "/note?id=\(id)", token: SyncServiceHarness.tokenA)
        suite.expect((LuskoFilerSyncDirectTests.rows(svc)[id]?["deleted"]?.intValue ?? 0) == 1, "\(name): the note is deleted")
        let puts = http.seen.filter { $0.method == "PUT" }.count
        let report = blocking { await applier.undo(runID: e.store.runs().first?.id ?? 0) }
        suite.expect(http.seen.filter { $0.method == "PUT" }.count == puts, "\(name): Undo sent no PUT at all")
        let row = LuskoFilerSyncDirectTests.rows(svc)[id]
        suite.expect((row?["deleted"]?.intValue ?? 0) == 1 && (row?["archived"]?.intValue ?? 1) == 0, "\(name): the note is still deleted")
        suite.expect(report.archived == 0 && report.alreadyGone == 1 && report.blocked.isEmpty, "\(name): and the report says it was already gone")
        let history = e.store.runFiles(runID: e.store.runs().first?.id ?? 0).first
        suite.expect(history?.state == "undone" && history?.note == "Already deleted in the sync server.", "\(name): History says so")
    }
}
