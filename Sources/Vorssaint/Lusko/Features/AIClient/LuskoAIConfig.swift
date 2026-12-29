// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.1/1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5, §3.2). The strict, Codable shape of
// config.json's `organizer.ai`. PURE, TEST-LINKED.
//
// Decoding is strict on purpose (the same rule as Rules): an unknown key is a named error, so a typo such
// as "apiKey" can never be silently ignored, and an API key has NO field here. Keys live in the
// Keychain only (`LuskoAIKeychain.swift`).

import Foundation

enum LuskoAIProviderKind: String, Codable, Sendable, CaseIterable {
    case openAICompatible, anthropic, gemini, claudeCLI
    /// Strike's own on-device model (Writer's bundled llama helper). No address, key or model name: the engine is Writer's.
    case strike

    /// Only Claude Code can search and fetch; no other provider is given a web tool.
    var hasWebTools: Bool { self == .claudeCLI }
}

struct LuskoAIPrivacy: Codable, Equatable, Sendable {
    var maxTextBytesPerFile = 8_192
    var imageMaxSide = 1_024
    var imageJPEGQuality = 0.7
    var logFileNames = true

    init() {}

    private enum CodingKeys: String, CodingKey { case maxTextBytesPerFile, imageMaxSide, imageJPEGQuality, logFileNames }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(
            decoder, allowed: ["maxTextBytesPerFile", "imageMaxSide", "imageJPEGQuality", "logFileNames"], what: "organizer.ai.privacy")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxTextBytesPerFile = try c.decodeIfPresent(Int.self, forKey: .maxTextBytesPerFile) ?? 8_192
        imageMaxSide = try c.decodeIfPresent(Int.self, forKey: .imageMaxSide) ?? 1_024
        imageJPEGQuality = try c.decodeIfPresent(Double.self, forKey: .imageJPEGQuality) ?? 0.7
        logFileNames = try c.decodeIfPresent(Bool.self, forKey: .logFileNames) ?? true
    }
}

struct LuskoAIBatch: Codable, Equatable, Sendable {
    static let hardMaxFilesPerRun = 5_000

    var filesPerRequest = 10
    var maxFilesPerRun = LuskoAIBatch.hardMaxFilesPerRun
    var requestTimeout = 120.0

    init() {}

    private enum CodingKeys: String, CodingKey { case filesPerRequest, maxFilesPerRun, requestTimeout }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(
            decoder, allowed: ["filesPerRequest", "maxFilesPerRun", "requestTimeout"], what: "organizer.ai.batch")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filesPerRequest = try c.decodeIfPresent(Int.self, forKey: .filesPerRequest) ?? 10
        maxFilesPerRun = try c.decodeIfPresent(Int.self, forKey: .maxFilesPerRun) ?? Self.hardMaxFilesPerRun
        requestTimeout = try c.decodeIfPresent(Double.self, forKey: .requestTimeout) ?? 120
    }
}

