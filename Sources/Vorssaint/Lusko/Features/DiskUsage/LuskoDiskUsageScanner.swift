// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, the scanner: one blocking walk of a folder or volume that fills the tree. The caller runs it OFF the
// main thread and cancels it through `LuskoDUCancel`. Foundation/Darwin only, so it is tested on real temp trees.
//
// Ported from Nolvi (solar.io, Apache-2.0): app/browser/tree/local.ts (`localSource.walk`),
// app/browser/tree/source.ts (`UsageAggregator`, `progressThrottle`, `engineUsage`) and the protected-folder rule in
// app/browser/fixed-roots.ts. What it measures is the same:
//   - File bytes (`st_size`), capped at the blocks really allocated: a sparse or compressed file (a disk image, a
//     virtual machine) counts what it takes on disk. An APFS clone counts its full size, a hard link once per path.
//   - Only regular files and folders. A symlink is never followed and never counted (it is not a file or a folder
//     here), and nothing on another device (a mount point inside the tree) is entered.
//   - Every folder is opened by descriptor with O_NOFOLLOW and its children read with fstatat(AT_SYMLINK_NOFOLLOW),
//     so a folder swapped for a symlink mid-scan cannot redirect the walk.
//   - A folder that cannot be read is skipped. Unlike Nolvi it is also COUNTED and named in the result.
//   - Privacy-protected folders below the root (Desktop, Documents, Downloads, iCloud Drive, app containers, media
//     libraries, other apps' private stores) are not opened, so a walk of Home raises no permission prompt. The
//     result names them; scan one directly to include it.
//   - At most `depth` folder levels get their own node; deeper bytes roll up into their depth-8 ancestor.

import Darwin
import Foundation

/// Cancellation shared between the window and the walking thread.
final class LuskoDUCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func cancel() { lock.lock(); flag = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

struct LuskoDUScanOptions {
    /// Entries (files and folders) admitted before the scan stops as truncated. Nolvi stops at 1,000,000; a real Home
    /// folder holds 5,000,000 or more (measured: 5.0 million entries, 540 GB, about 150 s), so the 10 minute deadline
    /// is the practical bound here. What is held in memory is the tree and the top files, not the entries.
    var maxEntries = 20_000_000
    var deadline: TimeInterval = 600
    var depth = LuskoDU.maxDepth
    var topFiles = LuskoDU.topFiles
    var home = NSHomeDirectory()
    /// Opens the privacy-protected folders and libraries too. Only for an app that has Full Disk Access, or macOS asks.
    var opensProtected = false
    /// More folders under home to keep closed, besides `LuskoDUProtected.underHome`.
    var alsoClosed: [String] = []
    /// Never faster than this between progress reports (and never more often than 4x the cost of building one).
    var progressInterval: TimeInterval = 0.4
    var progressNodes = LuskoDU.progressNodes
    /// Says of an absolute path, and whether it is a folder, that it is not to be looked at. Such an item is counted by
    /// itself and in no total. Cleaner's rules use it (`LuskoDURules`); the Disk Usage window leaves nothing out.
    var leavesOut: (@Sendable (_ path: String, _ isFolder: Bool) -> Bool)?
}

/// The privacy-protected folders a passive walk never opens (Nolvi `fixed-roots.ts`).
enum LuskoDUProtected {
    static let underHome = [
        "Desktop", "Documents", "Downloads", "Library/Mobile Documents",
        "Library/Containers", "Library/Group Containers", "Library/CloudStorage",
        "Music/Music", "Music/iTunes", "Movies/TV", "Pictures/Photos Library.photoslibrary",
        "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars", "Library/HomeKit",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/com.apple.TCC",
    ]
    static let bundleSuffixes = [".photoslibrary", ".musiclibrary", ".tvlibrary"]

