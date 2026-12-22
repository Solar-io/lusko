// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. The progress screen's model (Etcher's four phases: decompressing, flashing,
// verifying, finishing, with speed and ETA) and the mapping from the helper's exit code and
// JSON lines to the message the owner reads. Foundation only; time is passed in, so the
// tests drive it with hardcoded clocks.

import Foundation

// MARK: - Phases

enum FlashPhaseID: String, Equatable {
    case decompressing, flashing, verifying, expanding, finishing

    var title: String {
        switch self {
        case .decompressing: return LuskoFlashStrings.phaseDecompressing
        case .flashing:      return LuskoFlashStrings.phaseFlashing
        case .verifying:     return LuskoFlashStrings.phaseVerifying
        case .expanding:     return LuskoFlashStrings.phaseExpanding
        case .finishing:     return LuskoFlashStrings.phaseFinishing
        }
    }
}

enum FlashPhaseState: Equatable { case pending, active, done }

struct FlashPhaseRow: Equatable, Identifiable {
    var id: FlashPhaseID
    var state: FlashPhaseState
    var title: String { id.title }
}

/// Where the run is, coarser than the helper's six phases.
enum FlashStage: Equatable {
    /// `sudo` is up and waiting for the administrator password (no line from the helper yet).
    case authorising
    /// The helper is validating and unmounting.
    case preparing
    case flashing, verifying
    /// The root tool is growing the last ext partition of every verified drive (`--expand`, I8.4). Its events
    /// (`phase expand`, `progress expand-fsck|expand-resize|expand-check`) arrive after the verify pass and BEFORE
    /// the result line, and their done/total are per-mille, not bytes.
    case expanding
    case finishing, finished
}

/// Which of the expand phase's three steps is running (the tool's progress phase names).
enum FlashExpandStep: String, Equatable {
    case checking = "expand-fsck", growing = "expand-resize", checkingResult = "expand-check"

    var title: String {
        switch self {
        case .checking: return LuskoFlashStrings.expandChecking
        case .growing: return LuskoFlashStrings.expandGrowing
        case .checkingResult: return LuskoFlashStrings.expandCheckingResult
        }
    }
}

struct FlashProgressTracker: Equatable {
    var compressedSource: Bool
    var verify: Bool
    /// The run was started with `--expand`: the phase list carries a "Growing the partition" row.
    var expand: Bool
    private(set) var stage: FlashStage = .authorising
    private(set) var expandStep: FlashExpandStep?
    private(set) var done: UInt64 = 0
    private(set) var total: UInt64 = 0
    private var samples: [(time: Double, done: UInt64)] = []
    /// Speed is measured over this many seconds of progress lines.
    static let window = 5.0

    init(compressedSource: Bool, verify: Bool, expand: Bool = false) {
        self.compressedSource = compressedSource
        self.verify = verify
        self.expand = expand
    }

    static func == (a: FlashProgressTracker, b: FlashProgressTracker) -> Bool {
        a.compressedSource == b.compressedSource && a.verify == b.verify && a.expand == b.expand && a.stage == b.stage
            && a.expandStep == b.expandStep && a.done == b.done && a.total == b.total
    }

    mutating func apply(_ event: FlashEvent, now: Double) {
        switch event {
        case .phase(let name):
            switch name {
            case "validate", "unmount": stage = .preparing
            case "write": enter(.flashing)
            case "sync": enter(.flashing)
            case "verify": enter(.verifying)
            case "expand": enter(.expanding)
            case "eject": enter(.finishing)
            default: break
            }
        case .progress(let phase, let d, let t):
            if phase == "verify" { enter(.verifying) } else if phase == "write" { enter(.flashing) }
            if phase == "expand" || phase.hasPrefix("expand-") {
                // Per-mille of one step of one drive, not bytes: never a speed, and never the verify bar's figure.
                enter(.expanding)
                let step = FlashExpandStep(rawValue: phase)
                if step != expandStep { expandStep = step; samples = [] }
                done = d; total = t
                return
            }
            done = d; total = t
            samples.append((now, d))
            samples.removeAll { now - $0.time > Self.window }
        case .result, .deviceResult:
            stage = .finished
        case .error, .target, .readResult:
            break
        }
    }

    private mutating func enter(_ next: FlashStage) {
        if stage != next {
            // A new phase restarts the byte counters, speed and ETA.
            if next == .flashing || next == .verifying || next == .expanding { done = 0; total = 0; samples = [] }
            if next != .expanding { expandStep = nil }
            stage = next
        }
    }

