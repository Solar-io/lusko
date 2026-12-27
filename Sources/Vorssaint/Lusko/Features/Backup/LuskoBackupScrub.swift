// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A clip that leaves history leaves the settings backups too: the nightly and "Back up now" files in every folder they were
// written to, and the copies an import keeps. Only clipboard text is taken out; everything else in a file stays. The triggers
// are the ones the pre-update backups use (LuskoRecoveryClipboard). TEST-LINKED. docs/PRIVACY.md.

import CryptoKit
import Foundation

enum LuskoBackupScrub {
    /// One removal. It is written down before it is carried out, so a crash or an unplugged drive does not lose it.
    /// Text is only ever kept here as a digest.
    struct Removal: Codable, Equatable {
        /// History ids, uppercased.
        var ids: Set<String> = []
        var texts: Set<String> = []
        /// Matching collection items go too.
        var collections = false
        /// Clear and Erase: of every saved history, only these texts stay.
        var keep: Set<String>?
        /// Erase: every collection item goes.
        var everyItem = false

        var isEmpty: Bool { ids.isEmpty && texts.isEmpty && keep == nil && !everyItem }

        init(ids: Set<String> = [], texts: [String] = [], collections: Bool = false) {
            self.ids = Set(ids.map { $0.uppercased() })
            self.texts = Set(texts.filter { !$0.isEmpty }.map(digest))
            self.collections = collections
        }

        /// Clear history: `survivors` are the texts still in History.
        static func clear(keeping survivors: [String]) -> Removal {
            var removal = Removal()
            removal.keep = Set(survivors.map(digest))
            return removal
        }

        static var erase: Removal {
            var removal = Removal.clear(keeping: [])
            removal.everyItem = true
            return removal
        }

        fileprivate func takes(historyEntry entry: [String: Any]) -> Bool {
            let text = digest(entry["text"] as? String ?? "")
            if let keep, !keep.contains(text) { return true }
            return ids.contains((entry["id"] as? String ?? "").uppercased()) || texts.contains(text)
        }

        fileprivate func takes(collectionItem item: [String: Any]) -> Bool {
            if everyItem { return true }
            guard collections, let text = item["text"] as? String else { return false }
            return texts.contains(digest(text))
        }
    }

    private struct Pending: Codable {
        var id = UUID()
        var date: Date
        var removal: Removal
        /// Folders not yet cleaned.
        var folders: [String]
        /// A folder could not be cleaned: from then on only files saved before `date` are touched there.
        var deferred = false
    }

    private struct Journal: Codable {
        /// Every folder a backup has been written to.
        var folders: [String] = []
        var pending: [Pending] = []
    }

    static let journalName = "backup-scrub.json"
    private static let queue = DispatchQueue(label: "online.noet.lusko.backup-scrub", qos: .utility)
    private static let journalLock = NSLock()
    /// What a file held when it was last read, so that trimming history on every copy does not reread every backup.
    private static var seen: [String: (modified: Date, size: Int, tokens: Set<String>)] = [:]  // `queue` only

    static func defaultFolder(_ paths: LuskoRecoveryPaths) -> URL {
        paths.appSupport.appendingPathComponent("Lusko Backups", isDirectory: true)
    }

    // MARK: Entry points

    static func record(_ removal: Removal, paths: LuskoRecoveryPaths? = .live, now: Date = Date()) {
        guard let paths, !removal.isEmpty else { return }
        update(paths) { journal in
            journal.pending.append(Pending(date: now, removal: removal, folders: folders(paths, journal)))
        }
        queue.async { process(paths) }
    }

    /// Catches up on folders that could not be cleaned.
    static func retry(_ paths: LuskoRecoveryPaths? = .live) {
        guard let paths else { return }
        queue.async { process(paths) }
    }

    /// Writes one backup. A removal made while it is being built is carried out on it afterwards.
    static func writing<Result>(to folder: URL, paths: LuskoRecoveryPaths? = .live, _ body: () throws -> Result) rethrows -> Result {
        try queue.sync {
            if let paths { remember(folder, paths: paths) }
            return try body()
        }
    }

    static func remember(_ folder: URL, paths: LuskoRecoveryPaths? = .live) {
        guard let paths else { return }
        update(paths) { journal in
            if !journal.folders.contains(folder.path) { journal.folders.append(folder.path) }
        }
    }

    /// Returns once everything recorded so far has been tried.
    static func wait() { queue.sync {} }

    /// Folders still waiting.
    static func waiting(_ paths: LuskoRecoveryPaths) -> Set<String> {
        journalLock.lock(); defer { journalLock.unlock() }
        return Set(load(paths).pending.flatMap(\.folders))
    }

    // MARK: Journal

    private static func folders(_ paths: LuskoRecoveryPaths, _ journal: Journal) -> [String] {
        var all = Set(journal.folders)
        all.insert(defaultFolder(paths).path)
        if let chosen = paths.chosenBackups { all.insert(chosen.path) }
        return all.sorted()
    }

