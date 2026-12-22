// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. The flow: pick an image, pick a drive, confirm, watch it write, read the result.
// `FlashFlowState` is everything the screens draw; `FlashCoordinator` owns it, runs the slow work
// (decoding the image, listing drives, the flash itself) off the main thread and reports every
// change through `onChange`. Foundation only: every effect (commands, IOKit identity, the process
// launcher, sleep assertion, mount dissent, notifications) arrives through `FlashDependencies`, so
// the test binary runs the whole flow against fixtures and a stand-in helper.
//
// WP-I I7.6: the same coordinator also drives a RESTORE (a backup artifact whose sidecars are checked before any
// prompt, with the "grow the partition" option), a URL source (downloaded first, so size and SHA-256 are known
// before the prompt), a CLONE (one drive onto up to eight, one prompt) and a MULTI-TARGET write (up to eight
// drives, one run, a per-drive result list).

import Foundation

// MARK: - State

enum FlashStep: String, Equatable { case image, drive, confirm, progress, result }

/// Which flow is on screen. Flash and Restore share every screen; Clone replaces the image step by a source drive.
enum FlashFlowKind: Equatable { case flash, restore, clone }

enum FlashImageStatus: Equatable {
    case none
    /// A URL source is being downloaded (`total` is nil when the server did not say).
    case downloading(received: UInt64, total: UInt64?)
    case reading(bytes: UInt64)
    case ready
    case failed(String)
}

enum FlashImageOrigin: Equatable {
    case file
    /// A downloaded address, redacted (no credentials, no query values): safe to show.
    case url(String)
}

/// What a restore learned from the backup's sidecars before any prompt.
struct FlashRestoreInfo: Equatable {
    var checksum: RestoreChecksumState
    var meta: BackupMeta?
}

struct FlashImageSummary: Equatable {
    var path: String
    var name: String
    var kind: FlashSourceKind
    var plan: FlashSourcePlan
    var bytes: UInt64
    var sha256: String
    var traits: FlashImageTraits
    var notices: [FlashNotice]
    var compressed: Bool { kind != .raw }
    /// A raw copy staged in a temporary folder ("decompress first"); the write streams from it.
    var stagedPath: String?
    var origin: FlashImageOrigin = .file
    /// Set for a restore: the sidecar verdict and the backup's metadata.
    var restore: FlashRestoreInfo?
    /// Whether the last partition can be grown, judged while the image was measured (nil: not judged).
    var expandPrediction: FlashExpandPrediction?
}

struct FlashFlowState: Equatable {
    var step: FlashStep = .image
    var kind: FlashFlowKind = .flash
    var imageStatus: FlashImageStatus = .none
    var image: FlashImageSummary?
    var rows: [FlashDriveRow] = []
    var rowsMessage: String?
    var scanning = false
    /// Up to eight drive names, in the order they were chosen.
    var selectedDrives: [String] = []
    var typedText = ""
    var verify = true
    /// Clone: the drives that may be copied (read policy), and the one chosen.
    var sourceRows: [FlashDriveRow] = []
    var cloneSource: FlashDriveRow?
    /// The owner's choice for "Grow the Linux partition"; nil follows the offer's default.
    var expandChoice: Bool?
    /// The filesystem tools are in the bundle (set once, from the dependencies).
    var expandCapable = false
    var tracker: FlashProgressTracker?
    /// "SanDisk Ultra, 31.9 GB" while a flash runs and on the result screen.
    var activeLabel: String?
    var outcome: FlashOutcome?
    var cancelling = false
    var notice: String?

    /// The first chosen drive (the single-drive flow has exactly one).
    var selectedDrive: String? {
        get { selectedDrives.first }
        set { selectedDrives = newValue.map { [$0] } ?? [] }
    }
    var selectedRows: [FlashDriveRow] { selectedDrives.compactMap { id in rows.first { $0.id == id } } }
    var selectedRow: FlashDriveRow? { selectedRows.first }
    var isWriting: Bool { step == .progress }
    /// Every chosen drive is still on the list and allowed.
    var canChooseDrive: Bool {
        !selectedDrives.isEmpty && selectedRows.count == selectedDrives.count && selectedRows.allSatisfy(\.isSelectable)
    }
    var canConfirm: Bool {
        selectedRows.count == selectedDrives.count && FlashConfirmation.isSatisfied(rows: selectedRows, typed: typedText)
    }
    /// How big the image is for the purpose of "does it fit": the decoded image, or the clone source's whole medium.
    var payloadBytes: UInt64 { kind == .clone ? (cloneSource?.facts.sizeBytes ?? 0) : (image?.bytes ?? 0) }

