// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 (docs/lusko/WPH-MEGA-MOUNT.md §3.2). The sign-in half of "Add a MEGA mount":
//
//   * `LuskoCloudMegaConnecting`: the BLOCKING seam `LuskoCloudSetupSession` calls (it runs off the
//     main thread, like every rc call it makes).
//   * `LuskoMegaSetupConnector`: the logic, on `LuskoMegaAccount` and `LuskoMegaLoginFlow`, so the
//     steps and strings are the ones Capture+'s sheet already uses. No password or code is stored
//     here: they go to the login flow, which hands them to the SDK and stores only the session.
//
// The three ways in:
//   1. No password: use the session that is already there. The SDK is signed in (Capture+ did it)
//      or the Keychain holds a session for this email, so adding the mount is one click.
//   2. Email and password: `LuskoMegaAccount.signIn`. MEGA answers `needsCode` for a 2FA account;
//      the sheet asks for the code and calls again with it (`needsCode` -> `wrongCode` -> `signedIn`).
//   3. A different account while a mount holds the current one: refused (`otherAccount`).
//
// TEST-LINKED and PURE (no SDK).

import Foundation

enum LuskoCloudMegaSignIn: Equatable, Sendable {
    case signedIn(account: String)
    case needsCode
    case wrongCode
    case wrongPassword
    /// No password was given and no stored session can stand in for it.
    case needsPassword
    /// A mount holds another MEGA account. Unmount it first.
    case otherAccount(current: String)
    case failed(LuskoMegaError)
}

protocol LuskoCloudMegaConnecting: AnyObject {
    /// `password` nil means "use the existing session". Blocks.
    func signIn(email: String, password: String?, code: String?) -> LuskoCloudMegaSignIn
    /// Waits for the node tree (EventNodesCurrent). False when it did not arrive in time. Blocks.
    func waitUntilReady() -> Bool
}

final class LuskoMegaSetupConnector: @unchecked Sendable {
    private let owner: LuskoMegaAccount
    private let readyTimeout: TimeInterval

    init(owner: LuskoMegaAccount, readyTimeout: TimeInterval = 180) {
        self.owner = owner
        self.readyTimeout = readyTimeout
    }

    func signIn(email rawEmail: String, password: String?, code: String?) async -> LuskoCloudMegaSignIn {
        let key = LuskoMegaKeychainSpec.account(forEmail: rawEmail)
        guard let password, !password.isEmpty else { return await useExistingSession(key) }
        switch await owner.signIn(email: key, password: password, code: code) {
        case .otherAccount(let current):
            return .otherAccount(current: current)
        case .step(let step):
            switch step {
            case .signedIn(let email):    return .signedIn(account: LuskoMegaKeychainSpec.account(forEmail: email))
            case .needsCode:              return .needsCode
            case .wrongCode:              return .wrongCode
            case .wrongPassword:          return .wrongPassword
            case .failed(let error):      return .failed(error)
            }
        }
    }

    /// Case 1: the SDK is signed in as `key`, or the Keychain can resume it.
    private func useExistingSession(_ key: String) async -> LuskoCloudMegaSignIn {
        if let current = await owner.signedInAccount() {
            let currentKey = LuskoMegaKeychainSpec.account(forEmail: current)
            if currentKey == key { return .signedIn(account: key) }
            // Someone else is signed in. A password would replace that session (unless a mount holds
            // it); without one there is nothing to do but ask for it.
            return owner.isHeldByMount(account: currentKey) ? .otherAccount(current: currentKey) : .needsPassword
        }
        guard owner.hasStoredSession(account: key) else { return .needsPassword }
        switch await owner.ensureSignedIn(account: key) {
        case .success:
            return .signedIn(account: key)
        case .failure(let error):
            switch error {
            case .notSignedIn, .sessionExpired: return .needsPassword
            default:                            return .failed(error)
            }
        }
    }

    func waitUntilReady() async -> Bool {
        let client = owner.liveClient()
        let limit = readyTimeout
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do { try await client.waitUntilReady(); return true } catch { return false }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}

/// Runs the async connector for the setup session, which is synchronous and off the main thread.
final class LuskoMegaBlockingConnector: LuskoCloudMegaConnecting, @unchecked Sendable {
    private let connector: LuskoMegaSetupConnector

    init(connector: LuskoMegaSetupConnector) {
        self.connector = connector
    }

    func signIn(email: String, password: String?, code: String?) -> LuskoCloudMegaSignIn {
        Self.wait { await self.connector.signIn(email: email, password: password, code: code) }
            ?? .failed(.server(code: -1))
    }

    func waitUntilReady() -> Bool {
        Self.wait { await self.connector.waitUntilReady() } ?? false
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }

    private static func wait<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T? {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task {
            box.value = await body()
            done.signal()
        }
        done.wait()
        return box.value
    }
}
