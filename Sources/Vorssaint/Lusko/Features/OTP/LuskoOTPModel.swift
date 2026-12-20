// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the CONTRACT types (WPO-OTP §4.1) the three tracks share. Foundation only, test-linked.
//
// Rules for every file that uses these:
// - A secret is `LuskoOTPSecret` and nothing else. It prints as "<secret>" however it is formatted or dumped.
// - Errors carry no payload text (no URI, no issuer, no account name, no key), so an error string cannot leak one.
//   They may carry an OSStatus or a count.

import Foundation

enum LuskoOTPAlgorithm: String, Codable, CaseIterable {
    case sha1, sha256, sha512
}

struct LuskoOTPParameters: Codable, Equatable {
    var algorithm: LuskoOTPAlgorithm
    /// 6 or 8.
    var digits: Int
    /// Seconds: 30 or 60.
    var period: Int

    static let allowedDigits = [6, 8]
    static let allowedPeriods = [30, 60]
    static let `default` = LuskoOTPParameters(algorithm: .sha1, digits: 6, period: 30)

    var isValid: Bool {
        LuskoOTPParameters.allowedDigits.contains(digits) && LuskoOTPParameters.allowedPeriods.contains(period)
    }
}

/// The raw key bytes (decoded from base32, never kept as base32 text). Every textual form is "<secret>".
struct LuskoOTPSecret: Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let bytes: Data

    /// RFC 4226 §4 asks for at least 80 bits. The cap is a sanity bound for imports.
    static let byteRange = 10...128

    init(bytes: Data) { self.bytes = bytes }

    var description: String { "<secret>" }
    var debugDescription: String { "<secret>" }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// What the Keychain lists. Never holds a secret.
struct LuskoOTPAccount: Codable, Equatable, Identifiable {
    /// UUID string. It is the Keychain account.
    let id: String
    var issuer: String
    var accountName: String
    var parameters: LuskoOTPParameters
    let createdAt: Date

    /// Shown when the Keychain item's attributes could not be read (WPO-OTP §4.2).
    static let unnamed = "Unnamed account"
}

/// An account on its way in: parsed or typed, not yet stored. Redacts through `LuskoOTPSecret`.
struct LuskoOTPDraft: Equatable {
    var issuer: String
    var accountName: String
    var parameters: LuskoOTPParameters
    var secret: LuskoOTPSecret
}

enum LuskoOTPStoreError: Error, Equatable {
    /// A Security framework status that has no case of its own.
    case keychain(status: Int32)
    /// The user refused the Keychain's access prompt.
    case denied
    case notFound
    /// The draft's parameters or secret length are out of range. Nothing was stored.
    case invalid
}

/// The Keychain-backed store. `LuskoKeychainOTPStore` (Track A) is the real one; `LuskoMemoryOTPStore` is the double.
protocol LuskoOTPSecretStoring: AnyObject {
    /// Attributes only; never reads secret data.
    func list() throws -> [LuskoOTPAccount]
    func secret(for id: String) throws -> LuskoOTPSecret?
    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount
    /// Attributes only; the secret is immutable.
    func update(_ account: LuskoOTPAccount) throws
    func delete(id: String) throws
}

/// In memory, for tests and for the UI until the Keychain store lands. Counts secret reads so a test can prove a
/// locked panel reads none. Not thread-safe: use it from one actor. Lives here, not with the Keychain store, so
/// Track B can build against it before Track A merges.
final class LuskoMemoryOTPStore: LuskoOTPSecretStoring {
    private(set) var secretReads = 0
    private(set) var listCalls = 0
    private var accounts: [LuskoOTPAccount] = []
    private var secrets: [String: LuskoOTPSecret] = [:]

    init() {}

    func list() throws -> [LuskoOTPAccount] {
        listCalls += 1
        return accounts
    }

    func secret(for id: String) throws -> LuskoOTPSecret? {
        secretReads += 1
        return secrets[id]
    }

    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount {
        guard draft.parameters.isValid, LuskoOTPSecret.byteRange.contains(draft.secret.bytes.count) else {
            throw LuskoOTPStoreError.invalid
        }
        let account = LuskoOTPAccount(id: UUID().uuidString, issuer: draft.issuer, accountName: draft.accountName,
                                      parameters: draft.parameters, createdAt: Date())
        accounts.append(account)
        secrets[account.id] = draft.secret
        return account
    }

    func update(_ account: LuskoOTPAccount) throws {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { throw LuskoOTPStoreError.notFound }
        guard account.parameters.isValid else { throw LuskoOTPStoreError.invalid }
        accounts[index] = account
    }

    func delete(id: String) throws {
        guard accounts.contains(where: { $0.id == id }) else { throw LuskoOTPStoreError.notFound }
        accounts.removeAll { $0.id == id }
        secrets[id] = nil
    }
}

// MARK: Import (Track C produces these, Track B shows them)

/// Why a whole import was refused. No payload text.
enum LuskoOTPImportError: Error, Equatable {
    case empty
    case tooLarge
    /// Not an `otpauth:` or `otpauth-migration:` link.
    case notAnOTPLink
    case malformed
    /// HOTP: v1 has none.
    case unsupportedType
    case missingSecret
    /// Not base32.
    case badSecret
    /// Outside `LuskoOTPSecret.byteRange`.
    case secretLength
    case badAlgorithm
    case badDigits
    case badPeriod
}

/// Why one entry of a migration export was left out while the others imported.
enum LuskoOTPSkipReason: Equatable {
    case hotp, md5, badDigits, badSecret, secretLength
}

/// An entry that did not import. `label` is the issuer and name for the review list, never the secret.
struct LuskoOTPSkippedEntry: Equatable {
    var label: String
    var reason: LuskoOTPSkipReason
}

/// One parsed link or one migration QR: what to add and what was skipped. `batchIndex` (zero-based) and
/// `batchSize` are the migration export's own, so the UI can say "batch 1 of 3". Duplicates against the Keychain
/// are marked by the review step, not here. Track C's entry point is
/// `LuskoOTPImport.parse(_ text: String) -> Result<LuskoOTPImportBatch, LuskoOTPImportError>`; the design doc's
/// `[LuskoOTPDraft]` result had nowhere to put skipped entries or the batch position.
struct LuskoOTPImportBatch: Equatable {
    var drafts: [LuskoOTPDraft]
    var skipped: [LuskoOTPSkippedEntry] = []
    var batchIndex: Int? = nil
    var batchSize: Int? = nil
}

// MARK: Authentication (Track A implements, Track B fakes)

enum LuskoOTPAuthResult: Equatable {
    case success
    case cancelled
    case failed
    /// No passcode set, or no way to authenticate. `reason` is shown to the user.
    case unavailable(reason: String)
}

/// The LocalAuthentication gate behind a protocol so the service and the panel run against a fake.
protocol LuskoOTPAuthenticating: AnyObject {
    func authenticate(reason: String) async -> LuskoOTPAuthResult
    /// Drops any cached authentication (relock).
    func invalidate()
}
