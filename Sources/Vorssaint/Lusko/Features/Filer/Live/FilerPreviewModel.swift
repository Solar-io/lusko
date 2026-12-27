// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Preview page's state (docs/lusko/WPN-FILER-REBUILD.md §0.5). APP-ONLY: it binds the screen to `FilerWorkbench`, which does the work and is tested. Like the engine it
// holds no mover: Run makes a plan, and a plan is rows. Reopening a run reads the store and makes no request. A plan shown here came from a folder (Run Now) or from
// Workbench (Open in Preview); either way it stays what was stored until someone runs again. A run that ended early can be carried on, as the same run.

import AppKit
import Combine
import Foundation

@MainActor
final class FilerPreviewModel: ObservableObject {
    enum Phase: Equatable {
        case idle, listing
        case reading(done: Int, total: Int)
        case organizing
    }

    enum Source: Equatable {
        case nothing
        case folder(String)
        case workbench(Int64)
    }

    enum Side: String, CaseIterable {
        case tree, notes
    }

    @Published private(set) var source = Source.nothing
    @Published var scope = FilerRunScope.sample
    @Published private(set) var phase = Phase.idle
    @Published private(set) var startedAt: Date?
    @Published private(set) var rows: [FilerBenchRow] = []
    @Published private(set) var run: FilerPlanRunInfo?
    @Published private(set) var runs: [FilerPlanRunInfo] = []
    /// Every file of the folder, by name, nothing read.
    @Published private(set) var listed: [FilerFileFacts] = []
    /// How many files a sample takes here.
    @Published private(set) var sampleSize = 0
    /// The places of the run on screen, for a hand edit, and its output's name.
    @Published private(set) var placeChoices: [FilerPlace] = []
    @Published private(set) var outputName = LuskoToolWords.text("Output")
    /// Why this folder cannot run now, in plain words.
    @Published private(set) var problem: String?
    /// The plan on screen is not what a run now would make.
    @Published private(set) var stale = false
    @Published var notice: String?
    @Published var filter = FilerPreviewFilter()
    @Published var side = Side.tree
    @Published private(set) var expandedID: Int64?
    @Published var foldedFolders: Set<String> = []
    @Published var confirming = false
    @Published private(set) var estimate = FilerWorkbenchEstimate()
    /// A refused hand edit, on the row it came from.
    @Published private(set) var editProblems: [Int64: String] = [:]
    /// What the last Apply did, in words, and whether one is running. Set by the service that carries it out.
    @Published var applyNote: String?
    @Published var applying = false
    /// Apply hands the ticked rows to whoever carries them out (the service). This model holds no mover.
    var onApply: ((_ runID: Int64, _ fileIDs: [Int64]) -> Void)?
    /// A run ended, however it ended. The service looks again for stopped runs.
    var onRunEnded: (() -> Void)?
    /// What the run on screen did before it stopped, and the run Continue would carry on.
    @Published private(set) var stopped: FilerStoppedRun?
    @Published private(set) var continuing: Int64?

