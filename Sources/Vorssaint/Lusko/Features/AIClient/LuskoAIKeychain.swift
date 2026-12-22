// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.5 "Keys"). Provider API keys live in the
// user's login keychain and nowhere else. Same pattern as `LuskoMegaKeychain` (generic password,
// release/developer service split, not synchronizable, in-memory double for tests).
//
//   class    generic password
//   service  cloud.noet.lusko.ai  (release)  /  cloud.noet.lusko.dev.ai  (developer build)
//   account  the provider id
//   data     the key
//   label    Lusko — AI provider key
//
// A key is NEVER in config.json, UserDefaults, a log or an error message.

import Foundation
import Security

enum LuskoAIKeychainSpec {
    static let releaseService = "cloud.noet.lusko.ai"
    static let developerService = "cloud.noet.lusko.dev.ai"
    static let label = "Lusko — AI provider key"

    static func service(developerBuild: Bool) -> String { developerBuild ? developerService : releaseService }

    static func identity(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    static func newItem(service: String, account: String, key: String) -> [String: Any] {
        var item = identity(service: service, account: account)
        item[kSecAttrLabel as String] = label
        item[kSecValueData as String] = Data(key.utf8)
        return item
    }
}

protocol LuskoAIKeyStoring: AnyObject, Sendable {
    func read(providerID: String) throws -> String?
    func write(_ key: String, providerID: String) throws
    func delete(providerID: String) throws
}

final class LuskoKeychainAIKeyStore: LuskoAIKeyStoring, @unchecked Sendable {
    let service: String

    init(service: String) { self.service = service }

    func read(providerID: String) throws -> String? {
        var query = LuskoAIKeychainSpec.identity(service: service, account: providerID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw LuskoKeychainError(status: status) }
        // Data that is not text is an error, not "no item": callers (the endpoint binding) must not mistake it for an item that is absent.
        guard let text = String(data: data, encoding: .utf8) else { throw LuskoKeychainError(status: errSecDecode) }
        return text
    }

    func write(_ key: String, providerID: String) throws {
        let identity = LuskoAIKeychainSpec.identity(service: service, account: providerID)
        let status = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: Data(key.utf8)] as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(LuskoAIKeychainSpec.newItem(service: service, account: providerID, key: key) as CFDictionary, nil)
            guard added == errSecSuccess else { throw LuskoKeychainError(status: added) }
        } else if status != errSecSuccess {
            throw LuskoKeychainError(status: status)
        }
    }

    func delete(providerID: String) throws {
        let status = SecItemDelete(LuskoAIKeychainSpec.identity(service: service, account: providerID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LuskoKeychainError(status: status) }
    }
}

/// Tests and previews.
final class LuskoInMemoryAIKeyStore: LuskoAIKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]

    var snapshot: [String: String] { lock.lock(); defer { lock.unlock() }; return items }
    func read(providerID: String) throws -> String? { lock.lock(); defer { lock.unlock() }; return items[providerID] }
    func write(_ key: String, providerID: String) throws { lock.lock(); defer { lock.unlock() }; items[providerID] = key }
    func delete(providerID: String) throws { lock.lock(); defer { lock.unlock() }; items.removeValue(forKey: providerID) }
}

/// What the settings page talks to. The field is write-only: after a save the page can show only the hint.
struct LuskoAIKeyManager: Sendable {
    let store: LuskoAIKeyStoring

    /// Stores the key (trimmed). An empty key deletes the stored one. Returns the config unchanged: the key
    /// has no field in config.json, by design.
    /// Stores the key and binds it to the provider's current endpoint (`LuskoAIKeyBinding`). Every failure point leaves the old key either as it was
    /// and still bound to where it was saved, or gone: never an old key that can be sent to a new address.
    ///   * empty key: the key is deleted first, then its binding.
    ///   * the recorded endpoint is this one: only the key is written, so a failed write leaves the old key working.
    ///   * no binding recorded: key first, then binding. A failed key write changes nothing; a failed binding write leaves a key that is bound
    ///     on its first use, to this address.
    ///   * the binding is for another address, or cannot be read: the old key is deleted FIRST. If that fails nothing has changed; after it, a
    ///     failure leaves no key (or a key whose old binding holds it back), never the old key under the new binding.
    func save(_ key: String, for config: LuskoAIProviderConfig) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try store.delete(providerID: config.id)
            try LuskoAIKeyBinding.unbind(providerID: config.id, keys: store)
            return
        }
        switch LuskoAIKeyBinding.state(providerID: config.id, keys: store) {
        case .bound(let recorded) where recorded == config.endpointKey:
            try store.write(trimmed, providerID: config.id)
        case .unbound:
            try store.write(trimmed, providerID: config.id)
            try LuskoAIKeyBinding.bind(config, keys: store)
        case .bound, .unreadable:
            try store.delete(providerID: config.id)
            try LuskoAIKeyBinding.bind(config, keys: store)
            try store.write(trimmed, providerID: config.id)
        }
    }

    func hasKey(providerID: String) -> Bool { ((try? store.read(providerID: providerID)) ?? nil)?.isEmpty == false }

    /// "Key saved (ends …a1b2)", or nil when there is none. Never more than the last four characters.
    func hint(providerID: String) -> String? {
        guard let key = (try? store.read(providerID: providerID)) ?? nil, !key.isEmpty else { return nil }
        return "Key saved (ends …\(key.suffix(4)))"
    }
}
