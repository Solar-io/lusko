// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Workbench page's state (docs/lusko/WPN-FILER-REBUILD.md §0.8). APP-ONLY: it binds the screen to `FilerWorkbench`, which does the work and is tested.
// Like the engine it holds no mover: Run makes a plan, and a plan is rows. It keeps what the setup pane shows, the live rows of a run, the runs that are
// kept, and which file and call are open. Nothing long runs on the main thread: the setup is saved and the estimate worked out a moment after typing stops, and a
// call's request and reply are read only when they are opened. Stop ends the run at once: the flag stops new requests and cancelling ends the one in flight.

import AppKit
import Combine
import Foundation

@MainActor
final class FilerWorkbenchModel: ObservableObject {
    enum Phase: Equatable {
        case idle, listing
        case reading(done: Int, total: Int)
        case organizing
    }

    enum Middle: String, CaseIterable {
        case files, tree, notes, compare

        var label: String { self == .files ? LuskoToolWords.text("Files") : self == .tree ? LuskoToolWords.text("Tree") : self == .notes ? LuskoToolWords.text("Notes") : LuskoToolWords.text("Compare") }
    }

    enum Detail: String, CaseIterable {
        case record, request, reply, cost

        var label: String { self == .record ? LuskoToolWords.sense("Record", "entry") : self == .request ? LuskoToolWords.text("Request") : self == .reply ? LuskoToolWords.text("Reply") : LuskoToolWords.text("Cost") }
    }

    @Published var setup = FilerWorkbenchSetup() { didSet { if setup != oldValue { setupChanged(from: oldValue) } } }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var startedAt: Date?
    @Published private(set) var rows: [FilerBenchRow] = []
    /// The run on screen.
    @Published private(set) var run: FilerPlanRunInfo?
    @Published private(set) var runs: [FilerPlanRunInfo] = []
    @Published private(set) var compare: FilerRunCompare?
    @Published private(set) var compareTo: Int64?
    @Published private(set) var calls: [FilerCallRow] = []
    @Published private(set) var fileCalls: [FilerCallRow] = []
    @Published private(set) var record: FilerRecord?
    @Published private(set) var fileList: [FilerFileFacts] = []
    @Published private(set) var estimate = FilerWorkbenchEstimate()
    @Published private(set) var outputNote = ""
    @Published private(set) var promptVersions: [FilerPromptVersion] = []
    /// Why Run cannot go, said in the setup pane before it is pressed.
    @Published private(set) var blocked: String?
    /// A folder that stopped answering while its files were listed, in words that name it.
    @Published private(set) var listProblem: String?
    /// True when `blocked` is about the provider, so the pane can offer settings.
    @Published private(set) var blockedByProvider = false
    /// A refusal or a failure, said at the top of the results.
    @Published var notice: String?
    @Published var middle = Middle.files
    @Published var filter = FilerBenchFilter.all
    @Published var detail = Detail.record
    @Published private(set) var selectedID: Int64?
    @Published var selectedCallID: Int64?
    @Published var foldedFolders: Set<String> = []
    /// The confirm is showing.
    @Published var confirming = false
    @Published var knownModels: [String] = []

    /// What the run on screen did before it stopped, and the run the confirm would carry on, set up as it was.
    @Published private(set) var stopped: FilerStoppedRun?
    @Published private(set) var continuing: (id: Int64, setup: FilerWorkbenchSetup)?

