// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer engine, skeleton (docs/lusko/WPN-FILER-REBUILD.md §5.1). Foundation and CoreServices only, so it is TEST-LINKED and the tests
// run it against real folders, real FSEvents and a real database. In this slice it does ONE thing: keep `FilerStore`'s file list true to
// the watched folders. It reads no content, calls no provider and moves nothing. Describe, Decide and Move arrive in later slices and
// hang off this same queue.
//
//   * One serial queue owns all state. A scan runs on its own utility queue so events stay responsive during a 50,000-file first scan.
//   * Event driven: no timer, no polling. An idle engine is a set of FSEvents streams and nothing else.
//   * On every start each folder gets a FULL scan (`reconcile`), because the journal replay (`sinceWhen`) is only an optimisation: it can
//     be purged or refused. The scan is what finds a file made while Lusko was quit; the replay just finds it sooner.
//   * A folder's rows are forgotten only by a COMPLETE scan (`FilerStore.endScan`). A scan that stopped early, met an unreadable folder
//     or could not see its root drops nothing.

import Foundation

struct FilerFolderStatus: Equatable, Identifiable, Sendable {
    var id: String
    var path: String
    /// A stream is running for it.
    var watching = false
    var paused = false
    var scanning = false
    /// Files scanned so far in the scan that is running.
    var scanned = 0
    var files = 0
    /// Seconds the last finished scan took, and whether it saw the whole folder.
    var lastScanSeconds: Double?
    var lastScanComplete: Bool?
    /// Why it is not being watched or its last scan was not complete, in words for the Watched page.
    var problem: String?
    /// When Filer first saw the newest file in it.
    var latestAdded: Date?
}

struct FilerSnapshot: Equatable, Sendable {
    var folders: [FilerFolderStatus] = []
    var paused = false
    var totalFiles = 0
    /// The library could not be opened or is full.
    var libraryProblem: String?
}

