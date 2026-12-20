// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 + I8.3. One `FlashScreen` per new screen state (URL source, clone, several drives, restore with and
// without growing the partition, back up with every result, Disks, the image tools, the log), built THROUGH the real
// model: policy rows, `FlashOutcomes.map` for exit 9 and exit 10, `BackupResultSummary` for backups, the shrink's
// own refusal messages, `FlashURLSource.parse` for the URL error, `FlashLog.redact` for the log. A screenshot shows
// what the shipped decisions produce. Drives and files are SYNTHETIC: no hardware is involved.

import Foundation

extension LuskoFlashFixtures {
    // MARK: building blocks

    static var piCard: FlashDriveRow {
        row(facts("disk4", "SanDisk Extreme", 63_864_569_856, bus: "Secure Digital", location: "Internal", registry: 21), image: imageBytes,
            volumes: [FlashMountedVolume(name: "bootfs", mountPoint: "/Volumes/bootfs")])
    }

    static var spareStick: FlashDriveRow {
        row(facts("disk7", "Samsung FIT Plus", 64_023_257_088, registry: 22), image: imageBytes)
    }

    static func readRows() -> [FlashDriveRow] {
        let entries = [
            FlashDriveEntry(facts: facts("disk4", "SanDisk Extreme", 63_864_569_856, bus: "Secure Digital", location: "Internal", registry: 21),
                            volumes: [FlashMountedVolume(name: "bootfs", mountPoint: "/Volumes/bootfs")]),
            FlashDriveEntry(facts: facts("disk9", "SanDisk Ultra", 31_914_983_424, registry: 12), volumes: []),
            FlashDriveEntry(facts: facts("disk11", "Kingston DataTraveler", 16_000_000_000, writable: false, registry: 14), volumes: []),
            FlashDriveEntry(facts: facts("disk6", "Samsung PSSD T9", 4_000_787_030_016, registry: 16), volumes: []),
        ]
        return FlashDriveRows.buildSources(entries: entries, bootStores: boot)
    }

    static let backupMeta = BackupMeta(v: 1, imageSha256: String(repeating: "cd", count: 32), imageBytes: 5_368_709_120,
                                       artifactSha256: String(repeating: "ef", count: 32), format: "img.xz", shrunk: true,
                                       sourceModel: "SanDisk Extreme, 63.9 GB", sourceMediaBytes: 63_864_569_856, table: "mbr",
                                       created: "2026-10-16T08:41:00Z", luskoVersion: "1.4.0")

    static func backupImage(checksum: RestoreChecksumState = .verified, meta: BackupMeta? = backupMeta,
                            prediction: FlashExpandPrediction = .growable(nearEnd: true), repaired: Bool = false) -> FlashImageSummary {
        var m = meta
        if repaired { m?.repaired = true }
        var notices = FlashNotices.image(FlashImageTraits(hasMBRSignature: true))
        if checksum == .absent { notices.append(FlashNotices.noChecksumFile) }
        if m?.repaired == true { notices.append(FlashNotices.backupRepaired) }
        var summary = FlashImageSummary(path: "/Users/tester/Backups/pi-kitchen-2026-10-16.img.xz", name: "pi-kitchen-2026-10-16.img.xz",
                                        kind: .xz, plan: FlashSourcePlan(path: "/Users/tester/Backups/pi-kitchen-2026-10-16.img.xz", kind: .xz, zipEntry: nil),
                                        bytes: 5_368_709_120, sha256: String(repeating: "cd", count: 32),
                                        traits: FlashImageTraits(hasMBRSignature: true), notices: notices, stagedPath: nil)
        summary.restore = FlashRestoreInfo(checksum: checksum, meta: m)
        summary.expandPrediction = prediction
        return summary
    }