struct LuskoAIProviderConfig: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var kind: LuskoAIProviderKind
    /// Shown in the UI instead of the id. Never holds a secret.
    var displayName: String?
    /// openAICompatible only (and an optional override for the others).
    var baseURL: String?
    /// claudeCLI only: a path the user picked.
    var claudePath: String?
    /// capability ("text", "vision", "embed") -> model name.
    var models: [String: String] = [:]
    var maxConcurrent: Int?
    /// The context window of the model, in tokens (prompt and reply together), when it is not the default for the kind. Set it to what the server runs
    /// (Ollama's `num_ctx`, LM Studio's context length). Filer sizes its organize batches from it. nil uses `contextWindow`.
    var contextTokens: Int?
    /// openAICompatible only: sent as `reasoning_effort` ("none", "low", "medium", "high") on every request, for a thinking model whose reasoning would
    /// otherwise run away (Ollama's ornith-9b honours it). nil leaves the field out, which is what a hosted server that rejects it needs.
    var reasoningEffort: String?
    /// When the person accepted this provider's consent sheet. Nil = never.
    var consentedAt: Date?
    /// The destination the person consented to (`endpointKey` at that moment). Consent is void when the
    /// current endpoint differs, so editing baseURL (or kind, or the claude path) cannot redirect content
    /// to a server nobody agreed to.
    var consentedEndpoint: String?
    /// Sending images to a non-local provider is a separate opt-in.
    var sendImages = false

    static let capabilityKeys: Set<String> = ["text", "vision", "embed"]

    init(id: String, kind: LuskoAIProviderKind, displayName: String? = nil, baseURL: String? = nil, claudePath: String? = nil,
         models: [String: String] = [:], maxConcurrent: Int? = nil, consentedAt: Date? = nil, consentedEndpoint: String? = nil,
         sendImages: Bool = false) {
        self.consentedEndpoint = consentedEndpoint
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.baseURL = baseURL
        self.claudePath = claudePath
        self.models = models
        self.maxConcurrent = maxConcurrent
        self.consentedAt = consentedAt
        self.sendImages = sendImages
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, displayName, baseURL, claudePath, models, maxConcurrent, contextTokens, reasoningEffort, consentedAt, consentedEndpoint, sendImages
    }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(
            decoder, allowed: ["id", "kind", "displayName", "baseURL", "claudePath", "models", "maxConcurrent", "contextTokens", "reasoningEffort", "consentedAt", "consentedEndpoint", "sendImages"],
            what: "organizer.ai provider")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        guard let parsed = LuskoAIProviderKind(rawValue: try c.decode(String.self, forKey: .kind)) else {
            throw LuskoRuleDecoding.fail(decoder, "provider \"\(id)\": kind must be one of "
                + LuskoAIProviderKind.allCases.map(\.rawValue).joined(separator: ", "))
        }
        kind = parsed
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL)
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath)
        models = try c.decodeIfPresent([String: String].self, forKey: .models) ?? [:]
        maxConcurrent = try c.decodeIfPresent(Int.self, forKey: .maxConcurrent)
        contextTokens = try c.decodeIfPresent(Int.self, forKey: .contextTokens)
        reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort)
        sendImages = try c.decodeIfPresent(Bool.self, forKey: .sendImages) ?? false
        consentedEndpoint = try c.decodeIfPresent(String.self, forKey: .consentedEndpoint)
        if let text = try c.decodeIfPresent(String.self, forKey: .consentedAt) {
            guard let date = LuskoAIDates.parse(text) else {
                throw LuskoRuleDecoding.fail(decoder, "provider \"\(id)\": consentedAt must be an ISO-8601 date, got \"\(text)\"")
            }
            consentedAt = date
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(baseURL, forKey: .baseURL)
        try c.encodeIfPresent(claudePath, forKey: .claudePath)
        if !models.isEmpty { try c.encode(models, forKey: .models) }
        try c.encodeIfPresent(maxConcurrent, forKey: .maxConcurrent)
        try c.encodeIfPresent(contextTokens, forKey: .contextTokens)
        try c.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
        try c.encodeIfPresent(consentedAt.map(LuskoAIDates.format), forKey: .consentedAt)
        try c.encodeIfPresent(consentedEndpoint, forKey: .consentedEndpoint)
        if sendImages { try c.encode(true, forKey: .sendImages) }
    }

    // MARK: Consent bound to a destination

    /// Where content goes if this provider is used: kind plus normalized scheme://host:port (or, for
    /// `claudeCLI`, the binary path the person chose, "auto" when it is located). Lowercased, default ports
    /// filled in, trailing slash and path ignored: only the destination matters, not the API path.
    var endpointKey: String {
        switch kind {
        case .claudeCLI:
            return "claudeCLI|" + (claudePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "auto")
        case .strike:
            return "strike|on-device"
        case .openAICompatible, .anthropic, .gemini:
            let text = (baseURL?.isEmpty == false ? baseURL : nil) ?? LuskoAIEndpoints.defaultBaseURL(for: kind) ?? ""
            guard let url = URL(string: text), let host = LuskoAIEndpoints.normalizedHost(text) else { return "\(kind.rawValue)|invalid:\(text.lowercased())" }
            let scheme = (url.scheme ?? "https").lowercased()
            let port = url.port ?? (scheme == "http" ? 80 : 443)
            return "\(kind.rawValue)|\(scheme)://\(host):\(port)"
        }
    }

    /// True when the person consented to THIS destination. A providers that runs on this Mac needs no consent.
    var hasValidConsent: Bool {
        if isLocal { return true }
        guard consentedAt != nil, let consentedEndpoint else { return false }
        return consentedEndpoint == endpointKey
    }

    /// Whether images may be sent: this Mac, or a consented destination whose image toggle is on. Strike's model is on this Mac, so it passes; whether
    /// the model Strike has chosen can read a picture is asked of the engine at the moment of each request (`LuskoAIStrikeProvider.complete`).
    var mayReceiveImages: Bool { isLocal || (hasValidConsent && sendImages) }

    mutating func recordConsent(at date: Date = Date()) {
        consentedAt = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))   // stored as whole seconds
        consentedEndpoint = endpointKey
    }

    mutating func revokeConsent() {
        consentedAt = nil
        consentedEndpoint = nil
        sendImages = false
    }

    /// The edit path for the destination. A different destination voids consent and turns image sending off.
    mutating func setBaseURL(_ newValue: String?) {
        let before = endpointKey
        baseURL = newValue
        if endpointKey != before { revokeConsent() }
    }

    mutating func setClaudePath(_ newValue: String?) {
        let before = endpointKey
        claudePath = newValue
        if endpointKey != before { revokeConsent() }
    }

    /// True for a server on this Mac. `claudeCLI` is never local: file content leaves the device for Anthropic.
    var isLocal: Bool {
        if kind == .strike { return true }
        guard kind != .claudeCLI, let baseURL, LuskoAIEndpoints.baseURLProblem(baseURL, allowTailnetHTTP: kind == .openAICompatible) == nil,
              let host = LuskoAIEndpoints.normalizedHost(baseURL) else { return false }
        return LuskoAIEndpoints.isLoopbackHost(host)
    }

    /// True when an OpenAI-compatible server may be used with no key: this Mac, or a host on a private network (Tailscale `*.ts.net`, `100.64.0.0/10`, RFC 1918, `*.local`).
    /// Deliberately separate from `isLocal`: a server on the tailnet or LAN is still another machine, so it keeps the remote consent and transport rules.
    var keyIsOptional: Bool {
        guard kind == .openAICompatible else { return false }
        if isLocal { return true }
        guard let baseURL, LuskoAIEndpoints.baseURLProblem(baseURL, allowTailnetHTTP: true) == nil, let host = LuskoAIEndpoints.normalizedHost(baseURL) else { return false }
        return LuskoAIEndpoints.isPrivateNetworkHost(host)
    }

    /// Strike's model as a provider: the one built-in choice. The Clipboard Organizer offers it beside the stored providers
    /// (`LuskoClipAIConfig.gateConfig` adds it to the copy the gate is asked about); Filer's "Add provider" menu stores it once, like any provider. The model name is a label for the log.
    static let strikeID = "strike"
    static let strike = LuskoAIProviderConfig(id: strikeID, kind: .strike, displayName: "On-device: Strike's model", models: ["text": "strike"], maxConcurrent: 1)

    var effectiveMaxConcurrent: Int { maxConcurrent ?? (isLocal ? 1 : 2) }
    var title: String { displayName ?? id }

    /// The context window the model has, in tokens. The person's `contextTokens` when set. Otherwise the default for the kind: Strike's on-device
    /// model has 4,096; a server on this Mac or a private network (Ollama, LM Studio, vLLM, a tailnet host) 32,768, which is small enough that a
    /// server running its default window is not overrun by a batch; a hosted model 128,000. Nothing reads a server for this: an OpenAI-compatible
    /// API does not report its window, and Ollama's `/api/show` reports the model's maximum, not the window the server runs.
    var contextWindow: Int {
        if let contextTokens { return contextTokens }
        if kind == .strike { return LuskoAIContextDefaults.onDevice }
        return keyIsOptional || isLocal ? LuskoAIContextDefaults.privateServer : LuskoAIContextDefaults.hosted
    }
}

