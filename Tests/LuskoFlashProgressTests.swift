// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I5: the progress model (phases, speed, ETA, skip-validation), the exit-code to message
// mapping, and the small decisions around a flash (typed confirmation, mount dissent, quit gate,
// options, helper preflight). Clocks are passed in; every expectation is a literal.

import Foundation

enum LuskoFlashProgressTests {
    static func tracker(compressed: Bool = false, verify: Bool = true) -> FlashProgressTracker {
        FlashProgressTracker(compressedSource: compressed, verify: verify)
    }

    static func states(_ t: FlashProgressTracker) -> [String] { t.phases.map { "\($0.id.rawValue):\($0.state)" } }

    static func record(exit: Int32, error: (String, String, UInt64)? = nil, result: (UInt64, Bool)? = nil,
                       phase: String? = nil, cancel: Bool = false, skip: Bool = false, size: UInt64 = 4_194_304,
                       stderr: String = "", source: String? = nil) -> FlashRunRecord {
        FlashRunRecord(exitStatus: exit,
                       lastError: error.map { (code: $0.0, message: $0.1, wrote: $0.2) },
                       result: result.map { (written: $0.0, sha256: "ab", verified: $0.1) },
                       lastPhase: phase, cancelRequested: cancel, skipValidationRequested: skip, imageBytes: size,
                       stderrTail: stderr, sourceFailure: source)
    }

