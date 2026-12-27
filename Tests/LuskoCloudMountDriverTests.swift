// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H3: the NFS driver's decisions and the ORDER of its effects
// (docs/lusko/WPH-CLOUD-MOUNT.md §6.4, §6.5, §8, §11 H3). Called from
// `LuskoCloudMountTests.run`, so `./build.sh --test-suite=lusko-cloud-mount` runs it.
//
// The engine runs here against fakes for its four seams (commands, rc, the mount table,
// the state file). What a fake cannot show is whether the real `mount_nfs`, `umount`,
// rclone and kernel behave that way. That is asserted against the real helper by
// `Tools/lusko-wph-live-check.sh --nfs` (mount, write, unmount, SIGKILL, SIGTERM).
//
// Every expectation is a hardcoded value, never derived from the constant it pins.
// The mutation that turns each test red is recorded in docs/lusko/WPH-CLOUD-MOUNT.md §17.

import Foundation

enum LuskoCloudMountDriverTests {
    static func run(_ suite: TestSuite) {
        suite.run("DriverPolicy.testMountPointPolicy") { testMountPointPolicy(suite) }
        suite.run("DriverPolicy.testCanonicalPaths") { testCanonicalPaths(suite) }
        suite.run("DriverPolicy.testUnmountClassifier") { testUnmountClassifier(suite) }
        suite.run("DriverPolicy.testRecoveryPlanUsesPhase") { testRecoveryPlan(suite) }
        suite.run("DriverPolicy.testStallMeter") { testStallMeter(suite) }
        suite.run("DriverPolicy.testSleepPolicy") { testSleepPolicy(suite) }
        suite.run("DriverPolicy.testSnapshotChip") { testSnapshotChip(suite) }
        suite.run("DriverPolicy.testRecordDecodesWithoutH3Fields") { testRecordCompatibility(suite) }
        suite.run("DriverPolicy.testServeParamsForTheAccount") { testServeParams(suite) }
        suite.run("DriverMount.testRecordIsSavedBeforeMountNFS") { testRecordBeforeMount(suite) }
        suite.run("DriverMount.testMountArgvAndServeParams") { testMountArgvAndParams(suite) }
        suite.run("DriverMount.testMountTableIsTheWitness") { testTableIsTheWitness(suite) }
        suite.run("DriverMount.testRefusedMountPointStartsNothing") { testMountPointRefusals(suite) }
        suite.run("DriverMount.testHelperFailureIsReportedNotThrown") { testHelperFailure(suite) }
        suite.run("DriverUnmount.testOnlyUmountThenServerStop") { testUnmountOrder(suite) }
        suite.run("DriverUnmount.testBusyIsReportedAndForceIsExplicit") { testBusyThenForce(suite) }
        suite.run("DriverUnmount.testServerNeverStoppedUnderLiveMount") { testNoStopUnderLiveMount(suite) }
        suite.run("DriverUnmount.testDirtyCacheKeepsTheServer") { testDirtyKeepsServer(suite) }
        suite.run("DriverUpload.testFailingUploadIsSaidAndRetried") { testFailingUpload(suite) }
        suite.run("DriverUpload.testSilentSFTPServerIsSaid") { testSilentSFTPServer(suite) }
        suite.run("DriverUpload.testServerProbe") { testServerProbe(suite) }
        suite.run("DriverUpload.testFailureReasons") { testUploadFailureReasons(suite) }
        suite.run("DriverRecovery.testStaleMountRevivedOnRecordedPort") { testReviveOnRecordedPort(suite) }
        suite.run("DriverRecovery.testTakenPortForcesUnmount") { testTakenPort(suite) }
        suite.run("DriverRecovery.testRecordsThatAreNotMounted") { testUnmountedRecords(suite) }
        suite.run("DriverRecovery.testUnmountAllRespectsBudget") { testUnmountAll(suite) }
        suite.run("DriverWatchdog.testDrainNeverStopsAServerUnderALiveMount") { testDrainNeverTouchesALiveMount(suite) }
        suite.run("DriverWatchdog.testEjectedVolumeIsNoticed") { testExternalUnmount(suite) }
        suite.run("DriverWatchdog.testServerDeathReconnects") { testServerDeath(suite) }
        suite.run("DriverWatchdog.testWakeSurfacesAnExpiredSignIn") { testWake(suite) }
    }

    // MARK: Fakes

    /// Everything the fakes share, so one test reads as one story.
    final class World {
        var events: [String] = []
        var commands: [[String]] = []
        var table: [String] = []
        var servers: [(id: String, port: Int)] = []
        var serveParams: [[String: LuskoJSONValue]] = []
        var takenPorts: Set<Int> = []
        var nextPort = 40_000
        var queued = 0
        var inProgress = 0
        var outOfSpace = false
        /// `vfs/queue`, and the items `vfs/queue-set-expiry` was called for.
        var queue: [LuskoJSONValue] = []
        var expired: [Int] = []
        /// What `config/get` says of the remote.
        var remote: [String: LuskoJSONValue] = ["type": .string("dropbox")]
        var facts: [String: LuskoMountPointFacts] = [:]
        var rcDown = false
        var helperFailure: LuskoMountFailure?
        var aboutError: Error?
        var clock = Date(timeIntervalSince1970: 1_000_000)
        var created: [String] = []
        enum MountMode { case ok, failExit, exitZeroButNotMounted }
        enum UmountMode { case ok, busy, exitZeroButStillMounted, timeout }
        var mountMode = MountMode.ok
        var umountMode = UmountMode.ok
        var state = LuskoCloudStateFile()
        var stateSaves = 0
    }

    final class FakeRunner: LuskoCommandRunning {
        let world: World
        init(_ world: World) { self.world = world }
        func run(_ argv: [String], deadline: TimeInterval) -> LuskoCommandResult {
            world.commands.append(argv)
            world.events.append("run:" + argv.joined(separator: " "))
            world.clock.addTimeInterval(1)
            switch argv.first {
            case "/sbin/mount_nfs":
                switch world.mountMode {
                case .ok:
                    world.table.append(argv.last ?? "")
                    return .init(exit: 0, timedOut: false, output: "")
                case .failExit:
                    return .init(exit: 1, timedOut: false, output: "mount_nfs: can't mount")
                case .exitZeroButNotMounted:
                    return .init(exit: 0, timedOut: false, output: "")
                }
            case "/sbin/umount":
                switch world.umountMode {
                case .ok:
                    world.table.removeAll { LuskoMountPath.same($0, argv.last ?? "") }
                    return .init(exit: 0, timedOut: false, output: "")
                case .busy:
                    return .init(exit: 1, timedOut: false, output: "umount: Resource busy")
                case .exitZeroButStillMounted:
                    return .init(exit: 0, timedOut: false, output: "")
                case .timeout:
                    return .init(exit: nil, timedOut: true, output: "")
                }
            default:
                return .init(exit: 127, timedOut: false, output: "unexpected command")
            }
        }
    }

