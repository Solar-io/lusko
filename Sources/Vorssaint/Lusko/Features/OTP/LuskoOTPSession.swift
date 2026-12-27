// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §5.3, §7.1): what the panel and the Settings page are allowed to see, and when.
// The decisions of the Live service, with the system left out: the store, the authenticator, the clock, the order
// file and the "something relocked" reaction are all passed in, so a test runs the shipped logic with a counting
// store and a fake authenticator. TEST-LINKED, Foundation only. MAIN-ACTOR ISOLATED: every method, including the
// async ones, runs on the main thread, and every `await` resumes there. Without that, the end of an unlock (which
// writes the policy and the keys) ran on a pool thread and raced the panel's once-a-second `tick()` and `rows()`.
//
//   * A LOCKED PANEL TOUCHES NO KEY, AND NO ACCOUNT. Accounts are listed and keys read only while the panel is
//     visible and unlocked. `rows()` is empty otherwise, so a locked panel cannot show an issuer, an account name,
//     a count or a code.
//   * KEYS ARE IN MEMORY ONLY WHILE VISIBLE AND UNLOCKED. Closing the panel and every relock drops them.
//   * AN AUTHENTICATION THAT FINISHES AFTER A RELOCK DOES NOT UNLOCK. Each relock bumps `generation`; a result
//     that was started under an older one is discarded.
//   * THE GUARDED ACTIONS (delete, edit, turn the lock off, lengthen the window) AUTHENTICATE INSIDE THE CALL, so a
//     view that forgets to ask cannot skip it.

import Foundation

/// One line of the panel.
struct LuskoOTPRow: Equatable, Identifiable {
    let account: LuskoOTPAccount
    /// nil when the key is not in the Keychain: the row says so and cannot be copied.
    let code: String?
    /// Seconds until `code` changes.
    let remaining: Int

    var id: String { account.id }
    var groupedCode: String? { code.map(LuskoOTPCode.grouped) }
}

/// How a failed `canEvaluatePolicy` probe maps to a result. Only "no passcode set" is `.unavailable`, the one case
/// where there is nothing to authenticate with and the lock may be switched off without a prompt. Every other
/// error (lockout, not interactive, cancel, unknown) is `.failed`, so the lock stays on.
enum LuskoOTPAuthMapping {
    static let localAuthenticationDomain = "com.apple.LocalAuthentication"
    /// `LAError.passcodeNotSet`.
    static let passcodeNotSetCode = -5

    static func probeFailure(domain: String?, code: Int?) -> LuskoOTPAuthResult {
        if domain == localAuthenticationDomain, code == passcodeNotSetCode {
            return .unavailable(reason: LuskoOTPStrings.noPasscode)
        }
        return .failed
    }
}

enum LuskoOTPPanelState: Equatable {
    /// Shows a lock and nothing else.
    case locked
    /// The Keychain refused: a banner and Retry.
    case keychainDenied
    case empty
    case list
}

@MainActor
final class LuskoOTPSession {
    private let store: LuskoOTPSecretStoring
    private let authenticator: LuskoOTPAuthenticating
    private let orderFile: LuskoOTPOrderFile
    private let readSettings: () -> LuskoOTPLockSettings
    private let now: () -> Date
    private let relocked: () -> Void

    private(set) var policy: LuskoOTPLockPolicy
    private(set) var panelVisible = false
    private(set) var keychainDenied = false
    /// Bumped by every relock. A result that began under an older value is stale.
    private(set) var generation = 0
    private var authenticating = false

    private var accounts: [LuskoOTPAccount] = []
    private var secrets: [String: LuskoOTPSecret] = [:]
    private var missing: Set<String> = []

    /// Called with `true` before the system authentication dialog is put up and `false` after, so the panel can be
    /// kept open while the dialog takes key (§6.3).
    var authenticationHold: ((Bool) -> Void)?

    /// `relocked` runs on every relock: the Live service clears our pasteboard copy there.
    init(store: LuskoOTPSecretStoring, authenticator: LuskoOTPAuthenticating, orderFile: LuskoOTPOrderFile,
         settings: @escaping () -> LuskoOTPLockSettings, now: @escaping () -> Date = Date.init,
         relocked: @escaping () -> Void = {}) {
        self.store = store
        self.authenticator = authenticator
        self.orderFile = orderFile
        self.readSettings = settings
        self.now = now
        self.relocked = relocked
        self.policy = LuskoOTPLockPolicy(settings: settings())
    }

    // MARK: State

    var isUnlocked: Bool { policy.isUnlocked(now: now()) }

