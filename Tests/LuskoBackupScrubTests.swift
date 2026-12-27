// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A deleted or cleared clip cannot be read in any settings backup. Real backup files built as the app builds them, in temporary
// folders; "readable" means found anywhere in the file once its data members are decoded.
// Run with `./build.sh --test-suite=lusko-backup`.

import Foundation

enum LuskoBackupScrubTests {
    static func run(_ suite: TestSuite) {
        check(suite, "Backup.testDeletedClipLeavesEveryBackup", deleted)
        check(suite, "Backup.testClearAndEraseLeaveNoClipInBackups", cleared)
        check(suite, "Backup.testUnavailableFolderIsCaughtUpLater", unavailable)
        check(suite, "Backup.testRemovalDuringABackupReachesIt", during)
        check(suite, "Backup.testUnreadableFilesSurviveADeletion", unreadable)
        suite.run("Backup.testLedgerReportsTextsNoEntryHolds") { ledger(suite) }
        suite.run("Backup.testHistoryServiceReachesBackups") { wiring(suite) }
    }

    private static let secret = "swordfish words to remove"
    private static let kept = "words that stay"

    private struct World {
        let root: URL
        var paths: LuskoRecoveryPaths
        let defaults: UserDefaults
        let domain: String
        let gone = ClipboardHistoryEntry(text: LuskoBackupScrubTests.secret, copiedAt: Date())
        let stays = ClipboardHistoryEntry(text: LuskoBackupScrubTests.kept, copiedAt: Date())

        var chosen: URL { root.appendingPathComponent("Chosen", isDirectory: true) }
        var standard: URL { LuskoBackupScrub.defaultFolder(paths) }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-scrub-\(UUID().uuidString)", isDirectory: true)
            paths = LuskoRecoveryPaths(bundleID: "test.lusko.scrub", library: root)
            let name = "vorss.tests.mixer.scrub." + UUID().uuidString
            domain = name
            defaults = UserDefaults(suiteName: name)!
            paths.chosenBackups = chosen
            defaults.set("a-setting-that-stays", forKey: "mixer.zz.testString")
            try FileManager.default.createDirectory(at: paths.support.appendingPathComponent("clipboard-organizer"),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode([gone, stays]).write(to: paths.support.appendingPathComponent("ClipboardHistory.json"))
            try Data("{\"name\":\"Notes\",\"text\":\"my own draft\"}".utf8).write(to: paths.support.appendingPathComponent("Scratchpad.json"))
            try Data(collections.utf8).write(to: paths.support.appendingPathComponent(LuskoBackupData.collectionsPath))
        }

        var collections: String {
            "{\"version\":1,\"collections\":[{\"id\":\"c\",\"name\":\"Work\",\"items\":["
                + "{\"text\":\"\(LuskoBackupScrubTests.secret)\",\"title\":\"one\",\"filePaths\":[]},"
                + "{\"text\":\"filed-words\",\"title\":\"two\",\"filePaths\":[]}]}]}"
        }

        func built() -> Data {
            SettingsBackupSupport.exportData(appVersion: "1", defaults: defaults, domainName: domain, container: paths.support)!
        }

