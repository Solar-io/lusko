// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Backup and restore, end to end: export, wipe, import, compare; an export from
// format version 1 still imports; the clipboard and secret rules; and the nightly
// backup's names, retention, schedule and folder write. Real UserDefaults suites
// and temporary folders; the expected values are written out by hand.
// Run with `./build.sh --test-suite=lusko-backup`.

import Foundation

enum LuskoBackupTests {
    static func run(_ suite: TestSuite) {
        LuskoBackupScrubTests.run(suite)
        meetings(suite)
        foreignMeetings(suite)
        suite.run("Backup.testExportWipeImportCompare") { roundTrip(suite) }
        suite.run("Backup.testVersionOneExportStillImports") { versionOne(suite) }
        suite.run("Backup.testClipboardKeepsTextOnlyAndNoSecrets") { clipboardRules(suite) }
        suite.run("Backup.testRestoreKeepsThisMacsClipboardPictures") { clipboardMerge(suite) }
        suite.run("Backup.testRetentionPrunesOnlyOurFiles") { retention(suite) }
        suite.run("Backup.testNightlyScheduleOncePerDayFromTwo") { schedule(suite) }
        suite.run("Backup.testWriteKeepsNewestAndFailsClosed") { writeFolder(suite) }
    }

    // MARK: Fixtures

    /// Preferences that must come back: one upstream key and four Lusko keys.
    private static let preferenceKeys = [DefaultsKey.autoQuitEnabled, "mixer.zz.testBool", "mixer.zz.testString",
                                         "mixer.capturePlus.rulerSensitivity", "mixerHiddenThing"]
    /// Files that must come back: the config, a profile, the clipboard history and the scratchpad.
    private static let fileNames = ["config.json", "writer/profiles/custom.json",
                                    "ClipboardHistory.json", "Scratchpad.json"]

    private static let config = "{\"filer\":{\"provider\":\"local\",\"inputTokens\":3}}"
    private static let profile = "{\"name\":\"Plain\"}"
    private static let scratchpad = "{\"name\":\"Notes\",\"text\":\"draft line\"}"

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Meeting text crosses to a second Mac; the audio stays.
    private static func meetings(_ suite: TestSuite) {
        let first = temp(), second = temp()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        let here = first.appendingPathComponent("cloud.noet.lusko"), there = second.appendingPathComponent("cloud.noet.lusko")
        let folder = "Lusko/Meetings/20261225-090000-ABC123/"
        for (name, text) in [("meeting.json", "{\"id\":\"20261225-090000-ABC123\",\"title\":\"Standup\"}"), ("transcript.json", "{\"text\":\"hello\"}"),
                             ("notes.json", "{\"summary\":\"ship\"}"), ("me.caf", "audio")] {
            write(Data(text.utf8), first, folder + name)
        }
        let files = LuskoSettingsBundle.exportedFiles(container: here)
        suite.expect(files.keys.filter { $0.hasPrefix("meetings/") }.sorted()
                        == ["meetings/20261225-090000-ABC123/meeting.json", "meetings/20261225-090000-ABC123/notes.json",
                            "meetings/20261225-090000-ABC123/transcript.json"],
                     "backup: meeting details, transcript and notes are carried, never the audio")
        var extras = LuskoSettingsBundle.Extras()
        extras.files = files
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        do {
            try LuskoSettingsBundle.apply(extras, to: defaults, domainName: name, container: there)
        } catch {
            suite.expect(false, "backup: meetings restore: \(error)")
        }
        let restored = read(second, folder + "transcript.json").map { String(decoding: $0, as: UTF8.self) }
        let mode = (try? FileManager.default.attributesOfItem(atPath: second.appendingPathComponent(folder + "notes.json").path))?[.posixPermissions] as? Int
        suite.expect(restored?.contains("hello") == true && mode == 0o600,
                     "backup: a second Mac gets the meeting back, readable by its owner only")
        suite.expect(!LuskoSettingsBundle.isIncludedFile("meetings/../meeting.json")
                        && !LuskoSettingsBundle.isIncludedFile("meetings/x/other.json"),
                     "backup: a file cannot name anything else under meetings")
    }

