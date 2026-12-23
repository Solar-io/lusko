// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, the gate: the one question "may this file be offered, and may it still be moved?", asked of every file the finders
// list at scan time and again right before the Trash call. Also the rule every scanning thread follows so that looking at a
// cloud file never downloads it. TEST-LINKED: Foundation and Darwin, run against real scratch folders with an injected home.

import Darwin
import Foundation

/// One file or folder as `lstat` saw it. A link is reported as a link, and nothing is downloaded.
struct LuskoCleanupStat: Equatable, Sendable {
    var mode: mode_t
    var device: Int64
    var inode: UInt64
    var size: Int64
    /// Space on disk, so a sparse file is not overstated.
    var allocated: Int64
    var modifiedSeconds: Int
    var modifiedNanos: Int
    var flags: UInt32
    var links: UInt64
    var owner: uid_t

    init(_ info: stat) {
        mode = info.st_mode
        device = Int64(info.st_dev)
        inode = UInt64(info.st_ino)
        size = Int64(info.st_size)
        allocated = Int64(info.st_blocks) * 512
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        flags = info.st_flags
        links = UInt64(info.st_nlink)
        owner = info.st_uid
    }

    var isRegularFile: Bool { mode & S_IFMT == S_IFREG }
    var isFolder: Bool { mode & S_IFMT == S_IFDIR }
    /// `SF_DATALESS`: the content is in a cloud, not on this Mac.
    var isPlaceholder: Bool { flags & FilerDiscovery.datalessFlag != 0 }
    var isHidden: Bool { flags & UInt32(UF_HIDDEN) != 0 }
    var identity: LuskoCleanupIdentity {
        LuskoCleanupIdentity(device: device, inode: inode, size: size, modifiedSeconds: modifiedSeconds, modifiedNanos: modifiedNanos)
    }

    static func read(_ path: String) -> LuskoCleanupStat? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return LuskoCleanupStat(info)
    }
}

/// What the scan saw, so the move can insist on the same file.
struct LuskoCleanupIdentity: Equatable, Sendable {
    var device: Int64
    var inode: UInt64
    var size: Int64
    var modifiedSeconds: Int
    var modifiedNanos: Int

    /// The spellings `FilerMover` compares.
    var fileKey: String { "\(device):\(inode)" }
    var forHash: String { FilerExtractor.hash(size: size, modified: Double(modifiedSeconds) + Double(modifiedNanos) / 1e9) }
}

enum LuskoCleanupRefusal: Error, Equatable, Sendable {
    case gone, changed, link, notAFile, otherVolume, cloudOnly, hardLink, protected, hidden, inTrash, system, package
}

struct LuskoCleanupGate: Sendable {
    /// The home folder, with every link on the way resolved.
    let home: String
    let appSupport: String
    let inspect: @Sendable (String) -> LuskoCleanupStat?

    init(home: String = NSHomeDirectory(), appSupport: String = LuskoConfigPaths.containerURL.path,
         inspect: @escaping @Sendable (String) -> LuskoCleanupStat? = { LuskoCleanupStat.read($0) }) {
        self.home = FilerDiscovery.realPath(home)
        self.appSupport = FilerDiscovery.realPath(appSupport)
        self.inspect = inspect
    }

    /// Folders that are one thing to the person. `isPackage` can answer no when the app that owns a library is not
    /// installed, so the suffixes are checked too.
    static let packageSuffixes = [".app", ".framework", ".bundle", ".plugin", ".xpc", ".appex", ".kext", ".prefpane",
                                  ".photoslibrary", ".photolibrary", ".aplibrary", ".migratedphotolibrary", ".musiclibrary",
                                  ".tvlibrary", ".imovielibrary", ".fcpbundle", ".logicx", ".lrlibrary", ".lrdata"]

    static func isPackage(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if packageSuffixes.contains(where: { name.hasSuffix($0) }) { return true }
        return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }

    /// Locked, append-only and system-protected: user and system immutable and append, restricted, no-unlink.
    private static let lockedFlags = UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND) | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND)
        | 0x0008_0000 | 0x0010_0000

    /// The file as it is now, or why it must be left alone. With `expected`, it must also be the file the scan saw.
    func check(_ path: String, expected: LuskoCleanupIdentity? = nil) -> Result<LuskoCleanupStat, LuskoCleanupRefusal> {
        // Home only.
        guard path.hasPrefix(home + "/") else { return .failure(.system) }
        let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return .failure(.system) }

        guard let found = inspect(path) else { return .failure(.gone) }
        if found.mode & S_IFMT == S_IFLNK { return .failure(.link) }
        guard found.isRegularFile else { return .failure(.notAFile) }
        let parent = (path as NSString).deletingLastPathComponent
        // A link anywhere on the way means the name does not say where the file is.
        guard FilerDiscovery.realPath(parent) == parent else { return .failure(.link) }
        guard let homeStat = inspect(home), found.device == homeStat.device else { return .failure(.otherVolume) }

        var folders: [LuskoCleanupStat] = []
        var walked = home
        for part in parts.dropLast() {
            walked += "/" + part
            guard let folder = inspect(walked) else { return .failure(.gone) }
            folders.append(folder)
        }
        if found.isPlaceholder || folders.contains(where: \.isPlaceholder) { return .failure(.cloudOnly) }
        // Removing one name of a file with several frees nothing.
        if found.links > 1 { return .failure(.hardLink) }
        if found.flags & Self.lockedFlags != 0 || found.owner != getuid() { return .failure(.protected) }

        if parts.contains(where: { $0.hasPrefix(".") }) || found.isHidden || folders.contains(where: \.isHidden)
            || LuskoRuleSafety.isIncomplete(fullName: parts[parts.count - 1]) { return .failure(.hidden) }
        if FilerTrashPolicy.isInATrash(path) { return .failure(.inTrash) }

        let top = parts[0].lowercased()
        if top == "library" || top == "applications" { return .failure(.system) }
        if LuskoRuleSafety.refusedReason(forFolder: parent, home: home, appSupport: appSupport) != nil { return .failure(.system) }

        var at = home
        for part in parts {
            at += "/" + part
            if Self.isPackage(path: at) { return .failure(.package) }
        }

        if let expected, found.identity != expected { return .failure(.changed) }
        return .success(found)
    }
}

/// No scanning thread may bring a cloud file down.
enum LuskoCleanupThreads {
    /// Sets this thread so that a read of a cloud-only file fails (`EDEADLK`) instead of downloading it. Every thread that
    /// walks, hashes or decodes calls it first.
    static func forbidDownloads() {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    static var downloadsForbidden: Bool {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) == IOPOL_MATERIALIZE_DATALESS_FILES_OFF
    }
}