final class FilerEngine: @unchecked Sendable {
    private final class ScanToken: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        func cancel() { lock.lock(); flag = true; lock.unlock() }
    }

    private final class Runtime {
        var folder: FilerFolder
        var root: String
        var watcher: LuskoRuleFolderWatcher?
        var status: FilerFolderStatus
        var token: ScanToken?
        var pending: [LuskoRuleFolderEvent] = []
        var flush: DispatchWorkItem?
        var rescanAfterScan = false
        init(folder: FilerFolder, root: String) {
            self.folder = folder
            self.root = root
            status = FilerFolderStatus(id: folder.id, path: folder.path)
        }
    }

    let store: FilerStore
    /// A test seam: with it off a start does not scan, so a test can show what the journal replay alone finds. Nothing in the app sets it.
    var reconcileOnStart = true
    var onSnapshot: (@Sendable (FilerSnapshot) -> Void)?
    /// Called after files were added or changed (a scan finished, events were applied): the reader looks for work.
    var onChange: (@Sendable () -> Void)?
    /// A test seam: runs on a scan's own thread before it looks at the folder, so a test can make one stop answering. Nothing in the app sets it.
    var scanGate: (@Sendable (String) -> Void)?

    private let queue = DispatchQueue(label: "cloud.noet.lusko.filer.engine", qos: .utility)
    private let scanQueue = DispatchQueue(label: "cloud.noet.lusko.filer.scan", qos: .utility)
    private let latency: TimeInterval
    private let eventDebounce: TimeInterval
    private let home: String
    private let appSupport: String?
    private var runtimes: [String: Runtime] = [:]
    private var config = FilerConfig()
    private var masterEnabled = true
    private var paused = false
    private var started = false
    private var lastSnapshotAt = Date.distantPast
    private var snapshotScheduled = false

    init(store: FilerStore, latency: TimeInterval = 0.5, eventDebounce: TimeInterval = 0.2, home: String = NSHomeDirectory(), appSupport: String? = nil) {
        self.store = store
        self.latency = latency
        self.eventDebounce = eventDebounce
        self.home = home
        self.appSupport = appSupport
        paused = store.meta("paused") == "1"
    }

    // MARK: commands

    /// Applies the configuration: starts what should run, stops what should not, scans what is new. `masterEnabled` is the Rules master
    /// switch. Safe to call again on every config change.
    func apply(_ config: FilerConfig, masterEnabled: Bool = true) {
        queue.async { [self] in
            self.config = config
            self.masterEnabled = masterEnabled
            reconcileRuntimes()
        }
    }

    /// Pauses or resumes every folder. Remembered across launches.
    func setPaused(_ value: Bool) {
        queue.async { [self] in
            paused = value
            store.setMeta("paused", value ? "1" : nil)
            reconcileRuntimes()
        }
    }

    /// Scans one folder now.
    func rescan(folderID: String) {
        queue.async { [self] in
            guard let runtime = runtimes[folderID], runtime.watcher != nil else { return }
            scheduleScan(runtime)
        }
    }

    func stop() {
        queue.sync { [self] in
            for runtime in runtimes.values { halt(runtime, remember: true) }
            runtimes.removeAll()
            started = false
        }
        scanQueue.sync {}
    }

    /// For tests: returns once everything queued so far, including scans, has finished.
    func drain() {
        for _ in 0..<3 {
            queue.sync {}
            scanQueue.sync {}
        }
        queue.sync {}
    }

    var snapshot: FilerSnapshot { queue.sync { makeSnapshot() } }

    // MARK: runtimes (queue only)

    private func resolvedRoot(_ path: String) -> String {
        FilerDiscovery.realPath(LuskoRulePaths.expand(path, home: home))
    }

    private func reconcileRuntimes() {
        let wanted = Dictionary(config.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A folder that left the config stops being watched and leaves Library (its files on disk are untouched). This also covers a
        // folder removed from config.json while Lusko was quit: its rows are still in the database.
        for id in Set(runtimes.keys).union(store.folderIDs()) where wanted[id] == nil {
            if let runtime = runtimes[id] { halt(runtime, remember: false) }
            runtimes[id] = nil
            _ = try? store.removeFolder(id)
            store.setMeta("fsevents.\(id)", nil)
            store.setMeta("fsroot.\(id)", nil)
        }
        for folder in config.folders where wanted[folder.id] == folder {
            let runtime = runtimes[folder.id] ?? Runtime(folder: folder, root: resolvedRoot(folder.path))
            let pathChanged = runtime.folder.path != folder.path
            runtime.folder = folder
            runtime.status.path = folder.path
            if pathChanged { halt(runtime, remember: false); runtime.root = resolvedRoot(folder.path); _ = try? store.removeFolder(folder.id) }
            runtimes[folder.id] = runtime
            let shouldRun = masterEnabled && !paused && !folder.paused
            runtime.status.paused = !shouldRun && (paused || folder.paused)
            if shouldRun {
                if runtime.watcher == nil { begin(runtime) }
            } else if runtime.watcher != nil || runtime.status.scanning {
                halt(runtime, remember: true)
            }
        }
        started = true
        publish(force: true)
    }

    /// Starts the stream (replaying from the saved id when it is still this folder) and a full scan.
    private func begin(_ runtime: Runtime) {
        if let why = FilerFolderPolicy.refusal(path: runtime.folder.path, home: home, appSupport: appSupport) {
            runtime.status.problem = String(format: LuskoToolWords.text("Filer will not watch this folder: %@."), "\(why)")
            runtime.status.watching = false
            return
        }
        let id = runtime.folder.id
        var since: UInt64?
        if store.meta("fsroot.\(id)") == runtime.root, let saved = store.meta("fsevents.\(id)").flatMap(UInt64.init) { since = saved }
        let watcher = LuskoRuleFolderWatcher(path: runtime.root, queue: queue, latency: latency, sinceWhen: since,
                                             onEvents: { [weak self, weak runtime] events in
            guard let self, let runtime else { return }
            self.receive(events, for: runtime)
        })
        guard watcher.start() else {
            runtime.status.problem = LuskoToolWords.text("macOS would not let Lusko watch this folder. Check Files and Folders in System Settings.")
            return
        }
        store.setMeta("fsroot.\(id)", runtime.root)
        runtime.watcher = watcher
        runtime.status.watching = true
        runtime.status.problem = nil
        // The launch reconcile: a file made while Lusko was quit is found by this scan whatever the journal replay did.
        if reconcileOnStart { scheduleScan(runtime) }
    }

    /// Stops the stream and any scan. `remember` saves the newest event id so the next start replays from it.
    private func halt(_ runtime: Runtime, remember: Bool) {
        runtime.token?.cancel()
        runtime.token = nil
        runtime.flush?.cancel()
        runtime.flush = nil
        runtime.pending = []
        if let watcher = runtime.watcher {
            let latest = watcher.latestEventID
            watcher.stop()
            if remember, latest > 0 { store.setMeta("fsevents.\(runtime.folder.id)", String(latest)) }
        }
        runtime.watcher = nil
        runtime.status.watching = false
        runtime.status.scanning = false
        runtime.status.scanned = 0
    }

    // MARK: scans

    private func scheduleScan(_ runtime: Runtime) {
        if runtime.status.scanning {
            runtime.rescanAfterScan = true
            return
        }
        let token = ScanToken()
        runtime.token = token
        runtime.status.scanning = true
        runtime.status.scanned = 0
        publish(force: true)
        let root = runtime.root
        let id = runtime.folder.id
        let stallAfter = config.read.folderTimeout
        var gate: (@Sendable () -> Void)?
        if let seam = scanGate { gate = { @Sendable in seam(root) } }
        scanQueue.async { [self, gate] in
            let started = Date()
            // The first scan of a folder lists its existing files: Library backlog. Files a LATER scan finds are arrivals (a file made while
            // Lusko was quit): they want a decision.
            let arrival = store.count(folderID: id) > 0
            let generation = store.beginScan()
            var scanned = 0
            var failure: String?
            var result = FilerDiscovery.scan(root: root, stallAfter: stallAfter, gate: gate, cancelled: { token.cancelled }) { batch in
                try store.upsert(batch, folderID: id, arrival: arrival, generation: generation)
                scanned += batch.count
                queue.async { [weak self] in
                    guard let runtime = self?.runtimes[id], runtime.token === token else { return }
                    runtime.status.scanned = scanned
                    self?.publish(force: false)
                }
            }
            if !result.complete, result.reason == nil { result.reason = failure }
            // ONLY a complete scan may forget files. An incomplete one drops nothing.
            do { try store.endScan(folderID: id, generation: generation, complete: result.complete) } catch { failure = "\(error)"; result.complete = false }
            let seconds = Date().timeIntervalSince(started)
            queue.async { [self] in
                guard let runtime = runtimes[id], runtime.token === token else { return }
                runtime.token = nil
                runtime.status.scanning = false
                runtime.status.scanned = 0
                runtime.status.lastScanSeconds = seconds
                runtime.status.lastScanComplete = result.complete
                if result.stalled {
                    runtime.status.problem = String(format: LuskoToolWords.text("%@ Nothing was removed from Library."), "\(result.reason ?? "")")
                } else {
                    runtime.status.problem = result.complete ? nil : (failure ?? result.reason).map { String(format: LuskoToolWords.text("The last look was not complete: %@. Nothing was removed from Library."), "\($0)") }
                }
                if let latest = runtime.watcher?.latestEventID, latest > 0 { store.setMeta("fsevents.\(id)", String(latest)) }
                if runtime.rescanAfterScan, runtime.watcher != nil { runtime.rescanAfterScan = false; scheduleScan(runtime) }
                publish(force: true)
                onChange?()
            }
        }
    }

    // MARK: events (queue)

    private func receive(_ events: [LuskoRuleFolderEvent], for runtime: Runtime) {
        runtime.pending.append(contentsOf: events.filter { !$0.isHistoryDone })
        guard runtime.flush == nil else { return }
        let work = DispatchWorkItem { [weak self, weak runtime] in
            guard let self, let runtime else { return }
            runtime.flush = nil
            self.process(runtime)
        }
        runtime.flush = work
        queue.asyncAfter(deadline: .now() + eventDebounce, execute: work)
    }

    private func process(_ runtime: Runtime) {
        let events = runtime.pending
        runtime.pending = []
        guard !events.isEmpty, runtime.watcher != nil else { return }
        if events.contains(where: \.mustRescan) {
            scheduleScan(runtime)
            return
        }
        let id = runtime.folder.id
        let generation = store.currentGeneration
        var seen = Set<String>()
        for event in events where seen.insert(event.path).inserted {
            guard event.path.hasPrefix(runtime.root + "/") else { continue }
            if let facts = FilerDiscovery.facts(forPath: event.path, inside: runtime.root) {
                _ = try? store.upsert([facts], folderID: id, arrival: true, generation: generation)
            } else if !FilerDiscovery.exists(event.path) {
                _ = try? store.remove(path: event.path, includingChildren: true)
            } else if FilerDiscovery.isDirectory(event.path) {
                // A folder appeared or was renamed into place: list what is inside it. (It cannot drop anything: that is a scan's job.)
                _ = FilerDiscovery.scan(root: event.path, stallAfter: config.read.folderTimeout) { batch in _ = try store.upsert(batch, folderID: id, arrival: true, generation: generation) }
            }
        }
        if let latest = runtime.watcher?.latestEventID, latest > 0 { store.setMeta("fsevents.\(id)", String(latest)) }
        publish(force: false)
        onChange?()
    }

    // MARK: snapshots

    private func makeSnapshot() -> FilerSnapshot {
        var snapshot = FilerSnapshot(paused: paused)
        for folder in config.folders {
            guard let runtime = runtimes[folder.id] else {
                snapshot.folders.append(FilerFolderStatus(id: folder.id, path: folder.path, paused: paused || folder.paused, files: store.count(folderID: folder.id)))
                continue
            }
            var status = runtime.status
            status.files = store.count(folderID: folder.id)
            status.latestAdded = store.latestAdded(folderID: folder.id).map { Date(timeIntervalSince1970: $0) }
            snapshot.folders.append(status)
        }
        snapshot.totalFiles = store.count()
        return snapshot
    }

    /// Hands the service a snapshot, at most four a second unless `force` (a scan starting or finishing is always reported).
    private func publish(force: Bool) {
        guard onSnapshot != nil else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastSnapshotAt) < 0.25 {
            guard !snapshotScheduled else { return }
            snapshotScheduled = true
            queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                self.snapshotScheduled = false
                self.publish(force: true)
            }
            return
        }
        lastSnapshotAt = now
        onSnapshot?(makeSnapshot())
    }
}
