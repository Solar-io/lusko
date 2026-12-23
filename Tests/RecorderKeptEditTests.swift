// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import Foundation

/// Videos kept after their editor closed. Each case works in a private folder of
/// its own through the real take store: what is on disk afterwards is the answer.
enum RecorderKeptEditTests {
    private static let day: TimeInterval = 24 * 3600

    static func run(_ suite: TestSuite) {
        rules(suite)
        choiceStorage(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await nothingBeforeTheChoice(suite)
                try await keptEditReopens(suite)
                try await expiry(suite)
                try await orphans(suite)
                try await sizeLimit(suite)
                try await openAndExplicitDelete(suite)
            } catch {
                suite.expect(false, "kept video fixtures failed: \(error)")
            }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 300) == .success, "kept video tests finish within their deadline")
    }

    // MARK: - Rules

    private static func rules(_ suite: TestSuite) {
        func keeps(_ retention: LuskoEditRetention?, _ wasKept: Bool, _ imported: Bool, _ edited: Bool) -> Bool {
            LuskoKeptEditPolicy.keepsOnClose(retention: retention, wasKept: wasKept, imported: imported, edited: edited)
        }
        suite.expect(keeps(nil, false, true, false) && keeps(nil, false, false, false),
                     "with no choice made, closing keeps everything")
        suite.expect(keeps(.twoWeeks, false, false, false) && keeps(.untilDeleted, false, false, false),
                     "a recording is kept, edited or not, because it exists nowhere else")
        suite.expect(keeps(.twoWeeks, false, true, true) && !keeps(.twoWeeks, false, true, false),
                     "an opened file is kept only once it has been changed")
        suite.expect(!keeps(.never, false, false, true) && !keeps(.never, false, true, true),
                     "don't keep lets a new video go")
        suite.expect(keeps(.never, true, false, false) && keeps(.twoWeeks, true, true, false),
                     "looking at a kept video again never deletes it")
    }

    private static func choiceStorage(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.kept.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "a private settings suite opens")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoKeptEditDefaults.retention(defaults) == nil, "nothing is chosen for the person")
        suite.expect(LuskoKeptEditDefaults.registered[LuskoKeptEditDefaults.retentionKey] == nil,
                     "the choice has no registered value")
        suite.expect(LuskoKeptEditDefaults.limitBytes(defaults) == 10_000_000_000, "the limit starts at 10 GB")
        defaults.set("sometimes", forKey: "mixer.videoEdit.keep")
        suite.expect(LuskoKeptEditDefaults.retention(defaults) == nil, "an unreadable choice asks again")
        LuskoKeptEditDefaults.store(.never, defaults)
        suite.expect(LuskoKeptEditDefaults.retention(defaults) == .never, "the choice is remembered")
        defaults.set(0, forKey: "mixer.videoEdit.keepLimitGB")
        suite.expect(LuskoKeptEditDefaults.limitBytes(defaults) == nil, "zero is no limit")
    }

    // MARK: - Fixtures

    private struct Box {
        let folder: URL
        let root: URL
        /// A store as the editor has it, and one as the next launch would.
        let store: RecorderTakeStore
        var relaunched: RecorderTakeStore { RecorderTakeStore(root: root) }

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("vorssaint-kept-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            root = folder.appendingPathComponent("Recordings", isDirectory: true)
            store = RecorderTakeStore(root: root)
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }

        func take(bytes: Int = 64) throws -> RecorderTakeStore.Take {
            guard let take = store.makeTake() else { throw CocoaError(.fileWriteUnknown) }
            try Data(repeating: 7, count: bytes).write(to: take.videoURL)
            return take
        }

        /// A take whose editor closed `ago` seconds before now.
        func closed(ago: TimeInterval, bytes: Int = 64) throws -> RecorderTakeStore.Take {
            let take = try take(bytes: bytes)
            store.finishEditing(take, deleting: false, wasKept: false, imported: false, edited: false,
                                retention: .twoWeeks, now: Date().addingTimeInterval(-ago))
            return take
        }
    }

    private static func exists(_ take: RecorderTakeStore.Take) -> Bool {
        FileManager.default.fileExists(atPath: take.videoURL.path)
    }

    // MARK: - Files

    private static func nothingBeforeTheChoice(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let source = box.folder.appendingPathComponent("holiday.mp4")
        try Data("the person's own file".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)],
                                              ofItemAtPath: source.path)

        let old = try box.closed(ago: 400 * day, bytes: 4_000)
        let orphan = try box.take(bytes: 4_000)
        let imported = box.store.importVideo(at: source)
        let closedUnasked = try box.take()
        let kept = box.store.finishEditing(closedUnasked, deleting: false, wasKept: false, imported: true,
                                           edited: false, retention: nil)
        suite.expect(kept && exists(closedUnasked), "closing before the choice keeps even an unchanged video")

        await box.relaunched.sweep(now: Date().addingTimeInterval(500 * day), retention: nil, limit: 1)
        suite.expect([old, orphan, closedUnasked].allSatisfy(exists) && imported.map(exists) == true,
                     "before the choice, no age and no size limit deletes any video")
        suite.expect((try? Data(contentsOf: source)) == Data("the person's own file".utf8),
                     "the opened file is untouched")
    }

    private static func keptEditReopens(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let source = try await RecorderVideoEditTests.makeMovie(
            .init(name: "source.mp4", fileType: .mp4, width: 320, height: 240, fps: 10, frames: 20, audio: false),
            in: box.folder)
        let original = try Data(contentsOf: source)
        guard let take = box.store.importVideo(at: source, named: "talk.mp4") else {
            suite.expect(false, "a real movie imports")
            return
        }
        let edit = RecorderEditDocument(trimStart: 0.5, trimEnd: 1.5)
        try edit.encoded()?.write(to: take.editURL)
        let whileOpen = await box.store.keptTakes()
        suite.expect(whileOpen.isEmpty, "a video whose editor is open is not listed")
        box.store.finishEditing(take, deleting: false, wasKept: false, imported: true, edited: true,
                                retention: .twoWeeks)

        let later = box.relaunched
        await later.sweep(now: Date().addingTimeInterval(13 * day), retention: .twoWeeks, limit: nil)
        let listed = await later.keptTakes()
        suite.expect(listed.map(\.take.id) == [take.id], "a kept edit is listed after a relaunch")
        guard let reopened = listed.first?.take else { return }
        suite.expect(reopened.originalName == "talk.mp4" && reopened.isImported, "it is still the file that was opened")
        let document = RecorderEditDocument.decoded(try? Data(contentsOf: reopened.editURL))
        suite.expect(document.trimStart == 0.5 && document.trimEnd == 1.5, "the edit comes back as it was left")
        suite.expect((try? Data(contentsOf: reopened.videoURL)) == original, "with every byte of its picture")
        suite.expect(later.isKept(reopened), "and counts as kept when reopened")

        let unchanged = box.store.importVideo(at: source)
        if let unchanged {
            let kept = box.store.finishEditing(unchanged, deleting: false, wasKept: false, imported: true,
                                               edited: false, retention: .twoWeeks)
            suite.expect(!kept && !exists(unchanged), "an opened file nobody changed leaves no copy")
        }
        suite.expect((try? Data(contentsOf: source)) == original, "the source file is never changed or removed")
    }

    private static func expiry(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let expired = try box.closed(ago: 15 * day)
        let fresh = try box.closed(ago: 13 * day)

        await box.relaunched.sweep(retention: .untilDeleted, limit: nil)
        await box.relaunched.sweep(retention: .never, limit: nil)
        suite.expect(exists(expired) && exists(fresh),
                     "until deleted keeps any age, and turning keeping off leaves what was already kept")

        await box.relaunched.sweep(retention: .twoWeeks, limit: nil)
        suite.expect(!FileManager.default.fileExists(atPath: expired.folder.path), "15 days is past 14")
        suite.expect(exists(fresh), "13 days is not")

        let edited = try box.closed(ago: 20 * day)
        try Data("{}".utf8).write(to: edited.editURL)
        await box.relaunched.sweep(retention: .twoWeeks, limit: nil)
        suite.expect(exists(edited), "an edit made since the last close counts as use")
    }

    private static func orphans(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let crashed = try box.take()
        let source = box.folder.appendingPathComponent("old.mov")
        try Data("an old film".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)],
                                              ofItemAtPath: source.path)
        let imported = box.store.importVideo(at: source)

        await box.relaunched.sweep(now: Date().addingTimeInterval(2 * day), retention: .twoWeeks, limit: nil)
        suite.expect(exists(crashed) && box.store.isKept(crashed), "a video a crash left behind becomes a kept one")
        suite.expect(imported.map(exists) == true, "an old source date does not make its new copy old")
        await box.relaunched.sweep(now: Date().addingTimeInterval(20 * day), retention: .twoWeeks, limit: nil)
        suite.expect(!exists(crashed) && imported.map(exists) == false, "and then expires like one")
        suite.expect(FileManager.default.fileExists(atPath: source.path), "the source stays")

        let unwanted = try box.take()
        await box.relaunched.sweep(now: Date().addingTimeInterval(2 * day), retention: .never, limit: nil)
        suite.expect(!exists(unwanted), "with keeping off, a leftover goes after a day as before")
    }

    private static func sizeLimit(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let oldest = try box.closed(ago: 3 * day, bytes: 100_000)
        let middle = try box.closed(ago: 2 * day, bytes: 100_000)
        let newest = try box.closed(ago: day, bytes: 100_000)

        await box.relaunched.sweep(retention: .untilDeleted, limit: nil)
        await box.relaunched.sweep(retention: .never, limit: 1)
        suite.expect([oldest, middle, newest].allSatisfy(exists), "no limit, or keeping off, trims nothing")
        await box.relaunched.sweep(retention: .untilDeleted, limit: 250_000)
        suite.expect(!exists(oldest) && exists(middle) && exists(newest), "the limit takes the oldest first")
        await box.relaunched.sweep(retention: .twoWeeks, limit: 10)
        suite.expect(!exists(middle) && exists(newest), "the newest stays however large it is")
    }

    private static func openAndExplicitDelete(_ suite: TestSuite) async throws {
        let box = try Box()
        defer { box.remove() }
        let open = try box.closed(ago: 30 * day, bytes: 100_000)
        let newer = try box.closed(ago: day)
        let next = box.relaunched
        next.hold(open)
        await next.sweep(retention: .twoWeeks, limit: 10)
        suite.expect(exists(open) && exists(newer), "a video an editor has open neither expires nor is trimmed")

        let recording = try box.take()
        let listed = await box.store.keptTakes()
        suite.expect(!listed.contains { $0.take.id == recording.id }, "a recording still being made is not listed")

        let kept = box.store.finishEditing(newer, deleting: true, wasKept: true, imported: false, edited: true,
                                           retention: .untilDeleted)
        suite.expect(!kept && !FileManager.default.fileExists(atPath: newer.folder.path),
                     "deleting on purpose deletes, whatever is kept")
    }
}
