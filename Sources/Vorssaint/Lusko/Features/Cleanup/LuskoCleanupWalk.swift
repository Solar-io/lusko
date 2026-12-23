// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the walk: one pass over the visible folders of the home folder that every finder is fed from. TEST-LINKED.
//
// Skipped whole: ~/Library, ~/Applications, hidden items and every Trash, packages and libraries, code projects (a folder
// below home holding `.git`, and any `node_modules`), placeholder folders and other volumes. Links are never followed:
// every folder is opened by descriptor with O_NOFOLLOW and its children read with fstatat, the Disk Usage scanner's
// pattern. It reads names and `stat` only, never a file's contents.
//
// Each top-level folder is walked under `FilerStallGuard`: the first look into Desktop, Documents or Downloads waits for
// the person to answer macOS, and an unanswered question must not hang the scan or Stop.

import Darwin
import Foundation

/// One regular file the walk met.
struct LuskoCleanupFile: Equatable, Sendable {
    var path: String
    var stat: LuskoCleanupStat
}

struct LuskoCleanupWalkResult: Equatable, Sendable {
    /// Files looked at.
    var checked = 0
    /// Folders macOS would not let the app read, relative to home.
    var denied: [String] = []
    /// Folders that never answered.
    var stalled: [String] = []
    /// True when Stop ended it.
    var stopped = false
}

enum LuskoCleanupWalk {
    static let skippedAtHome: Set<String> = ["library", "applications"]
    private static let maxDepth = 128

    /// What the walking thread has seen; shared with the caller's thread.
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var checked = 0
        private var denied: [String] = []
        func count() { lock.lock(); checked += 1; lock.unlock() }
        func refused(_ path: String) { lock.lock(); denied.append(path); lock.unlock() }
        var now: (checked: Int, denied: [String]) { lock.lock(); defer { lock.unlock() }; return (checked, denied) }
    }

    private struct Job: Sendable {
        let home: String
        let device: Int64
        let cancel: LuskoDUCancel
        let tally: Tally
        let visit: @Sendable (LuskoCleanupFile) -> Void
    }

    /// Blocking: call off the main thread. `visit` runs on the walking threads. `tick` runs on the caller's thread while the
    /// walk goes on, with the number of files looked at. `onWorker` runs first on each walking thread (tests).
    static func run(home rawHome: String, cancel: LuskoDUCancel, stallAfter: TimeInterval = 90,
                    onWorker: @escaping @Sendable () -> Void = {},
                    visit: @escaping @Sendable (LuskoCleanupFile) -> Void,
                    tick: (Int) -> Void = { _ in }) -> LuskoCleanupWalkResult {
        let home = FilerDiscovery.realPath(rawHome)
        let tally = Tally()
        var result = LuskoCleanupWalkResult()
        LuskoCleanupThreads.forbidDownloads()
        onWorker()
        guard let homeStat = LuskoCleanupStat.read(home), homeStat.isFolder else { return result }
        let job = Job(home: home, device: homeStat.device, cancel: cancel, tally: tally, visit: visit)

        var folders: [String] = []
        let descriptor = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if descriptor >= 0, let names = entries(of: descriptor) {
            for name in names {
                guard !cancel.isCancelled, let found = child(descriptor, name) else { continue }
                if found.isFolder {
                    if !skippedAtHome.contains(name.lowercased()), enters(name, path: home + "/" + name, found, job) { folders.append(name) }
                } else if found.isRegularFile, !found.isHidden {
                    tally.count()
                    visit(LuskoCleanupFile(path: home + "/" + name, stat: found))
                }
            }
        } else {
            result.denied = ["~"]
        }
        if descriptor >= 0 { close(descriptor) }
        tick(tally.now.checked)

        for name in folders.sorted() {
            if cancel.isCancelled { break }
            let outcome = FilerStallGuard.run(stallAfter: stallAfter, tick: {
                tick(tally.now.checked)
                return !cancel.isCancelled
            }) { sign -> Bool in
                LuskoCleanupThreads.forbidDownloads()
                onWorker()
                walk(job.home + "/" + name, depth: 1, sign: sign, job: job)
                return true
            }
            if outcome.stalled { result.stalled.append(name) }
        }
        let seen = tally.now
        result.checked = seen.checked
        result.denied += seen.denied.sorted()
        result.stopped = cancel.isCancelled
        tick(seen.checked)
        return result
    }

    private static func enters(_ name: String, path: String, _ found: LuskoCleanupStat, _ job: Job) -> Bool {
        !found.isHidden && !found.isPlaceholder && found.device == job.device && name != "node_modules"
            && !LuskoCleanupGate.isPackage(path: path)
    }

    private static func walk(_ path: String, depth: Int, sign: FilerStallSign, job: Job) {
        guard depth <= maxDepth, !job.cancel.isCancelled, !sign.abandoned else { return }
        sign.beat()
        let relative = String(path.dropFirst(job.home.count + 1))
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == EPERM || errno == EACCES { job.tally.refused(relative) }
            return
        }
        defer { close(descriptor) }
        // A code project: identical and old files are normal there, and removing one breaks it.
        if child(descriptor, ".git") != nil { return }
        guard let names = entries(of: descriptor) else {
            job.tally.refused(relative)
            return
        }
        for name in names {
            if job.cancel.isCancelled || sign.abandoned { return }
            sign.beat()
            guard let found = child(descriptor, name) else { continue }
            let full = path + "/" + name
            if found.isFolder {
                if enters(name, path: full, found, job) { walk(full, depth: depth + 1, sign: sign, job: job) }
            } else if found.isRegularFile, !found.isHidden {
                job.tally.count()
                job.visit(LuskoCleanupFile(path: full, stat: found))
            }
        }
    }

    private static func child(_ descriptor: Int32, _ name: String) -> LuskoCleanupStat? {
        var info = stat()
        guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return LuskoCleanupStat(info)
    }

    /// The names inside an open folder that do not start with a dot, or nil when it cannot be listed.
    private static func entries(of descriptor: Int32) -> [String]? {
        let copy = dup(descriptor)
        guard copy >= 0 else { return nil }
        guard let folder = fdopendir(copy) else {
            close(copy)
            return nil
        }
        defer { closedir(folder) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(folder) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if !name.hasPrefix(".") { names.append(name) }
            errno = 0
        }
        return errno == 0 ? names : nil
    }
}
