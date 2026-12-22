// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §2, LUSKO_FLASH_SHRINK_DESIGN.md §3/§5). The
// whole backup, unprivileged except for the one `read` the root tool performs:
//
//   preflight -> read -> [shrink] -> compress -> verify -> sidecars -> publish
//
// Each stage writes beside the destination and the result becomes visible only by an atomic
// `rename`. The cancel rule is the data-safety rule: an incomplete disk image is a trap (it looks like
// a backup and is not), so a cancel or failure DURING THE READ deletes the partial; once the raw image
// is complete it is a real backup, so a cancel or failure in shrink / compress / verify KEEPS it.
//
// The "repaired" flag: the shrink repairs the extracted root filesystem with `e2fsck -f -y` before
// resizing, and exit 1 means it changed something. Repairs can drop already-damaged data, so
// the result says so (and the sidecar records it); the raw image stays untouched either way.
// Foundation + CryptoKit only.

import CryptoKit
import Foundation

// MARK: - Model

enum BackupStage: String, Equatable {
    case preflight, reading, shrinking, compressing, verifying, finishing
}

/// Progress for the UI: one stage at a time, a fraction inside it, and the whole-job fraction.
struct BackupProgress: Equatable {
    var stage: BackupStage
    /// 0...1 within the stage; nil when the stage cannot tell (indeterminate bar).
    var fraction: Double?
    var overall: Double
    var bytesDone: UInt64
    var bytesTotal: UInt64
    var detail: String?
}

enum BackupProgressModel {
    /// Share of the whole job per stage (percent). Shrink off gives its share back proportionally.
    static func weight(_ stage: BackupStage, shrink: Bool) -> Double {
        switch stage {
        case .reading: return 45
        case .shrinking: return shrink ? 25 : 0
        case .compressing: return 20
        case .verifying: return 10
        case .preflight, .finishing: return 0
        }
    }

    static let order: [BackupStage] = [.reading, .shrinking, .compressing, .verifying]

    static func overall(stage: BackupStage, fraction: Double?, shrink: Bool) -> Double {
        let total = order.reduce(0.0) { $0 + weight($1, shrink: shrink) }
        guard total > 0 else { return 0 }
        var done = 0.0
        for s in order {
            if s == stage { done += weight(s, shrink: shrink) * min(max(fraction ?? 0, 0), 1); break }
            done += weight(s, shrink: shrink)
        }
        if stage == .finishing { done = total }
        return min(max(done / total, 0), 1)
    }
}

struct BackupRequest: Equatable {
    /// The drive the user confirmed (name, IOKit registry id, media size).
    var source: FlashTarget
    /// "SanDisk Ultra, 32 GB": shown in the password dialog and stored as `sourceModel`.
    var sourceLabel: String
    var helperPath: String
    var destinationDirectory: String
    /// File name without extension ("pi" -> pi.img.xz).
    var baseName: String
    var format: BackupArchiveFormat
    /// "Shrink" option (default on).
    var shrink = true
    var extraFreeMiB = LuskoFlashShrinkMath.defaultExtraFreeMiB
    /// "Keep unshrunk image".
    var keepRaw = false
    var forceUnmount = false
    var rootPartitionBytes: UInt64? = nil
    var luskoVersion = "dev"
    /// What happens to the source drive afterwards (the root tool never remounts or ejects in read mode).
    var afterwards: BackupAfterwards = .mount
}

enum BackupAfterwards: Equatable {
    case mount, eject, nothing
}

struct BackupCompletion: Equatable {
    var artifactPath: String
    var artifactBytes: UInt64
    var artifactSHA256: String
    var imageSHA256: String
    var imageBytes: UInt64
    var format: BackupArchiveFormat
    var sourceMediaBytes: UInt64
    var shrunk: Bool
    /// Why the image was not shrunk when shrinking was wanted (the refusal text, "already minimal", ...).
    var shrinkNote: String?
    /// e2fsck repaired the extracted root filesystem before shrinking: some already-damaged data may be gone.
    var repaired: Bool
    var checksumPath: String
    var metaPath: String
    /// Complete images left beside the artifact (the unshrunk raw image when "Keep unshrunk image" is on).
    var keptImages: [String]
}

