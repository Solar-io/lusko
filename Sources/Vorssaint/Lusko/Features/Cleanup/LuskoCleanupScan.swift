// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the scan: one walk that feeds every finder, then the comparing. TEST-LINKED.

import Foundation

enum LuskoCleanupScanEvent: Sendable {
    /// Large and old files found so far, and how many files have been looked at.
    case walking([LuskoCleanupRow], checked: Int)
    case walked([LuskoCleanupRow], LuskoCleanupWalkResult)
    case comparingFiles(done: Int, of: Int)
    case duplicates([LuskoCleanupGroup])
    case comparingPhotos(done: Int, of: Int)
    case similar([LuskoCleanupGroup])
    /// More files than are kept for comparing.
    case incomplete
    /// What the added finders found.
    case offered([LuskoCleanerItem])
}

struct LuskoCleanupScan: Sendable {
    /// Files kept in memory for comparing.
    static let candidateLimit = 500_000

    var home: String
    var large: LuskoLargeOldFiles
    var duplicates: LuskoDuplicateFinder
    var similar: LuskoSimilarPhotos
    var limit = Self.candidateLimit
    var rules: LuskoCleanerRuleSet?
    /// Finders fed from the same walk. Each file is offered to them after the gate has passed it.
    var finders: [any LuskoCleanerFileFinder] = []
    var gate: LuskoCleanupGate
    /// Skips the comparing that nobody asked for.
    var comparesFiles = true
    var comparesPhotos = true

    init(home: String = NSHomeDirectory(), gate: LuskoCleanupGate = LuskoCleanupGate()) {
        self.home = home
        self.gate = gate
        rules = gate.rules
        large = LuskoLargeOldFiles(gate: gate)
        duplicates = LuskoDuplicateFinder(gate: gate)
        similar = LuskoSimilarPhotos(gate: gate)
    }

    /// What the walk keeps for the comparing finders.
    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var rows: [LuskoCleanupRow] = []
        private var candidates: [LuskoCleanupFile] = []
        private var over = false
        private var items: [LuskoCleanerItem] = []
        func add(_ item: LuskoCleanerItem) { lock.lock(); items.append(item); lock.unlock() }
        var offered: [LuskoCleanerItem] { lock.lock(); defer { lock.unlock() }; return items }
        func add(_ row: LuskoCleanupRow) { lock.lock(); rows.append(row); lock.unlock() }
        func keep(_ file: LuskoCleanupFile, limit: Int) {
            lock.lock()
            if candidates.count < limit { candidates.append(file) } else { over = true }
            lock.unlock()
        }
        func take() -> [LuskoCleanupRow] { lock.lock(); defer { lock.unlock() }; let out = rows; rows = []; return out }
        var kept: (files: [LuskoCleanupFile], over: Bool) { lock.lock(); defer { lock.unlock() }; return (candidates, over) }
    }

    /// Blocking: call off the main thread, on a thread of its own, which is left unable to download. Stop ends it and keeps
    /// what was already sent. `onWorker` runs first on each thread that reads (tests).
    func run(cancel: LuskoDUCancel, onWorker: @escaping @Sendable () -> Void = {}, send: (LuskoCleanupScanEvent) -> Void) {
        LuskoCleanupThreads.forbidDownloads()
        let found = Found()
        let large = self.large
        let limit = self.limit
        let minimum = duplicates.minimum
        var sent = Date.distantPast
        let finders = self.finders
        let gate = self.gate
        let walk = LuskoCleanupWalk.run(home: home, cancel: cancel, rules: rules, onWorker: onWorker, visit: { file in
            for finder in finders {
                guard var item = finder.item(for: file), item.path == file.path,
                      case .success(let now) = gate.check(file.path) else { continue }
                item.identity = now.identity
                found.add(item)
            }
            if let row = large.row(for: file) { found.add(row) }
            if file.stat.size >= minimum || LuskoSimilarPhotos.mayBePhoto(file.path) { found.keep(file, limit: limit) }
        }, tick: { checked in
            guard Date().timeIntervalSince(sent) >= 0.3 else { return }
            sent = Date()
            send(.walking(found.take(), checked: checked))
        })
        send(.walked(found.take(), walk))
        if !found.offered.isEmpty { send(.offered(found.offered)) }
        let kept = found.kept
        if kept.over { send(.incomplete) }

        var shown = Date.distantPast
        var copies: Set<String> = []
        duplicates.find(comparesFiles ? kept.files : [], cancel: cancel, onWorker: onWorker, progress: { done, total in
            guard Date().timeIntervalSince(shown) >= 0.3 else { return }
            shown = Date()
            send(.comparingFiles(done: done, of: total))
        }, found: { groups in
            copies.formUnion(groups.flatMap { $0.rows.map(\.path) })
            send(.duplicates(groups))
        })

        onWorker()
        // A file that is a duplicate is listed there and nowhere else.
        let rest = kept.files.filter { !copies.contains($0.path) }
        send(.similar(similar.groups(comparesPhotos ? rest : [], cancel: cancel) { done, total in
            guard total > 0, Date().timeIntervalSince(shown) >= 0.3 else { return }
            shown = Date()
            send(.comparingPhotos(done: done, of: total))
        }))
    }
}