/// The context windows a provider kind is assumed to have when its config does not say (`LuskoAIProviderConfig.contextWindow`).
enum LuskoAIContextDefaults {
    static let onDevice = 4_096
    static let privateServer = 32_768
    static let hosted = 128_000
}

/// The hosted endpoints a provider kind uses when its config names no baseURL. These are the user's own
/// bring-your-own-key destinations (consent is bound to them), not a gateway choice made by the app.
enum LuskoAIEndpoints {
    static let anthropic = "https://" + "api.anthropic.com"
    static let gemini = "https://" + "generativelanguage.googleapis.com"
    static let openAI = "https://" + "api.openai.com/v1"

    /// The host of an address, normalized for comparison: lower case, no trailing dot, no IPv6 brackets. It is
    /// the host `URL` finds AFTER any login part, so `http://localhost@evil.com` is `evil.com`, not localhost.
    static func normalizedHost(_ text: String) -> String? {
        guard var host = URL(string: text.trimmingCharacters(in: .whitespaces))?.host?.lowercased(), !host.isEmpty else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return host.isEmpty ? nil : host
    }

    /// Only this Mac: localhost, 127.0.0.1 and ::1. A name that merely contains them, or another machine on
    /// the LAN, is not loopback.
    static func isLoopbackHost(_ host: String) -> Bool { ["localhost", "127.0.0.1", "::1"].contains(host) }

