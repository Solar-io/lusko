// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Turns scans and file-system events into file facts (docs/lusko/WPN-FILER-REBUILD.md §5.1, §7 steps 1 and 2). Foundation only, so it is
// TEST-LINKED and the tests run it against real folders. It READS NO CONTENT: a name, a size, a date and an identity per file, from
// `lstat`, which never follows a link and never downloads a cloud file.
//
// Library lists every level of a watched folder (decision 14). Folders themselves are not items. Not listed: links, hidden items, the
// inside of packages, anything that is not a regular file, and unfinished downloads (until they are renamed).
//
// A folder read can stop inside the kernel for as long as macOS keeps a permission question open, and in a background job nobody may ever answer it. Nothing can
// interrupt that call. So a scan given `stallAfter` walks on a thread of its own and is left behind when it shows no sign of life for that long: the caller gets a
// result naming the folder, its queue is free, and what the stuck thread finds later goes nowhere. The limit is on silence, not on length: a long scan that keeps
// finding files never trips it.

import Foundation

struct FilerScanResult: Equatable, Sendable {
    /// How many files the scan handed on.
    var files = 0
    /// True only when EVERY part of the folder was looked at. Only a complete scan may let `FilerStore` forget files.
    var complete = true
    /// Why it was not complete, in words for the Watched page.
    var reason: String?
    /// The folder stopped answering, and the scan gave up on it.
    var stalled = false
}

/// How a job left on its own thread shows it is alive, and learns it was given up on.
final class FilerStallSign: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()
    private var dropped = false

    func beat() { lock.lock(); last = Date(); lock.unlock() }
    func abandon() { lock.lock(); dropped = true; lock.unlock() }
    var abandoned: Bool { lock.lock(); defer { lock.unlock() }; return dropped }
    var silence: TimeInterval { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(last) }
}

enum FilerStallGuard {
    private final class Slot<T>: @unchecked Sendable { var value: T? }

    /// Runs `job` on its own thread and waits for as long as it shows signs of life. `tick` runs here, on the caller's thread, a few times a second and once at the end;
    /// false gives up. The result is the job's value, or nil with `stalled` saying why. A job that was given up on keeps its thread until the kernel lets go of it.
    static func run<T: Sendable>(stallAfter: TimeInterval, tick: () -> Bool = { true }, _ job: @escaping @Sendable (FilerStallSign) -> T) -> (value: T?, stalled: Bool) {
        let sign = FilerStallSign()
        let slot = Slot<T>()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            slot.value = job(sign)
            done.signal()
        }
        let step = min(max(stallAfter / 4, 0.01), 0.1)
        while true {
            if done.wait(timeout: .now() + step) == .success {
                guard tick() else { return (nil, false) }
                return (slot.value, false)
            }
            guard tick() else { sign.abandon(); return (nil, false) }
            if sign.silence >= stallAfter { sign.abandon(); return (nil, true) }
        }
    }
}

enum FilerDiscovery {
    /// `SF_DATALESS`: the file's content is not on this Mac (iCloud and other providers). `lstat` reports it without fetching it.
    static let datalessFlag: UInt32 = 0x4000_0000
    static let batchSize = 1_000

    /// Facts about the one file at `path`, or nil when it is not something Library lists (gone, a link, a folder, hidden, unfinished).
    static func facts(forPath path: String) -> FilerFileFacts? {
        let name = (path as NSString).lastPathComponent
        guard !name.hasPrefix("."), !LuskoRuleSafety.isIncomplete(fullName: name) else { return nil }
        // Hidden anywhere above is not enough to refuse here: the caller only asks about paths inside a watched folder, and the scan
        // below is what applies `skipsHiddenFiles` to the walk.
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return FilerFileFacts(path: path, name: name, ext: (name as NSString).pathExtension.lowercased(), size: Int64(info.st_size),
                              modified: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9,
                              fileKey: "\(info.st_dev):\(info.st_ino)", dataless: (info.st_flags & datalessFlag) != 0)
    }

    /// `facts(forPath:)` for a path that came from an EVENT: also refuses a file inside a hidden folder or a package below `root`, which a
    /// scan never enters (so an event for one must not put it in Library either).
    static func facts(forPath path: String, inside root: String) -> FilerFileFacts? {
        guard path.hasPrefix(root + "/") else { return nil }
        var ancestor = (path as NSString).deletingLastPathComponent
        while ancestor.count > root.count {
            if (ancestor as NSString).lastPathComponent.hasPrefix(".") { return nil }
            if (try? URL(fileURLWithPath: ancestor).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return nil }
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }
        return facts(forPath: path)
    }

    /// The real path of `path` with every link resolved, spelled the way FSEvents spells it. Foundation's `resolvingSymlinksInPath`
    /// REMOVES a leading `/private` (so `/tmp/x` stays `/tmp/x`), but FSEvents reports `/private/tmp/x`, and a root spelled the other way
    /// never matches an event. `realpath(3)` keeps `/private`.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// True when `path` is a folder (not a link to one).
    static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// What a person reads when a folder stopped answering. It names the folder and says where the likely cause is.
    static func stallWords(path: String, seconds: TimeInterval) -> String {
        String(format: LuskoToolWords.text("Filer waited %@ seconds for %@ and macOS did not answer. It may be waiting for permission to read this folder: check Files and Folders in System Settings."), "\(Int(seconds.rounded()))", "\(FilerFolderPolicy.displayName(for: path))")
    }

