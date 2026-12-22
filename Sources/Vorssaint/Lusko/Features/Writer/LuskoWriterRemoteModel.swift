// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Track F of docs/lusko/PLAN-CENTRAL-AI-MODELS.md: Strike on a model chosen in Lusko settings › AI Models. PURE apart from the provider it is given,
// TEST-LINKED.
//
//   LuskoWriterModelRouting.route        which model Strike's checks are asked, from the gate's input for `tool: .strike`. Consent is decided HERE
//                                         (Strike's own agreement, even for a model on this Mac) and again by the gate on every request.
//   LuskoWriterRemoteHealth              the breaker: two failures in a row stop asking the server for 30 s.
//   LuskoWriterRemoteWire                a Strike request as a chat request, and a reply checked against the grammar the request carried.
//   LuskoWriterRoutedEngine              the one engine the flow holds: on-device by default, a server when chosen and agreed, on-device or rules
//                                         only when the server cannot be used. It never blocks past the caller's timeout.
//
// Typed text is only ever the user turn. Nothing here logs, and no activity log is given to the gate.

import Foundation

/// Why a chosen model cannot be used right now.
enum LuskoWriterModelHold: Equatable, Sendable {
    /// Strike has no agreement for this model (or the address changed since).
    case notAgreed(title: String)
    /// The choice names a model that is not in the list.
    case missing(id: String)
    /// A model that cannot answer a typing check in time (Claude Code starts a process per call).
    case unsupported(title: String)
    case needsKey(title: String)
    /// The gate refused for a reason it names (an address it does not accept).
    case refused(String)
}

enum LuskoWriterModelRoute: Equatable, Sendable {
    /// Strike's bundled model (the default).
    case onDevice
    /// "None" was chosen on purpose: the spelling rules only.
    case rulesOnly
    case remote(id: String)
    case held(LuskoWriterModelHold)
}

extension LuskoAIProviderConfig {
    /// Strike's own agreement for this provider's CURRENT destination. Unlike `hasValidConsent` a model on this Mac is not exempt: typing is sent
    /// only to a model the person agreed to, and `localhost` can be a tunnel to another machine.
    var hasStrikeAgreement: Bool {
        guard consentedAt != nil, let consentedEndpoint else { return false }
        return consentedEndpoint == endpointKey
    }
}

enum LuskoWriterModelRouting {
    /// `config` is `LuskoAICentralStore.gateConfig(store, tool: .strike, ...)`. A closed gate (an unreadable `ai` section) keeps Strike on its own model:
    /// nothing is sent, and the on-device checks never needed the gate.
    static func route(_ config: LuskoAIConfig) -> LuskoWriterModelRoute {
        guard config.enabled else { return .onDevice }
        guard let id = config.textProvider, !id.isEmpty else { return .rulesOnly }
        if id == LuskoAIProviderConfig.strikeID { return .onDevice }
        guard let provider = config.providers.first(where: { $0.id == id && $0.kind != .strike }) else { return .held(.missing(id: id)) }
        if provider.kind == .claudeCLI { return .held(.unsupported(title: provider.title)) }
        guard provider.hasStrikeAgreement else { return .held(.notAgreed(title: provider.title)) }
        return .remote(id: id)
    }

    /// What a call does: the route, and for a remote one the provider the gate built (which checks agreement, address and key again).
    enum Target {
        case onDevice
        case rulesOnly
        case remote(provider: any LuskoAIProvider, title: String)
        case held(LuskoWriterModelHold)
    }

    static func target(_ config: LuskoAIConfig, gate: LuskoAIGate) -> Target {
        switch route(config) {
        case .onDevice: return .onDevice
        case .rulesOnly: return .rulesOnly
        case .held(let hold): return .held(hold)
        case .remote(let id):
            let title = config.providers.first { $0.id == id }?.title ?? id
            switch gate.provider(config: config, capability: .text) {
            case .success(let provider): return .remote(provider: provider, title: title)
            case .failure(.missingKey): return .held(.needsKey(title: title))
            case .failure(.policyBlocked(let message)): return .held(.refused(message))
            case .failure(let error): return .held(.refused(error.logLabel))
            }
        }
    }
}

