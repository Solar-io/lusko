// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2: the HTTP providers against `Tools/fake-ai-server.py` (real URLSession, real loopback
// sockets) and the claude -p provider against a fake `claude` script. Part of `lusko-ai-client`.

import Foundation

enum LuskoAIHTTPProviderTests {
    static func run(_ suite: TestSuite) {
        suite.run("AIOpenAI.requestShapeAndReply") { openAIShape(suite) }
        suite.run("AIOpenAI.errorsAreMapped") { openAIErrors(suite) }
        suite.run("AIOpenAI.repairsProseEndToEnd") { endToEndRepair(suite) }
        suite.run("AIOpenAI.hostedKeepsJSONSchema") { hostedKeepsJSONSchema(suite) }
        suite.run("AIOpenAI.localServerGetsJSONSchema") { localKeepsJSONSchema(suite) }
        suite.run("AIOpenAI.plainJSONRequestGetsJSONObject") { plainJSONGetsJSONObject(suite) }
        suite.run("AIOpenAI.schemaRefusedFallsBack") { schemaRefused(suite) }
        suite.run("AIOpenAI.noStructuredFormatStillAnswers") { noStructuredFormat(suite) }
        suite.run("AIOpenAI.cutOffReplyIsNotRepaired") { cutOffIsNotRepaired(suite) }
        suite.run("AIOpenAI.reasoningEffortIsSentOnlyWhenSet") { reasoningEffortField(suite) }
        suite.run("AIOpenAI.runawayReasoningIsRetriedWithNone") { runawayRetried(suite) }
        suite.run("AIAnthropic.requestShapeAndReply") { anthropicShape(suite) }
        suite.run("AIUsage.countsCachedInputTokens") { cachedUsage(suite) }
        suite.run("AIGemini.requestShapeAndReply") { geminiShape(suite) }
        suite.run("AIHTTP.timeoutAndConnectionRefused") { timeouts(suite) }
        suite.run("AIHTTP.noSessionUntilFirstSend") { lazySession(suite) }
        suite.run("AIHTTP.redirectsAreRefused") { redirects(suite) }
    }

