// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What is saved before an update, how it is listed, pruned and cleared, and how it is put back together. TEST-LINKED: every path comes in
// through `LuskoRecoveryPaths`, so the tests work in temporary folders. docs/lusko/RECOVERABILITY.md.

import Foundation

struct LuskoRecoveryPaths {
    let bundleID: String
    /// `~/Library`.
    let library: URL
    /// The folder the user chose for backups, if any.
    var chosenBackups: URL?

    var appSupport: URL { library.appendingPathComponent("Application Support", isDirectory: true) }
    var support: URL { appSupport.appendingPathComponent(bundleID, isDirectory: true) }
    /// "Lusko" beside the support folder: meetings and Measure.
    var companion: URL { appSupport.appendingPathComponent("Lusko", isDirectory: true) }
    var backups: URL { appSupport.appendingPathComponent("Lusko Backups/Before Updates/\(bundleID)", isDirectory: true) }
    var webKit: URL { library.appendingPathComponent("WebKit/\(bundleID)", isDirectory: true) }
    var lockFile: URL { backups.appendingPathComponent("lock") }
    var resultFile: URL { backups.appendingPathComponent("result.json") }

    /// nil without a bundle identifier (the test binary), so nothing there can reach the real Library.
    static var live: LuskoRecoveryPaths? {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let chosen = UserDefaults.standard.string(forKey: LuskoNightlyBackupDefaults.folderKey)
        return LuskoRecoveryPaths(bundleID: bundleID, library: library,
                                  chosenBackups: chosen.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) })
    }
}

enum LuskoRecovery {
    static let keep = 6
    static let savedAppName = "Lusko.app.saved"
    static let partialSuffix = ".partial"

    /// What is copied, relative to the support folder. `*` matches within the first name. Everything NOT listed
    /// stays where it is, and going back carries today's copy over, so a store nobody listed is never dropped.
    static let stores = [
        "config.json", "filer", "clipboard-organizer", "ClipboardHistory.json", "ClipboardImages", "Scratchpad*.json",
        "desk-setups.json", "rules", "organizer", "writer", "Renamer", "OTP/order.json", "downloader/queue.json",
        "cleanup-undo*", "edit-file/signature.json", "RecorderPresetImages", "agent-prices.json",
        "WallpaperIndex.vorssaint-bak", "jotcalc",
    ]
    /// Inside a listed store, but too large and downloadable again.
    static let excluded = ["writer/models"]
    static let clipboardStores = ["clipboard-organizer", "ClipboardHistory.json", "ClipboardImages"]
    /// Folders under "Lusko" whose JSON (text only) is copied.
    static let companionFolders = ["Meetings", "Measure"]

    struct Manifest: Codable, Equatable {
        var version: String
        var build: Int
        var date: Date
        /// The store list of the build that made the backup.
        var stores: [String]
        /// And what it left in place inside them.
        var excluded: [String]
        /// Listed stores that could not be copied safely: today's copy is kept when going back.
        var keptLive: [String]
        /// A Clear or Erase removed the clipboard from this backup.
        var clipboardCleared: Bool
    }

    struct Backup: Equatable {
        let url: URL
        let manifest: Manifest
        var data: URL { url.appendingPathComponent("data", isDirectory: true) }
        var companion: URL { url.appendingPathComponent("meetings", isDirectory: true) }
        var preferences: URL { url.appendingPathComponent("preferences.plist") }
        var app: URL { url.appendingPathComponent(LuskoRecovery.savedAppName, isDirectory: true) }
        var hasApp: Bool { FileManager.default.fileExists(atPath: app.path) }
    }

    struct Failure: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - Which paths

    static func matches(_ relative: String, _ patterns: [String]) -> Bool {
        let first = String(relative.prefix { $0 != "/" })
        return patterns.contains { pattern in
            guard let star = pattern.firstIndex(of: "*") else { return relative == pattern || relative.hasPrefix(pattern + "/") }
            let head = pattern[..<star], tail = pattern[pattern.index(after: star)...]
            return first.count >= head.count + tail.count && first.hasPrefix(head) && first.hasSuffix(tail)
        }
    }

