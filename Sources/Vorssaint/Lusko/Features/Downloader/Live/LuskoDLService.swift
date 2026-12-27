// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D2. The running side of the Downloader: owns the `LuskoDLQueue`, builds the real engine
// from the bundled helpers, and answers the quit question (docs/lusko/WPI-DOWNLOADER.md §3.1).
// APP-ONLY (the test binary does not glob `Live/`).
//
// `sync()` follows upstream's contract (idempotent, lazy, main thread). Installed, it builds the
// queue and restores the saved jobs; uninstalled, it stops the children and drops the queue. It
// starts no process by itself: yt-dlp runs only while a job is active.

import AppKit
import Foundation

extension LuskoDLFeature {
    static func sync() {
        LuskoDLQuitPrompt.install()
        MainActor.assumeIsolated {
            LuskoDLService.shared.sync()
            LuskoDLClipboardController.shared.sync()  // D6: no-op unless the owner turned it on
        }
    }
}

@MainActor
final class LuskoDLService: ObservableObject {
    static let shared = LuskoDLService()

    @Published private(set) var jobs: [LuskoDLJob] = []
    @Published private(set) var helperLocation: LuskoDLHelperLocation = .missing(expected: "")

    private var queue: LuskoDLQueue?

    /// Page resolver: set when an opted-in page showed no video of its own (it may need a login),
    /// cleared when one resolves. Shown next to "Sign in to sites" in Settings.
    @Published private(set) var signInHint: String?

    private func notePageOutcome(_ pageURL: URL, _ outcome: LuskoDLResolution) {
        if case .resolved = outcome { signInHint = nil }
        else { signInHint = LuskoDLPageStrings.signInHint(host: pageURL.host ?? "the site") }
    }

    // D5: the engine updater.
    @Published private(set) var engineInfo = LuskoDLEngineInfo.unknown
    private var engineStore: LuskoDLEngineStore?
    private var bundledHelpers: LuskoDLHelpers?
    private var bundledVersion: LuskoDLEngineVersion?
    private var updateLoop: Task<Void, Never>?

    private init() {}

    var isInstalled: Bool { AppFeature.downloader.isAvailable }
    var isEngineAvailable: Bool { if case .available = helperLocation { return true }; return false }
    var runningCount: Int { LuskoDLQuitGate.running(in: jobs) }

    func sync() {
        isInstalled ? start() : stop()
    }

    // MARK: Settings (config.json -> extras["downloader"])

    /// Bumped after a settings write so views re-read `settings`.
    @Published private(set) var settingsRevision = 0

    var settings: LuskoDLSettings { LuskoDLSettings(document: LuskoConfigStore.shared.document) }
    var home: String { NSHomeDirectory() }

    func page() -> LuskoDLPage {
        LuskoDLSurface.page(jobs: jobs, engineAvailable: isEngineAvailable, home: home)
    }

    func setFormat(_ choice: LuskoDLFormatChoice) {
        updateSettings { $0.format = choice }
    }

    /// D5: one edit from the panel's options menu or the Settings page.
    func change(_ change: LuskoDLSettingChange) {
        updateSettings { change.apply(to: &$0) }
        if case .autoUpdateEngine = change { scheduleEngineChecks() }
    }

    func engineSection() -> LuskoDLEngineSection {
        LuskoDLEngineSection.make(info: engineInfo, autoCheck: settings.autoUpdateEngine,
                                  engineAvailable: isEngineAvailable, now: Date())
    }

    func setDestination(path: String) {
        let stored = LuskoDLSettings.storedForm(of: path, home: home)
        guard LuskoDLSettings.isUsableDestination(stored) else { return }
        updateSettings { $0.destination = stored }
    }

    private func updateSettings(_ body: (inout LuskoDLSettings) -> Void) {
        LuskoConfigStore.shared.mutate { document in
            var settings = LuskoDLSettings(document: document)
            body(&settings)
            settings.store(into: &document)
        }
        LuskoConfigStore.shared.save()
        settingsRevision += 1
    }

    // MARK: Commands

    /// Queue a link with the saved format and folder. Returns the reason it was refused, checked
    /// here synchronously so the panel can show it under the field at once; the queue checks again.
    @discardableResult
    func add(urlText: String, format: LuskoDLFormatChoice? = nil) -> LuskoDLRejection? {
        if case .failure(let reason) = LuskoDLInput.validate(urlText) { return reason }
        guard let queue else { return nil }
        let options = settings.overriding(format: format).options(home: home)
        Task { await queue.add(urlText: urlText, options: options) }
        return nil
    }

    func perform(_ action: LuskoDLRowAction, id: UUID) {
        let loginBrowser = settings.loginBrowser
        if action == .reveal {
            reveal(id)
            return
        }
        if action == .grantAccess {
            Permissions.shared.openFullDiskAccessSettings()
            return
        }
        guard let queue else { return }
        Task {
            switch action {
            case .pause:  await queue.pause(id)
            case .resume: await queue.resume(id)
            case .cancel: await queue.cancel(id)
            case .retry:  await queue.retry(id, loginBrowser: .some(loginBrowser))
            case .remove: await queue.remove(id)
            case .reveal, .grantAccess: break
            }
        }
    }

    func clearFinished() {
        guard let queue else { return }
        Task { await queue.clearFinished() }
    }

    /// Selects the file in Finder, or opens its folder when the file has been moved.
    private func reveal(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if let path = job.outputPath, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        let folder = job.outputPath.map { ($0 as NSString).deletingLastPathComponent } ?? job.options.destination
        NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
    }

