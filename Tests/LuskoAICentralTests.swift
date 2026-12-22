// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Central AI models, Track A (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §4, A1-A9). Runs inside `--test-suite=lusko-ai-client`. No network: the gate is
// asked with an in-memory key store and nothing is sent. Expected values are hard-coded. The gate-parity answers were recorded by running the
// LEGACY path (the per-tool `filer.ai` and `clipboardOrganizer.ai` gates, before this change) and are compared with the central path.

import Foundation

enum LuskoAICentralTests {
    static func run(_ suite: TestSuite) {
        LuskoAICentralMigrationTests.run(suite)
        LuskoAICentralParityTests.run(suite)
        LuskoAICentralConsentTests.run(suite)
        LuskoAICentralStrictnessTests.run(suite)
        LuskoAICentralStoreTests.run(suite)
        LuskoAICentralKeyTests.run(suite)
        LuskoAIProviderEditorTests.run(suite)
    }
}

/// Fixtures and helpers shared by the Track A tests.
enum LuskoAICentralFixtures {
    /// The hosted OpenAI-compatible base address and its consent destination, both taken from the app's own constants.
    static let openAIBase = LuskoAIEndpoints.openAI
    static let openAIEndpoint = LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAIEndpoints.openAI).endpointKey

    /// Filer: Ollama on this Mac (text), OpenAI with consent and pictures (vision), and Claude Code. Clipboard: Strike, with one consent to OpenAI.
    static var legacy: String { """
    {
      "schemaVersion": 1,
      "filer": { "ai": {
        "enabled": true, "textProvider": "ollama", "visionProvider": "openai",
        "providers": [
          { "id": "ollama", "kind": "openAICompatible", "displayName": "Ollama", "baseURL": "http://localhost:11434/v1",
            "models": { "text": "llama3.1:8b", "vision": "llava:7b" }, "maxConcurrent": 1, "contextTokens": 32768 },
          { "id": "openai", "kind": "openAICompatible", "displayName": "OpenAI", "baseURL": "\(openAIBase)",
            "models": { "text": "gpt-4.1-mini", "vision": "gpt-4.1-mini" }, "consentedAt": "2026-11-02T10:00:00Z",
            "consentedEndpoint": "\(openAIEndpoint)", "sendImages": true },
          { "id": "claude", "kind": "claudeCLI", "displayName": "Claude Code", "models": { "text": "sonnet" } }
        ] } },
      "clipboardOrganizer": { "ai": { "enabled": true, "provider": "strike",
        "consent": { "provider": "openai", "endpoint": "\(openAIEndpoint)", "at": "2026-11-03T09:00:00Z" } } }
    }
    """ }

    /// What `legacy` must migrate to (Dictation pinned on, as Dictation's clean-up was on).
    static var expectedAI: String { """
    {
      "providers": [
        { "id": "ollama", "kind": "openAICompatible", "displayName": "Ollama", "baseURL": "http://localhost:11434/v1",
          "models": { "text": "llama3.1:8b", "vision": "llava:7b" }, "maxConcurrent": 1, "contextTokens": 32768 },
        { "id": "openai", "kind": "openAICompatible", "displayName": "OpenAI", "baseURL": "\(openAIBase)",
          "models": { "text": "gpt-4.1-mini", "vision": "gpt-4.1-mini" } },
        { "id": "claude", "kind": "claudeCLI", "displayName": "Claude Code", "models": { "text": "sonnet" } }
      ],
      "defaults": { "text": "ollama", "pictures": "openai" },
      "tools": {
        "clipboardOrganizer": { "text": "strike",
          "consents": [ { "provider": "openai", "endpoint": "\(openAIEndpoint)", "at": "2026-11-03T09:00:00Z" } ] },
        "dictation": { "text": "strike" },
        "filer": { "consents": [ { "provider": "openai", "endpoint": "\(openAIEndpoint)", "at": "2026-11-02T10:00:00Z", "sendImages": true } ] }
      }
    }
    """ }

    /// Filer switched off. Its OpenAI agreement is Filer's only. Clipboard names OpenAI without an agreement of its own.
    static var switchedOff: String { """
    {
      "filer": { "ai": { "enabled": false, "textProvider": "openai",
        "providers": [ { "id": "openai", "kind": "openAICompatible", "baseURL": "\(openAIBase)",
          "consentedAt": "2026-11-02T10:00:00Z", "consentedEndpoint": "\(openAIEndpoint)" } ] } },
      "clipboardOrganizer": { "ai": { "enabled": true, "provider": "openai" } }
    }
    """ }

    /// Filer on Ollama only. Clipboard is switched on with no provider chosen, so it must stay without a model.
    static let noClipboardProvider = """
    {
      "filer": { "ai": { "enabled": true, "textProvider": "ollama",
        "providers": [ { "id": "ollama", "kind": "openAICompatible", "baseURL": "http://localhost:11434/v1", "models": { "text": "llama3.1:8b" } } ] } },
      "clipboardOrganizer": { "ai": { "enabled": true } }
    }
    """

    static func json(_ text: String) -> LuskoJSONValue {
        (try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8))) ?? .null
    }

    static func document(_ text: String) -> LuskoConfigDocument? {
        try? LuskoConfigDocument(serialized: Data(text.utf8))
    }

    static func encoded<T: Encodable>(_ value: T) -> LuskoJSONValue {
        (try? LuskoJSONValue.encoding(value)) ?? .null
    }

    static func keysForOpenAI() -> LuskoInMemoryAIKeyStore {
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write("test-key-openai", providerID: "openai")
        return keys
    }

    /// The gate's answer as a short string: allowed (provider id, kind, model, images) or blocked and why.
    static func answer(_ config: LuskoAIConfig, _ capability: LuskoAICapability, keys: LuskoAIKeyStoring) -> String {
        switch LuskoAIGate(keys: keys).provider(config: config, capability: capability) {
        case .success(let provider):
            let info = provider.info
            let chosen = config.provider(id: capability == .vision ? config.visionProvider : config.textProvider)
            return "allowed|\(info.id)|\(info.kind.rawValue)|\(info.models[capability] ?? "-")|images=\(chosen?.mayReceiveImages == true)"
        case .failure(let error):
            return "blocked|" + describe(error)
        }
    }

    private static func describe(_ error: LuskoAIError) -> String {
        switch error {
        case .notEnabled: return "notEnabled"
        case .policyBlocked(let why): return "policyBlocked|\(why)"
        case .missingKey(let provider): return "missingKey|\(provider)"
        case .unsupported(let why): return "unsupported|\(why)"
        default: return "other|\(error)"
        }
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-ai-central-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

// MARK: - A1, A3, A4, A5: the migration itself

enum LuskoAICentralMigrationTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.A1_migratesFixtureToExpectedAI") { a1(suite) }
        suite.run("AICentral.A3_migrationIsIdempotent") { a3(suite) }
        suite.run("AICentral.A4_legacyKeysKeptAndSchemaUnchanged") { a4(suite) }
        suite.run("AICentral.A5_unreadableFilerWritesNothing") { a5(suite) }
        suite.run("AICentral.A5_legacyOrganizerProvidersCarried") { organizerCarried(suite) }
        suite.run("AICentral.freshInstallWritesNoAISection") { freshInstall(suite) }
    }

    private static func a1(_ suite: TestSuite) {
        let n = "AICentral.A1"
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy) else { return suite.expect(false, "\(n): fixture decodes") }
        let migrated = LuskoAIMigration.centralize(doc, dictationCleanupOn: true)
        suite.expect(migrated.aiEntry?.config != nil, "\(n): the ai section is written")
        let produced = LuskoAICentralFixtures.encoded(migrated.aiEntry?.config ?? LuskoAICentralConfig())
        let expected = LuskoAICentralFixtures.json(LuskoAICentralFixtures.expectedAI)
        suite.expect(produced == expected, "\(n): the migrated ai section differs from the expected JSON: \(produced)")
        suite.expect(!migrated.problems.contains { $0.severity == .error }, "\(n): the migrated document has no error problems")
    }

    private static func a3(_ suite: TestSuite) {
        let n = "AICentral.A3"
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy) else { return suite.expect(false, "\(n): fixture decodes") }
        let once = LuskoAIMigration.centralize(doc, dictationCleanupOn: true)
        guard let onceBytes = try? once.serialized(), let reloaded = try? LuskoConfigDocument(serialized: onceBytes) else {
            return suite.expect(false, "\(n): the output serializes and reloads")
        }
        let again = LuskoAIMigration.centralize(reloaded, dictationCleanupOn: true)
        suite.expect((try? again.serialized()) == onceBytes, "\(n): running the migration on its own output changes no byte")
        suite.expect(LuskoAIMigration.centralize(once, dictationCleanupOn: false).aiEntry == once.aiEntry,
                     "\(n): an existing ai section is never rebuilt from the legacy keys")
    }

    private static func a4(_ suite: TestSuite) {
        let n = "AICentral.A4"
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy),
              let out = try? LuskoJSONValue.encoding(LuskoAIMigration.centralize(doc, dictationCleanupOn: true).document) else {
            return suite.expect(false, "\(n): the migrated document encodes")
        }
        let input = LuskoAICentralFixtures.json(LuskoAICentralFixtures.legacy)
        let inputFiler = input.objectValue?["filer"]?.objectValue?["ai"]?.objectValue ?? [:]
        let outputFiler = out.objectValue?["filer"]?.objectValue?["ai"]?.objectValue ?? [:]
        for key in ["providers", "textProvider", "visionProvider"] {
            suite.expect(inputFiler[key] != nil && inputFiler[key] == outputFiler[key], "\(n): filer.ai.\(key) is identical to the input")
        }
        let inputClip = input.objectValue?["clipboardOrganizer"]?.objectValue?["ai"]?.objectValue ?? [:]
        let outputClip = out.objectValue?["clipboardOrganizer"]?.objectValue?["ai"]?.objectValue ?? [:]
        for key in ["provider", "consent"] {
            suite.expect(inputClip[key] != nil && inputClip[key] == outputClip[key], "\(n): clipboardOrganizer.ai.\(key) is identical to the input")
        }
        let allowedFiler: Set<String> = ["enabled", "textProvider", "visionProvider", "providers", "privacy", "batch"]
        let allowedClip: Set<String> = ["enabled", "provider", "consent", "autoFile", "background", "minConfidence", "maxCharsPerItem", "dailyItemCap", "excludedApps"]
        suite.expect(Set(outputFiler.keys).isSubset(of: allowedFiler), "\(n): filer.ai keys are within the allowed set: \(outputFiler.keys.sorted())")
        suite.expect(Set(outputClip.keys).isSubset(of: allowedClip), "\(n): clipboardOrganizer.ai keys are within the allowed set: \(outputClip.keys.sorted())")
        suite.expect(out.objectValue?["schemaVersion"] == .int(1), "\(n): schemaVersion is still 1")
    }

    private static func a5(_ suite: TestSuite) {
        let n = "AICentral.A5"
        guard let doc = LuskoAICentralFixtures.document("{ \"schemaVersion\": 1, \"filer\": \"not an object\", \"webApps\": [] }") else {
            return suite.expect(false, "\(n): the document loads with an unreadable filer")
        }
        guard case .invalid? = doc.filerEntry else { return suite.expect(false, "\(n): filer is unreadable") }
        let migrated = LuskoAIMigration.centralize(doc, dictationCleanupOn: true)
        suite.expect(migrated.aiEntry == nil, "\(n): no ai key is written while filer is unreadable")
        suite.expect(migrated.problems.contains { $0.scope == "ai" && $0.severity == .warning }, "\(n): the wait is named in the problems")
        suite.expect(migrated.problems.contains { $0.scope == "filer" && $0.severity == .error }, "\(n): the unreadable filer is still reported")
        // The read-only view still gives Dictation its on-device model, as it has today, and invents no Filer provider.
        let view = LuskoAICentralStore.effective(migrated, dictationCleanupOn: true)
        suite.expect(view?.tools[.dictation]?.text == "strike", "\(n): Dictation keeps the on-device model while Filer is unreadable")
        suite.expect(view?.providers.isEmpty == true, "\(n): no Filer provider is invented from an unreadable section")
    }

    private static func organizerCarried(_ suite: TestSuite) {
        let n = "AICentral.A5b"
        let text = """
        { "organizer": { "ai": { "enabled": true, "textProvider": "ollama",
          "providers": [ { "id": "ollama", "kind": "openAICompatible", "baseURL": "http://localhost:11434/v1", "models": { "text": "llama3.1:8b" } } ] } } }
        """
        guard let doc = LuskoAICentralFixtures.document(text) else { return suite.expect(false, "\(n): fixture decodes") }
        let central = LuskoAIMigration.centralize(doc, dictationCleanupOn: false).aiEntry?.config
        suite.expect(central?.providers.map(\.id) == ["ollama"], "\(n): the legacy organizer providers are carried, got \(String(describing: central?.providers.map(\.id)))")
        suite.expect(central?.defaults.text == "ollama", "\(n): the legacy text choice becomes the default")
    }

    private static func freshInstall(_ suite: TestSuite) {
        let n = "AICentral.freshInstall"
        guard let doc = LuskoAICentralFixtures.document("{ \"schemaVersion\": 1 }") else { return suite.expect(false, "\(n): fixture decodes") }
        let migrated = LuskoAIMigration.centralize(doc, dictationCleanupOn: false)
        suite.expect(migrated.aiEntry == nil, "\(n): no sources, so no ai key")
        suite.expect(migrated.document.objectValue?["ai"] == nil, "\(n): the written document has no ai key")
    }
}

