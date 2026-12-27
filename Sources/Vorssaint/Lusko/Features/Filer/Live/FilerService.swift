// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's seam between the app and the engine (docs/lusko/WPN-FILER-REBUILD.md §5.1, §5.3). APP-ONLY.
//
// `LuskoRulesFeature.sync()` starts THIS. It also keeps the global shortcut alive (off by default). It reads no file content, calls no provider and
// moves nothing: it keeps Library's list of names true to the watched folders.
//
// Config lives in config.json's `filer` key (`FilerConfig`); the runtime state in `filer/filer.sqlite` (`FilerStore`). Nothing here does
// file work on the main thread.

import AppKit
import Combine
import Foundation
import IOKit.ps
import os

extension LuskoRulesFeature {
    static func sync() {
        MainActor.assumeIsolated { FilerService.shared.sync() }
    }
}

/// What the Add Folder confirm shows: what Filer found, before anything is added.
struct FilerAddPreview: Equatable, Sendable {
    var path: String
    var name: String
    /// Files Library would list (all levels; folders are not items).
    var count: Int
    /// The count stopped at Library's limit.
    var capped: Bool
    /// Why the folder cannot be added, or nil.
    var refusal: String?
    /// The folder stopped answering while it was counted, in words that name it.
    var stalled: String?
}

/// Whether this Mac is running on battery (so Library backlog waits). IOKit's power source API; nothing else.
enum FilerPower {
    static func onBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }
}

/// What the Add Folder confirm and the settings page say about the provider that will read the files: the real one, or that there is none.
struct FilerProviderSummary: Equatable, Sendable {
    var ready: Bool
    var name: String
    var isLocal: Bool
    var sendsPictures: Bool
    var perHour: Int
    /// Why not, when not ready.
    var problem: String?

    /// "Provider: Claude Code (a cloud service). About 500 files an hour. ..." or the honest "none yet".
    var line: String {
        guard ready else { return String(format: LuskoToolWords.text("Provider: none chosen yet. %@ Until then Filer lists these files and does not read them."), problem ?? LuskoToolWords.text("Choose one in Filer settings.")) }
        let where_ = isLocal ? LuskoToolWords.text("on this Mac") : LuskoToolWords.text("a cloud service")
        let pictures = isLocal ? LuskoToolWords.text("Nothing leaves this Mac.") : (sendsPictures ? LuskoToolWords.text("Each file's text and its picture are sent.") : LuskoToolWords.text("Each file's text is sent. Pictures are not."))
        return String(format: LuskoToolWords.text("Provider: %@ (%@). About %@ files an hour. %@"), "\(name)", "\(where_)", "\(perHour.formatted())", "\(pictures)")
    }
}

/// Providers and settings the reader asks for before each chunk. Updated on the main actor, read from the reader's own threads.
final class FilerProviderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var providers = FilerProviders()
    private var paused: [String] = []
    private var current = FilerConfig()
    private var folders: [String: String] = [:]
    var value: FilerProviders { lock.lock(); defer { lock.unlock() }; return providers }
    var pausedFolders: [String] { lock.lock(); defer { lock.unlock() }; return paused }
    /// The configuration the organizer reads (rules, instructions, what to do when nothing fits) and the watched folders' real paths, by id.
    var config: FilerConfig { lock.lock(); defer { lock.unlock() }; return current }
    var folderPaths: [String: String] { lock.lock(); defer { lock.unlock() }; return folders }
    func set(_ next: FilerProviders, pausedFolders paused: [String], config: FilerConfig, folderPaths: [String: String]) {
        lock.lock(); providers = next; self.paused = paused; current = config; folders = folderPaths; lock.unlock()
    }
}

@MainActor
final class FilerService: ObservableObject {
    static let shared = FilerService()

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lusko", category: "Filer")

    @Published private(set) var snapshot = FilerSnapshot()
    /// Bumped on every engine snapshot: the Library page reloads when it changes.
    @Published var revision = 0
    /// Set while config.json's `filer` section cannot be read; nothing runs then.
    @Published private(set) var unreadableConfig: String? {
        didSet { if unreadableConfig != nil, oldValue == nil { Self.record("The filer section of config.json cannot be read, so nothing runs.") } }
    }
    @Published private(set) var config = FilerConfig()
    /// `config` with the models and Filer's agreements as the central AI section holds them (Lusko settings, AI Models). What every gate call and every
    /// provider list reads. Never saved: `config` stays what `filer` holds.
    var effectiveConfig: FilerConfig { config.readingModels(from: LuskoConfigStore.shared) }
    /// What the reader is doing, as one line for the page.
    @Published private(set) var readStatus = FilerReadStatus.idle { didSet { Self.record(readStatus, "Reading") } }
    @Published private(set) var providerSummary = FilerProviderSummary(ready: false, name: "", isLocal: false, sendsPictures: false, perHour: 500, problem: nil)