    static func restoreState(step: FlashStep = .drive, image: FlashImageSummary = backupImage(), rows: [FlashDriveRow]? = nil,
                             selected: [String] = ["disk7"], typed: String = "") -> FlashFlowState {
        var s = FlashFlowState()
        s.kind = .restore; s.step = step; s.imageStatus = .ready; s.image = image
        s.rows = rows ?? [row(facts("disk7", "Samsung FIT Plus", 64_023_257_088, registry: 22), image: image.bytes),
                          row(facts("disk9", "SanDisk Ultra", 31_914_983_424, registry: 12), image: image.bytes)]
        s.selectedDrives = selected; s.typedText = typed; s.expandCapable = true
        return s
    }

    static func screen(_ mode: FlashPageMode, flash: FlashFlowState = FlashFlowState()) -> FlashScreen {
        FlashScreen(mode: mode, flash: flash)
    }

    static func progress(_ stage: BackupStage, fraction: Double?, done: UInt64 = 0, total: UInt64 = 0, detail: String? = nil) -> BackupProgress {
        BackupProgress(stage: stage, fraction: fraction, overall: BackupProgressModel.overall(stage: stage, fraction: fraction, shrink: true),
                       bytesDone: done, bytesTotal: total, detail: detail)
    }

    static func backupState(step: BackupStep, preflight: BackupPreflightDecision? = .proceed(shrink: true)) -> BackupFlowState {
        var s = BackupFlowState()
        s.rows = readRows(); s.shrinkAvailable = true; s.shrink = true
        s.step = step
        if step != .drive {
            s.selected = "disk4"; s.source = s.rows.first { $0.id == "disk4" }
            s.folder = "/Users/tester/Backups"; s.name = "sandisk-extreme-backup-2026-10-16"; s.format = .imgXz
            s.preflight = preflight
        } else {
            s.selected = "disk4"
        }
        return s
    }

    static func backupRunning(_ p: BackupProgress, samples: [(Double, UInt64)] = []) -> BackupFlowState {
        var s = backupState(step: .progress)
        s.progress = p
        for (t, d) in samples { var q = p; q.bytesDone = d; s.rate.add(q, now: t) }
        return s
    }

    static func backupResult(_ result: BackupResult) -> BackupFlowState {
        var s = backupState(step: .result); s.result = result
        return s
    }

    static func completion(shrunk: Bool = true, note: String? = nil, repaired: Bool = false) -> BackupCompletion {
        BackupCompletion(artifactPath: "/Users/tester/Backups/sandisk-extreme-backup-2026-10-16.img.xz",
                         artifactBytes: shrunk ? 1_912_602_624 : 9_404_416_000,
                         artifactSHA256: "3f9c2a71d0b84e6a95c1f07e2b38d4a6c5e9f1027b8a3d6e4c0f5a19b2d7e88c",
                         imageSHA256: String(repeating: "cd", count: 32), imageBytes: shrunk ? 5_637_144_576 : 63_864_569_856,
                         format: .imgXz, sourceMediaBytes: 63_864_569_856, shrunk: shrunk, shrinkNote: note, repaired: repaired,
                         checksumPath: "/Users/tester/Backups/sandisk-extreme-backup-2026-10-16.img.xz.sha256",
                         metaPath: "/Users/tester/Backups/sandisk-extreme-backup-2026-10-16.img.xz.lusko.json", keptImages: [])
    }

