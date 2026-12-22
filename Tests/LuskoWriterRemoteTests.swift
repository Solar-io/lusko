// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Track F of docs/lusko/PLAN-CENTRAL-AI-MODELS.md: Strike on a model chosen in AI Models. `--test-suite=lusko-writer-remote`. The routing, the
// breaker and the wire are pure; the engine is driven against `Tools/fake-ai-server.py` on loopback (real URLSession, real sockets), with a fake
// on-device engine beside it. Expected values are written out by hand. No real model and no real network.

import Foundation

/// The bundled engine, as the routed engine sees it.
private final class FakeOnDevice: LuskoWriterEngineProcessing, @unchecked Sendable {
    var isReady: Bool
    private let lock = NSLock()
    private var count = 0
    private let reply: String
    init(ready: Bool = true, reply: String = "1") { isReady = ready; self.reply = reply }
    var calls: Int { lock.withLock { count } }
    func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        lock.withLock { count += 1 }
        return isReady ? .text(reply) : .failed(.unavailable)
    }
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var now: TimeInterval = 1_000
    func read() -> TimeInterval { lock.withLock { now } }
    func advance(_ seconds: TimeInterval) { lock.withLock { now += seconds } }
}

enum LuskoWriterRemoteTests {
    static func run(_ suite: TestSuite) {
        suite.run("WriterRemote.routeFollowsStrikesOwnAgreement") { route(suite) }
        suite.run("WriterRemote.healthBreaker") { health(suite) }
        suite.run("WriterRemote.replyIsCheckedAgainstTheGrammar") { wire(suite) }
        suite.run("WriterRemote.requestCarriesTextOnlyAsTheUserTurn") { request(suite) }
        suite.run("WriterRemote.consentGatesEveryRequest") { consent(suite) }
        suite.run("WriterRemote.serverDownFallsBackAndTheBreakerOpens") { serverDown(suite) }
        suite.run("WriterRemote.timeoutIsHardAndShortCallsStayLocal") { timeouts(suite) }
        suite.run("WriterRemote.statusLines") { statusLines(suite) }
    }

    // MARK: fixtures

    static let pick = LuskoWriterCompletionRequest(system: "pick", user: "<text>I recieve it</text>", grammar: "root ::= \"1\" | \"2\"", maxTokens: 2)

