// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.6: the coordinator's restore, clone, multi-target and URL modes, the expand phases in the progress
// tracker, and the exit-9 / exit-10 outcome mapping. The root tool is replaced by a /bin/sh stand-in speaking the
// same JSON lines (as LuskoFlashFlowTests); the real ones are exercised on a test Mac by
// Tests/LuskoFlashRestoreDeviceTests.sh. Every expectation is a literal. Mutation names (R1...) refer to
// Tests/LuskoFlashRestoreMutations.sh.

import CryptoKit
import Foundation

enum RestoreScripts {
    /// Write + verify + expand, then success. Reports what it received on stdin.
    static let expandSuccess = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"write"}'
    f=$(mktemp); cat > "$f"
    n=$(wc -c < "$f" | tr -d ' '); h=$(shasum -a 256 < "$f" | cut -d' ' -f1); rm -f "$f"
    printf '{"v":2,"t":"progress","p":"write","done":%s,"total":%s}\\n' "$n" "$n"
    echo '{"v":2,"t":"phase","p":"verify"}'
    printf '{"v":2,"t":"progress","p":"verify","done":%s,"total":%s}\\n' "$n" "$n"
    echo '{"v":2,"t":"phase","p":"expand"}'
    echo '{"v":2,"t":"progress","p":"expand-fsck","done":500,"total":1000}'
    echo '{"v":2,"t":"progress","p":"expand-resize","done":250,"total":1000}'
    echo '{"v":2,"t":"progress","p":"expand-check","done":1000,"total":1000}'
    echo '{"v":2,"t":"phase","p":"eject"}'
    printf '{"v":2,"t":"result","written":%s,"sha256":"%s","verified":true}\\n' "$n" "$h"
    exit 0
    """

    /// Written and verified, not expanded: `reason` is the `expand_<reason>` code (exit 10).
    static func notExpanded(code: String) -> String {
        """
        echo '{"v":2,"t":"phase","p":"validate"}'
        echo '{"v":2,"t":"phase","p":"write"}'
        f=$(mktemp); cat > "$f"
        n=$(wc -c < "$f" | tr -d ' '); h=$(shasum -a 256 < "$f" | cut -d' ' -f1); rm -f "$f"
        echo '{"v":2,"t":"phase","p":"verify"}'
        echo '{"v":2,"t":"phase","p":"expand"}'
        echo '{"v":2,"t":"phase","p":"eject"}'
        printf '{"v":2,"t":"result","written":%s,"sha256":"%s","verified":true}\\n' "$n" "$h"
        printf '{"v":2,"t":"target","dev":"disk9","state":"notExpanded","code":"\(code)","msg":"Card written and verified, but not expanded.","wrote":%s}\\n' "$n"
        printf '{"v":2,"t":"error","code":"\(code)","msg":"Card written and verified, but not expanded.","wrote":%s}\\n' "$n"
        exit 10
        """
    }

    /// Waits inside the expand step `step` until it is told to stop (exit 6, like the tool's cancel).
    /// It waits in short foreground sleeps: a backgrounded `sleep` outlived the stub, even when the trap killed it (the TERM can
    /// reach the child before it has exec'd).
    static func waitsInExpand(step: String) -> String {
        """
        trap 'echo "{\\"v\\":2,\\"t\\":\\"error\\",\\"code\\":\\"cancelled\\",\\"msg\\":\\"cancelled\\",\\"wrote\\":4194304}"; exit 6' TERM
        echo '{"v":2,"t":"phase","p":"validate"}'
        echo '{"v":2,"t":"phase","p":"write"}'
        cat > /dev/null
        echo '{"v":2,"t":"phase","p":"verify"}'
        echo '{"v":2,"t":"phase","p":"expand"}'
        echo '{"v":2,"t":"progress","p":"\(step)","done":100,"total":1000}'
        for i in {1..600}; do sleep 0.1; done
        """
    }

    /// Two drives: disk9 written and verified, disk8 dropped out (exit 9).
    static let partial = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"write"}'
    cat > /dev/null
    echo '{"v":2,"t":"target","dev":"disk8","state":"failed","code":"io","msg":"the drive was removed","wrote":1048576}'
    echo '{"v":2,"t":"phase","p":"verify"}'
    echo '{"v":2,"t":"phase","p":"eject"}'
    echo '{"v":2,"t":"result","dev":"disk9","written":4194304,"sha256":"ab","verified":true}'
    echo '{"v":2,"t":"error","code":"partial","msg":"1 of 2 drives failed","wrote":1048576}'
    exit 9
    """

    /// Every drive written and verified; one `result` per drive.
    static func allVerified(_ drives: [String], written: Int = 4_194_304) -> String {
        var script = """
        echo '{"v":2,"t":"phase","p":"validate"}'
        echo '{"v":2,"t":"phase","p":"write"}'
        cat > /dev/null
        echo '{"v":2,"t":"phase","p":"verify"}'
        echo '{"v":2,"t":"phase","p":"eject"}'

        """
        for drive in drives {
            script += "echo '{\"v\":2,\"t\":\"result\",\"dev\":\"\(drive)\",\"written\":\(written),\"sha256\":\"ab\",\"verified\":true}'\n"
        }
        return script + "exit 0\n"
    }

    /// A clone: nothing is streamed (the tool reads the source drive); reports the bytes it got on stdin as `written`.
    static let cloneStdinProbe = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"unmount"}'
    echo '{"v":2,"t":"phase","p":"write"}'
    n=$(cat | wc -c | tr -d ' ')
    echo '{"v":2,"t":"phase","p":"verify"}'
    printf '{"v":2,"t":"result","dev":"disk9","written":%s,"sha256":"ab","verified":true}\\n' "$n"
    exit 0
    """

    static let cloneSuccess = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"unmount"}'
    echo '{"v":2,"t":"phase","p":"write"}'
    cat > /dev/null
    echo '{"v":2,"t":"phase","p":"verify"}'
    echo '{"v":2,"t":"phase","p":"eject"}'
    echo '{"v":2,"t":"result","dev":"disk9","written":8000000000,"sha256":"ab","verified":true}'
    exit 0
    """

    static let cloneSourceBusy = """
    echo '{"v":2,"t":"phase","p":"validate"}'
    echo '{"v":2,"t":"phase","p":"unmount"}'
    echo '{"v":2,"t":"error","code":"busy","msg":"disk8 is in use and could not be unmounted","wrote":0}'
    exit 5
    """
}

enum LuskoFlashRestoreTests {
    static let mib = 1_048_576
    static let imageSectors: UInt64 = 32_768   // 16 MiB

    // MARK: fixtures

    /// A 16 MiB MBR image: a FAT boot partition then a 12 MiB ext4 root that ends at the end of the image.
    static func mbrImage(rootLast: Bool = true) -> LuskoFlashSparseSource {
        typealias F = LuskoFlashShrinkFixtures
        return F.mbrImage(parts: [
            F.Part(type: 0x0C, start: 2048, sectors: 6144, probe: nil),
            F.Part(type: 0x83, start: 8192, sectors: 24_576, probe: F.extProbe(blocks: 3072)),
        ], diskSectors: imageSectors)
    }