    private let engine: FilerWorkbench
    private let store: FilerStore
    private let prompts: FilerPromptStore
    private let config: () -> FilerConfig
    private let providers: (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>
    private let providerProblem: (FilerWorkbenchSetup) -> String?
    private let picturesPossible: (FilerWorkbenchSetup) -> Bool
    private let saveConfig: (@escaping (inout FilerConfig) -> Void) -> Void
    private let fetchModels: (String) async -> [String]
    private var task: Task<Void, Never>?
    private var stopFlag = FilerBenchStop()
    private var confirmedScope: FilerWorkbenchEstimate.Scope?
    private var refreshWork: Task<Void, Never>?
    private var filesStale = true
    private var pace = FilerWorkbenchEstimate.Pace()
    /// The models the setup last took from its provider, so a change there can be followed.
    private var providerModels: [String: String] = [:]
    private var liveRows: [Int64: Int] = [:]

    private nonisolated static let lastSetupKey = "workbench.setup"

    init(engine: FilerWorkbench, prompts: FilerPromptStore, config: @escaping () -> FilerConfig,
         providers: @escaping (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>,
         providerProblem: @escaping (FilerWorkbenchSetup) -> String?, picturesPossible: @escaping (FilerWorkbenchSetup) -> Bool,
         saveConfig: @escaping (@escaping (inout FilerConfig) -> Void) -> Void, fetchModels: @escaping (String) async -> [String]) {
        self.engine = engine
        store = engine.store
        self.prompts = prompts
        self.config = config
        self.providers = providers
        self.providerProblem = providerProblem
        self.picturesPossible = picturesPossible
        self.saveConfig = saveConfig
        self.fetchModels = fetchModels
        restore()
    }

    var isRunning: Bool { phase != .idle }
    var templates: [FilerTemplate] { config().templates }
    var providerList: [LuskoAIProviderConfig] { config().ai.providers }
    var ruleCount: Int { config().rules.filter(\.on).count }
    var mayUsePictures: Bool { picturesPossible(setup) }
    var placedRows: [FilerBenchRow] { rows.filter(\.isPlaced) }
    var shownRows: [FilerBenchRow] { rows.filter(filter.matches) }
    var selectedRow: FilerBenchRow? { rows.first { $0.id == selectedID } }
    var attentionCount: Int { (run?.notes.attention.count ?? 0) }

    /// The saved text the setup began from, when it still matches: nil means edited.
    var promptIsEdited: Bool {
        guard let n = setup.promptVersion, let saved = promptVersions.first(where: { $0.n == n }) else { return true }
        return saved.organizing != setup.organizing || saved.reading != setup.reading
    }

    /// Prompt versions are read once here and again when the page comes up, because the Prompt page may have added one.
    func reloadVersions() {
        promptVersions = (try? prompts.versions(id: setup.promptID).compactMap { try? prompts.version(id: setup.promptID, $0) }) ?? []
    }

    private func checkBlocked() {
        let problem = providerProblem(setup)
        blockedByProvider = problem != nil
        blocked = problem ?? engine.refusal(setup) ?? listProblem
    }

    // MARK: restoring

    private func restore() {
        var loaded = store.meta(Self.lastSetupKey).flatMap(FilerWorkbenchSetup.from(snapshot:)) ?? FilerWorkbenchSetup()
        if loaded.organizing.isEmpty, let latest = try? prompts.latest(id: loaded.promptID) {
            loaded.organizing = latest.organizing
            loaded.reading = latest.reading
            loaded.promptVersion = latest.n
        }
        if loaded.providerID.isEmpty || !providerList.contains(where: { $0.id == loaded.providerID }) { loaded.providerID = config().ai.textProvider ?? providerList.first?.id ?? "" }
        if loaded.templateID.isEmpty { loaded.templateID = templates.first?.id ?? "" }
        setup = fillingModels(loaded)
        providerModels = providerList.first { $0.id == setup.providerID }?.models ?? [:]
        reloadVersions()
        checkBlocked()
        reloadRuns()
        if let latest = runs.first { show(latest.id) }
        scheduleRefresh()
    }

    func configChanged() {
        if !providerList.contains(where: { $0.id == setup.providerID }) { setup.providerID = config().ai.textProvider ?? providerList.first?.id ?? "" }
        setup = setup.followingModels(from: providerModels, in: config().ai)
        providerModels = providerList.first { $0.id == setup.providerID }?.models ?? [:]
        checkBlocked()
        objectWillChange.send()
    }

    private func fillingModels(_ value: FilerWorkbenchSetup) -> FilerWorkbenchSetup { value.fillingModels(from: config().ai) }

    func chooseProvider(_ id: String) {
        guard id != setup.providerID else { return }
        var next = setup
        next.providerID = id
        next.readModel = ""; next.pictureModel = ""; next.organizeModel = ""
        setup = fillingModels(next)
        providerModels = providerList.first { $0.id == id }?.models ?? [:]
        knownModels = []
    }

    func loadModels() {
        let id = setup.providerID
        Task { [fetchModels] in
            let names = await fetchModels(id)
            self.knownModels = names
        }
    }

    private func setupChanged(from old: FilerWorkbenchSetup) {
        if setup.promptID != old.promptID { reloadVersions() }
        checkBlocked()
        if setup.folder != old.folder || setup.files != old.files { filesStale = true }
        scheduleRefresh()
    }

    // MARK: choosing

    func chooseFolder(_ path: String) {
        var next = setup
        next.folder = path
        next.files = []
        choose(next)
    }

    func chooseFiles(_ paths: [String]) {
        var next = setup
        next.folder = ""
        next.files = paths
        choose(next)
    }

    /// A pick lists its files again, even when it is the folder or the files already chosen: they may have changed on disk since the last listing
    /// (Workbench still said 150 files after 50 were removed, 2026-11-25). The setup's observer lists only when the setup changed, so an unchanged pick
    /// asks for the refresh here.
    private func choose(_ next: FilerWorkbenchSetup) {
        let before = setup
        if next != before { clearShown() }
        filesStale = true
        setup = next
        if next == before { scheduleRefresh() }
    }

    func chooseOutput(_ path: String) { setup.output = path }

    /// Start Over: no source and no output. The prompt stays: it is the person's own.
    func forgetChoices() {
        var next = setup
        next.folder = ""
        next.files = []
        next.output = ""
        setup = next
    }

    func usePrompt(organizing: String, reading: String, version: Int?) {
        var next = setup
        next.organizing = organizing
        next.reading = reading
        next.promptVersion = version
        setup = next
    }

    func chooseVersion(_ n: Int) {
        guard let saved = try? prompts.version(id: setup.promptID, n) else { return }
        usePrompt(organizing: saved.organizing, reading: saved.reading, version: n)
    }

    func applyDepth(_ preset: String) { setup.read = setup.read.applying(preset: preset) }

    func setNumber(_ number: FilerBenchNumber, _ value: Int) {
        var next = setup
        number.apply(value, to: &next)
        setup = next
    }

    func setRules(on: Bool) { setup.ruleIDs = on ? nil : [] }

    /// A moment after the last change: saves the setup, lists the files if they may have changed, and works out the estimate, all off the main thread.
    private func scheduleRefresh() {
        refreshWork?.cancel()
        let current = setup, known = fileList, listAgain = filesStale, pace = self.pace
        let picturesAllowed = setup.sendPictures && picturesPossible(setup)
        let engine = self.engine, store = self.store
        let timeout = config().read.folderTimeout
        refreshWork = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (files: [FilerFileFacts], problem: String?, estimate: FilerWorkbenchEstimate, note: String) in
                store.setMeta(Self.lastSetupKey, current.snapshot)
                let listing = listAgain ? (current.hasSource ? engine.listing(of: current) : FilerFileListing()) : FilerFileListing(files: known)
                let files = listing.files
                let hash = current.readHash(picturesAllowed: picturesAllowed)
                var lengths: [String: Int] = [:]
                for file in files {
                    if let record = store.record(fileKey: file.fileKey, forHash: FilerExtractor.hash(size: file.size, modified: file.modified), readHash: hash) {
                        lengths[file.fileKey] = record.text.count + record.facts.count
                    }
                }
                let estimate = FilerWorkbenchEstimate.make(files: files, setup: current, picturesAllowed: picturesAllowed, pace: pace, hasRecord: { lengths[$0.fileKey] != nil }, recordCharacters: { lengths[$0.fileKey] })
                var note = ""
                if !current.output.isEmpty {
                    if let folders = FilerPlaceTree.folders(in: current.place(), limit: 2_000, stallAfter: timeout)?.count {
                        note = folders == 0 ? LuskoToolWords.text("Empty.") : String(format: LuskoToolWords.text("%@ inside. The model is told their names."), FilerBenchLook.plural(folders, "folder"))
                    } else {
                        note = FilerDiscovery.stallWords(path: current.place().path, seconds: timeout)
                    }
                }
                return (files, listing.problem, estimate, note)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.fileList = result.files
            self.estimate = result.estimate
            self.outputNote = result.note
            if listAgain {
                // A folder that stopped answering is asked again the next time anything changes.
                self.filesStale = result.problem != nil
                self.listProblem = result.problem
                self.checkBlocked()
            }
        }
    }

    // MARK: running

    private var scope: FilerWorkbenchEstimate.Scope {
        FilerWorkbenchEstimate.Scope(paths: fileList.map(\.path), providerID: setup.providerID, picturesAllowed: setup.sendPictures && picturesPossible(setup))
    }

    /// Run: the confirm first when one is owed ("count and provider first"), straight on otherwise.
    func runPressed() {
        guard !isRunning else { return }
        notice = nil
        continuing = nil
        checkBlocked()
        if let blocked { notice = blocked; return }
        if fileList.isEmpty { notice = FilerWorkbenchCopy.noFiles; return }
        if case .failure(let problem) = providers(setup) { notice = problem.words; return }
        if estimate.needsConfirm(scope: scope, confirmed: confirmedScope) { confirming = true } else { start() }
    }

    func confirmRun() {
        confirming = false
        if let continuing { carryOn(continuing.id, setup: continuing.setup); return }
        confirmedScope = scope
        start()
    }

    /// Continue: the run as it was set up, whatever the setup pane says now. Count and provider first, unless nothing is left to read.
    func continuePressed() {
        guard !isRunning, let stopped, let saved = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: stopped.runID) ?? "") else { return }
        notice = nil
        let chosen: FilerWorkbenchProviders
        switch providers(saved) {
        case .success(let found): chosen = found
        case .failure(let why): notice = why.words; return
        }
        let engine = self.engine
        let id = stopped.runID
        Task { [weak self] in
            let estimate = await Task.detached(priority: .userInitiated) { engine.continueEstimate(id, setup: saved, picturesAllowed: chosen.picturesAllowed) }.value
            guard let self else { return }
            self.estimate = estimate
            self.continuing = (id, saved)
            if estimate.toRead > 0 { self.confirming = true } else { self.carryOn(id, setup: saved) }
        }
    }

    private func carryOn(_ id: Int64, setup saved: FilerWorkbenchSetup) {
        continuing = nil
        guard case .success(let chosen) = providers(saved) else { notice = blocked; return }
        let engine = self.engine
        let flag = FilerBenchStop()
        stopFlag = flag
        phase = .listing
        startedAt = Date()
        selectedID = nil
        record = nil
        fileCalls = []
        filter = .all
        middle = .files
        let rules = config().rules
        task = Task { [weak self] in
            let result = await engine.resume(runID: id, setup: saved, providers: chosen, rules: rules, isCancelled: { flag.stopped }, event: { event in
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.receive(event) } }
            })
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.finished(result) } }
        }
    }

    func stop() {
        stopFlag.stop()
        task?.cancel()
    }

    private func start() {
        var current = setup
        // A run of edited text is not that version, whatever it began from.
        if promptIsEdited { current.promptVersion = nil }
        guard case .success(let chosen) = providers(current) else { notice = blocked; return }
        let engine = self.engine
        let flag = FilerBenchStop()
        stopFlag = flag
        phase = .listing
        startedAt = Date()
        selectedID = nil
        record = nil
        fileCalls = []
        filter = .all
        middle = .files
        let rules = config().rules
        let catchAll = config().catchAllKey
        task = Task { [weak self] in
            let listing = await Task.detached(priority: .userInitiated) { engine.listing(of: current, isCancelled: { flag.stopped }) }.value
            if let problem = listing.problem {
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.couldNotList(problem) } }
                return
            }
            // The main queue keeps events in order, which a Task per event would not.
            let result = await engine.run(current, files: listing.files, providers: chosen, rules: rules, catchAll: catchAll, isCancelled: { flag.stopped }, event: { event in
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.receive(event) } }
            })
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.finished(result) } }
        }
    }

    /// A folder stopped answering before the run began. Nothing was sent.
    private func couldNotList(_ problem: String) {
        task = nil
        phase = .idle
        startedAt = nil
        notice = problem
        listProblem = problem
        filesStale = true
        checkBlocked()
    }

    private func receive(_ event: FilerWorkbenchEvent) {
        switch event {
        case .started(_, let files):
            rows = files.map { FilerBenchRow(id: $0.id, fileKey: $0.fileKey, name: $0.name, fromFolder: FilerBenchRow.folder(of: $0.path, root: sourceRoot)) }
            liveRows = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.id, $0.offset) })
            run = nil
            stopped = nil
            compare = nil
            calls = []
            selectedCallID = nil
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

    private var sourceRoot: String? { setup.folder.isEmpty ? nil : FilerDiscovery.realPath(LuskoRulePaths.expand(setup.folder)) }

    private func finished(_ result: FilerWorkbenchResult) {
        task = nil
        phase = .idle
        startedAt = nil
        reloadRuns()
        // A run that ended early says why from what is stored with it, so reopening it says the same.
        if result.state == .failed { FilerService.record("A run failed: \(result.reason)") }
        if result.runID != 0 { show(result.runID, keepingLive: result.state != .done) } else { notice = result.reason }
        filesStale = true
        scheduleRefresh()
    }

    // MARK: runs

    func reloadRuns() { runs = store.planRuns(purpose: FilerWorkbench.purpose, limit: FilerWorkbench.keptRuns) }

    /// Puts a stored run on screen. It makes no request: the rows and calls are read from the library.
    func show(_ id: Int64, keepingLive: Bool = false) {
        guard let info = store.planRun(id: id) else { return }
        let planned = store.planRows(runID: id)
        calls = store.calls(runID: id, texts: false)
        if info.state != "done" { middle = .files; filter = .all }
        pace = FilerWorkbenchEstimate.Pace(calls: calls)
        run = info
        if !planned.isEmpty || !keepingLive {
            let shown = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: id) ?? "") ?? setup
            let root = shown.folder.isEmpty ? nil : FilerDiscovery.realPath(LuskoRulePaths.expand(shown.folder))
            rows = planned.map { FilerBenchRow.make($0, root: root) }
        }
        // The run before it, unless the person picks another for this run on the Compare page.
        setCompare(to: runs.first { $0.id < id && $0.state == "done" }?.id)
        if let selectedID, !rows.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        loadSelection()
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

    func setCompare(to target: Int64?) {
        compareTo = target
        guard let run, run.state == "done", let target, let before = store.planRun(id: target) else {
            compare = nil
            if filter == .changed { filter = .all }
            for index in rows.indices { rows[index].changes = [] }
            return
        }
        let result = FilerRunCompare.make(before: store.planRows(runID: target), after: store.planRows(runID: run.id), beforeRun: before, afterRun: run)
        compare = result
        let byFile = Dictionary(result.items.map { ($0.fileID, $0.changes) }, uniquingKeysWith: { first, _ in first })
        for index in rows.indices { rows[index].changes = byFile[rows[index].id] ?? [] }
    }

    /// Back to what this run was set up with.
    func useSetup(of id: Int64) {
        guard let raw = store.planSnapshot(id: id), let saved = FilerWorkbenchSetup.from(snapshot: raw) else { return }
        setup = fillingModels(saved)
    }

    /// What is on screen belongs to the source it was run on. A new source starts with nothing beside it until Run is pressed (the saved runs stay in the list).
    private func clearShown() {
        guard phase == .idle else { return }
        rows = []
        run = nil
        calls = []
        compare = nil
        compareTo = nil
        selectedID = nil
        record = nil
        fileCalls = []
        confirmedScope = nil
        notice = nil
    }

    func clearRuns() {
        engine.clearRuns()
        rows = []
        run = nil
        calls = []
        compare = nil
        compareTo = nil
        selectedID = nil
        record = nil
        fileCalls = []
        confirmedScope = nil
        notice = nil
        reloadRuns()
        scheduleRefresh()
    }

    // MARK: selection

    func select(_ id: Int64?) {
        selectedID = id
        selectedCallID = nil
        if detail == .cost, id != nil { detail = .record }
        loadSelection()
    }

    func selectNeighbour(_ step: Int) {
        let list = shownRows
        guard !list.isEmpty else { return }
        guard let current = selectedID, let at = list.firstIndex(where: { $0.id == current }) else { select(list[0].id); return }
        select(list[min(max(at + step, 0), list.count - 1)].id)
    }

    private func loadSelection() {
        guard let row = selectedRow, let run else { record = nil; fileCalls = []; return }
        let store = self.store
        let hash = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: run.id) ?? "")
        record = nil
        fileCalls = []
        let selected = row.id
        Task.detached(priority: .userInitiated) { [weak self] in
            let file = store.row(id: selected)
            let forHash = file.map { FilerExtractor.hash(size: $0.size, modified: $0.modified) } ?? ""
            let picturesAllowed = true
            let exact = hash.flatMap { setup in store.record(fileKey: row.fileKey, forHash: forHash, readHash: setup.readHash(picturesAllowed: picturesAllowed)) ?? store.record(fileKey: row.fileKey, forHash: forHash, readHash: setup.readHash(picturesAllowed: false)) }
            let found = exact ?? store.latestRecord(fileKey: row.fileKey)
            let keptCalls = store.calls(fileID: selected)
            await self?.selectionLoaded(id: selected, record: found, calls: keptCalls)
        }
    }

    private func selectionLoaded(id: Int64, record found: FilerRecord?, calls kept: [FilerCallRow]) {
        guard id == selectedID else { return }
        record = found
        // This run's calls, and when its record was reused, the read that made it: the newest one kept.
        let own = kept.filter { $0.runID == run?.id }.sorted { $0.id < $1.id }
        let earlierRead = own.contains { $0.stage == "read" } ? nil : kept.first { $0.stage == "read" }
        fileCalls = own + (earlierRead.map { [$0] } ?? [])
    }

    /// The calls the Request and Reply tabs offer: the file's own when a file is selected, the organize pass otherwise.
    var offeredCalls: [FilerCallRow] {
        if selectedID != nil { return fileCalls }
        return calls.filter { $0.stage != "read" }
    }

    var shownCall: FilerCallRow? {
        if let selectedCallID, let found = calls.first(where: { $0.id == selectedCallID }) ?? fileCalls.first(where: { $0.id == selectedCallID }) { return found }
        return offeredCalls.first { detail == .reply ? $0.stage != "read" || selectedID != nil : true }
    }

    /// One call with its exact texts, read off the main thread.
    func fullCall(_ id: Int64) async -> FilerCallRow? {
        let store = self.store
        return await Task.detached(priority: .userInitiated) { store.call(id: id) }.value
    }

    func picture(_ name: String) -> NSImage? { engine.recorder?.pictureData(name).flatMap(NSImage.init(data:)) }

    func open(call: FilerCallRow) {
        selectedCallID = call.id
        detail = .request
    }

    // MARK: saving

    /// Saves the setup's texts as the next version of the prompt. Returns the version, or the reason.
    @discardableResult
    func savePromptVersion(note: String) -> String? {
        do {
            let made = try prompts.save(id: setup.promptID, organizing: setup.organizing, reading: setup.reading, note: note)
            setup.promptVersion = made.n
            reloadVersions()
            let id = setup.promptID
            saveConfig { config in
                if let index = config.prompts.firstIndex(where: { $0.id == id }) { config.prompts[index].current = made.n }
            }
            return nil
        } catch { return "\(error)" }
    }

    func saveTemplate(name: String, pinVersion: Bool) {
        let current = setup
        var made = current.template(id: FilerTemplate.newID(name: name, existing: templates), name: name)
        if !pinVersion { made.prompt.version = nil }
        saveConfig { $0.templates.append(made) }
        setup.templateID = made.id
    }

    func load(template id: String) {
        guard let template = templates.first(where: { $0.id == id }) else { return }
        let promptID = template.prompt.id
        let version = template.prompt.version.flatMap { try? prompts.version(id: promptID, $0) } ?? (try? prompts.latest(id: promptID)) ?? nil
        setup = fillingModels(setup.loading(template, organizing: version?.organizing ?? setup.organizing, reading: version?.reading ?? setup.reading, version: version?.n))
    }

    /// The mapping text of the run on screen, in the format the apply step will write.
    var mappingText: String? {
        guard let run, run.state == "done" else { return nil }
        let name = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: run.id) ?? "")?.outputName ?? LuskoToolWords.text("Output")
        return FilerMappingText.render(rows: store.planRows(runID: run.id), notes: run.notes, placeNames: ["o1": name])
    }
}

/// Stop, read from the worker's threads.
final class FilerBenchStop: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func stop() { lock.lock(); value = true; lock.unlock() }
}

