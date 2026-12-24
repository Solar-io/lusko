// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One place for AI models: the `ai` key of config.json (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.1-§3.2, Track A). PURE, TEST-LINKED.
//
// INTERFACE FOR THE UI TRACKS (keep it small; change it only with the plan)
//   Read      LuskoAICentralStore.effective(...) or store.centralAI  -> LuskoAICentralConfig? (nil = section unreadable, every AI tool held)
//             .providers, .defaults, .tools, .provider(id:), .problems()
//   Resolve   LuskoAICentral.gateConfig(tool:toolEnabled:central:privacy:batch:) -> LuskoAIConfig, the exact input the AI gate reads.
//             LuskoAICentralStore.gateConfig(store, tool:...) does the same from the live store (held -> enabled false).
//   Write     Only through LuskoAICentralStore.commit(store) { central in ... } and the mutators here. They hold the consent rules.
//             setProvider / removeProvider / setDefaults / setSelection / recordConsent / revokeConsent.
//
// RULES THE MUTATORS ENFORCE
//   * A stored provider never holds consent. Consent is per tool and per provider (`tools.<tool>.consents`), and a consent is valid only while
//     its `endpoint` equals the provider's current `endpointKey` (the gate's rule, unchanged). Changing a provider's destination drops its consents.
//   * `sendImages` exists only on Filer's consents. `pictures` exists only on Filer's row.
//   * "strike" is the built-in on-device model. It is never stored in `providers`, and any tool may name it.
//   * A row's `text` of nil follows `defaults.text`. The empty string "" means "no model, on purpose" (migration pins it for Clipboard).
//   * Strike's own row defaults to "strike" (on-device), not to `defaults.text` (Q1).

import Foundation

/// A tool that uses a central model. `strike` is Strike's own typing checks (Q1); its row defaults to the on-device model.
enum LuskoAITool: String, CaseIterable, Sendable {
    case filer, clipboardOrganizer, dictation, strike, askAI, meetingNotes
}

/// The `ai` section as read from config.json: usable, or kept verbatim and reported (every AI tool is then held).
enum LuskoAICentralEntry: Equatable, Sendable {
    case config(LuskoAICentralConfig)
    case invalid(raw: LuskoJSONValue, reason: String)

    var config: LuskoAICentralConfig? {
        if case .config(let c) = self { return c }
        return nil
    }
}

extension LuskoAIProviderConfig {
    /// The same provider with every consent field cleared. The central list never stores consent.
    var withoutConsent: LuskoAIProviderConfig {
        var copy = self
        copy.consentedAt = nil
        copy.consentedEndpoint = nil
        copy.sendImages = false
        return copy
    }

    /// The ids whose stored API key must be removed when a provider list changes: a provider that is gone, or whose destination (kind,
    /// address or claude path) changed. A key belongs to the address it was entered for, and the request builder reads it by id alone,
    /// so without this a key for host A would be sent to host B after one new consent.
    static func idsWhoseKeyMustGo(before: [LuskoAIProviderConfig], after: [LuskoAIProviderConfig]) -> [String] {
        var ids: [String] = []
        for old in before where !ids.contains(old.id) {
            let sameDestination = after.first { $0.id == old.id }.map { $0.endpointKey == old.endpointKey } ?? false
            if !sameDestination { ids.append(old.id) }
        }
        return ids
    }
}

/// One provider in the central list. Decoding is strict: a consent key here is a named error (consent lives on the tool).
struct LuskoAICentralProvider: Codable, Equatable, Sendable, Identifiable {
    private(set) var config: LuskoAIProviderConfig

    var id: String { config.id }

    init(_ config: LuskoAIProviderConfig) { self.config = config.withoutConsent }

    private static let allowedKeys: Set<String> = ["id", "kind", "displayName", "baseURL", "claudePath", "models", "maxConcurrent",
                                                  "contextTokens", "reasoningEffort"]

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: Self.allowedKeys, what: "ai provider")
        config = try LuskoAIProviderConfig(from: decoder).withoutConsent
    }

    func encode(to encoder: Encoder) throws { try config.encode(to: encoder) }
}

