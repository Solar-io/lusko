// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2: shared test doubles for the AI client suites. No real token and no real network:
// a URLProtocol that counts and answers requests, `Tools/fake-ai-server.py` on loopback, and a fake `claude`
// shell script that records its argv, environment, working directory and stdin.

import Foundation

/// Runs async work from the synchronous test runner.
final class MIBox<T>: @unchecked Sendable { var value: T? }

func miAwait<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
    let box = MIBox<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached { box.value = await body(); done.signal() }
    done.wait()
    return box.value!
}

/// Answers every request itself and counts how many reached the network layer.
final class LuskoCountingURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [URLRequest] = []
    nonisolated(unsafe) private static var bodies: [Data] = []
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var reply = Data(#"{"model":"m","choices":[{"message":{"content":"{\"answer\":\"ok\"}"}}]}"#.utf8)

    static func reset() { lock.lock(); seen = []; bodies = []; status = 200; lock.unlock() }
    static var count: Int { lock.lock(); defer { lock.unlock() }; return seen.count }
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    static var lastBody: Data? { lock.lock(); defer { lock.unlock() }; return bodies.last }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; body.append(buffer, count: n) }
            stream.close()
        } else if let direct = request.httpBody { body = direct }
        Self.lock.lock(); Self.seen.append(request); Self.bodies.append(body); let status = Self.status; let reply = Self.reply; Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// `Tools/fake-ai-server.py` as a child process on an ephemeral loopback port.
final class LuskoFakeAIServer {
    let process = Process()
    private(set) var port = 0

    init?(reply: String? = nil, redirect: String? = nil, filePath: String = #filePath) {
        let script = URL(fileURLWithPath: filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools/fake-ai-server.py")
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path] + (reply.map { ["--reply", $0] } ?? []) + (redirect.map { ["--redirect", $0] } ?? [])
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // "PORT <n>\n" within 10 seconds.
        let deadline = Date().addingTimeInterval(10)
        var text = ""
        while Date() < deadline, !text.contains("\n") {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            text += String(decoding: chunk, as: UTF8.self)
        }
        guard text.hasPrefix("PORT "), let n = Int(text.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)) else { process.terminate(); return nil }
        port = n
    }

    var base: String { "http://127.0.0.1:\(port)" }

    /// Everything the server has been sent, oldest first.
    func requests() -> [LuskoJSONValue] {
        guard let data = try? Data(contentsOf: URL(string: "\(base)/__requests")!),
              let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: data) else { return [] }
        return value.arrayValue ?? []
    }

    func stop() { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    deinit { stop() }
}

/// A fake `claude` in a scratch directory. It records argv (NUL separated), env, cwd and stdin next to itself.
struct LuskoFakeClaude {
    let dir: URL
    var path: String { dir.appendingPathComponent("claude").path }

    static let script = """
    #!/bin/bash
    dir="$(cd "$(dirname "$0")" && pwd)"
    case "$1" in
      --version) echo "2.1.309 (Claude Code)"; exit 0 ;;
      --help) if [ -f "$dir/help.txt" ]; then cat "$dir/help.txt"; else echo "Options: --json-schema --tools --strict-mcp-config --no-session-persistence"; fi; exit 0 ;;
    esac
    printf '%s\\0' "$@" > "$dir/argv.bin"
    env > "$dir/env.txt"
    pwd > "$dir/cwd.txt"
    cat > "$dir/stdin.txt"
    if [ -f "$dir/hang" ]; then
      [ -f "$dir/ignoreterm" ] && trap '' TERM
      sleep 60 &
      echo $! > "$dir/child.pid"
      echo $$ > "$dir/self.pid"
      wait
    fi
    if [ -f "$dir/stderr.txt" ]; then cat "$dir/stderr.txt" >&2; fi
    if [ -f "$dir/response.json" ]; then cat "$dir/response.json"; fi
    code=0; [ -f "$dir/exit" ] && code="$(cat "$dir/exit")"
    exit "$code"
    """

