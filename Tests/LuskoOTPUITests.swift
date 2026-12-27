// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes, Track B: the panel and Settings page models, driven through the SHIPPED adapter
// (`LuskoOTPSessionBackend`) over the SHIPPED `LuskoOTPSession`, with a counting store and a fake authenticator.
// `./build.sh --test-suite=lusko-otp-ui`. Expected values are written out by hand (RFC 6238 for the code).

import Foundation

enum LuskoOTPUITests {
    static func run(_ suite: TestSuite) {
        precondition(Thread.isMainThread)
        MainActor.assumeIsolated {
            panelHold(suite)
            lockedPanelReadsNothing(suite)
            unlockedPanelShowsCodes(suite)
            copyAndCopiedState(suite)
            unlockFailures(suite)
            keychainDeniedAndRetry(suite)
            keyMissingRow(suite)
            relockAndDisappear(suite)
            filterAndKeyboard(suite)
            settingsListHiddenWhileLocked(suite)
            settingsListShownWithLockOff(suite)
            lockChangesAuthenticate(suite)
            deleteConfirmsThenAuthenticates(suite)
            editRefusedKeepsSheet(suite)
            reviewMarksDuplicatesWhenListShown(suite)
            reviewWhileLockedShowsNoDuplicates(suite)
            scanResults(suite)
            pastePrefill(suite)
            keyCheck(suite)
            placementOnFirstInstall(suite)
            encryptedExport(suite)
        }
    }

    // MARK: Rig

    /// RFC 6238's SHA-1 seed. At t = 59 its 8-digit code is 94287082, so the 6-digit code is 287082.
    static let rfcSeed = Data("12345678901234567890".utf8)
    static let t59 = Date(timeIntervalSince1970: 59)

    final class Auth: LuskoOTPAuthenticating {
        var result: LuskoOTPAuthResult = .success
        var calls = 0
        var heldDuringPrompt: [Bool] = []
        func authenticate(reason: String) async -> LuskoOTPAuthResult {
            calls += 1
            // A nonisolated async call runs off the main actor; the hold is read where it lives.
            heldDuringPrompt.append(await MainActor.run { LuskoMenuBarPanelHold.isHeld })
            return result
        }
        func invalidate() {}
    }

    /// Counts listings and key reads; can refuse the listing, lose a key or refuse a delete.
    final class Store: LuskoOTPSecretStoring {
        private(set) var listCalls = 0
        private(set) var secretReads = 0
        var refuseList = false
        var lostKeys: Set<String> = []
        private(set) var accounts: [LuskoOTPAccount] = []
        private var secrets: [String: LuskoOTPSecret] = [:]

        func list() throws -> [LuskoOTPAccount] {
            listCalls += 1
            if refuseList { throw LuskoOTPStoreError.denied }
            return accounts
        }
        func secret(for id: String) throws -> LuskoOTPSecret? {
            secretReads += 1
            return lostKeys.contains(id) ? nil : secrets[id]
        }
        func add(_ draft: LuskoOTPDraft) throws -> LuskoOTPAccount {
            let account = LuskoOTPAccount(id: "id-\(accounts.count + 1)", issuer: draft.issuer,
                                          accountName: draft.accountName, parameters: draft.parameters,
                                          createdAt: Date(timeIntervalSince1970: 1_000 + Double(accounts.count)))
            accounts.append(account)
            secrets[account.id] = draft.secret
            return account
        }
        func update(_ account: LuskoOTPAccount) throws {
            guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { throw LuskoOTPStoreError.notFound }
            accounts[index] = account
        }
        func delete(id: String) throws {
            accounts.removeAll { $0.id == id }
            secrets[id] = nil
        }
    }

    @MainActor
    final class Rig {
        let store = Store()
        let auth = Auth()
        let name = "vorss.tests.lusko-otp-ui-\(UUID().uuidString)"
        let defaults: UserDefaults
        let directory: URL
        var date = LuskoOTPUITests.t59
        var unavailable: String?
        var scanResult: LuskoOTPScanResult = .cancelled
        var copies: [String] = []
        var clearedPastes: [String] = []
        var clipboard: String?
        var session: LuskoOTPSession!
        var backend: LuskoOTPSessionBackend!

