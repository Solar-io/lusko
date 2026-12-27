// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §1, §2.4, §2.5, §4.2). The non-UI half of the service: open the store off the main
// thread, and only once it is open install the routes, reconcile against upstream's list, and follow it. Stopping closes all of that. TEST-LINKED,
// so the route, the privacy wiring and uninstall are tested through this very object and not through a copy of it; `Live/LuskoClipService.swift`
// is the thin owner that hands it upstream's real publishers and window.

import Combine
import Foundation

final class LuskoClipEngine {
    let paths: LuskoClipPaths
    let queue: DispatchQueue
    private let defaults: UserDefaults
    private let upstreamImages: URL?

    private(set) var store: LuskoClipStore?
    private(set) var mirror: LuskoClipMirror?
    private(set) var openError: Error?
    private(set) var running = false
    private var reportValue: LuskoClipImport.Report?
    private var problemValue: LuskoClipProblem?
    /// Store writes that failed. Counts only; upstream is unaffected and the next reconcile picks up what was missed.
    private let failureLock = NSLock()
    private var failureCount = 0
    private var retentionTimer: DispatchSourceTimer?
    private var generation = 0
    /// `collections.json` follows a collection change five seconds after the LAST change (§4.2); a retention setting that changed is applied within
    /// five seconds (§6.1). Both are injectable so a test can run the burst logic quickly, and a second test runs the real delays.
    static let collectionsWriteDelay: TimeInterval = 5
    static let retentionSettingDelay: TimeInterval = 2
    private let collectionsDelay: TimeInterval
    private let settingDelay: TimeInterval
    private let pendingLock = NSLock()
    private var pendingCollectionsWrite: DispatchWorkItem?
    private var pendingSettingPass: DispatchWorkItem?
    private var seenSettings: (days: Int, limit: Int, imageBytes: Int64, richBytes: Int64)?
    private var settingsObserver: NSObjectProtocol?
    /// QR: nil reads no formatting at all (a test that is not about rich text, or a build that keeps none).
    private let richSource: LuskoClipRichSource?
    /// Q6: a copy passed every filter and is on its way to the store. The background run counts its quiet minute from here (§8.5). Main thread.
    var onCapture: (() -> Void)?
    private let observerLock = NSLock()
    private var committedObserver: ((LuskoClipCommitted) -> Void)?

    /// D8: told, on the main thread, after a batch of changes from upstream (a capture, an edit, a pin, a removal) has been committed to the store. The service
    /// sets it only while the window is open; with none set, the store queue pays one lock read and nothing else, and the capture sink is untouched.
    func observeCommits(_ observer: (() -> Void)?) {
        observeCommitted(observer.map { tell in { _ in tell() } })
    }

    /// The same, saying which lists the batch can have changed (R3, §3.4), so the panel reads two lists for a copy and not eight.
    func observeCommitted(_ observer: ((LuskoClipCommitted) -> Void)?) {
        observerLock.lock(); defer { observerLock.unlock() }
        committedObserver = observer
    }

    private var isObserved: Bool {
        observerLock.lock(); defer { observerLock.unlock() }
        return committedObserver != nil
    }

    /// Store queue, after a batch is applied.
    private func committed(_ what: @autoclosure () -> LuskoClipCommitted) {
        observerLock.lock()
        let observer = committedObserver
        observerLock.unlock()
        guard let observer else { return }
        let named = what()
        DispatchQueue.main.async { observer(named) }
    }

    var failures: Int { failureLock.lock(); defer { failureLock.unlock() }; return failureCount }
    /// The last thing that went wrong in a store write, with its reason.
    var problem: LuskoClipProblem? { failureLock.lock(); defer { failureLock.unlock() }; return problemValue }
    /// What the last reconcile did, as counts.
    var lastReport: LuskoClipImport.Report? { failureLock.lock(); defer { failureLock.unlock() }; return reportValue }

    init(paths: LuskoClipPaths = .live, defaults: UserDefaults = .standard, upstreamImages: URL? = nil,
         queue: DispatchQueue = DispatchQueue(label: "cloud.noet.lusko.clip-store", qos: .utility),
         collectionsDelay: TimeInterval = LuskoClipEngine.collectionsWriteDelay, settingDelay: TimeInterval = LuskoClipEngine.retentionSettingDelay,
         rich: LuskoClipRichSource? = nil) {
        self.richSource = rich
        self.collectionsDelay = collectionsDelay
        self.settingDelay = settingDelay
        self.paths = paths
        self.defaults = defaults
        self.upstreamImages = upstreamImages ?? paths.upstreamImages
        self.queue = queue
    }

