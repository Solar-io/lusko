// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The one write path for Filer's provider list (`filer.ai`). The settings page calls it for every edit
// (add, remove, address, Claude Code path), so no edit can skip the key step. Kept out of the page so the
// `lusko-ai-client` suite can run the same code the page runs.
//
// A key belongs to the address it was entered for. An edit that moves a provider to another address, or
// removes it, deletes that provider's key FIRST. If any delete throws, the edit is refused and nothing is
// saved: a key that cannot be cleared must not be left to reach a new host.

import Foundation

enum LuskoAIProviderEditor {
    enum Outcome: Equatable {
        /// The edit may be saved. The keys it retires are already deleted.
        case apply(LuskoAIConfig)
        /// The edit is refused; `providerID`'s key could not be deleted (`status` is the Keychain status, 0 for another error).
        case refused(providerID: String, status: Int)
    }

    /// Applies `change` to a copy of `ai`, retires the keys of providers that lost their address or were
    /// removed, and returns the config to save. Delete-first, no `try?`: a failed delete stops the edit.
    static func apply(_ ai: LuskoAIConfig, keys: LuskoAIKeyStoring, _ change: (inout LuskoAIConfig) -> Void) -> Outcome {
        var working = ai
        change(&working)
        for id in LuskoAIProviderConfig.idsWhoseKeyMustGo(before: ai.providers, after: working.providers) {
            do {
                try keys.delete(providerID: id)
                try? LuskoAIKeyBinding.unbind(providerID: id, keys: keys)
            } catch {
                return .refused(providerID: id, status: Int((error as? LuskoKeychainError)?.status ?? 0))
            }
        }
        return .apply(working)
    }
}
