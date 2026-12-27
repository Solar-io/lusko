// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.6). Headless Claude Code (`claude -p`) as an AI
// provider, using the person's OWN login and no API key. Test-linked. Built only by `LuskoAIGate`.
//
// Everything that decides what is run, with what, and what its answer means is a pure function here so it
// can be tested against a fake `claude` that records its argv, environment and stdin:
//   * the binary is found from a user-chosen path, fixed candidates, then PATH. Never a login shell.
//   * argv carries no prompt (the prompt goes on stdin) and no tools, hooks, MCP servers, slash commands,
//     session persistence or setting sources;
//   * the environment loses CLAUDECODE, CLAUDE_CODE_*, ANTHROPIC_API_KEY/AUTH_TOKEN/BASE_URL, so the
//     person's login is used and a stray key is never billed;
//   * success is decided by `is_error` and the exit code, NEVER by `subtype` (a not-logged-in run reports
//     subtype "success" with is_error true and exit 1).

import Foundation

enum LuskoClaudeLocator {
    /// Where to look, in order: the person's choice, the fixed candidates, then the app's PATH.
    static func candidates(userPath: String?, home: String, pathEnv: String?) -> [String] {
        var list: [String] = []
        if let userPath, !userPath.isEmpty { list.append(userPath) }
        list += ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                 "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude"]
        for dir in (pathEnv ?? "").split(separator: ":") where !dir.isEmpty { list.append("\(dir)/claude") }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// The first candidate that is an executable file once symlinks are resolved. The path returned is the candidate
    /// itself, not where it points: Claude Code updates itself by pointing the link at a new version and later deletes
    /// the old one. No shell is started.
    static func locate(userPath: String?, home: String = NSHomeDirectory(), pathEnv: String? = ProcessInfo.processInfo.environment["PATH"],
                       isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        func resolve(_ path: String) -> URL { URL(fileURLWithPath: path).resolvingSymlinksInPath() }
        func usable(_ path: String) -> Bool {
            let resolved = resolve(path).path
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: resolved, isDirectory: &isDirectory) && !isDirectory.boolValue && isExecutable(resolved)
        }
        let list = candidates(userPath: userPath, home: home, pathEnv: pathEnv)
        // An earlier Lusko saved the path of one version. A link into the same versions folder replaces it.
        if let userPath, !userPath.isEmpty, case let versions = resolve(userPath).deletingLastPathComponent(), versions.lastPathComponent == "versions",
           URL(fileURLWithPath: userPath).deletingLastPathComponent().lastPathComponent == "versions",
           let link = list.dropFirst().first(where: { usable($0) && resolve($0).deletingLastPathComponent().path == versions.path }) {
            return link
        }
        return list.first(where: usable)
    }
}

struct LuskoClaudeVersionInfo: Equatable, Sendable {
    var version: String
    var missingFlags: [String]
}

enum LuskoClaudeCLI {
    /// Flags Organizer relies on. A Claude Code without one of them is refused with the flag named.
    static let requiredFlags = ["--json-schema", "--tools", "--strict-mcp-config", "--no-session-persistence"]
    static let defaultModel = "haiku"

    /// argv after the binary. The prompt is NOT here: it goes on stdin.
    /// The only tools a run may be given, and only when the template turns web tools on (decision 34). File tools and every other tool stay off.
    static let webToolNames = ["WebSearch", "WebFetch"]

    /// With `webTools`, output is a stream so the tool uses can be recorded; the tools named are allowed without a prompt, because nobody can answer one.
    static func arguments(model: String?, schema: LuskoJSONValue?, systemPrompt: String?, streamInput: Bool, webTools: Bool = false) -> [String] {
        var args = ["-p"]
        if streamInput { args += ["--input-format", "stream-json"] }
        if streamInput || webTools { args += ["--output-format", "stream-json", "--verbose"] }
        else { args += ["--output-format", "json"] }
        if let schema, let text = try? LuskoAIHTTP.jsonBody(schema) { args += ["--json-schema", String(decoding: text, as: UTF8.self)] }
        args += ["--tools", webTools ? webToolNames.joined(separator: ",") : ""]
        if webTools { args += ["--allowedTools", webToolNames.joined(separator: ",")] }
        args += ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                 "--setting-sources", "", "--settings", #"{"disableAllHooks":true}"#]
        args += ["--model", (model?.isEmpty == false ? model : nil) ?? defaultModel]
        if let systemPrompt, !systemPrompt.isEmpty { args += ["--system-prompt", systemPrompt] }
        return args
    }

