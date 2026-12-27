// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §7, Track B): what the panel and the Settings page ask of the rest of the module, as one
// protocol, and its one real implementation over Track A's `LuskoOTPSession` and Track C's `LuskoOTPImport`.
// TEST-LINKED (Foundation only): the test binary drives the shipped adapter over the shipped session, with a
// counting store and a fake authenticator. The app half (the Live service, the QR scanner, LocalAuthentication's
// probe, the pasteboard) comes in through `LuskoOTPSessionBackend.Hooks`, set in `Surface/LuskoOTPSurface.swift`.
//
// Rules for anything that conforms:
// - Nothing here carries a secret. A code is not a secret, but it still prints as "<code>".
// - `panelRows()` is empty unless the panel is visible and unlocked; `listAccounts()` reads attributes only.
// - The guarded changes (`update`, `delete`, `changeLock`) authenticate inside the call. A view cannot skip it.

import Foundation

/// The code an account shows right now. `digits` is what gets copied; `display` is grouped (3+3 or 4+4).
struct LuskoOTPCurrentCode: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let digits: String
    let display: String
    /// Whole seconds until the code changes, 1...period.
    let secondsLeft: Int
    let period: Int

    var description: String { "<code>" }
    var debugDescription: String { "<code>" }
}

enum LuskoOTPCodeState: Equatable {
    case code(LuskoOTPCurrentCode)
    /// The account is listed but its Keychain item has no readable key (WPO-OTP §7.1 "Row: secret missing").
    case keyMissing
}

/// One line of the panel.
struct LuskoOTPPanelRow: Equatable, Identifiable {
    let account: LuskoOTPAccount
    let state: LuskoOTPCodeState
    var id: String { account.id }
}

/// The live check of a key typed by hand, as the person types (WPO-OTP §7.2).
enum LuskoOTPKeyCheck: Equatable {
    case empty
    case valid
    /// Something other than A-Z, 2-7, spaces, dashes and `=` padding.
    case badCharacters
    /// Base32 characters, but a length no key has: part of it is missing.
    case incomplete
    /// Decodes to fewer than 10 bytes.
    case tooShort
    /// Decodes to more than 128 bytes.
    case tooLong

    private static let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz234567 \t\n-=")

    /// Track A's base32 reader decides; this only says which way it went.
    static func of(_ text: String) -> LuskoOTPKeyCheck {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        guard trimmed.allSatisfy(allowed.contains) else { return .badCharacters }
        guard let bytes = LuskoOTPBase32.decode(trimmed) else { return .incomplete }
        if bytes.count < LuskoOTPSecret.byteRange.lowerBound { return .tooShort }
        if bytes.count > LuskoOTPSecret.byteRange.upperBound { return .tooLong }
        return .valid
    }
}

extension LuskoOTPDraft {
    /// A draft from a key typed by hand, or nil when the key is not one (`LuskoOTPKeyCheck.of` says why).
    static func manual(issuer: String, accountName: String, key: String,
                       parameters: LuskoOTPParameters) -> LuskoOTPDraft? {
        guard parameters.isValid, case .success(let secret) = LuskoOTPBase32.secret(from: key) else { return nil }
        return LuskoOTPDraft(issuer: issuer.trimmingCharacters(in: .whitespacesAndNewlines),
                             accountName: accountName.trimmingCharacters(in: .whitespacesAndNewlines),
                             parameters: parameters, secret: secret)
    }
}

/// What a scan of a screen area found, for the add sheet.
enum LuskoOTPScanResult: Equatable {
    case found([LuskoOTPImportBatch])
    /// A QR code, but not an `otpauth:` or `otpauth-migration:` one. It is copied nowhere.
    case notOneTimeCode
    /// An `otpauth` QR code that was refused as a whole.
    case refused(LuskoOTPImportError)
    case nothingFound
    case captureFailed
    case cancelled
    /// Screen Recording is off. Nothing was captured; the system prompt was asked for.
    case needsScreenRecording

    /// Track C's reading of the decoded payloads.
    init(_ outcome: LuskoOTPImport.ScanOutcome) {
        switch outcome {
        case .batches(let batches): self = batches.isEmpty ? .nothingFound : .found(batches)
        case .noCode: self = .nothingFound
        case .notOTP: self = .notOneTimeCode
        case .failed(let error): self = .refused(error)
        }
    }
}

