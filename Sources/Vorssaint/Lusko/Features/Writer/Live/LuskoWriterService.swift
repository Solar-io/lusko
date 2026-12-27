// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3 (docs/lusko/WPW-WRITER.md §3.3). The single owner of Strike's runtime state. APP-ONLY.
// `sync()` is upstream's binding contract verbatim: idempotent, lazy, main thread. It is also
// `LuskoWriterFeature`'s `sync()` witness, so `LuskoRegistry.bindings` reaches it with no upstream edit.
//
// It keeps the model's state, the one-time download, the engine object and (WPW-4) the input layer: the key tap,
// the Accessibility reader/writer and the per-app capability book. The tap exists ONLY while Strike is installed,
// switched on, not paused, the session is on screen and Accessibility is granted (`tapShouldRun`); the first typing
// in an app whose mode is not Off prewarms the engine (§3.2). Uninstalling the feature, or switching it off, stops
// the tap, cancels a running download and stops the engine.

import AppKit
import Carbon.HIToolbox
import Combine
import os

extension LuskoWriterFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoWriterService.shared.sync() }
    }
}

@MainActor
final class LuskoWriterService: ObservableObject {
    static let shared = LuskoWriterService()

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "LuskoWriter")

    /// The selected language model (WPW-8: Fast or Best). Follows the setting; see `syncModelSelection()`.
    @Published private(set) var manifest = LuskoWriterModelManifest.with(id: LuskoWriterSettings.load().modelID)
    let paths = LuskoWriterModelPaths(container: LuskoConfigPaths.containerURL)

    @Published private(set) var modelState: LuskoWriterModelState = .absent
    /// What is on disk for every model the build knows, by id: the Language Model page shows a card for each.
    @Published private(set) var modelStates: [String: LuskoWriterModelState] = [:]
    @Published private(set) var progress: LuskoWriterDownloader.Progress?
    @Published private(set) var downloadMessage: String?
    @Published private(set) var isDownloading = false
    /// The model being fetched; one at a time.
    @Published private(set) var downloadingModelID: String?
    @Published private(set) var engineStatus: LuskoWriterEngineProcess.Status?

    /// WPW-6: read from the stored deadline (`LuskoWriterPause`), so Raycast, AppleScript and the tap agree.
    @Published private(set) var paused = false
    @Published private(set) var pausedUntil: Date?
    private var pauseTimer: Timer?

    private var downloader: LuskoWriterDownloader?
    private var engine: LuskoWriterEngineProcess? { didSet { engineSlot.value = engine; flow.setEngine(routed) } }

    // Track F: Strike's model is the one chosen in AI Models. `routed` is what the flow holds: the on-device engine by default, a server when
    // chosen and agreed to, and the on-device engine or rules only when the server cannot be used.
    private let engineSlot = LuskoWriterEngineSlot()
    private let selectionSlot = LuskoWriterSelectionSlot()
    private(set) lazy var routed = LuskoWriterRoutedEngine(
        onDevice: { [engineSlot] in engineSlot.value },
        selection: { [selectionSlot] in selectionSlot.value },
        gate: { LuskoAIGate(keys: LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)),
                            log: nil, strikeEngine: nil) })
    /// What Strike's model is doing now, for the Overview. Never carries text.
    @Published private(set) var modelStatus: LuskoWriterModelRouteStatus = .onDevice
    private var selectionObserver: NSObjectProtocol?
    private var selectionTimer: Timer?

    // WPW-8: the dictionary, the panel's state, and the Apps table's live inputs.
    /// The person's words and forced corrections, in `writer/dictionary.json`. Read by every path that fixes text.
    let dictionary = LuskoWriterDictionaryStore(url: LuskoWriterDictionaryStore.fileURL(container: LuskoConfigPaths.containerURL))
    /// Bumps when the dictionary or the learned capabilities change, so the settings page and the panel redraw.
    @Published private(set) var dictionaryRevision = 0
    @Published private(set) var capabilityRevision = 0
    /// The last fix Strike made, in memory only: cleared on pause, lock, switching off and quit (§9).
    @Published private(set) var lastFix: LuskoWriterLastFix?
    /// Today's fixes for the window's Today record. In memory only, under the same rules as `lastFix`: the text is forgotten with it.
    @Published private(set) var today = LuskoWriterToday()
    /// The app the person was last typing in, never Lusko itself (the panel is not an app switch).
    @Published private(set) var externalApp: (bundleID: String, name: String)?
    @Published private(set) var panelNotice: String?
    private var workspaceObserver: NSObjectProtocol?
    private let offerHUD = LuskoWriterOfferHUD()

    // WPW-4: the input layer.
    let capabilities = LuskoWriterCapabilityBook()
    let tap: LuskoWriterTap
    let keyPoster = LuskoWriterSystemKeyPoster()
    private(set) lazy var writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: LuskoWriterSystemAXBackend()),
                                                     poster: keyPoster, book: capabilities)
    /// WPW-5: Sentence-end mode (T1/T2/T3, the HUD and Cmd-Z) on top of the tap and the writer.
    private(set) lazy var flow = LuskoWriterFlow(tap: tap, writer: writer, dictionary: dictionary, statusURL: Self.returnStatusFile)
    /// WPW-6: Manual mode (hotkey, Raycast, AppleScript).
    private(set) lazy var manual = LuskoWriterManualRunner(service: self)
    private var defaultsObserver: NSObjectProtocol?

    /// The writer's folder (models, profiles, status files). Read by the manual rewrite and the profile resolver.
    static var writerDirectory: URL { LuskoConfigPaths.containerURL.appendingPathComponent("writer", isDirectory: true) }
    static var capabilityFile: URL { writerDirectory.appendingPathComponent("capability.json") }
    static var tapStatusFile: URL { writerDirectory.appendingPathComponent("tap-status.json") }
    /// Pids Strike set the accessibility switch on (reverted on the next launch after a crash).
    static var axOptInFlagFile: URL { writerDirectory.appendingPathComponent("ax-optin.json") }
    private let axOptIn = LuskoWriterAXOptInController(flagFile: LuskoWriterService.axOptInFlagFile)
    static var returnStatusFile: URL { writerDirectory.appendingPathComponent("return-status.json") }
    /// Reason lines from the language engine (why it stopped or refused; never a request or a reply). Bounded, 0600.
    static var engineLogFile: URL { writerDirectory.appendingPathComponent("engine.log") }

    /// The timeline file Strike writes for support (`strike-events.jsonl`): outcomes and timings, never text. Zip it with the files above.
    static var eventLogFile: URL { writerDirectory.appendingPathComponent("strike-events.jsonl") }
    let eventLog = LuskoWriterEventLog(url: LuskoWriterService.eventLogFile)

    private init() {
        tap = LuskoWriterTap(book: capabilities, statusURL: Self.tapStatusFile)
        if let data = try? Data(contentsOf: Self.capabilityFile) { capabilities.load(data) }
        capabilities.onChange = { [weak self] in
            self?.persistCapabilities()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.capabilityRevision += 1 } }
        }
        tap.onPrewarm = { [weak self] in MainActor.assumeIsolated { self?.prewarmOnDevice() } }
        keyPoster.willPost = { [weak self] in self?.tap.openSelfPostWindow() }
        keyPoster.willPostKeys = { [weak self] count in self?.tap.hold.noteWillPost(count) }
        flow.eventLog = eventLog
        flow.engineInfo = { [weak self] in
            let breaker = self?.engine?.breakerStatus
            return (self?.engine?.processID, LuskoWriterEngineProcess.orphansReaped, self?.engine?.usesHelperOverride ?? false,
                    breaker?.open ?? false, breaker?.trips ?? 0)
        }
        writer.windowNumber = { pid in
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let mine = list.first { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
            return (mine?[kCGWindowNumber as String] as? Int) ?? 0
        }
        writer.frontmostPID = { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1 }
        writer.secureInputActive = { [tap] in tap.secureInputProbe() }
        writer.appExcluded = { bundleID in Self.appExcluded(bundleID) }
        writer.keyWriteApp = { [axOptIn] bundleID in axOptIn.writesWithKeys(bundleID: bundleID) }
        writer.insertMethod = { UserDefaults.standard.string(forKey: LuskoWriterDefaults.chromiumWriteKey) ?? "keys" }
        writer.pasteInsert = { [tap] text in
            // Cmd-V over the selected span with the clipboard saved whole and put back (the same helper as Manual's paste path); the keys
            // it posts are Strike's own, and it never runs on the main thread (it waits on the pasteboard lane and on key delivery).
            let paste = LuskoWriterSystemPaste()
            paste.willPost = { tap.openSelfPostWindow() }
            guard paste.begin() else { return false }
            defer { paste.restore() }
            return paste.paste(text)
        }
        flow.axOptInInfo = { [axOptIn] in axOptIn.status }
        flow.onUnreadableApp = { bundleID in
            DispatchQueue.main.async { MainActor.assumeIsolated { Self.askToTurnOff(bundleID) } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.axOptIn.stop() }
        }
        flow.attach()
        routed.onStatusChange = { [weak self] status in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.modelStatus = status } }
        }
        flow.setEngine(routed)
        selectionObserver = NotificationCenter.default.addObserver(forName: LuskoAICentralStore.didCommit, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshModelSelection() }
        }
        flow.onLastFix = { [weak self] fix in MainActor.assumeIsolated { self?.noteLastFix(fix) } }
        if let sample = LuskoWriterToday.devSample(arguments: ProcessInfo.processInfo.arguments, isDeveloperBuild: AppInfo.isDeveloperBuild,
                                                   now: Date()) {
            today = sample
        }
        flow.onDictionaryOffer = { [weak self] word in MainActor.assumeIsolated { self?.offerDictionaryWord(word) } }
        dictionary.onChange = { [weak self] in
            self?.flow.dictionaryChanged()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.dictionaryRevision += 1 } }
        }
        trackExternalApp()
        SessionActivity.shared.onChange { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.syncInputLayer() } }
        }
        // Rule and mode edits on the settings page reach the tap without a feature sync, and a new Manual shortcut
        // (or a pause written from outside) takes effect at once.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshPause()
                if self.tap.isRunning {
                    self.pushTapConfig()
                    self.axOptIn.apply()      // an excluded app or a "Chromium accessibility" toggle switched off is reverted at once
                }
                self.syncHotkey()
                self.engine?.setIdleSeconds(LuskoWriterSettings.load().unloadAfter)
                self.syncModelSelection()
                LuskoWriterWindowController.shared.syncAvailability(installed: self.isInstalled)
            }
        }
    }

    // MARK: dictionary, panel and offers (WPW-8)

    /// Follows the frontmost app, ignoring Lusko, so the panel can say what Strike does in the app the person came from.
    private func trackExternalApp() {
        let own = ProcessInfo.processInfo.processIdentifier
        func take(_ app: NSRunningApplication?) {
            guard let app, app.processIdentifier != own, let id = app.bundleIdentifier else { return }
            externalApp = (bundleID: id, name: app.localizedName ?? id)
        }
        take(NSWorkspace.shared.frontmostApplication)
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                take(app)
                // An app came to the front: warm the engine now, so the first sentence typed there is reviewed by the model.
                if let self, !self.paused, self.masterEnabled, SessionActivity.shared.isActive { self.prewarmOnDevice() }
            }
        }
    }

    /// Adds a word to the dictionary (the panel's "Add to dictionary" and the offer). False when it cannot be stored.
    @discardableResult
    func addToDictionary(_ word: String) -> Bool {
        let ok = dictionary.add(word)
        panelNotice = ok ? LuskoWriterStrings.offerDone(word) : LuskoWriterStrings.dictRefusedSaving
        return ok
    }

    private func offerDictionaryWord(_ word: String) {
        guard LuskoWriterSettings.load().hud else { return }
        offerHUD.show(word: word) { [weak self] in self?.addToDictionary(word) ?? false }
    }

    /// The panel's Undo. The flow checks the same rules as Cmd-Z; on a refusal nothing was typed.
    func undoLastFix() {
        panelNotice = nil
        flow.undoFromPanel { [weak self] done in
            MainActor.assumeIsolated {
                guard let self else { return }
                if done { self.lastFix = nil } else { self.panelNotice = LuskoWriterStrings.panelUndoFailed }
            }
        }
    }

    /// Whether the panel may offer Undo now.
    var canUndoLastFix: Bool { lastFix != nil && tap.canUndoFromPanel() }

    /// What the panel section draws.
    func panelModel() -> LuskoWriterPanelModel {
        var input = LuskoWriterPanelModel.Input()
        input.enabled = masterEnabled
        input.paused = paused
        input.pausedUntil = pausedUntil
        input.accessibilityGranted = AXIsProcessTrusted()
        if let app = externalApp {
            input.appBundleID = app.bundleID
            input.appName = app.name
            input.resolution = LuskoWriterSettings.load().resolve(
                bundleID: app.bundleID, secureInput: IsSecureEventInputEnabled(), ownWindowKey: false,
                autoDowngraded: capabilities.isDowngraded(app.bundleID),
                ownBundleID: Bundle.main.bundleIdentifier ?? "cloud.noet.lusko")
        }
        input.helperPresent = helperPresent
        input.modelReady = modelState.isReady
        input.engineLoaded = engineStatus?.pid != nil
        input.lastFix = lastFix
        input.undoAvailable = canUndoLastFix
        input.hostTypingCard = LuskoWriterHostTyping.card(hostTyping, dismissed: hostAutocorrectDismissed)
        input.dictionary = dictionary.snapshot
        input.timeText = { $0.formatted(date: .omitted, time: .shortened) }
        input.appDisplayName = { InstalledApps.name(for: $0) }
        return LuskoWriterPanelModel.make(input)
    }

    /// Sets the mode of the app the panel and the Overview are talking about, and redraws them now rather than on their next tick.
    func setMode(_ mode: LuskoWriterMode, for bundleID: String) {
        let stored = (UserDefaults.standard.dictionary(forKey: LuskoWriterDefaults.appRulesKey) as? [String: String]) ?? [:]
        // Lift the switch first: the downgrade sits on top of the rule, so even a pick that leaves the rule as it was must take effect.
        if capabilities.liftDowngrade(bundleID) { objectWillChange.send() }
        guard let next = LuskoWriterAppRules.setting(mode, forPattern: bundleID, in: stored) else { return }
        UserDefaults.standard.set(next, forKey: LuskoWriterDefaults.appRulesKey)
        objectWillChange.send()
    }

    /// The Reset on an app Strike switched to Manual: lifts the downgrade and redraws the rows now.
    func resetAutoSwitch(for bundleID: String) {
        capabilities.reset(bundleID)
        objectWillChange.send()
    }

    /// The running helper's memory, nil while none runs.
    var engineMemoryBytes: UInt64? { engineStatus?.pid == nil ? nil : engineStatus?.rssBytes }

    /// What the Engine rows say, here because it reads the running helper.
    var engineText: String {
        let running = engineStatus?.pid == nil ? nil : engineStatus
        return LuskoWriterStrings.engineText(helperPresent: helperPresent, modelReady: modelState.isReady,
                                             runningState: running?.state, rssBytes: running?.rssBytes)
    }

    /// The Language model row of the Overview's Health group.
    var modelLine: String {
        LuskoWriterModelStatus.overviewLine(manifest, state: modelState,
                                            downloading: downloadingModelID == manifest.id ? (progress?.fraction ?? 0) : nil)
    }

    // MARK: macOS autocorrect (the panel row)

    /// The global typing helpers, re-read on every app activation and whenever the panel redraws (a few CFPreferences reads).
    var hostTyping: LuskoWriterHostTyping { LuskoWriterHostTyping.current() }
    private static let hostAutocorrectDismissedKey = "mixer.writer.hostAutocorrect.dismissed"
    /// Dismissed for as long as autocorrect stays on; turning it off and on again shows the row again.
    private var hostAutocorrectDismissed: Bool {
        let flag = UserDefaults.standard.bool(forKey: Self.hostAutocorrectDismissedKey)
        if flag, !hostTyping.autocorrect { UserDefaults.standard.set(false, forKey: Self.hostAutocorrectDismissedKey); return false }
        return flag
    }

    func dismissHostAutocorrectNotice() {
        UserDefaults.standard.set(true, forKey: Self.hostAutocorrectDismissedKey)
        objectWillChange.send()
    }

    func openKeyboardSettings() {
        if let url = URL(string: LuskoWriterHostTyping.keyboardSettingsURL) { NSWorkspace.shared.open(url) }
    }

    /// Clears what the panel remembers of the last fix (pause, lock, off, quit).
    private func forgetLastFix() {
        if lastFix != nil { lastFix = nil }
        if !today.records.isEmpty { today.forgetText(at: Date()) }
        tap.clearUndo()
    }

    /// A fix from the flow, or nil when the person undid the last one. The Today record keeps the fix (in memory) and marks an undo.
    private func noteLastFix(_ fix: LuskoWriterLastFix?) {
        lastFix = fix
        if let fix { today.add(fix, at: Date()) } else { today.markUndone(at: Date()) }
    }

    // MARK: pause (WPW-6)

    /// Pauses Strike for `minutes` (an hour by default). Pausing takes the tap out of the event chain.
    @discardableResult
    func pause(minutes: Int?) -> Date {
        let until = LuskoWriterPause.until(minutes: minutes, now: Date())
        LuskoWriterPause.store(until)
        refreshPause()
        return until
    }

    func resume() {
        LuskoWriterPause.store(nil)
        refreshPause()
    }

    /// Recomputes `paused` from the stored deadline and re-arms the timer that ends it. Safe to call often.
    func refreshPause() {
        let now = Date()
        let stored = LuskoWriterPause.load()
        let isPaused = LuskoWriterPause.isPaused(until: stored, now: now)
        if stored != nil, !isPaused { LuskoWriterPause.store(nil) }     // ran out while Lusko was closed
        let until = isPaused ? stored : nil
        if pausedUntil != until { pausedUntil = until }
        pauseTimer?.invalidate()
        pauseTimer = nil
        if let until {
            let timer = Timer(timeInterval: max(0.5, until.timeIntervalSince(now) + 0.2), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPause() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pauseTimer = timer
        }
        if paused != isPaused {
            paused = isPaused
            if isPaused { forgetLastFix() }
            syncInputLayer()
        }
    }

    // MARK: Manual (WPW-6)

    /// The engine object, for Manual's body pass. Nil when there is no model or no helper in this build.
    var engineForManual: LuskoWriterEngineProcess? { engine }
    /// Manual uses the routed engine while a chosen server is answering (the bundled engine otherwise, as before).
    var routedEngine: LuskoWriterRoutedEngine { routed }

    /// For the on-device AI option of the Clipboard Organizer and Filer (`LuskoWriterStrikeBridge`): Strike's own engine and why there is none. The engine is the
    /// one Strike uses, created by `sync()` when Strike is installed, the helper is in this build and the selected model is on disk, whether or not Strike's typing
    /// switch is on (the model is Lusko's, not only Strike's typing helper). Nothing here starts a second one, and the engine's own idle unload still applies.
    func engineForOnDeviceAI() -> (engine: LuskoWriterEngineProcess?, availability: LuskoAIStrikeAvailability) {
        let state = strikeAvailability
        guard state.isReady else { return (nil, state) }
        if engine == nil { sync() }
        return engine == nil ? (nil, .off) : (engine, .ready)
    }

    /// Whether Strike's model can answer, read from the files and settings (starts nothing). The Clipboard and Filer settings say it beside the option.
    var strikeAvailability: LuskoAIStrikeAvailability {
        refreshModel()
        return .resolve(installed: isInstalled, helperPresent: helperPresent, modelReady: modelState.isReady)
    }

    /// Session diagnostics for `writer status`: hotkey fires and the last Manual press. No text.
    private(set) var fixHotkeyFires = 0
    private(set) var rewriteHotkeyFires = 0
    private(set) var lastManual: LuskoWriterManualRecord?

    func recordManual(_ record: LuskoWriterManualRecord) { lastManual = record }

    func fixFrontmostFromHotkey() {
        fixHotkeyFires += 1
        guard isInstalled, masterEnabled else { return }
        manual.run { _ in }
    }

    /// RW3: the rewrite hotkey. Same gates as the fix; the manual runner rewrites the scope instead.
    func rewriteFrontmostFromHotkey() {
        rewriteHotkeyFires += 1
        guard isInstalled, masterEnabled else { return }
        manual.run(rewrite: true) { _ in }
    }

    /// Decision 9: the accept key for a pending rewrite offer. The key is registered only while one is pending.
    func acceptOfferFromHotkey() {
        guard isInstalled, masterEnabled else { return }
        flow.acceptOffer()
    }

    /// RW3: the Strike on/off hotkey. Writes the same setting the settings page toggle writes, then syncs the input layer.
    func toggleStrikeFromHotkey() {
        UserDefaults.standard.set(!masterEnabled, forKey: LuskoWriterDefaults.enabledKey)
        sync()
    }

    /// For `writer fix`: runs one pass and hands the outcome back on the main thread.
    func fixFrontmost(completion: @escaping (LuskoWriterManualOutcome) -> Void) {
        guard isInstalled else { completion(.refused(.masterOff)); return }
        manual.run(completion: completion)
    }

    private func syncHotkey() {
        LuskoWriterHotkeyDriver.shared.sync(active: isInstalled && masterEnabled)
    }

    /// For `writer status`. Never carries text.
    func scriptStatus() -> LuskoWriterScriptReply.Status {
        var status = LuskoWriterScriptReply.Status()
        status.installed = isInstalled
        status.enabled = masterEnabled
        status.paused = paused
        status.pausedUntil = pausedUntil
        let engineStatus = engine?.status()
        status.engine = engineStatus?.state ?? "rules-only"
        status.rssMB = engineStatus?.rssBytes.map { Int($0 / 1_048_576) }
        status.coldStartMs = engineStatus?.coldStartMs
        status.lastJobMs = engineStatus?.lastJobMs
        status.modelReady = modelState.isReady
        status.tapRunning = tap.isRunning
        let rewrites = flow.rewriteCounters
        status.fixHotkeyFires = fixHotkeyFires
        status.rewriteHotkeyFires = rewriteHotkeyFires
        status.lastManual = lastManual
        status.rewrites = rewrites.applied
        status.rewriteSkips = rewrites.skips
        status.lastRewriteSkip = rewrites.lastSkip
        let offers = flow.offerCounters
        status.offersShown = offers.shown
        status.offersAccepted = offers.accepted
        status.offersDismissed = offers.dismissed
        status.lastOfferSkip = offers.lastSkip
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier {
            let resolution = LuskoWriterSettings.load().resolve(
                bundleID: id, secureInput: IsSecureEventInputEnabled(),
                ownWindowKey: app.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                autoDowngraded: capabilities.isDowngraded(id), ownBundleID: Bundle.main.bundleIdentifier ?? "cloud.noet.lusko")
            status.frontmostApp = id
            status.frontmostMode = resolution.mode
            status.frontmostModeSource = resolution.source
        }
        return status
    }

    private func persistCapabilities() {
        guard let data = capabilities.encoded() else { return }
        let url = Self.capabilityFile
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
    }

    var isInstalled: Bool { AppFeature.writer.isAvailable }
    var masterEnabled: Bool { UserDefaults.standard.object(forKey: LuskoWriterDefaults.enabledKey) as? Bool ?? true }
    /// Whether the vendored helper is inside this build. Without it Strike reports "rules only".
    var helperPresent: Bool { LuskoWriterEngineProcess.bundledHelper() != nil }

    /// The person picked another model: stop the old one (a running download too) and look at the new one's files.
    func syncModelSelection() {
        let wanted = LuskoWriterModelManifest.with(id: LuskoWriterSettings.load().modelID)
        guard wanted.id != manifest.id else { return }
        cancelDownload()
        engine?.stop()
        engine = nil
        engineStatus = nil
        downloadMessage = nil
        manifest = wanted
        sync()
    }

    func sync() {
        LuskoWriterWindowController.shared.syncAvailability(installed: isInstalled)
        refreshModelSelection()
        syncSelectionTimer(on: isInstalled && masterEnabled)
        syncModelSelection()
        refreshModel()
        refreshPause()
        syncInputLayer()
        guard isInstalled else {
            cancelDownload()
            engine?.stop()
            engine = nil
            engineStatus = nil
            forgetLastFix()
            return
        }
        // Typing off: nothing Strike does as you type runs (the input layer is already stopped above), but the engine object (cheap, starts nothing) is kept
        // for the other tools' use of the on-device model, and a model download is left to finish.
        guard masterEnabled else {
            forgetLastFix()
            makeEngineIfNeeded()
            refreshEngine()
            return
        }
        // The typo table (55,000 lines) is read once, off the main thread, so the first word typed does not wait for it.
        DispatchQueue.global(qos: .utility).async { _ = LuskoWriterBuiltInCorrections.count }
        // The engine object is cheap and starts nothing: the helper is launched lazily by `prewarm()` (WPW-4).
        makeEngineIfNeeded()
        // Prewarm at launch (and again on every app activation, see `trackExternalApp`), not on the first key: the first sentence's review
        // would otherwise find a cold engine and ship the rules result.
        if !paused, SessionActivity.shared.isActive { prewarmOnDevice() }
        refreshEngine()
    }

    // MARK: the chosen model (Track F)

    /// The bundled model is warmed only while it is the one answering. While a server is chosen and healthy it stays unloaded; the first call after
    /// the server stops answering starts it (the engine starts itself on a call it cannot serve yet).
    private func prewarmOnDevice() {
        if routed.wantsOnDeviceWarm { engine?.prewarm() }
    }

    /// Reads Strike's row of AI Models again (its model and its own agreements). Main thread. A change clears the review cache, because another
    /// model's answer is not this model's.
    func refreshModelSelection() {
        let config = LuskoAICentralStore.gateConfig(LuskoConfigStore.shared, tool: .strike, toolEnabled: true)
        if selectionSlot.replace(with: config) {
            routed.invalidate()
            flow.setEngine(routed)
        }
        let status = routed.status()
        if modelStatus != status { modelStatus = status }
    }

    /// The config can change under us (a file edit, a revoked agreement): look again every few seconds while Strike is on. Cheap and main thread.
    private func syncSelectionTimer(on: Bool) {
        guard on else { selectionTimer?.invalidate(); selectionTimer = nil; return }
        guard selectionTimer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshModelSelection() } }
        RunLoop.main.add(timer, forMode: .common)
        selectionTimer = timer
    }

    private func makeEngineIfNeeded() {
        guard engine == nil, modelState.isReady, helperPresent else { return }
        engine = LuskoWriterEngineProcess(modelFile: paths.modelFile(manifest), projectorFile: paths.projectorFile(manifest), modelPresent: true,
                                          idleSeconds: LuskoWriterSettings.load().unloadAfter,
                                          contextTokens: manifest.contextTokens, logURL: Self.engineLogFile)
        engine?.eventLog = eventLog
    }

    /// The tap is wanted exactly when Strike is on, not paused, and the session and permission allow it.
    func syncInputLayer() {
        syncHotkey()
        let wanted = LuskoWriterInput.tapWanted(installed: isInstalled, masterEnabled: masterEnabled, paused: paused)
        let trusted = AXIsProcessTrusted()
        tap.recordSync(wanted: wanted, accessibilityTrusted: trusted)
        if SessionActivitySupport.tapShouldRun(featureWanted: wanted, accessibilityGranted: trusted,
                                               sessionIsActive: SessionActivity.shared.isActive) {
            pushTapConfig()
            tap.start()
            syncAXOptIn(on: true)
        } else {
            tap.stop()
            syncAXOptIn(on: false)
            // Locked, asleep or no longer wanted: what the panel remembers of the last fix goes with the session (§9).
            if !SessionActivity.shared.isActive || !wanted { forgetLastFix() }
        }
    }

    /// The per-app accessibility opt-in follows the input layer: on while Strike is running, reverted the moment it is not.
    private func syncAXOptIn(on: Bool) {
        guard on else { return axOptIn.stop() }
        axOptIn.provider = {
            let settings = LuskoWriterSettings.load()
            return (settings.enabled, settings.axOptIn, settings.userRules)
        }
        axOptIn.start()
        axOptIn.apply()
    }

    private func pushTapConfig() {
        tap.configure(LuskoWriterTap.Config(settings: LuskoWriterSettings.load(), paused: paused,
                                            ownBundleID: Bundle.main.bundleIdentifier ?? "cloud.noet.lusko"))
    }

    /// Publishes only what changed: `strikeAvailability` calls this from view bodies, and publishing the same value
    /// again redraws the view, which asks again, without end (build 4921 hung on Strike's page).
    func refreshModel() {
        let state = LuskoWriterModelStore.state(for: manifest, paths: paths)
        if modelState != state { modelState = state }
        let states = Dictionary(uniqueKeysWithValues: LuskoWriterModelManifest.all.map {
            ($0.id, LuskoWriterModelStore.state(for: $0, paths: paths))
        })
        if modelStates != states { modelStates = states }
    }

    func refreshEngine() {
        engineStatus = engine?.status()
    }

    // MARK: model

    /// Fetches `target`, the selected model unless another one is named. One download at a time.
    func startDownload(_ target: LuskoWriterModelManifest? = nil) {
        let target = target ?? manifest
        guard !isDownloading, !LuskoWriterModelStore.state(for: target, paths: paths).isReady else { return }
        downloadMessage = nil
        isDownloading = true
        downloadingModelID = target.id
        progress = nil
        let downloader = LuskoWriterDownloader(manifest: target, paths: paths)
        downloader.onProgress = { [weak self] progress in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.progress = progress } }
        }
        downloader.onFinish = { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isDownloading = false
                    self.downloadingModelID = nil
                    self.downloader = nil
                    self.progress = nil
                    switch result {
                    case .success: self.downloadMessage = nil
                    case .failure(let error): self.downloadMessage = error.message
                    }
                    self.sync()
                }
            }
        }
        self.downloader = downloader
        downloader.start()
    }

    func cancelDownload() {
        downloader?.cancel()
    }

    /// Removes `target`'s files, the selected model unless another one is named. Only the selected one has an engine to stop.
    func removeModel(_ target: LuskoWriterModelManifest? = nil) {
        let target = target ?? manifest
        cancelDownload()
        if target.id == manifest.id {
            engine?.stop()
            engine = nil
            engineStatus = nil
        }
        LuskoWriterModelStore.remove(target, paths: paths)
        downloadMessage = nil
        refreshModel()
    }

    // MARK: unreadable apps

    private nonisolated static func appExcluded(_ bundleID: String) -> Bool {
        LuskoWriterAppRules.isExcluded(bundleID, userRules: LuskoWriterSettings.load().userRules)
    }

    private static let keepTryingKey = "mixer.writer.unreadable.keepTrying"
    private static var asking = false

    /// An app whose field Strike could not read for several reviews in a row: say so and let the person decide. Nothing is switched off
    /// unless they choose it; "Keep trying" is remembered so the question is not asked again for that app.
    private static func askToTurnOff(_ bundleID: String) {
        var kept = UserDefaults.standard.stringArray(forKey: keepTryingKey) ?? []
        guard !asking, !kept.contains(bundleID), !appExcluded(bundleID) else { return }
        asking = true
        defer { asking = false }
        let name = InstalledApps.name(for: bundleID)
        let alert = NSAlert()
        alert.messageText = LuskoWriterStrings.unreadableTitle(name)
        alert.informativeText = LuskoWriterStrings.unreadableBody
        alert.addButton(withTitle: LuskoWriterStrings.unreadableTurnOff(name))
        alert.addButton(withTitle: LuskoWriterStrings.unreadableKeepTrying)
        if alert.runModal() == .alertFirstButtonReturn {
            let rules = LuskoWriterExclusions.excluding(bundleID, from: UserDefaults.standard.dictionary(forKey: LuskoWriterDefaults.appRulesKey) as? [String: String] ?? [:])
            UserDefaults.standard.set(rules, forKey: LuskoWriterDefaults.appRulesKey)
            LuskoWriterFeature.sync()
        } else {
            kept.append(bundleID)
            UserDefaults.standard.set(kept, forKey: keepTryingKey)
        }
    }
}