        init(requireUnlock: Bool = true, window: LuskoOTPLockWindow = .everyOpen) {
            defaults = UserDefaults(suiteName: name)!
            defaults.set(requireUnlock, forKey: LuskoOTPDefaults.requireUnlockKey)
            defaults.set(window.stored, forKey: LuskoOTPDefaults.lockWindowKey)
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-otp-ui-\(UUID().uuidString)")
            let defaults = self.defaults
            session = LuskoOTPSession(store: store, authenticator: auth,
                                      orderFile: LuskoOTPOrderFile(url: directory.appendingPathComponent("order.json")),
                                      settings: { LuskoOTPLockSettings.read(defaults) },
                                      now: { [unowned self] in self.date })
            backend = LuskoOTPSessionBackend(session: session, hooks: LuskoOTPSessionBackend.Hooks(
                panelDidAppear: { [unowned self] in self.session.panelOpened() },
                panelDidDisappear: { [unowned self] in self.session.panelClosed() },
                copy: { [unowned self] id in
                    guard self.session.codeToCopy(id: id) != nil else { return false }
                    self.copies.append(id)
                    return true
                },
                unavailableReason: { [unowned self] in self.unavailable },
                scan: { [unowned self] in self.scanResult },
                clearPastedLink: { [unowned self] in self.clearedPastes.append($0) },
                clipboardText: { [unowned self] in self.clipboard }), defaults: defaults)
            LuskoMenuBarPanelHold.reset()
        }

        func done() {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
            LuskoMenuBarPanelHold.reset()
        }

        @discardableResult
        func seed(_ issuer: String, _ account: String, period: Int = 30) -> LuskoOTPAccount {
            let parameters = LuskoOTPParameters(algorithm: .sha1, digits: 6, period: period)
            return try! store.add(LuskoOTPDraft(issuer: issuer, accountName: account, parameters: parameters,
                                                secret: LuskoOTPSecret(bytes: LuskoOTPUITests.rfcSeed)))
        }

        /// A panel model whose "Copied" timer only runs when the test says so.
        var pendingAfter: [() -> Void] = []
        func panel(autoPrompt: Bool = true) -> LuskoOTPPanelModel {
            LuskoOTPPanelModel(backend: backend, autoPrompt: autoPrompt,
                               after: { [unowned self] _, work in self.pendingAfter.append(work) })
        }

        func settings() -> LuskoOTPSettingsModel { LuskoOTPSettingsModel(backend: backend, defaults: defaults) }
    }

    /// Runs the main queue until `condition` holds (async unlocks and authorizations finish there), at most 2 s.
    static func pump(_ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 2)
        while !condition(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }

    // MARK: Panel

    @MainActor private static func panelHold(_ suite: TestSuite) {
        LuskoMenuBarPanelHold.reset()
        var ran = 0
        LuskoMenuBarPanelHold.whenReleased { ran += 1 }
        suite.expect(ran == 1, "hold: nothing held runs at once")
        LuskoMenuBarPanelHold.begin()
        LuskoMenuBarPanelHold.begin()
        LuskoMenuBarPanelHold.whenReleased { ran += 1 }
        LuskoMenuBarPanelHold.end()
        suite.expect(LuskoMenuBarPanelHold.isHeld && ran == 1, "hold: two holds stay held until both end")
        LuskoMenuBarPanelHold.end()
        suite.expect(!LuskoMenuBarPanelHold.isHeld && ran == 2, "hold: the last end runs the waiting work once")
        LuskoMenuBarPanelHold.end()
        suite.expect(!LuskoMenuBarPanelHold.isHeld && ran == 2, "hold: an extra end is harmless and runs nothing")
    }

    @MainActor private static func lockedPanelReadsNothing(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        rig.seed("Stripe", "billing@lusko.io")
        rig.auth.result = .cancelled
        let lists = rig.store.listCalls, reads = rig.store.secretReads
        let model = rig.panel()
        model.appear()
        pump { model.phase == .locked(.cancelled) }
        suite.expect(model.phase == .locked(.cancelled), "otp-ui: a cancelled prompt leaves the panel locked: \(model.phase)")
        suite.expect(rig.store.listCalls == lists && rig.store.secretReads == reads,
                     "otp-ui: a locked panel lists no account and reads no key")
        suite.expect(model.accounts.isEmpty && model.codes.isEmpty, "otp-ui: a locked panel holds no name, count or code")
        suite.expect(rig.auth.calls == 1 && rig.auth.heldDuringPrompt == [true],
                     "otp-ui: opening prompts once, with the panel held open during the prompt")
        suite.expect(!LuskoMenuBarPanelHold.isHeld, "otp-ui: the hold ends with the prompt")
        model.disappear()
    }

