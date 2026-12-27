// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slices I5 and I7.7. The live owner of the Flash page: builds the coordinators with the real effects
// (Write image / Restore / Clone share `FlashCoordinator`; Back up has `BackupCoordinator`; the image tools have
// `FlashImageToolCoordinator`; Disks is a scan plus unprivileged `diskutil` actions), republishes their state to
// SwiftUI as one `FlashScreen`, polls drive lists while a list is on screen, writes the app's steps to the Flash log,
// and asks the quit question while a drive is being written or read. APP-ONLY.
//
// `sync()` is the `FeatureRuntime` witness. It starts NOTHING heavier than registering the quit
// question: no process, no assertion, no DiskArbitration session exists until the owner confirms
// a job. Idempotent, as the contract demands.

import AppKit
import SwiftUI

extension LuskoFlashFeature {
    static func sync() {
        LuskoFlashQuitPrompt.install()
    }
}

@MainActor
final class LuskoFlashLive: ObservableObject {
    static let shared = LuskoFlashLive()

    /// Bumped on every coordinator change so SwiftUI re-reads the screen.
    @Published private(set) var revision = 0
    @Published private(set) var options: FlashOptions
    @Published private(set) var unavailable: String?
    @Published private(set) var canMoveToApplications = false
    /// What the move button last had to say; it stands in for the not-in-Applications sentence.
    private var moveNote: String?
    private var movingToApplications = false
    @Published private(set) var mode: FlashPageMode = .write
    @Published private(set) var url = FlashURLDraft()
    @Published private(set) var disks = FlashDisksState()
    @Published private(set) var backupFree: UInt64?

    let coordinator: FlashCoordinator
    let backup: BackupCoordinator
    let tool: FlashImageToolCoordinator
    let log = FlashLogStore.shared
    private let store = FlashOptionsStore()
    private let runner = FlashSystemRunner()
    private let helperPath: String?
    private var poller: Timer?
    private var lastFlash = FlashFlowState()

    static let folderKey = "mixer.flash.backupFolder"

    var state: FlashFlowState { coordinator.snapshot }

    var screen: FlashScreen {
        FlashScreen(mode: mode, flash: coordinator.snapshot, backup: backup.snapshot, disks: disks, tool: tool.snapshot,
                    url: url, backupFree: backupFree)
    }

    private init() {
        options = store.options
        let runner = self.runner
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lusko-flash").path
        let helperPath: String? = FileManager.default.isExecutableFile(atPath: helper) ? helper : nil
        self.helperPath = helperPath
        let store = self.store
        let log = FlashLogStore.shared
        coordinator = FlashCoordinator(dependencies: FlashDependencies(
            runner: runner,
            identity: FlashIOKitIdentity.identity,
            launcher: FlashSystemLauncher(),
            helperPath: helperPath,
            bundlePath: Bundle.main.bundleURL.path,
            options: { store.options },
            sleep: FlashSleepAssertion(),
            dissenter: FlashMountDissenter(),
            notifier: FlashNotifier(),
            wholeDisksHosting: { FlashIOKitIdentity.wholeDisksHosting($0, runner: runner) },
            eject: { disk in
                guard FlashProtocol.isWholeDiskName(disk) else { return false }
                return runner.run(["/usr/sbin/diskutil", "eject", "/dev/" + disk]) != nil
            },
            // "Grow the partition" is offered only when the filesystem tools the root tool execs are in the bundle.
            expandCapable: { FlashExpandCapability.helpersPresent(nextTo: helperPath) },
            // URL source: every redirect and status goes to the Flash log (redacted there; the password is registered
            // as a secret by the download itself).
            urlOptions: { var o = FlashURLOptions(); o.log = log; return o }))

        let e2fs = Self.e2fsHelpers(nextTo: helperPath)
        let savedFolder = UserDefaults.standard.string(forKey: Self.folderKey)
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
        backup = BackupCoordinator(dependencies: BackupFlowDependencies(
            scanSources: { FlashDriveCatalog(runner: runner, identity: FlashIOKitIdentity.identity).scanSources() },
            makeRunner: {
                BackupPipeline(launcher: BackupReadSystemLauncher(), e2fs: e2fs, runner: runner,
                               sleep: FlashSleepAssertion(), dissent: FlashMountDissenter())
            },
            helperPath: helperPath,
            preflight: .system,
            shrinkAvailable: e2fs != nil,
            options: { store.options },
            notifier: FlashNotifier(),
            defaultFolder: savedFolder ?? downloads,
            luskoVersion: version,
            log: { log.append($0) }))
        tool = FlashImageToolCoordinator(available: e2fs != nil,
                                         makeRunner: { e2fs.map { FlashImageToolSessionRunner(helpers: $0) } },
                                         options: { store.options })
        tool.log = { log.append($0) }

        coordinator.onChange = { [weak self] in DispatchQueue.main.async { self?.changed() } }
        backup.onChange = { [weak self] in DispatchQueue.main.async { self?.changed() } }
        tool.onChange = { [weak self] in DispatchQueue.main.async { self?.changed() } }
    }

