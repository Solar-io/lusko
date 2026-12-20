// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. Adapted from Dash (projects/dash/Dash/Core/Auth/KeychainSessionStore.swift
// @ 17e5ec3), same owner. Dash's iOS attributes (`AfterFirstUnlockThisDeviceOnly`)
// are not used: this is the macOS login keychain.
//
// TEST-LINKED (Security only). The MEGA session (`dumpSession()`) lives in the
// user's login keychain and nowhere else (docs/lusko/WPG-SHOTTR.md §5.3.5):
//
//   class    generic password
//   service  cloud.noet.lusko.mega  (release)  /  cloud.noet.lusko.dev.mega  (developer build)
//   account  the MEGA email, lowercased
//   data     the session string. NEVER the password.
//   label    Lusko — MEGA session
//   sync     false: never in iCloud Keychain
//
// The login (file-based) keychain, not the data-protection keychain: that one
// needs a provisioned keychain-access-groups entitlement, which a Developer ID
// app built with plain `swiftc` does not have. The item's default ACL is the
// creating app's designated requirement, so a developer build cannot read the
// release build's item (different service AND different signature).

import Foundation
import Security

enum LuskoMegaKeychainSpec {
    static let releaseService = "cloud.noet.lusko.mega"
    static let developerService = "cloud.noet.lusko.dev.mega"
    static let label = "Lusko — MEGA session"

    static func service(developerBuild: Bool) -> String {
        developerBuild ? developerService : releaseService
    }

    /// The keychain account for a MEGA email: trimmed and lowercased.
    static func account(forEmail email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The attributes that identify the item. Used for read, update and delete.
    static func identity(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    /// The attributes written when the item is first added (identity plus label and data).
    static func newItem(service: String, account: String, session: String) -> [String: Any] {
        var item = identity(service: service, account: account)
        item[kSecAttrLabel as String] = label
        item[kSecValueData as String] = Data(session.utf8)
        return item
    }
}

protocol LuskoMegaSessionStoring: AnyObject {
    func read(account: String) throws -> String?
    func write(_ session: String, account: String) throws
    func delete(account: String) throws
}

struct LuskoKeychainError: Error, Equatable {
    var status: OSStatus
}

final class LuskoKeychainSessionStore: LuskoMegaSessionStoring {
    let service: String

    init(service: String) { self.service = service }

    func read(account: String) throws -> String? {
        var query = LuskoMegaKeychainSpec.identity(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw LuskoKeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    func write(_ session: String, account: String) throws {
        let identity = LuskoMegaKeychainSpec.identity(service: service, account: account)
        let update: [String: Any] = [kSecValueData as String: Data(session.utf8)]
        let status = SecItemUpdate(identity as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(LuskoMegaKeychainSpec.newItem(service: service, account: account,
                                                                 session: session) as CFDictionary, nil)
            guard added == errSecSuccess else { throw LuskoKeychainError(status: added) }
        } else if status != errSecSuccess {
            throw LuskoKeychainError(status: status)
        }
    }

    func delete(account: String) throws {
        let status = SecItemDelete(LuskoMegaKeychainSpec.identity(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LuskoKeychainError(status: status) }
    }
}

/// Tests and previews.
final class LuskoInMemorySessionStore: LuskoMegaSessionStoring {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    private(set) var deleteCalls = 0

    var snapshot: [String: String] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
    func read(account: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return items[account]
    }
    func write(_ session: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        items[account] = session
    }
    func delete(account: String) throws {
        lock.lock(); defer { lock.unlock() }
        deleteCalls += 1
        items.removeValue(forKey: account)
    }
}
