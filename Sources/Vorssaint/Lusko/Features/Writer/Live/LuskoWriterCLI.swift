// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §8). Writer from a shell, with no TCC grant and no app launch:
//
//   --writer-check                    helper + model present, engine starts in < 2 s, answers a canned prompt,
//                                     owns no inet socket, exits when told. Exit 0 = all good, 1 = a check failed,
//                                     3 = no helper or no model to check.
//   --writer-check --idle-unload [N] starts the engine with an N-second idle time (default 120), answers one request, then
//                                     waits for the helper to exit by itself. PASS if it is gone between N-1 and N+5 s.
//   --writer-check "<text>"           the shipped pipeline on one string. stdout = the fixed text and nothing else;
//                                     notes (rules-only, why) go to stderr.
//   --writer-eval [corpus.jsonl] [--mode auto]  the WPW-1 corpus through the real pipeline and engine, §10 thresholds (--mode auto: Automatic's word boundaries, WPW-7); also the
//                                     local-only set when it exists (counts only). Exit 1 below threshold.
//        [--no-model] [--no-body] [--limit N] [--no-local] [--local <path>] [--local-limit N] [--model <gguf>]
//        [--remote <base URL> --remote-model <name> --i-agree-to-send]   (developer build) the same run against an OpenAI-compatible server (also on --writer-eval-l2)
//   --writer-eval-rewrite <jsonl>     Strike RW1: the sentence-rewrite corpus (Tests/Fixtures/writer-rewrite-corpus.jsonl) through the real engine, gate and
//                                     guards; prints the rewrite metrics and thresholds. Exit 1 below threshold.
//        [--model <gguf>] [--limit N] [--no-pregate] [--no-postgate]   (the last two measure the model alone)
//   --writer-download                 the one-time model download, progress on stderr. Exit 0 = verified and in place.
//   --writer-hud-gallery <state> <light|dark> [s]  one Strike HUD state on screen over a stand-in window, for screenshots
//                                     (Live/LuskoWriterHUDGallery.swift).
//
// Typed text is never logged; the only text this prints is what the caller passed in on `--writer-check "<text>"`.

import AppKit
import Foundation

enum LuskoWriterCLI {
    static let flags = ["--writer-check", "--writer-eval", "--writer-eval-rewrite", "--writer-eval-l2", "--writer-review", "--writer-download",
                        "--writer-vision", LuskoWriterHUDGallery.flag]
    static let defaultCorpus = "Tests/Fixtures/writer-corpus.jsonl"

    /// `--model-id <id>` for this run only: which model the CLI uses, without changing the choice the app stores.
    nonisolated(unsafe) private static var modelIDOverride: String?

    static func handles(_ arguments: [String]) -> Bool { arguments.contains { flags.contains($0) } }

    static func run(arguments: [String]) -> Int32 {
        modelIDOverride = value(of: "--model-id", in: arguments)
        if let index = arguments.firstIndex(of: "--writer-vision") { return vision(path: arguments.count > index + 1 ? arguments[index + 1] : "", rest: Array(arguments.dropFirst(index + 1))) }
        if arguments.contains("--writer-download") { return download() }
        if let index = arguments.firstIndex(of: LuskoWriterHUDGallery.flag) { return LuskoWriterHUDGallery.run(Array(arguments.dropFirst(index + 1))) }
        if let index = arguments.firstIndex(of: "--writer-eval-rewrite") { return evaluateRewrite(Array(arguments.dropFirst(index + 1))) }
        if let index = arguments.firstIndex(of: "--writer-eval-l2") { return evaluateL2(Array(arguments.dropFirst(index + 1))) }
        if let index = arguments.firstIndex(of: "--writer-review") { return reviewSentences(Array(arguments.dropFirst(index + 1))) }
        if let index = arguments.firstIndex(of: "--writer-eval") { return evaluate(Array(arguments.dropFirst(index + 1))) }
        if let index = arguments.firstIndex(of: "--writer-check") {
            let rest = Array(arguments.dropFirst(index + 1))
            let text = rest.first.flatMap { $0.hasPrefix("--") ? nil : $0 }
            return check(text: text, rest: rest)
        }
        return 64
    }

    // MARK: shared

