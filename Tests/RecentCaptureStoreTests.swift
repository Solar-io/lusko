// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum RecentCaptureStoreTests {
    /// Switching the history off deletes nothing by itself; "Move to Trash" moves, never removes.
    private static func switchingOffKeepsOrTrashes(_ suite: TestSuite) {
        let manager = FileManager.default
        let base = manager.temporaryDirectory
            .appendingPathComponent("RecentCaptureTrashTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: base) }
        let root = base.appendingPathComponent("history", isDirectory: true)
        let bin = base.appendingPathComponent("bin", isDirectory: true)
        do {
            try manager.createDirectory(at: bin, withIntermediateDirectories: true)
            let store = RecentCaptureStore(directoryURL: root)
            suite.expect(store.loadIfNeeded(), "the history opens")
            let ids = [UUID(), UUID()]
            let saved = base.appendingPathComponent("saved.mov")
            try Data("movie".utf8).write(to: saved)
            var entries = ids.map { id in
                RecentCaptureEntry(id: id, kind: .screenshot, createdAt: Date(), screenshotName: "\(id.uuidString).png",
                                   recordingPath: nil, thumbnailName: nil, scale: 1,
                                   anchorX: 0, anchorY: 0, anchorWidth: 1, anchorHeight: 1)
            }
            for id in ids { try Data(id.uuidString.utf8).write(to: root.appendingPathComponent("\(id.uuidString).png")) }
            entries.append(RecentCaptureEntry(id: UUID(), kind: .recording, createdAt: Date(), screenshotName: nil,
                                              recordingPath: saved.path, thumbnailName: nil, scale: nil,
                                              anchorX: nil, anchorY: nil, anchorWidth: nil, anchorHeight: nil))
            store.entries = entries
            suite.expect(store.persist() && store.screenshotCount == 2, "two screenshots are worth asking about")

            // One refuses to move: it must stay, file and entry.
            let stuck = "\(ids[1].uuidString).png"
            let move: (URL) throws -> Void = { url in
                if url.lastPathComponent == stuck { throw CocoaError(.fileWriteNoPermission) }
                try manager.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
            }
            suite.expect(!store.moveToTrash(move), "a capture that would not move is reported")
            suite.expect(store.entries.map(\.id) == [ids[1]]
                    && manager.fileExists(atPath: root.appendingPathComponent(stuck).path),
                   "the capture that would not move is still listed and still on disk")
            suite.expect((try? Data(contentsOf: bin.appendingPathComponent("\(ids[0].uuidString).png")))
                    == Data(ids[0].uuidString.utf8), "the other one is in the Trash, not deleted")
            suite.expect(manager.fileExists(atPath: saved.path), "a saved recording is left where it is")
        } catch {
            suite.expect(false, "capture trash test failed: \(error)")
        }
    }

    /// What the shipped `syncWithPreferences` reaches, with anything that would drop captures recorded.
    class SwitchFixture {
        struct Hotkey { func sync(enabled: Bool, shortcut: GlobalShortcut, storageKey: String) -> Bool { !enabled } }
        let hotkey = Hotkey()
        var shortcutRegistrationFailed = false
        var pendingCopy: UUID?
        var cleared = false
        func reload() {}
        func clear() { cleared = true }
        func moveToTrash(completion: @escaping (Bool) -> Void) { cleared = true }
        func hideHistoryWindow() {}
    }

    private static func switchingOffClearsNothingByItself(_ suite: TestSuite) {
        let key = DefaultsKey.recentCapturesKeepHistory
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set(false, forKey: key)
        let service = Service()
        service.syncWithPreferences()
        suite.expect(!service.cleared, "switching the history off, here or by a restore, drops nothing by itself")
    }

    static func run(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.recent-captures.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(RecentCaptureStore.keepsHistory(defaults), "capture history is kept until switched off")
        defaults.set(false, forKey: DefaultsKey.recentCapturesKeepHistory)
        suite.expect(!RecentCaptureStore.keepsHistory(defaults), "switched off, no capture is recorded")

        switchingOffClearsNothingByItself(suite)
        switchingOffKeepsOrTrashes(suite)

        suite.expect(!RecentCaptureStore.isListed(defaults), "switched off without being asked, nothing is listed")
        defaults.set(true, forKey: DefaultsKey.recentCapturesKeptByChoice)
        suite.expect(RecentCaptureStore.isListed(defaults), "captures the person chose to keep stay listed")
        defaults.set(true, forKey: DefaultsKey.recentCapturesKeepHistory)
        suite.expect(RecentCaptureStore.isListed(defaults), "switched on, the history is listed")
        defaults.set(false, forKey: DefaultsKey.recentCapturesKeepHistory)
        suite.expect(!RecentCaptureStore.isListed(defaults), "an earlier choice does not carry over to a later quiet switch-off")

        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .appendingPathComponent("RecentCaptureStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        do {
            let fresh = RecentCaptureStore(directoryURL: root)
            suite.expect(fresh.loadIfNeeded() && fresh.entries.isEmpty && fresh.persist(),
                   "a new capture history can create its first index")
            let id = UUID()
            let screenshot = root.appendingPathComponent("\(id.uuidString).png")
            let thumbnail = root.appendingPathComponent("\(id.uuidString)-thumbnail.png")
            let index = root.appendingPathComponent("history.json")
            let unrelated = root.appendingPathComponent("Notes.txt")
            let png = Data(base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aE1sAAAAASUVORK5CYII=")!
            try RecentCaptureStore.write(png, to: screenshot)
            try RecentCaptureStore.write(png, to: thumbnail)
            try Data("keep".utf8).write(to: unrelated)
            let entry = RecentCaptureEntry(
                id: id, kind: .screenshot, createdAt: Date(timeIntervalSince1970: 1),
                screenshotName: screenshot.lastPathComponent, recordingPath: nil,
                thumbnailName: thumbnail.lastPathComponent, scale: 2,
                anchorX: 0, anchorY: 0, anchorWidth: 1, anchorHeight: 1)
            fresh.entries = [entry]
            suite.expect(fresh.persist(), "a capture is committed before old files can be cleaned")
            let validIndex = try Data(contentsOf: index)
            let healthy = RecentCaptureStore(directoryURL: root)
            suite.expect(healthy.loadIfNeeded() && healthy.entries == [entry] && healthy.persist(),
                   "a readable capture history survives reload unchanged")
            suite.expect((try? Data(contentsOf: screenshot)) == png && (try? Data(contentsOf: thumbnail)) == png,
                   "a valid index retains the full capture and thumbnail")
            let directoryMode = try manager.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
            let indexMode = try manager.attributesOfItem(atPath: index.path)[.posixPermissions] as? Int
            suite.expect(directoryMode == 0o700 && indexMode == 0o600,
                   "capture history stays private to its owner")

            let corrupt = Data("{broken history".utf8)
            try corrupt.write(to: index)
            let unreadable = RecentCaptureStore(directoryURL: root)
            suite.expect(!unreadable.loadIfNeeded() && !unreadable.persist(),
                   "a corrupt index permits neither cleanup nor replacement with an empty history")
            suite.expect((try? Data(contentsOf: index)) == corrupt
                    && (try? Data(contentsOf: screenshot)) == png
                    && (try? Data(contentsOf: thumbnail)) == png,
                   "failed decoding preserves the original index and intact capture files")
            try validIndex.write(to: index)
            suite.expect(unreadable.loadIfNeeded() && unreadable.entries == [entry],
                   "a failed load can retry after the index becomes readable")

            try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: index.path)
            let deniedRead = RecentCaptureStore(directoryURL: root)
            suite.expect(!deniedRead.loadIfNeeded() && !deniedRead.persist()
                    && (try? Data(contentsOf: screenshot)) == png,
                   "a denied index read preserves captures and blocks replacement")
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path)
            suite.expect(deniedRead.loadIfNeeded() && deniedRead.entries == [entry],
                   "restored index access allows the same store to retry")

            try manager.removeItem(at: index)
            let missing = RecentCaptureStore(directoryURL: root)
            suite.expect(!missing.loadIfNeeded() && !missing.persist()
                    && manager.fileExists(atPath: screenshot.path),
                   "a missing index with existing captures never authorizes a new empty history")

            try manager.createDirectory(at: index, withIntermediateDirectories: false)
            let blockedIndex = index.appendingPathComponent("keep")
            try validIndex.write(to: blockedIndex)
            let failedRead = RecentCaptureStore(directoryURL: root)
            suite.expect(!failedRead.loadIfNeeded() && !failedRead.persist(),
                   "an index read error remains distinct from an absent history")
            unreadable.entries = []
            suite.expect(!unreadable.persist()
                    && (try? Data(contentsOf: screenshot)) == png
                    && (try? Data(contentsOf: thumbnail)) == png
                    && (try? Data(contentsOf: blockedIndex)) == validIndex,
                   "failed persistence never deletes captures from the previously committed history")
            try manager.removeItem(at: index)
            try validIndex.write(to: index)
            suite.expect(unreadable.persist()
                    && !manager.fileExists(atPath: screenshot.path)
                    && !manager.fileExists(atPath: thumbnail.path)
                    && manager.fileExists(atPath: unrelated.path),
                   "retrying an explicit removal cleans only owned images after a successful save")

            let video = root.appendingPathComponent("Original.mov")
            try Data("original video".utf8).write(to: video)
            let recordingID = UUID()
            let recordingThumbnail = root.appendingPathComponent("\(recordingID.uuidString)-thumbnail.png")
            try RecentCaptureStore.write(png, to: recordingThumbnail)
            unreadable.entries = [RecentCaptureEntry(
                id: recordingID, kind: .recording, createdAt: Date(),
                screenshotName: nil, recordingPath: video.path,
                thumbnailName: recordingThumbnail.lastPathComponent, scale: nil,
                anchorX: nil, anchorY: nil, anchorWidth: nil, anchorHeight: nil)]
            suite.expect(unreadable.persist(), "a recording history entry can be saved")
            unreadable.entries = []
            suite.expect(unreadable.persist() && manager.fileExists(atPath: video.path)
                    && !manager.fileExists(atPath: recordingThumbnail.path),
                   "clearing recording history keeps the original video")

            let link = root.appendingPathComponent("\(UUID().uuidString).png")
            try manager.createSymbolicLink(at: link, withDestinationURL: unrelated)
            suite.expect(unreadable.persist() && manager.fileExists(atPath: link.path)
                    && (try? String(contentsOf: unrelated, encoding: .utf8)) == "keep",
                   "orphan cleanup never follows symbolic links")
            try manager.removeItem(at: index)
            try manager.createSymbolicLink(at: index, withDestinationURL: unrelated)
            let linkedIndex = RecentCaptureStore(directoryURL: root)
            suite.expect(!linkedIndex.loadIfNeeded() && !linkedIndex.persist()
                    && (try? String(contentsOf: unrelated, encoding: .utf8)) == "keep",
                   "a symbolic index never grants permission to overwrite its target")
        } catch {
            suite.expect(false, "capture history storage fixtures: \(error)")
        }
    }
}
