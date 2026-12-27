// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances
// (the CLAIMS in `LuskoCloudMountFeature.descriptor` made good) and the live wiring
// between the presentational views and the H2/H3/H4 services
// (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §18). APP-ONLY.
//
// Same split as `CameraMic/Surface/`: build.sh's test glob (`Features/*/*.swift`) does
// not descend into `Surface/`, and these conformances need `Lusko/Bridge`, which the
// test binary does not link. So the claims are checked where they can be:
// `--config-validate` in the real app. Delete either conformance and `--config-validate`
// exits 1 naming "cloudMount".
//
// THREADING. Every call that can block (the rcd start, rc calls, the setup session,
// opening a mount point in Finder) runs on `work`, never on the main thread: a stat of
// a dead NFS mount can block its caller (§7.2, E1).

import AppKit
import SwiftUI

extension LuskoCloudMountFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoCloudMountSettingsPage())
    }
}

extension LuskoCloudMountFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoCloudMountPanelSection())
    }
}

// MARK: - Live containers

struct LuskoCloudMountSettingsPage: View {
    @ObservedObject private var live = LuskoCloudMountLive.shared
    @ObservedObject private var service = LuskoCloudMountService.shared
    @State private var sheet: LuskoCloudSetupSheetModel?

    var body: some View {
        let _ = (live.revision, service.snapshots.count)
        LuskoCloudMountPageView(page: live.page(), actions: live.actions(
            addAccount: { sheet = LuskoCloudSetupSheetModel(driver: live) },
            signInAgain: { id in
                if let account = live.config.account(id: id) {
                    sheet = LuskoCloudSetupSheetModel(driver: live, reconnect: account)
                }
            }))
            .sheet(item: $sheet) { model in
                LuskoCloudSetupSheet(model: model, onClose: { sheet = nil; live.touch() })
            }
            .alert(live.notice ?? "", isPresented: Binding(get: { live.notice != nil },
                                                           set: { if !$0 { live.notice = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .onAppear { live.refreshAvailability() }
    }
}

struct LuskoCloudMountPanelSection: View {
    @ObservedObject private var live = LuskoCloudMountLive.shared
    @ObservedObject private var service = LuskoCloudMountService.shared

    var body: some View {
        let _ = (live.revision, service.snapshots.count)
        LuskoCloudMountPanelView(page: live.page(), actions: live.actions(
            addAccount: Self.openSettingsPage,
            signInAgain: { _ in Self.openSettingsPage() }))
            .onAppear { live.refreshAvailability() }
    }

    @MainActor
    static func openSettingsPage() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.mixer(LuskoCloudMountFeature.descriptor.id)),
                                      targetFeature: .cloudMount, sidebarFeature: nil)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}

// MARK: - Live model

@MainActor
final class LuskoCloudMountLive: ObservableObject, LuskoCloudSetupDriving {
    static let shared = LuskoCloudMountLive()

    @Published private(set) var availability: LuskoCloudAvailability = .ready
    @Published private(set) var revision = 0
    /// One sentence after an action that could not be done (remove, restart).
    @Published var notice: String?

    private let service = LuskoCloudMountService.shared
    private let work = DispatchQueue(label: "cloud.noet.lusko.cloud.surface", qos: .userInitiated)
    private var session: LuskoCloudSetupSession?
    private var pollTimer: Timer?

    private init() {}

    func touch() { revision += 1 }

    var paths: LuskoCloudPaths? {
        LuskoCloudPaths.make(variant: LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier),
                             home: NSHomeDirectory())
    }

    var config: LuskoCloudMountConfig { LuskoCloudMountConfig(document: LuskoConfigStore.shared.document) }

    private var mountRootDisplay: String {
        config.mountRoot ?? (paths?.variant ?? .release).defaultMountRoot
    }

    func facts() -> LuskoCloudSurfaceFacts {
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = config.accounts
        facts.snapshots = service.snapshots
        facts.availability = availability
        facts.networkOffline = service.networkOffline
        facts.mountRootDisplay = mountRootDisplay
        return facts
    }

    func page() -> LuskoCloudPage { LuskoCloudSurface.page(facts()) }

    /// Reads the helper and the supervisor's state. The helper check is a file check;
    /// the supervisor state is read off the main thread (its queue may be starting).
    func refreshAvailability() {
        let helper = LuskoRcloneHelperLocation.locate(
            bundlePath: Bundle.main.bundlePath,
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        if case .missing = helper {
            availability = .helperMissing
            return
        }
        guard let supervisor = service.supervisor() else { return }
        work.async {
            let state = supervisor.state
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch state {
                    case .parked: self.availability = .parked
                    case .unavailable(.unencryptedConfig): self.availability = .unencryptedConfig
                    case .unavailable(.helperMissing): self.availability = .helperMissing
                    default: self.availability = .ready
                    }
                }
            }
        }
    }

