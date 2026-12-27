// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Backup before update and go back (docs/lusko/RECOVERABILITY.md), on temporary folders, fake apps and
// in-memory preferences. Run with `./build.sh --test-suite=lusko-recovery`.

import Foundation

private final class MemoryDefaults: LuskoDefaultsStoring {
    var domains: [String: [String: Any]] = [:]
    func persistentDomain(forName domainName: String) -> [String: Any]? { domains[domainName] }
    func setPersistentDomain(_ domain: [String: Any], forName domainName: String) { domains[domainName] = domain }
}

/// A throwaway ~/Library and Applications folder.
private struct World {
    let root: URL
    let paths: LuskoRecoveryPaths
    let defaults = MemoryDefaults()
    let installed: URL
    let newApp: URL
    static let id = "cloud.noet.lusko.tests"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-recovery-" + UUID().uuidString, isDirectory: true)
        paths = LuskoRecoveryPaths(bundleID: Self.id, library: root.appendingPathComponent("Library", isDirectory: true))
        installed = root.appendingPathComponent("Applications/Lusko.app", isDirectory: true)
        newApp = root.appendingPathComponent("Downloads/Lusko.app", isDirectory: true)
        try Self.makeApp(installed, build: 100)
        try Self.makeApp(newApp, build: 200)
        for (path, text) in Self.files { try write(path, text) }
        defaults.domains[Self.id] = ["mixer.zz.setting": "old", DefaultsKey.sleepDisabledFlag: false]
    }

    /// Every kind of store, under Application Support.
    static let files: [String: String] = [
        "\(id)/config.json": "{\"schemaVersion\":1}",
        "\(id)/filer/filer.sqlite": "filer v1",
        "\(id)/filer/filer.sqlite-wal": "wal v1",
        "\(id)/clipboard-organizer/clips.sqlite": "clips v1",
        "\(id)/ClipboardHistory.json": "history v1",
        "\(id)/ClipboardImages/a.png": "image v1",
        "\(id)/Scratchpad.json": "note v1",
        "\(id)/jotcalc/sheets.json": "sheet v1",
        "\(id)/OTP/order.json": "order v1",
        "\(id)/writer/dictionary.json": "words v1",
        "\(id)/writer/models/big.gguf": "model v1",
        "\(id)/cloud/rclone.conf": "drive v1",
        "Lusko/Meetings/m1/meeting.json": "meeting v1",
        "Lusko/Meetings/m1/audio.m4a": "audio",
        "Lusko/Measure/last-session.json": "measure v1",
    ]

    static func makeApp(_ url: URL, build: Int, team: String = LuskoUpdateSupport.Config.defaultTeamID) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": LuskoUpdateSupport.expectedBundleID, "CFBundleVersion": "\(build)",
                                   "CFBundleExecutable": "Lusko", "CFBundleShortVersionString": "3.\(build)"]
        try (info as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: contents.appendingPathComponent("MacOS/Lusko"))
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try Data(team.utf8).write(to: contents.appendingPathComponent("Resources/team"))
    }

    static func build(_ app: URL) -> Int? {
        LuskoUpdateSupport.runningBuildNumber(
            infoDictionary: NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any])
    }

    func url(_ path: String) -> URL { paths.appSupport.appendingPathComponent(path) }

    func write(_ path: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(path))
    }

    func read(_ path: String) -> String? { (try? Data(contentsOf: url(path))).map { String(decoding: $0, as: UTF8.self) } }

    /// The data a user sees: everything under Application Support but the backups.
    func data() -> [String: String] {
        var found: [String: String] = [:]
        try? LuskoRecovery.walk(paths.appSupport) { relative, url, type in
            if relative == "Lusko Backups" { return false }
            if type == .typeRegular { found[relative] = String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self) }
            return true
        }
        return found
    }

    var preferences: NSDictionary { (defaults.domains[Self.id] ?? [:]) as NSDictionary }

    func environment() -> LuskoSwapHelper.Environment {
        let trash = root.appendingPathComponent("Trash", isDirectory: true)
        var environment = LuskoSwapHelper.Environment(paths: paths, defaults: defaults, verify: { app in
            let team = (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/team"), encoding: .utf8)) ?? ""
            guard team == LuskoUpdateSupport.Config.defaultTeamID else { throw LuskoRecovery.Failure(message: "wrong team") }
        })
        environment.trash = { url in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent + "-" + UUID().uuidString))
        }
        environment.log = { _ in }
        return environment
    }

    func update(_ environment: LuskoSwapHelper.Environment? = nil) throws {
        try LuskoSwapHelper.update(installed: installed, newApp: newApp, version: "3.100", build: 100,
                                   environment: environment ?? self.environment())
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private struct Injected: Error {}

enum LuskoRecoveryTests {
    static func run(_ suite: TestSuite) {
        check(suite, "Recovery.testUpdateBacksUpAndExchanges") { try updates(suite, $0) }
        check(suite, "Recovery.testFailedBackupStopsTheUpdate") { try failedBackup(suite, $0) }
        check(suite, "Recovery.testEveryFailedUpdateStepChangesNothing") { try failedUpdateSteps(suite, $0) }
        check(suite, "Recovery.testSecretsStayOutOfTheBackup") { try secrets(suite, $0) }
        check(suite, "Recovery.testSixBackupsAndOneApp") { try pruning(suite, $0) }
        check(suite, "Recovery.testClearReachesTheBackups") { try clearing(suite, $0) }
        check(suite, "Recovery.testSpaceAndLock") { try spaceAndLock(suite, $0) }
        check(suite, "Recovery.testUpdateFromRejects") { try updateFrom(suite, $0) }
        check(suite, "Recovery.testGoBackRestoresEverything") { try roundTrip(suite, $0) }
        check(suite, "Recovery.testEveryFailedGoBackStepChangesNothing") { try failedGoBackSteps(suite, $0) }
        check(suite, "Recovery.testPowerLossLeavesAnAppAndItsData") { try powerLoss(suite, $0) }
        check(suite, "Recovery.testDamagedSavedAppIsRefused") { try damagedApp(suite, $0) }
        check(suite, "Recovery.testLeftInPlaceFilesSurvive") { try leftInPlace(suite, $0) }
        check(suite, "Recovery.testSystemChangeRecordsKeepTodaysValues") { try keptRecords(suite, $0) }
        check(suite, "Recovery.testClearedClipboardKeepsTodays") { try clearedThenBack(suite, $0) }
        check(suite, "Recovery.testADeletedClipLeavesTheBackups") { try deletedClip(suite, $0) }
        check(suite, "Recovery.testOrganizerRemovalsReachTheBackups") { try organizerRemovals(suite, $0) }
        check(suite, "Recovery.testATrimmedClipStaysWithTheOrganizer") { try trimmedClip(suite, $0) }
        check(suite, "Recovery.testAnUnreadableBackupLosesItsClipboard") { try unreadableClips(suite, $0) }
        check(suite, "Recovery.testGoBackLeavesNoClipboardInTheTrash") { try trashedClipboard(suite, $0) }
        check(suite, "Recovery.testHistoryLedger") { _ in ledger(suite) }
        check(suite, "Recovery.testTheHistoryServiceForgets") { _ in try serviceWiring(suite) }
        check(suite, "Recovery.testAFullDiskIsNamed") { try fullDisk(suite, $0) }
        check(suite, "Recovery.testTheGoBackQuestion") { _ in question(suite) }
        check(suite, "Recovery.testLeftBuild") { try leftBuild(suite, $0) }
        check(suite, "Recovery.testHelperReplacesOnlyItsOwnApp") { try ownApp(suite, $0) }
        check(suite, "Recovery.testStagedAppIsCheckedAgain") { try stagedChecks(suite, $0) }
        check(suite, "Recovery.testEverySignatureCheckRefuses") { try signatureChecks(suite, $0) }
        check(suite, "Recovery.testOnlyADownloadFolderIsDeleted") { try downloadRemoval(suite, $0) }
        check(suite, "Recovery.testWayBackComesFromTheBackupFolder") { try backupRoot(suite, $0) }
        check(suite, "Recovery.testRequestGoesThroughAPipe") { try pipe(suite, $0) }
        check(suite, "Recovery.testHostileSwapRequest") { try hostileRequest(suite, $0) }
    }

    private static func check(_ suite: TestSuite, _ name: String, _ body: (World) throws -> Void) {
        suite.run(name) {
            do {
                let world = try World()
                defer { world.remove() }
                try body(world)
            } catch {
                suite.expect(false, "\(name) threw \(error)")
            }
        }
    }

    private static func updates(_ suite: TestSuite, _ world: World) throws {
        let before = world.data()
        try world.update()
        suite.expect(World.build(world.installed) == 200, "the new app is installed")
        suite.expect(world.data() == before, "an update only reads the data")
        let backup = LuskoRecovery.list(world.paths).first
        suite.expect(backup?.manifest.build == 100 && backup?.manifest.version == "3.100", "the backup names the old build")
        suite.expect(backup.map { World.build($0.app) } == 100, "the backup holds the old app")
        suite.expect(backup.map { FileManager.default.fileExists(atPath: $0.data.appendingPathComponent("filer/filer.sqlite-wal").path) } == true,
                     "SQLite side files are saved")
        suite.expect(!LuskoRecovery.exists(LuskoSwapHelper.stagedApp(beside: world.installed)), "the displaced app is removed")
        let mode = backup.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.url.path)[.posixPermissions] as? Int }
        suite.expect(mode == 0o700, "the backup folder is private")
    }

    private static func failedBackup(_ suite: TestSuite, _ world: World) throws {
        let locked = world.url("\(World.id)/filer/filer.sqlite")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path) }
        var failed = false
        do { try world.update() } catch { failed = true }
        suite.expect(failed, "the update reports the failed backup")
        suite.expect(World.build(world.installed) == 100, "the installed app is unchanged")
        suite.expect(LuskoRecovery.list(world.paths).isEmpty, "no complete backup is listed")
        let left = (try? FileManager.default.contentsOfDirectory(atPath: world.paths.backups.path)) ?? []
        suite.expect(left.isEmpty, "no half backup is left: \(left)")
    }

    private static func failedUpdateSteps(_ suite: TestSuite, _ world: World) throws {
        let data = world.data(), preferences = world.preferences
        for step in LuskoSwapHelper.Step.update {
            var environment = world.environment()
            environment.checkpoint = { if $0 == step { throw Injected() } }
            var failed = false
            do { try world.update(environment) } catch { failed = true }
            suite.expect(failed && World.build(world.installed) == 100, "\(step): the old app stays")
            suite.expect(world.data() == data && world.preferences == preferences, "\(step): data and preferences stay")
            suite.expect(LuskoRecovery.list(world.paths).isEmpty, "\(step): no backup of an update that did not happen")
            suite.expect(!LuskoRecovery.exists(LuskoSwapHelper.stagedApp(beside: world.installed)), "\(step): nothing staged is left")
        }
        try World.makeApp(world.newApp, build: 200, team: "SOMEONEELS")
        var refused = false
        do { try world.update() } catch { refused = true }
        suite.expect(refused && World.build(world.installed) == 100, "a staged app that fails the check is not installed")
    }

    private static func secrets(_ suite: TestSuite, _ world: World) throws {
        let marker = "MARKER-SECRET-7f3a"
        for path in ["cloud/rclone.conf", "cloud/state.json", "MEGA/session", "browser-profiles/p/Cookies",
                     "TemporaryShareLinks/links.json", "ReportOutbox/r.json", "config.json.bak"] {
            try world.write("\(World.id)/\(path)", marker)
        }
        for folder in ["WebKit", "HTTPStorages", "Caches", "Logs"] {
            let url = world.paths.library.appendingPathComponent("\(folder)/\(World.id)/x")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(marker.utf8).write(to: url)
        }
        try world.write("\(World.id)/config.json",
                        "{\"schemaVersion\":1,\"ai\":{\"apiKey\":\"\(marker)\",\"sessionToken\":\"\(marker)\",\"inputTokens\":3}}")
        world.defaults.domains[World.id] = ["mixer.zz.apiKey": marker, DefaultsKey.commandBarQueryHabitKey: marker,
                                            "mixer.zz.setting": "old"]
        try world.update()
        var leaked: [String] = []
        try LuskoRecovery.walk(world.paths.backups) { relative, url, type in
            if type == .typeRegular, let data = try? Data(contentsOf: url), data.range(of: Data(marker.utf8)) != nil {
                leaked.append(relative)
            }
            return true
        }
        suite.expect(leaked.isEmpty, "secrets in the backup: \(leaked)")
        let config = LuskoRecovery.list(world.paths).first.flatMap { try? String(contentsOf: $0.data.appendingPathComponent("config.json"), encoding: .utf8) }
        suite.expect(config?.contains("inputTokens") == true && config?.contains("schemaVersion") == true, "the rest of config.json is kept")
    }

    private static func pruning(_ suite: TestSuite, _ world: World) throws {
        for n in 0..<8 {
            _ = try LuskoRecovery.backUp(paths: world.paths, app: world.installed, version: "1", build: 100 + n,
                                         preferences: [:], now: Date(timeIntervalSince1970: 1_000_000 + Double(n) * 60))
        }
        let partial = world.paths.backups.appendingPathComponent("20990101-000000-build-9.partial", isDirectory: true)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try JSONEncoder().encode(LuskoRecovery.Manifest(version: "9", build: 9, date: Date.distantFuture, stores: [],
                                                        excluded: [], keptLive: [], clipboardCleared: false))
            .write(to: partial.appendingPathComponent("manifest.json"))
        suite.expect(LuskoRecovery.list(world.paths).first?.manifest.build == 107, "a .partial is never listed")
        LuskoRecovery.prune(world.paths)
        let list = LuskoRecovery.list(world.paths)
        suite.expect(list.map(\.manifest.build) == [107, 106, 105, 104, 103, 102], "the newest six are kept: \(list.map(\.manifest.build))")
        suite.expect(list.map(\.hasApp) == [true, false, false, false, false, false], "only the newest keeps an app")
        let clips = list.map { LuskoRecovery.exists($0.data.appendingPathComponent("ClipboardHistory.json")) }
        suite.expect(clips == [true, false, false, false, false, false], "only the newest keeps the clipboard")
        suite.expect(!LuskoRecovery.exists(partial), "a .partial is removed")
    }

    private static func clearing(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        LuskoRecovery.removeClipboard(world.paths)
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        for store in LuskoRecovery.clipboardStores {
            suite.expect(!LuskoRecovery.exists(backup.data.appendingPathComponent(store)), "\(store) is gone from the backup")
        }
        suite.expect(backup.manifest.clipboardCleared, "the manifest says so")
        suite.expect(LuskoRecovery.exists(backup.data.appendingPathComponent("Scratchpad.json")), "nothing else is removed")
    }

    private static func spaceAndLock(_ suite: TestSuite, _ world: World) throws {
        suite.expect(LuskoRecovery.spaceProblem(paths: world.paths, app: world.installed, available: 10) != nil,
                     "a nearly full disk is refused")
        suite.expect(LuskoRecovery.spaceProblem(paths: world.paths, app: world.installed, available: 1 << 30) == nil,
                     "room is room")
        suite.expect(!LuskoSwapHelper.isRunning(world.paths), "no helper yet")
        let held = LuskoSwapHelper.lock(world.paths.lockFile)
        suite.expect(held != nil && LuskoSwapHelper.isRunning(world.paths), "a held lock is seen")
        suite.expect(LuskoSwapHelper.lock(world.paths.lockFile) == nil, "one helper at a time")
        if let held { close(held) }
        suite.expect(!LuskoSwapHelper.isRunning(world.paths), "a released lock is free")
        LuskoSwapHelper.record(.init(operation: .update, ok: false, reason: "why"), paths: world.paths)
        suite.expect(LuskoSwapHelper.takeOutcome(world.paths)?.reason == "why", "the reason reaches the next launch")
        suite.expect(LuskoSwapHelper.takeOutcome(world.paths) == nil, "once")
    }

    private static func updateFrom(_ suite: TestSuite, _ world: World) throws {
        suite.expect(LuskoUpdateSupport.updateFromArguments(["Lusko", "--update-from", "m", "z"]).map { $0.manifest + $0.zip } == "mz",
                     "the two paths are read")
        suite.expect(LuskoUpdateSupport.updateFromArguments(["Lusko", "--update-from", "m"]) == nil, "both are needed")
        let source = world.root.appendingPathComponent("zip", isDirectory: true)
        try World.makeApp(source.appendingPathComponent("Lusko.app"), build: 200)
        let zip = world.root.appendingPathComponent("Lusko.zip")
        func pack() throws -> LuskoUpdateSupport.Feed {
            try? FileManager.default.removeItem(at: zip)
            _ = LuskoSwapHelper.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", source.appendingPathComponent("Lusko.app").path, zip.path])
            let hashed = LuskoSwapHelper.run("/usr/bin/shasum", ["-a", "256", zip.path]).output
            let size = try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int ?? 0
            return LuskoUpdateSupport.Feed(version: "3.200", build: "abc", buildNumber: 200, sha256: String(hashed.prefix(64)),
                                           size: Int64(size), url: URL(fileURLWithPath: "/unused.zip"), released: nil)
        }
        // Real unpacking; the signing tools are stood in for, reading the team from the fake app.
        let tools: LuskoUpdateSupport.ToolRunner = { tool, arguments in
            if tool == "/usr/bin/ditto" { return LuskoSwapHelper.run(tool, arguments) }
            if arguments.first == "-dv" {
                let team = (try? String(contentsOfFile: arguments.last! + "/Contents/Resources/team", encoding: .utf8)) ?? ""
                return (0, "TeamIdentifier=\(team)\n")
            }
            return (0, "")
        }
        let folder = world.root.appendingPathComponent("unpacked", isDirectory: true)
        func accepted(_ feed: LuskoUpdateSupport.Feed) -> Bool {
            if case .success = LuskoUpdateSupport.unpackVerified(zip: zip, feed: feed, into: folder, run: tools) { return true }
            return false
        }
        let good = try pack()
        suite.expect(accepted(good), "a good build is accepted")
        suite.expect(!accepted(LuskoUpdateSupport.Feed(version: good.version, build: good.build, buildNumber: good.buildNumber,
                                                       sha256: String(repeating: "0", count: 64), size: good.size,
                                                       url: good.url, released: nil)), "a bad hash is rejected")
        try World.makeApp(source.appendingPathComponent("Lusko.app"), build: 200, team: "SOMEONEELS")
        suite.expect(!accepted(try pack()), "a wrong team is rejected")
        let manifest = Data("""
            {"version":"3.200","build":"abc","build_number":200,"sha256":"\(good.sha256)","size":\(good.size),\
            "url":"https://github.com/Solar-io/lusko/releases/download/build-200/Lusko.zip"}
            """.utf8)
        func offered(_ running: Int) -> Bool {
            if case .success = LuskoUpdateSupport.localFeed(manifest: manifest, runningBuild: running) { return true }
            return false
        }
        suite.expect(offered(100), "a higher build is offered")
        suite.expect(!offered(200) && !offered(300), "the same or a lower build is rejected")
    }

    // MARK: Go back

    private static func goBack(_ world: World, _ environment: LuskoSwapHelper.Environment? = nil) throws {
        guard let backup = LuskoRecovery.savedApp(world.paths, runningBuild: 200) else {
            throw LuskoRecovery.Failure(message: "no saved app")
        }
        try LuskoSwapHelper.goBack(installed: world.installed, backup: backup, runningBuild: 200,
                                   environment: environment ?? world.environment())
    }

    /// What the newer build does: every store changed, something added, something removed.
    private static func useTheNewBuild(_ world: World) throws {
        for path in World.files.keys where !path.hasSuffix("audio.m4a") { try world.write(path, "newer") }
        try world.write("\(World.id)/Scratchpad-2.json", "added later")
        try world.write("\(World.id)/filer/filer.sqlite-journal", "added later")
        try world.write("Lusko/Meetings/m2/meeting.json", "newer meeting")
        world.defaults.domains[World.id]?["mixer.zz.setting"] = "newer"
        world.defaults.domains[World.id]?["mixer.zz.added"] = true
    }

    private static func webStorage(_ world: World, _ name: String) -> URL {
        world.paths.webKit.appendingPathComponent("WebsiteDataStore/\(name)/LocalStorage/db")
    }

    private static func makeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("web".utf8).write(to: url)
    }

    private static func sqlite(_ url: URL, _ sql: String) -> String {
        LuskoSwapHelper.run("/usr/bin/sqlite3", [url.path, sql]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func roundTrip(_ suite: TestSuite, _ world: World) throws {
        let names = ["\(World.id)/filer/filer.sqlite", "\(World.id)/clipboard-organizer/clips.sqlite"]
        try FileManager.default.removeItem(at: world.url("\(World.id)/filer/filer.sqlite-wal"))
        func makeDatabases(version: Int, row: String) throws {
            for name in names {
                try FileManager.default.removeItem(at: world.url(name))
                _ = sqlite(world.url(name), "PRAGMA user_version = \(version); CREATE TABLE t(x); INSERT INTO t VALUES('\(row)');")
            }
        }
        try makeDatabases(version: 1, row: "old")
        try world.write("\(World.id)/desk-setups.json", "desks v1")
        let jotCalc = webStorage(world, LuskoJotCalcWeb.dataStoreID.uuidString), other = webStorage(world, UUID().uuidString)
        try makeFile(jotCalc)
        try makeFile(other)
        let preferences = world.preferences
        var before = world.data()
        try world.update()
        try useTheNewBuild(world)
        try makeDatabases(version: 9, row: "newer")
        try FileManager.default.removeItem(at: world.url("\(World.id)/desk-setups.json"))
        try goBack(world)
        suite.expect(World.build(world.installed) == 100, "the old app is back")
        for name in names {
            suite.expect(sqlite(world.url(name), "PRAGMA user_version; SELECT x FROM t;") == "1\nold", "\(name) is the old one")
        }
        // Left in place, so as the newer build left them; the newer meeting is not removed.
        for path in ["\(World.id)/writer/models/big.gguf", "\(World.id)/cloud/rclone.conf"] { before[path] = "newer" }
        before["Lusko/Meetings/m2/meeting.json"] = "newer meeting"
        var after = world.data()
        for name in names { before[name] = nil; after[name] = nil }
        let differing = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        suite.expect(differing.isEmpty, "data differs: \(differing)")
        var expected = preferences as? [String: Any] ?? [:]
        expected[LuskoUpdateSupport.leftBuildKey] = 200
        suite.expect(world.preferences.isEqual(to: expected), "preferences: \(world.preferences)")
        suite.expect(!LuskoRecovery.exists(jotCalc), "JotCalc's storage is moved aside, to be rebuilt from the sheets")
        suite.expect(LuskoRecovery.exists(other), "other web storage stays")
        let trashed = try FileManager.default.contentsOfDirectory(atPath: world.root.appendingPathComponent("Trash").path)
        suite.expect(trashed.contains { $0.hasPrefix("Lusko data replaced") } && trashed.contains { $0.hasPrefix("Lusko replaced") },
                     "the newer app and data are in the Trash: \(trashed)")
    }

    private static func failedGoBackSteps(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        try useTheNewBuild(world)
        let storage = webStorage(world, LuskoJotCalcWeb.dataStoreID.uuidString)
        try makeFile(storage)
        let data = world.data(), preferences = world.preferences
        for step in LuskoSwapHelper.Step.goBack {
            var environment = world.environment()
            environment.checkpoint = { if $0 == step { throw Injected() } }
            var failed = false
            do { try goBack(world, environment) } catch is Injected { failed = true }
            suite.expect(failed && World.build(world.installed) == 200, "\(step): the newer app stays")
            suite.expect(world.data() == data, "\(step): data stays")
            suite.expect(world.preferences == preferences, "\(step): preferences stay")
            suite.expect(LuskoRecovery.exists(storage), "\(step): web storage stays")
            suite.expect(!LuskoRecovery.exists(LuskoSwapHelper.stagedApp(beside: world.installed)), "\(step): nothing staged is left")
        }
    }

    private static func powerLoss(_ suite: TestSuite, _ unused: World) throws {
        for step in LuskoSwapHelper.Step.goBack {
            let world = try World()
            defer { world.remove() }
            func stores() -> [String: String] { world.data().filter { $0.key.hasPrefix(World.id + "/") } }
            let old = stores()
            try world.update()
            try useTheNewBuild(world)
            let newer = stores()
            var environment = world.environment()
            environment.checkpoint = { if $0 == step { throw LuskoSwapHelper.Stop() } }
            var stopped = false
            do { try goBack(world, environment) } catch is LuskoSwapHelper.Stop { stopped = true }
            let build = World.build(world.installed), now = stores()
            var back = old
            for path in ["\(World.id)/writer/models/big.gguf", "\(World.id)/cloud/rclone.conf"] { back[path] = "newer" }
            suite.expect(stopped && build != nil, "\(step): there is an app")
            suite.expect(now == newer || now == back, "\(step): the data folder is complete")
            // The older app cannot open newer data, so it must never be left with it.
            suite.expect(build == 200 || now == back, "\(step): the old app has the old data")
        }
    }

    private static func damagedApp(_ suite: TestSuite, _ world: World) throws {
        // Real signatures, ad hoc; only the Team ID, which needs the certificate, is stood in for.
        let team: LuskoUpdateSupport.ToolRunner = { tool, arguments in
            // An ad hoc signature cannot pass Gatekeeper or notarization either.
            if tool == "/usr/sbin/spctl" || arguments.contains("--check-notarization") { return (0, "") }
            guard arguments.first == "-dv" else { return LuskoSwapHelper.run(tool, arguments) }
            return (0, "TeamIdentifier=\(LuskoUpdateSupport.Config.defaultTeamID)\n")
        }
        suite.expect(LuskoSwapHelper.run("/usr/bin/codesign", ["-s", "-", "-f", world.installed.path]).status == 0, "signed")
        try world.update()
        try useTheNewBuild(world)
        let data = world.data(), preferences = world.preferences
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        var environment = world.environment()
        var moved = false
        environment.checkpoint = { if $0 == .data { moved = true } }
        environment.verify = { try LuskoSwapHelper.verifyApp($0, run: team) }
        func refused(_ environment: LuskoSwapHelper.Environment) -> Bool {
            do { try goBack(world, environment) } catch { return true }
            return false
        }
        var wrongTeam = environment
        wrongTeam.verify = { try LuskoSwapHelper.verifyApp($0) }  // ad hoc: "TeamIdentifier=not set"
        suite.expect(refused(wrongTeam), "another team's app is refused")
        let file = backup.app.appendingPathComponent("Contents/Resources/team")
        try Data("tampered".utf8).write(to: file)
        suite.expect(refused(environment), "a tampered app is refused")
        suite.expect(!moved, "before any data moves")
        suite.expect(World.build(world.installed) == 200 && world.data() == data && world.preferences == preferences,
                     "nothing changed")
        try Data(LuskoUpdateSupport.Config.defaultTeamID.utf8).write(to: file)
        suite.expect(!refused(environment), "the untouched app goes back")
    }

    private static func leftInPlace(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        try world.write("\(World.id)/filer/models/newer.bin", "only the newer build knows this stays")
        try world.write("\(World.id)/something-new/file", "a store nobody listed")
        try world.write("\(World.id)/writer/models/second.gguf", "downloaded later")
        var environment = world.environment()
        environment.leftInPlace = LuskoRecovery.excluded + ["filer/models"]
        try goBack(world, environment)
        suite.expect(world.read("\(World.id)/filer/models/newer.bin") != nil, "a path only the running build lists stays")
        suite.expect(world.read("\(World.id)/something-new/file") != nil, "an unlisted file stays")
        suite.expect(world.read("\(World.id)/writer/models/second.gguf") != nil
                        && world.read("\(World.id)/writer/models/big.gguf") != nil, "models stay")
        suite.expect(world.read("\(World.id)/cloud/rclone.conf") == "drive v1", "cloud settings stay")
    }

    private static func keptRecords(_ suite: TestSuite, _ world: World) throws {
        world.defaults.domains[World.id] = [DefaultsKey.sleepDisabledFlag: false, DefaultsKey.micMuteActive: true,
                                            "mixer.zz.apiKey": "a", "mixer.zz.setting": "old"]
        try world.update()
        world.defaults.domains[World.id] = [DefaultsKey.sleepDisabledFlag: true, "mixer.zz.apiKey": "b",
                                            DefaultsKey.commandBarQueryHabitKey: "today", "mixer.zz.setting": "newer"]
        try goBack(world)
        let now = world.defaults.domains[World.id] ?? [:]
        suite.expect(now[DefaultsKey.sleepDisabledFlag] as? Bool == true, "sleep is still to be undone")
        suite.expect(now[DefaultsKey.micMuteActive] == nil, "a change already undone is not brought back")
        suite.expect(now["mixer.zz.apiKey"] as? String == "b"
                        && now[DefaultsKey.commandBarQueryHabitKey] as? String == "today", "left-out keys keep today's value")
        suite.expect(now["mixer.zz.setting"] as? String == "old", "settings go back")
    }

    private static func clearedThenBack(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        try world.write("\(World.id)/ClipboardHistory.json", "pinned only, after a Clear")
        LuskoRecovery.removeClipboard(world.paths)
        try goBack(world)
        suite.expect(world.read("\(World.id)/ClipboardHistory.json") == "pinned only, after a Clear",
                     "after a Clear, going back keeps today's clipboard")
    }

    private static func leftBuild(_ suite: TestSuite, _ world: World) throws {
        suite.expect(!LuskoUpdateSupport.offers(feedBuild: 200, manual: false, leftBuild: 200), "silent on its own")
        suite.expect(LuskoUpdateSupport.offers(feedBuild: 200, manual: true, leftBuild: 200), "shown when asked")
        suite.expect(LuskoUpdateSupport.offers(feedBuild: 201, manual: false, leftBuild: 200), "a higher build is offered")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 200, runningBuild: 100, leftBuild: 200) == .askFirst, "Update asks")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 201, runningBuild: 100, leftBuild: 200) == .installNewer,
                     "a higher build installs")
        try world.update()
        suite.expect(LuskoRecovery.savedApp(world.paths, runningBuild: 200) != nil, "go back is offered after an update")
        suite.expect(LuskoRecovery.savedApp(world.paths, runningBuild: 100) == nil, "not to the build that is running")
    }

    // MARK: A request nobody can trust

    private static func refused(_ body: () throws -> Void) -> Bool {
        do { try body() } catch { return true }
        return false
    }

    private static func ownApp(_ suite: TestSuite, _ world: World) throws {
        let other = world.root.appendingPathComponent("Applications/Other.app", isDirectory: true)
        try World.makeApp(other, build: 100)
        let request = try JSONDecoder().decode(LuskoSwapHelper.Request.self, from: Data("""
            {"operation":"update","pid":1,"installed":"\(other.path)","newApp":"\(world.newApp.path)"}
            """.utf8))
        func perform(_ bundle: URL) throws {
            try LuskoSwapHelper.perform(request, bundle: bundle, downloads: world.root, environment: world.environment())
        }
        let loose = world.root.appendingPathComponent("Applications/loose", isDirectory: true)
        try World.makeApp(loose, build: 100)
        suite.expect(refused { try perform(loose) } && World.build(loose) == 100, "only an .app is replaced")
        try perform(world.installed)
        suite.expect(World.build(world.installed) == 200 && World.build(other) == 100, "only the helper's own app is replaced")
    }

    private static func stagedChecks(_ suite: TestSuite, _ world: World) throws {
        func stays(_ what: String) {
            suite.expect(refused { try world.update() } && World.build(world.installed) == 100, what)
        }
        try World.makeApp(world.newApp, build: 100)
        stays("the same build is not installed")
        try World.makeApp(world.newApp, build: 99)
        stays("an older build is not installed")
        try World.makeApp(world.newApp, build: 200)
        let plist = world.newApp.appendingPathComponent("Contents/Info.plist")
        try (["CFBundleIdentifier": "com.example.other", "CFBundleVersion": "200"] as NSDictionary).write(to: plist)
        stays("another app is not installed")
        let real = world.root.appendingPathComponent("elsewhere.app", isDirectory: true)
        try World.makeApp(real, build: 200)
        try FileManager.default.removeItem(at: world.newApp)
        try FileManager.default.createSymbolicLink(at: world.newApp, withDestinationURL: real)
        stays("a link is not installed")

        try FileManager.default.removeItem(at: world.newApp)
        try World.makeApp(world.newApp, build: 200)
        try world.update()
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        try World.makeApp(backup.app, build: 300)
        suite.expect(refused { try LuskoSwapHelper.goBack(installed: world.installed, backup: backup, runningBuild: 200,
                                                          environment: world.environment()) }
                        && World.build(world.installed) == 200, "going back never installs a newer build")
    }

    private static func signatureChecks(_ suite: TestSuite, _ world: World) throws {
        for failing in ["", "--verify", "-dv", "spctl", "--check-notarization"] {
            let tools: LuskoUpdateSupport.ToolRunner = { tool, arguments in
                let name = tool == "/usr/sbin/spctl" ? "spctl"
                    : arguments.contains("--check-notarization") ? "--check-notarization" : arguments[0]
                if name == failing { return (1, "") }
                return (0, "TeamIdentifier=\(LuskoUpdateSupport.Config.defaultTeamID)\n")
            }
            suite.expect(refused { try LuskoSwapHelper.verifyApp(world.newApp, run: tools) } == !failing.isEmpty,
                         "the helper's check with \(failing.isEmpty ? "nothing" : failing) failing")
        }
    }

    private static func downloadRemoval(_ suite: TestSuite, _ world: World) throws {
        let downloads = world.root.appendingPathComponent("Downloads", isDirectory: true)
        let outside = world.root.appendingPathComponent("Documents/Lusko-1-build-1", isDirectory: true)
        let spent = downloads.appendingPathComponent("Lusko-2-build-2", isDirectory: true)
        let link = downloads.appendingPathComponent("Lusko-3-build-3", isDirectory: true)
        for folder in [outside, spent] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        // "in/.." reads as Downloads itself but leads to Documents.
        let inner = world.root.appendingPathComponent("Documents/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: downloads.appendingPathComponent("in"), withDestinationURL: inner)
        for path in [outside.path, link.path, downloads.path + "/../Documents/Lusko-1-build-1", downloads.path,
                     downloads.path + "/in/../Lusko-1-build-1"] {
            LuskoSwapHelper.removeDownload(path, downloads: downloads)
        }
        suite.expect(LuskoRecovery.exists(outside) && LuskoRecovery.exists(downloads), "nothing but a download folder is deleted")
        LuskoSwapHelper.removeDownload(spent.path, downloads: downloads)
        suite.expect(!LuskoRecovery.exists(spent), "a spent download is deleted")
    }

    private static func backupRoot(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        let outside = world.root.appendingPathComponent("planted", isDirectory: true)
        try FileManager.default.moveItem(at: backup.url, to: outside)
        try FileManager.default.createSymbolicLink(at: backup.url, withDestinationURL: outside)
        let request = LuskoSwapHelper.Request(operation: .goBack, pid: 1)
        suite.expect(refused { try LuskoSwapHelper.perform(request, bundle: world.installed, downloads: world.root,
                                                           environment: world.environment()) }
                        && World.build(world.installed) == 200, "a backup outside the folder is not gone back to")
    }

    private static func pipe(_ suite: TestSuite, _ world: World) throws {
        let script = world.root.appendingPathComponent("helper.sh"), out = world.root.appendingPathComponent("out")
        try Data("#!/bin/sh\n{ echo \"$*\"; cat; } > '\(out.path).new' && mv '\(out.path).new' '\(out.path)'\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        try LuskoSwapHelper.start(.init(operation: .update, pid: 1, newApp: "/private-path"), executable: script)
        var lines: [String] = []
        for _ in 0..<100 where lines.isEmpty {
            usleep(50_000)
            lines = ((try? String(contentsOf: out, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        suite.expect(lines.first == LuskoSwapHelper.flag, "only the flag is an argument: \(lines.first ?? "")")
        suite.expect(lines.last?.contains("private-path") == true, "the request arrives on standard input")
    }

    private static func hostileRequest(_ suite: TestSuite, _ world: World) throws {
        let downloads = world.root.appendingPathComponent("Downloads", isDirectory: true)
        let outside = world.root.appendingPathComponent("Documents/Lusko-1-build-1", isDirectory: true)
        let link = downloads.appendingPathComponent("Lusko-2-build-2", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        func perform(_ newApp: URL, download: URL) throws {
            try LuskoSwapHelper.perform(.init(operation: .update, pid: 1, newApp: newApp.path, download: download.path),
                                        bundle: world.installed, downloads: downloads, environment: world.environment())
        }
        func app(_ name: String, build: Int, team: String = LuskoUpdateSupport.Config.defaultTeamID) throws -> URL {
            let url = world.root.appendingPathComponent("hostile/\(name).app", isDirectory: true)
            try World.makeApp(url, build: build, team: team)
            return url
        }
        let wrongBundle = try app("bundle", build: 200)
        try (["CFBundleIdentifier": "com.example.other", "CFBundleVersion": "200"] as NSDictionary)
            .write(to: wrongBundle.appendingPathComponent("Contents/Info.plist"))
        let data = world.data()
        for newApp in [wrongBundle, try app("team", build: 200, team: "SOMEONEELS"), try app("older", build: 99)] {
            suite.expect(refused { try perform(newApp, download: outside) } && World.build(world.installed) == 100
                            && world.data() == data && LuskoRecovery.exists(outside) && LuskoRecovery.exists(newApp),
                         "\(newApp.lastPathComponent): nothing is replaced or deleted")
        }
        // A request that does install still deletes no folder of its choosing.
        for (build, download) in [(200, outside), (300, link)] {
            try perform(try app("good\(build)", build: build), download: download)
            suite.expect(World.build(world.installed) == build && LuskoRecovery.exists(outside),
                         "\(download.lastPathComponent): the folder outside Downloads stays")
        }
    }

    // MARK: A clip that left history

    /// Real clipboard data in place of the placeholders: a history file with a secret, an image and a clip to keep, and
    /// the Organizer's database holding the same three, saved by an update.
    private struct Clips {
        let secret = ClipboardHistoryEntry(text: "hunter2-SECRET-WORDS")
        let kept = ClipboardHistoryEntry(text: "keep-these-words")
        let picture = ClipboardHistoryEntry(text: "", kind: .image, imageFile: "secret.png")
        let store: LuskoClipStore
        var rows: [UUID: String] = [:]


        init(_ world: World, saveBackup: Bool = true) throws {
            let support = world.paths.support
            for name in LuskoRecovery.clipboardStores { try FileManager.default.removeItem(at: support.appendingPathComponent(name)) }
            let history = try JSONEncoder().encode([secret, kept, picture])
            try history.write(to: support.appendingPathComponent("ClipboardHistory.json"))
            try world.write("\(World.id)/ClipboardImages/secret.png", "pixels")
            world.defaults.domains[World.id]?[DefaultsKey.clipboardHistoryEntries] = history
            store = try LuskoClipStore(directory: support.appendingPathComponent("clipboard-organizer"))
            for entry in [secret, kept] {
                rows[entry.id] = try store.upsert(LuskoClipNewItem(
                    origin: .capture, kind: .text, column: "text", classifierVersion: 1,
                    contentHash: LuskoClipStore.contentHash(text: entry.text), body: entry.text, preview: entry.text,
                    copiedAt: Date(timeIntervalSince1970: entry.id == secret.id ? 1_000 : Date().timeIntervalSince1970),
                    upstreamID: entry.id.uuidString, inUpstream: true)).id
            }
            if saveBackup { try world.update() }
            store.recoveryPaths = world.paths
        }
    }

    /// Every byte under `root`, as text.
    private static func bytes(_ root: URL) -> String {
        var out = ""
        try? LuskoRecovery.walk(root) { _, url, type in
            if type == .typeRegular, let data = try? Data(contentsOf: url) { out += String(decoding: data, as: UTF8.self) }
            return true
        }
        return out
    }

    private static func savedHistory(_ world: World) -> [String] {
        guard let backup = LuskoRecovery.list(world.paths).first,
              let data = try? Data(contentsOf: backup.data.appendingPathComponent("ClipboardHistory.json")),
              let entries = try? JSONDecoder().decode([ClipboardHistoryEntry].self, from: data) else { return [] }
        return entries.map(\.id.uuidString)
    }

    private static func savedRows(_ world: World, _ sql: String) -> String {
        guard let backup = LuskoRecovery.list(world.paths).first else { return "no backup" }
        let database = backup.data.appendingPathComponent("clipboard-organizer/clips.sqlite")
        return LuskoSwapHelper.run("/usr/bin/sqlite3", ["-readonly", database.path, sql]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func deletedClip(_ suite: TestSuite, _ world: World) throws {
        let clips = try Clips(world)
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        suite.expect(bytes(backup.url).contains("SECRET-WORDS"), "the backup starts with the clip")
        LuskoRecovery.forget(.init(historyIDs: [clips.secret.id.uuidString, clips.picture.id.uuidString], rowsByHistoryID: true),
                             paths: world.paths)
        suite.expect(savedHistory(world) == [clips.kept.id.uuidString], "only the other clip is in the saved history")
        suite.expect(!LuskoRecovery.exists(backup.data.appendingPathComponent("ClipboardImages/secret.png")), "its picture goes")
        suite.expect(savedRows(world, "SELECT body FROM items") == "keep-these-words", "the saved database too")
        suite.expect(!bytes(backup.url).contains("SECRET-WORDS"), "and nothing of it can be read, preferences included")
        suite.expect(LuskoRecovery.list(world.paths).first?.manifest.clipboardCleared == false, "the rest is still restored")
        try goBack(world)
        suite.expect(world.read("\(World.id)/ClipboardHistory.json")?.contains(clips.kept.text) == true, "the other clip comes back")
        suite.expect(!bytes(world.paths.support).contains("SECRET-WORDS"), "the deleted one does not")
    }

    private static func organizerRemovals(_ suite: TestSuite, _ world: World) throws {
        let clips = try Clips(world)
        guard let backup = LuskoRecovery.list(world.paths).first, let kept = clips.rows[clips.kept.id] else { return suite.expect(false, "no backup") }
        let organizer = backup.data.appendingPathComponent("clipboard-organizer")
        try Data("hunter2-SECRET-WORDS".utf8).write(to: organizer.appendingPathComponent("clips.pre-v1.sqlite"))
        try Data("hunter2-SECRET-WORDS".utf8).write(to: organizer.appendingPathComponent("collections.json"))
        // Age expiry: only the old clip is past it.
        try clips.store.applyRetention(days: 30)
        suite.expect(savedRows(world, "SELECT body FROM items") == "keep-these-words", "an expired clip leaves the saved database")
        suite.expect(savedHistory(world).contains(clips.secret.id.uuidString) == false, "and the saved history")
        suite.expect(!bytes(backup.url.appendingPathComponent("data")).contains("SECRET-WORDS"), "with every other copy of it")
        // An edit: the old words go.
        try clips.store.replaceBody(upstreamID: clips.kept.id.uuidString, with: LuskoClipNewItem(
            origin: .capture, kind: .text, column: "text", classifierVersion: 1,
            contentHash: LuskoClipStore.contentHash(text: "new-words"), body: "new-words", preview: "new-words", copiedAt: Date()))
        suite.expect(savedRows(world, "SELECT count(*) FROM items") == "0", "an edited clip's old words leave")
    }

    private static func trimmedClip(_ suite: TestSuite, _ world: World) throws {
        let clips = try Clips(world)
        LuskoRecovery.forget(.init(historyIDs: [clips.secret.id.uuidString]), paths: world.paths)
        suite.expect(!savedHistory(world).contains(clips.secret.id.uuidString), "it left the history")
        suite.expect(savedRows(world, "SELECT in_upstream FROM items WHERE upstream_id = '\(clips.secret.id.uuidString)'") == "0",
                     "the Organizer keeps it, and will not read its absence as a delete")
        // A collection keeps a clip the person takes out of History.
        let kept = clips.rows[clips.kept.id] ?? ""
        let collection = try clips.store.createCollection(name: "Snippets")
        try clips.store.addToCollection(itemID: kept, collectionID: collection)
        try clips.store.deleteFromHistory([kept])
        suite.expect(savedRows(world, "SELECT count(*) FROM items WHERE id = '\(kept)'") == "0",
                     "saved before it was filed, it goes: it must not come back to History")
    }

    private static func unreadableClips(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        LuskoRecovery.forget(.init(historyIDs: [UUID().uuidString]), paths: world.paths)
        guard let backup = LuskoRecovery.list(world.paths).first else { return suite.expect(false, "no backup") }
        for store in LuskoRecovery.clipboardStores {
            suite.expect(!LuskoRecovery.exists(backup.data.appendingPathComponent(store)), "\(store) could not be edited, so it goes")
        }
        suite.expect(backup.manifest.clipboardCleared, "and going back keeps today's")
    }

    private static func trashedClipboard(_ suite: TestSuite, _ world: World) throws {
        try world.update()
        try world.write("\(World.id)/ClipboardHistory.json", "copied-after-the-update")
        try goBack(world)
        suite.expect(!bytes(world.root.appendingPathComponent("Trash")).contains("copied-after-the-update"),
                     "the replaced data goes to the Trash without its clipboard")
        suite.expect(bytes(world.root.appendingPathComponent("Trash")).contains("note v1"), "with everything else")
        // A go back that lost power leaves a folder a later delete still has to reach.
        let left = LuskoRecovery.goBackFolder(world.paths)
        try LuskoRecovery.makeFolder(left)
        let entry = ClipboardHistoryEntry(text: "hunter2-SECRET-WORDS")
        try JSONEncoder().encode([entry]).write(to: left.appendingPathComponent("ClipboardHistory.json"))
        LuskoRecovery.forget(.init(historyIDs: [entry.id.uuidString]), paths: world.paths)
        suite.expect(!bytes(left).contains("SECRET-WORDS"), "a left over folder is scrubbed too")
    }

    private static func ledger(_ suite: TestSuite) {
        var one = ClipboardHistoryEntry(text: "one")
        let two = ClipboardHistoryEntry(text: "two")
        var ledger = LuskoClipboardLedger()
        suite.expect(ledger.departed([one, two]).isEmpty, "the first look only remembers")
        suite.expect(ledger.departed([two, one]).isEmpty, "a move removes nothing")
        one.text = "one, edited"
        suite.expect(ledger.departed([two, one]) == [one.id.uuidString], "replaced words have left")
        suite.expect(ledger.departed([one]) == [two.id.uuidString], "so has a removed clip")
        suite.expect(ledger.departed([]) == [one.id.uuidString], "and the last one")
    }

    /// The service is not in the test binary: its two lines are read.
    private static func serviceWiring(_ suite: TestSuite) throws {
        let source = try String(contentsOfFile: "Sources/Vorssaint/Services/Clipboard/ClipboardHistoryService.swift", encoding: .utf8)
        suite.expect(source.contains("self.ledger.departed(decoded)"), "load tells the ledger what the file holds")
        let persist = source.components(separatedBy: "private func persist() {").last ?? ""
        let forget = persist.range(of: "LuskoRecovery.forget(.init(historyIDs: gone")
        let write = persist.range(of: "PrivateFileStore.write(data, to: url)")
        suite.expect(forget != nil && write != nil && forget!.lowerBound < write!.lowerBound,
                     "every save takes what left out of the backups, before the file is written")
    }

    // MARK: A full disk, and the question

    private static func fullDisk(_ suite: TestSuite, _ world: World) throws {
        let zip = world.root.appendingPathComponent("Lusko.zip")
        try Data("zip".utf8).write(to: zip)
        let hash = LuskoSwapHelper.run("/usr/bin/shasum", ["-a", "256", zip.path]).output
        let feed = LuskoUpdateSupport.Feed(version: "3.200", build: "abc", buildNumber: 200, sha256: String(hash.prefix(64)),
                                           size: 3, url: URL(fileURLWithPath: "/unused.zip"), released: nil)
        func reason(free: Int64, ditto output: String) -> String {
            let space = LuskoUpdateSupport.DiskSpace(needed: 900_000_000, available: { free })
            let result = LuskoUpdateSupport.unpackVerified(zip: zip, feed: feed, into: world.root.appendingPathComponent("out"),
                                                           run: { _, _ in (1, output) }, space: space)
            if case .failure(let rejection) = result { return rejection.message }
            return "accepted"
        }
        let short = reason(free: 1_000, ditto: "")
        suite.expect(short.hasPrefix("The disk is full.") && short.contains("900 MB") && !short.contains("zip"),
                     "a short disk is named, with the room needed: \(short)")
        let filled = reason(free: 2_000_000_000, ditto: "ditto: No space left on device")
        suite.expect(filled.hasPrefix("The disk is full.") && filled.contains("900 MB"), "so is one that filled while unpacking")
        suite.expect(reason(free: 2_000_000_000, ditto: "bad zip").contains("zip could not be unpacked"), "a bad zip is still the zip")
        suite.expect(LuskoRecovery.spaceProblem(paths: world.paths, app: world.installed, available: 10)?.hasPrefix("The disk is full.") == true,
                     "the install check says it the same way")
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        suite.expect(LuskoSwapHelper.reason(for: full, operation: .update, bundle: world.installed, paths: world.paths)
            .hasPrefix("The disk is full."), "and so does a backup that ran out")
    }

    private static func question(_ suite: TestSuite) {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func offer(_ reason: LuskoGoBackStrings.Reason, _ language: AppLanguage) -> LuskoGoBackStrings.Offer {
            LuskoGoBackStrings.offer(reason, version: "3.4.1", build: 100, date: date, language: language)
        }
        let failed = offer(.failedStart, .enUS)
        suite.expect(failed.title.contains("start properly") && failed.body.contains("3.4.1 (build 100)")
            && failed.body.contains("will be lost") && failed.decline == "Open Lusko", "a failed start says so")
        suite.expect(offer(.optionKey, .enUS).title == "Go back to Lusko 3.4.1 (build 100)?"
            && offer(.optionKey, .enUS).decline == "Open Lusko", "with Option held the other button opens Lusko")
        suite.expect(offer(.settings, .enUS).decline == "Cancel", "from Settings it cancels")
        for language in AppLanguage.allCases {
            for reason in LuskoGoBackStrings.Reason.allCases {
                let words = offer(reason, language)
                let text = words.title + words.body
                suite.expect(!text.contains("%") && words.body.contains("3.4.1") == (reason == .failedStart)
                    && words.title.contains("3.4.1") == (reason != .failedStart), "\(language) \(reason): filled in")
                suite.expect(words.decline != words.accept && (language == .enUS || words.title != offer(reason, .enUS).title),
                             "\(language) \(reason): its own words")
            }
        }
    }
}