    /// The same layout under a GPT (backup table in the last 33 sectors).
    static func gptImage() -> LuskoFlashSparseSource {
        typealias F = LuskoFlashShrinkFixtures
        return F.gptImage(parts: [
            F.GPTPart(type: F.fatType, unique: F.uniqueGUID(1), first: 2048, last: 8191, probe: nil),
            F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(2), first: 16_384, last: 32_734, probe: F.extProbe(blocks: 2043)),
        ], diskSectors: imageSectors)
    }

    static func bytes(_ source: LuskoFlashSparseSource) -> Data { source.read(at: 0, count: Int(source.length)) ?? Data() }

    static func feed(_ probe: inout FlashExpandProbe, _ data: Data, chunk: Int) {
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunk, data.count)
            data.subdata(in: offset..<end).withUnsafeBytes { probe.feed($0) }
            offset = end
        }
    }

    static func predict(_ data: Data, chunk: Int) -> FlashExpandPrediction {
        var probe = FlashExpandProbe()
        feed(&probe, data, chunk: chunk)
        return probe.finish()
    }

    /// Writes `pi.img` (+ a tar.xz backup with sidecars) into a fresh folder. `shrunk` goes into `.lusko.json`.
    static func backupFolder(image: LuskoFlashSparseSource, shrunk: Bool, sidecars: Bool = true) -> (dir: String, artifact: String, imageSHA: String)? {
        let dir = LuskoFlashArchiveTests.tempDir("restore")
        let imagePath = dir + "/pi.img"
        guard (try? bytes(image).write(to: URL(fileURLWithPath: imagePath))) != nil,
              let sha = LuskoFlashArchiveTests.sha256(ofFile: imagePath) else { return nil }
        let out = dir + "/pi.tar.xz"
        do {
            if sidecars {
                _ = try BackupArchive.writeWithSidecars(format: .tarXz, imagePath: imagePath, outPath: out, imageSHA256: sha, meta: { artifact in
                    var meta = LuskoFlashArchiveTests.sampleMeta(artifact)
                    meta.shrunk = shrunk
                    return meta
                })
            } else {
                _ = try BackupArchive.write(format: .tarXz, imagePath: imagePath, outPath: out, imageSHA256: sha)
            }
        } catch { return nil }
        return (dir, out, sha)
    }

    static func prepareBackup(_ rig: FlashRig, _ path: String) -> Bool {
        rig.coordinator.chooseBackup(path: path)
        return FlashRig.waitUntil { rig.state.imageStatus == .ready && !rig.state.scanning && !rig.state.rows.isEmpty }
    }

    static func record(exit: Int32, error: (String, String, UInt64)? = nil, result: (UInt64, String, Bool)? = nil,
                       phase: String? = "verify", devices: [FlashDeviceRecord] = [], cancelled: Bool = false) -> FlashRunRecord {
        FlashRunRecord(exitStatus: exit, lastError: error.map { (code: $0.0, message: $0.1, wrote: $0.2) },
                       result: result.map { (written: $0.0, sha256: $0.1, verified: $0.2) }, lastPhase: phase,
                       cancelRequested: cancelled, skipValidationRequested: false, imageBytes: 4_194_304, stderrTail: "",
                       sourceFailure: nil, devices: devices)
    }

    static func device(_ dev: String, written: UInt64 = 4_194_304, verified: Bool = true, completed: Bool = true,
                       failure: (String, String, UInt64)? = nil, notExpanded: String? = nil) -> FlashDeviceRecord {
        var d = FlashDeviceRecord(dev: dev)
        d.written = written; d.verified = verified; d.completed = completed
        if let failure { d.failureCode = failure.0; d.failureMessage = failure.1; d.failureWrote = failure.2 }
        d.notExpandedCode = notExpanded
        return d
    }

    static func jobArgv(_ rig: FlashRig) -> [String] { rig.launcher.launches.first?.argv ?? [] }

    // MARK: cases

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }
        let helper = LuskoFlashFlowTests.helper

        // MARK: progress tracker: the expand phases

        // R5: expand events are per-mille and arrive before the result line while the stage is still "verifying".
        named("ProgressTracker.testExpandEventsGetTheirOwnStageAndPerMilleFraction") {
            var t = FlashProgressTracker(compressedSource: false, verify: true, expand: true)
            t.apply(.phase("write"), now: 0)
            t.apply(.progress(phase: "write", done: 4_194_304, total: 4_194_304), now: 1)
            t.apply(.phase("verify"), now: 2)
            t.apply(.progress(phase: "verify", done: 4_194_304, total: 4_194_304), now: 3)
            suite.expect(t.stage == .verifying && t.fraction == 1 && t.canSkipValidation, "verify is complete and skippable")
            t.apply(.phase("expand"), now: 4)
            suite.expect(t.stage == .expanding && !t.canSkipValidation, "the expand phase is its own stage; validation can no longer be skipped")
            t.apply(.progress(phase: "expand-fsck", done: 250, total: 1000), now: 5)
            suite.expect(t.stage == .expanding && t.fraction == 0.25, "250 of 1000 per mille is a quarter, got \(String(describing: t.fraction))")
            suite.expect(t.statusText == LuskoFlashStrings.expandChecking, "status names the step, got \(t.statusText)")
            t.apply(.progress(phase: "expand-fsck", done: 500, total: 1000), now: 6)
            suite.expect(t.bytesPerSecond == nil && t.etaSeconds == nil, "no byte speed or ETA for per-mille progress")
            t.apply(.progress(phase: "expand-resize", done: 500, total: 1000), now: 7)
            suite.expect(t.expandStep == .growing && t.statusText == LuskoFlashStrings.expandGrowing && t.fraction == 0.5, "growing the filesystem")
            t.apply(.progress(phase: "expand-check", done: 1000, total: 1000), now: 8)
            suite.expect(t.expandStep == .checkingResult && t.statusText == LuskoFlashStrings.expandCheckingResult && t.fraction == 1, "checking the result")
            t.apply(.phase("eject"), now: 9)
            suite.expect(t.stage == .finishing && t.expandStep == nil, "eject leaves the expand stage")
            t.apply(.result(written: 4_194_304, sha256: "ab", verified: true), now: 10)
            suite.expect(t.stage == .finished && t.phases.allSatisfy { $0.state == .done }, "and the run finishes with every row done")
        }

        // The very first expand event may be a progress line (no preceding `phase expand` seen yet).
        named("ProgressTracker.testExpandProgressAloneEntersTheStageAndNeverTouchesTheVerifyBar") {
            var t = FlashProgressTracker(compressedSource: false, verify: true, expand: true)
            t.apply(.phase("verify"), now: 0)
            t.apply(.progress(phase: "verify", done: 1_000_000, total: 4_000_000), now: 1)
            t.apply(.progress(phase: "expand-resize", done: 300, total: 1000), now: 2)
            suite.expect(t.stage == .expanding, "a lone expand-resize line enters the expand stage, got \(t.stage)")
            suite.expect(t.fraction == 0.3, "its fraction is 0.3, not the verify bar's 0.25 or a 300/4000000 sliver, got \(String(describing: t.fraction))")
        }

        named("ProgressTracker.testPhaseRowsListGrowingOnlyWhenRequestedAndCancelIsOffDuringTheResize") {
            let plain = FlashProgressTracker(compressedSource: false, verify: true)
            suite.expect(plain.phases.map(\.id) == [.flashing, .verifying, .finishing], "no expand row by default, got \(plain.phases.map(\.id))")
            var grown = FlashProgressTracker(compressedSource: true, verify: true, expand: true)
            suite.expect(grown.phases.map(\.id) == [.decompressing, .flashing, .verifying, .expanding, .finishing], "the expand row sits after validating")
            grown.apply(.phase("expand"), now: 0)
            suite.expect(grown.phases.map(\.state) == [.done, .done, .done, .active, .pending], "earlier rows done, expand active, got \(grown.phases.map(\.state))")
            grown.apply(.progress(phase: "expand-fsck", done: 1, total: 1000), now: 1)
            suite.expect(grown.canCancel, "Cancel is allowed while the filesystem is being checked")
            grown.apply(.progress(phase: "expand-resize", done: 1, total: 1000), now: 2)
            suite.expect(!grown.canCancel, "and disabled while the filesystem resizes (design §4 step 4)")
            grown.apply(.progress(phase: "expand-check", done: 1, total: 1000), now: 3)
            suite.expect(grown.canCancel, "and allowed again afterwards")
            suite.expect(FlashProgressTracker(compressedSource: false, verify: true, expand: true) != FlashProgressTracker(compressedSource: false, verify: true),
                         "the expand flag is part of the tracker's identity")
        }

        // MARK: outcomes: exit 10 and exit 9

        // R6
        named("Outcomes.testExit10IsWrittenAndVerifiedNotExpandedWithTheMachineReadableReason") {
            let run = record(exit: 10, error: ("expand_notExt", "Card written and verified, but not expanded.", 4_194_304),
                             result: (4_194_304, "ab", true), phase: "expand")
            let o = FlashOutcomes.map(run, driveLabel: "SanDisk Ultra, 31.9 GB")
            suite.expect(o.kind == .notExpanded && o.isSuccess, "exit 10 is a success-with-a-warning, got \(o.kind)")
            suite.expect(o.verified && o.wroteBytes == 4_194_304 && !o.driveMayBeDamaged && !o.needsAttention, "validated, nothing damaged")
            suite.expect(o.expandCode == "expand_notExt", "the code is kept for the UI, got \(String(describing: o.expandCode))")
            suite.expect(o.title == "Flash complete, but the partition was not grown", "title, got \(o.title)")
            suite.expect(o.detail.contains("last partition is not ext2, ext3 or ext4"), "the reason is in plain words, got \(o.detail)")
            let bad = FlashOutcomes.map(record(exit: 10, error: ("expand_tableReadback", "x", 4_194_304), result: (4_194_304, "ab", true), phase: "expand"),
                                        driveLabel: "x")
            suite.expect(bad.kind == .notExpanded && bad.needsAttention && bad.driveMayBeDamaged, "a table that did not read back needs a look")
            let ejected = FlashOutcomes.map(record(exit: 10, error: ("expand_notExt", "Card written and verified, but not expanded. The drive could not be ejected either.", 4_194_304),
                                                   result: (4_194_304, "ab", true), phase: "eject"), driveLabel: "x")
            suite.expect(ejected.detail.contains("could not be ejected"), "an eject failure on top is mentioned, got \(ejected.detail)")
            let cancelled = FlashOutcomes.map(record(exit: 10, error: ("expand_cancelled", "x", 4_194_304), result: (4_194_304, "ab", true),
                                                     phase: "expand", cancelled: true), driveLabel: "x")
            suite.expect(cancelled.kind == .notExpanded, "a cancel during the expand still reports what is on the drive, got \(cancelled.kind)")
        }

        named("Outcomes.testEveryOneOfTheTwentyExpandReasonsHasItsOwnClearMessage") {
            let all = FlashExpandReason.allCases
            suite.expect(all.count == 20, "the tool has 20 reasons, got \(all.count)")
            let details = all.map { FlashExpandNotices.entry($0).detail }
            suite.expect(Set(details).count == 20, "every reason has its own wording")
            suite.expect(details.allSatisfy { $0.contains("written") && $0.hasSuffix(".") }, "each says the drive was written and ends as a sentence")
            for reason in all {
                suite.expect(FlashExpandNotices.reason(forCode: reason.code) == reason, "\(reason.code) maps back to its reason")
                suite.expect(FlashExpandNotices.entry(forCode: reason.code) == FlashExpandNotices.entry(reason), "\(reason.code) maps to its message")
            }
            let attention = Set(all.filter { FlashExpandNotices.entry($0).needsAttention })
            suite.expect(attention == [.identity, .tableWrite, .tableReadback, .postCheck, .sync], "only these leave the drive in a state worth checking, got \(attention)")
            let unknown = FlashExpandNotices.entry(forCode: "expand_somethingNew")
            suite.expect(unknown.detail.contains("expand_somethingNew") && !unknown.needsAttention, "an unknown code is still explained")
            suite.expect(FlashExpandNotices.reason(forCode: "io") == nil, "a non-expand code is not an expand reason")
        }

        // R8
        named("Outcomes.testPartialExit9NamesTheFailedDriveAndKeepsTheOthersGood") {
            let run = record(exit: 9, error: ("partial", "1 of 3 drives failed", 1_048_576), result: (4_194_304, "ab", true), phase: "eject",
                             devices: [device("disk8", written: 0, verified: false, completed: false, failure: ("io", "the drive was removed", 1_048_576)),
                                       device("disk9"), device("disk7")])
            let labels = ["disk7": "Stick A, 32 GB", "disk8": "Stick B, 32 GB", "disk9": "Stick C, 32 GB"]
            let o = FlashOutcomes.map(run, driveLabel: "3 drives", driveLabels: labels, expectedDevices: ["disk9", "disk8", "disk7"])
            suite.expect(o.kind == .partial && !o.isSuccess, "exit 9 is its own outcome and not a success, got \(o.kind)")
            suite.expect(o.title == "2 of 3 drives were written", "title, got \(o.title)")
            suite.expect(o.detail.contains("Stick B, 32 GB") && !o.detail.contains("Stick A"), "the failed drive is named, got \(o.detail)")
            suite.expect(o.driveMayBeDamaged, "the failed drive is partly written")
            suite.expect(o.devices.map(\.dev) == ["disk9", "disk8", "disk7"], "one row per drive in selection order, got \(o.devices.map(\.dev))")
            suite.expect(o.devices.map(\.state) == [.verified, .failed, .verified], "the others finished, got \(o.devices.map(\.state))")
            suite.expect(o.devices[1].detail.contains("the drive was removed") && o.devices[1].detail.contains("partly written"), "the failure and its consequence, got \(o.devices[1].detail)")
            suite.expect(o.devices[0].label == "Stick C, 32 GB", "labels come from the map")
        }

        named("Outcomes.testMultiTargetSuccessAndNotExpandedListEveryDrive") {
            let ok = FlashOutcomes.map(record(exit: 0, result: (4_194_304, "ab", true), phase: "eject", devices: [device("disk9"), device("disk8", verified: false)]),
                                       driveLabel: "2 drives", driveLabels: [:], expectedDevices: ["disk9", "disk8"])
            suite.expect(ok.kind == .success && ok.devices.map(\.state) == [.verified, .written], "validated and unvalidated drives are told apart, got \(ok.devices.map(\.state))")
            let grown = FlashOutcomes.map(
                record(exit: 10, error: ("expand_notExt", "x", 4_194_304), result: (4_194_304, "ab", true), phase: "expand",
                       devices: [device("disk9"), device("disk8", notExpanded: "expand_notExt")]),
                driveLabel: "2 drives", driveLabels: [:], expectedDevices: ["disk9", "disk8"])
            suite.expect(grown.kind == .notExpanded && grown.devices.map(\.state) == [.verified, .notExpanded], "the drive that was not grown is marked, got \(grown.devices.map(\.state))")
            let silent = FlashOutcomes.map(record(exit: 6, error: ("cancelled", "x", 0)), driveLabel: "x", driveLabels: [:], expectedDevices: ["disk9", "disk8"])
            suite.expect(silent.devices.map(\.state) == [.unknown, .unknown], "a drive the tool never mentioned is 'unknown', not 'fine'")
            let single = FlashOutcomes.map(record(exit: 0, result: (4_194_304, "ab", true)), driveLabel: "x", driveLabels: [:], expectedDevices: ["disk9"])
            suite.expect(single.devices.isEmpty, "a single drive carries no per-drive list")
        }

        named("Outcomes.testACloneThatCannotReleaseItsSourceSaysSoAndWritesNothing") {
            let o = FlashOutcomes.map(record(exit: 5, error: ("busy", "disk8 is in use and could not be unmounted", 0), phase: "unmount"), driveLabel: "x")
            suite.expect(o.kind == .failed && o.detail.hasPrefix(LuskoFlashStrings.sourceBusy) && !o.detail.contains("stopped responding")
                         && o.detail.contains("Nothing was written") && !o.driveMayBeDamaged,
                         "busy source, got \(o.detail)")
            let named = FlashOutcomes.map(record(exit: 3, error: ("boot", "disk3 was refused: boot", 0), phase: "validate"), driveLabel: "2 drives",
                                          driveLabels: ["disk3": "Boot Stick, 32 GB"])
            suite.expect(named.detail.hasPrefix("Boot Stick, 32 GB was refused."), "a multi-target refusal names the drive, got \(named.detail)")
        }

        // MARK: session

        // R9
        named("FlashSession.testMultiTargetRecordsEachDrivesResultAndFailure") {
            typealias M = LuskoFlashFlowTests
            let launcher = FlashStandInLauncher(script: RestoreScripts.partial)
            var j = M.job(path: LuskoFlashSourcesTests.path("image.img"))
            j.args = FlashWriteArgs(targets: [FlashTarget(device: "disk9", registryID: 11, mediaBytes: 31_914_983_424),
                                              FlashTarget(device: "disk8", registryID: 12, mediaBytes: 31_914_983_424)],
                                    size: 4_194_304, sha256: LuskoFlashFlowTests.imageSHA, verify: true, protocolVersion: 2)
            guard let outer = M.runSession(FlashSession(job: j, launcher: launcher) { _ in }), let r = outer else { return suite.expect(false, "finished") }
            let expected = ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", helper, "write", "--target", "disk9:11:31914983424",
                            "--target", "disk8:12:31914983424", "--size", "4194304", "--sha256", LuskoFlashFlowTests.imageSHA, "--protocol", "2"]
            suite.expect(launcher.launches.first?.argv == expected, "two --target arguments in order, got \(launcher.launches.first?.argv ?? [])")
            suite.expect(r.exitStatus == 9, "exit 9")
            suite.expect(r.devices.map(\.dev) == ["disk8", "disk9"], "devices in first-mention order, got \(r.devices.map(\.dev))")
            guard r.devices.count == 2, r.devices[0].dev == "disk8" else { return }
            suite.expect(r.devices[0].failureCode == "io" && r.devices[0].failureWrote == 1_048_576 && r.devices[0].failureMessage == "the drive was removed",
                         "the failure is recorded with what was written")
            suite.expect(r.devices[1].completed && r.devices[1].verified && r.devices[1].written == 4_194_304 && r.devices[1].failureCode == nil, "the other drive finished")
            let o = FlashOutcomes.map(r, driveLabel: "2 drives", driveLabels: ["disk9": "A", "disk8": "B"], expectedDevices: ["disk9", "disk8"])
            suite.expect(o.kind == .partial && o.devices.map(\.state) == [.verified, .failed], "and maps to a partial outcome, got \(o.kind) \(o.devices.map(\.state))")
        }

        // R14
        named("FlashSession.testACloneJobUsesTheCloneVerbAndStreamsNothing") {
            let clone = FlashCloneArgs(source: FlashTarget(device: "disk8", registryID: 8, mediaBytes: 8_000_000_000),
                                       targets: [FlashTarget(device: "disk9", registryID: 11, mediaBytes: 31_914_983_424)], verify: true, protocolVersion: 2)
            let launcher = FlashStandInLauncher(script: RestoreScripts.cloneStdinProbe)
            let job = FlashJob.clone(clone, helperPath: helper, driveLabel: "Source → Target")
            guard let outer = LuskoFlashFlowTests.runSession(FlashSession(job: job, launcher: launcher) { _ in }), let r = outer else {
                return suite.expect(false, "finished")
            }
            let expected = ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", helper, "clone", "--source", "disk8:8:8000000000",
                            "--target", "disk9:11:31914983424", "--protocol", "2"]
            suite.expect(launcher.launches.first?.argv == expected, "the clone line, got \(launcher.launches.first?.argv ?? [])")
            suite.expect(launcher.launches.first?.environment["LUSKO_FLASH_ACTION"] == "clone"
                         && launcher.launches.first?.environment["LUSKO_FLASH_DRIVE"] == "Source → Target", "the password dialog says clone")
            suite.expect(r.devices.first?.written == 0, "the tool was sent no image on stdin, got \(String(describing: r.devices.first?.written))")
            suite.expect(r.sourceFailure == nil && r.exitStatus == 0, "and nothing failed while 'streaming' an image that does not exist")
            let noVerify = FlashCloneArgs(source: clone.source, targets: clone.targets, verify: false, protocolVersion: 2)
            let l2 = FlashStandInLauncher(script: RestoreScripts.cloneSuccess)
            _ = LuskoFlashFlowTests.runSession(FlashSession(job: FlashJob.clone(noVerify, helperPath: helper, driveLabel: "x"), launcher: l2) { _ in })
            suite.expect(Array(l2.launches.first?.argv.suffix(4) ?? []) == ["disk9:11:31914983424", "--no-verify", "--protocol", "2"],
                         "--no-verify reaches a clone, got \(l2.launches.first?.argv.suffix(4) ?? [])")
        }

        named("FlashSession.testExpandIsTheLastFlagBeforeProtocolAndNeverMeetsNoVerify") {
            var j = LuskoFlashFlowTests.job(path: LuskoFlashSourcesTests.path("image.img"))
            j.args.expand = true
            let launcher = FlashStandInLauncher(script: FlashScripts.success)
            _ = LuskoFlashFlowTests.runSession(FlashSession(job: j, launcher: launcher) { _ in })
            let argv = launcher.launches.first?.argv ?? []
            suite.expect(Array(argv.suffix(3)) == ["--expand", "--protocol", "2"], "got \(argv.suffix(3))")
            suite.expect(FlashProtocol.parse(argv: [helper] + Array(argv.dropFirst(7))) == .write(j.args), "and the tool's own parser reads it back as the same job")
            suite.expect(FlashProtocol.parse(argv: [helper, "write", "--target", "disk9:1:2", "--size", "1", "--sha256", String(repeating: "a", count: 64),
                                                    "--no-verify", "--expand", "--protocol", "2"]) != .write(j.args), "the tool refuses --expand --no-verify")
            if case .usage = FlashProtocol.parse(argv: [helper, "write", "--target", "disk9:1:2", "--size", "1", "--sha256", String(repeating: "a", count: 64),
                                                        "--no-verify", "--expand", "--protocol", "2"]) {} else { suite.expect(false, "that is a usage error") }
        }

        // MARK: expand offer (pure)

        // R4
        named("ExpandOffer.testTableOfWhenTheCheckboxIsShownAndTicked") {
            let shrunk = LuskoFlashArchiveTests.sampleMeta(BackupArtifact(path: "", format: .tarXz, bytes: 1, artifactSHA256: "a", imageSHA256: "b", imageBytes: 1))
            var shrunkMeta = shrunk; shrunkMeta.shrunk = true
            let big: UInt64 = 32_000_000_000, image: UInt64 = 16 << 20
            func offer(_ meta: BackupMeta?, _ prediction: FlashExpandPrediction?, target: UInt64? = big, helper: Bool = true, verify: Bool = true) -> FlashExpandOffer {
                RestoreExpandDecision.offer(meta: meta, prediction: prediction, imageBytes: image, smallestTargetBytes: target, helperCanExpand: helper, verify: verify)
            }
            suite.expect(offer(shrunkMeta, .growable(nearEnd: false)) == FlashExpandOffer(available: true, defaultOn: true, notice: nil), "a shrunk backup defaults on")
            suite.expect(offer(shrunk, .growable(nearEnd: true)) == FlashExpandOffer(available: true, defaultOn: true, notice: nil), "a root ending at the image end defaults on")
            suite.expect(offer(shrunk, .growable(nearEnd: false)) == FlashExpandOffer(available: true, defaultOn: false, notice: nil), "a growable root that leaves a gap is offered but not ticked")
            suite.expect(offer(nil, .growable(nearEnd: true)).available, "a plain image with no sidecar is offered too")
            suite.expect(offer(shrunkMeta, nil) == .hidden, "before the image has been read: hidden")
            suite.expect(offer(shrunkMeta, .growable(nearEnd: true), target: nil).available, "before a drive is chosen it is offered")
            let same = offer(shrunkMeta, .growable(nearEnd: true), target: image)
            suite.expect(!same.available && same.notice?.kind == .shrunkWithoutExpand && same.notice?.detail.contains("not larger than the image") == true,
                         "a drive that is not larger gives nothing to grow, and a shrunk backup says so, got \(same)")
            suite.expect(!offer(shrunkMeta, .growable(nearEnd: true), target: image + 512 * 1024).available, "less than 1 MiB of room is nothing to grow")
            let large = offer(shrunkMeta, .growable(nearEnd: true), target: image + (1 << 20))
            suite.expect(large.available, "1 MiB of room is enough to be offered")
            let noHelper = offer(shrunkMeta, .growable(nearEnd: true), helper: false)
            suite.expect(!noHelper.available && noHelper.notice?.detail.contains("filesystem tools are not installed") == true, "no tools in the bundle, got \(noHelper)")
            let noVerify = offer(shrunkMeta, .growable(nearEnd: true), verify: false)
            suite.expect(!noVerify.available && noVerify.notice?.detail.contains("needs the write to be validated") == true, "validation off, got \(noVerify)")
            let fat = offer(shrunkMeta, .notGrowable(.notExt))
            suite.expect(!fat.available && fat.notice?.detail.contains("its last partition is not ext2, ext3 or ext4") == true, "an image that cannot grow explains why, got \(fat)")
            suite.expect(offer(shrunk, .notGrowable(.notExt)) == FlashExpandOffer(available: false, defaultOn: false, notice: nil), "an ordinary image that cannot grow is just not offered")
            suite.expect(offer(nil, .notGrowable(.noTable)).notice == nil, "and says nothing")
        }

        // MARK: the probe predicts what the tool will do

        named("ExpandProbe.testPredictionEqualsTheToolsDecisionForEveryLayout") {
            let card: UInt64 = 31_914_983_424
            func verdict(_ source: LuskoFlashSparseSource) -> String {
                switch FlashExpand.decide(written: source, imageBytes: source.length, deviceBytes: card, deviceBlockSize: 512) {
                case .grow: return "grow"
                case .nothingToGrow: return "nothing"
                case .skip(let reason): return "skip:\(reason.rawValue)"
                }
            }
            func predicted(_ source: LuskoFlashSparseSource) -> String {
                switch predict(bytes(source), chunk: 1 << 20) {
                case .growable: return "grow"
                case .notGrowable(let reason): return "skip:\(reason.rawValue)"
                }
            }
            typealias F = LuskoFlashShrinkFixtures
            let fatOnly = F.mbrImage(parts: [F.Part(type: 0x0C, start: 2048, sectors: 30_720, probe: nil)], diskSectors: imageSectors)
            let extFirst = F.mbrImage(parts: [F.Part(type: 0x83, start: 2048, sectors: 6144, probe: F.extProbe(blocks: 768)),
                                              F.Part(type: 0x0C, start: 8192, sectors: 24_576, probe: nil)], diskSectors: imageSectors)
            let logical = F.mbrImage(parts: [F.Part(type: 0x05, start: 2048, sectors: 30_720, probe: nil)], diskSectors: imageSectors)
            let blank = LuskoFlashSparseSource(length: UInt64(mib))
            let cases: [(String, LuskoFlashSparseSource, String)] = [
                ("mbr ext last", mbrImage(), "grow"), ("gpt ext last", gptImage(), "grow"), ("fat only", fatOnly, "skip:notExt"),
                ("ext not last", extFirst, "skip:rootNotLast"), ("extended", logical, "skip:unsupportedLayout"), ("blank", blank, "skip:noTable")]
            for (name, image, want) in cases {
                suite.expect(verdict(image) == want, "\(name): the tool decides \(want), got \(verdict(image))")
                suite.expect(predicted(image) == want, "\(name): the app predicts \(want), got \(predicted(image))")
            }
            suite.expect(predict(bytes(mbrImage()), chunk: 1 << 20) == .growable(nearEnd: true), "the MBR image's root ends at the image end")
            suite.expect(predict(bytes(gptImage()), chunk: 1 << 20) == .growable(nearEnd: true), "the GPT image's root ends 33 sectors before the end")
        }

        named("ExpandProbe.testTheChunkSizeThePassUsesDoesNotChangeThePrediction") {
            for chunk in [4096, 65_535, 65_536, 65_537, 1_000_003, 3 << 20] {
                suite.expect(predict(bytes(mbrImage()), chunk: chunk) == .growable(nearEnd: true), "MBR with \(chunk)-byte chunks")
                suite.expect(predict(bytes(gptImage()), chunk: chunk) == .growable(nearEnd: true), "GPT with \(chunk)-byte chunks")
            }
            // an old-style layout: the ext partition starts at sector 63, inside the 64 KiB head
            typealias F = LuskoFlashShrinkFixtures
            let old = F.mbrImage(parts: [F.Part(type: 0x83, start: 63, sectors: 8000, probe: F.extProbe(blocks: 500))], diskSectors: 8063)
            suite.expect(predict(bytes(old), chunk: 4096) == .growable(nearEnd: true), "a partition that starts inside the head is read from it")
            suite.expect(predict(Data(), chunk: 4096) == .notGrowable(.imageUnaligned), "an empty stream is not growable")
        }

        // MARK: restore through the coordinator

        // R1 (B13 at the coordinator): a damaged backup never reaches a prompt or a drive scan
        named("FlashRestore.testADamagedBackupIsRefusedBeforeAnyDriveOrPrompt") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "backup fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            try? "\(String(repeating: "0", count: 64))  pi.tar.xz\n".write(toFile: folder.artifact + ".sha256", atomically: true, encoding: .utf8)
            let rig = FlashRig(expandCapable: true); defer { rig.cleanup() }
            rig.coordinator.chooseBackup(path: folder.artifact)
            suite.expect(FlashRig.waitUntil { if case .failed = rig.state.imageStatus { return true }; return false }, "the pre-pass fails")
            if case .failed(let why) = rig.state.imageStatus {
                suite.expect(why.contains("The backup file is damaged") && why.contains(".sha256"), "in plain words, got \(why)")
            }
            suite.expect(rig.state.step == .image && rig.state.image == nil && rig.state.kind == .restore, "the flow stays on the first step")
            suite.expect(rig.runner.calls.isEmpty && rig.launcher.launches.isEmpty && rig.dissenter.targets.isEmpty, "no drive was listed, no mount dissent, no password asked")
            // the .lusko.json disagreeing is just as fatal
            try? FileManager.default.removeItem(atPath: folder.artifact + ".sha256")
            var meta = LuskoFlashArchiveTests.sampleMeta(BackupArtifact(path: "", format: .tarXz, bytes: 1, artifactSHA256: "", imageSHA256: String(repeating: "1", count: 64), imageBytes: 16 << 20))
            meta.shrunk = true
            try? JSONEncoder().encode(meta).write(to: URL(fileURLWithPath: folder.artifact + ".lusko.json"))
            rig.coordinator.chooseBackup(path: folder.artifact)
            suite.expect(FlashRig.waitUntil { if case .failed(let why) = rig.state.imageStatus { return why.contains(".lusko.json") }; return false }, "a wrong .lusko.json refuses too")
            suite.expect(rig.runner.calls.isEmpty, "still no drive was listed")
        }

        named("FlashRestore.testAVerifiedShrunkBackupOffersAndDefaultsTheExpandOption") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "backup fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            let rig = FlashRig(expandCapable: true); defer { rig.cleanup() }
            suite.expect(prepareBackup(rig, folder.artifact), "the backup is read and the drives are listed")
            let s = rig.state
            suite.expect(s.kind == .restore && s.image?.restore?.checksum == .verified && s.image?.restore?.meta?.shrunk == true, "verified, shrunk, kind restore")
            suite.expect(s.image?.sha256 == folder.imageSHA && s.image?.bytes == 16 << 20, "the hash is of the decoded image, not the archive")
            suite.expect(s.image?.notices.contains { $0.kind == .noChecksumFile } == false, "a verified backup has no 'no checksum' notice")
            suite.expect(s.expandOffer == FlashExpandOffer(available: true, defaultOn: true, notice: nil) && s.expandOn, "the grow option is offered and on")
            rig.coordinator.setExpand(false)
            suite.expect(rig.state.expandOffer.available && !rig.state.expandOn, "the owner can untick it")
            rig.coordinator.setExpand(true)
            suite.expect(rig.state.expandOn, "and tick it again")
        }

        named("FlashRestore.testNoSidecarsIsANoticeNotAnErrorAndARepairedBackupIsFlagged") {
            guard let plain = backupFolder(image: mbrImage(), shrunk: false, sidecars: false) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(plain.dir) }
            let rig = FlashRig(expandCapable: true); defer { rig.cleanup() }
            suite.expect(prepareBackup(rig, plain.artifact), "prepared without sidecars")
            suite.expect(rig.state.image?.restore == FlashRestoreInfo(checksum: .absent, meta: nil), "no checksum file")
            suite.expect(rig.state.image?.notices.contains { $0.kind == .noChecksumFile && $0.severity == .warning } == true, "shown as a warning")
            suite.expect(rig.state.expandOffer.available && rig.state.expandOn, "a whole-card backup (root at the end) still defaults to growing")
            guard let repaired = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(repaired.dir) }
            var meta = LuskoFlashArchiveTests.sampleMeta(BackupArtifact(path: "", format: .tarXz, bytes: 1,
                artifactSHA256: LuskoFlashArchiveTests.sha256(ofFile: repaired.artifact) ?? "", imageSHA256: repaired.imageSHA, imageBytes: 16 << 20))
            meta.repaired = true
            try? BackupSidecars.write(artifactPath: repaired.artifact, meta: meta)
            let rig2 = FlashRig(expandCapable: true); defer { rig2.cleanup() }
            suite.expect(prepareBackup(rig2, repaired.artifact), "prepared")
            suite.expect(rig2.state.image?.notices.map(\.kind) == [.backupRepaired], "the repair is surfaced, got \(String(describing: rig2.state.image?.notices.map(\.kind)))")
        }

        // R2 / R3
        named("FlashRestore.testExpandIsPassedToTheToolAfterValidationAndTheTrackerShowsIt") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            let rig = FlashRig(script: RestoreScripts.expandSuccess, expandCapable: true); defer { rig.cleanup() }
            suite.expect(prepareBackup(rig, folder.artifact), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            let argv = jobArgv(rig)
            suite.expect(Array(argv.suffix(3)) == ["--expand", "--protocol", "2"] && !argv.contains("--no-verify"), "--expand reaches the tool, validated, got \(argv.suffix(4))")
            suite.expect(rig.state.tracker?.expand == true && rig.state.tracker?.phases.map(\.id) == [.decompressing, .flashing, .verifying, .expanding, .finishing],
                         "the progress screen lists a growing row")
            suite.expect(rig.state.outcome?.kind == .success && rig.state.outcome?.verified == true, "and the run is a success")
            suite.expect(argv.contains(folder.imageSHA) && argv.contains("16777216"), "size and SHA-256 are those of the decoded image")
        }

        named("FlashRestore.testExpandIsNeverSentWithoutValidationOrWhenUntickedOrWithoutRoom") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            let noVerify = FlashRig(expandCapable: true); defer { noVerify.cleanup() }
            suite.expect(prepareBackup(noVerify, folder.artifact), "prepared")
            noVerify.selectAndConfirm()
            noVerify.coordinator.setVerify(false)
            suite.expect(!noVerify.state.expandOffer.available && !noVerify.state.expandOn, "validation off hides the option")
            noVerify.coordinator.start()
            suite.expect(FlashRig.waitUntil { noVerify.state.step == .result }, "ends")
            suite.expect(jobArgv(noVerify).contains("--no-verify") && !jobArgv(noVerify).contains("--expand"), "no --expand next to --no-verify, got \(jobArgv(noVerify).suffix(4))")
            suite.expect(noVerify.state.tracker?.expand == false, "and no growing row")

            let unticked = FlashRig(expandCapable: true); defer { unticked.cleanup() }
            suite.expect(prepareBackup(unticked, folder.artifact), "prepared")
            unticked.coordinator.setExpand(false)
            unticked.selectAndConfirm()
            unticked.coordinator.start()
            suite.expect(FlashRig.waitUntil { unticked.state.step == .result }, "ends")
            suite.expect(!jobArgv(unticked).contains("--expand"), "unticked: no --expand")

            let tiny = FlashRig(stickBytes: 16 << 20, expandCapable: true); defer { tiny.cleanup() }
            suite.expect(prepareBackup(tiny, folder.artifact), "prepared")
            tiny.selectAndConfirm()
            tiny.coordinator.start()
            suite.expect(FlashRig.waitUntil { tiny.state.step == .result }, "ends")
            suite.expect(!jobArgv(tiny).contains("--expand"), "a drive exactly the image's size: nothing to grow, no --expand")

            let bare = FlashRig(expandCapable: false); defer { bare.cleanup() }
            suite.expect(prepareBackup(bare, folder.artifact), "prepared")
            suite.expect(!bare.state.expandOffer.available && bare.state.expandOffer.notice?.kind == .shrunkWithoutExpand, "without the filesystem tools the option is hidden and a shrunk backup says why")
            bare.selectAndConfirm()
            bare.coordinator.start()
            suite.expect(FlashRig.waitUntil { bare.state.step == .result }, "ends")
            suite.expect(!jobArgv(bare).contains("--expand"), "no tools, no --expand")
        }

        named("FlashRestore.testExit10EndsAsNotExpandedWithTheReasonAndStaysAGreenStep") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            let rig = FlashRig(script: RestoreScripts.notExpanded(code: "expand_resize"), expandCapable: true); defer { rig.cleanup() }
            suite.expect(prepareBackup(rig, folder.artifact), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            let o = rig.state.outcome
            suite.expect(o?.kind == .notExpanded && o?.expandCode == "expand_resize" && o?.verified == true, "exit 10 / expand_resize, validated, got \(String(describing: o?.kind))")
            suite.expect(o?.detail.contains("filesystem could not be grown") == true, "with the reason in words, got \(String(describing: o?.detail))")
            suite.expect(FlashStepIndicator.marks(for: rig.state).last == .done, "the Write step is not marked failed: the image is on the drive")
            suite.expect(rig.notifier.titles == ["Flash complete, but the partition was not grown"], "and the notification says so, got \(rig.notifier.titles)")
        }

        named("FlashRestore.testCancelIsIgnoredWhileTheFilesystemResizesButNotWhileItIsChecked") {
            guard let folder = backupFolder(image: mbrImage(), shrunk: true) else { return suite.expect(false, "fixture") }
            defer { LuskoFlashArchiveTests.remove(folder.dir) }
            let rig = FlashRig(script: RestoreScripts.waitsInExpand(step: "expand-resize"), expandCapable: true); defer { rig.cleanup() }
            suite.expect(prepareBackup(rig, folder.artifact), "prepared")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.tracker?.expandStep == .growing }, "the resize is running")
            rig.coordinator.cancel()
            Thread.sleep(forTimeInterval: 0.4)
            suite.expect(rig.state.step == .progress && !rig.state.cancelling, "Cancel does nothing during the resize")
            rig.coordinator.cancel(force: true)
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the quit gate's forced cancel still stops the run")

            let checking = FlashRig(script: RestoreScripts.waitsInExpand(step: "expand-fsck"), expandCapable: true); defer { checking.cleanup() }
            suite.expect(prepareBackup(checking, folder.artifact), "prepared")
            checking.selectAndConfirm()
            checking.coordinator.start()
            suite.expect(FlashRig.waitUntil { checking.state.tracker?.expandStep == .checking }, "the pre-check is running")
            checking.coordinator.cancel()
            suite.expect(checking.state.cancelling, "Cancel is accepted while only checking")
            suite.expect(FlashRig.waitUntil { checking.state.step == .result }, "and ends the run")
        }

        // MARK: clone

        // R11 / R17
        named("FlashClone.testSourceListThenTargetsThenOnePromptRunWithoutAnImage") {
            let rig = FlashRig(script: RestoreScripts.cloneSuccess, extraSticks: [("disk8", 8_000_000_000), ("disk7", 4_000_000_000)]); defer { rig.cleanup() }
            rig.coordinator.beginClone()
            suite.expect(FlashRig.waitUntil { !rig.state.sourceRows.isEmpty && !rig.state.scanning }, "the drives that can be copied are listed")
            suite.expect(rig.state.kind == .clone && rig.state.step == .image && Set(rig.state.sourceRows.map(\.id)) == ["disk7", "disk8", "disk9"],
                         "source list, got \(rig.state.sourceRows.map(\.id))")
            suite.expect(rig.state.sourceRows.allSatisfy(\.isSelectable), "every external drive can be a source")
            rig.coordinator.chooseCloneSource(drive: "disk8")
            suite.expect(FlashRig.waitUntil { rig.state.step == .drive && !rig.state.rows.isEmpty && !rig.state.scanning }, "the target list appears")
            let rows = Dictionary(uniqueKeysWithValues: rig.state.rows.map { ($0.id, $0) })
            suite.expect(rows["disk8"]?.blockingNotice?.kind == .cloneSource, "the source is listed but blocked as a target")
            suite.expect(rows["disk7"]?.blockingNotice?.kind == .tooSmall, "a smaller drive cannot hold the source, got \(String(describing: rows["disk7"]?.blockingNotice))")
            suite.expect(rows["disk9"]?.isSelectable == true, "a larger drive can")
            rig.coordinator.select(drive: "disk8")
            rig.coordinator.proceedToConfirm()
            suite.expect(rig.state.step == .drive && rig.state.selectedDrives.isEmpty, "the source cannot be selected as a target")
            rig.selectAndConfirm("disk9")
            suite.expect(rig.state.step == .confirm && Set(rig.dissenter.targets) == ["disk9", "disk8"], "mount dissent covers the target and the source, got \(rig.dissenter.targets)")
            suite.expect(rig.launcher.launches.isEmpty, "nothing launched yet")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            let launch = rig.launcher.launches.first
            suite.expect(rig.launcher.launches.count == 1, "exactly one password prompt")
            suite.expect(launch?.argv == ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/bin/sh", "clone",
                                          "--source", "disk8:4294972000:8000000000", "--target", "disk9:4294971234:31914983424", "--protocol", "2"],
                         "the clone line, got \(launch?.argv ?? [])")
            suite.expect(launch?.environment["LUSKO_FLASH_ACTION"] == "clone", "the dialog is the clone dialog")
            suite.expect(rig.state.outcome?.kind == .success && rig.state.outcome?.wroteBytes == 8_000_000_000, "success, the whole source written")
            suite.expect(rig.state.tracker?.compressedSource == false && rig.state.tracker?.expand == false, "no decompress row, no growing row")
            suite.expect(rig.state.activeLabel == "Stick disk8, 8 GB → SanDisk Ultra, 31.9 GB", "the result names both ends, got \(String(describing: rig.state.activeLabel))")
        }

        // R11
        named("FlashClone.testTheSourceIsNeverATargetAndEveryTargetMustHoldItAll") {
            let source = FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk8", size: 8_000_000_000), volumes: [], notices: [])
            let big = FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk9", size: 31_914_983_424), volumes: [], notices: [])
            let small = FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk7", size: 7_999_999_999), volumes: [], notices: [])
            let exact = FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk6", size: 8_000_000_000), volumes: [], notices: [])
            suite.expect(FlashCloneRules.isValid(source: source, targets: [big]), "a larger drive")
            suite.expect(FlashCloneRules.isValid(source: source, targets: [exact, big]), "a drive of exactly the same size and a larger one")
            suite.expect(!FlashCloneRules.isValid(source: source, targets: [source]), "the source itself is refused")
            suite.expect(!FlashCloneRules.isValid(source: source, targets: [big, source]), "even as one of several")
            suite.expect(!FlashCloneRules.isValid(source: source, targets: [small]), "one byte too small is refused")
            suite.expect(!FlashCloneRules.isValid(source: source, targets: []), "no targets is refused")
            let nine = (0..<9).map { FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk\(20 + $0)", size: 31_914_983_424), volumes: [], notices: []) }
            suite.expect(FlashCloneRules.isValid(source: source, targets: Array(nine.prefix(8))) && !FlashCloneRules.isValid(source: source, targets: nine), "eight targets, not nine")
            let marked = FlashCloneRules.targetRows([source, big], source: source)
            suite.expect(marked[0].blockingNotice?.kind == .cloneSource && !marked[0].isSelectable && marked[1].isSelectable, "only the source row is blocked")
            suite.expect(FlashCloneRules.targetRows(marked, source: source)[0].notices.count == marked[0].notices.count, "marking twice adds nothing")
        }

        named("FlashClone.testBootAndLockedAndInternalSourcesFollowTheReadPolicy") {
            // disk3 is one of the boot disks in the fixtures; disk8 is a locked USB drive (readable); disk7 a USB SSD (not removable)
            let rig = FlashRig(extraSticks: [("disk3", 8_000_000_000), ("disk8", 8_000_000_000), ("disk7", 8_000_000_000)]); defer { rig.cleanup() }
            rig.runner.responses["/usr/sbin/diskutil info -plist disk8"] = LuskoFlashDrivesTests.infoPlist("disk8", name: "Locked", size: 8_000_000_000, writable: false)
            rig.runner.responses["/usr/sbin/diskutil info -plist disk7"] = LuskoFlashDrivesTests.infoPlist("disk7", name: "SSD", size: 8_000_000_000, removable: false)
            rig.coordinator.beginClone()
            suite.expect(FlashRig.waitUntil { !rig.state.sourceRows.isEmpty && !rig.state.scanning }, "listed")
            let rows = Dictionary(uniqueKeysWithValues: rig.state.sourceRows.map { ($0.id, $0) })
            suite.expect(rows["disk3"]?.blockingNotice?.kind == .systemDrive && rows["disk3"]?.isSelectable == false, "the system disk is not a source")
            suite.expect(rows["disk8"]?.isSelectable == true && rows["disk7"]?.isSelectable == true, "a locked drive and a USB SSD can be copied")
            rig.coordinator.chooseCloneSource(drive: "disk3")
            Thread.sleep(forTimeInterval: 0.2)
            suite.expect(rig.state.step == .image && rig.state.cloneSource == nil, "choosing a refused source does nothing")
            suite.expect(rows["disk9"]?.notices.contains { $0.kind == .sourceUnmounted } == false, "a drive with no mounted volumes has no unmount warning")
        }

        named("FlashClone.testASourceThatChangedAfterConfirmingIsRefusedBeforeLaunch") {
            let rig = FlashRig(script: RestoreScripts.cloneSuccess, extraSticks: [("disk8", 8_000_000_000)]); defer { rig.cleanup() }
            rig.coordinator.beginClone()
            suite.expect(FlashRig.waitUntil { !rig.state.sourceRows.isEmpty && !rig.state.scanning }, "listed")
            rig.coordinator.chooseCloneSource(drive: "disk8")
            suite.expect(FlashRig.waitUntil { rig.state.step == .drive && !rig.state.rows.isEmpty && !rig.state.scanning }, "targets")
            rig.selectAndConfirm("disk9")
            rig.registryIDs["disk8"] = 777
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.kind == .failed && rig.state.outcome?.detail.contains("being copied changed") == true, "says the source changed, got \(String(describing: rig.state.outcome?.detail))")
            suite.expect(rig.launcher.launches.isEmpty && rig.sleep.holds == 0, "nothing launched")
        }

        named("FlashClone.testABusySourceIsReportedAsSuchAfterTheRun") {
            let rig = FlashRig(script: RestoreScripts.cloneSourceBusy, extraSticks: [("disk8", 8_000_000_000)]); defer { rig.cleanup() }
            rig.coordinator.beginClone()
            suite.expect(FlashRig.waitUntil { !rig.state.sourceRows.isEmpty && !rig.state.scanning }, "listed")
            rig.coordinator.chooseCloneSource(drive: "disk8")
            suite.expect(FlashRig.waitUntil { rig.state.step == .drive && !rig.state.rows.isEmpty && !rig.state.scanning }, "targets")
            rig.selectAndConfirm("disk9")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "ends")
            suite.expect(rig.state.outcome?.detail.contains("in use") == true && rig.state.outcome?.detail.contains("Nothing was written") == true, "busy, nothing written, got \(String(describing: rig.state.outcome?.detail))")
        }

        // MARK: multi-target

        named("FlashMulti.testConfirmationPhraseTable") {
            func row(_ id: String, size: UInt64 = 31_914_983_424, volumes: Bool = false) -> FlashDriveRow {
                FlashDriveRow(facts: LuskoFlashDrivesTests.facts(id, size: size),
                              volumes: volumes ? [FlashMountedVolume(name: "V", mountPoint: "/Volumes/V")] : [], notices: [])
            }
            suite.expect(LuskoFlashStrings.multiPhrase(count: 3) == "erase 3 drives", "the phrase")
            suite.expect(FlashConfirmation.isSatisfied(rows: [row("disk9")], typed: ""), "one small unmounted drive needs nothing")
            suite.expect(!FlashConfirmation.isSatisfied(rows: [row("disk9", volumes: true)], typed: "erase 1 drives"), "one drive keeps its own rule (its name)")
            suite.expect(FlashConfirmation.isSatisfied(rows: [row("disk9", volumes: true)], typed: "disk9"), "its name")
            let two = [row("disk9"), row("disk8")]
            suite.expect(!FlashConfirmation.isSatisfied(rows: two, typed: ""), "two drives always need the phrase")
            suite.expect(!FlashConfirmation.isSatisfied(rows: two, typed: "erase 3 drives"), "with the right count")
            suite.expect(!FlashConfirmation.isSatisfied(rows: two, typed: "disk9"), "a drive's name is not the phrase")
            suite.expect(FlashConfirmation.isSatisfied(rows: two, typed: "  Erase 2 Drives \n"), "trimmed and case-insensitive")
            let blocked = FlashDriveRow(facts: LuskoFlashDrivesTests.facts("disk7"), volumes: [], notices: [FlashNotices.cloneSource])
            suite.expect(!FlashConfirmation.isSatisfied(rows: [row("disk9"), blocked], typed: "erase 2 drives"), "one blocked drive blocks the lot")
            suite.expect(!FlashConfirmation.isSatisfied(rows: [], typed: "erase 0 drives"), "no drives is never satisfied")
            let nine = (0..<9).map { row("disk\(20 + $0)") }
            suite.expect(!FlashConfirmation.isSatisfied(rows: nine, typed: "erase 9 drives"), "nine drives is never satisfied")
        }

        // R13
        named("FlashMulti.testTwoDrivesOneRunNeedTheTypedPhraseAndEveryDriveIsListed") {
            let rig = FlashRig(script: RestoreScripts.allVerified(["disk9", "disk8"]), extraSticks: [("disk8", 31_914_983_424)]); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            suite.expect(Set(rig.state.rows.map(\.id)) == ["disk8", "disk9"], "both sticks are listed")
            rig.coordinator.toggle(drive: "disk9")
            rig.coordinator.toggle(drive: "disk8")
            suite.expect(rig.state.selectedDrives == ["disk9", "disk8"] && rig.state.canChooseDrive, "both selected, in order")
            rig.coordinator.proceedToConfirm()
            suite.expect(rig.state.step == .confirm && Set(rig.dissenter.targets) == ["disk9", "disk8"], "mounts of BOTH drives are dissented, got \(rig.dissenter.targets)")
            suite.expect(!rig.state.canConfirm, "two drives need the phrase")
            rig.coordinator.start()
            Thread.sleep(forTimeInterval: 0.3)
            suite.expect(rig.state.step == .confirm && rig.launcher.launches.isEmpty && rig.sleep.holds == 0, "start() without the phrase does nothing")
            rig.coordinator.setTyped("erase 2 drives")
            suite.expect(rig.state.canConfirm, "the phrase unlocks it")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            let argv = jobArgv(rig)
            suite.expect(argv.filter { $0 == "--target" }.count == 2 && argv.contains("disk9:4294971234:31914983424") && argv.contains("disk8:4294972000:31914983424"),
                         "two targets, each with its own identity, got \(argv)")
            suite.expect(rig.launcher.launches.count == 1, "one password prompt")
            let o = rig.state.outcome
            suite.expect(o?.kind == .success && o?.detail == LuskoFlashStrings.successMultiDetail && o?.devices.map(\.state) == [.verified, .verified], "both written and validated, got \(String(describing: o?.devices.map(\.state)))")
            suite.expect(rig.state.activeLabel == "2 drives", "the label counts the drives, got \(String(describing: rig.state.activeLabel))")
        }

        // R12
        named("FlashMulti.testAtMostEightDrivesCanBeSelectedAndNineIsAnExplainedNo") {
            let extra = (0..<8).map { (id: "disk\(20 + $0)", bytes: UInt64(31_914_983_424)) }
            let rig = FlashRig(extraSticks: extra); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            suite.expect(rig.state.rows.count == 9, "nine sticks are listed, got \(rig.state.rows.count)")
            for row in rig.state.rows { rig.coordinator.toggle(drive: row.id) }
            suite.expect(rig.state.selectedDrives.count == 8, "only eight were taken, got \(rig.state.selectedDrives.count)")
            suite.expect(rig.state.notice == LuskoFlashStrings.tooManyDrives, "and the ninth was explained, got \(String(describing: rig.state.notice))")
            let dropped = rig.state.selectedDrives[3]
            rig.coordinator.toggle(drive: dropped)
            suite.expect(rig.state.selectedDrives.count == 7 && !rig.state.selectedDrives.contains(dropped) && rig.state.notice == nil, "unticking one makes room")
            rig.coordinator.select(drive: "disk9")
            suite.expect(rig.state.selectedDrives == ["disk9"], "a plain select() still means exactly one drive")
        }

        // R10 (B18 at the app)
        named("FlashMulti.testEveryTargetIsRecheckedBeforeTheLaunch") {
            func attempt(_ tamper: (FlashRig) -> Void) -> FlashRig {
                let rig = FlashRig(script: RestoreScripts.allVerified(["disk9", "disk8"]), extraSticks: [("disk8", 31_914_983_424)])
                _ = rig.prepare("image.img")
                rig.coordinator.toggle(drive: "disk9"); rig.coordinator.toggle(drive: "disk8")
                rig.coordinator.proceedToConfirm(); rig.coordinator.setTyped("erase 2 drives")
                tamper(rig)
                rig.coordinator.start()
                _ = FlashRig.waitUntil { rig.state.step == .result }
                return rig
            }
            let first = attempt { $0.registryID = 999 }
            defer { first.cleanup() }
            suite.expect(first.state.outcome?.detail.contains("changed or disappeared") == true && first.launcher.launches.isEmpty, "the first drive swapped: refused, nothing launched")
            let second = attempt { $0.registryIDs["disk8"] = 999 }
            defer { second.cleanup() }
            suite.expect(second.state.outcome?.detail.contains("changed or disappeared") == true && second.launcher.launches.isEmpty && second.sleep.holds == 0,
                         "the SECOND drive swapped: the whole run is refused before anything is launched")
            let gone = attempt { $0.runner.responses["/usr/sbin/diskutil info -plist disk8"] = nil }
            defer { gone.cleanup() }
            suite.expect(gone.state.outcome?.kind == .failed && gone.launcher.launches.isEmpty, "the second drive unplugged: refused")
            let resized = attempt { $0.runner.responses["/usr/sbin/diskutil info -plist disk8"] = LuskoFlashDrivesTests.infoPlist("disk8", name: "Stick disk8", size: 2_000_000) }
            defer { resized.cleanup() }
            suite.expect(resized.state.outcome?.kind == .failed && resized.launcher.launches.isEmpty, "the second drive now smaller than the image: refused")
        }

        named("FlashMulti.testAPartialRunShowsEachDriveAndTheStepIsMarkedFailed") {
            let rig = FlashRig(script: RestoreScripts.partial, extraSticks: [("disk8", 31_914_983_424)]); defer { rig.cleanup() }
            suite.expect(rig.prepare("image.img"), "prepared")
            rig.coordinator.toggle(drive: "disk9"); rig.coordinator.toggle(drive: "disk8")
            rig.coordinator.proceedToConfirm(); rig.coordinator.setTyped("erase 2 drives")
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            let o = rig.state.outcome
            suite.expect(o?.kind == .partial && o?.title == "1 of 2 drives were written", "partial, got \(String(describing: o?.title))")
            suite.expect(o?.devices.map(\.dev) == ["disk9", "disk8"] && o?.devices.map(\.state) == [.verified, .failed], "the survivor is verified, the other failed, got \(String(describing: o?.devices.map(\.state)))")
            suite.expect(o?.devices.last?.label == "Stick disk8, 31.9 GB" && o?.detail.contains("Stick disk8, 31.9 GB") == true, "the failed drive is named, got \(String(describing: o?.detail))")
            suite.expect(FlashStepIndicator.marks(for: rig.state).last == .failed, "a partial run is not a green tick")
            suite.expect(rig.notifier.titles == ["1 of 2 drives were written"], "and the notification says so, got \(rig.notifier.titles)")
        }

        // MARK: URL source

        // R15 / R16
        named("FlashURL.testDownloadsFirstSoSizeAndHashAreKnownThenFlashesAndDeletesTheFile") {
            guard let server = try? LoopbackServer(tls: false) else { return suite.expect(false, "a loopback server") }
            defer { server.stop() }
            let body = (try? Data(contentsOf: URL(fileURLWithPath: LuskoFlashSourcesTests.path("image.img")))) ?? Data()
            server.handler = { _ in LoopbackServer.Reply(headers: [("Content-Type", "application/octet-stream")], body: body) }
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.options.allowUnencryptedDownloads = true
            rig.urlOptions.tempRoot = rig.temp
            rig.urlOptions.freeSpace = { _ in UInt64.max / 2 }
            rig.coordinator.chooseURL(server.url("/pi.img"))
            suite.expect(FlashRig.waitUntil { rig.state.imageStatus == .ready && !rig.state.scanning && !rig.state.rows.isEmpty }, "downloaded, measured, drives listed")
            let image = rig.state.image
            suite.expect(image?.bytes == 4_194_304 && image?.sha256 == LuskoFlashFlowTests.imageSHA, "size and SHA-256 are known before the prompt")
            suite.expect(image?.origin == .url(server.url("/pi.img")) && image?.name == "pi.img", "origin and name, got \(String(describing: image?.origin)) \(String(describing: image?.name))")
            suite.expect(rig.launcher.launches.isEmpty, "nothing launched yet")
            let downloads = { ((try? FileManager.default.contentsOfDirectory(atPath: rig.temp.path)) ?? []).filter { $0.hasPrefix("LuskoFlashURL-") } }
            suite.expect(downloads().count == 1, "the download sits in a folder of its own while the flow waits, got \(downloads())")
            rig.selectAndConfirm()
            rig.coordinator.start()
            suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "the run ends")
            suite.expect(rig.state.outcome?.kind == .success && rig.state.outcome?.wroteBytes == 4_194_304, "the downloaded image was written")
            suite.expect(downloads().isEmpty, "and the downloaded file is gone, got \(downloads())")
            suite.expect(server.requests.count == 1 && server.requests[0].path == "/pi.img", "one GET")
        }

        named("FlashURL.testRulesAtTheCoordinatorHttpOffCredentialsNotesAndFailuresCleanUp") {
            guard let server = try? LoopbackServer(tls: false) else { return suite.expect(false, "a loopback server") }
            defer { server.stop() }
            server.handler = { request in
                request.path == "/missing" ? LoopbackServer.Reply(status: 404) : LoopbackServer.Reply(body: Data(count: 1 << 20))
            }
            let rig = FlashRig(); defer { rig.cleanup() }
            rig.urlOptions.tempRoot = rig.temp
            rig.urlOptions.freeSpace = { _ in UInt64.max / 2 }
            rig.coordinator.chooseURL(server.url("/a.img"))
            suite.expect(FlashRig.waitUntil { if case .failed = rig.state.imageStatus { return true }; return false }, "plain http is refused by default")
            if case .failed(let why) = rig.state.imageStatus { suite.expect(why == FlashURLStrings.httpNotAllowed, "with the Etcher-style wording, got \(why)") }
            suite.expect(server.requests.isEmpty && rig.runner.calls.isEmpty, "no request was made, no drive listed")
            rig.coordinator.chooseURL("ftp://example.invalid/a.img")
            suite.expect(FlashRig.waitUntil { if case .failed(let w) = rig.state.imageStatus { return w.contains("ftp") }; return false }, "an unsupported protocol is named")
            rig.coordinator.chooseURL("not a url")
            suite.expect(FlashRig.waitUntil { rig.state.imageStatus == .failed(FlashURLStrings.enterValidURL) }, "garbage is 'Enter a valid URL.'")
            rig.options.allowUnencryptedDownloads = true
            rig.coordinator.chooseURL(server.url("/a.img"), username: "sam", password: "hunter2")
            suite.expect(FlashRig.waitUntil { rig.state.imageStatus == .failed(FlashURLStrings.credentialsOverHTTP) }, "credentials are never sent over http even when http is allowed")
            suite.expect(server.requests.isEmpty, "still no request")
            rig.coordinator.chooseURL(server.url("/missing"))
            suite.expect(FlashRig.waitUntil { if case .failed(let w) = rig.state.imageStatus { return w.contains("404") }; return false }, "a 404 is reported")
            suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: rig.temp.path)) ?? []).filter { $0.hasPrefix("LuskoFlashURL-") }.isEmpty, "a failed download leaves no folder")
            suite.expect(rig.runner.calls.isEmpty && rig.state.step == .image, "and no drive was ever listed")
            rig.coordinator.chooseURL(server.url("/a.img#frag"))
            suite.expect(FlashRig.waitUntil { rig.state.imageStatus == .ready || { if case .failed = rig.state.imageStatus { return true }; return false }() }, "downloaded")
            suite.expect(rig.state.image?.notices.contains { $0.kind == .urlFragmentRemoved } == true, "the removed #fragment is a notice, got \(String(describing: rig.state.image?.notices.map(\.kind)))")
            suite.expect(server.requests.last?.path == "/a.img", "and was not sent")
            rig.coordinator.changeImage()
            suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: rig.temp.path)) ?? []).filter { $0.hasPrefix("LuskoFlashURL-") }.isEmpty, "changing the image deletes the download")
        }

        // MARK: options and notices

        named("FlashOptions.testAllowUnencryptedDownloadsDefaultsOffAndPersists") {
            guard let defaults = UserDefaults(suiteName: "vorss.tests.lusko-flash.restore-options") else { return suite.expect(false, "defaults") }
            defer { defaults.removePersistentDomain(forName: "vorss.tests.lusko-flash.restore-options") }
            let store = FlashOptionsStore(defaults: defaults)
            suite.expect(!store.options.allowUnencryptedDownloads, "off by default")
            var o = store.options; o.allowUnencryptedDownloads = true; store.options = o
            suite.expect(FlashOptionsStore(defaults: defaults).options.allowUnencryptedDownloads, "and remembered")
        }

        named("FlashNotices.testRestoreUrlAndCloneNoticesHaveTheirOwnKinds") {
            suite.expect(FlashNotices.noChecksumFile.kind == .noChecksumFile && FlashNotices.noChecksumFile.severity == .warning, "no checksum file")
            suite.expect(FlashNotices.backupRepaired.severity == .warning && FlashNotices.backupRepaired.detail.contains("repairs"), "repaired backup")
            suite.expect(FlashNotices.url(.fragmentRemoved).kind == .urlFragmentRemoved && FlashNotices.url(.credentialsMovedFromURL).kind == .urlCredentialsMoved, "url notes")
            suite.expect(FlashNotices.url(.fragmentRemoved).detail == FlashURLNote.fragmentRemoved.message, "and carry the downloader's own words")
            suite.expect(FlashNotices.cloneSource.severity == .blocking, "the clone source is blocked as a target")
            let ids = [FlashNotices.noChecksumFile, FlashNotices.backupRepaired, FlashNotices.cloneSource, FlashNotices.sourceUnmounted,
                       FlashNotices.url(.fragmentRemoved), FlashNotices.url(.credentialsMovedFromURL)].map(\.id)
            suite.expect(Set(ids).count == ids.count, "no two share an id (SwiftUI keys on it)")
            let refused: [(FlashRefusal, FlashNoticeKind)] = [(.boot, .systemDrive), (.internal, .unsupportedDrive), (.empty, .unsupportedDrive), (.virtual, .unsupportedDrive)]
            for (reason, kind) in refused { suite.expect(FlashNotices.readRefusal(reason).kind == kind && FlashNotices.readRefusal(reason).severity == .blocking, "read refusal \(reason)") }
        }

        return count
    }
}