/// What Strike is doing with its model right now, for the one line on the Overview.
enum LuskoWriterModelRouteStatus: Equatable, Sendable {
    case onDevice
    case rulesOnly
    case remote(title: String)
    /// The chosen server stopped answering. `fallback` is the on-device model standing in.
    case serverDown(title: String, fallback: Bool)
    case held(LuskoWriterModelHold, fallback: Bool)
}

/// Two failures in a row open the breaker for `pause` seconds; then one call is let through as a probe, and a second failure opens it again at once.
struct LuskoWriterRemoteHealth: Equatable, Sendable {
    static let threshold = 2
    static let pause: TimeInterval = 30
    private(set) var failuresInARow = 0
    private(set) var openUntil: TimeInterval?
    private(set) var trips = 0

    func allows(now: TimeInterval) -> Bool {
        guard let openUntil else { return true }
        return now >= openUntil
    }

    func isOpen(now: TimeInterval) -> Bool { !allows(now: now) }

    mutating func record(success: Bool, now: TimeInterval) {
        if success {
            failuresInARow = 0
            openUntil = nil
            return
        }
        failuresInARow += 1
        if failuresInARow >= Self.threshold {
            openUntil = now + Self.pause
            trips += 1
        }
    }
}

enum LuskoWriterRemoteWire {
    /// Calls with a smaller timeout (the Return-hold picks) are not worth a round trip to a server.
    static let minimumTimeout: TimeInterval = 0.6
    /// What the sentence review gives a remote model (its own 1.2 s is tuned for the bundled model).
    static let timeoutFloor: TimeInterval = 4

