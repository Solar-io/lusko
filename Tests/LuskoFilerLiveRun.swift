// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The REAL provider run (docs/lusko/WPN-FILER-REBUILD.md Slice M3): the organize pass with `claude -p` through the existing Claude Code provider and AI gate, with no
// window. It runs only when FILER_ORGANIZE_DIR names a folder, so an ordinary `./build.sh --test` never calls a provider. NOTHING MOVES. The earlier
// run of the Decide pass (FILER_LIVE_DIR) went with Decide in Slice 12.

import Foundation

/// The REAL organize pass (docs/lusko/WPN-FILER-REBUILD.md Slice M3): deep read of every file in a folder, then ONE organize request with the
/// person's own prompt, printing where each file WOULD go. Nothing moves, nothing is created: the source and the output root are compared
/// before and after, and the run says so. It runs only when FILER_ORGANIZE_DIR names a folder, so a normal `./build.sh --test` never calls a
/// provider.
///
///   FILER_ORGANIZE_DIR=~/Filer-try-all FILER_ORGANIZE_PROMPT=~/my-prompt.txt FILER_ORGANIZE_OUTPUT=~/Filer-out FILER_ORGANIZE_MODEL=opus \
///   FILER_ORGANIZE_MAPPING=~/Desktop/filer-mapping.txt FILER_LIVE_SEND=yes ./build.sh --test-suite=lusko-filer
///
///   FILER_ORGANIZE_DIR      the folder to read, every level, as files. Read only.
///   FILER_ORGANIZE_PROMPT   a text file holding the organizing prompt ({source} and {output} are filled with folder names).
///   FILER_ORGANIZE_OUTPUT   one EMPTY folder. Only its (empty) tree is read; nothing is written into it.
///   FILER_ORGANIZE_MODEL    the model name given to `claude -p` (a setting, so no model is chosen here).
///   FILER_ORGANIZE_MAPPING  where the mapping file is written. It must NOT be inside the output folder. Default /tmp/filer-organize-mapping.txt.
///   FILER_LIVE_SEND=yes     required: without it the run prints what it would send and sends nothing.
/// Optional: FILER_ORGANIZE_READING (a reading prompt file), FILER_ORGANIZE_MAX (at most this many files), FILER_ORGANIZE_PICTURES=no,
/// FILER_ORGANIZE_WEB=no (no web search or fetch), FILER_ORGANIZE_REPORT (a JSON file of the numbers and rows), FILER_LIVE_CLAUDE (path to `claude`),
/// FILER_ORGANIZE_CONTEXT (the context window the server runs, in tokens, for an OpenAI-compatible server; the batches are sized to it).
/// Keeps every underlying request and reply of a live run, in order, for diagnosis (FILER_ORGANIZE_CALLS). Written out by the run, never by a test.
private final class CallKeeper: LuskoAICallRecording, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String: Any]] = []

    func record(_ call: LuskoAICallRecord) {
        var row: [String: Any] = ["stage": call.stage, "model": call.model, "maxOutputTokens": call.maxOutputTokens, "outcome": call.outcome,
                                  "elapsed": call.elapsed, "replyChars": call.replyText.count, "reply": call.replyText,
                                  "messages": call.messages.map { ["role": $0.role.rawValue, "text": $0.text] }]
        if let error = call.error { row["error"] = error }
        if let usage = call.usage { row["inputTokens"] = usage.inputTokens ?? -1; row["outputTokens"] = usage.outputTokens ?? -1 }
        if let schema = call.schema, let data = try? JSONEncoder().encode(schema), let text = String(data: data, encoding: .utf8) { row["schema"] = text }
        lock.lock(); calls.append(row); lock.unlock()
    }

    func write(to path: String) {
        lock.lock(); let snapshot = calls; lock.unlock()
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: path)) }
    }
}

enum LuskoFilerOrganizeLiveRun {
    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Every file and folder under `root` with its size and modification time, to show that nothing changed.
    private static func listing(_ root: String) -> [String] {
        var out: [String] = []
        let manager = FileManager.default
        if let walker = manager.enumerator(atPath: root) {
            for case let relative as String in walker {
                let attributes = (try? manager.attributesOfItem(atPath: root + "/" + relative)) ?? [:]
                out.append("\(relative)|\(attributes[.size] as? Int ?? -1)|\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)")
            }
        }
        return out.sorted()
    }

