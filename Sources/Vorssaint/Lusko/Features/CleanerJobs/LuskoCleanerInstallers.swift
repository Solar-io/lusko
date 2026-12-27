// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, old installers: disk images and packages that were opened at least once, or have sat for over 30 days. The
// shared walk hands the files in, and the engine moves them through the gate. A mounted image and an unfinished download
// are never offered, and both are asked again just before the move. TEST-LINKED.

import Darwin
import Foundation

final class LuskoCleanerInstallers: LuskoCleanerFileFinder, @unchecked Sendable {
    static let types: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    static let oldDays = 30.0
    private static let unfinished = ["download", "part", "partial", "crdownload"]

    let job = LuskoCleanerJob.installers
    private let home: String
    private let now: @Sendable () -> Date
    private let signals: @Sendable (String) -> FilerTrashSignals
    /// The `device:inode` of every mounted image's file, or nil when that cannot be told.
    private let mounted: @Sendable () -> Set<String>?
    private let lock = NSLock()
    private var cache: (at: Date, keys: Set<String>?)?

    init(home: String = NSHomeDirectory(), now: @escaping @Sendable () -> Date = { Date() },
         signals: @escaping @Sendable (String) -> FilerTrashSignals = { FilerTrashSignalReader.read(path: $0) },
         mounted: @escaping @Sendable () -> Set<String>? = { LuskoCleanerInstallers.mountedImages() }) {
        self.home = FilerDiscovery.realPath(home)
        self.now = now
        self.signals = signals
        self.mounted = mounted
    }

    func item(for file: LuskoCleanupFile) -> LuskoCleanerItem? {
        guard let facts = facts(file.path, stat: file.stat, mounted: recentlyMounted) else { return nil }
        let folder = (file.path as NSString).deletingLastPathComponent
        let shown = folder == home ? "~" : folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
        return LuskoCleanerItem(id: file.path, job: .installers, section: "", title: (file.path as NSString).lastPathComponent,
                                detail: shown, path: file.path, identity: file.stat.identity, bytes: file.stat.allocated,
                                date: facts)
    }

    /// Asked again just before the move, with a fresh look at what is mounted.
    func stillOffered(_ path: String) -> Bool {
        guard let stat = LuskoCleanupStat.read(path) else { return false }
        return facts(path, stat: stat, mounted: mounted) != nil
    }

    /// The date to show, or nil when the file is not an installer to offer.
    private func facts(_ path: String, stat: LuskoCleanupStat, mounted: () -> Set<String>?) -> Date? {
        guard Self.types.contains((path as NSString).pathExtension.lowercased()), stat.isRegularFile, stat.size > 0,
              !Self.isUnfinished(path) else { return nil }
        let seen = signals(path)
        let opened = [seen.spotlightLastUsed, seen.lastUsedAttribute].compactMap { $0 }.max()
        guard let arrived = [seen.modified, seen.added].compactMap({ $0 }).max(), seen.modified != nil else { return nil }
        guard opened != nil || now().timeIntervalSince(arrived) > Self.oldDays * 86_400 else { return nil }
        // Unsure whether it is mounted means it is left alone.
        guard let keys = mounted(), !keys.contains(stat.identity.fileKey) else { return nil }
        return opened ?? arrived
    }

    /// A browser's working file beside it, or inside a browser's download folder.
    static func isUnfinished(_ path: String) -> Bool {
        if unfinished.contains(where: { FilerDiscovery.exists(path + "." + $0) }) { return true }
        return path.split(separator: "/").contains { part in
            unfinished.contains((String(part) as NSString).pathExtension.lowercased())
        }
    }

    private func recentlyMounted() -> Set<String>? {
        lock.lock()
        defer { lock.unlock() }
        if let cache, Date().timeIntervalSince(cache.at) < 5 { return cache.keys }
        let keys = mounted()
        cache = (Date(), keys)
        return keys
    }

    static func mountedImages() -> Set<String>? {
        guard let result = LuskoCleanerCommand.run("/usr/bin/hdiutil", ["info", "-plist"]), result.status == 0 else { return nil }
        return imageKeys(plist: result.output)
    }

    static func imageKeys(plist: Data) -> Set<String>? {
        guard let root = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              let images = root["images"] as? [[String: Any]] else { return nil }
        var keys: Set<String> = []
        for image in images {
            guard let path = image["image-path"] as? String else { continue }
            var info = Darwin.stat()
            if stat(path, &info) == 0 { keys.insert("\(Int64(info.st_dev)):\(UInt64(info.st_ino))") }
        }
        return keys
    }
}
