// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2. The single owner of the runtime. APP-ONLY. `sync()` is upstream's binding contract verbatim: idempotent, lazy, main
// thread. It is also `LuskoClipFeature`'s `sync()` witness, so `LuskoRegistry.bindings` reaches it with no upstream `FeatureRuntime` edit.
//
// Installed: open the store off the main thread and, once it is open, route the shortcut to the window and follow upstream's list.
// Uninstalled: close the window, cancel the subscriptions, close the store and set every route to nil (docs/lusko/WPQ-CLIPBOARD.md §2.5).
// The engine (`LuskoClipEngine`) is the testable half; this file only hands it upstream's real publishers and window.

import AppKit
import Combine
import os

extension LuskoClipFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoClipService.shared.sync() }
    }
}

@MainActor
final class LuskoClipService: ObservableObject {
    static let shared = LuskoClipService()

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "LuskoClip")

    enum Phase: Equatable {
        case stopped, opening, running
        case failed(String)
    }

    @Published private(set) var phase: Phase = .stopped
    @Published private(set) var status = LuskoClipStatus()

    private(set) var engine: LuskoClipEngine?
    /// "Ready to review", once the store is open.
    private(set) var review: LuskoClipReviewQueue?
    private var background: LuskoClipAIBackground?
    /// What a failed background run said, for the banner.
    private var lastAIFailure: String?
    private lazy var window = LuskoClipPanelController(service: self)
    private var quitObserver: NSObjectProtocol?
    private var colorFormatsObserver: NSObjectProtocol?
    private var centralAIObserver: NSObjectProtocol?

    private init() {}

    var isInstalled: Bool { AppFeature.clipboardOrganizer.isAvailable }

    var store: LuskoClipStore? { engine?.store }

    // MARK: sync

    func sync() {
        defer { LuskoClipDoubleTap.shared.sync() }
        if isInstalled {
            start()
            ensureHistoryInstalled()
        } else {
            stop()
        }
    }

    /// §12.2: installed with upstream's history missing installs it through the hub's own path, next turn (sync runs inside that loop).
    private func ensureHistoryInstalled() {
        guard LuskoClipDependency.needsHistoryInstall(organizerInstalled: isInstalled, historyInstalled: AppFeature.clipboardHistory.isAvailable) else { return }
        DispatchQueue.main.async {
            if AppFeature.clipboardOrganizer.isAvailable, !AppFeature.clipboardHistory.isAvailable {
                FeatureRuntime.shared.setAvailable([.clipboardHistory], true)
            }
        }
    }

    private func start() {
        guard engine == nil else { return }
        // QR: the formatting of an accepted copy is read on upstream's own pasteboard lane (§2.6).
        let engine = LuskoClipEngine(paths: .live, rich: LuskoClipRichSource(board: NSPasteboard.general, lane: .general, keepFormatting: { LuskoClipDefaults.keepRichText() }))
        self.engine = engine
        phase = .opening
        let history = ClipboardHistoryService.shared
        let routes = LuskoClipRoutes(
            toggle: { [weak self] in MainActor.assumeIsolated { self?.toggleWindow() ?? false } },
            show: { [weak self] in MainActor.assumeIsolated { self?.showWindow(trigger: "show") ?? false } })
        engine.start(entries: history.$entries, captured: history.capturedEntry, snapshot: { history.entries }, routes: routes) { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    Self.log.error("the Clipboard Organizer store did not open: \(String(describing: error), privacy: .public)")
                    self.phase = .failed(Self.explain(error))
                } else {
                    self.phase = .running
                    self.startAI(engine)
                    self.followImport(engine)
                }
                self.refreshStatus()
            }
        }
        // A color's Customize Formats opens Settings on the Colors tab.
        colorFormatsObserver = NotificationCenter.default.addObserver(forName: LuskoClipColorFormats.customizeRequested, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                LuskoClipSettingsNavigation.shared.requested = .colors
                self?.window.openOrganizerSettings()
            }
        }
        // A model, key or agreement changed in Lusko settings, AI Models: show it, and drop a background run that was waiting on the old answer.
        centralAIObserver = NotificationCenter.default.addObserver(forName: LuskoAICentralStore.didCommit, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.aiSettingsChanged()
                self?.background?.cancel()
            }
        }
        // Quit: let the store queue finish what it was given. No AppDelegate edit.
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak engine] _ in
            engine?.flushCollections()
            engine?.settle()
        }
    }

    private func stop() {
        guard engine != nil || phase != .stopped else { return }
        window.hide()
        background?.cancel()
        background = nil
        review = nil
        engine?.onCapture = nil
        engine?.stop()
        engine = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        if let colorFormatsObserver { NotificationCenter.default.removeObserver(colorFormatsObserver) }
        colorFormatsObserver = nil
        if let centralAIObserver { NotificationCenter.default.removeObserver(centralAIObserver) }
        centralAIObserver = nil
        phase = .stopped
        refreshStatus()
    }

    private static func explain(_ error: Error) -> String {
        if case LuskoClipError.newerSchema = error { return LuskoClipStrings.storeNewer }
        if case LuskoClipError.upgradeFailed = error { return LuskoClipStrings.storeUpgradeFailed }
        return LuskoClipStrings.storeUnavailable
    }

    /// Never a second connection beside the store's own (`LuskoClipStatus.inProcess`): with the store open the counts are read on its queue.
    func refreshStatus() {
        let opening = phase == .opening
        guard let engine, let store = engine.store else {
            if let status = LuskoClipStatus.inProcess(store: nil, opening: opening) { self.status = status }
            return
        }
        engine.queue.async { [weak self] in
            guard let status = LuskoClipStatus.inProcess(store: store, opening: false) else { return }
            DispatchQueue.main.async { self?.status = status }
        }
    }

    // MARK: Window

    /// Line 1. True means the organizer handled it.
    func toggleWindow() -> Bool {
        guard phase == .running else { return false }
        if window.isVisible {
            window.hide()
        } else {
            let event = NSApp.currentEvent
            let mouse: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
            showWindow(trigger: LuskoClipTrigger.forToggle(eventIsMouse: event.map { mouse.contains($0.type) } ?? false,
                                                           eventAge: event.map { ProcessInfo.processInfo.systemUptime - $0.timestamp }))
        }
        return true
    }

    func hideWindow() { window.hide() }

    /// Line 2 and the Settings button.
    @discardableResult
    func showWindow(trigger: String) -> Bool {
        guard phase == .running, let engine else { return false }
        LuskoClipOpenLog.record(trigger, to: engine.paths)
        engine.retentionNow()
        window.show()
        return true
    }

    /// The panel's "Ready to review (N)".
    func openReview(trigger: String) {
        guard showWindow(trigger: trigger) else { return }
        window.showReview()
    }

    /// The reconcile was queued before the store reported open, on a serial queue, so anything queued now runs after it (§5: the window stays usable meanwhile).
    private func followImport(_ engine: LuskoClipEngine) {
        window.state.importing = true
        engine.queue.async { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.window.state.importing = false
                    self?.window.model?.reload()
                    self?.refreshStatus()
                    if let self { self.refreshWindowState(self.window.state) }
                }
            }
        }
    }

    /// What the window says about the app around it (§4.2, §8.5, §12.2).
    func refreshWindowState(_ state: LuskoClipWindowState) {
        let defaults = UserDefaults.standard
        let history = ClipboardHistoryService.shared
        let missing = LuskoClipDependency.missing(historyInstalled: AppFeature.clipboardHistory.isAvailable, captureOn: defaults.bool(forKey: DefaultsKey.clipboardHistoryEnabled),
                                                  shortcutOn: defaults.bool(forKey: DefaultsKey.clipboardHistoryShortcutEnabled),
                                                  shortcutRegistered: !history.shortcutRegistrationFailed, opensWithShortcut: LuskoClipDefaults.opensWithShortcut())
        // "Off" for the shortcut is the person's own choice, not a problem, and the window now open was reached some other way.
        state.missing = missing.filter { $0 != .opensWithShortcutOff }
        state.writeFailures = engine?.failures ?? 0
        state.problem = engine?.problem
        state.storeWasRebuilt = engine?.store?.quarantinedFile != nil
        state.aiOffered = Self.aiConfig().enabled
        guard let engine, let store = engine.store else { return }
        engine.queue.async { [weak self] in
            let paused = store.aiConsecutiveFailures() >= LuskoClipAIBatch.pauseAfterFailures
            DispatchQueue.main.async {
                MainActor.assumeIsolated { state.aiPaused = paused && Self.aiConfig().runsInBackground ? LuskoClipStrings.aiPaused(self?.lastAIFailure) : nil }
            }
        }
    }

    func openClipboardSettings() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.clipboard), targetFeature: .clipboardHistory, sidebarFeature: nil)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    func openOrganizerSettings() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.mixer(LuskoClipFeature.descriptor.id)), targetFeature: .clipboardOrganizer, sidebarFeature: nil)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    // MARK: AI (§8.5)

    private static func aiConfig() -> LuskoClipAIConfig { LuskoConfigStore.shared.document.clipboardOrganizer?.ai ?? LuskoClipAIConfig() }

    private func startAI(_ engine: LuskoClipEngine) {
        guard let store = engine.store else { return }
        let review = LuskoClipReviewQueue(store: store, queue: engine.queue) { [weak self] in
            MainActor.assumeIsolated {
                self?.window.model?.reload()
                self?.refreshStatus()
            }
        }
        self.review = review
        review.reload()
        let background = LuskoClipAIBackground(
            chosen: { MainActor.assumeIsolated { Self.aiConfig().runsInBackground } },
            batch: { MainActor.assumeIsolated { LuskoClipAIGateSetup.batch(store: store) } },
            finished: { [weak self] outcome in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lastAIFailure = outcome.failure
                    self.review?.reload()
                    self.refreshWindowState(self.window.state)
                }
            })
        self.background = background
        engine.onCapture = { [weak background] in background?.noteCopy() }
    }

    /// A manual run: "Suggest a collection" for a selection, "Organize recent" for nil.
    func suggest(rows ids: [String]?, completion: @escaping (LuskoClipAIOutcome) -> Void) {
        guard let store else { return completion(LuskoClipAIOutcome()) }
        let batch = LuskoClipAIGateSetup.batch(store: store)
        Task.detached {
            let outcome = await batch.run(ids: ids)
            await MainActor.run {
                self.lastAIFailure = outcome.failure
                self.review?.reload()
                completion(outcome)
            }
        }
    }

    // MARK: Formatting

    /// Settings, "Remove stored formatting": the RTF and HTML of every item goes and the items stay (§14).
    func removeStoredFormatting(completion: @escaping (Int) -> Void) {
        guard let engine else { return completion(0) }
        engine.removeStoredFormatting { [weak self] removed in
            self?.refreshStatus()
            completion(removed)
        }
    }

    // MARK: Erase

    /// Settings, Erase everything: every row goes, pinned and collection items too, and so does upstream's own list (§6.1).
    func erase(completion: @escaping (Int) -> Void) {
        guard let engine, let store = engine.store else { return completion(0) }
        let history = ClipboardHistoryService.shared
        for entry in history.entries { history.remove(entry) }
        LuskoRecovery.removeClipboard()
        history.scrubBackups(.erase)
        engine.queue.async {
            let removed = (try? store.eraseEverything()) ?? 0
            DispatchQueue.main.async { [weak self] in
                self?.refreshStatus()
                completion(removed)
            }
        }
    }
}