    private let engine: FilerWorkbench
    private let store: FilerStore
    private let prompts: FilerPromptStore
    private let config: () -> FilerConfig
    private let providers: (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>
    private let picturesPossible: (FilerWorkbenchSetup) -> Bool
    private let appSupport: String?
    private var task: Task<Void, Never>?
    private var listWork: Task<Void, Never>?
    private var stopFlag = FilerBenchStop()
    private var liveRows: [Int64: Int] = [:]
    private var pending: (setup: FilerWorkbenchSetup, files: [FilerFileFacts], providers: FilerWorkbenchProviders)?
    private var confirmedScope: FilerWorkbenchEstimate.Scope?

    init(engine: FilerWorkbench, prompts: FilerPromptStore, config: @escaping () -> FilerConfig, appSupport: String?,
         providers: @escaping (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>, picturesPossible: @escaping (FilerWorkbenchSetup) -> Bool) {
        self.engine = engine
        store = engine.store
        self.prompts = prompts
        self.config = config
        self.appSupport = appSupport
        self.providers = providers
        self.picturesPossible = picturesPossible
    }

    var isRunning: Bool { phase != .idle }
    var runEngine: FilerWorkbench { engine }
    var folders: [FilerFolder] { config().folders }
    var folderID: String? { if case .folder(let id) = source { return id }; return nil }
    var folder: FilerFolder? { folderID.flatMap { id in config().folders.first { $0.id == id } } }
    var shownRows: [FilerBenchRow] { rows.filter(filter.matches) }
    var tickedCount: Int { rows.filter { $0.isPlaced && $0.ticked && !$0.moved }.count }
    var movedCount: Int { rows.filter(\.moved).count }
    var attentionCount: Int { run?.notes.attention.count ?? 0 }

    /// What Run would use now: the folder's template as it stands.
    private var currentSetup: FilerWorkbenchSetup? {
        guard let folder, case .success(let setup) = FilerFolderRun.setup(folder: folder, config: config(), prompts: prompts, appSupport: appSupport) else { return nil }
        return setup
    }

    /// What the header says the page is showing.
    var sourceWords: String {
        switch source {
        case .nothing: return LuskoToolWords.text("Nothing moves until you press Apply.")
        case .workbench(let id): return String(format: LuskoToolWords.text("From Workbench, run %@"), "\(id)")
        case .folder:
            guard let folder else { return FilerPreviewLook.noFolder }
            let template = FilerTemplatePolicy.template(for: folder, in: config())
            let place = template?.places.first.map { String(format: LuskoToolWords.text(" into %@"), "\(FilerFolderPolicy.displayName(for: $0.path))") } ?? ""
            return String(format: LuskoToolWords.text("%@, with %@%@"), "\(FilerFolderPolicy.displayName(for: folder.path))", template.map { LuskoToolWords.shownName($0.name) } ?? LuskoToolWords.text("no template"), "\(place)")
        }
    }

    // MARK: opening

    /// Run Now: this folder, its latest plan if it has one, and with `ask` the confirm for a new sample.
    func open(folderID id: String, ask: Bool) {
        guard !isRunning else { return }
        source = .folder(id)
        scope = .sample
        filter = FilerPreviewFilter()
        expandedID = nil
        notice = nil
        listed = []
        reloadRuns()
        if let latest = runs.first { show(latest.id) } else { clearRun() }
        // Run Now starts small, whatever the last run covered.
        if ask { scope = .sample }
        relist(thenAsk: ask)
    }

    /// Open in Preview: the rows of a stored Workbench run. It makes no request.
    func open(workbenchRun id: Int64) {
        guard !isRunning else { return }
        source = .workbench(id)
        filter = FilerPreviewFilter()
        expandedID = nil
        notice = nil
        problem = nil
        listed = []
        runs = []
        show(id)
    }

    private func clearRun() {
        run = nil
        rows = []
        stale = false
        editProblems = [:]
    }

    func configChanged() {
        guard !isRunning else { return }
        checkProblem()
        checkStale()
        objectWillChange.send()
    }

    private func checkProblem() {
        guard let folder else {
            if case .folder = source { problem = FilerPreviewLook.noFolder } else { problem = nil }
            return
        }
        switch FilerFolderRun.setup(folder: folder, config: config(), prompts: prompts, appSupport: appSupport) {
        case .success: problem = listProblem
        case .failure(let why): problem = why.words
        }
    }

    private var listProblem: String?
    /// The run on screen, set up as it was.
    private var runSetup: FilerWorkbenchSetup?

    /// Lists the folder by name, off the main thread, for the counts on the page.
    private func relist(thenAsk ask: Bool) {
        listProblem = nil
        checkProblem()
        guard let setup = currentSetup else { return }
        let engine = self.engine
        listWork?.cancel()
        listWork = Task { [weak self] in
            let listing = await Task.detached(priority: .userInitiated) { engine.listing(of: setup) }.value
            guard !Task.isCancelled, let self else { return }
            self.listed = listing.files
            self.listProblem = listing.problem
            self.sampleSize = min(listing.files.count, setup.organize.sampleFiles)
            self.checkProblem()
            if ask, self.problem == nil { self.runPressed() }
        }
    }

    // MARK: running

    /// Run: count and provider first, then the plan. In a Workbench run's Preview the way to run again is Workbench.
    func runPressed() {
        guard !isRunning else { return }
        if case .workbench = source { FilerNavigation.shared.page = .workbench; return }
        notice = nil
        continuing = nil
        checkProblem()
        if let problem { notice = problem; return }
        guard let setup = currentSetup else { return }
        let files = scope == .sample ? FilerSampler.pick(listed, count: setup.organize.sampleFiles) : listed
        guard !files.isEmpty else { notice = FilerWorkbenchCopy.noFiles; return }
        let chosen: FilerWorkbenchProviders
        switch providers(setup) {
        case .success(let found): chosen = found
        case .failure(let why): notice = why.words; return
        }
        let store = self.store
        let hash = setup.readHash(picturesAllowed: chosen.picturesAllowed)
        let allowed = chosen.picturesAllowed
        Task { [weak self] in
            let estimate = await Task.detached(priority: .userInitiated) { () -> FilerWorkbenchEstimate in
                var lengths: [String: Int] = [:]
                for file in files {
                    if let record = store.record(fileKey: file.fileKey, forHash: FilerExtractor.hash(size: file.size, modified: file.modified), readHash: hash) { lengths[file.fileKey] = record.text.count + record.facts.count }
                }
                return FilerWorkbenchEstimate.make(files: files, setup: setup, picturesAllowed: allowed, hasRecord: { lengths[$0.fileKey] != nil }, recordCharacters: { lengths[$0.fileKey] })
            }.value
            guard let self else { return }
            self.estimate = estimate
            self.pending = (setup, files, chosen)
            let scope = FilerWorkbenchEstimate.Scope(paths: files.map(\.path), providerID: setup.providerID, picturesAllowed: allowed)
            if estimate.needsConfirm(scope: scope, confirmed: self.confirmedScope) { self.confirming = true } else { self.start() }
        }
    }

    var confirmProvider: String {
        guard let setup = pending?.setup, let provider = config().ai.provider(id: setup.providerID) else { return "" }
        return "\(LuskoToolWords.text(provider.title)) (\(LuskoToolWords.text(provider.isLocal ? "on this Mac" : "a cloud service")))"
    }

    var confirmPictures: String {
        guard let pending else { return "" }
        return pending.providers.picturesAllowed ? LuskoToolWords.text("Pictures, page images and video frames go to the provider.") : LuskoToolWords.text("Pictures are not sent. Their text, read on this Mac, is.")
    }

    var confirmWeb: String { (pending?.setup.read.webTools ?? false) || (pending?.setup.organize.webTools ?? false) ? LuskoToolWords.text("Web search and fetch are on.") : LuskoToolWords.text("Web search and fetch are off.") }

    func confirmRun() {
        confirming = false
        if let pending { confirmedScope = FilerWorkbenchEstimate.Scope(paths: pending.files.map(\.path), providerID: pending.setup.providerID, picturesAllowed: pending.providers.picturesAllowed) }
        start()
    }

    func stop() {
        stopFlag.stop()
        task?.cancel()
    }

    /// Continue: the run as it was set up, carried on. Count and provider first, unless nothing is left to read.
    func continuePressed() {
        guard !isRunning, let stopped, let setup = runSetup else { return }
        notice = nil
        let chosen: FilerWorkbenchProviders
        switch providers(setup) {
        case .success(let found): chosen = found
        case .failure(let why): notice = why.words; return
        }
        let engine = self.engine
        let id = stopped.runID
        Task { [weak self] in
            let estimate = await Task.detached(priority: .userInitiated) { engine.continueEstimate(id, setup: setup, picturesAllowed: chosen.picturesAllowed) }.value
            guard let self else { return }
            self.estimate = estimate
            self.pending = (setup, [], chosen)
            self.continuing = id
            if estimate.toRead > 0 { self.confirming = true } else { self.start() }
        }
    }

    /// Apply is offered on what is on screen: a finished plan that is still what a run now would make, with something ticked.
    var canApply: Bool { onApply != nil && run?.state == "done" && !stale && !isRunning && !applying && tickedCount > 0 }

    func applyPressed() {
        guard canApply, let run else { return }
        applyNote = nil
        applying = true
        onApply?(run.id, rows.filter { $0.isPlaced && $0.ticked && !$0.moved }.map(\.id))
    }

    func previewAll() {
        scope = .all
        runPressed()
    }

    private func start() {
        guard let pending else { return }
        self.pending = nil
        let carrying = continuing
        continuing = nil
        let engine = self.engine
        let flag = FilerBenchStop()
        stopFlag = flag
        phase = .listing
        startedAt = Date()
        applyNote = nil
        expandedID = nil
        filter = FilerPreviewFilter()
        let rules = config().rules
        let catchAll = config().catchAllKey
        let word = scope.rawValue
        task = Task { [weak self] in
            // The main queue keeps events in order, which a Task per event would not.
            let event: @Sendable (FilerWorkbenchEvent) -> Void = { event in
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.receive(event) } }
            }
            let result: FilerWorkbenchResult
            if let carrying {
                result = await engine.resume(runID: carrying, setup: pending.setup, providers: pending.providers, rules: rules, isCancelled: { flag.stopped }, event: event)
            } else {
                result = await engine.run(pending.setup, files: pending.files, providers: pending.providers, rules: rules, purpose: FilerFolderRun.purpose, scope: word, catchAll: catchAll,
                                          isCancelled: { flag.stopped }, event: event)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.finished(result) } }
        }
    }

    private func receive(_ event: FilerWorkbenchEvent) {
        switch event {
        case .started(_, let files):
            let root = currentSetup.map { FilerDiscovery.realPath(LuskoRulePaths.expand($0.folder)) }
            rows = files.map { FilerBenchRow(id: $0.id, fileKey: $0.fileKey, name: $0.name, fromFolder: FilerBenchRow.folder(of: $0.path, root: root)) }
            liveRows = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.id, $0.offset) })
            run = nil
            stopped = nil
            stale = false
            phase = .reading(done: 0, total: rows.count)
        case .read(let outcome):
            guard let index = liveRows[outcome.fileID] else { return }
            switch outcome.kind {
            case .read: rows[index].read = .read
            case .reused: rows[index].read = .reused
            case .nameOnly(let note): rows[index].read = .nameOnly(note)
            case .unreadable(let note): rows[index].read = .unreadable(note)
            case .failed(let note): rows[index].read = .failed(note)
            }
            if case .reading(let done, let total) = phase { phase = .reading(done: done + 1, total: total) }
        case .organizing:
            phase = .organizing
        }
    }

    private func finished(_ result: FilerWorkbenchResult) {
        task = nil
        phase = .idle
        startedAt = nil
        reloadRuns()
        if result.state == .failed { FilerService.record("A run failed: \(result.reason)") }
        if result.runID != 0 { show(result.runID, keepingLive: result.state != .done) } else { notice = result.reason }
        onRunEnded?()
    }

    // MARK: runs

    /// The runs kept for this folder, newest first.
    private func reloadRuns() {
        guard let id = folderID else { runs = []; return }
        let store = self.store
        runs = store.planRuns(purpose: FilerFolderRun.purpose, limit: FilerWorkbench.keptRuns * 4).filter { FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: $0.id) ?? "")?.folderID == id }
    }

    /// Puts a stored run on screen. It makes no request.
    func show(_ id: Int64, keepingLive: Bool = false) {
        guard let info = store.planRun(id: id) else { return }
        let planned = store.planRows(runID: id)
        run = info
        if info.scope == FilerRunScope.all.rawValue, folderID != nil { scope = .all }
        let shown = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: id) ?? "")
        runSetup = shown
        placeChoices = shown?.allPlaces() ?? []
        outputName = shown?.outputName ?? LuskoToolWords.text("Output")
        if !planned.isEmpty || !keepingLive {
            let root = shown.flatMap { $0.folder.isEmpty ? nil : FilerDiscovery.realPath(LuskoRulePaths.expand($0.folder)) }
            let done = store.movedPlanRowIDs(runID: id)
            rows = planned.map { FilerBenchRow.make($0, root: root, moved: done.contains($0.fileID)) }
        }
        editProblems = [:]
        checkStale()
        loadStopped(info)
    }

    /// A run that ended early says what it did and what is left, and its files stay on the page, the same just after it stopped as after a relaunch. Worked out off the main thread.
    private func loadStopped(_ info: FilerPlanRunInfo) {
        stopped = nil
        guard info.state != "done" else { return }
        let engine = self.engine
        let id = info.id
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { engine.stoppedRun(id) }.value
            guard let self, self.run?.id == id, let found else { return }
            self.stopped = found.run
            self.rows = found.rows
        }
    }

    /// Whether what a run now would make differs from the plan on screen: one comparison of hashes.
    private func checkStale() {
        guard let run, run.state == "done" else { stale = false; return }
        let current = config()
        let setup: FilerWorkbenchSetup?
        switch source {
        case .folder: setup = currentSetup
        case .workbench: setup = runSetup
        case .nothing: setup = nil
        }
        guard let setup else { stale = true; return }
        stale = setup.planHash(allRules: current.rules, picturesAllowed: setup.sendPictures && picturesPossible(setup), catchAll: current.catchAllKey) != run.planHash
    }

    // MARK: rows

    func toggleExpanded(_ id: Int64) { expandedID = expandedID == id ? nil : id }

    func setTicked(_ id: Int64, on: Bool) {
        guard let run, let index = rows.firstIndex(where: { $0.id == id }), rows[index].isPlaced, !rows[index].moved else { return }
        rows[index].ticked = on
        store.setPlanTicks(runID: run.id, fileIDs: [id], on: on)
    }

    /// Ticks or unticks what the filter shows.
    func setAllShown(on: Bool) {
        guard let run else { return }
        let ids = shownRows.filter { $0.isPlaced && !$0.moved }.map(\.id)
        store.setPlanTicks(runID: run.id, fileIDs: ids, on: on)
        for index in rows.indices where ids.contains(rows[index].id) { rows[index].ticked = on }
    }

    /// A person's name or folder. The same check as a reply; a refusal stays on the row and changes nothing.
    func edit(_ id: Int64, place: String, folder: String, name: String) {
        guard let run else { return }
        let stored = store.planRows(runID: run.id)
        guard let row = stored.first(where: { $0.fileID == id }) else { return }
        switch FilerPlanEdit.applying(place: place, folder: folder, name: name, to: row, places: placeChoices, others: stored) {
        case .success(let next):
            do {
                try store.updatePlanRow(runID: run.id, next)
                editProblems[id] = nil
                show(run.id)
                expandedID = id
            } catch { editProblems[id] = LuskoToolWords.text("That change could not be stored.") }
        case .failure(let why):
            editProblems[id] = why.words
        }
    }

    /// The mapping text of the plan on screen, in the format the apply step will write.
    var mappingText: String? {
        guard let run, run.state == "done" else { return nil }
        let names = Dictionary(placeChoices.map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })
        return FilerMappingText.render(rows: store.planRows(runID: run.id), notes: run.notes, placeNames: names)
    }
}