    /// Counts the sidebar shows beside Inbox and Watched.
    @Published private(set) var inboxCount = 0
    /// The Inbox's state and the Rules page's model (Slice 4): what a screen binds to. `inbox` exists once the library is open.
    @Published private(set) var inbox: FilerInboxModel?
    @Published private(set) var rules: FilerRulesModel?
    /// The Prompt page's model and Workbench's (Slices M1 and M4). They exist once the library is open.
    @Published private(set) var prompt: FilerPromptModel?
    @Published private(set) var workbench: FilerWorkbenchModel?
    /// The Templates and Preview pages' models (Slices M6 and M7). They exist once the library is open.
    @Published private(set) var templates: FilerTemplatesModel?
    @Published private(set) var preview: FilerPreviewModel?
    /// The History page's model, and what the last Approve, Apply, Undo or Auto pass did in words (Slices 5 and 6).
    @Published private(set) var history: FilerHistoryModel?
    @Published var actionNotice: String?
    @Published var applyBusy = false
    /// First Run, while it is showing (Slice 10). The window draws it instead of the sidebar and the pages.
    @Published var firstRun: FilerFirstRunModel?
    /// The Library page's model, which keeps its search and selection when the page is left.
    @Published private(set) var libraryModel: FilerLibraryModel?
    /// Watched folders whose newest run ended early, by folder id, so a page can offer to carry on.
    @Published var stoppedRuns: [String: FilerStoppedRun] = [:]
    var watchedCount: Int { snapshot.folders.count }

    /// Files handed over without a modal panel (developer build only; see `FilerDevFiles`). Listed, never read.
    let devChosenFiles: [String]
    /// Folders the Add Folder button uses INSTEAD of an open panel (developer build only), in order.
    private(set) var devFolders: [String]

    private var engine: FilerEngine?
    private(set) var store: FilerStore?
    private var observing = false
    private var cancellables = Set<AnyCancellable>()
    private var reader: FilerReader?
    private(set) var organizer: FilerOrganizer?
    /// Re-check (Slice 8): one pass at a time, started by a rules edit (after a short wait), by the Inbox's Re-check button, or by a corrected description.
    private var rechecker: FilerRechecker?
    private var recheckTimer: Task<Void, Never>?
    private var recheckQueue: [FilerRecheckScope] = []
    @Published private(set) var recheckBusy = false
    /// Published because `statusLine` reads it: a provider that goes down while arrivals are fitted must change the line on screen.
    @Published private var organizerStatus = FilerReadStatus.idle { didSet { Self.record(organizerStatus, "Choosing places") } }
    let providerBox = FilerProviderBox()
    let embedder = LuskoLocalEmbedding()

    /// A dropped folder stopped answering, in words that name it. Said on the status line until the next drop.
    @Published private var dropProblem: String?

    /// Self-support log. A wait is retried, so repeats are dropped.
    nonisolated static func record(_ message: String) { LuskoAppLog.shared.addOnce("filer", FilerLog.scrubbed(FilerLog.withoutProviderText(message))) }

    private static func record(_ status: FilerReadStatus, _ step: String) {
        switch status {
        case .waitingForProvider(let reason, _, _): record("\(step) is waiting for the AI provider: \(reason)")
        case .needsProvider(let reason, _): record("\(step) has no usable AI provider: \(reason)")
        default: break
        }
    }

    /// The one line under every page: what reading is doing, else what Filer is.
    var statusLine: String {
        if let dropProblem { return dropProblem }
        if let actionNotice { return actionNotice }
        if snapshot.folders.isEmpty && readStatus == .idle && organizerStatus == .idle { return FilerStrings.notReadingYet }
        // Reading comes first; when it has nothing to say, what the organizer is doing (or waiting for) does.
        return readStatus.line() ?? organizerStatus.line() ?? FilerStrings.listingLine(autoFolders: config.folders.filter { $0.mode == .auto }.count)
    }

    /// Why files are waiting (dropped or arrived) when something the person can fix holds them, for the empty Inbox to say instead of "new files land here".
    var inboxStuckLine: String? { readStatus.stuckLine ?? organizerStatus.stuckLine }
    var inboxWaiting: Int { FilerReadStatus.inboxWaiting(read: readStatus, organizer: organizerStatus) }

    /// What Filer is busy with, for the panel: reading first, then what the organizer is doing.
    var activity: FilerReadStatus { readStatus == .idle ? organizerStatus : readStatus }

    var isInstalled: Bool { AppFeature.folderRules.isAvailable }
    var masterEnabled: Bool { UserDefaults.standard.object(forKey: LuskoRulesDefaults.enabledKey) as? Bool ?? true }

    nonisolated static var directory: URL { LuskoConfigPaths.containerURL.appendingPathComponent("filer", isDirectory: true) }
    /// Versions of the person's prompts. Authored work, so it sits outside the library file and outlives it (§0.4).
    nonisolated static var promptsDirectory: URL { directory.appendingPathComponent("prompts", isDirectory: true) }
    /// Pictures exactly as they were sent, for Workbench's request view (`0600`, removed with their run).
    nonisolated static var callsDirectory: URL { directory.appendingPathComponent("calls", isDirectory: true) }

    private init() {
        let arguments = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        devChosenFiles = FilerDevFiles.paths(arguments: arguments, environment: environment, isDeveloperBuild: AppInfo.isDeveloperBuild)
        devFolders = FilerDevFiles.folders(arguments: arguments, environment: environment, isDeveloperBuild: AppInfo.isDeveloperBuild)
    }

    // MARK: sync

    func sync() {
        observeOnce()
        clearOldDataOnce()
        LuskoOrganizerStatusItem.shared.sync()
        LuskoOrganizerHotkeyDriver.shared.sync(active: isInstalled)
        refresh()
    }

    private var clearedOldData = false

