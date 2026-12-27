// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the Settings page's state (WPO-OTP §7.2), apart from its views so the test binary drives it.
// TEST-LINKED (Foundation and Combine only).
//
// - WHILE THE LOCK IS ON AND NOTHING IS UNLOCKED, THE PAGE LISTS NO ACCOUNT, the same as the panel: no issuer, no
//   name, no count. An Unlock button asks for Touch ID or the password; that unlock lasts while the page is open and
//   ends with any relock. Adding needs no unlock (§5.3); the page then still lists nothing.
// - Nothing on the page reads or shows a key or a code.
// - Turning the lock off, keeping it open longer, editing and deleting authenticate inside the backend's call
//   (`LuskoOTPSession`), so the page cannot skip it. Turning the lock on and shortening the window never ask.
// - Delete is confirm first, then authenticate (WPO-OTP §10.3 step 7).

import Combine
import Foundation

@MainActor
final class LuskoOTPSettingsModel: ObservableObject {
    enum AddStep: Equatable {
        case choose
        case paste
        case manual
        /// An export file was chosen; its passphrase is asked.
        case file
        /// `review` holds what was found so far.
        case review
    }

    enum ListState: Equatable {
        /// The lock is on and nothing is unlocked: the list is hidden.
        case locked
        case loaded
        /// The person refused the Keychain's prompt.
        case denied
        case failed(status: Int32)
    }

    /// A one-line result under the account list.
    struct Notice: Equatable {
        let text: String
        let good: Bool
    }

    @Published private(set) var accounts: [LuskoOTPAccount] = []
    @Published private(set) var listState: ListState = .locked
    @Published private(set) var lock: LuskoOTPLockSettings
    /// True while a lock change, an unlock, an edit or a delete waits for authentication.
    @Published private(set) var authorizing = false
    @Published private(set) var notice: Notice?

    @Published var addStep: AddStep?
    @Published var editing: LuskoOTPAccount? {
        didSet { if editing?.id != oldValue?.id { editError = nil } }
    }
    /// A failed or refused save in the edit sheet.
    @Published private(set) var editError: String?
    @Published var confirmingDelete: LuskoOTPAccount?
    /// Shown inside the add sheet: a refused link, a bad key, a failed save.
    @Published private(set) var addError: String?
    /// A scan that found nothing usable, shown on the step the scan started from.
    @Published private(set) var scanProblem: LuskoOTPScanResult?
    @Published private(set) var scanning = false
    /// What the add sheet has found so far. Several migration QR codes add to one review.
    @Published private(set) var review: LuskoOTPImportReview?

    // The add sheet's fields.
    @Published var pasteText = ""
    @Published var manualIssuer = ""
    @Published var manualAccount = ""
    @Published var manualKey = ""
    @Published var manualParameters = LuskoOTPParameters.default
    @Published var filePassphrase = ""
    private var exportFile: Data?

    // The export sheet's fields.
    @Published var exporting = false
    @Published var exportPassphrase = ""
    @Published var exportRepeat = ""
    @Published private(set) var exportError: String?

    let backend: any LuskoOTPBackend
    private let defaults: UserDefaults
    /// False once a batch went into the review while the list was hidden: its rows were not compared with the
    /// stored accounts. Add then compares nothing while the list stays hidden (see `commit()`).
    private var reviewComparedWithStore = true
    /// Links pasted into this review, cleared from the clipboard once their accounts are added.
    private var pastedLinks: [String] = []

    init(backend: any LuskoOTPBackend, defaults: UserDefaults = .standard) {
        self.backend = backend
        self.defaults = defaults
        self.lock = LuskoOTPLockSettings.read(defaults)
    }

