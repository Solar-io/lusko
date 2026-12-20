// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §13.2): the store, retention, search and the rich-text side table. Run with
// `./build.sh --test-suite=lusko-clip`. Expectations are hand-worked values, never read back from the constant they pin. The mutation record is
// `Tests/LuskoClipMutations.sh`; each case below is named for the mutation in §13.2 it kills (Q15 to Q17, Q19 to Q28, Q41, Q55 to Q57, Q59).

import Foundation
import SQLite3

enum LuskoClipStoreTests {
    /// The number of cases `run` starts; the suite fails if it started a different number (a runner that skipped cases reports success).
    static let expectedCases = 70

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipStore.clearReachesRowsBeyondCap") { clearReachesRowsBeyondCap(suite) }
        named("ClipStore.clearKeepsLaterCopies") { clearKeepsLaterCopies(suite) }
        named("ClipStore.clearKeepsCollectionItems") { clearKeepsCollectionItems(suite) }
        named("ClipRetention.readsUpstreamDays") { readsUpstreamDays(suite) }
        named("ClipRetention.protectedStay") { protectedStay(suite) }
        named("ClipRetention.unconfirmedDoesNotProtect") { unconfirmedDoesNotProtect(suite) }
        named("ClipRetention.limitAndBudgetsArePure") { limitAndBudgetsArePure(suite) }
        named("ClipStore.imageGoesWithLastReference") { imageGoesWithLastReference(suite) }
        named("ClipStore.sharedImageStays") { sharedImageStays(suite) }
        named("ClipStore.deletedTextLeavesNoBytes") { deletedTextLeavesNoBytes(suite) }
        named("ClipStore.bulkClearRestoresSecureDelete") { bulkClearRestoresSecureDelete(suite) }
        named("ClipStore.bulkClearLeavesNoBytes") { bulkClearLeavesNoBytes(suite) }
        named("ClipStore.bulkClearShrinksFile") { bulkClearShrinksFile(suite) }
        named("ClipStore.ftsSecureDeleteIsOnWhenOpened") { ftsSecureDeleteIsOnWhenOpened(suite) }
        named("ClipStore.filesArePrivate") { filesArePrivate(suite) }
        named("ClipStore.refusesLink") { refusesLink(suite) }
        named("ClipStore.newerSchemaRefused") { newerSchemaRefused(suite) }
        named("ClipStore.corruptFileKept") { corruptFileKept(suite) }
        named("ClipStore.damagedPagesAreKept") { damagedPagesAreKept(suite) }
        named("ClipStore.attachToDeletedRowDiscards") { attachToDeletedRowDiscards(suite) }
        named("ClipStore.attachNeedsMatchingHash") { attachNeedsMatchingHash(suite) }
        named("ClipStore.oversizeFlavourDroppedWhole") { oversizeFlavourDroppedWhole(suite) }
        named("ClipStore.deleteRemovesRich") { deleteRemovesRich(suite) }
        named("ClipStore.retentionRemovesRich") { retentionRemovesRich(suite) }
        named("ClipStore.clearRemovesRich") { clearRemovesRich(suite) }
        named("ClipStore.richBudgetSparesProtected") { richBudgetSparesProtected(suite) }
        named("ClipStore.upsertDedupesByContent") { upsertDedupesByContent(suite) }
        named("ClipStore.pagingIsKeyset") { pagingIsKeyset(suite) }
        named("ClipStore.userColumnWins") { userColumnWins(suite) }
        named("ClipStore.collectionsAndSnippets") { collectionsAndSnippets(suite) }
        named("ClipStore.collectionsSurviveExportAndImport") { collectionsSurviveExportAndImport(suite) }
        named("ClipStore.eraseEverythingRemovesAll") { eraseEverythingRemovesAll(suite) }
        named("ClipStore.longBodyIsRefused") { longBodyIsRefused(suite) }
        named("ClipSearch.operatorsAreLiteral") { operatorsAreLiteral(suite) }
        named("ClipSearch.substringsStillMatch") { substringsStillMatch(suite) }
        named("ClipSearch.rankingAndFilters") { rankingAndFilters(suite) }
        named("ClipSearch.richIsNotSearchable") { richIsNotSearchable(suite) }
        named("ClipSearch.indexTextBounds") { indexTextBounds(suite) }
        named("ClipSearch.deadlineStopsAQuery") { deadlineStopsAQuery(suite) }
        named("ClipStore.importCountsCollectionsAndItems") { importCountsCollectionsAndItems(suite) }
        named("ClipStore.statusWithOpenStoreOpensNoSecondConnection") { statusWithOpenStoreOpensNoSecondConnection(suite) }
        named("ClipStore.statusWhileOpeningOpensNothing") { statusWhileOpeningOpensNothing(suite) }
        named("ClipStore.clearLetsGoOfUpstream") { clearLetsGoOfUpstream(suite) }
        named("ClipStore.historyListsPinnedFirst") { historyListsPinnedFirst(suite) }
        named("ClipStore.pinnedFirstPagesLoseNoRow") { pinnedFirstPagesLoseNoRow(suite) }
        for (name, body) in LuskoClipStoreV2Tests.cases { named(name) { body(suite) } }
        named("ClipStore.testSuiteRanTheExpectedCases") { suite.expect(ran == expectedCases, "the suite started \(ran) cases, expected \(expectedCases)") }
    }

    // MARK: Fixtures

    private static let base = Date(timeIntervalSince1970: 1_700_000_000)

    private static func tempDirectory() -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func withStore(_ suite: TestSuite, _ body: (LuskoClipStore, URL) -> Void) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        guard let store = try? LuskoClipStore(directory: directory) else {
            suite.expect(false, "a store opens in a new temporary folder")
            return
        }
        body(store, directory)
        store.close()
    }

    private static func textItem(_ body: String, at offset: TimeInterval = 0, upstream: Bool = true, pinned: Bool = false, inHistory: Bool = true) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: body), body: body, preview: body,
                         copiedAt: base.addingTimeInterval(offset), pinnedAt: pinned ? base : nil, upstreamID: UUID().uuidString, inUpstream: upstream, inHistory: inHistory)
    }

    private static func imageItem(name: String, hash: String) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .capture, kind: .image, column: "media", classifierVersion: 1, contentHash: hash, body: nil, preview: "Image", imageName: name,
                         imageWidth: 40, imageHeight: 30, copiedAt: base, upstreamID: UUID().uuidString, inUpstream: true)
    }

    @discardableResult
    private static func add(_ store: LuskoClipStore, _ item: LuskoClipNewItem) -> String { (try? store.upsert(item).id) ?? "" }

    private static func fileContains(_ url: URL, _ needle: String) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return data.range(of: Data(needle.utf8)) != nil
    }

    private static func anyFileContains(in directory: URL, _ needle: String) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.contains { fileContains(directory.appendingPathComponent($0), needle) }
    }

    private static func mode(_ url: URL) -> Int {
        var info = stat()
        return lstat(url.path, &info) == 0 ? Int(info.st_mode & 0o777) : -1
    }

    // MARK: Clear (Q15 to Q17)

    /// Q15: upstream's cap keeps its list short; the store keeps more, and Clear reaches the rows upstream no longer lists.
    private static func clearReachesRowsBeyondCap(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 0..<25 { add(store, textItem("clip number \(index)", at: Double(index), upstream: index >= 5)) }
            suite.expect(store.count() == 25, "25 rows stored, got \(store.count())")
            let removal = try? store.clear(throughCopiedAt: base.addingTimeInterval(24))
            suite.expect(removal?.deleted == 25, "Clear deletes all 25 rows including the 5 beyond the cap, got \(String(describing: removal?.deleted))")
            suite.expect(store.count() == 0, "nothing is left, got \(store.count())")
        }
    }

    /// Q16: "anything copied after this" survives.
    private static func clearKeepsLaterCopies(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 0..<5 { add(store, textItem("older \(index)", at: Double(100 + index))) }
            for index in 0..<3 { add(store, textItem("later \(index)", at: Double(200 + index))) }
            _ = try? store.clear(throughCopiedAt: base.addingTimeInterval(105))
            let rows = (try? store.page()) ?? []
            suite.expect(rows.count == 3, "the 3 later copies survive, got \(rows.count)")
            suite.expect(rows.allSatisfy { $0.preview.hasPrefix("later") }, "only later copies remain")
        }
    }

    /// Q17: pinned rows stay, a confirmed collection item leaves History but stays, an unconfirmed AI filing and a plain row go.
    private static func clearKeepsCollectionItems(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let kept = add(store, textItem("filed by hand", at: 1))
            let proposed = add(store, textItem("filed by the model", at: 2))
            let pinned = add(store, textItem("pinned one", at: 3, pinned: true))
            add(store, textItem("plain one", at: 4))
            let collection = (try? store.createCollection(name: "Work")) ?? ""
            _ = try? store.addToCollection(itemID: kept, collectionID: collection, confirmed: true)
            _ = try? store.addToCollection(itemID: proposed, collectionID: collection, addedBy: "ai", confirmed: false)
            let removal = try? store.clear(throughCopiedAt: base.addingTimeInterval(10))
            suite.expect(removal?.deleted == 2, "the proposed row and the plain row go, got \(String(describing: removal?.deleted))")
            suite.expect(removal?.keptInCollections == 1, "one row leaves History for its collection, got \(String(describing: removal?.keptInCollections))")
            suite.expect(store.count() == 2, "two rows remain, got \(store.count())")
            suite.expect(store.item(id: kept)?.row.inHistory == false, "the confirmed collection item left History")
            suite.expect(store.item(id: pinned)?.row.inHistory == true, "the pinned row is still in History")
            suite.expect((try? store.memberships(in: collection))?.count == 1, "only the confirmed membership remains")
            suite.expect(store.item(id: proposed) == nil, "the unconfirmed filing's row is gone")
        }
    }

    // MARK: Retention (Q19 to Q21)

    /// Q19: the days come from upstream's own preference, by its own key, and the hardcoded expected values are here.
    private static func readsUpstreamDays(_ suite: TestSuite) {
        let name = "vorss.tests.lusko-clip.retention"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "a test defaults suite opens"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.removePersistentDomain(forName: name)
        suite.expect(LuskoClipRetention.days(defaults: defaults) == 0, "retention is off when upstream's setting is unset")
        defaults.set(7, forKey: "clipboardHistoryRetentionDays")
        suite.expect(LuskoClipRetention.days(defaults: defaults) == 7, "7 days read from upstream's key")
        defaults.set(90, forKey: "clipboardHistoryRetentionDays")
        suite.expect(LuskoClipRetention.days(defaults: defaults) == 90, "90 days read from upstream's key")
        defaults.set(13, forKey: "clipboardHistoryRetentionDays")
        suite.expect(LuskoClipRetention.days(defaults: defaults) == 0, "a value upstream would not accept reads as off, as upstream's sanitiser does")
        withStore(suite) { store, _ in
            let now = base.addingTimeInterval(20 * 86_400)
            add(store, textItem("ten days old", at: 10 * 86_400))
            add(store, textItem("three days old", at: 17 * 86_400))
            add(store, textItem("exactly on the cutoff", at: 13 * 86_400))
            let removal = try? store.applyRetention(days: 7, now: now)
            suite.expect(removal?.deleted == 1, "only the row older than 7 days goes, got \(String(describing: removal?.deleted))")
            let left = Set(((try? store.page()) ?? []).map(\.preview))
            suite.expect(left == ["three days old", "exactly on the cutoff"], "rows at or after the cutoff stay: \(left)")
        }
    }

    /// Q20: old pinned rows and old confirmed collection items stay; an old plain row goes.
    private static func protectedStay(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let now = base.addingTimeInterval(100 * 86_400)
            add(store, textItem("old pinned", at: 0, pinned: true))
            let filed = add(store, textItem("old and filed", at: 1))
            add(store, textItem("old and plain", at: 2))
            let collection = (try? store.createCollection(name: "Keep")) ?? ""
            _ = try? store.addToCollection(itemID: filed, collectionID: collection, confirmed: true)
            _ = try? store.applyRetention(days: 30, now: now)
            let left = Set(((try? store.page()) ?? []).map(\.preview))
            suite.expect(left == ["old pinned", "old and filed"], "pinned and confirmed rows stay, the plain one goes: \(left)")
        }
    }

    /// Q21: an AI filing nobody confirmed protects nothing, and its membership goes with the row.
    private static func unconfirmedDoesNotProtect(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let now = base.addingTimeInterval(100 * 86_400)
            let proposed = add(store, textItem("old and proposed", at: 0))
            let collection = (try? store.createCollection(name: "Maybe")) ?? ""
            _ = try? store.addToCollection(itemID: proposed, collectionID: collection, addedBy: "ai", confirmed: false)
            _ = try? store.applyRetention(days: 30, now: now)
            suite.expect(store.item(id: proposed) == nil, "the unconfirmed row was deleted by retention")
            suite.expect(((try? store.memberships(in: collection)) ?? [LuskoClipMembership(id: "x", collectionID: "", itemID: "", title: nil, sortKey: 0, addedBy: "", confirmed: false)]).isEmpty,
                         "its membership went with it")
        }
    }

    /// The history limit and the two budgets, on the pure planner, with hand-worked rows.
    private static func limitAndBudgetsArePure(_ suite: TestSuite) {
        func row(_ id: String, _ at: Double, pinned: Bool = false, confirmed: Bool = false, image: Int64 = 0, rich: Int64 = 0) -> LuskoClipCandidate {
            LuskoClipCandidate(id: id, lastCopiedAt: at, pinned: pinned, confirmedMember: confirmed, unconfirmedMember: false, inHistory: true, inUpstream: true,
                               imageBytes: image, richBytes: rich, richCapturedAt: at)
        }
        let five = [row("a", 5), row("b", 4), row("c", 3, confirmed: true), row("d", 2), row("e", 1, pinned: true)]
        // Limit 2 counts the four unpinned rows: a, b stay; c is protected so it stays; d goes. The pinned row never counts.
        suite.expect(LuskoClipRetention.plan(.historyLimit(2), five).delete == ["d"], "limit 2 deletes only d: \(LuskoClipRetention.plan(.historyLimit(2), five).delete)")
        let images = [row("i1", 1, image: 400), row("i2", 2, confirmed: true, image: 400), row("i3", 3, image: 400)]
        suite.expect(LuskoClipRetention.plan(.imageBudget(bytes: 800), images).delete == ["i1"], "budget 800 of 1200 deletes the oldest unprotected image")
        suite.expect(LuskoClipRetention.plan(.imageBudget(bytes: 1_200), images).delete.isEmpty, "a total equal to the budget deletes nothing")
        suite.expect(LuskoClipRetention.plan(.deleteFromHistory(ids: ["c", "a"]), five).leaveHistory == ["c"], "a confirmed item leaves History instead of being deleted")
    }

    // MARK: Images (Q22, Q23)

    /// Q22: the PNG goes when its last row goes.
    private static func imageGoesWithLastReference(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let stored = try? store.storeImage(pngData: Data("fake png bytes one".utf8))
            let name = stored?.name ?? "missing.png"
            guard let url = store.imageURL(name) else { suite.expect(false, "the image URL resolves"); return }
            suite.expect(FileManager.default.fileExists(atPath: url.path), "the image file was written")
            let id = add(store, imageItem(name: name, hash: stored?.hash ?? "h1"))
            _ = try? store.deleteFromHistory([id])
            suite.expect(!FileManager.default.fileExists(atPath: url.path), "the image file went with its last row")
        }
    }

    /// Q23: another row naming the same file keeps it.
    private static func sharedImageStays(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let stored = try? store.storeImage(pngData: Data("fake png bytes two".utf8))
            let name = stored?.name ?? "missing.png"
            guard let url = store.imageURL(name) else { suite.expect(false, "the image URL resolves"); return }
            let first = add(store, imageItem(name: name, hash: "hash-one"))
            let second = add(store, imageItem(name: name, hash: "hash-two"))
            suite.expect(first != second && !first.isEmpty, "two different rows share one file name")
            _ = try? store.deleteFromHistory([first])
            suite.expect(FileManager.default.fileExists(atPath: url.path), "the file stays while the second row holds it")
            _ = try? store.deleteFromHistory([second])
            suite.expect(!FileManager.default.fileExists(atPath: url.path), "and goes with the last one")
        }
    }

    // MARK: Removal is real (Q24, Q25)

    /// Q24: the needle is in the file before, and gone after one ordinary delete.
    private static func deletedTextLeavesNoBytes(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let needle = "zqxneedleaaaaa111"
            let id = add(store, textItem("before \(needle) after"))
            add(store, textItem("a different clip that stays"))
            suite.expect(fileContains(store.databaseURL, needle), "the needle is in the file before the delete")
            _ = try? store.deleteFromHistory([id])
            suite.expect(!fileContains(store.databaseURL, needle), "the needle is gone from the file after the delete")
            suite.expect(!anyFileContains(in: directory, needle), "and from every file beside it, the journal included")
        }
    }

    private static func fillWithNeedles(_ store: LuskoClipStore, count: Int, needle: String, padding: Int = 0) {
        let extra = String(repeating: " lorem ipsum dolor sit amet", count: padding)
        for index in 0..<count { add(store, textItem("filler line \(index) with \(needle) inside it and more words to take space\(extra)", at: Double(index))) }
    }

    /// Q25: the bulk path turns FTS secure-delete off to be fast and must turn it back on.
    private static func bulkClearRestoresSecureDelete(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            fillWithNeedles(store, count: 60, needle: "bulkneedlebbbb222")
            suite.expect(store.ftsSecureDeleteEnabled(), "FTS secure-delete is on to begin with")
            let removal = try? store.clear(throughCopiedAt: base.addingTimeInterval(1_000))
            suite.expect(removal?.deleted == 60, "all 60 rows go through the bulk path, got \(String(describing: removal?.deleted))")
            suite.expect(store.ftsSecureDeleteEnabled(), "FTS secure-delete is back on after the bulk path")
            let later = add(store, textItem("single delete needlecccc333"))
            _ = try? store.deleteFromHistory([later])
            suite.expect(!fileContains(store.databaseURL, "needlecccc333"), "a later single delete still leaves no bytes")
        }
    }

    private static func bulkClearLeavesNoBytes(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let needle = "bulkneedledddd444"
            fillWithNeedles(store, count: 60, needle: needle)
            suite.expect(fileContains(store.databaseURL, needle), "the needle is in the file before the clear")
            _ = try? store.clear(throughCopiedAt: base.addingTimeInterval(1_000))
            suite.expect(!anyFileContains(in: directory, needle), "the needle is in no file after the clear")
            suite.expect((try? store.search("bulkneedledddd444"))?.isEmpty == true, "and a search no longer finds it")
        }
    }

    /// The nearest guard for the bulk path's VACUUM (§13.2, stated in advance as weak).
    private static func bulkClearShrinksFile(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            fillWithNeedles(store, count: 300, needle: "shrinkneedleeee555", padding: 20)
            let before = store.databaseBytes()
            _ = try? store.clear(throughCopiedAt: base.addingTimeInterval(1_000))
            let after = store.databaseBytes()
            suite.expect(before > 400_000, "the filled file is over 400,000 bytes, got \(before)")
            suite.expect(after < before / 3, "the file shrank to under a third after the bulk clear: \(before) to \(after)")
        }
    }

    private static func ftsSecureDeleteIsOnWhenOpened(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            suite.expect(store.ftsSecureDeleteEnabled(), "FTS secure-delete is on in a new store")
            suite.expect(store.schemaVersion() == 2, "the schema version is 2")
            store.close()
            // Simulate an interrupted bulk delete: the switch is left off in the file. Opening must put it back.
            var raw: OpaquePointer?
            if sqlite3_open(directory.appendingPathComponent("clips.sqlite").path, &raw) == SQLITE_OK {
                sqlite3_exec(raw, LuskoClipSchema.ftsSecureDeleteOff, nil, nil, nil)
                sqlite3_close(raw)
            }
            let reopened = try? LuskoClipStore(directory: directory)
            suite.expect(reopened?.ftsSecureDeleteEnabled() == true, "opening restores a switch an interrupted bulk delete left off")
            reopened?.close()
        }
    }

    // MARK: Files (Q26 to Q28)

    /// Q26: the folder is 0700 and every file the store makes is 0600.
    private static func filesArePrivate(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let stored = try? store.storeImage(pngData: Data("png".utf8))
            suite.expect(mode(directory) == 0o700, "the folder is 0700, got \(String(mode(directory), radix: 8))")
            suite.expect(mode(store.databaseURL) == 0o600, "the database is 0600, got \(String(mode(store.databaseURL), radix: 8))")
            suite.expect(mode(store.imagesDirectory) == 0o700, "images/ is 0700, got \(String(mode(store.imagesDirectory), radix: 8))")
            let imageMode = store.imageURL(stored?.name ?? "none.png").map(mode) ?? -1
            suite.expect(imageMode == 0o600, "a stored image is 0600, got \(String(imageMode, radix: 8))")
        }
    }

    /// Q26: a link in the database's place is refused and never followed.
    private static func refusesLink(_ suite: TestSuite) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("elsewhere.sqlite")
        try? FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("clips.sqlite"), withDestinationURL: target)
        var opened: LuskoClipStore?
        do { opened = try LuskoClipStore(directory: directory) } catch { opened = nil }
        suite.expect(opened == nil, "a link where the database should be is refused")
        suite.expect(!FileManager.default.fileExists(atPath: target.path), "the link's target was never created")
        opened?.close()
    }

    private static func sha(_ url: URL) -> String { (try? Data(contentsOf: url)).map { LuskoClipStore.contentHash(bytes: $0) } ?? "unreadable" }

    /// Q27: a database from a newer build is refused and not touched.
    private static func newerSchemaRefused(_ suite: TestSuite) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("clips.sqlite")
        var raw: OpaquePointer?
        suite.expect(sqlite3_open(file.path, &raw) == SQLITE_OK, "a hand-made database opens")
        sqlite3_exec(raw, "CREATE TABLE future(a TEXT); INSERT INTO future VALUES('from the future'); PRAGMA user_version = 99;", nil, nil, nil)
        sqlite3_close(raw)
        let before = sha(file)
        var failure: LuskoClipError?
        do { _ = try LuskoClipStore(directory: directory) } catch { failure = error as? LuskoClipError }
        suite.expect(failure == .newerSchema(found: 99, supported: 2), "the open is refused with the versions named, got \(String(describing: failure))")
        suite.expect(sha(file) == before, "the file is byte-identical afterwards")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        suite.expect(!names.contains { $0.hasPrefix("clips.unreadable") }, "and was not moved aside")
    }

    /// Q28: a file that is not a database is moved, never deleted, and a fresh store takes its place.
    private static func corruptFileKept(_ suite: TestSuite) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let junk = Data((0..<4_096).map { UInt8(($0 * 7 + 13) % 251) })
        try? junk.write(to: directory.appendingPathComponent("clips.sqlite"))
        let store = try? LuskoClipStore(directory: directory)
        suite.expect(store != nil, "a fresh store opens in place of the unreadable one")
        let moved = store?.quarantinedFile
        suite.expect(moved.map { $0.lastPathComponent.hasPrefix("clips.unreadable-") && $0.pathExtension == "sqlite" } == true, "it was moved to clips.unreadable-<time>.sqlite")
        suite.expect(moved.flatMap { try? Data(contentsOf: $0) } == junk, "the moved file still holds exactly the original bytes")
        if let store { suite.expect((try? store.upsert(textItem("works again")))?.inserted == true, "the new store accepts rows") }
        store?.close()
    }

    /// A database whose header is fine but whose pages are damaged fails `quick_check` and is moved too.
    private static func damagedPagesAreKept(_ suite: TestSuite) {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("clipboard-organizer", isDirectory: true)
        guard let first = try? LuskoClipStore(directory: directory) else { suite.expect(false, "a store opens"); return }
        for index in 0..<300 { add(first, textItem("damage me \(index) with enough text to fill several database pages for sure", at: Double(index))) }
        let file = first.databaseURL
        first.close()
        guard var bytes = try? Data(contentsOf: file), bytes.count > 40_960 else { suite.expect(false, "the file spans several pages"); return }
        for offset in stride(from: 8_192, to: min(bytes.count, 40_960), by: 7) { bytes[offset] = 0xFF }
        try? bytes.write(to: file)
        let damaged = bytes
        let second = try? LuskoClipStore(directory: directory)
        suite.expect(second?.quarantinedFile != nil, "damaged pages are caught by quick_check and the file is moved aside")
        suite.expect(second?.quarantinedFile.flatMap { try? Data(contentsOf: $0) } == damaged, "the moved file holds the damaged bytes untouched")
        suite.expect(second?.count() == 0, "the replacement store starts empty")
        second?.close()
    }

    // MARK: Rich text (Q55 to Q57)

    private static let rtf = Data("{\\rtf1\\ansi zzrichneedle}".utf8)

    /// Q55: a payload for a row that is gone is discarded; it never creates or revives a row.
    private static func attachToDeletedRowDiscards(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let item = textItem("rich host")
            let id = add(store, item)
            let live = try? store.attachRich(itemID: id, rtf: rtf, html: nil, contentHash: item.contentHash)
            suite.expect(live == true, "attaching to a live row succeeds")
            _ = try? store.deleteFromHistory([id])
            suite.expect(store.richCount() == 0, "the payload went with the row")
            let late = try? store.attachRich(itemID: id, rtf: rtf, html: nil, contentHash: item.contentHash)
            suite.expect(late == false, "attaching to the deleted row is discarded, got \(String(describing: late))")
            suite.expect(store.count() == 0, "no row was created or revived")
            suite.expect(store.richCount() == 0, "and no payload was stored")
        }
    }

    private static func attachNeedsMatchingHash(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let item = textItem("hash host")
            let id = add(store, item)
            let wrong = try? store.attachRich(itemID: id, rtf: rtf, html: nil, contentHash: "some other hash")
            suite.expect(wrong == false && store.richCount() == 0, "a payload for different text is discarded")
            suite.expect(store.item(id: id)?.row.hasRich == false, "the row is not badged")
            suite.expect((try? store.attachRich(itemID: id, rtf: nil, html: nil, contentHash: item.contentHash)) == false, "no flavour at all stores nothing")
            _ = try? store.attachRich(itemID: id, rtf: rtf, html: Data("<b>x</b>".utf8), contentHash: item.contentHash)
            suite.expect(store.item(id: id)?.row.hasRich == true, "a matching payload badges the row")
            suite.expect(store.rich(forItem: id)?.html == Data("<b>x</b>".utf8), "the HTML comes back byte-identical")
            suite.expect(store.richBytesTotal() == Int64(rtf.count + 8), "the byte count is the two flavours")
        }
    }

    private static func oversizeFlavourDroppedWhole(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let item = textItem("big host")
            let id = add(store, item)
            let big = Data(repeating: 0x41, count: 8 * 1_024 * 1_024 + 1)
            _ = try? store.attachRich(itemID: id, rtf: big, html: Data("<i>ok</i>".utf8), contentHash: item.contentHash)
            suite.expect(store.rich(forItem: id)?.rtf == nil, "an RTF over 8 MB is dropped whole")
            suite.expect(store.rich(forItem: id)?.html == Data("<i>ok</i>".utf8), "the HTML under 8 MB is kept")
            suite.expect((try? store.attachRich(itemID: id, rtf: big, html: big, contentHash: item.contentHash)) == false, "both over the limit stores nothing")
        }
    }

    private static func richHost(_ store: LuskoClipStore, _ body: String, at offset: TimeInterval = 0, needle: String = "zzrichneedle", pinned: Bool = false) -> String {
        let item = textItem(body, at: offset, pinned: pinned)
        let id = add(store, item)
        _ = try? store.attachRich(itemID: id, rtf: Data("{\\rtf1 \(needle)}".utf8), html: nil, contentHash: item.contentHash, capturedAt: base.addingTimeInterval(offset))
        return id
    }

    /// Q56: a payload leaves with its row, whichever way the row leaves.
    private static func deleteRemovesRich(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let id = richHost(store, "delete me")
            suite.expect(store.richCount() == 1, "one payload stored")
            _ = try? store.deleteFromHistory([id])
            suite.expect(store.richCount() == 0 && store.rich(forItem: id) == nil, "the payload went with the deleted row")
        }
    }

    private static func retentionRemovesRich(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            _ = richHost(store, "too old", at: 0)
            _ = richHost(store, "fresh enough", at: 95 * 86_400, needle: "freshneedle")
            _ = try? store.applyRetention(days: 30, now: base.addingTimeInterval(100 * 86_400))
            suite.expect(store.count() == 1, "the old row went, got \(store.count())")
            suite.expect(store.richCount() == 1, "and only its payload went with it, got \(store.richCount())")
        }
    }

    private static func clearRemovesRich(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let needle = "richclearneedlefff666"
            _ = richHost(store, "clear me", needle: needle)
            suite.expect(fileContains(store.databaseURL, needle), "the needle is in the file before the clear")
            _ = try? store.clear(throughCopiedAt: base.addingTimeInterval(10))
            suite.expect(store.richCount() == 0, "the payload went with the row")
            suite.expect(!anyFileContains(in: directory, needle), "and its bytes are gone from the file")
        }
    }

    /// Q57: over the rich budget the oldest UNPROTECTED payloads go first; a pinned row keeps its payload and the row stays.
    private static func richBudgetSparesProtected(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            func payloadHost(_ body: String, at offset: TimeInterval, pinned: Bool) -> String {
                let item = textItem(body, at: offset, pinned: pinned)
                let id = add(store, item)
                _ = try? store.attachRich(itemID: id, rtf: Data(repeating: 0x52, count: 1_000), html: nil, contentHash: item.contentHash, capturedAt: base.addingTimeInterval(offset))
                return id
            }
            let oldPlain = payloadHost("old plain", at: 1, pinned: false)
            let oldPinned = payloadHost("old pinned", at: 2, pinned: true)
            let newPlain = payloadHost("new plain", at: 3, pinned: false)
            suite.expect(store.richBytesTotal() == 3_000, "three payloads of 1,000 bytes")
            let removal = try? store.applyRetention(days: 0, maxRichBytes: 1_500, now: base.addingTimeInterval(10))
            suite.expect(removal?.richDropped == 2, "two payloads dropped to get under 1,500, got \(String(describing: removal?.richDropped))")
            suite.expect(store.rich(forItem: oldPinned) != nil, "the pinned row's payload stays")
            suite.expect(store.rich(forItem: oldPlain) == nil && store.rich(forItem: newPlain) == nil, "the unprotected payloads went, oldest first")
            suite.expect(store.count() == 3, "every row stays; only payloads were dropped")
            suite.expect(store.item(id: oldPlain)?.row.hasRich == false, "a dropped payload clears the row's badge")
            suite.expect(store.item(id: oldPinned)?.row.hasRich == true, "the pinned row keeps its badge")
            let none = try? store.applyRetention(days: 0, maxRichBytes: 5_000, now: base.addingTimeInterval(10))
            suite.expect(none?.richDropped == 0, "under budget drops nothing")
        }
    }

    // MARK: Rows

    private static func upsertDedupesByContent(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let first = try? store.upsert(textItem("same words", at: 10))
            let again = try? store.upsert(textItem("same words", at: 50))
            suite.expect(first?.inserted == true && again?.inserted == false && first?.id == again?.id, "the second copy lands on the first row")
            let item = store.item(id: first?.id ?? "")
            suite.expect(item?.row.copyCount == 2, "copy_count is 2, got \(String(describing: item?.row.copyCount))")
            suite.expect(item?.row.lastCopiedAt == base.addingTimeInterval(50), "last_copied_at moved to the newer copy")
            suite.expect(item?.firstCopiedAt == base.addingTimeInterval(10), "first_copied_at stayed")
            suite.expect(store.count() == 1, "one row")
            let snippet = try? store.upsert(textItem("collection only", inHistory: false))
            suite.expect(store.item(id: snippet?.id ?? "")?.row.inHistory == false, "a row added for a collection is not in History")
            let backToHistory = try? store.upsert(textItem("collection only", at: 99))
            suite.expect(backToHistory?.inserted == false && store.item(id: snippet?.id ?? "")?.row.inHistory == true, "copying it returns it to History")
        }
    }

    /// §7.1: History lists its pinned rows first, newest first, then the rest newest first. Pinned and the all-rows scope are not reordered.
    private static func historyListsPinnedFirst(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 10..<15 { add(store, textItem("plain \(index)", at: Double(index))) }
            add(store, textItem("pin old", at: 1, pinned: true))
            add(store, textItem("pin newer", at: 2, pinned: true))
            let history = ((try? store.page()) ?? []).map(\.preview)
            suite.expect(history == ["pin newer", "pin old", "plain 14", "plain 13", "plain 12", "plain 11", "plain 10"], "pinned first, then newest first, got \(history)")
            let pinned = ((try? store.page(scope: .pinned)) ?? []).map(\.preview)
            suite.expect(pinned == ["pin newer", "pin old"], "the pinned scope is unchanged, got \(pinned)")
            let all = ((try? store.page(scope: .all)) ?? []).map(\.preview)
            suite.expect(all.first == "plain 14", "the all-rows scope keeps plain recency, got \(all.first ?? "-")")
            let text = ((try? store.page(column: "text")) ?? []).map(\.preview)
            suite.expect(Array(text.prefix(2)) == ["pin newer", "pin old"], "a column of History keeps pinned rows first, got \(text)")
        }
    }

    /// No row lost or repeated across pages when pinned rows exist, at a boundary inside the pinned run, exactly at its end, and beyond it.
    private static func pinnedFirstPagesLoseNoRow(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 0..<12 { add(store, textItem("plain \(index)", at: Double(100 + index))) }
            for index in 0..<5 { add(store, textItem("pin \(index)", at: Double(index * 40), pinned: true)) }
            let everything = ((try? store.page(limit: 100)) ?? []).map(\.id)
            suite.expect(everything.count == 17 && Set(everything).count == 17, "control: one run lists all 17 rows once, got \(everything.count)")
            suite.expect(((try? store.page(limit: 100)) ?? []).prefix(5).allSatisfy { $0.pinnedAt != nil }, "control: the first five are the pinned rows")
            for size in [4, 5, 6, 17] {
                var walked: [String] = []
                var cursor: LuskoClipCursor?
                for _ in 0..<20 {
                    let rows = (try? store.page(after: cursor, limit: size)) ?? []
                    if rows.isEmpty { break }
                    suite.expect(rows.count <= size, "a page never holds more than its limit")
                    walked += rows.map(\.id)
                    cursor = rows.last.map(LuskoClipCursor.init(row:))
                }
                suite.expect(walked == everything, "pages of \(size) give the same rows in the same order, none lost or repeated (\(walked.count) rows)")
            }
        }
    }

    private static func pagingIsKeyset(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 0..<250 { add(store, textItem("row \(index)", at: Double(index))) }
            let first = (try? store.page(limit: 200)) ?? []
            suite.expect(first.count == 200, "the first page holds 200 rows, got \(first.count)")
            suite.expect(first.first?.preview == "row 249" && first.last?.preview == "row 50", "newest first: \(first.first?.preview ?? "-") to \(first.last?.preview ?? "-")")
            let cursor = first.last.map { LuskoClipCursor(lastCopiedAt: $0.lastCopiedAt.timeIntervalSince1970, id: $0.id) }
            let second = (try? store.page(after: cursor, limit: 200)) ?? []
            suite.expect(second.count == 50 && second.first?.preview == "row 49" && second.last?.preview == "row 0", "the second page continues without overlap")
            suite.expect(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)), "no row appears twice")
        }
    }

    private static func userColumnWins(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let id = add(store, textItem("body"))
            suite.expect(store.item(id: id)?.row.column == "text", "the classifier's column shows")
            try? store.setUserColumn(id, "code")
            suite.expect(store.item(id: id)?.row.column == "code", "the person's column wins")
            try? store.reclassify(id, column: "link", version: 2)
            suite.expect(store.item(id: id)?.row.column == "code" && store.item(id: id)?.columnAuto == "link" && store.item(id: id)?.classifierVersion == 2,
                         "reclassifying changes the automatic column and keeps the override")
            suite.expect(((try? store.page(column: "code")) ?? []).count == 1 && ((try? store.page(column: "text")) ?? []).isEmpty, "paging filters by the effective column")
        }
    }

    private static func collectionsAndSnippets(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let collection = (try? store.createCollection(name: "Replies")) ?? ""
            let membership = try? store.createSnippet(title: "Thanks", text: "Thanks for reaching out", collectionID: collection, column: "text", classifierVersion: 1)
            suite.expect(membership != nil, "a snippet is created")
            suite.expect(store.count(inHistoryOnly: true) == 0 && store.count() == 1, "it lives only through the collection")
            suite.expect(((try? store.collections()) ?? []).first.map { $0.name == "Replies" && $0.itemCount == 1 } == true, "the collection lists one item")
            // Editing finds or creates the row for the new text; the old row goes because nothing holds it.
            try? store.editSnippet(membershipID: membership ?? "", text: "Thank you for reaching out", column: "text", classifierVersion: 1)
            suite.expect(store.count() == 1, "the old text's row was pruned, got \(store.count())")
            suite.expect(((try? store.memberships(in: collection)) ?? []).first?.title == "Thanks", "the snippet keeps its title")
            suite.expect(((try? store.search("reaching", scope: .all)) ?? []).first?.preview == "Thank you for reaching out", "the new text is searchable")
            suite.expect(store.itemsOnlyIn(collection: collection) == 1, "one item exists only in this collection")
            let removal = try? store.deleteCollection(collection)
            suite.expect(removal?.deleted == 1 && store.count() == 0, "deleting the collection removes the snippet nothing else holds")
            suite.expect(((try? store.collections()) ?? []).isEmpty, "and the collection is gone from the list")
            // A row that is also in History stays when its collection goes.
            let kept = add(store, textItem("also in history"))
            let other = (try? store.createCollection(name: "Other")) ?? ""
            _ = try? store.addToCollection(itemID: kept, collectionID: other)
            _ = try? store.removeFromCollection(itemID: kept, collectionID: other)
            suite.expect(store.item(id: kept) != nil, "removing a membership keeps a row that is still in History")
        }
    }

    /// D5: one collection holding 18 items is "1 collection with 18 items", not "18 collections".
    /// D6 and D7. The window's status comes over the store's own connection. The paths given name no file at all, so a status that opened the database
    /// by its path would find nothing: these counts can only have come from the open store.
    private static func statusWithOpenStoreOpensNoSecondConnection(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            _ = try? store.createCollection(name: "Snips")
            _ = add(store, textItem("status counts come from the open store"))
            let elsewhere = tempDirectory()
            defer { try? FileManager.default.removeItem(at: elsewhere) }
            let defaults = UserDefaults(suiteName: "com.vorssaint.tests.q-status-\(UUID().uuidString)")!
            let status = LuskoClipStatus.inProcess(store: store, opening: false, paths: LuskoClipPaths(container: elsewhere), defaults: defaults)
            suite.expect(status?.items == 1, "one item, read over the store's connection, not from a file: \(String(describing: status?.items))")
            suite.expect(status?.collections == 1 && status?.inHistory == 1, "and the other counts")
            suite.expect(status?.exists == true && status?.readable == true, "the store is open, so it is there")
        }
    }

    /// While the store is opening there is a writer in this process and no connection to ask: nothing is read, and the opening ends in a refresh.
    private static func statusWhileOpeningOpensNothing(_ suite: TestSuite) {
        withStore(suite) { _, directory in
            let defaults = UserDefaults(suiteName: "com.vorssaint.tests.q-status-\(UUID().uuidString)")!
            let paths = LuskoClipPaths(container: directory.deletingLastPathComponent())
            suite.expect(LuskoClipStatus.inProcess(store: nil, opening: true, paths: paths, defaults: defaults) == nil, "opening: no status")
            suite.expect(LuskoClipStatus.inProcess(store: nil, opening: false, paths: paths, defaults: defaults) != nil, "no store and not opening: from the file")
        }
    }

    private static func importCountsCollectionsAndItems(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let collection = (try? store.createCollection(name: "Snips")) ?? ""
            for index in 0..<18 { _ = try? store.createSnippet(title: "S\(index)", text: "snippet number \(index)", collectionID: collection, column: "text", classifierVersion: 1) }
            let second = (try? store.createCollection(name: "Other")) ?? ""
            _ = try? store.createSnippet(title: "Lone", text: "the only one in Other", collectionID: second, column: "text", classifierVersion: 1)
            guard let data = try? store.exportCollections() else { suite.expect(false, "export"); return }
            let other = tempDirectory()
            defer { try? FileManager.default.removeItem(at: other) }
            guard let fresh = try? LuskoClipStore(directory: other.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "a second store opens"); return }
            let imported = try? fresh.importCollections(data)
            suite.expect(imported == LuskoClipImportedCollections(collections: 2, items: 19), "two collections and 19 items, got \(String(describing: imported))")
            suite.expect(imported.map(LuskoClipStrings.imported) == "Imported 2 collections with 19 items.", "and the message says both, got \(imported.map(LuskoClipStrings.imported) ?? "nil")")
            suite.expect(LuskoClipStrings.imported(LuskoClipImportedCollections(collections: 1, items: 18)) == "Imported 1 collection with 18 items.", "one collection holding 18 items is not 18 collections")
            suite.expect(LuskoClipStrings.imported(LuskoClipImportedCollections(collections: 1, items: 1)) == "Imported 1 collection with 1 item.", "and the singular is right")
            fresh.close()
        }
    }

    /// A Clear (and a delete) takes the entry out of upstream's list, so a confirmed collection item left behind is no longer upstream's. Pinned rows are
    /// protected and untouched, and so is anything retention looks at.
    private static func clearLetsGoOfUpstream(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            func upstreamRow(_ text: String, at offset: Double, pinned: Bool = false) -> String {
                var item = textItem(text, at: offset)
                item.upstreamID = UUID().uuidString
                item.inUpstream = true
                item.pinnedAt = pinned ? base.addingTimeInterval(offset) : nil
                return add(store, item)
            }
            let filed = upstreamRow("filed by hand", at: -300)
            let plain = upstreamRow("plain row", at: -290)
            let pinned = upstreamRow("pinned row", at: -280, pinned: true)
            let collection = (try? store.createCollection(name: "Keep")) ?? ""
            _ = try? store.addToCollection(itemID: filed, collectionID: collection, title: nil, addedBy: "user", confirmed: true, now: base)
            func flag(_ id: String, _ column: String) -> Int { Int((try? store.scalar("SELECT \(column) FROM items WHERE id = ?", [.text(id)])) ?? -1) }
            _ = try? store.clear(throughCopiedAt: base)
            suite.expect(store.item(id: plain) == nil, "the plain row is gone")
            suite.expect(flag(filed, "in_history") == 0 && flag(filed, "in_upstream") == 0, "the filed row left History and is no longer upstream's")
            suite.expect(flag(pinned, "in_history") == 1 && flag(pinned, "in_upstream") == 1, "a pinned row is protected and still upstream's")
            // Retention never moves a protected row: a filed row from long ago stays in History and stays upstream's.
            let old = upstreamRow("old filed row", at: -86_400 * 400)
            _ = try? store.addToCollection(itemID: old, collectionID: collection, title: nil, addedBy: "user", confirmed: true, now: base)
            _ = try? store.applyRetention(days: 30, now: base)
            suite.expect(flag(old, "in_history") == 1 && flag(old, "in_upstream") == 1, "retention leaves a protected row exactly as it was")
            // A delete from History, the same as a Clear.
            let deleted = upstreamRow("deleted but filed", at: -100)
            _ = try? store.addToCollection(itemID: deleted, collectionID: collection, title: nil, addedBy: "user", confirmed: true, now: base)
            _ = try? store.deleteFromHistory([deleted])
            suite.expect(flag(deleted, "in_history") == 0 && flag(deleted, "in_upstream") == 0, "and so is a delete from History")
        }
    }

    private static func collectionsSurviveExportAndImport(_ suite: TestSuite) {
        withStore(suite) { store, directory in
            let collection = (try? store.createCollection(name: "Portable")) ?? ""
            _ = try? store.createSnippet(title: "Sig", text: "Best regards, Max", collectionID: collection, column: "text", classifierVersion: 1)
            try? store.writeCollectionsFile()
            let file = directory.appendingPathComponent("collections.json")
            suite.expect(mode(file) == 0o600, "collections.json is 0600, got \(String(mode(file), radix: 8))")
            guard let data = try? Data(contentsOf: file) else { suite.expect(false, "collections.json was written"); return }
            let other = tempDirectory()
            defer { try? FileManager.default.removeItem(at: other) }
            guard let fresh = try? LuskoClipStore(directory: other.appendingPathComponent("clipboard-organizer")) else { suite.expect(false, "a second store opens"); return }
            suite.expect((try? fresh.importCollections(data)) == LuskoClipImportedCollections(collections: 1, items: 1), "one collection and one item restored")
            suite.expect(((try? fresh.collections()) ?? []).map(\.name) == ["Portable"], "the collection is back")
            suite.expect(((try? fresh.search("regards", scope: .all)) ?? []).count == 1, "its text is searchable again")
            suite.expect((try? fresh.importCollections(data)) == LuskoClipImportedCollections(collections: 1, items: 1) && fresh.count() == 1, "importing twice adds no rows")
            suite.expect((try? fresh.importCollections(Data("{}".utf8))) == nil, "a file that is not ours is refused")
            fresh.close()
        }
    }

    private static func eraseEverythingRemovesAll(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let stored = try? store.storeImage(pngData: Data("erase png".utf8))
            add(store, imageItem(name: stored?.name ?? "x.png", hash: stored?.hash ?? "h"))
            add(store, textItem("pinned too", pinned: true))
            let filed = add(store, textItem("filed too"))
            let collection = (try? store.createCollection(name: "Gone")) ?? ""
            _ = try? store.addToCollection(itemID: filed, collectionID: collection)
            _ = try? store.eraseEverything()
            suite.expect(store.count() == 0, "every row is gone, pinned and filed included")
            suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path)) ?? ["x"]).isEmpty, "images/ is empty")
            suite.expect(((try? store.memberships(in: collection)) ?? [LuskoClipMembership(id: "x", collectionID: "", itemID: "", title: nil, sortKey: 0, addedBy: "", confirmed: false)]).isEmpty,
                         "no membership is left")
        }
    }

    private static func longBodyIsRefused(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let limit = String(repeating: "a", count: 1_000_000)
            suite.expect((try? store.upsert(textItem(limit)))?.inserted == true, "exactly 1,000,000 characters is stored whole")
            var failure: LuskoClipError?
            do { _ = try store.upsert(textItem(limit + "a")) } catch { failure = error as? LuskoClipError }
            suite.expect(failure == .tooLarge, "one character more is refused")
            suite.expect(store.item(id: (try? store.page().first?.id) ?? "")?.body?.count == 1_000_000, "the full body comes back")
            suite.expect(((try? store.page().first?.preview) ?? "").count <= 160, "a row carries at most a 160-character preview")
        }
    }

    // MARK: Search (Q41, Q59)

    /// Q41: nothing a person types is SQL or FTS syntax. Each query finds exactly the row that contains those characters.
    private static func operatorsAreLiteral(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            add(store, textItem("she said \"hello there\" loudly", at: 1))
            add(store, textItem("the pattern a*b matches", at: 2))
            add(store, textItem("it's a quote's story", at: 3))
            add(store, textItem("alpha NEAR omega", at: 4))
            add(store, textItem("one-two and three:four", at: 5))
            add(store, textItem("plain control text", at: 6))
            let cases: [(query: String, expected: String)] = [
                ("\"hello", "she said \"hello there\" loudly"),
                ("a*b", "the pattern a*b matches"),
                ("it's", "it's a quote's story"),
                ("NEAR omega", "alpha NEAR omega"),
                ("one-two", "one-two and three:four"),
                ("three:four", "one-two and three:four"),
                ("'; DROP TABLE items; --", "")
            ]
            for item in cases {
                do {
                    let rows = try store.search(item.query)
                    suite.expect(rows.map(\.preview) == (item.expected.isEmpty ? [] : [item.expected]), "\(item.query) finds exactly \(item.expected.isEmpty ? "nothing" : item.expected), got \(rows.map(\.preview))")
                } catch {
                    suite.expect(false, "\(item.query) must not throw, got \(error)")
                }
            }
            suite.expect(store.count() == 6, "the table survived the injection attempt")
        }
    }

    private static func substringsStillMatch(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            add(store, textItem("Visit GitHub today", at: 1))
            add(store, textItem("grüne Straße", at: 2))
            add(store, textItem("xy marks it", at: 3))
            suite.expect(((try? store.search("thub")) ?? []).count == 1, "`thub` finds `github`, as today's search does")
            suite.expect(((try? store.search("grune stra")) ?? []).count == 1, "diacritics fold as upstream folds them")
            suite.expect(((try? store.search("xy")) ?? []).count == 1, "a two-letter query finds by substring")
            suite.expect(((try? store.search("it xy")) ?? []).count == 1, "short and long tokens combine, all required")
            suite.expect(((try? store.search("github zzzzz")) ?? []).isEmpty, "every token is required")
            suite.expect(((try? store.search("   ")) ?? [LuskoClipRow.placeholder]).isEmpty, "an empty query is not a search")
        }
    }

    private static func rankingAndFilters(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            add(store, textItem("needlecode in the middle", at: 1))
            let pinned = add(store, textItem("needlecode pinned", at: 0, pinned: true))
            add(store, textItem("needlecode newest", at: 9))
            add(store, textItem("needlecode hidden", at: 5, inHistory: false))
            let rows = (try? store.search("needlecode")) ?? []
            suite.expect(rows.count == 3 && rows.first?.id == pinned, "pinned first, and rows outside History are not listed: \(rows.map(\.preview))")
            suite.expect(((try? store.search("needlecode", scope: .all)) ?? []).count == 4, "scope all includes rows that live only in a collection")
            try? store.setUserColumn(pinned, "code")
            suite.expect(((try? store.search("needlecode", column: "code")) ?? []).map(\.id) == [pinned], "a column filter narrows the results")
            let collection = (try? store.createCollection(name: "C")) ?? ""
            _ = try? store.addToCollection(itemID: pinned, collectionID: collection)
            suite.expect(((try? store.search("needlecode", scope: .collection(collection))) ?? []).map(\.id) == [pinned], "a collection scope narrows the results")
        }
    }

    /// Q59: the rich payload is stored and never indexed. The same machinery finds the row by its plain text, so the empty result means something.
    private static func richIsNotSearchable(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            let item = textItem("plain words only")
            let id = add(store, item)
            _ = try? store.attachRich(itemID: id, rtf: Data("{\\rtf1 hiddenrichtoken}".utf8), html: Data("<p>hiddenhtmltoken</p>".utf8), contentHash: item.contentHash)
            suite.expect(((try? store.search("plain words")) ?? []).map(\.id) == [id], "control: the row is found by its plain text")
            suite.expect(((try? store.search("hiddenrichtoken", scope: .all)) ?? []).isEmpty, "a word only in the RTF finds nothing")
            suite.expect(((try? store.search("hiddenhtmltoken", scope: .all)) ?? []).isEmpty, "a word only in the HTML finds nothing")
            suite.expect(store.rich(forItem: id)?.rtf != nil, "and the payload is stored")
        }
    }

    private static func indexTextBounds(_ suite: TestSuite) {
        let long = String(repeating: "é", count: 40_000)
        let cut = LuskoClipSearch.indexText(kind: .text, body: long, filePaths: [], imageWidth: nil, imageHeight: nil)
        suite.expect(cut.utf8.count == 32_768, "text is indexed up to 32 KB on a character boundary, got \(cut.utf8.count)")
        suite.expect(LuskoClipSearch.indexText(kind: .files, body: nil, filePaths: ["/a/b/Report Final.pdf", "/c/Notes.txt"], imageWidth: nil, imageHeight: nil) == "report final.pdf notes.txt",
                     "files index their names")
        suite.expect(LuskoClipSearch.indexText(kind: .image, body: nil, filePaths: [], imageWidth: 640, imageHeight: 480) == "image png 640x480", "images index a label and the dimensions")
        suite.expect(LuskoClipSearch.plan("ab  \"cd\" efgh").match == "\"\"\"cd\"\"\" \"efgh\"" && LuskoClipSearch.plan("ab  \"cd\" efgh").shortTokens == ["ab"],
                     "tokens of 3+ characters become quoted phrases with quotes doubled, shorter ones stay separate")
    }

    private static func deadlineStopsAQuery(_ suite: TestSuite) {
        withStore(suite) { store, _ in
            for index in 0..<3_000 { add(store, textItem("filler \(index) common words in each row", at: Double(index))) }
            var failure: LuskoClipError?
            do { _ = try store.search("common", cancelled: { true }) } catch { failure = error as? LuskoClipError }
            suite.expect(failure == .timedOut, "a cancelled query stops with timedOut, got \(String(describing: failure))")
            failure = nil
            do { _ = try store.search("common", deadline: -1) } catch { failure = error as? LuskoClipError }
            suite.expect(failure == .timedOut, "a query past its deadline stops with timedOut, got \(String(describing: failure))")
            suite.expect(((try? store.search("common", limit: 5)) ?? []).count == 5, "an uncancelled query runs normally")
        }
    }
}

private extension LuskoClipRow {
    static let placeholder = LuskoClipRow(id: "x", kind: .text, column: "", preview: "", imageName: nil, imageWidth: nil, imageHeight: nil, sourceBundleID: nil,
                                          lastCopiedAt: Date(timeIntervalSince1970: 0), pinnedAt: nil, inHistory: true, inUpstream: false, hasRich: false, copyCount: 1,
                                          cleanURL: nil, colorRGBA: nil)
}