/// Everything the One-time codes surfaces ask of the rest of the module.
@MainActor
protocol LuskoOTPBackend: AnyObject {
    // MARK: Lock

    /// True when codes may be shown now without asking: the lock is off, or the unlock window is still open.
    var isUnlocked: Bool { get }
    /// Shows the system prompt (Touch ID, Apple Watch or the login password).
    func unlock() async -> LuskoOTPAuthResult
    /// nil when this Mac can authenticate. Otherwise the reason it can't, in a plain sentence (WPO-OTP §5.3).
    func authenticationUnavailableReason() -> String?
    /// The panel is on screen (start the ticker, load if unlocked) or gone (drop keys, relock if "every time").
    func panelDidAppear()
    func panelDidDisappear()

    // MARK: Panel

    /// The panel's rows at this moment. Empty while locked. Throws when the Keychain refused.
    func panelRows() throws -> [LuskoOTPPanelRow]
    /// The Keychain banner's Try Again.
    func retryKeychain()
    /// Copies the row's current code concealed, transient and current-host-only, cleared after 30 s (WPO-OTP §6.1).
    /// False when it cannot be copied (locked, key missing).
    func copy(id: String) -> Bool

    // MARK: Settings page

    /// True when the Settings page may list the accounts: the codes are unlocked, or the page was unlocked with
    /// `revealAccounts()` and nothing has relocked since. False while the lock is on and nothing is unlocked.
    var accountsRevealed: Bool { get }
    /// Authenticates for the Settings list. True means it may be shown until the page goes or anything relocks.
    func revealAccounts() async -> Bool
    /// The page is gone: its own unlock ends.
    func settingsDidDisappear()
    /// In the user's order. Attributes only; never reads a key. The page shows them only while `accountsRevealed`.
    func listAccounts() throws -> [LuskoOTPAccount]
    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount
    /// True when an account with the same issuer, account name and key is stored. Yes or no only. Always false while neither the session nor the Settings page is unlocked, and then no key is read.
    func isStored(_ draft: LuskoOTPDraft) -> Bool
    /// Authenticates first while the lock is on. False means refused and nothing changed.
    func update(_ account: LuskoOTPAccount) async throws -> Bool
    /// Always authenticates first. False means refused and nothing was deleted.
    func delete(id: String) async throws -> Bool
    func saveOrder(_ ids: [String]) throws
    /// Authenticates, then reads every key for the encrypted export. nil means refused.
    func exportDrafts() async throws -> [LuskoOTPDraft]?
    /// Authenticates first when the change loosens the lock. False means refused and nothing was written.
    func changeLock(to settings: LuskoOTPLockSettings) async -> Bool

    // MARK: Adding

    func parse(_ text: String) -> Result<LuskoOTPImportBatch, LuskoOTPImportError>
    func scanQRCode() async -> LuskoOTPScanResult
    /// A pasted link was imported. If the clipboard still holds exactly that text, clear it (WPO-OTP §6.2).
    func pastedLinkWasImported(_ text: String)
    /// The clipboard's text when it is an `otpauth://` or `otpauth-migration://` link, else nil. Never anything else.
    func clipboardSetupLink() async -> String?
}

/// The backend the app runs: every decision is `LuskoOTPSession`'s, every parse `LuskoOTPImport`'s.
@MainActor
final class LuskoOTPSessionBackend: LuskoOTPBackend {
    /// What the session cannot do from Foundation. The app sets these to the Live service, the QR scanner,
    /// LocalAuthentication's probe and the pasteboard; a test sets them to recorders.
    struct Hooks {
        /// Runs `session.panelOpened()` (and in the app, the Live service's ticker).
        var panelDidAppear: () -> Void
        var panelDidDisappear: () -> Void
        /// Puts the row's code on the pasteboard. False when there is nothing to copy.
        var copy: (String) -> Bool
        var unavailableReason: () -> String?
        var scan: () async -> LuskoOTPScanResult
        var clearPastedLink: (String) -> Void
        /// The clipboard's text, read off the main thread. The backend keeps only a setup link.
        var clipboardText: () async -> String?
    }

    let session: LuskoOTPSession
    private let hooks: Hooks
    private let defaults: UserDefaults
    /// The session generation the Settings page was unlocked under. Any relock moves the session on, which ends it.
    private var revealedGeneration: Int?