    /// Lower-cased parent folder to the lower-cased names inside it that are not opened (APFS is case-insensitive).
    static func namesByParent(home: String, also: [String] = []) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        let base = (home as NSString).standardizingPath
        for sub in underHome + also {
            let full = (base as NSString).appendingPathComponent(sub)
            let parent = (full as NSString).deletingLastPathComponent.lowercased()
            out[parent, default: []].insert((full as NSString).lastPathComponent.lowercased())
        }
        return out
    }

    static func hasBundleSuffix(_ lowerName: String) -> Bool {
        bundleSuffixes.contains { lowerName.hasSuffix($0) && lowerName.count > $0.count }
    }
}

final class LuskoDUScanner {
    private let root: String
    private let options: LuskoDUScanOptions
    private let cancel: LuskoDUCancel
    private let onProgress: ((LuskoDUProgress) -> Void)?

    private let protectedNames: [String: Set<String>]
    private var nodes: [LuskoDUNode] = []
    private var rootNode = LuskoDUNode(rel: "")
    private var top: [LuskoDUFile] = []
    private var count = 0
    private var truncated = false
    private var stopReason: String?
    private var rootDev: dev_t = 0
    private var notOpened: [String] = []
    private var unreadable: [String] = []
    private var unreadableCount = 0
    private var leftOut = 0
    private var deadlineAt: UInt64 = 0
    private var lastReport: UInt64 = 0
    private var reportCost: UInt64 = 0

    private static let unreadableCap = 200

    init(root: String, options: LuskoDUScanOptions = LuskoDUScanOptions(), cancel: LuskoDUCancel = LuskoDUCancel(),
         onProgress: ((LuskoDUProgress) -> Void)? = nil) {
        self.root = root
        self.options = options
        self.cancel = cancel
        self.onProgress = onProgress
        protectedNames = options.opensProtected ? [:] : LuskoDUProtected.namesByParent(home: options.home, also: options.alsoClosed)
    }

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    /// Walks the tree. Blocking: call it off the main thread. A root that cannot be opened gives an empty, complete
    /// result with the root listed as unreadable.
    func run() -> LuskoDUResult {
        rootNode = LuskoDUNode(rel: "")
        nodes = [rootNode]
        let start = Self.now()
        deadlineAt = start + UInt64(options.deadline * 1_000_000_000)
        lastReport = start

        // The folder the user picked may itself be a symlink; only the picked root is resolved, never anything inside.
        let rootPath = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        let fd = open(rootPath, O_RDONLY | O_DIRECTORY)
        if fd < 0 {
            noteUnreadable("")
        } else {
            var st = stat()
            if fstat(fd, &st) == 0 {
                rootDev = st.st_dev
                walk(fd: fd, abs: rootPath, rel: "", level: 0, chain: [rootNode])
            } else {
                close(fd)
                noteUnreadable("")
            }
        }
        for node in nodes { node.children.sort { $0.rel < $1.rel } }
        return LuskoDUResult(tree: rootNode, topFiles: top, truncated: truncated, stopReason: stopReason,
                             notOpened: notOpened, unreadable: unreadable, unreadableCount: unreadableCount,
                             leftOut: leftOut)
    }

