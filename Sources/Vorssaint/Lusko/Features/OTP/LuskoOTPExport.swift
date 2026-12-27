// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the encrypted export file, the one way the keys leave the Keychain. TEST-LINKED.
//
// A JSON envelope: PBKDF2-HMAC-SHA256 over the person's passphrase, then AES-256-GCM over the accounts. A wrong
// passphrase and a changed file fail the same way (GCM authentication). The passphrase is never stored.

import CommonCrypto
import CryptoKit
import Foundation
import Security

enum LuskoOTPExport {
    static let format = "lusko-otp-export"
    static let fileName = "Lusko one-time codes.luskocodes"
    static let minimumPassphraseLength = 12
    static let iterations = 600_000
    static let maxBytes = 1 << 20

    enum Failure: Error, Equatable {
        case notAnExport
        case newerVersion
        /// The passphrase is wrong, or the file was changed.
        case cannotOpen
        case failed
    }

    private struct Envelope: Codable {
        var format: String
        var v: Int
        var iterations: Int
        var salt: Data
        var box: Data
    }

    private struct Entry: Codable {
        var issuer: String
        var account: String
        var alg: String
        var digits: Int
        var period: Int
        var key: Data
    }

    static func seal(_ drafts: [LuskoOTPDraft], passphrase: String, iterations: Int = iterations) throws -> Data {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Failure.failed }
        let entries = drafts.map {
            Entry(issuer: $0.issuer, account: $0.accountName, alg: $0.parameters.algorithm.rawValue,
                  digits: $0.parameters.digits, period: $0.parameters.period, key: $0.secret.bytes)
        }
        let key = try derive(passphrase, salt: salt, iterations: iterations)
        guard let box = try AES.GCM.seal(JSONEncoder().encode(entries), using: key).combined else {
            throw Failure.failed
        }
        return try JSONEncoder().encode(Envelope(format: format, v: 1, iterations: iterations, salt: salt, box: box))
    }

    /// Why `data` is not a file this build can try a passphrase on, or nil.
    static func check(_ data: Data) -> Failure? {
        do { _ = try envelope(data); return nil } catch { return (error as? Failure) ?? .notAnExport }
    }

    static func open(_ data: Data, passphrase: String) throws -> LuskoOTPImportBatch {
        let envelope = try envelope(data)
        let key = try derive(passphrase, salt: envelope.salt, iterations: envelope.iterations)
        guard let box = try? AES.GCM.SealedBox(combined: envelope.box),
              let plain = try? AES.GCM.open(box, using: key) else { throw Failure.cannotOpen }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: plain) else { throw Failure.notAnExport }
        let drafts = try entries.map { entry -> LuskoOTPDraft in
            guard let algorithm = LuskoOTPAlgorithm(rawValue: entry.alg) else { throw Failure.notAnExport }
            let parameters = LuskoOTPParameters(algorithm: algorithm, digits: entry.digits, period: entry.period)
            guard parameters.isValid, LuskoOTPSecret.byteRange.contains(entry.key.count) else {
                throw Failure.notAnExport
            }
            return LuskoOTPDraft(issuer: entry.issuer, accountName: entry.account, parameters: parameters,
                                 secret: LuskoOTPSecret(bytes: entry.key))
        }
        return LuskoOTPImportBatch(drafts: drafts)
    }

    private static func envelope(_ data: Data) throws -> Envelope {
        guard data.count <= maxBytes, let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.format == format else { throw Failure.notAnExport }
        guard envelope.v == 1 else { throw Failure.newerVersion }
        // Bounded, so a crafted file cannot keep the Mac busy for hours.
        guard (1...5_000_000).contains(envelope.iterations) else { throw Failure.notAnExport }
        return envelope
    }

    private static func derive(_ passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        var key = [UInt8](repeating: 0, count: 32)
        let text = passphrase.precomposedStringWithCanonicalMapping
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, text.utf8.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                 &key, key.count)
        }
        guard status == Int32(kCCSuccess) else { throw Failure.failed }
        return SymmetricKey(data: key)
    }
}