    /// The first progress line of a stage must not be mistaken for the end of an earlier one.
    var fraction: Double? {
        guard (stage == .flashing || stage == .verifying || stage == .expanding), total > 0 else { return nil }
        return min(1, Double(done) / Double(total))
    }

    /// Expand progress is per-mille, so there is no speed (and no ETA) during it.
    var bytesPerSecond: Double? {
        guard stage != .expanding, let first = samples.first, let last = samples.last, last.time - first.time >= 0.5,
              last.done >= first.done else { return nil }
        return Double(last.done - first.done) / (last.time - first.time)
    }

    var etaSeconds: Double? {
        guard let speed = bytesPerSecond, speed > 0, total >= done else { return nil }
        return Double(total - done) / speed
    }

    /// The phase list the screen draws. "Decompressing" appears only for a compressed source, and is
    /// already done by the time the helper starts (the whole image was decoded before the prompt).
    var phases: [FlashPhaseRow] {
        var ids: [FlashPhaseID] = []
        if compressedSource { ids.append(.decompressing) }
        ids.append(.flashing)
        if verify { ids.append(.verifying) }
        if expand { ids.append(.expanding) }
        ids.append(.finishing)
        let current: FlashPhaseID? = {
            switch stage {
            case .authorising, .preparing: return nil
            case .flashing: return .flashing
            case .verifying: return .verifying
            case .expanding: return .expanding
            case .finishing: return .finishing
            case .finished: return nil
            }
        }()
        return ids.map { id in
            if stage == .finished { return FlashPhaseRow(id: id, state: .done) }
            if id == .decompressing { return FlashPhaseRow(id: id, state: .done) }
            guard let current, let index = ids.firstIndex(of: current), let mine = ids.firstIndex(of: id)
            else { return FlashPhaseRow(id: id, state: .pending) }
            return FlashPhaseRow(id: id, state: mine < index ? .done : (mine == index ? .active : .pending))
        }
    }

    var statusText: String {
        switch stage {
        case .authorising: return LuskoFlashStrings.authorising
        case .preparing:   return LuskoFlashStrings.preparing
        case .expanding:
            return expandStep?.title ?? FlashPhaseID.expanding.title
        case .flashing, .verifying, .finishing, .finished:
            return phases.first { $0.state == .active }?.title ?? LuskoFlashStrings.phaseFinishing
        }
    }

    /// The filesystem resize cannot be interrupted safely (design §4 step 4), so Cancel is disabled while it runs.
    var canCancel: Bool { !(stage == .expanding && expandStep == .growing) }

    /// Validation can be skipped only once it is the running phase (the data is already written
    /// and flushed then); earlier there is nothing to skip yet.
    var canSkipValidation: Bool { stage == .verifying }
}

// MARK: - Outcomes

enum FlashOutcomeKind: Equatable {
    case success
    /// Written (and validated, unless skipped) but the drive did not eject.
    case ejectFailed
    case failed
    case cancelled
    case notAuthorised
    /// Multi-target (exit 9): at least one drive was written and validated and at least one failed.
    case partial
    /// Exit 10: written and validated, but the partition was not grown (the data on the drive is the image).
    case notExpanded
}

/// How one drive of a multi-target or clone run ended.
enum FlashDeviceState: Equatable {
    case verified
    /// Written, but the validation pass was off.
    case written
    case failed
    /// Written and validated; the partition was not grown.
    case notExpanded
    /// No word from the tool about this drive (the run stopped first).
    case unknown
}

struct FlashDeviceOutcome: Equatable, Identifiable {
    var dev: String
    var label: String
    var state: FlashDeviceState
    var written: UInt64
    var detail: String
    var id: String { dev }
}

struct FlashOutcome: Equatable {
    var kind: FlashOutcomeKind
    var title: String
    var detail: String
    var wroteBytes: UInt64
    var verified: Bool
    /// The drive may hold a partial image and is not usable until flashed again.
    var driveMayBeDamaged: Bool
    /// Validation was skipped while running; the data is written and flushed but the helper did
    /// not get to eject, so the app must.
    var needsEject: Bool = false
    /// One entry per drive for a multi-target or clone run (empty for a single-drive write).
    var devices: [FlashDeviceOutcome] = []
    /// Exit 10: the machine-readable reason (`expand_<reason>`), and whether the card needs a look.
    var expandCode: String?
    var needsAttention = false