    // MARK: Actions

    func actions(addAccount: @escaping () -> Void,
                 signInAgain: @escaping (String) -> Void) -> LuskoCloudPageActions {
        var actions = LuskoCloudPageActions()
        actions.setMounted = { [weak self] id, on in self?.setMounted(id, on) }
        actions.perform = { [weak self] id, action in self?.perform(id, action, signInAgain: signInAgain) }
        actions.showInFinder = { [weak self] id in self?.showInFinder(id) }
        actions.updateOptions = { [weak self] id, options in self?.updateOptions(id, options) }
        actions.signInAgain = signInAgain
        actions.remove = { [weak self] id in self?.remove(id) }
        actions.addAccount = addAccount
        actions.openSettings = LuskoCloudMountPanelSection.openSettingsPage
        return actions
    }

    private func setMounted(_ id: String, _ on: Bool) {
        let done: (LuskoMountOutcome) -> Void = { [weak self] outcome in
            if case .failed(.helperUnavailable) = outcome { self?.refreshAvailability() }
            if case .failed(.helperParked) = outcome { self?.refreshAvailability() }
            self?.touch()
        }
        if on { service.mount(accountID: id, completion: done) }
        else { service.unmount(accountID: id, completion: done) }
    }

    private func perform(_ id: String?, _ action: LuskoCloudAction, signInAgain: (String) -> Void) {
        switch action {
        case .signInAgain:
            if let id { signInAgain(id) }
        case .retryUpload:
            if let id { service.retryUploads(accountID: id) }
        case .unmountAnyway:
            if let id { service.unmount(accountID: id, force: true) { [weak self] _ in self?.touch() } }
        case .restart:
            guard let supervisor = service.supervisor() else { return }
            work.async {
                let result = supervisor.restart()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if case .failure = result { self.notice = LuskoCloudSurfaceStrings.parkedDetail }
                        self.refreshAvailability()
                    }
                }
            }
        case .openProvider(let url):
            NSWorkspace.shared.open(url)
        case .showConfigInFinder:
            if let paths { NSWorkspace.shared.selectFile(paths.configFile, inFileViewerRootedAtPath: "") }
        }
    }

    private func mountPoint(_ id: String) -> String? {
        guard let paths, let account = config.account(id: id),
              let root = LuskoCloudPaths.mountRoot(configured: config.mountRoot, variant: paths.variant,
                                                   home: paths.home) else { return nil }
        return LuskoCloudPaths.mountPoint(root: root, mountName: account.mountName)
    }

    /// Off the main thread: Finder opening a mount point stats it, and a dead NFS
    /// server can block that.
    private func showInFinder(_ id: String) {
        guard let path = mountPoint(id) else { return }
        work.async { NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) }
    }

    private func updateOptions(_ id: String, _ options: LuskoCloudAccountOptions) {
        LuskoConfigStore.shared.mutate { document in
            var config = LuskoCloudMountConfig(document: document)
            config.update(id: id) { $0 = options }
            config.store(into: &document)
        }
        touch()
    }

    /// Removes the account's rclone remote (its sign-in), then the config.json entry.
    /// The surface already refuses while mounted or while files still upload.
    private func remove(_ id: String) {
        guard let account = config.account(id: id),
              let row = page().rows.first(where: { $0.id == id }), row.canRemove else { return }
        let supervisor = service.supervisor()
        work.async {
            var removed = false
            if let supervisor {
                switch supervisor.ensureRunning() {
                case .success(let rc):
                    removed = (try? rc.send(LuskoCloudSetupRC.delete(name: account.remote))) != nil
                case .failure(.unavailable(.helperMissing)):
                    // No helper, so no rclone process can hold this sign-in. The encrypted
                    // config keeps the remote until a build with the helper removes it.
                    removed = true
                case .failure:
                    removed = false
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard removed else {
                        self.notice = "Lusko could not remove the sign-in for \(account.label). Nothing was changed."
                        return
                    }
                    LuskoConfigStore.shared.mutate { document in
                        var config = LuskoCloudMountConfig(document: document)
                        config.remove(id: id)
                        config.store(into: &document)
                    }
                    LuskoConfigStore.shared.save()
                    self.touch()
                }
            }
        }
    }

    // MARK: LuskoCloudSetupDriving

    var existingAccountCount: Int { config.accounts.count }

    func location(for account: LuskoCloudAccount) -> String {
        mountRootDisplay + "/" + account.mountName
    }

    func run(_ input: LuskoCloudSetupInput, reconnecting accountID: String?,
             phase: @escaping (LuskoCloudSetupPhase) -> Void,
             finished: @escaping (LuskoCloudAccount?) -> Void) {
        // MEGA needs the helper to mount, not to sign in; a missing helper is reported at mount time.
        guard let supervisor = service.supervisor() else {
            phase(.failed(.helperUnavailable))
            return
        }
        let account = accountID.flatMap { config.account(id: $0) }
        // MEGA signs in through the SDK, shared with Capture+ (WP-H/MEGA M3).
        let megaConnector = LuskoMegaBlockingConnector(
            connector: LuskoMegaSetupConnector(owner: LuskoMegaService.shared.owner))
        work.async {
            let transport: LuskoRcTransport
            switch supervisor.ensureRunning() {
            case .success(let rc): transport = rc
            case .failure:
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        phase(.failed(.helperUnavailable))
                        self.refreshAvailability()
                    }
                }
                return
            }
            let session = LuskoCloudSetupLive.makeSession(rc: transport, store: LuskoCloudConfigSetupStore(),
                                                          mega: megaConnector)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.watch(session, phase: phase) } }

            var result: LuskoCloudSetupPhase
            if let account {
                result = session.reconnect(account, fields: input.fields, userClient: input.userClient)
            } else {
                result = session.start(input)
            }
            if result == .waitingForSignIn {
                DispatchQueue.main.async { MainActor.assumeIsolated { phase(.waitingForSignIn) } }
                result = session.awaitSignIn()
            }
            let committed = session.account
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.stopWatching()
                    finished(committed)
                    phase(result)
                    if result == .done, committed?.type == .mega { self.service.recheckSignIn() }
                    self.touch()
                }
            }
        }
    }

    /// Shows the session's in-flight phases (starting, checking) while it runs.
    private func watch(_ session: LuskoCloudSetupSession, phase: @escaping (LuskoCloudSetupPhase) -> Void) {
        self.session = session
        pollTimer?.invalidate()
        var last: LuskoCloudSetupPhase?
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            let now = session.phase
            guard now != last, !now.isTerminal, now != .idle else { return }
            last = now
            phase(now)
        }
    }

    private func stopWatching() {
        pollTimer?.invalidate()
        pollTimer = nil
        session = nil
    }

    func cancel() {
        session?.cancel()
    }

    func mount(accountID: String) {
        setMounted(accountID, true)
    }

    /// The MEGA account Capture+ is already signed in to, if any: adding the mount is then one click.
    func megaSignedInEmail() -> String? {
        LuskoMegaService.shared.accountsWithSession.sorted().first
    }

    func chooseKeyFile() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/.ssh", isDirectory: true)
        guard panel.runModal() == .OK, let path = panel.url?.path else { return nil }
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// Where a finished setup commits its account: config.json, on the main thread.
final class LuskoCloudConfigSetupStore: LuskoCloudSetupStore {
    var existingAccounts: [LuskoCloudAccount] {
        onMain { LuskoCloudMountConfig(document: LuskoConfigStore.shared.document).accounts }
    }

