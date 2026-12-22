// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 + I8.3 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §6, LUSKO_FLASH_SHRINK_DESIGN.md §5). The Back up
// screen's state and the thin coordinator that walks it: choose the drive (read policy) -> choose where and how to
// save (folder, name, format, Shrink) with the space preflight shown BEFORE the password prompt -> confirm ->
// progress (reading, shrinking, compressing, verifying) -> result.
//
// The pipeline (`BackupPipeline`) is unchanged and does all the work; this file only decides what the screens show:
// the step rows, the status line, the cancel sentence, and the result (title, detail, notices, the buttons a
// failure offers, e.g. "Force unmount and retry" for a busy drive, "Back up without shrinking" when only the plain
// backup fits). Foundation only: the drive scan, the pipeline and the preflight's platform answers are injected.

import Foundation

// MARK: - State

enum BackupStep: Equatable { case drive, saveAs, confirm, progress, result }

struct BackupFlowState: Equatable {
    var step: BackupStep = .drive
    var rows: [FlashDriveRow] = []
    var rowsMessage: String?
    var scanning = false
    var selected: String?
    /// The drive confirmed on the drive step (kept even if it is unplugged later, so the screens can name it).
    var source: FlashDriveRow?
    var folder: String?
    var name = ""
    var format: BackupArchiveFormat = .imgXz
    var shrink = true
    /// The e2fsprogs helpers are in the bundle (set once).
    var shrinkAvailable = false
    var afterwards: BackupAfterwards = .mount
    var forceUnmount = false
    /// The space and destination check, computed whenever the folder, name or Shrink changes.
    var preflight: BackupPreflightDecision?
    var checkingPreflight = false
    var progress: BackupProgress?
    var rate = BackupRate()
    var result: BackupResult?
    var cancelling = false

    var selectedRow: FlashDriveRow? { rows.first { $0.id == selected } }
    var canContinueFromDrive: Bool { selectedRow?.isSelectable == true }
    var fileName: String { BackupArchive.fileName(base: name, format: format) }
    var nameProblem: String? { BackupNaming.problem(name) }
    var isRunning: Bool { step == .progress }
    /// Shrink as the pipeline will see it: wanted and possible.
    var shrinkEffective: Bool { shrink && shrinkAvailable }

    var canStart: Bool {
        guard step == .saveAs || step == .confirm, source != nil, folder != nil, nameProblem == nil else { return false }
        if case .proceed = preflight { return true }
        return false
    }
}

// MARK: - Naming

enum BackupNaming {
    /// "SanDisk Ultra" on 16 Oct 2026 -> "sandisk-ultra-2026-10-16".
    static func defaultName(model: String, date: Date) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789")
        var slug = ""
        for ch in model.lowercased() {
            if allowed.contains(ch) { slug.append(ch) } else if !slug.hasSuffix("-"), !slug.isEmpty { slug.append("-") }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "drive" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return "\(slug)-backup-\(f.string(from: date))"
    }

    /// Why a name cannot be used, or nil. The pipeline's own rule (`BackupArchive.validEntryName`) plus a leading
    /// dot (a hidden file nobody would find again).
    static func problem(_ name: String) -> String? {
        if name.isEmpty { return LuskoToolWords.text("Enter a name for the backup.") }
        if name.hasPrefix(".") { return LuskoToolWords.text("The name cannot start with a dot.") }
        if !BackupArchive.validEntryName(name) { return LuskoToolWords.text("The name cannot contain a slash.") }
        return nil
    }
}

// MARK: - Format menu

enum BackupFormatMenu {
    /// The menu groups: plain image, single compressed image, archives.
    static let groups: [[BackupArchiveFormat]] = [[.img], [.imgXz, .imgGz, .imgBz2, .imgLz], [.zip, .sevenZ, .tarXz, .tarGz, .tarBz2, .tarLz]]

    static func title(_ format: BackupArchiveFormat) -> String {
        switch format {
        case .img: return LuskoToolWords.text("Disk image, uncompressed (.img)")
        case .imgXz: return LuskoToolWords.text("Compressed image, xz (.img.xz)")
        case .imgGz: return LuskoToolWords.text("Compressed image, gzip (.img.gz)")
        case .imgBz2: return LuskoToolWords.text("Compressed image, bzip2 (.img.bz2)")
        case .imgLz: return LuskoToolWords.text("Compressed image, lzip (.img.lz)")
        case .zip: return LuskoToolWords.text("Zip archive (.zip)")
        case .sevenZ: return LuskoToolWords.text("7-Zip archive (.7z)")
        case .tarXz: return LuskoToolWords.text("Tar archive, xz (.tar.xz)")
        case .tarGz: return LuskoToolWords.text("Tar archive, gzip (.tar.gz)")
        case .tarBz2: return LuskoToolWords.text("Tar archive, bzip2 (.tar.bz2)")
        case .tarLz: return LuskoToolWords.text("Tar archive, lzip (.tar.lz)")
        }
    }
}