    private final class Batches: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [[FilerFileFacts]] = []
        func add(_ batch: [FilerFileFacts]) { lock.lock(); waiting.append(batch); lock.unlock() }
        func take() -> [[FilerFileFacts]] { lock.lock(); defer { lock.unlock() }; let out = waiting; waiting = []; return out }
    }

    /// Walks `root` (every level) and hands the files on in batches of `batchSize`. `cancelled` is asked between files; `sink` may throw
    /// (the store is full or closed), which also ends the scan incomplete. The result says whether the whole folder was seen. With `stallAfter`, `sink` and `cancelled`
    /// still run on the calling thread, and the walk is given up after that many seconds of silence. `gate` runs on the walk's thread first: a test's stuck folder.
    static func scan(root: String, cap: Int = FilerStore.maxFiles, stallAfter: TimeInterval? = nil, gate: (@Sendable () -> Void)? = nil, cancelled: () -> Bool = { false },
                     sink: ([FilerFileFacts]) throws -> Void) -> FilerScanResult {
        guard let stallAfter else { return walk(root: root, cap: cap, cancelled: cancelled, sink: sink) }
        let batches = Batches()
        var handed = 0
        var failure: Error?
        var stopped = false
        let outcome = FilerStallGuard.run(stallAfter: stallAfter, tick: {
            for batch in batches.take() where failure == nil {
                do { try sink(batch); handed += batch.count } catch { failure = error }
            }
            if failure != nil { return false }
            if cancelled() { stopped = true; return false }
            return true
        }) { sign in
            gate?()
            return walk(root: root, cap: cap, cancelled: { sign.beat(); return sign.abandoned }, sink: { batches.add($0) })
        }
        if let failure { return FilerScanResult(files: handed, complete: false, reason: "\(failure)") }
        if stopped { return FilerScanResult(files: handed, complete: false, reason: LuskoToolWords.text("stopped before it finished")) }
        if outcome.stalled { return FilerScanResult(files: handed, complete: false, reason: stallWords(path: root, seconds: stallAfter), stalled: true) }
        return outcome.value ?? FilerScanResult(files: handed, complete: false, reason: LuskoToolWords.text("stopped before it finished"))
    }

    private static func walk(root: String, cap: Int, cancelled: () -> Bool, sink: ([FilerFileFacts]) throws -> Void) -> FilerScanResult {
        var result = FilerScanResult()
        guard isDirectory(root) else {
            result.complete = false
            result.reason = exists(root) ? LuskoToolWords.text("this is not a folder") : LuskoToolWords.text("the folder is not there (is its disk connected?)")
            return result
        }
        // A folder that cannot be read lists nothing and says so: the scan is then incomplete, so nothing is forgotten.
        guard FileManager.default.isReadableFile(atPath: root) else {
            result.complete = false
            result.reason = LuskoToolWords.text("Lusko cannot read this folder (check Files and Folders in System Settings)")
            return result
        }
        var unreadable = false
        guard let walker = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in unreadable = true; return true })
        else {
            result.complete = false
            result.reason = LuskoToolWords.text("the folder could not be listed")
            return result
        }
        // The walker spells `/private/tmp/x` as `/tmp/x`. Rows must be spelled as `root` is (and as FSEvents spells it), or the same file
        // would be listed twice, once by a scan and once by an event.
        let walkerRoot = URL(fileURLWithPath: root).standardizedFileURL.path
        func spelled(_ path: String) -> String {
            path.hasPrefix(walkerRoot + "/") ? root + path.dropFirst(walkerRoot.count) : path
        }
        var batch: [FilerFileFacts] = []
        batch.reserveCapacity(batchSize)
        do {
            for case let url as URL in walker {
                if cancelled() { result.complete = false; result.reason = LuskoToolWords.text("stopped before it finished"); break }
                guard let facts = facts(forPath: spelled(url.path)) else { continue }
                if result.files >= cap { result.complete = false; result.reason = String(format: LuskoToolWords.text("Library is full (%@ files)"), "\(cap)"); break }
                batch.append(facts)
                result.files += 1
                if batch.count >= batchSize { try sink(batch); batch.removeAll(keepingCapacity: true) }
            }
            if !batch.isEmpty { try sink(batch) }
        } catch {
            result.complete = false
            result.reason = "\(error)"
        }
        if unreadable && result.complete {
            result.complete = false
            result.reason = LuskoToolWords.text("some folders inside could not be read")
        }
        return result
    }

    /// How many files a scan of `root` would list, stopping at `limit`. Used by the Add Folder confirm: it counts, it does not list or read.
    static func count(root: String, limit: Int = FilerStore.maxFiles, stallAfter: TimeInterval? = nil, cancelled: () -> Bool = { false }) -> (count: Int, capped: Bool, complete: Bool, stalled: String?) {
        var total = 0
        var capped = false
        let result = scan(root: root, cap: limit, stallAfter: stallAfter, cancelled: cancelled) { total += $0.count }
        if !result.complete, result.reason?.hasPrefix(LuskoToolWords.text("Library is full")) == true { capped = true }
        return (total, capped, result.complete, result.stalled ? result.reason : nil)
    }
}