    final class FakeStore: LuskoMountStateStoring {
        let world: World
        init(_ world: World) { self.world = world }
        func load() -> LuskoCloudStateFile? { world.state }
        func update(_ change: (inout LuskoCloudStateFile) -> Void) -> Bool {
            let before = world.state.mounts
            change(&world.state)
            world.stateSaves += 1
            for record in world.state.mounts where !before.contains(record) {
                world.events.append("record:\(record.accountID):\((record.phase ?? .mounted).rawValue)")
            }
            for old in before where !world.state.mounts.contains(where: { $0.accountID == old.accountID }) {
                world.events.append("record:\(old.accountID):dropped")
            }
            return true
        }
    }

    final class FakeTransport: LuskoRcTransport {
        let world: World
        init(_ world: World) { self.world = world }
        func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue {
            if world.rcDown { throw LuskoRcHTTP.unreachable }
            switch request.method {
            case .serveStart:
                let addr = request.params["addr"]?.stringValue ?? ""
                let wanted = LuskoMountEngine.port(ofAddress: addr) ?? 0
                let chosen = wanted == 0 ? world.nextPort : wanted
                if wanted == 0 { world.nextPort += 1 }
                if world.servers.contains(where: { $0.port == chosen }) || world.takenPorts.contains(chosen) {
                    throw LuskoRcError(code: .remoteUnavailable, status: 500, loginReason: nil)
                }
                let id = "nfs-\(world.servers.count + 1)-\(chosen)"
                world.servers.append((id, chosen))
                world.serveParams.append(request.params)
                world.events.append("rc:serve/start:\(chosen)")
                return .object(["id": .string(id), "addr": .string("127.0.0.1:\(chosen)")])
            case .serveList:
                return .object(["list": .array(world.servers.map {
                    .object(["id": .string($0.id), "addr": .string("127.0.0.1:\($0.port)")])
                })])
            case .serveStop:
                let id = request.params["id"]?.stringValue ?? ""
                world.servers.removeAll { $0.id == id }
                world.events.append("rc:serve/stop")
                return .object([:])
            case .vfsStats:
                return .object(["diskCache": .object([
                    "uploadsQueued": .int(world.queued),
                    "uploadsInProgress": .int(world.inProgress),
                    "outOfSpace": .bool(world.outOfSpace)])])
            case .configGet:
                return .object(world.remote)
            case .vfsQueue:
                return .object(["queue": .array(world.queue)])
            case .vfsQueueSetExpiry:
                world.expired.append(request.params["id"]?.intValue ?? -1)
                return .object([:])
            case .about:
                if let error = world.aboutError { throw error }
                return .object([:])
            default:
                return .object([:])
            }
        }
    }

    final class FakeEnvironment: LuskoMountEnvironment {
        let world: World
        init(_ world: World) { self.world = world }
        var uid: UInt32 { 501 }
        var gid: UInt32 { 20 }
        func mountTable() -> [String] { world.table }
        func inspect(mountPoint: String) -> LuskoMountPointFacts { world.facts[mountPoint] ?? .absent }
        func createMountPoint(_ path: String) -> Bool { world.created.append(path); return true }
        func ensureDirectory(_ path: String) -> Bool { true }
        func isPortFree(_ port: Int) -> Bool {
            !world.takenPorts.contains(port) && !world.servers.contains { $0.port == port }
        }
        func now() -> Date { world.clock }
        func sleep(_ seconds: TimeInterval) { world.clock.addTimeInterval(seconds) }
    }

    private static let point = "/Users/tester/Cloud/Dropbox"
    /// The first port the fake rc hands out.
    private static let firstServed = 40_000
    private static let recordedServed = 41_000

    private static func makeEngine(_ world: World, options: LuskoMountEngine.Options = .init())
        -> LuskoMountEngine {
        let transport = FakeTransport(world)
        return LuskoMountEngine(
            paths: LuskoCloudPaths.make(variant: .developer, home: "/Users/tester")!,
            store: FakeStore(world), runner: FakeRunner(world), environment: FakeEnvironment(world),
            transport: { _ in
                if let failure = world.helperFailure { return .failure(failure) }
                if world.rcDown { return .failure(.helperUnavailable) }
                return .success(transport)
            },
            options: options)
    }

    private static func request(_ id: String = "dropbox", point: String = point) -> LuskoMountRequest {
        LuskoMountRequest(accountID: id, mountPoint: point)
    }

    /// A mounted account: server up, mount in the table, record saved.
    @discardableResult
    private static func mounted(_ world: World, _ engine: LuskoMountEngine, id: String = "dropbox",
                                point: String = point) -> Bool {
        if engine.mount(request(id, point: point)) == .done { return true }
        return false
    }

    private static func index(of event: String, in world: World) -> Int? {
        world.events.firstIndex { $0.hasPrefix(event) }
    }

    // MARK: Policy

    private static func testMountPointPolicy(_ suite: TestSuite) {
        let name = "DriverPolicy.testMountPointPolicy"
        typealias Facts = LuskoMountPointFacts
        func decide(_ facts: Facts, table: Bool = false, uid: UInt32 = 501) -> LuskoMountPointDecision {
            LuskoMountPointPolicy.decide(facts: facts, inMountTable: table, ourUID: uid)
        }
        let empty = Facts(exists: true, isDirectory: true, isSymlink: false, ownerUID: 501, entries: [])
        suite.expect(decide(.absent) == .create, "\(name): a missing folder is created")
        suite.expect(decide(empty) == .usable, "\(name): an empty folder of ours is usable")
        var finder = empty; finder.entries = [".DS_Store", ".localized"]
        suite.expect(decide(finder) == .usable, "\(name): Finder litter alone is still empty")
        var full = empty; full.entries = ["notes.txt"]
        suite.expect(decide(full) == .refuse(.notEmpty), "\(name): a folder with files is refused")
        var foreign = empty; foreign.ownerUID = 0
        suite.expect(decide(foreign) == .refuse(.notOwned), "\(name): a root-owned folder is refused, never used")
        var link = empty; link.isSymlink = true
        suite.expect(decide(link) == .refuse(.symlink), "\(name): a symlink is refused")
        var file = empty; file.isDirectory = false
        suite.expect(decide(file) == .refuse(.notDirectory), "\(name): a file is refused")
        var unreadable = empty; unreadable.entries = nil
        suite.expect(decide(unreadable) == .refuse(.unreadable), "\(name): an unreadable folder is refused")
        suite.expect(decide(empty, table: true) == .refuse(.inMountTable),
                     "\(name): a point already in the mount table is refused first")
    }

