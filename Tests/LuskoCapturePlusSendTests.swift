// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1: Send to a local folder, and hiding upstream's cloud share
// (docs/lusko/WPG-SHOTTR.md §9: M3, M4, M4b, M4c, M5, M5b).
//
// The file-system tests run against a REAL scratch directory, because the
// guarantees (atomic rename, no overwrite, no escape) are properties of the
// kernel calls, not of a model of them. Every expectation is a hardcoded value.

import Darwin
import Foundation

enum LuskoCapturePlusSendTests {
    static func run(_ suite: TestSuite) {
        suite.run("NamingTests.testPatternExpandsDatesAndNumber") { testPatternExpands(suite) }
        suite.run("NamingTests.testBlankPatternUsesTheDefaultName") { testBlankPattern(suite) }
        suite.run("NamingTests.testHostileNamesBecomeOneSafeComponent") { testHostileNames(suite) }
        suite.run("NamingTests.testLongNamesAreTruncatedOnACharacterBoundary") { testLongNames(suite) }
        suite.run("FolderSinkTests.testWritesWholeFileAtomicallyAndLeavesNoTemp") { testAtomicWrite(suite) }
        suite.run("FolderSinkTests.testNeverOverwritesAnExistingFile") { testNoOverwrite(suite) }
        suite.run("FolderSinkTests.testExistingSymlinkAtTheNameIsNeitherFollowedNorReplaced") { testSymlinkAtName(suite) }
        suite.run("FolderSinkTests.testTraversalNameStaysInsideTheFolder") { testTraversal(suite) }
        suite.run("FolderSinkTests.testFolderSwappedForASymlinkMidSendStillWritesToTheOriginal") { testFolderSwap(suite) }
        suite.run("FolderSinkTests.testMissingFolderIsReportedNotRedirected") { testMissingFolder(suite) }
        suite.run("FolderSinkTests.testReadOnlyFolderIsReportedAsNotWritable") { testReadOnly(suite) }
        suite.run("FolderSinkTests.testNoTempFileRemainsWhenNoNameIsFree") { testNoTempOnFailure(suite) }
        suite.run("FlowTests.testMissingDestinationNeverReachesASink") { testFlowMissing(suite) }
        suite.run("FlowTests.testFlowWritesOnlyToTheResolvedFolder") { testFlowResolved(suite) }
        suite.run("ResolverTests.testBookmarkOutranksTheOldPath") { testBookmarkFirst(suite) }
        suite.run("ResolverTests.testUnresolvableFolderIsMissingNotDefault") { testUnresolvable(suite) }
        suite.run("ResolverTests.testRelativePathNeverResolves") { testRelativePath(suite) }
        suite.run("ResolverTests.testStaleBookmarkIsRefreshed") { testStaleBookmark(suite) }
        suite.run("ResolverTests.testChosenFolderGetsAUniqueID") { testChosenID(suite) }
        suite.run("ShareGateTests.testInstallForcesBothKeysOffAndUninstallRestoresPriorValues") { testGateRoundTrip(suite) }
        suite.run("ShareGateTests.testEngageTwiceKeepsTheOriginalMemory") { testGateIdempotent(suite) }
        suite.run("ShareGateTests.testFlipWhileInstalledIsReverted") { testGateReverts(suite) }
        suite.run("ShareGateTests.testNothingIsSwitchedOffWhenTheMemoryCannotBeSaved") { testGateNeedsMemory(suite) }
        suite.run("ShareGateTests.testReleaseWithNothingRememberedChangesNothing") { testGateReleaseEmpty(suite) }
        suite.run("ShareGateTests.testUnsetKeysAreRememberedAsUpstreamDefaultOn") { testGateUnset(suite) }
        suite.run("ShareGateTests.testReleaseStopsObserving") { testGateStopsObserving(suite) }
        suite.run("ShareGateTests.testMemorySurvivesInConfigJSONOnDisk") { testGateStoreOnDisk(suite) }
        suite.run("ShareGateTests.testHidingNeedsInstalledAndTheConfigSwitch") { testHidesDecision(suite) }
    }

    // MARK: helpers