// MARK: - Progress

/// Bytes per second over the last few seconds of one stage; restarts when the stage changes.
struct BackupRate: Equatable {
    static let window = 5.0
    private(set) var stage: BackupStage?
    private var samples: [Sample] = []

    private struct Sample: Equatable { var time: Double; var done: UInt64 }

    mutating func add(_ progress: BackupProgress, now: Double) {
        if progress.stage != stage { stage = progress.stage; samples = [] }
        guard BackupStageRows.movesBytes(progress.stage), progress.bytesTotal > 0 else { samples = []; return }
        samples.append(Sample(time: now, done: progress.bytesDone))
        samples.removeAll { now - $0.time > Self.window }
    }

    var bytesPerSecond: Double? {
        guard let first = samples.first, let last = samples.last, last.time > first.time, last.done >= first.done else { return nil }
        let rate = Double(last.done - first.done) / (last.time - first.time)
        return rate > 0 ? rate : nil
    }

    func etaSeconds(_ progress: BackupProgress) -> Double? {
        guard let rate = bytesPerSecond, progress.bytesTotal >= progress.bytesDone else { return nil }
        return Double(progress.bytesTotal - progress.bytesDone) / rate
    }
}

struct BackupStageRow: Equatable, Identifiable {
    var id: BackupStage
    var title: String
    var state: FlashPhaseState
}

enum BackupStageRows {
    static func title(_ stage: BackupStage) -> String {
        switch stage {
        case .preflight: return LuskoToolWords.text("Checking the destination")
        case .reading: return LuskoToolWords.text("Reading the drive")
        case .shrinking: return LuskoToolWords.text("Shrinking the Linux partition")
        case .compressing: return LuskoToolWords.text("Compressing")
        case .verifying: return LuskoToolWords.text("Checking the backup")
        case .finishing: return LuskoToolWords.text("Writing the checksum files")
        }
    }

    static func movesBytes(_ stage: BackupStage) -> Bool { stage == .reading || stage == .compressing || stage == .verifying }

    /// The rows shown under the bar: reading, shrinking (only when Shrink is on), compressing (only for a compressed
    /// format), checking. A plain `.img` is still checked by reading it back.
    static func rows(stage: BackupStage, shrink: Bool, format: BackupArchiveFormat) -> [BackupStageRow] {
        var ids: [BackupStage] = [.reading]
        if shrink { ids.append(.shrinking) }
        if format != .img { ids.append(.compressing) }
        ids.append(.verifying)
        let order: [BackupStage] = [.preflight, .reading, .shrinking, .compressing, .verifying, .finishing]
        let current = order.firstIndex(of: stage) ?? 0
        return ids.map { id in
            let index = order.firstIndex(of: id) ?? 0
            let state: FlashPhaseState = index < current ? .done : (index == current ? .active : .pending)
            return BackupStageRow(id: id, title: title(id), state: state)
        }
    }

    /// The line above the bar. Before the first byte arrives the root tool is waiting for the password.
    static func status(_ progress: BackupProgress?, cancelling: Bool) -> String {
        if cancelling { return LuskoToolWords.text("Cancelling…") }
        guard let progress else { return LuskoFlashStrings.authorising }
        if progress.stage == .preflight || (progress.stage == .reading && progress.bytesDone == 0) {
            return LuskoFlashStrings.authorising
        }
        return title(progress.stage)
    }

    /// "12.4 GB of 31.9 GB · 85 MB/s · 3:50 remaining", or the shrink's own detail line.
    static func line(_ progress: BackupProgress?, rate: BackupRate) -> String {
        guard let progress else { return "" }
        if progress.stage == .shrinking { return progress.detail ?? "" }
        var parts: [String] = []
        if progress.bytesTotal > 0, movesBytes(progress.stage) {
            parts.append(String(format: LuskoToolWords.text("%@ of %@"), FlashFormat.bytes(progress.bytesDone), FlashFormat.bytes(progress.bytesTotal)))
            if let speed = FlashFormat.speed(bytesPerSecond: rate.bytesPerSecond) { parts.append(speed) }
            if let eta = FlashFormat.duration(seconds: rate.etaSeconds(progress)) { parts.append(String(format: LuskoToolWords.text("%@ remaining"), eta)) }
        }
        return parts.joined(separator: " · ")
    }