    private static func testCanonicalPaths(_ suite: TestSuite) {
        let name = "DriverPolicy.testCanonicalPaths"
        suite.expect(LuskoMountPath.canonical("/private/tmp/x/") == "/tmp/x",
                     "\(name): /private/tmp: \(LuskoMountPath.canonical("/private/tmp/x/"))")
        suite.expect(LuskoMountPath.canonical("/private/var/folders/a") == "/var/folders/a", "\(name): /private/var")
        suite.expect(LuskoMountPath.canonical("/Users//tester/Cloud/") == "/Users/tester/Cloud", "\(name): slashes")
        suite.expect(LuskoMountPath.canonical("/private/other/x") == "/private/other/x", "\(name): only tmp, var, etc")
        suite.expect(LuskoMountPath.same("/tmp/h3/mnt", "/private/tmp/h3/mnt"), "\(name): same mount, two spellings")
        suite.expect(!LuskoMountPath.same("/tmp/h3/mnt", "/tmp/h3/mnt2"), "\(name): different mounts differ")
        suite.expect(LuskoMountPath.isMounted("/tmp/a", in: ["/", "/private/tmp/a"]), "\(name): the kernel's spelling is found")
        suite.expect(LuskoServerStopPolicy.refuseStop(mountPoint: "/tmp/a", mountTable: ["/private/tmp/a"]),
                     "\(name): the stop rule sees the kernel's spelling too")
    }

    private static func testUnmountClassifier(_ suite: TestSuite) {
        let name = "DriverPolicy.testUnmountClassifier"
        typealias C = LuskoUnmountClassifier
        suite.expect(C.classify(exit: 0, timedOut: false, output: "") == .unmounted, "\(name): exit 0")
        suite.expect(C.classify(exit: 1, timedOut: false, output: "umount(/x): Resource busy -- try 'diskutil unmount'") == .busy,
                     "\(name): busy, whatever the hint says")
        suite.expect(C.classify(exit: 1, timedOut: false, output: "Operation not permitted") == .failed, "\(name): other failure")
        suite.expect(C.classify(exit: nil, timedOut: true, output: "") == .timedOut, "\(name): deadline")
        suite.expect(C.classify(exit: 0, timedOut: true, output: "") == .timedOut,
                     "\(name): a killed command is a timeout even with a stale 0")
        suite.expect(C.classify(exit: nil, timedOut: false, output: "") == .failed, "\(name): not started")
    }

    private static func testRecoveryPlan(_ suite: TestSuite) {
        let name = "DriverPolicy.testRecoveryPlanUsesPhase"
        let record = LuskoCloudMountRecord(accountID: "a", port: 9, serveID: "s", mountPoint: "/m", mountedAt: "t")
        func plan(inTable: Bool, answering: Bool, free: Bool, phase: LuskoMountPhase?, keep: Bool) -> LuskoMountRecoveryAction {
            LuskoMountRecoveryPlan.decide(.init(record: record, mountedInTable: inTable, serverAnswering: answering,
                                                recordedPortFree: free), phase: phase, keepMounted: keep)
        }
        suite.expect(plan(inTable: false, answering: false, free: true, phase: .mounting, keep: false) == .clear,
                     "\(name): a mount that never happened leaves nothing dirty")
        suite.expect(plan(inTable: false, answering: false, free: true, phase: .mounted, keep: false) == .drain,
                     "\(name): a mounted record that is gone (reboot, eject) may hold writes")
        suite.expect(plan(inTable: false, answering: true, free: false, phase: .draining, keep: false) == .drain,
                     "\(name): a draining record keeps draining")
        suite.expect(plan(inTable: false, answering: false, free: true, phase: nil, keep: false) == .drain,
                     "\(name): no phase reads as mounted")
        suite.expect(plan(inTable: true, answering: true, free: false, phase: .mounted, keep: false) == .unmount,
                     "\(name): live server, unmount")
        suite.expect(plan(inTable: true, answering: true, free: false, phase: .mounted, keep: true) == .keep,
                     "\(name): live server, keep")
        suite.expect(plan(inTable: true, answering: false, free: true, phase: .mounted, keep: false) == .reviveThenUnmount(port: 9),
                     "\(name): dead server, free port: revive then unmount")
        suite.expect(plan(inTable: true, answering: false, free: true, phase: .mounted, keep: true) == .reviveKeepMounted(port: 9),
                     "\(name): dead server while the app runs: revive and keep")
        suite.expect(plan(inTable: true, answering: false, free: false, phase: .mounted, keep: true) == .forceUnmount,
                     "\(name): taken port: force, even when the mount was wanted")
    }

    private static func testStallMeter(_ suite: TestSuite) {
        let name = "DriverPolicy.testStallMeter"
        var steady = LuskoStallMeter(interval: 0.02)
        for step in 0..<50 { steady.tick(at: Double(step) * 0.02 + 0.001 * Double(step % 3)) }
        suite.expect(steady.stalls == 0 && steady.maxBlocked < 0.01,
                     "\(name): a steady main thread has no stall: \(steady.maxBlocked)")
        suite.expect(steady.ticks == 50, "\(name): every tick counted")
        var blocked = LuskoStallMeter(interval: 0.02)
        for step in 0..<10 { blocked.tick(at: Double(step) * 0.02) }
        blocked.tick(at: 0.18 + 0.35)      // 0.35 s after the last tick, 0.33 s late
        blocked.tick(at: 0.18 + 0.35 + 0.02)
        suite.expect(blocked.stalls == 1, "\(name): one stall over 100 ms: \(blocked.stalls)")
        suite.expect(abs(blocked.maxBlocked - 0.33) < 0.001,
                     "\(name): lateness is the gap minus the interval: \(blocked.maxBlocked)")
        var edge = LuskoStallMeter(interval: 0.02)
        edge.tick(at: 0); edge.tick(at: 0.02 + 0.09)
        suite.expect(edge.stalls == 0, "\(name): 90 ms late is under the bar")
        edge.tick(at: 0.02 + 0.09 + 0.02 + 0.11)
        suite.expect(edge.stalls == 1, "\(name): 110 ms late is over it")
        suite.expect(LuskoStallMeter.threshold == 0.1, "\(name): the bar is 100 ms")
    }

    private static func testSleepPolicy(_ suite: TestSuite) {
        let name = "DriverPolicy.testSleepPolicy"
        suite.expect(LuskoMountSleepPolicy.unmountsOnSleep == false, "\(name): sleep unmounts nothing (§6.4.6)")
        suite.expect(LuskoMountSleepPolicy.onWake(hasMounts: true) == [.recheckMounts, .recheckSignIn],
                     "\(name): wake rechecks the mounts and the sign-ins")
        suite.expect(LuskoMountSleepPolicy.onWake(hasMounts: false).isEmpty,
                     "\(name): wake with nothing mounted does nothing")
    }