// MARK: - A2: gate parity (the answers were recorded from the legacy path)

enum LuskoAICentralParityTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.A2_gateParity_fixture") {
            parity(suite, name: "fixture", text: LuskoAICentralFixtures.legacy, dictationOn: true, keys: LuskoAICentralFixtures.keysForOpenAI(), expected: [
                "allowed|ollama|openAICompatible|llama3.1:8b|images=true",
                "allowed|openai|openAICompatible|gpt-4.1-mini|images=true",
                "allowed|strike|strike|strike|images=true",
                "allowed|strike|strike|strike|images=true",
            ])
        }
        suite.run("AICentral.A2_gateParity_switchedOff") {
            parity(suite, name: "switchedOff", text: LuskoAICentralFixtures.switchedOff, dictationOn: true, keys: LuskoAICentralFixtures.keysForOpenAI(), expected: [
                "blocked|notEnabled",
                "blocked|notEnabled",
                "blocked|policyBlocked|You have not agreed to send files to \"openai\" yet.",
                "allowed|strike|strike|strike|images=true",
            ])
        }
        suite.run("AICentral.A2_gateParity_noClipboardProvider") {
            parity(suite, name: "noClipboardProvider", text: LuskoAICentralFixtures.noClipboardProvider, dictationOn: false, keys: LuskoInMemoryAIKeyStore(), expected: [
                "allowed|ollama|openAICompatible|llama3.1:8b|images=true",
                "blocked|unsupported|No provider is chosen for vision. Pick one in the provider settings.",
                "blocked|unsupported|No provider is chosen for text. Pick one in the provider settings.",
                "blocked|notEnabled",
            ])
        }
    }

    /// Asks the same four questions through the legacy path and through the central path, and checks both against the recorded answers.
    /// A "?" means the answer is not yet recorded: the check then requires legacy == central, and the failure text shows both.
    private static func parity(_ suite: TestSuite, name: String, text: String, dictationOn: Bool, keys: LuskoAIKeyStoring, expected: [String]) {
        let n = "AICentral.A2[\(name)]"
        guard let doc = LuskoAICentralFixtures.document(text) else { return suite.expect(false, "\(n): fixture decodes") }
        let migrated = LuskoAIMigration.centralize(doc, dictationCleanupOn: dictationOn)
        guard let central = LuskoAICentralStore.effective(migrated, dictationCleanupOn: dictationOn) else {
            return suite.expect(false, "\(n): the central section is readable")
        }

        // Legacy path: what Filer, Clipboard and Dictation asked the gate before this change.
        let filerLegacy = doc.filerWithLegacyProviders?.ai ?? LuskoAIConfig()
        let clipLegacy = (doc.clipboardOrganizer?.ai ?? LuskoClipAIConfig()).gateConfig(base: doc.sharedAI)
        var dictationLegacy = LuskoAIConfig()
        dictationLegacy.enabled = dictationOn
        dictationLegacy.textProvider = LuskoAIProviderConfig.strikeID
        dictationLegacy.providers = [.strike]
        let legacy = [
            LuskoAICentralFixtures.answer(filerLegacy, .text, keys: keys),
            LuskoAICentralFixtures.answer(filerLegacy, .vision, keys: keys),
            LuskoAICentralFixtures.answer(clipLegacy, .text, keys: keys),
            LuskoAICentralFixtures.answer(dictationLegacy, .text, keys: keys),
        ]

        // Central path: the same tools through the one resolution function.
        let filerCentral = LuskoAICentral.gateConfig(tool: .filer, toolEnabled: filerLegacy.enabled, central: central,
                                                     privacy: filerLegacy.privacy, batch: filerLegacy.batch)
        let clipCentral = LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: doc.clipboardOrganizer?.ai.enabled ?? false,
                                                    central: central, privacy: filerLegacy.privacy, batch: filerLegacy.batch)
        let dictationCentral = LuskoAICentral.gateConfig(tool: .dictation, toolEnabled: dictationOn, central: central)
        let answers = [
            LuskoAICentralFixtures.answer(filerCentral, .text, keys: keys),
            LuskoAICentralFixtures.answer(filerCentral, .vision, keys: keys),
            LuskoAICentralFixtures.answer(clipCentral, .text, keys: keys),
            LuskoAICentralFixtures.answer(dictationCentral, .text, keys: keys),
        ]

        for (index, want) in expected.enumerated() {
            suite.expect(legacy[index] == want, "\(n)[\(index)]: legacy answer is \(legacy[index]), recorded \(want)")
            suite.expect(answers[index] == want, "\(n)[\(index)]: central answer is \(answers[index]), recorded \(want)")
        }
    }
}

