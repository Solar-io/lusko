// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice M1 (docs/lusko/WPN-FILER-REBUILD.md §0.4, §0.10): the store migration, prompts and their versions, the request frame and the
// call recorder. Called from LuskoFilerTests.run (one registered suite, `lusko-filer`). Expected values are HARDCODED. These prove mechanisms:
// that a version is kept, a request is byte-exact, a copy exists before a migration. They say nothing about what a model does with a prompt.

import Foundation
import SQLite3

private final class ScriptedProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var replies: [LuskoAIResponse]
    private(set) var sent: [LuskoAIRequest] = []
    init(_ replies: [LuskoAIResponse]) { self.replies = replies }
    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.lock(); defer { lock.unlock() }
        sent.append(request)
        return replies.isEmpty ? LuskoAIResponse(text: "", json: nil, modelUsed: "fake-model", usage: nil, elapsed: 0) : replies.removeFirst()
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

enum LuskoFilerPromptTests {
    static let caseNames = [
        "testMigrationFromVersionOne", "testMigrationNeedsItsCopy", "testFreshLibraryIsVersionTwo", "testPromptVersionsAreKept",
        "testDefaultPromptIsNeutral", "testRequestFrameSendsNoLocation", "testRecorderKeepsEveryCallAndRepair",
        "testClaudeWebToolsOnlyWhenAsked",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerPromptTests"
        suite.run("\(t).testMigrationFromVersionOne") { migration(suite) }
        suite.run("\(t).testMigrationNeedsItsCopy") { migrationNeedsCopy(suite) }
        suite.run("\(t).testFreshLibraryIsVersionTwo") { freshLibrary(suite) }
        suite.run("\(t).testPromptVersionsAreKept") { promptVersions(suite) }
        suite.run("\(t).testDefaultPromptIsNeutral") { defaultPrompt(suite) }
        suite.run("\(t).testRequestFrameSendsNoLocation") { frameSendsNoLocation(suite) }
        suite.run("\(t).testRecorderKeepsEveryCallAndRepair") { recorder(suite) }
        suite.run("\(t).testClaudeWebToolsOnlyWhenAsked") { webTools(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private static func temp(_ label: String) -> URL {
        let url = URL(fileURLWithPath: "/tmp/lusko-filer-prompt-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Opens `url` with raw SQLite, runs `sql`, closes. Returns the first column of the first row of `select`, if one is given.
    @discardableResult
    private static func raw(_ url: URL, _ sql: String, select: String? = nil) -> Int64? {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        sqlite3_exec(db, sql, nil, nil, nil)
        guard let select else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, select, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int64(statement, 0) : nil
    }

    /// A version 1 library with two files, one description and one open proposal, built by hand from the version 1 schema.
    private static func versionOneLibrary(_ directory: URL) -> URL {
        let file = directory.appendingPathComponent("filer.sqlite")
        raw(file, FilerStore.schemaVersion1 + """
            INSERT INTO file(id, file_key, path, origin, folder_id, name, ext, size, modified, added, read_state, dataless, wants_decision, first_seen, last_seen_gen)
              VALUES(1, 'k1', '/tmp/a/Invoice 1.pdf', 'watched', 'f1', 'Invoice 1.pdf', 'pdf', 100, 10.0, 10.0, 'content', 0, 1, 10.0, 1),
                    (2, 'k2', '/tmp/a/Photo.jpg', 'watched', 'f1', 'Photo.jpg', 'jpg', 200, 20.0, 20.0, 'new', 0, 0, 20.0, 1);
            INSERT INTO description(file_id, text, source, for_hash, model, described_at) VALUES(1, 'An invoice from Hetzner', 'ai', 'h1', 'haiku', 10.0);
            INSERT INTO proposal(id, file_id, state, bucket, for_hash, why) VALUES(7, 1, 'open', 'idea', 'h1', 'Looks like a bill');
            INSERT INTO preview_run(id, ruleset_hash, scope, state) VALUES(3, 'rs', 'all', 'done');
            INSERT INTO meta(key, value) VALUES('example', 'kept');
            """)
        return file
    }

    // MARK: migration

    private static let migrationDate = Date(timeIntervalSince1970: 1_793_534_400)   // 2026-11-01 12:00:00 UTC

    private static func migration(_ suite: TestSuite) {
        let dir = temp("migrate")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = versionOneLibrary(dir)
        suite.expect(raw(file, "", select: "PRAGMA user_version") == 1, "the fixture is a version 1 library")

        guard let store = try? FilerStore(directory: dir, migrationDate: migrationDate) else { suite.expect(false, "a version 1 library opens"); return }
        let live = store.databaseURL
        suite.expect((try? store.scalar("PRAGMA user_version")) == 2, "it is version 2 after opening")
        suite.expect(FilerStore.schemaVersion == 2, "the store's own version is 2")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM file")) == 2, "both file rows are intact")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM description WHERE text = 'An invoice from Hetzner' AND file_id = 1")) == 1, "the description is intact")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM proposal WHERE id = 7 AND why = 'Looks like a bill' AND state = 'open'")) == 1, "the open proposal is intact")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM preview_run WHERE id = 3 AND scope = 'all'")) == 1, "the preview run is intact")
        suite.expect(store.meta("example") == "kept", "meta is intact")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM record")) == 0, "the record table exists, empty")
        suite.expect((try? store.scalar("SELECT COUNT(*) FROM ai_call")) == 0, "the ai_call table exists, empty")
        suite.expect((try? store.scalar("SELECT COUNT(purpose) + COUNT(plan_hash) + COUNT(prompt_n) FROM preview_run")) == 0, "preview_run has the new columns")
        suite.expect((try? store.scalar("SELECT COUNT(dest_rel) + COUNT(record_id) + COUNT(hand_edited) FROM preview_row")) == 0, "preview_row has the new columns")
        suite.expect((try? store.scalar("SELECT COUNT(dest_rel) + COUNT(run_id) + COUNT(grp) FROM proposal")) == 0, "proposal has the new columns")
        suite.expect(store.row(path: "/tmp/a/Invoice 1.pdf")?.description == "An invoice from Hetzner", "Library still reads a migrated row")

