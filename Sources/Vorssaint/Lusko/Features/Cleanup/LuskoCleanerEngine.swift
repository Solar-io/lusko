// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the engine behind the store: one state per job, one path in one job, one cleanup at a time, and only the ids a
// review showed. The rules are read again before anything is removed. TEST-LINKED: what the Mac does is handed in.

import Darwin
import Combine
import Foundation

/// One of the Cleaner's own finds (caches, logs, leftovers, the Trash, backups, screenshots).
struct LuskoCleanerFound: Sendable {
    var path: String
    var category: CleanerSupport.Category
    var bytes: Int64
    /// The owner's bundle identifier for a leftover, the device and date for a backup.
    var detail: String
    var recommended: Bool
    /// The app's real name where there is one.
    var title: String
    var date: Date?
}

/// Finds and removes the Cleaner's own items. The app's is a `JunkCleaner` of the store's own.
@MainActor protocol LuskoCleanerOwnItems: AnyObject {
    /// Everything it finds, and how many finds the rules hid in each category.
    func scan(_ done: @escaping @MainActor ([LuskoCleanerFound], [CleanerSupport.Category: Int]) -> Void)
    func stop()
    /// Moves (or, for the Trash, empties) exactly these, asking the rules again before each, and says which are gone.
    func clean(_ items: [LuskoCleanerFound], record: LuskoCleanupRecord,
               done: @escaping @MainActor (LuskoCleanupCleanerNote, Set<String>) -> Void)
}

/// Where work runs. Tests run it all in place.
struct LuskoCleanerRunner: Sendable {
    var background: @Sendable (@escaping @Sendable () -> Void) -> Void
    var main: @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void

    static let live = LuskoCleanerRunner(
        background: { work in
            // A thread of its own: scanning threads are left unable to download cloud files.
            let thread = Thread { autoreleasepool { work() } }
            thread.qualityOfService = .userInitiated
            thread.start()
        },
        main: { work in DispatchQueue.main.async { MainActor.assumeIsolated(work) } })

    static let inline = LuskoCleanerRunner(background: { $0() }, main: { work in MainActor.assumeIsolated(work) })
}

/// What Finder said when asked to empty the Trash. Refused: Lusko may not control Finder.
enum LuskoCleanerTrashAnswer: Sendable { case emptied, refused, failed }

struct LuskoCleanerEnvironment {
    /// Blocking. Asks Finder, which needs no Full Disk Access. The app sets it.
    var emptyTrash: @Sendable () -> LuskoCleanerTrashAnswer = { .failed }
    var home = NSHomeDirectory()
    var appSupport = LuskoConfigPaths.containerURL.path
    /// Nil when what is saved cannot be read.
    var loadRules: @Sendable () -> LuskoCleanerRules? = { LuskoCleanerRules.load() }
    var saveRules: @Sendable (LuskoCleanerRules) -> Void = {
        UserDefaults.standard.set($0.saved, forKey: DefaultsKey.cleanerRules)
    }
    var junk: any LuskoCleanerOwnItems
    var journal = LuskoCleanerJournal.standard
    var sources: [any LuskoCleanerSource] = []
    var finders: [any LuskoCleanerFileFinder] = []
    var runner = LuskoCleanerRunner.live
    var mover: any FilerMoving = FilerMover()
    var language: AppLanguage = .enUS
    var tune: @Sendable (inout LuskoCleanupScan) -> Void = { _ in }
    var disk: @Sendable (String) -> (total: Int64, free: Int64)? = { LuskoCleanerEnvironment.volumeSpace($0) }
    var volumes = "/Volumes"

    static func volumeSpace(_ path: String) -> (total: Int64, free: Int64)? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey]
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        // What Finder calls available; some disks only answer the plain figure.
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
        return (Int64(total), free)
    }
}

@MainActor final class LuskoCleanerEngine {
    /// Which job claims a path first, so a total never counts it twice.
    static let order: [LuskoCleanerJob] = [.leftovers, .junk, .trash, .backups, .screenshots, .projects, .installers,
                                           .duplicates, .photos, .large, .docker, .browsers]
    static let junkJobs: Set<LuskoCleanerJob> = [.junk, .trash, .screenshots, .backups, .leftovers]
    static let fileJobs: Set<LuskoCleanerJob> = [.large, .duplicates, .photos, .installers]

    private let env: LuskoCleanerEnvironment
    private let words: LuskoCleanerEngineStrings
    private let cleanup: LuskoCleanupStrings
    var changed: () -> Void = {}
    private var recorded: AnyCancellable?