    /// A preference that never goes into a backup, and so keeps today's value when going back.
    static func isLeftOutPreference(_ key: String) -> Bool {
        LuskoSettingsBundle.looksSecret(key) || key == DefaultsKey.commandBarQueryHabitKey
    }

    /// `config.json` without secret-looking members; the same bytes when it has none, nil when it is not JSON.
    static func scrubbedConfig(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        var removed = false
        func scrub(_ value: Any) -> Any {
            if let dictionary = value as? [String: Any] {
                var out: [String: Any] = [:]
                for (key, member) in dictionary {
                    if LuskoSettingsBundle.looksSecret(key) || key.lowercased().hasSuffix("token") { removed = true; continue }
                    out[key] = scrub(member)
                }
                return out
            }
            if let array = value as? [Any] { return array.map(scrub) }
            return value
        }
        let cleaned = scrub(object)
        guard removed else { return data }
        return try? JSONSerialization.data(withJSONObject: cleaned, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    }

    // MARK: - Files

    /// Every item under `root`, links not followed. A folder is entered when `visit` returns true.
    static func walk(_ root: URL, _ relative: String = "",
                     visit: (_ relative: String, _ url: URL, _ type: FileAttributeType) throws -> Bool) throws {
        let folder = relative.isEmpty ? root : root.appendingPathComponent(relative)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            let path = relative.isEmpty ? name : relative + "/" + name
            let url = root.appendingPathComponent(path)
            let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType ?? .typeUnknown
            if try visit(path, url, type), type == .typeDirectory { try walk(root, path, visit: visit) }
        }
    }

    static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    static func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// An APFS clone where the volume can make one.
    static func copy(_ source: URL, to target: URL) throws {
        try makeFolder(target.deletingLastPathComponent())
        try FileManager.default.copyItem(at: source, to: target)
    }

    private static func isCopyable(_ type: FileAttributeType) -> Bool { type == .typeRegular || type == .typeSymbolicLink }

    /// The files of the listed stores: what a backup holds and what the free space check counts.
    private static func storeFiles(support: URL, visit: (String, URL) throws -> Void) throws {
        guard exists(support) else { return }
        try walk(support) { relative, url, type in
            if type == .typeDirectory {
                return !matches(relative, excluded)
                    && (matches(relative, stores) || stores.contains { $0.hasPrefix(relative + "/") })
            }
            if isCopyable(type), matches(relative, stores), !matches(relative, excluded) { try visit(relative, url) }
            return false
        }
    }

    private static func companionFiles(root: URL, visit: (String, URL) throws -> Void) throws {
        for folder in companionFolders {
            let base = root.appendingPathComponent(folder, isDirectory: true)
            guard exists(base) else { continue }
            try walk(base) { relative, url, type in
                if type == .typeRegular, relative.hasSuffix(".json") { try visit(folder + "/" + relative, url) }
                return true
            }
        }
    }

    // MARK: - Back up