    @MainActor private static func unlockedPanelShowsCodes(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        rig.seed("Stripe", "billing@lusko.io")
        let model = rig.panel()
        model.appear()
        pump { model.phase == .ready }
        suite.expect(model.phase == .ready, "otp-ui: a confirmed prompt shows the list: \(model.phase)")
        suite.expect(model.accounts.map(\.issuer) == ["GitHub", "Stripe"], "otp-ui: rows in the stored order")
        let expected = LuskoOTPCurrentCode(digits: "287082", display: "287 082", secondsLeft: 1, period: 30)
        suite.expect(model.codes.values.allSatisfy { $0 == .code(expected) },
                     "otp-ui: the RFC 6238 code at t=59, grouped, with 1 s left")
        suite.expect(model.sharedCountdown == expected, "otp-ui: one period, so the header counts down")
        suite.expect("\(expected)" == "<code>" && String(reflecting: expected) == "<code>", "otp-ui: a code prints as <code>")
        model.disappear()
    }

    @MainActor private static func copyAndCopiedState(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        let github = rig.seed("GitHub", "alex@lusko.io")
        let stripe = rig.seed("Stripe", "billing@lusko.io")
        let model = rig.panel()
        model.appear()
        suite.expect(model.phase == .ready && rig.auth.calls == 0, "otp-ui: lock off opens straight to the list")
        model.copy(github.id)
        suite.expect(rig.copies == [github.id] && model.copiedID == github.id, "otp-ui: a click copies and says Copied")
        model.copy(stripe.id)
        suite.expect(model.copiedID == stripe.id && rig.pendingAfter.count == 2, "otp-ui: a second copy moves the mark")
        rig.pendingAfter[0]()
        suite.expect(model.copiedID == stripe.id, "otp-ui: the first copy's timer does not clear the second's mark")
        rig.pendingAfter[1]()
        suite.expect(model.copiedID == nil, "otp-ui: the mark clears after its own 1.2 s")
        suite.expect(LuskoOTPPanelModel.copiedDuration == 1.2, "otp-ui: Copied shows for 1.2 s")
        model.disappear()
    }

    @MainActor private static func unlockFailures(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        rig.auth.result = .failed
        let model = rig.panel()
        model.appear()
        pump { model.phase == .locked(.failed) }
        suite.expect(model.phase == .locked(.failed) && model.accounts.isEmpty, "otp-ui: a failed prompt stays locked")
        rig.auth.result = .unavailable(reason: LuskoOTPStrings.noPasscode)
        model.unlock()
        pump { model.phase == .unavailable(LuskoOTPStrings.noPasscode) }
        suite.expect(model.phase == .unavailable(LuskoOTPStrings.noPasscode), "otp-ui: no passcode shows the reason")
        model.disappear()

        let probe = Rig(); defer { probe.done() }
        probe.unavailable = LuskoOTPStrings.noPasscode
        let early = probe.panel()
        early.appear()
        suite.expect(early.phase == .unavailable(LuskoOTPStrings.noPasscode) && probe.auth.calls == 0,
                     "otp-ui: a Mac that cannot authenticate says so without a prompt")
        early.disappear()
    }

    @MainActor private static func keychainDeniedAndRetry(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        rig.store.refuseList = true
        let model = rig.panel()
        model.appear()
        suite.expect(model.phase == .keychainError(status: nil) && model.accounts.isEmpty,
                     "otp-ui: a refused Keychain shows the banner and nothing else: \(model.phase)")
        rig.store.refuseList = false
        model.retry()
        suite.expect(model.phase == .ready && model.accounts.count == 1, "otp-ui: Try Again reads the Keychain again")
        model.disappear()
    }

    @MainActor private static func keyMissingRow(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        let github = rig.seed("GitHub", "alex@lusko.io")
        let stripe = rig.seed("Stripe", "billing@lusko.io")
        rig.store.lostKeys = [github.id]
        let model = rig.panel()
        model.appear()
        suite.expect(model.state(for: github) == .keyMissing && !model.isCopyable(github),
                     "otp-ui: a lost key shows Key missing and cannot be copied")
        model.copy(github.id)
        suite.expect(rig.copies.isEmpty && model.copiedID == nil, "otp-ui: clicking a key-missing row copies nothing")
        model.moveSelection(1)
        suite.expect(model.selection == stripe.id, "otp-ui: the arrow keys skip a key-missing row")
        model.disappear()
    }

    @MainActor private static func relockAndDisappear(_ suite: TestSuite) {
        let rig = Rig(window: .minutes(5)); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        let model = rig.panel()
        model.appear()
        pump { model.phase == .ready }
        rig.session.handle(.screenLocked)
        model.tick()
        suite.expect(model.phase == .locked(.relocked) && model.accounts.isEmpty && model.codes.isEmpty,
                     "otp-ui: a screen lock relocks the open panel and drops its names and codes")
        model.disappear()
        suite.expect(model.accounts.isEmpty && model.codes.isEmpty && model.selection == nil,
                     "otp-ui: closing drops everything")
    }