    /// Keys are held and codes shown only in this state.
    var isReadable: Bool { panelVisible && isUnlocked }

    var panelState: LuskoOTPPanelState {
        guard isUnlocked else { return .locked }
        if keychainDenied { return .keychainDenied }
        return accounts.isEmpty ? .empty : .list
    }

    /// The panel's rows at the current time. Empty unless the panel is visible and unlocked.
    func rows() -> [LuskoOTPRow] {
        guard isReadable else { return [] }
        let date = now()
        return accounts.map { account in
            let remaining = LuskoOTPCode.remaining(parameters: account.parameters, at: date)
            guard let secret = secrets[account.id] else {
                return LuskoOTPRow(account: account, code: nil, remaining: remaining)
            }
            return LuskoOTPRow(account: account,
                               code: LuskoOTPCode.totp(secret: secret, parameters: account.parameters, at: date),
                               remaining: remaining)
        }
    }

    /// The text to put on the pasteboard for a row: its current code, only while readable and only with a key.
    func codeToCopy(id: String) -> String? {
        guard isReadable, let row = rows().first(where: { $0.id == id }) else { return nil }
        return row.code
    }

    // MARK: Panel life

    func panelOpened() {
        panelVisible = true
        refreshSettings()
        loadIfReadable()
    }

    func panelClosed() {
        panelVisible = false
        dropSecrets()
        if policy.panelClosed(now: now()) { relock() }
    }

    /// Once a second while the panel is visible, and on any wake-up.
    func tick() {
        if policy.tick(now: now()) { relock() }
        guard panelVisible else { return }
        refreshSettings()
        // A key the Keychain could not give yet gets another try only through `retry()`.
    }

    /// The Keychain banner's Retry.
    func retry() {
        keychainDenied = false
        loadIfReadable()
    }

    func handle(_ event: LuskoOTPLockEvent) {
        _ = policy.event(event)
        relock()
    }

    /// Picks up preferences changed elsewhere (Settings, `defaults`). Turning the lock on locks.
    func refreshSettings() {
        let wasUnlocked = isUnlocked
        policy.apply(readSettings())
        // Turning the lock on drops what was readable only because it was off.
        if wasUnlocked, !isUnlocked { relock() }
    }

    // MARK: Unlock

    /// Authenticates for the panel. A result that arrives after a relock or after the panel closed is dropped.
    @discardableResult
    func unlock() async -> LuskoOTPAuthResult {
        refreshSettings()
        if isUnlocked { loadIfReadable(); return .success }
        guard !authenticating else { return .cancelled }
        authenticating = true
        let started = generation
        let result = await authenticate(reason: LuskoOTPStrings.reasonShowCodes)
        authenticating = false
        // Stale: a relock happened meanwhile, or the panel closed (an `.everyOpen` unlock must not outlive it).
        guard started == generation, panelVisible else { return .cancelled }
        if result == .success {
            policy.authenticated(at: now())
            loadIfReadable()
        }
        return result
    }

    /// Authenticates for `action` if it needs it. `true` means go ahead. The one case that goes ahead without a
    /// prompt is turning the lock off on a Mac with nothing to authenticate with (§5.3).
    func authorize(_ action: LuskoOTPGuardedAction) async -> Bool {
        refreshSettings()
        guard policy.needsFreshAuthentication(action, now: now()) else { return true }
        let result = await authenticate(reason: Self.reason(for: action))
        if case .unavailable = result, action == .turnOffLock { return true }
        return result == .success
    }

    private func authenticate(reason: String) async -> LuskoOTPAuthResult {
        authenticationHold?(true)
        defer { authenticationHold?(false) }
        return await authenticator.authenticate(reason: reason)
    }

    private static func reason(for action: LuskoOTPGuardedAction) -> String {
        switch action {
        case .turnOffLock: return LuskoOTPStrings.reasonTurnOffLock
        case .lengthenWindow: return LuskoOTPStrings.reasonLengthenWindow
        case .deleteAccount: return LuskoOTPStrings.reasonDelete
        case .editAccount: return LuskoOTPStrings.reasonEdit
        case .reveal, .addAccount: return LuskoOTPStrings.reasonShowCodes
        case .exportAccounts: return LuskoOTPStrings.reasonExport
        }
    }

    // MARK: Settings page

    /// The accounts in display order, attributes only. No key is read. The Settings page uses this.
    func listAccounts() throws -> [LuskoOTPAccount] {
        LuskoOTPOrder.merge(order: orderFile.load(), accounts: try store.list())
    }