    static let strippedNames: Set<String> = ["CLAUDECODE", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL"]

    /// The app's environment minus everything that would change which account is billed or how Claude Code
    /// behaves, plus the usual install directories on PATH (a Finder-launched app gets launchd's minimal PATH,
    /// and an npm-installed `claude` needs `node`).
    static func environment(from base: [String: String], home: String, extraPathDirs: [String] = []) -> [String: String] {
        var env = base.filter { !strippedNames.contains($0.key) && !$0.key.hasPrefix("CLAUDE_CODE_") }
        var dirs = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        for extra in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"] + extraPathDirs where !dirs.contains(extra) {
            dirs.append(extra)
        }
        env["PATH"] = dirs.joined(separator: ":")
        return env
    }

    /// The prompt as one text: a single message as is, a repair exchange as a labelled transcript.
    static func promptText(_ messages: [LuskoAIMessage]) -> String {
        let turns = messages.filter { $0.role != .system }
        if turns.count == 1 { return turns[0].text }
        return turns.map { ($0.role == .assistant ? "Assistant:\n" : "User:\n") + $0.text }.joined(separator: "\n\n")
    }

    /// The single stream-json user line that carries images (Claude Code gets no file access at all).
    static func streamInput(_ messages: [LuskoAIMessage]) -> Data {
        var content: [LuskoJSONValue] = []
        for image in messages.flatMap(\.images) {
            content.append(.object(["type": "image", "source": .object(["type": "base64", "media_type": .string(image.mediaType),
                                                                         "data": .string(image.data.base64EncodedString())])]))
        }
        content.append(.object(["type": "text", "text": .string(promptText(messages))]))
        let line = LuskoJSONValue.object(["type": "user", "message": .object(["role": "user", "content": .array(content)])])
        return ((try? LuskoAIHTTP.jsonBody(line)) ?? Data()) + Data([0x0A])
    }

    struct Parsed: Equatable, Sendable {
        var text: String
        var structured: LuskoJSONValue?
        var model: String?
        var costUSD: Double?
        var usage: LuskoAIUsage?
        var toolUses: [LuskoAIToolUse] = []
        /// The model stopped at its reply limit.
        var cutOff = false
    }

