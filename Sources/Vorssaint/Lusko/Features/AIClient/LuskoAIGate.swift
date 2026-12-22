// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5 "LuskoAIGate"). The ONLY code that constructs a
// live provider. It returns `.notEnabled` (and builds nothing) unless:
//   * organizer.ai.enabled is true and a provider is selected for the capability;
//   * for a provider that is not on this Mac (any host but localhost/127.0.0.1/::1, and `claude -p`) the
//     person consented to THIS DESTINATION: `consentedAt` is set AND `consentedEndpoint` equals the provider's
//     current `endpointKey` (scheme://host:port and kind). Editing the baseURL, the kind or the claude path
//     voids consent, so content cannot be redirected to a server nobody agreed to;
//   * a key exists for a provider that needs one.
// The transport is created lazily inside the provider's first request, so no URLSession exists until the
// gate opens. Images need a separate per-provider opt-in. Test-linked.

import Foundation

struct LuskoAIGate: Sendable {
    var keys: LuskoAIKeyStoring
    /// Builds the HTTP transport. Called only after the gate opens (and the transport itself is lazy).
    var makeTransport: @Sendable () -> LuskoAIHTTPSending = { LuskoAIURLSessionTransport() }
    var log: LuskoAIActivityLog?
    var baseEnvironment: @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    var home: String = NSHomeDirectory()
    var scratchRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent("organizer-claude-cwd", isDirectory: true)
    /// Keeps every underlying request and reply when set (Workbench). nil = nothing kept.
    var recorder: LuskoAICallRecording?
    /// Strike's engine, for the `.strike` provider. nil (tests, Organizer) = that provider reports it is not available.
    var strikeEngine: LuskoAIStrikeEngine?

    static func consentMessage(for provider: LuskoAIProviderConfig) -> String {
        provider.consentedAt != nil && provider.consentedEndpoint != provider.endpointKey
            ? "The address for \"\(provider.title)\" changed since you agreed to send files to it. Agree again before it is used."
            : "You have not agreed to send files to \"\(provider.title)\" yet."
    }

    /// The provider for a capability, or the reason nothing was built.
    func provider(config: LuskoAIConfig, capability: LuskoAICapability) -> Result<any LuskoAIProvider, LuskoAIError> {
        guard config.enabled else { return .failure(.notEnabled) }
        let id = capability == .vision ? config.visionProvider : config.textProvider
        guard let id, let chosen = config.provider(id: id) else {
            return .failure(.unsupported("No provider is chosen for \(capability.rawValue). Pick one in the provider settings."))
        }
        guard chosen.hasValidConsent else { return .failure(.policyBlocked(Self.consentMessage(for: chosen))) }
        if config.requiresOwnAgreement, chosen.kind != .strike, !chosen.hasStrikeAgreement {
            return .failure(.policyBlocked(Self.consentMessage(for: chosen)))
        }
        // A cleartext or malformed address is refused here and again by the client, before any request exists.
        if chosen.kind != .claudeCLI, chosen.kind != .strike, let address = chosen.baseURL ?? LuskoAIEndpoints.defaultBaseURL(for: chosen.kind),
           let problem = LuskoAIEndpoints.baseURLProblem(address, allowTailnetHTTP: chosen.kind == .openAICompatible) {
            return .failure(.policyBlocked(problem))
        }
        // Hosted providers cannot work without a key; say so before anything is sent.
        let needsKey = chosen.kind == .anthropic || chosen.kind == .gemini || (chosen.kind == .openAICompatible && !chosen.keyIsOptional)
        // A key saved for another address (config.json edited since) is held back, key and all, until the person enters it again.
        if chosen.kind != .claudeCLI, chosen.kind != .strike, let held = LuskoAIKeyBinding.refusal(for: chosen, keys: keys) { return .failure(held) }
        if needsKey, ((try? keys.read(providerID: chosen.id)) ?? nil)?.isEmpty != false { return .failure(.missingKey(provider: chosen.title)) }
        return .success(LuskoAIGatedProvider(inner: makeInner(chosen), config: chosen, privacy: config.privacy, keys: keys, log: log, enforced: true, recorder: recorder,
                                    requiresOwnAgreement: config.requiresOwnAgreement))
    }

    /// For the Test button and "Fetch models" only: it sends no file content, so it works before AI is turned
    /// on and before consent. Its `complete` always refuses.
    func diagnosticProvider(_ chosen: LuskoAIProviderConfig) -> any LuskoAIProvider {
        LuskoAIGatedProvider(inner: makeInner(chosen), config: chosen, privacy: LuskoAIPrivacy(), keys: keys, log: nil, enforced: false)
    }