    /// The checkbox that grows the last ext partition after the write (never for a clone).
    var expandOffer: FlashExpandOffer {
        guard kind != .clone, let image else { return .hidden }
        return RestoreExpandDecision.offer(meta: image.restore?.meta, prediction: image.expandPrediction, imageBytes: image.bytes,
                                           smallestTargetBytes: selectedRows.map(\.facts.sizeBytes).min(),
                                           helperCanExpand: expandCapable, verify: verify)
    }
    /// Whether the run will carry `--expand`: offered, validated, and ticked (or defaulted on).
    var expandOn: Bool {
        let offer = expandOffer
        return offer.available && verify && (expandChoice ?? offer.defaultOn)
    }
}

// MARK: - Step header

enum FlashStepMark: Equatable { case done, active, pending, failed }

/// The four-step header (Image, Drive, Confirm, Write): which marks to draw for a state. The last
/// step is `failed` on a result screen that is not a success, so a cancelled or failed run never
/// shows a green tick.
enum FlashStepIndicator {
    static let titles = [LuskoFlashStrings.stepImage, LuskoFlashStrings.stepDrive,
                         LuskoFlashStrings.stepConfirm, LuskoFlashStrings.stepWrite]

    static func marks(for state: FlashFlowState) -> [FlashStepMark] {
        let current: Int
        switch state.step {
        case .image: current = 0
        case .drive: current = 1
        case .confirm: current = 2
        case .progress, .result: current = 3
        }
        return (0..<4).map { index in
            if index == 3, state.step == .result { return state.outcome?.isSuccess == true ? .done : .failed }
            if index < current { return .done }
            return index == current ? .active : .pending
        }
    }
}

// MARK: - Dependencies

enum FlashHelperCheck: Equatable { case ok, missing, stale, notInApplications }

struct FlashDependencies {
    var runner: FlashCommandRunning
    var identity: (String) -> FlashIdentity?
    var launcher: FlashLaunching
    /// nil when this build has no helper.
    var helperPath: String?
    var bundlePath: String
    var options: () -> FlashOptions
    var sleep: FlashSleepHolding
    var dissenter: FlashMountDissenting
    var notifier: FlashNotifying
    var now: () -> Double = { Date().timeIntervalSince1970 }
    var tempDirectory: URL = FileManager.default.temporaryDirectory
    /// Whole disks that host a path (the image, or its staging folder), for the source-drive rule.
    var wholeDisksHosting: (String) -> Set<String>
    /// `diskutil eject` for a skipped validation (the helper did not get to eject).
    var eject: (String) -> Bool
    /// False for a build run from a user-writable place.
    var requireApplicationsFolder = true
    /// The filesystem tools the root tool execs are present (the "grow the partition" option is hidden without them).
    var expandCapable: () -> Bool = { false }
    /// URL source options (tests point `tempRoot` and trust at a loopback server; production leaves the defaults).
    var urlOptions: () -> FlashURLOptions = { FlashURLOptions() }
}

enum FlashHelperPreflight {
    static func check(helperPath: String?, bundlePath: String, requireApplications: Bool,
                      runner: FlashCommandRunning, fileManager: FileManager = .default) -> FlashHelperCheck {
        guard let helperPath, fileManager.isExecutableFile(atPath: helperPath) else { return .missing }
        if requireApplications {
            let real = (bundlePath as NSString).resolvingSymlinksInPath
            guard real.hasPrefix("/Applications/") else { return .notInApplications }
        }
        guard let out = runner.run([helperPath, "--protocol-version"]),
              String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == String(FlashProtocol.version)
        else { return .stale }
        return .ok
    }

    static func message(_ check: FlashHelperCheck) -> String? {
        switch check {
        case .ok: return nil
        case .missing, .stale: return LuskoFlashStrings.helperMissing
        case .notInApplications: return LuskoFlashStrings.notInApplications
        }
    }
}

// MARK: - Coordinator

