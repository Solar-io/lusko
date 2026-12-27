// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the pass: moving the ticked files to the Trash, the record of where each one landed, and Undo. The Cleaner's own
// items share that record when a person cleans them. TEST-LINKED.
//
// The move is `FilerMover.trash` (identity, size and time rechecked, placeholders refused, the system's Trash call, arrival
// confirmed). The gate is asked again right before it. Nothing here erases a person's file, and Undo never writes onto an
// existing path or makes a folder.

import Darwin
import Foundation

/// One moved file, as a line of the record.
struct LuskoCleanupMoved: Codable, Equatable, Sendable {
    var from: String
    var to: String
    var fileKey: String?
    var bytes: Int64

    var name: String { (from as NSString).lastPathComponent }
}

/// The last pass, kept so Undo survives a restart: one private file, a line added per moved file, replaced by the next pass.
struct LuskoCleanupRecord: Sendable {
    var url: URL

    static var standard: LuskoCleanupRecord {
        LuskoCleanupRecord(url: LuskoConfigPaths.containerURL.appendingPathComponent("cleanup-undo.jsonl"))
    }

    func load() -> [LuskoCleanupMoved] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(LuskoCleanupMoved.self, from: Data($0.utf8)) }
    }

    /// True when the record can be written, asked before anything is moved.
    func canWrite() -> Bool {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) { return FileManager.default.isWritableFile(atPath: url.path) }
        return FilerDiscovery.isDirectory(folder.path) && FileManager.default.isWritableFile(atPath: folder.path)
    }

    /// Writes the whole record, replacing what was there.
    @discardableResult
    func replace(with entries: [LuskoCleanupMoved]) -> Bool {
        let encoder = JSONEncoder()
        var data = Data()
        for entry in entries {
            guard let line = try? encoder.encode(entry) else { return false }
            data += line + Data("\n".utf8)
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return false
        }
        chmod(url.path, 0o600)
        return true
    }

    func append(_ entry: LuskoCleanupMoved) -> Bool {
        guard let line = try? JSONEncoder().encode(entry), let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: line + Data("\n".utf8))
        } catch {
            return false
        }
        return true
    }
}

/// What a person's Cleaner pass moved, as far as Undo is concerned.
struct LuskoCleanupCleanerNote: Equatable, Sendable {
    /// Listed in the record, so Undo can put them back.
    var recorded = 0
    /// Moved through Finder's administrator prompt, which does not say where they landed.
    var administrator = 0
    /// Moved, but the record could not be written.
    var unrecorded = 0
}

/// The record side of one pass over the Cleaner's own items, which `JunkCleaner` moves itself. Only a person's clean makes one:
/// a scheduled clean has no Undo and leaves the last record as it is.
struct LuskoCleanupCleanerPass {
    var record: LuskoCleanupRecord
    private(set) var note = LuskoCleanupCleanerNote()
    private var writeFailed = false

    init(record: LuskoCleanupRecord) {
        self.record = record
        _ = record.canWrite() // makes the folder
    }

    /// Where an item is and which one it is, read before the move takes it away.
    static func place(_ url: URL) -> (from: String, fileKey: String?) {
        let folder = FilerDiscovery.realPath(url.deletingLastPathComponent().path)
        let path = (folder as NSString).appendingPathComponent(url.lastPathComponent)
        return (path, LuskoRuleLiveProbe().fileKey(path))
    }

    /// False when the record would not take it.
    @discardableResult
    mutating func moved(_ place: (from: String, fileKey: String?), to: URL?, bytes: Int64) -> Bool {
        guard let to, !writeFailed else {
            note.unrecorded += 1
            return to == nil
        }
        let entry = LuskoCleanupMoved(from: place.from, to: to.path, fileKey: place.fileKey, bytes: bytes)
        // The first item that moves replaces the last pass's record.
        if note.recorded == 0 ? record.replace(with: [entry]) : record.append(entry) {
            note.recorded += 1
        } else {
            writeFailed = true
            note.unrecorded += 1
            return false
        }
        return true
    }

