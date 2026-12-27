// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner, the new finders: project folders, Docker images, old installers and browser data. Everything is a scratch
// folder with an injected home; moves go through the engine's real mover into a scratch Trash, Docker is a stand-in daemon
// (a real one only with LUSKO_DOCKER_LIVE=1, on images made here) and browser profiles are built here. Expected values are
// written out by hand.

import Darwin
import Foundation
import SQLite3

enum LuskoCleanerFindersTests {
    static func run(_ suite: TestSuite) {
        let cases: [(String, @MainActor (TestSuite) -> Void)] = [
            ("projectsNeedTheirProjectFile", projectFiles),
            ("projectsNeverOfferTrackedFiles", tracked),
            ("genericFoldersNeedGitToIgnoreThem", generic),
            ("noAnswerFromGitOffersNothingInAProject", noGit),
            ("repositoriesInsideAreNeverOffered", nestedRepository),
            ("linkedFoldersAreNeverOffered", linkedFolders),
            ("repositorySettingsNeverRun", fsmonitor),
            ("projectsAreRecheckedBeforeTheMove", projectRecheck),
            ("projectSizeSharedFilesAndRecentChange", sizes),
            ("projectsFollowTheRules", projectRules),
            ("aRemovedProjectFolderCanBeUndone", projectUndo),
            ("installerAgeAndOpened", installerAge),
            ("mountedImagesAreNeverOffered", mounted),
            ("unfinishedDownloadsAreNeverOffered", unfinished),
            ("installerMountedSinceTheScanStays", installerRecheck),
            ("installerEngineAsksAgainBeforeMoving", installerEngine),
            ("dockerOnlyUnusedImagesOnALocalSocket", dockerScan),
            ("dockerLooksAgainBeforeRemoving", dockerRecheck),
            ("dockerNeedsAToolAndASocket", dockerUnavailable),
            ("browserHistoryAndTrackersOnly", browsers),
            ("runningBrowsersAreNeverTouched", runningBrowsers),
            ("historyThatCannotBeReadIsSaid", unreadableHistory),
            ("lockedDatabasesAreLeft", lockedDatabase),
            ("unknownLayoutsAndLinksAreNotOffered", unknownLayout),
            ("everyLanguageHasTheFinderWords", words),
        ]
        for (name, body) in cases {
            suite.run("LuskoCleanerFindersTests.\(name)") { MainActor.assumeIsolated { body(suite) } }
        }
        if ProcessInfo.processInfo.environment["LUSKO_DOCKER_LIVE"] == "1" {
            suite.run("LuskoCleanerFindersTests.realDockerImagesGoAndTheVolumeStays") { realDocker(suite) }
        }
        // A home made for this, holding a profile a real browser wrote. Never the account's own.
        if let path = ProcessInfo.processInfo.environment["LUSKO_BROWSER_HOME"], path.contains("/.scratch/") {
            suite.run("LuskoCleanerFindersTests.aRealBrowsersProfileIsCleaned") { realProfile(suite, path) }
        }
    }

    // MARK: - Scratch home

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private struct Home {
        let path: String
        init() {
            let base = NSTemporaryDirectory() + "lusko-finders-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
            path = FilerDiscovery.realPath(base)
        }
        func full(_ relative: String) -> String { path + "/" + relative }
        func exists(_ relative: String) -> Bool { FilerDiscovery.exists(full(relative)) }
        @discardableResult
        func write(_ relative: String, _ text: String = "x") -> String {
            let file = full(relative)
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file, contents: Data(text.utf8))
            return file
        }
        func remove() { try? FileManager.default.removeItem(atPath: path) }

        @discardableResult
        func git(_ folder: String, _ arguments: [String]) -> Bool {
            guard let tool = LuskoCleanerGit().tool else { return false }
            let identity = ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"]
            return LuskoCleanerCommand.run(tool, identity + ["-C", full(folder)] + arguments)?.status == 0
        }

        /// The engine's own mover, moving into this home's Trash.
        func mover(_ rules: LuskoCleanerRules = LuskoCleanerRules()) -> LuskoCleanerRecordingMover {
            let home = path, trash = full(".Trash")
            try? FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
            let record = LuskoCleanupRecord(url: URL(fileURLWithPath: full(".record/\(UUID().uuidString).jsonl")))
            return LuskoCleanerRecordingMover(record: record, rules: { LuskoCleanerRuleSet(rules, home: home) },
                                              words: .enUS, cleanup: .enUS, trashItem: { from in
                let to = trash + "/" + UUID().uuidString
                return rename(from, to) == 0 ? to : nil
            })
        }

