// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I5: FlashSession and FlashCoordinator, end to end over REAL pipes. The root helper is
// replaced by a /bin/sh stand-in that speaks the same JSON lines and exit codes, launched through
// the same `FlashSystemLauncher` the app uses, with the real fixtures as the image. Nothing here
// uses sudo, a real device or a real helper (that is Tests/LuskoFlashDeviceTests.sh on a test Mac).
//
// Every expectation is a literal. Mutation numbers refer to Tests/LuskoFlashMutations.sh.

import Foundation

/// Runs `script` under /bin/sh in place of `sudo … lusko-flash`, recording the argv it was given.
final class FlashStandInLauncher: FlashLaunching {
    var script: String
    private let lock = NSLock()
    private var recorded: [(argv: [String], environment: [String: String])] = []
    init(script: String) { self.script = script }

    var launches: [(argv: [String], environment: [String: String])] { lock.lock(); defer { lock.unlock() }; return recorded }

    func launch(argv: [String], environment: [String: String],
                onLine: @escaping (String) -> Void) throws -> FlashProcessHandle {
        lock.lock(); recorded.append((argv, environment)); let s = script; lock.unlock()
        return try FlashSystemLauncher().launch(argv: ["/bin/sh", "-c", s], environment: ["PATH": "/usr/bin:/bin"], onLine: onLine)
    }
}

enum FlashScripts {
    static func line(_ json: String) -> String { "echo '\(json)'\n" }