    @MainActor private static func filterAndKeyboard(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        let names = ["GitHub", "Google", "Cloudflare", "Stripe", "Amazon Web Services", "Namecheap", "Fastmail", "Linear"]
        let seeded = names.map { rig.seed($0, "alex") }
        let few = rig.panel()
        few.appear()
        suite.expect(!few.showsFilter, "otp-ui: eight accounts, no filter")
        few.disappear()
        let slack = rig.seed("Slack", "team", period: 60)
        let model = rig.panel()
        model.appear()
        suite.expect(model.showsFilter, "otp-ui: nine accounts show the filter")
        suite.expect(model.sharedCountdown == nil, "otp-ui: mixed periods give each row its own countdown")
        model.filter = "git"
        suite.expect(model.visibleAccounts.map(\.issuer) == ["GitHub"] && model.selection == seeded[0].id,
                     "otp-ui: typing narrows the list and selects the first match")
        model.copySelection()
        suite.expect(rig.copies == [seeded[0].id], "otp-ui: Return copies the selected row")
        model.filter = "zzz"
        suite.expect(model.visibleAccounts.isEmpty && model.selection == nil, "otp-ui: no match, no selection")
        model.filter = ""
        model.moveSelection(-1)
        suite.expect(model.selection == slack.id, "otp-ui: Up from nothing selects the last row")
        model.disappear()
    }

    // MARK: Settings

    /// Security review, 2026-11-22: with the lock on, the Settings list must hide names the way the panel does.
    @MainActor private static func settingsListHiddenWhileLocked(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        let lists = rig.store.listCalls
        let model = rig.settings()
        model.reload()
        suite.expect(model.listState == .locked && model.accounts.isEmpty && rig.store.listCalls == lists,
                     "settings list hidden while locked: no name, no count, no listing")
        model.beginEdit(LuskoOTPAccount(id: "id-1", issuer: "GitHub", accountName: "x", parameters: .default,
                                        createdAt: .distantPast))
        suite.expect(model.editing == nil, "settings list hidden while locked: edit cannot start")
        rig.auth.result = .cancelled
        model.unlock()
        pump { rig.auth.calls == 1 && !model.authorizing }
        suite.expect(model.listState == .locked && model.accounts.isEmpty, "settings: a cancelled unlock keeps it hidden")
        rig.auth.result = .success
        model.unlock()
        pump { model.listState == .loaded }
        suite.expect(model.listState == .loaded && model.accounts.map(\.issuer) == ["GitHub"],
                     "settings: Unlock shows the list")
        suite.expect(!rig.backend.isUnlocked, "settings: unlocking the page does not unlock the panel's codes")
        rig.session.handle(.screenLocked)
        model.tick()
        suite.expect(model.listState == .locked && model.accounts.isEmpty, "settings: any relock hides the list again")
        model.unlock()
        pump { model.listState == .loaded }
        model.disappear()
        model.reload()
        suite.expect(model.listState == .locked && model.accounts.isEmpty, "settings: leaving the page ends its unlock")
    }

    @MainActor private static func settingsListShownWithLockOff(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        let model = rig.settings()
        model.reload()
        suite.expect(model.listState == .loaded && model.accounts.count == 1 && rig.auth.calls == 0,
                     "settings: with the lock off the list shows without a prompt")
    }

    @MainActor private static func lockChangesAuthenticate(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        let model = rig.settings()
        model.reload()
        rig.auth.result = .cancelled
        model.setRequireUnlock(false)
        pump { rig.auth.calls == 1 && !model.authorizing }
        suite.expect(rig.defaults.bool(forKey: LuskoOTPDefaults.requireUnlockKey) && model.lock.requireUnlock
                        && model.notice?.text == LuskoOTPStrings.notConfirmed,
                     "settings: a refused prompt keeps the lock on")
        model.setWindow(.minutes(15))
        pump { rig.auth.calls == 2 && !model.authorizing }
        suite.expect(model.lock.window == .everyOpen, "settings: a refused prompt keeps the shorter window")
        rig.auth.result = .success
        model.setWindow(.minutes(15))
        pump { model.lock.window == .minutes(15) }
        suite.expect(rig.auth.calls == 3 && model.lock.window == .minutes(15), "settings: a confirmed prompt lengthens it")
        model.setWindow(.minutes(1))
        pump { model.lock.window == .minutes(1) }
        suite.expect(rig.auth.calls == 3 && model.lock.window == .minutes(1), "settings: shortening never asks")
        model.setRequireUnlock(false)
        pump { !model.lock.requireUnlock }
        suite.expect(rig.auth.calls == 4 && !model.lock.requireUnlock, "settings: a confirmed prompt turns the lock off")
        model.setRequireUnlock(true)
        pump { model.lock.requireUnlock }
        suite.expect(rig.auth.calls == 4 && model.lock.requireUnlock, "settings: turning the lock on never asks")
    }