    /// Opens the store (on the store queue; inline for a test that wants it settled), and on success wires everything. Main thread.
    ///
    /// `routes` carries only the two window closures; the engine adds `trim` and `clear` itself, because those are its own.
    func start<Entries: Publisher, Captured: Publisher>(entries: Entries, captured: Captured, snapshot: @escaping () -> [ClipboardHistoryEntry],
                                                       routes: LuskoClipRoutes, openInline: Bool = false, ready: ((Error?) -> Void)? = nil)
        where Entries.Output == [ClipboardHistoryEntry], Entries.Failure == Never, Captured.Output == ClipboardHistoryEntry, Captured.Failure == Never {
        guard !running else { ready?(nil); return }
        running = true
        openError = nil
        generation += 1
        let mine = generation
        let directory = paths.directory
        let finish: (Result<LuskoClipStore, Error>) -> Void = { [weak self] result in
            guard let self, self.running, self.generation == mine else {
                if case .success(let opened) = result { opened.close() }
                return
            }
            self.opened(result, entries: entries, captured: captured, snapshot: snapshot, routes: routes)
            ready?(self.openError)
        }
        if openInline {
            finish(Result { try LuskoClipStore(directory: directory) })
        } else {
            queue.async {
                let result = Result { try LuskoClipStore(directory: directory) }
                DispatchQueue.main.async { finish(result) }
            }
        }
    }

    private func opened<Entries: Publisher, Captured: Publisher>(_ result: Result<LuskoClipStore, Error>, entries: Entries, captured: Captured,
                                                                snapshot: @escaping () -> [ClipboardHistoryEntry], routes: LuskoClipRoutes)
        where Entries.Output == [ClipboardHistoryEntry], Entries.Failure == Never, Captured.Output == ClipboardHistoryEntry, Captured.Failure == Never {
        // The rich read attaches by item id on the store queue, and only if the row still exists and its text hash still matches (§2.6).
        let richCapture = richSource.flatMap { source in
            (try? result.get()).map { target in
                LuskoClipRichCapture(source: source, attach: { [queue] job, payload in
                    queue.async {
                        guard let id = target.itemID(upstreamID: job.entryID.uuidString) else { return }
                        _ = try? target.attachRich(itemID: id, rtf: payload.rtf, html: payload.html, contentHash: LuskoClipStore.contentHash(text: job.text))
                    }
                })
            }
        }
        // Routes first or never: a failed open leaves every route nil, so the shortcut keeps opening upstream's window (Q29).
        let error = LuskoClipBridge.engage(opening: { try result.get() }, routes: { _ in
            var built = routes
            built.rich = richCapture
            built.trim = { [weak self] ids in self?.mirror?.noteTrim(ids) }
            built.clear = { [weak self] cutoff in self?.mirror?.submit([.clear(cutoff)]) }
            return built
        })
        guard error == nil, case .success(let opened) = result else {
            openError = error
            // An upgrade that could not run is the one open failure worth a note of its own: the file is as it was and the next launch retries (R2).
            if case LuskoClipError.upgradeFailed(let why)? = error { noteFailure(LuskoClipProblem(kind: .upgrade, detail: why)) }
            running = false
            return
        }
        store = opened
        opened.onCollectionsChanged = { [weak self] in self?.collectionsChanged() }
        observeRetentionSettings()
        let initial = snapshot()
        let applier = LuskoClipApplier(store: opened, upstreamImages: upstreamImages, failed: { [weak self] _ in self?.noteFailure() })
        let mirror = LuskoClipMirror(initial: initial, queue: queue, snapshot: snapshot, apply: { [weak self] changes in
            // Which lists a batch touches is read around the write: a changed row's column before and after, so a re-filed row refreshes the list it left.
            let watched = self?.isObserved == true
            let before = watched ? LuskoClipCommitted.affected(by: changes, store: opened, afterwards: false) : .all
            applier.apply(changes)
            self?.committed(watched ? before.merged(with: LuskoClipCommitted.affected(by: changes, store: opened, afterwards: true)) : .all)
        })
        self.mirror = mirror
        mirror.afterCapture = { [weak self] entry in
            richCapture?.captured(entry)
            self?.onCapture?()
        }
        // Queued BEFORE the mirror subscribes, on a serial queue, so the reconcile always runs ahead of anything the mirror sends.
        let filters = LuskoClipImport.Filters.current(defaults)
        // READ, not taken: the stored Clear is forgotten only once it has been carried out (a failed one stays, and says so).
        let pending = LuskoClipBridge.pendingClear()
        let rebuild = opened.quarantinedFile != nil ? paths.collections : nil
        let images = upstreamImages
        let restored = paths.directory.deletingLastPathComponent().appendingPathComponent(LuskoBackupData.pendingCollectionsPath)
        let relabelQueue = queue
        queue.async { [weak self] in
            if let rebuild, let data = try? Data(contentsOf: rebuild) { _ = try? opened.importCollections(data) }
            // Collections from a restored backup. The file goes only once they are in the database.
            if let data = try? Data(contentsOf: restored), (try? opened.importCollections(data)) != nil {
                try? FileManager.default.removeItem(at: restored)
            }
            do {
                let report = try LuskoClipImport.reconcile(store: opened, entries: initial, upstreamImages: images, filters: filters, pendingClear: pending)
                self?.setReport(report)
                if report.pendingClearApplied, let pending { LuskoClipBridge.finishPendingClear(pending) }
                if let why = report.pendingClearError { self?.noteFailure(LuskoClipProblem(kind: .clear, detail: why)) }
                if report.failed > 0 { self?.noteFailure(LuskoClipProblem(kind: .importing, detail: "\(report.failed) of \(initial.count) entries: \(report.firstFailure ?? "unknown")")) }
            } catch {
                self?.noteFailure(LuskoClipProblem(kind: .importing, detail: LuskoClipProblem.describe(error)))
            }
            self?.applyRetention()
            // R10: rows from an older classifier are classified again, 500 to a job, so a capture waits for one batch and not for the library.
            LuskoClipRelabel.start(store: opened, queue: relabelQueue, rules: { LuskoClipLinkPaste.currentRules() },
                                   finished: { [weak self] totals in if totals.written > 0 { self?.committed(.all) } })
        }
        mirror.subscribe(entries: entries, captured: captured)
        scheduleRetention()
    }

