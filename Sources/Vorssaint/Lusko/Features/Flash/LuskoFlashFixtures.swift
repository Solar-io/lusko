// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. One `FlashFlowState` per screen, built THROUGH the real model (policy rows,
// image notices, the progress tracker's own events, `FlashOutcomes.map`), so a screenshot of a
// fixture shows what the shipped decisions produce, not a hand-drawn picture of them. Used by the
// fixture renderer (`Tools/lusko-flash-render.sh`) and pinned by a test. The drives and images are
// SYNTHETIC: no hardware is involved.

import Foundation

/// What the renderer draws for a fixture: the page, one of the two confirm sheets, or the log window.
enum LuskoFlashFixtureView: Equatable { case page, flashSheet, backupSheet, log }

struct LuskoFlashFixture {
    var name: String
    var screen: FlashScreen
    var unavailable: String?
    var view: LuskoFlashFixtureView = .page
    var logLines: [String] = []

    /// The Write image flow (I5 fixtures).
    var state: FlashFlowState { screen.flash }
    /// Draw the confirm sheet (a separate image) instead of the page.
    var sheet: Bool { view == .flashSheet }

    init(name: String, state: FlashFlowState, unavailable: String? = nil, sheet: Bool = false) {
        self.name = name
        self.screen = FlashScreen(flash: state)
        self.unavailable = unavailable
        self.view = sheet ? .flashSheet : .page
    }

    init(name: String, screen: FlashScreen, view: LuskoFlashFixtureView = .page, logLines: [String] = []) {
        self.name = name
        self.screen = screen
        self.view = view
        self.logLines = logLines
    }
}

enum LuskoFlashFixtures {
    // MARK: building blocks

    static let boot = FlashBootStores(wholeDisks: ["disk0", "disk3", "disk6"])

    static func facts(_ id: String, _ model: String, _ size: UInt64, bus: String = "USB", location: String = "External",
                      writable: Bool = true, removable: Bool = true, registry: UInt64) -> FlashDriveFacts {
        FlashDriveFacts(bsdName: id, model: model, isWholeDisk: true, isWritable: writable, isRemovable: removable,
                        isEjectable: true, sizeBytes: size, registryID: registry, interconnect: bus, location: location)
    }

    static func row(_ facts: FlashDriveFacts, image: UInt64, volumes: [FlashMountedVolume] = [],
                    source: Set<String> = []) -> FlashDriveRow {
        FlashDriveRows.row(for: FlashDriveEntry(facts: facts, volumes: volumes), bootStores: boot, imageBytes: image,
                           sourceWholeDisks: source)
    }

    static let imageBytes: UInt64 = 2_800_000_000

    static func image(name: String = "raspios-bookworm-arm64.img.xz", kind: FlashSourceKind = .xz,
                      traits: FlashImageTraits = FlashImageTraits(hasMBRSignature: true)) -> FlashImageSummary {
        FlashImageSummary(path: "/Users/tester/Downloads/\(name)", name: name, kind: kind,
                          plan: FlashSourcePlan(path: "/Users/tester/Downloads/\(name)", kind: kind, zipEntry: nil),
                          bytes: imageBytes, sha256: String(repeating: "ab", count: 32), traits: traits,
                          notices: FlashNotices.image(traits), stagedPath: nil)
    }

