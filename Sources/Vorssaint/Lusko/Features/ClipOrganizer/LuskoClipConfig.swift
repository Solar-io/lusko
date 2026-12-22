// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.1, §8.2). The strict, Codable shape of config.json's `clipboardOrganizer` key, and the one
// pure function that turns it plus Organizer's provider list into the copy of `filer.ai` the AI gate is asked about. PURE, TEST-LINKED.
//
// Decoding is strict, as for `organizer`: an unknown key is a named error and the whole key is kept verbatim (`LuskoClipOrganizerEntry.invalid`),
// so a typo can never be ignored and a newer build's section is never deleted. Providers, models and keys stay in `filer.ai`; this key holds only
// OUR switches and OUR consent. Both switches default off.
//
// This file never names the gate. `Live/LuskoClipAIGateSetup.swift` is the one file that does (a banned-token test enforces it), and it asks the gate
// about the copy built here, which is why the copy is built in a file the test binary links.

import Foundation

/// "I agree to send what I copy to this provider." Separate from Organizer's consent: agreeing to send files you dropped is not agreeing to send what
/// you copy. `endpoint` is compared with the provider's CURRENT `endpointKey`, so editing the address voids it.
struct LuskoClipAIConsent: Codable, Equatable, Sendable {
    var provider: String
    var endpoint: String
    var at: Date

    init(provider: String, endpoint: String, at: Date) {
        self.provider = provider
        self.endpoint = endpoint
        self.at = at
    }

    private enum CodingKeys: String, CodingKey { case provider, endpoint, at }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["provider", "endpoint", "at"], what: "clipboardOrganizer.ai.consent")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(String.self, forKey: .provider)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        let text = try c.decode(String.self, forKey: .at)
        guard let date = LuskoAIDates.parse(text) else {
            throw LuskoRuleDecoding.fail(decoder, "consent.at must be an ISO-8601 date, got \"\(text)\"")
        }
        at = date
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(LuskoAIDates.format(at), forKey: .at)
    }
}

struct LuskoClipAIConfig: Codable, Equatable, Sendable {
    static let maxCharsRange = 100...10_000
    static let dailyCapRange = 1...5_000

