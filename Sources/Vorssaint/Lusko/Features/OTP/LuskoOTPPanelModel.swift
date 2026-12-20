// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the menu bar panel's state (WPO-OTP §7.1), apart from its views so the test binary drives it.
// TEST-LINKED (Foundation and Combine only).
//
// What it guarantees, whatever the backend:
// - While locked it asks for nothing: no account list, no code, so the panel cannot show a name or a count.
// - Codes live here only while the panel is on screen and unlocked; `disappear()` and a relock drop them.
// - The panel holds itself open (`LuskoMenuBarPanelHold`) for exactly as long as the system prompt is up.

import Combine
import Foundation

extension LuskoOTPAccount {
    /// The row's title: the issuer, else the account name, else "Unnamed account".
    var displayTitle: String {
        let issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !issuer.isEmpty { return issuer }
        let name = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? LuskoOTPAccount.unnamed : name
    }

    /// The second line, or nil when the title already is the account name.
    var displaySubtitle: String? {
        let name = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != displayTitle else { return nil }
        return name
    }

    /// True for an item whose attributes the Keychain store could not read (WPO-OTP §4.2).
    var isUnnamed: Bool { displayTitle == LuskoOTPAccount.unnamed }

    /// One letter for the row's tile.
    var monogram: String {
        guard !isUnnamed, let first = displayTitle.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(first).uppercased()
    }

    /// Does the filter text match this account? Case- and accent-insensitive, on the issuer or the account name.
    func matches(_ filter: String) -> Bool {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return issuer.range(of: needle, options: options) != nil || accountName.range(of: needle, options: options) != nil
    }
}

/// The parameters that differ from the usual SHA-1, 6 digits, 30 s, for a compact line. Empty when all are usual.
enum LuskoOTPParameterSummary {
    static func unusual(_ parameters: LuskoOTPParameters) -> [String] {
        var parts: [String] = []
        if parameters.digits != LuskoOTPParameters.default.digits { parts.append(LuskoOTPStrings.digitsValue(parameters.digits)) }
        if parameters.period != LuskoOTPParameters.default.period { parts.append(LuskoOTPStrings.periodValue(parameters.period)) }
        if parameters.algorithm != LuskoOTPParameters.default.algorithm {
            parts.append(LuskoOTPStrings.algorithmName(parameters.algorithm))
        }
        return parts
    }
}

@MainActor
final class LuskoOTPPanelModel: ObservableObject {
    enum LockedReason: Equatable {
        case prompting, cancelled, failed, relocked
    }

    enum Phase: Equatable {
        case locked(LockedReason)
        /// The Mac cannot authenticate (no password, no biometry). The reason is the backend's sentence.
        case unavailable(String)
        /// `accounts()` or `codes(...)` failed. nil status means the person refused the Keychain's prompt.
        case keychainError(status: Int32?)
        case ready
    }

    /// Past this many accounts the filter field appears (WPO-OTP §7.1, "about 8").
    static let filterThreshold = 8
    /// How long a row says "Copied".
    static let copiedDuration: TimeInterval = 1.2
    /// At or under this many seconds the countdown turns to the warning colour.
    static let expiringSeconds = 5

    @Published private(set) var phase: Phase = .locked(.prompting)
    @Published private(set) var accounts: [LuskoOTPAccount] = []
    @Published private(set) var codes: [String: LuskoOTPCodeState] = [:]
    @Published var filter = "" {
        didSet { if filter != oldValue { selectionFollowsFilter() } }
    }
    /// The keyboard selection (arrow keys), an account id.
    @Published var selection: String?
    @Published private(set) var copiedID: String?

    let backend: any LuskoOTPBackend
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let autoPrompt: Bool
    private var authenticating = false
    private var visible = false
    private var timer: Timer?
    private var copyToken = 0