// MARK: - A8: consent cannot leak (each check names the protection it breaks)

enum LuskoAICentralConsentTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.A8_clipboardOnDefaultNeedsItsOwnConsent") { clipboardDefault(suite) }
        suite.run("AICentral.A8_editingAddressVoidsEveryToolsConsent") { addressEdit(suite) }
        suite.run("AICentral.A8_staleAddressInFileIsRefused") { staleAddress(suite) }
        suite.run("AICentral.A8_filerConsentNeverOpensClipboardOrDictation") { crossTool(suite) }
        suite.run("AICentral.A8_sendImagesOnlyOnFiler") { images(suite) }
    }

    private static func gate(_ central: LuskoAICentralConfig, _ tool: LuskoAITool, keys: LuskoAIKeyStoring) -> String {
        LuskoAICentralFixtures.answer(LuskoAICentral.gateConfig(tool: tool, toolEnabled: true, central: central), .text, keys: keys)
    }

    private static let when = Date(timeIntervalSince1970: 1_790_000_000)

    private static func clipboardDefault(_ suite: TestSuite) {
        let n = "AICentral.A8.default"
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAIEndpoints.openAI, models: ["text": "m"]))
        central.setProvider(LuskoAIProviderConfig(id: "claude", kind: .claudeCLI, models: ["text": "sonnet"]))
        central.setDefaults(text: "openai", pictures: nil)
        central.recordConsent(tool: .clipboardOrganizer, providerID: "openai", at: when)
        suite.expect(gate(central, .clipboardOrganizer, keys: keys).hasPrefix("allowed|openai"), "\(n): Clipboard on Default uses the consented default")
        central.setDefaults(text: "claude", pictures: nil)
        suite.expect(gate(central, .clipboardOrganizer, keys: keys).hasPrefix("blocked|policyBlocked"),
                     "\(n): changing the default to an unconsented remote model blocks Clipboard")
    }

    private static func addressEdit(_ suite: TestSuite) {
        let n = "AICentral.A8.address"
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy),
              var central = LuskoAIMigration.centralize(doc, dictationCleanupOn: true).aiEntry?.config else {
            return suite.expect(false, "\(n): the migrated section is readable")
        }
        central.setSelection(tool: .filer, text: "openai")
        suite.expect(gate(central, .filer, keys: keys).hasPrefix("allowed|openai"), "\(n): before the edit the agreement works")
        guard var openai = central.provider(id: "openai") else { return suite.expect(false, "\(n): openai is stored") }
        openai.setBaseURL("https://api.example.com/v1")
        central.setProvider(openai)
        suite.expect(central.tools[.filer]?.consents.isEmpty == true, "\(n): Filer's agreement to OpenAI is dropped by the address edit")
        suite.expect(central.tools[.clipboardOrganizer]?.consents.isEmpty == true, "\(n): Clipboard's agreement to OpenAI is dropped too")
        central.setSelection(tool: .filer, text: "openai")
        suite.expect(gate(central, .filer, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): with no agreement left, Filer is blocked")
    }

    /// An agreement made for one address, kept in the file while the provider now points elsewhere (an older build edited the address).
    private static func staleAddress(_ suite: TestSuite) {
        let n = "AICentral.A8.stale"
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        let text = """
        { "providers": [ { "id": "openai", "kind": "openAICompatible", "baseURL": "https://api.example.com/v1", "models": { "text": "m" } } ],
          "tools": { "filer": { "text": "openai", "consents": [ { "provider": "openai", "endpoint": "\(LuskoAICentralFixtures.openAIEndpoint)", "at": "2026-11-02T10:00:00Z" } ] } } }
        """
        guard let central = try? JSONDecoder().decode(LuskoAICentralConfig.self, from: Data(text.utf8)) else {
            return suite.expect(false, "\(n): the section decodes")
        }
        suite.expect(gate(central, .filer, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): the gate refuses an agreement for another address")
        suite.expect(central.problems().contains { $0.severity == .warning && $0.detail.contains("changed") }, "\(n): the problems say the address changed")
    }

    private static func crossTool(_ suite: TestSuite) {
        let n = "AICentral.A8.cross"
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAIEndpoints.openAI, models: ["text": "m"]))
        central.recordConsent(tool: .filer, providerID: "openai", at: when)
        central.setSelection(tool: .filer, text: "openai")
        central.setSelection(tool: .clipboardOrganizer, text: "openai")
        central.setSelection(tool: .dictation, text: "openai")
        suite.expect(gate(central, .filer, keys: keys).hasPrefix("allowed|openai"), "\(n): Filer's own agreement works")
        suite.expect(gate(central, .clipboardOrganizer, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): Filer's agreement does not open Clipboard")
        suite.expect(gate(central, .dictation, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): Filer's agreement does not open Dictation")
        central.recordConsent(tool: .clipboardOrganizer, providerID: "openai", at: when)
        suite.expect(gate(central, .clipboardOrganizer, keys: keys).hasPrefix("allowed|openai"), "\(n): Clipboard's own agreement opens Clipboard")
        suite.expect(gate(central, .dictation, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): and still not Dictation")
        central.revokeConsent(tool: .filer, providerID: "openai")
        suite.expect(gate(central, .filer, keys: keys).hasPrefix("blocked|policyBlocked"), "\(n): revoking Filer's agreement blocks Filer")
        suite.expect(gate(central, .clipboardOrganizer, keys: keys).hasPrefix("allowed|openai"), "\(n): and leaves Clipboard's agreement working")
    }

    private static func images(_ suite: TestSuite) {
        let n = "AICentral.A8.images"
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAIEndpoints.openAI, models: ["text": "m"]))
        central.recordConsent(tool: .clipboardOrganizer, providerID: "openai", sendImages: true, at: when)
        let clip = LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: true, central: central)
        suite.expect(clip.provider(id: "openai")?.mayReceiveImages == false, "\(n): Clipboard never sends pictures, even if asked")
        central.recordConsent(tool: .filer, providerID: "openai", sendImages: true, at: when)
        let filer = LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: central)
        suite.expect(filer.provider(id: "openai")?.mayReceiveImages == true, "\(n): Filer's own picture opt-in is honoured")
        // A picture flag written by hand on Clipboard (decoded, not through the mutator) is a named error and is never carried to the gate.
        let text = """
        { "providers": [ { "id": "openai", "kind": "openAICompatible", "baseURL": "\(LuskoAICentralFixtures.openAIBase)", "models": { "text": "m" } } ],
          "tools": { "clipboardOrganizer": { "consents": [ { "provider": "openai", "endpoint": "\(LuskoAICentralFixtures.openAIEndpoint)",
            "at": "2026-11-03T09:00:00Z", "sendImages": true } ] } } }
        """
        guard let decoded = try? JSONDecoder().decode(LuskoAICentralConfig.self, from: Data(text.utf8)) else {
            return suite.expect(false, "\(n): the hand-written section decodes")
        }
        suite.expect(decoded.problems().contains { $0.severity == .error && $0.detail.contains("pictures") }, "\(n): a Clipboard picture agreement is a named error")
        let resolved = LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: true, central: decoded)
        suite.expect(resolved.provider(id: "openai")?.sendImages == false, "\(n): the resolution never carries a picture flag to Clipboard")
    }
}