    /// Reads and sums one open folder, then recurses into its folders. Owns and closes `fd`.
    private func walk(fd: Int32, abs: String, rel: String, level: Int, chain: [LuskoDUNode]) {
        guard let dir = fdopendir(fd) else { close(fd); noteUnreadable(rel); return }
        defer { closedir(dir) }
        let dfd = dirfd(dir)
        let folder = abs.hasSuffix("/") ? String(abs.dropLast()) : abs
        let parentKey = protectedNames.isEmpty ? nil : protectedNames[abs.lowercased()]
        var subdirs: [(name: String, dev: dev_t)] = []

        while let entry = readdir(dir) {
            if shouldStop() { return }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            var st = stat()
            // Descriptor-relative and no-follow: a symlink reports as a symlink and is skipped below.
            guard fstatat(dfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            if st.st_dev != rootDev { continue }
            switch st.st_mode & S_IFMT {
            case S_IFREG:
                if let leavesOut = options.leavesOut, leavesOut(folder + "/" + name, false) { leftOut += 1; continue }
                count += 1
                add(file: name, rel: rel, size: LuskoDU.sizeOnDisk(length: Int64(st.st_size), blocks: Int64(st.st_blocks)), mtime: st.st_mtimespec, chain: chain)
            case S_IFDIR:
                let lower = name.lowercased()
                if (parentKey?.contains(lower) ?? false) || (!options.opensProtected && LuskoDUProtected.hasBundleSuffix(lower)) {
                    notOpened.append(LuskoDU.join(rel, name))
                    continue
                }
                if let leavesOut = options.leavesOut, leavesOut(folder + "/" + name, true) { leftOut += 1; continue }
                count += 1
                for node in chain { node.dirs += 1 }
                subdirs.append((name, st.st_dev))
            default:
                continue  // symlinks, sockets, devices: never followed, never counted
            }
        }

        reportIfDue()
        for sub in subdirs {
            if shouldStop() { return }
            let childRel = LuskoDU.join(rel, sub.name)
            let childFD = openat(dfd, sub.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if childFD < 0 {
                if errno == EACCES || errno == EPERM || errno == EMFILE { noteUnreadable(childRel) }
                continue
            }
            var childChain = chain
            if level + 1 <= options.depth {
                let node = LuskoDUNode(rel: childRel)
                nodes.append(node)
                chain.last?.children.append(node)
                childChain.append(node)
            }
            walk(fd: childFD, abs: abs + (abs.hasSuffix("/") ? "" : "/") + sub.name, rel: childRel,
                 level: level + 1, chain: childChain)
        }
    }

    private func add(file name: String, rel: String, size: Int64, mtime: timespec, chain: [LuskoDUNode]) {
        for node in chain { node.bytes += size; node.files += 1 }
        guard options.topFiles > 0 else { return }
        if top.count >= options.topFiles, let last = top.last, size < last.size { return }
        let file = LuskoDUFile(rel: LuskoDU.join(rel, name), size: size,
                               mtime: Date(timeIntervalSince1970: TimeInterval(mtime.tv_sec) + TimeInterval(mtime.tv_nsec) / 1e9))
        if top.count >= options.topFiles, let last = top.last, !LuskoDU.topOrder(file, last) { return }
        // Binary insertion into the bounded, ordered list: never a full sort per file.
        var lo = 0, hi = top.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if LuskoDU.topOrder(top[mid], file) { lo = mid + 1 } else { hi = mid }
        }
        top.insert(file, at: lo)
        if top.count > options.topFiles { top.removeLast() }
    }

    private func noteUnreadable(_ rel: String) {
        unreadableCount += 1
        if unreadable.count < Self.unreadableCap { unreadable.append(rel) }
    }

    private func shouldStop() -> Bool {
        if truncated { return true }
        if cancel.isCancelled { truncated = true; stopReason = "cancelled"; return true }
        if count >= options.maxEntries { truncated = true; stopReason = "limit-or-deadline"; return true }
        if count & 255 == 0, Self.now() >= deadlineAt { truncated = true; stopReason = "limit-or-deadline"; return true }
        return false
    }

    /// At most every `progressInterval`, and never more often than 4x the cost of building one snapshot.
    private func reportIfDue() {
        guard let onProgress else { return }
        let t = Self.now()
        let wait = max(UInt64(options.progressInterval * 1_000_000_000), reportCost * 4)
        if t - lastReport < wait { return }
        let tree = LuskoDU.pruneNodes(nodes, maxNodes: options.progressNodes)
        onProgress(LuskoDUProgress(tree: tree, topFiles: top, files: rootNode.files, dirs: rootNode.dirs, bytes: rootNode.bytes))
        let after = Self.now()
        reportCost = after - t
        lastReport = after
    }
}