    /// The old Organizer's search index and extraction cache hold text read out of files; Filer reads neither (Slice 12). Removed once per launch, off the main thread.
    private func clearOldDataOnce() {
        guard !clearedOldData else { return }
        clearedOldData = true
        let container = LuskoConfigPaths.containerURL
        DispatchQueue.global(qos: .utility).async { FilerOldData.clear(container: container) }
    }

    private func refresh() {
        guard isInstalled else {
            shutDown(deleteLibrary: true)
            return
        }
        switch LuskoConfigStore.shared.document.filerEntry {
        case .invalid(_, let reason)?:
            unreadableConfig = reason
            config = FilerConfig()
            reader?.stop()
            reader = nil
            organizer?.stop()
            organizer = nil
            rechecker = nil
            recheckTimer?.cancel()
            recheckQueue = []
            readStatus = .idle
            organizerStatus = .idle
            engine?.stop()
            engine = nil
            snapshot = FilerSnapshot()
            return
        case .config(let loaded)?:
            config = loaded
        case nil:
            config = FilerConfig()
        }
        unreadableConfig = nil
        // Organizer's provider block is copied to Filer once: it holds the person's consent and choices, not rules (section 5.2).
        if let adopted = config.adoptingProviders(from: LuskoConfigStore.shared.document.legacyOrganizerAI) {
            config = adopted
            LuskoConfigStore.shared.mutate { $0.filerEntry = .config(adopted) }
            _ = LuskoConfigStore.shared.saveNow()
        }
        guard let engine = ensureEngine() else { return }
        seedPromptsAndTemplates()
        updateProviders()
        // The Inbox names a file's source from the folders set just above: at launch it first read them before they were known.
        if let inbox {
            inbox.reload()
            inboxCount = inbox.total
        }
        engine.apply(config, masterEnabled: masterEnabled)
        reader?.kick(resetBackoff: true)
        // A new or changed rule re-checks open Inbox proposals (nothing is read, nothing moves); a changed provider may unblock a wait.
        rules?.refresh(config: config)
        templates?.refresh(config: effectiveConfig)
        workbench?.configChanged()
        preview?.configChanged()
        if let store { store.saveRuleset(hash: config.rulesetHash, json: config.rulesetJSON) }
        organizer?.kick(resetBackoff: true)
    }

    /// Resolves the provider the reader will use, through the AI gate (consent, address, key), and tells the Add Folder confirm about it.
    private func updateProviders() {
        let effective = effectiveConfig
        var resolved = Self.resolveProviders(config: effective)
        if LuskoConfigStore.shared.effectiveCentralAI == nil { resolved.problem = LuskoToolWords.text("The ai section of config.json cannot be read, so Filer's AI is held until it is fixed.") }
        let folderPaths = Dictionary(config.folders.map { ($0.id, FilerDiscovery.realPath(LuskoRulePaths.expand($0.path))) }, uniquingKeysWith: { first, _ in first })
        providerBox.set(resolved, pausedFolders: config.folders.filter(\.paused).map(\.id), config: effective, folderPaths: folderPaths)
        // Strike's model needs the model on disk and Strike on: say so here rather than at the first request.
        let strike = resolved.onDevice ? LuskoWriterService.shared.strikeAvailability : .ready
        providerSummary = FilerProviderSummary(ready: resolved.text != nil && strike.isReady, name: resolved.name, isLocal: resolved.isLocal,
                                               sendsPictures: FilerPictureGate.mayAttach(resolved.visionConfig), perHour: FilerReadBudget.limit(setting: resolved.perHour, local: resolved.isLocal),
                                               problem: strike.isReady ? resolved.problem : strike.message)
    }

