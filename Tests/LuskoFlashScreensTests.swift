// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 + I8.3: the screens' decisions. The mode switcher and its lock, what a mode change does to the shared
// Write/Restore flow, step titles and button words, the typed phrase for several drives, the Back up screen (name,
// step rows, status line, cancel sentence, rate, result and its buttons, the preflight line, the coordinator's
// walk and its drive re-check), the Disks panel (real captures; which actions a disk gets; the exact command),
// the image tools (accepted files, output name, the typed size, results, the coordinator) and the fixtures. Every
// expectation is a literal.

import Foundation

/// A stand-in for the backup pipeline: records the request, reports the given progress, returns the given result.
final class FakeBackupRunner: BackupRunning {
    var result: BackupResult
    var progress: [BackupProgress] = []
    private(set) var requests: [BackupRequest] = []
    private(set) var cancelled = false
    init(result: BackupResult) { self.result = result }
    func run(_ request: BackupRequest, progress report: @escaping (BackupProgress) -> Void) -> BackupResult {
        requests.append(request)
        for p in progress { report(p) }
        return result
    }
    func cancel() { cancelled = true }
}

final class FakeImageToolRunner: FlashImageToolRunning {
    var shrinkResult: ShrinkImageResult = .alreadyMinimal
    var expandResult: LuskoFlashShrinkOutcome = .cancelled
    private(set) var expandedTo: UInt64?
    private(set) var cancelled = false
    func shrink(input: URL, output: URL, extraFreeMiB: Int, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> ShrinkImageResult {
        progress(.resize, 0.5, "pass 2")
        return shrinkResult
    }
    func expand(input: URL, output: URL, toBytes: UInt64, progress: @escaping (LuskoFlashShrinkPhase, Double, String?) -> Void) -> LuskoFlashShrinkOutcome {
        expandedTo = toBytes
        return expandResult
    }
    func cancel() { cancelled = true }
}

enum LuskoFlashScreensTests {
    static func facts(_ id: String, size: UInt64 = 31_914_983_424, writable: Bool = true, removable: Bool = true, ejectable: Bool = true,
                      bus: String = "USB", location: String = "External", registry: UInt64 = 7) -> FlashDriveFacts {
        FlashDriveFacts(bsdName: id, model: "USB Flash Disk", isWholeDisk: true, isWritable: writable, isRemovable: removable,
                        isEjectable: ejectable, sizeBytes: size, registryID: registry, interconnect: bus, location: location)
    }

    static let boot = FlashBootStores(wholeDisks: ["disk0", "disk3"])

    static func readRow(_ id: String, registry: UInt64 = 7, size: UInt64 = 31_914_983_424) -> FlashDriveRow {
        FlashDriveRows.readRow(for: FlashDriveEntry(facts: facts(id, size: size, registry: registry), volumes: []), bootStores: boot)
    }

    static func wait(_ what: String, _ suite: TestSuite, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { usleep(5_000) }
        suite.expect(condition(), "timed out waiting for \(what)")
    }

    static func environment(free: UInt64 = 500_000_000_000, onSource: Bool = false) -> BackupPreflightEnvironment {
        BackupPreflightEnvironment(freeSpace: { _ in free }, isWritableDirectory: { _ in true }, directoryExists: { _ in true },
                                   wholeDisksHosting: { _ in onSource ? ["disk9"] : ["disk1"] }, jobRunning: { false })
    }