    static var sdCard: FlashDriveRow {
        row(facts("disk5", "SD Card Reader", 31_914_983_424, bus: "Secure Digital", location: "Internal", registry: 11), image: imageBytes)
    }
    static var stick: FlashDriveRow {
        row(facts("disk9", "SanDisk Ultra", 31_914_983_424, registry: 12), image: imageBytes,
            volumes: [FlashMountedVolume(name: "BOOT", mountPoint: "/Volumes/BOOT"),
                      FlashMountedVolume(name: "rootfs", mountPoint: "/Volumes/rootfs")])
    }
    static var bigDrive: FlashDriveRow {
        row(facts("disk10", "Samsung BAR Plus", 128_000_000_000, registry: 13), image: imageBytes)
    }
    static var lockedStick: FlashDriveRow {
        row(facts("disk11", "Kingston DataTraveler", 16_000_000_000, writable: false, registry: 14), image: imageBytes)
    }
    static var tinyStick: FlashDriveRow {
        row(facts("disk12", "Generic Flash Disk", 1_000_000_000, registry: 15), image: imageBytes)
    }
    static var systemDisk: FlashDriveRow {
        row(facts("disk6", "Samsung PSSD T9", 4_000_787_030_016, registry: 16), image: imageBytes)
    }
    static var holdsImage: FlashDriveRow {
        row(facts("disk13", "Lexar JumpDrive", 64_000_000_000, registry: 17), image: imageBytes, source: ["disk13"])
    }
    static var oddSize: FlashDriveRow {
        row(facts("disk14", "No-name USB 2.0", 31_914_983_425, registry: 18), image: imageBytes)
    }

    static func tracker(compressed: Bool = true, verify: Bool = true, _ events: [(FlashEvent, Double)]) -> FlashProgressTracker {
        var t = FlashProgressTracker(compressedSource: compressed, verify: verify)
        for (event, now) in events { t.apply(event, now: now) }
        return t
    }

    static func outcome(_ record: FlashRunRecord, label: String = "SanDisk Ultra, 31.9 GB") -> FlashOutcome {
        FlashOutcomes.map(record, driveLabel: label)
    }

    static func record(exit: Int32, error: (String, String, UInt64)? = nil, result: (UInt64, Bool)? = nil,
                       phase: String? = nil, cancel: Bool = false, stderr: String = "") -> FlashRunRecord {
        FlashRunRecord(exitStatus: exit, lastError: error.map { (code: $0.0, message: $0.1, wrote: $0.2) },
                       result: result.map { (written: $0.0, sha256: "ab", verified: $0.1) }, lastPhase: phase,
                       cancelRequested: cancel, skipValidationRequested: false, imageBytes: imageBytes,
                       stderrTail: stderr, sourceFailure: nil)
    }

    // MARK: states

    static func driveStep(rows: [FlashDriveRow], image: FlashImageSummary = image(), selected: String? = nil,
                          step: FlashStep = .drive, typed: String = "") -> FlashFlowState {
        var s = FlashFlowState()
        s.step = step; s.imageStatus = .ready; s.image = image; s.rows = rows
        s.selectedDrive = selected; s.typedText = typed
        return s
    }

    static func progressState(_ t: FlashProgressTracker, cancelling: Bool = false) -> FlashFlowState {
        var s = driveStep(rows: [stick], selected: "disk9", step: .progress)
        s.tracker = t; s.activeLabel = "SanDisk Ultra, 31.9 GB"; s.cancelling = cancelling
        return s
    }

    static func resultState(_ outcome: FlashOutcome, tracker: FlashProgressTracker? = nil) -> FlashFlowState {
        var s = driveStep(rows: [stick], selected: "disk9", step: .result)
        s.outcome = outcome; s.activeLabel = "SanDisk Ultra, 31.9 GB"; s.tracker = tracker
        return s
    }

