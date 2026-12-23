// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §13.2): the seam. Run with `./build.sh --test-suite=lusko-clip-mirror`. The capture cases
// run UPSTREAM'S OWN production code (the generated `ClipboardCaptureRestoreTests.Service`: the real `captureIfChanged`, `readPasteboard`, `promote`
// and `insertPromoted` against a private pasteboard) and attach the real `LuskoClipEngine` to its `capturedEntry` and `$entries`, so a privacy case
// proves the shipped filter and not a copy of it. Every zero-rows case first stores an ordinary copy through the same pipeline, so "nothing arrived"
// cannot be the result of a pipeline that never worked. Expectations are hand-worked values. The mutation record is `Tests/LuskoClipMirrorMutations.sh`;
// each case is named for the mutation it kills (Q1 to Q14, Q18, Q29, Q30, Q46, Q58, Q64). The cases with no Q number guard the same seam from the other side or
// cover a behaviour the design leaves to this package (the collections rebuild of section 4.2).

import AppKit
import Combine
import CryptoKit
import Foundation
import SQLite3

enum LuskoClipMirrorTests {
    /// The number of cases `run` starts; the suite fails if it started a different number (a runner that skipped cases reports success).
    static let expectedCases = 42

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipMirror.capturedTextIsStored") { capturedTextIsStored(suite) }
        named("ClipMirror.concealedNeverStored") { concealedNeverStored(suite) }
        named("ClipMirror.ignoredAppNeverStored") { ignoredAppNeverStored(suite) }
        named("ClipMirror.sensitiveFilterReachesStore") { sensitiveFilterReachesStore(suite) }
        named("ClipMirror.transientNeverStored") { transientNeverStored(suite) }
        named("ClipMirror.capturedImageIsKept") { capturedImageIsKept(suite) }
        named("ClipMirror.capTrimKeepsRow") { capTrimKeepsRow(suite) }
        named("ClipMirror.userDeleteRemovesRow") { userDeleteRemovesRow(suite) }
        named("ClipMirror.reinsertIsNotADelete") { reinsertIsNotADelete(suite) }
        named("ClipMirror.sinkReturnsWhileStoreIsSlow") { sinkReturnsWhileStoreIsSlow(suite) }
        named("ClipMirror.editDropsRich") { editDropsRich(suite) }
        named("ClipMirror.pinsAndReuseFollow") { pinsAndReuseFollow(suite) }
        named("ClipMirror.entryShapeUnchanged") { entryShapeUnchanged(suite) }
        named("ClipImport.appliesTodaysFilters") { appliesTodaysFilters(suite) }
        named("ClipImport.sourcesByteIdentical") { sourcesByteIdentical(suite) }
        named("ClipImport.pinsSurvive") { pinsSurvive(suite) }
        named("ClipImport.missingImageSkipsOneRow") { missingImageSkipsOneRow(suite) }
        named("ClipImport.isIdempotent") { isIdempotent(suite) }
        named("ClipImport.emptyListDeletesNothing") { emptyListDeletesNothing(suite) }
        named("ClipImport.removalRule") { removalRule(suite) }
        named("ClipImport.editedWhileAwayReplacesBody") { editedWhileAwayReplacesBody(suite) }
        named("ClipBridge.pendingClearAppliedOnOpen") { pendingClearAppliedOnOpen(suite) }
        named("ClipBridge.pendingClearIsKeptUntilDone") { pendingClearIsKeptUntilDone(suite) }
        named("ClipImport.importFailuresAreReported") { importFailuresAreReported(suite) }
        named("ClipEngine.largeStoresAtLaunch") { largeStoresAtLaunch(suite) }
        named("ClipBridge.trimAndClearReachTheEngine") { trimAndClearReachTheEngine(suite) }
        named("ClipRoute.storeFailureFallsBack") { storeFailureFallsBack(suite) }
        named("ClipRoute.uninstallClearsBridge") { uninstallClearsBridge(suite) }
        named("ClipRoute.shortcutOptOutFallsBack") { shortcutOptOutFallsBack(suite) }
        named("ClipRoute.menuBarClickNamesItsTrigger") { menuBarClickNamesItsTrigger(suite) }
        named("ClipDependency.missingConditions") { missingConditions(suite) }
        named("ClipPaste.reseatedImageIsReadInTime") { reseatedImageIsReadInTime(suite) }
        named("ClipPaste.textAndFilesNeedNoReseat") { textAndFilesNeedNoReseat(suite) }
        named("ClipMirror.diffIsPure") { diffIsPure(suite) }
        named("ClipEngine.corruptFileRebuildsCollections") { corruptFileRebuildsCollections(suite) }
        named("ClipExclusion.excludedURLNeverStored") { excludedURLNeverStored(suite) }
        ran += LuskoClipActivateTests.run(suite)
        named("ClipMirror.testSuiteRanTheExpectedCases") { suite.expect(ran == expectedCases, "the suite started \(ran) cases, expected \(expectedCases)") }
    }

    // MARK: Fixtures

    private typealias Capture = ClipboardCaptureRestoreTests
    private static let base = Date(timeIntervalSince1970: 1_700_000_000)

    private static func tempDirectory() -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-mirror-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.resolvingSymlinksInPath()
    }

    private static func withRoot(_ body: (URL) -> Void) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        body(root)
    }

    private static func scratchDefaults() -> (UserDefaults, String) {
        let name = "com.vorssaint.tests.mixer-clip-mirror-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private static func entry(_ text: String, at offset: Double = 0, pinned: Bool = false, source: String? = nil) -> ClipboardHistoryEntry {
        var value = ClipboardHistoryEntry(text: text, copiedAt: base.addingTimeInterval(offset), pinnedAt: pinned ? base.addingTimeInterval(offset) : nil)
        value.sourceBundleID = source
        return value
    }

    private static func settle(_ engine: LuskoClipEngine) { engine.settle() }

    private static func rowCount(_ store: LuskoClipStore?) -> Int { store?.count() ?? -1 }
    private static func ftsCount(_ store: LuskoClipStore?) -> Int { Int((try? store?.scalar("SELECT count(*) FROM items_fts")) ?? -1) }
    private static func imageFiles(_ store: LuskoClipStore?) -> Int {
        guard let store else { return -1 }
        return ((try? FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path)) ?? []).filter { $0.hasSuffix(".png") }.count
    }
    private static func rowID(_ store: LuskoClipStore?, _ entry: ClipboardHistoryEntry) -> String? { store?.itemID(upstreamID: entry.id.uuidString) }

    /// Upstream's production capture, with the real engine attached to its two subjects.
    private final class CaptureRig {
        let root: URL
        let service: Capture.Service
        let engine: LuskoClipEngine
        let board = Capture.Fixture.NSPasteboard.general
        var store: LuskoClipStore? { engine.store }

        init(root: URL, defaults: UserDefaults = .standard) {
            self.root = root
            board.clearContents()
            Capture.Fixture.Sources.shared.excluded = false
            Capture.Fixture.Sources.shared.bundleID = "com.example.editor"
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
            service = Capture.Service()
            service.captureIfChanged()
            engine = LuskoClipEngine(paths: LuskoClipPaths(container: root), defaults: defaults)
            engine.start(entries: service.$entries, captured: service.capturedEntry, snapshot: { [service] in service.entries }, routes: LuskoClipRoutes(), openInline: true)
        }

        deinit { tearDown() }

        func tearDown() {
            engine.stop()
            Capture.Fixture.Sources.shared.excluded = false
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
        }

        func copy(_ text: String, mark: String? = nil, sourceURL: String? = nil) {
            board.clearContents()
            board.setString(text, forType: .string)
            if let sourceURL { board.setString(sourceURL, forType: .luskoSourceURL) }
            if let mark { board.setString("1", forType: NSPasteboard.PasteboardType(mark)) }
            service.captureIfChanged()
        }

        func settle() { engine.settle() }
    }

    // MARK: Q1 to Q4: what capture skips never reaches the store

    private static func capturedTextIsStored(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            suite.expect(rig.engine.openError == nil && rig.store != nil, "the store opened")
            rig.copy("an ordinary copy")
            rig.settle()
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1, "one ordinary copy makes exactly one row and one index entry, got \(rowCount(rig.store)) and \(ftsCount(rig.store))")
            let stored = rig.service.entries.first.flatMap { rowID(rig.store, $0) }.flatMap { rig.store?.item(id: $0) }
            suite.expect(stored?.body == "an ordinary copy" && stored?.row.inUpstream == true && stored?.row.inHistory == true && stored?.origin == .capture,
                         "the row holds the text, and is upstream's and History's")
            suite.expect(stored?.row.column == LuskoClipColumn.text.rawValue && stored?.classifierVersion == LuskoClipClassifier.version,
                         "the row is filed by the classifier at its current version")
            rig.copy("https://example.org/page")
            rig.settle()
            let link = rig.service.entries.first.flatMap { rowID(rig.store, $0) }.flatMap { rig.store?.item(id: $0) }
            suite.expect(link?.row.column == LuskoClipColumn.link.rawValue && link?.row.cleanURL == "https://example.org/page", "a web link is filed under Link with its clean URL")
        }
    }

    private static func concealedNeverStored(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("an ordinary copy")
            rig.settle()
            suite.expect(rowCount(rig.store) == 1, "the pipeline stores an ordinary copy first")
            rig.copy("hunter2-concealed-needle", mark: "org.nspasteboard.ConcealedType")
            rig.settle()
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1 && imageFiles(rig.store) == 0,
                         "a concealed copy produces no row, no index entry and no image file, got \(rowCount(rig.store)) rows, \(ftsCount(rig.store)) index entries")
        }
    }

    /// R14 (S18): a copy whose source URL is on the excluded list is dropped before upstream's list, so it has no row, no index entry and no
    /// image. A copy with no source URL, or from another site, is stored as normal; and with the feature not engaged nothing is excluded.
    private static func excludedURLNeverStored(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            LuskoClipExclusionDefaults.setList(["bank.example.com/account", "private.org"], defaults)
            withBridge(defaults, databaseExists: false) {
                LuskoClipBridge.install(LuskoClipRoutes())
                let rig = CaptureRig(root: root)
                defer { rig.tearDown() }
                rig.copy("an ordinary copy")
                rig.settle()
                suite.expect(rowCount(rig.store) == 1, "the pipeline stores an ordinary copy first")
                rig.copy("bank-needle", sourceURL: "https://bank.example.com/account/42?tab=1")
                rig.settle()
                suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1 && imageFiles(rig.store) == 0 && rig.service.entries.count == 1,
                             "a copy from an excluded URL reaches neither upstream's list nor the store, got \(rowCount(rig.store)) rows, \(rig.service.entries.count) entries")
                rig.copy("subdomain-needle", sourceURL: "http://www.private.org/anything")
                rig.settle()
                suite.expect(rowCount(rig.store) == 1, "a subdomain of an excluded host is excluded too, got \(rowCount(rig.store)) rows")
                rig.copy("no-url-needle")
                rig.settle()
                suite.expect(rowCount(rig.store) == 2, "a copy with no source URL is captured as normal, and an earlier exclusion does not leak into it, got \(rowCount(rig.store)) rows")
                rig.copy("other-path-needle", sourceURL: "https://bank.example.com/help")
                rig.settle()
                suite.expect(rowCount(rig.store) == 3, "the same site outside the excluded path is captured, got \(rowCount(rig.store)) rows")
                rig.copy("elsewhere-needle", sourceURL: "https://news.example.org/story")
                rig.settle()
                suite.expect(rowCount(rig.store) == 4, "another site is captured, got \(rowCount(rig.store)) rows")
                LuskoClipBridge.disengage()
                rig.copy("not-engaged-needle", sourceURL: "https://private.org/x")
                rig.settle()
                suite.expect(rig.service.entries.count == 5, "with the feature not engaged upstream behaves exactly as before, got \(rig.service.entries.count) entries")
            }
        }
    }

    private static func ignoredAppNeverStored(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("an ordinary copy")
            rig.settle()
            Capture.Fixture.Sources.shared.excluded = true
            rig.copy("ignored-app-needle")
            Capture.Fixture.Sources.shared.excluded = false
            rig.settle()
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1 && imageFiles(rig.store) == 0,
                         "a copy from an ignored app produces nothing, got \(rowCount(rig.store)) rows")
        }
    }

    private static func sensitiveFilterReachesStore(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("an ordinary copy")
            rig.settle()
            Capture.Fixture.UserDefaults.standard.skipSensitive = true
            rig.copy("export GITHUB_TOKEN=exampleCredential")
            rig.settle()
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1,
                         "with the sensitive-text filter on, a credential produces no row, got \(rowCount(rig.store))")
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
            rig.copy("export GITHUB_TOKEN=exampleCredential")
            rig.settle()
            suite.expect(rowCount(rig.store) == 2, "the same text is stored once the filter is off, so the zero above was the filter's doing")
        }
    }

    private static func transientNeverStored(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("an ordinary copy")
            rig.settle()
            for mark in ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
                Capture.Fixture.Sources.shared.bundleID = "com.example.dictation"
                rig.copy("transient-needle-\(mark.count)", mark: mark)
                rig.settle()
            }
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1 && imageFiles(rig.store) == 0,
                         "a transient copy produces nothing, got \(rowCount(rig.store)) rows")
        }
    }

    /// The generated fixture stubs image capture out, so this sends the entry the way `capturedEntry` would and checks what the store keeps.
    private static func capturedImageIsKept(_ suite: TestSuite) {
        withRoot { root in
            let paths = LuskoClipPaths(container: root)
            let upstream = paths.upstreamImages
            try? FileManager.default.createDirectory(at: upstream, withIntermediateDirectories: true)
            let png = Data("not-a-real-png-but-fixed-bytes-1".utf8)
            try? png.write(to: upstream.appendingPathComponent("shot.png"))
            let subject = PassthroughSubject<ClipboardHistoryEntry, Never>()
            let entries = CurrentValueSubject<[ClipboardHistoryEntry], Never>([])
            let engine = LuskoClipEngine(paths: paths)
            defer { engine.stop() }
            engine.start(entries: entries, captured: subject, snapshot: { entries.value }, routes: LuskoClipRoutes(), openInline: true)
            let image = ClipboardHistoryEntry(text: "", copiedAt: base, kind: .image, imageFile: "shot.png", imageHash: "ignored", imageWidth: 10, imageHeight: 20)
            subject.send(image)
            subject.send(ClipboardHistoryEntry(text: "", copiedAt: base, kind: .image, imageFile: "gone.png", imageWidth: 1, imageHeight: 1))
            engine.settle()
            let hash = LuskoClipStore.contentHash(bytes: png)
            let item = engine.store?.itemID(upstreamID: image.id.uuidString).flatMap { engine.store?.item(id: $0) }
            suite.expect(item?.row.kind == .image && item?.row.imageName == hash + ".png" && item?.row.column == LuskoClipColumn.media.rawValue,
                         "the image row is named for the SHA-256 of its bytes and filed under Media")
            suite.expect(engine.store?.imageURL(hash + ".png").flatMap { try? Data(contentsOf: $0) } == png, "the kept image has the captured bytes")
            suite.expect(rowCount(engine.store) == 1, "an image whose file is already gone makes no row, and does not stop the one that is there")
            suite.expect((try? Data(contentsOf: upstream.appendingPathComponent("shot.png"))) == png, "upstream's own file is untouched")

            // The text read in a picture arrives after its row, and leaves with it.
            func matches() -> Int { (try? engine.store?.search("zyzzyva"))?.count ?? -1 }
            entries.value = [image]
            engine.settle()
            var read = image
            read.imageText = "zyzzyva ledger"
            entries.value = [read]
            engine.settle()
            suite.expect(matches() == 1, "the Organizer finds the picture by its text, got \(matches())")
            entries.value = []
            engine.settle()
            suite.expect(matches() == 0 && ftsCount(engine.store) == 0, "deleting the picture removes its text, got \(matches())")
        }
    }

    // MARK: Q11 to Q14, Q58: following upstream's list

    private static func capTrimKeepsRow(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("oldest copy")
            rig.copy("newer copy")
            rig.settle()
            guard let newer = rig.service.entries.first, let oldest = rig.service.entries.last, newer.text == "newer copy", oldest.text == "oldest copy" else {
                suite.expect(false, "the fixture holds the two copies, newest first"); return
            }
            // What line 3 does when the cap drops the oldest: tell the bridge, then the list shrinks.
            LuskoClipBridge.noteTrim(before: rig.service.entries, after: [newer])
            rig.service.setEntries([newer])
            rig.settle()
            let kept = rowID(rig.store, oldest).flatMap { rig.store?.item(id: $0) }
            suite.expect(kept != nil && kept?.row.inHistory == true && kept?.row.inUpstream == false, "a cap trim keeps the row in History and marks it as no longer upstream's")
            let still = rowID(rig.store, newer).flatMap { rig.store?.item(id: $0) }
            suite.expect(still?.row.inUpstream == true, "the entry upstream still holds stays upstream's")
            suite.expect(rowCount(rig.store) == 2, "both rows are still there")
        }
    }

    private static func userDeleteRemovesRow(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("keep me")
            rig.copy("delete me")
            rig.settle()
            guard let keep = rig.service.entries.last, let gone = rig.service.entries.first, gone.text == "delete me" else {
                suite.expect(false, "the fixture holds the two copies"); return
            }
            suite.expect(rowCount(rig.store) == 2, "both copies are stored first")
            // No trim note: an id that simply vanished is the person's delete.
            rig.service.setEntries([keep])
            rig.settle()
            suite.expect(rowID(rig.store, gone) == nil && rowID(rig.store, keep) != nil, "an unexplained removal deletes the row, and only that row")
            suite.expect(rowCount(rig.store) == 1 && ftsCount(rig.store) == 1, "its index entry goes with it")
        }
    }

    /// A repeated copy: upstream's real `promote` removes the entry and reinserts the SAME id within one call. Read per event, that is a delete.
    private static func reinsertIsNotADelete(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copy("A")
            rig.copy("B")
            rig.settle()
            guard let first = rig.service.entries.first(where: { $0.text == "A" }), let rowBefore = rowID(rig.store, first) else {
                suite.expect(false, "A is stored"); return
            }
            rig.copy("A")
            rig.settle()
            let after = rig.service.entries.first(where: { $0.text == "A" })
            suite.expect(after?.id == first.id, "upstream reinserted the same entry id, which is what makes the per-event reading wrong")
            suite.expect(rowID(rig.store, first) == rowBefore, "the row for A is the same row, not a deleted and recreated one")
            let item = rig.store?.item(id: rowBefore)
            suite.expect(item?.row.copyCount == 2 && item?.row.inHistory == true && rowCount(rig.store) == 2,
                         "A was seen twice (copy count 2) and there are still two rows, got count \(item?.row.copyCount ?? -1) and \(rowCount(rig.store)) rows")
        }
    }

    private static func sinkReturnsWhileStoreIsSlow(_ suite: TestSuite) {
        let queue = DispatchQueue(label: "lusko-clip-mirror-test-slow")
        let lock = NSLock()
        var applied = 0
        let mirror = LuskoClipMirror(initial: [], queue: queue, snapshot: { [] }, apply: { _ in
            Thread.sleep(forTimeInterval: 0.4)
            lock.lock(); applied += 1; lock.unlock()
        })
        let subject = PassthroughSubject<ClipboardHistoryEntry, Never>()
        let entries = CurrentValueSubject<[ClipboardHistoryEntry], Never>([])
        mirror.subscribe(entries: entries, captured: subject)
        let started = ProcessInfo.processInfo.systemUptime
        subject.send(ClipboardHistoryEntry(text: "slow store"))
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        suite.expect(elapsed < 0.05, "the capture sink returned in \(String(format: "%.3f", elapsed)) s while the store takes 0.4 s per job")
        queue.sync { }
        lock.lock(); let count = applied; lock.unlock()
        suite.expect(count == 1, "the delayed store job did run once the queue drained, got \(count)")
        mirror.cancel()
    }

    private static func editDropsRich(_ suite: TestSuite) {
        withRoot { root in
            let original = ClipboardHistoryEntry(text: "original wording", copiedAt: base)
            let service = ClipboardPreviewContract.Service()
            service.setEntries([original])
            let engine = LuskoClipEngine(paths: LuskoClipPaths(container: root))
            defer { engine.stop() }
            engine.start(entries: service.$entries, captured: service.capturedEntry, snapshot: { [service] in service.entries }, routes: LuskoClipRoutes(), openInline: true)
            engine.settle()
            guard let store = engine.store, let id = store.itemID(upstreamID: original.id.uuidString), let before = store.item(id: id) else {
                suite.expect(false, "the first reconcile imported the entry"); return
            }
            let rtf = Data("{\\rtf1 original wording}".utf8)
            suite.expect((try? store.attachRich(itemID: id, rtf: rtf, html: nil, contentHash: before.contentHash)) == true && store.rich(forItem: id)?.rtf == rtf,
                         "formatting is attached, and it reads back (the setup the edit has to undo)")
            suite.expect(service.updateText(original, to: "edited wording"), "upstream's real edit accepted the new text")
            engine.settle()
            let after = store.item(id: id)
            suite.expect(after?.body == "edited wording" && after?.contentHash == LuskoClipStore.contentHash(text: "edited wording"), "the same row now holds the new text")
            suite.expect(store.rich(forItem: id) == nil && after?.row.hasRich == false && store.richCount() == 0, "the old formatting is gone with the old text")
            suite.expect(((try? store.search("edited"))?.map(\.id) ?? []) == [id] && ((try? store.search("original"))?.isEmpty ?? false), "the index follows the edit")
            suite.expect(rowCount(store) == 1, "an edit is not a new row")
        }
    }

    private static func pinsAndReuseFollow(_ suite: TestSuite) {
        withRoot { root in
            let a = entry("pin me", at: 0)
            let b = entry("reuse me", at: 10)
            let service = ClipboardPreviewContract.Service()
            service.setEntries([b, a])
            let engine = LuskoClipEngine(paths: LuskoClipPaths(container: root))
            defer { engine.stop() }
            engine.start(entries: service.$entries, captured: service.capturedEntry, snapshot: { [service] in service.entries }, routes: LuskoClipRoutes(), openInline: true)
            engine.settle()
            guard let store = engine.store, let rowA = rowID(store, a), let rowB = rowID(store, b) else { suite.expect(false, "both imported"); return }
            suite.expect(store.item(id: rowA)?.row.pinnedAt == nil, "not pinned to start with")
            service.togglePin(a)
            engine.settle()
            suite.expect(store.item(id: rowA)?.row.pinnedAt != nil, "pinning upstream pins the row")
            if let pinned = service.entries.first(where: { $0.id == a.id }) { service.togglePin(pinned) }
            engine.settle()
            suite.expect(store.item(id: rowA)?.row.pinnedAt == nil, "unpinning unpins it")
            var reused = b
            reused.copiedAt = base.addingTimeInterval(500)
            service.setEntries([reused] + service.entries.filter { $0.id != b.id })
            engine.settle()
            suite.expect(store.item(id: rowB)?.row.lastCopiedAt == base.addingTimeInterval(500), "a re-use moves the row's time")
        }
    }

    private static func diffIsPure(_ suite: TestSuite) {
        let a = entry("a", at: 0), b = entry("b", at: 1)
        var edited = a
        edited.text = "a2"
        let none = LuskoClipDiff.changes(old: [a, b], new: [a, b], trimmed: [])
        suite.expect(none.isEmpty, "identical lists produce no changes")
        let mixed = LuskoClipDiff.changes(old: [a, b], new: [edited], trimmed: [b.id])
        var edits = 0, capped = 0, removed = 0
        for change in mixed {
            switch change {
            case .edited(let e) where e.id == a.id: edits += 1
            case .leftUpstream(let ids) where ids == [b.id]: capped += 1
            case .removed: removed += 1
            default: break
            }
        }
        suite.expect(edits == 1 && capped == 1 && removed == 0, "an edit, a capped removal and nothing else, got \(edits) \(capped) \(removed)")
        let deleted = LuskoClipDiff.changes(old: [a, b], new: [a], trimmed: [])
        suite.expect(deleted.count == 1 && { if case .removed(let ids) = deleted[0] { return ids == [b.id] } else { return false } }(), "an unexplained removal is a delete")
    }

    // MARK: Q64: upstream's entry is untouched

    private static func entryShapeUnchanged(_ suite: TestSuite) {
        var full = ClipboardHistoryEntry(id: UUID(), text: "t", copiedAt: base, pinnedAt: base, kind: .image, filePaths: ["/a"], imageFile: "i.png", imageHash: "h", imageWidth: 1, imageHeight: 2)
        full.sourceBundleID = "com.example.app"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(full), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            suite.expect(false, "the entry encodes"); return
        }
        // Hardcoded, never read back from the type: the keys upstream's own encoder writes, which `ClipboardHistory.json` is made of.
        let expected = ["copiedAt", "filePaths", "id", "imageFile", "imageHash", "imageHeight", "imageWidth", "kind", "pinnedAt", "sourceBundleID", "text"]
        suite.expect(object.keys.sorted() == expected, "the entry encodes exactly \(expected), got \(object.keys.sorted())")
    }

    // MARK: Q5 to Q10: import

    private static func fixtureEntries(upstream: URL, texts: Int, images: Int, files: Int, pinned: Int) -> [ClipboardHistoryEntry] {
        try? FileManager.default.createDirectory(at: upstream, withIntermediateDirectories: true)
        var out: [ClipboardHistoryEntry] = []
        for index in 0..<texts { out.append(entry("text number \(index)", at: Double(index), pinned: index < pinned)) }
        for index in 0..<images {
            let name = "img-\(index).png"
            try? Data("png-bytes-\(index)-fixed".utf8).write(to: upstream.appendingPathComponent(name))
            out.append(ClipboardHistoryEntry(text: "", copiedAt: base.addingTimeInterval(1_000 + Double(index)), kind: .image, imageFile: name, imageHash: "h\(index)", imageWidth: 8, imageHeight: 8))
        }
        for index in 0..<files {
            out.append(ClipboardHistoryEntry(text: "", copiedAt: base.addingTimeInterval(2_000 + Double(index)), kind: .files, filePaths: ["/tmp/lusko-clip-fixture-\(index).txt"]))
        }
        return out
    }

    private static func sha(_ url: URL) -> String { (try? Data(contentsOf: url)).map { LuskoClipStore.contentHash(bytes: $0) } ?? "missing" }

    private static func appliesTodaysFilters(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            defaults.set(true, forKey: DefaultsKey.clipboardHistoryFilterSensitiveText)
            defaults.set(["com.example.ignored"], forKey: DefaultsKey.clipboardHistoryIgnoredApps)
            let list = [entry("plain note", at: 1), entry("export GITHUB_TOKEN=exampleCredential", at: 2), entry("from an ignored app", at: 3, source: "com.example.ignored"),
                        entry("from another app", at: 4, source: "com.example.other")]
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("a")) else { suite.expect(false, "store"); return }
            let report = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: nil, filters: .current(defaults))
            suite.expect(report?.inserted == 2 && report?.filtered == 2 && store.count() == 2, "today's filters leave out the credential and the ignored app's copy, got \(String(describing: report))")
            suite.expect(rowID(store, list[1]) == nil && rowID(store, list[2]) == nil && rowID(store, list[0]) != nil && rowID(store, list[3]) != nil, "the right two were kept")
            // Control: with the filters off the same list imports whole, so the skip above was the filter.
            guard let open = try? LuskoClipStore(directory: root.appendingPathComponent("b")) else { suite.expect(false, "store"); return }
            let all = try? LuskoClipImport.reconcile(store: open, entries: list, upstreamImages: nil, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            suite.expect(all?.inserted == 4 && open.count() == 4, "with no filters all four import")
        }
    }

    private static func sourcesByteIdentical(_ suite: TestSuite) {
        withRoot { root in
            let upstream = root.appendingPathComponent("ClipboardImages")
            let list = fixtureEntries(upstream: upstream, texts: 300, images: 100, files: 100, pinned: 20)
            let json = root.appendingPathComponent("ClipboardHistory.json")
            try? JSONEncoder().encode(list).write(to: json)
            let sources = [json] + ((try? FileManager.default.contentsOfDirectory(at: upstream, includingPropertiesForKeys: nil)) ?? [])
            let before = sources.map { sha($0) }
            suite.expect(sources.count == 101 && !before.contains("missing"), "the fixture has the JSON and 100 PNGs to protect")
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let report = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            suite.expect(report?.inserted == 500 && store.count() == 500, "all 500 entries import, got \(String(describing: report))")
            suite.expect(sources.map { sha($0) } == before, "the JSON and every PNG are byte-identical after the import")
            suite.expect(imageFiles(store) == 100, "every image is kept under the store's own name")
        }
    }

    private static func pinsSurvive(_ suite: TestSuite) {
        withRoot { root in
            let upstream = root.appendingPathComponent("ClipboardImages")
            var list = fixtureEntries(upstream: upstream, texts: 40, images: 0, files: 0, pinned: 12)
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            _ = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            let pinnedRows = list.filter(\.isPinned).compactMap { rowID(store, $0) }.compactMap { store.item(id: $0) }
            suite.expect(pinnedRows.count == 12 && pinnedRows.allSatisfy { $0.row.pinnedAt != nil }, "all 12 pins came across, got \(pinnedRows.filter { $0.row.pinnedAt != nil }.count)")
            suite.expect(list.filter(\.isPinned).compactMap { rowID(store, $0) }.compactMap { store.item(id: $0)?.row.pinnedAt?.timeIntervalSince1970 }.sorted()
                         == list.filter(\.isPinned).compactMap { $0.pinnedAt?.timeIntervalSince1970 }.sorted(), "with the time they were pinned")
            // A later start mirrors a pin the person removed meanwhile.
            list[0].pinnedAt = nil
            _ = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            suite.expect(rowID(store, list[0]).flatMap { store.item(id: $0) }?.row.pinnedAt == nil, "an unpin made while the feature was away is mirrored")
        }
    }

    private static func missingImageSkipsOneRow(_ suite: TestSuite) {
        withRoot { root in
            let upstream = root.appendingPathComponent("ClipboardImages")
            var list = fixtureEntries(upstream: upstream, texts: 5, images: 3, files: 0, pinned: 0)
            try? FileManager.default.removeItem(at: upstream.appendingPathComponent("img-1.png"))
            list.insert(ClipboardHistoryEntry(text: "", copiedAt: base, kind: .image, imageFile: nil, imageWidth: 1, imageHeight: 1), at: 0)
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let report = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            suite.expect(report?.missingImage == 2 && report?.inserted == 7 && store.count() == 7,
                         "two unusable images are counted and skipped, and the other seven rows import, got \(String(describing: report))")
        }
    }

    private static func isIdempotent(_ suite: TestSuite) {
        withRoot { root in
            let upstream = root.appendingPathComponent("ClipboardImages")
            let list = fixtureEntries(upstream: upstream, texts: 30, images: 5, files: 5, pinned: 3)
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let filters = LuskoClipImport.Filters(skipSensitive: false, ignoredApps: [])
            let first = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: filters)
            let ids = Set(list.compactMap { rowID(store, $0) })
            let second = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: upstream, filters: filters)
            suite.expect(first?.inserted == 40 && second?.inserted == 0, "the second run inserts nothing, got \(String(describing: first?.inserted)) then \(String(describing: second?.inserted))")
            suite.expect(store.count() == 40 && Set(list.compactMap { rowID(store, $0) }) == ids && ids.count == 40, "the same 40 rows, the same ids")
            suite.expect(ftsCount(store) == 40 && imageFiles(store) == 5, "and the same index and image files")
        }
    }

    private static func emptyListDeletesNothing(_ suite: TestSuite) {
        withRoot { root in
            let list = [entry("one", at: 1), entry("two", at: 2), entry("three", at: 3)]
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let filters = LuskoClipImport.Filters(skipSensitive: false, ignoredApps: [])
            _ = try? LuskoClipImport.reconcile(store: store, entries: list, upstreamImages: nil, filters: filters)
            suite.expect(store.count() == 3, "three rows to protect")
            let report = try? LuskoClipImport.reconcile(store: store, entries: [], upstreamImages: nil, filters: filters)
            suite.expect(report?.removedFromHistory == 0 && report?.keptAmbiguous == 0 && store.count(inHistoryOnly: true) == 3, "an empty list is never read as everything deleted, got \(String(describing: report))")
            suite.expect(list.allSatisfy { rowID(store, $0).flatMap { store.item(id: $0) }?.row.inUpstream == true }, "and no row was even re-marked")
        }
    }

    private static func removalRule(_ suite: TestSuite) {
        withRoot { root in
            let old = entry("old trimmed one", at: 10), mid = entry("kept oldest", at: 20), newer = entry("deleted while away", at: 30), newest = entry("newest", at: 40)
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let filters = LuskoClipImport.Filters(skipSensitive: false, ignoredApps: [])
            _ = try? LuskoClipImport.reconcile(store: store, entries: [newest, newer, mid, old], upstreamImages: nil, filters: filters)
            // While away: the cap took `old`, and the person deleted `newer`.
            let report = try? LuskoClipImport.reconcile(store: store, entries: [newest, mid], upstreamImages: nil, filters: filters)
            suite.expect(report?.removedFromHistory == 1 && report?.keptAmbiguous == 1, "one deleted, one left ambiguous, got \(String(describing: report))")
            suite.expect(rowID(store, newer) == nil, "a row newer than the oldest surviving entry cannot have been a cap trim: it is deleted")
            let ambiguous = rowID(store, old).flatMap { store.item(id: $0) }
            suite.expect(ambiguous != nil && ambiguous?.row.inHistory == true && ambiguous?.row.inUpstream == false, "an older one is ambiguous: it stays, no longer marked upstream's")
            // A list of pins only has no oldest unpinned entry, so nothing can be told apart and nothing goes.
            let pinnedOnly = entry("only a pin", at: 50, pinned: true)
            let again = try? LuskoClipImport.reconcile(store: store, entries: [pinnedOnly], upstreamImages: nil, filters: filters)
            suite.expect(again?.removedFromHistory == 0 && rowID(store, newest) != nil, "with no unpinned entry to compare against, nothing is deleted")
        }
    }

    private static func editedWhileAwayReplacesBody(_ suite: TestSuite) {
        withRoot { root in
            var item = entry("text before the edit", at: 5)
            guard let store = try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "store"); return }
            let filters = LuskoClipImport.Filters(skipSensitive: false, ignoredApps: [])
            _ = try? LuskoClipImport.reconcile(store: store, entries: [item], upstreamImages: nil, filters: filters)
            item.text = "text after the edit"
            let report = try? LuskoClipImport.reconcile(store: store, entries: [item], upstreamImages: nil, filters: filters)
            let row = rowID(store, item).flatMap { store.item(id: $0) }
            suite.expect(report?.inserted == 0 && row?.body == "text after the edit" && store.count() == 1, "an edit made while the feature was away updates the same row, got \(String(describing: report))")
        }
    }

    // MARK: Q18, Q29, Q30: the bridge and the route

    private static func withBridge(_ defaults: UserDefaults, databaseExists: Bool, _ body: () -> Void) {
        let savedDefaults = LuskoClipBridge.defaults
        let savedExists = LuskoClipBridge.databaseExists
        LuskoClipBridge.disengage()
        LuskoClipBridge.defaults = defaults
        LuskoClipBridge.databaseExists = { databaseExists }
        defer {
            LuskoClipBridge.disengage()
            LuskoClipBridge.defaults = savedDefaults
            LuskoClipBridge.databaseExists = savedExists
        }
        body()
    }

    private static func pendingClearAppliedOnOpen(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let paths = LuskoClipPaths(container: root)
            do {
                guard let seed = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "seed store"); return }
                for (index, offset) in [-300.0, -200.0, -100.0].enumerated() {
                    _ = try? seed.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: "row \(index)"),
                                                          body: "row \(index)", preview: "row \(index)", copiedAt: base.addingTimeInterval(offset)))
                }
                _ = try? seed.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: "pinned old"),
                                                      body: "pinned old", preview: "pinned old", copiedAt: base.addingTimeInterval(-250), pinnedAt: base.addingTimeInterval(-250)))
                seed.close()
            }
            withBridge(defaults, databaseExists: true) {
                let cutoff = base.addingTimeInterval(-150)
                // Uninstalled: no route, and the Clear presses on.
                LuskoClipBridge.noteClear([UUID(): base.addingTimeInterval(-400), UUID(): cutoff])
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double == cutoff.timeIntervalSince1970,
                             "with no route the newest confirmed time is kept as the cutoff")
                let engine = LuskoClipEngine(paths: paths, defaults: defaults)
                defer { engine.stop() }
                engine.start(entries: Just([ClipboardHistoryEntry]()), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { [] }, routes: LuskoClipRoutes(), openInline: true)
                engine.settle()
                let texts = ((try? engine.store?.page(scope: .all, limit: 50)) ?? []).map(\.preview).sorted()
                suite.expect(texts == ["pinned old", "row 2"], "the next open applied the Clear first: older rows gone, the later copy and the pin stay, got \(texts)")
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) == nil && engine.lastReport?.pendingClearApplied == true, "and the pending cutoff was used up")
            }
            // No database yet: there is nothing for a pending Clear to apply to, so none is kept.
            withBridge(defaults, databaseExists: false) {
                LuskoClipBridge.noteClear([UUID(): base])
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) == nil, "no database means no pending cutoff")
            }
        }
    }

    /// Runs SQL on the store file from a second connection, the way an SQLite shell would. The engine is not running.
    private static func sqlite(_ directory: URL, _ sql: String) {
        var handle: OpaquePointer?
        guard sqlite3_open(directory.appendingPathComponent(LuskoClipStore.fileName).path, &handle) == SQLITE_OK else { return }
        sqlite3_exec(handle, sql, nil, nil, nil)
        sqlite3_close(handle)
    }

    private static func startEngine(_ engine: LuskoClipEngine, entries: [ClipboardHistoryEntry] = []) {
        engine.start(entries: Just(entries), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { entries }, routes: LuskoClipRoutes(), openInline: true)
        engine.settle()
        engine.queue.sync { }
    }

    /// D6: a stored Clear that cannot be carried out is NOT consumed, says so, and is applied at the next start. The failure is forced by a trigger that
    /// refuses every delete, which is what a store the Clear cannot write to looks like from the engine.
    private static func pendingClearIsKeptUntilDone(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let paths = LuskoClipPaths(container: root)
            guard let seed = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "seed store"); return }
            _ = try? LuskoClipImport.reconcile(store: seed, entries: (0..<60).map { entry("old \($0) zq\($0)", at: -Double($0) - 500) }, upstreamImages: nil,
                                               filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            seed.close()
            sqlite(paths.directory, "CREATE TRIGGER refuse_delete BEFORE DELETE ON items BEGIN SELECT RAISE(ABORT, 'delete refused'); END;")
            withBridge(defaults, databaseExists: true) {
                LuskoClipBridge.noteClear([UUID(): base])
                let cutoff = defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double
                suite.expect(cutoff == base.timeIntervalSince1970, "the Clear pressed while uninstalled is stored")
                let first = LuskoClipEngine(paths: paths, defaults: defaults)
                startEngine(first)
                suite.expect(first.store?.count() == 60, "the Clear could not delete, so every row is still there, got \(first.store?.count() ?? -1)")
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double == cutoff,
                             "a Clear that was not carried out is still pending, not consumed")
                suite.expect(first.lastReport?.pendingClearApplied == false && first.failures == 1, "and it says so: not applied, one failure, got \(first.failures)")
                suite.expect(first.problem?.kind == .clear && first.problem?.detail.contains("delete refused") == true, "the reason is the database's own, got \(String(describing: first.problem))")
                let status = LuskoClipStatus.read(paths: paths, defaults: defaults)
                suite.expect(status.pendingClear && status.line.contains("lastProblem=clear:") && status.line.contains("delete_refused") && status.line.contains("pendingClear=yes"),
                             "--config-validate shows the pending Clear and why, got \(status.line)")
                first.stop()
                sqlite(paths.directory, "DROP TRIGGER refuse_delete;")
                let second = LuskoClipEngine(paths: paths, defaults: defaults)
                defer { second.stop() }
                startEngine(second)
                suite.expect(second.store?.count() == 0 && second.lastReport?.pendingClearApplied == true, "at the next start the same Clear is carried out, got \(second.store?.count() ?? -1) rows")
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) == nil, "and only then is it forgotten")
            }
        }
    }

    /// D7: an entry that cannot be stored is counted and named, not lost without a trace; the others still land.
    private static func importFailuresAreReported(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let paths = LuskoClipPaths(container: root)
            guard let seed = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "seed store"); return }
            seed.close()
            sqlite(paths.directory, "CREATE TRIGGER refuse_poison BEFORE INSERT ON items WHEN new.preview LIKE 'poison%' BEGIN SELECT RAISE(ABORT, 'insert refused'); END;")
            let entries = (0..<5).map { entry("fine \($0) zq\($0)", at: -Double($0)) } + (0..<2).map { entry("poison \($0)", at: -Double($0) - 10) }
            withBridge(defaults, databaseExists: true) {
                let engine = LuskoClipEngine(paths: paths, defaults: defaults)
                defer { engine.stop() }
                startEngine(engine, entries: entries)
                suite.expect(engine.store?.count() == 5 && engine.lastReport?.failed == 2, "five land and two fail, got \(engine.store?.count() ?? -1) and \(String(describing: engine.lastReport?.failed))")
                suite.expect(engine.problem?.kind == .importing && engine.problem?.detail.contains("2 of 7") == true && engine.problem?.detail.contains("insert refused") == true,
                             "the import says how many and why, got \(String(describing: engine.problem))")
                suite.expect(engine.failures == 1, "and counts as a failure for the window's banner, got \(engine.failures)")
                suite.expect(LuskoClipStatus.read(paths: paths, defaults: defaults).line.contains("lastProblem=importing:2_of_7_entries"), "and --config-validate names it")
            }
        }
    }

    /// The scenarios of the live check, on the host: a stored Clear over a store of 1000 rows after a first import through the real (not inline) open, and a
    /// first import of 3000 entries with 600 images. They pass here; the live defects D6 and D7 did not reproduce on the host (see the report).
    private static func largeStoresAtLaunch(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            let paths = LuskoClipPaths(container: root)
            let images = root.appendingPathComponent("ClipboardImages", isDirectory: true)
            try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            var entries: [ClipboardHistoryEntry] = []
            let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
            for i in 0..<3_000 {
                if i % 5 == 1 {
                    let id = UUID()
                    try? (png + Data("\(i)".utf8)).write(to: images.appendingPathComponent(id.uuidString + ".png"))
                    entries.append(ClipboardHistoryEntry(id: id, text: "", copiedAt: base.addingTimeInterval(-Double(i) * 7), kind: .image, imageFile: id.uuidString + ".png", imageHash: "h\(i)", imageWidth: 1, imageHeight: 1))
                } else {
                    entries.append(entry("large row \(i) zq\(i)", at: -Double(i) * 7))
                }
            }
            withBridge(defaults, databaseExists: true) {
                let first = LuskoClipEngine(paths: paths, defaults: defaults, upstreamImages: images)
                var opened = false
                first.start(entries: Just(entries), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { entries }, routes: LuskoClipRoutes(), openInline: false) { _ in opened = true }
                let t0 = Date()
                while !opened && Date().timeIntervalSince(t0) < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                first.queue.sync { }
                suite.expect(first.store?.count() == 3_000 && first.lastReport?.inserted == 3_000 && first.failures == 0, "a first start imports all 3000, got \(first.store?.count() ?? -1), \(String(describing: first.lastReport))")
                suite.expect(imageFiles(first.store) == 600, "with 600 images, got \(imageFiles(first.store))")
                first.stop()
                LuskoClipBridge.noteClear([UUID(): base.addingTimeInterval(60)])
                let second = LuskoClipEngine(paths: paths, defaults: defaults, upstreamImages: images)
                defer { second.stop() }
                opened = false
                second.start(entries: Just([ClipboardHistoryEntry]()), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { [] }, routes: LuskoClipRoutes(), openInline: false) { _ in opened = true }
                let t1 = Date()
                while !opened && Date().timeIntervalSince(t1) < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                second.queue.sync { }
                suite.expect(second.store?.count() == 0 && imageFiles(second.store) == 0 && defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) == nil,
                             "a stored Clear at the next start empties a store of 3000, got \(second.store?.count() ?? -1) rows, \(imageFiles(second.store)) images")
            }
        }
    }

    /// A click on the menu bar's clipboard item and the shortcut reach the same toggle; the open record names the real way in (§13.4).
    private static func menuBarClickNamesItsTrigger(_ suite: TestSuite) {
        suite.expect(LuskoClipTrigger.forToggle(eventIsMouse: true, eventAge: 0.05) == "menubar", "a click a moment ago is the menu bar")
        suite.expect(LuskoClipTrigger.forToggle(eventIsMouse: false, eventAge: 0.05) == "hotkey", "an event that is not a click is the shortcut")
        suite.expect(LuskoClipTrigger.forToggle(eventIsMouse: true, eventAge: 12) == "hotkey", "a click from long ago is not the reason for this toggle")
        suite.expect(LuskoClipTrigger.forToggle(eventIsMouse: false, eventAge: nil) == "hotkey" && LuskoClipTrigger.forToggle(eventIsMouse: true, eventAge: nil) == "hotkey",
                     "and with no event at all it is the shortcut")
        withRoot { root in
            let paths = LuskoClipPaths(container: root)
            try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
            LuskoClipOpenLog.record(LuskoClipTrigger.forToggle(eventIsMouse: true, eventAge: 0.1), to: paths)
            suite.expect(LuskoClipOpenLog.read(from: paths)?.trigger == "menubar", "the record carries it")
        }
    }

    private static func trimAndClearReachTheEngine(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            withBridge(defaults, databaseExists: true) {
                let kept = entry("stays", at: 100), dropped = entry("trimmed", at: 1), older = entry("cleared", at: 2)
                let service = ClipboardPreviewContract.Service()
                service.setEntries([kept, dropped, older])
                let engine = LuskoClipEngine(paths: LuskoClipPaths(container: root), defaults: defaults)
                defer { engine.stop() }
                engine.start(entries: service.$entries, captured: service.capturedEntry, snapshot: { [service] in service.entries }, routes: LuskoClipRoutes(), openInline: true)
                engine.settle()
                suite.expect(engine.store?.count() == 3 && LuskoClipBridge.isEngaged, "three rows, and the routes are in")
                // Line 4, through upstream's real `clearRecent` (compiled from the production source into this fixture).
                service.clearRecent([older.id: older.copiedAt])
                engine.settle()
                suite.expect(rowID(engine.store, older) == nil, "upstream's real clearRecent reaches the store through line 4")
                suite.expect(rowID(engine.store, kept) != nil && rowID(engine.store, dropped) == nil, "rows at or before the cutoff go, even one that was not in the confirmed list; later ones stay")
            }
        }
    }

    private static func storeFailureFallsBack(_ suite: TestSuite) {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        withBridge(defaults, databaseExists: true) {
            struct Boom: Error {}
            let routes = LuskoClipRoutes(toggle: { true }, show: { true })
            let failed = LuskoClipBridge.engage(opening: { () throws -> Int in throw Boom() }, routes: { _ in routes })
            suite.expect(failed is Boom && !LuskoClipBridge.isEngaged && !LuskoClipBridge.toggle() && !LuskoClipBridge.show(),
                         "a store that failed to open leaves no route: the shortcut opens upstream's window")
            let worked = LuskoClipBridge.engage(opening: { 1 }, routes: { _ in routes })
            suite.expect(worked == nil && LuskoClipBridge.isEngaged && LuskoClipBridge.toggle() && LuskoClipBridge.show(), "control: an open that worked installs them")
            LuskoClipBridge.disengage()
            // The same through the engine: a folder where the directory should be makes the store refuse to open.
            withRoot { root in
                let paths = LuskoClipPaths(container: root)
                try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: paths.directory.path, contents: Data("a file where the folder belongs".utf8))
                let engine = LuskoClipEngine(paths: paths, defaults: defaults)
                var reported: Error?
                var called = false
                engine.start(entries: Just([ClipboardHistoryEntry]()), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { [] },
                             routes: LuskoClipRoutes(toggle: { true }, show: { true }), openInline: true, ready: { reported = $0; called = true })
                suite.expect(called && reported != nil && engine.store == nil && !engine.running, "the engine reports the failed open and holds no store")
                suite.expect(!LuskoClipBridge.isEngaged && !LuskoClipBridge.toggle(), "and the engine installed no route")
            }
        }
    }

    private static func uninstallClearsBridge(_ suite: TestSuite) {
        withRoot { root in
            let (defaults, name) = scratchDefaults()
            defer { defaults.removePersistentDomain(forName: name) }
            withBridge(defaults, databaseExists: true) {
                let engine = LuskoClipEngine(paths: LuskoClipPaths(container: root), defaults: defaults)
                engine.start(entries: Just([ClipboardHistoryEntry]()), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { [] },
                             routes: LuskoClipRoutes(toggle: { true }, show: { true }), openInline: true)
                suite.expect(LuskoClipBridge.isEngaged && LuskoClipBridge.toggle() && LuskoClipBridge.show(), "installed: both window routes answer")
                engine.stop()
                suite.expect(!LuskoClipBridge.isEngaged && !LuskoClipBridge.toggle() && !LuskoClipBridge.show(), "uninstalled: every route is nil again")
                suite.expect(engine.store == nil && !engine.running, "and the store is closed")
                // The database stays on disk, unopened.
                suite.expect(FileManager.default.fileExists(atPath: LuskoClipPaths(container: root).database.path), "uninstalling leaves the database in place")
                // Line 4 still runs, and now keeps its cutoff.
                LuskoClipBridge.noteClear([UUID(): base])
                suite.expect(defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double == base.timeIntervalSince1970, "a Clear while uninstalled is kept for the next open")
            }
        }
    }

    private static func shortcutOptOutFallsBack(_ suite: TestSuite) {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        withBridge(defaults, databaseExists: true) {
            LuskoClipBridge.install(LuskoClipRoutes(toggle: { true }, show: { true }))
            suite.expect(LuskoClipBridge.toggle() && LuskoClipBridge.show(), "the default is that the shortcut opens the organizer")
            defaults.set(false, forKey: LuskoClipDefaults.opensWithShortcutKey)
            suite.expect(!LuskoClipBridge.toggle() && !LuskoClipBridge.show(), "with the setting off, upstream's window opens whatever else is true")
        }
    }

    private static func missingConditions(_ suite: TestSuite) {
        typealias D = LuskoClipDependency
        suite.expect(D.needsHistoryInstall(organizerInstalled: true, historyInstalled: false) && !D.needsHistoryInstall(organizerInstalled: true, historyInstalled: true)
                     && !D.needsHistoryInstall(organizerInstalled: false, historyInstalled: false), "history is installed for the organizer, never the other way round")
        suite.expect(D.missing(historyInstalled: true, captureOn: true, shortcutOn: true, shortcutRegistered: true, opensWithShortcut: true).isEmpty, "nothing missing when all is well")
        suite.expect(D.missing(historyInstalled: false, captureOn: false, shortcutOn: false, shortcutRegistered: false, opensWithShortcut: true) == [.historyNotInstalled],
                     "with history missing, that is the one thing to fix first")
        suite.expect(D.missing(historyInstalled: true, captureOn: false, shortcutOn: true, shortcutRegistered: true, opensWithShortcut: true) == [.captureOff], "a saved-off capture is reported, not turned on")
        suite.expect(D.missing(historyInstalled: true, captureOn: true, shortcutOn: true, shortcutRegistered: false, opensWithShortcut: false) == [.shortcutNotRegistered, .opensWithShortcutOff],
                     "a hot key another app holds, and the opt-out, are both reported")
    }

    // MARK: Q46: a pasted image upstream has forgotten

    private static func reseatedImageIsReadInTime(_ suite: TestSuite) {
        withRoot { root in
            let paths = LuskoClipPaths(container: root)
            guard let store = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "store"); return }
            let png = Data("pretend-png-bytes-for-reseat".utf8)
            guard let kept = try? store.storeImage(pngData: png),
                  let row = try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .image, column: "media", classifierVersion: 1, contentHash: kept.hash, body: nil, preview: "Image 4 x 4",
                                                               imageName: kept.name, imageWidth: 4, imageHeight: 4, copiedAt: base)),
                  let item = store.item(id: row.id) else { suite.expect(false, "an image row"); return }
            let folder = paths.upstreamImages
            suite.expect(!FileManager.default.fileExists(atPath: folder.path), "upstream's image folder starts empty: it has forgotten this image")
            guard let reseated = LuskoClipReseat.entry(for: item, store: store, upstreamEntries: [], upstreamImages: folder), let name = reseated.imageFile else {
                suite.expect(false, "the image is reseated"); return
            }
            suite.expect(reseated.kind == .image && (try? Data(contentsOf: folder.appendingPathComponent(name))) == png, "it is linked into upstream's folder under a fresh name, with the same bytes")
            suite.expect((try? Data(contentsOf: store.imageURL(kept.name)!)) == png, "the store's own copy is untouched")
            // Upstream's real `plannedWrite`, compiled from the production source, reads the image synchronously inside the call.
            ClipboardPlannedWriteContract.ClipboardImageStore.directory = folder
            defer { ClipboardPlannedWriteContract.ClipboardImageStore.directory = nil }
            var planned: Data?
            if let write = ClipboardPlannedWriteContract.Service.plannedWrite(for: [reseated]), case let .image(data, _) = write { planned = data }
            suite.expect(planned == png, "upstream's plannedWrite returns the image to write at the moment of the call, not later")
            // The extra name is a hard link to the store's bytes. After the copy it goes, so a Clear that removes the store's name leaves the image in no file.
            suite.expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), "before release the extra name is in upstream's folder")
            LuskoClipReseat.release([reseated], upstreamEntries: [], upstreamImages: folder)
            suite.expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), "release removes the extra name")
            suite.expect((try? Data(contentsOf: store.imageURL(kept.name)!)) == png, "and the store's own copy still stands")
            _ = try? store.deleteFromHistory([row.id])
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            suite.expect(leftovers.isEmpty, "after the store's Clear no file in upstream's folder holds the image, got \(leftovers)")
            // An entry upstream does hold keeps its file.
            let heldName = UUID().uuidString + ".png"
            try? png.write(to: folder.appendingPathComponent(heldName))
            let held = ClipboardHistoryEntry(id: UUID(), text: "", copiedAt: base, kind: .image, imageFile: heldName)
            LuskoClipReseat.release([held], upstreamEntries: [held], upstreamImages: folder)
            suite.expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(heldName).path), "release never touches an image upstream's own list holds")
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(heldName))
            // Control: an entry whose file is not there plans nothing, so the check above could have failed.
            var missing = reseated
            missing = ClipboardHistoryEntry(id: missing.id, text: "", copiedAt: base, kind: .image, imageFile: "not-there.png")
            suite.expect(ClipboardPlannedWriteContract.Service.plannedWrite(for: [missing]) == nil, "a missing file plans nothing and aborts the paste")
        }
    }

    private static func textAndFilesNeedNoReseat(_ suite: TestSuite) {
        withRoot { root in
            guard let store = try? LuskoClipStore(directory: LuskoClipPaths(container: root).directory) else { suite.expect(false, "store"); return }
            let id = UUID()
            let text = try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: "pasted words"),
                                                          body: "pasted words", preview: "pasted words", copiedAt: base, upstreamID: id.uuidString, inUpstream: true))
            let files = try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .files, column: "file", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(paths: ["/a/b.txt"]),
                                                           body: nil, preview: "b.txt", filePaths: ["/a/b.txt"], copiedAt: base))
            let textEntry = text.flatMap { store.item(id: $0.id) }.flatMap { LuskoClipReseat.entry(for: $0, store: store, upstreamEntries: [], upstreamImages: nil) }
            suite.expect(textEntry?.text == "pasted words" && textEntry?.id == id && textEntry?.kind == .text, "a text row pastes as its text, under the id upstream knows it by")
            let fileEntry = files.flatMap { store.item(id: $0.id) }.flatMap { LuskoClipReseat.entry(for: $0, store: store, upstreamEntries: [], upstreamImages: nil) }
            suite.expect(fileEntry?.kind == .files && fileEntry?.filePaths == ["/a/b.txt"], "a files row pastes as its paths")
        }
    }

    // MARK: Section 4.2: a corrupt database is moved aside and collections come back from collections.json

    private static func corruptFileRebuildsCollections(_ suite: TestSuite) {
        withRoot { root in
            let paths = LuskoClipPaths(container: root)
            do {
                guard let seed = try? LuskoClipStore(directory: paths.directory),
                      let collection = try? seed.createCollection(name: "Keep these"),
                      (try? seed.createSnippet(title: "Greeting", text: "hello snippet", collectionID: collection, column: "text", classifierVersion: 1)) != nil else {
                    suite.expect(false, "a collection with a snippet to protect"); return
                }
                try? seed.writeCollectionsFile()
                seed.close()
            }
            suite.expect(FileManager.default.fileExists(atPath: paths.collections.path), "collections.json is the portable copy")
            // Damage the database beyond reading.
            try? Data(repeating: 0x41, count: 4_096).write(to: paths.database)
            let engine = LuskoClipEngine(paths: paths)
            defer { engine.stop() }
            engine.start(entries: Just([ClipboardHistoryEntry]()), captured: Empty<ClipboardHistoryEntry, Never>(), snapshot: { [] }, routes: LuskoClipRoutes(), openInline: true)
            engine.settle()
            let aside = ((try? FileManager.default.contentsOfDirectory(atPath: paths.directory.path)) ?? []).filter { $0.hasPrefix("clips.unreadable-") }
            suite.expect(engine.openError == nil && engine.store != nil && aside.count == 1, "the unreadable file was moved aside, not deleted, and a fresh store opened, got \(aside)")
            let names = ((try? engine.store?.collections()) ?? []).map(\.name)
            suite.expect(names == ["Keep these"], "the collection came back from collections.json, got \(names)")
            let rebuilt = engine.store.flatMap { try? $0.collections() }?.first
            let members = rebuilt.flatMap { try? engine.store?.memberships(in: $0.id) } ?? []
            suite.expect(members.count == 1 && members.first?.title == "Greeting" && members.first?.confirmed == true, "with its snippet, still confirmed (so retention keeps it)")
            suite.expect(rowCount(engine.store) == 1, "one row: the snippet's text")
        }
    }
}