    @MainActor private static func deleteConfirmsThenAuthenticates(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        let github = rig.seed("GitHub", "alex@lusko.io")
        let model = rig.settings()
        model.reload()
        model.askDelete(github)
        suite.expect(model.confirmingDelete == github && rig.auth.calls == 0, "settings: Delete asks to confirm first")
        rig.auth.result = .cancelled
        model.confirmDelete()
        pump { rig.auth.calls == 1 && !model.authorizing }
        suite.expect(rig.store.accounts.count == 1 && model.notice?.text == LuskoOTPStrings.notConfirmed,
                     "settings: a refused prompt deletes nothing, even with the lock off")
        rig.auth.result = .success
        model.askDelete(github)
        model.confirmDelete()
        pump { rig.store.accounts.isEmpty && !model.authorizing }
        suite.expect(rig.store.accounts.isEmpty && model.accounts.isEmpty
                        && model.notice == .init(text: LuskoOTPStrings.deleted("GitHub"), good: true),
                     "settings: confirm, then Touch ID, then the delete")
    }

    @MainActor private static func editRefusedKeepsSheet(_ suite: TestSuite) {
        let rig = Rig(window: .minutes(5)); defer { rig.done() }
        let github = rig.seed("GitHub", "alex@lusko.io")
        let model = rig.settings()
        model.unlock()
        pump { model.listState == .loaded }
        model.beginEdit(github)
        var renamed = github
        renamed.issuer = "GitHub Enterprise"
        rig.auth.result = .cancelled
        model.saveEdit(renamed)
        pump { !model.authorizing && model.editError != nil }
        suite.expect(model.editing == github && model.editError == LuskoOTPStrings.notConfirmed
                        && rig.store.accounts[0].issuer == "GitHub",
                     "settings: a refused edit keeps the sheet open and changes nothing")
        rig.auth.result = .success
        model.saveEdit(renamed)
        pump { model.editing == nil }
        suite.expect(model.editing == nil && rig.store.accounts[0].issuer == "GitHub Enterprise",
                     "settings: a confirmed edit saves and closes")
    }

    /// The lock is off, so the list is shown: a name already stored is tagged and unticked.
    @MainActor private static func reviewMarksDuplicatesWhenListShown(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        rig.seed("Example", "alice@google.com")
        let model = rig.settings()
        model.reload()
        model.openAdd()
        model.choose(.paste)
        let duplicate = "otpauth://totp/Example:alice@google.com?secret=JBSWY3DPEHPK3PXP&issuer=Example"
        model.pasteText = duplicate
        model.submitPaste()
        suite.expect(model.addStep == .review && model.pasteText.isEmpty, "review: a pasted link goes to review")
        suite.expect(model.review?.rows.map(\.isDuplicate) == [true] && model.review?.selectedDrafts.isEmpty == true,
                     "review, list shown: an account already stored is marked and unticked")
        model.choose(.paste)
        let fresh = "otpauth://totp/Acme:bob?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Acme" // fake test fixture, not a credential. nosemgrep
        model.pasteText = fresh
        model.submitPaste()
        suite.expect(model.review?.rows.map(\.draft.issuer) == ["Example", "Acme"]
                        && model.review?.selectedDrafts.map(\.issuer) == ["Acme"],
                     "review: a second paste adds to the same review")
        model.commit()
        suite.expect(rig.store.accounts.map(\.issuer) == ["Example", "Acme"] && model.addStep == nil
                        && model.notice == .init(text: LuskoOTPStrings.added(1), good: true),
                     "review: Add stores only the ticked account")
        suite.expect(rig.clearedPastes == [duplicate, fresh], "review: both pasted links are offered for clearing")

        model.openAdd()
        model.choose(.paste)
        model.pasteText = "https://example.com"
        model.submitPaste()
        suite.expect(model.addStep == .paste && model.addError == LuskoOTPStrings.importError(.notAnOTPLink),
                     "review: a web address is refused on the paste step")
    }