    /// The pinned e2fsprogs helpers beside the root tool (`Contents/Helpers/e2fs/`), or nil when this build has none.
    static func e2fsHelpers(nextTo helperPath: String?) -> LuskoFlashE2fsHelpers? {
        guard FlashExpandCapability.helpersPresent(nextTo: helperPath), let helperPath else { return nil }
        let dir = ((helperPath as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
        return LuskoFlashE2fsHelpers(e2fsck: URL(fileURLWithPath: dir + "/e2fs/e2fsck"),
                                     resize2fs: URL(fileURLWithPath: dir + "/e2fs/resize2fs"))
    }

    private func changed() {
        let now = coordinator.snapshot
        for line in FlashLogEvents.lines(from: lastFlash, to: now) { log.append(line) }
        lastFlash = now
        revision &+= 1
        updatePolling()
    }

    // MARK: polling

    /// While a drive list is showing, look for a plugged or unplugged drive every 3 seconds.
    private func updatePolling() {
        let flash = state
        let b = backup.snapshot
        let wanted: Bool
        switch mode {
        case .write, .restore: wanted = flash.step == .drive || (flash.kind == .clone && flash.step == .image)
        case .backup: wanted = b.step == .drive
        case .disks: wanted = !screen.locked
        }
        if wanted, poller == nil {
            poller = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        } else if !wanted, let timer = poller {
            timer.invalidate()
            poller = nil
        }
    }

    private func poll() {
        switch mode {
        case .write, .restore:
            guard !state.scanning else { return }
            if state.step == .drive { coordinator.refreshDrives() }
            else if state.kind == .clone, state.step == .image { coordinator.refreshSources() }
        case .backup:
            let b = backup.snapshot
            if b.step == .drive, !b.scanning { backup.refresh() }
        case .disks:
            if !disks.scanning, disks.working == nil { refreshDisks() }
        }
    }

    // MARK: page

    func setMode(_ new: FlashPageMode) {
        guard new != mode, !screen.locked else { return }
        if FlashModeSwitch.effect(to: new, flash: state) == .resetFlow { coordinator.clearImage(); url = FlashURLDraft() }
        mode = new
        switch new {
        case .backup: if backup.snapshot.step == .drive { backup.refresh() }
        case .disks: refreshDisks()
        case .write, .restore: break
        }
        changed()
    }

    /// The page opened: show the screen that owns a flow already underway.
    func pageAppeared() {
        recheckHelper()
        mode = FlashModeSwitch.mode(for: state, current: mode)
        if state.step == .drive { coordinator.refreshDrives() }
        if mode == .backup, backup.snapshot.step == .drive { backup.refresh() }
        if mode == .disks { refreshDisks() }
        updatePolling()
    }

    func setOptions(_ new: FlashOptions) {
        if new.notifications, !options.notifications { FlashNotifier.requestAuthorization() }
        store.options = new
        options = new
    }

    /// Checks the helper (present, current, in /Applications) off the main thread and publishes the
    /// sentence the page shows instead of the flow, or nil when Flash can run.
    func recheckHelper() {
        let helperPath = self.helperPath, bundle = Bundle.main.bundleURL.path, runner = self.runner
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let check = FlashHelperPreflight.check(
                helperPath: helperPath, bundlePath: bundle, requireApplications: true, runner: runner)
            DispatchQueue.main.async {
                guard let self else { return }
                let outside = check == .notInApplications
                self.canMoveToApplications = outside
                self.unavailable = (outside ? self.moveNote : nil) ?? FlashHelperPreflight.message(check)
            }
        }
    }

    /// Copies Lusko to /Applications and reopens it from there. This copy stays where it is, and one
    /// already in Applications is never replaced.
    func moveToApplications() {
        guard !movingToApplications else { return }
        movingToApplications = true
        moveNote = LuskoFlashStrings.copyingToApplications
        unavailable = moveNote
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = DiskImageInstallerService.copyRunningAppToApplications()
            DispatchQueue.main.async {
                guard let self else { return }
                self.movingToApplications = false
                switch outcome {
                case .installed(let url):
                    // The new copy opens Flash again: the person asked for Flash, not an empty desktop.
                    FeatureRuntime.shared.relaunchApp(at: url.path, arguments: LuskoAppLaunch.arguments(opening: "flash"))
                    return
                case .alreadyThere(let url):
                    self.moveNote = LuskoFlashStrings.alreadyInApplications
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failed:
                    self.moveNote = LuskoFlashStrings.copyToApplicationsFailed
                }
                self.unavailable = self.moveNote
            }
        }
    }