    /// A crafted meeting.json cannot point the app outside the meetings folder.
    private static func foreignMeetings(_ suite: TestSuite) {
        let root = temp()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = "20261225-090000-ABC123", keep = "keep.txt"
        let crafted = Data("{\"id\":\"../..\",\"title\":\"x\",\"startedAt\":\"2026-12-25T09:00:00Z\",\"seconds\":1,\"state\":\"recorded\",\"interrupted\":false}".utf8)
        write(crafted, root, "a/Meetings/\(folder)/meeting.json")
        write(Data("mine".utf8), root, keep)
        let store = LuskoMeetingStore(root: root.appendingPathComponent("a/Meetings"))
        suite.expect(store.list().isEmpty, "meetings: an id that is not the folder's name is not listed")
        suite.expect((try? store.write(["a": 1], id: "../..", name: "out.json")) == nil && read(root, "out.json") == nil,
                     "meetings: nothing is written outside the folder")
        try? store.delete("../..")
        try? store.delete(folder)
        suite.expect(read(root, keep) != nil, "meetings: nothing is deleted outside the folder")
        let payload: [String: Any] = [LuskoSettingsBundle.extrasVersionKey: LuskoSettingsBundle.extrasVersion,
                                      LuskoSettingsBundle.filesKey: ["meetings/\(folder)/meeting.json": crafted,
                                                                     "meetings/\(folder)/notes.json": Data("{}".utf8)]]
        suite.expect(LuskoSettingsBundle.extras(from: payload).files.isEmpty,
                     "backup: a meeting naming another id is not imported, nor are its files")
    }