    private static func testSnapshotChip(_ suite: TestSuite) {
        let name = "DriverPolicy.testSnapshotChip"
        func chip(_ status: LuskoMountStatus, pending: Int = 0, login: LuskoCloudLoginReason? = nil,
                  full: Bool = false) -> LuskoCloudChip {
            var snapshot = LuskoMountSnapshot(accountID: "a")
            snapshot.status = status; snapshot.pendingUploads = pending
            snapshot.loginReason = login; snapshot.outOfSpace = full
            return snapshot.chip()
        }
        suite.expect(chip(.unmounted) == .notMounted, "\(name): unmounted")
        suite.expect(chip(.mounted) == .mounted, "\(name): mounted")
        suite.expect(chip(.mounted, pending: 3) == .uploading(3), "\(name): uploading")
        suite.expect(chip(.finishingUploads(2), pending: 2) == .finishingUploads(2), "\(name): finishing")
        suite.expect(chip(.reconnecting) == .offline, "\(name): reconnecting reads as offline")
        suite.expect(chip(.mounted, login: .authExpired) == .signedOut, "\(name): signed out")
        suite.expect(chip(.mounted, full: true) == .storageFull, "\(name): storage full")
        suite.expect(chip(.failed(.busy)) == .notMounted, "\(name): a failure is not a mount")
        var snapshot = LuskoMountSnapshot(accountID: "a"); snapshot.status = .mounted
        suite.expect(snapshot.chip(helperParked: true) == .stopped, "\(name): a parked helper outranks")
        suite.expect(snapshot.chip(offline: true) == .offline, "\(name): the network monitor's offline")
    }

    private static func testRecordCompatibility(_ suite: TestSuite) {
        let name = "DriverPolicy.testRecordDecodesWithoutH3Fields"
        let old = #"{"version":1,"mounts":[{"accountID":"a","port":9,"serveID":"s","mountPoint":"/m","mountedAt":"t"}]}"#
        guard let state = try? JSONDecoder().decode(LuskoCloudStateFile.self, from: Data(old.utf8)) else {
            suite.expect(false, "\(name): an H2-era state.json must still decode"); return
        }
        suite.expect(state.mounts.count == 1 && state.mounts[0].phase == nil && state.mounts[0].fs == nil,
                     "\(name): new fields are optional")
        var record = state.mounts[0]
        record.phase = .draining; record.fs = "mixer-a:"; record.readOnly = true
        record.cacheMode = "full"; record.cacheMaxGB = 5
        let data = try? JSONEncoder().encode(record)
        let back = data.flatMap { try? JSONDecoder().decode(LuskoCloudMountRecord.self, from: $0) }
        suite.expect(back == record, "\(name): the new fields round-trip")
    }

    private static func testServeParams(_ suite: TestSuite) {
        let name = "DriverPolicy.testServeParamsForTheAccount"
        let params = LuskoMountPlan.serveStartParams(accountID: "d", cacheMode: .cacheFiles, readOnly: false,
                                                     nfsHandleDirectory: "/n", fs: "mixer-t:/tmp/b", port: 5_555,
                                                     uid: 501, gid: 20, cacheMaxGB: 7)
        suite.expect(params["addr"] == .string("127.0.0.1:5555"), "\(name): the recorded port is asked for")
        suite.expect(params["fs"] == .string("mixer-t:/tmp/b"), "\(name): fs override")
        suite.expect(params["uid"] == .int(501) && params["gid"] == .int(20) && params["umask"] == .string("077"),
                     "\(name): files are the user's, other users are shut out")
        suite.expect(params["vfs_cache_max_size"] == .string("7G") && params["vfs_cache_max_age"] == .string("24h"),
                     "\(name): cache bounds (§6.6)")
        suite.expect(params["cache_dir"] == nil, "\(name): rc rejects cache_dir, so it is never sent")
        let bare = LuskoMountPlan.serveStartParams(accountID: "d", cacheMode: .stream, readOnly: false,
                                                   nfsHandleDirectory: "/n")
        suite.expect(bare["uid"] == nil && bare["fs"] == .string("mixer-d:") && bare["addr"] == .string("127.0.0.1:0"),
                     "\(name): defaults")
    }

    // MARK: Mount

    private static func testRecordBeforeMount(_ suite: TestSuite) {
        let name = "DriverMount.testRecordIsSavedBeforeMountNFS"
        let world = World()
        let engine = makeEngine(world)
        suite.expect(mounted(world, engine), "\(name): the mount succeeds")
        let serve = index(of: "rc:serve/start", in: world)
        let recordMounting = index(of: "record:dropbox:mounting", in: world)
        let run = index(of: "run:/sbin/mount_nfs", in: world)
        let recordMounted = index(of: "record:dropbox:mounted", in: world)
        suite.expect(serve != nil && recordMounting != nil && run != nil && recordMounted != nil,
                     "\(name): all four steps happened: \(world.events)")
        if let serve, let recordMounting, let run, let recordMounted {
            suite.expect(serve < recordMounting && recordMounting < run && run < recordMounted,
                         "\(name): server, then the record, then mount_nfs, then mounted: \(world.events)")
        }
        suite.expect(engine.snapshot(for: "dropbox").status == .mounted, "\(name): status")
        suite.expect(world.state.mounts.first?.mountPoint == point && world.state.mounts.first?.fs == "mixer-dropbox:",
                     "\(name): the record carries what recovery needs")
    }

    private static func testMountArgvAndParams(_ suite: TestSuite) {
        let name = "DriverMount.testMountArgvAndServeParams"
        let world = World()
        let engine = makeEngine(world)
        var readOnly = request()
        readOnly.readOnly = true
        _ = engine.mount(readOnly)
        let mount = world.commands.first { $0.first == "/sbin/mount_nfs" } ?? []
        let served = firstServed
        suite.expect(mount == ["/sbin/mount_nfs", "-o",
                               "port=\(served),mountport=\(served),tcp,soft,intr,timeo=30,retrans=3,locallocks,rdonly",
                               "localhost:/", point],
                     "\(name): soft, locallocks, the server's port, rdonly when asked: \(mount)")
        let params = world.serveParams.first ?? [:]
        suite.expect(params["type"] == .string("nfs") && params["addr"] == .string("127.0.0.1:0"),
                     "\(name): an nfs server on a kernel-assigned loopback port")
        suite.expect(params["uid"] == .int(501) && params["umask"] == .string("077"), "\(name): user's files, umask 077")
        suite.expect(params["read_only"] == .bool(true), "\(name): the server is read-only too")
        suite.expect(params["nfs_cache_dir"] == .string("/Users/tester/Library/Application Support/cloud.noet.lusko.dev/cloud/nfs-handles/dropbox"),
                     "\(name): the handle cache is per account, in Application Support")
    }