    static func diskCards() -> [FlashDiskCard] {
        let pi = FlashDisksPanel.card(
            facts: facts("disk4", "SanDisk Extreme", 63_864_569_856, bus: "Secure Digital", location: "Internal", registry: 21),
            table: "MBR",
            partitions: [FlashDiskPartition(id: "disk4s1", name: "bootfs", content: "Windows_FAT_32", sizeBytes: 536_870_912, mountPoint: "/Volumes/bootfs"),
                         FlashDiskPartition(id: "disk4s2", name: "Linux", content: "Linux", sizeBytes: 63_322_652_672, mountPoint: nil)],
            volumes: [FlashMountedVolume(name: "bootfs", mountPoint: "/Volumes/bootfs")], bootStores: boot, busy: [])
        let stick = FlashDisksPanel.card(
            facts: facts("disk9", "SanDisk Ultra", 31_914_983_424, registry: 12), table: "MBR",
            partitions: [FlashDiskPartition(id: "disk9s1", name: "UNTITLED", content: "Windows_FAT_32", sizeBytes: 31_913_934_848, mountPoint: nil)],
            volumes: [], bootStores: boot, busy: [])
        let ssd = FlashDisksPanel.card(
            facts: facts("disk6", "Samsung PSSD T9", 4_000_787_030_016, removable: false, registry: 16), table: "GUID (GPT)",
            partitions: [FlashDiskPartition(id: "disk6s1", name: "EFI", content: "EFI", sizeBytes: 209_715_200, mountPoint: nil),
                         FlashDiskPartition(id: "disk6s2", name: "4TB SSD", content: "Apple_APFS", sizeBytes: 4_000_577_273_856, mountPoint: nil)],
            volumes: [FlashMountedVolume(name: "4TB SSD", mountPoint: "/Volumes/4TB SSD")], bootStores: boot, busy: [])
        let mac = FlashDisksPanel.card(
            facts: facts("disk0", "APPLE SSD AP4096Z", 4_002_222_325_760, bus: "Apple Fabric", location: "Internal", removable: false, registry: 1),
            table: "GUID (GPT)",
            partitions: [FlashDiskPartition(id: "disk0s1", name: "System firmware", content: "Apple_APFS_ISC", sizeBytes: 576_716_800, mountPoint: nil),
                         FlashDiskPartition(id: "disk0s2", name: "Macintosh HD", content: "Apple_APFS", sizeBytes: 3_996_276_899_840, mountPoint: nil),
                         FlashDiskPartition(id: "disk0s3", name: "Recovery", content: "Apple_APFS_Recovery", sizeBytes: 5_368_664_064, mountPoint: nil)],
            volumes: [FlashMountedVolume(name: "Macintosh HD", mountPoint: "/")], bootStores: FlashBootStores(wholeDisks: ["disk0", "disk3"]), busy: [])
        return FlashDisksPanel.sorted([mac, ssd, stick, pi])
    }

    static func tool(_ kind: FlashImageToolKind, input: Bool = true, target: String = "") -> FlashImageToolState {
        var t = FlashImageToolState()
        t.available = true; t.kind = kind
        if input {
            t.inputPath = "/Users/tester/Backups/pi-kitchen.img"; t.inputBytes = 63_864_569_856
            t.outputPath = "/Users/tester/Backups/pi-kitchen-\(kind == .shrink ? "shrunk" : "expanded").img"
            if kind == .expand { t.inputPath = "/Users/tester/Backups/pi-kitchen-shrunk.img"; t.inputBytes = 5_637_144_576
                t.outputPath = "/Users/tester/Backups/pi-kitchen-shrunk-expanded.img" }
        }
        t.targetText = target
        return t
    }

    static var logLines: [String] {
        let raw = [
            "Flash: write image chosen, 2024-11-19-raspios-bookworm-arm64-lite.img.xz",
            "URL source: https://sam:hunter2@files.example.net/images/pi.img.xz?token=8f2c19d0",
            "URL source: redirect 302 to https://cdn.example.net/pi.img.xz?X-Amz-Signature=deadbeef",
            "URL source: HTTP 200",
            "Flash: image ready, 2.8 GB, SHA-256 checked before any drive is offered",
            "Flash: SanDisk Ultra, 31.9 GB (disk9), Samsung FIT Plus, 64 GB (disk7) confirmed",
            "Flash: Flashing",
            "Flash: Validating",
            "Flash: 2 of 2 drives written and validated",
            "Backup: SanDisk Extreme, 63.9 GB (disk4) to sandisk-extreme-backup-2026-10-16.img.xz, shrink on",
            "Backup: Reading the drive",
            "Backup: Shrinking the Linux partition",
            "Backup: Compressing",
            "Backup: Checking the backup",
            "Backup: complete, sandisk-extreme-backup-2026-10-16.img.xz, shrunk true, repaired false",
        ]
        var t = 1_792_140_000.0  // 2026-10-16 08:40 UTC
        return raw.map { line in
            t += 37
            return FlashLogStore.timestamp(Date(timeIntervalSince1970: t)) + " " + FlashLog.redact(line)
        }
    }