struct BackupCancellation: Equatable {
    var stage: BackupStage
    /// Complete images still on disk (empty when the read was cancelled: the partial is deleted).
    var keptImages: [String]
}

enum BackupFailureReason: Equatable {
    case preflight(BackupPreflightRefusal)
    /// There is room for a plain backup but not for the shrink: re-run with shrink off.
    case shrinkDoesNotFit(neededBytes: UInt64)
    case read(BackupReadFailure)
    case shrink(String)
    case compress(String)
    case verify(String)
    case io(String)
}

struct BackupFailure: Equatable {
    var stage: BackupStage
    var reason: BackupFailureReason
    /// Complete images still on disk, so the user knows what survived.
    var keptImages: [String]

    var message: String { BackupMessages.describe(reason) }
}

enum BackupResult: Equatable {
    case completed(BackupCompletion)
    case cancelled(BackupCancellation)
    case failed(BackupFailure)
}

enum BackupMessages {
    static func describe(_ reason: BackupFailureReason) -> String {
        switch reason {
        case .preflight(let refusal): return refusal.message
        case .shrinkDoesNotFit(let needed):
            return String(format: LuskoToolWords.text("There is not enough room to shrink while backing up (it needs about %@). Back up without shrinking, or choose a drive with more free space."), BackupFormat.size(needed))
        case .read(let failure): return describe(failure)
        case .shrink(let text): return String(format: LuskoToolWords.text("The image could not be shrunk: %@. The complete unshrunk image was kept."), text)
        case .compress(let text): return String(format: LuskoToolWords.text("The backup could not be compressed: %@. The complete image was kept."), text)
        case .verify(let text): return String(format: LuskoToolWords.text("The finished backup did not check out: %@. The complete image was kept."), text)
        case .io(let text): return text
        }
    }

    static func describe(_ failure: BackupReadFailure) -> String {
        switch failure {
        case .tool(let code, let message, _):
            if code == "busy" { return LuskoToolWords.text("The drive is in use and could not be unmounted. Close anything using it, or force the unmount.") }
            return message
        case .noResult(let exit, _): return String(format: LuskoToolWords.text("The read helper stopped without finishing (exit %@). The drive was not changed."), "\(exit)")
        case .notAuthorised: return LuskoToolWords.text("The administrator password was not provided. The drive was not read.")
        case .launch(let text): return String(format: LuskoToolWords.text("The read helper could not be started: %@"), text)
        case .writer(let error):
            switch error {
            case .io(let code) where code == ENOSPC: return LuskoToolWords.text("The destination drive is full.")
            case .io(let code): return String(format: LuskoToolWords.text("The image could not be written (error %@)."), "\(code)")
            case .sizeMismatch(let expected, let got): return String(format: LuskoToolWords.text("The drive delivered %@ bytes, expected %@."), "\(got)", "\(expected)")
            case .toolHashMismatch: return LuskoToolWords.text("The image received does not match what the helper read (the data was corrupted on the way). Try again.")
            }
        case .destinationFull: return LuskoToolWords.text("The destination ran out of space, so the backup was stopped and the partial image deleted.")
        }
    }

    static func describe(_ failure: LuskoFlashShrinkFailure) -> String {
        switch failure {
        case .spaceLow(let needed): return String(format: LuskoToolWords.text("not enough free space (about %@ needed)"), BackupFormat.size(needed))
        case .outputIsInput: return LuskoToolWords.text("the output is the input file")
        case .cannotRead(let path): return String(format: LuskoToolWords.text("cannot read %@"), path)
        case .helperMissing(let name): return String(format: LuskoToolWords.text("the %@ helper is missing"), name)
        case .fsck(let exit): return String(format: LuskoToolWords.text("the filesystem check exited %@"), "\(exit)")
        case .minimumSizeUnreadable: return LuskoToolWords.text("the filesystem's minimum size could not be determined")
        case .resize(let exit): return String(format: LuskoToolWords.text("the resize exited %@"), "\(exit)")
        case .resizedSizeWrong: return LuskoToolWords.text("the resized filesystem has the wrong size")
        case .postCheck(let exit): return String(format: LuskoToolWords.text("the filesystem check after resizing exited %@"), "\(exit)")
        case .imageSizeWrong: return LuskoToolWords.text("the composed image has the wrong size")
        case .verify(let text): return text
        case .notLarger: return LuskoToolWords.text("the image is not smaller than the target")
        case .io(let text): return text
        }
    }
}