    private static func testTableIsTheWitness(_ suite: TestSuite) {
        let name = "DriverMount.testMountTableIsTheWitness"
        let world = World()
        world.mountMode = .exitZeroButNotMounted
        let engine = makeEngine(world)
        let result = engine.mount(request())
        suite.expect(result == .failed(.mountFailed), "\(name): exit 0 without a mount is a failure: \(result)")
        suite.expect(world.servers.isEmpty, "\(name): the server it started is stopped")
        suite.expect(world.state.mounts.isEmpty, "\(name): and the record is dropped")
        suite.expect(engine.snapshot(for: "dropbox").status == .failed(.mountFailed), "\(name): status says so")

        let world2 = World()
        world2.mountMode = .failExit
        let engine2 = makeEngine(world2)
        suite.expect(engine2.mount(request()) == .failed(.mountFailed), "\(name): a failed command is a failure")
        suite.expect(world2.servers.isEmpty && world2.state.mounts.isEmpty, "\(name): nothing left behind")
    }

    private static func testMountPointRefusals(_ suite: TestSuite) {
        let name = "DriverMount.testRefusedMountPointStartsNothing"
        let cases: [(String, LuskoMountPointFacts, LuskoMountPointIssue)] = [
            ("non-empty", LuskoMountPointFacts(exists: true, isDirectory: true, isSymlink: false, ownerUID: 501, entries: ["a"]), .notEmpty),
            ("root-owned", LuskoMountPointFacts(exists: true, isDirectory: true, isSymlink: false, ownerUID: 0, entries: []), .notOwned),
        ]
        for (label, facts, expected) in cases {
            let world = World()
            world.facts[point] = facts
            let engine = makeEngine(world)
            let result = engine.mount(request())
            suite.expect(result == .failed(.mountPoint(expected)), "\(name): \(label) is refused: \(result)")
            suite.expect(!world.events.contains { $0.hasPrefix("rc:") || $0.hasPrefix("run:") || $0.hasPrefix("record:") },
                         "\(name): \(label): no server, no command, no record: \(world.events)")
        }
        let world = World()
        world.table = [point]
        let engine = makeEngine(world)
        suite.expect(engine.mount(request()) == .failed(.mountPoint(.inMountTable)), "\(name): already in the table")
        let fresh = World()
        let freshEngine = makeEngine(fresh)
        _ = freshEngine.mount(request())
        suite.expect(fresh.created == [point], "\(name): an absent folder is created through the environment: \(fresh.created)")
        // A second mount of an account that is mounted and served is refused, and starts nothing.
        let serversBefore = fresh.servers.count
        suite.expect(freshEngine.mount(request()) == .failed(.alreadyMounted), "\(name): already mounted")
        suite.expect(fresh.servers.count == serversBefore && fresh.commands.filter { $0.first == "/sbin/umount" }.isEmpty,
                     "\(name): and nothing was torn down or started: \(fresh.events)")
    }

    private static func testHelperFailure(_ suite: TestSuite) {
        let name = "DriverMount.testHelperFailureIsReportedNotThrown"
        let world = World()
        world.helperFailure = .helperParked
        let engine = makeEngine(world)
        suite.expect(engine.mount(request()) == .failed(.helperParked), "\(name): parked")
        suite.expect(engine.snapshot(for: "dropbox").status == .failed(.helperParked), "\(name): the status carries it")
        suite.expect(world.commands.isEmpty && world.state.mounts.isEmpty, "\(name): nothing ran, nothing recorded")
        suite.expect(LuskoMountFailure.helperParked.message == LuskoCloudMountStrings.parkedMessage, "\(name): the shared copy")
    }

    // MARK: Unmount

    private static func testUnmountOrder(_ suite: TestSuite) {
        let name = "DriverUnmount.testOnlyUmountThenServerStop"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.events.removeAll()
        let result = engine.unmount(accountID: "dropbox")
        suite.expect(result == .done, "\(name): unmounted")
        let umount = index(of: "run:/sbin/umount", in: world)
        let stop = index(of: "rc:serve/stop", in: world)
        suite.expect(umount != nil && stop != nil && umount! < stop!, "\(name): umount, then the server stops: \(world.events)")
        suite.expect(world.commands.allSatisfy { $0.first == "/sbin/mount_nfs" || $0.first == "/sbin/umount" },
                     "\(name): only mount_nfs and umount ever run: \(world.commands)")
        suite.expect(!world.commands.contains { $0.joined(separator: " ").contains("diskutil") },
                     "\(name): never diskutil")
        suite.expect(world.commands.last == ["/sbin/umount", point], "\(name): plain umount, no -f: \(world.commands.last ?? [])")
        suite.expect(world.state.mounts.isEmpty && world.servers.isEmpty, "\(name): record and server gone")
        suite.expect(engine.snapshot(for: "dropbox").status == .unmounted, "\(name): status")
    }

    private static func testBusyThenForce(_ suite: TestSuite) {
        let name = "DriverUnmount.testBusyIsReportedAndForceIsExplicit"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.umountMode = .busy
        let first = engine.unmount(accountID: "dropbox")
        suite.expect(first == .failed(.busy), "\(name): busy is reported: \(first)")
        suite.expect(world.commands.filter { $0.first == "/sbin/umount" } == [["/sbin/umount", point]],
                     "\(name): no -f was tried on its own: \(world.commands)")
        suite.expect(world.servers.count == 1 && world.state.mounts.count == 1, "\(name): server and record stay")
        suite.expect(engine.snapshot(for: "dropbox").status == .failed(.busy), "\(name): status")
        world.umountMode = .ok
        let forced = engine.unmount(accountID: "dropbox", force: true)
        suite.expect(forced == .done, "\(name): Unmount anyway works")
        suite.expect(world.commands.last == ["/sbin/umount", "-f", point], "\(name): and is umount -f: \(world.commands.last ?? [])")
        let timeout = World()
        let engine2 = makeEngine(timeout)
        _ = mounted(timeout, engine2)
        timeout.umountMode = .timeout
        suite.expect(engine2.unmount(accountID: "dropbox") == .failed(.unmountTimedOut), "\(name): a hung umount is a timeout")
        suite.expect(engine2.unmount(accountID: "nope") == .failed(.notMounted), "\(name): unknown account")
    }

