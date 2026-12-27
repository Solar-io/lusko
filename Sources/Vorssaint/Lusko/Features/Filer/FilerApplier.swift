// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A run of moves, from approval to Undo (docs/lusko/WPN-FILER-REBUILD.md Slice 5). TEST-LINKED: Foundation, SQLite via `FilerStore` and `FilerMover`.
//
// `apply` takes a `FilerGrant`: with no grant there is nothing to call. For each request it writes the file's row `planned`, asks the mover, and writes it `done` or
// `failed` with the reason. A run that is cut short is settled from the disk the next time Lusko starts (`settleInterrupted`). Ten failures in a row end a run.
//
// `undo` puts every file back that is still where the run left it, by identity, and never onto an occupied name and never into a folder that is gone: that file is
// reported blocked, with the folder named, and nothing is created. The folders a run made are listed when they are empty again and left where they are (decision 18).
// A copy's undo sends the copy to the Trash.

import Foundation

struct FilerApplyItem: Sendable {
    var request: FilerMoveRequest
    /// For History: the name the person knows, and what the file is.
    var name: String
    var description = ""
    /// The Inbox proposal or Preview row this came from, for the caller's own bookkeeping.
    var proposalID: Int64?
    var placeName = ""
    var folderID: String?
}

struct FilerApplyResult: Equatable, Sendable {
    var runID: Int64
    var moved: [Int64] = []
    /// File id to the plain reason it did not move.
    var refused: [Int64: String] = [:]
    var failed: [Int64: String] = [:]
    var stoppedEarly = false
    var mappingPath: String?
    var notAttempted = 0
    /// The mover's reasons with no file name in them, for the app log.
    var causes: [String] = []
}

struct FilerBlockedUndo: Equatable, Sendable {
    var runFileID: Int64
    var path: String
    var words: String
    /// The folder that is gone, when that is why.
    var missingFolder: String?
}

struct FilerUndoReport: Equatable, Sendable {
    var restored = 0
    var blocked: [FilerBlockedUndo] = []
    /// Folders the run made that are empty now. Listed, never removed.
    var emptyFolders: [String] = []
    /// Where a copy's undo sent things.
    var trashed: [String] = []
}

final class FilerApplier: @unchecked Sendable {
    let store: FilerStore
    private let mover: any FilerMoving
    private let probe = LuskoRuleLiveProbe()
    private let now: @Sendable () -> Date
    /// Test seams: called after a file moved and before its row is written `done`, to cut a run short at the worst moment.
    var afterMove: (@Sendable (FilerApplyItem) -> Void)?
    static let failuresInARow = 10

    /// How a file is brought out of a Trash when macOS refuses Filer's own move. A test seam; the app asks Finder.
    private let restoreViaFinder: @Sendable (_ from: String, _ to: String) -> FilerTrashRestore.Result

    init(store: FilerStore, mover: any FilerMoving = FilerMover(), now: @escaping @Sendable () -> Date = { Date() },
         restoreViaFinder: @escaping @Sendable (String, String) -> FilerTrashRestore.Result = FilerTrashRestore.finderMove) {
        self.store = store
        self.mover = mover
        self.now = now
        self.restoreViaFinder = restoreViaFinder
    }

    // MARK: apply

    /// Applies the requests in order. `kind` is the run's kind in History. `isCancelled` is Stop: what is done stays done.
    func apply(_ items: [FilerApplyItem], grant: FilerGrant, title: String, source: String, kind: String? = nil, mapping: FilerMappingJob? = nil, existingRun: Int64? = nil,
               isCancelled: @Sendable () -> Bool = { false }, each: ((FilerApplyItem, FilerMoveOutcome) -> Void)? = nil) -> FilerApplyResult {
        applyEach(items.map { ($0, grant) }, title: title, source: source, kind: kind ?? grant.runKind, mapping: mapping, existingRun: existingRun, isCancelled: isCancelled, each: each)
    }