    // MARK: disks

    private var busyDisks: Set<String> {
        var busy = Set<String>()
        let flash = state
        if flash.step == .progress || flash.step == .confirm {
            busy.formUnion(flash.selectedDrives)
            if let source = flash.cloneSource { busy.insert(source.facts.bsdName) }
        }
        let b = backup.snapshot
        if b.isRunning || b.step == .confirm, let source = b.source { busy.insert(source.facts.bsdName) }
        return busy
    }

    func refreshDisks() {
        disks.scanning = true
        let runner = self.runner, busy = busyDisks
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = FlashDisksCatalog(runner: runner, identity: FlashIOKitIdentity.identity).scan(busy: busy)
            DispatchQueue.main.async {
                guard let self else { return }
                self.disks.cards = found.cards; self.disks.message = found.message; self.disks.scanning = false
            }
        }
    }

    func performDisk(_ action: FlashDiskAction, _ id: String) {
        guard disks.working == nil, let card = disks.cards.first(where: { $0.id == id }),
              let argv = FlashDisksPanel.command(action, card: card) else { return }
        disks.working = id
        let runner = self.runner
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = runner.run(argv) != nil
            let line = FlashDisksPanel.resultLine(action, card: card, ok: ok)
            FlashLogStore.shared.append("Disks: \(argv.joined(separator: " ")): \(ok ? "ok" : "failed")")
            DispatchQueue.main.async {
                guard let self else { return }
                self.disks.working = nil; self.disks.lastResult = line
                self.refreshDisks()
            }
        }
    }

    // MARK: actions

    func actions() -> LuskoFlashActions {
        var a = LuskoFlashActions(
            chooseImage: { [weak self] in self?.pickImage() },
            drop: { [weak self] url in self?.open(path: url.path) },
            changeImage: { [weak self] in self?.coordinator.changeImage() },
            refresh: { [weak self] in
                guard let self else { return }
                if self.state.kind == .clone, self.state.step == .image { self.coordinator.refreshSources() } else { self.coordinator.refreshDrives() }
            },
            select: { [weak self] id in self?.coordinator.select(drive: id) },
            toggle: { [weak self] id in self?.coordinator.toggle(drive: id) },
            setVerify: { [weak self] on in self?.coordinator.setVerify(on) },
            setExpand: { [weak self] on in self?.coordinator.setExpand(on) },
            next: { [weak self] in self?.coordinator.proceedToConfirm() },
            back: { [weak self] in self?.coordinator.backFromConfirm() },
            setTyped: { [weak self] text in self?.coordinator.setTyped(text) },
            start: { [weak self] in self?.coordinator.start() },
            cancel: { [weak self] in self?.coordinator.cancel() },
            skipValidation: { [weak self] in self?.coordinator.skipValidation() },
            reset: { [weak self] in self?.coordinator.reset() },
            setOptions: { [weak self] in self?.setOptions($0) })
        a.setMode = { [weak self] in self?.setMode($0) }
        a.showLog = { LuskoFlashLogWindow.show() }
        a.openURL = { [weak self] in self?.url.open = true }
        a.closeURL = { [weak self] in self?.url = FlashURLDraft(); self?.coordinator.clearImage() }
        a.setURL = { [weak self] in self?.url = $0 }
        a.download = { [weak self] in
            guard let self, self.url.canDownload else { return }
            let draft = self.url
            self.coordinator.chooseURL(draft.trimmedAddress, username: draft.usernameOrNil, password: draft.passwordOrNil)
            self.url.password = ""   // the download holds it for this run only
        }
        a.beginClone = { [weak self] in self?.url = FlashURLDraft(); self?.coordinator.beginClone() }
        a.chooseCloneSource = { [weak self] id in self?.coordinator.chooseCloneSource(drive: id) }
        a.backup = backupActions()
        a.disks = diskActions()
        if canMoveToApplications { a.moveToApplications = { [weak self] in self?.moveToApplications() } }
        return a
    }

    private func backupActions() -> LuskoFlashBackupActions {
        LuskoFlashBackupActions(
            refresh: { [weak self] in self?.backup.refresh() },
            select: { [weak self] id in self?.backup.select(drive: id) },
            next: { [weak self] in self?.backup.continueToSaveAs(); self?.updateFree() },
            backToDrive: { [weak self] in self?.backup.backToDrive() },
            chooseFolder: { [weak self] in self?.pickFolder() },
            setName: { [weak self] in self?.backup.setName($0) },
            setFormat: { [weak self] in self?.backup.setFormat($0) },
            setShrink: { [weak self] in self?.backup.setShrink($0) },
            setAfterwards: { [weak self] in self?.backup.setAfterwards($0) },
            confirm: { [weak self] in self?.backup.confirm() },
            backFromConfirm: { [weak self] in self?.backup.backFromConfirm() },
            start: { [weak self] in self?.backup.start() },
            cancel: { [weak self] in self?.backup.cancel() },
            perform: { [weak self] action in self?.perform(action) })
    }

    private func diskActions() -> LuskoFlashDisksActions {
        LuskoFlashDisksActions(
            refresh: { [weak self] in self?.refreshDisks() },
            perform: { [weak self] action, id in self?.performDisk(action, id) },
            openTool: { [weak self] kind in self?.tool.open(kind) },
            closeTool: { [weak self] in self?.tool.close() },
            chooseInput: { [weak self] in self?.pickToolInput() },
            chooseOutput: { [weak self] in self?.pickToolOutput() },
            setTarget: { [weak self] in self?.tool.setTarget($0) },
            startTool: { [weak self] in self?.tool.start() },
            cancelTool: { [weak self] in self?.tool.cancel() },
            toolAgain: { [weak self] in self?.tool.again() },
            reveal: { Self.reveal($0) })
    }

    private func perform(_ action: BackupResultAction) {
        switch action {
        case .showInFinder(let path): Self.reveal(path)
        case .restoreThis(let path):
            backup.reset()
            coordinator.clearImage()
            mode = .restore
            coordinator.chooseBackup(path: path)
        case .forceUnmountRetry: backup.retryForcingUnmount()
        case .withoutShrinkRetry: backup.retryWithoutShrink()
        case .backUpAnother, .startOver: backup.reset()
        }
        changed()
    }

    private func updateFree() {
        let folder = backup.snapshot.folder
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let free = folder.flatMap { BackupPreflightEnvironment.system.freeSpace($0) }
            DispatchQueue.main.async { self?.backupFree = free }
        }
    }

    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// A dropped or chosen file: a backup on the Restore page, an image everywhere else.
    private func open(path: String) {
        if mode == .restore { coordinator.chooseBackup(path: path) } else { coordinator.chooseImage(path: path) }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = mode == .restore ? LuskoFlashStrings.backupFormats : LuskoFlashStrings.supportedFormats
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { open(path: url.path) }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = LuskoToolWords.text("Choose")
        panel.message = LuskoToolWords.text("Choose the folder the backup is saved in. It must be on a different drive from the one being backed up.")
        if let folder = backup.snapshot.folder { panel.directoryURL = URL(fileURLWithPath: folder) }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            UserDefaults.standard.set(url.path, forKey: Self.folderKey)
            backup.setFolder(url.path)
            updateFree()
        }
    }

    private func pickToolInput() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = LuskoToolWords.text("Choose an uncompressed disk image (.img, .raw, .dd, .bin or .dump).")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { tool.chooseInput(path: url.path) } else if tool.snapshot.inputPath == nil { tool.close() }
    }

    private func pickToolOutput() {
        guard let current = tool.snapshot.outputPath else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (current as NSString).lastPathComponent
        panel.directoryURL = URL(fileURLWithPath: (current as NSString).deletingLastPathComponent)
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { tool.setOutput(path: url.path) }
    }
}