    private static func testNoStopUnderLiveMount(_ suite: TestSuite) {
        let name = "DriverUnmount.testServerNeverStoppedUnderLiveMount"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.umountMode = .exitZeroButStillMounted
        world.events.removeAll()
        let result = engine.unmount(accountID: "dropbox")
        suite.expect(result == .failed(.unmountFailed), "\(name): exit 0 with the mount still up is a failure: \(result)")
        suite.expect(!world.events.contains("rc:serve/stop") && world.servers.count == 1,
                     "\(name): the server is not stopped under a live mount: \(world.events)")
        // A mount command that "failed" while the table shows the volume keeps its server too.
        let late = World()
        late.mountMode = .failExit
        late.table = [point]
        let lateEngine = makeEngine(late)
        suite.expect(lateEngine.mount(request()) == .failed(.mountPoint(.inMountTable)),
                     "\(name): a point that is already in the table is never mounted over")
        suite.expect(late.servers.isEmpty && late.commands.isEmpty, "\(name): and nothing started")
    }

    private static func testDirtyKeepsServer(_ suite: TestSuite) {
        let name = "DriverUnmount.testDirtyCacheKeepsTheServer"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.queued = 3                      // queued only: inProgress is 0
        world.events.removeAll()
        suite.expect(engine.unmount(accountID: "dropbox") == .done, "\(name): the unmount itself succeeds")
        suite.expect(!world.events.contains("rc:serve/stop") && world.servers.count == 1,
                     "\(name): queued uploads keep the server: \(world.events)")
        suite.expect(world.state.mounts.first?.phase == .draining, "\(name): the record is draining")
        suite.expect(engine.snapshot(for: "dropbox").status == .finishingUploads(3), "\(name): status counts the files")
        suite.expect(engine.snapshot(for: "dropbox").chip() == .finishingUploads(3), "\(name): and so does the chip")
        world.queued = 0; world.inProgress = 2
        engine.tick()
        suite.expect(world.servers.count == 1, "\(name): in-progress uploads count as well")
        suite.expect(engine.snapshot(for: "dropbox").status == .finishingUploads(2), "\(name): now 2")
        world.inProgress = 0
        engine.tick()
        suite.expect(world.servers.isEmpty && world.state.mounts.isEmpty, "\(name): empty cache: server stopped, record dropped")
        suite.expect(engine.snapshot(for: "dropbox").status == .unmounted, "\(name): unmounted")
        // Mounting an account that is still uploading reuses its server.
        let again = World()
        let again1 = makeEngine(again)
        _ = mounted(again, again1)
        again.queued = 1
        _ = again1.unmount(accountID: "dropbox")
        let serversBefore = again.servers.count
        suite.expect(mounted(again, again1) && again.servers.count == serversBefore && serversBefore == 1,
                     "\(name): remount reuses the draining server: \(again.events)")
    }

    // MARK: Failing uploads

    private static func queued(tries: Int, uploading: Bool = false) -> LuskoJSONValue {
        .object(["name": .string("Tax 2026.pdf"), "id": .int(7), "tries": .int(tries), "uploading": .bool(uploading)])
    }

    private static func testFailingUpload(_ suite: TestSuite) {
        let name = "DriverUpload.testFailingUploadIsSaidAndRetried"
        let world = World()
        var lines: [String] = []
        var options = LuskoMountEngine.Options()
        options.helperLog = {
            "2026/12/25 19:30:29 ERROR : Tax 2026.pdf: vfs cache: failed to upload try #3, will retry in 8s: "
                + "vfs cache: failed to transfer file from cache to remote: dial tcp 10.0.0.1:443: connect: connection refused\n"
        }
        options.log = { lines.append($0) }
        let engine = makeEngine(world, options: options)
        _ = mounted(world, engine)
        world.queued = 1
        func row() -> LuskoCloudAccountRow {
            var account = LuskoCloudAccount(id: "dropbox", label: "Dropbox", type: .dropbox, mountName: "Dropbox")
            account.createdAt = "2026-01-01T00:00:00Z"
            var facts = LuskoCloudSurfaceFacts()
            facts.accounts = [account]
            facts.snapshots = engine.snapshots()
            return LuskoCloudSurface.page(facts).rows[0]
        }

        world.queue = [queued(tries: 2, uploading: true)]
        engine.tick()
        suite.expect(row().tag.text == "Uploading 1", "\(name): one failed try is not yet failing: \(row().tag.text)")

        world.queue = [queued(tries: 5)]
        engine.tick()
        suite.expect(engine.snapshot(for: "dropbox").uploadFailure == LuskoCloudUploadFailure(files: 1, reason: .network),
                     "\(name): five failed tries are a failure")
        suite.expect(row().tag.text == "Upload failing" && row().tag.tone == .critical, "\(name): the tag says so")
        suite.expect(row().detail == "1 file is not uploading. The server cannot be reached. The changes are still saved on this Mac.",
                     "\(name): and why: \(row().detail ?? "nil")")
        suite.expect(row().action == .retryUpload && row().action?.title == "Retry" && row().needsAttention,
                     "\(name): and offers Retry")
        engine.tick()
        suite.expect(lines == ["Upload failing (1 file(s)): The server cannot be reached."],
                     "\(name): logged once, without a file name: \(lines)")

        engine.retryUploads(accountID: "dropbox")
        suite.expect(world.expired == [7], "\(name): Retry uploads the waiting file now: \(world.expired)")
        suite.expect(row().tag.text == "Uploading 1", "\(name): and the row goes back to uploading")
        world.queue = [queued(tries: 6, uploading: true)]
        engine.tick()
        suite.expect(row().action != .retryUpload, "\(name): quiet while the retry runs")
        world.queue = [queued(tries: 6)]
        engine.tick()
        suite.expect(row().action == .retryUpload, "\(name): and failing again when the retry fails")

        // Unmounted with the file still here: the drain says the same.
        _ = engine.unmount(accountID: "dropbox")
        suite.expect(row().tag.text == "Upload failing" && row().action == .retryUpload,
                     "\(name): a draining account says it too: \(row().tag.text)")

        world.queued = 0; world.queue = []
        engine.tick()
        suite.expect(engine.snapshot(for: "dropbox").uploadFailure == nil && row().action == nil,
                     "\(name): an empty queue clears it")
    }

