// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M1 (docs/lusko/WPH-MEGA-MOUNT.md §3.1). The one owner of the MEGA account in this
// process: one client (so one MEGASdk, one node cache and one Keychain session), one sign-in
// flow, and a registry of the consumers that rely on that session.
//
//   * `capturePlus` claims the accounts its MEGA destinations use. It never blocks anything.
//   * `cloudMount(id)` claims the account while a mount is up. Sign-out and sign-in to a
//     different account are refused while one is, and sign-out first asks the mount to unmount.
//
// TEST-LINKED and PURE: it sees only `LuskoMegaClient` and `LuskoMegaSessionStoring`. The live
// service (`Live/LuskoMegaService.swift`) owns one instance and wires the real SDK client in.

import Foundation

/// Who relies on the shared MEGA session.
enum LuskoMegaConsumer: Hashable, Sendable {
    /// A Capture+ MEGA destination uses the account (never blocks sign-out).
    case capturePlus
    /// A Cloud Mount MEGA mount uses the account (blocks sign-out and account switches).
    case cloudMount(id: String)
}

/// One consumer's use of one account. A consumer that can hold a live mount supplies `unmount`,
/// which the owner calls before sign-out. It returns false to refuse (the mount is busy).
struct LuskoMegaClaim: Sendable {
    let consumer: LuskoMegaConsumer
    /// Normalised account key (`LuskoMegaKeychainSpec.account(forEmail:)`).
    let account: String
    let unmount: (@Sendable () async -> Bool)?
}

/// Outcome of `LuskoMegaAccount.signIn`.
enum LuskoMegaAccountSignIn: Equatable, Sendable {
    /// The sign-in ran; the login flow's step is the answer.
    case step(LuskoMegaLoginStep)
    /// A mount holds `current`, so the session is not replaced (*Unmount MEGA first*).
    case otherAccount(current: String)
}

/// Outcome of `LuskoMegaAccount.signOut`.
enum LuskoMegaAccountSignOut: Equatable, Sendable {
    case signedOut
    /// A consumer refused to unmount, so the session is kept.
    case refused(LuskoMegaConsumer)
}

final class LuskoMegaAccount: @unchecked Sendable {
    private struct ClaimKey: Hashable {
        let consumer: LuskoMegaConsumer
        let account: String
    }

    private let lock = NSLock()
    private let makeClient: @Sendable () -> LuskoMegaClient
    private let store: LuskoMegaSessionStoring
    private let basePath: URL?
    /// Built once and reused by every consumer. Dropped only after sign-out, because the SDK's
    /// cache directory is removed then and a fresh client must be built.
    private var client: LuskoMegaClient?
    private var claims: [ClaimKey: LuskoMegaClaim] = [:]
    private(set) var clientBuilds = 0

    /// `basePath` is the SDK's base path (removed on sign-out). `makeClient` runs at most once
    /// between sign-outs, so the process keeps one SDK.
    init(store: LuskoMegaSessionStoring, basePath: URL?, makeClient: @escaping @Sendable () -> LuskoMegaClient) {
        self.store = store
        self.basePath = basePath
        self.makeClient = makeClient
    }

    // MARK: Registry

    /// Records (or replaces) a consumer's claim on an account.
    func claim(_ claim: LuskoMegaClaim) {
        lock.lock(); defer { lock.unlock() }
        claims[ClaimKey(consumer: claim.consumer, account: claim.account)] = claim
    }

    /// Removes one claim.
    func release(_ consumer: LuskoMegaConsumer, account rawAccount: String) {
        lock.lock(); defer { lock.unlock() }
        claims.removeValue(forKey: ClaimKey(consumer: consumer, account: LuskoMegaKeychainSpec.account(forEmail: rawAccount)))
    }

    /// Replaces every claim a consumer holds with `accounts`. Used by Capture+, whose claims follow its config.
    func replaceClaims(of consumer: LuskoMegaConsumer, accounts: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        claims = claims.filter { $0.key.consumer != consumer }
        for raw in accounts {
            let key = LuskoMegaKeychainSpec.account(forEmail: raw)
            claims[ClaimKey(consumer: consumer, account: key)] = LuskoMegaClaim(consumer: consumer, account: key, unmount: nil)
        }
    }