    /// The one the record refused was put back where it was.
    mutating func returned() { note.unrecorded -= 1 }

    mutating func movedByAdministrator() { note.administrator += 1 }

    func finish(emptiedTrash: Bool) {
        guard note.recorded == 0 else { return }
        if note.administrator + note.unrecorded > 0 {
            // This is the last pass now, and Undo must not offer the one before it in its place.
            try? FileManager.default.removeItem(at: record.url)
        } else if emptiedTrash {
            // Emptying is permanent: what it erased is no longer offered.
            let entries = record.load()
            let kept = entries.filter { entry in
                var info = stat()
                return !(lstat(entry.to, &info) != 0 && errno == ENOENT)
            }
            if kept != entries { record.replace(with: kept) }
        }
    }
}

enum LuskoCleanupLeftReason: Equatable, Sendable {
    /// The gate said no.
    case refused(LuskoCleanupRefusal)
    /// macOS did not move it; it is where it was.
    case moveFailed
    /// It left its place, but was not found in the Trash.
    case unconfirmed
    /// The record of an earlier move could not be written, so this one was not tried.
    case noRecord
    /// Its group has nothing unticked, and one has to stay.
    case lastCopy
    /// The file that was to be kept is gone or has changed, so its group was left alone.
    case keeperLost
}

struct LuskoCleanupLeft: Equatable, Sendable {
    var path: String
    var reason: LuskoCleanupLeftReason
}

/// Why a whole pass did not start.
enum LuskoCleanupPassRefusal: Equatable, Sendable {
    /// Emptying the Trash erases for good, so it never shares a pass with files that must be undoable.
    case emptiesTrash
    case noRecord
}

struct LuskoCleanupPassResult: Equatable, Sendable {
    var moved: [LuskoCleanupMoved] = []
    var left: [LuskoCleanupLeft] = []
    var refused: LuskoCleanupPassRefusal?

    var bytes: Int64 { moved.reduce(0) { $0 + $1.bytes } }
}

struct LuskoCleanupTrash: Sendable {
    var gate: LuskoCleanupGate
    var record: LuskoCleanupRecord
    var mover: any FilerMoving = FilerMover()
    /// A finder's own last question, asked with the gate's.
    var allows: @Sendable (String) -> Bool = { _ in true }
    /// The whole file's hash, or nil when it cannot all be read.
    var hash: @Sendable (String) -> String? = { LuskoCleanupHash.full($0, cancel: LuskoDUCancel()) }

    private struct Step {
        var row: LuskoCleanupRow
        /// Which group it came from; nil for a file on its own.
        var group: Int?
    }