final class FlashCoordinator {
    private let deps: FlashDependencies
    private let lock = NSLock()
    private let work = DispatchQueue(label: "mixer.flash.work")
    private var state = FlashFlowState()
    /// Bumped by anything that invalidates in-flight image reading or drive scanning.
    private var imageGeneration = 0
    private var scanGeneration = 0
    private var session: FlashSession?
    private var cancelBeforeStart = false
    private var sourceDisks: Set<String> = []
    private var stagingDirectory: URL?
    private var downloadJob: FlashURLJob?
    private var lastThrottle: Double = 0

    /// Called after every state change, from any thread.
    var onChange: () -> Void = {}

    init(dependencies: FlashDependencies) {
        self.deps = dependencies
        var initial = FlashFlowState()
        initial.verify = true
        initial.expandCapable = dependencies.expandCapable()
        state = initial
    }

    var snapshot: FlashFlowState { lock.lock(); defer { lock.unlock() }; return state }
    var isWriting: Bool { snapshot.isWriting }

    private func mutate(_ body: (inout FlashFlowState) -> Void) {
        lock.lock(); body(&state); lock.unlock()
        onChange()
    }

    // MARK: image

    /// Flash: a plain image file (raw, compressed, zip, archive, dmg).
    func chooseImage(path: String) {
        beginImage(kind: .flash) { generation in
            self.work.async { [self] in prepareImage(path: path, generation: generation, kind: .flash, origin: .file, notes: []) }
        }
    }

    /// Restore: a backup artifact. Its `.sha256` and `.lusko.json` are checked in the same pass that measures it, so a
    /// damaged backup is refused here, before any drive is offered or any prompt is shown.
    func chooseBackup(path: String) {
        beginImage(kind: .restore) { generation in
            self.work.async { [self] in prepareImage(path: path, generation: generation, kind: .restore, origin: .file, notes: []) }
        }
    }

    /// URL source: downloaded to disk first (never straight to a drive), so the pre-prompt pass can prove its size and
    /// SHA-256 before anything is erased. Credentials are used for this download only and are never stored.
    func chooseURL(_ text: String, username: String? = nil, password: String? = nil) {
        var options = deps.urlOptions()
        options.allowHTTP = options.allowHTTP || deps.options().allowUnencryptedDownloads
        switch FlashURLSource.parse(text, username: username, password: password, allowHTTP: options.allowHTTP) {
        case .failure(let error):
            beginImage(kind: .flash) { _ in self.mutate { $0.imageStatus = .failed(error.message) } }
        case .success(let target):
            beginImage(kind: .flash) { generation in
                self.mutate { $0.imageStatus = .downloading(received: 0, total: nil) }
                let job = FlashURLJob(target: target, options: options)
                self.lock.lock(); self.downloadJob = job; self.lock.unlock()
                self.work.async { [self] in
                    let result: FlashURLResult
                    do {
                        result = try job.run(cancel: { !self.current(generation) }, progress: { received, total in
                            let now = self.deps.now()
                            guard now - self.lastThrottle >= 0.15, self.current(generation) else { return }
                            self.lastThrottle = now
                            self.mutate { $0.imageStatus = .downloading(received: received, total: total) }
                        })
                    } catch {
                        job.cleanup()
                        guard current(generation) else { return }
                        let message = (error as? FlashURLError)?.message ?? "\(error)"
                        return mutate { $0.imageStatus = .failed(message) }
                    }
                    guard current(generation) else { job.cleanup(); return }
                    prepareImage(path: result.path, generation: generation, kind: .flash, origin: .url(result.displayURL),
                                 notes: target.notes, displayName: target.url.lastPathComponent.isEmpty ? result.fileName : target.url.lastPathComponent)
                }
            }
        }
    }

    private func beginImage(kind: FlashFlowKind, then start: (Int) -> Void) {
        lock.lock()
        imageGeneration += 1
        scanGeneration += 1
        let generation = imageGeneration
        lock.unlock()
        discardStaging()
        deps.dissenter.end()
        mutate {
            $0.kind = kind
            $0.imageStatus = .reading(bytes: 0); $0.image = nil; $0.step = .image
            $0.rows = []; $0.selectedDrives = []; $0.typedText = ""; $0.rowsMessage = nil; $0.outcome = nil
            $0.sourceRows = []; $0.cloneSource = nil; $0.expandChoice = nil; $0.scanning = false
        }
        start(generation)
    }