    /// A host on a private network: `*.ts.net`, `*.local`, or a literal IPv4 in 100.64.0.0/10, 10/8, 172.16/12 or 192.168/16. Matches the host AFTER any login part
    /// (see `normalizedHost`), and a name only counts when it ENDS in the suffix, so `example.ts.net.evil.com` is public.
    static func isPrivateNetworkHost(_ host: String) -> Bool {
        for suffix in [".ts.net", ".local"] where host.hasSuffix(suffix) { return host.count > suffix.count }
        guard let octets = ipv4Octets(host) else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31): return true
        case (100, 64...127): return true
        default: return false
        }
    }

    /// The four octets of a canonical dotted-decimal IPv4 literal, or nil.
    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            // Canonical dotted decimal only: the network stack reads a leading zero as octal (010 = 8), so "010.0.0.5" is 8.0.0.5.
            guard !part.isEmpty, part.count <= 3, part == "0" || !part.hasPrefix("0"),
                  part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part), value <= 255 else { return nil }
            octets.append(value)
        }
        return octets
    }

    /// A host on the user's Tailscale tailnet: `*.ts.net`, IPv4 in 100.64.0.0/10, or IPv6 in fd7a:115c:a1e0::/48. The only
    /// non-loopback hosts that may use `http://`, because Tailscale encrypts the link (WireGuard). RFC 1918, `*.local` and bare
    /// names are NOT tailnet hosts here. Takes a host from `normalizedHost`, so userinfo tricks are already resolved.
    static func isTailnetHost(_ host: String) -> Bool {
        if host.hasSuffix(".ts.net") { return host.count > ".ts.net".count }
        if let octets = ipv4Octets(host) { return octets[0] == 100 && (64...127).contains(octets[1]) }
        var addr = in6_addr()
        guard host.contains(":"), inet_pton(AF_INET6, host, &addr) == 1 else { return false }
        return withUnsafeBytes(of: &addr) { Array($0) }.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0])
    }

    /// Why this base address may not be used, or nil. Named for the person who reads it.
    /// `allowTailnetHTTP` is on only for AI providers. Other callers (Filer sync) keep https:// for everything but this Mac.
    static func baseURLProblem(_ text: String, allowTailnetHTTP: Bool = false) -> String? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), let scheme = url.scheme?.lowercased(),
              let host = normalizedHost(text) else {
            return "\"\(text)\" is not a web address. Use something like https://example.com/v1."
        }
        guard scheme == "http" || scheme == "https" else { return "\"\(text)\" must start with https:// (or http:// for a server on this Mac\(allowTailnetHTTP ? " or your Tailscale network" : ""))." }
        if url.user != nil || url.password != nil { return "\"\(text)\" contains a user name or password. Remove it; keys are saved in the Keychain." }
        if scheme == "http", !isLoopbackHost(host), !(allowTailnetHTTP && isTailnetHost(host)) {
            return "A remote provider must use https://. \"\(host)\" is not this Mac, so http:// would send your files and key in the clear."
        }
        return nil
    }

    static func defaultBaseURL(for kind: LuskoAIProviderKind) -> String? {
        switch kind {
        case .anthropic: return anthropic
        case .gemini: return gemini
        case .openAICompatible: return nil
        case .claudeCLI, .strike: return nil
        }
    }
}

enum LuskoAIDates {
    static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    static func format(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}

struct LuskoAIConfig: Codable, Equatable, Sendable {
    /// The master AI switch. Off = Organizer makes no network request and starts no process.
    var enabled = false
    var textProvider: String?
    var visionProvider: String?
    var providers: [LuskoAIProviderConfig] = []
    var privacy = LuskoAIPrivacy()
    var batch = LuskoAIBatch()
    /// Strike only (not stored): every model other than the on-device one needs this tool's own agreement, even one on this Mac. The gate checks it
    /// on build and again on every request, so it holds even if a caller skips `LuskoWriterModelRouting`.
    var requiresOwnAgreement = false

    init() {}

    private enum CodingKeys: String, CodingKey { case enabled, textProvider, visionProvider, providers, privacy, batch }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(
            decoder, allowed: ["enabled", "textProvider", "visionProvider", "providers", "privacy", "batch"], what: "organizer.ai")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        textProvider = try c.decodeIfPresent(String.self, forKey: .textProvider)
        visionProvider = try c.decodeIfPresent(String.self, forKey: .visionProvider)
        providers = try c.decodeIfPresent([LuskoAIProviderConfig].self, forKey: .providers) ?? []
        privacy = try c.decodeIfPresent(LuskoAIPrivacy.self, forKey: .privacy) ?? LuskoAIPrivacy()
        batch = try c.decodeIfPresent(LuskoAIBatch.self, forKey: .batch) ?? LuskoAIBatch()
    }