    /// Security review: with the list hidden, the review must not say which accounts exist. No stored-list lookup,
    /// no "Already added" tag, no "Nothing new"; Add stores everything selected with no key read and a plain count.
    @MainActor private static func reviewWhileLockedShowsNoDuplicates(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        // Stored with the RFC seed, whose Base32 is GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ.
        rig.seed("Example", "alice@google.com")
        let model = rig.settings()
        model.reload()
        suite.expect(model.listState == .locked, "locked review: the list is hidden")
        model.openAdd()
        model.choose(.paste)
        let listingsBefore = rig.store.listCalls
        let exact = "otpauth://totp/Example:alice@google.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example" // fake test fixture, not a credential. nosemgrep
        model.pasteText = exact
        model.submitPaste()
        suite.expect(rig.store.listCalls == listingsBefore, "locked review: the stored list is not read")
        suite.expect(model.review?.rows.map(\.isDuplicate) == [false]
                        && model.review?.selectedDrafts.map(\.issuer) == ["Example"],
                     "locked review: an existing account shows no duplicate tag and stays ticked")
        suite.expect(model.review?.rows.allSatisfy(\.isDuplicate) == false,
                     "locked review: no Nothing new line (it shows only when every row is a duplicate)")
        model.choose(.paste)
        model.pasteText = "otpauth://totp/Acme:bob?secret=JBSWY3DPEHPK3PXP&issuer=Acme"
        model.submitPaste()
        let readsBefore = rig.store.secretReads
        model.commit()
        suite.expect(rig.store.accounts.map(\.issuer) == ["Example", "Example", "Acme"],
                     "locked review: Add stores every selected account, the exact copy included")
        suite.expect(rig.store.secretReads == readsBefore, "locked review: Add reads no key (\(rig.store.secretReads - readsBefore) read)")
        suite.expect(model.notice == .init(text: "Added 2 accounts.", good: true),
                     "locked review: the notice is the plain count")
        suite.expect(model.listState == .locked && model.accounts.isEmpty, "locked review: adding does not show the list")

        // The notice is the same whether or not the account was already stored, and still no key is read.
        let probe = Rig(); defer { probe.done() }
        probe.seed("Example", "alice@google.com")
        let known = probe.settings()
        known.reload()
        known.openAdd()
        known.choose(.paste)
        known.pasteText = exact
        known.submitPaste()
        let probeReads = probe.store.secretReads
        known.commit()
        let fresh = Rig(); defer { fresh.done() }
        let unknown = fresh.settings()
        unknown.reload()
        unknown.openAdd()
        unknown.choose(.paste)
        unknown.pasteText = exact
        unknown.submitPaste()
        let freshReads = fresh.store.secretReads
        unknown.commit()
        suite.expect(known.notice == unknown.notice && known.notice == .init(text: "Added 1 account.", good: true),
                     "locked review: the notice is identical whether or not the account was already stored")
        suite.expect(probe.store.secretReads == probeReads && fresh.store.secretReads == freshReads,
                     "locked review: importing an existing account reads 0 secrets")
        suite.expect(probe.store.accounts.count == 2 && fresh.store.accounts.count == 1,
                     "locked review: both imports stored their account")

        // Unlocked since the review was built: the exact copy is skipped and its count given.
        let late = Rig(window: .minutes(5)); defer { late.done() }
        late.seed("Example", "alice@google.com")
        let lateModel = late.settings()
        lateModel.reload()
        lateModel.openAdd()
        lateModel.choose(.paste)
        lateModel.pasteText = exact
        lateModel.submitPaste()
        late.session.panelOpened()
        pump { false }
        Task { @MainActor in _ = await late.session.unlock() }
        pump { late.session.isUnlocked }
        lateModel.commit()
        suite.expect(late.store.accounts.count == 1 && lateModel.notice == .init(text: "Already in Lusko.", good: true),
                     "locked review, unlocked before Add: an exact copy is skipped and counted")

        // Settings-only unlock (revealAccounts, the panel stays locked): the same duplicate skip applies, and the
        // exact-copy check reads keys only because the page was revealed.
        let page = Rig(window: .minutes(5)); defer { page.done() }
        page.seed("Example", "alice@google.com")
        let pageModel = page.settings()
        pageModel.reload()
        pageModel.openAdd()
        pageModel.choose(.paste)
        pageModel.pasteText = exact
        pageModel.submitPaste()
        let draftToCheck = pageModel.review!.rows[0].draft
        suite.expect(!page.backend.isStored(draftToCheck) && page.store.secretReads == 0,
                     "page reveal: while locked and not revealed, isStored is false and reads no key")
        var revealed = false
        Task { @MainActor in revealed = await page.backend.revealAccounts() }
        pump { revealed }
        suite.expect(revealed && page.backend.accountsRevealed && !page.backend.isUnlocked,
                     "page reveal: Settings-only unlock, the panel session stays locked")
        suite.expect(page.backend.isStored(draftToCheck), "page reveal: isStored sees the exact copy after the page unlock")
        pageModel.commit()
        suite.expect(page.store.accounts.count == 1 && pageModel.notice == .init(text: "Already in Lusko.", good: true),
                     "page reveal: an exact copy imported after a Settings-only unlock is skipped and counted")
    }