    private static func redirects(_ suite: TestSuite) {
        let n = "AIHTTP.redirectsAreRefused"
        guard let elsewhere = LuskoFakeAIServer() else { suite.expect(false, "\(n): the second host starts"); return }
        defer { elsewhere.stop() }
        guard let consented = LuskoFakeAIServer(redirect: elsewhere.base + "/v1/chat/completions") else { suite.expect(false, "\(n): the first host starts"); return }
        defer { consented.stop() }
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "ollama")
        for code in [301, 302, 307, 308] {
            let result = call(openAI(consented, model: "redirect-\(code)", keys: keys), LuskoAIFixtures.request("CONFIDENTIAL file text"))
            guard case .failure(.policyBlocked(let why)) = result else { suite.expect(false, "\(n): a \(code) is refused with policyBlocked, got \(result)"); continue }
            suite.expect(why.contains("redirect") && why.contains("127.0.0.1") && why.contains("nothing was sent there"), "\(n): the \(code) error names the redirect: \(why)")
        }
        suite.expect(consented.requests().filter { $0["method"]?.stringValue == "POST" }.count == 4, "\(n): the consented host was asked once per attempt, not retried")
        suite.expect(elsewhere.requests().isEmpty, "\(n): ZERO requests reached the host it redirected to (no body, no Authorization header): \(elsewhere.requests())")
    }

    private static func call(_ provider: any LuskoAIProvider, _ request: LuskoAIRequest) -> Result<LuskoAIResponse, LuskoAIError> {
        miAwait { do { return .success(try await provider.complete(request)) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
    }

    private static func openAI(_ server: LuskoFakeAIServer, model: String, keys: LuskoAIKeyStoring = LuskoInMemoryAIKeyStore()) -> LuskoAIOpenAICompatibleProvider {
        LuskoAIOpenAICompatibleProvider(config: LuskoAIProviderConfig(id: "ollama", kind: .openAICompatible, baseURL: server.base + "/v1",
                                                                         models: ["text": model, "vision": model + "-vision"]),
                                        transport: LuskoAIURLSessionTransport(), keys: keys)
    }

    private static func openAIShape(_ suite: TestSuite) {
        let n = "AIOpenAI.requestShapeAndReply"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts (python3 is needed)"); return }
        defer { server.stop() }
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "ollama")
        let provider = openAI(server, model: "m-1", keys: keys)
        let request = LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema)
        guard case .success(let reply) = call(provider, request) else { suite.expect(false, "\(n): answered"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"# && reply.modelUsed == "m-1" && reply.usage == LuskoAIUsage(inputTokens: 11, outputTokens: 5), "\(n): text, model and usage parsed: \(reply)")
        let seen = server.requests().filter { $0["method"]?.stringValue == "POST" }
        guard let sent = seen.first, let body = sent["body"] else { suite.expect(false, "\(n): the server saw a POST"); return }
        suite.expect(sent["path"]?.stringValue == "/v1/chat/completions", "\(n): path is base + /chat/completions: \(sent["path"] ?? "nil")")
        suite.expect(sent["headers"]?["authorization"]?.stringValue == "Bearer \(LuskoAIFixtures.key)", "\(n): key sent as a Bearer token")
        suite.expect(body["model"]?.stringValue == "m-1" && body["messages"]?.arrayValue?.count == 2 && body["messages"]?.arrayValue?.first?["role"]?.stringValue == "system", "\(n): model and messages")
        suite.expect(body["response_format"]?["type"]?.stringValue == "json_schema" && body["response_format"]?["json_schema"]?["strict"]?.boolValue == true
                        && body["response_format"]?["json_schema"]?["schema"]?["required"]?.arrayValue?.first?.stringValue == "answer", "\(n): the schema goes in response_format.json_schema")
        suite.expect(body["max_tokens"]?.intValue == 4_000 && body["max_completion_tokens"] == nil && body["temperature"]?.doubleValue == 0, "\(n): max_tokens (not the new field) off OpenAI proper, temperature 0")
        // Images: vision model and data URL.
        let withImage = LuskoAIFixtures.request("look", images: [LuskoAIFixtures.jpeg])
        _ = call(provider, withImage)
        let imageBody = server.requests().filter { $0["method"]?.stringValue == "POST" }.last?["body"]
        suite.expect(imageBody?["model"]?.stringValue == "m-1-vision", "\(n): the vision model is used for images")
        let parts = imageBody?["messages"]?.arrayValue?.last?["content"]?.arrayValue
        suite.expect(parts?.count == 2 && parts?[1]["image_url"]?["url"]?.stringValue?.hasPrefix("data:image/jpeg;base64,/9j/4AEC") == true, "\(n): content parts carry a base64 data URL: \(parts?.last ?? .null)")
        // Models.
        let models: [String] = miAwait { (try? await provider.listModels()) ?? [] }
        suite.expect(models == ["m-a", "m-b"], "\(n): Fetch models returns the ids sorted: \(models)")
        // No key on a server on this Mac: no Authorization header at all.
        _ = call(openAI(server, model: "m-2"), LuskoAIFixtures.request())
        let last = server.requests().filter { $0["method"]?.stringValue == "POST" }.last
        suite.expect(last?["headers"]?["authorization"] == nil, "\(n): a keyless local server gets no Authorization header")
        // Test button.
        let tested = miAwait { await provider.test() }
        suite.expect({ if case .success(let text) = tested { return text.contains("m-1") } else { return false } }(), "\(n): Test reports the model: \(tested)")
    }

    private static func openAIErrors(_ suite: TestSuite) {
        let n = "AIOpenAI.errorsAreMapped"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts"); return }
        defer { server.stop() }
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "ollama")
        suite.expect(call(openAI(server, model: "status-429", keys: keys), LuskoAIFixtures.request()) == .failure(.rateLimited(retryAfter: 7)), "\(n): 429 with Retry-After 7")
        suite.expect(call(openAI(server, model: "status-500", keys: keys), LuskoAIFixtures.request()) == .failure(.http(status: 500, body: #"{"error": "boom"}"#)), "\(n): 500 keeps the body")
        let echoed = call(openAI(server, model: "echo-key", keys: keys), LuskoAIFixtures.request())
        guard case .failure(.http(let status, let body)) = echoed else { suite.expect(false, "\(n): 401 expected, got \(echoed)"); return }
        suite.expect(status == 401 && body.contains("bad credentials") && !body.contains("SECRET") && !body.contains(LuskoAIFixtures.key), "\(n): the key the server echoed is removed from the message: \(body)")
        let hosted = LuskoAIOpenAICompatibleProvider(config: LuskoAIProviderConfig(id: "remote", kind: .openAICompatible, baseURL: "https://models.example.test/v1", models: ["text": "m"]),
                                                     transport: LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self]), keys: LuskoInMemoryAIKeyStore())
        LuskoCountingURLProtocol.reset()
        suite.expect(call(hosted, LuskoAIFixtures.request()) == .failure(.missingKey(provider: "remote")) && LuskoCountingURLProtocol.count == 0, "\(n): a hosted provider without a key never sends")
        let noModel = LuskoAIOpenAICompatibleProvider(config: LuskoAIProviderConfig(id: "x", kind: .openAICompatible, baseURL: server.base + "/v1"), transport: LuskoAIURLSessionTransport(), keys: keys)
        suite.expect({ if case .failure(.unsupported(let m)) = call(noModel, LuskoAIFixtures.request()) { return m.contains("no text model") } else { return false } }(), "\(n): no model configured is a clear error")
    }

    private static func endToEndRepair(_ suite: TestSuite) {
        let n = "AIOpenAI.repairsProseEndToEnd"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts"); return }
        defer { server.stop() }
        var config = LuskoAIConfig(); config.enabled = true; config.textProvider = "ollama"
        config.providers = [LuskoAIProviderConfig(id: "ollama", kind: .openAICompatible, baseURL: server.base + "/v1", models: ["text": "bad-then-good"])]
        let gate = LuskoAIGate(keys: LuskoInMemoryAIKeyStore())
        guard case .success(let provider) = gate.provider(config: config, capability: .text) else { suite.expect(false, "\(n): gate opens"); return }
        let request = LuskoAIFixtures.request(schema: LuskoAIFixtures.answerSchema)
        guard case .success(let reply) = call(provider, request) else { suite.expect(false, "\(n): repaired"); return }
        suite.expect(reply.json?["answer"]?.stringValue == "ok", "\(n): the prose reply was repaired into JSON")
        let posts = server.requests().filter { $0["method"]?.stringValue == "POST" }
        suite.expect(posts.count == 2, "\(n): exactly two requests, got \(posts.count)")
        let secondMessages = posts.last?["body"]?["messages"]?.arrayValue ?? []
        suite.expect(secondMessages.count == 4 && secondMessages[3]["content"]?.stringValue?.contains("not valid JSON for this schema") == true, "\(n): the second request is the repair prompt")
        // Always-bad ends in badOutput after exactly one retry.
        config.providers[0].models = ["text": "always-bad"]
        guard case .success(let stubborn) = gate.provider(config: config, capability: .text) else { return }
        let before = server.requests().filter { $0["method"]?.stringValue == "POST" }.count
        let result = call(stubborn, request)
        guard case .failure(.badOutput) = result else { suite.expect(false, "\(n): badOutput, got \(result)"); return }
        suite.expect(server.requests().filter { $0["method"]?.stringValue == "POST" }.count == before + 2, "\(n): one request plus one repair, then it gives up")
    }

    private static func cachedUsage(_ suite: TestSuite) {
        let n = "AIUsage.countsCachedInputTokens"
        // The shape the live run returned: ten fresh input tokens, thousands from the cache, and the output.
        let live = LuskoJSONValue.object(["input_tokens": .int(10), "cache_creation_input_tokens": .int(1_200), "cache_read_input_tokens": .int(8_000), "output_tokens": .int(9_403)])
        suite.expect(LuskoAIUsage.anthropic(live) == LuskoAIUsage(inputTokens: 9_210, outputTokens: 9_403, cachedInputTokens: 9_200), "\(n): fresh + cache read + cache write are all input (\(LuskoAIUsage.anthropic(live)))")
        let plain = LuskoJSONValue.object(["input_tokens": .int(3), "output_tokens": .int(2)])
        suite.expect(LuskoAIUsage.anthropic(plain) == LuskoAIUsage(inputTokens: 3, outputTokens: 2), "\(n): no cache fields: the numbers are as given, and cached is unknown, not zero")
        suite.expect(LuskoAIUsage.anthropic(.object([:])) == LuskoAIUsage(inputTokens: nil, outputTokens: nil), "\(n): nothing reported stays nothing")
    }

    // MARK: structured output on an OpenAI-compatible server (stub transport: no socket, every body recorded)

    /// A server that refuses the `response_format` types listed with HTTP 501 (as mlx-lm answers json_schema). It answers `{"answer":"ok"}`, or,
    /// with `cutOff`, a reply that stops mid-string with finish_reason "length".
    private final class FormatTransport: LuskoAIHTTPSending, @unchecked Sendable {
        let refused: Set<String>
        let cutOff: Bool
        /// A thinking model that runs on without an answer until its reasoning is turned off: an empty reply at the limit unless `reasoning_effort` is "none".
        var runaway = false
        private let lock = NSLock()
        private var sent: [LuskoJSONValue] = []
        init(refused: Set<String> = [], cutOff: Bool = false) { self.refused = refused; self.cutOff = cutOff }
        var bodies: [LuskoJSONValue] { lock.lock(); defer { lock.unlock() }; return sent }
        private func record(_ body: LuskoJSONValue) { lock.lock(); defer { lock.unlock() }; sent.append(body) }

        func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
            let body = (try? JSONDecoder().decode(LuskoJSONValue.self, from: request.httpBody ?? Data())) ?? .null
            record(body)
            let url = request.url ?? URL(fileURLWithPath: "/")
            if let type = body["response_format"]?["type"]?.stringValue, refused.contains(type),
               let refusal = HTTPURLResponse(url: url, statusCode: 501, httpVersion: nil, headerFields: nil) {
                return (Data("{\"error\":\"response_format \(type) is not implemented\"}".utf8), refusal)
            }
            let stopped = runaway && body["reasoning_effort"]?.stringValue != "none"
            let content = stopped ? "" : cutOff ? #"{"files":[{"id":"1","do":"hold","why":"cut"# : #"{"answer":"ok"}"#
            let object: [String: Any] = ["model": "m-1", "choices": [["message": ["role": "assistant", "content": content], "finish_reason": (cutOff || stopped) ? "length" : "stop"]],
                                         "usage": ["prompt_tokens": 3, "completion_tokens": 2]]
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            guard let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw LuskoAIError.badOutput("stub") }
            return (data, ok)
        }
    }

    /// A provider on the stub. Hosted uses an https address (json_schema, as before); otherwise a loopback address (a server on this Mac).
    private static func stubOpenAI(_ transport: FormatTransport, hosted: Bool) -> LuskoAIOpenAICompatibleProvider {
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "stub")
        let base = hosted ? "https://models.example.test/v1" : "http://127.0.0.1:11434/v1"
        return LuskoAIOpenAICompatibleProvider(config: LuskoAIProviderConfig(id: "stub", kind: .openAICompatible, baseURL: base, models: ["text": "m-1", "vision": "m-1"]),
                                               transport: transport, keys: keys)
    }

    private static func formatTypes(_ transport: FormatTransport) -> [String] {
        transport.bodies.map { $0["response_format"]?["type"]?.stringValue ?? "none" }
    }

    private static func hostedKeepsJSONSchema(_ suite: TestSuite) {
        let n = "AIOpenAI.hostedKeepsJSONSchema"
        let transport = FormatTransport()
        _ = call(stubOpenAI(transport, hosted: true), LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema))
        let format = transport.bodies.first?["response_format"]
        suite.expect(formatTypes(transport) == ["json_schema"] && format?["json_schema"]?["strict"]?.boolValue == true,
                     "\(n): a hosted server gets one strict json_schema request: \(formatTypes(transport))")
    }

    private static func localKeepsJSONSchema(_ suite: TestSuite) {
        let n = "AIOpenAI.localServerGetsJSONSchema"
        let transport = FormatTransport()
        _ = call(stubOpenAI(transport, hosted: false), LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema))
        suite.expect(formatTypes(transport) == ["json_schema"], "\(n): a local server gets json_schema for an ordinary request, one request: \(formatTypes(transport))")
    }

    private static func plainJSONGetsJSONObject(_ suite: TestSuite) {
        let n = "AIOpenAI.plainJSONRequestGetsJSONObject"
        let transport = FormatTransport()
        var request = LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema)
        request.plainJSON = true
        _ = call(stubOpenAI(transport, hosted: false), request)
        suite.expect(formatTypes(transport) == ["json_object"], "\(n): a local server given a plainJSON request gets json_object, one request: \(formatTypes(transport))")
        let hosted = FormatTransport()
        _ = call(stubOpenAI(hosted, hosted: true), request)
        suite.expect(formatTypes(hosted) == ["json_schema"], "\(n): a hosted server keeps json_schema whatever the request says: \(formatTypes(hosted))")
    }

    private static func schemaRefused(_ suite: TestSuite) {
        let n = "AIOpenAI.schemaRefusedFallsBack"
        let transport = FormatTransport(refused: ["json_schema"])
        let answer = call(stubOpenAI(transport, hosted: true), LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema))
        guard case .success(let reply) = answer else { suite.expect(false, "\(n): a server that refuses json_schema still answers: \(answer)"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"#, "\(n): the retry's answer is returned")
        suite.expect(formatTypes(transport) == ["json_schema", "json_object"], "\(n): json_schema is tried, then json_object: \(formatTypes(transport))")
    }

    private static func noStructuredFormat(_ suite: TestSuite) {
        let n = "AIOpenAI.noStructuredFormatStillAnswers"
        let transport = FormatTransport(refused: ["json_schema", "json_object"])
        let answer = call(stubOpenAI(transport, hosted: true), LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema))
        guard case .success(let reply) = answer else { suite.expect(false, "\(n): a server with no structured format still answers in prompt-only JSON: \(answer)"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"#, "\(n): the prompt-only answer is returned")
        suite.expect(formatTypes(transport) == ["json_schema", "json_object", "none"], "\(n): the last try sends no response_format: \(formatTypes(transport))")
    }

    private static func cutOffIsNotRepaired(_ suite: TestSuite) {
        let n = "AIOpenAI.cutOffReplyIsNotRepaired"
        let transport = FormatTransport(cutOff: true)
        let provider = stubOpenAI(transport, hosted: false)
        let request = LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema)
        let result: Result<LuskoAIResponse, LuskoAIError> = miAwait {
            do { return .success(try await LuskoAIStructured.complete(provider, request)) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) }
        }
        guard case .failure(.badOutput(let why)) = result else { suite.expect(false, "\(n): a cut-off reply fails as badOutput: \(result)"); return }
        suite.expect(why.contains("cut off"), "\(n): the message says the reply was cut off: \(why)")
        // One more request is the reasoning-off retry, not a repair: it carries the same messages, no bad reply and no repair prompt.
        suite.expect(transport.bodies.count == 2 && transport.bodies[1]["reasoning_effort"]?.stringValue == "none"
                        && transport.bodies[1]["messages"]?.arrayValue?.count == transport.bodies[0]["messages"]?.arrayValue?.count,
                     "\(n): a cut-off reply is not sent back for repair, only asked again with reasoning off (requests made: \(transport.bodies.count))")
    }

    private static func reasoningEffortField(_ suite: TestSuite) {
        let n = "AIOpenAI.reasoningEffortIsSentOnlyWhenSet"
        let request = LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema)
        let plain = FormatTransport()
        _ = call(stubOpenAI(plain, hosted: false), request)
        suite.expect(plain.bodies.count == 1 && plain.bodies[0]["reasoning_effort"] == nil, "\(n): unset, the field is left out")
        let keys = LuskoInMemoryAIKeyStore()
        var config = LuskoAIProviderConfig(id: "stub", kind: .openAICompatible, baseURL: "http://127.0.0.1:11434/v1", models: ["text": "m-1"])
        config.reasoningEffort = "low"
        let configured = FormatTransport()
        _ = call(LuskoAIOpenAICompatibleProvider(config: config, transport: configured, keys: keys), request)
        suite.expect(configured.bodies.first?["reasoning_effort"]?.stringValue == "low", "\(n): the provider's setting is sent")
        var override = request
        override.reasoningEffort = "none"
        let overridden = FormatTransport()
        _ = call(LuskoAIOpenAICompatibleProvider(config: config, transport: overridden, keys: keys), override)
        suite.expect(overridden.bodies.first?["reasoning_effort"]?.stringValue == "none", "\(n): the request's own value wins over the provider's")
        let decoded = try? JSONDecoder().decode(LuskoAIProviderConfig.self, from: JSONEncoder().encode(config))
        suite.expect(decoded?.reasoningEffort == "low", "\(n): the setting survives a config round trip")
        let old = #"{"id":"a","kind":"openAICompatible"}"#
        suite.expect((try? JSONDecoder().decode(LuskoAIProviderConfig.self, from: Data(old.utf8)))?.reasoningEffort == nil, "\(n): a config without it decodes with it unset")
    }

    private static func runawayRetried(_ suite: TestSuite) {
        let n = "AIOpenAI.runawayReasoningIsRetriedWithNone"
        let transport = FormatTransport()
        transport.runaway = true
        let provider = stubOpenAI(transport, hosted: false)
        let request = LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema)
        let result: Result<LuskoAIResponse, LuskoAIError> = miAwait {
            do { return .success(try await LuskoAIStructured.complete(provider, request)) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) }
        }
        guard case .success(let reply) = result else { suite.expect(false, "\(n): the retry answers: \(result)"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"#, "\(n): the answer is the retry's")
        suite.expect(transport.bodies.count == 2 && transport.bodies[0]["reasoning_effort"] == nil && transport.bodies[1]["reasoning_effort"]?.stringValue == "none",
                     "\(n): one retry, with reasoning off (requests: \(transport.bodies.count))")
    }

    private static func anthropicShape(_ suite: TestSuite) {
        let n = "AIAnthropic.requestShapeAndReply"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts"); return }
        defer { server.stop() }
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "anthropic")
        let provider = LuskoAIAnthropicProvider(config: LuskoAIProviderConfig(id: "anthropic", kind: .anthropic, baseURL: server.base, models: ["text": "claude-x", "vision": "claude-x"]),
                                                transport: LuskoAIURLSessionTransport(), keys: keys)
        guard case .success(let reply) = call(provider, LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema, images: [LuskoAIFixtures.jpeg])) else { suite.expect(false, "\(n): answered"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"# && reply.usage == LuskoAIUsage(inputTokens: 11, outputTokens: 5), "\(n): reply parsed")
        let sent = server.requests().first { $0["method"]?.stringValue == "POST" }
        suite.expect(sent?["path"]?.stringValue == "/v1/messages" && sent?["headers"]?["x-api-key"]?.stringValue == LuskoAIFixtures.key
                        && sent?["headers"]?["anthropic-version"]?.stringValue == "2023-06-01", "\(n): path and headers")
        let body = sent?["body"]
        suite.expect(body?["system"]?.stringValue == "You rename files." && body?["messages"]?.arrayValue?.count == 1 && body?["max_tokens"]?.intValue == 4_000, "\(n): system is top-level, not a message")
        suite.expect(body?["output_config"]?["format"]?["type"]?.stringValue == "json_schema" && body?["output_config"]?["format"]?["schema"]?["type"]?.stringValue == "object", "\(n): structured output via output_config.format")
        let content = body?["messages"]?.arrayValue?.first?["content"]?.arrayValue
        suite.expect(content?.first?["type"]?.stringValue == "image" && content?.first?["source"]?["media_type"]?.stringValue == "image/jpeg" && content?.last?["type"]?.stringValue == "text", "\(n): image block then text block")
        let models: [String] = miAwait { (try? await provider.listModels()) ?? [] }
        suite.expect(models == ["claude-a", "claude-b"], "\(n): Fetch models: \(models)")
        let noKey = LuskoAIAnthropicProvider(config: provider.config, transport: LuskoAIURLSessionTransport(), keys: LuskoInMemoryAIKeyStore())
        suite.expect(call(noKey, LuskoAIFixtures.request()) == .failure(.missingKey(provider: "anthropic")), "\(n): no key, no request")
    }

    private static func geminiShape(_ suite: TestSuite) {
        let n = "AIGemini.requestShapeAndReply"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts"); return }
        defer { server.stop() }
        let keys = LuskoInMemoryAIKeyStore(); try? keys.write(LuskoAIFixtures.key, providerID: "gemini")
        let provider = LuskoAIGeminiProvider(config: LuskoAIProviderConfig(id: "gemini", kind: .gemini, baseURL: server.base, models: ["text": "gem-x", "vision": "gem-x"]),
                                             transport: LuskoAIURLSessionTransport(), keys: keys)
        guard case .success(let reply) = call(provider, LuskoAIFixtures.request("hello", schema: LuskoAIFixtures.answerSchema, images: [LuskoAIFixtures.jpeg])) else { suite.expect(false, "\(n): answered"); return }
        suite.expect(reply.text == #"{"answer":"ok"}"# && reply.modelUsed == "gem-x" && reply.usage == LuskoAIUsage(inputTokens: 11, outputTokens: 5), "\(n): reply parsed")
        let sent = server.requests().first { $0["method"]?.stringValue == "POST" }
        suite.expect(sent?["path"]?.stringValue == "/v1beta/models/gem-x:generateContent", "\(n): path: \(sent?["path"] ?? "nil")")
        suite.expect(sent?["headers"]?["x-goog-api-key"]?.stringValue == LuskoAIFixtures.key && sent?["path"]?.stringValue?.contains(LuskoAIFixtures.key) == false, "\(n): the key is a header, never in the URL")
        let body = sent?["body"]
        suite.expect(body?["systemInstruction"]?["parts"]?.arrayValue?.first?["text"]?.stringValue == "You rename files.", "\(n): systemInstruction")
        suite.expect(body?["generationConfig"]?["responseMimeType"]?.stringValue == "application/json" && body?["generationConfig"]?["responseJsonSchema"]?["type"]?.stringValue == "object"
                        && body?["generationConfig"]?["maxOutputTokens"]?.intValue == 4_000, "\(n): JSON mime type and schema in generationConfig")
        let parts = body?["contents"]?.arrayValue?.first?["parts"]?.arrayValue
        suite.expect(parts?.count == 2 && parts?[1]["inline_data"]?["mime_type"]?.stringValue == "image/jpeg", "\(n): text part then inline_data image")
        let models: [String] = miAwait { (try? await provider.listModels()) ?? [] }
        suite.expect(models == ["gem-b", "gem-a"], "\(n): Fetch models strips the models/ prefix: \(models)")
    }

    private static func timeouts(_ suite: TestSuite) {
        let n = "AIHTTP.timeoutAndConnectionRefused"
        guard let server = LuskoFakeAIServer() else { suite.expect(false, "\(n): fake server starts"); return }
        var request = LuskoAIFixtures.request(); request.timeout = 1
        let started = Date()
        let slow = call(openAI(server, model: "slow"), request)
        suite.expect(slow == .failure(.timedOut(1)) && Date().timeIntervalSince(started) < 3.5, "\(n): a slow server is timedOut(1) in about a second, got \(slow)")
        let provider = openAI(server, model: "m")
        server.stop()
        let refused = call(provider, LuskoAIFixtures.request())
        guard case .failure(.notFound(let why)) = refused else { suite.expect(false, "\(n): refused connection is notFound, got \(refused)"); return }
        suite.expect(why.contains("not running on this Mac"), "\(n): for a local server the message says so: \(why)")
    }

    private static func lazySession(_ suite: TestSuite) {
        let n = "AIHTTP.noSessionUntilFirstSend"
        LuskoCountingURLProtocol.reset()
        let transport = LuskoAIURLSessionTransport(protocolClasses: [LuskoCountingURLProtocol.self])
        suite.expect(LuskoCountingURLProtocol.count == 0, "\(n): building a transport sends nothing")
        let url = URL(string: "https://models.example.test/x")!
        let (_, response) = miAwait { (try? await transport.send(URLRequest(url: url), timeout: 5)) ?? (Data(), HTTPURLResponse()) }
        suite.expect(response.statusCode == 200 && LuskoCountingURLProtocol.count == 1, "\(n): the first send creates the session and makes one request")
        suite.expect(LuskoCountingURLProtocol.requests.first?.value(forHTTPHeaderField: "Cookie") == nil, "\(n): no cookie header is attached")
    }
}

// MARK: - claude -p

enum LuskoAIClaudeCLITests {
    static func run(_ suite: TestSuite) {
        suite.run("ClaudeCLI.noTools") { noTools(suite) }
        suite.run("ClaudeCLI.envStripped") { envStripped(suite) }
        suite.run("ClaudeCLI.promptOnStdin") { promptOnStdin(suite) }
        suite.run("ClaudeCLI.notLoggedIn_isError") { notLoggedIn(suite) }
        suite.run("ClaudeCLI.timeoutKillsGroup") { timeoutKillsGroup(suite) }
        suite.run("ClaudeCLI.parsesStructuredOutputAndModel") { parses(suite) }
        suite.run("ClaudeCLI.countsCachedInputTokens") { cachedUsage(suite) }
        suite.run("ClaudeCLI.imagesUseStreamJSON") { streamMode(suite) }
        suite.run("ClaudeCLI.failureMapping") { failureMapping(suite) }
        suite.run("ClaudeCLI.locatorOrderAndNoShell") { locator(suite) }
        suite.run("ClaudeCLI.versionAndFlagProbe") { probe(suite) }
        suite.run("ClaudeCLI.freshEmptyWorkingDirectory") { cwd(suite) }
        suite.run("AIProcess.stdinStdoutStderrAndCaps") { process(suite) }
    }

    private static let goodResult = #"{"type":"result","subtype":"success","is_error":false,"result":"hello","structured_output":{"answer":"ok"},"modelUsage":{"claude-haiku-5-5":{"inputTokens":3}},"total_cost_usd":0.001,"usage":{"input_tokens":3,"output_tokens":2}}"#

    private static func run(_ fake: LuskoFakeClaude, _ request: LuskoAIRequest = LuskoAIFixtures.request("RENAME-THIS-SECRET-PROMPT", schema: LuskoAIFixtures.answerSchema),
                            consented: Bool = true) -> Result<LuskoAIResponse, LuskoAIError> {
        let (provider, _) = fake.provider(consented: consented)
        return miAwait { do { return .success(try await provider.complete(request)) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
    }

    private static func noTools(_ suite: TestSuite) {
        let n = "ClaudeCLI.noTools"
        let fake = LuskoFakeClaude(response: goodResult); defer { fake.remove() }
        _ = run(fake)
        let args = fake.argv()
        suite.expect(fake.value(after: "--tools") == "", "\(n): the value after --tools is the EMPTY string, argv was \(args)")
        suite.expect(fake.value(after: "--setting-sources") == "" && fake.value(after: "--settings") == #"{"disableAllHooks":true}"#, "\(n): no setting sources, hooks disabled")
        for flag in ["-p", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] { suite.expect(args.contains(flag), "\(n): \(flag) present") }
        suite.expect(!args.contains("--bare"), "\(n): --bare is never used (it would ignore the person's login)")
        suite.expect(fake.value(after: "--output-format") == "json" && fake.value(after: "--model") == "haiku" && fake.value(after: "--system-prompt") == "You rename files.", "\(n): json output, the haiku alias, the system prompt")
        suite.expect(fake.value(after: "--json-schema")?.contains(#""additionalProperties":false"#) == true, "\(n): the schema goes via --json-schema")
        suite.expect(!args.contains("--input-format"), "\(n): text mode does not use stream-json")
    }

    private static func envStripped(_ suite: TestSuite) {
        let n = "ClaudeCLI.envStripped"
        let fake = LuskoFakeClaude(response: goodResult); defer { fake.remove() }
        _ = run(fake)
        let env = fake.env()
        for name in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"] {
            suite.expect(env[name] == nil, "\(n): \(name) is not passed on")
        }
        suite.expect(!fake.read("env.txt").contains("LEAK-ME"), "\(n): no leaked value anywhere in the child's environment")
        suite.expect(env["HOME"] == "/Users/tester" && env["USER"] == "tester" && env["LANG"] == "en_US.UTF-8" && env["TMPDIR"] == "/tmp/", "\(n): HOME, USER, LANG and TMPDIR are kept")
        suite.expect(env["CLAUDE_CONFIG_DIR"] == "/Users/tester/.claude", "\(n): the person's own config dir is respected")
        let path = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        suite.expect(Array(path.prefix(2)) == ["/usr/bin", "/bin"] && path.contains("/Users/tester/.local/bin") && path.contains("/opt/homebrew/bin") && path.contains(fake.dir.path),
                     "\(n): PATH keeps the app's entries first and adds the install directories: \(path)")
    }

    private static func promptOnStdin(_ suite: TestSuite) {
        let n = "ClaudeCLI.promptOnStdin"
        let fake = LuskoFakeClaude(response: goodResult); defer { fake.remove() }
        _ = run(fake)
        suite.expect(fake.read("stdin.txt") == "RENAME-THIS-SECRET-PROMPT", "\(n): the prompt arrived on stdin, got \"\(fake.read("stdin.txt"))\"")
        suite.expect(!fake.argv().contains { $0.contains("RENAME-THIS-SECRET-PROMPT") }, "\(n): and is nowhere in argv (visible to ps)")
    }

    private static func notLoggedIn(_ suite: TestSuite) {
        let n = "ClaudeCLI.notLoggedIn_isError"
        let fixture = String(decoding: LuskoAIFixtures.fixture("claude-not-logged-in.json"), as: UTF8.self)
        suite.expect(fixture.contains(#""subtype":"success""#) && fixture.contains(#""is_error":true"#) && fixture.contains("Not logged in"), "\(n): the fixture is the real 2026-10-24 output: subtype success, is_error true")
        let fake = LuskoFakeClaude(response: fixture, exit: 1); defer { fake.remove() }
        let result = run(fake)
        guard case .failure(.notLoggedIn(let text)) = result else { suite.expect(false, "\(n): notLoggedIn, got \(result)"); return }
        suite.expect(text.contains("Not logged in"), "\(n): carries Claude Code's own words: \(text)")
        suite.expect(LuskoAIStrings.message(for: .notLoggedIn(text)).contains("Run `claude` once in Terminal"), "\(n): the person is told what to do")
        // Even exit 0 with is_error true is a failure, and exit != 0 with is_error false is too.
        let zero = LuskoFakeClaude(response: fixture, exit: 0); defer { zero.remove() }
        guard case .failure(.notLoggedIn) = run(zero) else { suite.expect(false, "\(n): is_error alone fails the run"); return }
        // An expired sign-in (solar.io's 2026-11-15 screenshot) is the same failure, not raw CLI text.
        let expired = LuskoFakeClaude(response: #"{"type":"result","subtype":"success","is_error":true,"result":"Failed to authenticate. API Error: 401 {\"type\":\"error\",\"error\":{\"type\":\"authentication_error\",\"message\":\"OAuth token has expired. Please obtain a new token or refresh your existing token.\"}}"}"#, exit: 1); defer { expired.remove() }
        guard case .failure(.notLoggedIn) = run(expired) else { suite.expect(false, "\(n): an expired OAuth token is notLoggedIn"); return }
        suite.expect(LuskoAIStrings.message(for: .notLoggedIn("")).contains("/login"), "\(n): the message names /login")
        let odd = LuskoFakeClaude(response: goodResult, exit: 3); defer { odd.remove() }
        suite.expect({ if case .failure = run(odd) { return true } else { return false } }(), "\(n): a non-zero exit fails the run whatever the JSON says")
    }

    private static func timeoutKillsGroup(_ suite: TestSuite) {
        let n = "ClaudeCLI.timeoutKillsGroup"
        func alive(_ pid: Int32) -> Bool {
            for _ in 0..<100 { if kill(pid, 0) != 0 { return false }; usleep(50_000) }   // a killed orphan is a zombie for a moment
            return true
        }
        for (label, ignore) in [("SIGTERM", false), ("SIGKILL after the grace (child ignores TERM)", true)] {
            let fake = LuskoFakeClaude(hang: true, ignoreTerm: ignore); defer { fake.remove() }
            // The fake has to reach its hang and write both pids before the deadline; 1 s was not enough on a busy machine.
            var request = LuskoAIFixtures.request(); request.timeout = 10
            let (provider, _) = fake.provider()
            let started = Date()
            let result: Result<LuskoAIResponse, LuskoAIError> = miAwait { do { return .success(try await provider.complete(request)) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
            let elapsed = Date().timeIntervalSince(started)
            suite.expect(result == .failure(.timedOut(10)), "\(n) [\(label)]: timedOut(10), got \(result)")
            let self_ = Int32(fake.read("self.pid").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let child = Int32(fake.read("child.pid").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            suite.expect(self_ > 0 && child > 0, "\(n) [\(label)]: the fake recorded both pids (\(self_), \(child))")
            suite.expect(!alive(self_) && !alive(child), "\(n) [\(label)]: the process AND its forked child are gone when run returns")
            suite.expect(elapsed < (ignore ? 17 : 13), "\(n) [\(label)]: returned in \(String(format: "%.1f", elapsed)) s, not the child's 60")
        }
    }

    private static func cachedUsage(_ suite: TestSuite) {
        let n = "ClaudeCLI.countsCachedInputTokens"
        // The live run's shape: ten fresh input tokens, thousands from the prompt cache, and the output.
        let cli = #"{"type":"result","subtype":"success","is_error":false,"result":"hello","structured_output":{"answer":"ok"},"modelUsage":{"claude-haiku-5-5":{}},"total_cost_usd":0.001,"usage":{"input_tokens":10,"cache_creation_input_tokens":1200,"cache_read_input_tokens":8000,"output_tokens":9403}}"#
        let fake = LuskoFakeClaude(response: cli); defer { fake.remove() }
        if case .success(let reply) = run(fake) {
            suite.expect(reply.usage == LuskoAIUsage(inputTokens: 9_210, outputTokens: 9_403, cachedInputTokens: 9_200), "\(n): the Claude Code provider reports all input tokens (\(String(describing: reply.usage)))")
        } else { suite.expect(false, "\(n): the Claude Code provider answered") }
    }

    private static func parses(_ suite: TestSuite) {
        let n = "ClaudeCLI.parsesStructuredOutputAndModel"
        let fake = LuskoFakeClaude(response: goodResult); defer { fake.remove() }
        guard case .success(let reply) = run(fake) else { suite.expect(false, "\(n): ok"); return }
        suite.expect(reply.json?["answer"]?.stringValue == "ok" && reply.text == "hello" && reply.modelUsed == "claude-haiku-5-5", "\(n): structured_output, result text and the model from modelUsage: \(reply)")
        suite.expect(reply.usage == LuskoAIUsage(inputTokens: 3, outputTokens: 2), "\(n): usage")
        // No structured_output: the text is still repaired/extracted by LuskoAIStructured through the gate.
        let prose = LuskoFakeClaude(response: #"{"type":"result","is_error":false,"result":"Sure: {\"answer\":\"from text\"}","modelUsage":{"m":{}}}"#); defer { prose.remove() }
        let (provider, _) = prose.provider()
        let viaStructured: Result<LuskoAIResponse, LuskoAIError> = miAwait { do { return .success(try await LuskoAIStructured.complete(provider, LuskoAIFixtures.request(schema: LuskoAIFixtures.answerSchema))) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
        suite.expect({ if case .success(let r) = viaStructured { return r.json?["answer"]?.stringValue == "from text" } else { return false } }(), "\(n): JSON found inside the result text when there is no structured_output")
    }

    private static func streamMode(_ suite: TestSuite) {
        let n = "ClaudeCLI.imagesUseStreamJSON"
        let stream = #"{"type":"system","subtype":"init"}"# + "\n" + #"{"type":"assistant","message":{}}"# + "\n" + goodResult + "\n"
        let fake = LuskoFakeClaude(response: stream); defer { fake.remove() }
        let request = LuskoAIFixtures.request("describe it", schema: LuskoAIFixtures.answerSchema, images: [LuskoAIFixtures.jpeg])
        guard case .success(let reply) = run(fake, request) else { suite.expect(false, "\(n): ok"); return }
        suite.expect(reply.json?["answer"]?.stringValue == "ok", "\(n): the LAST result line is used")
        suite.expect(fake.value(after: "--input-format") == "stream-json" && fake.value(after: "--output-format") == "stream-json" && fake.argv().contains("--verbose"), "\(n): stream-json in and out, with --verbose")
        suite.expect(fake.value(after: "--tools") == "", "\(n): still no tools, so Claude gets no file access")
        let lines = fake.read("stdin.txt").split(separator: "\n")
        suite.expect(lines.count == 1, "\(n): one stdin line, got \(lines.count)")
        let message = lines.first.flatMap { try? JSONDecoder().decode(LuskoJSONValue.self, from: Data($0.utf8)) }
        let content = message?["message"]?["content"]?.arrayValue
        suite.expect(message?["type"]?.stringValue == "user" && content?.first?["source"]?["type"]?.stringValue == "base64" && content?.first?["source"]?["media_type"]?.stringValue == "image/jpeg"
                        && content?.last?["text"]?.stringValue == "describe it", "\(n): a user message with a base64 image block and the text")
    }

    private static func failureMapping(_ suite: TestSuite) {
        let n = "ClaudeCLI.failureMapping"
        func fail(_ response: String?, exit: Int32, stderr: String? = nil) -> LuskoAIError? {
            let fake = LuskoFakeClaude(response: response, exit: exit, stderr: stderr); defer { fake.remove() }
            if case .failure(let e) = run(fake) { return e }
            return nil
        }
        suite.expect(fail(#"{"type":"result","is_error":true,"result":"Claude AI usage limit reached|1789000000"}"#, exit: 1) == .usageLimit("Claude AI usage limit reached|1789000000"), "\(n): usage limit")
        suite.expect(fail(#"{"type":"result","is_error":true,"result":"API Error: rate limit exceeded"}"#, exit: 1) == .rateLimited(retryAfter: nil), "\(n): rate limit")
        suite.expect(fail(#"{"type":"result","is_error":true,"result":"Something odd happened"}"#, exit: 1) == .http(status: 0, body: "Something odd happened"), "\(n): other errors are shown verbatim")
        suite.expect({ if case .unsupported(let m)? = fail(nil, exit: 1, stderr: "error: unknown option '--json-schema'") { return m.contains("--json-schema") } else { return false } }(), "\(n): unknown option names the flag")
        suite.expect({ if case .policyBlocked? = fail(nil, exit: 1, stderr: "Blocked by managed settings policy") { return true } else { return false } }(), "\(n): managed settings are policyBlocked")
        suite.expect(fail(nil, exit: 2, stderr: "boom: something broke") == .badOutput("boom: something broke"), "\(n): exit != 0 with no JSON shows the stderr tail")
        suite.expect({ if case .badOutput? = fail("not json at all", exit: 0) { return true } else { return false } }(), "\(n): exit 0 with no result object is badOutput")
        let long = String(repeating: "x", count: 900)
        suite.expect({ if case .badOutput(let m)? = fail(nil, exit: 2, stderr: long) { return m.count == 501 && m.hasPrefix("…") } else { return false } }(), "\(n): the stderr tail is 500 characters")
        // Not found / not executable.
        let (missing, _) = LuskoFakeClaude(response: nil).provider()
        var gone = missing
        gone.config.claudePath = "/nonexistent/claude"
        gone.home = "/nonexistent-home"; gone.baseEnvironment = { ["PATH": "/nonexistent-bin"] }
        let notFound: Result<LuskoAIResponse, LuskoAIError> = miAwait { do { return .success(try await gone.complete(LuskoAIFixtures.request())) } catch let e as LuskoAIError { return .failure(e) } catch { return .failure(.cancelled) } }
        suite.expect(notFound == .failure(.notFound(LuskoAIStrings.claudeNotFound)), "\(n): no binary is notFound with the Choose location text")
        let blocked = LuskoAIProcess.self
        _ = blocked
        let direct = miAwait { await LuskoAIProcess.run("/etc/hosts", arguments: [], environment: [:], currentDirectory: nil, stdin: Data(), timeout: 5) }
        suite.expect(direct.spawnError == EACCES, "\(n): starting a non-executable file reports EACCES, got \(String(describing: direct.spawnError))")
        suite.expect(LuskoClaudeCLI.interpret(direct, timeout: 5) == .failure(.policyBlocked(LuskoAIStrings.claudeBlocked)), "\(n): which the person reads as 'this Mac would not let Lusko start Claude Code'")
    }

    private static func locator(_ suite: TestSuite) {
        let n = "ClaudeCLI.locatorOrderAndNoShell"
        let list = LuskoClaudeLocator.candidates(userPath: "/picked/claude", home: "/h", pathEnv: "/p1:/p2:/opt/homebrew/bin")
        suite.expect(list == ["/picked/claude", "/h/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "/h/.claude/local/claude", "/h/.npm-global/bin/claude", "/p1/claude", "/p2/claude"],
                     "\(n): the person's choice, then fixed candidates, then PATH, de-duplicated: \(list)")
        let home = LuskoRulesFixtures.scratch("claude-home"); defer { LuskoRulesFixtures.remove(home) }
        let real = home.appendingPathComponent("share/versions/2.1.309"); try? FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "#!/bin/sh\n".write(to: real, atomically: true, encoding: .utf8); _ = chmod(real.path, 0o755)
        let bin = home.appendingPathComponent(".local/bin"); try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("claude"), withDestinationURL: real)
        let found = LuskoClaudeLocator.locate(userPath: nil, home: home.path, pathEnv: "")
        let link = bin.appendingPathComponent("claude").path
        suite.expect(found == link, "\(n): the native installer's link is kept, not the version it points at: \(found ?? "nil")")
        // Claude Code updates itself: the link moves to a new version, and the old one may stay for a while or go.
        let newer = real.deletingLastPathComponent().appendingPathComponent("2.1.400")
        try? "#!/bin/sh\n".write(to: newer, atomically: true, encoding: .utf8); _ = chmod(newer.path, 0o755)
        try? FileManager.default.removeItem(atPath: link)
        try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: newer.path)
        let kept = LuskoClaudeLocator.locate(userPath: real.path, home: home.path, pathEnv: "")
        suite.expect(kept == link, "\(n): a saved version path gives way to the link into the same folder: \(kept ?? "nil")")
        try? FileManager.default.removeItem(at: real)
        let after = LuskoClaudeLocator.locate(userPath: link, home: home.path, pathEnv: "")
        suite.expect(after == link, "\(n): a saved link still works after the old version is deleted: \(after ?? "nil")")
        let own = home.appendingPathComponent("own"); try? "#!/bin/sh\n".write(to: own, atomically: true, encoding: .utf8); _ = chmod(own.path, 0o755)
        let chosen = LuskoClaudeLocator.locate(userPath: own.path, home: home.path, pathEnv: "")
        suite.expect(chosen == own.path, "\(n): any other path the person chose stands: \(chosen ?? "nil")")
        suite.expect(LuskoClaudeLocator.locate(userPath: nil, home: "/nonexistent-home", pathEnv: "/nonexistent-bin") == nil, "\(n): nothing found is nil, not a shell guess")
        let notExec = home.appendingPathComponent("plain"); try? "x".write(to: notExec, atomically: true, encoding: .utf8)
        suite.expect(LuskoClaudeLocator.locate(userPath: notExec.path, home: "/nonexistent-home", pathEnv: "") == nil, "\(n): a file that is not executable is skipped")
        suite.expect(LuskoClaudeLocator.locate(userPath: home.path, home: "/nonexistent-home", pathEnv: "") == nil, "\(n): and so is a directory")
    }

    private static func probe(_ suite: TestSuite) {
        let n = "ClaudeCLI.versionAndFlagProbe"
        let ok = LuskoFakeClaude(); defer { ok.remove() }
        let info = miAwait { await LuskoClaudeCLI.probe(path: ok.path, environment: LuskoFakeClaude.appEnvironment) }
        suite.expect(info == .success(LuskoClaudeVersionInfo(version: "2.1.309", missingFlags: [])), "\(n): version 2.1.309 with every flag: \(info)")
        let old = LuskoFakeClaude(help: "Options: --json-schema --tools"); defer { old.remove() }
        let (provider, _) = old.provider()
        let tested = miAwait { await provider.test() }
        guard case .failure(.unsupported(let message)) = tested else { suite.expect(false, "\(n): too-old Claude Code is unsupported, got \(tested)"); return }
        suite.expect(message.contains("2.1.309") && message.contains("--strict-mcp-config"), "\(n): names the version and the first missing flag: \(message)")
        suite.expect(old.read("argv.bin").isEmpty, "\(n): no real request was made to an unsupported Claude Code")
        let fine = LuskoFakeClaude(response: goodResult); defer { fine.remove() }
        let (fineProvider, _) = fine.provider()
        let good = miAwait { await fineProvider.test() }
        suite.expect({ if case .success(let text) = good { return text.contains("2.1.309") } else { return false } }(), "\(n): Test reports the version: \(good)")
    }

    /// realpath(3): `resolvingSymlinksInPath` drops a leading /private, so /var and /private/var would not compare equal.
    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func cwd(_ suite: TestSuite) {
        let n = "ClaudeCLI.freshEmptyWorkingDirectory"
        let fake = LuskoFakeClaude(response: goodResult); defer { fake.remove() }
        _ = run(fake)
        let used = realPath(fake.read("cwd.txt").trimmingCharacters(in: .whitespacesAndNewlines))
        let root = realPath(fake.dir.appendingPathComponent("cwds").path)
        suite.expect(used.hasPrefix(root + "/") && used != root, "\(n): it ran in a fresh directory under the scratch root: \(used)")
        suite.expect(!FileManager.default.fileExists(atPath: used), "\(n): which is removed afterwards")
        suite.expect(!used.contains(fake.dir.appendingPathComponent("claude").path) && !used.hasPrefix(NSHomeDirectory() + "/") , "\(n): not the person's home or a project")
    }

    private static func process(_ suite: TestSuite) {
        let n = "AIProcess.stdinStdoutStderrAndCaps"
        let script = LuskoRulesFixtures.scratch("proc"); defer { LuskoRulesFixtures.remove(script) }
        let sh = script.appendingPathComponent("t.sh")
        try? "#!/bin/bash\ncat; echo OUT-LINE; echo ERR-LINE >&2; head -c 20000 /dev/zero | tr '\\0' 'x'; exit 7\n".write(to: sh, atomically: true, encoding: .utf8)
        _ = chmod(sh.path, 0o755)
        let big = Data(String(repeating: "p", count: 300_000).utf8)   // larger than a pipe buffer: must not deadlock
        let r = miAwait { await LuskoAIProcess.run(sh.path, arguments: [], environment: ["PATH": "/usr/bin:/bin"], currentDirectory: script.path, stdin: big, timeout: 20, maxStdoutBytes: 100_000) }
        suite.expect(r.status == 7 && !r.timedOut && !r.cancelled, "\(n): the exit status is reported: \(r.status)")
        suite.expect(String(decoding: r.stderr, as: UTF8.self) == "ERR-LINE\n", "\(n): stderr is separate from stdout")
        suite.expect(r.stdout.count == 100_000 && r.stdoutTruncated, "\(n): stdout is capped at the limit and says so, got \(r.stdout.count)")
        suite.expect(String(decoding: r.stdout.prefix(5), as: UTF8.self) == "ppppp", "\(n): a 300 KB prompt went through stdin")
        let missing = miAwait { await LuskoAIProcess.run("/nonexistent/binary", arguments: [], environment: [:], currentDirectory: nil, stdin: Data(), timeout: 5) }
        suite.expect(missing.spawnError == ENOENT, "\(n): a missing binary is ENOENT")
        // Cancellation kills the group and returns promptly. The cancel waits for the script to report its grandchild
        // (a condition with a bound, not a fixed delay that a loaded machine can miss).
        let hang = LuskoFakeClaude(hang: true); defer { hang.remove() }
        let task = Task { await LuskoAIProcess.run(hang.path, arguments: ["x"], environment: LuskoFakeClaude.appEnvironment, currentDirectory: nil, stdin: Data(), timeout: 60) }
        let reported = waitFor(seconds: 20) { !hang.read("child.pid").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let cancelAt = Date()
        task.cancel()
        let cancelled: LuskoAIProcessResult = miAwait { await task.value }
        suite.expect(reported, "\(n): the script reported its grandchild before the cancel")
        suite.expect(cancelled.cancelled && Date().timeIntervalSince(cancelAt) < 6, "\(n): cancel stops it within the grace period")
        let child = Int32(hang.read("child.pid").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        // The pipes closing is not the child's exit: the kernel finishes tearing the process down after its descriptors close.
        // So the pid is polled, bounded by the grace period, and a child still running at the end fails the check.
        suite.expect(child > 0 && waitFor(seconds: 6, { !isRunning(child) }), "\(n): and its forked child is gone within the grace period")

        // A cancel that lands before the child exists (the task is cancelled before it runs) must stop it too, not wait out the timeout.
        let early = LuskoFakeClaude(hang: true); defer { early.remove() }
        let earlyStart = Date()
        let stoppedEarly: LuskoAIProcessResult = miAwait {
            let attempt = Task { await LuskoAIProcess.run(early.path, arguments: ["x"], environment: LuskoFakeClaude.appEnvironment, currentDirectory: nil, stdin: Data(), timeout: 30) }
            attempt.cancel()
            return await attempt.value
        }
        suite.expect(stoppedEarly.cancelled && Date().timeIntervalSince(earlyStart) < 6, "\(n): a cancel before the child starts still stops it, after \(String(format: "%.1f", Date().timeIntervalSince(earlyStart)))s")
    }

    /// Polls `condition` every 10 ms until it holds or `seconds` pass. True if it held. A bound on an asynchronous event, not a retry of the assertion.
    private static func waitFor(seconds: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            usleep(10_000)
        }
        return true
    }

    /// True while the pid names a process that has not exited. The kernel's state for it: no entry when there is no such process,
    /// SZOMB (5, sys/proc.h) when it exited and waits to be reaped, which counts as not running. If the query itself fails, the
    /// answer is "running", so the check fails rather than passing on a guess.
    private static func isRunning(_ pid: pid_t) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return true }
        return size > 0 && info.kp_proc.p_stat != 5
    }
}