    /// The person's prompt, loaded once, and the one template that points at it. A prompt that cannot be opened leaves the rest of Filer running.
    private func seedPromptsAndTemplates() {
        guard prompt == nil, let store else { return }
        let promptStore = FilerPromptStore(directory: Self.promptsDirectory)
        do {
            let entry = try promptStore.ensureDefault()
            if let seeded = config.seedingDefaults(prompt: entry) {
                config = seeded
                LuskoConfigStore.shared.mutate { $0.filerEntry = .config(seeded) }
                _ = LuskoConfigStore.shared.saveNow()
            }
            let model = try FilerPromptModel(store: promptStore)
            // Unsaved typing survives a quit: it is kept a moment after it stops.
            model.$organizing.merge(with: model.$reading).dropFirst(2)
                .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
                .sink { [weak model] _ in model?.keepDraft() }
                .store(in: &cancellables)
            prompt = model
        } catch {
            Self.log.error("the Filer prompt could not be opened: \(String(describing: error), privacy: .public)")
            Self.record("The Filer prompt could not be opened: \(error.localizedDescription)")
            return
        }
        // A file that took the app down in deep read is marked here, before anything else reads. A run the app closed under stops here too, so it can be carried on.
        FilerDeepReader.recoverFromCrash(store: store)
        store.stopInterruptedPlanRuns()
        FilerDeepReader.forgetOldPDFRecords(store: store)
        FilerDeepReader.forgetOldMediaRecords(store: store)
        templates = FilerTemplatesModel(config: effectiveConfig, appSupport: LuskoConfigPaths.containerURL.path, save: { [weak self] next in
            MainActor.assumeIsolated { self?.mutateConfig { $0.templates = next.templates } }
        })
        let recorder = FilerCallRecorder(store: store, picturesDirectory: Self.callsDirectory)
        let box = providerBox
        let engine = FilerWorkbench(store: store, recorder: recorder, appSupport: LuskoConfigPaths.containerURL.path, folderTimeout: { box.config.read.folderTimeout })
        // The Write step for a synced note runs inside a plan, before approval (Slice 5A).
        engine.sync = { (box.config.sync ?? FilerSyncSettings(), FilerService.syncConnector(config: box.config)) }
        workbench = FilerWorkbenchModel(engine: engine, prompts: promptStore, config: { [weak self] in self?.effectiveConfig ?? FilerConfig() },
                                        providers: { [weak self] setup in
                                            guard let self else { return .failure(FilerWorkbenchProviderProblem(words: LuskoToolWords.text("Filer is not open."))) }
                                            return Self.workbenchProviders(config: self.effectiveConfig, setup: setup, recorder: recorder)
                                        },
                                        providerProblem: { [weak self] setup in self.flatMap { Self.workbenchProviderProblem(config: $0.effectiveConfig, setup: setup) } },
                                        picturesPossible: { [weak self] setup in Self.mayUsePictures(self?.effectiveConfig.ai.provider(id: setup.providerID)) },
                                        saveConfig: { [weak self] change in self?.mutateConfig(change) },
                                        fetchModels: { [weak self] id in await self?.modelNames(providerID: id) ?? [] })
        // Decision 33: a folder run keeps totals only, unless its template says to keep exact requests as Workbench does.
        let totals = FilerCallRecorder(store: store, picturesDirectory: Self.callsDirectory, keepTexts: false)
        preview = FilerPreviewModel(engine: engine, prompts: promptStore, config: { [weak self] in self?.effectiveConfig ?? FilerConfig() }, appSupport: LuskoConfigPaths.containerURL.path,
                                    providers: { [weak self] setup in
                                        guard let self else { return .failure(FilerWorkbenchProviderProblem(words: LuskoToolWords.text("Filer is not open."))) }
                                        return Self.workbenchProviders(config: self.effectiveConfig, setup: setup, recorder: setup.organize.keepCalls ? recorder : totals)
                                    },
                                    picturesPossible: { [weak self] setup in Self.mayUsePictures(self?.effectiveConfig.ai.provider(id: setup.providerID)) })
        preview?.onApply = { [weak self] runID, fileIDs in MainActor.assumeIsolated { self?.applyPreview(runID: runID, fileIDs: fileIDs) } }
        preview?.onRunEnded = { [weak self] in MainActor.assumeIsolated { self?.refreshStoppedRuns() } }
        refreshStoppedRuns()
        openFirstRunIfDue()
    }

    /// Why a run has no provider, without touching the Keychain, so the page can ask as it draws. The gate still decides when Run is pressed.
    nonisolated static func workbenchProviderProblem(config: FilerConfig, setup: FilerWorkbenchSetup) -> String? {
        guard config.ai.enabled else { return LuskoToolWords.text("AI is off. Turn it on in Filer settings.") }
        guard let provider = config.ai.provider(id: setup.providerID) else { return LuskoToolWords.text("Choose a model in Lusko settings, AI Models, first.") }
        return provider.hasValidConsent ? nil : LuskoAIGate.consentMessage(for: provider)
    }