    @MainActor private static func pastePrefill(_ suite: TestSuite) {
        let link = "otpauth://totp/Acme:bob?secret=JBSWY3DPEHPK3PXP&issuer=Acme"
        let cases: [(String?, String, String)] = [
            (link, link, "an otpauth link is prefilled"),
            ("  \(link)\n", link, "a link with surrounding whitespace is prefilled trimmed"),
            ("OTPAUTH-MIGRATION://offline?data=abc", "OTPAUTH-MIGRATION://offline?data=abc", "a migration link is prefilled"),
            ("hunter2 and a password", "", "other text is never prefilled"),
            ("https://example.com/otpauth://x", "", "a web link that mentions otpauth is not prefilled"),
            ("otpauth:totp", "", "otpauth without // is not prefilled"),
            ("123456", "", "a copied code is not prefilled"),
            (nil, "", "an empty clipboard prefills nothing"),
        ]
        for (clip, expected, label) in cases {
            let rig = Rig(); defer { rig.done() }
            rig.clipboard = clip
            let model = rig.settings()
            model.openAdd()
            model.choose(.paste)
            pump { !model.pasteText.isEmpty }
            suite.expect(model.pasteText == expected, "paste prefill: \(label)")
        }
        // Typing before the read lands wins over the clipboard.
        let rig = Rig(); defer { rig.done() }
        rig.clipboard = link
        let model = rig.settings()
        model.openAdd()
        model.choose(.paste)
        model.pasteText = "typed"
        pump { false }
        suite.expect(model.pasteText == "typed", "paste prefill: text the person already typed is kept")
    }

    @MainActor private static func scanResults(_ suite: TestSuite) {
        let rig = Rig(); defer { rig.done() }
        let model = rig.settings()
        model.openAdd()
        rig.scanResult = .notOneTimeCode
        model.scan()
        pump { !model.scanning }
        suite.expect(model.addStep == .choose && model.scanProblem == .notOneTimeCode
                        && LuskoOTPSettingsModel.text(for: .notOneTimeCode) == LuskoOTPStrings.scanNotOTP,
                     "scan: a QR that is not a setup code says so")
        rig.scanResult = .cancelled
        model.scan()
        pump { !model.scanning }
        suite.expect(model.addStep == .choose && model.scanProblem == nil, "scan: cancelling says nothing")
        let draft = LuskoOTPDraft(issuer: "Acme", accountName: "bob", parameters: .default,
                                  secret: LuskoOTPSecret(bytes: rfcSeed))
        rig.scanResult = .found([LuskoOTPImportBatch(drafts: [draft], batchIndex: 0, batchSize: 2)])
        model.scan()
        pump { model.addStep == .review }
        suite.expect(model.review?.rows.count == 1 && model.review?.missingBatches == [1],
                     "scan: batch 1 of 2 reviews and asks for the next")
        suite.expect(LuskoOTPScanResult(.noCode) == .nothingFound && LuskoOTPScanResult(.notOTP) == .notOneTimeCode
                        && LuskoOTPScanResult(.failed(.badSecret)) == .refused(.badSecret),
                     "scan: Track C's outcomes map one to one")
    }

    @MainActor private static func keyCheck(_ suite: TestSuite) {
        suite.expect(LuskoOTPKeyCheck.of("") == .empty && LuskoOTPKeyCheck.of("  ") == .empty, "key: empty")
        suite.expect(LuskoOTPKeyCheck.of("JBSWY3DPEHPK3PXP") == .valid, "key: 16 characters is a 10-byte key")
        suite.expect(LuskoOTPKeyCheck.of("jbsw y3dp ehpk 3pxp") == .valid, "key: lower case and spaces are fine")
        suite.expect(LuskoOTPKeyCheck.of("JBSW1Y3D") == .badCharacters, "key: 1 is not base32")
        suite.expect(LuskoOTPKeyCheck.of("JBSWY3DPE") == .incomplete, "key: 9 characters is no whole key")
        suite.expect(LuskoOTPKeyCheck.of("JBSWY3DP") == .tooShort, "key: 5 bytes is too short")
        suite.expect(LuskoOTPKeyCheck.of(String(repeating: "A", count: 208)) == .tooLong, "key: 130 bytes is too long")
        suite.expect(LuskoOTPDraft.manual(issuer: " GitHub ", accountName: "alex", key: "JBSWY3DPEHPK3PXP",
                                          parameters: .default)?.issuer == "GitHub", "key: a valid key makes a draft")
        suite.expect(LuskoOTPDraft.manual(issuer: "GitHub", accountName: "alex", key: "JBSWY3DP",
                                          parameters: .default) == nil, "key: a short key makes none")
    }