    // MARK: Retention (§6.1: at start, hourly, when the window opens)

    func applyRetention() {
        guard let store else { return }
        _ = try? store.applyRetention(days: LuskoClipRetention.days(defaults: defaults), historyLimit: LuskoClipDefaults.historyLimit(defaults),
                                      maxImageBytes: LuskoClipDefaults.maxImageBytes(defaults), maxRichBytes: LuskoClipDefaults.maxRichBytes(defaults))
    }

    /// Settings, "Remove stored formatting": every payload goes, every row stays. Runs on the store queue; `completion` gets how many payloads went.
    func removeStoredFormatting(completion: @escaping (Int) -> Void) {
        queue.async { [weak self] in
            let removed = (try? self?.store?.removeAllRich()) ?? 0
            DispatchQueue.main.async { completion(removed) }
        }
    }

    /// Runs on the store queue, for a caller on the main thread (the window opening).
    func retentionNow() {
        queue.async { [weak self] in self?.applyRetention() }
    }

    // MARK: collections.json (§4.2): five seconds after the last change

    /// Any thread. Pushes the write out to `collectionsDelay` after the latest change, so a burst of filing is one write.
    func collectionsChanged() {
        pendingLock.lock(); defer { pendingLock.unlock() }
        pendingCollectionsWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let store = self.store else { return }
            do { try store.writeCollectionsFile() } catch { self.noteFailure() }
        }
        pendingCollectionsWrite = work
        queue.asyncAfter(deadline: .now() + collectionsDelay, execute: work)
    }

    /// Writes a pending `collections.json` now (quit, uninstall) instead of five seconds from now.
    func flushCollections() {
        pendingLock.lock()
        let work = pendingCollectionsWrite
        pendingCollectionsWrite = nil
        pendingLock.unlock()
        guard let work, !work.isCancelled else { return }
        work.cancel()
        queue.sync {
            guard let store = self.store else { return }
            do { try store.writeCollectionsFile() } catch { self.noteFailure() }
        }
    }

    // MARK: Retention settings (§6.1: within five seconds of the setting changing)

    private func currentSettings() -> (days: Int, limit: Int, imageBytes: Int64, richBytes: Int64) {
        (LuskoClipRetention.days(defaults: defaults), LuskoClipDefaults.historyLimit(defaults), LuskoClipDefaults.maxImageBytes(defaults),
         LuskoClipDefaults.maxRichBytes(defaults))
    }

    private func observeRetentionSettings() {
        seenSettings = currentSettings()
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { [weak self] _ in
            self?.settingsMayHaveChanged()
        }
    }

    /// `UserDefaults` says only that SOMETHING changed, so the three values retention reads are compared with the last ones seen.
    private func settingsMayHaveChanged() {
        pendingLock.lock(); defer { pendingLock.unlock() }
        let now = currentSettings()
        guard let seen = seenSettings, seen.days != now.days || seen.limit != now.limit || seen.imageBytes != now.imageBytes
                || seen.richBytes != now.richBytes else { return }
        seenSettings = now
        pendingSettingPass?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyRetention() }
        pendingSettingPass = work
        queue.asyncAfter(deadline: .now() + settingDelay, execute: work)
    }

    private func scheduleRetention() {
        retentionTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 3_600, repeating: 3_600, leeway: .seconds(60))
        timer.setEventHandler { [weak self] in self?.applyRetention() }
        timer.resume()
        retentionTimer = timer
    }

    private func setReport(_ report: LuskoClipImport.Report) {
        failureLock.lock(); reportValue = report; failureLock.unlock()
    }

    /// A store write that did not happen. `problem` says which and why in a few words, for the window, `--config-validate` and the next reader.
    private func noteFailure(_ problem: LuskoClipProblem = LuskoClipProblem(kind: .write, detail: "")) {
        failureLock.lock(); failureCount += 1; problemValue = problem; failureLock.unlock()
        LuskoClipProblemLog.record(problem, to: paths)
    }

    // MARK: Stopping

    /// Uninstall: close the window's routes, cancel both subscriptions, flush the queue, close the store (§2.5). The database stays on disk.
    func stop() {
        running = false
        generation += 1
        LuskoClipBridge.disengage()
        mirror?.cancel()
        mirror = nil
        retentionTimer?.cancel()
        retentionTimer = nil
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        settingsObserver = nil
        pendingLock.lock(); pendingSettingPass?.cancel(); pendingSettingPass = nil; pendingLock.unlock()
        // A collection change not yet written is written now, not lost.
        flushCollections()
        queue.sync { }
        store?.onCollectionsChanged = nil
        store?.close()
        store = nil
    }

    /// For tests and for quit: waits until every queued store job, and every flush that is due, has run.
    func settle() {
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            queue.sync { }
        }
    }
}