// MARK: - Pipeline

final class BackupPipeline {
    private static let busyLock = NSLock()
    private static var running = false
    static var isBusy: Bool { busyLock.lock(); defer { busyLock.unlock() }; return running }
    private static func acquire() -> Bool {
        busyLock.lock(); defer { busyLock.unlock() }
        if running { return false }
        running = true
        return true
    }
    private static func release() { busyLock.lock(); running = false; busyLock.unlock() }

    private let launcher: BackupReadLaunching
    private let e2fs: LuskoFlashE2fsHelpers?
    private let environment: BackupPreflightEnvironment
    private let bsdtar: String
    private let runner: FlashCommandRunning?
    private let sleep: FlashSleepHolding?
    private let dissent: FlashMountDissenting?
    private let lock = NSLock()
    private var cancelRequested = false
    private var stage: BackupStage = .preflight
    private var readSession: BackupReadSession?
    private var shrinkSession: LuskoFlashShrinkSession?

    /// `e2fs` nil means shrinking is unavailable (the helpers are not installed): the backup still
    /// completes, unshrunk, with the reason in `shrinkNote`. `runner` performs the unprivileged
    /// remount / eject afterwards.
    init(launcher: BackupReadLaunching, e2fs: LuskoFlashE2fsHelpers? = nil,
         environment: BackupPreflightEnvironment = .system, bsdtar: String = BackupArchive.bsdtarPath,
         runner: FlashCommandRunning? = nil, sleep: FlashSleepHolding? = nil, dissent: FlashMountDissenting? = nil) {
        self.launcher = launcher
        self.e2fs = e2fs
        self.environment = environment
        self.bsdtar = bsdtar
        self.runner = runner
        self.sleep = sleep
        self.dissent = dissent
    }