    /// Every claim on `rawAccount`, in a stable order (mounts first, so they unmount before anything else).
    func claims(on rawAccount: String) -> [LuskoMegaClaim] {
        let key = LuskoMegaKeychainSpec.account(forEmail: rawAccount)
        lock.lock(); defer { lock.unlock() }
        return claims.values.filter { $0.account == key }.sorted { lhs, rhs in
            func rank(_ consumer: LuskoMegaConsumer) -> Int { if case .cloudMount = consumer { return 0 }; return 1 }
            return rank(lhs.consumer) < rank(rhs.consumer)
        }
    }

    /// The consumers currently registered, for status and tests.
    var consumers: Set<LuskoMegaConsumer> {
        lock.lock(); defer { lock.unlock() }
        return Set(claims.keys.map(\.consumer))
    }

    /// True when a Cloud Mount holds the account. Capture+ alone does not count.
    func isHeldByMount(account rawAccount: String) -> Bool {
        claims(on: rawAccount).contains { if case .cloudMount = $0.consumer { return true }; return false }
    }

    /// Whether the Capture+ uninstall offer may remove this account's sign-in. A mount keeps it.
    func canRemoveSessionAfterUninstall(account rawAccount: String) -> Bool {
        !isHeldByMount(account: rawAccount)
    }

    // MARK: Client

    /// The process's one client, built on first use.
    func liveClient() -> LuskoMegaClient {
        lock.lock(); defer { lock.unlock() }
        if let client { return client }
        let created = makeClient()
        clientBuilds += 1
        client = created
        return created
    }

    /// Forgets the client so the next use builds a fresh one.
    func dropClient() {
        lock.lock(); defer { lock.unlock() }
        client = nil
    }

    func loginFlow() -> LuskoMegaLoginFlow {
        LuskoMegaLoginFlow(client: liveClient(), store: store, cachePath: basePath)
    }

    // MARK: Sign in, resume, sign out

    /// Signs in. A different account is refused while a mount holds the current one; otherwise
    /// the earlier account is signed out first (one SDK session at a time).
    func signIn(email: String, password: String, code: String?) async -> LuskoMegaAccountSignIn {
        let wanted = LuskoMegaKeychainSpec.account(forEmail: email)
        if let current = await liveClient().accountEmail() {
            let currentKey = LuskoMegaKeychainSpec.account(forEmail: current)
            if currentKey != wanted {
                if isHeldByMount(account: currentKey) { return .otherAccount(current: currentKey) }
                await loginFlow().signOut(account: currentKey)
                dropClient()
            }
        }
        return .step(await loginFlow().signIn(email: email, password: password, code: code))
    }

    /// Resumes the stored session when the SDK is signed out.
    func ensureSignedIn(account rawAccount: String) async -> Result<Void, LuskoMegaError> {
        if await liveClient().accountEmail() != nil { return .success(()) }
        switch await loginFlow().resume(account: rawAccount) {
        case .success: return .success(())
        case .failure(let error): return .failure(error)
        }
    }

    /// Warm-up hook: resumes the stored session if there is one. Never signs in anything new.
    /// Capture+ calls it 30 s after launch; a MEGA mount-at-launch will call it the same way.
    func warmUp(account rawAccount: String) async -> Bool {
        guard hasStoredSession(account: rawAccount) else { return false }
        if case .success = await loginFlow().resume(account: rawAccount) { return true }
        return false
    }

    /// Signs out. Every mount on the account unmounts first; a refusal stops the sign-out and
    /// keeps the session. Capture+ claims are left for the service to re-sync from its config.
    func signOut(account rawAccount: String) async -> LuskoMegaAccountSignOut {
        let key = LuskoMegaKeychainSpec.account(forEmail: rawAccount)
        for claim in claims(on: key) {
            guard let unmount = claim.unmount else { continue }
            guard await unmount() else { return .refused(claim.consumer) }
            release(claim.consumer, account: key)
        }
        await loginFlow().signOut(account: key)
        dropClient()
        return .signedOut
    }

    /// True when a session for this account is stored. Reads the store only: it never builds the SDK client.
    func hasStoredSession(account rawAccount: String) -> Bool {
        let value = try? store.read(account: LuskoMegaKeychainSpec.account(forEmail: rawAccount))
        return (value ?? nil)?.isEmpty == false
    }

    /// The signed-in account, nil when signed out.
    func signedInAccount() async -> String? {
        await liveClient().accountEmail()
    }
}