    private func start() {
        guard queue == nil else { return }
        let location = LuskoDLHelperLocation.locate(bundlePath: Bundle.main.bundlePath)
        helperLocation = location
        let variant = LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier)
        let engineStore = LuskoDLEngineStore(root: LuskoDLEngineStore.root(
            supportDirectory: LuskoDLPaths.supportDirectory(variant: variant, home: NSHomeDirectory())))
        self.engineStore = engineStore
        let engine: any LuskoDLDownloading
        var knownExecutables: @Sendable () -> [String] = { [] }
        switch location {
        case .available(let helpers):
            // D5: the updated engine when one has passed its self-test, else the bundled one,
            // decided per call so an update applies to the next job without a relaunch.
            engine = LuskoDLResolvingEngine(store: engineStore, bundled: helpers)
            bundledHelpers = helpers
            knownExecutables = { engineStore.knownExecutables(bundled: helpers) }
        case .missing:
            engine = LuskoDLUnavailableEngine()
            bundledHelpers = nil
        }
        let store = LuskoDLFileStore(path: LuskoDLPaths.queueFile(variant: variant, home: NSHomeDirectory()),
                                     notice: LuskoUnreadableNotice.show)
        let queue = LuskoDLQueue(engine: engine, store: store, maxConcurrent: 2,
                                 reapOrphan: { pid in
                                     for executable in knownExecutables()
                                     where LuskoDLOrphan.reap(pid: pid, expectedExecutable: executable) { break }
                                 },
                                 pageSniffer: LuskoDLPageSnifferLive(),
                                 pageOutcome: { [weak self] url, outcome in
                                     Task { @MainActor in self?.notePageOutcome(url, outcome) }
                                 })
        self.queue = queue
        refreshEngineInfo()
        scheduleEngineChecks()
        Task {
            await queue.observe { [weak self] jobs in
                Task { @MainActor in self?.jobs = jobs }
            }
            await queue.restore()
        }
    }

    private func stop() {
        updateLoop?.cancel()
        updateLoop = nil
        engineStore = nil
        guard let queue else { return }
        self.queue = nil
        jobs = []
        Task { await queue.shutdown() }
    }

    // MARK: Engine updates (D5)

    /// Reads the version of the engine in use. Runs `--version` (about 0.2 s) off the main thread.
    private func refreshEngineInfo() {
        guard let store = engineStore, let bundled = bundledHelpers else {
            engineInfo = LuskoDLEngineInfo(version: nil, updated: false, status: nil, isChecking: false)
            return
        }
        let status = store.readStatus()
        Task { [weak self] in
            let resolved = store.resolve(bundled: bundled)
            let version = await Self.version(of: resolved.helpers.ytdlp)
            let bundledVersion = resolved.updatedVersion == nil
                ? version : await Self.version(of: bundled.ytdlp)
            await MainActor.run {
                guard let self else { return }
                self.bundledVersion = bundledVersion.flatMap(LuskoDLEngineVersion.init)
                self.engineInfo = LuskoDLEngineInfo(version: version, updated: resolved.updatedVersion != nil,
                                                    status: status, isChecking: self.engineInfo.isChecking)
            }
        }
    }

    private nonisolated static func version(of executable: String) async -> String? {
        let result = await LuskoDLProcessRunner.run(executable: executable, arguments: ["--version"],
                                                    captureStdout: true, timeout: 30)
        guard result.succeeded else { return nil }
        let text = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// One loop per installed Downloader: checks when due (daily), looks again every hour, so a Mac
    /// that was asleep at the due time still checks soon after waking.
    private func scheduleEngineChecks() {
        updateLoop?.cancel()
        updateLoop = nil
        guard engineStore != nil, bundledHelpers != nil, settings.autoUpdateEngine else { return }
        updateLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)   // let launch settle
                if Task.isCancelled { return }
                await self?.checkEngineIfDue()
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
            }
        }
    }

    private func checkEngineIfDue() async {
        guard let store = engineStore else { return }
        let due = LuskoDLUpdateSchedule.isDue(auto: settings.autoUpdateEngine,
                                              lastCheck: store.readStatus()?.lastCheck, now: Date())
        if due { await checkEngine() }
    }

    /// "Check now" and the daily check. Never throws; the result lands in `engineInfo`.
    func checkEngine() async {
        guard let store = engineStore, bundledHelpers != nil, !engineInfo.isChecking else { return }
        engineInfo.isChecking = true
        let updater = LuskoDLUpdater(store: store, network: LuskoDLGitHubNetwork(), installer: LuskoDLEngineInstallerLive())
        await updater.checkAndInstall(bundledVersion: bundledVersion)
        engineInfo.isChecking = false
        refreshEngineInfo()
    }

    func checkEngineNow() {
        Task { await checkEngine() }
    }

    /// Stop the children now and synchronously. Used when the owner chooses Quit Anyway: the app
    /// is about to exit and a detached task would not get to run. The jobs keep their saved state,
    /// so they resume on the next launch.
    func terminateChildrenForQuit() {
        for job in jobs { if let pid = job.childPID { killpg(pid, SIGTERM) } }
    }
}

/// Wired into the one `applicationShouldTerminate` line through `LuskoCloudQuitHook`.
enum LuskoDLQuitPrompt {
    static func install() {
        LuskoDLQuitHook.ask = { MainActor.assumeIsolated { shouldCancelQuit() } }
    }

    /// True when the owner pressed Wait.
    @MainActor
    static func shouldCancelQuit() -> Bool {
        guard AppFeature.downloader.isAvailable else { return false }
        let running = LuskoDLService.shared.runningCount
        guard case .confirm(let count) = LuskoDLQuitGate.decide(running: running) else { return false }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "A download is still running" : "Downloads are still running"
        alert.informativeText = LuskoDLQuitGate.message(running: count)
        alert.addButton(withTitle: "Wait")
        alert.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { return true }
        LuskoDLService.shared.terminateChildrenForQuit()
        return false
    }
}