    /// Switch one: may anything be sent at all. Off by default.
    var enabled = false
    /// An id from `filer.ai.providers`.
    var provider: String?
    var consent: LuskoClipAIConsent?
    /// Switch two: file a confident proposal without asking. Off by default, and a separate opt-in from the first.
    var autoFile = false
    /// Run 60 seconds after the last copy instead of only when asked (§8.5). Off by default, and nothing without `enabled`.
    var background = false
    var minConfidence = 0.8
    var maxCharsPerItem = 2_000
    var dailyItemCap = 200
    /// Bundle ids whose copies are never sent.
    var excludedApps: [String] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, provider, consent, autoFile, background, minConfidence, maxCharsPerItem, dailyItemCap, excludedApps
    }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(
            decoder, allowed: ["enabled", "provider", "consent", "autoFile", "background", "minConfidence", "maxCharsPerItem", "dailyItemCap", "excludedApps"],
            what: "clipboardOrganizer.ai")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        consent = try c.decodeIfPresent(LuskoClipAIConsent.self, forKey: .consent)
        autoFile = try c.decodeIfPresent(Bool.self, forKey: .autoFile) ?? false
        background = try c.decodeIfPresent(Bool.self, forKey: .background) ?? false
        minConfidence = try c.decodeIfPresent(Double.self, forKey: .minConfidence) ?? 0.8
        maxCharsPerItem = try c.decodeIfPresent(Int.self, forKey: .maxCharsPerItem) ?? 2_000
        dailyItemCap = try c.decodeIfPresent(Int.self, forKey: .dailyItemCap) ?? 200
        excludedApps = try c.decodeIfPresent([String].self, forKey: .excludedApps) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(provider, forKey: .provider)
        try c.encode(consent, forKey: .consent)
        try c.encode(autoFile, forKey: .autoFile)
        try c.encode(background, forKey: .background)
        try c.encode(minConfidence, forKey: .minConfidence)
        try c.encode(maxCharsPerItem, forKey: .maxCharsPerItem)
        try c.encode(dailyItemCap, forKey: .dailyItemCap)
        try c.encode(excludedApps, forKey: .excludedApps)
    }

    /// Records the person's agreement to send copies to `provider`, bound to where that provider points right now.
    mutating func recordConsent(for provider: LuskoAIProviderConfig, at date: Date = Date()) {
        consent = LuskoClipAIConsent(provider: provider.id, endpoint: provider.endpointKey, at: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)))
    }

    mutating func revokeConsent() { consent = nil }

    /// `ai.enabled` and the person chose background (§8.5).
    var runsInBackground: Bool { enabled && background }

    /// Structural problems. `providers` is Organizer's list (nil when Organizer's key is absent or unreadable).
    func problems(providers: [LuskoAIProviderConfig]?, scope: String = "clipboardOrganizer.ai") -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        func error(_ detail: String) { found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: detail)) }
        func warning(_ detail: String) { found.append(LuskoConfigProblem(scope: scope, severity: .warning, detail: detail)) }
        if !(0.0...1.0).contains(minConfidence) { error("minConfidence must be between 0 and 1, got \(minConfidence).") }
        if !Self.maxCharsRange.contains(maxCharsPerItem) {
            error("maxCharsPerItem must be between \(Self.maxCharsRange.lowerBound) and \(Self.maxCharsRange.upperBound), got \(maxCharsPerItem).")
        }
        if !Self.dailyCapRange.contains(dailyItemCap) {
            error("dailyItemCap must be between \(Self.dailyCapRange.lowerBound) and \(Self.dailyCapRange.upperBound), got \(dailyItemCap).")
        }
        if enabled, provider == nil { warning("AI is on but no provider is chosen, so nothing will be sent. Pick one among the providers in Organizer's settings.") }
        if let provider, provider != LuskoAIProviderConfig.strikeID, let providers, !providers.contains(where: { $0.id == provider }) {
            warning("The provider \"\(provider)\" is not among Organizer's providers, so nothing will be sent.")
        }
        if let provider, let consent, let match = providers?.first(where: { $0.id == provider }), !match.isLocal {
            if consent.provider != provider || consent.endpoint != match.endpointKey {
                warning("The provider's address changed since you agreed to send what you copy to it, so that agreement no longer applies. The Organizer will ask again before sending.")
            }
        }
        if autoFile, !enabled { warning("Automatic filing is on but AI is off, so nothing will be filed.") }
        if background, !enabled { warning("Background runs are on but AI is off, so nothing will run.") }
        return found
    }

    /// The copy of `filer.ai` that the AI gate is asked about (§8.2). It is the whole of what makes this feature's AI separate from Organizer's:
    ///   * `enabled` is OUR switch; Organizer's own switch is neither required nor consulted;
    ///   * the text provider is OUR choice, and no vision provider is set, so pictures are never requested;
    ///   * the chosen provider's consent fields are replaced by OURS (nil when we have none or ours is for another provider), so consent given to
    ///     Organizer cannot open this, and the gate's own `endpointKey` comparison voids ours when the address is edited;
    ///   * no provider may send images.
    ///   * Strike's model is the one provider that is not in Organizer's list: when it is chosen it is added to the copy (a local provider, so no consent).
    func gateConfig(base: LuskoAIConfig) -> LuskoAIConfig {
        var copy = base
        copy.enabled = enabled
        copy.textProvider = provider
        copy.visionProvider = nil
        copy.providers = base.providers.map { original in
            var chosen = original
            chosen.sendImages = false
            let mine = consent.flatMap { $0.provider == original.id ? $0 : nil }
            chosen.consentedAt = mine?.at
            chosen.consentedEndpoint = mine?.endpoint
            return chosen
        }
        if provider == LuskoAIProviderConfig.strikeID, !copy.providers.contains(where: { $0.id == LuskoAIProviderConfig.strikeID }) {
            copy.providers.append(.strike)
        }
        return copy
    }

    /// What the AI gate reads for this feature since the models moved to Lusko settings (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.2, Track C2): the model and
    /// THIS feature's agreement come from the central `ai` section, the switch is ours, and privacy and batch size are the limits Filer's `filer.ai` holds (`limits`, today's `sharedAI`). A
    /// section that cannot be read gives a closed gate. `gateConfig(base:)` above reads the frozen legacy keys and is kept only for the migration's tests.
    func centralGate(from store: LuskoConfigStore, limits: LuskoAIConfig) -> LuskoAIConfig {
        LuskoAICentralStore.gateConfig(store, tool: .clipboardOrganizer, toolEnabled: enabled, privacy: limits.privacy, batch: limits.batch)
    }

    /// The gate for this feature from the store exactly as it stands now: our switch, our model and our agreement are all read again.
    static func liveGate(from store: LuskoConfigStore) -> LuskoAIConfig {
        (store.document.clipboardOrganizer?.ai ?? LuskoClipAIConfig()).centralGate(from: store, limits: store.document.sharedAI)
    }

    /// Every provider the picker offers: Organizer's own, then Strike's model as the one built-in choice. A provider of Organizer's with the same id wins.
    static func choices(from stored: [LuskoAIProviderConfig]) -> [LuskoAIProviderConfig] {
        stored.contains { $0.id == LuskoAIProviderConfig.strikeID } ? stored : stored + [.strike]
    }
}

/// The whole `clipboardOrganizer` key. Only `ai` exists today; a strict decode keeps the door shut on keys nobody has designed.
struct LuskoClipOrganizerConfig: Codable, Equatable, Sendable {
    var ai = LuskoClipAIConfig()

    init() {}

    private enum CodingKeys: String, CodingKey { case ai }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["ai"], what: "clipboardOrganizer")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ai = try c.decodeIfPresent(LuskoClipAIConfig.self, forKey: .ai) ?? LuskoClipAIConfig()
    }

    func problems(providers: [LuskoAIProviderConfig]?) -> [LuskoConfigProblem] { ai.problems(providers: providers) }
}

/// One `clipboardOrganizer` value as read from config.json: usable, or kept verbatim and reported.
enum LuskoClipOrganizerEntry: Equatable, Sendable {
    case config(LuskoClipOrganizerConfig)
    case invalid(raw: LuskoJSONValue, reason: String)

    var config: LuskoClipOrganizerConfig? {
        if case .config(let c) = self { return c }
        return nil
    }
}