    static func map(_ r: FlashRunRecord) -> FlashOutcome { FlashOutcomes.map(r, driveLabel: "SanDisk, 32 GB") }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashProgress.testPhasesAdvanceFromAuthorisingToFinished") {
            var t = tracker()
            suite.expect(t.stage == .authorising && t.statusText == LuskoFlashStrings.authorising, "starts waiting for the password")
            suite.expect(states(t) == ["flashing:pending", "verifying:pending", "finishing:pending"], "all pending, got \(states(t))")
            t.apply(.phase("validate"), now: 0)
            suite.expect(t.stage == .preparing && t.statusText == LuskoFlashStrings.preparing, "validate -> preparing")
            t.apply(.phase("write"), now: 1)
            t.apply(.progress(phase: "write", done: 1_048_576, total: 4_194_304), now: 1)
            suite.expect(states(t) == ["flashing:active", "verifying:pending", "finishing:pending"], "flashing, got \(states(t))")
            suite.expect(t.fraction == 0.25, "a quarter of the way, got \(String(describing: t.fraction))")
            t.apply(.phase("sync"), now: 2)
            suite.expect(t.stage == .flashing, "sync is still part of flashing")
            t.apply(.phase("verify"), now: 3)
            suite.expect(states(t) == ["flashing:done", "verifying:active", "finishing:pending"], "verifying, got \(states(t))")
            suite.expect(t.fraction == nil, "a new phase starts without a fraction until its first line")
            t.apply(.phase("eject"), now: 4)
            suite.expect(states(t) == ["flashing:done", "verifying:done", "finishing:active"], "finishing, got \(states(t))")
            t.apply(.result(written: 4_194_304, sha256: "ab", verified: true), now: 5)
            suite.expect(states(t) == ["flashing:done", "verifying:done", "finishing:done"], "all done, got \(states(t))")
        }

        named("FlashProgress.testCompressedSourceAddsADonePhaseAndNoVerifyRemovesOne") {
            let c = tracker(compressed: true, verify: false)
            suite.expect(states(c) == ["decompressing:done", "flashing:pending", "finishing:pending"], "got \(states(c))")
            let plain = tracker()
            suite.expect(!plain.phases.contains { $0.id == .decompressing }, "a raw image has no decompressing phase")
            suite.expect(c.phases.map(\.title) == ["Decompressing", "Flashing", "Finishing"], "titles")
        }

        named("FlashProgress.testSpeedAndEtaFromTheRecentWindow") {
            var t = tracker()
            t.apply(.phase("write"), now: 0)
            t.apply(.progress(phase: "write", done: 0, total: 100_000_000), now: 0)
            suite.expect(t.bytesPerSecond == nil && t.etaSeconds == nil, "one sample is not a speed")
            t.apply(.progress(phase: "write", done: 20_000_000, total: 100_000_000), now: 2)
            suite.expect(t.bytesPerSecond == 10_000_000, "10 MB/s, got \(String(describing: t.bytesPerSecond))")
            suite.expect(t.etaSeconds == 8, "80 MB left at 10 MB/s is 8 s, got \(String(describing: t.etaSeconds))")
            // 10 s later the old samples fall out of the 5 s window: speed follows the recent rate.
            t.apply(.progress(phase: "write", done: 30_000_000, total: 100_000_000), now: 12)
            t.apply(.progress(phase: "write", done: 40_000_000, total: 100_000_000), now: 14)
            suite.expect(t.bytesPerSecond == 5_000_000, "5 MB/s over the last window, got \(String(describing: t.bytesPerSecond))")
        }

        named("FlashProgress.testANewPhaseRestartsSpeedAndCounters") {
            var t = tracker()
            t.apply(.phase("write"), now: 0)
            t.apply(.progress(phase: "write", done: 0, total: 1000), now: 0)
            t.apply(.progress(phase: "write", done: 1000, total: 1000), now: 1)
            t.apply(.phase("verify"), now: 2)
            suite.expect(t.bytesPerSecond == nil && t.etaSeconds == nil && t.fraction == nil, "verify starts from nothing")
            t.apply(.progress(phase: "verify", done: 500, total: 1000), now: 3)
            suite.expect(t.fraction == 0.5, "half verified, got \(String(describing: t.fraction))")
        }

        named("FlashProgress.testSkipValidationIsOfferedOnlyWhileValidating") {  // M27
            var t = tracker()
            for phase in ["validate", "unmount", "write", "sync", "eject"] {
                t.apply(.phase(phase), now: 0)
                suite.expect(!t.canSkipValidation, "no skip during \(phase)")
            }
            var v = tracker()
            v.apply(.phase("verify"), now: 0)
            suite.expect(v.canSkipValidation, "skip is offered during verify")
        }

        // MARK: outcomes

        named("FlashOutcomes.testSuccessEjectFailureAndSkippedValidation") {
            let ok = map(record(exit: 0, result: (4_194_304, true), phase: "eject"))
            suite.expect(ok.kind == .success && ok.verified && ok.title == "Flash complete" && !ok.driveMayBeDamaged, "verified success")
            suite.expect(ok.detail == "The drive was written and ejected. You can unplug it now.", "unplug message, got \(ok.detail)")
            let unverified = map(record(exit: 0, result: (4_194_304, false), phase: "eject"))
            suite.expect(unverified.kind == .success && !unverified.verified && unverified.detail.contains("without validation"), "unverified success")
            let eject = map(record(exit: 8, error: ("eject", "x", 4_194_304), result: (4_194_304, true), phase: "eject"))
            suite.expect(eject.kind == .ejectFailed && eject.isSuccess && eject.detail.contains("Eject the drive in Finder"), "eject failure keeps the data good")
            let skipped = map(record(exit: 6, error: ("write", "cancelled during verify", 4_194_304), phase: "verify", skip: true))
            suite.expect(skipped.kind == .success && skipped.needsEject && !skipped.verified, "skipped validation is a success the app must eject")
            let notSkippedEarly = map(record(exit: 6, error: ("write", "cancelled", 1_048_576), phase: "write", skip: true))
            suite.expect(notSkippedEarly.kind == .failed && notSkippedEarly.driveMayBeDamaged, "a stop before verify is a failure, not a skip")
        }

        named("FlashOutcomes.testNotAuthorisedAndCancelWriteNothing") {
            for text in ["sudo: no password was provided\nsudo: a password is required\n", "sudo: 3 incorrect password attempts\n"] {
                let o = map(record(exit: 1, stderr: text))
                suite.expect(o.kind == .notAuthorised && o.title == "Not authorised" && o.wroteBytes == 0 && !o.driveMayBeDamaged,
                             "'\(text.prefix(30))' -> not authorised, got \(o.kind)")
                suite.expect(o.detail == "The administrator password was not provided. Nothing was written.", "message, got \(o.detail)")
            }
            let early = map(record(exit: 15, cancel: true))
            suite.expect(early.kind == .cancelled && early.detail == LuskoFlashStrings.nothingWritten && !early.driveMayBeDamaged, "cancel before any write")
            let mid = map(record(exit: 6, error: ("write", "cancelled", 2_097_152), phase: "write", cancel: true))
            suite.expect(mid.kind == .cancelled && mid.driveMayBeDamaged && mid.detail == LuskoFlashStrings.partlyWritten, "cancel mid-write is partial")
        }

        named("FlashOutcomes.testEveryHelperExitCodeHasAMessageAndSaysWhetherAnythingWasWritten") {  // M28
            let table: [(Int32, (String, String, UInt64), String, Bool)] = [
                (2, ("usage", "bad", 0), "rejected its instructions", false),
                (3, ("boot", "refused", 0), "the drive the Mac is running from", false),
                (3, ("readOnly", "refused", 0), "The drive is locked", false),
                (3, ("tooSmall", "refused", 0), "does not fit", false),
                (4, ("identity", "changed", 0), "The drive changed after you confirmed it", false),
                (5, ("open", "could not open", 0), "Nothing was written", false),
                (5, ("write", "write failed", 1_048_576), "partly written", true),
                (6, ("write", "the image ended", 1_048_576), "partly written", true),
                (7, ("verify", "mismatch", 4_194_304), "Validation failed", true)]
            for (exit, error, text, damaged) in table {
                let o = map(record(exit: exit, error: error, phase: "write"))
                suite.expect(o.kind == .failed && o.title == "Flash failed", "exit \(exit) \(error.0) is a failure, got \(o.kind)")
                suite.expect(o.detail.contains(text), "exit \(exit) \(error.0) mentions '\(text)', got: \(o.detail)")
                suite.expect(o.driveMayBeDamaged == damaged, "exit \(exit) \(error.0) damaged == \(damaged)")
                if !damaged { suite.expect(o.detail.contains("Nothing was written"), "exit \(exit) \(error.0) says nothing was written") }
            }
            let unknown = map(record(exit: 99, error: ("x", "y", 0), phase: "write"))
            suite.expect(unknown.kind == .failed && unknown.detail.contains("exit 99"), "an unknown exit still produces a message")
        }

        named("FlashOutcomes.testSourceFailureAndHelperThatNeverStarted") {
            let src = map(record(exit: 6, error: ("write", "the image ended after 5 of 10", 1_048_576), phase: "write", source: "decoder failed (gunzip)"))
            suite.expect(src.detail.contains("could not be read while writing") && src.driveMayBeDamaged, "a decoder failure mid-write is partial, got \(src.detail)")
            let never = map(record(exit: 1, stderr: "sudo: something odd"))
            suite.expect(never.kind == .failed && never.detail.contains("could not be started") && !never.driveMayBeDamaged, "unknown early death")
            let nonAdmin = map(record(exit: 1, stderr: "sudo: alice is not in the sudoers file."))
            suite.expect(nonAdmin.detail.contains("not an administrator"), "non-admin account, got \(nonAdmin.detail)")
            let launch = map(record(exit: -1, stderr: "launchFailed(\"x\")"))
            suite.expect(launch.kind == .failed && launch.detail.contains("could not be started"), "launch failure")
        }

        // MARK: decisions

        named("FlashConfirmation.testTypedNameGateAndSelectability") {  // M29
            let small = LuskoFlashDrivesTests.row(LuskoFlashDrivesTests.facts())
            suite.expect(FlashConfirmation.isSatisfied(row: small, typed: ""), "a small unmounted stick needs no typing")
            let big = LuskoFlashDrivesTests.row(LuskoFlashDrivesTests.facts("disk4", size: 128_000_000_000))
            suite.expect(!FlashConfirmation.isSatisfied(row: big, typed: ""), "a 128 GB drive needs the name")
            suite.expect(!FlashConfirmation.isSatisfied(row: big, typed: "disk"), "a prefix is not enough")
            suite.expect(!FlashConfirmation.isSatisfied(row: big, typed: "disk44"), "a longer name is not enough")
            suite.expect(!FlashConfirmation.isSatisfied(row: big, typed: "disk5"), "another disk's name is not enough")
            suite.expect(FlashConfirmation.isSatisfied(row: big, typed: "disk4"), "the exact name")
            suite.expect(FlashConfirmation.isSatisfied(row: big, typed: "  DISK4 \n"), "trimmed and case-insensitive")
            let blocked = LuskoFlashDrivesTests.row(LuskoFlashDrivesTests.facts(writable: false))
            suite.expect(!FlashConfirmation.isSatisfied(row: blocked, typed: "disk9"), "a blocked drive never confirms, whatever is typed")
        }

        named("FlashMountDissent.testTargetAndItsSlicesOnly") {  // M30
            suite.expect(FlashMountDissent.shouldDissent(bsdName: "disk4", target: "disk4"), "the disk")
            suite.expect(FlashMountDissent.shouldDissent(bsdName: "disk4s1", target: "disk4"), "slice 1")
            suite.expect(FlashMountDissent.shouldDissent(bsdName: "disk4s12", target: "disk4"), "slice 12")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk40", target: "disk4"), "disk40 is another disk")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk40s1", target: "disk4"), "its slice neither")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk5s1", target: "disk4"), "another disk")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk4s", target: "disk4"), "a bare 's' is no slice")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk4sx", target: "disk4"), "non-numeric slice")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk4s1", target: "disk4s1"), "a slice target is not a valid whole disk")
            suite.expect(!FlashMountDissent.shouldDissent(bsdName: "disk4", target: ""), "no target")
        }

        named("FlashQuitGate.testOnlyAWriteInProgressAsks") {  // M31
            suite.expect(FlashQuitGate.decide(isWriting: false) == .quitNow, "idle quits")
            suite.expect(FlashQuitGate.decide(isWriting: true) == .confirm(message: "Quitting now leaves the drive partially written."),
                         "writing asks, with the sentence from the design")
        }

        named("FlashStepIndicator.testTheHeaderNeverShowsAGreenTickForAFailedRun") {  // M42
            var s = FlashFlowState()
            suite.expect(FlashStepIndicator.marks(for: s) == [.active, .pending, .pending, .pending], "first step")
            s.step = .drive
            suite.expect(FlashStepIndicator.marks(for: s) == [.done, .active, .pending, .pending], "drive step")
            s.step = .confirm
            suite.expect(FlashStepIndicator.marks(for: s) == [.done, .done, .active, .pending], "confirm step")
            s.step = .progress
            suite.expect(FlashStepIndicator.marks(for: s) == [.done, .done, .done, .active], "write step")
            s.step = .result
            s.outcome = FlashOutcomes.map(record(exit: 0, result: (4_194_304, true), phase: "eject"), driveLabel: "x")
            suite.expect(FlashStepIndicator.marks(for: s) == [.done, .done, .done, .done], "a success is all ticks")
            for failing in [record(exit: 1, stderr: "sudo: no password was provided"), record(exit: 5, error: ("write", "x", 1), phase: "write"),
                            record(exit: 6, error: ("write", "cancelled", 1), phase: "write", cancel: true)] {
                s.outcome = FlashOutcomes.map(failing, driveLabel: "x")
                suite.expect(FlashStepIndicator.marks(for: s) == [.done, .done, .done, .failed], "exit \(failing.exitStatus) ends with a failed mark")
            }
        }

        named("FlashQuitGate.testTheSharedQuitHookAsksFlashBeforeUploads") {  // M41
            let savedAsk = LuskoCloudQuitHook.ask, savedOthers = LuskoCloudQuitHook.others
            defer { LuskoCloudQuitHook.ask = savedAsk; LuskoCloudQuitHook.others = savedOthers }
            var order: [String] = []
            LuskoCloudQuitHook.ask = { order.append("uploads"); return false }
            LuskoCloudQuitHook.others = [{ order.append("flash"); return false }]
            suite.expect(!LuskoCloudQuitHook.shouldCancelQuit() && order == ["flash", "uploads"], "both are asked, Flash first, got \(order)")
            order = []
            LuskoCloudQuitHook.others = [{ order.append("flash"); return true }]
            suite.expect(LuskoCloudQuitHook.shouldCancelQuit() && order == ["flash"], "a Keep Flashing answer cancels the quit without asking about uploads, got \(order)")
            LuskoCloudQuitHook.others = []
            order = []
            LuskoCloudQuitHook.ask = { order.append("uploads"); return true }
            suite.expect(LuskoCloudQuitHook.shouldCancelQuit() && order == ["uploads"], "with no other question the upload answer decides")
        }

        named("FlashOptions.testDefaultsRoundTripAndTrimIsOffByDefault") {
            let name = "vorss.tests.lusko-flash.options"
            guard let defaults = UserDefaults(suiteName: "vorss.tests.lusko-flash.options") else { return suite.expect(false, "a private defaults suite") }
            defaults.removePersistentDomain(forName: name)
            defer { defaults.removePersistentDomain(forName: name) }
            let store = FlashOptionsStore(defaults: defaults)
            suite.expect(store.options == FlashOptions(trimPartitions: false, decompressFirst: true, notifications: true), "defaults")
            store.options = FlashOptions(trimPartitions: true, decompressFirst: false, notifications: false)
            suite.expect(FlashOptionsStore(defaults: defaults).options == FlashOptions(trimPartitions: true, decompressFirst: false, notifications: false),
                         "values persist")
        }

        named("FlashHelperPreflight.testMissingStaleAndMisplacedHelpers") {  // M32
            let runner = FlashFakeRunner()
            let sh = "/bin/sh"
            runner.responses["\(sh) --protocol-version"] = Data("2\n".utf8)
            func check(_ helper: String?, bundle: String, apps: Bool = true) -> FlashHelperCheck {
                FlashHelperPreflight.check(helperPath: helper, bundlePath: bundle, requireApplications: apps, runner: runner)
            }
            suite.expect(check(nil, bundle: "/Applications/Lusko.app") == .missing, "no helper")
            suite.expect(check("/nonexistent/lusko-flash", bundle: "/Applications/Lusko.app") == .missing, "a helper that is not there")
            suite.expect(check(sh, bundle: "/Applications/Lusko.app") == .ok, "protocol 2 in /Applications")
            suite.expect(check(sh, bundle: "/Users/tester/Downloads/Lusko.app") == .notInApplications, "a user-writable location is refused")
            suite.expect(check(sh, bundle: "/Users/tester/Downloads/Lusko.app", apps: false) == .ok, "unless the build opts out")
            runner.responses["\(sh) --protocol-version"] = Data("1\n".utf8)
            suite.expect(check(sh, bundle: "/Applications/Lusko.app") == .stale, "a different protocol is stale")
            runner.responses["\(sh) --protocol-version"] = nil
            suite.expect(check(sh, bundle: "/Applications/Lusko.app") == .stale, "a helper that does not answer is stale")
            suite.expect(FlashHelperPreflight.message(.ok) == nil && FlashHelperPreflight.message(.stale) == LuskoFlashStrings.helperMissing, "messages")
        }

        return count
    }
}