// MARK: - Log window

/// "Log": a normal window (not a sheet), so it can stay open beside the page while a job runs.
@MainActor
final class LuskoFlashLogWindow {
    private static var window: NSWindow?

    static func show() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let host = NSHostingView(rootView: LuskoFlashLogPanel())
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = LuskoToolWords.text("Flash Log")
        w.contentView = host
        w.isReleasedWhenClosed = false
        w.center()
        w.setFrameAutosaveName("MixerFlashLog")
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Re-reads the store when its generation moves (twice a second while the window is open).
@MainActor
final class LuskoFlashLogModel: ObservableObject {
    @Published private(set) var lines: [String] = []
    private var generation = -1
    private var timer: Timer?

    func start() {
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    func reload() {
        let store = FlashLogStore.shared
        guard store.generation != generation else { return }
        generation = store.generation
        lines = store.lines
    }
}

struct LuskoFlashLogPanel: View {
    @StateObject private var model = LuskoFlashLogModel()

    var body: some View {
        LuskoFlashLogView(lines: model.lines, actions: LuskoFlashLogActions(
            copy: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(FlashLogStore.shared.text, forType: .string)
            },
            save: {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "Lusko Flash log.txt"
                if panel.runModal() == .OK, let url = panel.url { try? FlashLogStore.shared.save(to: url) }
            },
            clear: { FlashLogStore.shared.clear(); model.reload() }))
            .onAppear { model.start() }
            .onDisappear { model.stop() }
    }
}

// MARK: - Quit

/// "Quitting now leaves the drive partially written." Keep Flashing cancels the quit; Quit Anyway
/// stops the helper first (SIGTERM through sudo, so the write ends at a chunk boundary and syncs).
/// A running backup gets its own sentence: the drive is unchanged, the partial image is deleted.
enum LuskoFlashQuitPrompt {
    nonisolated(unsafe) private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        LuskoCloudQuitHook.others.append { MainActor.assumeIsolated { shouldCancelQuit() } }
        // A downloaded URL source and a staged raw copy are deleted when the app really quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { LuskoFlashLive.shared.coordinator.shutdown() }
        }
    }

    @MainActor
    static func shouldCancelQuit() -> Bool {
        guard AppFeature.flash.isAvailable else { return false }
        let live = LuskoFlashLive.shared
        let coordinator = live.coordinator
        let backingUp = live.backup.snapshot.isRunning
        let message: String
        if case .confirm(let text) = FlashQuitGate.decide(isWriting: coordinator.isWriting) {
            message = text
        } else if backingUp {
            message = LuskoToolWords.text("Quitting stops the backup. The drive is unchanged.")
        } else {
            return false
        }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = backingUp && !coordinator.isWriting ? LuskoToolWords.text("A drive is being backed up") : LuskoFlashStrings.quitTitle
        alert.informativeText = message
        alert.addButton(withTitle: backingUp && !coordinator.isWriting ? LuskoToolWords.text("Keep Backing Up") : LuskoFlashStrings.quitKeep)
        alert.addButton(withTitle: LuskoFlashStrings.quitAnyway)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { return true }
        coordinator.cancel(force: true)
        live.backup.cancel()
        return false
    }
}