/// "I agree that this tool may send to this provider." `endpoint` is compared with the provider's CURRENT `endpointKey`, so editing the address voids it.
struct LuskoAICentralConsent: Codable, Equatable, Sendable {
    var provider: String
    var endpoint: String
    var at: Date
    /// Filer only. Sending pictures is a second opt-in on top of text.
    var sendImages: Bool

    init(provider: String, endpoint: String, at: Date, sendImages: Bool = false) {
        self.provider = provider
        self.endpoint = endpoint
        self.at = at
        self.sendImages = sendImages
    }

    private enum CodingKeys: String, CodingKey { case provider, endpoint, at, sendImages }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["provider", "endpoint", "at", "sendImages"], what: "ai consent")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(String.self, forKey: .provider)
        endpoint = try c.decode(String.self, forKey: .endpoint)
        let text = try c.decode(String.self, forKey: .at)
        guard let date = LuskoAIDates.parse(text) else {
            throw LuskoRuleDecoding.fail(decoder, "consent.at must be an ISO-8601 date, got \"\(text)\"")
        }
        at = date
        sendImages = try c.decodeIfPresent(Bool.self, forKey: .sendImages) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        try c.encode(endpoint, forKey: .endpoint)
        try c.encode(LuskoAIDates.format(at), forKey: .at)
        if sendImages { try c.encode(true, forKey: .sendImages) }
    }
}

/// One tool's row: the model it uses (nil follows the default, "" is none) and its agreements.
struct LuskoAICentralToolSettings: Codable, Equatable, Sendable {
    var text: String?
    /// Filer only.
    var pictures: String?
    var consents: [LuskoAICentralConsent] = []

    init(text: String? = nil, pictures: String? = nil, consents: [LuskoAICentralConsent] = []) {
        self.text = text
        self.pictures = pictures
        self.consents = consents
    }

    private enum CodingKeys: String, CodingKey { case text, pictures, consents }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["text", "pictures", "consents"], what: "ai tool")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        pictures = try c.decodeIfPresent(String.self, forKey: .pictures)
        consents = try c.decodeIfPresent([LuskoAICentralConsent].self, forKey: .consents) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(pictures, forKey: .pictures)
        if !consents.isEmpty { try c.encode(consents, forKey: .consents) }
    }

    var isEmpty: Bool { text == nil && pictures == nil && consents.isEmpty }
}

/// The models a tool gets when its row names none.
struct LuskoAICentralDefaults: Codable, Equatable, Sendable {
    var text: String?
    var pictures: String?

    init(text: String? = nil, pictures: String? = nil) {
        self.text = text
        self.pictures = pictures
    }

    private enum CodingKeys: String, CodingKey { case text, pictures }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["text", "pictures"], what: "ai defaults")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        pictures = try c.decodeIfPresent(String.self, forKey: .pictures)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(text, forKey: .text)
        try c.encodeIfPresent(pictures, forKey: .pictures)
    }
}

struct LuskoAICentralConfig: Codable, Equatable, Sendable {
    /// The reserved id of the built-in on-device model.
    static let builtInID = LuskoAIProviderConfig.strikeID
    /// A row's text when the person chose no model on purpose (not "follow the default").
    static let noModel = ""

    private(set) var providers: [LuskoAICentralProvider] = []
    private(set) var defaults = LuskoAICentralDefaults()
    private(set) var tools: [LuskoAITool: LuskoAICentralToolSettings] = [:]
    /// Rows for a tool id this build does not know, kept verbatim (a newer build's tool), never used.
    private(set) var unknownTools: [String: LuskoJSONValue] = [:]

    init() {}

    /// For the migration only (`LuskoAIMigration`): the section as the legacy keys held it. Nothing is recomputed, so a duplicate id stays a
    /// duplicate (the first one is used, as before) and a void agreement stays void. Consent fields are dropped from the providers.
    init(legacyProviders: [LuskoAIProviderConfig], defaults: LuskoAICentralDefaults, tools: [LuskoAITool: LuskoAICentralToolSettings]) {
        self.providers = legacyProviders.map(LuskoAICentralProvider.init)
        self.defaults = defaults
        self.tools = tools.filter { !$0.value.isEmpty }
    }

