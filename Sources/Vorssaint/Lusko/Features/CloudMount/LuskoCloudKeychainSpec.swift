// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The config passphrase's Keychain item and the rule for minting
// one (docs/lusko/WPH-CLOUD-MOUNT.md §6.1, port of Stash `keychain.rs`
// `load_or_create`).
//
// THE RULE: a new passphrase is created ONLY when the read reports
// `errSecItemNotFound`. Any other read failure (a locked keychain, an ACL refusal,
// anything) refuses. Minting a key over a failed read would orphan the existing
// encrypted rclone config, because the old key would be gone.
//
// TEST-LINKED. The decision is pure over `LuskoCloudKeychainStoring`, so the rule
// is tested without a keychain. The real `SecItem*` adapter is in Live/
// (`LuskoCloudKeychain.swift`), and it only maps OSStatus to the read enum.
//
// The item: a login-keychain generic password, `synchronizable false`, default
// ACL = Lusko's designated requirement. The passphrase is 32 random bytes,
// base64url-encoded, and goes to rclone on STDIN, never argv.

import Foundation
import Security

enum LuskoCloudKeychainSpec {
    /// `errSecItemNotFound`. Pinned to the Security constant by a test.
    static let itemNotFound: Int32 = -25300
    static let account = "rclone-config"
    static let label = "Lusko — Cloud Mount config key"
    static let passphraseByteCount = 32

    /// The attributes that identify the item. Used for read, and for the add.
    static func identity(service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    /// The attributes written when the item is first added.
    static func newItem(service: String, passphrase: Data) -> [String: Any] {
        var item = identity(service: service)
        item[kSecAttrLabel as String] = label
        item[kSecValueData as String] = passphrase
        return item
    }
}

/// What a read of the passphrase item reported. The `OSStatus` is kept for the
/// refusal message only; no rule branches on its value except `itemNotFound`.
enum LuskoCloudKeychainRead: Equatable, Sendable {
    case found(Data)
    case notFound
    case failed(Int32)
}

/// What the create-or-use rule decides.
enum LuskoCloudKeychainDecision: Equatable, Sendable {
    case use(Data)
    case create
    case refuse(Int32)
}

enum LuskoCloudKeychainRule {
    /// The whole rule, as one function. `.create` is returned for `.notFound` ONLY.
    static func decide(_ read: LuskoCloudKeychainRead) -> LuskoCloudKeychainDecision {
        switch read {
        case .found(let passphrase): return .use(passphrase)
        case .notFound:              return .create
        case .failed(let status):    return .refuse(status)
        }
    }
}

/// The seam the Live adapter implements. Tests implement it in memory.
protocol LuskoCloudKeychainStoring: AnyObject {
    func read() -> LuskoCloudKeychainRead
    /// Adds the item. Returns the `OSStatus` (0 on success).
    func add(_ passphrase: Data) -> Int32
}

enum LuskoCloudPassphrase {
    /// base64url without padding. Pure, so a test can pin the alphabet.
    static func base64URL(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// A fresh passphrase from `randomBytes`, which the caller supplies so a test
    /// can pin the output. The Live adapter supplies `SecRandomCopyBytes`.
    static func generate(randomBytes: (Int) -> [UInt8]) -> Data {
        Data(base64URL(randomBytes(LuskoCloudKeychainSpec.passphraseByteCount)).utf8)
    }

    enum LoadError: Error, Equatable {
        /// The read failed for a reason other than "not there". Nothing was written.
        case refused(Int32)
        /// The add after a `notFound` failed. Nothing is retried, and nothing else is written.
        case addFailed(Int32)
    }

    /// Returns the existing passphrase, or creates one exactly when the rule says so.
    static func loadOrCreate(store: LuskoCloudKeychainStoring,
                             generate: () -> Data) throws -> Data {
        switch LuskoCloudKeychainRule.decide(store.read()) {
        case .use(let passphrase):
            return passphrase
        case .refuse(let status):
            throw LoadError.refused(status)
        case .create:
            let fresh = generate()
            let status = store.add(fresh)
            guard status == 0 else { throw LoadError.addFailed(status) }
            return fresh
        }
    }
}