        /// A nightly file in each folder, the files two older builds left, and the copy an import kept.
        func seed() throws {
            for folder in [standard, chosen] {
                try LuskoBackupScrub.writing(to: folder, paths: paths) {
                    try LuskoNightlyBackupSupport.write(built(), named: LuskoNightlyBackupSupport.fileName(for: Date()), in: folder, keep: 9)
                }
            }
            let history = try JSONEncoder().encode([gone, stays])
            // Only upstream's half, with the history still in the preferences.
            let oldest: [String: Any] = [SettingsBackupSupport.formatVersionKey: 1,
                                         SettingsBackupSupport.settingsKey: [DefaultsKey.clipboardHistoryEntries: history, "other": 7]]
            try PropertyListSerialization.data(fromPropertyList: oldest, format: .binary, options: 0)
                .write(to: standard.appendingPathComponent("Lusko Settings.plist"))
            let first: [String: Any] = [SettingsBackupSupport.formatVersionKey: 1, LuskoSettingsBundle.extrasVersionKey: 1,
                                        LuskoSettingsBundle.filesKey: ["ClipboardHistory.json": history, "config.json": Data("{}".utf8)]]
            try PropertyListSerialization.data(fromPropertyList: first, format: .xml, options: 0)
                .write(to: chosen.appendingPathComponent("Lusko Backup 2026-01-01 020000.plist"))
            let copy = paths.support.appendingPathComponent("settings-import-backup/2026-01-01/clipboard-organizer")
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            try history.write(to: copy.deletingLastPathComponent().appendingPathComponent("ClipboardHistory.json"))
            try Data(collections.utf8).write(to: copy.appendingPathComponent("collections.json"))
        }

        /// Every file a backup of the clipboard can be in, apart from the live history.
        func saved() -> [URL] {
            var files: [URL] = []
            for folder in [standard, chosen, paths.support.appendingPathComponent("settings-import-backup")] {
                try? LuskoRecovery.walk(folder) { _, url, type in
                    if type == .typeRegular { files.append(url) }
                    return true
                }
            }
            return files
        }

        func holding(_ words: String) -> [String] { saved().filter { readable($0).contains(words) }.map(\.lastPathComponent) }

        func remove() {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func readable(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        func strings(_ value: Any) -> String {
            if let data = value as? Data { return String(decoding: data, as: UTF8.self) }
            if let dictionary = value as? [String: Any] { return dictionary.values.map(strings).joined(separator: "\n") }
            if let array = value as? [Any] { return array.map(strings).joined(separator: "\n") }
            return "\(value)"
        }
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        return plist.map(strings) ?? String(decoding: data, as: UTF8.self)
    }

    private static func check(_ suite: TestSuite, _ name: String, _ body: @escaping (TestSuite, World) throws -> Void) {
        suite.run(name) {
            do {
                let world = try World()
                defer { LuskoBackupScrub.wait(); world.remove() }
                try body(suite, world)
            } catch {
                suite.expect(false, "\(name) threw \(error)")
            }
        }
    }

    /// Through the Organizer's own delete, the trigger the app uses.
    private static func deleted(_ suite: TestSuite, _ world: World) throws {
        try world.seed()
        let store = try LuskoClipStore(directory: world.root.appendingPathComponent("organizer"))
        store.recoveryPaths = world.paths
        let row = try store.upsert(LuskoClipNewItem(
            origin: .capture, kind: .text, column: "text", classifierVersion: 1,
            contentHash: LuskoClipStore.contentHash(text: secret), body: secret, preview: secret, copiedAt: Date(),
            upstreamID: world.gone.id.uuidString, inUpstream: true)).id
        let theirs = world.chosen.appendingPathComponent("theirs.plist")
        try PropertyListSerialization.data(fromPropertyList: ["note": secret], format: .xml, options: 0).write(to: theirs)
        let old = world.chosen.appendingPathComponent("Lusko Backup 2026-01-01 020000.plist")
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: old.path)
        suite.expect(world.holding(secret).count == 7, "the backups start with the clip: \(world.holding(secret))")

        try store.deleteFromHistory([row])
        LuskoBackupScrub.wait()

        suite.expect(world.holding(secret) == ["theirs.plist"], "only a file that is not a backup still has it: \(world.holding(secret))")
        suite.expect(world.holding(kept).count == 5, "the other clip stays: \(world.holding(kept))")
        for words in ["my own draft", "a-setting-that-stays", "filed-words"] {
            suite.expect(!world.holding(words).isEmpty, "\(words) is not clipboard data to remove")
        }
        let oldest = try Data(contentsOf: world.standard.appendingPathComponent("Lusko Settings.plist"))
        var format = PropertyListSerialization.PropertyListFormat.xml
        let file = try PropertyListSerialization.propertyList(from: oldest, format: &format) as? [String: Any]
        suite.expect(format == .binary && (file?[SettingsBackupSupport.settingsKey] as? [String: Any])?["other"] as? Int == 7,
                     "a rewritten file keeps its format and its settings")
        let date = try FileManager.default.attributesOfItem(atPath: old.path)[.modificationDate] as? Date
        suite.expect(date == stamp, "and its date")
    }

