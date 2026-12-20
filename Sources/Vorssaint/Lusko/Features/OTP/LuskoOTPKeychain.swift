// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §4.2): the Keychain is the only store of a key, and of the account's parameters.
//
//   class    generic password, login keychain, not synchronizable
//   service  cloud.noet.lusko.otp (release) / cloud.noet.lusko.dev.otp (developer build)
//   account  the account UUID
//   label    Lusko — one-time code
//   data     the raw key bytes (never base32 text)
//   generic  UTF-8 JSON of the non-secret parameters (`LuskoOTPKeychainSpec.encode`)
//
// A key is NEVER in config.json, order.json, UserDefaults, a log or an error. Errors here carry an OSStatus only.
// TEST-LINKED (Foundation and Security).

import Foundation
import Security

enum LuskoOTPKeychainSpec {
    static let releaseService = "cloud.noet.lusko.otp"
    static let developerService = "cloud.noet.lusko.dev.otp"
    /// The opt-in live suite (`lusko-otp-keychain-live`) only ever touches this one.
    static let testService = "cloud.noet.lusko.test.otp"
    static let label = "Lusko — one-time code"
    static let attributeVersion = 1

    static func service(developerBuild: Bool) -> String { developerBuild ? developerService : releaseService }

    /// What one item is, without its data. `account` nil matches every item of the service.
    static func identity(service: String, account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    static func newItem(service: String, account: LuskoOTPAccount, secret: LuskoOTPSecret) -> [String: Any] {
        var item = identity(service: service, account: account.id)
        item[kSecAttrLabel as String] = label
        item[kSecAttrGeneric as String] = encode(account)
        item[kSecValueData as String] = secret.bytes
        return item
    }

    /// `list()`: attributes of every item, and never `kSecReturnData`, so a locked panel and the Settings list can
    /// not touch a key.
    static func listQuery(service: String) -> [String: Any] {
        var query = identity(service: service)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        return query
    }

    // MARK: The generic-attribute codec

    private struct Attributes: Codable {
        var v: Int
        var issuer: String
        var account: String
        var alg: String
        var digits: Int
        var period: Int
        var created: Int
    }

    /// The non-secret half of an account, as the bytes kept in `kSecAttrGeneric`. Whole seconds for `created`.
    static func encode(_ account: LuskoOTPAccount) -> Data {
        let attributes = Attributes(v: attributeVersion, issuer: account.issuer, account: account.accountName,
                                    alg: account.parameters.algorithm.rawValue, digits: account.parameters.digits,
                                    period: account.parameters.period,
                                    created: Int(account.createdAt.timeIntervalSince1970))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(attributes)) ?? Data()
    }

    /// The account behind an item's attributes. A missing, unreadable or out-of-range blob is not a reason to hide
    /// the item: it is listed as `LuskoOTPAccount.unnamed` with the default parameters (§4.2), so it can be seen and
    /// deleted. `created` falls back to the item's own creation date.
    static func account(id: String, generic: Data?, itemCreated: Date?) -> LuskoOTPAccount {
        let fallbackDate = itemCreated ?? Date(timeIntervalSince1970: 0)
        guard let generic, let attributes = try? JSONDecoder().decode(Attributes.self, from: generic),
              attributes.v == attributeVersion,
              let algorithm = LuskoOTPAlgorithm(rawValue: attributes.alg) else {
            return LuskoOTPAccount(id: id, issuer: LuskoOTPAccount.unnamed, accountName: "", parameters: .default,
                                   createdAt: fallbackDate)
        }
        let parameters = LuskoOTPParameters(algorithm: algorithm, digits: attributes.digits, period: attributes.period)
        guard parameters.isValid else {
            return LuskoOTPAccount(id: id, issuer: LuskoOTPAccount.unnamed, accountName: "", parameters: .default,
                                   createdAt: fallbackDate)
        }
        return LuskoOTPAccount(id: id, issuer: attributes.issuer, accountName: attributes.account,
                               parameters: parameters, createdAt: Date(timeIntervalSince1970: TimeInterval(attributes.created)))
    }

    /// Statuses that mean the person (or the Keychain's own prompt) said no, as opposed to something broken.
    static func isDenial(_ status: OSStatus) -> Bool {
        status == errSecUserCanceled || status == errSecAuthFailed || status == errSecInteractionNotAllowed
    }
}

final class LuskoKeychainOTPStore: LuskoOTPSecretStoring {
    let service: String

    init(service: String) { self.service = service }

    private func error(for status: OSStatus) -> LuskoOTPStoreError {
        LuskoOTPKeychainSpec.isDenial(status) ? .denied : .keychain(status: status)
    }

    func list() throws -> [LuskoOTPAccount] {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(LuskoOTPKeychainSpec.listQuery(service: service) as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw error(for: status) }
        let rows = (result as? [[String: Any]]) ?? []
        let accounts: [LuskoOTPAccount] = rows.compactMap { row in
            guard let id = row[kSecAttrAccount as String] as? String else { return nil }
            return LuskoOTPKeychainSpec.account(id: id, generic: row[kSecAttrGeneric as String] as? Data,
                                                itemCreated: row[kSecAttrCreationDate as String] as? Date)
        }
        return accounts.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    func secret(for id: String) throws -> LuskoOTPSecret? {
        var query = LuskoOTPKeychainSpec.identity(service: service, account: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw error(for: status) }
        return LuskoOTPSecret(bytes: data)
    }

    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount {
        guard draft.parameters.isValid, LuskoOTPSecret.byteRange.contains(draft.secret.bytes.count) else {
            throw LuskoOTPStoreError.invalid
        }
        // A duplicate UUID is not going to happen, but §9 says one retry with a new one.
        for attempt in 0..<2 {
            let account = LuskoOTPAccount(id: UUID().uuidString, issuer: draft.issuer, accountName: draft.accountName,
                                          parameters: draft.parameters,
                                          createdAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
            let item = LuskoOTPKeychainSpec.newItem(service: service, account: account, secret: draft.secret)
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecSuccess { return account }
            if status == errSecDuplicateItem, attempt == 0 { continue }
            throw error(for: status)
        }
        throw LuskoOTPStoreError.keychain(status: errSecDuplicateItem)
    }

    /// Rewrites `kSecAttrGeneric` only. The key bytes are not in the update, so they cannot change.
    func update(_ account: LuskoOTPAccount) throws {
        guard account.parameters.isValid else { throw LuskoOTPStoreError.invalid }
        let status = SecItemUpdate(LuskoOTPKeychainSpec.identity(service: service, account: account.id) as CFDictionary,
                                   [kSecAttrGeneric as String: LuskoOTPKeychainSpec.encode(account)] as CFDictionary)
        if status == errSecItemNotFound { throw LuskoOTPStoreError.notFound }
        guard status == errSecSuccess else { throw error(for: status) }
    }

    func delete(id: String) throws {
        let status = SecItemDelete(LuskoOTPKeychainSpec.identity(service: service, account: id) as CFDictionary)
        if status == errSecItemNotFound { throw LuskoOTPStoreError.notFound }
        guard status == errSecSuccess else { throw error(for: status) }
    }
}
