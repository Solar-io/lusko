// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The first save that adds rich content keeps an exact copy of the old file
// (`Scratchpad.pre-rich.json`) before it changes anything. Real files in a
// disposable temporary directory; the real container is never touched.
// Run with `./build.sh --test-suite=storage`.

import AppKit
import Foundation

enum ScratchpadRichStoreContract {
    static func run(_ suite: TestSuite) {
        suite.run("ScratchpadRichStore.testLoadWritesNothing") { loadOnly(suite) }
        suite.run("ScratchpadRichStore.testFirstRichSaveBacksUpFirst") { backup(suite) }
        suite.run("ScratchpadRichStore.testBackupFailureBlocksTheSave") { failure(suite) }
        suite.run("ScratchpadRichStore.testExistingBackupIsNeverOverwritten") { existing(suite) }
        suite.run("ScratchpadRichStore.testFormattingOnlyEditsSave") { formattingOnly(suite) }
        suite.run("ScratchpadRichStore.testCorruptRichLeavesOtherPads") { corruptRich(suite) }
        suite.run("ScratchpadRichStore.testHostileInputIsFast") { hostile(suite) }
        suite.run("ScratchpadRichStore.testUnreadableRichSurvivesOtherSaves") { unreadableRich(suite) }
        suite.run("ScratchpadRichStore.testMarkdownEditsAreBackedUpBeforeRichReturns") { markdownThenRich(suite) }
        suite.run("ScratchpadRichStore.testStampedBackupsAreCapped") { cappedBackups(suite) }
        suite.run("ScratchpadRichStore.testRetentionDeletesOldBackups") { retentionBackups(suite) }
    }

    private static let now = Date(timeIntervalSince1970: 1_784_000_000)
    private static let oldDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// A v1 file with an odd layout, so any rewrite shows up byte for byte.
    private static func originalFile(_ ids: [UUID]) -> Data {
        let json = """
        {"selectedID" : "\(ids[0].uuidString)",  "pads" : [
          {"id":"\(ids[0].uuidString)","name":"Notes","text":"# Title\\n- one **two**","modifiedAt":775000000},
          {"id":"\(ids[1].uuidString)","name":"Second","text":"plain words"}]}
        """
        return Data(json.utf8)
    }