    private static func cleared(_ suite: TestSuite, _ world: World) throws {
        try world.seed()
        // Clear history with one pinned clip left.
        LuskoBackupScrub.record(.clear(keeping: [kept]), paths: world.paths)
        LuskoBackupScrub.wait()
        let histories = world.holding(secret)
        suite.expect(histories.allSatisfy { $0 == "collections.json" || $0.hasPrefix("Lusko Backup ") },
                     "a clip filed in a collection is not history: \(histories)")
        suite.expect(world.holding(kept).count == 5, "the pinned clip stays: \(world.holding(kept))")
        // Not filed: the Organizer drops the row, which names the text.
        LuskoBackupScrub.record(.init(texts: [secret], collections: true), paths: world.paths)
        LuskoBackupScrub.wait()
        suite.expect(world.holding(secret).isEmpty, "nothing has the cleared clip: \(world.holding(secret))")

        LuskoBackupScrub.record(.erase, paths: world.paths)
        LuskoBackupScrub.wait()
        suite.expect(world.holding(kept).isEmpty && world.holding("filed-words").isEmpty, "Erase takes every clip")
        suite.expect(!world.holding("my own draft").isEmpty, "and nothing else")
        for url in world.saved() where url.pathExtension == "plist" {
            let file = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
            let files = file?[LuskoSettingsBundle.filesKey] as? [String: Data]
            suite.expect(files?["ClipboardHistory.json"] == nil, "an emptied history is left out, so an import keeps today's")
        }
    }

    private static func unavailable(_ suite: TestSuite, _ world: World) throws {
        try world.seed()
        let away = world.root.appendingPathComponent("away", isDirectory: true)
        try FileManager.default.moveItem(at: world.chosen, to: away)
        LuskoBackupScrub.record(.init(ids: [world.gone.id.uuidString], texts: [secret], collections: true), paths: world.paths)
        LuskoBackupScrub.wait()
        suite.expect(LuskoBackupScrub.waiting(world.paths) == [world.chosen.path], "the absent folder is remembered")
        let journal = readable(world.paths.support.appendingPathComponent(LuskoBackupScrub.journalName))
        suite.expect(!journal.contains(secret), "without writing the clip down")
        try FileManager.default.moveItem(at: away, to: world.chosen)
        // Saved after the deletion, with the same words copied again: not touched.
        let later = world.chosen.appendingPathComponent("Lusko Backup 2027-01-01 020000.plist")
        try world.built().write(to: later)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: later.path)
        LuskoBackupScrub.retry(world.paths)
        LuskoBackupScrub.wait()
        suite.expect(world.holding(secret) == [later.lastPathComponent], "the earlier files are cleaned: \(world.holding(secret))")
        suite.expect(LuskoBackupScrub.waiting(world.paths).isEmpty, "and nothing waits")
    }

    private static func during(_ suite: TestSuite, _ world: World) throws {
        try LuskoBackupScrub.writing(to: world.chosen, paths: world.paths) {
            let data = world.built()
            LuskoBackupScrub.record(.init(texts: [secret], collections: true), paths: world.paths)
            try LuskoNightlyBackupSupport.write(data, named: LuskoNightlyBackupSupport.fileName(for: Date()), in: world.chosen, keep: 9)
        }
        LuskoBackupScrub.wait()
        suite.expect(world.saved().count == 1 && world.holding(secret).isEmpty, "the file built before the deletion is cleaned")
        suite.expect(LuskoBackupScrub.waiting(world.paths).isEmpty, "a default folder never made is not waited for")
    }

