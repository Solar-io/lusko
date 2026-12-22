// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A run that ended early, and what carrying it on would do (docs/lusko/WPN-FILER-REBUILD.md §0.9: "rows save per chunk, so a stopped run resumes"). TEST-LINKED: Foundation and
// SQLite via `FilerStore`. Nothing here reaches a mover: a run is reads and rows.
//
// A run writes down the files it began with (`planfiles:<run>` in meta) and forgets them when it finishes, so a stopped run still knows them, a sample included, after a relaunch.
// What has been done is never stored: it is worked out from the records and rows when the run is opened. A run the app closed under is marked stopped at the next start.

import Foundation

/// What a stopped run has done and has left. Counted when it is opened.
struct FilerStoppedRun: Equatable, Sendable {
    /// Stored in place of a reason when Lusko closed under a run.
    static var closedWords: String { LuskoToolWords.text("Lusko closed before this run finished.") }
    static var cannotContinue: String { LuskoToolWords.text("This run can't be continued. Run again to start it over.") }

    var runID: Int64
    /// `stopped` or `failed`.
    var state: String
    var total: Int
    /// Files that have a record the run can use.
    var read: Int
    /// Files the run has saved a row for.
    var placed: Int
    /// Lusko closed under it: nobody pressed Stop.
    var closed = false

    private var toRead: Int { max(0, total - read) }

    /// The one line that says what happened.
    var headline: String {
        let prefix = String(format: LuskoToolWords.text("Run %@"), "\(runID)")
        if closed { return String(format: LuskoToolWords.text("%@ stopped when Lusko closed."), "\(prefix)") }
        if state != "stopped" { return String(format: LuskoToolWords.text("%@ did not finish."), "\(prefix)") }
        if placed > 0 { return String(format: LuskoToolWords.text("%@ stopped with %@ of %@ placed."), "\(prefix)", "\(placed.formatted())", "\(FilerBenchLook.plural(total, "file"))") }
        if toRead > 0 { return String(format: LuskoToolWords.text("%@ stopped after reading %@ of %@."), "\(prefix)", "\(read.formatted())", "\(FilerBenchLook.plural(total, "file"))") }
        return String(format: LuskoToolWords.text("%@ stopped while organizing."), "\(prefix)")
    }

    /// What Continue would do, in a sentence.
    var left: String {
        let kept = read > 0 ? LuskoToolWords.text(" What was read is kept.") : ""
        if placed >= total, total > 0 { return LuskoToolWords.text("Every file has a place. Continue finishes the plan.") }
        if placed > 0 { return String(format: LuskoToolWords.text("%@ left to place. Finished chunks are not asked for again."), "\(FilerBenchLook.plural(total - placed, "file"))") }
        if toRead > 0 { return String(format: LuskoToolWords.text("%@ left to read, then the organize pass.%@"), "\(FilerBenchLook.plural(toRead, "file"))", "\(kept)") }
        return LuskoToolWords.text("Every file is read, so only the organize pass is left.")
    }
}

enum FilerRunContinue {
    static func filesKey(_ runID: Int64) -> String { "planfiles:\(runID)" }