    private static func scratchDirectory(_ suite: TestSuite, _ name: String) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lusko-capture-plus-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.resolvingSymlinksInPath()
        } catch {
            suite.expect(false, "\(name): a scratch directory could be created: \(error)")
            return nil
        }
    }

    private static func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private static func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second)) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: Naming (M4c)

    private static func testPatternExpands(_ suite: TestSuite) {
        let name = "NamingTests.testPatternExpandsDatesAndNumber"
        let result = LuskoSendNaming.fileName(
            pattern: "Shot %year-%mo-%d %h.%mi.%s %##", defaultName: "unused.png",
            date: date(2026, 10, 11, 9, 5, 3), number: 7)
        suite.expect(result == "Shot 2026-10-11 09.05.03 07.png",
                     "\(name): upstream's tokens expand through upstream's own function: got \(result)")
    }

    private static func testBlankPattern(_ suite: TestSuite) {
        let name = "NamingTests.testBlankPatternUsesTheDefaultName"
        let result = LuskoSendNaming.fileName(
            pattern: "   ", defaultName: "Screenshot 2026-10-11 at 09.05.03.png",
            date: date(2026, 10, 11, 9, 5, 3), number: 0)
        suite.expect(result == "Screenshot 2026-10-11 at 09.05.03.png", "\(name): got \(result)")
    }

    private static func testHostileNames(_ suite: TestSuite) {
        let name = "NamingTests.testHostileNamesBecomeOneSafeComponent"
        let cases: [(String, String)] = [
            ("../../etc/passwd", "-..-etc-passwd.png"),
            ("..", "Screenshot.png"),
            (".", "Screenshot.png"),
            ("", "Screenshot.png"),
            ("   ", "Screenshot.png"),
            (".hidden", "hidden.png"),
            ("...", "Screenshot.png"),
            ("a/b", "a-b.png"),
            ("a:b", "a-b.png"),
            ("a\\b", "a-b.png"),
            ("a\u{0}b\nc\td", "abcd.png"),
            ("evil\u{202E}gnp", "evilgnp.png"),
            ("photo.png", "photo.png"),
            ("PHOTO.PNG", "PHOTO.png"),
            ("name.jpg", "name.jpg.png"),
            ("trailing. ", "trailing.png"),
        ]
        for (input, expected) in cases {
            let got = LuskoSendNaming.sanitized(input, fallbackStem: "Screenshot", fileExtension: "png")
            suite.expect(got == expected, "\(name): \(input.debugDescription) must become \(expected), got \(got)")
            suite.expect(LuskoSendNaming.isSingleSafeComponent(got),
                         "\(name): \(input.debugDescription) must yield a single safe component, got \(got)")
        }
        suite.expect(cases.count == 16, "\(name): the case table was not emptied")
    }

    private static func testLongNames(_ suite: TestSuite) {
        let name = "NamingTests.testLongNamesAreTruncatedOnACharacterBoundary"
        let ascii = LuskoSendNaming.sanitized(String(repeating: "a", count: 300),
                                              fallbackStem: "Screenshot", fileExtension: "png")
        suite.expect(ascii.utf8.count == 204, "\(name): 200 bytes of stem plus .png: got \(ascii.utf8.count)")
        let accented = LuskoSendNaming.sanitized(String(repeating: "\u{E9}", count: 150),
                                                 fallbackStem: "Screenshot", fileExtension: "png")
        suite.expect(accented.utf8.count == 204, "\(name): 100 two-byte characters, none split: got \(accented.utf8.count)")
        suite.expect(String(data: Data(accented.utf8), encoding: .utf8) == accented,
                     "\(name): the truncated name is still valid UTF-8")
    }

    // MARK: Folder sink (M3, M4, M4c)

    private static func testAtomicWrite(_ suite: TestSuite) {
        let name = "FolderSinkTests.testWritesWholeFileAtomicallyAndLeavesNoTemp"
        guard let folder = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        var sink = LuskoFolderSink(folder: folder)
        var duringCommit: [String] = []
        var tempSize: Int?
        sink.beforeCommit = {
            duringCommit = names(in: folder)
            if let temp = duringCommit.first(where: { $0.hasSuffix(".mixer-tmp") }) {
                tempSize = (try? Data(contentsOf: folder.appendingPathComponent(temp)))?.count
            }
        }
        let outcome = sink.send(data: Data("PNGDATA".utf8), preferredName: "shot.png")
        suite.expect(duringCommit.count == 1 && duringCommit[0].hasPrefix(".") && duringCommit[0].hasSuffix(".mixer-tmp"),
                     "\(name): until the rename the only thing in the folder is a hidden temp: got \(duringCommit)")
        suite.expect(tempSize == 7, "\(name): the temp holds the complete bytes before the rename: got \(String(describing: tempSize))")
        suite.expect(outcome == .saved(url: folder.appendingPathComponent("shot.png")), "\(name): outcome: got \(outcome)")
        suite.expect(names(in: folder) == ["shot.png"], "\(name): afterwards only the final file: got \(names(in: folder))")
        suite.expect(read(folder.appendingPathComponent("shot.png")) == "PNGDATA", "\(name): the bytes are intact")
    }

    private static func testNoOverwrite(_ suite: TestSuite) {
        let name = "FolderSinkTests.testNeverOverwritesAnExistingFile"
        guard let folder = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        try? Data("ORIGINAL".utf8).write(to: folder.appendingPathComponent("shot.png"))
        let sink = LuskoFolderSink(folder: folder)
        let first = sink.send(data: Data("NEW1".utf8), preferredName: "shot.png")
        let second = sink.send(data: Data("NEW2".utf8), preferredName: "shot.png")
        suite.expect(first == .saved(url: folder.appendingPathComponent("shot 2.png")), "\(name): first lands as shot 2.png: got \(first)")
        suite.expect(second == .saved(url: folder.appendingPathComponent("shot 3.png")), "\(name): second lands as shot 3.png: got \(second)")
        suite.expect(read(folder.appendingPathComponent("shot.png")) == "ORIGINAL", "\(name): the existing file is untouched")
        suite.expect(read(folder.appendingPathComponent("shot 2.png")) == "NEW1" && read(folder.appendingPathComponent("shot 3.png")) == "NEW2",
                     "\(name): each send kept its own bytes")
        suite.expect(names(in: folder) == ["shot 2.png", "shot 3.png", "shot.png"], "\(name): no temp left: got \(names(in: folder))")
    }

    private static func testSymlinkAtName(_ suite: TestSuite) {
        let name = "FolderSinkTests.testExistingSymlinkAtTheNameIsNeitherFollowedNorReplaced"
        guard let root = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("chosen", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let target = outside.appendingPathComponent("target.txt")
        try? Data("SECRET".utf8).write(to: target)
        try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("shot.png"), withDestinationURL: target)
        try? FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("dangling.png").path,
                                                    withDestinationPath: outside.appendingPathComponent("not-there.txt").path)
        let sink = LuskoFolderSink(folder: folder)
        let linked = sink.send(data: Data("NEW".utf8), preferredName: "shot.png")
        let dangling = sink.send(data: Data("NEW".utf8), preferredName: "dangling.png")
        suite.expect(linked == .saved(url: folder.appendingPathComponent("shot 2.png")), "\(name): skips the symlink name: got \(linked)")
        suite.expect(dangling == .saved(url: folder.appendingPathComponent("dangling 2.png")), "\(name): skips a dangling symlink name: got \(dangling)")
        suite.expect(read(target) == "SECRET", "\(name): the file the symlink points at was not written through")
        suite.expect((try? FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("shot.png").path)) == target.path,
                     "\(name): the symlink is still a symlink to the same target")
        suite.expect(names(in: outside) == ["target.txt"], "\(name): nothing new outside the folder: got \(names(in: outside))")
    }

    private static func testTraversal(_ suite: TestSuite) {
        let name = "FolderSinkTests.testTraversalNameStaysInsideTheFolder"
        guard let parent = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appendingPathComponent("chosen", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sink = LuskoFolderSink(folder: folder)
        // An absolute name pointing at the parent directory: with the
        // sanitiser gone, a relative `renameat` would honour it.
        let absolute = parent.appendingPathComponent("abs-escape.png").path
        for hostile in ["../escape.png", "../../escape.png", absolute, "sub/../../escape.png", ".."] {
            let outcome = sink.send(data: Data("X".utf8), preferredName: hostile)
            if case .saved(let url) = outcome {
                suite.expect(url.deletingLastPathComponent().path == folder.path,
                             "\(name): \(hostile) was saved inside the folder: got \(url.path)")
            } else {
                suite.expect(false, "\(name): \(hostile) is saved under a safe name, not refused: got \(outcome)")
            }
        }
        suite.expect(names(in: parent) == ["chosen"], "\(name): nothing was created beside the folder: got \(names(in: parent))")
        suite.expect(names(in: folder).count == 5, "\(name): five sends, five files inside: got \(names(in: folder))")
    }

    private static func testFolderSwap(_ suite: TestSuite) {
        let name = "FolderSinkTests.testFolderSwappedForASymlinkMidSendStillWritesToTheOriginal"
        guard let root = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("chosen", isDirectory: true)
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        var sink = LuskoFolderSink(folder: folder)
        sink.beforeCommit = {
            // Between the temp write and the rename, an attacker (or a sync
            // client) replaces the chosen folder with a link somewhere else.
            try? FileManager.default.moveItem(at: folder, to: moved)
            try? FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        }
        let outcome = sink.send(data: Data("DATA".utf8), preferredName: "shot.png")
        suite.expect(outcome != .failed(.couldNotWrite), "\(name): the send completed: got \(outcome)")
        suite.expect(names(in: elsewhere).isEmpty, "\(name): nothing was written through the new link: got \(names(in: elsewhere))")
        suite.expect(names(in: moved) == ["shot.png"], "\(name): the file went to the directory that was opened: got \(names(in: moved))")
    }

    private static func testMissingFolder(_ suite: TestSuite) {
        let name = "FolderSinkTests.testMissingFolderIsReportedNotRedirected"
        guard let root = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let gone = root.appendingPathComponent("gone", isDirectory: true)
        let outcome = LuskoFolderSink(folder: gone).send(data: Data("X".utf8), preferredName: "shot.png")
        suite.expect(outcome == .failed(.folderMissing), "\(name): got \(outcome)")
        suite.expect(names(in: root).isEmpty, "\(name): the missing folder was not created and nothing landed beside it: got \(names(in: root))")
        // A file where the folder should be is also "missing", not writable.
        let file = root.appendingPathComponent("file")
        try? Data("x".utf8).write(to: file)
        let notFolder = LuskoFolderSink(folder: file).send(data: Data("X".utf8), preferredName: "shot.png")
        suite.expect(notFolder == .failed(.folderMissing), "\(name): a file in place of the folder: got \(notFolder)")
    }

    private static func testReadOnly(_ suite: TestSuite) {
        let name = "FolderSinkTests.testReadOnlyFolderIsReportedAsNotWritable"
        guard let root = scratchDirectory(suite, name) else { return }
        defer {
            chmod(root.path, 0o755)
            try? FileManager.default.removeItem(at: root)
        }
        suite.expect(chmod(root.path, 0o555) == 0, "\(name): the scratch folder could be made read-only")
        let outcome = LuskoFolderSink(folder: root).send(data: Data("X".utf8), preferredName: "shot.png")
        suite.expect(outcome == .failed(.notWritable), "\(name): got \(outcome)")
        chmod(root.path, 0o755)
        suite.expect(names(in: root).isEmpty, "\(name): nothing left behind: got \(names(in: root))")
    }

    private static func testNoTempOnFailure(_ suite: TestSuite) {
        let name = "FolderSinkTests.testNoTempFileRemainsWhenNoNameIsFree"
        guard let folder = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        for existing in ["a.png", "a 2.png", "a 3.png"] {
            try? Data("old".utf8).write(to: folder.appendingPathComponent(existing))
        }
        var sink = LuskoFolderSink(folder: folder)
        sink.maxCounter = 3
        let outcome = sink.send(data: Data("NEW".utf8), preferredName: "a.png")
        suite.expect(outcome == .failed(.noFreeName), "\(name): got \(outcome)")
        suite.expect(names(in: folder) == ["a 2.png", "a 3.png", "a.png"], "\(name): no temp file left behind: got \(names(in: folder))")
    }

    // MARK: Flow

    private static func testFlowMissing(_ suite: TestSuite) {
        let name = "FlowTests.testMissingDestinationNeverReachesASink"
        var sinkMade = 0
        let resolver = LuskoFolderResolver(resolveBookmark: { _ in nil }, makeBookmark: { _ in nil },
                                           isDirectory: { _ in false })
        let destination = LuskoDestination.local(LuskoLocalDestination(
            id: "local-1", label: "Gone", path: "/Users/x/Gone", bookmark: Data([1])))
        struct Never: LuskoDestinationSink {
            func send(data: Data, preferredName: String) -> LuskoSendOutcome { .failed(.couldNotWrite) }
        }
        let result = LuskoSendFlow.send(to: destination, data: Data("X".utf8), preferredName: "shot.png",
                                        resolver: resolver, makeSink: { _ in sinkMade += 1; return Never() })
        suite.expect(result.outcome == .failed(.folderMissing), "\(name): got \(result.outcome)")
        suite.expect(sinkMade == 0, "\(name): no sink was created for a missing folder: made \(sinkMade)")
    }

    private static func testFlowResolved(_ suite: TestSuite) {
        let name = "FlowTests.testFlowWritesOnlyToTheResolvedFolder"
        guard let folder = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = LuskoDestination.local(LuskoLocalDestination(
            id: "local-1", label: "Shots", path: folder.path, bookmark: nil))
        let result = LuskoSendFlow.send(to: destination, data: Data("X".utf8), preferredName: "shot.png",
                                        resolver: .live, makeSink: { LuskoFolderSink(folder: $0) })
        suite.expect(result.outcome == .saved(url: folder.appendingPathComponent("shot.png")), "\(name): got \(result.outcome)")
        suite.expect(result.refreshed == nil, "\(name): nothing to persist for an unchanged destination")
    }

    // MARK: Resolver (M4b)

    private static func testBookmarkFirst(_ suite: TestSuite) {
        let name = "ResolverTests.testBookmarkOutranksTheOldPath"
        guard let root = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("Shots", isDirectory: true)
        let renamed = root.appendingPathComponent("Shots Renamed", isDirectory: true)
        try? FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        guard let bookmark = try? original.bookmarkData() else {
            suite.expect(false, "\(name): a bookmark could be made")
            return
        }
        // The user renames the folder in Finder. The stored path is now dead;
        // only the bookmark knows where the folder went. (macOS prefers a folder
        // that has appeared at the OLD path over the renamed one; that is the
        // system's rule for bookmarks, measured 2026-10-11, and is why this
        // test renames without recreating.)
        try? FileManager.default.moveItem(at: original, to: renamed)
        let destination = LuskoLocalDestination(id: "local-1", label: "Shots", path: original.path, bookmark: bookmark)
        let resolution = LuskoFolderResolver.live.resolve(destination)
        if case .folder(let url, let refreshed) = resolution {
            suite.expect(url.resolvingSymlinksInPath().path == renamed.path,
                         "\(name): the bookmark found the renamed folder: got \(url.path)")
            suite.expect(refreshed?.path == url.path,
                         "\(name): the new path is offered for persisting: got \(String(describing: refreshed?.path))")
            suite.expect(refreshed?.bookmark != nil && refreshed?.bookmark != bookmark,
                         "\(name): and the stale bookmark was replaced")
        } else {
            suite.expect(false, "\(name): the renamed folder was found, not reported missing: got \(resolution)")
        }
        // Without a bookmark the same rename is a missing folder: the path
        // alone cannot follow it, and nothing else is tried.
        let pathOnly = LuskoLocalDestination(id: "local-2", label: "Shots", path: original.path, bookmark: nil)
        suite.expect(LuskoFolderResolver.live.resolve(pathOnly) == .missing,
                     "\(name): a path-only destination is missing after the rename")
    }

    private static func testUnresolvable(_ suite: TestSuite) {
        let name = "ResolverTests.testUnresolvableFolderIsMissingNotDefault"
        let nothing = LuskoFolderResolver(resolveBookmark: { _ in nil }, makeBookmark: { _ in nil }, isDirectory: { _ in false })
        let noBookmark = LuskoLocalDestination(id: "a", label: "A", path: "/Users/x/Gone", bookmark: nil)
        let deadBookmark = LuskoLocalDestination(id: "b", label: "B", path: "/Users/x/Gone", bookmark: Data([9]))
        suite.expect(nothing.resolve(noBookmark) == .missing, "\(name): no bookmark and no folder is missing")
        suite.expect(nothing.resolve(deadBookmark) == .missing, "\(name): a dead bookmark and no folder is missing")
        // A bookmark that resolves to something that is no longer a folder
        // does not count either.
        let notAFolder = LuskoFolderResolver(
            resolveBookmark: { _ in (URL(fileURLWithPath: "/Users/x/file.txt"), false) },
            makeBookmark: { _ in nil }, isDirectory: { _ in false })
        suite.expect(notAFolder.resolve(deadBookmark) == .missing, "\(name): a bookmark to a non-folder is missing")
        // And every folder that exists elsewhere is irrelevant: only the
        // destination's own bookmark and path are ever asked about.
        var asked: [String] = []
        let spy = LuskoFolderResolver(resolveBookmark: { _ in nil }, makeBookmark: { _ in nil },
                                      isDirectory: { asked.append($0); return $0.hasPrefix("/Users/x/Pictures") })
        suite.expect(spy.resolve(noBookmark) == .missing, "\(name): an existing Pictures folder is not a substitute")
        suite.expect(asked == ["/Users/x/Gone"], "\(name): only the destination's own path was consulted: got \(asked)")
    }

    private static func testRelativePath(_ suite: TestSuite) {
        let name = "ResolverTests.testRelativePathNeverResolves"
        let everythingExists = LuskoFolderResolver(resolveBookmark: { _ in nil }, makeBookmark: { _ in nil }, isDirectory: { _ in true })
        let relative = LuskoLocalDestination(id: "a", label: "A", path: "Pictures/Shots", bookmark: nil)
        suite.expect(everythingExists.resolve(relative) == .missing,
                     "\(name): a relative path would depend on the working directory, so it never resolves")
        let absolute = LuskoLocalDestination(id: "a", label: "A", path: "/Pictures/Shots", bookmark: nil)
        if case .folder = everythingExists.resolve(absolute) {} else {
            suite.expect(false, "\(name): and an absolute one does (the check is not simply always-missing)")
        }
    }

    private static func testStaleBookmark(_ suite: TestSuite) {
        let name = "ResolverTests.testStaleBookmarkIsRefreshed"
        let resolver = LuskoFolderResolver(
            resolveBookmark: { _ in (URL(fileURLWithPath: "/Users/x/Shots"), true) },
            makeBookmark: { _ in Data([7, 7]) }, isDirectory: { _ in true })
        let destination = LuskoLocalDestination(id: "a", label: "A", path: "/Users/x/Shots", bookmark: Data([1]))
        if case .folder(_, let refreshed) = resolver.resolve(destination) {
            suite.expect(refreshed?.bookmark == Data([7, 7]), "\(name): a stale bookmark is replaced: got \(String(describing: refreshed?.bookmark))")
        } else {
            suite.expect(false, "\(name): resolved")
        }
        let fresh = LuskoFolderResolver(
            resolveBookmark: { _ in (URL(fileURLWithPath: "/Users/x/Shots"), false) },
            makeBookmark: { _ in Data([7, 7]) }, isDirectory: { _ in true })
        if case .folder(_, let refreshed) = fresh.resolve(destination) {
            suite.expect(refreshed == nil, "\(name): an unchanged, fresh bookmark needs no write: got \(String(describing: refreshed))")
        } else {
            suite.expect(false, "\(name): resolved")
        }
    }

    private static func testChosenID(_ suite: TestSuite) {
        let name = "ResolverTests.testChosenFolderGetsAUniqueID"
        let url = URL(fileURLWithPath: "/Users/x/Shots", isDirectory: true)
        let first = LuskoLocalDestination.chosen(url, existingIDs: [], makeBookmark: { _ in nil })
        let third = LuskoLocalDestination.chosen(url, existingIDs: ["local-1", "local-2"], makeBookmark: { _ in nil })
        let gap = LuskoLocalDestination.chosen(url, existingIDs: ["local-2"], makeBookmark: { _ in nil })
        suite.expect(first.id == "local-1" && first.label == "Shots" && first.path == "/Users/x/Shots",
                     "\(name): first pick: got \(first.id) \(first.label) \(first.path)")
        suite.expect(third.id == "local-3", "\(name): skips taken ids: got \(third.id)")
        suite.expect(gap.id == "local-1", "\(name): reuses the first free id: got \(gap.id)")
    }

    // MARK: Share gate (M5, M5b)

    private final class MemoryStore: LuskoShareGateStore {
        var memory: LuskoShareGateMemory?
        var canSave = true
        func load() -> LuskoShareGateMemory? { memory }
        func save(_ memory: LuskoShareGateMemory?) -> Bool {
            guard canSave else { return false }
            self.memory = memory
            return true
        }
    }

    private static let screenshotKey = "screenshotSharingEnabled"
    private static let recorderKey = "recorderSharingEnabled"

    private static func withDefaults(_ suite: TestSuite, _ name: String,
                                     _ body: (UserDefaults) -> Void) {
        let domain = "com.vorssaint.tests.mixer-share-gate.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else {
            suite.expect(false, "\(name): a scratch defaults domain could be created")
            return
        }
        defer { defaults.removePersistentDomain(forName: domain) }
        body(defaults)
    }

    private static func testGateRoundTrip(_ suite: TestSuite) {
        let name = "ShareGateTests.testInstallForcesBothKeysOffAndUninstallRestoresPriorValues"
        withDefaults(suite, name) { defaults in
            defaults.set(true, forKey: screenshotKey)
            defaults.set(false, forKey: recorderKey)
            let store = MemoryStore()
            let gate = LuskoShareGate(defaults: defaults, store: store)
            gate.setActive(true)
            suite.expect(defaults.bool(forKey: screenshotKey) == false && defaults.bool(forKey: recorderKey) == false,
                         "\(name): both switches are off while installed")
            suite.expect(store.memory == LuskoShareGateMemory(screenshot: true, recorder: false),
                         "\(name): the earlier values were remembered: got \(String(describing: store.memory))")
            gate.setActive(false)
            suite.expect(defaults.object(forKey: screenshotKey) as? Bool == true,
                         "\(name): the screenshot switch is back ON, as it was")
            suite.expect(defaults.object(forKey: recorderKey) as? Bool == false,
                         "\(name): the recorder switch is back OFF, as it was")
            suite.expect(store.memory == nil, "\(name): the memory is forgotten after restoring")
        }
    }

    private static func testGateIdempotent(_ suite: TestSuite) {
        let name = "ShareGateTests.testEngageTwiceKeepsTheOriginalMemory"
        withDefaults(suite, name) { defaults in
            defaults.set(true, forKey: screenshotKey)
            defaults.set(false, forKey: recorderKey)
            let store = MemoryStore()
            // The first run of the app: its gate goes away when the app quits
            // (deinit stops its observer), leaving the memory in the store.
            do {
                let gate = LuskoShareGate(defaults: defaults, store: store)
                gate.setActive(true)
                gate.setActive(true)
            }
            // A relaunch builds a new gate over the same stored memory.
            let relaunched = LuskoShareGate(defaults: defaults, store: store)
            relaunched.setActive(true)
            suite.expect(store.memory == LuskoShareGateMemory(screenshot: true, recorder: false),
                         "\(name): the already-forced false values did not overwrite the memory: got \(String(describing: store.memory))")
            relaunched.setActive(false)
            suite.expect(defaults.object(forKey: screenshotKey) as? Bool == true, "\(name): and the original is what comes back")
        }
    }

    private static func testGateReverts(_ suite: TestSuite) {
        let name = "ShareGateTests.testFlipWhileInstalledIsReverted"
        withDefaults(suite, name) { defaults in
            let store = MemoryStore()
            let gate = LuskoShareGate(defaults: defaults, store: store)
            gate.setActive(true)
            defaults.set(true, forKey: screenshotKey)
            // The notification may be delivered on the next run-loop turn.
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            suite.expect(defaults.bool(forKey: screenshotKey) == false, "\(name): the screenshot switch was turned back off")
            defaults.set(true, forKey: recorderKey)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            suite.expect(defaults.bool(forKey: recorderKey) == false, "\(name): and so was the recorder switch")
            suite.expect(store.memory == LuskoShareGateMemory(screenshot: true, recorder: true),
                         "\(name): the memory still holds the ORIGINAL values, not the re-asserted ones: got \(String(describing: store.memory))")
            gate.setActive(false)
        }
    }

    private static func testGateNeedsMemory(_ suite: TestSuite) {
        let name = "ShareGateTests.testNothingIsSwitchedOffWhenTheMemoryCannotBeSaved"
        withDefaults(suite, name) { defaults in
            defaults.set(true, forKey: screenshotKey)
            defaults.set(true, forKey: recorderKey)
            let store = MemoryStore()
            store.canSave = false
            let gate = LuskoShareGate(defaults: defaults, store: store)
            gate.setActive(true)
            suite.expect(defaults.bool(forKey: screenshotKey) && defaults.bool(forKey: recorderKey),
                         "\(name): the user's values are left alone when they could not be remembered")
            gate.setActive(false)
        }
    }

    private static func testGateReleaseEmpty(_ suite: TestSuite) {
        let name = "ShareGateTests.testReleaseWithNothingRememberedChangesNothing"
        withDefaults(suite, name) { defaults in
            defaults.set(false, forKey: screenshotKey)
            defaults.set(false, forKey: recorderKey)
            let gate = LuskoShareGate(defaults: defaults, store: MemoryStore())
            gate.setActive(false)
            gate.release()
            suite.expect(defaults.object(forKey: screenshotKey) as? Bool == false
                            && defaults.object(forKey: recorderKey) as? Bool == false,
                         "\(name): a user's own off switches are not turned on by an uninstalled feature")
        }
    }

    private static func testGateUnset(_ suite: TestSuite) {
        let name = "ShareGateTests.testUnsetKeysAreRememberedAsUpstreamDefaultOn"
        withDefaults(suite, name) { defaults in
            let store = MemoryStore()
            let gate = LuskoShareGate(defaults: defaults, store: store)
            gate.setActive(true)
            suite.expect(store.memory == LuskoShareGateMemory(screenshot: true, recorder: true),
                         "\(name): upstream registers true for both: got \(String(describing: store.memory))")
            gate.setActive(false)
            suite.expect(defaults.object(forKey: screenshotKey) as? Bool == true
                            && defaults.object(forKey: recorderKey) as? Bool == true,
                         "\(name): and uninstalling restores that")
        }
    }

    private static func testGateStopsObserving(_ suite: TestSuite) {
        let name = "ShareGateTests.testReleaseStopsObserving"
        withDefaults(suite, name) { defaults in
            let store = MemoryStore()
            let gate = LuskoShareGate(defaults: defaults, store: store)
            gate.setActive(true)
            gate.setActive(false)
            defaults.set(true, forKey: screenshotKey)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            suite.expect(defaults.bool(forKey: screenshotKey) == true,
                         "\(name): once uninstalled, the user's switch is theirs again")
        }
    }

    private static func testGateStoreOnDisk(_ suite: TestSuite) {
        let name = "ShareGateTests.testMemorySurvivesInConfigJSONOnDisk"
        guard let folder = scratchDirectory(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("config.json")
        let first = LuskoConfigShareGateStore(store: LuskoConfigStore(fileURL: file, autosaveDelay: 60))
        suite.expect(first.load() == nil, "\(name): nothing remembered at the start")
        suite.expect(first.save(LuskoShareGateMemory(screenshot: true, recorder: false)), "\(name): the write reached disk")
        // A different store object reading the same file, as a relaunch would.
        let second = LuskoConfigShareGateStore(store: LuskoConfigStore(fileURL: file, autosaveDelay: 60))
        suite.expect(second.load() == LuskoShareGateMemory(screenshot: true, recorder: false),
                     "\(name): a relaunch finds the memory: got \(String(describing: second.load()))")
        suite.expect(second.save(nil), "\(name): forgetting reached disk")
        let third = LuskoConfigShareGateStore(store: LuskoConfigStore(fileURL: file, autosaveDelay: 60))
        suite.expect(third.load() == nil, "\(name): and a relaunch finds nothing")
    }

    private static func testHidesDecision(_ suite: TestSuite) {
        let name = "ShareGateTests.testHidingNeedsInstalledAndTheConfigSwitch"
        var on = LuskoCapturePlusConfig()
        on.hideUpstreamShare = true
        var off = LuskoCapturePlusConfig()
        off.hideUpstreamShare = false
        suite.expect(LuskoCapturePlus.hides(installed: true, config: on), "\(name): installed and on hides")
        suite.expect(!LuskoCapturePlus.hides(installed: false, config: on), "\(name): uninstalled never hides")
        suite.expect(!LuskoCapturePlus.hides(installed: true, config: off), "\(name): the owner's off switch shows them again")
    }
}
