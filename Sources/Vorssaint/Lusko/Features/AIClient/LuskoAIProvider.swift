// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5). The one provider protocol, and the presets
// the settings page offers. PURE, TEST-LINKED.

import Foundation

protocol LuskoAIProvider: Sendable {
    var info: LuskoAIProviderInfo { get }
    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse
    /// The "Test" button: a tiny request, the exact error text on failure.
    func test() async -> Result<String, LuskoAIError>
    /// "Fetch models": models are configuration (docs ARCHITECTURE.md §13.2), not a list we hard-code.
    func listModels() async throws -> [String]
}

extension LuskoAIProviderConfig {
    func providerInfo() -> LuskoAIProviderInfo {
        var models: [LuskoAICapability: String] = [:]
        for capability in LuskoAICapability.allCases { if let name = self.models[capability.rawValue], !name.isEmpty { models[capability] = name } }
        // Every kind can do text. Vision is claimed only when a vision model is configured.
        var caps: Set<LuskoAICapability> = [.text]
        if models[.vision] != nil { caps.insert(.vision) }
        if models[.embed] != nil { caps.insert(.embed) }
        return LuskoAIProviderInfo(id: id, kind: kind, displayName: title, isLocal: isLocal, capabilities: caps, models: models, contextTokens: contextWindow)
    }
}

/// Starting points for the "Add provider" menu. Model names are left to the user (or "Fetch models").
enum LuskoAIProviderPreset: String, CaseIterable, Sendable {
    case claudeCode, ollama, lmStudio, vllm, openAI, openRouter, anthropic, gemini, custom
    /// Strike's own on-device model: one built-in choice, never twice in a list (`LuskoAIProviderPreset.offered`).
    case strike

    var title: String {
        switch self {
        case .claudeCode: return "Claude Code (your own login)"
        case .ollama: return "Ollama (this Mac)"
        case .lmStudio: return "LM Studio (this Mac)"
        case .vllm: return "vLLM (this Mac)"
        case .openAI: return "OpenAI"
        case .openRouter: return "OpenRouter"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .custom: return "OpenAI-compatible (local or cloud)…"
        case .strike: return LuskoAIProviderConfig.strike.title
        }
    }

    /// A config for this preset with a unique id (`takenIDs` are the ids already in use). Never consented.
    func makeConfig(takenIDs: Set<String>) -> LuskoAIProviderConfig {
        let base: String
        var config: LuskoAIProviderConfig
        switch self {
        case .claudeCode:
            base = "claude"
            // D5: the `haiku` alias, user-editable. A cost choice, not a capability judgement.
            config = LuskoAIProviderConfig(id: base, kind: .claudeCLI, displayName: "Claude Code", models: ["text": "haiku", "vision": "haiku"], maxConcurrent: 2)
        case .ollama:
            base = "ollama"
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "Ollama", baseURL: "http://localhost:11434/v1", maxConcurrent: 1)
        case .lmStudio:
            base = "lmstudio"
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "LM Studio", baseURL: "http://localhost:1234/v1", maxConcurrent: 1)
        case .vllm:
            base = "vllm"
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "vLLM", baseURL: "http://localhost:8000/v1", maxConcurrent: 1)
        case .openAI:
            base = "openai"
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "OpenAI", baseURL: LuskoAIEndpoints.openAI)
        case .openRouter:
            base = "openrouter"
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "OpenRouter", baseURL: "https://openrouter.ai/api/v1")
        case .anthropic:
            base = "anthropic"
            config = LuskoAIProviderConfig(id: base, kind: .anthropic, displayName: "Anthropic")
        case .gemini:
            base = "gemini"
            config = LuskoAIProviderConfig(id: base, kind: .gemini, displayName: "Google Gemini")
        case .strike:
            return .strike
        case .custom:
            base = "custom"
            // Any server that speaks the OpenAI format, on this Mac or hosted (PLAN-CENTRAL-AI-MODELS §3.3). It starts at Ollama's usual
            // address, the most common one; the person changes it in place. A key is optional while the address is this Mac or a private network.
            config = LuskoAIProviderConfig(id: base, kind: .openAICompatible, displayName: "OpenAI-compatible server", baseURL: "http://localhost:11434/v1")
        }
        var id = base, n = 2
        while takenIDs.contains(id) { id = "\(base)\(n)"; n += 1 }
        config.id = id
        return config
    }

    /// What an "Add provider" menu offers next to `existing`: every preset, with Strike's model only while it is not in the list.
    static func offered(existing: [LuskoAIProviderConfig]) -> [LuskoAIProviderPreset] {
        allCases.filter { $0 != .strike || !existing.contains { $0.kind == .strike } }
    }
}
