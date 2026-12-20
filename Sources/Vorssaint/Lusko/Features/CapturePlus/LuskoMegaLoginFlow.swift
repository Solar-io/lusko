// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. Sign in, resume and sign out (docs/lusko/WPG-SHOTTR.md
// §5.3.5, §5.3.6, MC1, MC5, MC10, MC14).
//
// TEST-LINKED and PURE: it sees only `LuskoMegaClient` and
// `LuskoMegaSessionStoring`. The guarantees:
//
//   * THE PASSWORD GOES TO THE CLIENT AND NOWHERE ELSE. The only value written
//     to the store is the session string the client returns. The password and
//     the code are registered with `LuskoRedaction` for the length of the call,
//     so even a log line that quotes them is scrubbed.
//   * A DEAD SESSION IS DELETED. `.sessionExpired` on resume removes the
//     Keychain item before the result is returned, so nothing keeps trying it.
//   * A WRONG CODE IS A WRONG CODE. -5 after a code is `.wrongCode`, not
//     `.wrongPassword` (LuskoMegaErrorMapper).
//   * SIGN OUT LEAVES NOTHING: the session is invalidated, the Keychain item
//     deleted and the SDK's node cache directory removed.

import Foundation

enum LuskoMegaLoginStep: Equatable, Sendable {
    case signedIn(email: String)
    /// MEGA asked for a 2FA code (-26): show the code field and call again.
    case needsCode
    case wrongCode
    case wrongPassword
    case failed(LuskoMegaError)
}

final class LuskoMegaLoginFlow: @unchecked Sendable {
    private let client: LuskoMegaClient
    private let store: LuskoMegaSessionStoring
    private let cachePath: URL?

    /// `cachePath` is the SDK's base path; it is removed on sign out.
    init(client: LuskoMegaClient, store: LuskoMegaSessionStoring, cachePath: URL?) {
        self.client = client
        self.store = store
        self.cachePath = cachePath
    }

    // MARK: Sign in

    func signIn(email rawEmail: String, password: String, code: String?) async -> LuskoMegaLoginStep {
        let email = LuskoMegaKeychainSpec.account(forEmail: rawEmail)
        let pin = code?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usablePin = (pin?.isEmpty == false) ? pin : nil
        LuskoRedaction.register(password)
        if let usablePin { LuskoRedaction.register(usablePin) }
        defer {
            LuskoRedaction.unregister(password)
            if let usablePin { LuskoRedaction.unregister(usablePin) }
        }
        LuskoCapturePlusLog.line("mega sign-in started for \(email)")
        do {
            let session = try await client.login(email: email, password: password, pin: usablePin)
            // The session is the ONLY thing that is stored. Not the password,
            // not the code.
            try store.write(session.token, account: LuskoMegaKeychainSpec.account(forEmail: session.email))
            LuskoCapturePlusLog.line("mega sign-in ok for \(session.email)")
            return .signedIn(email: LuskoMegaKeychainSpec.account(forEmail: session.email))
        } catch let error as LuskoMegaError {
            LuskoCapturePlusLog.line("mega sign-in failed: \(error)")
            switch error {
            case .twoFactorRequired: return .needsCode
            case .wrongCode: return .wrongCode
            case .wrongPassword: return .wrongPassword
            default: return .failed(error)
            }
        } catch {
            LuskoCapturePlusLog.line("mega sign-in failed: keychain")
            return .failed(.server(code: -1))
        }
    }

    // MARK: Resume

    /// Signs the SDK in from the stored session. A dead session is deleted.
    func resume(account rawAccount: String) async -> Result<String, LuskoMegaError> {
        let account = LuskoMegaKeychainSpec.account(forEmail: rawAccount)
        let stored: String?
        do { stored = try store.read(account: account) } catch { return .failure(.notSignedIn) }
        guard let token = stored, !token.isEmpty else { return .failure(.notSignedIn) }
        do {
            let session = try await client.resume(sessionToken: token)
            return .success(LuskoMegaKeychainSpec.account(forEmail: session.email))
        } catch let error as LuskoMegaError {
            if error == .sessionExpired {
                try? store.delete(account: account)
                LuskoCapturePlusLog.line("mega session expired for \(account); stored session deleted")
            }
            return .failure(error)
        } catch {
            return .failure(.server(code: -1))
        }
    }

    // MARK: Sign out

    func signOut(account rawAccount: String) async {
        let account = LuskoMegaKeychainSpec.account(forEmail: rawAccount)
        await client.logout()
        try? store.delete(account: account)
        if let cachePath { try? FileManager.default.removeItem(at: cachePath) }
        LuskoCapturePlusLog.line("mega signed out \(account)")
    }

    /// True when a session for this account is stored (no network).
    func hasStoredSession(account rawAccount: String) -> Bool {
        let value = try? store.read(account: LuskoMegaKeychainSpec.account(forEmail: rawAccount))
        return (value ?? nil)?.isEmpty == false
    }
}