    /// rclone is still on its first try, so only asking the server can tell.
    private static func testSilentSFTPServer(_ suite: TestSuite) {
        let name = "DriverUpload.testSilentSFTPServerIsSaid"
        let world = World()
        world.remote = ["type": .string("sftp"), "host": .string("files.example.com"), "port": .string("2222")]
        var answering = false
        var asked: [String] = []
        var options = LuskoMountEngine.Options()
        options.helperLog = { "" }
        options.probe = { host, port, done in asked.append("\(host):\(port)"); done(answering) }
        let engine = makeEngine(world, options: options)
        _ = mounted(world, engine)
        world.queued = 1
        world.queue = [queued(tries: 1, uploading: true)]
        /// The engine's own 2 s tick. Returns the seconds until `done`, giving up at 120.
        func seconds(until done: () -> Bool) -> Int {
            for tick in 0..<60 {
                engine.tick()
                if done() { return tick * 2 }
                world.clock.addTimeInterval(2)
            }
            return 120
        }
        func failure() -> LuskoCloudUploadFailure? { engine.snapshot(for: "dropbox").uploadFailure }

        let took = seconds { failure() != nil }
        suite.expect(took >= 20 && took <= 35, "\(name): said in about S3's time, not after a blip: \(took) s")
        suite.expect(failure() == LuskoCloudUploadFailure(files: 1, reason: .network), "\(name): unreachable")
        suite.expect(asked.first == "files.example.com:2222", "\(name): the account's own server: \(asked.first ?? "-")")

        answering = true
        suite.expect(seconds { failure() == nil } <= 10, "\(name): an answer clears it")
        // A slow upload to a server that answers is never called failing.
        suite.expect(seconds { failure() != nil } == 120, "\(name): slow is not failing")

        answering = false
        suite.expect(seconds { failure() != nil } < 120, "\(name): failing again")
        engine.retryUploads(accountID: "dropbox")
        engine.tick()
        suite.expect(failure() == nil, "\(name): Retry starts the count again")

        world.remote = ["type": .string("s3")]
        engine.retryUploads(accountID: "dropbox")
        asked = []
        suite.expect(seconds { failure() != nil } == 120 && asked.isEmpty, "\(name): only SFTP is asked")
    }