    func provider(id: String?) -> LuskoAIProviderConfig? {
        guard let id else { return nil }
        return providers.first { $0.id == id }
    }

    /// Structural problems. `scope` is the JSON path, e.g. "organizer.ai".
    func problems(scope: String = "organizer.ai") -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        func error(_ detail: String) { found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: detail)) }

        var seen = Set<String>()
        for provider in providers {
            if provider.id.trimmingCharacters(in: .whitespaces).isEmpty { error("A provider has an empty id.") }
            if !seen.insert(provider.id).inserted { error("Two providers share the id \"\(provider.id)\". Only the first is used; rename the other.") }
            switch provider.kind {
            case .openAICompatible:
                guard let text = provider.baseURL, !text.isEmpty else {
                    error("Provider \"\(provider.id)\" needs a baseURL that starts with https:// (or http:// for a server on this Mac or your Tailscale network, for example http://localhost:11434/v1).")
                    break
                }
                if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                    if let why = LuskoAIEndpoints.baseURLProblem(text, allowTailnetHTTP: true) { error("Provider \"\(provider.id)\": \(why)") }
                } else {
                    error("Provider \"\(provider.id)\" needs a baseURL that starts with https:// (or http:// for a server on this Mac or your Tailscale network, for example http://localhost:11434/v1).")
                }
            case .anthropic, .gemini:
                if let text = provider.baseURL, let why = LuskoAIEndpoints.baseURLProblem(text) { error("Provider \"\(provider.id)\": \(why)") }
            case .claudeCLI, .strike:
                break
            }
            if !provider.isLocal, provider.consentedAt != nil, provider.consentedEndpoint != provider.endpointKey {
                found.append(LuskoConfigProblem(scope: scope, severity: .warning,
                    detail: "Provider \"\(provider.id)\": the destination changed since you agreed to send files to it, so that consent no longer applies. Organizer will ask again before using it."))
            }
            if !provider.isLocal, provider.sendImages, !provider.hasValidConsent {
                found.append(LuskoConfigProblem(scope: scope, severity: .warning,
                    detail: "Provider \"\(provider.id)\": image sending is on but there is no consent for this destination, so no images will be sent."))
            }
            for key in provider.models.keys where !LuskoAIProviderConfig.capabilityKeys.contains(key) {
                error("Provider \"\(provider.id)\" names a model for \"\(key)\". Use text, vision or embed.")
            }
            if let n = provider.maxConcurrent, !(1...8).contains(n) {
                error("Provider \"\(provider.id)\": maxConcurrent must be between 1 and 8, got \(n).")
            }
            if let n = provider.contextTokens, !(2_048...2_000_000).contains(n) {
                error("Provider \"\(provider.id)\": contextTokens must be between 2048 and 2000000, got \(n).")
            }
        }
        for (label, id) in [("textProvider", textProvider), ("visionProvider", visionProvider)] {
            if let id, provider(id: id) == nil { error("\(label) is \"\(id)\", which is not in providers.") }
        }
        if !(256...65_536).contains(privacy.maxTextBytesPerFile) {
            error("privacy.maxTextBytesPerFile must be between 256 and 65536, got \(privacy.maxTextBytesPerFile).")
        }
        if !(128...4_096).contains(privacy.imageMaxSide) { error("privacy.imageMaxSide must be between 128 and 4096, got \(privacy.imageMaxSide).") }
        if !(0.1...1.0).contains(privacy.imageJPEGQuality) { error("privacy.imageJPEGQuality must be between 0.1 and 1.0, got \(privacy.imageJPEGQuality).") }
        if !(1...50).contains(batch.filesPerRequest) { error("batch.filesPerRequest must be between 1 and 50, got \(batch.filesPerRequest).") }
        if !(1...LuskoAIBatch.hardMaxFilesPerRun).contains(batch.maxFilesPerRun) {
            error("batch.maxFilesPerRun must be between 1 and \(LuskoAIBatch.hardMaxFilesPerRun), got \(batch.maxFilesPerRun).")
        }
        if !(5...600).contains(batch.requestTimeout) { error("batch.requestTimeout must be between 5 and 600 seconds, got \(Int(batch.requestTimeout)).") }
        return found
    }
}