    /// What Cancel does now. The data-safety rule of the pipeline, in a sentence: during the read the partial image
    /// is deleted (an incomplete image is a trap); after it, the complete image is kept.
    static func cancelNote(_ stage: BackupStage?) -> String {
        switch stage {
        case nil, .preflight?, .reading?:
            return LuskoToolWords.text("Cancel stops the read and deletes the partial image. The drive is not changed.")
        case .shrinking?, .compressing?, .verifying?, .finishing?:
            return LuskoToolWords.text("The full image is already saved. Cancel stops this step and keeps that image.")
        }
    }
}

// MARK: - Result

enum BackupResultAction: Equatable {
    case showInFinder(String)
    case restoreThis(String)
    case forceUnmountRetry
    case withoutShrinkRetry
    case backUpAnother
    case startOver
}

struct BackupFact: Equatable, Identifiable {
    var label: String
    var value: String
    /// A hash or a path: shown in the monospaced face and truncated in the middle.
    var technical = false
    var id: String { label }
}

enum BackupResultTone: Equatable { case success, caution, failure }

struct BackupResultSummary: Equatable {
    var tone: BackupResultTone
    var title: String
    var detail: String
    var notices: [FlashNotice] = []
    var facts: [BackupFact] = []
    var actions: [BackupResultAction] = []

    static var repairedNotice: FlashNotice {
        FlashNotice(
            kind: .backupRepaired, severity: .warning, title: LuskoToolWords.text("The filesystem was repaired before shrinking"),
            detail: LuskoToolWords.text("e2fsck fixed problems in the copy of the Linux partition. Data that was already damaged may be gone. The drive itself was not changed."))
    }

    static var forceUnmountWarning: FlashNotice {
        FlashNotice(
            kind: .sourceUnmounted, severity: .warning, title: LuskoToolWords.text("Force unmounting is a last resort"),
            detail: LuskoToolWords.text("Apps that are using the drive can lose changes they have not saved. Close them first if you can."))
    }