    func clearImage() {
        lock.lock(); imageGeneration += 1; scanGeneration += 1; lock.unlock()
        discardStaging()
        deps.dissenter.end()
        mutate {
            $0.imageStatus = .none; $0.image = nil; $0.step = .image; $0.rows = []; $0.kind = .flash
            $0.selectedDrives = []; $0.typedText = ""; $0.rowsMessage = nil; $0.scanning = false
            $0.sourceRows = []; $0.cloneSource = nil; $0.expandChoice = nil
        }
    }

    private func current(_ generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == imageGeneration
    }

    private func prepareImage(path: String, generation: Int, kind: FlashFlowKind, origin: FlashImageOrigin,
                              notes: [FlashURLNote], displayName: String? = nil) {
        func fail(_ error: Error) {
            guard current(generation) else { return }
            discardStaging()
            mutate { $0.imageStatus = .failed(Self.describe(error)) }
        }
        let plan: FlashSourcePlan
        do { plan = try FlashSourceReader.plan(path: path) } catch { return fail(error) }
        guard current(generation) else { return }

        // "Decompress first": stage a raw copy while the pre-pass decodes (the decode is paid once).
        // dmg is excluded on purpose: the design streams it from the attached device rather than
        // making a second full-size copy.
        var stagedURL: URL?
        var stagedHandle: FileHandle?
        if deps.options().decompressFirst, plan.kind != .raw, plan.kind != .dmg {
            let folder = deps.tempDirectory.appendingPathComponent("lusko-flash-\(UUID().uuidString)", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                          attributes: [.posixPermissions: 0o700])) != nil {
                let file = folder.appendingPathComponent("image.raw")
                if FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
                   let handle = try? FileHandle(forWritingTo: file) {
                    stagedURL = file; stagedHandle = handle
                    lock.lock(); stagingDirectory = folder; lock.unlock()
                }
            }
        }

        var head = Data()
        var probe = FlashExpandProbe()
        let cancel: () -> Bool = { !self.current(generation) }
        let progress: (UInt64) -> Void = { bytes in
            let now = self.deps.now()
            if now - self.lastThrottle >= 0.15 {
                self.lastThrottle = now
                self.mutate { $0.imageStatus = .reading(bytes: bytes) }
            }
        }
        let observe: (UnsafeRawBufferPointer) throws -> Void = { chunk in
            if head.count < FlashImageInspector.headBytes {
                head.append(contentsOf: chunk.prefix(FlashImageInspector.headBytes - head.count))
            }
            probe.feed(chunk)
            if let handle = stagedHandle {
                do { try handle.write(contentsOf: Data(chunk)) } catch {
                    // Out of space (or similar): stop staging and stream from the source instead.
                    try? handle.close(); stagedHandle = nil
                    if let url = stagedURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                    stagedURL = nil
                    self.lock.lock(); self.stagingDirectory = nil; self.lock.unlock()
                }
            }
        }
        let prepared: FlashPreparedSource
        var restore: FlashRestoreInfo?
        do {
            if kind == .restore {
                let found = try LuskoFlashRestoreSource.prepare(path: path, cancel: cancel, progress: progress, observe: observe)
                prepared = found.source
                restore = FlashRestoreInfo(checksum: found.checksum, meta: found.meta)
            } else {
                prepared = try FlashSourceReader.prepare(plan: plan, cancel: cancel, progress: progress, observe: observe)
            }
        } catch {
            try? stagedHandle?.close()
            return fail(error)
        }
        try? stagedHandle?.close()
        guard current(generation) else { discardStaging(); return }

        let traits = FlashImageInspector.inspect(head: head)
        var hosts = deps.wholeDisksHosting(path)
        if let staged = stagedURL { hosts.formUnion(deps.wholeDisksHosting(staged.path)) }
        lock.lock(); sourceDisks = hosts; lock.unlock()

