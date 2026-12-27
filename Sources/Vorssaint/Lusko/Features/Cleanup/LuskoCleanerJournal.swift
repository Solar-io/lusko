// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the Undo history: one private file per cleanup, the last ten kept, so Undo survives a restart. TEST-LINKED.
// Kept out of settings backup.

import Darwin
import Foundation

struct LuskoCleanerJournal: Sendable {
    static let kept = 10
    /// Posted when a cleanup was recorded by something other than the window.
    static let changed = Notification.Name("LuskoCleanerPassesChanged")

    var folder: URL
    /// The single record the Cleaner page kept before; taken in as the first cleanup.
    var legacy: URL?
    var move: @Sendable (String, String) throws -> Void = { try FileManager.default.moveItem(atPath: $0, toPath: $1) }
    var finder: @Sendable (String, String) -> FilerTrashRestore.Result = { FilerTrashRestore.finderMove(from: $0, to: $1) }

    static var standard: LuskoCleanerJournal {
        let container = LuskoConfigPaths.containerURL
        return LuskoCleanerJournal(folder: container.appendingPathComponent("cleanup-undo", isDirectory: true),
                                   legacy: container.appendingPathComponent("cleanup-undo.jsonl"))
    }

    private struct File {
        var url: URL
        var id: UUID
        var date: Date
        var job: LuskoCleanerJob
    }

    /// `<milliseconds>_<job>_<id>.jsonl`, newest first.
    private func files() -> [File] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { url in
            guard url.pathExtension == "jsonl" else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_").map(String.init)
            guard parts.count == 3, let stamp = Int64(parts[0]), let job = LuskoCleanerJob(rawValue: parts[1]),
                  let id = UUID(uuidString: parts[2]) else { return nil }
            return File(url: url, id: id, date: Date(timeIntervalSince1970: Double(stamp) / 1000), job: job)
        }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id.uuidString > $1.id.uuidString }
    }

    private func url(job: LuskoCleanerJob, id: UUID, date: Date) -> URL {
        folder.appendingPathComponent("\(Int64((date.timeIntervalSince1970 * 1000).rounded()))_\(job.rawValue)_\(id.uuidString).jsonl")
    }

    private func makeFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// The record for a cleanup about to start. Nothing is on disk until something is recorded.
    func newRecord(job: LuskoCleanerJob, date: Date = Date()) -> (id: UUID, record: LuskoCleanupRecord) {
        makeFolder()
        let id = UUID()
        return (id, LuskoCleanupRecord(url: url(job: job, id: id, date: date)))
    }

    func importLegacy() {
        guard let legacy, FileManager.default.fileExists(atPath: legacy.path) else { return }
        let entries = LuskoCleanupRecord(url: legacy).load()
        guard !entries.isEmpty else { return }
        makeFolder()
        let date = (try? legacy.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        let job: LuskoCleanerJob = entries.allSatisfy { $0.from.contains("/Library/") } ? .junk : .large
        try? FileManager.default.moveItem(at: legacy, to: url(job: job, id: UUID(), date: date))
    }

    /// Newest first.
    func passes() -> [LuskoCleanerPass] {
        files().compactMap { file in
            let entries = LuskoCleanupRecord(url: file.url).load()
            guard !entries.isEmpty else { return nil }
            return LuskoCleanerPass(id: file.id, date: file.date, job: file.job, count: entries.count,
                                    bytes: entries.reduce(0) { $0 + $1.bytes })
        }
    }

    /// Removes records with nothing in them and all but the newest ten.
    func trim() {
        var held = 0
        for file in files() {
            if LuskoCleanupRecord(url: file.url).load().isEmpty || held >= Self.kept {
                try? FileManager.default.removeItem(at: file.url)
            } else {
                held += 1
            }
        }
    }

    /// After the Trash was emptied: what it no longer holds is no longer offered. An entry that cannot be looked at stays.
    func prune() {
        for file in files() {
            let record = LuskoCleanupRecord(url: file.url)
            let entries = record.load()
            let held = entries.filter { entry in
                var info = stat()
                return !(lstat(entry.to, &info) != 0 && errno == ENOENT)
            }
            if held != entries { record.replace(with: held) }
        }
        trim()
    }

    /// What Finder just erased from a folder Lusko may not look into is no longer offered.
    func forget(inside folder: String) {
        for file in files() {
            let record = LuskoCleanupRecord(url: file.url)
            let entries = record.load()
            let held = entries.filter { !$0.to.hasPrefix(folder + "/") }
            if held != entries { record.replace(with: held) }
        }
        trim()
    }

    /// Nil when there is no such cleanup. What could not be put back stays listed.
    func undo(_ id: UUID) -> LuskoCleanupUndoResult? {
        guard let file = files().first(where: { $0.id == id }) else { return nil }
        let record = LuskoCleanupRecord(url: file.url)
        let result = LuskoCleanupUndo(record: record, move: move, finder: finder).run()
        trim()
        return result
    }
}