    // MARK: Own icon on install (WPO-OTP §8.3)

    @MainActor private static func placementOnFirstInstall(_ suite: TestSuite) {
        func fixture() -> (UserDefaults, String) {
            let domain = "vorss.tests.lusko-otp-ui-place-\(UUID().uuidString)"
            return (UserDefaults(suiteName: domain)!, domain)
        }
        let (d, domain) = fixture()
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(!LuskoOTPPlacement.placeOnFirstInstall(isInstalled: false, in: d, persistentDomain: domain)
                        && !d.bool(forKey: LuskoOTPDefaults.ownIconPlacedKey), "place: not installed, nothing happens")
        suite.expect(LuskoMenuPlacement.mode(for: "otp", in: d) == .off, "place: starts off")
        suite.expect(LuskoOTPPlacement.placeOnFirstInstall(isInstalled: true, in: d, persistentDomain: domain)
                        && LuskoMenuPlacement.mode(for: "otp", in: d) == .ownIcon
                        && d.bool(forKey: LuskoOTPDefaults.ownIconPlacedKey),
                     "place: the first install gets its own icon and the stamp")
        LuskoMenuPlacement.set(.off, for: "otp", in: d, persistentDomain: domain)
        suite.expect(!LuskoOTPPlacement.placeOnFirstInstall(isInstalled: true, in: d, persistentDomain: domain)
                        && LuskoMenuPlacement.mode(for: "otp", in: d) == .off,
                     "place: once set to Off by hand, it stays Off")

        let (e, other) = fixture()
        defer { e.removePersistentDomain(forName: other) }
        e.set(true, forKey: LuskoOTPDefaults.ownIconPlacedKey)
        suite.expect(!LuskoOTPPlacement.placeOnFirstInstall(isInstalled: true, in: e, persistentDomain: other)
                        && LuskoMenuPlacement.mode(for: "otp", in: e) == .off,
                     "place: a profile already stamped is never placed again")
    }
}

extension LuskoOTPUITests {
    @MainActor static func encryptedExport(_ suite: TestSuite) {
        let rig = Rig(requireUnlock: false); defer { rig.done() }
        rig.seed("GitHub", "alex@lusko.io")
        let model = rig.settings()
        model.reload()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("otp-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        model.askExport()
        model.exportPassphrase = "elevenchars"
        model.exportRepeat = "elevenchars"
        suite.expect(!model.exportReady, "export: 11 characters are too few")
        model.exportPassphrase = "twelve chars"
        model.exportRepeat = "twelve chars"
        suite.expect(model.exportReady, "export: 12 characters are enough")
        model.exportPassphrase = "correct horse"
        model.exportRepeat = "correct hors"
        suite.expect(!model.exportReady, "export: two different passphrases are refused")
        model.exportRepeat = "correct horse"
        rig.auth.result = .cancelled
        model.export(to: { url })
        pump { rig.auth.calls == 1 && !model.authorizing }
        suite.expect(rig.store.secretReads == 0 && !FileManager.default.fileExists(atPath: url.path),
                     "export: a refused prompt reads no key and writes nothing, even with the lock off")
        rig.auth.result = .success
        model.export(to: { url })
        pump { !model.exporting && !model.authorizing }
        let data = (try? Data(contentsOf: url)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        suite.expect(!data.isEmpty && !text.contains("GitHub") && !text.contains(rfcSeed.base64EncodedString()),
                     "export: the file holds no readable name or key")
        suite.expect((try? LuskoOTPExport.open(data, passphrase: "wrong horse")) == nil,
                     "export: the wrong passphrase opens nothing")

        let second = Rig(requireUnlock: false); defer { second.done() }
        let other = second.settings()
        other.reload()
        other.openAdd()
        other.openExport(data)
        other.filePassphrase = "wrong horse"
        other.submitFilePassphrase()
        suite.expect(other.addStep == .file && other.addError == LuskoOTPStrings.exportFailure(.cannotOpen),
                     "export: a wrong passphrase stays on the passphrase step and says why")
        other.filePassphrase = "correct horse"
        other.submitFilePassphrase()
        other.commit()
        suite.expect(second.store.accounts.map(\.issuer) == ["GitHub"]
                        && (try? second.store.secret(for: "id-1"))??.bytes == rfcSeed,
                     "export: the account and its key arrive on the second Mac")
    }
}