    /// Exit 10 counts: the image IS on the drive, validated.
    var isSuccess: Bool { kind == .success || kind == .ejectFailed || kind == .notExpanded }
}

/// What the tool said about one drive, gathered by the session in event order.
struct FlashDeviceRecord: Equatable {
    var dev: String
    var written: UInt64 = 0
    var sha256 = ""
    var verified = false
    /// A per-drive `result` line arrived.
    var completed = false
    /// A `target` line with state `failed`.
    var failureCode: String?
    var failureMessage: String?
    var failureWrote: UInt64 = 0
    /// A `target` line with state `notExpanded`.
    var notExpandedCode: String?
    var notExpandedMessage: String?
}

/// The 20 reasons the root tool gives for `exit 10`, in the words the owner reads (design: `FlashExpandReason`).
/// `needsAttention` is true when the drive's state, not just its size, deserves a check.
enum FlashExpandNotices {
    struct Entry: Equatable {
        var detail: String
        var needsAttention: Bool
    }

    static func reason(forCode code: String) -> FlashExpandReason? {
        guard code.hasPrefix("expand_") else { return nil }
        return FlashExpandReason(rawValue: String(code.dropFirst("expand_".count)))
    }

    static func entry(_ reason: FlashExpandReason) -> Entry {
        func benign(_ text: String) -> Entry { Entry(detail: LuskoToolWords.text(text) + " " + LuskoFlashStrings.expandLater, needsAttention: false) }
        func attention(_ text: String) -> Entry { Entry(detail: LuskoToolWords.text(text), needsAttention: true) }
        switch reason {
        case .unverified:
            return benign("The drive was written, but its partition was not grown because the write was not validated.")
        case .identity:
            return attention("The drive was written and validated, but it changed afterwards (it was unplugged or swapped), so its partition was not grown. Check the drive before you use it.")
        case .reopen:
            return benign("The drive was written and validated, but it could not be opened again to grow its partition.")
        case .blockSize:
            return benign("The drive was written and validated, but it does not use 512-byte blocks, so its partition was not grown.")
        case .blockNode:
            return benign("The drive was written and validated, but its block device could not be checked, so its partition was not grown.")
        case .helperMissing:
            return benign("The drive was written and validated, but the filesystem tools are not installed in this copy of Lusko, so its partition was not grown.")
        case .helperHashMismatch:
            return benign("The drive was written and validated, but the filesystem tools do not match this build of Lusko, so its partition was not grown. Reinstall Lusko.")
        case .helperUnsafe:
            return benign("The drive was written and validated, but the filesystem tools are not safe to run (wrong owner or permissions), so its partition was not grown. Reinstall Lusko.")
        case .imageUnaligned:
            return benign("The drive was written and validated, but the image is not a whole number of sectors, so its partition was not grown.")
        case .noTable:
            return benign("The drive was written and validated, but the image has no partition table, so there was nothing to grow.")
        case .unsupportedLayout:
            return benign("The drive was written and validated, but its partition layout (hybrid, extended or damaged table) cannot be grown safely.")
        case .notExt:
            return benign("The drive was written and validated, but its last partition is not ext2, ext3 or ext4, so it was not grown.")
        case .rootNotLast:
            return benign("The drive was written and validated, but the ext partition is not the last one, so it was not grown.")
        case .fsckBefore:
            return benign("The drive was written and validated, but the filesystem check before growing did not pass, so nothing was changed.")
        case .tableWrite:
            return attention("The drive was written and validated, but the larger partition table could not be written. The drive still holds the image; check it before you use it.")
        case .tableReadback:
            return attention("The drive was written and validated, but the larger partition table did not read back correctly. Write the image again before you rely on this drive.")
        case .resize:
            return Entry(detail: LuskoToolWords.text("The drive was written and validated and its partition was made larger, but the filesystem could not be grown. It still starts, at its old size. ")
                         + LuskoFlashStrings.expandLater, needsAttention: false)
        case .postCheck:
            return attention("The drive was written and validated and grown, but the filesystem check afterwards failed. Run a filesystem check before you rely on this drive.")
        case .sync:
            return attention("The drive was written and validated and grown, but flushing it to the drive failed. Eject it properly and check it before you rely on it.")
        case .cancelled:
            return benign("The drive was written and validated. Growing its partition was cancelled.")
        }
    }