    static func run(_ suite: TestSuite) {
        let environment = ProcessInfo.processInfo.environment
        guard let rawDirectory = environment["FILER_ORGANIZE_DIR"] else { return }
        let name = "LuskoFilerOrganizeLiveRun"
        func need(_ key: String) -> String? {
            guard let value = environment[key], !value.isEmpty else { print("LIVE organize: set \(key)."); suite.expect(false, "\(name): \(key) is required"); return nil }
            return value
        }
        guard let promptPath = need("FILER_ORGANIZE_PROMPT"), let rawOutput = need("FILER_ORGANIZE_OUTPUT"), let model = need("FILER_ORGANIZE_MODEL") else { return }
        let source = FilerDiscovery.realPath(LuskoRulePaths.expand(rawDirectory))
        let output = FilerDiscovery.realPath(LuskoRulePaths.expand(rawOutput))
        let mappingPath = LuskoRulePaths.expand(environment["FILER_ORGANIZE_MAPPING"] ?? "/tmp/filer-organize-mapping.txt")
        guard let promptText = try? String(contentsOfFile: LuskoRulePaths.expand(promptPath), encoding: .utf8), !promptText.isEmpty else {
            print("LIVE organize: the prompt file could not be read or is empty."); suite.expect(false, "\(name): the prompt file must be readable"); return
        }
        let readingText = environment["FILER_ORGANIZE_READING"].flatMap { try? String(contentsOfFile: LuskoRulePaths.expand($0), encoding: .utf8) } ?? FilerDefaultPrompt.reading
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: output, isDirectory: &isDirectory), isDirectory.boolValue,
              ((try? FileManager.default.contentsOfDirectory(atPath: output)) ?? ["x"]).isEmpty else {
            print("LIVE organize: the output folder must exist and be empty: \(output)"); suite.expect(false, "\(name): the output folder must be empty"); return
        }
        let mappingReal = FilerDiscovery.realPath((mappingPath as NSString).deletingLastPathComponent) + "/" + (mappingPath as NSString).lastPathComponent
        if FilerRelativePath.contains(place: output, path: mappingReal) {
            print("LIVE organize: the mapping file must be outside the output folder."); suite.expect(false, "\(name): the mapping file must be outside the output folder"); return
        }
        if FilerRelativePath.contains(place: source, path: output) || FilerRelativePath.contains(place: output, path: source) {
            print("LIVE organize: the output folder and the source folder must not contain each other."); suite.expect(false, "\(name): folders must be apart"); return
        }

        let work = URL(fileURLWithPath: "/tmp/lusko-filer-organize-live-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        guard let store = try? FilerStore(directory: work.appendingPathComponent("filer", isDirectory: true)) else { suite.expect(false, "\(name): the store must open"); return }
        var facts: [FilerFileFacts] = []
        _ = FilerDiscovery.scan(root: source) { facts += $0 }
        facts.sort { $0.path < $1.path }
        if let maxFiles = environment["FILER_ORGANIZE_MAX"].flatMap(Int.init) { facts = Array(facts.prefix(maxFiles)) }
        let pictures = environment["FILER_ORGANIZE_PICTURES"] != "no"
        var readSettings = FilerDeepReadSettings()
        var organizeSettings = FilerOrganizeSettings()
        if environment["FILER_ORGANIZE_WEB"] == "no" { readSettings.webTools = false; organizeSettings.webTools = false }
        print("LIVE organize plan: \(facts.count) files from \((source as NSString).lastPathComponent), output folder \((output as NSString).lastPathComponent) (empty), model \(model), pictures \(pictures ? "on" : "off"), web tools \(organizeSettings.webTools ? "on" : "off"). Each file's text, pictures and properties (GPS included) go to the model through `claude -p`; no path or account name does. Nothing is moved or created.")
        suite.expect(!facts.isEmpty, "\(name): the folder has files")
        guard environment["FILER_LIVE_SEND"] == "yes" else { print("LIVE organize: nothing was sent. Run again with FILER_LIVE_SEND=yes to send."); return }

        // Claude Code by default. FILER_ORGANIZE_BASE_URL names an OpenAI-compatible server instead (for example a model on a tailnet host), and then the
        // gate's own rules apply to it: a tailnet address needs no key, any other host needs the consent recorded below.
        var config: LuskoAIProviderConfig
        if let base = environment["FILER_ORGANIZE_BASE_URL"], !base.isEmpty {
            config = LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: base, models: ["text": model, "vision": model])
        } else {
            config = LuskoAIProviderConfig(id: "claude", kind: .claudeCLI, models: ["text": model, "vision": model])
            config.claudePath = environment["FILER_LIVE_CLAUDE"].map { LuskoRulePaths.expand($0) }
        }
        config.sendImages = pictures
        // FILER_ORGANIZE_CONTEXT is the context window the server runs (Ollama's num_ctx). Without it the provider's default for its kind is used.
        if let window = environment["FILER_ORGANIZE_CONTEXT"].flatMap(Int.init) { config.contextTokens = window }
        config.recordConsent()
        let providerID = config.id
        var ai = LuskoAIConfig()
        ai.enabled = true
        ai.providers = [config]
        ai.textProvider = providerID
        ai.visionProvider = providerID
        // FILER_ORGANIZE_CALLS names a JSON file that keeps every request as sent and its reply (for diagnosis). Nothing is kept without it.
        let calls = environment["FILER_ORGANIZE_CALLS"] == nil ? nil : CallKeeper()
        let gate = LuskoAIGate(keys: LuskoInMemoryAIKeyStore(), log: nil, recorder: calls)
        guard case .success(let provider) = gate.provider(config: ai, capability: .text) else { suite.expect(false, "\(name): the provider must pass the gate"); return }