    static func make(_ result: BackupResult) -> BackupResultSummary {
        switch result {
        case .completed(let done):
            let name = (done.artifactPath as NSString).lastPathComponent
            let size = FlashFormat.bytes(done.artifactBytes)
            let detail: String
            if done.format == .img {
                detail = done.shrunk
                    ? String(format: LuskoToolWords.text("Saved as %@ (%@), shrunk from the %@ drive."), name, size, FlashFormat.bytes(done.sourceMediaBytes))
                    : String(format: LuskoToolWords.text("Saved as %@ (%@), a copy of the whole drive."), name, size)
            } else {
                detail = done.shrunk
                    ? String(format: LuskoToolWords.text("Saved as %@ (%@). The image inside is %@, shrunk from the %@ drive."), name, size,
                             FlashFormat.bytes(done.imageBytes), FlashFormat.bytes(done.sourceMediaBytes))
                    : String(format: LuskoToolWords.text("Saved as %@ (%@). The image inside is a copy of the whole %@ drive."), name, size,
                             FlashFormat.bytes(done.sourceMediaBytes))
            }
            var summary = BackupResultSummary(tone: .success, title: LuskoToolWords.text("Backup complete"), detail: detail)
            if done.repaired { summary.notices.append(repairedNotice) }
            if let note = done.shrinkNote, !done.shrunk {
                summary.notices.append(FlashNotice(kind: .shrunkWithoutExpand, severity: .warning, title: LuskoToolWords.text("Not shrunk"), detail: note))
            }
            summary.facts = [
                BackupFact(label: LuskoToolWords.text("Folder"), value: (done.artifactPath as NSString).deletingLastPathComponent),
                BackupFact(label: "SHA-256", value: done.artifactSHA256, technical: true),
                BackupFact(label: LuskoToolWords.text("Checksum files"), value: LuskoToolWords.text(".sha256 and .lusko.json, beside the backup")),
            ]
            if !done.keptImages.isEmpty {
                summary.facts.append(BackupFact(label: LuskoToolWords.text("Also kept"), value: done.keptImages.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")))
            }
            summary.actions = [.showInFinder(done.artifactPath), .restoreThis(done.artifactPath), .backUpAnother]
            return summary

        case .cancelled(let cancelled):
            let kept = cancelled.keptImages.map { ($0 as NSString).lastPathComponent }
            if kept.isEmpty {
                return BackupResultSummary(tone: .caution, title: LuskoToolWords.text("Backup cancelled"),
                                           detail: LuskoToolWords.text("The partial image was deleted. The drive was not changed."),
                                           actions: [.startOver])
            }
            return BackupResultSummary(tone: .caution, title: LuskoToolWords.text("Backup cancelled"),
                                       detail: String(format: LuskoToolWords.text("The full image was kept: %@. The drive was not changed."), kept.joined(separator: ", ")),
                                       actions: [.showInFinder(cancelled.keptImages[0]), .startOver])

        case .failed(let failure):
            var summary = BackupResultSummary(tone: .failure, title: LuskoToolWords.text("Backup failed"), detail: failure.message)
            switch failure.reason {
            case .read(.tool(let code, _, _)) where code == "busy":
                summary.title = LuskoToolWords.text("The drive is in use")
                summary.tone = .caution
                summary.detail = LuskoToolWords.text("It could not be unmounted, so nothing was read and nothing was changed. Close any app or Finder window that is using it, or force the unmount.")
                summary.notices = [forceUnmountWarning]
                summary.actions = [.forceUnmountRetry, .startOver]
            case .shrinkDoesNotFit:
                summary.title = LuskoToolWords.text("Not enough room to shrink")
                summary.tone = .caution
                summary.actions = [.withoutShrinkRetry, .startOver]
            case .read(.notAuthorised):
                summary.title = LuskoFlashStrings.notAuthorisedTitle
                summary.tone = .caution
                summary.actions = [.startOver]
            default:
                summary.actions = failure.keptImages.first.map { [.showInFinder($0), .startOver] } ?? [.startOver]
            }
            return summary
        }
    }
}

// MARK: - Preflight, as a line on the Save as card

enum BackupPreflightCopy {
    enum Tone: Equatable { case ok, caution, blocking }

    static func line(_ decision: BackupPreflightDecision?, freeBytes: UInt64?, shrinkWanted: Bool) -> (tone: Tone, text: String)? {
        guard let decision else { return nil }
        switch decision {
        case .proceed(let shrink):
            let free = freeBytes.map { String(format: LuskoToolWords.text(" The destination has %@ free."), FlashFormat.bytes($0)) } ?? ""
            return (.ok, LuskoToolWords.text(shrink ? "There is room to back up and shrink." : "There is room for this backup.") + free)
        case .withoutShrinkOnly(let needed):
            return (.caution, String(format: LuskoToolWords.text("There is room for the backup, but not to shrink it (that needs about %@). Turn Shrink off, or choose a folder on a drive with more space."), FlashFormat.bytes(needed)))
        case .refuse(let refusal):
            return (.blocking, refusal.message)
        }
    }
}

// MARK: - Coordinator

protocol BackupRunning: AnyObject {
    func run(_ request: BackupRequest, progress: @escaping (BackupProgress) -> Void) -> BackupResult
    func cancel()
}

extension BackupPipeline: BackupRunning {}

struct BackupFlowDependencies {
    /// The drives that may be read (the read policy), as `FlashDriveCatalog.scanSources` returns them.
    var scanSources: () -> FlashCatalogResult
    var makeRunner: () -> BackupRunning
    var helperPath: String?
    var preflight: BackupPreflightEnvironment
    var shrinkAvailable: Bool
    var options: () -> FlashOptions
    var notifier: FlashNotifying?
    var now: () -> Double = { Date().timeIntervalSince1970 }
    var today: () -> Date = Date.init
    var defaultFolder: String?
    var luskoVersion = "dev"
    var log: (String) -> Void = { _ in }
}

final class BackupCoordinator {
    private let deps: BackupFlowDependencies
    private let lock = NSLock()
    private let work = DispatchQueue(label: "mixer.flash.backup")
    private var state = BackupFlowState()
    private var scanGeneration = 0
    private var preflightGeneration = 0
    private var runner: BackupRunning?

    var onChange: () -> Void = {}

    init(dependencies: BackupFlowDependencies) {
        deps = dependencies
        state.shrinkAvailable = dependencies.shrinkAvailable
        state.shrink = dependencies.shrinkAvailable
        state.folder = dependencies.defaultFolder
    }

    var snapshot: BackupFlowState { lock.lock(); defer { lock.unlock() }; return state }

    private func mutate(_ body: (inout BackupFlowState) -> Void) {
        lock.lock(); body(&state); lock.unlock()
        onChange()
    }

    // MARK: drive step

    func refresh() {
        lock.lock(); scanGeneration += 1; let generation = scanGeneration; let busy = state.step == .progress; lock.unlock()
        guard !busy else { return }
        mutate { $0.scanning = true }
        work.async { [self] in
            let result = deps.scanSources()
            lock.lock(); let stale = generation != scanGeneration; lock.unlock()
            guard !stale else { return mutate { $0.scanning = false } }
            mutate { state in
                state.scanning = false
                switch result {
                case .drives(let rows): state.rows = rows; state.rowsMessage = nil
                case .unavailable(let why): state.rows = []; state.rowsMessage = why
                }
                if let id = state.selected, state.rows.first(where: { $0.id == id })?.isSelectable != true { state.selected = nil }
            }
        }
    }

    func select(drive: String?) {
        mutate { state in
            guard state.step == .drive else { return }
            state.selected = drive.flatMap { id in state.rows.first(where: { $0.id == id })?.isSelectable == true ? id : nil }
        }
    }

    /// Drive chosen: on to "Save as", with a name made from the drive and today's date.
    func continueToSaveAs() {
        var moved = false
        mutate { state in
            guard state.step == .drive, let row = state.selectedRow, row.isSelectable else { return }
            if state.source?.id != row.id || state.name.isEmpty { state.name = BackupNaming.defaultName(model: row.name, date: deps.today()) }
            state.source = row; state.step = .saveAs; state.forceUnmount = false
            moved = true
        }
        if moved { recheck() }
    }

    func backToDrive() { mutate { if $0.step == .saveAs { $0.step = .drive } } ; refresh() }

    // MARK: save as

    func setFolder(_ path: String) { mutate { $0.folder = path }; recheck() }
    func setName(_ name: String) { mutate { $0.name = name }; recheck() }
    func setFormat(_ format: BackupArchiveFormat) { mutate { $0.format = format } }
    func setShrink(_ on: Bool) { mutate { $0.shrink = on && $0.shrinkAvailable }; recheck() }
    func setAfterwards(_ value: BackupAfterwards) { mutate { $0.afterwards = value } }

    /// The space and destination check, before any prompt. Off the main thread (`statfs`, `diskutil info`).
    func recheck() {
        let snap = snapshot
        guard let source = snap.source, let folder = snap.folder else { return mutate { $0.preflight = nil } }
        lock.lock(); preflightGeneration += 1; let generation = preflightGeneration; lock.unlock()
        mutate { $0.checkingPreflight = true }
        let input = BackupPreflightInput(destinationDirectory: folder, baseName: snap.name.isEmpty ? "x" : snap.name,
                                         sourceDevice: source.facts.bsdName, mediaBytes: source.facts.sizeBytes,
                                         rootPartitionBytes: nil, shrink: snap.shrinkEffective)
        work.async { [self] in
            let decision = BackupPreflight.evaluate(input, environment: deps.preflight)
            lock.lock(); let stale = generation != preflightGeneration; lock.unlock()
            guard !stale else { return }
            mutate { $0.preflight = decision; $0.checkingPreflight = false }
        }
    }

    func free(_ folder: String?) -> UInt64? { folder.flatMap { deps.preflight.freeSpace($0) } }

    func confirm() { mutate { if $0.step == .saveAs, $0.canStart { $0.step = .confirm } } }
    func backFromConfirm() { mutate { if $0.step == .confirm { $0.step = .saveAs } } }

    // MARK: run

    func start() {
        let snap = snapshot
        guard snap.step == .confirm, snap.canStart, let source = snap.source, let folder = snap.folder else { return }
        launch(source: source, folder: folder, snap: snap)
    }

    private func launch(source: FlashDriveRow, folder: String, snap: BackupFlowState) {
        mutate {
            $0.step = .progress; $0.progress = nil; $0.rate = BackupRate(); $0.result = nil; $0.cancelling = false
        }
        let options = deps.options()
        work.async { [self] in
            func finish(_ result: BackupResult) {
                lock.lock(); runner = nil; lock.unlock()
                deps.log(String(format: LuskoToolWords.text("Backup: %@"), Self.logLine(result)))
                mutate { $0.step = .result; $0.result = result; $0.cancelling = false }
                if options.notifications {
                    let summary = BackupResultSummary.make(result)
                    deps.notifier?.notify(title: summary.title, body: summary.detail)
                }
            }
            guard let helperPath = deps.helperPath else {
                return finish(.failed(BackupFailure(stage: .preflight, reason: .io(LuskoFlashStrings.helperMissing + "."), keptImages: [])))
            }
            // The drive must still be the one that was chosen: same registry id, same size, still readable.
            guard case .drives(let rows) = deps.scanSources(),
                  let fresh = rows.first(where: { $0.id == source.id }),
                  fresh.facts.registryID == source.facts.registryID, fresh.facts.sizeBytes == source.facts.sizeBytes,
                  fresh.isSelectable else {
                return finish(.failed(BackupFailure(stage: .preflight,
                                                    reason: .io(LuskoToolWords.text("The drive changed or disappeared after you chose it. Nothing was read.")),
                                                    keptImages: [])))
            }
            let request = BackupRequest(
                source: FlashTarget(device: fresh.facts.bsdName, registryID: fresh.facts.registryID, mediaBytes: fresh.facts.sizeBytes),
                sourceLabel: fresh.label, helperPath: helperPath, destinationDirectory: folder, baseName: snap.name,
                format: snap.format, shrink: snap.shrinkEffective, extraFreeMiB: options.shrinkExtraFreeMiB,
                keepRaw: options.keepUnshrunkImage, forceUnmount: snap.forceUnmount, rootPartitionBytes: nil,
                luskoVersion: deps.luskoVersion, afterwards: snap.afterwards)
            deps.log(String(format: LuskoToolWords.text("Backup: %@ (%@) to %@, shrink %@%@"), fresh.label, fresh.facts.bsdName, snap.fileName,
                            LuskoToolWords.text(snap.shrinkEffective ? "on" : "off"),
                            snap.forceUnmount ? LuskoToolWords.text(", force unmount") : ""))
            let run = deps.makeRunner()
            lock.lock(); runner = run; let early = state.cancelling; lock.unlock()
            if early { run.cancel() }
            var lastStage: BackupStage?
            let result = run.run(request) { [self] progress in
                let now = deps.now()
                if progress.stage != lastStage { lastStage = progress.stage; deps.log(String(format: LuskoToolWords.text("Backup: %@"), BackupStageRows.title(progress.stage))) }
                mutate { $0.progress = progress; $0.rate.add(progress, now: now) }
            }
            finish(result)
        }
    }

    func cancel() {
        lock.lock(); let running = runner; let busy = state.step == .progress; lock.unlock()
        guard busy else { return }
        mutate { $0.cancelling = true }
        running?.cancel()
    }

    /// "Force unmount and retry" after a busy drive (exit 5 `busy`): the same request, with `--force-unmount`.
    func retryForcingUnmount() {
        let snap = snapshot
        guard snap.step == .result, let source = snap.source, let folder = snap.folder else { return }
        var next = snap; next.forceUnmount = true
        mutate { $0.forceUnmount = true }
        launch(source: source, folder: folder, snap: next)
    }

    /// "Back up without shrinking": back to Save as with Shrink off, so the owner sees the new space check.
    func retryWithoutShrink() {
        mutate { state in
            guard state.step == .result else { return }
            state.shrink = false; state.step = .saveAs; state.result = nil
        }
        recheck()
    }

    /// Back to the drive list, keeping the folder and format (the next backup usually goes to the same place).
    func reset() {
        lock.lock(); let busy = state.step == .progress; lock.unlock()
        guard !busy else { return }
        mutate { state in
            state.step = .drive; state.selected = nil; state.source = nil; state.name = ""; state.result = nil
            state.progress = nil; state.preflight = nil; state.forceUnmount = false; state.cancelling = false
            state.shrink = state.shrinkAvailable
        }
        refresh()
    }

    static func logLine(_ result: BackupResult) -> String {
        switch result {
        case .completed(let done):
            return String(format: LuskoToolWords.text("complete, %@, shrunk %@, repaired %@"), (done.artifactPath as NSString).lastPathComponent,
                          LuskoToolWords.text(done.shrunk ? "true" : "false"), LuskoToolWords.text(done.repaired ? "true" : "false"))
        case .cancelled(let c):
            return String(format: LuskoToolWords.text("cancelled during %@, kept %d image(s)"), LuskoToolWords.text(c.stage.rawValue), c.keptImages.count)
        case .failed(let f):
            return String(format: LuskoToolWords.text("failed during %@: %@"), LuskoToolWords.text(f.stage.rawValue), f.message)
        }
    }
}