    /// Strike's gate input with one OpenAI-compatible model at `base`, the way the app builds it. `strikeAgreed` / `filerAgreed` record each tool's own agreement.
    static func config(base: String, model: String = "fast", text: String? = "srv", strikeAgreed: Bool, filerAgreed: Bool = false,
                       extraProvider: LuskoAIProviderConfig? = nil) -> LuskoAIConfig {
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "srv", kind: .openAICompatible, displayName: "Server", baseURL: base, models: ["text": model]))
        if let extraProvider { central.setProvider(extraProvider) }
        central.setSelection(tool: .strike, text: text)
        if strikeAgreed { central.recordConsent(tool: .strike, providerID: "srv") }
        if filerAgreed { central.recordConsent(tool: .filer, providerID: "srv") }
        return LuskoAICentral.gateConfig(tool: .strike, toolEnabled: true, central: central)
    }

    private static func engine(_ config: @escaping () -> LuskoAIConfig, onDevice: FakeOnDevice?, clock: FakeClock = FakeClock()) -> LuskoWriterRoutedEngine {
        LuskoWriterRoutedEngine(onDevice: { onDevice }, selection: config,
                                gate: { LuskoAIGate(keys: LuskoInMemoryAIKeyStore()) }, clock: { clock.read() })
    }

    private static func sent(_ server: LuskoFakeAIServer) -> [LuskoJSONValue] {
        server.requests().filter { $0["path"]?.stringValue?.hasSuffix("/chat/completions") == true }
    }

    // MARK: routing

    private static func route(_ suite: TestSuite) {
        let n = "WriterRemote.route"
        let base = "http://localhost:11434/v1"
        suite.expect(LuskoWriterModelRouting.route(LuskoAIConfig()) == .onDevice, "\(n): a closed gate (unreadable ai section) keeps Strike on-device")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, text: nil, strikeAgreed: false)) == .onDevice,
                     "\(n): the default is the on-device model")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, text: "", strikeAgreed: false)) == .rulesOnly, "\(n): None is rules only")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, strikeAgreed: false)) == .held(.notAgreed(title: "Server")),
                     "\(n): a model on this Mac still needs Strike's agreement")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, strikeAgreed: false, filerAgreed: true)) == .held(.notAgreed(title: "Server")),
                     "\(n): Filer's agreement does not count for Strike")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, strikeAgreed: true)) == .remote(id: "srv"), "\(n): Strike's own agreement opens it")
        suite.expect(LuskoWriterModelRouting.route(config(base: "https://models.example.test/v1", strikeAgreed: true)) == .remote(id: "srv"),
                     "\(n): and a hosted model the same way")

        // The agreement is bound to the address: the same agreement against another address is void.
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "srv", kind: .openAICompatible, displayName: "Server", baseURL: base, models: ["text": "m"]))
        central.setSelection(tool: .strike, text: "srv")
        central.recordConsent(tool: .strike, providerID: "srv")
        var gate = LuskoAICentral.gateConfig(tool: .strike, toolEnabled: true, central: central)
        gate.providers[0].baseURL = "http://localhost:9999/v1"
        suite.expect(LuskoWriterModelRouting.route(gate) == .held(.notAgreed(title: "Server")), "\(n): a changed address voids the agreement")

        suite.expect(LuskoWriterModelRouting.route(config(base: base, text: "gone", strikeAgreed: false)) == .held(.missing(id: "gone")),
                     "\(n): a removed model is reported")
        let claude = LuskoAIProviderConfig(id: "claude", kind: .claudeCLI, displayName: "Claude Code", models: ["text": "haiku"])
        suite.expect(LuskoWriterModelRouting.route(config(base: base, text: "claude", strikeAgreed: true, extraProvider: claude)) == .held(.unsupported(title: "Claude Code")),
                     "\(n): Claude Code starts a process per call, so it cannot check typing")
        suite.expect(LuskoWriterModelRouting.route(config(base: base, text: "strike", strikeAgreed: false)) == .onDevice,
                     "\(n): naming the on-device model is the on-device model")
    }

    private static func health(_ suite: TestSuite) {
        let n = "WriterRemote.health"
        var health = LuskoWriterRemoteHealth()
        suite.expect(health.allows(now: 0), "\(n): starts closed")
        health.record(success: false, now: 0)
        suite.expect(health.allows(now: 1), "\(n): one failure does not stop it")
        health.record(success: true, now: 2)
        health.record(success: false, now: 3)
        suite.expect(health.allows(now: 4), "\(n): a success in between resets the count")
        health.record(success: false, now: 5)
        suite.expect(!health.allows(now: 6) && !health.allows(now: 34.9) && health.trips == 1, "\(n): two in a row stop it for 30 s")
        suite.expect(health.allows(now: 35), "\(n): then one probe is allowed")
        health.record(success: false, now: 35)
        suite.expect(!health.allows(now: 36) && health.trips == 2, "\(n): a failed probe stops it again at once")
        health.record(success: true, now: 70)
        suite.expect(health.allows(now: 70) && health.failuresInARow == 0, "\(n): a good probe closes it")
    }

    // MARK: the wire

    private static func wire(_ suite: TestSuite) {
        let n = "WriterRemote.wire"
        let digits = "root ::= \"1\" | \"2\" | \"3\""
        suite.expect(LuskoWriterRemoteWire.literalChoices(digits) == ["1", "2", "3"] && LuskoWriterRemoteWire.literalChoices("root ::= \"Q\" | \"S\"") == ["Q", "S"],
                     "\(n): the alternatives are read from the grammar")
        suite.expect(LuskoWriterRemoteWire.frameTag(LuskoWriterPrompt.substituteGrammar) == "text" && LuskoWriterRemoteWire.frameTag(LuskoWriterRewritePrompt.grammar) == "rewrite",
                     "\(n): the frame tag is read from the substitute and rewrite grammars")
        suite.expect(LuskoWriterRemoteWire.shaped("2", grammar: digits) == "2" && LuskoWriterRemoteWire.shaped(" \"2\".\n", grammar: digits) == "2",
                     "\(n): a digit with a quote or a full stop is the digit")
        suite.expect(LuskoWriterRemoteWire.shaped("4", grammar: digits) == nil && LuskoWriterRemoteWire.shaped("The answer is 2", grammar: digits) == nil
                        && LuskoWriterRemoteWire.shaped("", grammar: digits) == nil,
                     "\(n): a digit that was not offered, a sentence and nothing are bad replies")
        suite.expect(LuskoWriterRemoteWire.shaped("<think>hmm, 3?</think>\n1", grammar: digits) == "1", "\(n): a reasoning block is removed first")
        let frame = LuskoWriterPrompt.substituteGrammar
        suite.expect(LuskoWriterRemoteWire.shaped("<text>I receive it</text>", grammar: frame) == "<text>I receive it</text>", "\(n): a framed reply passes")
        suite.expect(LuskoWriterRemoteWire.shaped("Sure!\n<text> I receive it </text>\nAnything else?", grammar: frame) == "<text>I receive it</text>",
                     "\(n): the frame is found inside chatter and trimmed")
        suite.expect(LuskoWriterRemoteWire.shaped("I receive it", grammar: frame) == "<text>I receive it</text>", "\(n): a bare one-line answer gets the frame")
        suite.expect(LuskoWriterRemoteWire.shaped("<text>a <b>b</b></text>", grammar: frame) == nil
                        && LuskoWriterRemoteWire.shaped("Here:\nI receive it\nBye", grammar: frame) == nil
                        && LuskoWriterRemoteWire.shaped("<text></text>", grammar: frame) == nil,
                     "\(n): markup inside the frame, multi-line chatter and an empty frame are bad replies")
        suite.expect(LuskoWriterRemoteWire.shaped("<rewrite>Better.</rewrite>", grammar: LuskoWriterRewritePrompt.grammar) == "<rewrite>Better.</rewrite>"
                        && LuskoWriterRemoteWire.shaped("<text>Better.</text>", grammar: LuskoWriterRewritePrompt.grammar) == nil,
                     "\(n): the rewrite frame is its own")
        suite.expect(LuskoWriterRemoteWire.shaped("anything at all", grammar: nil) == "anything at all", "\(n): no grammar passes the cleaned reply")
    }

    private static func request(_ suite: TestSuite) {
        let n = "WriterRemote.request"
        let ai = LuskoWriterRemoteWire.aiRequest(pick, timeout: 2)
        suite.expect(ai.messages.map(\.role) == [.system, .user] && ai.messages[1].text == "<text>I recieve it</text>",
                     "\(n): the typed text is only the user turn, as for the on-device model")
        suite.expect(!ai.messages[0].text.contains("recieve") && ai.messages[0].text.hasSuffix("Reply with exactly one of: 1, 2. No other characters."),
                     "\(n): the system turn says the answer shape and never holds typed text (got \(ai.messages[0].text))")
        suite.expect(ai.temperature == 0 && ai.maxOutputTokens == 16 && ai.timeout == 2 && ai.schema == nil, "\(n): temperature 0, room for the answer, the caller's timeout")
    }

    // MARK: engine against a real server

    /// Strike's own agreement is the gate. THIS is the test that must fail when the agreement check is removed (see the mutation in the report).
    private static func consent(_ suite: TestSuite) {
        let n = "WriterRemote.consent"
        guard let server = LuskoFakeAIServer(reply: "2") else { return suite.expect(false, "\(n): the fake server starts") }
        defer { server.stop() }
        let base = server.base + "/v1"
        let local = FakeOnDevice(reply: "1")

        // No agreement at all: nothing is sent, and the on-device model answers.
        let none = engine({ config(base: base, strikeAgreed: false) }, onDevice: local)
        let unagreed = none.complete(pick, timeout: 2)
        suite.expect(sent(server).isEmpty, "\(n): with no agreement the server received nothing (got \(sent(server).count) requests)")
        suite.expect(unagreed == .text("1") && local.calls == 1, "\(n): the on-device model answered instead (got \(unagreed))")

        // Filer's agreement is not Strike's.
        let filer = engine({ config(base: base, strikeAgreed: false, filerAgreed: true) }, onDevice: nil)
        let filerOnly = filer.complete(pick, timeout: 2)
        suite.expect(sent(server).isEmpty && filerOnly == .failed(.unavailable),
                     "\(n): Filer's agreement does not open Strike: nothing sent, no model, rules only (got \(filerOnly), \(sent(server).count) requests)")

        // Strike's own agreement: one request, the answer comes back.
        let agreed = engine({ config(base: base, strikeAgreed: true) }, onDevice: local)
        let answered = agreed.complete(pick, timeout: 2)
        let seen = sent(server)
        suite.expect(answered == .text("2") && seen.count == 1, "\(n): with its own agreement Strike asks the server once and gets 2 (got \(answered), \(seen.count))")
        let messages = seen.first?["body"]?["messages"]?.arrayValue ?? []
        suite.expect(messages.count == 2 && messages[1]["content"]?.stringValue == "<text>I recieve it</text>" && messages[0]["content"]?.stringValue?.contains("recieve") == false,
                     "\(n): the typed sentence is the user turn only")
        suite.expect(seen.first?["body"]?["model"]?.stringValue == "fast", "\(n): the model named in AI Models is the one asked")

        // The shared gate holds the same rule on its own, so a caller that skipped the routing is still refused (a model on this Mac included).
        let unagreedConfig = config(base: base, strikeAgreed: false)
        let gate = LuskoAIGate(keys: LuskoInMemoryAIKeyStore())
        var refusedByGate = false
        if case .failure(.policyBlocked) = gate.provider(config: unagreedConfig, capability: .text) { refusedByGate = true }
        suite.expect(refusedByGate, "\(n): the gate itself refuses Strike's unagreed model")
        var other = unagreedConfig
        other.requiresOwnAgreement = false
        var openForOthers = false
        if case .success = gate.provider(config: other, capability: .text) { openForOthers = true }
        suite.expect(openForOthers, "\(n): and still lets a local model through for the tools that do not need it")
        let viaProvider = (try? gate.provider(config: config(base: base, strikeAgreed: true), capability: .text).get()) != nil
        suite.expect(viaProvider, "\(n): with Strike's agreement the gate builds it")

        // Revoking applies on the very next call (the selection is read every call).
        var revoked = false
        let flipping = engine({ config(base: base, strikeAgreed: !revoked) }, onDevice: local)
        _ = flipping.complete(pick, timeout: 2)
        revoked = true
        let before = sent(server).count
        let after = flipping.complete(pick, timeout: 2)
        suite.expect(sent(server).count == before && after == .text("1"), "\(n): after the agreement is revoked nothing more is sent (got \(sent(server).count - before) more)")
    }

    private static func serverDown(_ suite: TestSuite) {
        let n = "WriterRemote.serverDown"
        guard let server = LuskoFakeAIServer(reply: "2") else { return suite.expect(false, "\(n): the fake server starts") }
        defer { server.stop() }
        let base = server.base + "/v1"
        let local = FakeOnDevice(reply: "1")
        let clock = FakeClock()
        // The server answers 500 to this model name (see Tools/fake-ai-server.py).
        let routed = engine({ config(base: base, model: "status-500", strikeAgreed: true) }, onDevice: local, clock: clock)
        suite.expect(routed.status() == .remote(title: "Server"), "\(n): starts as the chosen server")

        let first = routed.complete(pick, timeout: 2)
        suite.expect(first == .text("1") && local.calls == 1, "\(n): the first refusal is answered by the on-device model at once (got \(first))")
        let second = routed.complete(pick, timeout: 2)
        suite.expect(second == .text("1") && local.calls == 2 && sent(server).count == 2, "\(n): and the second (got \(second), \(sent(server).count) requests)")
        suite.expect(routed.status() == .serverDown(title: "Server", fallback: true) && !routed.remoteActive && routed.isReady,
                     "\(n): two in a row open the breaker; Strike is still ready on the on-device model (got \(routed.status()))")
        let third = routed.complete(pick, timeout: 2)
        suite.expect(third == .text("1") && sent(server).count == 2, "\(n): while open the server is not asked at all (got \(sent(server).count) requests)")

        clock.advance(31)
        suite.expect(routed.remoteActive, "\(n): after 30 s one probe is allowed")
        _ = routed.complete(pick, timeout: 2)
        suite.expect(sent(server).count == 3 && !routed.remoteActive, "\(n): the probe went out, failed, and stopped it again (got \(sent(server).count))")

        // No on-device model installed: pause with the note, rules only.
        let bare = engine({ config(base: base, model: "status-500", strikeAgreed: true) }, onDevice: nil, clock: clock)
        _ = bare.complete(pick, timeout: 2)
        let rulesOnly = bare.complete(pick, timeout: 2)
        suite.expect(rulesOnly == .failed(.unavailable) && !bare.isReady && bare.status() == .serverDown(title: "Server", fallback: false),
                     "\(n): with no on-device model Strike pauses its model checks and says so (got \(rulesOnly), \(bare.status()))")

        // A server that is not there at all.
        let dead = LuskoFakeAIServer(reply: "2")
        let deadBase = (dead?.base ?? "http://127.0.0.1:1") + "/v1"
        dead?.stop()
        let refused = engine({ config(base: deadBase, strikeAgreed: true) }, onDevice: local)
        let result = refused.complete(pick, timeout: 2)
        suite.expect(result == .text("1"), "\(n): connection refused falls back to the on-device model (got \(result))")

        // A good server closes the breaker again.
        let recovering = engine({ config(base: base, model: "fine", strikeAgreed: true) }, onDevice: local, clock: clock)
        suite.expect(recovering.complete(pick, timeout: 2) == .text("2") && recovering.remoteActive, "\(n): a healthy server is used")
    }

    private static func timeouts(_ suite: TestSuite) {
        let n = "WriterRemote.timeouts"
        guard let server = LuskoFakeAIServer(reply: "2") else { return suite.expect(false, "\(n): the fake server starts") }
        defer { server.stop() }
        let base = server.base + "/v1"
        let local = FakeOnDevice(reply: "1")

        // The server holds the answer for 4 s ("slow"); the caller allows 0.8 s.
        let slow = engine({ config(base: base, model: "slow", strikeAgreed: true) }, onDevice: local)
        let started = Date()
        let late = slow.complete(pick, timeout: 0.8)
        let took = Date().timeIntervalSince(started)
        suite.expect(late == .failed(.timeout), "\(n): a slow server is a timeout (got \(late))")
        suite.expect(took < 1.3, "\(n): and the caller got its answer within the timeout, not the server's 4 s (took \(String(format: "%.2f", took)) s)")
        suite.expect(local.calls == 0, "\(n): a timeout leaves no time to try the on-device model")

        // A call that allows less than 0.6 s (the Return-hold picks) never leaves the Mac.
        let fresh = engine({ config(base: base, strikeAgreed: true) }, onDevice: local)
        let before = sent(server).count
        let hold = fresh.complete(pick, timeout: 0.3)
        suite.expect(hold == .text("1") && sent(server).count == before, "\(n): a 0.3 s call is answered on-device and nothing is sent (got \(hold))")
        let bare = engine({ config(base: base, strikeAgreed: true) }, onDevice: nil)
        suite.expect(bare.complete(pick, timeout: 0.3) == .failed(.unavailable) && sent(server).count == before, "\(n): with no on-device model it is rules only")

        suite.expect(fresh.timeoutFloor == 4, "\(n): the review is told to allow 4 s while a server answers (got \(fresh.timeoutFloor))")
        let local2 = engine({ config(base: base, text: nil, strikeAgreed: false) }, onDevice: local)
        suite.expect(local2.timeoutFloor == 0, "\(n): and nothing extra for the on-device model")
    }

    private static func statusLines(_ suite: TestSuite) {
        let n = "WriterRemote.status"
        // Strike's agreement says plainly that it covers typing AND Manual fix or rewrite (security review).
        let en = LuskoAIModelsStrings.en, de = LuskoAIModelsStrings.de
        suite.expect(en.strikeConsentBodyFormat.contains("sentences you type") && en.strikeConsentBodyFormat.contains("Manual fix or rewrite")
                        && en.strikeConsentBodyFormat.contains("whole selection, or the whole field or paragraph"),
                     "\(n): the English agreement names typing and Manual fix or rewrite, and how much Manual sends")
        suite.expect(en.strikeAgreedFormat.contains("fix or rewrite by hand") && en.strikeWhy.contains("Manual fix or rewrite"),
                     "\(n): the English agreed line and the row note say it too")
        suite.expect(de.strikeConsentBodyFormat.contains("die du tippst") && de.strikeConsentBodyFormat.contains("manuellem Korrigieren oder Umformulieren")
                        && de.strikeConsentBodyFormat.contains("ganze Feld"),
                     "\(n): the German agreement names typing and the manual fix or rewrite")
        suite.expect(de.strikeAgreedFormat.contains("von Hand") && de.strikeWhy.contains("manuellem Korrigieren"),
                     "\(n): the German agreed line and the row note say it too")
        suite.expect(LuskoWriterStrings.modelStatusLine(.onDevice) == nil, "\(n): the default says nothing")
        suite.expect(LuskoWriterStrings.modelStatusLine(.serverDown(title: "Server", fallback: true))
                        == "Server is not answering. Strike is using the on-device model meanwhile. Strike tries again shortly.", "\(n): down with a fallback")
        suite.expect(LuskoWriterStrings.modelStatusLine(.serverDown(title: "Server", fallback: false))
                        == "Server is not answering. Strike is using its spelling rules only meanwhile. Strike tries again shortly.", "\(n): down with none")
        suite.expect(LuskoWriterStrings.modelStatusLine(.held(.notAgreed(title: "Server"), fallback: false))
                        == "Strike has not agreed to send what you type to Server. Agree in AI Models. Strike is using its spelling rules only meanwhile.",
                     "\(n): no agreement")
    }
}