    /// Reads all of stdin like the helper, then reports what it received.
    static let success = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"write"}'
    f=$(mktemp); cat > "$f"
    n=$(wc -c < "$f" | tr -d ' '); h=$(shasum -a 256 < "$f" | cut -d' ' -f1); rm -f "$f"
    printf '{"v":2,"t":"progress","p":"write","done":%s,"total":%s}\\n' "$n" "$n"
    echo '{"v":2,"t":"phase","p":"sync"}'
    echo '{"v":2,"t":"phase","p":"verify"}'
    printf '{"v":2,"t":"progress","p":"verify","done":%s,"total":%s}\\n' "$n" "$n"
    echo '{"v":2,"t":"phase","p":"eject"}'
    printf '{"v":2,"t":"result","written":%s,"sha256":"%s","verified":true}\\n' "$n" "$h"
    exit 0
    """

    static let refuse = """
    echo '{"v":2,"t":"error","code":"boot","msg":"refused by policy","wrote":0}'
    exit 3
    """

    static let passwordCancelled = """
    echo 'sudo: no password was provided' >&2
    echo 'sudo: a password is required' >&2
    exit 1
    """

    /// Writes, then waits for SIGTERM like the helper does and answers exit 6 with `wrote`.
    /// It waits in short foreground sleeps: a backgrounded `sleep` outlived the stub, even when the trap killed it (the TERM can
    /// reach the child before it has exec'd).
    static func waitsForTerm(phase: String, wrote: UInt64) -> String {
        """
        trap 'echo "{\\"v\\":2,\\"t\\":\\"error\\",\\"code\\":\\"write\\",\\"msg\\":\\"cancelled\\",\\"wrote\\":\(wrote)}"; exit 6' TERM
        echo '{"v":2,"t":"phase","p":"validate"}'
        echo '{"v":2,"t":"phase","p":"\(phase)"}'
        for i in {1..600}; do sleep 0.1; done
        """
    }

    static let ejectFails = """
    f=$(mktemp); cat > "$f"; n=$(wc -c < "$f" | tr -d ' '); rm -f "$f"
    echo '{"v":2,"t":"phase","p":"eject"}'
    printf '{"v":2,"t":"result","written":%s,"sha256":"ab","verified":true}\\n' "$n"
    echo '{"v":2,"t":"error","code":"eject","msg":"x","wrote":4194304}'
    exit 8
    """
}

final class FlashFakeSleep: FlashSleepHolding {
    private let lock = NSLock()
    private(set) var holds = 0, releases = 0
    func hold(reason: String) { lock.lock(); holds += 1; lock.unlock() }
    func release() { lock.lock(); releases += 1; lock.unlock() }
}

final class FlashFakeDissenter: FlashMountDissenting {
    private let lock = NSLock()
    private(set) var targets: [String] = []
    private(set) var ends = 0
    func begin(target: String) { lock.lock(); targets.append(target); lock.unlock() }
    func end() { lock.lock(); ends += 1; lock.unlock() }
}

final class FlashFakeNotifier: FlashNotifying {
    private let lock = NSLock()
    private(set) var titles: [String] = []
    func notify(title: String, body: String) { lock.lock(); titles.append(title); lock.unlock() }
}

/// Everything a coordinator needs, with fixture-backed commands. The stick is `disk9`.
final class FlashRig {
    let runner = FlashFakeRunner()
    let launcher: FlashStandInLauncher
    let sleep = FlashFakeSleep(), dissenter = FlashFakeDissenter(), notifier = FlashFakeNotifier()
    var options = FlashOptions(trimPartitions: false, decompressFirst: true, notifications: true)
    var sourceDisks: Set<String> = ["disk3"]
    var registryID: UInt64 = 4_294_971_234
    /// Per-disk registry ids (a disk not listed uses `registryID`): extra sticks get their own.
    var registryIDs: [String: UInt64] = [:]
    var expandCapable = false
    var urlOptions = FlashURLOptions()
    var ejectResult = true
    private let lock = NSLock()
    private var ejected: [String] = []
    var ejects: [String] { lock.lock(); defer { lock.unlock() }; return ejected }
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("flash-rig-\(UUID().uuidString)", isDirectory: true)
    var helperPath: String? = "/bin/sh"
    var coordinator: FlashCoordinator!

    /// `extraSticks`: more whole external disks next to `disk9` (id, size, volumes); each gets a registry id of its own.
    init(script: String = FlashScripts.success, stickBytes: UInt64 = 31_914_983_424, volumes: [(String, String?)] = [],
         extraSticks: [(id: String, bytes: UInt64)] = [], expandCapable: Bool = false) {
        launcher = FlashStandInLauncher(script: script)
        self.expandCapable = expandCapable
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let d = "/usr/sbin/diskutil"
        runner.responses["\(d) info -plist /"] = LuskoFlashPolicyTests.fixture("root.plist")
        runner.responses["\(d) apfs list -plist"] = LuskoFlashPolicyTests.fixture("apfs-list.plist")
        runner.responses["\(d) list -plist"] = LuskoFlashDrivesTests.listPlist([("disk0", []), ("disk9", volumes)] + extraSticks.map { ($0.id, []) })
        runner.responses["\(d) info -plist disk0"] = LuskoFlashPolicyTests.fixture("disk0.plist")
        runner.responses["\(d) info -plist disk9"] = LuskoFlashDrivesTests.infoPlist("disk9", name: "SanDisk Ultra", size: stickBytes)
        for (index, stick) in extraSticks.enumerated() {
            runner.responses["\(d) info -plist \(stick.id)"] = LuskoFlashDrivesTests.infoPlist(stick.id, name: "Stick \(stick.id)", size: stick.bytes)
            registryIDs[stick.id] = 4_294_972_000 + UInt64(index)
        }
        runner.responses["/bin/sh --protocol-version"] = Data("2\n".utf8)
        coordinator = FlashCoordinator(dependencies: FlashDependencies(
            runner: runner,
            identity: { [unowned self] disk in FlashIdentity(registryID: self.registryIDs[disk] ?? self.registryID, mediaBytes: nil) },
            launcher: launcher,
            helperPath: helperPath,
            bundlePath: "/Applications/Lusko.app",
            options: { [unowned self] in self.options },
            sleep: sleep, dissenter: dissenter, notifier: notifier,
            tempDirectory: temp,
            wholeDisksHosting: { [unowned self] _ in self.sourceDisks },
            eject: { [unowned self] disk in
                self.lock.lock(); self.ejected.append(disk); self.lock.unlock()
                return self.ejectResult
            },
            requireApplicationsFolder: true,
            expandCapable: { [unowned self] in self.expandCapable },
            urlOptions: { [unowned self] in self.urlOptions }))
    }

    /// The coordinator captures `helperPath` at init; rebuild it for a rig with no helper.
    func withoutHelper() -> FlashRig {
        helperPath = nil
        coordinator = FlashCoordinator(dependencies: FlashDependencies(
            runner: runner, identity: { _ in FlashIdentity(registryID: 1, mediaBytes: nil) }, launcher: launcher,
            helperPath: nil, bundlePath: "/Applications/Lusko.app", options: { [unowned self] in self.options },
            sleep: sleep, dissenter: dissenter, notifier: notifier, tempDirectory: temp,
            wholeDisksHosting: { _ in [] }, eject: { _ in true }, requireApplicationsFolder: true))
        return self
    }

    var state: FlashFlowState { coordinator.snapshot }
    func cleanup() { try? FileManager.default.removeItem(at: temp) }

    func prepare(_ name: String) -> Bool {
        coordinator.chooseImage(path: LuskoFlashSourcesTests.path(name))
        return FlashRig.waitUntil { self.state.imageStatus == .ready && !self.state.scanning && !self.state.rows.isEmpty }
    }

    func selectAndConfirm(_ drive: String = "disk9") {
        coordinator.select(drive: drive)
        coordinator.proceedToConfirm()
    }

    static func waitUntil(_ seconds: Double = 30, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return condition()
    }
}

enum LuskoFlashFlowTests {
    static let imageSHA = LuskoFlashSourcesTests.imageSHA
    static let helper = "/Applications/Lusko.app/Contents/Helpers/lusko-flash"

    static func job(path: String, verify: Bool = true) -> FlashJob {
        FlashJob(plan: FlashSourcePlan(path: path, kind: .raw, zipEntry: nil),
                 args: FlashWriteArgs(device: "disk9", registryID: 4_294_971_234, mediaBytes: 31_914_983_424, size: 4_194_304,
                                      sha256: imageSHA, verify: verify, protocolVersion: 2),
                 helperPath: helper, driveLabel: "SanDisk Ultra, 31.9 GB")
    }

    /// Runs a session on a worker thread, with a bound on how long the test waits.
    static func runSession(_ session: FlashSession, timeout: Double = 30) -> FlashRunRecord?? {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Thread.detachNewThread { box.value = .some(session.run()); done.signal() }
        return done.wait(timeout: .now() + timeout) == .success ? box.value : nil
    }
    final class Box: @unchecked Sendable { var value: FlashRunRecord?? }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }
        let image = LuskoFlashSourcesTests.path("image.img")

        // MARK: session

        named("FlashSession.testLaunchesTheExactSudoLineAndStreamsTheWholeImageIntact") {
            let launcher = FlashStandInLauncher(script: FlashScripts.success)
            var events: [FlashEvent] = []
            let lock = NSLock()
            let session = FlashSession(job: job(path: image), launcher: launcher) { lock.lock(); events.append($0); lock.unlock() }
            guard let outer = runSession(session), let record = outer else { return suite.expect(false, "the session finished in time") }
            let expected = [
                "/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", helper, "write", "--target", "disk9:4294971234:31914983424",
                "--size", "4194304", "--sha256", imageSHA, "--protocol", "2"]
            suite.expect(launcher.launches.count == 1 && launcher.launches[0].argv == expected, "the argv is the pinned sudo line, got \(launcher.launches.first?.argv ?? [])")
            suite.expect(launcher.launches.first?.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SUDO_ASKPASS": helper,
                                                                  "LANG": "en_US.UTF-8", "LUSKO_FLASH_DRIVE": "SanDisk Ultra, 31.9 GB", "LUSKO_FLASH_ACTION": "erase"],
                         "the environment is the pinned one")
            suite.expect(record.exitStatus == 0, "exit 0, got \(record.exitStatus)")
            suite.expect(record.result?.written == 4_194_304, "the helper received all 4194304 bytes, got \(String(describing: record.result?.written))")
            suite.expect(record.result?.sha256 == imageSHA, "and they hashed to the image's SHA-256, got \(String(describing: record.result?.sha256))")
            lock.lock(); let names = events.map { event -> String in
                switch event {
                case .phase(let p): return "phase:\(p)"
                case .progress(let p, _, _): return "progress:\(p)"
                case .result, .deviceResult: return "result"
                case .error, .target, .readResult: return "error"
                }
            }; lock.unlock()
            suite.expect(names == ["phase:validate", "phase:write", "progress:write", "phase:sync", "phase:verify", "progress:verify", "phase:eject", "result"],
                         "events arrive in order, got \(names)")
            suite.expect(FlashOutcomes.map(record, driveLabel: "x").kind == .success, "mapped to success")
        }

        named("FlashSession.testNoVerifyAddsTheFlagAndItIsTheLastBeforeProtocol") {  // M33
            let launcher = FlashStandInLauncher(script: FlashScripts.success)
            _ = runSession(FlashSession(job: job(path: image, verify: false), launcher: launcher) { _ in })
            let argv = launcher.launches.first?.argv ?? []
            suite.expect(Array(argv.suffix(3)) == ["--no-verify", "--protocol", "2"], "got \(argv.suffix(3))")
        }

        named("FlashSession.testARefusingHelperEndsTheStreamInsteadOfHangingAndWritesNothing") {
            let launcher = FlashStandInLauncher(script: FlashScripts.refuse)
            guard let outer = runSession(FlashSession(job: job(path: image), launcher: launcher) { _ in }, timeout: 20),
                  let record = outer else { return suite.expect(false, "a helper that exits without reading stdin must not hang the 4 MiB writer") }
            suite.expect(record.exitStatus == 3 && record.lastError?.code == "boot", "exit 3, reason boot")
            let o = FlashOutcomes.map(record, driveLabel: "SanDisk, 32 GB")
            suite.expect(o.kind == .failed && o.detail.contains("Nothing was written") && !o.driveMayBeDamaged, "refusal says nothing was written, got \(o.detail)")
        }

        named("FlashSession.testCancellingThePasswordDialogIsNotAuthorised") {
            let launcher = FlashStandInLauncher(script: FlashScripts.passwordCancelled)
            guard let outer = runSession(FlashSession(job: job(path: image), launcher: launcher) { _ in }),
                  let record = outer else { return suite.expect(false, "finished") }
            let o = FlashOutcomes.map(record, driveLabel: "x")
            suite.expect(record.exitStatus == 1 && o.kind == .notAuthorised && o.wroteBytes == 0, "sudo exit 1 with no helper line is 'Not authorised', got \(o.kind)")
        }

        named("FlashSession.testCancelSendsSIGTERMAndTheOutcomeIsPartial") {  // M34
            let launcher = FlashStandInLauncher(script: FlashScripts.waitsForTerm(phase: "write", wrote: 1_048_576))
            let writing = DispatchSemaphore(value: 0)
            let session = FlashSession(job: job(path: image), launcher: launcher) { event in
                if case .phase("write") = event { writing.signal() }
            }
            let done = DispatchSemaphore(value: 0)
            let box = Box()
            Thread.detachNewThread { box.value = .some(session.run()); done.signal() }
            suite.expect(writing.wait(timeout: .now() + 20) == .success, "the helper reached the write phase")
            session.cancel()
            suite.expect(done.wait(timeout: .now() + 20) == .success, "cancel ends the run")
            guard let outer = box.value, let record = outer else { return suite.expect(false, "a record") }
            suite.expect(record.exitStatus == 6 && record.cancelRequested, "exit 6, cancel recorded, got \(record.exitStatus)")
            let o = FlashOutcomes.map(record, driveLabel: "x")
            suite.expect(o.kind == .cancelled && o.driveMayBeDamaged && o.wroteBytes == 1_048_576, "a cancel mid-write is partial, got \(o.kind)")
        }

        named("FlashSession.testCancelBeforeLaunchNeverStartsTheHelper") {
            let launcher = FlashStandInLauncher(script: FlashScripts.success)
            let session = FlashSession(job: job(path: image), launcher: launcher) { _ in }
            session.cancel()
            guard let outer = runSession(session), let record = outer else { return suite.expect(false, "finished") }
            suite.expect(launcher.launches.isEmpty, "no process was started")
            suite.expect(FlashOutcomes.map(record, driveLabel: "x").kind == .cancelled, "reported as cancelled with nothing written")
        }

        named("FlashSession.testOnlyOneFlashRunsAtATime") {  // M35
            let first = FlashStandInLauncher(script: FlashScripts.waitsForTerm(phase: "write", wrote: 0))
            let writing = DispatchSemaphore(value: 0)
            let a = FlashSession(job: job(path: image), launcher: first) { if case .phase("write") = $0 { writing.signal() } }
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread { _ = a.run(); done.signal() }
            suite.expect(writing.wait(timeout: .now() + 20) == .success, "the first flash is writing")
            suite.expect(FlashSession.isBusy, "the process-wide lock is held")
            let second = FlashStandInLauncher(script: FlashScripts.success)
            suite.expect(FlashSession(job: job(path: image), launcher: second) { _ in }.run() == nil, "a second flash is refused")
            suite.expect(second.launches.isEmpty, "and its helper never starts")
            a.cancel()
            suite.expect(done.wait(timeout: .now() + 20) == .success, "the first ends")
            suite.expect(!FlashSession.isBusy, "the lock is released")
        }

        named("FlashSession.testSkipValidationStopsTheHelperOnlyDuringVerify") {  // M36
            let early = FlashStandInLauncher(script: FlashScripts.waitsForTerm(phase: "write", wrote: 1_048_576))
            let writing = DispatchSemaphore(value: 0)
            let s1 = FlashSession(job: job(path: image), launcher: early) { if case .phase("write") = $0 { writing.signal() } }
            let done1 = DispatchSemaphore(value: 0)
            Thread.detachNewThread { _ = s1.run(); done1.signal() }
            suite.expect(writing.wait(timeout: .now() + 20) == .success, "writing")
            suite.expect(!s1.skipValidation(), "skip is ignored while writing")
            s1.cancel()
            suite.expect(done1.wait(timeout: .now() + 20) == .success, "ended")

            let late = FlashStandInLauncher(script: FlashScripts.waitsForTerm(phase: "verify", wrote: 4_194_304))
            let verifying = DispatchSemaphore(value: 0)
            let s2 = FlashSession(job: job(path: image), launcher: late) { if case .phase("verify") = $0 { verifying.signal() } }
            let done2 = DispatchSemaphore(value: 0)
            let box = Box()
            Thread.detachNewThread { box.value = .some(s2.run()); done2.signal() }
            suite.expect(verifying.wait(timeout: .now() + 20) == .success, "verifying")
            suite.expect(s2.skipValidation(), "skip is accepted during verify")
            suite.expect(done2.wait(timeout: .now() + 20) == .success, "ended")
            guard let outer = box.value, let record = outer else { return suite.expect(false, "a record") }
            let o = FlashOutcomes.map(record, driveLabel: "x")
            suite.expect(o.kind == .success && !o.verified && o.needsEject, "a skipped validation is a success without validation, got \(o.kind)")
        }

        named("FlashSession.testUnreadableSourceMidStreamIsReportedAsASourceFailure") {
            let bad = LuskoFlashSourcesTests.path("truncated.img.gz")
            let plan = FlashSourcePlan(path: bad, kind: .gzip, zipEntry: nil)
            var j = job(path: bad); j.plan = plan
            let launcher = FlashStandInLauncher(script: """
            echo '{"v":2,"t":"phase","p":"write"}'
            cat > /dev/null
            echo '{"v":2,"t":"error","code":"write","msg":"the image ended after 1 of 2","wrote":1048576}'
            exit 6
            """)
            guard let outer = runSession(FlashSession(job: j, launcher: launcher) { _ in }), let record = outer else {
                return suite.expect(false, "finished")
            }
            suite.expect(record.sourceFailure != nil, "the decoder failure is recorded, got \(String(describing: record.sourceFailure))")
            let o = FlashOutcomes.map(record, driveLabel: "x")
            suite.expect(o.kind == .failed && o.detail.contains("could not be read while writing"), "and explained, got \(o.detail)")
        }

        // MARK: coordinator

        named("FlashFlow.testHappyPathPickDriveConfirmFlashResult") {
            let rig = FlashRig(); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "the image is read and the drives are listed")
            suite.expect(rig.state.step == .drive && rig.state.image?.bytes == 4_194_304 && rig.state.image?.sha256 == imageSHA, "step 2 with the measured image")
            suite.expect(rig.state.rows.map(\.id) == ["disk9"] && rig.state.rows.first?.isSelectable == true, "the stick is listed and selectable")
            suite.expect(rig.state.image?.notices.map(\.kind) == [.missingPartitionTable], "the random fixture warns about its missing partition table")
            suite.expect(rig.launcher.launches.isEmpty, "nothing was launched before the user confirmed")
            rig.selectAndConfirm()
            suite.expect(rig.state.step == .confirm && rig.dissenter.targets == ["disk9"], "confirm step; mounts of disk9 are dissented from here on")
            suite.expect(rig.launcher.launches.isEmpty, "still nothing launched")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the flash finishes")
            let state = rig.state
            suite.expect(state.outcome?.kind == .success && state.outcome?.wroteBytes == 4_194_304 && state.outcome?.verified == true, "success, 4 MiB written and validated")
            suite.expect(state.tracker?.phases.allSatisfy { $0.state == .done } == true, "every phase is done")
            suite.expect(rig.launcher.launches.count == 1, "exactly one helper launch")
            suite.expect(rig.launcher.launches.first?.argv.contains("--sha256") == true && rig.launcher.launches.first?.argv.contains(imageSHA) == true, "with the measured SHA-256")
            suite.expect(rig.sleep.holds == 1 && rig.sleep.releases == 1, "the sleep assertion was held for the run and released")
            suite.expect(rig.dissenter.ends >= 1, "dissent ended")
            suite.expect(rig.notifier.titles == ["Flash complete"], "one notification, got \(rig.notifier.titles)")
        }

        named("FlashFlow.testBigDriveNeedsTheTypedNameBeforeAnythingLaunches") {  // M29
            let rig = FlashRig(stickBytes: 128_000_000_000); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            suite.expect(!rig.state.canConfirm && rig.state.selectedRow?.requiresTypedConfirmation == true, "128 GB requires typing")
            rig.coordinator.start()
            Thread.sleep(forTimeInterval: 0.3)
            suite.expect(rig.state.step == .confirm && rig.launcher.launches.isEmpty && rig.sleep.holds == 0, "start() without the name does nothing")
            rig.coordinator.setTyped("disk8")
            rig.coordinator.start()
            Thread.sleep(forTimeInterval: 0.3)
            suite.expect(rig.state.step == .confirm && rig.launcher.launches.isEmpty, "the wrong name does nothing")
            rig.coordinator.setTyped("disk9")
            suite.expect(rig.state.canConfirm, "the right name unlocks it")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result } && rig.state.outcome?.kind == .success, "and the flash runs")
        }

        named("FlashFlow.testMountedVolumesNeedTheTypedNameAndAreShown") {
            let rig = FlashRig(volumes: [("BOOT", "/Volumes/BOOT"), ("rootfs", "/Volumes/rootfs")]); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            suite.expect(rig.state.selectedRow?.volumes.map(\.name) == ["BOOT", "rootfs"], "both volumes are listed on the confirm sheet")
            suite.expect(!rig.state.canConfirm, "a mounted drive needs the name even at 32 GB")
        }

        named("FlashFlow.testA500GBDriveCanBeChosenAndNeedsTheTypedName") {  // M22b
            let rig = FlashRig(stickBytes: 500_000_000_000); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            suite.expect(rig.state.rows.first?.blockingNotice == nil, "not blocked")
            rig.selectAndConfirm()
            suite.expect(rig.state.selectedDrive != nil && rig.state.step == .confirm, "it can be selected and confirmed")
            suite.expect(!rig.state.canConfirm, "but the typed name is required")
        }

        named("FlashFlow.testTheDriveHoldingTheImageCannotBeChosen") {  // M23
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.sourceDisks = ["disk9"]
            suite.expect(rig.prepare("image.img"), "prepared")
            suite.expect(rig.state.rows.first?.blockingNotice?.kind == .sourceDrive, "the image's own drive is blocked")
            rig.selectAndConfirm()
            suite.expect(rig.state.step == .drive, "and cannot be confirmed")
        }

        named("FlashFlow.testADamagedImageIsRejectedBeforeAnyDriveIsListedOrAnyPrompt") {  // M37
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.coordinator.chooseImage(path: LuskoFlashSourcesTests.path("truncated.img.gz"))
            suite.expect(FlashRig.waitUntil { if case .failed = rig.state.imageStatus { return true }; return false }, "the decode pass fails")
            if case .failed(let why) = rig.state.imageStatus {
                suite.expect(why.contains("damaged or truncated"), "with a plain message, got \(why)")
            }
            suite.expect(rig.state.step == .image && rig.state.image == nil, "the flow stays on the image step")
            suite.expect(rig.runner.calls.isEmpty, "no diskutil command ran, so no drive was offered")
            suite.expect(rig.launcher.launches.isEmpty, "and no password was asked for")
            rig.coordinator.chooseImage(path: "/nonexistent/notes.txt")
            suite.expect(FlashRig.waitUntil { if case .failed = rig.state.imageStatus { return true }; return false }, "a missing file fails too")
            rig.coordinator.chooseImage(path: LuskoFlashSourcesTests.path("two-images.zip"))
            suite.expect(FlashRig.waitUntil { if case .failed(let w) = rig.state.imageStatus { return w.contains("several images") }; return false },
                         "a zip with two images is refused with the names")
        }

        named("FlashFlow.testADriveThatChangedAfterConfirmationIsRefusedBeforeLaunch") {  // M38
            let rig = FlashRig(); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.registryID = 999  // unplugged and a different stick plugged in as disk9
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.kind == .failed && rig.state.outcome?.detail.contains("changed or disappeared") == true, "says the drive changed, got \(String(describing: rig.state.outcome?.detail))")
            suite.expect(rig.launcher.launches.isEmpty && rig.sleep.holds == 0, "nothing launched, no sleep assertion")
        }

        named("FlashFlow.testMissingOrMisplacedHelperFailsBeforeAnyPrompt") {  // M32
            let rig = FlashRig().withoutHelper(); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.detail.hasPrefix(LuskoFlashStrings.helperMissing) == true, "helper missing message")
            suite.expect(rig.launcher.launches.isEmpty, "no sudo")
        }

        named("FlashFlow.testCancelMidWriteAndTheQuitGateWhileWriting") {  // M31, M34
            let rig = FlashRig(script: FlashScripts.waitsForTerm(phase: "write", wrote: 2_097_152)); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            suite.expect(!rig.coordinator.isWriting && FlashQuitGate.decide(isWriting: rig.coordinator.isWriting) == .quitNow, "idle: quitting is free")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.tracker?.stage == .flashing }, "reaches flashing")
            suite.expect(rig.coordinator.isWriting, "isWriting while the helper runs")
            if case .confirm = FlashQuitGate.decide(isWriting: rig.coordinator.isWriting) {} else { suite.expect(false, "quit asks while writing") }
            rig.coordinator.reset()
            suite.expect(rig.state.step == .progress, "reset is ignored while writing")
            rig.coordinator.cancel()
            suite.expect(rig.state.cancelling, "the UI shows cancelling")
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            suite.expect(rig.state.outcome?.kind == .cancelled && rig.state.outcome?.driveMayBeDamaged == true, "cancelled, drive partly written")
            suite.expect(!rig.coordinator.isWriting && rig.sleep.holds == 1 && rig.sleep.releases == 1, "not writing any more; sleep released")
        }

        named("FlashFlow.testPasswordCancelledShowsNotAuthorisedAndWritesNothing") {
            let rig = FlashRig(script: FlashScripts.passwordCancelled); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.kind == .notAuthorised && rig.state.outcome?.title == "Not authorised", "Not authorised")
            suite.expect(rig.state.outcome?.wroteBytes == 0 && rig.state.outcome?.driveMayBeDamaged == false, "nothing written")
            suite.expect(rig.sleep.releases == rig.sleep.holds, "sleep assertion balanced")
        }

        named("FlashFlow.testSkipValidationEjectsTheDriveItselfAndReportsUnvalidated") {  // M36
            let rig = FlashRig(script: FlashScripts.waitsForTerm(phase: "verify", wrote: 4_194_304)); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.tracker?.canSkipValidation == true }, "validation is running")
            rig.coordinator.skipValidation()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.kind == .success && rig.state.outcome?.verified == false, "success without validation")
            suite.expect(rig.ejects == ["disk9"], "the app ejected the drive, got \(rig.ejects)")

            let failing = FlashRig(script: FlashScripts.waitsForTerm(phase: "verify", wrote: 4_194_304)); defer { failing.cleanup() }
            failing.ejectResult = false
            suite.expect(failing.prepare("image.img"), "prepared")
            failing.selectAndConfirm()
            failing.coordinator.start()
            suite.expect(FlashRig.waitUntil { failing.state.tracker?.canSkipValidation == true }, "validating")
            failing.coordinator.skipValidation()
            suite.expect(FlashRig.waitUntil { failing.state.step == .result }, "ends")
            suite.expect(failing.state.outcome?.kind == .ejectFailed && failing.state.outcome?.detail.contains("did not eject") == true, "an eject failure is reported")
        }

        named("FlashFlow.testEjectFailureFromTheHelperKeepsTheDataGood") {
            let rig = FlashRig(script: FlashScripts.ejectFails); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.kind == .ejectFailed && rig.state.outcome?.isSuccess == true, "written and validated, eject manually")
        }

        named("FlashFlow.testValidationOffAddsNoVerifyAndNotificationsCanBeOff") {
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.options.notifications = false
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.setVerify(false)
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.launcher.launches.first?.argv.contains("--no-verify") == true, "--no-verify is passed")
            suite.expect(rig.state.tracker?.phases.contains { $0.id == .verifying } == false, "no validating phase is drawn")
            suite.expect(rig.notifier.titles.isEmpty, "no notification when the option is off")
        }

        named("FlashFlow.testDecompressFirstStagesARawCopyAndRemovesItAfterwards") {  // M39
            let rig = FlashRig(); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img.gz"), "prepared from a gzip")
            guard let staged = rig.state.image?.stagedPath else { return suite.expect(false, "a raw copy was staged") }
            suite.expect((try? FileManager.default.attributesOfItem(atPath: staged)[.size] as? UInt64) == 4_194_304, "the staged file is the 4 MiB raw image")
            let mode = (try? FileManager.default.attributesOfItem(atPath: staged)[.posixPermissions] as? Int) ?? 0
            suite.expect(mode == 0o600, "owner-only, got \(String(mode, radix: 8))")
            suite.expect(rig.state.image?.compressed == true && rig.state.image?.sha256 == imageSHA, "the SHA-256 is of the decoded image, not the gzip")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.wroteBytes == 4_194_304, "the helper received the 4 MiB from the staged copy")
            suite.expect(!FileManager.default.fileExists(atPath: staged), "the staged copy is deleted afterwards")
            suite.expect(rig.state.tracker?.phases.first?.id == .decompressing, "the progress screen lists a decompressing phase")

            let direct = FlashRig(); defer { direct.cleanup() }
            direct.options.decompressFirst = false
            suite.expect(direct.prepare("image.img.gz"), "prepared")
            suite.expect(direct.state.image?.stagedPath == nil, "decompress-first off: nothing is staged")
            direct.selectAndConfirm()
            direct.coordinator.start()
            suite.expect(FlashRig.waitUntil { direct.state.step == .result } && direct.state.outcome?.wroteBytes == 4_194_304, "and the stream is still decoded on the fly")
        }

        named("FlashFlow.testDriveSourceCheckAlsoCoversTheStagedCopy") {
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.sourceDisks = ["disk9"]
            suite.expect(rig.prepare("image.img.gz"), "prepared")
            suite.expect(rig.state.rows.first?.blockingNotice?.kind == .sourceDrive, "a compressed image on the target is blocked as well")
        }

        named("FlashFlow.testFlashAnotherAndChangeImageClearEverything") {
            let rig = FlashRig(); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            rig.coordinator.reset()
            let s = rig.state
            suite.expect(s.step == .image && s.image == nil && s.rows.isEmpty && s.selectedDrive == nil && s.outcome == nil && s.tracker == nil
                         && s.imageStatus == .none, "back to a clean first step")
            suite.expect(rig.prepare("image.img"), "and a second flash can be prepared")
            rig.coordinator.changeImage()
            suite.expect(rig.state.step == .image && rig.state.image == nil, "changing the image goes back to step one")
        }

        return count
    }
}
