// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the walk: one pass over the visible folders of the home folder that every finder is fed from. TEST-LINKED.
//
// Skipped whole: ~/Library, ~/Applications, hidden items and every Trash, packages and libraries, code projects (a folder
// below home holding `.git`, and any `node_modules`), Apple's music and TV libraries, placeholder folders and other volumes. Links are never followed:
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
    /// Files and whole folders the rules left out.
    var hidden: [LuskoCleanupFile] = []
    var hiddenFolders = 0
}

enum LuskoCleanupWalk {
    static let skippedAtHome: Set<String> = ["library", "applications"]
    /// Apple's music and TV libraries, relative to home. Opening one makes macOS ask for Apple Music, and a file moved
    /// out of one breaks the library, so nothing in them is looked at unless the person names the folder to scan.
    private static let mediaLibraries: Set<String> = ["music/music", "music/itunes", "movies/tv"]
    private static let maxDepth = 128

    static func isMediaLibrary(_ path: String, home: String) -> Bool {
        path.hasPrefix(home + "/") && mediaLibraries.contains(path.dropFirst(home.count + 1).lowercased())
    }

    /// What the walking thread has seen; shared with the caller's thread.
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var checked = 0
        private var denied: [String] = []
        private var hidden: [LuskoCleanupFile] = []
        private var folders = 0
        func hide(_ file: LuskoCleanupFile) { lock.lock(); if hidden.count < 20_000 { hidden.append(file) }; lock.unlock() }
        func hideFolder() { lock.lock(); folders += 1; lock.unlock() }
        var ruled: (files: [LuskoCleanupFile], folders: Int) { lock.lock(); defer { lock.unlock() }; return (hidden, folders) }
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
        let rules: LuskoCleanerRuleSet?

        /// Counted and handed on, unless the rules leave it out.
        func meet(_ path: String, _ found: LuskoCleanupStat) {
            tally.count()
            let file = LuskoCleanupFile(path: path, stat: found)
            if let rules {
                if rules.excludesFile(path) { tally.hide(file); return }
                if !rules.includesFile(path) { return }
            }
            visit(file)
        }
    }

    /// Blocking: call off the main thread. `visit` runs on the walking threads. `tick` runs on the caller's thread while the
    /// walk goes on, with the number of files looked at. `onWorker` runs first on each walking thread (tests).
    /// With `rules`, their include folders are walked instead of home alone, and what they exclude is passed by.
    static func run(home rawHome: String, cancel: LuskoDUCancel, rules: LuskoCleanerRuleSet? = nil, stallAfter: TimeInterval = 90,
                    onWorker: @escaping @Sendable () -> Void = {},
                    visit: @escaping @Sendable (LuskoCleanupFile) -> Void,
                    tick: (Int) -> Void = { _ in }) -> LuskoCleanupWalkResult {
        let home = FilerDiscovery.realPath(rawHome)
        let tally = Tally()
        var result = LuskoCleanupWalkResult()
        LuskoCleanupThreads.forbidDownloads()
        onWorker()

        for root in rules?.roots ?? [home] {
            guard !cancel.isCancelled, let rootStat = LuskoCleanupStat.read(root), rootStat.isFolder else { continue }
            let job = Job(home: home, device: rootStat.device, cancel: cancel, tally: tally, visit: visit, rules: rules)
            var folders: [String] = []
            if root == home {
                let descriptor = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if descriptor >= 0, let names = entries(of: descriptor) {
                    for name in names {
                        guard !cancel.isCancelled, let found = child(descriptor, name) else { continue }
                        if found.isFolder {
                            if !skippedAtHome.contains(name.lowercased()), enters(name, path: home + "/" + name, found, job) {
                                folders.append(home + "/" + name)
                            }
                        } else if found.isRegularFile, !found.isHidden {
                            job.meet(home + "/" + name, found)
                        }
                    }
                } else {
                    result.denied.append("~")
                }
                if descriptor >= 0 { close(descriptor) }
            } else if rules?.excludesFolder(root) != true {
                folders = [root]
            } else {
                tally.hideFolder()
            }
            tick(tally.now.checked)

            for folder in folders.sorted() {
                if cancel.isCancelled { break }
                let outcome = FilerStallGuard.run(stallAfter: stallAfter, tick: {
                    tick(tally.now.checked)
                    return !cancel.isCancelled
                }) { sign -> Bool in
                    LuskoCleanupThreads.forbidDownloads()
                    onWorker()
                    walk(folder, depth: 1, sign: sign, job: job)
                    return true
                }
                if outcome.stalled { result.stalled.append(relative(folder, home)) }
            }
        }
        let seen = tally.now
        result.checked = seen.checked
        result.denied += seen.denied.sorted()
        result.stopped = cancel.isCancelled
        (result.hidden, result.hiddenFolders) = tally.ruled
        tick(seen.checked)
        return result
    }

    private static func relative(_ path: String, _ home: String) -> String {
        path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
    }

    private static func enters(_ name: String, path: String, _ found: LuskoCleanupStat, _ job: Job) -> Bool {
        guard !found.isHidden && !found.isPlaceholder && found.device == job.device && name != "node_modules"
                && !isMediaLibrary(path, home: job.home)
                && !LuskoCleanupGate.isPackage(path: path) else { return false }
        if job.rules?.excludesFolder(path) == true {
            job.tally.hideFolder()
            return false
        }
        return true
    }

    private static func walk(_ path: String, depth: Int, sign: FilerStallSign, job: Job) {
        guard depth <= maxDepth, !job.cancel.isCancelled, !sign.abandoned else { return }
        sign.beat()
        let relative = relative(path, job.home)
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
                job.meet(full, found)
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