    private static func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static func entry(_ id: String, _ text: String, kind: ClipboardHistoryEntryKind = .text,
                              filePaths: [String] = [], imageFile: String? = nil) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(id: UUID(uuidString: id)!, text: text,
                              copiedAt: Date(timeIntervalSince1970: 1_790_000_000), kind: kind,
                              filePaths: filePaths, imageFile: imageFile,
                              imageHash: imageFile == nil ? nil : "hash", imageWidth: imageFile == nil ? nil : 2,
                              imageHeight: imageFile == nil ? nil : 2)
    }

    private static func historyData(_ entries: [ClipboardHistoryEntry]) -> Data {
        ClipboardHistoryEditing.encodedHistory(entries)!.data
    }

    // MARK: Helpers

    private static func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-backup-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func freshDefaults() -> (UserDefaults, String) {
        let name = "vorss.tests.mixer.backup." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private static func write(_ data: Data, _ root: URL, _ relative: String) {
        let url = root.appendingPathComponent(relative)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    private static func read(_ root: URL, _ relative: String) -> Data? {
        try? Data(contentsOf: root.appendingPathComponent(relative))
    }

    /// JSON with sorted keys, so two files that differ only in layout compare equal.
    private static func canonical(_ data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed]) {
            return String(decoding: sorted, as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The restorable state of one install: the preferences above and the files above, canonicalized.
    private static func state(_ defaults: UserDefaults, _ container: URL) -> [String: String] {
        var out: [String: String] = [:]
        for key in preferenceKeys {
            if let value = defaults.object(forKey: key) { out["pref:\(key)"] = "\(value)" }
        }
        for relative in fileNames {
            if let data = read(container, relative) { out["file:\(relative)"] = canonical(data) }
        }
        return out
    }

    private static func payload(of data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    // MARK: Round trip

    private static func roundTrip(_ suite: TestSuite) {
        // A populated install, both halves.
        let (live, liveName) = freshDefaults()
        live.set(false, forKey: DefaultsKey.autoQuitEnabled)
        live.set(true, forKey: "mixer.zz.testBool")
        live.set("formal", forKey: "mixer.zz.testString")
        live.set(42.5, forKey: "mixer.capturePlus.rulerSensitivity")
        live.set(["a", "b"], forKey: "mixerHiddenThing")
        let container = temp()
        write(Data(config.utf8), container, "config.json")
        write(Data(profile.utf8), container, "writer/profiles/custom.json")
        write(Data(scratchpad.utf8), container, "Scratchpad.json")
        write(historyData([entry("1B0E4C1A-0000-4000-8000-000000000001", "alpha"),
                           entry("1B0E4C1A-0000-4000-8000-000000000002", "beta")]),
              container, "ClipboardHistory.json")
        let before = state(live, container)
        suite.expect(before.count == preferenceKeys.count + fileNames.count,
                     "the source holds every key and file the test names: \(before.count)")

        guard let exported = SettingsBackupSupport.exportData(appVersion: "test", defaults: live,
                                                       domainName: liveName, container: container) else {
            suite.expect(false, "export produced no file"); return
        }

        // Wipe: the preferences and the files are gone from this Mac.
        live.removePersistentDomain(forName: liveName)
        try? FileManager.default.removeItem(at: container)
        suite.expect(state(live, container).isEmpty, "the wipe leaves nothing behind")

        // Import into a clean install.
        guard let file = payload(of: exported) else { suite.expect(false, "export is not a property list"); return }
        let settings = SettingsBackupSupport.sanitizedSettings(from: file) ?? [:]
        let extras = LuskoSettingsBundle.extras(from: file)
        let (fresh, freshName) = freshDefaults()
        let freshContainer = temp()
        suite.expect(SettingsBackupSupport.restore(settings: settings, mixer: extras, into: fresh,
                                            domainName: freshName, container: freshContainer),
                     "the import reports success")

        // Compare with what was there before the export.
        let after = state(fresh, freshContainer)
        suite.expect(after == before, "after export, wipe and import the state matches: \(after.keys.sorted())")
        suite.expect(fresh.bool(forKey: DefaultsKey.autoQuitEnabled) == false, "an upstream preference comes back")
        suite.expect(read(freshContainer, "ClipboardHistory.json").map { String(decoding: $0, as: UTF8.self).contains("beta") } == true,
                     "the clipboard text comes back")
    }

    // MARK: Format version

    /// The layout a version 1 build wrote: the upstream envelope, the Lusko preferences and
    /// the config file. Kept as written, so a future format change is tested against it.
    private static let versionOneExport = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
        <key>vorssaintBackupVersion</key><integer>1</integer>
        <key>vorssaintBackupAppVersion</key><string>3.4.1</string>
        <key>settings</key><dict><key>autoQuitEnabled</key><false/></dict>
        <key>mixerExtrasVersion</key><integer>1</integer>
        <key>mixerDefaults</key><dict><key>mixer.zz.testString</key><string>formal</string></dict>
        <key>mixerFiles</key><dict><key>config.json</key><data>eyJmaWxlciI6eyJwcm92aWRlciI6ImxvY2FsIn19</data></dict>
    </dict></plist>
    """

    private static func versionOne(_ suite: TestSuite) {
        guard let file = payload(of: Data(versionOneExport.utf8)) else {
            suite.expect(false, "the version 1 fixture is not a property list"); return
        }
        suite.expect(SettingsBackupSupport.formatVersion(from: file) == 1, "the fixture is a version 1 envelope")
        suite.expect(LuskoSettingsBundle.migrated(file)?[LuskoSettingsBundle.extrasVersionKey] as? Int == 2,
                     "a version 1 Lusko half migrates to the current version, 2")

        let settings = SettingsBackupSupport.sanitizedSettings(from: file) ?? [:]
        suite.expect(settings[DefaultsKey.autoQuitEnabled] as? Bool == false, "the upstream half of a version 1 file still reads")

        let extras = LuskoSettingsBundle.extras(from: file)
        suite.expect(extras.defaults["mixer.zz.testString"] != nil, "the version 1 Lusko preference is read")
        suite.expect(extras.files.keys.sorted() == ["config.json"], "a version 1 file carries its one config file")
        suite.expect(extras.files["config.json"].map(canonical) == "{\"filer\":{\"provider\":\"local\"}}",
                     "the version 1 config is intact")

        // Importing it leaves this Mac's clipboard and scratchpad alone: a version 1 file has neither.
        let (local, localName) = freshDefaults()
        let localContainer = temp()
        let localHistory = historyData([entry("1B0E4C1A-0000-4000-8000-000000000009", "kept here")])
        write(localHistory, localContainer, "ClipboardHistory.json")
        write(Data(scratchpad.utf8), localContainer, "Scratchpad.json")
        suite.expect(SettingsBackupSupport.restore(settings: settings, mixer: extras, into: local,
                                            domainName: localName, container: localContainer),
                     "the version 1 file imports")
        suite.expect(local.string(forKey: "mixer.zz.testString") == "formal", "the version 1 preference is restored")
        suite.expect(read(localContainer, "config.json").map(canonical) == "{\"filer\":{\"provider\":\"local\"}}",
                     "the version 1 config is restored")
        suite.expect(read(localContainer, "ClipboardHistory.json") == localHistory,
                     "a version 1 file does not touch this Mac's clipboard history")
        suite.expect(read(localContainer, "Scratchpad.json").map(canonical) == canonical(Data(scratchpad.utf8)),
                     "a version 1 file does not touch this Mac's scratchpad")
    }

    // MARK: Clipboard rules

    private static func clipboardRules(_ suite: TestSuite) {
        let raw = historyData([
            entry("1B0E4C1A-0000-4000-8000-000000000001", "alpha"),
            entry("1B0E4C1A-0000-4000-8000-000000000002", "password=hunter2-SECRET"),
            entry("1B0E4C1A-0000-4000-8000-000000000003", "", kind: .image, imageFile: "pic-1.png"),
            entry("1B0E4C1A-0000-4000-8000-000000000004", "", kind: .files, filePaths: ["/Users/example/a.txt"]),
            entry("1B0E4C1A-0000-4000-8000-000000000005", "beta"),
            entry("1B0E4C1A-0000-4000-8000-000000000006", "https://user:pass@host/x"),
            entry("1B0E4C1A-0000-4000-8000-000000000007", "open https://alice:hunter9@intranet.example/x now"),
            entry("1B0E4C1A-0000-4000-8000-000000000008", "https://example.com/page"),
        ])
        guard let portable = LuskoBackupData.portableClipboardHistory(raw),
              let entries = try? JSONDecoder().decode([ClipboardHistoryEntry].self, from: portable) else {
            suite.expect(false, "the clipboard history sanitizes"); return
        }
        suite.expect(entries.map(\.text) == ["alpha", "beta", "https://example.com/page"],
                     "the ordinary text and plain URLs travel: \(entries.map(\.text))")
        let text = String(decoding: portable, as: UTF8.self)
        suite.expect(!text.contains("hunter2"), "a secret-looking entry is never exported")
        suite.expect(!text.contains("user:pass") && !text.contains("alice:"),
                     "a URL carrying a username and password is never exported, copied whole or inside text")
        suite.expect(!text.contains("pic-1.png") && !text.contains("/Users/example"),
                     "image and file entries, with their paths, are never exported")
        suite.expect(LuskoBackupData.portableClipboardHistory(Data("not a history".utf8)) == nil,
                     "a file that is not a clipboard history is not carried")

        // The same file through the real export and import paths, not just the rule.
        let container = temp()
        write(raw, container, "ClipboardHistory.json")
        let exportedFile = LuskoSettingsBundle.exportedFiles(container: container)["ClipboardHistory.json"] ?? Data()
        let exportedText = String(decoding: exportedFile, as: UTF8.self)
        suite.expect(exportedText.contains("alpha") && exportedText.contains("beta"),
                     "the export path carries the text entries")
        suite.expect(!exportedText.contains("hunter2") && !exportedText.contains("pic-1.png"),
                     "the export path leaves out the secret-looking entry and the image")
        var forged: [String: Any] = [LuskoSettingsBundle.extrasVersionKey: LuskoSettingsBundle.extrasVersion]
        forged[LuskoSettingsBundle.filesKey] = ["ClipboardHistory.json": raw]
        let imported = LuskoSettingsBundle.extras(from: forged).files["ClipboardHistory.json"] ?? Data()
        suite.expect(!String(decoding: imported, as: UTF8.self).contains("hunter2"),
                     "the import path drops a secret-looking entry even when the file carries one")
    }

    private static func clipboardMerge(_ suite: TestSuite) {
        let restored = historyData([entry("1B0E4C1A-0000-4000-8000-000000000001", "alpha")])
        let local = historyData([
            entry("1B0E4C1A-0000-4000-8000-000000000003", "", kind: .image, imageFile: "pic-1.png"),
            entry("1B0E4C1A-0000-4000-8000-000000000004", "", kind: .files, filePaths: ["/Users/example/a.txt"]),
            entry("1B0E4C1A-0000-4000-8000-000000000009", "old local text"),
        ])
        let merged = LuskoBackupData.restoredClipboardHistory(restored: restored, local: local)
        let entries = (try? JSONDecoder().decode([ClipboardHistoryEntry].self, from: merged)) ?? []
        suite.expect(entries.contains { $0.kind == .image && $0.imageFile == "pic-1.png" },
                     "this Mac's clipboard image survives the restore")
        suite.expect(entries.contains { $0.kind == .files }, "this Mac's copied file entry survives the restore")
        suite.expect(entries.contains { $0.text == "alpha" }, "the restored text is there")
        suite.expect(!entries.contains { $0.text == "old local text" },
                     "this Mac's text entries are replaced by the backup's, as settings are")
        suite.expect(LuskoBackupData.restoredClipboardHistory(restored: restored, local: nil) == restored,
                     "with no local history the restored bytes are used as they are")
    }

    // MARK: Nightly backup: names and retention

    private static func retention(_ suite: TestSuite) {
        suite.expect(LuskoNightlyBackupSupport.fileName(for: at(11, 25, 2, 30), calendar: utc)
                     == "Lusko Backup 2026-11-25 023000.plist", "the file is named by local date and time")
        suite.expect(LuskoNightlyBackupSupport.isBackupName("Lusko Backup 2026-11-25 023000.plist"), "our name is recognized")
        suite.expect(!LuskoNightlyBackupSupport.isBackupName("Lusko Backup 2026-11-25 02300.plist"), "a short stamp is not ours")
        suite.expect(!LuskoNightlyBackupSupport.isBackupName("notes.plist"), "an unrelated file is not ours")
        suite.expect(!LuskoNightlyBackupSupport.isBackupName("Lusko Backup 2026-11-25 023000.txt"), "the wrong extension is not ours")

        // Sixteen backups, one per day, plus files that are not ours.
        var names: [String] = (1...16).map { LuskoNightlyBackupSupport.fileName(for: at(11, $0, 2), calendar: utc) }
        names += ["notes.txt", "Lusko Backup portable copy.plist"]
        let pruned = LuskoNightlyBackupSupport.filesToPrune(names: names, keep: 14)
        suite.expect(pruned.sorted() == [LuskoNightlyBackupSupport.fileName(for: at(11, 1, 2), calendar: utc),
                                         LuskoNightlyBackupSupport.fileName(for: at(11, 2, 2), calendar: utc)],
                     "with 16 backups and keep 14, the two oldest are pruned: \(pruned)")
        suite.expect(!pruned.contains("notes.txt") && !pruned.contains("Lusko Backup portable copy.plist"),
                     "files that are not ours are never pruned")

        let newest = ["Lusko Backup 2026-11-27 020000.plist", "Lusko Backup 2026-11-26 020000.plist",
                      "Lusko Backup 2026-11-25 020000.plist"]
        suite.expect(LuskoNightlyBackupSupport.filesToPrune(names: newest, keep: 1, protecting: newest[2])
                     == [newest[1]], "a file being written is never pruned, even when its name sorts old")
        suite.expect(LuskoNightlyBackupSupport.filesToPrune(names: newest, keep: 3).isEmpty, "keep 3 removes nothing")
        suite.expect(LuskoNightlyBackupSupport.filesToPrune(names: newest, keep: 0).count == 2,
                     "a retention of zero is read as one: the newest is always kept")

        suite.expect(LuskoNightlyBackupSupport.retention(nil) == 14, "the default retention is 14")
        suite.expect(LuskoNightlyBackupSupport.retention(0) == 1, "a retention below one is raised to one")
        suite.expect(LuskoNightlyBackupSupport.retention(500) == 90, "a retention above the offered range is lowered")
        suite.expect(LuskoNightlyBackupSupport.retention(7) == 7, "a value in range is kept")
    }

    // MARK: Nightly backup: schedule

    private static func schedule(_ suite: TestSuite) {
        let calendar = utc
        suite.expect(!LuskoNightlyBackupSupport.isDue(now: at(11, 25, 1, 59), lastAttempt: nil, calendar: calendar),
                     "before 02:00 the first backup waits")
        suite.expect(LuskoNightlyBackupSupport.isDue(now: at(11, 25, 2, 0), lastAttempt: nil, calendar: calendar),
                     "at 02:00 with no earlier attempt, it is due")
        suite.expect(!LuskoNightlyBackupSupport.isDue(now: at(11, 25, 9, 0), lastAttempt: at(11, 25, 2, 5), calendar: calendar),
                     "later the same day it has already run, so it is not due again")
        suite.expect(LuskoNightlyBackupSupport.isDue(now: at(11, 26, 2, 1), lastAttempt: at(11, 25, 2, 5), calendar: calendar),
                     "the next night it is due")
        suite.expect(LuskoNightlyBackupSupport.isDue(now: at(11, 25, 9, 0), lastAttempt: at(11, 22, 2, 5), calendar: calendar),
                     "a night missed while the app was closed runs at the next check after 02:00")
        suite.expect(!LuskoNightlyBackupSupport.isDue(now: at(11, 25, 23, 30), lastAttempt: at(11, 25, 2, 0), calendar: calendar),
                     "a failed attempt today is not retried every half hour")
        suite.expect(LuskoNightlyBackupSupport.isDue(now: at(11, 25, 3, 0), lastAttempt: at(11, 26, 2, 5), calendar: calendar),
                     "a clock set back past the last attempt makes the backup due")
    }

    // MARK: Nightly backup: the folder write

    private static func writeFolder(_ suite: TestSuite) {
        let root = temp()
        let folder = root.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("mine".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        for day in 1...15 {
            do {
                try LuskoNightlyBackupSupport.write(Data("day \(day)".utf8),
                                                    named: LuskoNightlyBackupSupport.fileName(for: at(11, day, 2), calendar: utc),
                                                    in: folder, keep: 14)
            } catch {
                suite.expect(false, "writing day \(day) threw \(error)"); return
            }
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let backups = names.filter(LuskoNightlyBackupSupport.isBackupName)
        suite.expect(backups.count == 14, "fifteen nightly writes leave the newest fourteen: \(backups.count)")
        suite.expect(!names.contains(LuskoNightlyBackupSupport.fileName(for: at(11, 1, 2), calendar: utc)),
                     "the oldest backup is the one removed")
        suite.expect(names.contains("notes.txt"), "a file the user keeps in the folder is never removed")
        let newest = folder.appendingPathComponent(LuskoNightlyBackupSupport.fileName(for: at(11, 15, 2), calendar: utc))
        suite.expect((try? Data(contentsOf: newest)).map { String(decoding: $0, as: UTF8.self) } == "day 15",
                     "the newest backup holds its own content")
        let mode = (try? FileManager.default.attributesOfItem(atPath: newest.path))?[.posixPermissions] as? Int
        suite.expect(mode == 0o600, "a backup is readable by its owner only")

        // A folder that cannot be made: nothing is written, and the error reaches the caller.
        let blocker = root.appendingPathComponent("not-a-folder")
        try? Data().write(to: blocker)
        var threw = false
        do {
            try LuskoNightlyBackupSupport.write(Data("x".utf8), named: "Lusko Backup 2026-11-25 020000.plist",
                                                in: blocker, keep: 14)
        } catch {
            threw = true
        }
        suite.expect(threw, "a folder that cannot be created reports the failure")
    }
}