    /// A Strike request as a chat request. Typed text is only in the user turn, as for the on-device model. The server is told the answer shape,
    /// because it was not given the grammar.
    static func aiRequest(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoAIRequest {
        var system = request.system
        if let grammar = request.grammar, let hint = shapeHint(grammar) { system += "\n\n" + hint }
        var made = LuskoAIRequest(messages: [LuskoAIMessage(role: .system, text: system), LuskoAIMessage(role: .user, text: request.user)])
        made.temperature = 0
        // A one-character answer still gets room: servers count differently, and a hosted model may add a space or a quote.
        made.maxOutputTokens = request.grammar == nil ? request.maxTokens : max(request.maxTokens, 16)
        made.timeout = timeout
        made.fileCount = 0
        return made
    }

    private static func shapeHint(_ grammar: String) -> String? {
        if let tag = frameTag(grammar) { return "Reply with only <\(tag)>the text</\(tag)>. No other words, no code fence." }
        let choices = literalChoices(grammar)
        if !choices.isEmpty { return "Reply with exactly one of: \(choices.joined(separator: ", ")). No other characters." }
        return nil
    }

    /// `root ::= "<text>" [^<>]+ "</text>"` -> "text".
    static func frameTag(_ grammar: String) -> String? {
        let body = grammar.replacingOccurrences(of: " ", with: "")
        guard body.hasPrefix("root::=\"<"), body.hasSuffix(">\""), body.contains("[^<>]+") else { return nil }
        guard let open = body.range(of: "root::=\"<"), let end = body.range(of: ">\"[^<>]+\"</") else { return nil }
        let tag = String(body[open.upperBound..<end.lowerBound])
        return tag.isEmpty || tag.contains("\"") ? nil : tag
    }

    /// `root ::= "1" | "2"` -> ["1", "2"].
    static func literalChoices(_ grammar: String) -> [String] {
        guard let start = grammar.range(of: "::=") else { return [] }
        let parts = grammar[start.upperBound...].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let literals = parts.compactMap { part -> String? in
            guard part.count >= 2, part.hasPrefix("\""), part.hasSuffix("\"") else { return nil }
            return String(part.dropFirst().dropLast())
        }
        return literals.count == parts.count ? literals : []
    }

    /// A reasoning model's `<think>…</think>` block is not an answer.
    static func withoutThinking(_ reply: String) -> String {
        var text = reply
        while let open = text.range(of: "<think>") {
            if let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                text.removeSubrange(open.lowerBound..<text.endIndex)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The reply in the shape the grammar would have forced, or nil when it does not fit (then it is a bad reply and Strike's rules carry on).
    /// A grammar this does not know passes the cleaned reply through, as the on-device engine's reply would have been read.
    static func shaped(_ reply: String, grammar: String?) -> String? {
        let text = withoutThinking(reply)
        guard let grammar else { return text.isEmpty ? nil : text }
        if let tag = frameTag(grammar) {
            let open = "<\(tag)>", close = "</\(tag)>"
            var inner: String
            if let start = text.range(of: open), let end = text.range(of: close, range: start.upperBound..<text.endIndex) {
                inner = String(text[start.upperBound..<end.lowerBound])
            } else if !text.contains("<"), !text.contains(">"), !text.contains("\n") {
                inner = text          // a bare answer: the frame is added, and Strike's own guards still judge it
            } else {
                return nil
            }
            inner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty, !inner.contains("<"), !inner.contains(">") else { return nil }
            return open + inner + close
        }
        let choices = literalChoices(grammar)
        if !choices.isEmpty {
            let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'`.*"))
            return choices.contains(trimmed) ? trimmed : nil
        }
        return text.isEmpty ? nil : text
    }
}

/// Strike's engine as the flow holds it. Thread-safe: calls arrive from the flow's worker queues.
final class LuskoWriterRoutedEngine: LuskoWriterEngineProcessing, @unchecked Sendable {
    private let onDevice: () -> LuskoWriterEngineProcessing?
    private let selection: () -> LuskoAIConfig
    private let gate: () -> LuskoAIGate
    private let clock: () -> TimeInterval
    private let lock = NSLock()
    private var health = LuskoWriterRemoteHealth()
    private var cached: (config: LuskoAIConfig, at: TimeInterval, target: LuskoWriterModelRouting.Target)?
    private var lastStatus: LuskoWriterModelRouteStatus?
    /// Called, on whatever thread noticed, when the status changed. The service hops to the main thread.
    var onStatusChange: ((LuskoWriterModelRouteStatus) -> Void)?
    /// How long a built provider is reused. Short enough that a key added on the page is seen within seconds.
    static let targetLifetime: TimeInterval = 10

    /// `selection` is the gate's input for Strike, read from a snapshot (the config store is main-thread only). `gate` builds the shared gate.
    init(onDevice: @escaping () -> LuskoWriterEngineProcessing?, selection: @escaping () -> LuskoAIConfig, gate: @escaping () -> LuskoAIGate,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.onDevice = onDevice
        self.selection = selection
        self.gate = gate
        self.clock = clock
    }

    // MARK: state

    var route: LuskoWriterModelRoute { LuskoWriterModelRouting.route(selection()) }

    var breakerTrips: Int { lock.withLock { health.trips } }

    /// Whether the chosen server is the one answering now (not held, breaker closed).
    var remoteActive: Bool {
        guard case .remote = route else { return false }
        return lock.withLock { health.allows(now: clock()) }
    }

    /// The model the next call would use is not the bundled one; the on-device engine need not be warmed.
    var wantsOnDeviceWarm: Bool { !remoteActive }

    var timeoutFloor: TimeInterval { remoteActive ? LuskoWriterRemoteWire.timeoutFloor : 0 }

    var isReady: Bool {
        let fallbackReady = onDevice()?.isReady ?? false
        switch route {
        case .onDevice: return fallbackReady
        case .rulesOnly: return false
        case .held: return fallbackReady
        case .remote: return remoteActive || fallbackReady
        }
    }

    func status() -> LuskoWriterModelRouteStatus {
        let fallback = onDevice()?.isReady ?? false
        let config = selection()
        switch LuskoWriterModelRouting.route(config) {
        case .onDevice: return .onDevice
        case .rulesOnly: return .rulesOnly
        case .held(let hold): return .held(hold, fallback: fallback)
        case .remote(let id):
            let title = config.providers.first { $0.id == id }?.title ?? id
            if let held = lock.withLock({ () -> LuskoWriterModelHold? in
                if case .held(let hold)? = cached?.target, cached?.config == config { return hold }
                return nil
            }) { return .held(held, fallback: fallback) }
            return lock.withLock { health.allows(now: clock()) } ? .remote(title: title) : .serverDown(title: title, fallback: fallback)
        }
    }

    private func publish() {
        let now = status()
        let changed = lock.withLock { () -> Bool in
            defer { lastStatus = now }
            return lastStatus != now
        }
        if changed { onStatusChange?(now) }
    }

    /// Drops the built provider so the next call reads the selection again (after the page changed it).
    func invalidate() {
        lock.withLock { cached = nil; health = LuskoWriterRemoteHealth() }
        publish()
    }

    // MARK: calls

    func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        let started = clock()
        let config = selection()
        switch LuskoWriterModelRouting.route(config) {
        case .onDevice:
            return onDevice()?.complete(request, timeout: timeout) ?? .failed(.unavailable)
        case .rulesOnly:
            return .failed(.unavailable)
        case .held:
            _ = target(for: config)       // lets the status say a key is missing
            publish()
            return fallback(request, timeout: timeout)
        case .remote:
            guard timeout >= LuskoWriterRemoteWire.minimumTimeout else { return fallback(request, timeout: timeout) }
            guard lock.withLock({ health.allows(now: clock()) }) else { return fallback(request, timeout: timeout) }
            guard case .remote(let provider, _) = target(for: config) else {
                publish()
                return fallback(request, timeout: timeout)
            }
            let result = send(request, provider: provider, timeout: timeout)
            let ok: Bool
            if case .text = result { ok = true } else { ok = false }
            lock.withLock { health.record(success: ok, now: clock()) }
            publish()
            if ok { return result }
            // A refusal that came back quickly leaves time for the bundled model; a timeout does not.
            let left = timeout - (clock() - started)
            if left >= LuskoWriterRemoteWire.minimumTimeout, case .failed(.unavailable) = result { return fallback(request, timeout: left) }
            return result
        }
    }

    private func fallback(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        guard let engine = onDevice() else { return .failed(.unavailable) }
        return engine.complete(request, timeout: timeout)
    }

    private func target(for config: LuskoAIConfig) -> LuskoWriterModelRouting.Target {
        let now = clock()
        if let hit = lock.withLock({ () -> LuskoWriterModelRouting.Target? in
            guard let cached, cached.config == config, now - cached.at < Self.targetLifetime else { return nil }
            return cached.target
        }) { return hit }
        let built = LuskoWriterModelRouting.target(config, gate: gate())
        lock.withLock { cached = (config, now, built) }
        return built
    }

    /// One chat request with a hard deadline: the caller gets an answer by `timeout` whatever the server does, and the request is cancelled.
    private func send(_ request: LuskoWriterCompletionRequest, provider: any LuskoAIProvider, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        let ai = LuskoWriterRemoteWire.aiRequest(request, timeout: timeout)
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            do {
                let response = try await provider.complete(ai)
                box.set(.success(response.text))
            } catch {
                box.set(.failure(error))
            }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            return .failed(.timeout)
        }
        switch box.value {
        case .success(let text)?:
            guard let shaped = LuskoWriterRemoteWire.shaped(text, grammar: request.grammar) else { return .failed(.badResponse) }
            return .text(shaped)
        case .failure(let error)?:
            switch error as? LuskoAIError {
            case .timedOut?, .cancelled?: return .failed(.timeout)
            case .badOutput?: return .failed(.badResponse)
            default: return .failed(.unavailable)
            }
        case nil:
            return .failed(.unavailable)
        }
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Result<String, Error>?
        func set(_ value: Result<String, Error>) { lock.withLock { stored = value } }
        var value: Result<String, Error>? { lock.withLock { stored } }
    }
}