// MARK: - The Settings page

extension LuskoClipService: LuskoClipSettingsActions {
    /// Far past any real export, so a wrong file chosen by mistake is refused before it is read.
    private static let largestImport = 64 * 1_024 * 1_024

    func openWindow() { showWindow(trigger: "settings") }

    func askToClearHistory() {
        guard showWindow(trigger: "settings") else { return }
        window.askToClearHistory()
    }

    /// As Clipboard settings does for the same picker. The store follows on its own, from the defaults change.
    func retentionChanged() { ClipboardHistoryService.shared.trimToLimit() }

    func removeFormatting(completion: @escaping (Int) -> Void) { removeStoredFormatting(completion: completion) }

    func eraseEverything(completion: @escaping (Int) -> Void) { erase(completion: completion) }

    func aiSettingsChanged() {
        refreshWindowState(window.state)
        if !Self.aiConfig().runsInBackground { background?.cancel() }
    }

    func exportCollections(to url: URL, completion: @escaping (Bool) -> Void) {
        guard let engine, let store = engine.store else { return completion(false) }
        engine.queue.async {
            // Private from the first byte, like everything else the feature writes: it holds the text of every snippet.
            let worked = (try? store.exportCollections()).map { FileManager.default.createFile(atPath: url.path, contents: $0, attributes: [.posixPermissions: 0o600]) } ?? false
            DispatchQueue.main.async { completion(worked) }
        }
    }

    func importCollections(from url: URL, completion: @escaping (LuskoClipImportedCollections?, String?) -> Void) {
        guard let engine, let store = engine.store else { return completion(nil, LuskoClipStrings.importNotRunning) }
        engine.queue.async {
            var imported: LuskoClipImportedCollections?
            var reason: String?
            if ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > Self.largestImport {
                reason = LuskoClipStrings.importTooLarge
            } else {
                do {
                    let data = try Data(contentsOf: url)
                    imported = try? store.importCollections(data)  // not our file: the page's own sentence says so
                } catch {
                    reason = LuskoClipStrings.importFailedBecause(error.localizedDescription)
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.refreshStatus() }
                completion(imported, reason)
            }
        }
    }
}