// MARK: - A7: strictness, and the resolution and round-trip contracts

enum LuskoAICentralStrictnessTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.A7_consentOnProviderIsNamedError") { consentOnProvider(suite) }
        suite.run("AICentral.A7_unknownKeyUnderAIHoldsEveryTool") { unknownKey(suite) }
        suite.run("AICentral.A7_unknownToolIsKeptWithWarning") { unknownTool(suite) }
        suite.run("AICentral.resolution_strikeDefaultsOnDeviceAndNoneStaysNone") { resolution(suite) }
        suite.run("AICentral.roundTrip_noneAndRemovalSurvive") { roundTrip(suite) }
    }

    private static func consentOnProvider(_ suite: TestSuite) {
        let n = "AICentral.A7.consent"
        guard let doc = LuskoAICentralFixtures.document("""
        { "schemaVersion": 1, "ai": { "providers": [ { "id": "ollama", "kind": "openAICompatible", "baseURL": "http://localhost:11434/v1",
          "consentedAt": "2026-11-02T10:00:00Z" } ] } }
        """) else { return suite.expect(false, "\(n): fixture decodes") }
        guard case .invalid(_, let reason)? = doc.aiEntry else { return suite.expect(false, "\(n): ai with a consent on a provider is refused") }
        suite.expect(reason.contains("consentedAt"), "\(n): the reason names the key: \(reason)")
    }

    private static func unknownKey(_ suite: TestSuite) {
        let n = "AICentral.A7.unknownKey"
        guard let doc = LuskoAICentralFixtures.document("{ \"ai\": { \"providers\": [], \"surprise\": 1 } }") else { return suite.expect(false, "\(n): fixture decodes") }
        guard case .invalid(_, let reason)? = doc.aiEntry else { return suite.expect(false, "\(n): an unknown key under ai is refused") }
        suite.expect(reason.contains("surprise"), "\(n): the reason names the key: \(reason)")
        suite.expect(doc.centralAIProblems.contains { $0.severity == .error && $0.scope == "ai" }, "\(n): it is reported as an error")
        let store = LuskoConfigStore(inMemory: doc)
        let held = LuskoAICentralStore.gateConfig(store, tool: .filer, toolEnabled: true)
        suite.expect(held.enabled == false && held.textProvider == nil, "\(n): every AI tool is held while ai is unreadable")
        suite.expect(LuskoAICentralStore.gateConfig(store, tool: .strike, toolEnabled: true).enabled == false, "\(n): Strike is held too")
        suite.expect(LuskoAICentralStore.commit(store, keys: LuskoInMemoryAIKeyStore()) { _ in } == .heldInvalidSection, "\(n): a commit refuses to overwrite the unreadable section")
    }

    private static func unknownTool(_ suite: TestSuite) {
        let n = "AICentral.A7.unknownTool"
        guard let doc = LuskoAICentralFixtures.document("{ \"ai\": { \"providers\": [], \"tools\": { \"futureTool\": { \"text\": \"x\" } } } }"),
              let central = doc.aiEntry?.config else {
            return suite.expect(false, "\(n): a newer build's tool does not hold the section")
        }
        suite.expect(central.unknownTools.keys.sorted() == ["futureTool"], "\(n): the unknown tool is kept verbatim")
        let problems = central.problems()
        suite.expect(problems.contains { $0.severity == .warning && $0.detail.contains("futureTool") }, "\(n): a warning names it")
        suite.expect(!problems.contains { $0.severity == .error }, "\(n): it is not an error")
        suite.expect(LuskoAICentralFixtures.encoded(central).objectValue?["tools"]?.objectValue?["futureTool"] != nil, "\(n): it is written back untouched")
    }

    private static func resolution(_ suite: TestSuite) {
        let n = "AICentral.resolution"
        var central = LuskoAICentralConfig()
        central.setDefaults(text: "openai", pictures: "openai")
        suite.expect(LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: central).textProvider == "openai", "\(n): a row that names nothing follows the default")
        suite.expect(LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: central).visionProvider == "openai", "\(n): Filer's pictures follow the picture default")
        suite.expect(LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: true, central: central).visionProvider == nil, "\(n): nobody but Filer gets a picture model")
        suite.expect(LuskoAICentral.gateConfig(tool: .strike, toolEnabled: true, central: central).textProvider == "strike", "\(n): Strike defaults to the on-device model, not the default")
        central.setSelection(tool: .strike, text: "openai")
        suite.expect(LuskoAICentral.gateConfig(tool: .strike, toolEnabled: true, central: central).textProvider == "openai", "\(n): Strike can name any central model (Q1)")
        central.setSelection(tool: .clipboardOrganizer, text: LuskoAICentralConfig.noModel)
        suite.expect(LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: true, central: central).textProvider == nil,
                     "\(n): an explicit none is not replaced by the default")
        suite.expect(LuskoAICentral.gateConfig(tool: .clipboardOrganizer, toolEnabled: true, central: central).providers.last?.id == "strike",
                     "\(n): the on-device model is always offered in the list")
    }

    private static func roundTrip(_ suite: TestSuite) {
        let n = "AICentral.roundTrip"
        var central = LuskoAICentralConfig()
        central.setProvider(LuskoAIProviderConfig(id: "ollama", kind: .openAICompatible, baseURL: "http://localhost:11434/v1", models: ["text": "a"]))
        central.setSelection(tool: .dictation, text: LuskoAICentralConfig.noModel)
        central.setProvider(LuskoAIProviderConfig(id: "gone", kind: .openAICompatible, baseURL: "https://x.example/v1", models: ["text": "b"]))
        central.removeProvider(id: "gone")
        let data = (try? JSONEncoder().encode(central)) ?? Data()
        let back = try? JSONDecoder().decode(LuskoAICentralConfig.self, from: data)
        suite.expect(back == central, "\(n): an encode and decode give the same section")
        suite.expect(back?.tools[.dictation]?.text == "", "\(n): \"\" (none) survives the round trip")
        suite.expect(back?.providers.map(\.id) == ["ollama"], "\(n): a removed provider is gone")
    }
}