    /// Each job's state without its rows, and the rows before jobs claim paths from one another.
    private var states: [LuskoCleanerJob: LuskoCleanerJobState] = [:]
    private var raw: [LuskoCleanerJob: [LuskoCleanerItem]] = [:]
    private(set) var disk: (total: Int64, free: Int64)?
    private(set) var passes: [LuskoCleanerPass] = []
    private(set) var undoResult: LuskoCleanupUndoResult?
    private(set) var rules: LuskoCleanerRules

    private var tokens: [LuskoCleanerJob: UUID] = [:]
    private var cancels: [UUID: (jobs: Set<LuskoCleanerJob>, cancel: LuskoDUCancel)] = [:]
    private var junkFound: [String: LuskoCleanerFound] = [:]
    /// Rows that can never be ticked: copies that share their space.
    private var never: Set<String> = []
    /// What each duplicate group hashed to.
    private var hashes: [String: String] = [:]
    private var removed: [UUID: [LuskoCleanerItem]] = [:]
    private var busy = false

    init(_ env: LuskoCleanerEnvironment) {
        self.env = env
        words = .localized(env.language)
        cleanup = .localized(env.language)
        rules = env.loadRules() ?? LuskoCleanerRules()
        for job in LuskoCleanerJob.allCases {
            states[job] = LuskoCleanerJobState()
            raw[job] = []
        }
        env.journal.importLegacy()
        passes = env.journal.passes()
        disk = env.disk(env.home)
        recorded = NotificationCenter.default.publisher(for: LuskoCleanerJournal.changed).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.passes = self.env.journal.passes()
                self.disk = self.env.disk(self.env.home)
                self.changed()
            }
        }
    }

    // MARK: What the screens see

    var jobs: [LuskoCleanerJob: LuskoCleanerJobState] {
        var out = states
        for (job, items) in visible() { out[job]?.items = items }
        return out
    }

    private static func isGrouped(_ job: LuskoCleanerJob) -> Bool { job == .duplicates || job == .photos }

    private func visible() -> [LuskoCleanerJob: [LuskoCleanerItem]] {
        var out: [LuskoCleanerJob: [LuskoCleanerItem]] = [:]
        var claimed: Set<String> = []
        for job in Self.order {
            var items = (raw[job] ?? []).filter { item in
                var path = item.path ?? ""
                while path.count > 1 {
                    if claimed.contains(path) { return false }
                    path = (path as NSString).deletingLastPathComponent
                }
                return true
            }
            if Self.isGrouped(job) {
                let counts = Dictionary(grouping: items, by: \.section).mapValues(\.count)
                items.removeAll { counts[$0.section] == 1 }
                let unticked = Dictionary(grouping: items.filter { !$0.ticked }, by: \.section).mapValues(\.count)
                for index in items.indices {
                    items[index].canTick = !never.contains(items[index].id)
                        && (items[index].ticked || unticked[items[index].section] != 1)
                }
            }
            claimed.formUnion(items.compactMap(\.path))
            out[job] = items
        }
        return out
    }

    // MARK: Scan

    private func ruleSet() -> LuskoCleanerRuleSet? {
        env.loadRules().map { LuskoCleanerRuleSet($0, home: env.home) }
    }

    func scan(_ wanted: Set<LuskoCleanerJob>) {
        undoResult = nil
        var wanted = wanted.filter { job in
            if case .cleaning = states[job]?.phase { return false }
            return true
        }
        guard !wanted.isEmpty else { return }
        guard let ruled = ruleSet() else {
            for job in wanted {
                states[job] = LuskoCleanerJobState(phase: .unavailable(words.unreadable))
                raw[job] = []
                tokens[job] = nil
            }
            changed()
            return
        }
        rules = ruled.rules
        let sourced = Set(env.sources.map(\.job))
        let found = Set(env.finders.map(\.job))
        // A job nothing here can look for keeps its state.
        wanted = wanted.filter { job in
            Self.junkJobs.contains(job) || sourced.contains(job) || (job != .installers && Self.fileJobs.contains(job))
                || found.contains(job)
        }
        for (id, running) in cancels where running.jobs.isSubset(of: wanted) {
            running.cancel.cancel()
            cancels[id] = nil
        }
        let token = UUID()
        for job in wanted {
            tokens[job] = token
            states[job] = LuskoCleanerJobState(phase: .scanning)
            raw[job] = []
        }
        changed()
        let junk = wanted.intersection(Self.junkJobs)
        if !junk.isEmpty { scanJunk(token: token) }
        for source in env.sources where wanted.contains(source.job) { scan(source, rules: ruled.rules, token: token) }
        let files = wanted.intersection(Self.fileJobs).subtracting(sourced)
        if !files.isEmpty { scanFiles(files, rules: ruled, token: token) }
    }

    private func current(_ job: LuskoCleanerJob, _ token: UUID) -> Bool { tokens[job] == token }

    private static func job(of category: CleanerSupport.Category) -> LuskoCleanerJob {
        switch category {
        case .leftovers: return .leftovers
        case .loginItems, .caches, .logs, .developer: return .junk
        case .trash: return .trash
        case .deviceBackups: return .backups
        case .screenshots: return .screenshots
        }
    }

    /// One junk scan answers every job waiting on it, so a second request does not lose the first.
    private var junkScanning = false

    private func scanJunk(token: UUID) {
        guard !junkScanning else { return }
        junkScanning = true
        env.junk.scan { [weak self] found, hidden in self?.junkFinished(found, hidden: hidden) }
    }

    private func junkFinished(_ found: [LuskoCleanerFound], hidden: [CleanerSupport.Category: Int]) {
        junkScanning = false
        for item in found { junkFound[item.path] = item }
        for job in Self.junkJobs where tokens[job] != nil && states[job]?.phase == .scanning {
            raw[job] = found.filter { Self.job(of: $0.category) == job }.map { item(of: $0) }
            states[job]?.skippedByRules = hidden.reduce(0) { $0 + (Self.job(of: $1.key) == job ? $1.value : 0) }
            states[job]?.phase = raw[job]?.isEmpty == true && isRefused(job) ? .needsAccess : .ready
        }
        changed()
    }

    /// macOS does not let the app list the folder this job is in.
    private func isRefused(_ job: LuskoCleanerJob) -> Bool {
        let folder: String
        switch job {
        case .trash: folder = env.home + "/.Trash"
        case .backups: folder = env.home + "/Library/Application Support/MobileSync/Backup"
        default: return false
        }
        let descriptor = opendir(folder)
        if let descriptor {
            closedir(descriptor)
            return false
        }
        return errno == EPERM || errno == EACCES
    }

    private func item(of found: LuskoCleanerFound) -> LuskoCleanerItem {
        let job = Self.job(of: found.category)
        let section: String
        switch found.category {
        case .leftovers: section = found.detail
        case .loginItems: section = "loginItems"
        case .caches: section = found.recommended ? "safeCaches" : "otherCaches"
        case .logs: section = "logs"
        case .developer: section = "developer"
        case .screenshots: section = found.date.map(Self.month) ?? ""
        case .trash, .deviceBackups: section = ""
        }
        return LuskoCleanerItem(id: found.path, job: job, section: section, title: found.title,
                                detail: found.category == .deviceBackups ? found.detail : folderWords(found.path),
                                path: found.path, identity: LuskoCleanupStat.read(found.path)?.identity, bytes: found.bytes,
                                date: found.date, ticked: found.recommended && job == .junk, permanent: job == .trash)
    }

    private static func month(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    private func folderWords(_ path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let home = FilerDiscovery.realPath(env.home)
        if folder == home { return "~" }
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }

    private func scan(_ source: any LuskoCleanerSource, rules: LuskoCleanerRules, token: UUID) {
        let job = source.job
        let cancel = LuskoDUCancel()
        cancels[UUID()] = ([job], cancel)
        let runner = env.runner
        let ruled = job == .docker ? nil : LuskoCleanerRuleSet(rules, home: env.home)
        runner.background { [weak self] in
            let phase = source.scan(rules: rules, cancel: cancel) { listed in
                let items = listed.filter { item in item.path.map { ruled?.keeps($0) != true } ?? true }
                let hidden = listed.count - items.count
                runner.main {
                    guard let self, self.current(job, token) else { return }
                    self.states[job]?.skippedByRules += hidden
                    let known = Set((self.raw[job] ?? []).map(\.id))
                    // Nothing from a finder starts ticked.
                    self.raw[job, default: []] += items.filter { !known.contains($0.id) && $0.job == job }.map {
                        var item = $0
                        item.ticked = false
                        return item
                    }
                    self.changed()
                }
            }
            runner.main {
                guard let self, self.current(job, token) else { return }
                self.states[job]?.phase = phase == .scanning ? .ready : phase
                self.changed()
            }
        }
    }

    /// What the rules hid, by the job that would have listed it.
    private struct Hidden: Sendable {
        var counts: [LuskoCleanerJob: Int] = [:]

        init(_ walk: LuskoCleanupWalkResult, scan: LuskoCleanupScan) {
            for job in LuskoCleanerEngine.fileJobs { counts[job] = walk.hiddenFolders }
            for file in walk.hidden {
                let size = file.stat.allocated
                if size >= scan.large.huge || size >= scan.large.large
                    && scan.large.qualifies(bytes: size, days: FilerTrashAge.days(scan.large.signals(file.path), now: scan.large.now)) {
                    counts[.large, default: 0] += 1
                }
                if file.stat.size >= scan.duplicates.minimum { counts[.duplicates, default: 0] += 1 }
                if LuskoSimilarPhotos.mayBePhoto(file.path) { counts[.photos, default: 0] += 1 }
                if scan.finders.contains(where: { $0.item(for: file) != nil }) { counts[.installers, default: 0] += 1 }
            }
        }
    }

    private func scanFiles(_ wanted: Set<LuskoCleanerJob>, rules: LuskoCleanerRuleSet, token: UUID) {
        let cancel = LuskoDUCancel()
        cancels[UUID()] = (wanted, cancel)
        let home = env.home
        var scan = LuskoCleanupScan(home: home, gate: LuskoCleanupGate(home: home, appSupport: env.appSupport, rules: rules))
        scan.finders = env.finders.filter { wanted.contains($0.job) }
        scan.comparesFiles = wanted.contains(.duplicates)
        scan.comparesPhotos = wanted.contains(.photos)
        env.tune(&scan)
        let runner = env.runner
        let prepared = scan
        runner.background { [weak self] in
            prepared.run(cancel: cancel) { event in
                var hidden: Hidden?
                var dates: [String: Date] = [:]
                if case .walked(_, let walk) = event { hidden = Hidden(walk, scan: prepared) }
                if case .similar(let groups) = event {
                    for row in groups.flatMap(\.rows) { dates[row.path] = prepared.similar.info(row.path)?.captured }
                }
                let counts = hidden, captured = dates
                runner.main { self?.receive(event, wanted: wanted, token: token, hidden: counts, captured: captured) }
            }
            runner.main {
                guard let self else { return }
                for job in wanted where self.current(job, token) {
                    self.states[job]?.phase = .ready
                    self.states[job]?.progress = nil
                }
                self.changed()
            }
        }
    }

    private func receive(_ event: LuskoCleanupScanEvent, wanted: Set<LuskoCleanerJob>, token: UUID, hidden: Hidden?,
                         captured: [String: Date]) {
        let live = wanted.filter { current($0, token) }
        guard !live.isEmpty else { return }
        switch event {
        case let .walking(rows, checked):
            if live.contains(.large) {
                addLarge(rows)
                states[.large]?.progress = .init(done: checked)
            }
        case let .walked(rows, walk):
            if live.contains(.large) { addLarge(rows) }
            var notes: [String] = []
            if walk.stopped { notes.append(cleanup.stopped) }
            if !walk.denied.isEmpty { notes.append(String(format: cleanup.deniedFormat, walk.denied.joined(separator: ", "))) }
            if !walk.stalled.isEmpty { notes.append(String(format: cleanup.stalledFormat, walk.stalled.joined(separator: ", "))) }
            for job in live {
                states[job]?.notes = notes
                states[job]?.skippedByRules = hidden?.counts[job] ?? 0
            }
            if live.contains(.large) {
                states[.large]?.phase = .ready
                states[.large]?.progress = nil
            }
        case let .offered(items):
            for item in items where live.contains(item.job) {
                var item = item
                item.ticked = false
                raw[item.job, default: []].append(item)
            }
        case let .comparingFiles(done, total):
            if live.contains(.duplicates) { states[.duplicates]?.progress = .init(done: done, of: total) }
        case let .duplicates(groups):
            if live.contains(.duplicates) { add(groups, to: .duplicates, captured: captured) }
        case let .comparingPhotos(done, total):
            if live.contains(.photos) { states[.photos]?.progress = .init(done: done, of: total) }
        case let .similar(groups):
            if live.contains(.photos) { add(groups, to: .photos, captured: captured) }
        case .incomplete:
            for job in live { states[job]?.notes.append(cleanup.incomplete) }
        }
        changed()
    }

    private func item(of row: LuskoCleanupRow, job: LuskoCleanerJob, section: String, date: Date?,
                      keep: Bool = false) -> LuskoCleanerItem {
        var marks: Set<LuskoCleanerItem.Mark> = row.synced ? [.synced] : []
        if keep { marks.insert(.suggestedKeep) }
        return LuskoCleanerItem(id: row.path, job: job, section: section, title: row.name, detail: folderWords(row.path),
                                path: row.path, identity: row.identity, bytes: row.bytes, date: date, marks: marks,
                                canTick: row.offered)
    }

    private func addLarge(_ rows: [LuskoCleanupRow]) {
        let known = Set((raw[.large] ?? []).map(\.id))
        let added = rows.filter { !known.contains($0.path) }.map { row in
            item(of: row, job: .large, section: "", date: row.days.map { Date(timeIntervalSinceNow: Double(-$0) * 86_400) })
        }
        guard !added.isEmpty else { return }
        let all = ((raw[.large] ?? []) + added).sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
        raw[.large] = Array(all.prefix(LuskoLargeOldFiles.shown))
    }

    private func add(_ groups: [LuskoCleanupGroup], to job: LuskoCleanerJob, captured: [String: Date]) {
        for group in groups {
            hashes[group.id] = group.sha
            for row in group.rows {
                if !row.offered { never.insert(row.path) } else { never.remove(row.path) }
                let date = job == .photos ? captured[row.path]
                    : Date(timeIntervalSince1970: Double(row.identity.modifiedSeconds))
                raw[job, default: []].append(item(of: row, job: job, section: group.id, date: date,
                                                  keep: row.path == group.suggested))
            }
        }
    }

    /// Ends every scan with what it has.
    func stop() {
        for running in cancels.values { running.cancel.cancel() }
        cancels = [:]
        if junkScanning {
            env.junk.stop()
            junkScanning = false
        }
        // A job that did not finish was not checked, whoever was looking: its late results are dropped.
        for job in LuskoCleanerJob.allCases where states[job]?.phase == .scanning {
            tokens[job] = nil
            raw[job] = []
            states[job] = LuskoCleanerJobState(notes: [cleanup.stopped])
        }
        changed()
    }

    // MARK: Ticks

    /// Only rows on screen, and never the last copy of a group. The suggested copy goes last.
    func setTicked(_ on: Bool, ids: Set<String>, in job: LuskoCleanerJob) {
        let shown = visible()[job] ?? []
        let chosen = shown.filter { ids.contains($0.id) }
        for item in chosen.filter({ !$0.marks.contains(.suggestedKeep) }) + chosen.filter({ $0.marks.contains(.suggestedKeep) }) {
            guard let index = raw[job]?.firstIndex(where: { $0.id == item.id }) else { continue }
            if on, visible()[job]?.first(where: { $0.id == item.id })?.canTick != true { continue }
            raw[job]?[index].ticked = on
        }
        changed()
    }

    // MARK: Clean

    private struct Outcome: Sendable {
        var gone: Set<String> = []
        var left: [LuskoCleanerPassResult.Left] = []
        var pass: UUID?
    }

    /// Exactly what the review showed, from this job only. One cleanup runs at a time.
    func clean(_ job: LuskoCleanerJob, reviewed ids: Set<String>) {
        guard !busy, states[job]?.phase == .ready else { return }
        let items = (visible()[job] ?? []).filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        undoResult = nil
        guard let ruled = ruleSet() else {
            states[job]?.last = LuskoCleanerPassResult(removed: 0, bytes: 0,
                                                       left: items.map { .init(title: $0.title, reason: words.unreadable) })
            changed()
            return
        }
        busy = true
        states[job]?.phase = .cleaning(done: 0, of: items.count)
        changed()
        if let source = env.sources.first(where: { $0.job == job }) {
            clean(items, job: job, with: source)
        } else if Self.junkJobs.contains(job) {
            cleanJunk(items, job: job, rules: ruled)
        } else {
            cleanFiles(items, job: job, rules: ruled)
        }
    }

    /// The Trash that macOS does not let Lusko look into: Finder empties all of it. Only after the person confirmed.
    func emptyTrashUnseen() {
        guard !busy, states[.trash]?.phase == .needsAccess else { return }
        let trash = env.home + "/.Trash"
        // What cannot be looked into cannot be checked against the rules, so any exclusion keeps the button from acting.
        guard let ruled = ruleSet(), !ruled.keeps(trash),
              !LuskoCleanerRuleSet.otherTrashes(volumes: env.volumes).contains(where: ruled.blocksFolder) else {
            states[.trash]?.notes = [words.trashKept]
            changed()
            return
        }
        busy = true
        states[.trash]?.notes = []
        changed()
        let empty = env.emptyTrash, runner = env.runner
        runner.background { [weak self] in
            let answer = empty()
            runner.main {
                guard let self else { return }
                self.busy = false
                if answer == .emptied {
                    self.env.journal.forget(inside: trash)
                    self.env.journal.prune()
                    self.passes = self.env.journal.passes()
                    self.raw[.trash] = []
                    self.states[.trash]?.phase = .ready
                    self.disk = self.env.disk(self.env.home)
                } else {
                    self.states[.trash]?.notes = [answer == .refused ? self.words.finderRefused : self.cleanup.leftMoveFailed]
                }
                self.changed()
            }
        }
    }

    private func cleanJunk(_ items: [LuskoCleanerItem], job: LuskoCleanerJob, rules: LuskoCleanerRuleSet) {
        var outcome = Outcome()
        var allowed: [LuskoCleanerFound] = []
        let trashes = job == .trash ? LuskoCleanerRuleSet.otherTrashes(volumes: env.volumes) : []
        for item in items {
            guard let found = junkFound[item.id] else { continue }
            // The scan saw this; anything else under the same name is left alone.
            if job != .trash, LuskoCleanupStat.read(item.id).map({ "\($0.device):\($0.inode)" }) != item.identity?.fileKey {
                outcome.left.append(.init(title: item.title, reason: cleanup.leftChanged))
            } else if rules.keeps(item.id) || trashes.contains(where: rules.blocksFolder) {
                outcome.left.append(.init(title: item.title, reason: job == .trash ? words.trashKept : words.excluded))
            } else if job == .screenshots, !rules.takes(item.id) {
                outcome.left.append(.init(title: item.title, reason: words.excluded))
            } else {
                allowed.append(found)
            }
        }
        guard !allowed.isEmpty else { return finish(job, items: items, outcome: outcome) }
        let pass = env.journal.newRecord(job: job)
        // With no record there is no Undo. Emptying the Trash has none either way.
        guard job == .trash || pass.record.canWrite() else {
            outcome.left = items.map { .init(title: $0.title, reason: cleanup.noRecord) }
            return finish(job, items: items, outcome: outcome)
        }
        let skipped = outcome
        env.junk.clean(allowed, record: pass.record) { [weak self] note, gone in
            guard let self else { return }
            var outcome = skipped
            outcome.gone = gone
            outcome.pass = pass.id
            let reason = note.unrecorded > 0 ? self.cleanup.noRecord : self.cleanup.leftMoveFailed
            outcome.left += items.filter { item in allowed.contains { $0.path == item.id } && !gone.contains(item.id) }
                .map { .init(title: $0.title, reason: reason) }
            if job == .trash, !gone.isEmpty { self.env.journal.prune() }
            self.finish(job, items: items, outcome: outcome)
        }
    }

    private func cleanFiles(_ items: [LuskoCleanerItem], job: LuskoCleanerJob, rules: LuskoCleanerRuleSet) {
        let chosen = Set(items.map(\.id))
        func row(_ item: LuskoCleanerItem, include: Bool) -> LuskoCleanupRow? {
            guard let path = item.path, let identity = item.identity else { return nil }
            return LuskoCleanupRow(path: path, identity: identity, bytes: item.bytes, days: nil,
                                   synced: item.marks.contains(.synced), include: include, offered: !never.contains(item.id))
        }
        var rows: [LuskoCleanupRow] = []
        var groups: [LuskoCleanupGroup] = []
        if Self.isGrouped(job) {
            let shown = visible()[job] ?? []
            for section in Set(items.map(\.section)).sorted() {
                let members = shown.filter { $0.section == section }.compactMap { row($0, include: chosen.contains($0.id)) }
                var group = LuskoCleanupGroup(rows: members)
                group.id = section
                group.sha = job == .duplicates ? hashes[section] ?? "" : nil
                groups.append(group)
            }
        } else {
            rows = items.compactMap { row($0, include: true) }
        }
        let pass = env.journal.newRecord(job: job)
        let gate = LuskoCleanupGate(home: env.home, appSupport: env.appSupport, rules: rules)
        var trash = LuskoCleanupTrash(gate: gate, record: pass.record)
        trash.mover = env.mover
        if let finder = env.finders.first(where: { $0.job == job }) { trash.allows = { finder.stillOffered($0) } }
        // Made here, on the person's click: the approval the mover's Trash call requires.
        let approval = FilerPersonCommands.approval(what: "Cleaner: move files to the Trash")
        let runner = env.runner
        let engine = trash, pickedRows = rows, pickedGroups = groups
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        runner.background { [weak self] in
            let result = engine.run(pickedRows, groups: pickedGroups, emptiesTrash: false, approval: approval) { done in
                runner.main { self?.progress(job, done) }
            }
            runner.main {
                guard let self else { return }
                var outcome = Outcome(gone: Set(result.moved.map(\.from)), pass: pass.id)
                outcome.left = result.left.map { .init(title: titles[$0.path] ?? $0.path, reason: self.reason($0.reason)) }
                if result.refused != nil {
                    outcome.left = items.map { .init(title: $0.title, reason: self.cleanup.noRecord) }
                }
                self.finish(job, items: items, outcome: outcome)
            }
        }
    }

    private func clean(_ items: [LuskoCleanerItem], job: LuskoCleanerJob, with source: any LuskoCleanerSource) {
        let pass = env.journal.newRecord(job: job)
        let home = env.home
        let load = env.loadRules
        let mover = LuskoCleanerRecordingMover(record: pass.record,
                                               rules: { load().map { LuskoCleanerRuleSet($0, home: home) } },
                                               words: words, cleanup: cleanup)
        let runner = env.runner
        // Excludes do not apply to Docker: it is not a file.
        let ruled = job == .docker ? nil : ruleSet()
        let excluded = words.excluded
        runner.background { [weak self] in
            var allowed = items
            var held: [LuskoCleanerPassResult.Left] = []
            if let ruled {
                allowed = items.filter { item in item.path.map { !ruled.keeps($0) } ?? true }
                held = items.filter { item in !allowed.contains(item) }.map { .init(title: $0.title, reason: excluded) }
            }
            let result = allowed.isEmpty ? LuskoCleanerPassResult(removed: 0, bytes: 0, left: [])
                : source.clean(allowed, mover: mover) { done in runner.main { self?.progress(job, done) } }
            let moved = Set(mover.movedPaths)
            let leftTitles = Set(result.left.map(\.title))
            let gone = Set(allowed.filter { item in
                if let path = item.path, !item.permanent { return moved.contains(path) }
                // Something with no file, or removed for good: gone unless the source says it stayed.
                return result.removed == allowed.count || !leftTitles.contains(item.title)
            }.map(\.id))
            let left = held + result.left
            runner.main { self?.finish(job, items: items, outcome: Outcome(gone: gone, left: left, pass: pass.id)) }
        }
    }

    private func progress(_ job: LuskoCleanerJob, _ done: Int) {
        guard case .cleaning(_, let total) = states[job]?.phase else { return }
        states[job]?.phase = .cleaning(done: done, of: total)
        changed()
    }

    private func reason(_ reason: LuskoCleanupLeftReason) -> String {
        switch reason {
        case .moveFailed: return cleanup.leftMoveFailed
        case .unconfirmed: return cleanup.leftUnconfirmed
        case .noRecord: return cleanup.noRecord
        case .lastCopy: return cleanup.lastCopyNote
        case .keeperLost: return cleanup.keeperLost
        case .refused(let why):
            switch why {
            case .gone: return cleanup.leftGone
            case .changed: return cleanup.leftChanged
            case .cloudOnly: return cleanup.leftCloud
            case .link: return cleanup.leftLink
            case .hardLink: return cleanup.leftHardLink
            case .protected: return cleanup.leftProtected
            case .excluded: return words.excluded
            case .notAFile, .otherVolume, .hidden, .inTrash, .system, .package: return cleanup.leftNotOffered
            }
        }
    }

    private static func isMissing(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }

    /// Only rows that are gone leave, in every job; groups are read from the disk again so the last copy stays safe.
    private func finish(_ job: LuskoCleanerJob, items: [LuskoCleanerItem], outcome: Outcome) {
        let taken = items.filter { outcome.gone.contains($0.id) }
        raw[job]?.removeAll { outcome.gone.contains($0.id) }
        for other in LuskoCleanerJob.allCases {
            let grouped = Self.isGrouped(other)
            raw[other]?.removeAll { item in
                // The Trash row is the folder, which stays when it is emptied.
                guard let path = item.path, other != .docker, other != .browsers else { return false }
                if Self.isMissing(path) { return true }
                return grouped && LuskoCleanupStat.read(path)?.identity != item.identity
            }
            guard grouped else { continue }
            let items = raw[other] ?? []
            let sections = Dictionary(grouping: items, by: \.section)
            raw[other]?.removeAll { sections[$0.section]?.count == 1 }
            // If what left was the unticked one, the suggested copy (or the first) is unticked again.
            for (_, members) in sections where members.count > 1 && members.allSatisfy(\.ticked) {
                let keep = members.first { $0.marks.contains(.suggestedKeep) } ?? members[0]
                if let index = raw[other]?.firstIndex(where: { $0.id == keep.id }) { raw[other]?[index].ticked = false }
            }
        }
        env.journal.trim()
        passes = env.journal.passes()
        if let id = outcome.pass, passes.contains(where: { $0.id == id }) { removed[id] = taken }
        if !taken.contains(where: \.permanent) { trashHolds(more: taken.reduce(0) { $0 + $1.bytes }) }
        states[job]?.phase = .ready
        states[job]?.last = LuskoCleanerPassResult(removed: taken.count, bytes: taken.reduce(0) { $0 + $1.bytes },
                                                   left: outcome.left)
        disk = env.disk(env.home)
        busy = false
        changed()
        // A Trash that was empty has no row to add to, so it is measured again.
        if raw[.trash]?.isEmpty == true, states[.trash]?.phase == .ready, taken.contains(where: { !$0.permanent }) { scan([.trash]) }
    }

    /// The scan measured the Trash before this. What went in since, or came back out, counts too.
    private func trashHolds(more bytes: Int64) {
        guard let item = raw[.trash]?.first else { return }
        raw[.trash]?[0].bytes = max(0, item.bytes + bytes)
    }

    // MARK: Undo

    func undo(_ id: UUID) {
        guard !busy, let pass = passes.first(where: { $0.id == id }) else { return }
        busy = true
        let journal = env.journal
        let runner = env.runner
        runner.background { [weak self] in
            let result = journal.undo(id)
            runner.main {
                guard let self else { return }
                self.busy = false
                self.undoResult = result
                self.passes = journal.passes()
                self.disk = self.env.disk(self.env.home)
                self.bringBack(id, job: pass.job, restored: result?.restored ?? [])
                self.trashHolds(more: -(result?.restored ?? []).reduce(0) { $0 + $1.bytes })
                self.changed()
            }
        }
    }

    /// The rows this cleanup took off the screen come back, unticked. After a restart there are none to bring back.
    private func bringBack(_ id: UUID, job: LuskoCleanerJob, restored: [LuskoCleanupMoved]) {
        let paths = Set(restored.map(\.from))
        guard let items = removed[id], states[job]?.phase == .ready, let ruled = ruleSet() else { return }
        let present = Set((raw[job] ?? []).map(\.id))
        raw[job, default: []] += items.filter { item in
            item.path.map { paths.contains($0) && !ruled.keeps($0) } == true && !present.contains(item.id)
        }.map {
            var item = $0
            item.ticked = false
            item.identity = item.path.flatMap(LuskoCleanupStat.read)?.identity
            return item
        }
        removed[id] = items.filter { item in item.path.map { !paths.contains($0) } ?? true }
    }

    // MARK: Rules

    /// Refused entries and why. The rest are taken, and rows the new rules leave out are hidden at once.
    func setRules(_ wanted: LuskoCleanerRules) -> [String: String] {
        var refused: [String: String] = [:]
        let home = FilerDiscovery.realPath(env.home)
        var taken = wanted
        for entry in wanted.includeFolders {
            guard let why = LuskoCleanerRuleSet.refusal(entry: entry, home: home) else { continue }
            switch why {
            case .closed: refused[entry] = words.closed
            case .network: refused[entry] = words.network
            case .readOnly: refused[entry] = words.readOnly
            case .badEntry: refused[entry] = words.badFolder
            }
        }
        taken.includeFolders.removeAll { refused[$0] != nil }
        for entry in wanted.excludeFolders where LuskoCleanerPattern.folder(entry, home: home) == nil {
            refused[entry] = words.badFolder
        }
        taken.excludeFolders.removeAll { LuskoCleanerPattern.folder($0, home: home) == nil }
        for entry in wanted.includeTypes + wanted.excludeTypes where LuskoCleanerPattern.type(entry) == nil {
            refused[entry] = words.badType
        }
        taken.includeTypes.removeAll { LuskoCleanerPattern.type($0) == nil }
        taken.excludeTypes.removeAll { LuskoCleanerPattern.type($0) == nil }

        let old = rules
        env.saveRules(taken)
        rules = taken
        // Rules that could not be read have been replaced.
        for job in LuskoCleanerJob.allCases where states[job]?.phase == .unavailable(words.unreadable) {
            states[job] = LuskoCleanerJobState()
        }
        let more = !Set(taken.includeFolders).isSubset(of: old.includeFolders)
            || !Set(taken.includeTypes).isSubset(of: old.includeTypes)
            || !Set(old.excludeFolders).isSubset(of: taken.excludeFolders)
            || !Set(old.excludeTypes).isSubset(of: taken.excludeTypes)
        if more {
            for job in LuskoCleanerJob.allCases where job != .docker && states[job]?.phase == .ready
                && states[job]?.notes.contains(words.scanAgain) == false {
                states[job]?.notes.append(words.scanAgain)
            }
        }
        hide(LuskoCleanerRuleSet(taken, home: env.home))
        changed()
        return refused
    }

    private func hide(_ ruled: LuskoCleanerRuleSet) {
        let rows = raw
        let runner = env.runner
        let trashes = LuskoCleanerRuleSet.otherTrashes(volumes: env.volumes)
        runner.background { [weak self] in
            var hidden: [LuskoCleanerJob: Set<String>] = [:]
            for (job, items) in rows where job != .docker {
                for item in items {
                    guard let path = item.path else { continue }
                    let looked = LuskoCleanerEngine.fileJobs.contains(job) || job == .screenshots
                    if ruled.keeps(path) || looked && !ruled.takes(path)
                        || job == .trash && trashes.contains(where: ruled.blocksFolder) {
                        hidden[job, default: []].insert(item.id)
                    }
                }
            }
            let found = hidden
            runner.main {
                guard let self, self.rules == ruled.rules else { return }
                for (job, ids) in found {
                    let before = self.raw[job]?.count ?? 0
                    self.raw[job]?.removeAll { ids.contains($0.id) }
                    self.states[job]?.skippedByRules += before - (self.raw[job]?.count ?? 0)
                }
                self.changed()
            }
        }
    }
}