    static var all: [LuskoFlashFixture] {
        let flashing = tracker([(.phase("validate"), 0), (.phase("unmount"), 1), (.phase("write"), 2),
                                (.progress(phase: "write", done: 100_000_000, total: imageBytes), 3),
                                (.progress(phase: "write", done: 1_100_000_000, total: imageBytes), 50),
                                (.progress(phase: "write", done: 1_170_000_000, total: imageBytes), 51),
                                (.progress(phase: "write", done: 1_240_000_000, total: imageBytes), 52)])
        let verifying = tracker([(.phase("write"), 0), (.progress(phase: "write", done: imageBytes, total: imageBytes), 100),
                                 (.phase("sync"), 101), (.phase("verify"), 102),
                                 (.progress(phase: "verify", done: 200_000_000, total: imageBytes), 103),
                                 (.progress(phase: "verify", done: 1_580_000_000, total: imageBytes), 126),
                                 (.progress(phase: "verify", done: 1_640_000_000, total: imageBytes), 127),
                                 (.progress(phase: "verify", done: 1_700_000_000, total: imageBytes), 128)])
        let finishing = tracker([(.phase("verify"), 0), (.phase("eject"), 1)])
        let done = tracker([(.phase("write"), 0), (.phase("verify"), 1), (.phase("eject"), 2),
                            (.result(written: imageBytes, sha256: "ab", verified: true), 3)])
        let windows = FlashImageTraits(hasMBRSignature: false, hasGPTHeader: false, isISO9660: true,
                                       isoLabel: "CCCOMA_X64FRE_EN-US_DV9", looksLikeWindows: true)
        var reading = FlashFlowState(); reading.imageStatus = .reading(bytes: 1_420_000_000)
        var failed = FlashFlowState()
        failed.imageStatus = .failed("The image is damaged or truncated (decoder failed (gunzip)).")

        return [
            LuskoFlashFixture(name: "01-image-empty", state: FlashFlowState()),
            LuskoFlashFixture(name: "02-image-reading", state: reading),
            LuskoFlashFixture(name: "03-image-failed", state: failed),
            LuskoFlashFixture(name: "04-drive-list", state: driveStep(
                rows: [sdCard, stick, bigDrive, lockedStick, tinyStick, systemDisk, holdsImage, oddSize], selected: "disk5")),
            LuskoFlashFixture(name: "05-drive-none", state: driveStep(rows: [])),
            LuskoFlashFixture(name: "06-drive-image-warnings", state: driveStep(
                rows: [sdCard], image: image(name: "Win11_23H2_English_x64.iso", kind: .raw, traits: windows), selected: "disk5")),
            LuskoFlashFixture(name: "07-confirm-small", state: driveStep(rows: [sdCard], selected: "disk5", step: .confirm), sheet: true),
            LuskoFlashFixture(name: "08-confirm-typed-partial", state: driveStep(
                rows: [stick, bigDrive], selected: "disk10", step: .confirm, typed: "dis"), sheet: true),
            LuskoFlashFixture(name: "09-confirm-typed-mounted", state: driveStep(
                rows: [stick], selected: "disk9", step: .confirm, typed: "disk9"), sheet: true),
            LuskoFlashFixture(name: "10-progress-authorising", state: progressState(
                tracker([]))),
            LuskoFlashFixture(name: "11-progress-flashing", state: progressState(flashing)),
            LuskoFlashFixture(name: "12-progress-verifying", state: progressState(verifying)),
            LuskoFlashFixture(name: "13-progress-finishing", state: progressState(finishing)),
            LuskoFlashFixture(name: "14-progress-cancelling", state: progressState(flashing, cancelling: true)),
            LuskoFlashFixture(name: "15-result-success", state: resultState(
                outcome(record(exit: 0, result: (imageBytes, true), phase: "eject")), tracker: done)),
            LuskoFlashFixture(name: "16-result-eject-failed", state: resultState(
                outcome(record(exit: 8, error: ("eject", "x", imageBytes), result: (imageBytes, true), phase: "eject")), tracker: done)),
            LuskoFlashFixture(name: "17-result-failed-partial", state: resultState(
                outcome(record(exit: 5, error: ("write", "write failed at byte 1240000000", 1_240_000_000), phase: "write")))),
            LuskoFlashFixture(name: "18-result-verify-failed", state: resultState(
                outcome(record(exit: 7, error: ("verify", "mismatch", imageBytes), phase: "verify")))),
            LuskoFlashFixture(name: "19-result-cancelled", state: resultState(
                outcome(record(exit: 6, error: ("write", "cancelled", 524_288_000), phase: "write", cancel: true)))),
            LuskoFlashFixture(name: "20-result-not-authorised", state: resultState(
                outcome(record(exit: 1, stderr: "sudo: no password was provided\nsudo: a password is required\n")))),
            LuskoFlashFixture(name: "21-unavailable", state: FlashFlowState(), unavailable: LuskoFlashStrings.notInApplications),
        ]
    }
}