    func commit(_ account: LuskoCloudAccount) throws -> LuskoCloudAccount {
        try onMain {
            var stored: LuskoCloudAccount?
            var failure: Error?
            LuskoConfigStore.shared.mutate { document in
                var config = LuskoCloudMountConfig(document: document)
                do { stored = try config.add(account) } catch { failure = error }
                config.store(into: &document)
            }
            if let failure { throw failure }
            LuskoConfigStore.shared.save()
            return stored ?? account
        }
    }

    private func onMain<T>(_ body: () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try body() }
        return try DispatchQueue.main.sync(execute: body)
    }
}

// MARK: - Quit

/// The `applicationShouldTerminate` question (§6.5, U3): files still on their way to a
/// provider. Wait cancels the quit; Quit Anyway lets it go on, and the files upload
/// the next time Lusko runs.
enum LuskoCloudQuitPrompt {
    /// Installed into the Foundation-only hook the AppDelegate line calls.
    static func install() {
        LuskoCloudQuitHook.ask = { MainActor.assumeIsolated { shouldCancelQuit() } }
    }

    /// True when the owner pressed Wait.
    @MainActor
    static func shouldCancelQuit() -> Bool {
        guard AppFeature.cloudMount.isAvailable else { return false }
        let pending = LuskoCloudQuitGate.pending(in: Array(LuskoCloudMountService.shared.snapshots.values))
        guard case .confirm(let count) = LuskoCloudQuitGate.decide(
            LuskoCloudDirtyCounts(uploadsQueued: pending, uploadsInProgress: 0)) else { return false }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "A file is still uploading" : "Files are still uploading"
        alert.informativeText = LuskoCloudQuitGate.message(pending: count)
        alert.addButton(withTitle: "Wait")
        alert.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