    /// The providers one Workbench run uses: the setup's own models on the person's provider, through the same gate as everything else, with the
    /// recorder attached. A model is not part of consent, so choosing one here cannot void it, and pictures still need the provider's own opt-in.
    nonisolated static func workbenchProviders(config: FilerConfig, setup: FilerWorkbenchSetup, recorder: FilerCallRecorder?) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem> {
        var ai = config.ai
        guard ai.enabled else { return .failure(FilerWorkbenchProviderProblem(words: LuskoToolWords.text("AI is off. Turn it on in Filer settings."))) }
        guard let index = ai.providers.firstIndex(where: { $0.id == setup.providerID }) else { return .failure(FilerWorkbenchProviderProblem(words: LuskoToolWords.text("Choose a model in Lusko settings, AI Models, first."))) }
        let keys = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild))
        var gate = LuskoAIGate(keys: keys, log: LuskoAIActivityLog(directory: directory.appendingPathComponent("activity", isDirectory: true)), strikeEngine: LuskoWriterStrikeBridge.shared)
        gate.recorder = recorder
        ai.textProvider = setup.providerID
        ai.visionProvider = nil
        func provider(text: String, vision: String) -> Result<any LuskoAIProvider, LuskoAIError> {
            var copy = ai
            if !text.isEmpty { copy.providers[index].models["text"] = text }
            if !vision.isEmpty { copy.providers[index].models["vision"] = vision }
            return gate.provider(config: copy, capability: .text)
        }
        switch (provider(text: setup.readModel, vision: setup.pictureModel), provider(text: setup.organizeModel, vision: setup.organizeModel)) {
        case (.success(let read), .success(let organize)):
            return .success(FilerOnDevice.providers(read: read, organize: organize, setup: setup, chosen: ai.providers[index], engine: LuskoWriterStrikeBridge.shared))
        case (.failure(let error), _), (_, .failure(let error)): return .failure(FilerWorkbenchProviderProblem(words: LuskoAIStrings.message(for: error)))
        }
    }

    nonisolated static func mayUsePictures(_ provider: LuskoAIProviderConfig?) -> Bool { FilerOnDevice.mayUsePictures(provider, engine: LuskoWriterStrikeBridge.shared) }

    /// The model names a provider offers, for the setup pane. It sends no file content.
    private func modelNames(providerID: String) async -> [String] {
        guard let chosen = config.ai.provider(id: providerID) else { return [] }
        let keys = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild))
        let diagnostics = LuskoAIGate(keys: keys, log: nil, strikeEngine: LuskoWriterStrikeBridge.shared).diagnosticProvider(chosen)
        return (try? await diagnostics.listModels()) ?? []
    }

    /// `config` with the models and agreements as the central section holds them AT THIS MOMENT. The background reader asks for its provider before every
    /// request, so a revoked agreement or a new model on AI Models takes effect on the next one, not at the next refresh.
    nonisolated static func currentModels(_ config: FilerConfig) -> FilerConfig {
        let read = { config.readingModels(from: LuskoConfigStore.shared) }
        return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
    }

    nonisolated static func resolveProviders(config: FilerConfig) -> FilerProviders {
        let ai = config.ai
        var p = FilerProviders()
        p.chunk = max(1, ai.batch.filesPerRequest)
        p.perHour = config.read.filesPerHour
        p.pauseOnBattery = config.read.pauseOnBattery
        p.privacy = ai.privacy
        guard ai.enabled else { p.problem = LuskoToolWords.text("AI is off. Turn it on in Filer settings."); return p }
        let keys = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild))
        let gate = LuskoAIGate(keys: keys, log: LuskoAIActivityLog(directory: directory.appendingPathComponent("activity", isDirectory: true)), strikeEngine: LuskoWriterStrikeBridge.shared)
        // Asked each time this is resolved (once per read round), never kept: the person can change Strike's model while Lusko runs.
        let strikeSeesPictures = LuskoWriterStrikeBridge.shared.chosenModelReadsPictures
        switch gate.provider(config: ai, capability: .text) {
        case .success(let provider):
            p.text = provider
            p.name = LuskoToolWords.text(provider.info.displayName)
            p.isLocal = provider.info.isLocal
            if ai.provider(id: ai.textProvider ?? "")?.kind == .strike {
                p.onDevice = true
                FilerOnDevice.fit(&p, readsPictures: strikeSeesPictures)
            }
        case .failure(let error):
            p.problem = LuskoAIStrings.message(for: error)
        }
        if p.text != nil, let visionID = ai.visionProvider, let visionConfig = ai.provider(id: visionID), visionConfig.kind != .strike || strikeSeesPictures,
           case .success(let vision) = gate.provider(config: ai, capability: .vision) {
            p.vision = vision
            p.visionConfig = visionConfig
            if visionConfig.kind == .strike { FilerOnDevice.fitPictures(&p.privacy) }
        } else if p.onDevice, strikeSeesPictures, ai.visionProvider == nil, let textConfig = ai.provider(id: ai.textProvider ?? "") {
            // Strike reads the text and the picture is its own to look at: no second provider to choose.
            p.vision = p.text
            p.visionConfig = textConfig
        }
        return p
    }

    /// The provider settings changed (the settings page, a key, consent): resolve again and let the reader look for work at once.
    func configChanged() { refresh() }

    private func ensureEngine() -> FilerEngine? {
        if let engine { return engine }
        do {
            let store = try FilerStore(directory: Self.directory)
            let engine = FilerEngine(store: store, appSupport: LuskoConfigPaths.containerURL.path)
            engine.onSnapshot = { [weak self] snapshot in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(snapshot) } }
            }
            let box = providerBox
            let reader = FilerReader(store: store, providers: { box.value }, embedder: embedder, onBattery: { FilerPower.onBattery() }, pausedFolders: { box.pausedFolders }, readsArrivals: false)
            reader.onStatus = { [weak self] status in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.readStatus = status } }
            }
            // Decision 33: an arrival run keeps totals only. Prompts are read where the prompt store is, by the folder's template.
            let totals = FilerCallRecorder(store: store, picturesDirectory: Self.callsDirectory, keepTexts: false)
            let promptStore = FilerPromptStore(directory: Self.promptsDirectory)
            // How a folder's arrivals are set up. The organizer and the re-check share it, so a re-check asks under exactly the setup the arrival was fitted under.
            let arrivalSetup: @Sendable (FilerFolder?) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem> = { folder in
                FilerFolderRun.arrivalSetup(folder: folder, config: box.config, prompts: promptStore, appSupport: LuskoConfigPaths.containerURL.path).map { setup in
                    box.config.ai.provider(id: setup.providerID)?.kind == .strike ? FilerOnDevice.fit(setup, readsPictures: LuskoWriterStrikeBridge.shared.chosenModelReadsPictures) : setup
                }
            }
            let organizer = FilerOrganizer(store: store, config: { box.config }, folderPaths: { box.folderPaths },
                                           setup: arrivalSetup,
                                           providers: { setup in Self.workbenchProviders(config: Self.currentModels(box.config), setup: setup, recorder: totals) },
                                           pacing: { (box.config.read.filesPerHour, box.value.isLocal, box.config.read.pauseOnBattery) },
                                           onBattery: { FilerPower.onBattery() }, pausedFolders: { box.pausedFolders })
            organizer.onStatus = { [weak self] status in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.organizerStatus = status } }
            }
            organizer.onProgress = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.proposalsChanged() } }
            }
            organizer.onFit = { [weak self] fit in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleFit(fit) } }
            }
            reader.onProgress = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.revision &+= 1 } }
            }
            // Slice 8: re-check asks about open proposals again, from the records already made. It shares the arrivals' setup and provider and holds no mover.
            self.rechecker = FilerRechecker(store: store, config: { box.config }, folderPaths: { box.folderPaths }, setup: arrivalSetup,
                                            providers: { setup in Self.workbenchProviders(config: Self.currentModels(box.config), setup: setup, recorder: totals) }, pausedFolders: { box.pausedFolders })
            engine.onChange = { [weak self, weak reader, weak organizer] in
                reader?.kick()
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.applyProposeExisting() } }
                organizer?.kick()
            }
            self.store = store
            self.engine = engine
            self.reader = reader
            self.organizer = organizer
            let inboxModel = FilerInboxModel(store: store, folderNames: { [box] in box.folderPaths.mapValues { FilerFolderPolicy.displayName(for: $0) } },
                                             destinationList: { [box] in FilerDestinationChoices.entries(config: box.config) },
                                             trashDays: { [box] in box.config.whenNothingFits.trashAfterDays })
            inboxModel.reload()
            inboxModel.onApprove = { [weak self] ids in MainActor.assumeIsolated { self?.approve(proposalIDs: ids) } }
            inboxModel.onSkip = { [weak self] ids in MainActor.assumeIsolated { self?.skip(proposalIDs: ids) } }
            inboxModel.onTrash = { [weak self] ids in MainActor.assumeIsolated { self?.moveToTrash(proposalIDs: ids) } }
            inboxModel.onCorrected = { [weak self] fileID in MainActor.assumeIsolated { self?.redecide(fileID: fileID) } }
            inbox = inboxModel
            inboxCount = inboxModel.total
            let historyModel = FilerHistoryModel(store: store)
            historyModel.onUndo = { [weak self] id in MainActor.assumeIsolated { self?.undoRun(id) } }
            historyModel.onRedo = { [weak self] id in MainActor.assumeIsolated { self?.redoRun(id) } }
            historyModel.reload()
            history = historyModel
            let rulesModel = FilerRulesModel(config: config, save: { [weak self] next in
                MainActor.assumeIsolated { self?.saveRules(next) }
            })
            rules = rulesModel
            libraryModel = FilerLibraryModel(service: self)
            let paused = store.meta("paused") == "1"
            reader.setPaused(paused)
            organizer.setPaused(paused)
            reader.start()
            organizer.start()
            // A run that was cut short settles from the disk before anything else moves.
            FilerApplier(store: store).settleInterrupted()
            startTrashCheck()
            return engine
        } catch {
            Self.log.error("the Filer library could not be opened: \(String(describing: error), privacy: .public)")
            Self.record("The Filer library could not be opened: \(error.localizedDescription)")
            snapshot = FilerSnapshot(libraryProblem: "\(error)")
            return nil
        }
    }

    /// The organizer saved proposals (or a hand edit did): the Inbox rereads them and the sidebar count follows.
    func proposalsChanged() {
        inbox?.reload()
        inboxCount = inbox?.total ?? 0
        revision &+= 1
    }

    /// Decision 3: a folder added with "Also propose places for the files here" ticked has the files directly in it decided about, once, after
    /// its first complete look. Without the tick its files stay in Library only.
    private func applyProposeExisting() {
        guard let store else { return }
        for folder in config.folders where folder.proposeExisting && store.count(folderID: folder.id) > 0 {
            let real = FilerDiscovery.realPath(LuskoRulePaths.expand(folder.path))
            if store.proposeExisting(folderID: folder.id, folderPath: real) > 0 { organizer?.kick() }
        }
    }

    /// Rules, instructions and "When nothing fits" were edited on the Rules page: they are saved to config.json, and the engine re-checks open
    /// proposals from the saved descriptions. Only these four parts of the configuration are written, so a stale page cannot undo a folder change.
    private func saveRules(_ next: FilerConfig) {
        mutateConfig { config in
            config.instructions = next.instructions
            config.rules = next.rules
            config.whenNothingFits = next.whenNothingFits
            config.suggestPlaces = next.suggestPlaces
        }
        runTrashCheck()
        scheduleRecheck()
    }

    // MARK: Re-check (Slice 8)

    /// A rules edit asks for a re-check, a few seconds from now, so several edits in a row make one pass. A pass that finds nothing stale makes no request.
    func scheduleRecheck() {
        recheckTimer?.cancel()
        recheckTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(FilerRechecker.settleSeconds))
            guard !Task.isCancelled else { return }
            self?.startRecheck(.stale)
        }
    }

    /// The Inbox's Re-check button: now, for every open proposal that was made under other rules than today's.
    func recheckNow() {
        recheckTimer?.cancel()
        if store?.meta("paused") == "1" { actionNotice = LuskoToolWords.text("Filer is paused. Resume it, then press Re-check."); return }
        startRecheck(.stale)
    }

    /// A corrected description: that file is decided again, from the person's words, and no other.
    func redecide(fileID: Int64) {
        if store?.meta("paused") == "1" { actionNotice = LuskoToolWords.text("Saved. Filer is paused, so it will not decide this file again until you resume it and press Re-check."); return }
        startRecheck(.file(fileID))
    }

    private func startRecheck(_ scope: FilerRecheckScope) {
        guard let rechecker else { return }
        if recheckBusy {
            if !recheckQueue.contains(scope) { recheckQueue.append(scope) }
            return
        }
        recheckBusy = true
        Task { [weak self] in
            let report = await rechecker.run(scope)
            self?.finishRecheck(report)
        }
    }

    private func finishRecheck(_ report: FilerRecheckReport) {
        recheckBusy = false
        // A pass that found nothing to do says nothing; a pass that did something, or could not, says so on the status line.
        if let stopped = report.stopped { Self.record("Re-check stopped: \(stopped)") }
        if report.asked > 0 || report.left > 0 || report.stopped != nil { actionNotice = report.words }
        proposalsChanged()
        if !recheckQueue.isEmpty { startRecheck(recheckQueue.removeFirst()) }
    }

    private func receive(_ next: FilerSnapshot) {
        guard engine != nil else { return }
        if let problem = next.libraryProblem { Self.record("Library: \(problem)") }
        for problem in next.folders.compactMap(\.problem) { Self.record("A watched folder: \(problem)") }
        snapshot = next
        revision &+= 1
    }

    /// Uninstalled: nothing watches, and the Library (names of the person's files) goes with the feature.
    private func shutDown(deleteLibrary: Bool) {
        reader?.stop()
        reader = nil
        organizer?.stop()
        organizer = nil
        rechecker = nil
        recheckTimer?.cancel()
        recheckQueue = []
        readStatus = .idle
        organizerStatus = .idle
        inbox = nil
        history = nil
        libraryModel = nil
        firstRun = nil
        inboxCount = 0
        workbench = nil
        preview = nil
        templates = nil
        prompt = nil
        engine?.stop()
        engine = nil
        store?.close()
        store = nil
        snapshot = FilerSnapshot()
        guard deleteLibrary else { return }
        let directory = Self.directory
        for name in [FilerStore.fileName, FilerStore.fileName + "-wal", FilerStore.fileName + "-shm"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        // Pictures kept for Workbench go with the library that names them. Prompts stay: they are the person's own work.
        try? FileManager.default.removeItem(at: Self.callsDirectory)
    }

    private func observeOnce() {
        guard !observing else { return }
        observing = true
        // What the last apply said (a count, a refusal) belongs to the page it happened on: it is dropped when the person goes elsewhere.
        FilerNavigation.shared.$page.dropFirst().removeDuplicates()
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self, !self.applyBusy else { return }
                self.actionNotice = nil
                self.preview?.applyNote = nil
            } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: LuskoConfigService.didChangeExternally)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)
        // A model, a key or an agreement changed in Lusko settings, AI Models: the gate answers differently, so resolve again.
        NotificationCenter.default.publisher(for: LuskoAICentralStore.didCommit)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)
        // Why the AI is not used is worded when it is resolved, so a change of language resolves it again.
        FilerLanguageWatch.onChange(L10n.shared.$language) { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return }
                LuskoOrganizerStatusItem.shared.sync()
                LuskoOrganizerHotkeyDriver.shared.sync(active: self.isInstalled)
                // The Rules master switch is also Filer's: turning it off stops the watching.
                if self.isInstalled, let engine = self.engine { engine.apply(self.config, masterEnabled: self.masterEnabled) }
            } }
            .store(in: &cancellables)
    }

    // MARK: Add Folder

    /// The next folder a developer build was told to use instead of an open panel, consumed once.
    func takeDevFolder() -> String? {
        devFolders.isEmpty ? nil : devFolders.removeFirst()
    }

    /// Counts what adding `path` would list, off the main thread. Nothing is read and nothing is added.
    func preview(path rawPath: String) async -> FilerAddPreview {
        let path = (rawPath as NSString).abbreviatingWithTildeInPath
        let name = FilerFolderPolicy.displayName(for: rawPath)
        if unreadableConfig != nil {
            return FilerAddPreview(path: path, name: name, count: 0, capped: false, refusal: LuskoToolWords.text("config.json's filer section cannot be read, so nothing can be added until it is fixed"))
        }
        let existing = config.folders
        let appSupport = LuskoConfigPaths.containerURL.path
        let timeout = config.read.folderTimeout
        return await Task.detached(priority: .utility) {
            if let why = FilerFolderPolicy.addRefusal(path: rawPath, existing: existing, appSupport: appSupport) {
                return FilerAddPreview(path: path, name: name, count: 0, capped: false, refusal: why)
            }
            let root = FilerDiscovery.realPath(LuskoRulePaths.expand(rawPath))
            let counted = FilerDiscovery.count(root: root, stallAfter: timeout)
            return FilerAddPreview(path: path, name: name, count: counted.count, capped: counted.capped, refusal: nil, stalled: counted.stalled)
        }.value
    }

    /// Adds the folder to config.json (ask-me mode, never into Inbox: decision 3) and starts watching it. Returns why it could not.
    @discardableResult
    func addFolder(path rawPath: String, proposeExisting: Bool = false) -> String? {
        if let reason = unreadableConfig { return String(format: LuskoToolWords.text("config.json's filer section cannot be read (%@)"), "\(reason)") }
        let path = (rawPath as NSString).abbreviatingWithTildeInPath
        if let why = FilerFolderPolicy.addRefusal(path: rawPath, existing: config.folders, appSupport: LuskoConfigPaths.containerURL.path) { return why }
        mutateConfig { config in
            config.folders.append(FilerFolder(id: FilerFolderPolicy.newID(for: path, existing: config.folders), path: path, proposeExisting: proposeExisting))
        }
        return nil
    }

    /// Stops watching: the folder leaves config.json and its names leave Library. The files themselves are not touched.
    func removeFolder(id: String) {
        mutateConfig { $0.folders.removeAll { $0.id == id } }
    }

    func setFolderPaused(id: String, paused: Bool) {
        mutateConfig { config in
            if let index = config.folders.firstIndex(where: { $0.id == id }) { config.folders[index].paused = paused }
        }
    }

    func setAllPaused(_ paused: Bool) {
        engine?.setPaused(paused)
        reader?.setPaused(paused)
        organizer?.setPaused(paused)
    }

    func setRead(filesPerHour: Int? = nil, pauseOnBattery: Bool? = nil, folderTimeout: TimeInterval? = nil) {
        mutateConfig { config in
            if let filesPerHour { config.read.filesPerHour = max(10, min(filesPerHour, 100_000)) }
            if let pauseOnBattery { config.read.pauseOnBattery = pauseOnBattery }
            if let folderTimeout { config.read.folderTimeout = min(max(folderTimeout, FilerReadSettings.folderTimeoutRange.lowerBound), FilerReadSettings.folderTimeoutRange.upperBound) }
        }
    }

    /// Files the person dropped on Filer (or chose with the drop well): they are read ahead of everything else. Folders contribute their files, listed off the main
    /// thread, because a folder can stop answering.
    func drop(paths: [String]) {
        dropProblem = nil
        let timeout = config.read.folderTimeout
        Task.detached(priority: .userInitiated) { [weak self] in
            var files: [String] = []
            var problem: String?
            for path in paths {
                if FilerDiscovery.isDirectory(path) {
                    let result = FilerDiscovery.scan(root: FilerDiscovery.realPath(path), cap: 500, stallAfter: timeout) { files += $0.map(\.path) }
                    if result.stalled { problem = result.reason }
                } else { files.append(path) }
            }
            await self?.dropped(files, problem: problem)
        }
    }

    private func dropped(_ files: [String], problem: String?) {
        dropProblem = problem
        if problem != nil { Self.record("A dropped folder stopped answering.") }
        reader?.drop(paths: Array(files.prefix(500)))
        // A drop wants a decision, and the reader leaves those to the organizer (decision 33), so the organizer is the one to wake.
        organizer?.kick()
    }

    func rescan(id: String) { engine?.rescan(folderID: id) }

    /// `filer.prompts[].current` follows the newest version, so config.json says what the editor opens.
    func promptVersionSaved(_ n: Int) {
        guard let id = prompt?.id else { return }
        mutateConfig { config in
            if let index = config.prompts.firstIndex(where: { $0.id == id }) { config.prompts[index].current = n }
        }
    }

    /// Try in Workbench: the rules that are on go with the next run.
    func tryRules() {
        workbench?.setRules(on: true)
        FilerNavigation.shared.page = .workbench
    }

    func openWorkbench(organizing: String, reading: String, version: Int?) {
        workbench?.usePrompt(organizing: organizing, reading: reading, version: version)
        FilerNavigation.shared.page = .workbench
    }

    /// Run Now, from Watched: Preview opens on this folder, with the confirm for a sample.
    func runNow(folderID id: String) {
        // A folder with a stopped run opens on it: carrying on or starting over is the person's to choose, so the confirm for a new sample waits.
        preview?.open(folderID: id, ask: stoppedRuns[id] == nil)
        FilerNavigation.shared.page = .preview
    }

    /// Open in Preview, from Workbench: the rows of a stored run, with no request.
    func openInPreview(run id: Int64) {
        preview?.open(workbenchRun: id)
        FilerNavigation.shared.page = .preview
    }

    /// Open in Workbench, from Templates.
    func openInWorkbench(template id: String) {
        workbench?.load(template: id)
        FilerNavigation.shared.page = .workbench
    }

    func setFolderTemplate(id: String, template: String) {
        mutateConfig { config in
            if let index = config.folders.firstIndex(where: { $0.id == id }) { config.folders[index].templateID = template }
        }
    }

    /// The saved versions of a prompt, for the Templates page.
    func promptVersions(id: String) -> [FilerPromptVersion] {
        let store = FilerPromptStore(directory: Self.promptsDirectory)
        return (try? store.versions(id: id).compactMap { try? store.version(id: id, $0) }) ?? []
    }

    func mutateConfig(_ body: (inout FilerConfig) -> Void) {
        LuskoConfigStore.shared.mutate { document in
            var next = document.filer ?? FilerConfig()
            body(&next)
            document.filerEntry = .config(next)
        }
        _ = LuskoConfigStore.shared.saveNow()
        refresh()
    }

    // MARK: Library

    /// Library rows for `query` (newest first when it is empty) and how many files Library holds. Reads off the main thread.
    func library(query: String, limit: Int = 200) async -> (rows: [FilerFileRow], relatedStart: Int, total: Int) {
        guard let store else { return ([], 0, 0) }
        let embedder = self.embedder
        return await Task.detached(priority: .userInitiated) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { let rows = store.list(query: nil, limit: limit); return (rows, rows.count, store.count()) }
            let result = FilerLibrarySearch.search(store: store, text: trimmed, embedder: embedder, limit: limit)
            return (result.rows, result.relatedStart, store.count())
        }.value
    }
}