    // MARK: the states

    static var i77: [LuskoFlashFixture] {
        let urlError: String = {
            if case .failure(let e) = FlashURLSource.parse("ftp://mirror.example.org/raspios.img.xz") { return e.message }
            return "?"
        }()
        var urlForm = screen(.write); urlForm.url = FlashURLDraft(open: true, address: "https://files.example.net/images/pi-kitchen.img.xz",
                                                                  username: "sam", password: "hunter2")
        var downloading = urlForm
        downloading.flash.imageStatus = .downloading(received: 1_240_000_000, total: 2_800_000_000)
        var refused = screen(.write); refused.url = FlashURLDraft(open: true, address: "ftp://mirror.example.org/raspios.img.xz")
        refused.flash.imageStatus = .failed(urlError)
        var fromURL = driveStep(rows: [stick, spareStick], selected: "disk9")
        fromURL.image?.origin = .url("https://files.example.net/images/pi-kitchen.img.xz")
        fromURL.image?.name = "pi-kitchen.img.xz"
        fromURL.image?.notices.append(FlashNotices.url(.credentialsMovedFromURL))

        var cloneSource = FlashFlowState(); cloneSource.kind = .clone; cloneSource.sourceRows = readRows()
        var cloneTargets = FlashFlowState(); cloneTargets.kind = .clone; cloneTargets.step = .drive
        let source = readRows().first { $0.id == "disk9" }!  // SanDisk Ultra, 31.9 GB
        cloneTargets.cloneSource = source
        cloneTargets.rows = FlashCloneRules.targetRows([
            row(facts("disk9", "SanDisk Ultra", 31_914_983_424, registry: 12), image: source.facts.sizeBytes),
            row(facts("disk7", "Samsung FIT Plus", 64_023_257_088, registry: 22), image: source.facts.sizeBytes),
            row(facts("disk12", "Generic Flash Disk", 1_000_000_000, registry: 15), image: source.facts.sizeBytes),
        ], source: source)
        cloneTargets.selectedDrives = ["disk7"]

        var multi = driveStep(rows: [sdCard, stick, spareStick, tinyStick])
        multi.selectedDrives = ["disk9", "disk7"]
        var confirmMulti = multi; confirmMulti.step = .confirm; confirmMulti.typedText = "erase 2"
        let multiFlashing = tracker([(.phase("write"), 0), (.progress(phase: "write", done: 600_000_000, total: imageBytes), 20),
                                     (.progress(phase: "write", done: 760_000_000, total: imageBytes), 24)])
        var multiProgress = multi; multiProgress.step = .progress; multiProgress.tracker = multiFlashing
        multiProgress.activeLabel = LuskoFlashStrings.multiLabel(count: 2)

        let labels = ["disk9": stick.label, "disk7": spareStick.label]
        var partialRecord = record(exit: FlashExit.partial.rawValue, phase: "verify")
        partialRecord.devices = [FlashDeviceRecord(dev: "disk9", written: imageBytes, sha256: "ab", verified: true, completed: true),
                                 FlashDeviceRecord(dev: "disk7", failureCode: "io", failureMessage: "the drive was unplugged", failureWrote: 812_646_400)]
        var partial = multi; partial.step = .result; partial.activeLabel = LuskoFlashStrings.multiLabel(count: 2)
        partial.outcome = FlashOutcomes.map(partialRecord, driveLabel: "2 drives", driveLabels: labels, expectedDevices: ["disk9", "disk7"])

        var restoreReading = FlashFlowState(); restoreReading.kind = .restore; restoreReading.imageStatus = .reading(bytes: 2_310_000_000)
        var restoreDamaged = FlashFlowState(); restoreDamaged.kind = .restore
        restoreDamaged.imageStatus = .failed("The backup file is damaged (its SHA-256 does not match pi-kitchen-2026-10-16.img.xz.sha256). Nothing was written.")
        let restoreReady = restoreState()
        let restoreNoExpand = restoreState(image: backupImage(checksum: .absent, prediction: .notGrowable(.notExt)))
        let restoreConfirm = restoreState(step: .confirm, rows: [row(facts("disk7", "Samsung FIT Plus", 64_023_257_088, registry: 22), image: 5_368_709_120)])
        let restoreWriting = tracker(compressed: true, verify: true, [(.phase("write"), 0),
                                     (.progress(phase: "write", done: 2_100_000_000, total: 5_368_709_120), 30),
                                     (.progress(phase: "write", done: 2_390_000_000, total: 5_368_709_120), 34)])
        var restoreWritingE = restoreWriting; restoreWritingE.expand = true
        var restoreProg = restoreState(step: .progress); restoreProg.tracker = restoreWritingE; restoreProg.activeLabel = spareStick.label
        var expanding = FlashProgressTracker(compressedSource: true, verify: true, expand: true)
        for (e, t) in [(FlashEvent.phase("write"), 0.0), (.phase("verify"), 60), (.phase("expand"), 120),
                       (.progress(phase: "expand-resize", done: 420, total: 1000), 130)] { expanding.apply(e, now: t) }
        var restoreExpanding = restoreState(step: .progress); restoreExpanding.tracker = expanding; restoreExpanding.activeLabel = spareStick.label
        var restoreDone = restoreState(step: .result); restoreDone.activeLabel = spareStick.label; restoreDone.tracker = expanding
        restoreDone.outcome = outcome(record(exit: 0, result: (5_368_709_120, true), phase: "eject"), label: spareStick.label)
        var notExpandedRecord = record(exit: FlashExit.notExpanded.rawValue, error: ("expand_fsckBefore", "e2fsck exited 4", 5_368_709_120),
                                       result: (5_368_709_120, true), phase: "expand")
        notExpandedRecord.devices = [FlashDeviceRecord(dev: "disk7", written: 5_368_709_120, verified: true, completed: true,
                                                       notExpandedCode: "expand_fsckBefore")]
        var restoreNotExpanded = restoreState(step: .result); restoreNotExpanded.activeLabel = spareStick.label
        restoreNotExpanded.outcome = outcome(notExpandedRecord, label: spareStick.label)

        var b = FlashScreen(mode: .backup)
        func backup(_ s: BackupFlowState, free: UInt64? = 412_000_000_000) -> FlashScreen { var x = b; x.backup = s; x.backupFree = free; return x }
        b.backup = backupState(step: .drive)
        let reading = backupRunning(progress(.reading, fraction: 0.31, done: 19_800_000_000, total: 63_864_569_856),
                                    samples: [(100, 19_400_000_000), (103, 19_660_000_000), (105, 19_800_000_000)])
        let shrinking = backupRunning(progress(.shrinking, fraction: 0.46, detail: "Checking the filesystem (pass 3 of 5)"))
        let compressing = backupRunning(progress(.compressing, fraction: 0.62, done: 3_495_000_000, total: 5_637_144_576),
                                        samples: [(500, 3_300_000_000), (504, 3_495_000_000)])
        let refusedBtrfs = LuskoFlashShrinkRefusal.notExt(.btrfs).message
        let refusedLogical = LuskoFlashShrinkRefusal.logicalPartitions.message

        var disks = FlashScreen(mode: .disks); disks.disks.cards = diskCards(); disks.tool.available = true
        var disksWorking = disks
        disksWorking.disks.working = "disk9"
        disksWorking.disks.lastResult = "SanDisk Extreme was unmounted."
        disksWorking.disks.cards = diskCards().map { card in
            guard card.id == "disk4" else { return card }
            return FlashDisksPanel.card(facts: card.facts, table: card.table, partitions: card.partitions, volumes: card.volumes,
                                        bootStores: boot, busy: ["disk4"])
        }
        func toolScreen(_ t: FlashImageToolState) -> FlashScreen {
            var x = FlashScreen(mode: .disks); x.tool = t; x.disks.cards = Array(diskCards().prefix(1)); return x
        }
        var shrinkRunning = tool(.shrink); shrinkRunning.running = true; shrinkRunning.phase = .resize; shrinkRunning.fraction = 0.52
        shrinkRunning.detail = "Shrinking the filesystem (pass 2 of 5)"
        var shrinkDone = tool(.shrink)
        shrinkDone.result = FlashImageToolMath.result(shrink: .shrunk(inputBytes: 63_864_569_856, outputBytes: 5_637_144_576, repaired: true,
                                                                      outputPath: "/Users/tester/Backups/pi-kitchen-shrunk.img"))
        var shrinkRefused = tool(.shrink); shrinkRefused.result = FlashImageToolMath.result(shrink: .refused(message: refusedLogical))
        var expandDone = tool(.expand, target: "64")
        expandDone.result = FlashImageToolMath.result(
            expand: .shrunk(LuskoFlashShrinkReport(inputBytes: 5_637_144_576, outputBytes: 63_999_983_616, blockSize: 4096,
                                                   blocksBefore: 1_310_720, blocksAfter: 15_564_544)),
            output: "/Users/tester/Backups/pi-kitchen-shrunk-expanded.img")

        return [
            LuskoFlashFixture(name: "01-write-start", screen: screen(.write)),
            LuskoFlashFixture(name: "02-write-url-form", screen: urlForm),
            LuskoFlashFixture(name: "03-write-url-downloading", screen: downloading),
            LuskoFlashFixture(name: "04-write-url-refused", screen: refused),
            LuskoFlashFixture(name: "05-write-url-ready", screen: screen(.write, flash: fromURL)),
            LuskoFlashFixture(name: "06-clone-source", screen: screen(.write, flash: cloneSource)),
            LuskoFlashFixture(name: "07-clone-targets", screen: screen(.write, flash: cloneTargets)),
            LuskoFlashFixture(name: "08-write-multi-chosen", screen: screen(.write, flash: multi)),
            LuskoFlashFixture(name: "09-confirm-multi-typed", screen: screen(.write, flash: confirmMulti), view: .flashSheet),
            LuskoFlashFixture(name: "10-progress-multi-locked", screen: screen(.write, flash: multiProgress)),
            LuskoFlashFixture(name: "11-result-partial", screen: screen(.write, flash: partial)),
            LuskoFlashFixture(name: "12-restore-start", screen: screen(.restore)),
            LuskoFlashFixture(name: "13-restore-reading", screen: screen(.restore, flash: restoreReading)),
            LuskoFlashFixture(name: "14-restore-damaged", screen: screen(.restore, flash: restoreDamaged)),
            LuskoFlashFixture(name: "15-restore-ready-expand", screen: screen(.restore, flash: restoreReady)),
            LuskoFlashFixture(name: "16-restore-no-checksum-no-expand", screen: screen(.restore, flash: restoreNoExpand)),
            LuskoFlashFixture(name: "17-restore-confirm", screen: screen(.restore, flash: restoreConfirm), view: .flashSheet),
            LuskoFlashFixture(name: "18-restore-progress-writing", screen: screen(.restore, flash: restoreProg)),
            LuskoFlashFixture(name: "19-restore-progress-expanding", screen: screen(.restore, flash: restoreExpanding)),
            LuskoFlashFixture(name: "20-restore-result-expanded", screen: screen(.restore, flash: restoreDone)),
            LuskoFlashFixture(name: "21-restore-result-not-expanded", screen: screen(.restore, flash: restoreNotExpanded)),
            LuskoFlashFixture(name: "22-backup-drive", screen: b),
            LuskoFlashFixture(name: "23-backup-save-as", screen: backup(backupState(step: .saveAs))),
            LuskoFlashFixture(name: "24-backup-save-as-no-room-to-shrink", screen: backup(backupState(step: .saveAs, preflight: .withoutShrinkOnly(neededWithShrink: 128_000_000_000)), free: 70_000_000_000)),
            LuskoFlashFixture(name: "25-backup-save-as-refused", screen: backup(backupState(step: .saveAs, preflight: .refuse(.destinationOnSource)))),
            LuskoFlashFixture(name: "26-backup-confirm", screen: backup(backupState(step: .confirm)), view: .backupSheet),
            LuskoFlashFixture(name: "27-backup-progress-reading", screen: backup(reading)),
            LuskoFlashFixture(name: "28-backup-progress-shrinking", screen: backup(shrinking)),
            LuskoFlashFixture(name: "29-backup-progress-compressing", screen: backup(compressing)),
            LuskoFlashFixture(name: "30-backup-result-shrunk", screen: backup(backupResult(.completed(completion())))),
            LuskoFlashFixture(name: "31-backup-result-repaired", screen: backup(backupResult(.completed(completion(repaired: true))))),
            LuskoFlashFixture(name: "32-backup-result-not-shrunk-btrfs", screen: backup(backupResult(.completed(completion(shrunk: false, note: refusedBtrfs))))),
            LuskoFlashFixture(name: "33-backup-result-not-shrunk-logical", screen: backup(backupResult(.completed(completion(shrunk: false, note: refusedLogical))))),
            LuskoFlashFixture(name: "34-backup-result-busy", screen: backup(backupResult(.failed(BackupFailure(
                stage: .reading, reason: .read(.tool(code: "busy", message: "unmount failed", exit: 5)), keptImages: []))))),
            LuskoFlashFixture(name: "35-backup-result-no-room-to-shrink", screen: backup(backupResult(.failed(BackupFailure(
                stage: .preflight, reason: .shrinkDoesNotFit(neededBytes: 128_000_000_000), keptImages: []))))),
            LuskoFlashFixture(name: "36-backup-result-cancelled-reading", screen: backup(backupResult(.cancelled(BackupCancellation(stage: .reading, keptImages: []))))),
            LuskoFlashFixture(name: "37-backup-result-cancelled-kept", screen: backup(backupResult(.cancelled(BackupCancellation(
                stage: .compressing, keptImages: ["/Users/tester/Backups/sandisk-extreme-backup-2026-10-16.img"]))))),
            LuskoFlashFixture(name: "38-disks", screen: disks),
            LuskoFlashFixture(name: "39-disks-working", screen: disksWorking),
            LuskoFlashFixture(name: "40-tool-shrink-ready", screen: toolScreen(tool(.shrink))),
            LuskoFlashFixture(name: "41-tool-shrink-running", screen: toolScreen(shrinkRunning)),
            LuskoFlashFixture(name: "42-tool-shrink-result-repaired", screen: toolScreen(shrinkDone)),
            LuskoFlashFixture(name: "43-tool-shrink-refused-logical", screen: toolScreen(shrinkRefused)),
            LuskoFlashFixture(name: "44-tool-expand-ready", screen: toolScreen(tool(.expand, target: "64"))),
            LuskoFlashFixture(name: "45-tool-expand-size-too-small", screen: toolScreen(tool(.expand, target: "4"))),
            LuskoFlashFixture(name: "46-tool-expand-result", screen: toolScreen(expandDone)),
            LuskoFlashFixture(name: "47-log", screen: FlashScreen(), view: .log, logLines: logLines),
            LuskoFlashFixture(name: "48-log-empty", screen: FlashScreen(), view: .log, logLines: []),
        ]
    }
}