    init(response: String? = nil, exit: Int32 = 0, stderr: String? = nil, help: String? = nil, hang: Bool = false, ignoreTerm: Bool = false) {
        dir = LuskoRulesFixtures.scratch("fake-claude")
        let fm = FileManager.default
        try? Self.script.write(to: dir.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
        _ = chmod(path, 0o755)
        if let response { try? response.write(to: dir.appendingPathComponent("response.json"), atomically: true, encoding: .utf8) }
        if exit != 0 { try? String(exit).write(to: dir.appendingPathComponent("exit"), atomically: true, encoding: .utf8) }
        if let stderr { try? stderr.write(to: dir.appendingPathComponent("stderr.txt"), atomically: true, encoding: .utf8) }
        if let help { try? help.write(to: dir.appendingPathComponent("help.txt"), atomically: true, encoding: .utf8) }
        if hang { fm.createFile(atPath: dir.appendingPathComponent("hang").path, contents: Data()) }
        if ignoreTerm { fm.createFile(atPath: dir.appendingPathComponent("ignoreterm").path, contents: Data()) }
    }

    func remove() { LuskoRulesFixtures.remove(dir) }
    func read(_ name: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? "" }
    func argv() -> [String] { read("argv.bin").split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init) }
    func env() -> [String: String] {
        var out: [String: String] = [:]
        for line in read("env.txt").split(separator: "\n") { if let eq = line.firstIndex(of: "=") { out[String(line[..<eq])] = String(line[line.index(after: eq)...]) } }
        return out
    }

    /// The text after a flag, or nil when the flag is absent.
    func value(after flag: String) -> String? {
        let args = argv()
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// The environment a test hands the provider as "the app's environment".
    static let appEnvironment: [String: String] = [
        "HOME": "/Users/tester", "USER": "tester", "TMPDIR": "/tmp/", "LANG": "en_US.UTF-8", "PATH": "/usr/bin:/bin",
        "ANTHROPIC_API_KEY": "sk-ant-LEAK-ME", "ANTHROPIC_AUTH_TOKEN": "tok-LEAK-ME", "ANTHROPIC_BASE_URL": "https://leak.invalid",
        "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CODE_SSE_PORT": "1234", "CLAUDE_CONFIG_DIR": "/Users/tester/.claude",
    ]

    func provider(consented: Bool = true, models: [String: String] = ["text": "haiku", "vision": "haiku"]) -> (LuskoAIClaudeCLIProvider, LuskoAIProviderConfig) {
        var config = LuskoAIProviderConfig(id: "claude", kind: .claudeCLI, claudePath: path, models: models, maxConcurrent: 2)
        if consented { config.recordConsent() }
        let scratch = dir.appendingPathComponent("cwds", isDirectory: true)
        return (LuskoAIClaudeCLIProvider(config: config, baseEnvironment: { LuskoFakeClaude.appEnvironment }, home: "/Users/tester", scratchRoot: scratch), config)
    }
}

enum LuskoAIFixtures {
    static let key = "sk-test-SECRET-1234"

    static func fixture(_ name: String, filePath: String = #filePath) -> Data {
        let url = URL(fileURLWithPath: filePath).deletingLastPathComponent().appendingPathComponent("fixtures/organizer/\(name)")
        return (try? Data(contentsOf: url)) ?? Data()
    }

    static func request(_ text: String = "name this file", schema: LuskoJSONValue? = nil, images: [LuskoAIImage] = []) -> LuskoAIRequest {
        var r = LuskoAIRequest(messages: [LuskoAIMessage(role: .system, text: "You rename files."), LuskoAIMessage(role: .user, text: text, images: images)], schema: schema)
        r.timeout = 20
        return r
    }

    static let answerSchema = LuskoAISchema.object(["answer": LuskoAISchema.string()])
    static let jpeg = LuskoAIImage(data: Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]), mediaType: "image/jpeg")

    /// A remote (cloud) provider whose https traffic is answered by `LuskoCountingURLProtocol`.
    static func cloudGate(keys: LuskoInMemoryAIKeyStore, log: LuskoAIActivityLog? = nil) -> LuskoAIGate {
        LuskoAIGate(keys: keys, makeTransport: { LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self]) }, log: log)
    }

    static func cloudConfig(baseURL: String = "https://models.example.test/v1", consented: Bool = true, enabled: Bool = true,
                            sendImages: Bool = false) -> LuskoAIConfig {
        var provider = LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: baseURL, models: ["text": "m-text", "vision": "m-vision"], sendImages: sendImages)
        if consented { provider.recordConsent() }
        var config = LuskoAIConfig()
        config.enabled = enabled
        config.textProvider = "remote"
        config.visionProvider = "remote"
        config.providers = [provider]
        return config
    }
}