    init(backend: any LuskoOTPBackend,
         autoPrompt: Bool = true,
         after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
         }) {
        self.backend = backend
        self.autoPrompt = autoPrompt
        self.after = after
    }

    // MARK: Derived

    /// The accounts the filter lets through, in order.
    var visibleAccounts: [LuskoOTPAccount] {
        guard showsFilter else { return accounts }
        return accounts.filter { $0.matches(filter) }
    }

    var showsFilter: Bool { accounts.count > Self.filterThreshold }

    /// The period every listed code shares, for the header countdown. nil when they differ (each row then shows
    /// its own) or when there is nothing to count down.
    var sharedCountdown: LuskoOTPCurrentCode? {
        let current = accounts.compactMap { account -> LuskoOTPCurrentCode? in
            if case .code(let code) = codes[account.id] { return code }
            return nil
        }
        guard let first = current.first, Set(accounts.map(\.parameters.period)).count == 1 else { return nil }
        return first
    }

    func state(for account: LuskoOTPAccount) -> LuskoOTPCodeState {
        codes[account.id] ?? .keyMissing
    }

    func isCopyable(_ account: LuskoOTPAccount) -> Bool {
        if case .code = state(for: account) { return true }
        return false
    }

    // MARK: Lifecycle

    /// The panel is on screen. Unlocked: load. Locked: ask, unless this Mac cannot.
    func appear() {
        visible = true
        backend.panelDidAppear()
        startTicker()
        if backend.isUnlocked {
            load()
        } else if let reason = backend.authenticationUnavailableReason() {
            phase = .unavailable(reason)
        } else {
            phase = .locked(.prompting)
            if autoPrompt { unlock() }
        }
    }

    /// The panel is gone. Codes and names leave memory with it.
    func disappear() {
        visible = false
        timer?.invalidate()
        timer = nil
        dropSensitive()
        backend.panelDidDisappear()
    }

    /// The Unlock button, and the automatic prompt on open.
    func unlock() {
        guard !authenticating else { return }
        authenticating = true
        phase = .locked(.prompting)
        LuskoMenuBarPanelHold.begin()
        Task { @MainActor [weak self] in
            guard let self else { LuskoMenuBarPanelHold.end(); return }
            let result = await self.backend.unlock()
            LuskoMenuBarPanelHold.end()
            self.authenticating = false
            self.finishUnlock(result)
        }
    }

    private func finishUnlock(_ result: LuskoOTPAuthResult) {
        switch result {
        case .success:
            if visible { load() }
        case .cancelled: phase = .locked(.cancelled)
        case .failed: phase = .locked(.failed)
        case .unavailable(let reason): phase = .unavailable(reason)
        }
    }

    /// Try Again on the Keychain banner.
    func retry() {
        guard backend.isUnlocked else { phase = .locked(.relocked); return }
        backend.retryKeychain()
        load()
    }

    /// Once a second while on screen: new codes, and the lock checked again (the window may have run out, or the
    /// Mac slept and the core relocked).
    func tick() {
        guard visible else { return }
        switch phase {
        case .ready:
            guard backend.isUnlocked else {
                dropSensitive()
                phase = .locked(.relocked)
                return
            }
            load()
        case .locked, .unavailable, .keychainError:
            break
        }
    }

    private func startTicker() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func load() {
        guard backend.isUnlocked else {
            dropSensitive()
            phase = .locked(.relocked)
            return
        }
        do {
            let rows = try backend.panelRows()
            accounts = rows.map(\.account)
            codes = Dictionary(rows.map { ($0.id, $0.state) }, uniquingKeysWith: { first, _ in first })
            phase = .ready
            if let selection, !accounts.contains(where: { $0.id == selection }) { self.selection = nil }
        } catch {
            dropSensitive()
            phase = .keychainError(status: Self.status(of: error))
        }
    }

    private func dropSensitive() {
        accounts = []
        codes = [:]
        copiedID = nil
        selection = nil
        filter = ""
    }

    private static func status(of error: Error) -> Int32? {
        if case LuskoOTPStoreError.keychain(let status) = error { return status }
        return nil
    }

    // MARK: Copy and the keyboard

    func copy(_ id: String) {
        guard phase == .ready, let account = accounts.first(where: { $0.id == id }),
              case .code = state(for: account), backend.copy(id: id) else { return }
        copiedID = id
        copyToken += 1
        let token = copyToken
        after(Self.copiedDuration) { [weak self] in
            guard let self, self.copyToken == token else { return }
            self.copiedID = nil
        }
    }

    /// Return: copies the selected row.
    func copySelection() {
        guard let selection else { return }
        copy(selection)
    }

    /// Up (-1) and down (+1) through the rows that can be copied. The first press selects the first or last one.
    func moveSelection(_ delta: Int) {
        let rows = visibleAccounts.filter(isCopyable).map(\.id)
        guard !rows.isEmpty else { selection = nil; return }
        guard let current = selection, let index = rows.firstIndex(of: current) else {
            selection = delta >= 0 ? rows.first : rows.last
            return
        }
        selection = rows[min(max(index + delta, 0), rows.count - 1)]
    }

    /// Typing narrows the list; Return then copies the first match without an arrow press.
    private func selectionFollowsFilter() {
        guard showsFilter else { return }
        let rows = visibleAccounts.filter(isCopyable).map(\.id)
        if filter.trimmingCharacters(in: .whitespaces).isEmpty {
            selection = nil
        } else if selection == nil || !rows.contains(selection!) {
            selection = rows.first
        }
    }
}