        func projects(git: LuskoCleanerGit = LuskoCleanerGit(), now: Date = Date()) -> LuskoCleanerProjects {
            LuskoCleanerProjects(home: path, git: git, now: { now })
        }
    }

    private static func scan(_ source: any LuskoCleanerSource, _ rules: LuskoCleanerRules = LuskoCleanerRules())
        -> (items: [LuskoCleanerItem], phase: LuskoCleanerJobState.Phase) {
        var items: [LuskoCleanerItem] = []
        let phase = source.scan(rules: rules, cancel: LuskoDUCancel()) { items += $0 }
        return (items, phase)
    }

    /// The offered folders, relative to the scratch home.
    private static func offered(_ home: Home, _ source: LuskoCleanerProjects,
                                _ rules: LuskoCleanerRules = LuskoCleanerRules()) -> [String] {
        scan(source, rules).items.map { String($0.path!.dropFirst(home.path.count + 1)) }.sorted()
    }

    // MARK: - Project folders

    @MainActor private static func projectFiles(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("web/package.json"); home.write("web/node_modules/a/index.js"); home.write("web/.next/c"); home.write("web/src/main.js")
        home.write("swift/Package.swift"); home.write("swift/.build/debug/o"); home.write("swift/.build/checkouts/dep/.git/HEAD")
        home.write("rust/Cargo.toml"); home.write("rust/target/debug/o")
        home.write("ios/Podfile"); home.write("ios/Pods/p")
        home.write("py/requirements.txt"); home.write("py/.venv/pyvenv.cfg"); home.write("py/.venv/lib/x")
        // No project file beside them.
        home.write("bare/node_modules/x"); home.write("bare/target/x"); home.write("bare/Pods/x"); home.write("bare/.build/x")
        home.write("venvonly/.venv/pyvenv.cfg"); home.write("notvenv/requirements.txt"); home.write("notvenv/.venv/x")
        // Inside Apple's music library: never looked at, though it would qualify anywhere else.
        home.write("Music/iTunes/package.json"); home.write("Music/iTunes/node_modules/x")
        let found = offered(home, home.projects())
        suite.expect(found == ["ios/Pods", "py/.venv", "rust/target", "swift/.build", "web/.next", "web/node_modules"], "offered: \(found)")
        let items = scan(home.projects()).items
        suite.expect(!items.contains(where: \.ticked) && !items.contains(where: \.permanent), "unticked, and to the Trash")
        let result = home.projects().clean(items, mover: home.mover()) { _ in }
        suite.expect(result.removed == 6 && result.left.isEmpty, "all moved: \(result.left)")
        suite.expect(home.exists("web/src/main.js") && home.exists("web/package.json") && !home.exists("web/node_modules"), "sources stay")
    }

    @MainActor private static func tracked(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/package.json"); home.write("p/node_modules/kept/patch.js"); home.write("q/package.json"); home.write("q/node_modules/y")
        suite.expect(home.git("p", ["init", "-q"]) && home.git("p", ["add", "-f", "node_modules/kept/patch.js"]), "git set up")
        suite.expect(home.git("q", ["init", "-q"]), "git set up")
        let found = offered(home, home.projects())
        suite.expect(found == ["q/node_modules"], "a folder holding a tracked file is left: \(found)")
    }

    @MainActor private static func generic(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/.gitignore", "dist/\n"); home.write("p/dist/out"); home.write("p/build/source.c")
        home.write("plain/build/x"); home.write("plain/dist/x")
        suite.expect(home.git("p", ["init", "-q"]), "git set up")
        let found = offered(home, home.projects())
        suite.expect(found == ["p/dist"], "only what git ignores: \(found)")
    }

    @MainActor private static func noGit(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/package.json"); home.write("p/node_modules/y"); home.write("free/package.json"); home.write("free/node_modules/y")
        suite.expect(home.git("p", ["init", "-q"]), "git set up")
        let missing = offered(home, home.projects(git: LuskoCleanerGit(tool: nil)))
        suite.expect(missing == ["free/node_modules"], "git missing: \(missing)")
        let failing = offered(home, home.projects(git: LuskoCleanerGit(tool: "/usr/bin/false")))
        suite.expect(failing == ["free/node_modules"], "git failing: \(failing)")
    }

    @MainActor private static func nestedRepository(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("a/package.json"); home.write("a/node_modules/linked/.git/HEAD")
        home.write("b/Cargo.toml"); home.write("b/target/.git/HEAD")
        home.write("c/Package.swift"); home.write("c/.build/checkouts/dep/sub/.git/HEAD")
        let found = offered(home, home.projects())
        suite.expect(found.isEmpty, "a repository of its own is never offered: \(found)")
    }

    @MainActor private static func linkedFolders(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("elsewhere/x"); home.write("p/package.json")
        try? FileManager.default.createSymbolicLink(atPath: home.full("p/node_modules"), withDestinationPath: home.full("elsewhere"))
        suite.expect(offered(home, home.projects()).isEmpty, "a linked folder is not offered")
        suite.expect(home.projects().qualifies(.node, path: home.full("p/node_modules"), cancel: LuskoDUCancel()) == nil, "nor at the move")
    }

    @MainActor private static func fsmonitor(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/package.json"); home.write("p/node_modules/y")
        let marker = home.full("ran")
        let script = home.write("hook.sh", "#!/bin/sh\ntouch '\(marker)'\n")
        chmod(script, 0o755)
        suite.expect(home.git("p", ["init", "-q"]) && home.git("p", ["config", "core.fsmonitor", script]), "git set up")
        _ = offered(home, home.projects())
        suite.expect(!FilerDiscovery.exists(marker), "the repository's monitor program was not run")
    }

    @MainActor private static func projectRecheck(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("a/package.json"); home.write("a/node_modules/y")
        home.write("b/package.json"); home.write("b/node_modules/y")
        home.write("c/package.json"); home.write("c/node_modules/y")
        suite.expect(home.git("b", ["init", "-q"]), "git set up")
        let source = home.projects()
        let items = scan(source).items.sorted { $0.id < $1.id }
        // Since the scan: the project file goes, git starts tracking a file, the folder changes.
        try? FileManager.default.removeItem(atPath: home.full("a/package.json"))
        suite.expect(home.git("b", ["add", "-f", "node_modules/y"]), "tracked")
        home.write("c/node_modules/new")
        let result = source.clean(items, mover: home.mover()) { _ in }
        suite.expect(result.removed == 0 && result.left.count == 3, "all three left: \(result)")
        suite.expect(home.exists("a/node_modules/y") && home.exists("b/node_modules/y") && home.exists("c/node_modules/y"), "on disk")
    }

    @MainActor private static func sizes(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/package.json"); home.write("p/node_modules/own", String(repeating: "a", count: 4_000))
        let shared = home.write("store/big", String(repeating: "b", count: 400_000))
        suite.expect(link(shared, home.full("p/node_modules/shared")) == 0, "linked")
        let now = scan(home.projects()).items.first
        suite.expect((now?.bytes ?? 0) > 0 && (now?.bytes ?? 0) < 100_000, "a shared file is not counted: \(now?.bytes ?? -1)")
        suite.expect(now?.marks.contains(.recentlyUsed) == true, "changed today")
        let later = scan(home.projects(now: Date().addingTimeInterval(15 * 86_400))).items.first
        suite.expect(later?.marks.contains(.recentlyUsed) == false, "not changed in 14 days")
    }

    @MainActor private static func projectRules(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("Work/a/package.json"); home.write("Work/a/node_modules/y")
        home.write("Other/b/package.json"); home.write("Other/b/node_modules/y")
        let included = offered(home, home.projects(), LuskoCleanerRules(includeFolders: ["~/Work"], includeTypes: ["iso"]))
        suite.expect(included == ["Work/a/node_modules"], "include is where to look, types do not narrow: \(included)")
        let items = scan(home.projects()).items
        let excluding = LuskoCleanerRules(excludeFolders: ["Work"])
        let result = home.projects().clean(items.filter { $0.id.contains("/Work/") }, mover: home.mover(excluding)) { _ in }
        suite.expect(result.removed == 0 && home.exists("Work/a/node_modules/y"), "an exclude wins at the move")
    }

    /// Through the Cleaner's own history, moving to the account's real Trash a folder made here.
    @MainActor private static func projectUndo(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        home.write("p/package.json"); home.write("p/node_modules/a/index.js", "back again")
        let journal = LuskoCleanerJournal(folder: URL(fileURLWithPath: home.full(".data/undo"), isDirectory: true), legacy: nil)
        let pass = journal.newRecord(job: .projects)
        let path = home.path
        let mover = LuskoCleanerRecordingMover(record: pass.record, rules: { LuskoCleanerRuleSet(LuskoCleanerRules(), home: path) },
                                               words: .enUS, cleanup: .enUS)
        let result = home.projects().clean(scan(home.projects()).items, mover: mover) { _ in }
        suite.expect(result.removed == 1 && !home.exists("p/node_modules"), "moved: \(result.left)")
        let undone = journal.undo(pass.id)
        suite.expect(FileManager.default.contents(atPath: home.full("p/node_modules/a/index.js")) == Data("back again".utf8),
                     "and brought back: \(String(describing: undone))")
    }

    // MARK: - Old installers

    private static func installers(_ home: Home, days: Double = 0, opened: Bool = false,
                                   mounted: @escaping @Sendable () -> Set<String>? = { [] }) -> LuskoCleanerInstallers {
        let later = Date().addingTimeInterval(days * 86_400)
        return LuskoCleanerInstallers(home: home.path, now: { later }, signals: { path in
            var signals = FilerTrashSignalReader.read(path: path)
            signals.spotlightLastUsed = nil
            signals.lastUsedAttribute = opened ? Date() : nil
            return signals
        }, mounted: mounted)
    }

    private static func offers(_ finder: LuskoCleanerInstallers, _ path: String) -> Bool {
        guard let stat = LuskoCleanupStat.read(path) else { return false }
        return finder.item(for: LuskoCleanupFile(path: path, stat: stat)) != nil
    }

    @MainActor private static func installerAge(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        for name in ["a.dmg", "b.PKG", "c.mpkg", "d.xip"] {
            let file = home.write("Downloads/" + name)
            suite.expect(!offers(installers(home, days: 29), file), "\(name): new and never opened")
            suite.expect(offers(installers(home, days: 31), file), "\(name): over 30 days")
            suite.expect(offers(installers(home, opened: true), file), "\(name): opened")
        }
        suite.expect(!offers(installers(home, days: 31), home.write("Downloads/e.zip")), "not an installer")
    }

    @MainActor private static func mounted(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("a.dmg"), other = home.write("b.dmg")
        let key = LuskoCleanupStat.read(file)!.identity.fileKey
        let finder = installers(home, opened: true, mounted: { [key] })
        suite.expect(!offers(finder, file) && offers(finder, other), "the mounted one only is held back")
        suite.expect(!offers(installers(home, opened: true, mounted: { nil }), other), "unsure what is mounted offers none")
        let plist = try! PropertyListSerialization.data(fromPropertyList: ["images": [["image-path": file]]], format: .xml, options: 0)
        suite.expect(LuskoCleanerInstallers.imageKeys(plist: plist) == [key], "hdiutil's list is read")
        suite.expect(LuskoCleanerInstallers.mountedImages() != nil, "and the real one answers")
    }

    @MainActor private static func unfinished(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let beside = home.write("a.dmg")
        home.write("a.dmg.part")
        let inside = home.write("b.dmg.download/b.dmg")
        suite.expect(!offers(installers(home, opened: true), beside), "a part file beside it")
        suite.expect(!offers(installers(home, opened: true), inside), "inside a download folder")
    }

    @MainActor private static func installerRecheck(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let file = home.write("a.dmg")
        let keys = Box<Set<String>>([])
        let finder = installers(home, opened: true, mounted: { keys.value })
        suite.expect(offers(finder, file) && finder.stillOffered(file), "offered")
        keys.value = [LuskoCleanupStat.read(file)!.identity.fileKey]
        suite.expect(!finder.stillOffered(file), "mounted since")
        // And the engine's pass asks it.
        var trash = LuskoCleanupTrash(gate: LuskoCleanupGate(home: home.path, appSupport: home.full("OwnData")),
                                      record: LuskoCleanupRecord(url: URL(fileURLWithPath: home.full(".record/u.jsonl"))))
        trash.allows = { finder.stillOffered($0) }
        let stat = LuskoCleanupStat.read(file)!
        let row = LuskoCleanupRow(path: file, identity: stat.identity, bytes: 1, days: nil, synced: false)
        let result = trash.run([row], emptiesTrash: false,
                               approval: FilerPersonCommands.approval(what: "test")) { _ in }
        suite.expect(result.moved.isEmpty && result.left.count == 1 && home.exists("a.dmg"), "left: \(result)")
    }

    private final class NoJunk: LuskoCleanerOwnItems {
        func scan(_ done: @escaping @MainActor ([LuskoCleanerFound], [CleanerSupport.Category: Int]) -> Void) { done([], [:]) }
        func stop() {}
        func clean(_ items: [LuskoCleanerFound], record: LuskoCleanupRecord,
                   done: @escaping @MainActor (LuskoCleanupCleanerNote, Set<String>) -> Void) {
            done(LuskoCleanupCleanerNote(), [])
        }
    }

    private final class TrashMover: FilerMoving, @unchecked Sendable {
        let folder: String
        init(_ folder: String) {
            self.folder = folder
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome { .refused("not used") }
        func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
            let to = folder + "/" + UUID().uuidString
            guard rename(request.fromPath, to) == 0 else { return .failed("rename") }
            let op = LuskoRuleJournalOp(kind: .trash, from: request.fromPath, to: to, fileKey: LuskoRuleLiveProbe().fileKey(to))
            return .moved(FilerMoved(op: op, createdFolders: [], destination: to, sha: nil))
        }
    }

    @MainActor private static func installerEngine(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        let held = home.write("Downloads/held.dmg", "held"), free = home.write("Downloads/free.dmg", "another one")
        let keys = Box<Set<String>>([])
        var environment = LuskoCleanerEnvironment(junk: NoJunk())
        environment.home = home.path
        environment.appSupport = home.full("OwnData")
        environment.loadRules = { LuskoCleanerRules() }
        environment.journal = LuskoCleanerJournal(folder: URL(fileURLWithPath: home.full(".data/undo"), isDirectory: true), legacy: nil)
        environment.runner = .inline
        environment.mover = TrashMover(home.full(".Trash"))
        environment.finders = [installers(home, opened: true, mounted: { keys.value })]
        let store = LuskoCleanerStore(engine: LuskoCleanerEngine(environment))
        store.scan([.installers])
        let items = store.jobs[.installers]?.items ?? []
        suite.expect(items.map(\.title).sorted() == ["free.dmg", "held.dmg"] && !items.contains(where: \.ticked), "found by the walk: \(items.map(\.title))")
        keys.value = [LuskoCleanupStat.read(held)!.identity.fileKey]
        store.clean(.installers, reviewed: Set(items.map(\.id)))
        suite.expect(FilerDiscovery.exists(held) && !FilerDiscovery.exists(free), "mounted since the scan: it stays")
    }

    // MARK: - Docker

    /// Answers the tool's commands from a list of images and containers, and writes down every command.
    private final class Daemon: @unchecked Sendable {
        var images: [String: [String]] = ["sha256:used": ["run:1"], "sha256:stopped": ["old:1"],
                                          "sha256:free": ["free:1", "free:2"], "sha256:loose": []]
        var containers: [String: String] = ["c1": "sha256:used", "c2": "sha256:stopped"]
        var failing: String?
        var calls: [[String]] = []

        func answer(_ arguments: [String]) -> LuskoCleanerCommandResult? {
            calls.append(arguments)
            func out(_ lines: [String]) -> LuskoCleanerCommandResult { .init(status: 0, output: Data(lines.joined(separator: "\n").utf8)) }
            let words = Array(arguments.dropFirst(2))
            if let failing, words.first == failing { return .init(status: 1, output: Data()) }
            switch words.prefix(2).joined(separator: " ") {
            case "version --format": return out(["1"])
            case "ps --all": return out(containers.keys.sorted())
            case "container inspect": return out(words.dropFirst(4).compactMap { containers[$0] })
            case "image ls": return out(images.keys.sorted())
            case "image inspect":
                let rows = words.dropFirst(4).compactMap { id -> String? in
                    guard let tags = images[id] else { return nil }
                    let list = tags.map { "\"\($0)\"" }.joined(separator: ",")
                    return "{\"Id\":\"\(id)\",\"RepoTags\":[\(list)],\"RepoDigests\":[],\"Created\":\"2026-01-02T03:04:05.123Z\"}"
                }
                return rows.count == words.count - 4 ? out(rows) : .init(status: 1, output: Data())
            case "system df": return out([#"{"Images":[{"ID":"sha256:free","UniqueSize":"12.5MB"}]}"#])
            case "image rm":
                let name = words.last!
                for (id, tags) in images where id == name || tags.contains(name) {
                    let left = tags.filter { $0 != name }
                    images[id] = id == name || left.isEmpty ? nil : left
                }
                return out([])
            default: return .init(status: 1, output: Data())
            }
        }

        var removals: [[String]] { calls.filter { $0.contains("rm") } }
    }

    private static func source(_ daemon: Daemon) -> LuskoCleanerDocker {
        LuskoCleanerDocker(docker: { daemon.answer($0) }, sockets: { ["/scratch/docker.sock"] })
    }

    @MainActor private static func dockerScan(_ suite: TestSuite) {
        let daemon = Daemon()
        let docker = source(daemon)
        let items = scan(docker).items
        suite.expect(items.map(\.id).sorted() == ["docker:sha256:free", "docker:sha256:loose"],
                     "running and stopped containers hold their images: \(items.map(\.id))")
        let free = items.first { $0.id == "docker:sha256:free" }
        suite.expect(free?.bytes == 12_500_000 && free?.permanent == true && free?.ticked == false
                     && free?.marks.contains(.builtHere) == true, "own size, permanent, unticked: \(String(describing: free))")
        let result = docker.clean(items, mover: Home().mover()) { _ in }
        suite.expect(result.removed == 2 && daemon.images.keys.sorted() == ["sha256:stopped", "sha256:used"], "removed: \(result)")
        suite.expect(daemon.removals.count == 3 && daemon.removals.allSatisfy { $0.contains("--no-prune") }, "one name at a time, parents kept")
        suite.expect(daemon.calls.allSatisfy { Array($0.prefix(2)) == ["-H", "unix:///scratch/docker.sock"] }, "always the named local socket")
        let banned: Set<String> = ["--force", "-f", "prune", "volume", "network", "builder", "context", "start", "stop"]
        suite.expect(daemon.calls.allSatisfy { banned.isDisjoint(with: $0) } && daemon.calls.allSatisfy { !$0.dropFirst(2).starts(with: ["container", "rm"]) },
                     "no force, prune, volume or container change")
        let broken = Daemon()
        broken.failing = "ps"
        let answer = scan(source(broken))
        suite.expect(answer.items.isEmpty && answer.phase != .ready, "containers unknown: nothing offered")
    }

    @MainActor private static func dockerRecheck(_ suite: TestSuite) {
        let daemon = Daemon()
        let docker = source(daemon)
        let items = scan(docker).items.sorted { $0.id < $1.id }
        // Since the review: a container for one image, a new name for the other.
        daemon.containers["c3"] = "sha256:free"
        daemon.images["sha256:loose"] = ["wanted:1"]
        let result = docker.clean(items, mover: Home().mover()) { _ in }
        suite.expect(result.removed == 0 && result.left.map(\.title) == items.map(\.title), "both left: \(result)")
        suite.expect(daemon.removals.isEmpty, "no removal was asked for: \(daemon.removals)")
        let stranger = LuskoCleanerItem(id: "docker:sha256:stopped", job: .docker, section: "", title: "s", detail: "", bytes: 0)
        suite.expect(docker.clean([stranger], mover: Home().mover()) { _ in }.removed == 0 && daemon.removals.isEmpty, "only what was scanned")
    }

    @MainActor private static func dockerUnavailable(_ suite: TestSuite) {
        let none = scan(LuskoCleanerDocker(docker: nil, sockets: { ["/s"] }))
        suite.expect(none.phase == .unavailable(LuskoCleanerJobsStrings.enUS.dockerMissing), "no tool")
        let calls = Box(0)
        let off = scan(LuskoCleanerDocker(docker: { _ in calls.value += 1; return nil }, sockets: { [] }))
        suite.expect(off.phase == .unavailable(LuskoCleanerJobsStrings.enUS.dockerNotRunning) && calls.value == 0,
                     "no socket: the tool is not even run, so nothing is started")
        let home = Home()
        defer { home.remove() }
        let file = home.write("docker.sock")
        suite.expect(LuskoCleanerDocker.localSockets(home: home.path, system: file).isEmpty, "a plain file is not a socket")
    }

    private static func realDocker(_ suite: TestSuite) {
        guard let docker = LuskoCleanerDocker.installed(), let socket = LuskoCleanerDocker.localSockets().first else {
            suite.expect(false, "no local Docker")
            return
        }
        func run(_ arguments: [String]) -> String? {
            guard let result = docker(["-H", "unix://" + socket] + arguments), result.status == 0 else { return nil }
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let home = Home()
        defer { home.remove() }
        let name = "lusko-test-\(UUID().uuidString.prefix(8).lowercased())"
        // Two throwaway images from tiny archives, nothing downloaded; one has a stopped container and a volume.
        var tags: [String] = []
        for kind in ["free", "held"] {
            home.write("\(kind)/marker", name + kind)
            _ = LuskoCleanerCommand.run("/usr/bin/tar", ["-cf", home.full(kind + ".tar"), "-C", home.full(kind), "marker"])
            let tag = "\(name)-\(kind):1"
            suite.expect(run(["import", home.full(kind + ".tar"), tag]) != nil, "imported \(tag)")
            tags.append(tag)
        }
        suite.expect(run(["volume", "create", name]) != nil, "volume")
        suite.expect(run(["create", "--name", name, "-v", name + ":/data", tags[1], "/marker"]) != nil, "stopped container")
        defer {
            _ = run(["rm", name])
            _ = run(["volume", "rm", name])
            for tag in tags { _ = run(["image", "rm", tag]) }
        }
        let source = LuskoCleanerDocker()
        let scanned = scan(source)
        let mine = scanned.items.filter { $0.title.hasPrefix(name) }
        suite.expect(mine.count == 1 && mine.first?.title.hasPrefix(tags[0]) == true, "only the unused one: \(mine.map(\.title))")
        // Only the items made here are ever handed to clean.
        let result = source.clean(mine, mover: home.mover()) { _ in }
        suite.expect(result.removed == 1 && run(["image", "inspect", "--format", "{{.Id}}", tags[0]]) == nil, "gone: \(result.left)")
        suite.expect(run(["image", "inspect", "--format", "{{.Id}}", tags[1]]) != nil, "the used image stays")
        suite.expect(run(["volume", "inspect", "--format", "{{.Name}}", name]) == name, "the volume survives")
        suite.expect(run(["container", "inspect", "--format", "{{.Name}}", name]) == "/" + name, "the container survives")
    }

    // MARK: - Browser data

    private static func sql(_ path: String, _ statements: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        sqlite3_open(path, &handle)
        sqlite3_exec(handle, statements, nil, nil, nil)
        sqlite3_close(handle)
    }

    private static func count(_ path: String, _ query: String) -> Int {
        var handle: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(handle) }
        guard sqlite3_open(path, &handle) == SQLITE_OK, sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int(statement, 0))
    }

    private static let chrome = "Library/Application Support/Google/Chrome/Default/"
    private static let firefox = "Library/Application Support/Firefox/Profiles/abc.default/"
    private static let safari = "Library/Safari/"
    /// Never to change, byte for byte.
    private static let untouched = [chrome + "Bookmarks", chrome + "Login Data", chrome + "Web Data", chrome + "Current Tabs",
                                    chrome + "Sessions/Tabs_1", chrome + "Extensions/e/manifest.json", firefox + "logins.json",
                                    firefox + "formhistory.sqlite", firefox + "sessionstore.jsonlz4", safari + "Bookmarks.plist",
                                    "Library/Cookies/Cookies.binarycookies"]

    private static func profiles(_ home: Home) {
        for file in untouched { home.write(file, "keep " + file) }
        sql(home.full(chrome + "History"), "CREATE TABLE urls(id INTEGER, url TEXT); CREATE TABLE visits(id INTEGER, url INTEGER); INSERT INTO visits VALUES(1,1);")
        home.write(chrome + "History-journal", "")
        home.write(chrome + "Visited Links")
        sql(home.full(chrome + "Network/Cookies"), """
            CREATE TABLE cookies(host_key TEXT, name TEXT);
            INSERT INTO cookies VALUES('.doubleclick.net','a'),('stats.g.doubleclick.net','b'),('.github.com','session'),('notdoubleclick.net','c');
            """)
        sql(home.full(firefox + "places.sqlite"), """
            CREATE TABLE moz_places(id INTEGER, url TEXT); CREATE TABLE moz_historyvisits(id INTEGER, place_id INTEGER);
            CREATE TABLE moz_bookmarks(id INTEGER, fk INTEGER);
            INSERT INTO moz_places VALUES(1,'https://example.com'); INSERT INTO moz_historyvisits VALUES(1,1); INSERT INTO moz_bookmarks VALUES(1,1);
            """)
        sql(home.full(firefox + "cookies.sqlite"), "CREATE TABLE moz_cookies(host TEXT, name TEXT); INSERT INTO moz_cookies VALUES('.adnxs.com','a'),('example.com','b');")
        sql(home.full(safari + "History.db"), "CREATE TABLE history_items(id INTEGER, url TEXT); CREATE TABLE history_visits(id INTEGER, history_item INTEGER); INSERT INTO history_visits VALUES(1,1);")
    }

    private static func browser(_ home: Home, running: @escaping @Sendable (String) -> Bool = { _ in false }) -> LuskoCleanerBrowsers {
        LuskoCleanerBrowsers(home: home.path, running: running)
    }

    private static func contents(_ home: Home, _ files: [String]) -> [Data?] {
        files.map { FileManager.default.contents(atPath: home.full($0)) }
    }

    @MainActor private static func browsers(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        profiles(home)
        let before = contents(home, untouched)
        let items = scan(browser(home)).items
        let ids = items.map(\.id).sorted()
        suite.expect(ids == ["browser:com.apple.Safari//history", "browser:com.google.Chrome/Default/cookies",
                             "browser:com.google.Chrome/Default/history", "browser:org.mozilla.firefox/abc.default/cookies",
                             "browser:org.mozilla.firefox/abc.default/history"], "no Safari cookies: \(ids)")
        suite.expect(items.allSatisfy { $0.permanent && !$0.ticked && $0.canTick } && Set(items.map(\.title)).count == 5, "permanent, unticked, told apart")
        suite.expect(Set(items.map(\.section)) == ["Chrome", "Firefox", "Safari"], "a browser's only profile needs no name: \(items.map(\.section))")
        let result = browser(home).clean(items, mover: home.mover()) { _ in }
        suite.expect(result.removed == 5 && result.left.isEmpty, "cleaned: \(result.left)")
        suite.expect(!home.exists(chrome + "History") && !home.exists(chrome + "Visited Links") && !home.exists(safari + "History.db"), "history files gone")
        let cookies = home.full(chrome + "Network/Cookies")
        suite.expect(count(cookies, "SELECT count(*) FROM cookies") == 2
                     && count(cookies, "SELECT count(*) FROM cookies WHERE host_key IN ('.github.com','notdoubleclick.net')") == 2, "other cookies stay")
        let places = home.full(firefox + "places.sqlite")
        suite.expect(count(places, "SELECT count(*) FROM moz_historyvisits") == 0 && count(places, "SELECT count(*) FROM moz_bookmarks") == 1
                     && count(places, "SELECT count(*) FROM moz_places") == 1, "Firefox: visits only")
        suite.expect(count(home.full(firefox + "cookies.sqlite"), "SELECT count(*) FROM moz_cookies WHERE host = 'example.com'") == 1, "Firefox cookie stays")
        suite.expect(contents(home, untouched) == before, "passwords, bookmarks, autofill, tabs, extensions untouched")
        let forged = LuskoCleanerItem(id: "browser:com.google.Chrome/../history", job: .browsers, section: "", title: "f", detail: "",
                                      path: home.full(chrome + "Login Data"), bytes: 0, permanent: true)
        suite.expect(browser(home).clean([forged], mover: home.mover()) { _ in }.removed == 0 && contents(home, untouched) == before, "no path from an item")
    }

    /// As without Full Disk Access: the file is there to see and will not open.
    @MainActor private static func unreadableHistory(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        sql(home.full(safari + "History.db"), "CREATE TABLE history_items(id INTEGER, url TEXT); CREATE TABLE history_visits(id INTEGER, history_item INTEGER); INSERT INTO history_visits VALUES(1,1);")
        for path in [home.full(safari + "History.db"), home.full("Library/Safari")] {
            chmod(path, 0o000)
            defer { chmod(path, 0o700) }
            let alone = scan(browser(home))
            suite.expect(alone.phase == .needsAccess && alone.items.isEmpty, "alone, it asks for access: \(alone.phase)")
        }
        sql(home.full(chrome + "History"), "CREATE TABLE urls(id INTEGER, url TEXT); CREATE TABLE visits(id INTEGER, url INTEGER); INSERT INTO visits VALUES(1,1);")
        chmod(home.full(safari + "History.db"), 0o000)
        defer { chmod(home.full(safari + "History.db"), 0o700) }
        let beside = scan(browser(home))
        let locked = beside.items.filter { $0.section == "Safari" }
        suite.expect(beside.phase == .ready && locked.count == 1 && locked.first?.canTick == false
                     && locked.first?.detail.contains("Full Disk Access") == true,
                     "beside another browser, Safari is named as unread: \(beside.items.map(\.detail))")
    }

    @MainActor private static func runningBrowsers(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        profiles(home)
        let items = scan(browser(home)).items
        let files = [chrome + "History", chrome + "Network/Cookies", firefox + "places.sqlite", safari + "History.db"]
        let before = contents(home, files)
        let open = browser(home, running: { _ in true })
        suite.expect(scan(open).items.allSatisfy { !$0.canTick && !$0.detail.isEmpty }, "cannot be ticked while open")
        suite.expect(open.clean(items, mover: home.mover()) { _ in }.removed == 0 && contents(home, files) == before, "left alone")
        // Opened between the review and the write.
        let asked = Box(0)
        let opening = browser(home, running: { _ in asked.value += 1; return asked.value % 2 == 0 })
        suite.expect(opening.clean(items, mover: home.mover()) { _ in }.removed == 0 && contents(home, files) == before, "asked again with the lock")
        // Chromium's own lock, when macOS does not list the app.
        try? FileManager.default.createSymbolicLink(atPath: home.full("Library/Application Support/Google/Chrome/SingletonLock"), withDestinationPath: "host-1")
        let chromeItems = items.filter { $0.id.contains("Chrome") }
        suite.expect(browser(home).clean(chromeItems, mover: home.mover()) { _ in }.removed == 0 && contents(home, files) == before, "profile lock")
    }

    @MainActor private static func lockedDatabase(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        profiles(home)
        let items = scan(browser(home)).items
        var handles: [OpaquePointer?] = []
        for file in [chrome + "History", chrome + "Network/Cookies", firefox + "places.sqlite", safari + "History.db", firefox + "cookies.sqlite"] {
            var handle: OpaquePointer?
            sqlite3_open(home.full(file), &handle)
            sqlite3_exec(handle, "BEGIN IMMEDIATE", nil, nil, nil)
            handles.append(handle)
        }
        defer { handles.forEach { sqlite3_close($0) } }
        let result = browser(home).clean(items, mover: home.mover()) { _ in }
        suite.expect(result.removed == 0 && result.left.count == 5, "all left: \(result)")
        suite.expect(home.exists(chrome + "History") && home.exists(safari + "History.db"), "files stay")
    }

    @MainActor private static func unknownLayout(_ suite: TestSuite) {
        let home = Home()
        defer { home.remove() }
        sql(home.full(chrome + "History"), "CREATE TABLE something(x); INSERT INTO something VALUES(1);")
        sql(home.full(firefox + "places.sqlite"), "CREATE TABLE moz_historyvisits(id INTEGER, place_id INTEGER); INSERT INTO moz_historyvisits VALUES(1,1);")
        sql(home.full("real.db"), "CREATE TABLE history_items(id INTEGER, url TEXT); CREATE TABLE history_visits(id INTEGER, history_item INTEGER); INSERT INTO history_visits VALUES(1,1);")
        try? FileManager.default.createDirectory(atPath: home.full(safari), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(atPath: home.full(safari + "History.db"), withDestinationPath: home.full("real.db"))
        let items = scan(browser(home)).items
        suite.expect(items.isEmpty, "not offered: \(items.map(\.id))")
        let asked = ["browser:com.google.Chrome/Default/history", "browser:org.mozilla.firefox/abc.default/history", "browser:com.apple.Safari//history"]
            .map { LuskoCleanerItem(id: $0, job: .browsers, section: "", title: $0, detail: "", bytes: 0, permanent: true) }
        let result = browser(home).clean(asked, mover: home.mover()) { _ in }
        suite.expect(result.removed == 0 && home.exists(chrome + "History") && home.exists("real.db")
                     && count(home.full(firefox + "places.sqlite"), "SELECT count(*) FROM moz_historyvisits") == 1, "nor written")
    }

    private static func realProfile(_ suite: TestSuite, _ path: String) {
        let source = LuskoCleanerBrowsers(home: path, running: { _ in false })
        let brave = path + "/Library/Application Support/BraveSoftware/Brave-Browser/Default/"
        let cookies = FilerDiscovery.exists(brave + "Network/Cookies") ? brave + "Network/Cookies" : brave + "Cookies"
        let others = count(cookies, "SELECT count(*) FROM cookies WHERE host_key NOT LIKE '%doubleclick.net'")
        let kept = ["Preferences", "Web Data", "Login Data"].map { FileManager.default.contents(atPath: brave + $0) }
        let items = scan(source).items
        suite.expect(items.count == 2 && items.allSatisfy(\.canTick), "history and tracking cookies of the real layout: \(items.map(\.title))")
        let result = source.clean(items, mover: Home().mover()) { _ in }
        suite.expect(result.removed == 2 && !FilerDiscovery.exists(brave + "History"), "cleaned: \(result.left)")
        suite.expect(others > 0 && count(cookies, "SELECT count(*) FROM cookies") == others, "only the tracker's cookie went")
        suite.expect(["Preferences", "Web Data", "Login Data"].map { FileManager.default.contents(atPath: brave + $0) } == kept, "the rest untouched")
    }

    @MainActor private static func words(_ suite: TestSuite) {
        for language in AppLanguage.allCases {
            let words = LuskoCleanerJobsStrings.localized(language)
            let all = Mirror(reflecting: words).children.compactMap { $0.value as? String }
            suite.expect(all.count == 10 && all.allSatisfy { !$0.isEmpty }, "\(language)")
            suite.expect(words.cookiesFormat.contains("%d") && words.quitFirstFormat.contains("%@")
                         && words.needsAccessFormat.contains("%@"), "\(language) formats")
        }
    }
}