    private static func testServerProbe(_ suite: TestSuite) {
        let name = "DriverUpload.testServerProbe"
        /// A loopback listener; the kernel completes connections whether or not they are accepted.
        func listener() -> (fd: Int32, port: Int) {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = bind(fd, $0, length)
                    _ = listen(fd, 4)
                    _ = getsockname(fd, $0, &length)
                }
            }
            return (fd, Int(UInt16(bigEndian: address.sin_port)))
        }
        let server = listener()
        defer { close(server.fd) }
        suite.expect(!LuskoServerProbe.answers(host: "127.0.0.1", port: server.port, timeout: 1),
                     "\(name): a server that never speaks does not answer")

        let speaking = listener()
        defer { close(speaking.fd) }
        DispatchQueue.global().async {
            // The accept waits at most 10 s, so this cannot outlive a probe that never connects.
            var waiting = pollfd(fd: speaking.fd, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 10_000) == 1 else { return }
            let client = accept(speaking.fd, nil, nil)
            _ = "SSH-2.0-test\r\n".withCString { write(client, $0, strlen($0)) }
            usleep(500_000)
            close(client)
        }
        suite.expect(LuskoServerProbe.answers(host: "127.0.0.1", port: speaking.port, timeout: 5),
                     "\(name): a banner is an answer")

        let gone = listener()
        close(gone.fd)
        let began = Date()
        suite.expect(!LuskoServerProbe.answers(host: "127.0.0.1", port: gone.port, timeout: 5),
                     "\(name): a refused port does not answer")
        suite.expect(Date().timeIntervalSince(began) < 3, "\(name): and says so at once")
    }

    private static func testUploadFailureReasons(_ suite: TestSuite) {
        let cases: [(String, LuskoUploadFailureReason)] = [
            ("Put \"https://x\": dial tcp: lookup x: no such host", .network),
            ("x509: certificate signed by unknown authority", .certificate),
            ("couldn't connect SSH: ssh: handshake failed: ssh: unable to authenticate", .signIn),
            ("api error InvalidAccessKeyId: 403", .signIn),
            ("api error AccessDenied: Access Denied", .permission),
            ("sftp: \"Permission denied\" (SSH_FX_PERMISSION_DENIED)", .permission),
            ("write: no space left on device", .storageFull),
            ("429 Too Many Requests", .busy),
            ("unchunked simple update failed: Not Found: 404 Not Found", .rejected),
            ("", .rejected),
        ]
        for (text, reason) in cases {
            let got = LuskoUploadFailureReason.classify(text)
            suite.expect(got == reason, "DriverUpload.testFailureReasons: \(text) is \(got), not \(reason)")
        }
    }

    // MARK: Recovery

    private static func staleRecord(port: Int = recordedServed, phase: LuskoMountPhase? = .mounted,
                                    point: String = point) -> LuskoCloudMountRecord {
        LuskoCloudMountRecord(accountID: "dropbox", port: port, serveID: "nfs-old", mountPoint: point,
                              mountedAt: "t", phase: phase, fs: "mixer-dropbox:", readOnly: false,
                              cacheMode: "full", cacheMaxGB: 5)
    }

    private static func testReviveOnRecordedPort(_ suite: TestSuite) {
        let name = "DriverRecovery.testStaleMountRevivedOnRecordedPort"
        let world = World()
        world.table = [point]
        world.state.mounts = [staleRecord()]
        let engine = makeEngine(world)
        let done = engine.recover()
        suite.expect(done["dropbox"] == .reviveThenUnmount(port: recordedServed), "\(name): the table row: \(done)")
        let serve = index(of: "rc:serve/start:\(recordedServed)", in: world)
        let umount = index(of: "run:/sbin/umount", in: world)
        suite.expect(serve != nil && umount != nil && serve! < umount!,
                     "\(name): serve on the recorded port, then umount: \(world.events)")
        suite.expect(world.commands.allSatisfy { $0 == ["/sbin/umount", point] }, "\(name): plain umount only: \(world.commands)")
        suite.expect(world.table.isEmpty, "\(name): zero stale mounts")
        suite.expect(world.state.mounts.isEmpty && world.servers.isEmpty, "\(name): record and server gone (cache was clean)")
        suite.expect(world.serveParams.first?["fs"] == .string("mixer-dropbox:"), "\(name): the record's remote is served again")
    }

    private static func testTakenPort(_ suite: TestSuite) {
        let name = "DriverRecovery.testTakenPortForcesUnmount"
        let world = World()
        world.table = [point]
        world.takenPorts = [recordedServed]
        world.state.mounts = [staleRecord()]
        let engine = makeEngine(world)
        let done = engine.recover()
        suite.expect(done["dropbox"] == .forceUnmount, "\(name): the table row: \(done)")
        suite.expect(world.commands == [["/sbin/umount", "-f", point]], "\(name): umount -f only: \(world.commands)")
        suite.expect(!world.events.contains { $0.hasPrefix("rc:serve/start:\(recordedServed)") }, "\(name): no server on a taken port")
        suite.expect(world.table.isEmpty, "\(name): the stale mount is gone")
        suite.expect(world.state.mounts.isEmpty, "\(name): and with a clean cache so is the record")
    }

    private static func testUnmountedRecords(_ suite: TestSuite) {
        let name = "DriverRecovery.testRecordsThatAreNotMounted"
        // A reboot: the record says mounted, the table says no, the cache holds 2 files.
        let reboot = World()
        reboot.state.mounts = [staleRecord()]
        reboot.queued = 2
        let engine = makeEngine(reboot)
        let done = engine.recover()
        suite.expect(done["dropbox"] == .drain, "\(name): not mounted but maybe dirty: drain")
        suite.expect(!reboot.commands.contains { $0.first == "/sbin/mount_nfs" }, "\(name): it never mounts")
        suite.expect(reboot.servers.count == 1 && reboot.state.mounts.first?.phase == .draining,
                     "\(name): the account is served to finish its uploads")
        suite.expect(engine.snapshot(for: "dropbox").status == .finishingUploads(2), "\(name): and says so")
        reboot.queued = 0
        engine.tick()
        suite.expect(reboot.servers.isEmpty && reboot.state.mounts.isEmpty, "\(name): then it stops and forgets")
        // A mount that never happened.
        let never = World()
        never.state.mounts = [staleRecord(phase: .mounting)]
        let neverEngine = makeEngine(never)
        suite.expect(neverEngine.recover()["dropbox"] == .clear, "\(name): a record from before the mount is cleared")
        suite.expect(never.state.mounts.isEmpty && !never.events.contains { $0.hasPrefix("rc:serve/start") },
                     "\(name): no server is started to clear it")
        // Nothing recorded: nothing happens.
        let idle = World()
        let idleEngine = makeEngine(idle)
        suite.expect(idleEngine.recover().isEmpty && idle.events.isEmpty, "\(name): no record, no effect at all")
    }

    private static func testUnmountAll(_ suite: TestSuite) {
        let name = "DriverRecovery.testUnmountAllRespectsBudget"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine, id: "a", point: "/Users/tester/Cloud/A")
        _ = mounted(world, engine, id: "b", point: "/Users/tester/Cloud/B")
        suite.expect(world.table.count == 2, "\(name): two mounts")
        let none = engine.unmountAll(budget: 0)
        suite.expect(Set(none) == ["a", "b"] && world.table.count == 2,
                     "\(name): a spent budget unmounts nothing and says what is left: \(none)")
        let rest = engine.unmountAll(budget: 30)
        suite.expect(rest.isEmpty && world.table.isEmpty, "\(name): with time, everything is unmounted: \(rest)")
        suite.expect(world.servers.isEmpty, "\(name): and the servers are stopped after")
    }

    // MARK: Watchdog

    private static func testDrainNeverTouchesALiveMount(_ suite: TestSuite) {
        let name = "DriverWatchdog.testDrainNeverStopsAServerUnderALiveMount"
        // A draining record whose mount point is nevertheless in the table (the volume was
        // mounted again by hand): the cache is empty, but the server must not be stopped.
        let world = World()
        world.table = [point]
        var record = staleRecord(port: firstServed, phase: .draining)
        record.serveID = "nfs-1-\(firstServed)"
        world.servers = [(record.serveID, firstServed)]
        world.state.mounts = [record]
        let engine = makeEngine(world)
        engine.tick()
        suite.expect(world.servers.count == 1 && !world.events.contains("rc:serve/stop"),
                     "\(name): the server stays: \(world.events)")
        suite.expect(world.state.mounts.count == 1, "\(name): and so does the record")
    }

    private static func testExternalUnmount(_ suite: TestSuite) {
        let name = "DriverWatchdog.testEjectedVolumeIsNoticed"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.table.removeAll()               // `umount` from a terminal, or Disk Utility
        engine.tick()
        suite.expect(engine.snapshot(for: "dropbox").status == .unmounted, "\(name): status")
        suite.expect(world.servers.isEmpty && world.state.mounts.isEmpty, "\(name): server stopped, record dropped")
        suite.expect(world.commands.filter { $0.first == "/sbin/umount" }.isEmpty, "\(name): nothing was unmounted by us")
    }

    private static func testServerDeath(_ suite: TestSuite) {
        let name = "DriverWatchdog.testServerDeathReconnects"
        let world = World()
        let engine = makeEngine(world)
        var changes: [LuskoMountStatus] = []
        engine.onChange = { changes.append($0.status) }
        _ = mounted(world, engine)
        let port = world.state.mounts.first?.port ?? 0
        world.servers.removeAll()             // the rcd was killed and came back empty
        engine.tick()
        suite.expect(world.servers.map(\.port) == [port], "\(name): the server is back on the recorded port")
        suite.expect(world.table == [point], "\(name): the mount was kept")
        suite.expect(changes.contains(.reconnecting) && changes.last == .mounted,
                     "\(name): reconnecting, then mounted: \(changes)")

        // Revival off (AC2's live check): the status changes and nothing is revived.
        let still = World()
        var options = LuskoMountEngine.Options()
        options.reviveServers = false
        let stillEngine = makeEngine(still, options: options)
        _ = mounted(still, stillEngine)
        still.servers.removeAll()
        stillEngine.tick()
        suite.expect(stillEngine.snapshot(for: "dropbox").status == .reconnecting, "\(name): reconnecting")
        suite.expect(still.servers.isEmpty, "\(name): not revived when revival is off")

        // The whole helper is down.
        let down = World()
        let downEngine = makeEngine(down)
        _ = mounted(down, downEngine)
        down.rcDown = true
        downEngine.tick()
        suite.expect(downEngine.snapshot(for: "dropbox").status == .reconnecting, "\(name): helper down reads as reconnecting")
        suite.expect(down.table == [point], "\(name): and the mount is left alone")
    }

    private static func testWake(_ suite: TestSuite) {
        let name = "DriverWatchdog.testWakeSurfacesAnExpiredSignIn"
        let world = World()
        let engine = makeEngine(world)
        _ = mounted(world, engine)
        world.aboutError = LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: .authExpired)
        let done = DispatchSemaphore(value: 0)
        engine.onChange = { if $0.loginReason != nil { done.signal() } }
        engine.systemDidWake()
        suite.expect(done.wait(timeout: .now() + 5) == .success, "\(name): the wake pass ran")
        suite.expect(engine.snapshot(for: "dropbox").loginReason == .authExpired, "\(name): the reason is recorded")
        suite.expect(engine.snapshot(for: "dropbox").chip() == .signedOut, "\(name): and the chip says signed out")
        suite.expect(world.table == [point], "\(name): sleep and wake unmounted nothing")
        world.aboutError = nil
        let cleared = DispatchSemaphore(value: 0)
        engine.onChange = { if $0.loginReason == nil { cleared.signal() } }
        engine.systemDidWake()
        suite.expect(cleared.wait(timeout: .now() + 5) == .success && engine.snapshot(for: "dropbox").loginReason == nil,
                     "\(name): a working sign-in clears it")
    }
}