    private enum CodingKeys: String, CodingKey { case providers, defaults, tools }

    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: ["providers", "defaults", "tools"], what: "ai")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = try c.decodeIfPresent([LuskoAICentralProvider].self, forKey: .providers) ?? []
        defaults = try c.decodeIfPresent(LuskoAICentralDefaults.self, forKey: .defaults) ?? LuskoAICentralDefaults()
        for (key, value) in try c.decodeIfPresent([String: LuskoJSONValue].self, forKey: .tools) ?? [:] {
            if let tool = LuskoAITool(rawValue: key) {
                tools[tool] = try value.decoded(as: LuskoAICentralToolSettings.self)
            } else {
                unknownTools[key] = value
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(providers, forKey: .providers)
        if defaults != LuskoAICentralDefaults() { try c.encode(defaults, forKey: .defaults) }
        var object = unknownTools
        for (tool, settings) in tools where !settings.isEmpty {
            object[tool.rawValue] = try LuskoJSONValue.encoding(settings)
        }
        if !object.isEmpty { try c.encode(object, forKey: .tools) }
    }

    // MARK: Reading

    func provider(id: String) -> LuskoAIProviderConfig? { providers.first { $0.id == id }?.config }

    /// True when a model name is known: the built-in on-device model, or a stored provider.
    func resolves(_ id: String) -> Bool { id == Self.builtInID || providers.contains { $0.id == id } }

    /// Everything wrong with this section. Duplicate and malformed providers are the same checks `organizer.ai` runs.
    func problems(scope: String = "ai") -> [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        func error(_ detail: String) { found.append(LuskoConfigProblem(scope: scope, severity: .error, detail: detail)) }
        func warning(_ detail: String) { found.append(LuskoConfigProblem(scope: scope, severity: .warning, detail: detail)) }

        var probe = LuskoAIConfig()
        probe.providers = providers.map(\.config)
        found.append(contentsOf: probe.problems(scope: scope))
        for stored in providers {
            if stored.id == Self.builtInID { error("\"\(Self.builtInID)\" is the built-in on-device model and cannot be stored in providers.") }
            if stored.config.kind == .strike { error("Provider \"\(stored.id)\" has kind strike, which is built in and cannot be stored.") }
        }
        for (label, id) in [("defaults.text", defaults.text), ("defaults.pictures", defaults.pictures)] {
            if let id, id != Self.noModel, !resolves(id) { error("\(label) is \"\(id)\", which is not in providers.") }
        }
        for tool in LuskoAITool.allCases {
            guard let row = tools[tool] else { continue }
            let label = "tools.\(tool.rawValue)"
            if let id = row.text, id != Self.noModel, !resolves(id) { error("\(label).text is \"\(id)\", which is not in providers.") }
            if row.pictures != nil, tool != .filer { error("\(label) names a picture model. Only Filer can send pictures.") }
            if let id = row.pictures, id != Self.noModel, !resolves(id) { error("\(label).pictures is \"\(id)\", which is not in providers.") }
            var seen = Set<String>()
            for consent in row.consents {
                if !seen.insert(consent.provider).inserted { error("\(label) has two agreements for \"\(consent.provider)\". Keep one.") }
                if consent.sendImages, tool != .filer { error("\(label) agrees to send pictures. Only Filer can send pictures.") }
                guard let current = provider(id: consent.provider) else {
                    warning("\(label): the agreement for \"\(consent.provider)\" is not used, because that provider is not in providers.")
                    continue
                }
                if consent.endpoint != current.endpointKey {
                    warning("\(label): the address of \"\(consent.provider)\" changed since you agreed to send to it, so that agreement no longer applies. Lusko will ask again.")
                }
            }
        }
        for key in unknownTools.keys.sorted() {
            warning("ai.tools has \"\(key)\", which this version does not know. It is kept as written and not used.")
        }
        return found
    }

    // MARK: Writing (the only way to change the section; see the header for the rules)

    /// Adds or replaces a provider. A change of destination (kind, address or claude path) drops that provider's agreements everywhere.
    mutating func setProvider(_ new: LuskoAIProviderConfig) {
        let stored = new.withoutConsent
        if let index = providers.firstIndex(where: { $0.id == stored.id }) {
            if providers[index].config.endpointKey != stored.endpointKey { dropConsents(for: stored.id) }
            providers[index] = LuskoAICentralProvider(stored)
        } else {
            providers.append(LuskoAICentralProvider(stored))
        }
    }

    /// Removes a provider and every agreement made to it. Rows that name it are left as they are, and `problems()` reports them.
    mutating func removeProvider(id: String) {
        providers.removeAll { $0.id == id }
        dropConsents(for: id)
    }

    mutating func setDefaults(text: String?, pictures: String?) {
        defaults = LuskoAICentralDefaults(text: text, pictures: pictures)
    }

    /// Sets a tool's model. nil follows the default, "" is none. Pictures apply to Filer only.
    mutating func setSelection(tool: LuskoAITool, text: String?, pictures: String? = nil) {
        var row = tools[tool] ?? LuskoAICentralToolSettings()
        row.text = text
        row.pictures = tool == .filer ? pictures : nil
        store(row, for: tool)
    }

    /// Records that `tool` may send to `providerID`, bound to that provider's destination now. Replaces an earlier agreement for the same pair.
    /// An unknown provider is a no-op. Pictures are allowed only for Filer.
    mutating func recordConsent(tool: LuskoAITool, providerID: String, sendImages: Bool = false, at date: Date = Date()) {
        guard let current = provider(id: providerID) else { return }
        var row = tools[tool] ?? LuskoAICentralToolSettings()
        row.consents.removeAll { $0.provider == providerID }
        row.consents.append(LuskoAICentralConsent(
            provider: providerID, endpoint: current.endpointKey,
            at: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)),   // stored as whole seconds
            sendImages: tool == .filer && sendImages))
        store(row, for: tool)
    }

    mutating func revokeConsent(tool: LuskoAITool, providerID: String) {
        guard var row = tools[tool] else { return }
        row.consents.removeAll { $0.provider == providerID }
        store(row, for: tool)
    }

    private mutating func dropConsents(for providerID: String) {
        for tool in LuskoAITool.allCases {
            guard var row = tools[tool], row.consents.contains(where: { $0.provider == providerID }) else { continue }
            row.consents.removeAll { $0.provider == providerID }
            store(row, for: tool)
        }
    }

    private mutating func store(_ row: LuskoAICentralToolSettings, for tool: LuskoAITool) {
        tools[tool] = row.isEmpty ? nil : row
    }
}