    /// The same, with a grant for each file: a folder's Auto switch grants file by file, and one pass is still one run in History.
    /// `existingRun` puts the files in a run that already exists (Slice 5A: a note and its file are one run, so Undo Run puts both away).
    func applyEach(_ pairs: [(item: FilerApplyItem, grant: FilerGrant)], title: String, source: String, kind: String, mapping: FilerMappingJob? = nil, existingRun: Int64? = nil,
                   isCancelled: @Sendable () -> Bool = { false }, each: ((FilerApplyItem, FilerMoveOutcome) -> Void)? = nil) -> FilerApplyResult {
        let mover = self.mover
        let entries = pairs.map { pair in Entry(item: pair.item, op: pair.item.request.op.rawValue, act: { mover.apply(pair.item.request, grant: pair.grant) }) }
        return process(entries, title: title, source: source, kind: kind, mapping: mapping, existingRun: existingRun, isCancelled: isCancelled, each: each)
    }

    /// Sends files to the Trash. The ONLY thing that takes a `PersonApproval` and not a `FilerGrant`: a folder's Auto grant cannot be passed here, so no automatic run can reach the Trash
    /// (Slice 9, §0.2). The run is filed as `approved`, like any click, and Undo puts a file back from the Trash for as long as it is there.
    func trash(_ items: [FilerApplyItem], approval: PersonApproval, title: String, source: String, isCancelled: @Sendable () -> Bool = { false },
               each: ((FilerApplyItem, FilerMoveOutcome) -> Void)? = nil) -> FilerApplyResult {
        let mover = self.mover
        let entries = items.map { item in Entry(item: item, op: "trash", act: { mover.trash(item.request, approval: approval) }) }
        return process(entries, title: title, source: source, kind: "approved", mapping: nil, existingRun: nil, isCancelled: isCancelled, each: each)
    }

    private struct Entry {
        var item: FilerApplyItem
        /// What History files the row under: `move`, `copy` or `trash`.
        var op: String
        var act: () -> FilerMoveOutcome
    }

    private func process(_ entries: [Entry], title: String, source: String, kind: String, mapping: FilerMappingJob?, existingRun: Int64?, isCancelled: @Sendable () -> Bool,
                         each: ((FilerApplyItem, FilerMoveOutcome) -> Void)?) -> FilerApplyResult {
        guard let runID = try? (existingRun ?? store.createRun(kind: kind, title: title, source: source, now: now().timeIntervalSince1970)) else { return FilerApplyResult(runID: 0, stoppedEarly: true) }
        var result = FilerApplyResult(runID: runID)
        var inARow = 0
        var landed: [(item: FilerApplyItem, moved: FilerMoved)] = []
        for (index, entry) in entries.enumerated() {
            let item = entry.item
            if isCancelled() || inARow >= Self.failuresInARow {
                result.stoppedEarly = true
                result.notAttempted = entries.count - index
                break
            }
            let request = item.request
            let planned = FilerRunFileTx(request: request, placeName: item.placeName, folderID: item.folderID)
            let rowID = (try? store.addRunFile(runID: runID, fileID: request.fileID, name: item.name, description: item.description, fromPath: request.fromPath, toPath: request.destination,
                                              op: entry.op, tx: planned, now: now().timeIntervalSince1970)) ?? 0
            let outcome = entry.act()
            each?(item, outcome)
            switch outcome {
            case .refused(let why), .failed(let why):
                result.causes.append(FilerLog.withoutNames(why, paths: [request.fromPath, request.destination], names: [item.name]))
            case .moved: break
            }
            switch outcome {
            case .moved(let moved):
                afterMove?(item)
                let journal = LuskoRuleTransaction(id: UUID().uuidString, setID: "filer", ruleID: "filer", ruleName: title, at: now(), path: request.fromPath, fileKey: request.fileKey,
                                                   ops: [moved.op], error: nil, batchID: String(runID), hints: nil, createdFolders: moved.createdFolders)
                var tx = planned
                tx.journal = journal
                tx.createdFolders = moved.createdFolders
                store.settleRunFile(id: rowID, state: "done", tx: tx, toPath: moved.destination, now: now().timeIntervalSince1970)
                if entry.op == "trash" { store.fileTrashed(fileID: request.fileID) } else { store.fileMoved(fileID: request.fileID, destination: moved.destination, op: request.op, now: now().timeIntervalSince1970) }
                result.moved.append(request.fileID)
                landed.append((item, moved))
                inARow = 0
            case .refused(let why):
                store.settleRunFile(id: rowID, state: "failed", note: why, now: now().timeIntervalSince1970)
                result.refused[request.fileID] = why
                // A refusal touched nothing, so it is not a sign that moving is going wrong.
            case .failed(let why):
                store.settleRunFile(id: rowID, state: "failed", note: why, now: now().timeIntervalSince1970)
                result.failed[request.fileID] = why
                inARow += 1
            }
        }
        if let mapping, !landed.isEmpty {
            result.mappingPath = writeMapping(mapping, landed: landed, runID: runID, tx: result)
        }
        store.finishRun(id: runID, now: now().timeIntervalSince1970)
        return result
    }

