// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Uninstall completely" and the Keychain. Every secret Lusko stores there lives outside every folder the
// uninstall removes, and some can be someone's only way into an account: kept unless the person chooses otherwise.

import Foundation
import Security

/// Whole Keychain services, seen without ever reading a secret.
protocol LuskoSecretServices {
    /// False only when the Keychain says there is nothing there.
    func mayHold(service: String) -> Bool
    /// True only when nothing is left.
    func deleteAll(service: String) -> Bool
}

struct LuskoKeychainSecretServices: LuskoSecretServices {
    private func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    func mayHold(service: String) -> Bool {
        SecItemCopyMatching(query(service) as CFDictionary, nil) != errSecItemNotFound
    }

    func deleteAll(service: String) -> Bool {
        // The login keychain may take one item per call. The bound stops a delete that never takes.
        for _ in 0..<1000 {
            let status = SecItemDelete(query(service) as CFDictionary)
            if status == errSecItemNotFound { return true }
            if status != errSecSuccess { break }
        }
        return false
    }
}

enum LuskoSecretsUninstall {
    enum Kind: CaseIterable {
        case oneTimeCodes, aiKeys, megaSignIn, cloudMountKey
    }

    /// Where one kind is kept, including what a Mixer build left behind after its items were copied over.
    static func services(_ kind: Kind, developerBuild: Bool) -> [String] {
        let id = LuskoMigration.currentPrefix + (developerBuild ? ".dev" : "")
        func withLegacy(_ current: String) -> [String] {
            guard let legacy = LuskoMigration.legacyBundleID(for: id) else { return [current] }
            return [current, legacy + current.dropFirst(id.count)]
        }
        switch kind {
        case .oneTimeCodes: return [LuskoOTPKeychainSpec.service(developerBuild: developerBuild)]  // Mixer had none
        case .aiKeys: return withLegacy(LuskoAIKeychainSpec.service(developerBuild: developerBuild))
        case .megaSignIn: return withLegacy(LuskoMegaKeychainSpec.service(developerBuild: developerBuild))
        case .cloudMountKey: return withLegacy(id + ".cloud")
        }
    }

    /// The kinds the uninstall question has to name.
    static func present(in keychain: LuskoSecretServices, developerBuild: Bool) -> [Kind] {
        Kind.allCases.filter { services($0, developerBuild: developerBuild).contains(where: keychain.mayHold) }
    }

    /// Deletes every one. True only when none is left; one that will not go does not stop the others.
    static func deleteAll(from keychain: LuskoSecretServices, developerBuild: Bool) -> Bool {
        Kind.allCases.flatMap { services($0, developerBuild: developerBuild) }
            .map(keychain.deleteAll).allSatisfy { $0 }
    }
}
