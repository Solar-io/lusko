// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The real Keychain adapter for `LuskoCloudKeychainStoring`
// (docs/lusko/WPH-CLOUD-MOUNT.md §6.1). App-only (`Live/` is outside the test glob).
// It only maps `SecItem*` results onto the pure read enum. The create-or-refuse
// decision is `LuskoCloudPassphrase.loadOrCreate`, which the tests cover.

import Foundation
import Security

final class LuskoCloudKeychain: LuskoCloudKeychainStoring {
    private let service: String

    init(service: String) {
        self.service = service
    }

    func read() -> LuskoCloudKeychainRead {
        var query = LuskoCloudKeychainSpec.identity(service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .notFound }
        guard status == errSecSuccess, let data = item as? Data else { return .failed(status) }
        return .found(data)
    }

    func add(_ passphrase: Data) -> Int32 {
        SecItemAdd(LuskoCloudKeychainSpec.newItem(service: service, passphrase: passphrase) as CFDictionary, nil)
    }
}

enum LuskoCloudRandom {
    /// Cryptographically random bytes. Fails closed: a zero-filled passphrase
    /// would silently encrypt the config with a known key, so a failed source stops the process.
    static func bytes(_ count: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &out)
        precondition(status == errSecSuccess, "Cloud Mount: no secure random source (\(status))")
        return out
    }
}