    /// The message for a machine-readable code (`expand_notExt`), with a generic fallback for a code this build does not know.
    static func entry(forCode code: String) -> Entry {
        if let reason = reason(forCode: code) { return entry(reason) }
        return Entry(detail: String(format: LuskoToolWords.text("The drive was written and validated, but growing its partition failed (%@). "), code)
                        + LuskoFlashStrings.expandLater,
                     needsAttention: false)
    }
}

/// What a finished run looked like, gathered by the session.
struct FlashRunRecord: Equatable {
    var exitStatus: Int32
    var lastError: (code: String, message: String, wrote: UInt64)?
    var result: (written: UInt64, sha256: String, verified: Bool)?
    var lastPhase: String?
    var cancelRequested: Bool
    var skipValidationRequested: Bool
    var imageBytes: UInt64
    var stderrTail: String
    /// Set when reading or decoding the image failed while it was being streamed.
    var sourceFailure: String?
    /// Per-drive lines of a multi-target or clone run, in the order each drive was first mentioned.
    var devices: [FlashDeviceRecord] = []

    static func == (a: FlashRunRecord, b: FlashRunRecord) -> Bool {
        a.exitStatus == b.exitStatus && a.lastError?.code == b.lastError?.code
            && a.lastError?.wrote == b.lastError?.wrote && a.result?.written == b.result?.written
            && a.lastPhase == b.lastPhase && a.cancelRequested == b.cancelRequested
            && a.skipValidationRequested == b.skipValidationRequested && a.imageBytes == b.imageBytes
            && a.stderrTail == b.stderrTail && a.sourceFailure == b.sourceFailure && a.devices == b.devices
    }
}

enum FlashOutcomes {
    /// `driveLabels` maps a BSD name ("disk4") to the drive's display label, and `expectedDevices` lists the
    /// drives the run was asked to touch; with more than one, the outcome carries one `FlashDeviceOutcome` each.
    static func map(_ run: FlashRunRecord, driveLabel: String, driveLabels: [String: String] = [:],
                    expectedDevices: [String] = []) -> FlashOutcome {
        var outcome = mapRun(run, driveLabel: driveLabel, driveLabels: driveLabels)
        if expectedDevices.count > 1 {
            outcome.devices = deviceOutcomes(run, labels: driveLabels, expected: expectedDevices)
        }
        return outcome
    }

    static func deviceOutcomes(_ run: FlashRunRecord, labels: [String: String], expected: [String]) -> [FlashDeviceOutcome] {
        expected.map { dev in
            let label = labels[dev] ?? dev
            let record = run.devices.first { $0.dev == dev }
            if let record, record.failureCode != nil {
                let why = record.failureMessage.flatMap { $0.isEmpty ? nil : $0 } ?? LuskoToolWords.text("the drive stopped responding")
                return FlashDeviceOutcome(dev: dev, label: label, state: .failed, written: record.failureWrote,
                                          detail: String(format: LuskoToolWords.text("Failed (%@). "), why) + (record.failureWrote == 0 ? LuskoFlashStrings.nothingWritten : LuskoFlashStrings.partlyWritten))
            }
            if let record, let code = record.notExpandedCode {
                return FlashDeviceOutcome(dev: dev, label: label, state: .notExpanded, written: record.written,
                                          detail: FlashExpandNotices.entry(forCode: code).detail)
            }
            if let record, record.completed {
                return FlashDeviceOutcome(dev: dev, label: label, state: record.verified ? .verified : .written, written: record.written,
                                          detail: record.verified ? LuskoToolWords.text("Written and validated.") : LuskoToolWords.text("Written, without validation."))
            }
            return FlashDeviceOutcome(dev: dev, label: label, state: .unknown, written: 0,
                                      detail: LuskoToolWords.text("No result was reported for this drive."))
        }
    }

