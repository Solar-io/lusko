// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Defence in depth for provider keys (docs/lusko/PLAN-CENTRAL-AI-MODELS.md, Track A item d). A key is saved for one destination. The editor and
// `LuskoAICentralStore.commit` already delete a key when the person moves its provider; this closes the other road in, an address changed in
// config.json (a hand edit, an import, a tampered file), which never passes through them.
//
// The binding is a sidecar item in the same Keychain service: account `endpoint-binding:<provider id>`, data the provider's `endpointKey` when the
// key was saved. Every place that attaches a key to a request asks `sendableKey`, which refuses when the provider's current `endpointKey` differs.
// The key itself is never touched: the person re-enters it for the new address (`LuskoAIKeyManager.save` records the new binding).
//
// A key with no binding (saved by a build before this one, or one that was never migrated) is bound to its provider's current endpoint the first
// time it is used: trust on first use. `migrate` does that for every existing key at launch, so that window is only the time between the upgrade
// and the first start. Test-linked.

import Foundation

enum LuskoAIKeyBinding {
    static let accountPrefix = "endpoint-binding:"

    static func account(providerID: String) -> String { accountPrefix + providerID }

    enum State: Equatable {
        /// The Keychain answered that there is no binding item.
        case unbound
        case bound(String)
        /// The read failed, or the item is there but empty or not text. Never treated as unbound: the key is held and nothing is written.
        case unreadable
    }

    static func state(providerID: String, keys: LuskoAIKeyStoring) -> State {
        do {
            guard let value = try keys.read(providerID: account(providerID: providerID)) else { return .unbound }
            return value.isEmpty ? .unreadable : .bound(value)
        } catch { return .unreadable }
    }

    static func bind(_ config: LuskoAIProviderConfig, keys: LuskoAIKeyStoring) throws {
        try keys.write(config.endpointKey, providerID: account(providerID: config.id))
    }

    static func unbind(providerID: String, keys: LuskoAIKeyStoring) throws {
        try keys.delete(providerID: account(providerID: providerID))
    }

    /// True when the provider has a saved key that is recorded for a different endpoint than the one now configured.
    static func isHeld(_ config: LuskoAIProviderConfig, keys: LuskoAIKeyStoring) -> Bool {
        guard hasKey(config.id, keys: keys), case .bound(let recorded) = state(providerID: config.id, keys: keys) else { return false }
        return recorded != config.endpointKey
    }

    /// True when the provider has a saved key and Lusko cannot tell which address it was saved for.
    static func isUnverifiable(_ config: LuskoAIProviderConfig, keys: LuskoAIKeyStoring) -> Bool {
        hasKey(config.id, keys: keys) && state(providerID: config.id, keys: keys) == .unreadable
    }

    /// The words the person sees when a key is held back, in the app's language (English or German).
    static func heldMessage(provider: String) -> String {
        let words = LuskoAIModelsStrings.current
        return words.format(words.keyHeldFormat, provider)
    }

    static func unverifiableMessage(provider: String) -> String {
        let words = LuskoAIModelsStrings.current
        return words.format(words.keyUnverifiedFormat, provider)
    }

    /// The key to attach to a request for `config`, or nil when none is saved. Throws `.policyBlocked` when the key was saved for another
    /// endpoint, or when that cannot be told. Only a binding the Keychain says is absent lets a key through unbound (and binds it).
    static func sendableKey(for config: LuskoAIProviderConfig, keys: LuskoAIKeyStoring) throws -> String? {
        guard let stored = (try? keys.read(providerID: config.id)) ?? nil, !stored.isEmpty else { return nil }
        switch state(providerID: config.id, keys: keys) {
        case .bound(let recorded):
            guard recorded == config.endpointKey else { throw LuskoAIError.policyBlocked(heldMessage(provider: config.title)) }
        case .unreadable:
            throw LuskoAIError.policyBlocked(unverifiableMessage(provider: config.title))
        case .unbound:
            try? bind(config, keys: keys)
        }
        return stored
    }

    /// The gate's early check: nil when the stored key (if any) may go to the configured endpoint. Records nothing.
    static func refusal(for config: LuskoAIProviderConfig, keys: LuskoAIKeyStoring) -> LuskoAIError? {
        if isHeld(config, keys: keys) { return .policyBlocked(heldMessage(provider: config.title)) }
        if isUnverifiable(config, keys: keys) { return .policyBlocked(unverifiableMessage(provider: config.title)) }
        return nil
    }

    private static func hasKey(_ id: String, keys: LuskoAIKeyStoring) -> Bool {
        ((try? keys.read(providerID: id)) ?? nil)?.isEmpty == false
    }

    struct MigrationReport: Equatable {
        /// Keys that had no binding and now have one.
        var recorded = 0
        /// Keys that already had a binding, left as they were.
        var alreadyBound = 0
        /// Providers where the Keychain could not be read or written; they are tried again at the next launch.
        var failed = 0
    }

    /// Records the current endpoint for every provider that already has a key and no binding. Idempotent: a binding that exists is never
    /// rewritten, so a later run cannot launder a changed address. It never writes, changes or deletes a key.
    @discardableResult
    static func migrate(providers: [LuskoAIProviderConfig], keys: LuskoAIKeyStoring) -> MigrationReport {
        var report = MigrationReport()
        for config in providers where config.kind != .claudeCLI && config.kind != .strike {
            let stored: String?
            do { stored = try keys.read(providerID: config.id) } catch { report.failed += 1; continue }
            guard let stored, !stored.isEmpty else { continue }
            switch state(providerID: config.id, keys: keys) {
            case .bound: report.alreadyBound += 1
            case .unreadable: report.failed += 1
            case .unbound:
                do { try bind(config, keys: keys); report.recorded += 1 } catch { report.failed += 1 }
            }
        }
        return report
    }
}