    var unavailableReason: String? { backend.authenticationUnavailableReason() }
    var keyCheck: LuskoOTPKeyCheck { LuskoOTPKeyCheck.of(manualKey) }
    /// The typed key is valid and the account has a name to show.
    var manualReady: Bool {
        keyCheck == .valid && !(manualIssuer + manualAccount).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: The list

    func reload() {
        lock = LuskoOTPLockSettings.read(defaults)
        guard backend.accountsRevealed else {
            accounts = []
            listState = .locked
            return
        }
        do {
            accounts = try backend.listAccounts()
            listState = .loaded
        } catch {
            accounts = []
            if case LuskoOTPStoreError.keychain(let status) = error { listState = .failed(status: status) } else { listState = .denied }
        }
    }

    /// The page is gone: names leave memory and the page's unlock ends with it.
    func disappear() {
        accounts = []
        listState = .locked
        notice = nil
        cancelExport()
        backend.settingsDidDisappear()
    }

    /// Once a second while the page is on screen: a relock (sleep, screen lock, the window running out) hides the
    /// list again without waiting for the next action.
    func tick() {
        guard listState != .locked, !backend.accountsRevealed else { return }
        accounts = []
        listState = .locked
    }

    /// The list's Unlock button.
    func unlock() {
        guard !authorizing else { return }
        authorizing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.backend.revealAccounts()
            self.authorizing = false
            if ok { self.reload() }
        }
    }

    // MARK: Lock

    func setRequireUnlock(_ on: Bool) {
        changeLock(LuskoOTPLockSettings(requireUnlock: on, window: lock.window))
    }

    func setWindow(_ window: LuskoOTPLockWindow) {
        changeLock(LuskoOTPLockSettings(requireUnlock: lock.requireUnlock, window: window))
    }