// MARK: - Which lists a commit touches (R3)

/// What a batch of committed changes can have changed on screen. History is always one of the lists, so `columns` names the others.
enum LuskoClipCommitted: Equatable, Sendable {
    /// A removal, a Clear, retention, or a change the store could not place: every list.
    case all
    /// These store columns, besides History.
    case columns(Set<String>)

    func merged(with other: LuskoClipCommitted) -> LuskoClipCommitted {
        switch (self, other) {
        case (.columns(let a), .columns(let b)): return .columns(a.union(b))
        default: return .all
        }
    }

    /// Store queue. A capture, an edit, a pin and a touch name the row's own column; anything that deletes, or a row the store cannot find, is `all`.
    /// Before the write a new row is not found yet, which says nothing; after it, a row not found says the change landed somewhere unknown.
    static func affected(by changes: [LuskoClipChange], store: LuskoClipStore, afterwards: Bool) -> LuskoClipCommitted {
        // A very large batch (the first import) is cheaper to read whole than to place one row at a time.
        guard changes.count <= 50 else { return .all }
        var columns = Set<String>()
        func place(_ id: UUID) -> LuskoClipCommitted? {
            if let column = store.column(ofUpstream: id.uuidString) { columns.insert(column); return nil }
            return afterwards ? .all : nil
        }
        for change in changes {
            switch change {
            case .capture(let entry): if let all = place(entry.id) { return all }
            case .edited(let entry): if let all = place(entry.id) { return all }
            case .imageText(let id, _): if let all = place(id) { return all }
            case .pinChanged(let id, _): if let all = place(id) { return all }
            case .touched(let id, _): if let all = place(id) { return all }
            case .leftUpstream, .removed, .clear: return .all
            }
        }
        return .columns(columns)
    }
}