// MARK: - Keys stay with the address they were entered for (no network: a transport that only counts)

/// Counts the requests that reach the network layer. It never answers.
final class LuskoAICentralRecordingTransport: LuskoAIHTTPSending, @unchecked Sendable {
    private let lock = NSLock()
    private var sent = 0

    var count: Int { lock.lock(); defer { lock.unlock() }; return sent }

    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        lock.lock(); sent += 1; lock.unlock()
        throw LuskoAIError.cancelled
    }
}

/// A key store whose delete always fails, to check that a failed clear changes nothing.
final class LuskoAICentralFailingDeleteStore: LuskoAIKeyStoring, @unchecked Sendable {
    let inner = LuskoInMemoryAIKeyStore()

    func read(providerID: String) throws -> String? { try inner.read(providerID: providerID) }
    func write(_ key: String, providerID: String) throws { try inner.write(key, providerID: providerID) }
    func delete(providerID: String) throws { throw LuskoKeychainError(status: -25300) }
}

enum LuskoAICentralKeyTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.keys_keyForHostANeverReachesHostB") { addressChange(suite) }
        suite.run("AICentral.keys_removingProviderRemovesItsKey") { removal(suite) }
        suite.run("AICentral.keys_helperListsEveryChangedDestination") { helper(suite) }
        suite.run("AICentral.keys_failedDeleteChangesNothing") { failedDelete(suite) }
    }

    private static let when = Date(timeIntervalSince1970: 1_790_000_000)

    private static func migratedStore() -> LuskoConfigStore? {
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy) else { return nil }
        return LuskoConfigStore(inMemory: LuskoAIMigration.centralize(doc, dictationCleanupOn: true))
    }

    private static func filerAnswer(_ store: LuskoConfigStore, keys: LuskoAIKeyStoring) -> String {
        LuskoAICentralFixtures.answer(LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: store.effectiveCentralAI ?? LuskoAICentralConfig()),
                                      .text, keys: keys)
    }

    /// The key entered for host A, then host B with one new consent: the gate has no key to send, and the request builder for host B
    /// finds none either, so nothing reaches the network.
    private static func addressChange(_ suite: TestSuite) {
        let n = "AICentral.keys.addressChange"
        guard let store = migratedStore(), var moved = store.effectiveCentralAI?.provider(id: "openai") else {
            return suite.expect(false, "\(n): the fixture loads")
        }
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        moved.setBaseURL("https://api.example.com/v1")
        let outcome = LuskoAICentralStore.commit(store, keys: keys) { central in
            central.setProvider(moved)
            central.recordConsent(tool: .filer, providerID: "openai", at: when)
            central.setSelection(tool: .filer, text: "openai")
        }
        suite.expect(outcome == .committed, "\(n): the change is committed, got \(outcome)")
        suite.expect(keys.snapshot["openai"] == nil, "\(n): the key entered for host A is gone")
        let gate = filerAnswer(store, keys: keys)
        suite.expect(gate.hasPrefix("blocked|missingKey"), "\(n): with the new consent the gate still has no key: \(gate)")
        let transport = LuskoAICentralRecordingTransport()
        let provider = LuskoAIOpenAICompatibleProvider(config: moved, transport: transport, keys: keys)
        let sent: String = miAwait {
            do {
                _ = try await provider.complete(LuskoAIFixtures.request())
                return "sent"
            } catch let error as LuskoAIError {
                if case .missingKey = error { return "missingKey" }
                return "other"
            } catch {
                return "other"
            }
        }
        suite.expect(sent == "missingKey", "\(n): the request builder for host B finds no key, got \(sent)")
        suite.expect(transport.count == 0, "\(n): no request reached the network, got \(transport.count)")
    }

    /// Removing a provider removes its key, and adding the same id again does not bring the old key back.
    private static func removal(_ suite: TestSuite) {
        let n = "AICentral.keys.removal"
        guard let store = migratedStore() else { return suite.expect(false, "\(n): the fixture loads") }
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        let removed = LuskoAICentralStore.commit(store, keys: keys) { $0.removeProvider(id: "openai") }
        suite.expect(removed == .committed && keys.snapshot["openai"] == nil, "\(n): removing the provider removes its key, got \(removed)")
        let again = LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAIEndpoints.openAI, models: ["text": "gpt-4.1-mini"])
        LuskoAICentralStore.commit(store, keys: keys) { central in
            central.setProvider(again)
            central.recordConsent(tool: .filer, providerID: "openai", at: when)
            central.setSelection(tool: .filer, text: "openai")
        }
        let gate = filerAnswer(store, keys: keys)
        suite.expect(gate.hasPrefix("blocked|missingKey"), "\(n): the old key does not come back when the id is added again: \(gate)")
    }

    private static func helper(_ suite: TestSuite) {
        let n = "AICentral.keys.helper"
        let a = LuskoAIProviderConfig(id: "x", kind: .openAICompatible, baseURL: "https://a.example.test/v1")
        var b = a
        b.setBaseURL("https://b.example.test/v1")
        let other = LuskoAIProviderConfig(id: "y", kind: .openAICompatible, baseURL: "http://localhost:11434/v1")
        suite.expect(LuskoAIProviderConfig.idsWhoseKeyMustGo(before: [a, other], after: [b, other]) == ["x"], "\(n): a changed address is listed")
        suite.expect(LuskoAIProviderConfig.idsWhoseKeyMustGo(before: [a, other], after: [a, other]).isEmpty, "\(n): an unchanged list lists nothing")
        suite.expect(LuskoAIProviderConfig.idsWhoseKeyMustGo(before: [a, other], after: [other]) == ["x"], "\(n): a removed provider is listed")
    }

    /// If the old key cannot be deleted, the address does not change: the key is never left behind for a new destination.
    private static func failedDelete(_ suite: TestSuite) {
        let n = "AICentral.keys.failedDelete"
        guard let store = migratedStore(), var moved = store.effectiveCentralAI?.provider(id: "openai") else {
            return suite.expect(false, "\(n): the fixture loads")
        }
        let keys = LuskoAICentralFailingDeleteStore()
        try? keys.write("test-key-openai", providerID: "openai")
        moved.setBaseURL("https://api.example.com/v1")
        let outcome = LuskoAICentralStore.commit(store, keys: keys) { $0.setProvider(moved) }
        suite.expect(outcome == .keyNotCleared(providerID: "openai"), "\(n): the failed clear is reported, got \(outcome)")
        suite.expect(store.effectiveCentralAI?.provider(id: "openai")?.baseURL == LuskoAIEndpoints.openAI, "\(n): the address is unchanged")
    }
}