    static func encode(_ ids: [Int64]) -> String {
        (try? JSONEncoder().encode(ids)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    static func decode(_ text: String) -> [Int64] {
        (try? JSONDecoder().decode([Int64].self, from: Data(text.utf8))) ?? []
    }
}

extension FilerStore {
    /// Runs Lusko closed under: nothing is running them, so they are stopped runs now. Called once, before anything can start a run. A fit pass of arrivals runs by itself and is not
    /// offered to a person. Returns how many were marked.
    @discardableResult
    func stopInterruptedPlanRuns(now: Double = Date().timeIntervalSince1970) -> Int {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let values: [String: LuskoJSONValue] = ["summary": "", "attention": .array([]), "stopped": .string(FilerStoppedRun.closedWords)]
        let notes = (try? encoder.encode(values)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let waiting = Int((try? scalar("SELECT COUNT(*) FROM preview_run WHERE state = 'running' AND purpose IN ('workbench', 'folder')")) ?? 0)
        _ = try? run("UPDATE preview_run SET state = 'stopped', notes = ?, finished_at = ? WHERE state = 'running' AND purpose IN ('workbench', 'folder')", [.text(notes), .real(now)])
        return waiting
    }
}

extension FilerWorkbench {
    /// The files a run began with, as they are listed now. Empty when the run kept no list (a run that finished, or one too large to ever fit).
    func runRows(_ id: Int64) -> [FilerFileRow] {
        guard let text = store.meta(FilerRunContinue.filesKey(id)) else { return [] }
        return FilerRunContinue.decode(text).compactMap { store.row(id: $0) }
    }

    /// What a run that ended early has done, and its rows for the page: what is planned, then the rest as read or not. nil for a run that finished or cannot be carried on.
    func stoppedRun(_ id: Int64) -> (run: FilerStoppedRun, rows: [FilerBenchRow])? {
        guard let info = store.planRun(id: id), info.state == "stopped" || info.state == "failed", let setup = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: id) ?? "") else { return nil }
        let files = runRows(id)
        guard !files.isEmpty else { return nil }
        let planned = store.planRows(runID: id)
        let placed = Dictionary(planned.map { ($0.fileID, $0) }, uniquingKeysWith: { first, _ in first })
        // Pictures may have been allowed or not when it ran: a record made either way is one it can use.
        let hashes = [setup.readHash(picturesAllowed: true), setup.readHash(picturesAllowed: false)]
        let root = setup.folder.isEmpty ? nil : FilerDiscovery.realPath(LuskoRulePaths.expand(setup.folder))
        var read = 0
        var rows: [FilerBenchRow] = []
        for file in files {
            let forHash = FilerExtractor.hash(size: file.size, modified: file.modified)
            let hasRecord = hashes.contains { store.record(fileKey: file.fileKey, forHash: forHash, readHash: $0) != nil }
            if hasRecord { read += 1 }
            if let row = placed[file.id] { rows.append(FilerBenchRow.make(row, root: root)) } else {
                rows.append(FilerBenchRow(id: file.id, fileKey: file.fileKey, name: file.name, fromFolder: FilerBenchRow.folder(of: file.path, root: root), read: hasRecord ? .read : .queued))
            }
        }
        return (FilerStoppedRun(runID: id, state: info.state, total: files.count, read: read, placed: placed.count, closed: LuskoToolWords.isWritten(info.notes.stopped, "Lusko closed before this run finished.")), rows)
    }

    /// What Continue would send. Rows a finished chunk saved are not asked for again, so they do not count.
    func continueEstimate(_ id: Int64, setup: FilerWorkbenchSetup, picturesAllowed: Bool) -> FilerWorkbenchEstimate {
        let placed = Set(store.planRows(runID: id).map(\.fileID))
        let files = runRows(id).filter { !placed.contains($0.id) }.compactMap { FilerDiscovery.facts(forPath: $0.path) }
        let hash = setup.readHash(picturesAllowed: picturesAllowed)
        var lengths: [String: Int] = [:]
        for file in files {
            if let record = store.record(fileKey: file.fileKey, forHash: FilerExtractor.hash(size: file.size, modified: file.modified), readHash: hash) { lengths[file.fileKey] = record.text.count + record.facts.count }
        }
        return FilerWorkbenchEstimate.make(files: files, setup: setup, picturesAllowed: picturesAllowed, hasRecord: { lengths[$0.fileKey] != nil }, recordCharacters: { lengths[$0.fileKey] })
    }

    /// The watched folders whose newest run ended early and can be carried on. A newer run of a folder clears its stopped one.
    func stoppedFolderRuns() -> [String: FilerStoppedRun] {
        var seen = Set<String>()
        var out: [String: FilerStoppedRun] = [:]
        for run in store.planRuns(purpose: FilerFolderRun.purpose, limit: Self.keptRuns * 4) {
            guard let folder = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: run.id) ?? "")?.folderID, !folder.isEmpty, seen.insert(folder).inserted else { continue }
            if let found = stoppedRun(run.id) { out[folder] = found.run }
        }
        return out
    }
}