    /// One failed file never stops the pass. `progress` is told how many have been dealt with.
    /// `earlier` is what the Cleaner's part of the same pass recorded: these files join it, and when it could not all be
    /// written, none of them is moved. From a group only ticked files move, and only while one of the others is still there.
    func run(_ rows: [LuskoCleanupRow], groups: [LuskoCleanupGroup] = [], emptiesTrash: Bool, approval: PersonApproval,
             after earlier: LuskoCleanupCleanerNote = LuskoCleanupCleanerNote(),
             progress: (Int) -> Void = { _ in }) -> LuskoCleanupPassResult {
        var result = LuskoCleanupPassResult()
        let grouped = Set(groups.flatMap { $0.rows.map(\.path) })
        var steps: [Step] = []
        for row in rows {
            // A file that belongs to a group only ever moves as part of it.
            if grouped.contains(row.path) {
                result.left.append(LuskoCleanupLeft(path: row.path, reason: .lastCopy))
            } else {
                steps.append(Step(row: row, group: nil))
            }
        }
        for (index, group) in groups.enumerated() {
            let ticked = group.rows.filter { $0.include && $0.offered }
            if !group.rows.contains(where: { !$0.include }) {
                result.left += ticked.map { LuskoCleanupLeft(path: $0.path, reason: .lastCopy) }
            } else {
                steps += ticked.map { Step(row: $0, group: index) }
            }
        }
        guard !steps.isEmpty else { return result }
        if emptiesTrash {
            result.refused = .emptiesTrash
            return result
        }
        guard record.canWrite(), earlier.unrecorded == 0 else {
            result.refused = .noRecord
            return result
        }
        LuskoCleanupThreads.forbidDownloads()
        // The scan may have been stopped before it compared these. Ticked copies of one another never all go.
        let held = lastOfEach(steps.filter { $0.group == nil }.map(\.row))
        if !held.isEmpty {
            steps.removeAll { step in step.group == nil && held.contains(step.row.path) }
            result.left += held.sorted().map { LuskoCleanupLeft(path: $0, reason: .lastCopy) }
        }
        var keepers: [Int: LuskoCleanupRow] = [:]
        var lost: Set<Int> = []
        for (index, step) in steps.enumerated() {
            defer { progress(index + 1) }
            let row = step.row
            func leave(_ reason: LuskoCleanupLeftReason) { result.left.append(LuskoCleanupLeft(path: row.path, reason: reason)) }
            var keeper: LuskoCleanupRow?
            if let group = step.group {
                // Picked when its group is reached: the first unticked file that is still what the scan saw.
                if keepers[group] == nil, !lost.contains(group) {
                    keepers[group] = groups[group].rows.first { !$0.include && isStill($0) && isSame($0, groups[group].sha) }
                }
                keeper = lost.contains(group) ? nil : keepers[group]
                guard keeper != nil else {
                    lost.insert(group)
                    leave(.keeperLost)
                    continue
                }
            }
            if case .failure(let why) = gate.check(row.path, expected: row.identity) {
                leave(.refused(why))
                continue
            }
            if !allows(row.path) {
                leave(.refused(.changed))
                continue
            }
            if let group = step.group, !isSame(row, groups[group].sha) {
                leave(.refused(.changed))
                continue
            }
            // Looked at again just before the move.
            if let group = step.group, let keeper, !isStill(keeper) || isSameFile(keeper, row) {
                lost.insert(group)
                leave(.keeperLost)
                continue
            }
            let request = FilerMoveRequest(fileID: 0, fromPath: row.path, fileKey: row.identity.fileKey, forHash: row.identity.forHash,
                                           contentSHA: nil, placePath: (row.path as NSString).deletingLastPathComponent,
                                           folder: "", name: row.name, op: .move, shaLimit: 0)
            switch mover.trash(request, approval: approval) {
            case .moved(let done):
                let entry = LuskoCleanupMoved(from: row.path, to: done.destination, fileKey: done.op.fileKey, bytes: row.bytes)
                if let group = step.group, let keeper, !isStill(keeper) {
                    // The file to keep vanished in that instant, so the one just moved goes back.
                    lost.insert(group)
                    if (try? FileManager.default.moveItem(atPath: entry.to, toPath: entry.from)) != nil {
                        leave(.keeperLost)
                        continue
                    }
                }
                // The first item of a pass that actually moves replaces the record, so a pass that moves nothing keeps the last Undo.
                let kept = result.moved.isEmpty && earlier.recorded == 0 ? record.replace(with: [entry]) : record.append(entry)
                if !kept {
                    // Without a record there is no Undo (a full disk can do this), so this file goes straight back and
                    // nothing more is moved. `moveItem` never replaces what is at the original place.
                    let back = (try? FileManager.default.moveItem(atPath: entry.to, toPath: entry.from)) != nil
                    if !back { result.moved.append(entry) }
                    result.left += steps.dropFirst(back ? index : index + 1).map { LuskoCleanupLeft(path: $0.row.path, reason: .noRecord) }
                    return result
                }
                result.moved.append(entry)
            case .refused:
                leave(.refused(.changed))
            case .failed:
                leave(LuskoCleanupStat.read(row.path) == nil ? .unconfirmed : .moveFailed)
            }
        }
        return result
    }

    /// The file is where the scan saw it, unchanged and still allowed.
    private func isStill(_ row: LuskoCleanupRow) -> Bool {
        if case .success = gate.check(row.path, expected: row.identity) { return true }
        return false
    }