// MARK: - A6 and the store: backup, no rewrite, commit path (temporary directories, no network)

enum LuskoAICentralStoreTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.A6_keysResolveUnderTheSameIds") { keys(suite) }
        suite.run("AICentral.A9_backupWrittenOnceBeforeMigration") { backup(suite) }
        suite.run("AICentral.store_freshInstallCreatesNoFile") { fresh(suite) }
        suite.run("AICentral.store_unreadableFilerWritesNoFileAndNoBackup") { unreadableFiler(suite) }
        suite.run("AICentral.store_commitPersistsThroughTheStore") { commit(suite) }
        suite.run("AICentral.store_commitRefusesWhenFilerUnreadable") { refuses(suite) }
    }

    private static func keys(_ suite: TestSuite) {
        let n = "AICentral.A6"
        guard let doc = LuskoAICentralFixtures.document(LuskoAICentralFixtures.legacy) else { return suite.expect(false, "\(n): fixture decodes") }
        let keys = LuskoAICentralFixtures.keysForOpenAI()
        try? keys.write("local-key", providerID: "ollama")
        let before = keys.snapshot
        guard let central = LuskoAIMigration.centralize(doc, dictationCleanupOn: true).aiEntry?.config else {
            return suite.expect(false, "\(n): the section is written")
        }
        for provider in central.providers {
            let read = (try? keys.read(providerID: provider.id)) ?? nil
            suite.expect(read == before[provider.id], "\(n): provider \(provider.id) resolves the key it had before migration")
        }
        suite.expect(keys.snapshot == before, "\(n): the migration writes no key")
        let vision = LuskoAICentral.gateConfig(tool: .filer, toolEnabled: true, central: central)
        suite.expect(LuskoAICentralFixtures.answer(vision, .vision, keys: keys) == "allowed|openai|openAICompatible|gpt-4.1-mini|images=true",
                     "\(n): the consented remote model still opens with its key")
    }

    private static func backup(_ suite: TestSuite) {
        let n = "AICentral.A9"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let backupFile = directory.appendingPathComponent("config.json.pre-central-ai")
        let original = Data(LuskoAICentralFixtures.legacy.utf8)
        try? original.write(to: file)

        let first = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
        suite.expect(first.document.aiEntry?.config != nil, "\(n): the first launch migrates")
        suite.expect((try? Data(contentsOf: backupFile)) == original, "\(n): the backup is the original bytes")
        let afterFirst = (try? Data(contentsOf: file)) ?? Data()
        suite.expect(LuskoConfigStore.hasCentralAISection(afterFirst), "\(n): config.json now has the ai section")

        _ = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
        suite.expect((try? Data(contentsOf: backupFile)) == original, "\(n): a later launch leaves the backup alone")
        suite.expect((try? Data(contentsOf: file)) == afterFirst, "\(n): a later launch writes nothing new")

        // A person deletes `ai` by hand: the migration runs again, but the backup already exists and is not replaced.
        guard var object = (try? JSONDecoder().decode(LuskoJSONValue.self, from: afterFirst))?.objectValue else {
            return suite.expect(false, "\(n): config.json is an object")
        }
        object["ai"] = nil
        if let data = try? LuskoJSONValue.canonicalEncoder().encode(LuskoJSONValue.object(object)) { try? data.write(to: file) }
        _ = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
        suite.expect(LuskoConfigStore.hasCentralAISection((try? Data(contentsOf: file)) ?? Data()), "\(n): deleting ai by hand is repaired from the legacy keys")
        suite.expect((try? Data(contentsOf: backupFile)) == original, "\(n): the backup is never rewritten")
    }

    private static func fresh(_ suite: TestSuite) {
        let n = "AICentral.store.fresh"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { false })
        suite.expect(!FileManager.default.fileExists(atPath: file.path), "\(n): nothing is written on a fresh install")
        suite.expect(store.document.aiEntry == nil, "\(n): there is no ai section")
        let gate = LuskoAICentralStore.gateConfig(store, tool: .filer, toolEnabled: true)
        suite.expect(gate.enabled && gate.textProvider == nil, "\(n): the gate follows the tool's own switch, with nothing chosen")
        suite.expect(gate.providers.map(\.id) == ["strike"], "\(n): only the on-device model is offered")
    }

    private static func unreadableFiler(_ suite: TestSuite) {
        let n = "AICentral.store.filer"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        let original = Data("{ \"schemaVersion\": 1, \"filer\": \"broken\" }".utf8)
        try? original.write(to: file)
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
        suite.expect((try? Data(contentsOf: file)) == original, "\(n): the file is not touched")
        suite.expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("config.json.pre-central-ai").path), "\(n): no backup is made either")
        suite.expect(store.problems.contains { $0.scope == "ai" && $0.severity == .warning }, "\(n): the wait is reported")
        suite.expect(store.effectiveCentralAI?.tools[.dictation]?.text == "strike", "\(n): Dictation still has its on-device model in memory")
    }

    private static func commit(_ suite: TestSuite) {
        let n = "AICentral.store.commit"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        try? Data(LuskoAICentralFixtures.legacy.utf8).write(to: file)
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { true })
        let outcome = LuskoAICentralStore.commit(store, keys: LuskoInMemoryAIKeyStore()) { central in
            central.setProvider(LuskoAIProviderConfig(id: "lan", kind: .openAICompatible, baseURL: "https://lan.example.test/v1", models: ["text": "qwen"]))
            central.setSelection(tool: .clipboardOrganizer, text: "lan")
        }
        suite.expect(outcome == .committed, "\(n): the commit is applied")
        suite.expect(store.flush() == .written, "\(n): the store writes it")
        let saved = try? LuskoConfigDocument(serialized: (try? Data(contentsOf: file)) ?? Data())
        suite.expect(saved?.centralAI?.provider(id: "lan")?.models["text"] == "qwen", "\(n): the new provider is on disk")
        suite.expect(saved?.centralAI?.tools[.clipboardOrganizer]?.text == "lan", "\(n): the new choice is on disk")
        suite.expect(saved?.centralAI?.provider(id: "openai") != nil, "\(n): the other providers are kept")
    }

    private static func refuses(_ suite: TestSuite) {
        let n = "AICentral.store.refuses"
        let directory = LuskoAICentralFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("config.json")
        try? Data("{ \"filer\": \"broken\" }".utf8).write(to: file)
        let store = LuskoConfigStore(fileURL: file, autosaveDelay: 3600, dictationCleanupOn: { false })
        let outcome = LuskoAICentralStore.commit(store, keys: LuskoInMemoryAIKeyStore()) { $0.setSelection(tool: .filer, text: "openai") }
        suite.expect(outcome == .refusedUnreadableSetup, "\(n): with Filer unreadable and ai absent, nothing is created")
        suite.expect(store.document.aiEntry == nil, "\(n): the section stays absent")
    }
}