    /// Writes a complete backup or nothing: everything goes into a `.partial` folder that is renamed last.
    static func backUp(paths: LuskoRecoveryPaths, app: URL, version: String, build: Int,
                       preferences: [String: Any], now: Date = Date()) throws -> Backup {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        var name = "\(format.string(from: now))-build-\(build)"
        while exists(paths.backups.appendingPathComponent(name)) { name += "-again" }
        try makeFolder(paths.backups)
        let partial = paths.backups.appendingPathComponent(name + partialSuffix, isDirectory: true)
        try? FileManager.default.removeItem(at: partial)
        do {
            try makeFolder(partial)
            var manifest = Manifest(version: version, build: build, date: now, stores: stores, excluded: excluded,
                                    keptLive: [], clipboardCleared: false)
            let kept = preferences.filter { !isLeftOutPreference($0.key) }
            try PropertyListSerialization.data(fromPropertyList: kept, format: .binary, options: 0)
                .write(to: partial.appendingPathComponent("preferences.plist"))
            let data = partial.appendingPathComponent("data", isDirectory: true)
            try makeFolder(data)
            try storeFiles(support: paths.support) { relative, url in
                guard relative == "config.json" else { return try copy(url, to: data.appendingPathComponent(relative)) }
                guard let scrubbed = scrubbedConfig(try Data(contentsOf: url)) else {
                    manifest.keptLive.append(relative)
                    return
                }
                try scrubbed.write(to: data.appendingPathComponent(relative))
            }
            try companionFiles(root: paths.companion) { relative, url in
                try copy(url, to: partial.appendingPathComponent("meetings/" + relative))
            }
            try copy(app, to: partial.appendingPathComponent(savedAppName))
            try JSONEncoder().encode(manifest).write(to: partial.appendingPathComponent("manifest.json"))
            let final = paths.backups.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: partial, to: final)
            return Backup(url: final, manifest: manifest)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    // MARK: - Put back

    /// The data folder as it was: the backup, plus today's copy of everything that is not a saved store.
    /// `leftInPlace` is the running build's list; the backup's own is added. Where both have a path, the backup wins.
    static func buildData(from backup: Backup, live: URL, into target: URL, leftInPlace: [String] = excluded) throws {
        try makeFolder(target)
        try walk(backup.data) { relative, url, type in
            if type == .typeDirectory { try makeFolder(target.appendingPathComponent(relative)); return true }
            try copy(url, to: target.appendingPathComponent(relative))
            return false
        }
        let untouched = leftInPlace + backup.manifest.excluded
        let keptLive = backup.manifest.keptLive + (backup.manifest.clipboardCleared ? clipboardStores : [])
        try walk(live) { relative, url, type in
            let replaced = matches(relative, backup.manifest.stores) && !matches(relative, untouched)
                && !matches(relative, keptLive)
            if type == .typeDirectory {
                // A replaced folder can still hold something that stays.
                if !replaced { try makeFolder(target.appendingPathComponent(relative)) }
                return true
            }
            // Sockets and pipes are not data.
            if isCopyable(type), !replaced, !exists(target.appendingPathComponent(relative)) {
                try copy(url, to: target.appendingPathComponent(relative))
            }
            return false
        }
    }

    static func preferences(of backup: Backup) throws -> [String: Any] {
        let data = try Data(contentsOf: backup.preferences)
        guard let domain = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw Failure(message: "The saved settings could not be read.")
        }
        return domain
    }

    /// The saved preferences, with today's value for the records of system changes still to be undone
    /// (`LuskoReset.keptKeys`) and for everything the backup left out.
    static func restoredPreferences(saved: [String: Any], current: [String: Any]) -> [String: Any] {
        var out = saved
        for key in LuskoReset.keptKeys + current.keys.filter(isLeftOutPreference) { out[key] = current[key] }
        out.removeValue(forKey: DefaultsKey.startupDidNotFinish)
        return out
    }

    /// Writes the saved meeting and Measure text back over today's, removing nothing. Returns how to undo it,
    /// filled as it goes so that a half finished pass can be undone too.
    static func putBackText(from backup: Backup, into companion: URL, undo: inout [(url: URL, old: Data?)]) throws {
        guard exists(backup.companion) else { return }
        try walk(backup.companion) { relative, url, type in
            guard type == .typeRegular else { return true }
            let target = companion.appendingPathComponent(relative)
            let old = exists(target) ? try Data(contentsOf: target) : nil
            undo.append((target, old))
            try makeFolder(target.deletingLastPathComponent())
            try Data(contentsOf: url).write(to: target, options: .atomic)
            return false
        }
    }

    /// JotCalc's own web storage, wherever WebKit keeps it under this app's folder. Other web apps' stay.
    static func jotCalcStorage(_ paths: LuskoRecoveryPaths) -> [URL] {
        var found: [URL] = []
        let name = LuskoJotCalcWeb.dataStoreID.uuidString.lowercased()
        guard exists(paths.webKit) else { return [] }
        try? walk(paths.webKit) { relative, url, type in
            guard type == .typeDirectory else { return false }
            if url.lastPathComponent.lowercased() == name { found.append(url); return false }
            return relative.split(separator: "/").count < 3
        }
        return found
    }