    /// For duplicates, the file is read again in full and must still be the copy the scan saw.
    private func isSame(_ row: LuskoCleanupRow, _ sha: String?) -> Bool {
        sha == nil || hash(row.path) == sha
    }

    /// One path out of every set of identical files among these, so that one of the set stays.
    private func lastOfEach(_ rows: [LuskoCleanupRow]) -> Set<String> {
        var held: Set<String> = []
        for sized in Dictionary(grouping: rows, by: \.identity.size).values where sized.count > 1 {
            var seen: [String: [String]] = [:]
            for row in sized {
                if let value = hash(row.path) { seen[value, default: []].append(row.path) }
            }
            held.formUnion(seen.values.filter { $0.count > 1 }.compactMap(\.last))
        }
        return held
    }

    private func isSameFile(_ first: LuskoCleanupRow, _ second: LuskoCleanupRow) -> Bool {
        first.identity.device == second.identity.device && first.identity.inode == second.identity.inode
    }
}

enum LuskoCleanupUndoReason: Equatable, Sendable {
    /// Something is at the original place now.
    case occupied
    /// The folder it came from is gone; it is not made again.
    case folderGone(String)
    /// It is no longer in the Trash.
    case emptied
    /// What is in the Trash under that name is not the file that was moved.
    case replaced
    /// macOS would not let it out of the Trash, and Finder did not either.
    case blocked
    case failed
}

struct LuskoCleanupKept: Equatable, Sendable {
    var entry: LuskoCleanupMoved
    var reason: LuskoCleanupUndoReason
}

struct LuskoCleanupUndoResult: Equatable, Sendable {
    var restored: [LuskoCleanupMoved] = []
    /// Still listed in the record, so Undo can be tried again.
    var kept: [LuskoCleanupKept] = []
}

struct LuskoCleanupUndo: Sendable {
    var record: LuskoCleanupRecord
    var move: @Sendable (String, String) throws -> Void = { try FileManager.default.moveItem(atPath: $0, toPath: $1) }
    var finder: @Sendable (String, String) -> FilerTrashRestore.Result = { FilerTrashRestore.finderMove(from: $0, to: $1) }

    func run() -> LuskoCleanupUndoResult {
        var result = LuskoCleanupUndoResult()
        // Newest first: a folder moved after something inside it has to be back before that can return to it.
        for entry in record.load().reversed() {
            if let why = restore(entry) {
                result.kept.append(LuskoCleanupKept(entry: entry, reason: why))
            } else {
                result.restored.append(entry)
            }
        }
        result.restored.reverse()
        result.kept.reverse()
        // What the Trash no longer holds can never come back; everything else stays listed for another try.
        record.replace(with: result.kept.filter { $0.reason != .emptied }.map(\.entry))
        return result
    }

    /// Nil when the file is back where it was.
    private func restore(_ entry: LuskoCleanupMoved) -> LuskoCleanupUndoReason? {
        var info = stat()
        if lstat(entry.to, &info) != 0, errno == ENOENT { return .emptied }
        let folder = (entry.from as NSString).deletingLastPathComponent
        // Gone, or now reached through a link: moving there would put the file somewhere else.
        guard FilerDiscovery.isDirectory(folder), FilerDiscovery.realPath(folder) == folder else { return .folderGone(folder) }
        let probe = LuskoRuleLiveProbe()
        let op = LuskoRuleJournalOp(kind: .trash, from: entry.from, to: entry.to, fileKey: entry.fileKey)
        guard case .perform = LuskoRuleUndo.decide(op, probe: probe) else {
            return probe.exists(entry.from) ? .occupied : .replaced
        }
        do {
            try move(entry.to, entry.from)
            return nil
        } catch {
            guard FilerTrashRestore.isPermissionRefusal(error), FilerTrashPolicy.isInATrash(entry.to) else { return .failed }
            return finder(entry.to, entry.from) == .restored ? nil : .blocked
        }
    }
}