/// What a finder moves things to the Trash with: every move is checked again and written to the cleanup's record.
final class LuskoCleanerRecordingMover: LuskoCleanerMoving, @unchecked Sendable {
    private let lock = NSLock()
    private let record: LuskoCleanupRecord
    private let rules: @Sendable () -> LuskoCleanerRuleSet?
    private let words: LuskoCleanerEngineStrings
    private let cleanup: LuskoCleanupStrings
    private let trashItem: @Sendable (String) throws -> String?
    private var stopped = false
    private var recorded = 0
    private var moved: [String] = []

    init(record: LuskoCleanupRecord, rules: @escaping @Sendable () -> LuskoCleanerRuleSet?,
         words: LuskoCleanerEngineStrings, cleanup: LuskoCleanupStrings,
         trashItem: @escaping @Sendable (String) throws -> String? = { try LuskoCleanerRecordingMover.systemTrash($0) }) {
        self.record = record
        self.rules = rules
        self.words = words
        self.cleanup = cleanup
        self.trashItem = trashItem
    }

    static func systemTrash(_ path: String) throws -> String? {
        var landed: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &landed)
        return (landed as URL?)?.path
    }

    /// Where the things that were moved came from.
    var movedPaths: [String] { lock.lock(); defer { lock.unlock() }; return moved }

    func trash(_ path: String, expected: LuskoCleanupIdentity, bytes: Int64, stillAllowed: () -> Bool) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, record.canWrite() else { return cleanup.noRecord }
        guard let now = LuskoCleanupStat.read(path) else { return cleanup.leftGone }
        guard now.identity == expected else { return cleanup.leftChanged }
        let parent = (path as NSString).deletingLastPathComponent
        guard now.mode & S_IFMT != S_IFLNK, FilerDiscovery.realPath(parent) == parent else { return cleanup.leftLink }
        guard path.split(separator: "/").count >= 3, !FilerTrashPolicy.isInATrash(path) else { return cleanup.leftNotOffered }
        guard let ruled = rules(), !ruled.keeps(path) else { return words.excluded }
        guard stillAllowed() else { return cleanup.leftChanged }
        let place = LuskoCleanupCleanerPass.place(URL(fileURLWithPath: path))
        let landed: String?
        do { landed = try trashItem(path) } catch { return cleanup.leftMoveFailed }
        guard let landed, FilerDiscovery.exists(landed) else { return cleanup.leftUnconfirmed }
        let entry = LuskoCleanupMoved(from: place.from, to: landed, fileKey: place.fileKey, bytes: bytes)
        if recorded == 0 ? record.replace(with: [entry]) : record.append(entry) {
            recorded += 1
            moved.append(path)
            return nil
        }
        // No record, no Undo: it goes straight back and nothing more is moved.
        stopped = true
        if (try? FileManager.default.moveItem(atPath: landed, toPath: path)) == nil { moved.append(path) }
        return cleanup.noRecord
    }
}
