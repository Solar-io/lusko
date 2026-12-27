// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files for the UI: observable state on the main thread, the engine's blocking work on a queue of its own.
// Also the Finder service ("Share a Link with Lusko"), the clipboard, and the timer that ends expired shares.
// APP-ONLY.
//
// IDLE. With no ledger file, `start()` reads one path and stops: no process, no file, no timer.

import AppKit

extension LuskoShareFilesFeature {
    static func sync() {
        MainActor.assumeIsolated {
            LuskoShareFilesPlacement.placeOnFirstInstall(isInstalled: AppFeature.shareFiles.isAvailable)
            LuskoShareMenuBar.shared.sync()
        }
    }
}

@MainActor
final class LuskoShareService: NSObject, ObservableObject {
    static let shared = LuskoShareService()

    @Published private(set) var accounts: [LuskoShareAccount] = []
    @Published private(set) var shares: [LuskoShareItem] = []
    @Published private(set) var uploads: [LuskoShareUpload] = []
    /// What is missing before anything can be shared.
    @Published private(set) var setup = LuskoShareSetup.noAccount
    /// Where the next share goes, unless one asks for another account.
    @Published private(set) var chosenAccount: LuskoShareAccount?
    @Published private(set) var expiry = LuskoShareExpiry.never
    /// The last thing to tell the person (copied, or what went wrong), in their language.
    @Published private(set) var notice: LuskoShareNotice?
    /// False until the popover or the settings page has shown a problem.
    @Published private(set) var noticeWasSeen = true

    private var engine: LuskoShareEngine?
    /// What a failed upload was, for its Retry button.
    private var retries: [String: () -> Void] = [:]
    private let accountBox = AccountBox()
    private let work = DispatchQueue(label: "cloud.noet.lusko.share", qos: .userInitiated, attributes: .concurrent)
    private var timer: Timer?
    private var noticeCount = 0
    /// Asked to stop and not answered yet. The cloud can take seconds, and the row says so from the first one.
    private var stopping: Set<String> = []
    private var started = false

    private var strings: LuskoShareStrings { .current }

    var isInstalled: Bool { AppFeature.shareFiles.isAvailable }