/// The provider-list write path the settings page runs (`LuskoAIProviderEditor.apply`). The page itself is app-only; these
/// tests call the same function it calls, with a key store whose delete throws.
enum LuskoAIProviderEditorTests {
    static func run(_ suite: TestSuite) {
        suite.run("AICentral.editor_endpointChangeRefusedWhenDeleteFails") { addressChangeRefused(suite) }
        suite.run("AICentral.editor_removalRefusedWhenDeleteFails") { removalRefused(suite) }
        suite.run("AICentral.editor_addressChangeDeletesKeyAndApplies") { addressChangeApplies(suite) }
        suite.run("AICentral.editor_unrelatedEditNeedsNoDelete") { unrelatedEdit(suite) }
    }

    private static func openAI() -> LuskoAIConfig {
        var ai = LuskoAIConfig()
        ai.providers = [LuskoAIProviderConfig(id: "openai", kind: .openAICompatible, baseURL: LuskoAICentralFixtures.openAIBase)]
        ai.textProvider = "openai"
        return ai
    }

    private static func addressChangeRefused(_ suite: TestSuite) {
        let n = "AICentral.editor_endpointChangeRefusedWhenDeleteFails"
        let keys = LuskoAICentralFailingDeleteStore()
        try? keys.write("test-key-openai", providerID: "openai")
        let outcome = LuskoAIProviderEditor.apply(openAI(), keys: keys) { ai in
            ai.providers[0].setBaseURL("https://api.example.com/v1")
        }
        suite.expect(outcome == .refused(providerID: "openai", status: -25300), "\(n): the edit is refused, with the Keychain status")
        suite.expect((try? keys.read(providerID: "openai")) == "test-key-openai", "\(n): the old key is still stored, so nothing was sent to the new address")
    }