    // MARK: - List, prune, clear

    static func folders(_ paths: LuskoRecoveryPaths) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: paths.backups.path)) ?? [])
            .map { paths.backups.appendingPathComponent($0, isDirectory: true) }
    }

    static func manifest(at folder: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    /// Complete backups, newest first. A link is not one: it would lead outside the backup folder.
    static func list(_ paths: LuskoRecoveryPaths) -> [Backup] {
        folders(paths)
            .filter {
                !$0.lastPathComponent.hasSuffix(partialSuffix)
                    && (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.type] as? FileAttributeType == .typeDirectory
            }
            .compactMap { folder in manifest(at: folder).map { Backup(url: folder, manifest: $0) } }
            .sorted { $0.manifest.date > $1.manifest.date }
    }

    /// The newest backup, when it holds an app older than the one running.
    static func savedApp(_ paths: LuskoRecoveryPaths, runningBuild: Int?) -> Backup? {
        guard let runningBuild, let newest = list(paths).first, newest.hasApp,
              newest.manifest.build < runningBuild else { return nil }
        return newest
    }

    /// Six are kept. Only the newest keeps an app and clipboard data.
    static func prune(_ paths: LuskoRecoveryPaths) {
        for folder in folders(paths) where folder.lastPathComponent.hasSuffix(partialSuffix) {
            try? FileManager.default.removeItem(at: folder)
        }
        for (index, backup) in list(paths).enumerated() where index > 0 {
            if index >= keep {
                try? FileManager.default.removeItem(at: backup.url)
                continue
            }
            try? FileManager.default.removeItem(at: backup.app)
            for store in clipboardStores {
                try? FileManager.default.removeItem(at: backup.data.appendingPathComponent(store))
            }
        }
    }

    /// Clear and Erase everything: no trace of the clipboard stays in any backup, complete or not.
    static func removeClipboard(_ paths: LuskoRecoveryPaths? = .live) {
        guard let paths else { return }
        clipboardLock.lock(); defer { clipboardLock.unlock() }
        for folder in folders(paths) { dropClipboard(in: folder) }
        removeClipboardStores(in: goBackFolder(paths))
    }

    /// One backup's whole clipboard. Going back then keeps today's.
    static func dropClipboard(in folder: URL) {
        removeClipboardStores(in: folder.appendingPathComponent("data", isDirectory: true))
        // The history of builds that kept it in the preferences.
        let preferences = folder.appendingPathComponent("preferences.plist")
        if let data = try? Data(contentsOf: preferences),
           var domain = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
           domain.removeValue(forKey: DefaultsKey.clipboardHistoryEntries) != nil {
            try? PropertyListSerialization.data(fromPropertyList: domain, format: .binary, options: 0)
                .write(to: preferences, options: .atomic)
        }
        guard var manifest = manifest(at: folder) else { return }
        manifest.clipboardCleared = true
        try? JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
    }

    // MARK: - Free space

    private static func size(of url: URL) -> Int64 {
        var total: Int64 = 0
        try? walk(url) { _, file, type in
            if type == .typeRegular {
                total += ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
            }
            return true
        }
        return total
    }

    /// The app `appCopies` times over, and the data a backup holds.
    static func spaceNeeded(paths: LuskoRecoveryPaths, app: URL, appCopies: Int64) -> Int64 {
        var needed = appCopies * size(of: app)
        try? storeFiles(support: paths.support) { _, url in
            needed += ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        return needed
    }

    /// Why an install should not start: not room for two copies of the app and the data.
    static func spaceProblem(paths: LuskoRecoveryPaths, app: URL, available: Int64?) -> String? {
        guard let available else { return nil }
        let needed = spaceNeeded(paths: paths, app: app, appCopies: 2)
        return available < needed ? LuskoUpdateSupport.diskFullMessage(needed: needed, available: available) : nil
    }

    static func availableSpace(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}