    private var paths: LuskoCloudPaths? {
        LuskoCloudPaths.make(variant: LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier),
                             home: NSHomeDirectory())
    }

    /// Lusko's own copies and zips, for as long as an upload takes.
    private static func stagingPath(_ paths: LuskoCloudPaths) -> String { paths.supportDirectory + "/share-staging" }

    private static func ledgerPath(_ paths: LuskoCloudPaths) -> String { paths.supportDirectory + "/share-ledger.json" }

    private var hasLedger: Bool {
        paths.map { FileManager.default.fileExists(atPath: Self.ledgerPath($0)) } ?? false
    }

    // MARK: Launch

    /// At launch, installed or not: what was shared still has to end on time.
    func start() {
        guard !started else { return }
        started = true
        if let paths { try? FileManager.default.removeItem(atPath: Self.stagingPath(paths)) }   // left by a crash
        NSApp.servicesProvider = self
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
        ) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { LuskoShareService.shared.retryPending() } }
        }
        retryPending()
    }

    private func makeEngine() -> LuskoShareEngine? {
        if let engine { return engine }
        guard let paths, let supervisor = LuskoCloudMountService.shared.supervisor() else { return nil }
        let box = accountBox
        let made = LuskoShareEngine(.init(
            transport: { try Self.patientTransport(supervisor) },
            accounts: { box.value },
            ledger: LuskoShareLedger(path: Self.ledgerPath(paths), notice: LuskoUnreadableNotice.show),
            stagingDirectory: Self.stagingPath(paths),
            configuredLinkServer: { UserDefaults.standard.string(forKey: LuskoShareDefaults.linkServerKey) },
            wantsShortLinks: { UserDefaults.standard.bool(forKey: LuskoShareDefaults.shortLinksKey) }))
        engine = made
        return made
    }

    /// Listing and linking take longer than the health ping the default timeout is for.
    private nonisolated static func patientTransport(_ supervisor: LuskoRcloneSupervisor) throws -> LuskoRcTransport {
        guard case .success(let transport) = supervisor.ensureRunning() else { throw LuskoShareError.helper }
        return (transport as? LuskoUnixSocketTransport)?.withTimeout(90) ?? transport
    }

    /// Called first thing when the app quits, before the helper is stopped.
    func shutdown() { engine?.shutdown() }

    // MARK: State

    /// Re-reads the accounts and the list. Call when a page or menu appears.
    func refresh() {
        let configured = LuskoCloudMountConfig(document: LuskoConfigStore.shared.document).accounts
        accountBox.value = configured
        let buckets = storedBuckets
        let cloudMountIsOn = AppFeature.cloudMount.isAvailable
        publish(\.accounts, cloudMountIsOn
            ? configured.filter { !$0.readOnly && LuskoSharePath.providers.contains($0.type) }.map {
                LuskoShareAccount(id: $0.id, label: $0.label, provider: $0.type,
                                  providerName: LuskoCloudProviders.provider(for: $0.type).title, bucket: buckets[$0.id])
            }
            : [])
        let preferred = UserDefaults.standard.string(forKey: LuskoShareDefaults.accountKey)
        publish(\.chosenAccount, accounts.first { $0.id == preferred } ?? accounts.first)
        let stored = LuskoShareDefaults.expiry()
        publish(\.expiry, chosenAccount.map { stored.allowed(for: $0.provider) } ?? stored)
        publish(\.setup, .make(canRun: LuskoBuildAvailability.canRunHere(LuskoBuildAvailability.cloudMountID),
                              cloudMountIsOn: cloudMountIsOn, configured: configured.count, chosen: chosenAccount))
        guard hasLedger, let engine = makeEngine() else {
            publish(\.shares, [])
            return
        }
        let strings = strings
        publish(\.shares, engine.ledger.records()
            // Interrupted and cancelled uploads are clean-up, not shares, unless something had to be left.
            .filter { $0.phase == .attention || ($0.uploaded && $0.phase != .uploading) }
            .sorted { $0.createdAt > $1.createdAt }
            .compactMap { record in
                guard let provider = LuskoCloudProviderKind(rawValue: record.provider) else { return nil }
                return LuskoShareItem(
                    id: record.id, name: record.name, isFolder: record.isFolderLink, provider: provider,
                    accountLabel: configured.first { $0.id == record.accountID }?.label ?? record.accountID,
                    created: Date(timeIntervalSince1970: record.createdAt),
                    expires: record.expiresAt.map { Date(timeIntervalSince1970: $0) },
                    bytes: record.bytes, link: record.phase == .ready && !stopping.contains(record.id) ? record.bestLink : nil,
                    isShortLink: record.shortLink != nil, canGetShortLink: engine.canShorten(record),
                    isStopping: record.phase == .removing || stopping.contains(record.id),
                    problem: record.note.map(strings.note))
            })
    }

    /// Writes only what changed, so an open popover and the icon are not redrawn for nothing.
    private func publish<T: Equatable>(_ path: ReferenceWritableKeyPath<LuskoShareService, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    // MARK: Settings

    func choose(account id: String) {
        UserDefaults.standard.set(id, forKey: LuskoShareDefaults.accountKey)
        refresh()
    }

    func choose(expiry: LuskoShareExpiry) {
        UserDefaults.standard.set(expiry.rawValue, forKey: LuskoShareDefaults.expiryKey)
        refresh()
    }

    /// Who would make the short links, or nil when nobody does: then short links are not mentioned at all.
    var shortLinkHost: String? {
        guard let provider = chosenAccount?.provider else { return nil }
        return LuskoShareLinkService.server(
            provider: provider, configured: UserDefaults.standard.string(forKey: LuskoShareDefaults.linkServerKey))?.host
    }

    // MARK: Telling the person

    private func tell(_ tone: LuskoShareNotice.Tone, _ text: String, share: String? = nil) {
        noticeCount += 1
        let made = LuskoShareNotice(id: noticeCount, tone: tone, text: text, shareID: share)
        noticeWasSeen = tone != .problem || LuskoShareMenuBar.shared.isOpen
        notice = made
        // Good news goes by itself. A problem stays until it is dismissed or something else happens.
        guard tone != .problem else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (tone == .copied ? 3 : 6)) { [weak self] in
            if self?.notice?.id == made.id { self?.notice = nil }
        }
    }

    func dismissNotice() {
        notice = nil
        noticeWasSeen = true
    }

    /// The popover or the settings page is showing it now.
    func markNoticeSeen() { publish(\.noticeWasSeen, true) }

    /// Why a request was not started.
    func turnAway(_ error: LuskoShareError) { tell(.problem, strings.error(error)) }

    // MARK: Share

    /// Uploads a copy and puts its link on the clipboard. `accountID` and `expiry` default to the settings.
    /// Returns the id to `cancel`, or nil when nothing was started (`notice` says why).
    @discardableResult
    func share(_ urls: [URL], identities: [LuskoShareIdentity]? = nil, accountID: String? = nil, expiry: LuskoShareExpiry? = nil,
               completion: ((Result<String, LuskoShareError>) -> Void)? = nil) -> String? {
        refresh()
        func refuse(_ error: LuskoShareError, _ text: String? = nil) -> String? {
            tell(.problem, text ?? strings.error(error))
            completion?(.failure(error))
            return nil
        }
        guard isInstalled else { return refuse(.noAccount, strings.turnOnFirst) }
        guard !urls.isEmpty else { return refuse(.nothingToShare) }
        // An account that was asked for and is gone is not silently replaced by another one.
        let account = accountID != nil ? accounts.first { $0.id == accountID } : chosenAccount
        guard let account else { return refuse(.noAccount) }
        guard !account.needsBucket else { return refuse(.chooseBucket) }
        guard let engine = makeEngine() else { return refuse(.helper) }
        let id = LuskoShareEngine.newToken()
        let request = LuskoShareRequest(
            urls: urls, identities: identities, accountID: account.id, expiry: expiry ?? LuskoShareDefaults.expiry(),
            zip: UserDefaults.standard.bool(forKey: LuskoShareDefaults.zipKey), bucket: account.bucket, strings: strings, id: id)
        let first = urls[0].lastPathComponent
        uploads.append(LuskoShareUpload(id: id, name: urls.count == 1 ? first : "\(first) +\(urls.count - 1)",
                                        accountLabel: account.label))
        work.async {
            let result = engine.share(request) { id, sent, total in
                DispatchQueue.main.async { MainActor.assumeIsolated { self.progress(id, sent, total) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if case .failure(let error) = result, error != .cancelled {
                    self.retries[id] = { [weak self] in
                        self?.share(urls, identities: identities, accountID: account.id, expiry: expiry)
                    }
                    LuskoAppLog.shared.add("share", "Upload failed (\(account.provider.rawValue)): \(error.logName)")
                }
                self.finished(id, result, completion)
            } }
        }
        return id
    }

    private func progress(_ id: String, _ sent: Int64, _ total: Int64) {
        guard let index = uploads.firstIndex(where: { $0.id == id }) else { return }
        uploads[index].sent = sent
        uploads[index].total = total
    }

    private func finished(_ id: String, _ result: Result<LuskoShareOutcome, LuskoShareError>,
                          _ completion: ((Result<String, LuskoShareError>) -> Void)?) {
        if case .failure(let error) = result, error != .cancelled,
           let index = uploads.firstIndex(where: { $0.id == id }) {
            uploads[index].problem = strings.error(error)
        } else {
            uploads.removeAll { $0.id == id }
        }
        switch result {
        case .success(let outcome):
            changed()
            if let link = outcome.record.bestLink {
                // Anything out of the ordinary is said in words; otherwise "Copied" is enough.
                let more = [outcome.shortLinkFailed ? strings.fullLinkCopied : nil,
                            outcome.leftOut > 0 ? strings.leftOut(outcome.leftOut) : nil].compactMap { $0 }
                copy(link, share: id, saying: more.isEmpty ? nil : more.joined(separator: " "))
            }
            completion?(.success(outcome.record.id))
        case .failure(let error):
            changed()
            if error != .cancelled { tell(.problem, strings.error(error)) }
            completion?(.failure(error))
        }
    }

    /// Also dismisses a failed upload's row.
    func cancel(_ id: String) {
        if retries.removeValue(forKey: id) != nil {
            uploads.removeAll { $0.id == id }
        } else {
            engine?.cancel(id)
        }
    }

    func retry(_ id: String) {
        guard let again = retries.removeValue(forKey: id) else { return }
        uploads.removeAll { $0.id == id }
        dismissNotice()
        again()
    }

    // MARK: A share

    @discardableResult
    func copyLink(_ id: String) -> Bool {
        guard let link = shares.first(where: { $0.id == id })?.link else { return false }
        copy(link, share: id)
        return true
    }

    /// "Get short link": makes it and copies it.
    func getShortLink(_ id: String, completion: ((Result<String, LuskoShareError>) -> Void)? = nil) {
        perform({ $0.makeShortLink(id) }) { result in
            switch result {
            case .success(let record):
                let link = record.bestLink ?? ""
                self.copy(link, share: id)
                completion?(.success(link))
            case .failure(let error):
                self.tell(.problem, self.strings.error(error))
                completion?(.failure(error))
            }
        }
    }

    func stopSharing(_ id: String, completion: ((LuskoShareStopResult) -> Void)? = nil) {
        stopping.insert(id)
        let isRunning = perform({ $0.stopSharing(id) }) { result in
            self.stopping.remove(id)
            self.refresh()
            switch result {
            case .stopped: self.tell(.done, self.strings.stopped)
            case .notFound: self.tell(.problem, self.strings.error(.notFound))
            case .incomplete(let shortLink, let copyRemains, let note):
                self.tell(.problem, [note.map(self.strings.note),
                                     shortLink ? self.strings.shortLinkRemains : nil,
                                     copyRemains && note == nil ? self.strings.copyRemains : nil]
                    .compactMap { $0 }.joined(separator: " "))
            }
            completion?(result)
        }
        if !isRunning { stopping.remove(id) }
    }

    /// `true` means the link changed. The new one is copied, because the old one ends as it was going to.
    func setExpiry(_ id: String, _ expiry: LuskoShareExpiry,
                   completion: ((Result<Bool, LuskoShareError>) -> Void)? = nil) {
        perform({ $0.setExpiry(id, expiry) }) { result in
            switch result {
            case .success(let change):
                if change.linkChanged, let link = change.record.bestLink {
                    self.copy(link, share: id, saying: self.strings.linkChanged)
                }
                completion?(.success(change.linkChanged))
            case .failure(let error):
                self.tell(.problem, self.strings.error(error))
                completion?(.failure(error))
            }
        }
    }

    /// Drops a row with a `problem`. The cloud is not touched.
    func forget(_ id: String) {
        perform({ $0.forget(id) }) { _ in }
    }

    /// Ends expired shares and finishes what was left. Safe to call at any time.
    func retryPending() {
        guard hasLedger else { return }
        refresh()
        perform({ $0.processDue() }) { _ in }
    }

    // MARK: S3 buckets

    private var storedBuckets: [String: String] {
        UserDefaults.standard.dictionary(forKey: LuskoShareDefaults.bucketsKey) as? [String: String] ?? [:]
    }

    func loadBuckets(_ accountID: String, completion: @escaping (Result<[String], LuskoShareError>) -> Void) {
        refresh()
        guard let account = accountBox.value.first(where: { $0.id == accountID }), account.type == .s3,
              let supervisor = LuskoCloudMountService.shared.supervisor() else {
            completion(.failure(.noAccount))
            return
        }
        work.async {
            let result = Result {
                try LuskoShareCloud(transport: try Self.patientTransport(supervisor), account: account,
                                    folder: "").buckets()
            }.mapError(LuskoShareError.from)
            DispatchQueue.main.async { completion(result) }
        }
    }

    func setBucket(_ bucket: String, for accountID: String) {
        guard LuskoSharePath.isBucket(bucket) else { return }
        var buckets = storedBuckets
        buckets[accountID] = bucket
        UserDefaults.standard.set(buckets, forKey: LuskoShareDefaults.bucketsKey)
        refresh()
    }

    // MARK: Finder service (Info.plist NSServices, message "luskoShareFiles")

    @objc func luskoShareFiles(_ pasteboard: NSPasteboard, userData: String?,
                               error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // Any app can call this, not only Finder, so nothing is uploaded before the person says so. The caller waits
        // for this to return, and the question can take a while.
        DispatchQueue.main.async { MainActor.assumeIsolated { LuskoShareFlow.requested(urls) } }
    }

    // MARK: Helpers

    @discardableResult
    private func perform<T>(_ body: @escaping (LuskoShareEngine) -> T, then: @escaping @MainActor (T) -> Void) -> Bool {
        refresh()
        guard let engine = makeEngine() else {
            tell(.problem, strings.error(.helper))
            return false
        }
        work.async {
            let result = body(engine)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.changed()
                    then(result)
                }
            }
        }
        return true
    }

    /// Puts the link on the clipboard, on upstream's one pasteboard lane so a stuck clipboard cannot freeze Lusko, and
    /// says "copied" only once it is there.
    private func copy(_ link: String, share: String, saying text: String? = nil) {
        GeneralPasteboardAccess.shared.async({
            NSPasteboard.general.clearContents()
            NSPasteboard.general.declareVorssaintSource()
            return NSPasteboard.general.setString(link, forType: .string)
        }, then: { copied in
            MainActor.assumeIsolated {
                if copied {
                    self.tell(text == nil ? .copied : .done, text ?? self.strings.linkCopied, share: share)
                } else {
                    self.tell(.problem, self.strings.copyFailed, share: share)
                }
            }
        })
    }

    private func changed() {
        refresh()
        timer?.invalidate()
        timer = nil
        guard let next = engine?.nextWake() else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { LuskoShareService.shared.retryPending() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private final class AccountBox: @unchecked Sendable {
        private let lock = NSLock()
        private var accounts: [LuskoCloudAccount] = []
        var value: [LuskoCloudAccount] {
            get { lock.withLock { accounts } }
            set { lock.withLock { accounts = newValue } }
        }
    }
}