    /// Damaged, or written by a newer build: these may be the only bytes, so a removal leaves them alone.
    private static func unreadable(_ suite: TestSuite, _ world: World) throws {
        let damaged = Data("[{\"text\":\"\(secret)".utf8)
        let newerHistory = Data("{\"version\":2,\"entries\":[{\"text\":\"\(secret)\"}]}".utf8)
        let newerCollections = Data("{\"version\":2,\"collections\":[{\"id\":\"c\",\"items\":[{\"text\":\"\(secret)\"}]}]}".utf8)
        let renamed = Data("{\"version\":2,\"folders\":[{\"text\":\"\(secret)\"}]}".utf8)
        var files: [URL: Data] = [:]
        func put(_ url: URL, _ data: Data) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            files[url] = data
        }
        try put(world.paths.support.appendingPathComponent(LuskoBackupData.collectionsPath), damaged)
        try put(world.paths.support.appendingPathComponent(LuskoBackupData.pendingCollectionsPath), renamed)
        let imports = world.paths.support.appendingPathComponent("settings-import-backup")
        for (stamp, history, collections) in [("a", damaged, newerCollections), ("b", newerHistory, damaged)] {
            try put(imports.appendingPathComponent("\(stamp)/ClipboardHistory.json"), history)
            try put(imports.appendingPathComponent("\(stamp)/\(LuskoBackupData.collectionsPath)"), collections)
            let backup: [String: Any] = [SettingsBackupSupport.formatVersionKey: 1,
                                         SettingsBackupSupport.settingsKey: [DefaultsKey.clipboardHistoryEntries: history],
                                         LuskoSettingsBundle.filesKey: ["ClipboardHistory.json": history,
                                                                        LuskoBackupData.collectionsPath: collections]]
            try put(world.chosen.appendingPathComponent("Lusko Backup \(stamp).plist"),
                    PropertyListSerialization.data(fromPropertyList: backup, format: .xml, options: 0))
        }

        for removal in [LuskoBackupScrub.Removal(texts: [secret], collections: true), .erase] {
            LuskoBackupScrub.record(removal, paths: world.paths)
            LuskoBackupScrub.wait()
            for (url, data) in files {
                suite.expect((try? Data(contentsOf: url)) == data,
                             "\(url.path.dropFirst(world.root.path.count)) is byte for byte as it was")
            }
        }
    }

    private static func ledger(_ suite: TestSuite) {
        var ledger = LuskoClipboardLedger()
        var first = ClipboardHistoryEntry(text: "one", copiedAt: Date())
        let second = ClipboardHistoryEntry(text: "two", copiedAt: Date())
        let twin = ClipboardHistoryEntry(text: "two", copiedAt: Date())
        _ = ledger.departedClips([first, second, twin])
        first.text = "edited"
        let gone = ledger.departedClips([first, twin])
        suite.expect(gone.texts == ["one"], "an edit's old words go, words another entry holds do not: \(gone.texts)")
    }

    private static func wiring(_ suite: TestSuite) {
        func source(_ path: String) -> String { (try? String(contentsOfFile: "Sources/Vorssaint/" + path, encoding: .utf8)) ?? "" }
        let history = source("Services/Clipboard/ClipboardHistoryService.swift")
        let clear = history.components(separatedBy: "func clearRecent(").last?.components(separatedBy: "func canMove(").first ?? ""
        suite.expect(clear.contains("scrubBackups(.clear(keeping: entries.map(\\.text)))"), "Clear history reaches the backups")
        let persist = history.components(separatedBy: "private func persist() {").last ?? ""
        suite.expect(persist.contains("defer { LuskoBackupScrub.record(removal) }"), "and so does every other departure")
        suite.expect(source("Lusko/Features/ClipOrganizer/Live/LuskoClipService.swift").contains("history.scrubBackups(.erase)"),
                     "and Erase everything")
    }
}