    private func changeLock(_ next: LuskoOTPLockSettings) {
        guard next != lock, !authorizing else { return }
        authorizing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.backend.changeLock(to: next)
            self.authorizing = false
            self.notice = ok ? nil : Notice(text: LuskoOTPStrings.notConfirmed, good: false)
            self.reload()
        }
    }

    // MARK: Accounts

    func beginEdit(_ account: LuskoOTPAccount) {
        guard listState == .loaded else { return }
        editing = account
    }

    /// Save in the edit sheet: authenticates inside `update` while the lock is on. Refused keeps the sheet open.
    func saveEdit(_ account: LuskoOTPAccount) {
        guard !authorizing else { return }
        authorizing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.authorizing = false }
            do {
                if try await self.backend.update(account) {
                    self.editing = nil
                    self.editError = nil
                    self.reload()
                } else {
                    self.editError = LuskoOTPStrings.notConfirmed
                }
            } catch {
                self.editError = LuskoOTPStrings.saveFailed(Self.status(of: error))
            }
        }
    }

    /// The trash button: confirmation first.
    func askDelete(_ account: LuskoOTPAccount) {
        guard listState == .loaded else { return }
        confirmingDelete = account
    }

    /// The confirmation's Delete: then authentication (inside `delete`), then the delete.
    func confirmDelete() {
        guard let account = confirmingDelete, !authorizing else { return }
        confirmingDelete = nil
        authorizing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.authorizing = false }
            do {
                let deleted = try await self.backend.delete(id: account.id)
                self.notice = deleted ? Notice(text: LuskoOTPStrings.deleted(account.displayTitle), good: true)
                                      : Notice(text: LuskoOTPStrings.notConfirmed, good: false)
            } catch {
                self.notice = Notice(text: LuskoOTPStrings.deleteFailed(Self.status(of: error)), good: false)
            }
            self.reload()
        }
    }

    func move(from source: Int, to destination: Int) {
        guard listState == .loaded, accounts.indices.contains(source), destination >= 0, destination <= accounts.count,
              destination != source, destination != source + 1 else { return }
        var ids = accounts.map(\.id)
        let id = ids.remove(at: source)
        ids.insert(id, at: destination > source ? destination - 1 : destination)
        do {
            try backend.saveOrder(ids)
        } catch {
            notice = Notice(text: LuskoOTPStrings.orderFailed, good: false)
        }
        reload()
    }

    /// Move Up / Move Down for the keyboard and VoiceOver.
    func move(_ id: String, by delta: Int) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard accounts.indices.contains(target) else { return }
        move(from: index, to: delta > 0 ? target + 1 : target)
    }

    // MARK: Adding

    func openAdd() {
        resetAddFields()
        notice = nil
        addStep = .choose
    }

    func cancelAdd() {
        addStep = nil
        resetAddFields()
    }

    private func resetAddFields() {
        pasteText = ""
        manualIssuer = ""
        manualAccount = ""
        manualKey = ""
        manualParameters = .default
        addError = nil
        scanProblem = nil
        scanning = false
        review = nil
        reviewComparedWithStore = true
        pastedLinks = []
        filePassphrase = ""
        exportFile = nil
    }

    /// An export file picked in the add sheet.
    func openExport(_ data: Data?) {
        addError = nil
        guard let data else { addError = LuskoOTPStrings.exportUnreadable; return }
        if let failure = LuskoOTPExport.check(data) {
            addError = LuskoOTPStrings.exportFailure(failure)
            return
        }
        exportFile = data
        filePassphrase = ""
        addStep = .file
    }

    func submitFilePassphrase() {
        guard let exportFile, !filePassphrase.isEmpty else { return }
        do {
            let batch = try LuskoOTPExport.open(exportFile, passphrase: filePassphrase)
            filePassphrase = ""
            self.exportFile = nil
            addToReview(batch)
            addStep = .review
        } catch {
            addError = LuskoOTPStrings.exportFailure((error as? LuskoOTPExport.Failure) ?? .failed)
        }
    }

    // MARK: Export

    var exportReady: Bool {
        exportPassphrase.count >= LuskoOTPExport.minimumPassphraseLength && exportPassphrase == exportRepeat
    }

    func askExport() {
        cancelExport()
        notice = nil
        exporting = true
    }

    func cancelExport() {
        exporting = false
        exportPassphrase = ""
        exportRepeat = ""
        exportError = nil
    }

    /// Authenticates, seals every account and writes where `destination` says. A nil destination writes nothing.
    func export(to destination: @escaping @MainActor () -> URL?) {
        guard exportReady, !authorizing else { return }
        authorizing = true
        let passphrase = exportPassphrase
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.authorizing = false }
            do {
                guard let drafts = try await self.backend.exportDrafts() else {
                    self.exportError = LuskoOTPStrings.notConfirmed
                    return
                }
                let sealed = try LuskoOTPExport.seal(drafts, passphrase: passphrase)
                guard let url = destination() else { return }
                try sealed.write(to: url, options: .atomic)
                self.cancelExport()
                self.notice = Notice(text: LuskoOTPStrings.exported(drafts.count), good: true)
            } catch LuskoOTPStoreError.notFound {
                self.exportError = LuskoOTPStrings.exportKeyMissing
            } catch {
                self.exportError = LuskoOTPStrings.exportNotSaved
            }
        }
    }

    /// Moves between steps. Choosing again from the first step starts a new review.
    func choose(_ step: AddStep) {
        addError = nil
        scanProblem = nil
        if step == .choose { review = nil; reviewComparedWithStore = true; pastedLinks = [] }
        if step == .paste {
            pasteText = ""
            prefillFromClipboard()
        }
        addStep = step
    }

    /// A setup link already on the clipboard fills the empty field, so Add is one click. Anything else is ignored,
    /// and so is a link that arrives after the person has typed or left the step.
    private func prefillFromClipboard() {
        Task { @MainActor [weak self] in
            guard let self, let link = await self.backend.clipboardSetupLink() else { return }
            guard self.addStep == .paste, self.pasteText.isEmpty else { return }
            self.pasteText = link
        }
    }

    /// Back from the paste step: to the review when one is under way, else to the first step.
    func back() {
        choose(review == nil ? .choose : .review)
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        scanProblem = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.backend.scanQRCode()
            self.scanning = false
            guard self.addStep != nil else { return }
            switch result {
            case .found(let batches):
                batches.forEach(self.addToReview)
                self.addStep = .review
            case .cancelled:
                break
            default:
                self.scanProblem = result
            }
        }
    }

    func submitPaste() {
        switch backend.parse(pasteText) {
        case .success(let batch):
            pastedLinks.append(pasteText)
            pasteText = ""
            addToReview(batch)
            addStep = .review
        case .failure(let error):
            addError = LuskoOTPStrings.importError(error)
        }
    }

    func submitManual() {
        guard manualReady, let draft = LuskoOTPDraft.manual(issuer: manualIssuer, accountName: manualAccount,
                                                            key: manualKey, parameters: manualParameters) else {
            addError = LuskoOTPStrings.keyCheck(keyCheck)
            return
        }
        manualKey = ""
        addToReview(LuskoOTPImportBatch(drafts: [draft]))
        addStep = .review
    }

    /// While the list is shown, rows are compared by name with the stored accounts (attributes only, no key read),
    /// and a match is tagged and unticked. While it is hidden they are not: a tag, or "Nothing new", would say which
    /// accounts exist without an unlock. Rows are then only compared with each other, and `commit()` adds them all.
    private func addToReview(_ batch: LuskoOTPImportBatch) {
        addError = nil
        var next = review ?? LuskoOTPImportReview()
        if backend.accountsRevealed {
            next.add(batch, existing: (try? backend.listAccounts()) ?? [])
        } else {
            next.add(batch, existing: [])
            reviewComparedWithStore = false
        }
        review = next
    }

    func setSelected(_ selected: Bool, id: UUID) {
        review?.setSelected(selected, id: id)
    }

    /// The review step's Add: one Keychain item each, stopping at the first failure. While the list is hidden, every
    /// selected draft is added with no comparison against the store (no key is read) and the notice is the plain
    /// "Added N accounts.", so neither a read nor the wording says whether anything matched. Only when the page
    /// has been unlocked since the review was built is an exact copy (issuer, account name and key) skipped, and
    /// the notice then says how many.
    func commit() {
        guard let review else { return }
        var drafts = review.selectedDrafts
        var skipped = 0
        if !reviewComparedWithStore, backend.accountsRevealed {
            let selected = drafts.count
            drafts.removeAll(where: backend.isStored)
            skipped = selected - drafts.count
        }
        var added = 0
        for draft in drafts {
            do {
                _ = try backend.add(draft)
                added += 1
            } catch {
                reload()
                addError = added == 0
                    ? LuskoOTPStrings.saveFailed(Self.status(of: error))
                    : LuskoOTPStrings.savePartly(added, of: drafts.count, Self.status(of: error))
                return
            }
        }
        pastedLinks.forEach(backend.pastedLinkWasImported)
        addStep = nil
        resetAddFields()
        if skipped > 0 {
            notice = Notice(text: LuskoOTPStrings.added(added, alreadyStored: skipped), good: true)
        } else {
            notice = added > 0 ? Notice(text: LuskoOTPStrings.added(added), good: true) : nil
        }
        reload()
    }

    private static func status(of error: Error) -> Int32? {
        if case LuskoOTPStoreError.keychain(let status) = error { return status }
        return nil
    }

    /// The sentence for a scan that found nothing usable.
    static func text(for problem: LuskoOTPScanResult) -> String? {
        switch problem {
        case .notOneTimeCode: return LuskoOTPStrings.scanNotOTP
        case .nothingFound: return LuskoOTPStrings.scanNoCode
        case .needsScreenRecording: return LuskoOTPStrings.scanNeedsPermission
        case .captureFailed: return LuskoOTPStrings.scanCaptureFailed
        case .refused(let error): return LuskoOTPStrings.importError(error)
        case .found, .cancelled: return nil
        }
    }
}