    private static func mapRun(_ run: FlashRunRecord, driveLabel: String, driveLabels: [String: String]) -> FlashOutcome {
        let wrote = run.lastError?.wrote ?? run.result?.written ?? 0
        func failure(_ title: String, _ detail: String, damaged: Bool, kind: FlashOutcomeKind = .failed) -> FlashOutcome {
            FlashOutcome(kind: kind, title: title, detail: detail, wroteBytes: wrote, verified: false, driveMayBeDamaged: damaged)
        }
        let status = run.exitStatus

        if status == FlashExit.ok.rawValue, let result = run.result {
            let detail = result.verified ? LuskoFlashStrings.successDetail : LuskoFlashStrings.successUnverifiedDetail
            return FlashOutcome(kind: .success, title: LuskoFlashStrings.successTitle, detail: detail,
                                wroteBytes: result.written, verified: result.verified, driveMayBeDamaged: false)
        }
        if status == FlashExit.ejectFailed.rawValue {
            return FlashOutcome(kind: .ejectFailed, title: LuskoFlashStrings.ejectFailedTitle,
                                detail: LuskoFlashStrings.ejectFailedDetail,
                                wroteBytes: run.result?.written ?? wrote, verified: run.result?.verified ?? true,
                                driveMayBeDamaged: false)
        }
        // "Skip validation": the app stopped the helper during verify. Everything was written and
        // flushed (the hash gate precedes the verify phase), so it is a success without validation.
        if run.skipValidationRequested, !run.cancelRequested, status == FlashExit.cancelledOrShortInput.rawValue,
           run.lastPhase == "verify", wrote >= run.imageBytes, run.imageBytes > 0 {
            return FlashOutcome(kind: .success, title: LuskoFlashStrings.successTitle,
                                detail: LuskoFlashStrings.successUnverifiedDetail, wroteBytes: wrote,
                                verified: false, driveMayBeDamaged: false, needsEject: true)
        }
        // Exit 10: written AND validated, the partition was not grown. This outranks a cancel: whatever the user
        // pressed, the tool has said the image is on the drive and proven.
        if status == FlashExit.notExpanded.rawValue {
            let code = run.lastError?.code.hasPrefix("expand_") == true ? run.lastError!.code
                : (run.devices.compactMap(\.notExpandedCode).first ?? "expand_unknown")
            let entry = FlashExpandNotices.entry(forCode: code)
            let notGrown = run.devices.filter { $0.notExpandedCode != nil }.count
            var detail = entry.detail
            if notGrown > 1 { detail = String(format: LuskoToolWords.text("%d drives were written and validated but not grown. "), notGrown) + detail }
            if run.lastError?.message.contains("could not be ejected") == true {
                detail += LuskoToolWords.text(" The drive could not be ejected: eject it in Finder before you unplug it.")
            }
            return FlashOutcome(kind: .notExpanded, title: LuskoFlashStrings.notExpandedTitle, detail: detail,
                                wroteBytes: run.result?.written ?? wrote, verified: true,
                                driveMayBeDamaged: entry.needsAttention, expandCode: code, needsAttention: entry.needsAttention)
        }
        // Exit 9: some drives were written and validated, some failed. The others were not stopped.
        if status == FlashExit.partial.rawValue {
            let total = max(run.devices.count, 1)
            let failed = run.devices.filter { $0.failureCode != nil }
            let names = failed.map { driveLabels[$0.dev] ?? $0.dev }.joined(separator: ", ")
            let good = max(total - failed.count, 0)
            return FlashOutcome(
                kind: .partial, title: LuskoFlashStrings.partialTitle(good: good, total: total),
                detail: (failed.count == 1
                    ? String(format: LuskoToolWords.text("%@ failed and is partly written: it will not work until flashed again. "), names)
                    : String(format: LuskoToolWords.text("%@ failed and are partly written: they will not work until flashed again. "), names))
                    + LuskoToolWords.text("The other drives were written and validated."),
                wroteBytes: wrote, verified: false, driveMayBeDamaged: true)
        }
        if run.cancelRequested {
            let nothing = wrote == 0
            return FlashOutcome(kind: .cancelled, title: LuskoFlashStrings.cancelledTitle,
                                detail: nothing ? LuskoFlashStrings.nothingWritten : LuskoFlashStrings.partlyWritten,
                                wroteBytes: wrote, verified: false, driveMayBeDamaged: !nothing)
        }

        let tail = run.stderrTail.lowercased()
        let sawHelper = run.lastPhase != nil || run.lastError != nil
        if !sawHelper {
            if tail.contains("no password was provided") || tail.contains("a password is required")
                || tail.contains("incorrect password") || tail.contains("authentication failure") {
                return FlashOutcome(kind: .notAuthorised, title: LuskoFlashStrings.notAuthorisedTitle,
                                    detail: LuskoFlashStrings.notAuthorisedDetail, wroteBytes: 0,
                                    verified: false, driveMayBeDamaged: false)
            }
            if tail.contains("not in the sudoers") || tail.contains("may not run sudo") {
                return failure(LuskoFlashStrings.failureTitle,
                               LuskoToolWords.text("This account is not an administrator, so it cannot write drives. ") + LuskoFlashStrings.nothingWritten,
                               damaged: false)
            }
            if let source = run.sourceFailure {
                return failure(LuskoFlashStrings.failureTitle,
                               String(format: LuskoToolWords.text("The image could not be read: %@. "), source) + LuskoFlashStrings.nothingWritten, damaged: false)
            }
            return failure(LuskoFlashStrings.failureTitle,
                           String(format: LuskoToolWords.text("The write helper could not be started (exit %d). "), Int(status)) + LuskoFlashStrings.nothingWritten,
                           damaged: false)
        }

        let reason = run.lastError?.message ?? ""
        switch FlashExit(rawValue: status) {
        case .usage:
            return failure(LuskoFlashStrings.failureTitle,
                           LuskoToolWords.text("The helper rejected its instructions (an internal error). ") + LuskoFlashStrings.nothingWritten,
                           damaged: false)
        case .refused:
            let refusal = run.lastError.flatMap { FlashRefusal(rawValue: $0.code) }
            let why: String
            switch refusal {
            case .boot: why = LuskoToolWords.text("This is the drive the Mac is running from.")
            case .readOnly: why = LuskoToolWords.text("The drive is locked.")
            case .tooSmall: why = LuskoToolWords.text("The image does not fit on the drive.")
            case .internal: why = LuskoToolWords.text("This is an internal drive.")
            case .notRemovable: why = LuskoToolWords.text("This is not a removable drive.")
            case .virtual: why = LuskoToolWords.text("This is a disk image, not a drive.")
            default: why = reason.isEmpty ? LuskoToolWords.text("The drive was refused.") : reason
            }
            // A multi-target or clone refusal names the drive in its message ("disk4 was refused: boot").
            let named = reason.split(separator: " ").first.map(String.init).flatMap { driveLabels[$0] } ?? driveLabel
            return failure(LuskoFlashStrings.failureTitle,
                           String(format: LuskoToolWords.text("%@ was refused. %@ "), named, why) + LuskoFlashStrings.nothingWritten,
                           damaged: false)
        case .identityMismatch:
            return failure(LuskoFlashStrings.failureTitle,
                           LuskoToolWords.text("The drive changed after you confirmed it (it was unplugged or swapped). ") + LuskoFlashStrings.nothingWritten
                           + LuskoToolWords.text(" Plug it in again and choose it again."), damaged: false)
        case .ioError:
            // A clone could not release its SOURCE drive (it is never force-unmounted: it is the one being kept).
            if run.lastError?.code == "busy" {
                return failure(LuskoFlashStrings.failureTitle, LuskoFlashStrings.sourceBusy + " " + LuskoFlashStrings.nothingWritten, damaged: false)
            }
            let tail = wrote == 0 ? LuskoFlashStrings.nothingWritten : LuskoFlashStrings.partlyWritten
            let stopped = reason.isEmpty ? LuskoToolWords.text("The drive stopped responding or was removed. ")
                : String(format: LuskoToolWords.text("The drive stopped responding or was removed (%@). "), reason)
            return failure(LuskoFlashStrings.failureTitle, stopped + tail, damaged: wrote > 0)
        case .cancelledOrShortInput:
            if let source = run.sourceFailure {
                return failure(LuskoFlashStrings.failureTitle,
                               String(format: LuskoToolWords.text("The image could not be read while writing: %@. "), source) + LuskoFlashStrings.partlyWritten, damaged: true)
            }
            let stopped = reason.isEmpty ? LuskoToolWords.text("The write stopped early. ")
                : String(format: LuskoToolWords.text("The write stopped early (%@). "), reason)
            return failure(LuskoFlashStrings.failureTitle, stopped + LuskoFlashStrings.partlyWritten, damaged: true)
        case .verifyMismatch:
            return failure(LuskoFlashStrings.failureTitle,
                           LuskoToolWords.text("Validation failed: the drive does not hold the image. The drive may be faulty or counterfeit. ") + LuskoFlashStrings.partlyWritten,
                           damaged: true)
        default:
            return failure(LuskoFlashStrings.failureTitle,
                           String(format: LuskoToolWords.text("The write helper stopped unexpectedly (exit %d). "), Int(status))
                           + (wrote == 0 ? LuskoFlashStrings.nothingWritten : LuskoFlashStrings.partlyWritten),
                           damaged: wrote > 0)
        }
    }
}