    /// Adding needs no unlock: it grants nothing new (§5.3).
    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount {
        let account = try store.add(draft)
        var ids = LuskoOTPOrder.merge(order: orderFile.load(), accounts: (try? store.list()) ?? [account]).map(\.id)
        if !ids.contains(account.id) { ids.append(account.id) }
        try? orderFile.save(ids)
        reloadIfReadable()
        return account
    }

    /// Whether this exact account (the same issuer, account name and key) is already stored. It answers yes or no
    /// and nothing else. It reads keys, so it works only while the session is unlocked or the caller says the Settings
    /// page was unlocked (`pageRevealed`, the backend's `accountsRevealed`): while locked it returns false and
    /// reads nothing, so it cannot be used to ask which accounts exist. It reads only the keys of
    /// accounts with the same issuer and account name, and keeps none of them.
    func containsExactCopy(of draft: LuskoOTPDraft, pageRevealed: Bool = false) -> Bool {
        guard isUnlocked || pageRevealed, let stored = try? store.list() else { return false }
        return stored.contains { account in
            account.issuer == draft.issuer && account.accountName == draft.accountName
                && (try? store.secret(for: account.id)) == draft.secret
        }
    }

    /// Edits the parameters and names. Authenticates first while the lock is on. `false` means refused.
    func update(_ account: LuskoOTPAccount) async throws -> Bool {
        guard await authorize(.editAccount) else { return false }
        try store.update(account)
        reloadIfReadable()
        return true
    }

    /// Deletes an account and its key. Always authenticates first. `false` means refused.
    func delete(id: String) async throws -> Bool {
        guard await authorize(.deleteAccount) else { return false }
        try store.delete(id: id)
        try? orderFile.save(orderFile.load().filter { $0 != id })
        secrets[id] = nil
        missing.remove(id)
        reloadIfReadable()
        return true
    }

    /// Every account with its key, for the encrypted export. Always authenticates first; nil means refused.
    /// An account whose key is gone fails the whole export, so a file never silently holds less than the list.
    func exportDrafts() async throws -> [LuskoOTPDraft]? {
        guard await authorize(.exportAccounts) else { return nil }
        return try listAccounts().map { account in
            guard let secret = try store.secret(for: account.id) else { throw LuskoOTPStoreError.notFound }
            return LuskoOTPDraft(issuer: account.issuer, accountName: account.accountName,
                                 parameters: account.parameters, secret: secret)
        }
    }

    /// Saves a drag-reorder. Reordering shows and changes nothing secret.
    func saveOrder(_ ids: [String]) throws {
        try orderFile.save(ids)
        reloadIfReadable()
    }

    /// Writes the lock preferences, authenticating first when the change loosens them: turning the lock off, or a
    /// longer window. Tightening goes straight through. `false` means refused and nothing was written.
    func changeLock(to new: LuskoOTPLockSettings, defaults: UserDefaults = .standard) async -> Bool {
        let old = readSettings()
        if old.requireUnlock, !new.requireUnlock {
            guard await authorize(.turnOffLock) else { return false }
        } else if new.requireUnlock, LuskoOTPLockPolicy.lengthens(from: old.window, to: new.window) {
            guard await authorize(.lengthenWindow) else { return false }
        }
        defaults.set(new.requireUnlock, forKey: LuskoOTPDefaults.requireUnlockKey)
        defaults.set(new.window.stored, forKey: LuskoOTPDefaults.lockWindowKey)
        refreshSettings()
        return true
    }

    // MARK: Loading and dropping

    private func reloadIfReadable() {
        guard isReadable else { return }
        accounts = []
        loadIfReadable()
    }

    /// Lists the accounts and reads the keys not yet held. Nothing happens unless visible and unlocked.
    private func loadIfReadable() {
        guard isReadable else { return }
        do {
            accounts = LuskoOTPOrder.merge(order: orderFile.load(), accounts: try store.list())
            let ids = Set(accounts.map(\.id))
            secrets = secrets.filter { ids.contains($0.key) }
            missing.formIntersection(ids)
            for account in accounts where secrets[account.id] == nil && !missing.contains(account.id) {
                if let secret = try store.secret(for: account.id) {
                    secrets[account.id] = secret
                } else {
                    missing.insert(account.id)
                }
            }
            keychainDenied = false
        } catch {
            // A refusal or any Keychain failure: nothing is shown or deleted, and Retry starts over.
            dropSecrets()
            keychainDenied = true
        }
    }

    private func dropSecrets() {
        secrets = [:]
        missing = []
        accounts = []
    }

    private func relock() {
        generation += 1
        dropSecrets()
        authenticator.invalidate()
        relocked()
    }
}