    static func completion(shrunk: Bool, format: BackupArchiveFormat = .imgXz, repaired: Bool = false, note: String? = nil,
                           kept: [String] = []) -> BackupCompletion {
        BackupCompletion(artifactPath: "/b/pi.\(format.fileExtension)", artifactBytes: 2_000_000_000, artifactSHA256: "aa",
                         imageSHA256: "bb", imageBytes: 6_000_000_000, format: format, sourceMediaBytes: 64_000_000_000,
                         shrunk: shrunk, shrinkNote: note, repaired: repaired, checksumPath: "/b/x.sha256", metaPath: "/b/x.lusko.json",
                         keptImages: kept)
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        // MARK: page

        named("FlashScreens.testTheSwitcherLocksWhileAnyJobRuns") {
            var flash = FlashFlowState()
            suite.expect(!FlashModeSwitch.isLocked(flash: flash, backupRunning: false, toolRunning: false), "idle: free to switch")
            flash.step = .progress
            suite.expect(FlashModeSwitch.isLocked(flash: flash, backupRunning: false, toolRunning: false), "a write runs: locked")
            flash.step = .result
            suite.expect(!FlashModeSwitch.isLocked(flash: flash, backupRunning: false, toolRunning: false), "a result does not lock")
            suite.expect(FlashModeSwitch.isLocked(flash: flash, backupRunning: true, toolRunning: false), "a backup runs: locked")
            suite.expect(FlashModeSwitch.isLocked(flash: flash, backupRunning: false, toolRunning: true), "an image tool runs: locked")
            var screen = FlashScreen(); screen.backup.step = .progress
            suite.expect(screen.locked, "the screen's lock reads the backup step")
        }

        named("FlashScreens.testWriteAndRestoreNeverShowEachOthersFlow") {
            let idle = FlashFlowState()
            var write = FlashFlowState(); write.imageStatus = .ready; write.step = .drive
            var restore = FlashFlowState(); restore.kind = .restore; restore.step = .drive
            var clone = FlashFlowState(); clone.kind = .clone
            suite.expect(FlashModeSwitch.effect(to: .restore, flash: idle) == .keep, "nothing chosen yet: keep")
            suite.expect(FlashModeSwitch.effect(to: .restore, flash: write) == .resetFlow, "a write under Restore is cleared")
            suite.expect(FlashModeSwitch.effect(to: .restore, flash: clone) == .resetFlow, "a clone under Restore is cleared")
            suite.expect(FlashModeSwitch.effect(to: .restore, flash: restore) == .keep, "a restore stays a restore")
            suite.expect(FlashModeSwitch.effect(to: .write, flash: restore) == .resetFlow, "a restore under Write image is cleared")
            suite.expect(FlashModeSwitch.effect(to: .write, flash: write) == .keep, "a write stays")
            suite.expect(FlashModeSwitch.effect(to: .backup, flash: write) == .keep && FlashModeSwitch.effect(to: .disks, flash: restore) == .keep,
                         "Back up and Disks leave the shared flow alone")
            suite.expect(FlashModeSwitch.mode(for: restore, current: .write) == .restore, "a restore underway opens on Restore")
            suite.expect(FlashModeSwitch.mode(for: write, current: .restore) == .write, "a write underway opens on Write image")
            suite.expect(FlashModeSwitch.mode(for: idle, current: .restore) == .restore, "idle: stay where the owner was")
            suite.expect(FlashModeSwitch.mode(for: idle, current: .disks) == .disks, "idle: Disks stays Disks")
        }

        named("FlashScreens.testStepTitlesAndButtonsFollowTheFlow") {
            suite.expect(FlashScreenCopy.stepTitles(mode: .write, kind: .flash) == ["Image", "Drive", "Confirm", "Write"], "write")
            suite.expect(FlashScreenCopy.stepTitles(mode: .restore, kind: .flash) == ["Backup", "Drive", "Confirm", "Restore"], "restore, nothing chosen")
            suite.expect(FlashScreenCopy.stepTitles(mode: .write, kind: .clone) == ["Source", "Drives", "Confirm", "Copy"], "clone")
            suite.expect(FlashScreenCopy.startButton(kind: .flash) == "Flash!" && FlashScreenCopy.startButton(kind: .restore) == "Restore…"
                         && FlashScreenCopy.startButton(kind: .clone) == "Copy…", "start buttons")
            suite.expect(FlashScreenCopy.resultButton(kind: .restore, success: true) == "Restore another", "restore success")
            suite.expect(FlashScreenCopy.resultButton(kind: .clone, success: false) == "Start over", "a failure starts over")
            suite.expect(FlashScreenCopy.confirmTitle(count: 1) == "Erase this drive?" && FlashScreenCopy.confirmTitle(count: 3) == "Erase 3 drives?", "titles")
            suite.expect(FlashScreenCopy.confirmBody(kind: .clone, image: "x", source: "SanDisk, 32 GB", drives: ["A", "B"])
                         == "Everything on these 2 drives will be erased and replaced with a copy of SanDisk, 32 GB. This cannot be undone.", "clone body")
            suite.expect(FlashScreenCopy.confirmBody(kind: .restore, image: "pi.img.xz", source: nil, drives: ["Kingston, 16 GB"])
                         == "Everything on Kingston, 16 GB will be erased and replaced with the backup pi.img.xz. This cannot be undone.", "restore body")
        }

        named("FlashScreens.testSeveralDrivesAlwaysAskForTheTypedPhrase") {
            let small = FlashDriveRows.row(for: FlashDriveEntry(facts: facts("disk9", size: 8_000_000_000), volumes: []),
                                           bootStores: boot, imageBytes: 4_194_304, sourceWholeDisks: [])
            let other = FlashDriveRows.row(for: FlashDriveEntry(facts: facts("disk7", size: 8_000_000_000), volumes: []),
                                           bootStores: boot, imageBytes: 4_194_304, sourceWholeDisks: [])
            suite.expect(FlashScreenCopy.typedPrompt(rows: [small]) == nil, "one small unmounted drive: nothing to type")
            let two = FlashScreenCopy.typedPrompt(rows: [small, other])
            suite.expect(two?.expected == "erase 2 drives" && two?.prompt == "Type erase 2 drives to confirm.", "two drives: the phrase, got \(String(describing: two))")
            let big = FlashDriveRows.row(for: FlashDriveEntry(facts: facts("disk5", size: 128_000_000_000), volumes: []),
                                         bootStores: boot, imageBytes: 4_194_304, sourceWholeDisks: [])
            suite.expect(FlashScreenCopy.typedPrompt(rows: [big])?.expected == "disk5", "one large drive: its name")
        }

        named("FlashScreens.testResultWordsFollowTheFlow") {
            let ok = FlashOutcome(kind: .success, title: "Flash complete", detail: "The drive was written and ejected. You can unplug it now.",
                                  wroteBytes: 1, verified: true, driveMayBeDamaged: false)
            suite.expect(FlashScreenCopy.resultTitle(kind: .restore, outcome: ok) == "Restore complete", "restore")
            suite.expect(FlashScreenCopy.resultTitle(kind: .clone, outcome: ok) == "Copy complete", "clone")
            suite.expect(FlashScreenCopy.resultTitle(kind: .flash, outcome: ok) == "Flash complete", "flash unchanged")
            let failed = FlashOutcome(kind: .failed, title: "Flash failed", detail: "d", wroteBytes: 0, verified: false, driveMayBeDamaged: false)
            suite.expect(FlashScreenCopy.resultTitle(kind: .restore, outcome: failed) == "Restore failed", "failure, restore words")
            let other = FlashOutcome(kind: .notAuthorised, title: "Not authorised", detail: "d", wroteBytes: 0, verified: false, driveMayBeDamaged: false)
            suite.expect(FlashScreenCopy.resultTitle(kind: .restore, outcome: other) == "Not authorised", "a title without Flash is kept")
            suite.expect(FlashScreenCopy.resultDetail(kind: .restore, outcome: ok, expanded: true)
                         == "The backup was written and validated, and its Linux partition now fills the drive. The drive was ejected; you can unplug it now.",
                         "a grown restore says so")
            suite.expect(FlashScreenCopy.resultDetail(kind: .restore, outcome: ok, expanded: false) == ok.detail, "not grown: the outcome's sentence")
            var unverified = ok; unverified.verified = false
            suite.expect(FlashScreenCopy.resultDetail(kind: .restore, outcome: unverified, expanded: true) == ok.detail, "never claims growth without validation")
        }

        named("FlashScreens.testDriveMarksAndTheURLDraft") {
            let open = readRow("disk9")
            suite.expect(FlashDriveSelection.mark(open, selected: []) == .open, "open")
            suite.expect(FlashDriveSelection.mark(open, selected: ["disk9"]) == .chosen, "chosen")
            let system = readRow("disk3")
            suite.expect(FlashDriveSelection.mark(system, selected: ["disk3"]) == .blocked, "a blocked row is never shown chosen")
            var draft = FlashURLDraft()
            suite.expect(!draft.canDownload, "empty address")
            draft.address = "  https://x/y.img  "
            suite.expect(draft.canDownload && draft.trimmedAddress == "https://x/y.img", "trimmed")
            suite.expect(draft.usernameOrNil == nil && draft.passwordOrNil == nil, "blank credentials are nil")
            draft.username = "sam"; draft.password = "pw"
            suite.expect(draft.usernameOrNil == "sam" && draft.passwordOrNil == "pw", "typed credentials pass through")
            suite.expect(FlashURLDraft.hint(allowHTTP: false).hasPrefix("Only https:// addresses."), "https only by default")
            suite.expect(FlashDownloadCopy.line(received: 1_200_000_000, total: 2_800_000_000) == "1.2 GB of 2.8 GB", "known total")
            suite.expect(FlashDownloadCopy.line(received: 1_200_000_000, total: nil) == "1.2 GB downloaded", "unknown total")
            suite.expect(FlashDownloadCopy.fraction(received: 5, total: 10) == 0.5 && FlashDownloadCopy.fraction(received: 5, total: nil) == nil, "fraction")
        }

        named("FlashScreens.testRestoreTagsAndProvenance") {
            let meta = BackupMeta(v: 1, imageSha256: "a", imageBytes: 1, artifactSha256: "b", format: "img.xz", shrunk: true,
                                  sourceModel: "SanDisk Extreme, 63.9 GB", sourceMediaBytes: 63_864_569_856, table: "mbr",
                                  created: "2026-10-16T08:41:00Z", luskoVersion: "1")
            suite.expect(FlashRestoreCopy.provenance(meta) == "From SanDisk Extreme, 63.9 GB · 16 Oct 2026", "got \(String(describing: FlashRestoreCopy.provenance(meta)))")
            var anonymous = meta; anonymous.sourceModel = ""
            suite.expect(FlashRestoreCopy.provenance(anonymous) == "From a 63.9 GB drive · 16 Oct 2026", "no model: the size")
            suite.expect(FlashRestoreCopy.provenance(nil) == nil, "no sidecar: nothing")
            let tags = FlashRestoreCopy.tags(FlashRestoreInfo(checksum: .verified, meta: meta)).map(\.text)
            suite.expect(tags == ["Checksum OK", "Shrunk"], "got \(tags)")
            let absent = FlashRestoreCopy.tags(FlashRestoreInfo(checksum: .absent, meta: nil))
            suite.expect(absent.map(\.text) == ["No checksum file"] && absent.first?.tone == .caution, "absent is a caution, not OK")
        }

        named("FlashScreens.testOptionRowsBelongToTheirPage") {
            suite.expect(FlashOptionRows.rows(mode: .write) == [.decompressFirst, .allowHTTP, .notifications, .trim], "write")
            suite.expect(FlashOptionRows.rows(mode: .write, kind: .clone) == [.notifications], "a clone decompresses and downloads nothing")
            suite.expect(FlashOptionRows.rows(mode: .restore) == [.decompressFirst, .notifications], "restore")
            suite.expect(FlashOptionRows.rows(mode: .backup) == [.extraFree, .keepRaw, .notifications], "backup")
            suite.expect(FlashOptionRows.rows(mode: .disks).isEmpty, "disks")
            var running = FlashFlowState(); running.step = .progress
            suite.expect(!FlashOptionRows.visible(mode: .write, flash: running, backup: BackupFlowState()), "hidden while writing")
            suite.expect(FlashOptionRows.visible(mode: .write, flash: FlashFlowState(), backup: BackupFlowState()), "shown when idle")
            var b = BackupFlowState(); b.step = .result
            suite.expect(!FlashOptionRows.visible(mode: .backup, flash: FlashFlowState(), backup: b), "hidden on a backup result")
        }

        named("FlashScreens.testLogEventsDescribeTheFlowInSteps") {
            var a = FlashFlowState()
            var b = a; b.imageStatus = .failed("The image is empty.")
            suite.expect(FlashLogEvents.lines(from: a, to: b) == ["Flash: not usable: The image is empty."], "a refusal is logged")
            suite.expect(FlashLogEvents.lines(from: b, to: b).isEmpty, "no change, no line")
            a = LuskoFlashFixtures.driveStep(rows: [LuskoFlashFixtures.stick], selected: "disk9")
            var c = a; c.step = .progress; c.tracker = FlashProgressTracker(compressedSource: false, verify: true)
            let started = FlashLogEvents.lines(from: a, to: c)
            suite.expect(started == ["Flash: started on SanDisk Ultra, 31.9 GB (disk9)", "Flash: Waiting for your administrator password…"],
                         "start, then the status, got \(started)")
            var d = c; d.tracker?.apply(.phase("write"), now: 1)
            suite.expect(FlashLogEvents.lines(from: c, to: d) == ["Flash: Flashing"], "a new phase")
            var e = d; e.tracker?.apply(.progress(phase: "write", done: 5, total: 10), now: 2)
            suite.expect(FlashLogEvents.lines(from: d, to: e).isEmpty, "progress lines are not logged")
            var f = e; f.step = .result
            f.outcome = FlashOutcome(kind: .failed, title: "Flash failed", detail: "Nothing was written.", wroteBytes: 0, verified: false, driveMayBeDamaged: false)
            suite.expect(FlashLogEvents.lines(from: e, to: f) == ["Flash: Flash failed. Nothing was written."], "the result")
        }

        // MARK: back up

        named("BackupFlow.testDefaultNameAndNameProblems") {
            let date = Date(timeIntervalSince1970: 1_792_140_000)  // 2026-10-16
            suite.expect(BackupNaming.defaultName(model: "SanDisk Extreme", date: date) == "sandisk-extreme-backup-2026-10-16", "slug")
            suite.expect(BackupNaming.defaultName(model: "  ++  ", date: date) == "drive-backup-2026-10-16", "no letters: drive")
            suite.expect(BackupNaming.defaultName(model: "Card Reader (SD/MMC)", date: date) == "card-reader-sd-mmc-backup-2026-10-16", "punctuation")
            suite.expect(BackupNaming.problem("") == "Enter a name for the backup.", "empty")
            suite.expect(BackupNaming.problem(".hidden") == "The name cannot start with a dot.", "dot")
            suite.expect(BackupNaming.problem("a/b") == "The name cannot contain a slash.", "slash")
            suite.expect(BackupNaming.problem("pi backup 2") == nil, "spaces are fine")
        }

        named("BackupFlow.testStageRowsFollowShrinkAndFormat") {
            let rows = BackupStageRows.rows(stage: .compressing, shrink: true, format: .imgXz)
            suite.expect(rows.map(\.id) == [.reading, .shrinking, .compressing, .verifying], "all four, got \(rows.map(\.id))")
            suite.expect(rows.map(\.state) == [.done, .done, .active, .pending], "states, got \(rows.map(\.state))")
            let plain = BackupStageRows.rows(stage: .reading, shrink: false, format: .img)
            suite.expect(plain.map(\.id) == [.reading, .verifying], "no shrink, no compress, got \(plain.map(\.id))")
            suite.expect(BackupStageRows.rows(stage: .finishing, shrink: true, format: .zip).allSatisfy { $0.state == .done }, "finishing: all done")
            suite.expect(BackupStageRows.rows(stage: .preflight, shrink: true, format: .zip).allSatisfy { $0.state == .pending }, "preflight: none started")
        }

        named("BackupFlow.testStatusLineAndCancelSentence") {
            func p(_ stage: BackupStage, _ done: UInt64) -> BackupProgress {
                BackupProgress(stage: stage, fraction: 0, overall: 0, bytesDone: done, bytesTotal: 100, detail: "pass 2 of 5")
            }
            suite.expect(BackupStageRows.status(nil, cancelling: false) == LuskoFlashStrings.authorising, "before anything: the password")
            suite.expect(BackupStageRows.status(p(.reading, 0), cancelling: false) == LuskoFlashStrings.authorising, "no byte yet: still the password")
            suite.expect(BackupStageRows.status(p(.reading, 1), cancelling: false) == "Reading the drive", "the first byte: reading")
            suite.expect(BackupStageRows.status(p(.shrinking, 0), cancelling: true) == "Cancelling…", "cancelling")
            suite.expect(BackupStageRows.line(p(.shrinking, 0), rate: BackupRate()) == "pass 2 of 5", "shrink shows its own detail")
            suite.expect(BackupStageRows.cancelNote(.reading) == "Cancel stops the read and deletes the partial image. The drive is not changed.", "read")
            suite.expect(BackupStageRows.cancelNote(nil) == BackupStageRows.cancelNote(.reading), "not started: same as reading")
            for stage in [BackupStage.shrinking, .compressing, .verifying, .finishing] {
                suite.expect(BackupStageRows.cancelNote(stage) == "The full image is already saved. Cancel stops this step and keeps that image.", "\(stage) keeps the image")
            }
        }

        named("BackupFlow.testRateAndTimeLeft") {
            var rate = BackupRate()
            func p(_ stage: BackupStage, _ done: UInt64) -> BackupProgress {
                BackupProgress(stage: stage, fraction: nil, overall: 0, bytesDone: done, bytesTotal: 1_000_000_000, detail: nil)
            }
            rate.add(p(.reading, 100_000_000), now: 10)
            suite.expect(rate.bytesPerSecond == nil, "one sample: no speed")
            rate.add(p(.reading, 300_000_000), now: 12)
            suite.expect(rate.bytesPerSecond == 100_000_000, "200 MB in 2 s, got \(String(describing: rate.bytesPerSecond))")
            suite.expect(rate.etaSeconds(p(.reading, 300_000_000)) == 7, "700 MB left at 100 MB/s")
            suite.expect(BackupStageRows.line(p(.reading, 300_000_000), rate: rate) == "300 MB of 1 GB · 100 MB/s · 0:07 remaining",
                         "got \(BackupStageRows.line(p(.reading, 300_000_000), rate: rate))")
            rate.add(p(.compressing, 10), now: 13)
            suite.expect(rate.bytesPerSecond == nil, "a new stage starts over")
            rate.add(p(.shrinking, 10), now: 14)
            rate.add(p(.shrinking, 20), now: 15)
            suite.expect(rate.bytesPerSecond == nil, "shrinking moves no bytes the bar can time")
        }

        named("BackupFlow.testCompletedSummaries") {
            let shrunk = BackupResultSummary.make(.completed(completion(shrunk: true)))
            suite.expect(shrunk.tone == .success && shrunk.title == "Backup complete", "complete")
            suite.expect(shrunk.detail == "Saved as pi.img.xz (2 GB). The image inside is 6 GB, shrunk from the 64 GB drive.", "got \(shrunk.detail)")
            suite.expect(shrunk.notices.isEmpty, "no notice")
            suite.expect(shrunk.actions == [.showInFinder("/b/pi.img.xz"), .restoreThis("/b/pi.img.xz"), .backUpAnother], "actions")
            suite.expect(shrunk.facts.map(\.label) == ["Folder", "SHA-256", "Checksum files"], "facts, got \(shrunk.facts.map(\.label))")
            let repaired = BackupResultSummary.make(.completed(completion(shrunk: true, repaired: true)))
            suite.expect(repaired.notices.map(\.kind) == [.backupRepaired] && repaired.notices[0].title == "The filesystem was repaired before shrinking",
                         "the e2fsck repair is called out")
            let btrfs = BackupResultSummary.make(.completed(completion(shrunk: false, note: "The last partition is btrfs, and only ext2, ext3 and ext4 can be shrunk.")))
            suite.expect(btrfs.notices.map(\.title) == ["Not shrunk"] && btrfs.notices[0].detail.contains("btrfs"), "the refusal reason is shown")
            suite.expect(btrfs.detail == "Saved as pi.img.xz (2 GB). The image inside is a copy of the whole 64 GB drive.", "got \(btrfs.detail)")
            let plain = BackupResultSummary.make(.completed(completion(shrunk: false, format: .img, kept: ["/b/pi.raw.img"])))
            suite.expect(plain.detail == "Saved as pi.img (2 GB), a copy of the whole drive.", "got \(plain.detail)")
            suite.expect(plain.facts.last == BackupFact(label: "Also kept", value: "pi.raw.img"), "kept images are listed")
        }

        named("BackupFlow.testFailuresOfferTheRightWayOut") {
            let busy = BackupResultSummary.make(.failed(BackupFailure(stage: .reading,
                                                                     reason: .read(.tool(code: "busy", message: "x", exit: 5)), keptImages: [])))
            suite.expect(busy.actions == [.forceUnmountRetry, .startOver] && busy.title == "The drive is in use" && busy.tone == .caution,
                         "busy: force unmount, got \(busy.actions)")
            suite.expect(busy.notices.first?.title == "Force unmounting is a last resort", "and the warning that goes with it")
            let room = BackupResultSummary.make(.failed(BackupFailure(stage: .preflight, reason: .shrinkDoesNotFit(neededBytes: 1), keptImages: [])))
            suite.expect(room.actions == [.withoutShrinkRetry, .startOver] && room.title == "Not enough room to shrink", "room: without shrinking")
            let io = BackupResultSummary.make(.failed(BackupFailure(stage: .reading, reason: .read(.tool(code: "io", message: "x", exit: 5)), keptImages: [])))
            suite.expect(io.actions == [.startOver] && io.tone == .failure, "another tool error: start over only")
            let kept = BackupResultSummary.make(.failed(BackupFailure(stage: .compressing, reason: .compress("bsdtar exited 1"), keptImages: ["/b/pi.img"])))
            suite.expect(kept.actions == [.showInFinder("/b/pi.img"), .startOver], "a kept image can be shown")
            let auth = BackupResultSummary.make(.failed(BackupFailure(stage: .reading, reason: .read(.notAuthorised), keptImages: [])))
            suite.expect(auth.title == "Not authorised" && auth.tone == .caution, "no password")
        }

        named("BackupFlow.testCancelledSummaries") {
            let reading = BackupResultSummary.make(.cancelled(BackupCancellation(stage: .reading, keptImages: [])))
            suite.expect(reading.detail == "The partial image was deleted. The drive was not changed." && reading.actions == [.startOver], "read cancelled")
            let later = BackupResultSummary.make(.cancelled(BackupCancellation(stage: .compressing, keptImages: ["/b/pi.img"])))
            suite.expect(later.detail == "The full image was kept: pi.img. The drive was not changed.", "got \(later.detail)")
            suite.expect(later.actions == [.showInFinder("/b/pi.img"), .startOver], "show the kept image")
        }

        named("BackupFlow.testPreflightLineAndStartGate") {
            suite.expect(BackupPreflightCopy.line(.proceed(shrink: true), freeBytes: 412_000_000_000, shrinkWanted: true)?.text
                         == "There is room to back up and shrink. The destination has 412 GB free.", "room")
            suite.expect(BackupPreflightCopy.line(.withoutShrinkOnly(neededWithShrink: 128_000_000_000), freeBytes: nil, shrinkWanted: true)?.tone == .caution, "caution")
            suite.expect(BackupPreflightCopy.line(.refuse(.destinationOnSource), freeBytes: nil, shrinkWanted: true)?.text
                         == BackupPreflightRefusal.destinationOnSource.message, "the refusal's own sentence")
            suite.expect(BackupPreflightCopy.line(nil, freeBytes: nil, shrinkWanted: true) == nil, "not checked yet")
            var s = LuskoFlashFixtures.backupState(step: .saveAs)
            suite.expect(s.canStart, "proceed + name + folder + source")
            s.preflight = .withoutShrinkOnly(neededWithShrink: 1)
            suite.expect(!s.canStart, "only the plain backup fits: not with shrink on")
            s.preflight = .refuse(.busy)
            suite.expect(!s.canStart, "refused")
            s.preflight = .proceed(shrink: true); s.name = "a/b"
            suite.expect(!s.canStart, "a bad name")
            s.name = "ok"; s.folder = nil
            suite.expect(!s.canStart, "no folder")
        }

        named("BackupFlow.testCoordinatorWalksToARunAndRetries") {
            let rows = [readRow("disk9", registry: 41), readRow("disk3")]
            let fake = FakeBackupRunner(result: .failed(BackupFailure(stage: .reading, reason: .read(.tool(code: "busy", message: "x", exit: 5)), keptImages: [])))
            fake.progress = [BackupProgress(stage: .reading, fraction: 0.5, overall: 0.2, bytesDone: 5, bytesTotal: 10, detail: nil)]
            var logged: [String] = []
            let lock = NSLock()
            let c = BackupCoordinator(dependencies: BackupFlowDependencies(
                scanSources: { .drives(rows) }, makeRunner: { fake }, helperPath: "/bin/true", preflight: environment(),
                shrinkAvailable: true, options: { FlashOptions(shrinkExtraFreeMiB: 512, keepUnshrunkImage: true) }, notifier: nil,
                today: { Date(timeIntervalSince1970: 1_792_140_000) }, defaultFolder: "/b", log: { line in lock.lock(); logged.append(line); lock.unlock() }))
            c.refresh()
            wait("the drive list", suite) { c.snapshot.rows.count == 2 }
            c.select(drive: "disk3")
            suite.expect(c.snapshot.selected == nil, "the system drive cannot be chosen")
            c.select(drive: "disk9")
            c.continueToSaveAs()
            suite.expect(c.snapshot.step == .saveAs && c.snapshot.name == "usb-flash-disk-backup-2026-10-16", "save as, named, got \(c.snapshot.name)")
            wait("the preflight", suite) { c.snapshot.preflight != nil }
            suite.expect(c.snapshot.preflight == .proceed(shrink: true), "room for it")
            c.confirm(); c.start()
            wait("the run", suite) { c.snapshot.step == .result }
            let request = fake.requests.first
            suite.expect(request?.source == FlashTarget(device: "disk9", registryID: 41, mediaBytes: 31_914_983_424), "the confirmed drive")
            suite.expect(request?.shrink == true && request?.extraFreeMiB == 512 && request?.keepRaw == true && request?.forceUnmount == false,
                         "options carried, no force")
            suite.expect(request?.destinationDirectory == "/b" && request?.baseName == "usb-flash-disk-backup-2026-10-16", "where")
            c.retryForcingUnmount()
            wait("the retry", suite) { fake.requests.count == 2 && c.snapshot.step == .result }
            suite.expect(fake.requests.last?.forceUnmount == true, "the retry forces the unmount")
            fake.result = .failed(BackupFailure(stage: .preflight, reason: .shrinkDoesNotFit(neededBytes: 1), keptImages: []))
            c.retryWithoutShrink()
            suite.expect(c.snapshot.step == .saveAs && !c.snapshot.shrink, "back to Save as with Shrink off")
            lock.lock(); let lines = logged; lock.unlock()
            suite.expect(lines.contains("Backup: Reading the drive"), "stages are logged, got \(lines)")
        }

        named("BackupFlow.testCoordinatorRefusesAChangedDriveBeforeReading") {
            var current = [readRow("disk9", registry: 41)]
            let lock = NSLock()
            let fake = FakeBackupRunner(result: .cancelled(BackupCancellation(stage: .reading, keptImages: [])))
            let c = BackupCoordinator(dependencies: BackupFlowDependencies(
                scanSources: { lock.lock(); defer { lock.unlock() }; return .drives(current) }, makeRunner: { fake },
                helperPath: "/bin/true", preflight: environment(), shrinkAvailable: false, options: { FlashOptions() }, notifier: nil,
                defaultFolder: "/b"))
            suite.expect(!c.snapshot.shrink, "no helpers: Shrink off")
            c.refresh()
            wait("rows", suite) { !c.snapshot.rows.isEmpty }
            c.select(drive: "disk9"); c.continueToSaveAs()
            wait("preflight", suite) { c.snapshot.preflight != nil }
            c.confirm()
            lock.lock(); current = [readRow("disk9", registry: 99)]; lock.unlock()  // swapped for another stick
            c.start()
            wait("the result", suite) { c.snapshot.step == .result }
            suite.expect(fake.requests.isEmpty, "nothing was read")
            if case .failed(let f)? = c.snapshot.result {
                suite.expect(f.message == "The drive changed or disappeared after you chose it. Nothing was read.", "said why, got \(f.message)")
            } else { suite.expect(false, "a failure, got \(String(describing: c.snapshot.result))") }
        }

        // MARK: disks

        named("FlashDisks.testRealMultiDiskListGivesPartitionsAndHidesContainers") {
            let list = LuskoFlashPolicyTests.fixture("list-multidisk.plist")
            guard let parts = FlashDisksPanel.partitions(listPlist: list) else { return suite.expect(false, "decodes") }
            suite.expect(parts.keys.sorted() == ["disk0", "disk6", "disk8"], "physical disks only, got \(parts.keys.sorted())")
            suite.expect(parts["disk6"]?.map(\.name) == ["EFI", "APFS"], "names, got \(String(describing: parts["disk6"]?.map(\.name)))")
            suite.expect(parts["disk0"]?.first?.name == "System firmware", "the ISC partition, got \(String(describing: parts["disk0"]?.first?.name))")
            suite.expect(FlashDisksPanel.synthesized(listPlist: list) == ["disk1", "disk2", "disk3", "disk7", "disk9"], "containers")
            suite.expect(FlashDisksPanel.tableName("GUID_partition_scheme") == "GUID (GPT)" && FlashDisksPanel.tableName("FDisk_partition_scheme") == "MBR"
                         && FlashDisksPanel.tableName(nil) == "No partition table", "tables")
        }

        named("FlashDisks.testOnlyExternalIdleDisksGetActions") {
            func part(_ content: String, mount: String? = nil) -> FlashDiskPartition {
                FlashDiskPartition(id: "x", name: "x", content: content, sizeBytes: 1, mountPoint: mount)
            }
            let vol = [FlashMountedVolume(name: "BOOT", mountPoint: "/Volumes/BOOT")]
            let mounted = FlashDisksPanel.card(facts: facts("disk9"), table: "MBR", partitions: [part("Windows_FAT_32", mount: "/Volumes/BOOT"), part("Linux")],
                                               volumes: vol, bootStores: boot, busy: [])
            suite.expect(mounted.actions == [.unmount, .eject] && mounted.lockedReason == nil, "mounted FAT + ext: unmount and eject, got \(mounted.actions)")
            let unmounted = FlashDisksPanel.card(facts: facts("disk9"), table: "MBR", partitions: [part("Windows_FAT_32"), part("Linux")],
                                                 volumes: [], bootStores: boot, busy: [])
            suite.expect(unmounted.actions == [.mount, .eject], "unmounted FAT: mount, got \(unmounted.actions)")
            let linuxOnly = FlashDisksPanel.card(facts: facts("disk9"), table: "MBR", partitions: [part("Linux")], volumes: [], bootStores: boot, busy: [])
            suite.expect(linuxOnly.actions == [.eject], "nothing macOS can mount: eject only, got \(linuxOnly.actions)")
            let apfs = FlashDisksPanel.card(facts: facts("disk6", removable: false, ejectable: false), table: "GUID (GPT)",
                                            partitions: [part("EFI"), part("Apple_APFS")], volumes: [], bootStores: boot, busy: [])
            suite.expect(apfs.actions == [.mount], "an unmounted APFS disk can mount; not ejectable, got \(apfs.actions)")
            let system = FlashDisksPanel.card(facts: facts("disk3"), table: "GUID (GPT)", partitions: [part("Apple_APFS")], volumes: vol,
                                              bootStores: boot, busy: [])
            suite.expect(system.actions.isEmpty && system.tags.contains(.system), "the system disk: nothing")
            let internalDisk = FlashDisksPanel.card(facts: facts("disk5", location: "Internal"), table: "MBR", partitions: [part("Windows_FAT_32")],
                                                    volumes: [], bootStores: boot, busy: [])
            suite.expect(internalDisk.actions.isEmpty && internalDisk.tags == [.internal], "internal: read-only")
            let sdSlot = FlashDisksPanel.card(facts: facts("disk4", bus: "Secure Digital", location: "Internal"), table: "MBR",
                                              partitions: [part("Windows_FAT_32")], volumes: [], bootStores: boot, busy: [])
            suite.expect(sdSlot.actions == [.mount, .eject] && !sdSlot.tags.contains(.internal), "the built-in SD slot is not internal")
            let busy = FlashDisksPanel.card(facts: facts("disk9"), table: "MBR", partitions: [part("Windows_FAT_32")], volumes: [],
                                            bootStores: boot, busy: ["disk9"])
            suite.expect(busy.actions.isEmpty && busy.tags.contains(.inUse), "a drive Flash is using: nothing")
            let image = FlashDisksPanel.card(facts: facts("disk12", ejectable: false, bus: "Virtual Interface", location: "File"),
                                             table: "MBR", partitions: [part("Linux")], volumes: [], bootStores: boot, busy: [])
            suite.expect(image.actions == [.eject] && image.tags == [.diskImage], "a disk image ejects (detaches)")
        }

        named("FlashDisks.testTheCommandIsUnprivilegedAndWholeDiskOnly") {
            let card = FlashDisksPanel.card(facts: facts("disk9"), table: "MBR",
                                            partitions: [FlashDiskPartition(id: "disk9s1", name: "B", content: "Windows_FAT_32", sizeBytes: 1, mountPoint: nil)],
                                            volumes: [], bootStores: boot, busy: [])
            suite.expect(FlashDisksPanel.command(.mount, card: card) == ["/usr/sbin/diskutil", "mountDisk", "/dev/disk9"], "mount")
            suite.expect(FlashDisksPanel.command(.eject, card: card) == ["/usr/sbin/diskutil", "eject", "/dev/disk9"], "eject")
            suite.expect(FlashDisksPanel.command(.unmount, card: card) == nil, "not offered: no command")
            var slice = card; slice.facts.bsdName = "disk9s1"; slice.actions = [.eject]
            suite.expect(FlashDisksPanel.command(.eject, card: slice) == nil, "never a slice")
            let system = FlashDisksPanel.card(facts: facts("disk3"), table: "", partitions: card.partitions, volumes: [], bootStores: boot, busy: [])
            suite.expect(DiskCommandCheck.allNil(system), "the system disk gets no command at all")
            suite.expect(FlashDisksPanel.resultLine(.eject, card: card, ok: true) == "USB Flash Disk was ejected.", "result line")
        }

        named("FlashDisks.testCatalogFromRealCaptures") {
            let runner = FlashFakeRunner()
            let d = FlashDriveCatalog.diskutil
            runner.responses["\(d) info -plist /"] = LuskoFlashPolicyTests.fixture("root.plist")
            runner.responses["\(d) apfs list -plist"] = LuskoFlashPolicyTests.fixture("apfs-list.plist")
            runner.responses["\(d) list -plist"] = LuskoFlashPolicyTests.fixture("list-multidisk.plist")
            runner.responses["\(d) info -plist disk0"] = LuskoFlashPolicyTests.fixture("disk0.plist")
            runner.responses["\(d) info -plist disk6"] = LuskoFlashPolicyTests.fixture("external-ssd.plist")
            let scan = FlashDisksCatalog(runner: runner, identity: { _ in FlashIdentity(registryID: 9, mediaBytes: nil) }).scan(busy: [])
            suite.expect(scan.message == nil, "no message")
            suite.expect(scan.cards.map(\.id) == ["disk6", "disk0"], "external first; disk8 has no info here, got \(scan.cards.map(\.id))")
            suite.expect(scan.cards.last?.actions.isEmpty == true && scan.cards.last?.tags.contains(.system) == true, "the multi-disk capture's disk0 is read-only")
            suite.expect(scan.cards.first?.table == "GUID (GPT)" && scan.cards.first?.subtitle == "4 TB · USB · GUID (GPT) · disk6",
                         "got \(String(describing: scan.cards.first?.subtitle))")
            let blind = FlashFakeRunner()
            suite.expect(FlashDisksCatalog(runner: blind, identity: { _ in nil }).scan(busy: []).cards.isEmpty, "no boot facts: nothing shown")
        }

        // Astra y3mwq (build 4353): a clean Mac with no drive showed "2 external drives", both Cryptex images with Eject.
        // Real capture: the boot disk, a Cryptex image macOS mounted under cryptexd, and a .dmg a person mounted.
        named("FlashDisks.testDiskImagesAreNotCountedAsDrivesAndMacOSImagesAreReadOnly") {
            let runner = FlashFakeRunner()
            let d = FlashDriveCatalog.diskutil
            runner.responses["\(d) info -plist /"] = LuskoFlashPolicyTests.fixture("root.plist")
            runner.responses["\(d) apfs list -plist"] = LuskoFlashPolicyTests.fixture("apfs-list.plist")
            runner.responses["\(d) list -plist"] = LuskoFlashPolicyTests.fixture("list-cryptex.plist")
            runner.responses["\(d) info -plist disk0"] = LuskoFlashPolicyTests.fixture("disk0.plist")
            runner.responses["\(d) info -plist disk6"] = LuskoFlashPolicyTests.fixture("cryptex-image.plist")
            runner.responses["\(d) info -plist disk14"] = LuskoFlashPolicyTests.fixture("user-image.plist")
            let cards = FlashDisksCatalog(runner: runner, identity: { _ in FlashIdentity(registryID: 9, mediaBytes: nil) }).scan(busy: []).cards
            suite.expect(cards.map(\.id) == ["disk6", "disk14", "disk0"], "images, then the internal disk, got \(cards.map(\.id))")
            suite.expect(FlashDisksPanel.headline(cards) == "No removable drive", "two images are not drives, got \(FlashDisksPanel.headline(cards))")
            let groups = FlashDisksPanel.groups(cards)
            suite.expect(groups.map(\.group) == [.drives, .images, .internal], "drives heading kept even when empty, got \(groups.map(\.group))")
            suite.expect(groups.first?.cards.isEmpty == true && FlashDiskGroup.drives.emptyLine != nil, "the empty drives group says so")
            suite.expect(groups.first { $0.group == .images }?.cards.map(\.id) == ["disk6", "disk14"], "both images under Disk images")
            guard let cryptex = cards.first(where: { $0.id == "disk6" }), let dmg = cards.first(where: { $0.id == "disk14" }) else {
                return suite.expect(false, "both images listed")
            }
            suite.expect(cryptex.actions.isEmpty && cryptex.tags == [.macOSImage], "macOS's own image: no Eject, got \(cryptex.actions) \(cryptex.tags)")
            suite.expect(cryptex.lockedReason?.contains("macOS attached this image") == true, "says why, got \(String(describing: cryptex.lockedReason))")
            suite.expect(DiskCommandCheck.allNil(cryptex), "and no command can be built for it")
            suite.expect(dmg.actions.contains(.eject) && dmg.tags.contains(.diskImage) && !dmg.tags.contains(.macOSImage),
                         "a person's .dmg still ejects, got \(dmg.actions) \(dmg.tags)")
        }

        named("FlashDisks.testHeadlineCountsOnlyDrives") {
            func card(_ id: String, bus: String = "USB", location: String = "External", volumes: [FlashMountedVolume] = []) -> FlashDiskCard {
                FlashDisksPanel.card(facts: facts(id, bus: bus, location: location), table: "MBR", partitions: [], volumes: volumes,
                                     bootStores: boot, busy: [])
            }
            let stick = card("disk9"), ssd = card("disk10", bus: "Thunderbolt")
            let image = card("disk12", bus: "Virtual Interface", location: "File")
            let named = card("disk14", bus: "Virtual Interface", location: "File",
                             volumes: [FlashMountedVolume(name: "Xcode_macOS_Cryptex_DDI", mountPoint: "/Volumes/DDI")])
            let mac = card("disk0", bus: "Apple Fabric", location: "Internal")
            suite.expect(FlashDisksPanel.headline([image, mac]) == "No removable drive", "images and internal disks are not drives")
            suite.expect(FlashDisksPanel.headline([stick, image, mac]) == "1 removable drive", "one stick")
            suite.expect(FlashDisksPanel.headline([stick, ssd, image]) == "2 removable drives", "a stick and an external SSD")
            suite.expect(FlashDisksPanel.groups([mac]).map(\.group) == [.drives, .internal], "no images: no images heading")
            suite.expect(named.tags == [.macOSImage] && named.actions.isEmpty, "a Cryptex volume name marks macOS's own image, got \(named.tags)")
            suite.expect(FlashDisksPanel.sorted([mac, image, stick]).map(\.id) == ["disk9", "disk12", "disk0"], "drives, images, internal")
        }

        // MARK: image tools

        named("ImageTools.testInputOutputAndTheTypedSize") {
            suite.expect(FlashImageToolMath.inputProblem(path: "/a/pi.img") == nil && FlashImageToolMath.inputProblem(path: "/a/PI.RAW") == nil, "raw images")
            suite.expect(FlashImageToolMath.inputProblem(path: "/a/pi.img.xz") != nil, "a compressed image is refused")
            suite.expect(FlashImageToolMath.defaultOutput(input: "/a/pi.img", kind: .shrink, exists: { _ in false }) == "/a/pi-shrunk.img", "shrink name")
            var taken: Set<String> = ["/a/pi-expanded.img", "/a/pi-expanded 2.img"]
            suite.expect(FlashImageToolMath.defaultOutput(input: "/a/pi.img", kind: .expand, exists: { taken.contains($0) }) == "/a/pi-expanded 3.img",
                         "never an existing file")
            taken = ["/a/pi.img"]
            suite.expect(FlashImageToolMath.defaultOutput(input: "/a/pi.img", kind: .shrink, exists: { taken.contains($0) }) != "/a/pi.img", "never the input")
            let input: UInt64 = 5_637_144_576
            suite.expect(FlashImageToolMath.parseTarget("", inputBytes: input) == .failure(.empty), "empty")
            suite.expect(FlashImageToolMath.parseTarget("lots", inputBytes: input) == .failure(.notANumber), "text")
            suite.expect(FlashImageToolMath.parseTarget("4", inputBytes: input) == .failure(.notLarger(minimumBytes: input + 1_048_576)), "smaller")
            suite.expect(FlashImageToolMath.parseTarget("5.637144576", inputBytes: input) == .failure(.notLarger(minimumBytes: input + 1_048_576)),
                         "the same size is not larger")
            suite.expect(FlashImageToolMath.parseTarget("16", inputBytes: input) == .success(15_999_172_608), "16 GB, whole MiB")
            suite.expect(FlashImageToolMath.parseTarget("31,9 GB", inputBytes: input) == .success(31_899_779_072), "a comma and GB")
            suite.expect(FlashImageToolMath.parseTarget("2001", inputBytes: input) == .failure(.tooLarge), "over 2 TB")
        }

        named("ImageTools.testRowsAndResults") {
            let rows = FlashImageToolMath.rows(kind: .expand, phase: .resize, finished: false)
            suite.expect(rows.map(\.title) == ["Copying out the Linux partition", "Checking the filesystem", "Growing the filesystem",
                                               "Checking it again", "Writing the new image", "Verifying the new image"], "no read-the-drive row")
            suite.expect(rows.map(\.state) == [.done, .done, .active, .pending, .pending, .pending], "states")
            let shrunk = FlashImageToolMath.result(shrink: .shrunk(inputBytes: 64_000_000_000, outputBytes: 6_000_000_000, repaired: true, outputPath: "/o"))
            suite.expect(shrunk.title == "Image shrunk" && shrunk.outputPath == "/o" && shrunk.repaired, "shrunk")
            suite.expect(shrunk.detail == "Shrunk from 64 GB to 6 GB. The original file is unchanged. The filesystem needed repairs first, so data that was already damaged may be gone.",
                         "got \(shrunk.detail)")
            let refused = FlashImageToolMath.result(shrink: .refused(message: LuskoFlashShrinkRefusal.logicalPartitions.message))
            suite.expect(refused.tone == .caution && refused.detail.contains("NOOBS") && refused.outputPath == nil, "logical refusal")
            let grown = FlashImageToolMath.result(expand: .shrunk(LuskoFlashShrinkReport(inputBytes: 6_000_000_000, outputBytes: 16_000_000_000,
                                                                                         blockSize: 4096, blocksBefore: 1, blocksAfter: 2)), output: "/g")
            suite.expect(grown.title == "Image expanded" && grown.outputPath == "/g" && grown.detail.hasPrefix("Grown from 6 GB to 16 GB."), "grown: \(grown.detail)")
            let btrfs = FlashImageToolMath.result(expand: .refused(.notExt(.btrfs)), output: "/g")
            suite.expect(btrfs.outputPath == nil && btrfs.title == "This image cannot be expanded", "refused expand has no output")
        }

        named("ImageTools.testCoordinatorChecksThenRuns") {
            let fake = FakeImageToolRunner()
            fake.expandResult = .shrunk(LuskoFlashShrinkReport(inputBytes: 6_000_000_000, outputBytes: 16_000_000_000, blockSize: 4096,
                                                               blocksBefore: 1, blocksAfter: 2))
            let c = FlashImageToolCoordinator(available: true, makeRunner: { fake }, options: { FlashOptions() }, size: { _ in 6_000_000_000 })
            c.open(.expand)
            c.chooseInput(path: "/a/pi.img")
            suite.expect(c.snapshot.targetText == "8" && c.snapshot.outputPath?.hasSuffix("pi-expanded.img") == true, "a first suggestion and a name")
            c.setTarget("4")
            suite.expect(!c.snapshot.canStart, "a size below the image cannot start")
            c.start()
            suite.expect(fake.expandedTo == nil, "and nothing ran")
            c.setTarget("16")
            suite.expect(c.snapshot.canStart, "16 GB can start")
            c.start()
            wait("the expand", suite) { c.snapshot.result != nil }
            suite.expect(fake.expandedTo == 15_999_172_608 && c.snapshot.result?.title == "Image expanded", "ran with the typed size")
            let off = FlashImageToolCoordinator(available: false, makeRunner: { nil }, options: { FlashOptions() }, size: { _ in 1 })
            off.open(.shrink); off.chooseInput(path: "/a/pi.img")
            suite.expect(!off.snapshot.canStart, "no helpers: never starts")
            let bad = FlashImageToolCoordinator(available: true, makeRunner: { fake }, options: { FlashOptions() }, size: { _ in 1 })
            bad.open(.shrink); bad.chooseInput(path: "/a/pi.img.gz")
            suite.expect(!bad.snapshot.canStart && bad.snapshot.inputProblem != nil, "a compressed input never starts")
        }

        // MARK: fixtures and options

        named("FlashFixtures.testTheI77StatesCoverEveryScreen") {
            let fixtures = LuskoFlashFixtures.i77
            suite.expect(fixtures.count == 48, "48 states, got \(fixtures.count)")
            suite.expect(Set(fixtures.map(\.name)).count == 48, "unique names")
            suite.expect(Set(fixtures.map(\.screen.mode)) == Set(FlashPageMode.allCases), "every page")
            suite.expect(fixtures.filter { $0.view == .flashSheet }.count == 2 && fixtures.filter { $0.view == .backupSheet }.count == 1
                         && fixtures.filter { $0.view == .log }.count == 2, "sheets and the log")
            let outcomes = Set(fixtures.compactMap { $0.screen.flash.outcome.map { "\($0.kind)" } })
            suite.expect(outcomes == ["partial", "success", "notExpanded"], "exit 9 and exit 10 shown, got \(outcomes.sorted())")
            var backups = Set<String>()
            for f in fixtures { if let r = f.screen.backup.result { backups.insert(BackupResultSummary.make(r).title) } }
            suite.expect(backups == ["Backup complete", "The drive is in use", "Not enough room to shrink", "Backup cancelled"], "got \(backups.sorted())")
            let notes = fixtures.compactMap { f -> String? in
                guard case .completed(let c)? = f.screen.backup.result else { return nil }
                return c.shrinkNote
            }
            suite.expect(notes.contains { $0.contains("btrfs") } && notes.contains { $0.contains("NOOBS") }, "btrfs and logical refusals shown")
            suite.expect(fixtures.contains { $0.screen.flash.tracker?.canCancel == false }, "the locked Cancel during the resize")
        }

        named("FlashOptions.testBackupOptionsRoundTripAndClamp") {
            let name = "vorss.tests.lusko-flash.options-i77"
            guard let defaults = UserDefaults(suiteName: name) else { return suite.expect(false, "a private defaults suite") }
            defaults.removePersistentDomain(forName: name)
            defer { defaults.removePersistentDomain(forName: name) }
            let store = FlashOptionsStore(defaults: defaults)
            suite.expect(store.options.shrinkExtraFreeMiB == 256 && !store.options.keepUnshrunkImage, "defaults: 256 MiB, raw not kept")
            store.options = FlashOptions(shrinkExtraFreeMiB: 1024, keepUnshrunkImage: true)
            suite.expect(FlashOptionsStore(defaults: defaults).options.shrinkExtraFreeMiB == 1024
                         && FlashOptionsStore(defaults: defaults).options.keepUnshrunkImage, "persist")
            defaults.set(99_999, forKey: FlashOptionsStore.extraFreeKey)
            suite.expect(FlashOptionsStore(defaults: defaults).options.shrinkExtraFreeMiB == 4096, "an out-of-range stored value is clamped")
            defaults.set(-5, forKey: FlashOptionsStore.extraFreeKey)
            suite.expect(FlashOptionsStore(defaults: defaults).options.shrinkExtraFreeMiB == 0, "and from below")
        }

        // MARK: the Flash window (app windows, docs/design/apps)

        named("FlashWindow.testImageSlotCopy") {
            suite.expect(FlashWindowCopy.badge(name: "ubuntu-24.04.2-desktop-arm64.iso") == "ISO", "an .iso is badged ISO")
            suite.expect(FlashWindowCopy.badge(name: "raspios-bookworm-arm64.img.xz") == "XZ", "the outer extension wins")
            suite.expect(FlashWindowCopy.badge(name: "firmware") == "IMG", "no extension: IMG")
            suite.expect(FlashWindowCopy.badge(name: "a.backup-image") == "IMG", "a long or odd extension: IMG")
            let file = LuskoFlashFixtures.image(name: "ubuntu.iso")
            suite.expect(FlashWindowCopy.origin(file) == "from Downloads", "a file says its folder, got \(String(describing: FlashWindowCopy.origin(file)))")
            var fetched = file
            fetched.origin = .url("https://downloads.raspberrypi.com/raspios/image.img.xz")
            suite.expect(FlashWindowCopy.origin(fetched) == "from downloads.raspberrypi.com", "a download says its host")
            suite.expect(FlashWindowCopy.traitTags(FlashImageTraits(hasMBRSignature: true, hasGPTHeader: true, isISO9660: true))
                         == ["ISO 9660", "GPT"], "ISO and GPT; GPT hides the protective MBR")
            suite.expect(FlashWindowCopy.traitTags(FlashImageTraits(hasMBRSignature: true)) == ["MBR"], "MBR alone")
            suite.expect(FlashWindowCopy.traitTags(FlashImageTraits()).isEmpty, "nothing read, nothing claimed")
        }

        named("FlashWindow.testDriveAndWriteSlotCopy") {
            let volume = { (name: String) in FlashMountedVolume(name: name, mountPoint: "/Volumes/\(name)") }
            suite.expect(FlashWindowCopy.holds([]) == "Nothing on it is mounted. Everything on it is erased.", "no volumes")
            suite.expect(FlashWindowCopy.holds([volume("BOOT")]) == "Holds BOOT today.", "one volume")
            suite.expect(FlashWindowCopy.holds([volume("BOOT"), volume("rootfs")]) == "Holds BOOT and rootfs today.", "two volumes")
            suite.expect(FlashWindowCopy.holds([volume("photos-2025"), volume("a"), volume("b"), volume("c")])
                         == "Holds photos-2025 and 3 other volumes today.", "four volumes")
            suite.expect(FlashWindowCopy.writeHeadline(kind: .flash, bytes: 2_800_000_000, drives: []) == nil, "no drive: no headline")
            let one = FlashWindowCopy.writeHeadline(kind: .flash, bytes: 2_800_000_000, drives: [LuskoFlashFixtures.stick])
            suite.expect(one?.0 == "2.8 GB onto" && one?.1 == "SanDisk Ultra", "one drive, got \(String(describing: one))")
            let two = FlashWindowCopy.writeHeadline(kind: .flash, bytes: 2_800_000_000, drives: [LuskoFlashFixtures.stick, LuskoFlashFixtures.sdCard])
            suite.expect(two?.1 == "2 drives", "two drives are counted")
            let clone = FlashWindowCopy.writeHeadline(kind: .clone, bytes: 31_914_983_424, drives: [LuskoFlashFixtures.sdCard])
            suite.expect(clone?.0 == "Copy 31.9 GB onto", "a clone copies, got \(String(describing: clone))")
            suite.expect(FlashWindowCopy.finishStep(verify: true, expand: false).title == "Validate, then eject", "verify on")
            suite.expect(FlashWindowCopy.finishStep(verify: false, expand: false).title == "Eject when done", "verify off")
            suite.expect(FlashWindowCopy.finishStep(verify: true, expand: true).title == "Validate, grow, eject", "verify and grow")
        }

        named("FlashWindow.testProgressScreenCopy") {
            var writing = FlashProgressTracker(compressedSource: false, verify: true)
            writing.apply(.phase("write"), now: 0)
            writing.apply(.progress(phase: "write", done: 3_800_000_000, total: 6_100_000_000), now: 10)
            writing.apply(.progress(phase: "write", done: 3_841_200_000, total: 6_100_000_000), now: 11)
            let hero = FlashWindowCopy.heroLine(writing, target: "SanDisk Ultra")
            suite.expect(hero.verb == "Writing" && hero.rest == "3.8 of 6.1 GB to SanDisk Ultra", "got \(hero)")
            suite.expect(FlashWindowCopy.percent(0.623) == 62 && FlashWindowCopy.percent(0.999) == 99
                         && FlashWindowCopy.percent(1) == 100 && FlashWindowCopy.percent(-0.1) == 0, "whole percent, 100 only at the end")
            let lanes = FlashWindowCopy.lanes(writing)
            suite.expect(lanes.map(\.title) == ["Write", "Validate"] && lanes.map(\.weight) == [6, 3], "write then validate, got \(lanes.map(\.title))")
            suite.expect(lanes.first?.active == true && abs((lanes.first?.fraction ?? 0) - 0.6297) < 0.001, "the write lane fills")
            suite.expect(lanes.last?.caption == "Waits for the write" && lanes.last?.fraction == 0, "validate waits")
            let then = FlashWindowCopy.then(writing)
            suite.expect(then?.title == "Validate" && then?.detail == "~2 min", "6.1 GB at 41.2 MB/s is about 2 min, got \(String(describing: then))")

            var mixedUnits = FlashProgressTracker(compressedSource: false, verify: false)
            mixedUnits.apply(.progress(phase: "write", done: 900_000_000, total: 6_100_000_000), now: 0)
            suite.expect(FlashWindowCopy.heroLine(mixedUnits, target: "X").rest == "900 MB of 6.1 GB to X", "units differ: both kept")
            suite.expect(FlashWindowCopy.lanes(mixedUnits).map(\.title) == ["Write"], "no validate lane when it is off")
            suite.expect(FlashWindowCopy.then(mixedUnits)?.title == "Eject", "then eject")

            var checking = writing
            checking.apply(.progress(phase: "verify", done: 2_100_000_000, total: 6_100_000_000), now: 20)
            suite.expect(FlashWindowCopy.heroLine(checking, target: "SanDisk Ultra").verb == "Validating", "validating")
            suite.expect(FlashWindowCopy.lanes(checking).map(\.caption) == ["Done", "2.1 GB / 6.1 GB"], "got \(FlashWindowCopy.lanes(checking).map(\.caption))")

            let waiting = FlashProgressTracker(compressedSource: false, verify: true)
            suite.expect(FlashWindowCopy.heroLine(waiting, target: "X").verb == LuskoFlashStrings.authorising, "the password wait says so")
            suite.expect(FlashWindowCopy.then(waiting) == nil, "nothing runs yet, so nothing comes next")

            suite.expect(FlashWindowCopy.timeLeft(seconds: 30) == "under a minute", "under a minute")
            suite.expect(FlashWindowCopy.timeLeft(seconds: 150) == "about 3 min", "rounds")
            suite.expect(FlashWindowCopy.timeLeft(seconds: 3900) == "about 1 h 5 min", "hours and minutes")
            suite.expect(FlashWindowCopy.timeLeft(seconds: 7200) == "about 2 h", "whole hours")
            suite.expect(FlashWindowCopy.timeLeft(seconds: nil) == nil && FlashWindowCopy.timeLeft(seconds: .infinity) == nil, "no estimate")
            suite.expect(FlashWindowCopy.keepPluggedIn(["SanDisk Ultra"]) == "Keep SanDisk Ultra plugged in. Flash tells you when it is safe to remove.", "one drive")
            suite.expect(FlashWindowCopy.keepPluggedIn(["A", "B"]).hasPrefix("Keep all 2 drives plugged in."), "several drives")
        }

        named("FlashWindow.testSpeedHistoryKeepsOneSampleASecondForAMinute") {
            func moving(_ bytesPerSecond: Double, stage: String = "write") -> FlashProgressTracker {
                var t = FlashProgressTracker(compressedSource: false, verify: true)
                t.apply(.progress(phase: stage, done: 0, total: 10_000_000_000), now: 0)
                t.apply(.progress(phase: stage, done: UInt64(bytesPerSecond), total: 10_000_000_000), now: 1)
                return t
            }
            var history = FlashSpeedHistory()
            history.record(FlashProgressTracker(compressedSource: false, verify: true), now: 0)
            history.record(nil, now: 0)
            history.record(moving(30_000_000, stage: "verify"), now: 0)
            suite.expect(history.samples.isEmpty, "no speed, no tracker or validating: nothing recorded")
            history.record(moving(41_200_000), now: 100.2)
            history.record(moving(39_000_000), now: 100.9)
            suite.expect(history.samples == [39_000_000], "the same second keeps one sample, the latest")
            history.record(moving(9_000_000), now: 101.1)
            suite.expect(history.samples == [39_000_000, 9_000_000], "a new second adds one")
            for second in 102..<172 { history.record(moving(20_000_000), now: Double(second)) }
            suite.expect(history.samples.count == FlashSpeedHistory.capacity, "a minute at most, got \(history.samples.count)")
            suite.expect(history.scaleTop == 20_000_000, "20 MB/s tops at 20, got \(history.scaleTop)")
            var scale = FlashSpeedHistory()
            suite.expect(scale.scaleTop == 1_000_000, "empty: 1 MB/s")
            scale.record(moving(41_200_000), now: 0)
            suite.expect(scale.scaleTop == 50_000_000, "41.2 MB/s tops at 50, got \(scale.scaleTop)")
            scale.record(moving(120_000_000), now: 1)
            suite.expect(scale.scaleTop == 200_000_000, "120 MB/s tops at 200, got \(scale.scaleTop)")
        }

        return count
    }
}

/// Helper for the "no command for a read-only card" check.
enum DiskCommandCheck {
    static func allNil(_ card: FlashDiskCard) -> Bool {
        FlashDiskAction.allCases.allSatisfy { FlashDisksPanel.command($0, card: card) == nil }
    }
}