    // MARK: mapping.txt

    /// `mapping.txt` in the first place's folder, written by Swift from the run. A second run never overwrites it: the name counts up (`mapping-2.txt`).
    /// The file is created exclusively, and it is journaled as a file the run made, so Undo Run sends it to the Trash with the rest.
    private func writeMapping(_ job: FilerMappingJob, landed: [(item: FilerApplyItem, moved: FilerMoved)], runID: Int64, tx result: FilerApplyResult) -> String? {
        var rows: [FilerPlanRow] = []
        for entry in landed {
            let request = entry.item.request
            var row = FilerPlanRow(fileID: request.fileID, fromPath: request.fromPath, originalName: (request.fromPath as NSString).lastPathComponent, doing: .place, placeKey: job.placeKey,
                                   folder: request.folder, name: request.name, directory: (entry.moved.destination as NSString).deletingLastPathComponent, destination: entry.moved.destination)
            row.summary = entry.item.description
            row.why = job.reasons[request.fileID] ?? ""
            rows.append(row)
        }
        let text = FilerMappingText.render(rows: rows, notes: job.notes, placeNames: [job.placeKey: (job.placePath as NSString).lastPathComponent])
        var n = 1
        while n < 10_000 {
            let name = n == 1 ? "mapping.txt" : "mapping-\(n).txt"
            let path = job.placePath + "/" + name
            let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
            if descriptor >= 0 {
                let data = Array(text.utf8)
                let wrote = data.withUnsafeBufferPointer { write(descriptor, $0.baseAddress, $0.count) }
                close(descriptor)
                guard wrote == data.count else { return nil }
                // Journaled as made by this run, so Undo Run can send it to the Trash. Its row is not a file of Library's.
                let op = LuskoRuleJournalOp(kind: .copy, from: nil, to: path, fileKey: probe.fileKey(path))
                let journal = LuskoRuleTransaction(id: UUID().uuidString, setID: "filer", ruleID: "filer", ruleName: "mapping", at: now(), path: path, fileKey: op.fileKey ?? "", ops: [op], error: nil, batchID: String(runID))
                let request = FilerMoveRequest(fileID: 0, fromPath: path, fileKey: "", forHash: "", contentSHA: nil, placePath: job.placePath, folder: "", name: name, op: .copy)
                var record = FilerRunFileTx(request: request)
                record.journal = journal
                _ = try? store.addRunFile(runID: runID, fileID: 0, name: name, description: LuskoToolWords.text("The list of what this run did"), fromPath: path, toPath: path, op: "mapping", tx: record, state: "done",
                                          now: now().timeIntervalSince1970)
                return path
            }
            if errno != EEXIST { return nil }
            n += 1
        }
        return nil
    }

    // MARK: undo and redo