    private static func say(_ line: String) { print(line) }
    private static func note(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

    private struct Setup {
        var paths: LuskoWriterModelPaths
        var manifest: LuskoWriterModelManifest
        var modelFile: URL
        /// The vision projector the helper is started with, when the model has one (nil for a `--model` override).
        var projectorFile: URL?
        var modelReady: Bool
        var helper: URL?
    }

    private static func setup(modelOverride: String? = nil) -> Setup {
        let paths = LuskoWriterModelPaths(container: LuskoConfigPaths.containerURL)
        let manifest = LuskoWriterModelManifest.with(id: modelIDOverride ?? UserDefaults.standard.string(forKey: LuskoWriterDefaults.modelIDKey))
        if let modelOverride {
            let url = URL(fileURLWithPath: modelOverride)
            return Setup(paths: paths, manifest: manifest, modelFile: url, projectorFile: nil,
                         modelReady: FileManager.default.fileExists(atPath: url.path), helper: LuskoWriterEngineProcess.bundledHelper())
        }
        return Setup(paths: paths, manifest: manifest, modelFile: paths.modelFile(manifest), projectorFile: paths.projectorFile(manifest),
                     modelReady: LuskoWriterModelStore.state(for: manifest, paths: paths).isReady, helper: LuskoWriterEngineProcess.bundledHelper())
    }

    private static func value(of flag: String, in rest: [String]) -> String? {
        guard let i = rest.firstIndex(of: flag), i + 1 < rest.count, !rest[i + 1].hasPrefix("--") else { return nil }
        return rest[i + 1]
    }

    /// Why Writer would run on its rules alone, in one sentence.
    private static func rulesOnlyReason(_ s: Setup) -> String {
        if s.helper == nil { return "the language engine (helper) is not part of this build" }
        if !s.modelReady { return "the language model is not downloaded yet (run with --writer-download)" }
        return "the engine did not start"
    }

    /// `--remote <base URL> --remote-model <name>` (eval only): the same measurement against an OpenAI-compatible server instead of the bundled engine, through
    /// the routed engine Strike uses. Naming the server on the command line is the agreement for this run. Nothing is stored.
    private static func remoteEngine(_ rest: [String]) -> LuskoWriterRoutedEngine? {
        if remoteRefusal(rest) != nil { return nil }
        guard let base = value(of: "--remote", in: rest), let model = value(of: "--remote-model", in: rest) else { return nil }
        var central = LuskoAICentralConfig()
        var provider = LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, displayName: "Remote", baseURL: base, models: ["text": model])
        // A thinking model spends the one-token answer on its reasoning; `--remote-reasoning none` asks the server not to think (as the provider's own setting does).
        provider.reasoningEffort = value(of: "--remote-reasoning", in: rest)
        central.setProvider(provider)
        central.setSelection(tool: .strike, text: "remote")
        central.recordConsent(tool: .strike, providerID: "remote")
        let config = LuskoAICentral.gateConfig(tool: .strike, toolEnabled: true, central: central)
        return LuskoWriterRoutedEngine(onDevice: { nil }, selection: { config }, gate: { LuskoAIGate(keys: LuskoInMemoryAIKeyStore()) })
    }

    /// Why `--remote` is refused, or nil when it may run (or was not asked for). The run sends the committed eval corpus to a server, so: the developer
    /// build only, an explicit `--i-agree-to-send`, the app's own address rule, and nothing that reads the person's own text.
    private static func remoteRefusal(_ rest: [String]) -> String? {
        guard rest.contains("--remote") else { return nil }
        guard AppInfo.isDeveloperBuild else { return "--remote is for the developer build only" }
        guard let base = value(of: "--remote", in: rest), value(of: "--remote-model", in: rest) != nil else {
            return "--remote needs an address and --remote-model <name>"
        }
        guard rest.contains("--i-agree-to-send") else {
            return "--remote sends the eval sentences to \(base). Add --i-agree-to-send to agree"
        }
        if let problem = LuskoAIEndpoints.baseURLProblem(base, allowTailnetHTTP: true) { return "--remote address refused: \(problem)" }
        for flag in ["--local", "--local-limit", "--dump"] where rest.contains(flag) {
            return "--remote cannot be combined with \(flag): it would read or keep the person's own text"
        }
        // Only the committed corpora go out: a corpus path of one's own could hold real writing.
        if let path = rest.first.flatMap({ $0.hasPrefix("--") ? nil : $0 }),
           !["writer-corpus.jsonl", "writer-l2-corpus.jsonl"].contains(URL(fileURLWithPath: path).lastPathComponent) {
            return "--remote sends only the committed eval corpora (writer-corpus.jsonl, writer-l2-corpus.jsonl)"
        }
        return nil
    }