    private func makeInner(_ chosen: LuskoAIProviderConfig) -> any LuskoAIProvider {
        switch chosen.kind {
        case .openAICompatible: return LuskoAIOpenAICompatibleProvider(config: chosen, transport: makeTransport(), keys: keys)
        case .anthropic: return LuskoAIAnthropicProvider(config: chosen, transport: makeTransport(), keys: keys)
        case .gemini: return LuskoAIGeminiProvider(config: chosen, transport: makeTransport(), keys: keys)
        case .claudeCLI:
            return LuskoAIClaudeCLIProvider(config: chosen, baseEnvironment: baseEnvironment, home: home, scratchRoot: scratchRoot)
        case .strike: return LuskoAIStrikeProvider(config: chosen, engine: strikeEngine)
        }
    }
}

/// What the rest of the app holds. Re-checks consent and the image opt-in on every request, repairs
/// structured output once, and writes the metadata-only activity log.
struct LuskoAIGatedProvider: LuskoAIProvider {
    let inner: any LuskoAIProvider
    let config: LuskoAIProviderConfig
    let privacy: LuskoAIPrivacy
    let keys: LuskoAIKeyStoring
    let log: LuskoAIActivityLog?
    /// False for the diagnostics provider, whose `complete` refuses.
    let enforced: Bool
    var recorder: LuskoAICallRecording?
    var requiresOwnAgreement = false

    var info: LuskoAIProviderInfo { inner.info }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        guard enforced else { throw LuskoAIError.notEnabled }
        guard config.hasValidConsent else { throw LuskoAIError.policyBlocked(LuskoAIGate.consentMessage(for: config)) }
        if requiresOwnAgreement, config.kind != .strike, !config.hasStrikeAgreement { throw LuskoAIError.policyBlocked(LuskoAIGate.consentMessage(for: config)) }
        if request.hasImages, !config.mayReceiveImages {
            throw LuskoAIError.policyBlocked("Sending pictures to \"\(config.title)\" is off. Turn it on in the provider settings, or use a provider on this Mac.")
        }
        return try await LuskoAIStructured.complete(Logged(inner: inner, config: config, privacy: privacy, keys: keys, log: log, recorder: recorder), request)
    }

    func test() async -> Result<String, LuskoAIError> { await inner.test() }
    func listModels() async throws -> [String] { try await inner.listModels() }

    /// One log record per underlying request, so a repair retry is its own line.
    private struct Logged: LuskoAIProvider {
        let inner: any LuskoAIProvider
        let config: LuskoAIProviderConfig
        let privacy: LuskoAIPrivacy
        let keys: LuskoAIKeyStoring
        let log: LuskoAIActivityLog?
        let recorder: LuskoAICallRecording?
        var info: LuskoAIProviderInfo { inner.info }

        func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
            let started = Date()
            func keep(_ response: LuskoAIResponse?, model: String, error: String?) {
                guard let recorder else { return }
                recorder.record(LuskoAICallRecord(
                    stage: request.trace.isRepair ? "repair" : request.trace.stage, runID: request.trace.runID, fileIDs: request.trace.fileIDs,
                    provider: config.id, model: model, messages: request.messages, schema: request.schema, maxOutputTokens: request.maxOutputTokens,
                    webTools: request.webTools, replyText: response?.text ?? "", usage: response?.usage, toolUses: response?.toolUses ?? [],
                    elapsed: Date().timeIntervalSince(started), outcome: error == nil ? "ok" : "error", error: error, at: started))
            }
            func record(model: String, outcome: String, error: String?) {
                guard let log else { return }
                log.append(LuskoAIActivityRecord(
                    at: Date(), batchID: request.batchID, provider: config.id, model: model, kind: request.hasImages ? "vision" : "text",
                    files: request.fileCount, bytesSent: request.bytesSent, imagesSent: request.imageCount,
                    imageMaxSide: request.hasImages ? privacy.imageMaxSide : nil, elapsed: Date().timeIntervalSince(started), outcome: outcome,
                    error: error,
                    fileNames: privacy.logFileNames && !request.fileNames.isEmpty ? request.fileNames : nil))
            }
            do {
                let response = try await inner.complete(request)
                record(model: response.modelUsed, outcome: "ok", error: nil)
                keep(response, model: response.modelUsed, error: nil)
                return response
            } catch let error as LuskoAIError {
                let model = inner.info.model(for: request.hasImages ? .vision : .text) ?? ""
                record(model: model, outcome: "error", error: error.logLabel)
                keep(nil, model: model, error: error.logLabel)
                throw error
            }
        }
        func test() async -> Result<String, LuskoAIError> { await inner.test() }
        func listModels() async throws -> [String] { try await inner.listModels() }
    }
}
