// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, duplicate files: of 1 MB or more, grouped by size, then by their first and last 64 KB, then by the whole file.
// Only the last makes a group. TEST-LINKED.
//
// Clones (copies that share their space) are shown as kept and never offered: moving one frees nothing. A file with a
// resource fork is left out, because the hash does not cover it.

import Darwin
import Foundation

/// How a file shares its space on disk with others.
struct LuskoCleanupContent: Equatable, Sendable {
    /// The same for files that share their blocks.
    var identifier: Int64?
    /// Space only this file uses, when it may share the rest.
    var ownBytes: Int64?
}

struct LuskoDuplicateFinder: Sendable {
    static let minimumBytes: Int64 = 1_000_000
    static let workers = 2

    var gate: LuskoCleanupGate
    var minimum = Self.minimumBytes
    var read: LuskoCleanupHash.Read = LuskoCleanupHash.system
    var content: @Sendable (String) -> LuskoCleanupContent = { LuskoDuplicateFinder.content($0) }

    /// The groups and counts the reading threads have ready for the caller's thread.
    private final class Work: @unchecked Sendable {
        private let lock = NSLock()
        private var jobs: [[LuskoCleanupFile]]
        private var next = 0
        private var ready: [LuskoCleanupGroup] = []
        private var done = 0
        init(_ jobs: [[LuskoCleanupFile]]) { self.jobs = jobs }
        func take() -> [LuskoCleanupFile]? {
            lock.lock(); defer { lock.unlock() }
            guard next < jobs.count else { return nil }
            next += 1
            return jobs[next - 1]
        }
        func finished(_ count: Int, _ groups: [LuskoCleanupGroup]) {
            lock.lock(); done += count; ready += groups; lock.unlock()
        }
        func drain() -> (groups: [LuskoCleanupGroup], done: Int) {
            lock.lock(); defer { lock.unlock() }
            let groups = ready
            ready = []
            return (groups, done)
        }
    }

    /// Blocking. `found` and `progress` run on the caller's thread while two other threads read. `onWorker` runs first on
    /// each of them (tests).
    func find(_ files: [LuskoCleanupFile], cancel: LuskoDUCancel, onWorker: @escaping @Sendable () -> Void = {},
              progress: (Int, Int) -> Void = { _, _ in }, found: ([LuskoCleanupGroup]) -> Void) {
        let sizes = Dictionary(grouping: files.filter { $0.stat.size >= minimum }, by: \.stat.size)
        // Largest first: those free the most.
        let jobs = sizes.filter { $0.value.count > 1 }.sorted { $0.key > $1.key }.map(\.value)
        let total = jobs.reduce(0) { $0 + $1.count }
        guard total > 0 else { return }
        let work = Work(jobs)
        let reading = DispatchGroup()
        for _ in 0..<Self.workers {
            reading.enter()
            let thread = Thread {
                LuskoCleanupThreads.forbidDownloads()
                onWorker()
                while !cancel.isCancelled, let job = work.take() {
                    work.finished(job.count, autoreleasepool { copies(job, cancel: cancel) })
                }
                reading.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        var over = false
        while !over {
            over = reading.wait(timeout: .now() + 0.2) == .success
            let now = work.drain()
            if !now.groups.isEmpty { found(now.groups) }
            progress(now.done, total)
        }
    }

    /// The copies among files of one size.
    private func copies(_ files: [LuskoCleanupFile], cancel: LuskoDUCancel) -> [LuskoCleanupGroup] {
        let allowed = files.compactMap { file -> LuskoCleanupFile? in
            guard !cancel.isCancelled, case .success(let stat) = gate.check(file.path), stat.size == file.stat.size,
                  !Self.hasResourceFork(file.path) else { return nil }
            return LuskoCleanupFile(path: file.path, stat: stat)
        }
        guard allowed.count > 1 else { return [] }
        return alike(allowed) { LuskoCleanupHash.ends($0, cancel: cancel, read: read) }.flatMap { near in
            alike(near.files) { LuskoCleanupHash.full($0, cancel: cancel, read: read) }.map { group(of: $0.files, hash: $0.hash) }
        }
    }

    /// The sets of two or more that `hash` cannot tell apart. A file that cannot be read is in none.
    private func alike(_ files: [LuskoCleanupFile], _ hash: (String) -> String?) -> [(hash: String, files: [LuskoCleanupFile])] {
        var sets: [String: [LuskoCleanupFile]] = [:]
        for file in files {
            guard let value = hash(file.path) else { continue }
            sets[value, default: []].append(file)
        }
        return sets.filter { $0.value.count > 1 }.sorted { $0.key < $1.key }.map { (hash: $0.key, files: $0.value) }
    }

    private func group(of files: [LuskoCleanupFile], hash: String) -> LuskoCleanupGroup {
        let contents = files.map { content($0.path) }
        var sharing: [Int64: Int] = [:]
        for identifier in contents.compactMap(\.identifier) { sharing[identifier, default: 0] += 1 }
        let rows = zip(files, contents).sorted { keeps($0.0, before: $1.0) }.map { file, content in
            var row = LuskoCleanupRow(path: file.path, identity: file.stat.identity,
                                      bytes: min(content.ownBytes ?? file.stat.allocated, file.stat.allocated), days: nil,
                                      synced: LuskoCleanupRow.isSynced(file.path))
            if let identifier = content.identifier, sharing[identifier, default: 0] > 1 { row.offered = false }
            return row
        }
        var group = LuskoCleanupGroup(rows: rows)
        group.sha = hash
        return group
    }

    /// Which copy to suggest keeping: outside Downloads and Desktop, then without "copy" or "(2)" in its name, then the
    /// oldest, then path order.
    private func keeps(_ first: LuskoCleanupFile, before second: LuskoCleanupFile) -> Bool {
        let passing = [first, second].map { isPassingPlace($0.path) }
        if passing[0] != passing[1] { return !passing[0] }
        let named = [first, second].map { Self.isNamedAsCopy($0.path) }
        if named[0] != named[1] { return !named[0] }
        let dates = [first, second].map { ($0.stat.modifiedSeconds, $0.stat.modifiedNanos) }
        if dates[0] != dates[1] { return dates[0] < dates[1] }
        return first.path < second.path
    }

    private func isPassingPlace(_ path: String) -> Bool {
        ["/Downloads/", "/Desktop/"].contains { path.hasPrefix(gate.home + $0) }
    }

    static func isNamedAsCopy(_ path: String) -> Bool {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        return stem.range(of: #"(\bcopy( \d+)?|\(\d+\))$"#, options: .regularExpression) != nil
    }

    static func hasResourceFork(_ path: String) -> Bool {
        getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    static func content(_ path: String) -> LuskoCleanupContent {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileContentIdentifierKey, .mayShareFileContentKey])
        let identifier = values?.fileContentIdentifier.map { Int64($0) }
        return LuskoCleanupContent(identifier: identifier, ownBytes: values?.mayShareFileContent == true ? privateSize(path) : nil)
    }

    /// `ATTR_CMNEXT_PRIVATESIZE`: what removing this file alone would free.
    private static func privateSize(_ path: String) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer is its own length in four bytes, then the size.
        var answer = [UInt8](repeating: 0, count: 12)
        let done = answer.withUnsafeMutableBytes {
            getattrlist(path, &request, $0.baseAddress!, $0.count, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW))
        }
        guard done == 0 else { return nil }
        return answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
    }
}