    /// The tools the model used, read from a stream-json run: every `tool_use` block of an assistant message, in order. Input is capped so a
    /// runaway value cannot fill the store.
    static func toolUses(_ stdout: Data) -> [LuskoAIToolUse] {
        var found: [LuskoAIToolUse] = []
        let decoder = JSONDecoder()
        for line in String(decoding: stdout, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let value = try? decoder.decode(LuskoJSONValue.self, from: Data(line.utf8)), value["type"]?.stringValue == "assistant",
                  let content = value["message"]?["content"]?.arrayValue else { continue }
            for block in content where block["type"]?.stringValue == "tool_use" {
                let input = block["input"].flatMap { try? LuskoAIHTTP.jsonBody($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
                found.append(LuskoAIToolUse(name: block["name"]?.stringValue ?? "", input: String(input.prefix(2_000))))
            }
        }
        return found
    }

    /// The final result object of a run: the whole JSON document, or the last `"type":"result"` line of a stream.
    static func resultObject(_ stdout: Data) -> LuskoJSONValue? {
        let decoder = JSONDecoder()
        if let whole = try? decoder.decode(LuskoJSONValue.self, from: stdout), whole.objectValue != nil, whole["type"]?.stringValue != "system" {
            if whole["type"]?.stringValue == "result" || whole["is_error"] != nil { return whole }
        }
        var found: LuskoJSONValue?
        for line in String(decoding: stdout, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if let value = try? decoder.decode(LuskoJSONValue.self, from: Data(line.utf8)), value["type"]?.stringValue == "result" { found = value }
        }
        return found
    }

    static func tail(_ data: Data, _ n: Int = 500) -> String {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count <= n ? text : "…" + text.suffix(n)
    }

    /// Turns a finished run into a parsed answer or the specific error it means.
    static func interpret(_ run: LuskoAIProcessResult, timeout: TimeInterval) -> Result<Parsed, LuskoAIError> {
        if run.cancelled { return .failure(.cancelled) }
        if run.timedOut { return .failure(.timedOut(timeout)) }
        if let code = run.spawnError {
            if code == ENOENT { return .failure(.notFound(LuskoAIStrings.claudeNotFound)) }
            if code == EACCES || code == EPERM { return .failure(.policyBlocked(LuskoAIStrings.claudeBlocked)) }
            return .failure(.policyBlocked("Claude Code could not be started (error \(code))."))
        }
        let stderr = String(decoding: run.stderr, as: UTF8.self)
        guard let object = resultObject(run.stdout) else {
            let lowered = stderr.lowercased()
            if lowered.contains("unknown option") || lowered.contains("unknown argument") || lowered.contains("unrecognized option") {
                return .failure(.unsupported("This Claude Code does not understand a flag Organizer needs: " + tail(run.stderr, 200)))
            }
            if lowered.contains("managed settings") || lowered.contains("policy") || lowered.contains("not permitted") {
                return .failure(.policyBlocked("Claude Code refused to run here: " + tail(run.stderr, 200)))
            }
            if run.status == 0 { return .failure(.badOutput("Claude Code returned no result" + (stderr.isEmpty ? "" : ": " + tail(run.stderr)))) }
            return .failure(.badOutput(tail(run.stderr.isEmpty ? run.stdout : run.stderr)))
        }
        // Success is is_error == false AND exit 0. The `subtype` field is deliberately ignored.
        let isError = object["is_error"]?.boolValue ?? false
        let resultText = object["result"]?.stringValue ?? ""
        if isError || run.status != 0 {
            let lowered = resultText.lowercased()
            if lowered.contains("not logged in") || lowered.contains("please run /login")
                || lowered.contains("oauth token has expired") || lowered.contains("authentication_error")
                || lowered.contains("invalid api key") { return .failure(.notLoggedIn(resultText)) }
            if lowered.contains("usage limit") || lowered.contains("limit reached") || lowered.contains("out of usage") { return .failure(.usageLimit(resultText)) }
            if lowered.contains("rate limit") || lowered.contains("overloaded") { return .failure(.rateLimited(retryAfter: nil)) }
            if resultText.isEmpty { return .failure(.badOutput(tail(run.stderr.isEmpty ? run.stdout : run.stderr))) }
            return .failure(.http(status: 0, body: resultText))
        }
        let usage = object["usage"].map { LuskoAIUsage.anthropic($0) }
        return .success(Parsed(text: resultText, structured: object["structured_output"], model: object["modelUsage"]?.objectValue?.keys.sorted().first,
                               costUSD: object["total_cost_usd"]?.doubleValue, usage: usage, toolUses: toolUses(run.stdout),
                               cutOff: object["stop_reason"]?.stringValue == "max_tokens"))
    }

    /// Runs `--version` and `--help` (5 s each) and reports the version and any required flag that is missing.
    static func probe(path: String, environment: [String: String]) async -> Result<LuskoClaudeVersionInfo, LuskoAIError> {
        let version = await LuskoAIProcess.run(path, arguments: ["--version"], environment: environment, currentDirectory: nil, stdin: Data(), timeout: 5)
        if let code = version.spawnError { return .failure(code == ENOENT ? .notFound(LuskoAIStrings.claudeNotFound) : .policyBlocked(LuskoAIStrings.claudeBlocked)) }
        guard version.status == 0, !version.timedOut else { return .failure(.unsupported("`claude --version` failed: " + tail(version.stderr.isEmpty ? version.stdout : version.stderr, 200))) }
        let versionText = String(decoding: version.stdout, as: UTF8.self).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "?"
        let help = await LuskoAIProcess.run(path, arguments: ["--help"], environment: environment, currentDirectory: nil, stdin: Data(), timeout: 5)
        let helpText = String(decoding: help.stdout + help.stderr, as: UTF8.self)
        return .success(LuskoClaudeVersionInfo(version: versionText, missingFlags: requiredFlags.filter { !helpText.contains($0) }))
    }
}

/// At most N `claude` processes at once per provider (Claude Code takes ~5 s to start; each request carries a batch).
actor LuskoAIConcurrencyLimiter {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }

    /// One limiter per provider id, so a provider rebuilt per request still shares its limit.
    private static let registry = NSLock()
    nonisolated(unsafe) private static var limiters: [String: LuskoAIConcurrencyLimiter] = [:]
    static func shared(id: String, limit: Int) -> LuskoAIConcurrencyLimiter {
        registry.lock(); defer { registry.unlock() }
        let key = "\(id)#\(limit)"
        if let existing = limiters[key] { return existing }
        let made = LuskoAIConcurrencyLimiter(limit: limit)
        limiters[key] = made
        return made
    }
}

struct LuskoAIClaudeCLIProvider: LuskoAIProvider {
    var config: LuskoAIProviderConfig
    /// The app's environment, injectable so a test can show what is stripped.
    var baseEnvironment: @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    var home: String = NSHomeDirectory()
    /// Parent of the throwaway working directories (`<caches>/organizer/claude-cwd`).
    var scratchRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("organizer-claude-cwd", isDirectory: true)