    private static func removalRefused(_ suite: TestSuite) {
        let n = "AICentral.editor_removalRefusedWhenDeleteFails"
        let keys = LuskoAICentralFailingDeleteStore()
        try? keys.write("test-key-openai", providerID: "openai")
        let outcome = LuskoAIProviderEditor.apply(openAI(), keys: keys) { ai in
            ai.providers.removeAll { $0.id == "openai" }
            ai.textProvider = nil
        }
        suite.expect(outcome == .refused(providerID: "openai", status: -25300), "\(n): removing the provider is refused while its key cannot be deleted")
        suite.expect((try? keys.read(providerID: "openai")) == "test-key-openai", "\(n): the key is still stored")
    }

    private static func addressChangeApplies(_ suite: TestSuite) {
        let n = "AICentral.editor_addressChangeDeletesKeyAndApplies"
        let keys = LuskoInMemoryAIKeyStore()
        try? keys.write("test-key-openai", providerID: "openai")
        let outcome = LuskoAIProviderEditor.apply(openAI(), keys: keys) { ai in
            ai.providers[0].setBaseURL("https://api.example.com/v1")
        }
        guard case .apply(let saved) = outcome else { return suite.expect(false, "\(n): the edit is applied") }
        suite.expect(saved.providers.first?.baseURL == "https://api.example.com/v1", "\(n): the new address is in the edit")
        suite.expect(keys.snapshot["openai"] == nil, "\(n): the key for the old address is deleted")
        suite.expect(saved.textProvider == "openai", "\(n): the text choice is kept")
    }

    private static func unrelatedEdit(_ suite: TestSuite) {
        let n = "AICentral.editor_unrelatedEditNeedsNoDelete"
        // The store refuses every delete: an edit that does not move the address must still apply, so it never calls delete.
        let keys = LuskoAICentralFailingDeleteStore()
        try? keys.write("test-key-openai", providerID: "openai")
        let outcome = LuskoAIProviderEditor.apply(openAI(), keys: keys) { ai in
            ai.providers[0].models["text"] = "gpt-4.1-mini"
        }
        guard case .apply(let saved) = outcome else { return suite.expect(false, "\(n): the edit is applied") }
        suite.expect(saved.providers.first?.models["text"] == "gpt-4.1-mini", "\(n): the model change is in the edit")
        suite.expect((try? keys.read(providerID: "openai")) == "test-key-openai", "\(n): the key is untouched")
    }
}