    private static func fixture(_ suite: TestSuite, _ body: (URL, URL, UserDefaults, [UUID], Data) throws -> Void) {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("scratchpad-rich-" + UUID().uuidString)
        let suiteName = "com.vorssaint.tests.scratchpad.rich.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? manager.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suiteName)
        }
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let ids = [UUID(), UUID()]
            let data = originalFile(ids)
            let file = directory.appendingPathComponent("Scratchpad.json")
            try data.write(to: file)
            try manager.setAttributes([.posixPermissions: 0o644, .modificationDate: oldDate], ofItemAtPath: file.path)
            try body(directory, file, defaults, ids, data)
        } catch {
            suite.expect(false, "rich store fixture completes: \(error)")
        }
    }

    private static func boldEdit(_ document: ScratchpadDocument) -> ScratchpadDocument {
        var edited = document
        let rich = edited.pads[0].richContent.applying(.bold, selection: NSRange(location: 0, length: 5)).rich
        edited.updateSelectedRich(rich, modifiedAt: now)
        return edited
    }

    private static func attribute(_ url: URL, _ key: FileAttributeKey) -> Any? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[key]
    }

    private static func backupExists(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("Scratchpad.pre-rich.json").path)
    }

    private static func loadOnly(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, _, original in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(try Data(contentsOf: file) == original, "load alone leaves the file's bytes exactly as they were")
            suite.expect((attribute(file, .modificationDate) as? Date) == oldDate, "load alone leaves the modification time alone")
            suite.expect(!backupExists(directory), "load alone makes no backup")
            suite.expect(loaded.pads.allSatisfy { $0.rich == nil }, "load alone adds no rich field to any pad")
            suite.expect(loaded.pads[0].richContent.string == "Title\none two", "a pad still shows converted when asked")
            // Saving a document that merely displayed a pad writes nothing.
            var shown = loaded
            shown.updateSelectedRich(loaded.pads[0].richContent, modifiedAt: now)
            let saved = store.save(shown)
            let unchanged = try Data(contentsOf: file) == original
            suite.expect(saved && unchanged, "saving a merely displayed pad writes nothing")
        }
    }

    private static func backup(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, _, original in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            let backupURL = directory.appendingPathComponent("Scratchpad.pre-rich.json")
            var mainBytesAtBackupTime: Data?
            store.backupWriter = { data, url in
                mainBytesAtBackupTime = try? Data(contentsOf: file)
                return PrivateFileStore.write(data, to: url)
            }
            let edited = boldEdit(loaded)
            suite.expect(store.save(edited), "the first rich save succeeds")
            suite.expect(mainBytesAtBackupTime == original, "the backup is written BEFORE the main file changes")
            suite.expect((try? Data(contentsOf: backupURL)) == original, "the backup is byte-identical to the file it replaced")
            suite.expect((attribute(backupURL, .posixPermissions) as? Int) == 0o600, "the backup is owner-only")
            let saved = try Data(contentsOf: file)
            suite.expect(saved != original && ScratchpadStore.fileHasRichField(saved)
                         && ScratchpadDocument.decoded(saved, defaultName: "Scratchpad") == edited,
                         "the main file now holds the rich content")
            // A later edit does not back up again: the file already has rich.
            var calls = 0
            store.backupWriter = { _, _ in calls += 1; return true }
            var again = edited
            again.updateSelectedRich(again.pads[0].richContent.applying(.italic, selection: NSRange(location: 6, length: 3)).rich,
                                     modifiedAt: now)
            suite.expect(store.save(again) && calls == 0, "later saves make no second backup")
        }
        fixture(suite) { directory, _, defaults, _, _ in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            var loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            loaded.updateSelectedText("changed in markdown mode", modifiedAt: now)
            suite.expect(store.save(loaded) && backupExists(directory), "a first save over an old file keeps the true original")
        }
        // Picking another tab rewrites the file before any edit: the backup must
        // still be the original, byte for byte, never the re-encoded file.
        fixture(suite) { directory, file, defaults, ids, original in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            var document = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            document.selectedID = ids[1]
            suite.expect(store.save(document), "selecting another tab saves")
            suite.expect(try Data(contentsOf: file) != original, "the tab switch rewrote the file")
            let backupURL = directory.appendingPathComponent("Scratchpad.pre-rich.json")
            suite.expect((try? Data(contentsOf: backupURL)) == original, "the backup is the original bytes after a tab switch")
            // Then an edit and a rich save: the true original stays the first backup.
            document.updateSelectedText("edited", modifiedAt: now)
            suite.expect(store.save(document), "an edit saves")
            document.selectedID = ids[0]
            document.updateSelectedRich(document.pads[0].richContent.applying(.bold, selection: NSRange(location: 0, length: 5)).rich, modifiedAt: now)
            suite.expect(store.save(document), "a rich save works")
            suite.expect((try? Data(contentsOf: backupURL)) == original, "pre-rich.json is still the original")
        }
    }

    private static func failure(_ suite: TestSuite) {
        for mode in ["refuses", "writes the wrong bytes", "claims success and writes nothing"] {
            fixture(suite) { directory, file, defaults, _, original in
                var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
                let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
                store.backupWriter = { _, url in
                    switch mode {
                    case "refuses": return false
                    case "writes the wrong bytes": return PrivateFileStore.write(Data("not the original".utf8), to: url)
                    default: return true
                    }
                }
                suite.expect(!store.save(boldEdit(loaded)), "backup that \(mode): the save fails")
                suite.expect(try Data(contentsOf: file) == original, "backup that \(mode): the main file is untouched")
                suite.expect(store.lastSavedDocument == loaded, "backup that \(mode): the document is not marked saved")
                // With a working backup the same edit saves. (Remove the bad copy the
                // 'wrong bytes' writer left, as a person would.)
                store.backupWriter = { data, url in PrivateFileStore.write(data, to: url) }
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("Scratchpad.pre-rich.json"))
                suite.expect(store.save(boldEdit(loaded)), "backup that \(mode): a retry with a working backup succeeds")
                suite.expect((try? Data(contentsOf: directory.appendingPathComponent("Scratchpad.pre-rich.json"))) == original,
                             "backup that \(mode): and the retry's backup is the original")
            }
        }
    }

    private static func existing(_ suite: TestSuite) {
        // A genuine earlier copy (a readable pre-rich file) is kept as it is.
        fixture(suite) { directory, file, defaults, ids, _ in
            let backupURL = directory.appendingPathComponent("Scratchpad.pre-rich.json")
            let earlier = Data("""
            {"pads":[{"id":"\(ids[0].uuidString)","name":"Old","text":"an earlier version"}],"selectedID":"\(ids[0].uuidString)"}
            """.utf8)
            try earlier.write(to: backupURL)
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            var calls = 0
            store.backupWriter = { data, url in calls += 1; return PrivateFileStore.write(data, to: url) }
            suite.expect(store.save(boldEdit(loaded)), "an existing earlier backup does not block the save")
            suite.expect(try Data(contentsOf: backupURL) == earlier,
                         "an existing backup is never overwritten")
            // The earlier copy is not this file, so the file gets a backup of its own.
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix("Scratchpad.pre-rich-") && $0.hasSuffix(".json") }
            suite.expect(calls == 1 && names.count == 1, "a differing earlier copy leaves the file its own backup: \(names)")
            suite.expect(ScratchpadStore.fileHasRichField(try Data(contentsOf: file)), "and the save still went through")
        }
        // An earlier backup that is byte-identical to the file needs no second copy.
        fixture(suite) { directory, file, defaults, _, original in
            try original.write(to: directory.appendingPathComponent("Scratchpad.pre-rich.json"))
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(store.save(boldEdit(loaded)), "an identical backup does not block the save")
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix("Scratchpad.pre-rich-") }
            suite.expect(names.isEmpty, "and no second copy is made: \(names)")
        }
        // A file that merely has the name is not a backup: it is left alone and
        // the real original is saved under a name of its own, verified.
        for junk in [Data("EARLIER BACKUP".utf8), Data(), Data("{\"pads\":[]}".utf8)] {
            fixture(suite) { directory, file, defaults, _, original in
                let backupURL = directory.appendingPathComponent("Scratchpad.pre-rich.json")
                try junk.write(to: backupURL)
                var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
                let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
                suite.expect(store.save(boldEdit(loaded)), "a junk file named like the backup does not block the save")
                suite.expect(try Data(contentsOf: backupURL) == junk, "the junk file is untouched")
                let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                    .filter { $0.hasPrefix("Scratchpad.pre-rich-") && $0.hasSuffix(".json") }
                suite.expect(names.count == 1, "exactly one uniquely named backup was made: \(names)")
                if let name = names.first {
                    let copy = directory.appendingPathComponent(name)
                    suite.expect(try Data(contentsOf: copy) == original, "it is a byte-identical copy of the real original")
                    suite.expect((attribute(copy, .posixPermissions) as? Int) == 0o600, "and owner-only")
                }
                suite.expect(ScratchpadStore.fileHasRichField(try Data(contentsOf: file)), "and the save went through")
            }
        }
        // If that unique backup cannot be made, the save is refused.
        fixture(suite) { directory, file, defaults, _, original in
            try Data("junk".utf8).write(to: directory.appendingPathComponent("Scratchpad.pre-rich.json"))
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            store.backupWriter = { _, _ in false }
            suite.expect(!store.save(boldEdit(loaded)), "a failed unique backup refuses the save")
            suite.expect(try Data(contentsOf: file) == original, "and the original is untouched")
        }
    }

    /// Hostile input must not take quadratic time, and must lose nothing.
    static func hostile(_ suite: TestSuite) {
        let source = String(repeating: "[[[[`", count: 40_000)  // 200 KB
        let started = ProcessInfo.processInfo.systemUptime
        let rich = ScratchpadRichText(markdown: source)
        let mirror = ScratchpadRichText(string: source, spans: [.init(start: 0, length: 10, inline: .init(bold: true))]).markdown
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        suite.expect(elapsed < 1.0, "200 KB of [[[[` converts and exports in \(elapsed) s (limit 1 s)")
        suite.expect(rich.string == source && rich.markdown == source, "hostile input is kept as typed, every character")
        suite.expect(mirror.utf16.count > source.utf16.count, "the mirror of hostile text is still written")
        // Many short lines of markers are bounded too.
        let lines = String(repeating: "[a](http://x) `c` **b** [[ `\n", count: 5_000)
        let lineStart = ProcessInfo.processInfo.systemUptime
        let many = ScratchpadRichText(markdown: lines)
        suite.expect(ProcessInfo.processInfo.systemUptime - lineStart < 2.0 && many.markdown.contains("http://x"),
                     "thousands of marked-up lines convert quickly")
    }

    private static func formattingOnly(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, _, _ in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            let once = boldEdit(loaded)
            suite.expect(store.save(once), "a bold-only edit saves")
            // Colour-only: the Markdown text does not change at all.
            var coloured = once
            let rich = once.pads[0].richContent.applying(.color(.green), selection: NSRange(location: 0, length: 5)).rich
            coloured.updateSelectedRich(rich, modifiedAt: now.addingTimeInterval(60))
            suite.expect(coloured.pads[0].text == once.pads[0].text && coloured != once,
                         "a colour-only edit leaves the text alone but changes the document")
            let colourSaved = store.save(coloured)
            let onDisk = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            suite.expect(colourSaved && onDisk.contains("\"color\":\"green\""),
                         "a colour-only edit is written to disk")
            var reopened = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let again = try reopened.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(again.pads[0].rich == coloured.pads[0].rich && again.pads[1].rich == nil,
                         "formatting survives a restart, and the untouched pad is still plain Markdown")
            suite.expect(again.pads[1].text == "plain words", "the untouched pad keeps its text")
        }
    }

    private static func corruptRich(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, ids, _ in
            let json = """
            {"pads":[{"id":"\(ids[0].uuidString)","name":"Broken","text":"keep me","rich":{"v":1,"string":7}},
                     {"id":"\(ids[1].uuidString)","name":"Fine","text":"also keep","rich":{"v":1,"string":"also keep","spans":[{"start":0,"length":4,"bold":true}]}}],
             "selectedID":"\(ids[0].uuidString)"}
            """
            try Data(json.utf8).write(to: file)
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(loaded.pads[0].text == "keep me" && loaded.pads[0].rich == nil,
                         "a damaged rich field loads that pad from its text")
            suite.expect(loaded.pads[1].rich?.spans.first?.inline.bold == true && loaded.pads[1].text == "also keep",
                         "the other pad is untouched")
            suite.expect(try Data(contentsOf: file) == Data(json.utf8), "loading rewrites nothing")
            // The file already has rich members, so it is not mistaken for a pre-rich file.
            var edited = loaded
            edited.updateSelectedRich(loaded.pads[0].richContent.applying(.bold, selection: NSRange(location: 0, length: 4)).rich,
                                      modifiedAt: now)
            suite.expect(store.save(edited) && !backupExists(directory),
                         "a file that already has rich members is not treated as pre-rich")
        }
    }

    /// A `rich` this build cannot read (damaged, or from a newer build) stays in
    /// the file, as it was, when some other pad is saved.
    private static func unreadableRich(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, ids, _ in
            let json = """
            {"pads":[{"id":"\(ids[0].uuidString)","name":"Newer","text":"shown from text","rich":{"v":9,"string":"shown from text","future":{"layers":[1,2.5,"x",null,true],"deep":{"k":"v"}}}},
                     {"id":"\(ids[1].uuidString)","name":"Fine","text":"plain words"}],
             "selectedID":"\(ids[1].uuidString)"}
            """
            try Data(json.utf8).write(to: file)
            func richOfFirstPad(_ data: Data) -> NSDictionary? {
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                return ((object?["pads"] as? [[String: Any]])?.first?["rich"]) as? NSDictionary
            }
            let before = richOfFirstPad(Data(json.utf8))
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            var document = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(document.pads[0].rich == nil && document.pads[0].text == "shown from text",
                         "an unreadable rich member loads that pad from its text")
            // Showing the pad is not an edit.
            document.selectedID = ids[0]
            document.updateSelectedRich(document.pads[0].richContent, modifiedAt: now)
            suite.expect(document.pads[0].unreadableRich != nil, "showing the pad does not replace its unreadable rich")
            // Edit the other pad and save.
            document.selectedID = ids[1]
            document.updateSelectedText("plain words, edited", modifiedAt: now)
            suite.expect(store.save(document), "saving the other pad works")
            let after = richOfFirstPad(try Data(contentsOf: file))
            suite.expect(before != nil && after == before, "the unreadable rich is still in the file, unchanged: \(String(describing: after))")
            var reopened = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let again = try reopened.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(again.pads[1].text == "plain words, edited", "and the edit was saved")
            // An edit to that pad itself replaces it.
            var own = again
            own.selectedID = ids[0]
            own.updateSelectedText("now mine", modifiedAt: now)
            suite.expect(store.save(own), "editing the pad itself saves")
            suite.expect(richOfFirstPad(try Data(contentsOf: file)) == nil, "and replaces the unreadable rich")
        }
    }

    /// A pad edited in Markdown mode after the first backup is newer than that
    /// backup, so the first rich save afterwards backs it up too.
    private static func markdownThenRich(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, _, original in
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            var document = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(store.save(boldEdit(document)), "the first rich save works")
            suite.expect(try Data(contentsOf: directory.appendingPathComponent("Scratchpad.pre-rich.json")) == original,
                         "the original is backed up")
            // Back to Markdown: every pad loses its rich, and the user keeps typing.
            document = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            for index in document.pads.indices { document.pads[index].rich = nil }
            document.updateSelectedText("typed in markdown mode", modifiedAt: now)
            suite.expect(store.save(document), "a Markdown-mode save works")
            let markdownBytes = try Data(contentsOf: file)
            suite.expect(!ScratchpadStore.fileHasRichField(markdownBytes), "the file has no rich now")
            // And back to Rich.
            var rich = document
            rich.updateSelectedRich(rich.pads[0].richContent.applying(.bold, selection: NSRange(location: 0, length: 5)).rich,
                                    modifiedAt: now.addingTimeInterval(5))
            suite.expect(store.save(rich), "the next rich save works")
            let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix("Scratchpad.pre-rich") }
            let copies = try backups.map { try Data(contentsOf: directory.appendingPathComponent($0)) }
            suite.expect(copies.contains(markdownBytes), "the Markdown-mode file is in a backup: \(backups)")
            suite.expect(copies.contains(original), "and the original is still in one")
            for name in backups {
                let mode = attribute(directory.appendingPathComponent(name), .posixPermissions) as? Int
                suite.expect(mode == 0o600, "\(name) is owner-only")
            }
            // A failed backup refuses the save.
            document = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            for index in document.pads.indices { document.pads[index].rich = nil }
            document.updateSelectedText("more markdown", modifiedAt: now)
            suite.expect(store.save(document), "another Markdown save works")
            let plain = try Data(contentsOf: file)
            store.backupWriter = { _, _ in false }
            let refused = !store.save(boldEdit(document))
            let untouched = try Data(contentsOf: file) == plain
            suite.expect(refused && untouched,
                         "when the new backup cannot be written the rich save is refused")
        }
    }

    private static func writeBackup(_ directory: URL, _ name: String, age: TimeInterval) throws {
        let url = directory.appendingPathComponent(name)
        try Data("{\"pads\":[]}".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    private static func names(_ directory: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    /// Only the 3 newest timestamped copies are kept, and never the one just made.
    private static func cappedBackups(_ suite: TestSuite) {
        fixture(suite) { directory, file, defaults, _, original in
            // Not a genuine copy, so the save makes a new timestamped one.
            try Data("junk".utf8).write(to: directory.appendingPathComponent("Scratchpad.pre-rich.json"))
            for day in 1...5 { try writeBackup(directory, "Scratchpad.pre-rich-2026-01-0\(day)-aaaa.json", age: Double(day) * 86_400) }
            try writeBackup(directory, "Scratchpad.pre-rich-notes.txt", age: 90 * 86_400)
            try writeBackup(directory, "Other.json", age: 90 * 86_400)
            var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
            let loaded = try store.load(defaultName: "Scratchpad", retention: .never, now: now)
            suite.expect(store.save(boldEdit(loaded)), "the save makes its backup")
            let all = try names(directory)
            let stamped = all.filter { $0.hasPrefix("Scratchpad.pre-rich-") && $0.hasSuffix(".json") }
            suite.expect(stamped.count == 3, "only 3 timestamped backups remain: \(stamped.sorted())")
            suite.expect(stamped.contains("Scratchpad.pre-rich-2026-01-01-aaaa.json")
                         && stamped.contains("Scratchpad.pre-rich-2026-01-02-aaaa.json"),
                         "the newest older ones are kept: \(stamped.sorted())")
            let fresh = Array(stamped.filter { !$0.contains("-aaaa") })
            let freshBytes = fresh.first.flatMap { try? Data(contentsOf: directory.appendingPathComponent($0)) }
            suite.expect(fresh.count == 1 && freshBytes == original,
                         "and the one just written is among them")
            suite.expect(all.contains("Scratchpad.pre-rich.json") && all.contains("Scratchpad.pre-rich-notes.txt")
                         && all.contains("Other.json"), "the first backup and files that are not ours are never pruned")
        }
    }

    /// With retention on, copies older than the window go; recent ones stay.
    /// With retention off nothing is deleted.
    private static func retentionBackups(_ suite: TestSuite) {
        for retention in [ScratchpadRetention.day, .never] {
            fixture(suite) { directory, _, defaults, _, _ in
                try writeBackup(directory, "Scratchpad.pre-rich.json", age: 3 * 86_400)
                try writeBackup(directory, "Scratchpad.pre-rich-2026-01-01-old.json", age: 2 * 86_400)
                try writeBackup(directory, "Scratchpad.pre-rich-2026-01-02-new.json", age: 3_600)
                try writeBackup(directory, "Scratchpad.pre-rich-notes.txt", age: 9 * 86_400)
                var store = ScratchpadStore(directoryURL: directory, defaults: defaults)
                _ = try store.load(defaultName: "Scratchpad", retention: retention, now: now)
                let all = try names(directory)
                if retention == .day {
                    suite.expect(!all.contains("Scratchpad.pre-rich.json") && !all.contains("Scratchpad.pre-rich-2026-01-01-old.json"),
                                 "retention on deletes both kinds of old backup: \(all.sorted())")
                    suite.expect(all.contains("Scratchpad.pre-rich-2026-01-02-new.json"), "a recent backup is kept")
                    suite.expect(all.contains("Scratchpad.pre-rich-notes.txt"), "a file that is not ours is kept")
                } else {
                    suite.expect(all.contains("Scratchpad.pre-rich.json") && all.contains("Scratchpad.pre-rich-2026-01-01-old.json")
                                 && all.contains("Scratchpad.pre-rich-2026-01-02-new.json"),
                                 "retention off deletes nothing: \(all.sorted())")
                }
            }
        }
    }
}