    init(session: LuskoOTPSession, hooks: Hooks, defaults: UserDefaults = .standard) {
        self.session = session
        self.hooks = hooks
        self.defaults = defaults
    }

    var isUnlocked: Bool { session.isUnlocked }
    func unlock() async -> LuskoOTPAuthResult { await session.unlock() }
    func authenticationUnavailableReason() -> String? { hooks.unavailableReason() }
    func panelDidAppear() { hooks.panelDidAppear() }
    func panelDidDisappear() { hooks.panelDidDisappear() }

    func panelRows() throws -> [LuskoOTPPanelRow] {
        switch session.panelState {
        case .locked: return []
        case .keychainDenied: throw LuskoOTPStoreError.denied
        case .empty, .list:
            return session.rows().map { row in
                guard let code = row.code else { return LuskoOTPPanelRow(account: row.account, state: .keyMissing) }
                return LuskoOTPPanelRow(account: row.account, state: .code(LuskoOTPCurrentCode(
                    digits: code, display: LuskoOTPCode.grouped(code), secondsLeft: row.remaining,
                    period: row.account.parameters.period)))
            }
        }
    }

    func retryKeychain() { session.retry() }
    func copy(id: String) -> Bool { hooks.copy(id) }

    var accountsRevealed: Bool {
        session.refreshSettings()
        return session.isUnlocked || revealedGeneration == session.generation
    }

    /// Not `session.unlock()`: that unlocks the panel, and an "every time" unlock must not outlive one panel open.
    /// This asks the same question (`.reveal`) and remembers the answer for this page only.
    func revealAccounts() async -> Bool {
        if accountsRevealed { return true }
        let started = session.generation
        guard await session.authorize(.reveal), started == session.generation else { return false }
        revealedGeneration = started
        return true
    }

    func settingsDidDisappear() { revealedGeneration = nil }

    func listAccounts() throws -> [LuskoOTPAccount] { try session.listAccounts() }
    func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount { try session.add(draft) }
    func isStored(_ draft: LuskoOTPDraft) -> Bool {
        session.containsExactCopy(of: draft, pageRevealed: accountsRevealed)
    }
    func update(_ account: LuskoOTPAccount) async throws -> Bool { try await session.update(account) }
    func delete(id: String) async throws -> Bool { try await session.delete(id: id) }
    func saveOrder(_ ids: [String]) throws { try session.saveOrder(ids) }
    func exportDrafts() async throws -> [LuskoOTPDraft]? { try await session.exportDrafts() }
    func changeLock(to settings: LuskoOTPLockSettings) async -> Bool {
        await session.changeLock(to: settings, defaults: defaults)
    }

    func parse(_ text: String) -> Result<LuskoOTPImportBatch, LuskoOTPImportError> { LuskoOTPImport.parse(text) }
    func scanQRCode() async -> LuskoOTPScanResult { await hooks.scan() }
    func pastedLinkWasImported(_ text: String) { hooks.clearPastedLink(text) }
    func clipboardSetupLink() async -> String? { LuskoOTPImport.setupLink(fromClipboard: await hooks.clipboardText()) }
}

/// Where the surfaces send the person, kept apart from the backend because it is the app's navigation, not the
/// module's data. The app sets real closures in `Surface/LuskoOTPSurface.swift`; a renderer leaves them empty.
@MainActor
struct LuskoOTPNavigation {
    var openSettings: () -> Void = {}
    /// Opens the Settings page with the add sheet showing.
    var openSettingsToAdd: () -> Void = {}
    var openScreenRecordingSettings: () -> Void = {}
}

/// The panel's "Add account" asks the Settings page to open on the add sheet. A page that is not built yet reads
/// the flag when it appears; a page already on screen hears the notification. Either way it is taken once.
@MainActor
final class LuskoOTPSettingsRequest {
    static let shared = LuskoOTPSettingsRequest()
    static let didRequestAddSheet = Notification.Name("cloud.noet.lusko.otp.requestAddSheet")
    private(set) var wantsAddSheet = false

    func requestAddSheet() {
        wantsAddSheet = true
        NotificationCenter.default.post(name: Self.didRequestAddSheet, object: nil)
    }

    /// True once per request.
    func takeAddSheetRequest() -> Bool {
        defer { wantsAddSheet = false }
        return wantsAddSheet
    }
}