    var info: LuskoAIProviderInfo { config.providerInfo() }

    private func binary() throws -> String {
        let env = baseEnvironment()
        guard let path = LuskoClaudeLocator.locate(userPath: config.claudePath, home: home, pathEnv: env["PATH"]) else {
            throw LuskoAIError.notFound(LuskoAIStrings.claudeNotFound)
        }
        return path
    }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let path = try binary()
        let model = request.hasImages ? (config.models["vision"] ?? config.models["text"]) : config.models["text"]
        let system = request.messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        let stream = request.hasImages
        let args = LuskoClaudeCLI.arguments(model: model, schema: request.schema, systemPrompt: system, streamInput: stream, webTools: request.webTools)
        let stdin = stream ? LuskoClaudeCLI.streamInput(request.messages) : Data(LuskoClaudeCLI.promptText(request.messages).utf8)
        let env = LuskoClaudeCLI.environment(from: baseEnvironment(), home: home, extraPathDirs: [(path as NSString).deletingLastPathComponent])

        // A fresh empty directory, so no project CLAUDE.md or .claude/ is discovered; removed afterwards.
        let cwd = scratchRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cwd) }

        let limiter = LuskoAIConcurrencyLimiter.shared(id: config.id, limit: config.effectiveMaxConcurrent)
        await limiter.acquire()
        let started = Date()
        let run = await LuskoAIProcess.run(path, arguments: args, environment: env, currentDirectory: cwd.path, stdin: stdin, timeout: request.timeout)
        await limiter.release()

        switch LuskoClaudeCLI.interpret(run, timeout: request.timeout) {
        case .failure(let error): throw error
        case .success(let parsed):
            return LuskoAIResponse(text: parsed.text, json: parsed.structured, modelUsed: parsed.model ?? model ?? LuskoClaudeCLI.defaultModel,
                                   usage: parsed.usage, elapsed: Date().timeIntervalSince(started), toolUses: parsed.toolUses,
                                   cutOff: parsed.cutOff)
        }
    }

    func test() async -> Result<String, LuskoAIError> {
        let path: String
        do { path = try binary() } catch let error as LuskoAIError { return .failure(error) } catch { return .failure(.notFound(LuskoAIStrings.claudeNotFound)) }
        let env = LuskoClaudeCLI.environment(from: baseEnvironment(), home: home)
        switch await LuskoClaudeCLI.probe(path: path, environment: env) {
        case .failure(let error): return .failure(error)
        case .success(let found):
            if let missing = found.missingFlags.first { return .failure(.unsupported(LuskoAIStrings.claudeTooOld(version: found.version, missing: missing))) }
            var request = LuskoAIRequest(messages: [LuskoAIMessage(role: .user, text: "Reply with the single word OK.")])
            request.timeout = 60
            do {
                let response = try await complete(request)
                return .success("Claude Code \(found.version), \(response.modelUsed), answered in \(LuskoAIFormat.seconds(response.elapsed, digits: 1)) s")
            } catch let error as LuskoAIError {
                return .failure(error)
            } catch {
                return .failure(.http(status: 0, body: error.localizedDescription))
            }
        }
    }

    func listModels() async throws -> [String] {
        // Claude Code takes aliases; there is no list to fetch.
        ["haiku", "sonnet", "opus"]
    }
}