/// The resolution: how a tool's row, the defaults and the central list become the one `LuskoAIConfig` the gate reads. PURE.
enum LuskoAICentral {
    /// The default model for a tool whose row names none. Strike's row is the on-device model (Q1); every other tool follows `defaults.text`.
    static func defaultText(for tool: LuskoAITool, central: LuskoAICentralConfig) -> String? {
        tool == .strike ? LuskoAICentralConfig.builtInID : central.defaults.text
    }

    /// The gate's input for one tool. `toolEnabled` is the tool's own switch. `privacy` and `batch` are the tool's own limits (Filer's today).
    /// Each provider carries THIS tool's agreement, so one tool's consent cannot open another tool (`hasValidConsent` runs unchanged).
    static func gateConfig(tool: LuskoAITool, toolEnabled: Bool, central: LuskoAICentralConfig,
                           privacy: LuskoAIPrivacy = LuskoAIPrivacy(), batch: LuskoAIBatch = LuskoAIBatch()) -> LuskoAIConfig {
        let row = central.tools[tool]
        var copy = LuskoAIConfig()
        copy.enabled = toolEnabled
        copy.privacy = privacy
        copy.batch = batch
        copy.requiresOwnAgreement = tool == .strike
        let text = row?.text ?? defaultText(for: tool, central: central)
        copy.textProvider = text == LuskoAICentralConfig.noModel ? nil : text
        copy.visionProvider = tool == .filer ? (row?.pictures ?? central.defaults.pictures) : nil
        let agreements = row?.consents ?? []
        copy.providers = central.providers.map { stored in
            var chosen = stored.config
            if let mine = agreements.first(where: { $0.provider == stored.id }) {
                chosen.consentedAt = mine.at
                chosen.consentedEndpoint = mine.endpoint
                chosen.sendImages = tool == .filer && mine.sendImages
            }
            return chosen
        }
        copy.providers.append(.strike)
        return copy
    }
}