    private static func load(_ paths: LuskoRecoveryPaths) -> Journal {
        (try? Data(contentsOf: paths.support.appendingPathComponent(journalName)))
            .flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } ?? Journal()
    }

    private static func update(_ paths: LuskoRecoveryPaths, _ change: (inout Journal) -> Void) {
        journalLock.lock(); defer { journalLock.unlock() }
        var journal = load(paths)
        change(&journal)
        let url = paths.support.appendingPathComponent(journalName)
        do {
            try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("Lusko: the list of clips to take out of backups could not be saved: %@", error.localizedDescription)
        }
    }

    // MARK: Carrying out

    private static func process(_ paths: LuskoRecoveryPaths) {
        journalLock.lock()
        let pending = load(paths).pending
        journalLock.unlock()
        guard !pending.isEmpty else { return }
        cleanContainer(pending.map(\.removal), paths: paths)
        var done: [String: Set<UUID>] = [:]
        for folder in Set(pending.flatMap(\.folders)) {
            let wanted = pending.filter { $0.folders.contains(folder) }
            if clean(URL(fileURLWithPath: folder, isDirectory: true), wanted, isDefault: folder == defaultFolder(paths).path) {
                done[folder] = Set(wanted.map(\.id))
            }
        }
        let tried = Set(pending.map(\.id))
        update(paths) { journal in
            var left: [Pending] = []
            for var item in journal.pending {
                item.folders.removeAll { done[$0]?.contains(item.id) == true }
                guard !item.folders.isEmpty else { continue }
                if tried.contains(item.id) { item.deferred = true }
                // Single clips waiting for the same folders become one entry.
                if item.deferred, item.removal.keep == nil, let index = left.firstIndex(where: {
                    $0.deferred && $0.removal.keep == nil && $0.folders == item.folders && $0.removal.collections == item.removal.collections
                }) {
                    left[index].removal.ids.formUnion(item.removal.ids)
                    left[index].removal.texts.formUnion(item.removal.texts)
                    left[index].date = max(left[index].date, item.date)
                } else {
                    left.append(item)
                }
            }
            journal.pending = left
        }
    }

    /// The copies an import kept, and the collections waiting beside the database: both on this disk.
    private static func cleanContainer(_ removals: [Removal], paths: LuskoRecoveryPaths) {
        let safety = paths.support.appendingPathComponent("settings-import-backup", isDirectory: true)
        var folders = ((try? FileManager.default.contentsOfDirectory(atPath: safety.path)) ?? []).map { safety.appendingPathComponent($0) }
        folders.append(paths.support)
        for folder in folders {
            // The live history is the app's own to write.
            if folder != paths.support {
                let url = folder.appendingPathComponent("ClipboardHistory.json")
                rewrite(url) { history($0, removals, at: url) }
            }
            for name in [LuskoBackupData.collectionsPath, LuskoBackupData.pendingCollectionsPath] {
                let url = folder.appendingPathComponent(name)
                rewrite(url) { collections($0, removals, at: url) }
            }
        }
    }

    /// false when the folder or a backup in it could not be cleaned, so it is tried again.
    private static func clean(_ folder: URL, _ pending: [Pending], isDefault: Bool) -> Bool {
        let manager = FileManager.default
        let names: [String]
        do {
            names = try manager.contentsOfDirectory(atPath: folder.path)
        } catch {
            // Never made: there is nothing in it. Any other folder may be on a drive that is away.
            if isDefault, (error as? CocoaError)?.code == .fileReadNoSuchFile { return true }
            NSLog("Lusko: the backup folder %@ is unavailable; deleted clips will be taken out of it later.", folder.path)
            return false
        }
        var clean = true
        for name in names {
            // iCloud has taken the file off this Mac.
            if name.hasPrefix("." + LuskoNightlyBackupSupport.filePrefix), name.hasSuffix(".icloud") { clean = false; continue }
            guard ["plist", "xml"].contains((name as NSString).pathExtension.lowercased()) else { continue }
            let url = folder.appendingPathComponent(name)
            guard let attributes = try? manager.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let modified = attributes[.modificationDate] as? Date,
                  let size = (attributes[.size] as? NSNumber)?.intValue else { continue }
            let removals = pending.filter { !$0.deferred || modified <= $0.date.addingTimeInterval(1) }.map(\.removal)
            guard !removals.isEmpty else { continue }
            if let known = seen[url.path], known.modified == modified, known.size == size,
               removals.allSatisfy({ $0.keep == nil && !$0.everyItem && $0.ids.isDisjoint(with: known.tokens)
                   && $0.texts.isDisjoint(with: known.tokens) }) { continue }
            var tokens = Set<String>()
            var damaged = false
            let written = rewrite(url) { data in
                var format = PropertyListSerialization.PropertyListFormat.xml
                guard let file = (try? PropertyListSerialization.propertyList(from: data, format: &format)) as? [String: Any],
                      file[SettingsBackupSupport.formatVersionKey] != nil else {
                    damaged = LuskoNightlyBackupSupport.isBackupName(name)
                        && (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil
                    return nil
                }
                guard let changed = backup(file, removals, at: url, tokens: &tokens) else { return nil }
                return try? PropertyListSerialization.data(fromPropertyList: changed, format: format, options: 0)
            }
            switch written {
            case .failed:
                clean = false
                NSLog("Lusko: a deleted clip could not be taken out of %@; it will be tried again.", url.path)
            case .changed:
                seen[url.path] = nil
            case .unchanged:
                seen[url.path] = (modified, size, tokens)
                if damaged {
                    // It cannot be imported either, but it is not ours to destroy.
                    NSLog("Lusko: %@ is damaged and was not checked for deleted clips. Delete it to be sure.", url.path)
                }
            }
        }
        return clean
    }

    private enum Outcome { case unchanged, changed, failed }

    /// Replaces the file in one step, keeping its date and permissions. `edit` returns nil to leave it.
    @discardableResult
    private static func rewrite(_ url: URL, _ edit: (Data) -> Data?) -> Outcome {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return .unchanged }
        do {
            guard let data = edit(try Data(contentsOf: url)) else { return .unchanged }
            try data.write(to: url, options: .atomic)
            try? manager.setAttributes(attributes.filter { $0.key == .modificationDate || $0.key == .posixPermissions },
                                       ofItemAtPath: url.path)
            return .changed
        } catch {
            return .failed
        }
    }

    // MARK: Contents

    /// The backup without the removed clips, or nil when it holds none of them.
    private static func backup(_ file: [String: Any], _ removals: [Removal], at url: URL,
                               tokens: inout Set<String>) -> [String: Any]? {
        var file = file
        var changed = false
        if var files = file[LuskoSettingsBundle.filesKey] as? [String: Data] {
            for (path, data) in files {
                let isHistory = path == "ClipboardHistory.json"
                guard isHistory || path == LuskoBackupData.collectionsPath else { continue }
                note(data, isHistory: isHistory, in: &tokens)
                guard let edited = isHistory ? history(data, removals, at: url) : collections(data, removals, at: url) else { continue }
                // An import replaces the history with the file's, so an emptied one is left out instead.
                files[path] = isHistory && edited == emptyHistory ? nil : edited
                changed = true
            }
            file[LuskoSettingsBundle.filesKey] = files
        }
        // The history of builds that kept it in the preferences.
        let key = DefaultsKey.clipboardHistoryEntries
        for section in [SettingsBackupSupport.settingsKey, LuskoSettingsBundle.defaultsKey] {
            guard var preferences = file[section] as? [String: Any], let data = preferences[key] as? Data else { continue }
            note(data, isHistory: true, in: &tokens)
            guard let edited = history(data, removals, at: url) else { continue }
            preferences[key] = edited == emptyHistory ? nil : edited
            file[section] = preferences
            changed = true
        }
        return changed ? file : nil
    }

    private static func note(_ data: Data, isHistory: Bool, in tokens: inout Set<String>) {
        let object = try? JSONSerialization.jsonObject(with: data)
        let items = isHistory ? object as? [[String: Any]] ?? []
            : ((object as? [String: Any])?["collections"] as? [[String: Any]] ?? []).flatMap { $0["items"] as? [[String: Any]] ?? [] }
        for item in items {
            if let text = item["text"] as? String { tokens.insert(digest(text)) }
            if let id = item["id"] as? String { tokens.insert(id.uppercased()) }
        }
    }

    private static let emptyHistory = Data("[]".utf8)

    /// nil = unchanged. Data that cannot be read, or that a newer build wrote, may be the only copy: it is never replaced.
    private static func history(_ data: Data, _ removals: [Removal], at url: URL) -> Data? {
        guard let entries = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return leftAlone("clipboard history", at: url)
        }
        let kept = entries.filter { entry in !removals.contains { $0.takes(historyEntry: entry) } }
        guard kept.count < entries.count else { return nil }
        return (try? JSONSerialization.data(withJSONObject: kept)) ?? leftAlone("clipboard history", at: url)
    }

    private static func collections(_ data: Data, _ removals: [Removal], at url: URL) -> Data? {
        guard var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              file["version"] as? Int ?? 1 <= LuskoClipStore.PortableFile(collections: []).version,
              let collections = file["collections"] as? [[String: Any]] else { return leftAlone("clipboard collections", at: url) }
        var changed = false
        file["collections"] = collections.map { collection -> [String: Any] in
            var collection = collection
            let items = collection["items"] as? [[String: Any]] ?? []
            let kept = items.filter { item in !removals.contains { $0.takes(collectionItem: item) } }
            if kept.count < items.count {
                changed = true
                collection["items"] = kept
            }
            return collection
        }
        guard changed else { return nil }
        return (try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys]))
            ?? leftAlone("clipboard collections", at: url)
    }

    private static func leftAlone(_ what: String, at url: URL) -> Data? {
        NSLog("Lusko: the %@ in %@ could not be read, so it was not checked for deleted clips and was left as it is.", what, url.path)
        return nil
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