        var notices = FlashNotices.image(traits)
        if let restore {
            if restore.checksum == .absent { notices.append(FlashNotices.noChecksumFile) }
            if restore.meta?.repaired == true { notices.append(FlashNotices.backupRepaired) }
        }
        notices += notes.map(FlashNotices.url)
        var summary = FlashImageSummary(
            path: path, name: displayName ?? (path as NSString).lastPathComponent, kind: plan.kind, plan: plan, bytes: prepared.bytes,
            sha256: prepared.sha256, traits: traits, notices: notices, stagedPath: stagedURL?.path)
        summary.origin = origin
        summary.restore = restore
        summary.expandPrediction = probe.finish()
        let final = summary
        mutate { $0.image = final; $0.imageStatus = .ready; $0.step = .drive }
        refreshDrives()
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case FlashSourceError.unsupported(let what): return String(format: LuskoToolWords.text("This file type is not supported (%@)."), what)
        case FlashSourceError.encryptedDMG: return LuskoToolWords.text("Encrypted disk images are not supported.")
        case FlashSourceError.sparseBundle: return LuskoToolWords.text("Sparse bundles and folders are not supported.")
        case FlashSourceError.zipHasNoImage: return LuskoToolWords.text("The zip archive contains no .img, .iso, .raw or .bin file.")
        case FlashSourceError.zipHasSeveralImages(let names):
            return String(format: LuskoToolWords.text("The zip archive contains several images (%@). Unzip it and choose one."), names.joined(separator: ", "))
        case FlashSourceError.archiveHasNoImage: return LuskoToolWords.text("The archive contains no .img, .iso, .raw, .bin, .dd or .dump file.")
        case FlashSourceError.archiveHasSeveralImages(let names):
            return String(format: LuskoToolWords.text("The archive contains several images (%@). Extract it and choose one."), names.joined(separator: ", "))
        case FlashSourceError.encryptedArchive: return LuskoToolWords.text("Encrypted archives are not supported.")
        case FlashSourceError.archiveUnsupported: return LuskoToolWords.text("This archive type is not supported on this macOS.")
        case FlashSourceError.damagedBackup(let what): return String(format: LuskoToolWords.text("The backup file is damaged (%@)."), what)
        case FlashSourceError.unreadable(let what): return String(format: LuskoToolWords.text("The file could not be read (%@)."), what)
        case FlashSourceError.decoderFailed(let what): return String(format: LuskoToolWords.text("The image is damaged or truncated (%@)."), what)
        case FlashSourceError.emptyImage: return LuskoToolWords.text("The image is empty.")
        case FlashSourceError.cancelled: return LuskoToolWords.text("Cancelled.")
        default: return "\(error)"
        }
    }

    // MARK: clone source

    /// Clone: the first step lists the drives that may be copied (the read policy) instead of asking for an image.
    func beginClone() {
        beginImage(kind: .clone) { _ in
            self.mutate { $0.imageStatus = .none }
        }
        refreshSources()
    }

    func refreshSources() {
        lock.lock()
        scanGeneration += 1
        let generation = scanGeneration
        let clone = state.kind == .clone && state.step == .image
        lock.unlock()
        guard clone else { return }
        mutate { $0.scanning = true }
        work.async { [self] in
            let result = FlashDriveCatalog(runner: deps.runner, identity: deps.identity).scanSources()
            lock.lock(); let stale = generation != scanGeneration || state.kind != .clone || state.step != .image; lock.unlock()
            guard !stale else { return mutate { $0.scanning = false } }
            mutate { state in
                state.scanning = false
                switch result {
                case .drives(let rows): state.sourceRows = rows; state.rowsMessage = nil
                case .unavailable(let why): state.sourceRows = []; state.rowsMessage = why
                }
            }
        }
    }

    /// Chooses the drive to copy; the target list then shows every other drive that can hold all of it.
    func chooseCloneSource(drive: String) {
        var chosen = false
        mutate { state in
            guard state.kind == .clone, state.step == .image,
                  let row = state.sourceRows.first(where: { $0.id == drive }), row.isSelectable else { return }
            state.cloneSource = row; state.step = .drive; state.rows = []; state.selectedDrives = []
            state.typedText = ""; state.rowsMessage = nil
            chosen = true
        }
        if chosen { refreshDrives() }
    }

    // MARK: drives

    func refreshDrives() {
        lock.lock()
        scanGeneration += 1
        let generation = scanGeneration
        let kind = state.kind
        let image = state.image
        let source = state.cloneSource
        let disks = sourceDisks
        let paths = [state.image?.path, state.image?.stagedPath].compactMap { $0 }
        let busy = state.step == .progress
        lock.unlock()
        let payload: UInt64
        if kind == .clone { guard let source else { return }; payload = source.facts.sizeBytes }
        else { guard let image else { return }; payload = image.bytes }
        guard !busy else { return }
        mutate { $0.scanning = true }
        work.async { [self] in
            let result = FlashDriveCatalog(runner: deps.runner, identity: deps.identity)
                .scan(imageBytes: payload, sourceWholeDisks: kind == .clone ? [] : disks, sourcePaths: kind == .clone ? [] : paths)
            lock.lock(); let stale = generation != scanGeneration || state.step == .progress; lock.unlock()
            guard !stale else { mutate { $0.scanning = false }; return }
            mutate { state in
                state.scanning = false
                switch result {
                case .drives(let rows):
                    state.rows = source.map { FlashCloneRules.targetRows(rows, source: $0) } ?? rows
                    state.rowsMessage = nil
                case .unavailable(let why):
                    state.rows = []; state.rowsMessage = why
                }
                let kept = state.selectedDrives.filter { id in state.rows.first(where: { $0.id == id })?.isSelectable == true }
                if kept.count != state.selectedDrives.count {
                    state.selectedDrives = kept; state.typedText = ""
                    if state.step == .confirm { state.step = .drive }
                }
            }
        }
    }

    /// Single-drive selection: the chosen drive replaces any other.
    func select(drive: String?) {
        mutate {
            $0.selectedDrive = drive; $0.typedText = ""
            if let drive, $0.rows.first(where: { $0.id == drive })?.isSelectable != true { $0.selectedDrive = nil }
        }
    }

    /// Multi-target: adds or removes a drive from the selection (at most eight, only drives the policy allows).
    func toggle(drive: String) {
        mutate { state in
            state.typedText = ""
            if let index = state.selectedDrives.firstIndex(of: drive) {
                state.selectedDrives.remove(at: index); state.notice = nil
                return
            }
            guard state.rows.first(where: { $0.id == drive })?.isSelectable == true else { return }
            guard state.selectedDrives.count < flashMaximumTargets else { state.notice = LuskoFlashStrings.tooManyDrives; return }
            state.selectedDrives.append(drive); state.notice = nil
        }
    }

    func setVerify(_ on: Bool) { mutate { $0.verify = on } }
    func setTyped(_ text: String) { mutate { $0.typedText = text } }
    /// "Grow the Linux partition to fill the drive".
    func setExpand(_ on: Bool) { mutate { $0.expandChoice = on } }

    func proceedToConfirm() {
        var targets: [String] = []
        mutate { state in
            guard state.step == .drive, state.canChooseDrive else { return }
            state.step = .confirm; state.typedText = ""; state.notice = nil
            targets = state.selectedDrives + (state.kind == .clone ? [state.cloneSource?.id].compactMap { $0 } : [])
        }
        // The mounts of every drive that will be erased (and of a clone's source) stay refused until the run ends.
        if !targets.isEmpty { deps.dissenter.begin(targets: targets) }
    }

    func backFromConfirm() {
        deps.dissenter.end()
        mutate { if $0.step == .confirm { $0.step = .drive; $0.typedText = "" } }
    }

    func changeImage() { clearImage() }

    // MARK: flash

    /// Confirmed: re-check everything, then run the helper. Returns immediately.
    func start() {
        let snap = snapshot
        guard snap.step == .confirm, snap.canConfirm else { return }
        let chosen = snap.selectedRows
        let label = chosen.count == 1 ? chosen[0].label : LuskoFlashStrings.multiLabel(count: chosen.count)
        lock.lock(); cancelBeforeStart = false; scanGeneration += 1; lock.unlock()

        if snap.kind == .clone {
            guard let source = snap.cloneSource, FlashCloneRules.isValid(source: source, targets: chosen) else { return }
            mutate {
                $0.step = .progress; $0.cancelling = false; $0.outcome = nil
                $0.tracker = FlashProgressTracker(compressedSource: false, verify: snap.verify)
                $0.activeLabel = "\(source.label) → \(label)"
            }
            work.async { [self] in runClone(source: source, chosen: chosen, verify: snap.verify, label: label) }
            return
        }
        guard let image = snap.image else { return }
        let expand = snap.expandOn
        mutate {
            $0.step = .progress; $0.cancelling = false; $0.outcome = nil
            $0.tracker = FlashProgressTracker(compressedSource: image.compressed, verify: snap.verify, expand: expand)
            $0.activeLabel = label
        }
        work.async { [self] in runFlash(image: image, chosen: chosen, verify: snap.verify, expand: expand, label: label) }
    }

    private func finishEarly(_ title: String, _ detail: String) {
        deps.dissenter.end()
        discardStaging()
        mutate {
            $0.step = .result
            $0.outcome = FlashOutcome(kind: .failed, title: title, detail: detail, wroteBytes: 0, verified: false,
                                      driveMayBeDamaged: false)
        }
    }

    /// The helper must be present, current and in a safe place.
    private func preflightHelper() -> String? {
        let check = FlashHelperPreflight.check(helperPath: deps.helperPath, bundlePath: deps.bundlePath,
                                               requireApplications: deps.requireApplicationsFolder, runner: deps.runner)
        guard check == .ok, let helperPath = deps.helperPath else {
            finishEarly(LuskoFlashStrings.failureTitle,
                        (FlashHelperPreflight.message(check) ?? LuskoFlashStrings.helperMissing) + " " + LuskoFlashStrings.nothingWritten)
            return nil
        }
        return helperPath
    }

    /// Re-reads the drives from the system and requires EVERY chosen one to be the one that was confirmed: same
    /// registry id, same size, still allowed. One changed drive refuses the whole run before anything is touched.
    private func freshRows(_ chosen: [FlashDriveRow], payload: UInt64, sourceDisks: Set<String>, sourcePaths: [String],
                           cloneSource: FlashDriveRow?) -> [FlashDriveRow]? {
        let scan = FlashDriveCatalog(runner: deps.runner, identity: deps.identity)
            .scan(imageBytes: payload, sourceWholeDisks: sourceDisks, sourcePaths: sourcePaths)
        guard case .drives(let all) = scan else { return nil }
        let rows = cloneSource.map { FlashCloneRules.targetRows(all, source: $0) } ?? all
        var fresh: [FlashDriveRow] = []
        for row in chosen {
            guard let now = rows.first(where: { $0.id == row.id }),
                  now.facts.registryID == row.facts.registryID, now.facts.sizeBytes == row.facts.sizeBytes,
                  now.isSelectable else { return nil }
            fresh.append(now)
        }
        return fresh
    }

    private func runFlash(image: FlashImageSummary, chosen: [FlashDriveRow], verify: Bool, expand: Bool, label: String) {
        guard let helperPath = preflightHelper() else { return }
        lock.lock(); let disks = sourceDisks; lock.unlock()
        guard let fresh = freshRows(chosen, payload: image.bytes, sourceDisks: disks,
                                    sourcePaths: [image.path, image.stagedPath].compactMap { $0 }, cloneSource: nil) else {
            return finishEarly(LuskoFlashStrings.failureTitle,
                               LuskoToolWords.text("A drive changed or disappeared after you confirmed it. ") + LuskoFlashStrings.nothingWritten)
        }

        let args = FlashWriteArgs(
            targets: fresh.map { FlashTarget(device: $0.facts.bsdName, registryID: $0.facts.registryID, mediaBytes: $0.facts.sizeBytes) },
            size: image.bytes, sha256: image.sha256, verify: verify, protocolVersion: FlashProtocol.version,
            noEject: false, expand: expand && verify)
        let plan: FlashSourcePlan
        if let staged = image.stagedPath {
            plan = FlashSourcePlan(path: staged, kind: .raw, zipEntry: nil)
        } else {
            plan = image.plan
        }
        let job = FlashJob(plan: plan, args: args, helperPath: helperPath, driveLabel: label)
        run(job: job, rows: fresh, label: label)
    }

    private func runClone(source: FlashDriveRow, chosen: [FlashDriveRow], verify: Bool, label: String) {
        guard let helperPath = preflightHelper() else { return }
        // The source is judged again by the read policy, with the identity it reports now.
        guard case .drives(let sources) = FlashDriveCatalog(runner: deps.runner, identity: deps.identity).scanSources(),
              let freshSource = sources.first(where: { $0.id == source.id }),
              freshSource.facts.registryID == source.facts.registryID, freshSource.facts.sizeBytes == source.facts.sizeBytes,
              freshSource.isSelectable else {
            return finishEarly(LuskoFlashStrings.failureTitle,
                               LuskoToolWords.text("The drive being copied changed or disappeared after you confirmed. ") + LuskoFlashStrings.nothingWritten)
        }
        guard let fresh = freshRows(chosen, payload: freshSource.facts.sizeBytes, sourceDisks: [], sourcePaths: [], cloneSource: freshSource),
              FlashCloneRules.isValid(source: freshSource, targets: fresh) else {
            return finishEarly(LuskoFlashStrings.failureTitle,
                               LuskoToolWords.text("A drive changed or disappeared after you confirmed it. ") + LuskoFlashStrings.nothingWritten)
        }
        let args = FlashCloneArgs(
            source: FlashTarget(device: freshSource.facts.bsdName, registryID: freshSource.facts.registryID, mediaBytes: freshSource.facts.sizeBytes),
            targets: fresh.map { FlashTarget(device: $0.facts.bsdName, registryID: $0.facts.registryID, mediaBytes: $0.facts.sizeBytes) },
            verify: verify, protocolVersion: FlashProtocol.version)
        let job = FlashJob.clone(args, helperPath: helperPath, driveLabel: "\(freshSource.label) → \(label)")
        run(job: job, rows: fresh, label: label)
    }

    /// Launches the session and turns its record into the result screen.
    private func run(job: FlashJob, rows: [FlashDriveRow], label: String) {
        deps.sleep.hold(reason: "Lusko Flash is writing a drive")
        let flash = FlashSession(job: job, launcher: deps.launcher) { [self] event in
            let now = deps.now()
            mutate { $0.tracker?.apply(event, now: now) }
        }
        lock.lock(); session = flash; let cancelNow = cancelBeforeStart; lock.unlock()
        if cancelNow { flash.cancel() }

        let record = flash.run()
        deps.sleep.release()
        deps.dissenter.end()
        lock.lock(); session = nil; lock.unlock()
        discardStaging()

        guard let record else {
            return mutate {
                $0.step = .result
                $0.outcome = FlashOutcome(kind: .failed, title: LuskoFlashStrings.failureTitle, detail: LuskoFlashStrings.busy,
                                          wroteBytes: 0, verified: false, driveMayBeDamaged: false)
            }
        }
        let labels = Dictionary(rows.map { ($0.facts.bsdName, $0.label) }, uniquingKeysWith: { first, _ in first })
        var outcome = FlashOutcomes.map(record, driveLabel: label, driveLabels: labels,
                                        expectedDevices: rows.map(\.facts.bsdName))
        if outcome.needsEject {
            // The helper did not get to eject (validation was skipped): the app ejects every drive it wrote.
            let failed = rows.filter { !deps.eject($0.facts.bsdName) }
            if failed.isEmpty { outcome.needsEject = false } else {
                outcome.kind = .ejectFailed; outcome.title = LuskoFlashStrings.ejectFailedTitle
                outcome.detail = LuskoToolWords.text("The image was written. Validation was skipped and the drive did not eject: eject it in Finder before you unplug it.")
            }
        }
        if outcome.kind == .success, rows.count > 1, outcome.verified { outcome.detail = LuskoFlashStrings.successMultiDetail }
        let final = outcome
        mutate { $0.step = .result; $0.outcome = final; $0.cancelling = false }
        if deps.options().notifications {
            deps.notifier.notify(title: final.title, body: "\(label): \(final.detail)")
        }
    }

    /// `force` is the quit gate's "Quit Anyway": the tool itself refuses to be interrupted mid-resize, so the app
    /// may still send the signal; the Cancel BUTTON is the one that is disabled then.
    func cancel(force: Bool = false) {
        lock.lock()
        let running = session
        let writing = state.step == .progress
        // The filesystem resize of an expand cannot be stopped safely; Cancel is disabled while it runs.
        let allowed = force || (state.tracker?.canCancel ?? true)
        if allowed { cancelBeforeStart = true }
        lock.unlock()
        guard writing, allowed else { return }
        mutate { $0.cancelling = true }
        running?.cancel()
    }

    func skipValidation() {
        lock.lock(); let running = session; lock.unlock()
        running?.skipValidation()
    }

    /// "Flash another" and "Done": back to the start, keeping nothing of the last run.
    func reset() {
        lock.lock()
        let writing = state.step == .progress
        lock.unlock()
        guard !writing else { return }
        clearImage()
        mutate { $0.outcome = nil; $0.activeLabel = nil; $0.tracker = nil; $0.cancelling = false; $0.notice = nil }
    }

    /// Quit: nothing this flow staged or downloaded outlives the app.
    func shutdown() {
        discardStaging()
        FlashURLJob.cleanupAll()
    }

    /// The staged raw copy ("decompress first") and a downloaded URL source: both exist only for one run.
    private func discardStaging() {
        lock.lock()
        let folder = stagingDirectory; stagingDirectory = nil
        let download = downloadJob; downloadJob = nil
        lock.unlock()
        if let folder { try? FileManager.default.removeItem(at: folder) }
        download?.cleanup()
    }
}
