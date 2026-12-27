// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window's pure half (docs/lusko/WPN-FILER-REBUILD.md §8, Slice 1): the five pages and their identifiers, the activation hold, the
// window's sizes and the rect arithmetic, the design tokens and the dev-only file hand-over. Run with `./build.sh --test-suite=lusko-filer`.
// Expected values are HARDCODED. The window itself, Dock and Cmd-Tab, and the accessibility tree are proved against the real app by
// Tools/lusko-filer-proof.sh.

import Foundation

enum LuskoFilerTests {
    static let expectedCases = 6
    /// Pinned so a case that quietly stopped asserting shows up as a failure, not as a smaller green number.
    static let expectedChecks = 3003

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerTests"
        let before = suite.checks
        suite.run("\(t).testPages") { pages(suite) }
        suite.run("\(t).testIdentifiers") { identifiers(suite) }
        suite.run("\(t).testActivationHold") { activationHold(suite) }
        suite.run("\(t).testWindowRules") { windowRules(suite) }
        suite.run("\(t).testInboxHeader") { inboxHeader(suite) }
        suite.run("\(t).testDevFiles") { devFiles(suite) }
        let slice2 = LuskoFilerLibraryTests.run(suite)
        suite.expect(slice2 == LuskoFilerLibraryTests.caseNames.count, "\(t): the Library cases ran")
        let slice3 = LuskoFilerReadTests.run(suite)
        suite.expect(slice3 == LuskoFilerReadTests.caseNames.count, "\(t): the reading cases ran")
        let slice4 = LuskoFilerDecideTests.run(suite)
        suite.expect(slice4 == LuskoFilerDecideTests.caseNames.count, "\(t): the Decide cases ran")
        let m1 = LuskoFilerPromptTests.run(suite)
        suite.expect(m1 == LuskoFilerPromptTests.caseNames.count, "\(t): the prompt, migration and recorder cases ran")
        let m2 = LuskoFilerDeepReadTests.run(suite)
        suite.expect(m2 == LuskoFilerDeepReadTests.caseNames.count, "\(t): the deep read cases ran")
        let s5b = LuskoFilerSpeechTests.run(suite)
        suite.expect(s5b == LuskoFilerSpeechTests.caseNames.count, "\(t): the speech and scene frame cases ran")
        let m3 = LuskoFilerOrganizeTests.run(suite)
        suite.expect(m3 == LuskoFilerOrganizeTests.caseNames.count, "\(t): the organize cases ran")
        let m4 = LuskoFilerWorkbenchTests.run(suite)
        suite.expect(m4 == LuskoFilerWorkbenchTests.caseNames.count, "\(t): the Workbench cases ran")
        let m5 = LuskoFilerActionsTests.run(suite)
        suite.expect(m5 == LuskoFilerActionsTests.caseNames.count, "\(t): the rules and actions cases ran")
        let m6 = LuskoFilerTemplatesTests.run(suite)
        suite.expect(m6 == LuskoFilerTemplatesTests.caseNames.count, "\(t): the template cases ran")
        let m8a = LuskoFilerLargeSetTests.run(suite)
        suite.expect(m8a == LuskoFilerLargeSetTests.caseNames.count, "\(t): the large set cases ran")
        let s5 = LuskoFilerMoveTests.run(suite)
        suite.expect(s5 == LuskoFilerMoveTests.caseNames.count, "\(t): the move, undo and grant cases ran")
        let s12 = LuskoFilerCleanupTests.run(suite)
        suite.expect(s12 == LuskoFilerCleanupTests.caseNames.count, "\(t): the Slice 12 cleanup cases ran")
        let smart = LuskoFilerSmartFolderTests.run(suite)
        suite.expect(smart == LuskoFilerSmartFolderTests.caseNames.count, "\(t): the Smart Folder cases ran")
        let s6 = LuskoFilerAutoTests.run(suite)
        suite.expect(s6 == LuskoFilerAutoTests.caseNames.count, "\(t): the Auto cases ran")
        let screens = LuskoFilerScreensTests.run(suite)
        suite.expect(screens == LuskoFilerScreensTests.caseNames.count, "\(t): the screens cases ran")
        let m8b = LuskoFilerArrivalTests.run(suite)
        suite.expect(m8b == LuskoFilerArrivalTests.caseNames.count, "\(t): the arrival cases ran")
        let s9 = LuskoFilerTrashTests.run(suite)
        suite.expect(s9 == LuskoFilerTrashTests.caseNames.count, "\(t): the Trash cases ran")
        let s8 = LuskoFilerRecheckTests.run(suite)
        suite.expect(s8 == LuskoFilerRecheckTests.caseNames.count, "\(t): the re-check, correction and Make This a Rule cases ran")
        let s5a = LuskoFilerNotesTests.run(suite)
        suite.expect(s5a == LuskoFilerNotesTests.caseNames.count, "\(t): the synced note cases ran")
        let direct = LuskoFilerSyncDirectTests.run(suite)
        suite.expect(direct == LuskoFilerSyncDirectTests.caseNames.count, "\(t): the sync server direct upload cases ran")
        FilerFirstRunFinishTests.run(suite)
        let s10 = LuskoFilerFirstRunTests.run(suite)
        suite.expect(s10 == LuskoFilerFirstRunTests.caseNames.count, "\(t): the First Run and Library cases ran")
        if SyncServiceHarness.skipped == 0 {
            suite.expect(suite.checks - before == expectedChecks, "\(t): ran \(suite.checks - before) checks, expected \(expectedChecks)")
        } else {
            // Skipped real-service cases run fewer checks than the pinned total.
            print("  SKIP \(t): check count not compared, \(SyncServiceHarness.skipped) real-service case(s) skipped")
        }
        LuskoFilerOrganizeLiveRun.run(suite)   // only when FILER_ORGANIZE_DIR names a folder: the real organize pass; nothing moves
        return expectedCases
    }

    private static func pages(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testPages"
        suite.expect(FilerPage.sidebarOrder.map(\.rawValue) == ["inbox", "library", "history", "prompt", "rules", "templates", "workbench", "preview", "watched"], "\(name): nine destinations in sidebar order")
        suite.expect(FilerPage.sidebarOrder.count == FilerPage.allCases.count, "\(name): the sidebar order names every page")
        suite.expect(FilerPage.allCases.map(\.title) == ["Inbox", "Library", "History", "Prompt", "Rules", "Templates", "Workbench", "Preview", "Watched folders"], "\(name): titles are the boards'")
        suite.expect(FilerPage.sidebarGroups.map(\.title) == ["Work", "Set up"] && FilerPage.sidebarGroups.flatMap(\.pages) == [.inbox, .library, .history, .prompt, .rules, .templates, .workbench, .preview], "\(name): decision 41's two groups, Watched apart")
        suite.expect(Set(FilerPage.allCases.map(\.symbol)).count == 9, "\(name): every page has its own symbol")
        suite.expect(FilerPage.rules.subtitle == "Filer reads all of these together and uses judgement.", "\(name): Rules subtitle is the board's")
        suite.expect(FilerPage.inbox.emptyTitle == "Inbox is clear" && FilerPage.inbox.emptyDetail == "New files land here once Filer has read them.",
                     "\(name): the Inbox empty state is the board's wording")
        for page in FilerPage.allCases {
            suite.expect(!page.emptyTitle.isEmpty && !page.emptyDetail.isEmpty, "\(name): \(page.rawValue) has an empty state")
        }
        suite.expect(FilerStrings.notReadingYet.contains("not reading") && FilerStrings.notReadingYet.contains("Nothing has moved"),
                     "\(name): the status line says nothing is read or moved")
        suite.expect(FilerStrings.listingLine(autoFolders: 0).hasSuffix("Nothing moves until you say.") && FilerStrings.listingLine(autoFolders: 1).hasSuffix("Auto is on for 1 folder.")
                     && FilerStrings.listingLine(autoFolders: 3).hasSuffix("Auto is on for 3 folders."), "\(name): the status line never says nothing moves while Auto can move files")
        suite.expect(FilerPage.watched.subtitle == "New files wait in Inbox unless a folder has Auto on. Everything here is searchable in Library.", "\(name): Watched says what happens to new files")
    }

    private static func identifiers(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testIdentifiers"
        suite.expect(FilerPage.library.navID == "filer.nav.library" && FilerPage.library.pageID == "filer.page.library", "\(name): nav and page ids")
        suite.expect(FilerPage.watched.emptyID == "filer.empty.watched" && FilerPage.watched.emptyTitleID == "filer.empty.watched.title", "\(name): empty-state ids")
        suite.expect(FilerIdentifiers.expectedWhenOpen == [
            "filer.sidebar", "filer.title", "filer.status", "filer.drop", "filer.settings",
            "filer.nav.inbox", "filer.nav.library", "filer.nav.history", "filer.nav.prompt", "filer.nav.rules", "filer.nav.templates", "filer.nav.workbench", "filer.nav.preview", "filer.nav.watched",
        ], "\(name): what the proof kit expects on screen is a fixed, ordered list (\(FilerIdentifiers.expectedWhenOpen))")
        let all = FilerIdentifiers.expectedWhenOpen + FilerPage.allCases.flatMap { [$0.pageID, $0.emptyID, $0.emptyTitleID] }
        suite.expect(Set(all).count == all.count && all.allSatisfy { $0.hasPrefix("filer.") }, "\(name): every id is unique and in the filer. namespace")
    }

    private static func activationHold(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testActivationHold"
        var hold = FilerWindowHold()
        suite.expect(!hold.holding && !hold.windowClosed(), "\(name): closing what was never opened releases nothing")
        suite.expect(hold.windowOpened(), "\(name): the first open retains")
        suite.expect(!hold.windowOpened() && hold.holding, "\(name): showing an open window again does not retain twice")
        suite.expect(hold.windowClosed(), "\(name): the close releases")
        suite.expect(!hold.windowClosed() && !hold.holding, "\(name): a second close does not release twice")
        suite.expect(hold.windowOpened() && hold.windowClosed(), "\(name): a reopened window holds and releases again")

        // Two windows each hold the one policy: the count lives in WindowActivationRetention, and a Filer close must not drop a Writer hold.
        var retention = WindowActivationRetention()
        var filer = FilerWindowHold()
        suite.expect(retention.retain(), "\(name): the Writer window opening makes the app regular")
        if filer.windowOpened() { _ = retention.retain() }
        if filer.windowClosed() { suite.expect(!retention.release(), "\(name): closing Filer while Strike is open leaves the app regular") }
        suite.expect(retention.release(), "\(name): closing the last window returns the app to accessory")
    }

    private static func windowRules(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testWindowRules"
        typealias R = FilerWindowRules
        suite.expect(R.defaultSize == CGSize(width: 1_180, height: 760), "\(name): 1180 x 760")
        suite.expect(R.minimumSize == CGSize(width: 960, height: 640), "\(name): at least 960 x 640")
        suite.expect(R.frameName == "MixerFilerWindow", "\(name): the frame autosave name is a stored key")
        suite.expect(R.sidebarWidth == 188 && R.sidebarInset == 8, "\(name): sidebar 188 wide, inset 8")

        let screen = CGRect(x: 0, y: 25, width: 1_440, height: 875)
        let ok = CGRect(x: 100, y: 100, width: 1_180, height: 760)
        suite.expect(R.fitted(ok, into: screen) == ok, "\(name): a frame that fits is left alone")
        let tall = CGRect(x: 100, y: 25, width: 1_180, height: 1_300)
        suite.expect(R.fitted(tall, into: screen) == CGRect(x: 100, y: 25, width: 1_180, height: 875), "\(name): a taller frame is cut to the screen")
        let off = CGRect(x: 3_000, y: -500, width: 1_180, height: 760)
        suite.expect(R.fitted(off, into: screen) == CGRect(x: 260, y: 25, width: 1_180, height: 760), "\(name): a frame saved off screen comes back")
        let small = CGRect(x: 0, y: 25, width: 1_024, height: 743)
        suite.expect(R.fitted(CGRect(x: 0, y: 25, width: 1_180, height: 760), into: small) == small, "\(name): a 1024 x 768 display gets a window that fits it")
        suite.expect(R.fitted(CGRect(x: 10, y: 30, width: 500, height: 400), into: screen).size == CGSize(width: 500, height: 400), "\(name): it never grows a window")

        // The minimum binds a program's setFrame too: a window set to 700 x 400 becomes 960 x 640 with its top-left corner where it was.
        suite.expect(R.clamped(CGRect(x: 100, y: 500, width: 700, height: 400)) == CGRect(x: 100, y: 260, width: 960, height: 640), "\(name): too small is grown to the minimum, top-left kept")
        suite.expect(R.clamped(ok) == ok, "\(name): a frame at or above the minimum is left alone")
        suite.expect(R.clamped(CGRect(x: 0, y: 0, width: 960, height: 700)) == CGRect(x: 0, y: 0, width: 960, height: 700), "\(name): exactly the minimum width is allowed")
        suite.expect(R.clamped(CGRect(x: 5, y: 50, width: 2_000, height: 300)) == CGRect(x: 5, y: -290, width: 2_000, height: 640), "\(name): only the short side is grown")
    }

    /// The Inbox's header and its certainty groups' tags (Lusko app windows, docs/design/apps, "Filer"). Four checks, as the palette case
    /// it replaces had, so `expectedChecks` is unchanged.
    private static func inboxHeader(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testInboxHeader"
        typealias L = FilerInboxLook
        suite.expect(L.headline(total: 0) == "Nothing waits for you" && L.headline(total: 1) == "1 file waits for you"
                        && L.headline(total: 12) == "12 files wait for you",
                     "\(name): the headline counts the files (\(L.headline(total: 12)))")
        suite.expect(L.headline(total: 0, waiting: 5, language: .de) == "5 Dateien warten noch"
                        && L.headline(total: 0, waiting: 1, language: .enUS) == "1 file is still waiting"
                        && L.headline(total: 0, waiting: 0, language: .de) == "Nichts wartet auf dich"
                        && L.headline(total: 2, waiting: 5, language: .enUS) == "2 files wait for you",
                     "\(name): unread files waiting are never reported as nothing waiting")
        suite.expect(FilerPage.inbox.emptyTitle(waiting: 5, language: .de) == "Noch nichts freizugeben"
                        && FilerPage.inbox.emptyTitle(waiting: 5, language: .enUS) == "Nothing to approve yet"
                        && FilerPage.inbox.emptyTitle(waiting: 0) == FilerPage.inbox.emptyTitle
                        && FilerPage.history.emptyTitle(waiting: 5) == FilerPage.history.emptyTitle,
                     "\(name): only a waiting Inbox changes its empty heading")
        suite.expect(FilerReadStatus.inboxWaiting(read: .needsProvider(reason: "off", left: 5), organizer: .idle) == 5
                        && FilerReadStatus.inboxWaiting(read: .idle, organizer: .paused(left: 2)) == 2
                        && FilerReadStatus.inboxWaiting(read: .idle, organizer: .idle) == 0,
                     "\(name): the waiting count comes from whichever side has files left")
        suite.expect(L.lede(needLook: 0) == "Nothing moves until you approve." && L.lede(needLook: 1) == "Nothing moves until you approve. 1 needs a look."
                        && L.lede(needLook: 3) == "Nothing moves until you approve. 3 need a look.",
                     "\(name): the promise first, then how many need a look (\(L.lede(needLook: 3)))")
        suite.expect(L.certainty(sectionID: "c-sure") == .sure && L.certainty(sectionID: "c-fair") == .fair
                        && L.certainty(sectionID: "c-unread") == .unread && L.certainty(sectionID: "c-proposed") == .proposed,
                     "\(name): a By-how-sure group names its certainty")
        suite.expect(L.certainty(sectionID: "look") == nil && L.certainty(sectionID: "dest:Documents/Taxes") == nil
                        && L.certainty(sectionID: "c-nonsense") == nil && L.certainty(sectionID: "sure") == nil,
                     "\(name): any other group has none")
    }

    private static func devFiles(_ suite: TestSuite) {
        let name = "LuskoFilerTests.testDevFiles"
        let exists: (String) -> Bool = { ["/tmp/a.txt", "/tmp/b.txt"].contains($0) }
        let args = ["Lusko", "--filer-dev-file", "/tmp/a.txt", "--other", "--filer-dev-file", "/tmp/missing.txt", "--filer-dev-file", "/tmp/a.txt"]
        let env = ["MIXER_FILER_DEV_FILES": "/tmp/b.txt\nrelative.txt\n/tmp/a.txt"]
        suite.expect(FilerDevFiles.paths(arguments: args, environment: env, isDeveloperBuild: true, isRegularFile: exists) == ["/tmp/a.txt", "/tmp/b.txt"],
                     "\(name): existing absolute files, in order, once each")
        suite.expect(FilerDevFiles.paths(arguments: args, environment: env, isDeveloperBuild: false, isRegularFile: exists).isEmpty,
                     "\(name): a release build ignores the hand-over entirely")
        suite.expect(FilerDevFiles.paths(arguments: ["--filer-dev-file"], environment: [:], isDeveloperBuild: true, isRegularFile: exists).isEmpty,
                     "\(name): a flag with no path names nothing")
        suite.expect(FilerDevFiles.isRegularFile("/etc/hosts") && !FilerDevFiles.isRegularFile("/etc") && !FilerDevFiles.isRegularFile("/nonexistent/x"),
                     "\(name): the real check wants a regular file, not a folder or a missing path")
        let folderEnv = ["MIXER_FILER_DEV_FOLDERS": "/tmp/b\nrelative\n/tmp/a"]
        suite.expect(FilerDevFiles.folders(arguments: ["--filer-dev-folder", "/tmp/a", "--filer-dev-folder", "/tmp/missing/x"], environment: folderEnv,
                                           isDeveloperBuild: true, isDirectory: { $0.hasPrefix("/tmp/") && !$0.contains("missing") }) == ["/tmp/a", "/tmp/b"],
                     "\(name): the dev folders are the existing absolute folders, in order, once each")
        suite.expect(FilerDevFiles.folders(arguments: ["--filer-dev-folder", "/tmp/a"], environment: folderEnv, isDeveloperBuild: false, isDirectory: { _ in true }).isEmpty,
                     "\(name): a release build ignores the dev folders")
        let snapshotEnv = ["MIXER_FILER_DEV_SNAPSHOT_DIR": "/tmp/shots"]
        suite.expect(FilerDevSnapshot.directory(environment: snapshotEnv, isDeveloperBuild: true) == "/tmp/shots", "\(name): a developer build writes snapshots where it is told")
        suite.expect(FilerDevSnapshot.directory(environment: snapshotEnv, isDeveloperBuild: false) == nil, "\(name): a release build never writes one")
        suite.expect(FilerDevSnapshot.directory(environment: ["MIXER_FILER_DEV_SNAPSHOT_DIR": "shots"], isDeveloperBuild: true) == nil, "\(name): a relative directory is refused")
        suite.expect(FilerDevSnapshot.fileName(for: .history) == "filer-history.png", "\(name): one file per page")
    }
}