    /// Stops whatever stage is running. Reading: the tool is terminated and the partial deleted. Later
    /// stages: the helper / bsdtar is terminated, its partial output deleted, the complete image kept.
    func cancel() {
        lock.lock()
        cancelRequested = true
        let read = readSession, shrink = shrinkSession
        lock.unlock()
        read?.cancel()
        shrink?.cancel()
    }

    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelRequested }
    private func enter(_ next: BackupStage) { lock.lock(); stage = next; lock.unlock() }
    private var currentStage: BackupStage { lock.lock(); defer { lock.unlock() }; return stage }

    /// Where everything goes, and which complete images THIS run has made (a same-named file left by an
    /// earlier backup is never reported as ours).
    private final class Paths {
        let rawPartial: String
        let raw: String        // <name>.raw.img: the complete sparse read
        let image: String      // <name>.img: the shrunk image, or the raw one renamed when nothing shrank
        let artifact: String
        var made: [String] = []
        init(_ request: BackupRequest) {
            let dir = request.destinationDirectory as NSString
            rawPartial = dir.appendingPathComponent("\(request.baseName).raw.img.partial")
            raw = dir.appendingPathComponent("\(request.baseName).raw.img")
            image = dir.appendingPathComponent("\(request.baseName).img")
            artifact = dir.appendingPathComponent(BackupArchive.fileName(base: request.baseName, format: request.format))
        }
        var images: [String] { made.filter { FileManager.default.fileExists(atPath: $0) } }
    }

    /// What a cancel in `stage` deletes. ONLY an incomplete disk image is a trap, so only the read's
    /// partial goes; every complete image survives a cancel in any later stage.
    private func removedOnCancel(_ stage: BackupStage, _ paths: Paths) -> [String] {
        switch stage {
        case .reading: return [paths.rawPartial]
        case .preflight, .shrinking, .compressing, .verifying, .finishing: return []
        }
    }

    private func cancelledResult(_ stage: BackupStage, _ paths: Paths) -> BackupResult {
        for path in removedOnCancel(stage, paths) { try? FileManager.default.removeItem(atPath: path) }
        return .cancelled(BackupCancellation(stage: stage, keptImages: paths.images))
    }

    private func failedResult(_ stage: BackupStage, _ reason: BackupFailureReason, _ paths: Paths) -> BackupResult {
        .failed(BackupFailure(stage: stage, reason: reason, keptImages: paths.images))
    }

    // MARK: run

    func run(_ request: BackupRequest, progress: @escaping (BackupProgress) -> Void = { _ in }) -> BackupResult {
        let paths = Paths(request)
        guard Self.acquire() else { return failedResult(.preflight, .preflight(.busy), paths) }
        defer { Self.release() }
        lock.lock(); cancelRequested = false; stage = .preflight; lock.unlock()
        sleep?.hold(reason: "Lusko is backing up a drive")
        defer { sleep?.release() }

        // Preflight. The pipeline holds the busy flag itself, so only Flash's own job counts here.
        var env = environment
        env.jobRunning = { FlashSession.isBusy }
        let wantShrink = request.shrink && e2fs != nil
        var shrinkAllowed = wantShrink
        let decision = BackupPreflight.evaluate(
            BackupPreflightInput(destinationDirectory: request.destinationDirectory, baseName: request.baseName,
                                 sourceDevice: request.source.device, mediaBytes: request.source.mediaBytes,
                                 rootPartitionBytes: request.rootPartitionBytes, shrink: wantShrink),
            environment: env)
        switch decision {
        case .proceed(let shrink): shrinkAllowed = shrink
        case .withoutShrinkOnly(let needed): return failedResult(.preflight, .shrinkDoesNotFit(neededBytes: needed), paths)
        case .refuse(let refusal): return failedResult(.preflight, .preflight(refusal), paths)
        }
        if isCancelled { return cancelledResult(.preflight, paths) }
        let shrinkNote0: String? = (request.shrink && e2fs == nil) ? LuskoToolWords.text("Shrinking is not available on this Mac (the e2fsprogs helpers are not installed).") : nil

        func report(_ stage: BackupStage, _ fraction: Double?, done: UInt64 = 0, total: UInt64 = 0, detail: String? = nil) {
            progress(BackupProgress(stage: stage, fraction: fraction,
                                    overall: BackupProgressModel.overall(stage: stage, fraction: fraction, shrink: shrinkAllowed),
                                    bytesDone: done, bytesTotal: total, detail: detail))
        }

        // 1. Read the drive into a sparse raw image.
        enter(.reading)
        report(.reading, 0, total: request.source.mediaBytes)
        dissent?.begin(target: request.source.device)
        let read = readDrive(request, paths, report: { stage, fraction, done, total, detail in
            report(stage, fraction, done: done, total: total, detail: detail)
        })
        dissent?.end()
        restoreDrive(request)
        let summary: BackupRawSummary
        switch read {
        case .success(let done): summary = done
        case .failure(let result): return result
        }
        if isCancelled { return cancelledResult(.shrinking, paths) }

        // 2. Shrink (default on). R stays complete and untouched whatever happens here.
        var imagePath = paths.raw
        var imageSHA = summary.sha256
        var imageBytes = summary.bytes
        var shrunk = false, repaired = false
        var shrinkNote = shrinkNote0
        if shrinkAllowed, let e2fs {
            enter(.shrinking)
            report(.shrinking, 0)
            let session = LuskoFlashShrinkSession(helpers: e2fs)
            lock.lock(); shrinkSession = session; lock.unlock()
            let outcome = session.shrink(input: URL(fileURLWithPath: paths.raw), output: URL(fileURLWithPath: paths.image),
                                         options: LuskoFlashShrinkOptions(extraFreeMiB: request.extraFreeMiB)) { _, overall, detail in
                report(.shrinking, overall, detail: detail)
            }
            lock.lock(); shrinkSession = nil; lock.unlock()
            switch outcome {
            case .shrunk(let shrinkReport):
                shrunk = true
                repaired = shrinkReport.repaired
                imagePath = paths.image
                paths.made.append(paths.image)
                do {
                    report(.shrinking, 1, detail: LuskoToolWords.text("Checking the shrunk image"))
                    imageSHA = try LuskoFlashRestoreSource.fileSHA256(path: imagePath, cancel: { self.isCancelled })
                } catch FlashSourceError.cancelled {
                    try? FileManager.default.removeItem(atPath: paths.image)
                    return cancelledResult(.shrinking, paths)
                } catch {
                    try? FileManager.default.removeItem(atPath: paths.image)
                    return failedResult(.shrinking, .shrink(LuskoToolWords.text("the shrunk image cannot be read back")), paths)
                }
                imageBytes = shrinkReport.outputBytes
            case .alreadyMinimal:
                shrinkNote = LuskoToolWords.text("The filesystem is already close to its minimum size, so the image was not shrunk.")
            case .refused(let refusal):
                shrinkNote = refusal.words
            case .failed(let failure):
                return failedResult(.shrinking, .shrink(BackupMessages.describe(failure)), paths)
            case .cancelled:
                return cancelledResult(.shrinking, paths)
            }
        } else if request.shrink, shrinkNote == nil {
            shrinkNote = LuskoToolWords.text("Shrinking was skipped.")
        }
        if isCancelled { return cancelledResult(.compressing, paths) }

        // Nothing shrank: the raw image IS the image, under its final name.
        if !shrunk {
            guard rename(paths.raw, paths.image) == 0 else {
                return failedResult(.compressing, .io(String(format: LuskoToolWords.text("The image could not be renamed (errno %@)."), "\(errno)")), paths)
            }
            imagePath = paths.image
            paths.made = [paths.image]
        }
        let table = Self.tableName(of: imagePath)

        // 3. Compress, then 4. verify by decoding the artifact back (or re-reading a plain image).
        var artifactPath = paths.image
        var artifactBytes = imageBytes
        var artifactSHA = imageSHA
        if request.format == .img {
            enter(.verifying)
            report(.verifying, 0, total: imageBytes)
            do {
                let again = try LuskoFlashRestoreSource.fileSHA256(path: imagePath, cancel: { self.isCancelled })
                guard again == imageSHA else {
                    return failedResult(.verifying, .verify(LuskoToolWords.text("the image on disk does not match the drive's contents")), paths)
                }
            } catch FlashSourceError.cancelled {
                return cancelledResult(.verifying, paths)
            } catch {
                return failedResult(.verifying, .verify(LuskoToolWords.text("the image cannot be read back")), paths)
            }
        } else {
            enter(.compressing)
            report(.compressing, 0, total: imageBytes)
            do {
                let artifact = try BackupArchive.write(
                    format: request.format, imagePath: imagePath, outPath: paths.artifact, imageSHA256: imageSHA,
                    bsdtar: bsdtar, cancel: { self.isCancelled },
                    progress: { offset in report(.compressing, imageBytes > 0 ? Double(offset) / Double(imageBytes) : nil, done: offset, total: imageBytes) },
                    stage: { next in
                        self.enter(next == .compressing ? .compressing : .verifying)
                        report(next == .compressing ? .compressing : .verifying, 0, total: imageBytes)
                    },
                    verifyProgress: { decoded in report(.verifying, imageBytes > 0 ? Double(decoded) / Double(imageBytes) : nil, done: decoded, total: imageBytes) })
                artifactPath = artifact.path
                artifactBytes = artifact.bytes
                artifactSHA = artifact.artifactSHA256
            } catch BackupArchiveError.cancelled {
                return cancelledResult(currentStage, paths)
            } catch BackupArchiveError.verificationFailed(let text) {
                return failedResult(.verifying, .verify(text), paths)
            } catch BackupArchiveError.toolFailed(let text) {
                return failedResult(.compressing, .compress(text), paths)
            } catch {
                return failedResult(.compressing, .compress("\(error)"), paths)
            }
        }
        if isCancelled { return cancelledResult(.finishing, paths) }

        // 5. Sidecars, written atomically beside the artifact.
        enter(.finishing)
        report(.finishing, 1)
        let meta = BackupMeta(v: 1, imageSha256: imageSHA, imageBytes: imageBytes, artifactSha256: artifactSHA,
                              format: request.format.fileExtension, shrunk: shrunk, sourceModel: request.sourceLabel,
                              sourceMediaBytes: request.source.mediaBytes, table: table,
                              created: ISO8601DateFormatter().string(from: Date()), luskoVersion: request.luskoVersion,
                              repaired: repaired ? true : nil)
        do {
            try BackupSidecars.write(artifactPath: artifactPath, meta: meta)
        } catch {
            return failedResult(.finishing, .io(String(format: LuskoToolWords.text("The checksum files could not be written: %@"), "\(error)")), paths)
        }

        // 6. Intermediates. The artifact is verified, so the working images can go.
        var kept: [String] = []
        if request.format == .img {
            if shrunk, request.keepRaw { kept.append(paths.raw) } else { try? FileManager.default.removeItem(atPath: paths.raw) }
        } else {
            let keepUnshrunk = request.keepRaw
            if shrunk {
                try? FileManager.default.removeItem(atPath: paths.image)
                if keepUnshrunk { kept.append(paths.raw) } else { try? FileManager.default.removeItem(atPath: paths.raw) }
            } else if keepUnshrunk {
                kept.append(paths.image)
            } else {
                try? FileManager.default.removeItem(atPath: paths.image)
            }
        }
        return .completed(BackupCompletion(
            artifactPath: artifactPath, artifactBytes: artifactBytes, artifactSHA256: artifactSHA,
            imageSHA256: imageSHA, imageBytes: imageBytes, format: request.format,
            sourceMediaBytes: request.source.mediaBytes, shrunk: shrunk, shrinkNote: shrinkNote, repaired: repaired,
            checksumPath: BackupSidecars.checksumPath(artifactPath), metaPath: BackupSidecars.metaPath(artifactPath),
            keptImages: kept))
    }

    // MARK: stages

    private enum ReadStep {
        case success(BackupRawSummary)
        case failure(BackupResult)
    }

    private func readDrive(_ request: BackupRequest, _ paths: Paths,
                           report: @escaping (BackupStage, Double?, UInt64, UInt64, String?) -> Void) -> ReadStep {
        guard let writer = BackupRawWriter(path: paths.rawPartial) else {
            return .failure(failedResult(.reading, .io(LuskoToolWords.text("The image file could not be created in the destination folder.")), paths))
        }
        let args = FlashReadArgs(source: request.source, forceUnmount: request.forceUnmount, hashOnly: false,
                                 protocolVersion: FlashProtocol.version)
        let directory = request.destinationDirectory
        let session = BackupReadSession(helperPath: request.helperPath, args: args, driveLabel: request.sourceLabel,
                                        writer: writer, launcher: launcher,
                                        freeSpace: { [environment] in environment.freeSpace(directory) })
        lock.lock(); readSession = session; let early = cancelRequested; lock.unlock()
        if early { session.cancel() }
        let outcome = session.run(progress: { done, total in
            report(.reading, total > 0 ? Double(done) / Double(total) : nil, done, total, nil)
        }, phase: { _ in })
        lock.lock(); readSession = nil; lock.unlock()
        switch outcome {
        case .complete(let summary):
            guard rename(paths.rawPartial, paths.raw) == 0 else {
                try? FileManager.default.removeItem(atPath: paths.rawPartial)
                return .failure(failedResult(.reading, .io(String(format: LuskoToolWords.text("The image could not be moved into place (errno %@)."), "\(errno)")), paths))
            }
            paths.made = [paths.raw]
            return .success(summary)
        case .cancelled:
            return .failure(cancelledResult(.reading, paths))
        case .failed(let failure):
            try? FileManager.default.removeItem(atPath: paths.rawPartial)
            return .failure(failedResult(.reading, .read(failure), paths))
        }
    }

    /// The root tool never remounts or ejects in read mode, so the app does it unprivileged: mount
    /// (default) or eject, after every outcome, so a cancelled or failed read does not leave the drive off.
    private func restoreDrive(_ request: BackupRequest) {
        guard let runner else { return }
        let device = "/dev/" + request.source.device
        switch request.afterwards {
        case .mount: _ = runner.run(["/usr/sbin/diskutil", "mountDisk", device])
        case .eject: _ = runner.run(["/usr/sbin/diskutil", "eject", device])
        case .nothing: break
        }
    }

    static func tableName(of imagePath: String) -> String {
        guard let source = LuskoFlashFileSource(url: URL(fileURLWithPath: imagePath)) else { return "none" }
        switch LuskoFlashDiskTable.read(source: source) {
        case .mbr: return "mbr"
        case .gpt, .gptInvalid: return "gpt"
        case .none, .hybrid: return "none"
        }
    }
}
