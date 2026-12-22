// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The read and commit path for the central AI section (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.5, Track A). Every UI and gate reads and changes
// the `ai` key through here, never by touching the JSON. PURE apart from the store it is given.
//
//   effective(document)            what the gates read. nil = the `ai` key is unreadable, so every AI tool is held.
//   gateConfig(store, tool:...)    the gate's input for one tool, from the live store (held -> enabled false).
//   commit(store) { central in }   the one write path. Refuses to touch an unreadable section, and never creates `ai` over an unreadable Filer.

import Foundation

enum LuskoAICentralStore {
    /// Posted on the main queue after `commit` changed the section, so a tool that cached an answer from the gate (Filer's provider summary) asks again.
    static let didCommit = Notification.Name("LuskoAICentralStore.didCommit")

    /// Dictation's clean-up switch as the app stores it. Read once per load, for the migration.
    static let dictationCleanupFromDefaults: () -> Bool = {
        (UserDefaults.standard.object(forKey: LuskoDictationDefaults.cleanupKey) as? Bool) ?? false
    }

    /// The central section the gates read. While `ai` is absent it is the read-only view of the legacy keys (`LuskoAIMigration.carry`), so nothing
    /// changes for a person whose migration cannot be written yet.
    static func effective(_ document: LuskoConfigDocument, dictationCleanupOn: Bool) -> LuskoAICentralConfig? {
        switch document.aiEntry {
        case .config(let central)?: return central
        case .invalid?: return nil
        case nil: return LuskoAIMigration.carry(document, dictationCleanupOn: dictationCleanupOn).config
        }
    }

    /// The gate's input for one tool. A held section gives a closed gate: `enabled` is false and nothing is sent.
    static func gateConfig(_ store: LuskoConfigStore, tool: LuskoAITool, toolEnabled: Bool,
                           privacy: LuskoAIPrivacy = LuskoAIPrivacy(), batch: LuskoAIBatch = LuskoAIBatch()) -> LuskoAIConfig {
        guard let central = store.effectiveCentralAI else { return LuskoAIConfig() }
        return LuskoAICentral.gateConfig(tool: tool, toolEnabled: toolEnabled, central: central, privacy: privacy, batch: batch)
    }

    enum CommitOutcome: Equatable {
        case committed
        /// The `ai` key is present but unreadable. It is kept as written until the person fixes it in config.json.
        case heldInvalidSection
        /// `ai` is absent and Filer or Clipboard is unreadable, so the section cannot be created without losing their setup.
        case refusedUnreadableSetup
        /// A provider's stored key could not be removed, and that key must not outlive its address. Nothing was changed.
        case keyNotCleared(providerID: String)
    }

    /// Applies `body` to the central section and schedules the save. The only write path for the section. Before the change is kept, the
    /// Keychain keys of providers that were removed or moved to another address are deleted. If one cannot be deleted, nothing changes.
    @discardableResult
    static func commit(_ store: LuskoConfigStore, keys: LuskoAIKeyStoring, _ body: (inout LuskoAICentralConfig) -> Void) -> CommitOutcome {
        var outcome = CommitOutcome.committed
        store.mutate { document in
            let before: LuskoAICentralConfig
            var sourcesExist = true
            switch document.aiEntry {
            case .invalid?:
                outcome = .heldInvalidSection
                return
            case .config(let current)?:
                before = current
            case nil:
                guard LuskoAIMigration.canCreateSection(document) else {
                    outcome = .refusedUnreadableSetup
                    return
                }
                let carried = LuskoAIMigration.carry(document, dictationCleanupOn: store.dictationCleanupOn())
                before = carried.config
                sourcesExist = carried.hasSources
            }
            var working = before
            body(&working)
            for id in LuskoAIProviderConfig.idsWhoseKeyMustGo(before: before.providers.map(\.config), after: working.providers.map(\.config)) {
                do { try keys.delete(providerID: id) } catch {
                    outcome = .keyNotCleared(providerID: id)
                    return
                }
                try? LuskoAIKeyBinding.unbind(providerID: id, keys: keys)
            }
            if document.aiEntry == nil, working == before, !sourcesExist { return }
            document.aiEntry = .config(working)
        }
        if outcome == .committed { NotificationCenter.default.post(name: didCommit, object: nil) }
        return outcome
    }
}