        let before = (source: listing(source), output: listing(output))
        _ = try? store.upsert(facts, folderID: "live", arrival: true, generation: store.beginScan())
        let rows = facts.compactMap { store.row(path: $0.path) }
        let sourceName = (source as NSString).lastPathComponent, outputName = (output as NSString).lastPathComponent
        let started = Date()

        // Deep read.
        let reader = FilerDeepReader(store: store, provider: provider, providerID: providerID, model: model, picturesAllowed: pictures, settings: readSettings, readingPrompt: readingText,
                                     sourceLabel: { _ in sourceName })
        let readResult = Box<FilerDeepReader.Result?>(nil)
        let readDone = DispatchSemaphore(value: 0)
        Task { readResult.value = await reader.read(rows, progress: { print("LIVE read: file \($0.fileID) \($0.kind)") }); readDone.signal() }
        readDone.wait()
        let read = readResult.value ?? FilerDeepReader.Result()
        let readWall = Date().timeIntervalSince(started)
        print("LIVE read: files=\(rows.count) requests=\(read.requests) in=\(read.tokensIn) out=\(read.tokensOut) wall=\(String(format: "%.1f", readWall))s stopped=\(read.stopped ?? "no")")

        // Organize.
        let place = FilerPlace(key: "o1", path: output)
        let runner = FilerPlanRunner(store: store, provider: provider, providerID: providerID, model: model, settings: organizeSettings, places: [place], promptText: promptText)
        let organizeStarted = Date()
        let planResult = Box<FilerPlanResult?>(nil)
        let planDone = DispatchSemaphore(value: 0)
        Task { planResult.value = await runner.run(rows: rows, purpose: "workbench", sourceName: sourceName, outputName: outputName, sourceLabel: { _ in sourceName }); planDone.signal() }
        planDone.wait()
        let organizeWall = Date().timeIntervalSince(organizeStarted)
        if let calls, let path = environment["FILER_ORGANIZE_CALLS"] { calls.write(to: LuskoRulePaths.expand(path)) }
        var report: [String: Any] = ["files": rows.count, "readRequests": read.requests, "readTokensIn": read.tokensIn, "readTokensOut": read.tokensOut, "readSeconds": readWall, "organizeSeconds": organizeWall]
        switch planResult.value {
        case .planned(let runID, let planned, let notes)?:
            for row in planned.sorted(by: { $0.fromPath < $1.fromPath }) {
                let from = String(row.fromPath.dropFirst(source.count + 1))
                switch row.doing {
                case .place where row.problem == nil: print("ROW \(from) -> \(row.folder.isEmpty ? "" : row.folder + "/")\(row.name) | why: \(row.why)")
                case .noHome: print("ROW \(from) -> (no home) | why: \(row.why)")
                default: print("ROW \(from) -> (waits) | \(row.problem.map { "PROBLEM: \($0)" } ?? "why: \(row.why)")")
                }
            }
            let info = store.planRun(id: runID)
            print("LIVE organize: rows=\(planned.count) placed=\(planned.filter { $0.doing == .place && $0.problem == nil }.count) problems=\(planned.filter { $0.problem != nil }.count) in=\(info?.tokensIn ?? 0) out=\(info?.tokensOut ?? 0) wall=\(String(format: "%.1f", organizeWall))s")
            if !notes.summary.isEmpty { print("LIVE summary: \(notes.summary)") }
            for line in notes.attention { print("LIVE attention: \(line)") }
            let mapping = FilerMappingText.render(rows: planned, notes: notes, placeNames: ["o1": outputName])
            do { try mapping.write(toFile: mappingPath, atomically: true, encoding: .utf8); print("LIVE mapping written to \(mappingPath)") } catch { print("LIVE mapping could not be written to \(mappingPath): \(error)") }
            report["rows"] = planned.map { ["from": $0.fromPath, "to": $0.destination ?? "", "doing": $0.doing.rawValue, "problem": $0.problem ?? "", "why": $0.why] }
            report["organizeTokensIn"] = info?.tokensIn ?? 0
            report["organizeTokensOut"] = info?.tokensOut ?? 0
            suite.expect(planned.count == rows.count, "\(name): a row for every file")
        case .tooLarge(let estimate, let limit)?:
            print("LIVE organize: the set is too large for one request (about \(estimate) tokens, setting \(limit)). Raise the input setting or wait for staged organizing (Slice M8).")
            suite.expect(false, "\(name): the set fits one request")
        case .failed(let why)?: print("LIVE organize: failed: \(why)"); suite.expect(false, "\(name): the organize request failed: \(why)")
        case nil: suite.expect(false, "\(name): no result")
        }
        let after = (source: listing(source), output: listing(output))
        let unchanged = after.source == before.source && after.output == before.output
        print("LIVE nothing moved: \(unchanged ? "yes, the source and the output folder are exactly as they were" : "NO - SOMETHING CHANGED")")
        suite.expect(unchanged, "\(name): the source and the output folder are unchanged")
        if let path = environment["FILER_ORGANIZE_REPORT"], let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: LuskoRulePaths.expand(path))) }
    }
}
