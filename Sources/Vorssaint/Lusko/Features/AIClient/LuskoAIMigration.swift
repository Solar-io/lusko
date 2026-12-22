// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The one-time move of each tool's AI setup into the central `ai` section (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.5, Track A). PURE, TEST-LINKED.
//
// Legacy keys are FROZEN, not deleted: `filer.ai.{providers,textProvider,visionProvider}` and `clipboardOrganizer.ai.{provider,consent}` are
// read here and never changed, so an older build that shares the file still finds them. Keychain entries do not move (provider ids are kept).

import Foundation

enum LuskoAIMigration {
    /// The model Dictation uses: Strike's on-device model, as Dictation has used it since 2026-11-21. Pinned so that behaviour is kept.
    static let dictationModel = LuskoAICentralConfig.builtInID

    /// The document with its `ai` section written, when that is due: `ai` is absent, Filer's section can be read, and there is something to carry.
    /// Otherwise the document unchanged. A fresh install with no sources writes no `ai` key.
    static func centralize(_ document: LuskoConfigDocument, dictationCleanupOn: Bool) -> LuskoConfigDocument {
        guard document.aiEntry == nil, canCreateSection(document) else { return document }
        let carried = carry(document, dictationCleanupOn: dictationCleanupOn)
        guard carried.hasSources else { return document }
        var migrated = document
        migrated.aiEntry = .config(carried.config)
        return migrated
    }

    /// False while a section that the migration reads is unreadable. Filer or Clipboard unreadable means the setup cannot be read in full, so
    /// nothing is written and the rest of the app keeps working from the read-only view (`carry`).
    static func canCreateSection(_ document: LuskoConfigDocument) -> Bool {
        if case .invalid? = document.filerEntry { return false }
        if case .invalid? = document.clipboardOrganizerEntry { return false }
        return true
    }

    /// The section the legacy keys describe, and whether they describe anything. Pure: it writes nothing. An unreadable Filer section
    /// contributes no providers, so Dictation's pinned on-device model still works while Clipboard and Filer stay as they are today.
    static func carry(_ document: LuskoConfigDocument, dictationCleanupOn: Bool) -> (config: LuskoAICentralConfig, hasSources: Bool) {
        let legacy = document.filerWithLegacyProviders?.ai
        let clip = document.clipboardOrganizer?.ai ?? LuskoClipAIConfig()

        var providers: [LuskoAIProviderConfig] = []
        var filerAgreements: [LuskoAICentralConsent] = []
        for provider in legacy?.providers ?? [] where provider.kind != .strike && provider.id != LuskoAICentralConfig.builtInID {
            providers.append(provider)
            // A consent with no recorded destination is already void, and so is no consent at all: neither is carried.
            if let at = provider.consentedAt, let endpoint = provider.consentedEndpoint {
                filerAgreements.append(LuskoAICentralConsent(provider: provider.id, endpoint: endpoint, at: at, sendImages: provider.sendImages))
            }
        }

        var tools: [LuskoAITool: LuskoAICentralToolSettings] = [:]
        if !filerAgreements.isEmpty { tools[.filer] = LuskoAICentralToolSettings(consents: filerAgreements) }
        // Pinned even when no provider was chosen: "" means none, so the default (Filer's model) can never start to serve Clipboard.
        var clipAgreements: [LuskoAICentralConsent] = []
        if let consent = clip.consent {
            clipAgreements.append(LuskoAICentralConsent(provider: consent.provider, endpoint: consent.endpoint, at: consent.at))
        }
        tools[.clipboardOrganizer] = LuskoAICentralToolSettings(text: clip.provider ?? LuskoAICentralConfig.noModel, consents: clipAgreements)
        tools[.dictation] = LuskoAICentralToolSettings(text: dictationModel)

        let defaults = LuskoAICentralDefaults(text: legacy?.textProvider, pictures: legacy?.visionProvider)
        let config = LuskoAICentralConfig(legacyProviders: providers, defaults: defaults, tools: tools)
        let hasSources = !providers.isEmpty || defaults.text != nil || defaults.pictures != nil
            || clip.provider != nil || clip.consent != nil || dictationCleanupOn
        return (config, hasSources)
    }
}
