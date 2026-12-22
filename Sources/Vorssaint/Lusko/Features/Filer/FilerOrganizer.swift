// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// New arrivals (docs/lusko/WPN-FILER-REBUILD.md §0.9 "New arrivals: the fit pass", Slice M8). TEST-LINKED: Foundation and the AI client.
//
// This replaces Decide. One worker, like the reader: files that arrived in a watched folder (or were dropped on Filer) are deep-read with their folder's template, then fitted
// in ONE request per folder: the arrivals' records, the output place's folders as they are, and the files already filed that are alike. The reply is read by the very code a
// Preview reply is, so every check is the same, and what comes out is a proposal in Inbox.
//
//   * Arrivals wait `fitSettleSeconds` for company, so the photos of a trip go in one request and can start a folder together. A drop, and a file that was already here, do not wait.
//   * A reply can only speak about the files asked about: an id that is not an arrival (a file already filed, a file of another folder) is ignored by `FilerOrganizeParse`.
//   * A provider that is down means wait and say so once. Nothing becomes a proposal without an answer, and nothing is guessed.
//
// THIS FILE HOLDS NO MOVER. It writes proposals. A folder's Auto switch acts on what it reports (`onFit`), in the service, through the gate: a text scan in the tests fails by
// name if this file ever names the mover, the applier or a grant.

import Foundation

/// What one fit pass made, handed to the service so a folder's Auto switch can look at it.
struct FilerFitResult: Sendable {
    var folder: FilerFolder?
    var setup: FilerWorkbenchSetup
    var runID: Int64
    var planHash: String
    /// Whether pictures were allowed to leave for this pass (part of what the hash stands for).
    var picturesAllowed: Bool
    var rows: [FilerPlanRow]
    /// File id to the proposal saved for it.
    var proposals: [Int64: Int64]
    /// File id to its read state, and the files that were already here when the folder was added (not arrivals).
    var readStates: [Int64: String]
    var existing: Set<Int64>
}