        // The dated copy exists, is the version 1 file with its rows, and is private.
        let copy = dir.appendingPathComponent("filer.sqlite.v1-20261101-120000")
        suite.expect(FileManager.default.fileExists(atPath: copy.path), "the dated copy exists")
        suite.expect(raw(copy, "", select: "PRAGMA user_version") == 1, "the copy is still version 1")
        suite.expect(raw(copy, "", select: "SELECT COUNT(*) FROM file") == 2, "the copy holds both rows")
        var info = stat()
        suite.expect(stat(copy.path, &info) == 0 && (info.st_mode & 0o777) == 0o600, "the copy is mode 0600")
        store.close()

        // Opening again changes nothing and makes no second copy.
        let again = try? FilerStore(directory: dir, migrationDate: migrationDate.addingTimeInterval(60))
        suite.expect((try? again?.scalar("SELECT COUNT(*) FROM file")) == 2, "a second open keeps the rows")
        let copies = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("filer.sqlite.v1-") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }
        suite.expect(copies == ["filer.sqlite.v1-20261101-120000"], "one copy only, got \(copies)")
        _ = live
    }

    private static func migrationNeedsCopy(_ suite: TestSuite) {
        let dir = temp("nocopy")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = versionOneLibrary(dir)
        // A directory where the copy must go: the copy cannot be made.
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("filer.sqlite.v1-20261101-120000"), withIntermediateDirectories: true)
        var refused = false
        do { _ = try FilerStore(directory: dir, migrationDate: migrationDate) } catch FilerStoreError.refused { refused = true } catch {}
        suite.expect(refused, "with no copy, the library is refused rather than migrated")
        suite.expect(raw(file, "", select: "PRAGMA user_version") == 1, "and it is still version 1")
        suite.expect(raw(file, "", select: "SELECT COUNT(*) FROM sqlite_master WHERE name = 'record'") == 0, "and has no new tables")
        suite.expect(raw(file, "", select: "SELECT COUNT(*) FROM file") == 2, "and keeps its rows")
    }

    private static func freshLibrary(_ suite: TestSuite) {
        let dir = temp("fresh")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try? FilerStore(directory: dir, migrationDate: migrationDate)
        suite.expect((try? store?.scalar("PRAGMA user_version")) == 2, "a new library is version 2")
        suite.expect((try? store?.scalar("SELECT COUNT(*) FROM ai_call")) == 0, "with the new tables")
        let copies = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.contains(".v1-") }
        suite.expect(copies.isEmpty, "and no copy, because there was nothing to keep")
        // A newer version than this build knows is refused, as before.
        store?.close()
        raw(dir.appendingPathComponent("filer.sqlite"), "PRAGMA user_version = 3")
        var refused = false
        do { _ = try FilerStore(directory: dir) } catch FilerStoreError.refused { refused = true } catch {}
        suite.expect(refused, "a library from a newer build is refused")
    }

    // MARK: prompts

    private static func promptVersions(_ suite: TestSuite) {
        let dir = temp("prompts")
        defer { try? FileManager.default.removeItem(at: dir) }
        let prompts = FilerPromptStore(directory: dir.appendingPathComponent("prompts", isDirectory: true))
        let entry = try? prompts.ensureDefault(now: Date(timeIntervalSince1970: 100))
        suite.expect(entry == FilerPromptEntry(id: "p_main", name: "Default prompt", current: 1), "the default prompt is version 1")
        let again = try? prompts.ensureDefault()
        suite.expect(again?.current == 1 && ((try? prompts.versions(id: "p_main")) ?? []) == [1], "ensuring it twice makes no second version")

        for n in 2...5 { _ = try? prompts.save(id: "p_main", organizing: "organizing \(n)", reading: "reading \(n)", note: "edit \(n)", now: Date(timeIntervalSince1970: Double(100 * n))) }
        suite.expect(((try? prompts.versions(id: "p_main")) ?? []) == [1, 2, 3, 4, 5], "five versions after four saves")
        let two = try? prompts.version(id: "p_main", 2)
        let bytesBefore = try? Data(contentsOf: dir.appendingPathComponent("prompts/p_main/0002.json"))
        let restored = try? prompts.restore(id: "p_main", 2, now: Date(timeIntervalSince1970: 900))
        suite.expect(restored?.n == 6, "restoring version 2 at version 5 makes version 6")
        suite.expect(restored?.organizing == "organizing 2" && restored?.reading == "reading 2", "with version 2's text")
        suite.expect(restored?.note == "Restored version 2", "and says where it came from")
        suite.expect(two?.organizing == "organizing 2", "version 2 is still version 2")
        suite.expect((try? Data(contentsOf: dir.appendingPathComponent("prompts/p_main/0002.json"))) == bytesBefore, "its file is byte for byte unchanged")
        suite.expect(((try? prompts.versions(id: "p_main")) ?? []) == [1, 2, 3, 4, 5, 6], "history only grows")

        var info = stat()
        suite.expect(stat(dir.appendingPathComponent("prompts/p_main/0006.json").path, &info) == 0 && (info.st_mode & 0o777) == 0o600, "a version file is mode 0600")

        // The id is a file name: nothing that climbs out is accepted.
        for bad in ["../x", "a/b", "", ".hidden", "a b", String(repeating: "a", count: 65)] {
            var refused = false
            do { _ = try prompts.save(id: bad, organizing: "x", reading: "y") } catch FilerPromptError.badID { refused = true } catch {}
            suite.expect(refused, "prompt id \"\(bad)\" is refused")
        }
        suite.expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("x").path), "and nothing was written outside the prompts folder")

        // The size is a setting.
        let small = FilerPromptStore(directory: dir.appendingPathComponent("small"), maxBytes: 10)
        var tooLarge = false
        do { _ = try small.save(id: "p", organizing: String(repeating: "a", count: 11), reading: "") } catch FilerPromptError.tooLarge { tooLarge = true } catch {}
        suite.expect(tooLarge, "a prompt over the size setting is refused")
        suite.expect((try? small.save(id: "p", organizing: String(repeating: "a", count: 10), reading: ""))?.n == 1, "and one at the setting is kept")

        // Clear Library deletes the library file and nothing in prompts/.
        let libraryDir = dir
        let store = try? FilerStore(directory: libraryDir)
        store?.close()
        for name in [FilerStore.fileName, FilerStore.fileName + "-wal", FilerStore.fileName + "-shm"] { try? FileManager.default.removeItem(at: libraryDir.appendingPathComponent(name)) }
        suite.expect(((try? prompts.versions(id: "p_main")) ?? []).count == 6, "Clear Library leaves every version")

        // The page's model.
        let model = try? FilerPromptModel(store: prompts)
        suite.expect(model?.latest?.n == 6 && model?.organizing == "organizing 2", "the model opens the latest version")
        suite.expect(model?.isDirty == false, "unedited, it is not dirty")
        suite.expect((try? model?.save()) ?? nil == nil, "saving with no edit makes no version")
        model?.organizing = "line one\nline two"
        suite.expect(model?.isDirty == true, "an edit makes it dirty")
        let saved = (try? model?.save(note: "mine")) ?? nil
        suite.expect(saved?.n == 7 && saved?.note == "mine" && model?.isDirty == false, "saving makes version 7")
        suite.expect(FilerPromptText.estimatedTokens(String(repeating: "a", count: 400)) == 100, "four characters a token")
        suite.expect(FilerPromptText.diff("a\nb\nc", "a\nx\nc") == [.same("a"), .removed("b"), .added("x"), .same("c")], "the diff shows the changed line")
        suite.expect(model?.diffOrganizing(1).isEmpty == false, "a version's diff is available")
        let config = FilerConfig()
        suite.expect(config.prompts.isEmpty, "a config starts with no prompt entries")
    }

    // MARK: the frame

    /// The shipped default is written for anyone, not for one person: no typos carried over from a personal prompt, and no name of its own.
    private static func defaultPrompt(_ suite: TestSuite) {
        let rendered = FilerRequestFrame.render(FilerDefaultPrompt.organizing, source: "/Users/someone/Downloads", output: "/Volumes/Disk/Filer-root", account: "someone", home: "/Users/someone")
        suite.expect(rendered.hasPrefix("source folder: Downloads\noutput folder: Filer-root\nOrganize the files"), "the default prompt reaches a request with the two folder names")
        suite.expect(FilerDefaultPrompt.organizing.hasPrefix("source folder: {source}\noutput folder: {output}\n"), "the stored default keeps the two placeholders")
        suite.expect(!FilerDefaultPrompt.organizing.contains("Analze") && !FilerDefaultPrompt.organizing.contains("artififacts"), "the default has none of a personal prompt's typos")
        suite.expect(FilerDefaultPrompt.name != "My prompt", "the default is named for what it is, not for a person")
        suite.expect(FilerDefaultPrompt.reading.hasPrefix("Analyze the contents of the file and not just the name of the file."), "the reading prompt is the planned default")
        // The date the model may use is the file's own: the frame names the fact that holds it and says the other is not a date of the file.
        suite.expect(FilerRequestFrame.system(for: .organize, nonce: "N", webTools: false).contains("File modified"), "the frame says which fact is the file's own date")
        // Whatever the folder is called, its name is not read as a placeholder or substituted twice.
        suite.expect(FilerRequestFrame.render("a {source} b {output} c", source: "{output}", output: "x") == "a {output} b x c", "a folder named like a placeholder is not substituted again")
        suite.expect(FilerRequestFrame.render("keep {braces} and {source}", source: "S", output: "O") == "keep {braces} and S", "other braces stay")
    }

    private static func frameSendsNoLocation(_ suite: TestSuite) {
        let prompt = "File receipts in ~/Documents/Home and \"/Users/tester/Projects/x\" for sam, see file:///Users/tester/a.txt. source {source}"
        let out = FilerRequestFrame.render(prompt, source: "/Users/tester/Downloads", output: "/Users/tester/Out", account: "sam", home: "/Users/tester")
        suite.expect(!out.contains("/Users"), "no /Users in the rendered prompt: \(out)")
        suite.expect(!out.contains("~"), "no ~ in the rendered prompt")
        suite.expect(!out.lowercased().contains("sam,") && !out.contains("for sam"), "the account name is replaced as a word")
        suite.expect(out.hasSuffix("source Downloads"), "the source is its name only")
        for stage in [FilerRequestFrame.Stage.read, .organize] {
            for web in [true, false] {
                let text = FilerRequestFrame.system(for: stage, nonce: "n0nce", webTools: web)
                suite.expect(!text.contains("/Users") && !text.contains("~/"), "the \(stage.rawValue) frame holds no location (web \(web))")
                suite.expect(text.contains("<<<DATA n0nce ...>>>") && text.contains("<<<END-DATA n0nce>>>"), "the \(stage.rawValue) frame names the fence with its nonce")
                suite.expect(text.contains("web search") == web, "the web note is there only with web tools (\(stage.rawValue), \(web))")
            }
        }
        let disclosure = FilerRequestFrame.disclosure(for: .organize)
        suite.expect(disclosure.contains("NONCE") && disclosure.contains("\"do\": \"place\""), "the page's disclosure shows the frame, reply shape included")
    }

    // MARK: recorder

    private static func recorder(_ suite: TestSuite) {
        let dir = temp("recorder")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let store = try? FilerStore(directory: dir) else { suite.expect(false, "a store opens"); return }
        let rec = FilerCallRecorder(store: store, picturesDirectory: dir.appendingPathComponent("calls", isDirectory: true))
        let schema = LuskoAISchema.object(["answer": LuskoAISchema.string()])
        let scripted = ScriptedProvider([
            LuskoAIResponse(text: "not json at all", json: nil, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 11, outputTokens: 3, cachedInputTokens: 5), elapsed: 0.5),
            LuskoAIResponse(text: "{\"answer\":\"yes\"}", json: nil, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 20, outputTokens: 4),
                            elapsed: 0.25, toolUses: [LuskoAIToolUse(name: "WebSearch", input: "{\"query\":\"Twi-Hack\"}")]),
        ])
        var config = LuskoAIProviderConfig(id: "fake", kind: .openAICompatible, baseURL: "http://localhost:1/v1", models: ["text": "fake-model"])
        config.recordConsent()
        let gated = LuskoAIGatedProvider(inner: scripted, config: config, privacy: LuskoAIPrivacy(), keys: LuskoInMemoryAIKeyStore(), log: nil, enforced: true, recorder: rec)
        var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .system, text: "SYS"), LuskoAIMessage(role: .user, text: "USER TEXT", images: [LuskoAIImage(data: Data([1, 2, 3]), mediaType: "image/jpeg")])], schema: schema)
        request.trace = LuskoAITrace(stage: "read", runID: nil, fileIDs: ["812"])
        request.webTools = true
        request.maxOutputTokens = 321
        let semaphore = DispatchSemaphore(value: 0)
        var response: LuskoAIResponse?
        Task { response = try? await gated.complete(request); semaphore.signal() }
        semaphore.wait()
        suite.expect(response?.json?["answer"]?.stringValue == "yes", "the repaired reply is returned")
        let calls = store.calls(runID: nil)
        suite.expect(calls.count == 2, "one attempt is one row, so a repair retry makes two (got \(calls.count))")
        guard calls.count == 2 else { return }
        suite.expect(calls[0].stage == "read" && calls[1].stage == "repair", "the second is a repair: \(calls.map(\.stage))")
        suite.expect(calls[0].reply == "not json at all" && calls[1].reply == "{\"answer\":\"yes\"}", "each row holds its exact reply")
        suite.expect(calls[0].fileIDs == ["812"] && calls[0].model == "fake-model" && calls[0].provider == "fake", "file ids, model and provider are kept")
        suite.expect(calls[0].tokensIn == 11 && calls[0].tokensOut == 3 && calls[0].tokensCached == 5, "tokens are kept")
        suite.expect(calls[1].tokensIn == 20 && calls[1].tokensCached == nil, "a missing cached count stays missing")
        suite.expect(calls[1].tools == "[{\"input\":\"{\\\"query\\\":\\\"Twi-Hack\\\"}\",\"name\":\"WebSearch\"}]", "tool use is recorded: \(calls[1].tools)")
        suite.expect(calls[0].tools == "[]", "and empty when there was none")
        let first = LuskoJSONValue.object([:])
        _ = first
        guard let sent = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(calls[0].request.utf8)) else { suite.expect(false, "the request is JSON"); return }
        suite.expect(sent["messages"]?.arrayValue?.count == 2, "the first request holds both messages")
        suite.expect(sent["messages"]?.arrayValue?[1]["text"]?.stringValue == "USER TEXT", "the user text is exact")
        suite.expect(sent["maxOutputTokens"]?.intValue == 321 && sent["webTools"]?.boolValue == true, "the output limit and the web switch are kept")
        let names = calls[0].pictures
        suite.expect(names.count == 1 && rec.pictureData(names[0]) == Data([1, 2, 3]), "the picture is kept as sent")
        guard let repair = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(calls[1].request.utf8)) else { suite.expect(false, "the repair request is JSON"); return }
        let repairMessages = repair["messages"]?.arrayValue ?? []
        suite.expect(repairMessages.count == 4, "the repair request is the original plus the bad reply and the problem")
        suite.expect(repairMessages.last?["text"]?.stringValue == "Your previous reply was not valid JSON for this schema: the reply contained no JSON object. Reply with only the corrected JSON.", "with the exact repair text")
        var info = stat()
        suite.expect(stat(dir.appendingPathComponent("calls/\(names[0])").path, &info) == 0 && (info.st_mode & 0o777) == 0o600, "a kept picture is mode 0600")

        // Nothing is kept without a recorder.
        let quiet = LuskoAIGatedProvider(inner: ScriptedProvider([LuskoAIResponse(text: "{\"answer\":\"a\"}", json: nil, modelUsed: "m", usage: nil, elapsed: 0)]), config: config, privacy: LuskoAIPrivacy(), keys: LuskoInMemoryAIKeyStore(), log: nil, enforced: true)
        let done = DispatchSemaphore(value: 0)
        Task { _ = try? await quiet.complete(request); done.signal() }
        done.wait()
        suite.expect(store.calls(runID: nil).count == 2, "with no recorder nothing new is kept")

        rec.deleteCalls(runID: nil)
        suite.expect(store.calls(runID: nil).isEmpty && rec.pictureData(names[0]) == nil, "deleting a run's calls removes the rows and the pictures")
    }

    // MARK: web tools (decision 34)

    private static func webTools(_ suite: TestSuite) {
        let tail = ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence", "--setting-sources", "", "--settings", "{\"disableAllHooks\":true}", "--model", "haiku"]
        let off = LuskoClaudeCLI.arguments(model: nil, schema: nil, systemPrompt: nil, streamInput: false)
        suite.expect(off == ["-p", "--output-format", "json", "--tools", ""] + tail, "off: no tool at all: \(off)")
        let on = LuskoClaudeCLI.arguments(model: nil, schema: nil, systemPrompt: nil, streamInput: false, webTools: true)
        suite.expect(on == ["-p", "--output-format", "stream-json", "--verbose", "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch"] + tail, "on: only the two web tools: \(on)")
        let pictures = LuskoClaudeCLI.arguments(model: nil, schema: nil, systemPrompt: nil, streamInput: true, webTools: true)
        suite.expect(pictures == ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch"] + tail,
                     "pictures and web tools together: \(pictures)")
        suite.expect(LuskoClaudeCLI.webToolNames == ["WebSearch", "WebFetch"], "the allowed names are exactly the two")
        let stream = """
        {"type":"system","subtype":"init"}
        {"type":"assistant","message":{"content":[{"type":"text","text":"looking"},{"type":"tool_use","name":"WebSearch","input":{"query":"Twi-Hack"}}]}}
        {"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"WebFetch","input":{"url":"https://example.invalid/a"}}]}}
        {"type":"result","is_error":false,"result":"{}","structured_output":{"a":1}}
        """
        let uses = LuskoClaudeCLI.toolUses(Data(stream.utf8))
        suite.expect(uses.map(\.name) == ["WebSearch", "WebFetch"], "the stream's tool uses are read in order: \(uses)")
        suite.expect(uses.first?.input == "{\"query\":\"Twi-Hack\"}", "with their input")
        let single = "{\"type\":\"result\",\"is_error\":false,\"result\":\"ok\"}"
        suite.expect(LuskoClaudeCLI.toolUses(Data(single.utf8)).isEmpty, "a plain run has none")

        // Through the real provider code and a fake `claude`: the request flag decides the argv.
        let fake = LuskoFakeClaude(response: stream)
        defer { fake.remove() }
        let (provider, _) = fake.provider()
        var request = LuskoAIFixtures.request("hello")
        request.webTools = true
        let done = DispatchSemaphore(value: 0)
        var response: LuskoAIResponse?
        Task { response = try? await provider.complete(request); done.signal() }
        done.wait()
        suite.expect(fake.value(after: "--tools") == "WebSearch,WebFetch", "the fake claude was started with only the web tools")
        suite.expect(response?.toolUses.map(\.name) == ["WebSearch", "WebFetch"], "and the response carries the tool uses")
        let fake2 = LuskoFakeClaude(response: single)
        defer { fake2.remove() }
        let (provider2, _) = fake2.provider()
        let done2 = DispatchSemaphore(value: 0)
        Task { _ = try? await provider2.complete(LuskoAIFixtures.request("hello")); done2.signal() }
        done2.wait()
        suite.expect(fake2.value(after: "--tools") == "", "without the switch the tools are empty")
    }
}