    /// Reverses every file of a run that is still as the run left it, newest first. Nothing is guessed: each file is checked by identity at the moment.
    func undo(runID: Int64) -> FilerUndoReport {
        var report = FilerUndoReport()
        var made = Set<String>()
        for file in store.runFiles(runID: runID).reversed() where file.state == "done" {
            guard let tx = file.decoded, let journal = tx.journal else { continue }
            made.formUnion(tx.createdFolders)
            var undone = true
            for op in journal.ops.reversed() {
                switch LuskoRuleUndo.decide(op, probe: probe) {
                case .notUndoable: break
                case .skip(let why):
                    undone = false
                    report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: op.to ?? file.toPath, words: Self.blockedWords(op, why: why), missingFolder: nil))
                case .perform(.move(let from, let to)):
                    // `to` is where the file belongs again. Its folder must still be there: Undo does not make folders.
                    let parent = (to as NSString).deletingLastPathComponent
                    guard FilerDiscovery.isDirectory(parent) else {
                        undone = false
                        report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: from, words: String(format: LuskoToolWords.text("Can't put this back: the folder %@ is gone."), "\((parent as NSString).lastPathComponent)"), missingFolder: parent))
                        continue
                    }
                    if FilerDiscovery.exists(to), !FilerPlanner.sameFile(from, to) {
                        undone = false
                        report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: from, words: String(format: LuskoToolWords.text("Can't put this back: something is already named %@ there."), "\((to as NSString).lastPathComponent)"), missingFolder: nil))
                        continue
                    }
                    do { try FileManager.default.moveItem(atPath: from, toPath: to) } catch {
                        // macOS guards the Trash: a refusal there is asked of Finder, which may take a file out of it. Anything else is a plain failure.
                        if FilerTrashPolicy.isInATrash(from), FilerTrashRestore.isPermissionRefusal(error) {
                            if case .failure(let words) = restoreViaFinder(from, to) {
                                undone = false
                                report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: from, words: words, missingFolder: nil))
                            }
                        } else {
                            undone = false
                            report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: from, words: String(format: LuskoToolWords.text("Can't put this back: %@."), "\(error.localizedDescription)"), missingFolder: nil))
                        }
                    }
                case .perform(.trash(let path)):
                    var landed: NSURL?
                    do {
                        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &landed)
                        report.trashed.append((landed as URL?)?.path ?? path)
                    } catch {
                        undone = false
                        report.blocked.append(FilerBlockedUndo(runFileID: file.id, path: path, words: String(format: LuskoToolWords.text("Can't remove this copy: %@."), "\(error.localizedDescription)"), missingFolder: nil))
                    }
                case .perform:
                    break
                }
            }
            if undone {
                store.settleRunFile(id: file.id, state: "undone", now: now().timeIntervalSince1970)
                if file.op != "mapping" { report.restored += 1 }
                if file.fileID != 0 { store.fileRestored(fileID: file.fileID, path: tx.request.op == .copy ? file.toPath : tx.request.fromPath, folderID: tx.folderID, op: tx.request.op) }
            }
        }
        // Folders the run made, empty again: listed, shallowest first, and left alone.
        for folder in made.sorted(by: { $0.count < $1.count }) where FilerDiscovery.isDirectory(folder) {
            if let inside = try? FileManager.default.contentsOfDirectory(atPath: folder), inside.isEmpty { report.emptyFolders.append(folder) }
        }
        return report
    }

    static var notInTheTrash: String { LuskoToolWords.text("Can't put this back: it is no longer in the Trash.") }

    /// The words for a file Undo cannot restore. A file Filer sent to the Trash that is not there any more (emptied, or taken out) says so in the Trash's own terms.
    static func blockedWords(_ op: LuskoRuleJournalOp, why: String) -> String {
        if op.kind == .trash, let to = op.to, !FilerDiscovery.exists(to) { return notInTheTrash }
        return why.prefix(1).uppercased() + why.dropFirst() + "."
    }

    /// What Undo could do for this file right now, for History to draw. Reads the disk; changes nothing.
    func undoStatus(of file: FilerRunFile) -> String? {
        guard file.state == "done", let journal = file.decoded?.journal else { return nil }
        for op in journal.ops.reversed() {
            switch LuskoRuleUndo.decide(op, probe: probe) {
            case .skip(let why): return Self.blockedWords(op, why: why)
            case .perform(.move(_, let to)):
                let parent = (to as NSString).deletingLastPathComponent
                if !FilerDiscovery.isDirectory(parent) { return String(format: LuskoToolWords.text("Can't put this back: the folder %@ is gone."), "\((parent as NSString).lastPathComponent)") }
            default: break
            }
        }
        return nil
    }

    // MARK: a run cut short

    /// Files written `planned` whose run never wrote the result: the disk says what happened. Both paths are looked at, by identity.
    @discardableResult
    func settleInterrupted() -> Int {
        var settled = 0
        for file in store.plannedRunFiles() {
            settled += 1
            if file.op == "note" { settleInterruptedNote(file); continue }
            guard let tx = file.decoded else {
                store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed while this was moving, and what happened could not be told."), now: now().timeIntervalSince1970)
                continue
            }
            let request = tx.request
            let target = file.toPath.isEmpty ? request.destination : file.toPath
            let source = FilerDiscovery.facts(forPath: request.fromPath)
            let landed = FilerDiscovery.facts(forPath: target)
            if file.op == "trash" {
                // The Trash's own folder is not searched: a file that is not where it was is somewhere Filer cannot tell, and the words say where to look.
                if source?.fileKey == request.fileKey {
                    store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed before this went to the Trash. It is still where it was."), now: now().timeIntervalSince1970)
                } else {
                    store.settleRunFile(id: file.id, state: "failed", note: String(format: LuskoToolWords.text("Lusko closed while this was going to the Trash. Look in the Trash for %@."), "\(file.name)"), now: now().timeIntervalSince1970)
                }
                continue
            }
            switch request.op {
            case .move:
                if let landed, landed.fileKey == request.fileKey, source == nil {
                    finishSettled(file, tx: tx, request: request, destination: target)
                } else if source?.fileKey == request.fileKey, landed == nil {
                    store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed before this moved. It is still where it was."), now: now().timeIntervalSince1970)
                } else {
                    store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed while this was moving, and what happened could not be told. Check both places."), now: now().timeIntervalSince1970)
                }
            case .copy:
                if let landed, let source, let kept = request.contentSHA, FilerDeepExtractor.sha256(path: target, size: landed.size, limit: request.shaLimit) == kept, source.size == landed.size {
                    finishSettled(file, tx: tx, request: request, destination: target)
                } else if landed == nil {
                    store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed before this was copied."), now: now().timeIntervalSince1970)
                } else {
                    store.settleRunFile(id: file.id, state: "failed", note: LuskoToolWords.text("Lusko closed while this was being copied, and the copy could not be checked. Check both places."), now: now().timeIntervalSince1970)
                }
            }
        }
        return settled
    }

    private func finishSettled(_ file: FilerRunFile, tx: FilerRunFileTx, request: FilerMoveRequest, destination: String) {
        let kind: LuskoRuleJournalOp.Kind = request.op == .move ? .move : .copy
        let op = LuskoRuleJournalOp(kind: kind, from: request.fromPath, to: destination, fileKey: probe.fileKey(destination))
        var next = tx
        next.journal = LuskoRuleTransaction(id: UUID().uuidString, setID: "filer", ruleID: "filer", ruleName: "recovered", at: now(), path: request.fromPath, fileKey: request.fileKey, ops: [op], error: nil,
                                            batchID: String(file.runID), createdFolders: tx.createdFolders)
        store.settleRunFile(id: file.id, state: "done", tx: next, note: LuskoToolWords.text("Lusko closed after this moved; it was found where it should be."), toPath: destination, now: now().timeIntervalSince1970)
        store.fileMoved(fileID: request.fileID, destination: destination, op: request.op, now: now().timeIntervalSince1970)
    }

    /// The requests of a run's undone files again, for Redo. Each is checked as new: the file must be where it was and as it was. A file that went to the Trash is not redone: the
    /// Trash needs a fresh click on a fresh listing.
    func redoItems(runID: Int64) -> [FilerApplyItem] {
        store.runFiles(runID: runID).filter { $0.state == "undone" && $0.op != "mapping" && $0.op != "trash" }.compactMap { file in
            guard let tx = file.decoded else { return nil }
            var request = tx.request
            // The file's identity now is whatever is at its old place.
            guard let facts = FilerDiscovery.facts(forPath: request.fromPath) else { return nil }
            request.fileKey = facts.fileKey
            request.forHash = FilerExtractor.hash(size: facts.size, modified: facts.modified)
            return FilerApplyItem(request: request, name: file.name, description: file.description, placeName: tx.placeName, folderID: tx.folderID)
        }
    }
}

/// What `mapping.txt` is written from.
struct FilerMappingJob: Sendable {
    var placeKey: String
    var placePath: String
    var notes = FilerPlanNotes()
    var reasons: [Int64: String] = [:]
}