final class FilerOrganizer: @unchecked Sendable {
    let store: FilerStore
    private let config: @Sendable () -> FilerConfig
    private let folderPaths: @Sendable () -> [String: String]
    private let setupFor: @Sendable (FilerFolder?) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem>
    private let providersFor: @Sendable (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>
    private let pacing: @Sendable () -> (perHour: Int, local: Bool, pauseOnBattery: Bool)
    private let onBattery: @Sendable () -> Bool
    private let pausedFolders: @Sendable () -> [String]
    private let now: @Sendable () -> Date
    private let retryDelays: [TimeInterval]
    private let renderer: FilerRendering?
    private let vision: LuskoVisionPerforming?
    private let home: String
    private let account: String
    private let tree: (@Sendable (FilerPlace) -> [FilerPlaceFolder]?)?
    private let exists: @Sendable (String) -> Bool
    private let trashSignals: @Sendable (String) -> FilerTrashSignals

    var onStatus: (@Sendable (FilerReadStatus) -> Void)?
    /// Called after proposals were saved, so the Inbox can refresh.
    var onProgress: (@Sendable () -> Void)?
    /// Called with what a fit pass made, for the folder's Auto switch.
    var onFit: (@Sendable (FilerFitResult) -> Void)?

    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var wakeContinuation: AsyncStream<Void>.Continuation?
    private var paused = false
    private var stopped = false
    private var running = false
    /// A wake that was asked for and that no pass has picked up yet.
    private var woken = false
    private var budget = FilerReadBudget(perHour: 500)
    private var failures = 0
    private var retryAt: Date?
    private var wakeTimer: Task<Void, Never>?
    private var lastReason = ""
    private(set) var status = FilerReadStatus.idle
    /// Fit requests made, the files each carried, and the last one (for tests).
    private(set) var chunkLog: [[Int64]] = []

    init(store: FilerStore, config: @escaping @Sendable () -> FilerConfig, folderPaths: @escaping @Sendable () -> [String: String],
         setup: @escaping @Sendable (FilerFolder?) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem>,
         providers: @escaping @Sendable (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>,
         pacing: @escaping @Sendable () -> (perHour: Int, local: Bool, pauseOnBattery: Bool) = { (500, false, true) },
         onBattery: @escaping @Sendable () -> Bool = { false }, pausedFolders: @escaping @Sendable () -> [String] = { [] }, now: @escaping @Sendable () -> Date = { Date() },
         retryDelays: [TimeInterval] = [30, 60, 120, 300], renderer: FilerRendering? = nil, vision: LuskoVisionPerforming? = nil, home: String = NSHomeDirectory(), account: String = NSUserName(),
         tree: (@Sendable (FilerPlace) -> [FilerPlaceFolder]?)? = nil, exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
         trashSignals: @escaping @Sendable (String) -> FilerTrashSignals = { FilerTrashSignalReader.read(path: $0) }) {
        self.store = store
        self.config = config
        self.folderPaths = folderPaths
        self.setupFor = setup
        self.providersFor = providers
        self.pacing = pacing
        self.onBattery = onBattery
        self.pausedFolders = pausedFolders
        self.now = now
        self.retryDelays = retryDelays
        self.renderer = renderer
        self.vision = vision
        self.home = home
        self.account = account
        self.tree = tree
        self.exists = exists
        self.trashSignals = trashSignals
    }

    // MARK: lifecycle

    func start() {
        lock.lock()
        guard task == nil else { lock.unlock(); return }
        stopped = false
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wakeContinuation = continuation
        lock.unlock()
        task = Task.detached { [self] in
            for await _ in stream {
                if isStopped { break }
                await pump()
            }
        }
        kick()
    }

    func stop() {
        lock.lock()
        stopped = true
        woken = false
        wakeTimer?.cancel()
        let continuation = wakeContinuation
        wakeContinuation = nil
        lock.unlock()
        continuation?.finish()
        task?.cancel()
        task = nil
    }

    func kick(resetBackoff: Bool = false) {
        lock.lock()
        if resetBackoff { failures = 0; retryAt = nil }
        let continuation = wakeContinuation
        if continuation != nil { woken = true }
        lock.unlock()
        continuation?.yield()
    }

    func setPaused(_ value: Bool) {
        lock.lock(); paused = value; lock.unlock()
        if value { publish(.paused(left: store.arrivalPendingCount())) } else { kick() }
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    private var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return paused }
    /// A pass is running, or one has been asked for. The worker task may not have been scheduled yet on a busy Mac.
    private var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return running || woken }
    private func setRunning(_ value: Bool) { lock.lock(); running = value; if value { woken = false }; lock.unlock() }

    private func publish(_ next: FilerReadStatus) {
        lock.lock(); status = next; lock.unlock()
        onStatus?(next)
    }

    /// For tests: returns when the worker has nothing left it may do right now.
    func drain(timeout: TimeInterval = 20) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        try? await Task.sleep(for: .milliseconds(30))
        while Date() < end {
            if !isBusy { try? await Task.sleep(for: .milliseconds(30)); if !isBusy { return true } }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    private func scheduleWake(_ seconds: TimeInterval) {
        lock.lock()
        wakeTimer?.cancel()
        wakeTimer = Task.detached { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, seconds)))
            if !Task.isCancelled { self?.kick() }
        }
        lock.unlock()
    }

    // MARK: the loop

    /// One group of arrivals that share a folder (or are drops) and so a template.
    private struct Group {
        var folder: FilerFolder?
        var rows: [FilerFileRow]
        var isDrop: Bool
    }

    private func groups(current: FilerConfig, excluded: [String]) -> [Group] {
        let folders = folderPaths()
        var byFolder: [String: [FilerFileRow]] = [:]
        var order: [String] = []
        var offset = 0
        scan: while true {
            let batch = store.arrivalCandidates(limit: 400, offset: offset)
            if batch.isEmpty { break }
            for row in batch {
                let key = row.origin == "dropped" ? "" : (row.folderID ?? "")
                if let folderID = row.folderID, row.origin != "dropped" {
                    guard let root = folders[folderID], let folder = current.folders.first(where: { $0.id == folderID }) else { continue }
                    if excluded.contains(folderID) { continue }
                    // Decision 36: a template covers every level or the top level only.
                    if let template = FilerTemplatePolicy.template(for: folder, in: current), template.organize.scope == FilerOrganizeSettings.topLevel,
                       (row.path as NSString).deletingLastPathComponent != root { continue }
                }
                if byFolder[key] == nil { order.append(key) }
                byFolder[key, default: []].append(row)
                if byFolder.values.reduce(0, { $0 + $1.count }) >= 400 { break scan }
            }
            offset += 400
            if batch.count < 400 { break }
        }
        return order.compactMap { key in
            guard let rows = byFolder[key] else { return nil }
            return Group(folder: key.isEmpty ? nil : current.folders.first { $0.id == key }, rows: rows, isDrop: key.isEmpty)
        }
    }

    private func pump() async {
        setRunning(true)
        defer { setRunning(false) }
        while !isStopped, !Task.isCancelled {
            let current = config()
            settleUnreadable(current)
            let left = store.arrivalPendingCount()
            if left == 0 { publish(.idle); return }
            if isPaused { publish(.paused(left: left)); return }
            if let at = retryAt, at > now() {
                publish(.waitingForProvider(reason: lastReason, retryAt: at, left: left))
                scheduleWake(at.timeIntervalSince(now()))
                return
            }
            let pace = pacing()
            let onBatteryNow = pace.pauseOnBattery && onBattery()
            var candidates = groups(current: current, excluded: pausedFolders())
            if candidates.isEmpty { publish(.idle); return }
            // A drop is the person waiting: it goes first, and it is not paced.
            candidates.sort { $0.isDrop && !$1.isDrop }
            var ran = false
            var soonest: TimeInterval?
            var blocked: String?
            for group in candidates {
                if onBatteryNow && !group.isDrop { continue }
                let setup: FilerWorkbenchSetup
                switch setupFor(group.folder) {
                case .success(let found): setup = found
                case .failure(let why):
                    blocked = why.words
                    publish(.needsProvider(reason: why.words, left: left))
                    continue
                }
                // Arrivals wait for company; a drop and a file that was already here do not.
                var rows = group.rows
                if !group.isDrop {
                    let fresh = rows.filter { !$0.isExisting }
                    if !fresh.isEmpty, setup.organize.fitSettleSeconds > 0 {
                        let newest = fresh.map(\.added).max() ?? 0, oldest = fresh.map(\.added).min() ?? 0
                        let wait = newest + setup.organize.fitSettleSeconds - now().timeIntervalSince1970
                        let ceiling = oldest + setup.organize.fitSettleSeconds * 5 - now().timeIntervalSince1970
                        if wait > 0, ceiling > 0 { soonest = min(soonest ?? wait, wait); rows = rows.filter { $0.isExisting }; if rows.isEmpty { continue } }
                    }
                    var fresh2 = budget
                    fresh2.perHour = FilerReadBudget.limit(setting: pace.perHour, local: pace.local)
                    budget = fresh2
                    let allowed = budget.allowance(at: now())
                    if allowed == 0 {
                        let until = budget.nextAvailable(at: now()) ?? now().addingTimeInterval(60)
                        publish(.limited(until: until, left: left))
                        scheduleWake(max(1, until.timeIntervalSince(now())))
                        return
                    }
                    rows = Array(rows.prefix(allowed))
                    budget.record(rows.count, at: now())
                }
                publish(.deciding(left: left))
                let stop = await fit(Group(folder: group.folder, rows: rows, isDrop: group.isDrop), setup: setup, current: current)
                onProgress?()
                ran = true
                if stop { return }
                break
            }
            if !ran {
                if let soonest {
                    publish(.deciding(left: left))
                    scheduleWake(soonest + 0.2)
                } else if blocked == nil { publish(onBatteryNow ? .onBattery(left: left) : .idle) }
                return
            }
        }
    }

    /// Files whose reading failed for good need no provider: they get their "Not read" row at once.
    private func settleUnreadable(_ current: FilerConfig) {
        var settled = false
        defer { if settled { onProgress?() } }
        while true {
            let batch = store.arrivalCandidates(limit: 200, unreadable: true)
            if batch.isEmpty { return }
            settled = true
            for row in batch {
                if let input = FilerProposalComposer.notRead(row: row, rulesetHash: "") {
                    _ = try? store.saveProposal(input, now: now().timeIntervalSince1970)
                }
                store.markDecided(fileID: row.id)
            }
        }
    }

    // MARK: one fit pass

    /// Returns true when the loop should stop (the provider is down or unusable).
    private func fit(_ group: Group, setup: FilerWorkbenchSetup, current: FilerConfig) async -> Bool {
        let providers: FilerWorkbenchProviders
        switch providersFor(setup) {
        case .success(let found): providers = found
        case .failure(let why):
            lock.lock(); lastReason = why.words; lock.unlock()
            publish(.needsProvider(reason: why.words, left: store.arrivalPendingCount()))
            return true
        }
        let rows = group.rows
        lock.lock(); chunkLog.append(rows.map(\.id)); lock.unlock()
        let hash = setup.planHash(allRules: current.rules, picturesAllowed: providers.picturesAllowed, home: home, catchAll: current.catchAllKey)
        let runID: Int64
        do {
            runID = try store.createPlanRun(purpose: "arrival", templateID: setup.templateID, promptID: setup.promptID, promptN: setup.promptVersion, planHash: hash, snapshot: setup.snapshot,
                                            fileCount: rows.count, provider: setup.providerID, model: setup.organizeModel, now: now().timeIntervalSince1970)
        } catch { return false }
        let folders = folderPaths()
        let sourceName = group.folder.flatMap { folders[$0.id] }.map { FilerFolderPolicy.displayName(for: $0) } ?? FilerWorkbenchCopy.droppedOnFiler
        let label: @Sendable (FilerFileRow) -> String = { row in
            if let folderID = row.folderID, let root = folders[folderID] { return FilerWorkbench.sourceLabel(path: row.path, root: root, rootName: FilerFolderPolicy.displayName(for: root)) }
            return FilerWorkbenchCopy.droppedOnFiler
        }
        let started = Date()

        // Read each file into a record (a file read the same way before costs nothing).
        // Names and dates only: the arrivals are never opened, so there is no reader and no read request.
        var read = FilerDeepReader.Result()
        if !setup.read.namesOnly {
            let reader = FilerDeepReader(store: store, provider: providers.read, providerID: setup.providerID, model: setup.readModelKey, picturesAllowed: providers.picturesAllowed, picturesNow: providers.picturesNow, settings: setup.read,
                                         readingPrompt: setup.reading, renderer: renderer ?? FilerOCRClient.shared, vision: vision ?? FilerOCRClient.shared, account: account, home: home, now: now, sourceLabel: label)
            publish(.reading(left: rows.count))
            read = await reader.read(rows, runID: runID, isCancelled: { [self] in isStopped })
        }
        if let stoppedWhy = read.stopped {
            store.finishPlanRun(id: runID, state: "failed", notes: FilerPlanNotes(), tree: [], tokensIn: read.tokensIn, tokensOut: read.tokensOut, tokensCached: 0, elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            return providerFailed(stoppedWhy)
        }
        if isStopped { return true }
        publish(.deciding(left: store.arrivalPendingCount()))

        // What the read left unreadable gets its own row; the rest are fitted.
        let current2 = rows.compactMap { store.row(id: $0.id) }
        let readable = setup.read.namesOnly ? current2 : current2.filter { [FilerReadState.content, FilerReadState.listing, FilerReadState.nameOnly].contains($0.readState) }
        // A file the provider did not read stays waiting: it is not fitted, and the retry is scheduled.
        let unfinished = setup.read.namesOnly ? [] : current2.filter { $0.readState == FilerReadState.waiting || $0.readState == FilerReadState.new }
        let readFailure = read.outcomes.compactMap { outcome -> String? in if case .failed(let note) = outcome.kind { return note }; return nil }.first ?? LuskoToolWords.text("the provider did not answer")
        if readable.isEmpty {
            store.finishPlanRun(id: runID, state: unfinished.isEmpty ? "done" : "failed", notes: FilerPlanNotes(), tree: [], tokensIn: read.tokensIn, tokensOut: read.tokensOut, tokensCached: 0,
                                elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            return unfinished.isEmpty ? false : providerFailed(readFailure)
        }
        let filedUnder = setup.allPlaces(home: home).map(\.path)
        let readHash = setup.readHash(picturesAllowed: providers.picturesAllowed)
        let neighbourCount = max(0, setup.organize.neighbours)
        let library = self.store
        let runner = FilerPlanRunner(store: library, provider: providers.organize, providerID: setup.providerID, model: setup.organizeModel, settings: setup.organize, places: setup.allPlaces(home: home),
                                     promptText: setup.organizing, promptID: setup.promptID, promptN: setup.promptVersion, rules: setup.rules(from: current.rules), enabledActions: setup.actions,
                                     readHash: readHash, tree: tree, folderTimeout: current.read.folderTimeout, exists: exists, account: account, home: home, now: now,
                                     namesOnly: setup.read.namesOnly,
                                     fit: { row, record in
                                         let text = row.name + " " + (record?.text.prefix(300).description ?? "")
                                         return library.filedNeighbours(text: text, underPaths: filedUnder, limit: neighbourCount).map { neighbour in
                                             let place = filedUnder.first { neighbour.path.hasPrefix($0 + "/") } ?? ""
                                             return String(neighbour.path.dropFirst(place.count + 1))
                                         }
                                     })
        let result = await runner.run(rows: readable, purpose: "arrival", sourceName: sourceName, outputName: setup.outputName, sourceLabel: label, existingRun: runID, isCancelled: { [self] in isStopped })
        switch result {
        case .planned(let id, let planned, _):
            var proposals: [Int64: Int64] = [:]
            // Trash is judged in Swift, from the person's own setting: a reply can say `no_home` and no more than that.
            let trashSettings = FilerTrashSettings(current.whenNothingFits)
            let trash = trashSettings.on ? FilerTrashContext(settings: trashSettings, now: now(), signals: trashSignals) : nil
            for row in planned {
                guard let fileRow = readable.first(where: { $0.id == row.fileID }) else { continue }
                let input = FilerArrivalProposal.input(row: row, file: fileRow, setup: setup, runID: id, home: home, trash: trash)
                if let proposalID = try? store.saveProposal(input, now: now().timeIntervalSince1970) { proposals[row.fileID] = proposalID }
                store.markDecided(fileID: row.fileID)
            }
            noteSuccess()
            let fitted = FilerFitResult(folder: group.folder, setup: setup, runID: id, planHash: hash, picturesAllowed: providers.picturesAllowed, rows: planned, proposals: proposals,
                                        readStates: Dictionary(readable.map { ($0.id, $0.readState) }, uniquingKeysWith: { first, _ in first }), existing: Set(readable.filter(\.isExisting).map(\.id)))
            onFit?(fitted)
            return unfinished.isEmpty ? false : providerFailed(readFailure)
        case .tooLarge(let estimate, let limit):
            // Nothing fits in the setting, not even the prompt: the files wait, and the status says so.
            let words = String(format: LuskoToolWords.text("the prompt alone is about %@ tokens and the input setting is %@"), "\(estimate)", "\(limit)")
            lock.lock(); lastReason = words; lock.unlock()
            publish(.needsProvider(reason: words, left: store.arrivalPendingCount()))
            return true
        case .failed(let why):
            store.finishPlanRun(id: runID, state: isStopped ? "stopped" : "failed", notes: FilerPlanNotes(), tree: [], tokensIn: 0, tokensOut: 0, tokensCached: 0, elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            return providerFailed(why)
        }
    }

    private func noteSuccess() { lock.lock(); failures = 0; retryAt = nil; lock.unlock() }

    /// The provider did not answer usefully: files wait, ONE status line says why, nothing becomes a proposal. Transient failures set one retry time.
    private func providerFailed(_ why: String) -> Bool {
        lock.lock()
        let index = min(failures, retryDelays.count - 1)
        failures += 1
        let at = now().addingTimeInterval(retryDelays[max(0, index)])
        retryAt = at
        lastReason = why
        lock.unlock()
        publish(.waitingForProvider(reason: why, retryAt: at, left: store.arrivalPendingCount()))
        scheduleWake(at.timeIntervalSince(now()))
        return true
    }
}

/// A row of the fit pass as the proposal Inbox shows. Words and a path to show, never an action.
enum FilerArrivalProposal {
    static func input(row: FilerPlanRow, file: FilerFileRow, setup: FilerWorkbenchSetup, runID: Int64, home: String, trash: FilerTrashContext? = nil) -> FilerProposalInput {
        let forHash = row.forHash.isEmpty ? FilerExtractor.hash(size: file.size, modified: file.modified) : row.forHash
        let said = row.sure.lowercased()
        let certainty: FilerCertainty = ["sure": .sure, "fair": .fair, "unsure": .unsure][said] ?? .proposed
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let actions = (try? encoder.encode(FilerProposalActions(named: row.actions, planned: row.planned))).map { String(decoding: $0, as: UTF8.self) }
        func make(bucket: FilerBucket, why: String, problem: String?) -> FilerProposalInput {
            var input = FilerProposalInput(fileID: row.fileID, bucket: bucket, outcome: row.doing.rawValue, certainty: bucket == .file ? certainty : (bucket == .trash ? .proposed : .unsure), ruleID: row.rules.first, ruleText: nil,
                                           newName: row.name == file.name || row.name.isEmpty ? nil : row.name, destKey: nil, destDir: row.directory, newFolder: row.newFolder, why: why,
                                           rulesetHash: "", forHash: forHash, problem: problem)
            input.destPlace = row.placeKey
            input.destRel = row.folder
            input.op = setup.apply
            input.actions = actions
            input.group = row.group
            input.runID = runID
            return input
        }
        if let problem = row.problem { return make(bucket: .look, why: LuskoToolWords.text("Filer's answer for this file could not be used, so it waits for you."), problem: problem) }
        switch row.doing {
        case .place: return make(bucket: .file, why: row.why.isEmpty ? LuskoToolWords.text("Filer proposed this place.") : row.why, problem: nil)
        case .hold: return make(bucket: .look, why: row.why.isEmpty ? LuskoToolWords.text("Filer left this one for you.") : row.why, problem: nil)
        case .noHome:
            let words = row.why.isEmpty ? LuskoToolWords.text("Filer found no place that fits.") : row.why
            if let trash {
                switch FilerTrashPolicy.verdict(doing: row.doing, said: row.sure, problem: row.problem, readState: file.readState, path: file.path, settings: trash.settings,
                                                signals: trash.signals(file.path), now: trash.now) {
                case .ready(let days):
                    return make(bucket: .trash, why: words + "\n\n" + FilerTrashPolicy.readyWords(days: days), problem: nil)
                case .waits(let days):
                    // Too new: no Inbox row. The daily check lists it once it is old enough.
                    var waiting = make(bucket: .trash, why: words + "\n\nIt has been untouched for \(days) day\(days == 1 ? "" : "s"). Trash waits for \(trash.settings.afterDays).", problem: nil)
                    waiting.waiting = true
                    return waiting
                case .no: break
                }
            }
            return make(bucket: .look, why: words, problem: nil)
        }
    }
}

/// What `proposal.actions` holds: the kinds a reply named and what each made of the row.
struct FilerProposalActions: Codable, Equatable, Sendable {
    var named: [String] = []
    var planned: [FilerPlannedAction] = []

    static func decode(_ text: String) -> FilerProposalActions {
        (try? JSONDecoder().decode(FilerProposalActions.self, from: Data(text.utf8))) ?? FilerProposalActions()
    }
}