    /// Prints where the eval sentences go, before the first request.
    private static func announceRemote(_ rest: [String]) {
        note("remote eval: sending the committed eval corpus sentences (no typed text) to \(value(of: "--remote", in: rest) ?? "") model \(value(of: "--remote-model", in: rest) ?? "")")
    }

    /// A long run that is interrupted (Ctrl-C, a timeout's SIGTERM) still unloads the 2.8 GB engine before it leaves.
    private static var signalSources = [DispatchSourceSignal]()
    private static func stopOnSignal(_ engine: LuskoWriterEngineProcess) {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler {
                engine.stop()
                exit(128 + sig)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: --writer-vision

    /// One picture through the Strike provider, the path the Clipboard Organizer's on-device option takes: the real engine, the
    /// real provider and one image. Prints the reply. `--ask "<question>"` changes the question.
    private static func vision(path: String, rest: [String]) -> Int32 {
        let s = setup()
        guard let helper = s.helper, s.modelReady else {
            note("the model or the helper is missing (run --writer-download, with --model-id for another model)")
            return 3
        }
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { note("cannot read \(path)"); return 2 }
        let mediaType = path.lowercased().hasSuffix(".png") ? "image/png" : "image/jpeg"
        let engine = LuskoWriterEngineProcess(helper: helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: true,
                                              idleSeconds: nil, contextTokens: s.manifest.contextTokens)
        defer { engine.stop() }
        stopOnSignal(engine)
        let provider = LuskoAIStrikeProvider(config: LuskoAIProviderConfig(id: "strike", kind: .strike, models: ["text": "strike"]),
                                             engine: CLIStrikeEngine(engine: engine))
        let question = value(of: "--ask", in: rest) ?? "Describe this picture in two or three sentences."
        var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: question, images: [LuskoAIImage(data: data, mediaType: mediaType)])])
        request.temperature = 0
        request.maxOutputTokens = 300
        request.timeout = 180
        let started = Date()
        let box = VisionOutcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do { box.result = .success(try await provider.complete(request)) } catch { box.result = .failure(error) }
            done.signal()
        }
        done.wait()
        switch box.result {
        case .success(let reply)?:
            say(reply.text)
            note(String(format: "writer: vision reply in %.1f s, model %@", locale: LuskoWriterFormat.posix,
                        Date().timeIntervalSince(started), s.manifest.id as NSString))
            return 0
        case .failure(let error)?:
            note("writer: vision call failed: \(error)")
            return 1
        case nil:
            note("writer: vision call ended without a reply")
            return 1
        }
    }

    /// Carries the one result of `vision` from its Task back to the waiting thread.
    private final class VisionOutcome: @unchecked Sendable {
        var result: Result<LuskoAIResponse, Error>?
    }

    /// The Strike provider's engine, backed by a CLI-owned engine process. The app's bridge does the same thing for the app's engine.
    private struct CLIStrikeEngine: LuskoAIStrikeEngine, @unchecked Sendable {
        let engine: LuskoWriterEngineProcess

        func availability() async -> LuskoAIStrikeAvailability { engine.isAvailable ? .ready : .notDownloaded }

        func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult {
            guard engine.startAndWait(timeout: min(60, timeout)) != nil else { return .failed }
            var cutOff = false
            switch engine.chat(body: body, timeout: timeout, onCutOff: { cutOff = true }) {
            case .text(let text): return cutOff ? .cutOff(text) : .text(text)
            case .failed(.timeout): return .timedOut
            case .failed(.badResponse): return .badResponse
            case .failed(.unavailable): return .failed
            }
        }

        func acceptsImages() async -> Bool { engine.acceptsImages }
        var chosenModelReadsPictures: Bool { engine.acceptsImages }
    }

    // MARK: --writer-download

    private static func download() -> Int32 {
        let s = setup()
        if s.modelReady { say("Writer model already in place: \(s.modelFile.path)"); return 0 }
        note("Downloading \(s.manifest.displayName) (\(s.manifest.totalBytes / 1_000_000) MB) from \(s.manifest.host). This is the only time Writer uses the network.")
        var lastPercent = -1
        let result = LuskoWriterDownloader.runBlocking(manifest: s.manifest, paths: s.paths) { progress in
            let percent = Int(progress.fraction * 100)
            if percent != lastPercent {
                lastPercent = percent
                note(String(format: "  %3d%%  %d / %d MB  %.1f MB/s", locale: LuskoWriterFormat.posix, percent, Int(progress.bytesDone / 1_000_000),
                            Int(progress.bytesTotal / 1_000_000), progress.bytesPerSecond / 1_000_000))
            }
        }
        switch result {
        case .success(let url): say("Writer model verified and in place: \(url.path)"); return 0
        case .failure(let error): note(error.message); return 1
        }
    }

    // MARK: --writer-check

    private static func check(text: String?, rest: [String]) -> Int32 {
        let s = setup(modelOverride: value(of: "--model", in: rest))
        let spell = LuskoWriterSystemSpellChecker()
        if rest.contains("--idle-unload") {
            return idleUnload(s, seconds: value(of: "--idle-unload", in: rest).flatMap { TimeInterval($0) } ?? LuskoWriterEngineLifecycle.defaultIdleSeconds)
        }
        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: s.modelReady, idleSeconds: nil)
        defer { engine.stop() }
        stopOnSignal(engine)

        if let text {
            let started = engine.isAvailable ? engine.startAndWait(timeout: 20) : nil
            var options = LuskoWriterPipelineOptions()
            options.bodyPass = true
            options.bodyTimeout = 3
            // The same dictionary the running app uses: this is how an agent checks that a word is left alone.
            options.dictionary = LuskoWriterDictionaryStore(
                url: LuskoWriterDictionaryStore.fileURL(container: LuskoConfigPaths.containerURL)).snapshot
            let result = LuskoWriterPipeline.run(text, options: options, spell: spell, engine: started == nil ? nil : engine)
            say(result.text)
            if started == nil || result.rulesOnly {
                note("writer: rules-only result — \(rulesOnlyReason(s)).")
            }
            return 0
        }

        var failed = false
        func report(_ ok: Bool, _ line: String) { say((ok ? "PASS  " : "FAIL  ") + line); if !ok { failed = true } }

        guard let helper = s.helper else {
            say("MISSING  helper: no Contents/Helpers/lusko-llm in this build (Vendor/llama/build, then Tools/lusko-writer-helper.sh stage-sign)")
            return 3
        }
        report(true, "helper present: \(helper.path)")
        guard s.modelReady else {
            say("MISSING  model: \(s.modelFile.path) (run --writer-download; \(s.manifest.totalBytes / 1_000_000) MB, one time)")
            return 3
        }
        report(true, "model present: \(s.modelFile.lastPathComponent)")

        guard let seconds = engine.startAndWait(timeout: 20) else {
            report(false, "engine did not become ready within 20 s")
            return 1
        }
        report(seconds < 2.0, String(format: "engine ready in %.2f s (limit 2 s)", locale: LuskoWriterFormat.posix, seconds))
        guard let pid = engine.processID else { report(false, "engine has no process"); return 1 }

        let canned = LuskoWriterPrompt.labelRequest(sentence: "can you check whether the deploy finished")
        let t0 = ProcessInfo.processInfo.systemUptime
        let answer = engine.complete(canned, timeout: 5)
        let ms = (ProcessInfo.processInfo.systemUptime - t0) * 1000
        if case .text(let reply) = answer, LuskoWriterPrompt.parseLabel(reply) == true {
            report(true, String(format: "canned prompt answered Q in %.0f ms", locale: LuskoWriterFormat.posix, ms))
        } else {
            report(false, "canned prompt not answered correctly: \(answer)")
        }
        if let rss = LuskoWriterEngineProcess.residentBytes(of: pid) { say(String(format: "INFO  resident memory %.2f GB", locale: LuskoWriterFormat.posix, Double(rss) / 1e9)) }

        let sockets = inetSockets(of: pid)
        report(sockets.isEmpty, sockets.isEmpty ? "helper owns no inet sockets (lsof -a -i -p \(pid))" : "helper owns inet sockets: \(sockets.joined(separator: "; "))")

        engine.stop()
        let gone = waitUntilGone(pid, timeout: 5)
        report(gone, "helper exits when stopped (pid \(pid))")
        return failed ? 1 : 0
    }

    /// Acceptance (4): after the idle time with no request, the helper pid is gone.
    private static func idleUnload(_ s: Setup, seconds: TimeInterval) -> Int32 {
        guard s.helper != nil, s.modelReady else { say("MISSING  helper or model; nothing to time"); return 3 }
        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: true, idleSeconds: seconds)
        defer { engine.stop() }
        stopOnSignal(engine)
        guard engine.startAndWait(timeout: 20) != nil, let pid = engine.processID else { say("FAIL  engine did not start"); return 1 }
        _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "is the build green"), timeout: 5)
        let idleStart = ProcessInfo.processInfo.systemUptime
        say("engine up (pid \(pid)); idle time \(Int(seconds)) s, waiting for it to unload by itself")
        while ProcessInfo.processInfo.systemUptime - idleStart < seconds + 5 {
            if kill(pid, 0) != 0 && errno == ESRCH { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - idleStart
        let gone = kill(pid, 0) != 0 && errno == ESRCH
        let onTime = gone && elapsed >= seconds - 1
        say(String(format: "%@  helper pid %d %@ after %.1f s idle (expected %.0f s, window -1/+5)", locale: LuskoWriterFormat.posix, onTime ? "PASS" : "FAIL", pid, gone ? "gone" : "STILL RUNNING", elapsed, seconds))
        return onTime ? 0 : 1
    }

    private static func inetSockets(of pid: Int32) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-a", "-i", "-p", String(pid), "-Fn"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return ["lsof could not run"] }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.split(separator: "\n").filter { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }

    private static func waitUntilGone(_ pid: Int32, timeout: TimeInterval) -> Bool {
        let started = ProcessInfo.processInfo.systemUptime
        while ProcessInfo.processInfo.systemUptime - started < timeout {
            if kill(pid, 0) != 0 && errno == ESRCH { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    // MARK: --writer-eval

    private static func evaluate(_ rest: [String]) -> Int32 {
        if let refusal = remoteRefusal(rest) { note("writer-eval: \(refusal)"); return 64 }
        let s = setup(modelOverride: value(of: "--model", in: rest))
        let spell = LuskoWriterSystemSpellChecker()
        let corpusPath = rest.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? defaultCorpus
        guard let data = FileManager.default.contents(atPath: corpusPath) else {
            note("writer-eval: cannot read \(corpusPath)")
            return 64
        }
        let parsed = LuskoWriterCorpus.parse(data)
        guard !parsed.lines.isEmpty, parsed.malformed == 0 else {
            note("writer-eval: \(parsed.malformed) malformed line(s), \(parsed.lines.count) usable in \(corpusPath)")
            return 64
        }

        var options = LuskoWriterEval.Options()
        options.limit = value(of: "--limit", in: rest).flatMap { Int($0) }
        options.pipeline.bodyPass = !rest.contains("--no-body")
        // The same gate every live path sets; `--min-model-words 0` lets the model see every sentence (to measure what the gate costs).
        options.pipeline.minModelWords = value(of: "--min-model-words", in: rest).flatMap { Int($0) } ?? LuskoWriterModelPolicy.minSentenceWords
        options.pipeline.budget = 30
        options.pipeline.bodyTimeout = 3
        let wantModel = !rest.contains("--no-model")

        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: s.modelReady, idleSeconds: nil)
        defer { engine.stop() }
        stopOnSignal(engine)
        var active: LuskoWriterCompleting?
        let remote = wantModel ? remoteEngine(rest) : nil
        if let remote {
            active = remote
            announceRemote(rest)
            // A server answers in about a second, not in the bundled model's 100 ms: allow it, so the run measures accuracy (not interactivity).
            options.pipeline.pickTimeout = 6
            options.pipeline.labelTimeout = 6
            options.pipeline.bodyTimeout = 12
            note("writer-eval: remote \(value(of: "--remote", in: rest) ?? "") model \(value(of: "--remote-model", in: rest) ?? "")")
            _ = remote.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 60)
        } else if wantModel, engine.isAvailable {
            if let seconds = engine.startAndWait(timeout: 30) {
                active = engine
                note(String(format: "writer-eval: engine ready in %.2f s", locale: LuskoWriterFormat.posix, seconds))
                // one throwaway request: the first one pays Metal pipeline warm-up, which is not what a typed sentence costs
                _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 10)
            } else { note("writer-eval: the engine did not start; running rules only") }
        } else if wantModel {
            note("writer-eval: \(rulesOnlyReason(s)); running rules only")
        }
        options.pipeline.useModel = active != nil

        // WPW-7: `--mode auto` scores Automatic's word-boundary decisions on the correct lines (the §10 false-fix rate).
        if let mode = value(of: "--mode", in: rest) {
            guard mode == "auto" else { note("writer-eval: unknown --mode \(mode) (the only mode is auto)"); return 64 }
            say("engine: \(active != nil ? "model (\(remote != nil ? "remote " + (value(of: "--remote-model", in: rest) ?? "") : s.manifest.displayName))" : "none (rules only)")")
            let lines = options.limit.map { Array(parsed.lines.prefix($0)) } ?? parsed.lines
            let report = LuskoWriterAutomatic.evaluate(lines, options: options.pipeline, spell: spell, engine: active)
            say(LuskoWriterAutomatic.render(report))
            for reason in report.violations { note("writer-eval: \(reason)") }
            return report.violations.isEmpty ? 0 : 1
        }

        say("engine: \(active != nil ? "model (\(remote != nil ? "remote " + (value(of: "--remote-model", in: rest) ?? "") : s.manifest.displayName))" : "none (rules only)")")
        let report = LuskoWriterEval.evaluate(parsed.lines, options: options, spell: spell, engine: active)
        say(LuskoWriterEval.render(report))
        var failed = !report.violations.isEmpty
        if let process = active as? LuskoWriterEngineProcess, let pid = process.processID, let rss = LuskoWriterEngineProcess.residentBytes(of: pid) {
            say(String(format: "  resident memory with the model loaded: %.2f GB", locale: LuskoWriterFormat.posix, Double(rss) / 1e9))
        }

        if !rest.contains("--no-local") {
            // The local set is opt-in: a path the caller names with `--local <file>`; with none, nothing local is read.
            if let localPath = value(of: "--local", in: rest), let localData = FileManager.default.contents(atPath: localPath) {
                let messages = LuskoWriterCorpus.parseLocal(localData)
                var localOptions = options
                localOptions.limit = value(of: "--local-limit", in: rest).flatMap { Int($0) }
                let local = LuskoWriterEval.evaluateLocal(messages, options: localOptions, spell: spell, engine: active)
                say("")
                say(LuskoWriterEval.render(local))
                if local.typedQuestionChanged > 0 || local.escapes > 0 { failed = true }
            } else {
                say("\nLOCAL-ONLY set: no readable --local file given (skipped)")
            }
        }
        return failed ? 1 : 0
    }

    // MARK: --writer-eval-rewrite

    /// Strike L2: `--writer-eval-l2 <jsonl> [--model <gguf>] [--limit N]`. Counts only on stdout; the corpus text never prints.
    /// `--writer-review <file>`: each line is `preceding<TAB>sentence` (or just the sentence). Runs the whole sentence review (typo table, the
    /// model under the L2 v2 guards, routing) on the real engine and prints what would be written or offered. A local check: the lines are the
    /// caller's own text and nothing is stored. `--instruction "<text>" [--strength light|standard|strong]` reviews as an app bound to a profile
    /// with that instruction would be (default strength light).
    private static func reviewSentences(_ rest: [String]) -> Int32 {
        let s = setup(modelOverride: value(of: "--model", in: rest))
        guard let path = rest.first.flatMap({ $0.hasPrefix("--") ? nil : $0 }), let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            note("writer-review: give a file of sentences")
            return 64
        }
        LuskoWriterL2.applyMeasurementSwitches(mode: nil, extras: value(of: "--l2-extras", in: rest))
        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: s.modelReady, idleSeconds: nil)
        defer { engine.stop() }
        stopOnSignal(engine)
        guard engine.isAvailable, engine.startAndWait(timeout: 60) != nil else {
            note("writer-review: \(rulesOnlyReason(s)); needs the engine. UNTESTED.")
            return 66
        }
        _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 20)
        var options = LuskoWriterPipelineOptions()
        options.capitals = true
        options.addMissing = .questionsOnly
        options.useModel = true
        options.bodyPass = false
        let spell = LuskoWriterSystemSpellChecker()
        var style: LuskoWriterReviewStyle?
        if let instruction = value(of: "--instruction", in: rest) {
            var profile = LuskoWriterProfile.starterCustomProfile()
            profile.instruction = instruction
            profile.strength = value(of: "--strength", in: rest).flatMap { LuskoWriterProfileStrength(rawValue: $0) } ?? .light
            style = LuskoWriterReviewStyle(profile: profile)
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = raw.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let (preceding, sentence) = parts.count == 2 ? (parts[0], parts[1]) : ("", parts[0])
            let target = LuskoWriterReviewTarget(text: sentence, start: preceding.utf16.count, preceding: preceding, finished: true)
            let started = Date()
            let result = LuskoWriterSentenceReview.review(target, options: options, spell: spell, engine: engine, useRulesFallback: true, timeout: 3,
                                                      style: style)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let verdict = result.text == sentence ? "unchanged" : (result.offer ? "OFFER (\(result.changedWords) words)" : "applied")
            say("[\(verdict)\(result.refusedBy.map { ", refused \($0)" } ?? ""), \(ms) ms] \(sentence)\n    -> \(result.text)")
        }
        return 0
    }

    private static func evaluateL2(_ rest: [String]) -> Int32 {
        if let refusal = remoteRefusal(rest) { note("writer-eval-l2: \(refusal)"); return 64 }
        let s = setup(modelOverride: value(of: "--model", in: rest))
        guard let path = rest.first.flatMap({ $0.hasPrefix("--") ? nil : $0 }), let data = FileManager.default.contents(atPath: path) else {
            note("writer-eval-l2: give the corpus path (JSONL)")
            return 64
        }
        // L2 v2 measurement switches (the eval CLI only): `--l2-mode strict|loose`, `--l2-extras negation,numbers,...`
        LuskoWriterL2.applyMeasurementSwitches(mode: value(of: "--l2-mode", in: rest), extras: value(of: "--l2-extras", in: rest))
        note("writer-eval-l2: mode \(LuskoWriterL2.mode == .strict ? "strict" : "loose") extras \(LuskoWriterL2.extras.sorted())")
        let parsed = LuskoWriterL2Eval.parse(data)
        guard !parsed.lines.isEmpty, parsed.malformed == 0 else {
            note("writer-eval-l2: \(parsed.malformed) malformed line(s), \(parsed.lines.count) usable")
            return 64
        }
        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: s.modelReady, idleSeconds: nil)
        defer { engine.stop() }
        stopOnSignal(engine)
        let remote = remoteEngine(rest)
        if let remote {
            announceRemote(rest)
            note("writer-eval-l2: remote \(value(of: "--remote", in: rest) ?? "") model \(value(of: "--remote-model", in: rest) ?? "")")
            _ = remote.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 60)
        } else {
            guard engine.isAvailable, let seconds = engine.startAndWait(timeout: 60) else {
                note("writer-eval-l2: \(rulesOnlyReason(s)); the L2 job needs the engine. UNTESTED.")
                return 66
            }
            note(String(format: "writer-eval-l2: engine ready in %.2f s", locale: LuskoWriterFormat.posix, seconds))
            _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 20)
        }
        // `--restart-every N`: stop and restart the engine before every Nth line (a segmented run). Without it the run is continuous.
        let restartEvery = value(of: "--restart-every", in: rest).flatMap { Int($0) }
        // `--dump <file>`: one JSON object per line with the input and what shipped. It holds the user's text, so it is a LOCAL file only.
        var dumpLines = [String]()
        let dumpPath = value(of: "--dump", in: rest)
        let report = LuskoWriterL2Eval.evaluate(parsed.lines, engine: remote ?? engine, spell: LuskoWriterSystemSpellChecker(),
                                                limit: value(of: "--limit", in: rest).flatMap { Int($0) },
                                                restartEvery: restartEvery, restart: {
            engine.stop()
            _ = engine.startAndWait(timeout: 60)
            _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 20)
        }, record: dumpPath == nil ? nil : { line, outcome in
            let o: [String: Any] = ["id": line.id, "cat": line.category, "kind": line.kind, "input": line.text,
                                    "gold": line.gold ?? "", "shipped": outcome.shipped, "refused": outcome.refusedBy ?? "",
                                    "proposal": outcome.proposal ?? ""]
            if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) { dumpLines.append(String(decoding: d, as: UTF8.self)) }
        })
        if let dumpPath {
            try? (dumpLines.joined(separator: "\n") + "\n").write(toFile: dumpPath, atomically: true, encoding: .utf8)
            note("writer-eval-l2: per-line dump written (\(dumpLines.count) lines, local file)")
        }
        say(LuskoWriterL2Eval.render(report, engineName: remote != nil ? "remote " + (value(of: "--remote-model", in: rest) ?? "") : s.modelFile.lastPathComponent))
        if remote == nil, let pid = engine.processID, let rss = LuskoWriterEngineProcess.residentBytes(of: pid) {
            say(String(format: "  resident memory with the model loaded: %.2f GB", locale: LuskoWriterFormat.posix, Double(rss) / 1e9))
        }
        return report.violations.isEmpty ? 0 : 1
    }

    private static func evaluateRewrite(_ rest: [String]) -> Int32 {
        let s = setup(modelOverride: value(of: "--model", in: rest))
        guard let path = rest.first.flatMap({ $0.hasPrefix("--") ? nil : $0 }), let data = FileManager.default.contents(atPath: path) else {
            note("writer-eval-rewrite: give the corpus path (Tests/Fixtures/writer-rewrite-corpus.jsonl)")
            return 64
        }
        let parsed = LuskoWriterRewriteCorpus.parse(data)
        guard !parsed.lines.isEmpty, parsed.malformed == 0 else {
            note("writer-eval-rewrite: \(parsed.malformed) malformed line(s), \(parsed.lines.count) usable")
            return 64
        }
        var settings = LuskoWriterRewriterSettings()
        settings.preGate = !rest.contains("--no-pregate")
        settings.postGate = !rest.contains("--no-postgate")
        settings.timeout = 20
        let engine = LuskoWriterEngineProcess(helper: s.helper, modelFile: s.modelFile, projectorFile: s.projectorFile, modelPresent: s.modelReady, idleSeconds: nil)
        defer { engine.stop() }
        stopOnSignal(engine)
        guard engine.isAvailable, let seconds = engine.startAndWait(timeout: 60) else {
            note("writer-eval-rewrite: \(rulesOnlyReason(s)); the rewrite needs the engine. UNTESTED.")
            return 66
        }
        note(String(format: "writer-eval-rewrite: engine ready in %.2f s", locale: LuskoWriterFormat.posix, seconds))
        _ = engine.complete(LuskoWriterPrompt.labelRequest(sentence: "warm up"), timeout: 20)
        // `--dump <file>`: one JSON object per scored line (input, shipped, raw, outcome, timing). It holds the user's text, so it is a LOCAL file only.
        var dumpLines = [String]()
        let dumpPath = value(of: "--dump", in: rest)
        let report = LuskoWriterRewriteEval.evaluate(parsed.lines, settings: settings, engine: engine,
                                                     limit: value(of: "--limit", in: rest).flatMap { Int($0) },
                                                     record: dumpPath == nil ? nil : { r in
            var o: [String: Any] = ["id": r.id, "cat": r.category, "profile": r.profile, "input": r.input, "shipped": r.shipped,
                                    "outcome": r.outcome, "called": r.called, "violations": r.violations]
            if let raw = r.raw { o["raw"] = raw }
            if let why = r.reason { o["reason"] = why }
            if let sec = r.seconds { o["seconds"] = sec }
            if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) { dumpLines.append(String(decoding: d, as: UTF8.self)) }
        })
        if let dumpPath {
            try? (dumpLines.joined(separator: "\n") + "\n").write(toFile: dumpPath, atomically: true, encoding: .utf8)
            note("writer-eval-rewrite: per-line dump written (\(dumpLines.count) lines, local file)")
        }
        let name = s.modelFile.lastPathComponent
        say(LuskoWriterRewriteEval.render(report, engineName: name, preGate: settings.preGate, postGate: settings.postGate))
        if let pid = engine.processID, let rss = LuskoWriterEngineProcess.residentBytes(of: pid) {
            say(String(format: "  resident memory with the model loaded: %.2f GB", locale: LuskoWriterFormat.posix, Double(rss) / 1e9))
        }
        return report.violations.isEmpty ? 0 : 1
    }
}
