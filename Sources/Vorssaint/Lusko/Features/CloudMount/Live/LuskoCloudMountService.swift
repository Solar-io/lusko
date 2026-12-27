// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slices H2 and H3. The single owner of Cloud Mount's runtime: it builds the
// supervisor and the mount engine for THIS build's paths and is `LuskoCloudMountFeature`'s
// `sync()` witness, so `LuskoRegistry.bindings` reaches it with no upstream edit (the same
// arrangement as `LuskoCapturePlusService`). APP-ONLY.
//
// docs/lusko/WPH-CLOUD-MOUNT.md §6.2: NO network socket and NO process while idle. So `sync()`:
//   * installed   : starts NOTHING by itself. It looks for a leftover rcd of ours to adopt
//                   (a file read), recovers recorded mounts (only if `state.json` has any),
//                   and mounts the accounts marked mount-at-launch, once per run (only
//                   if there are any). An idle Lusko with no mounted account never has an rcd;
//   * uninstalled : unmounts what is mounted, then stops the rcd. With no state file and no
//                   running supervisor it does nothing at all.
//
// THE API FOR THE UI (H5). `snapshots` is `@Published`; `mount`, `unmount` and `chip` are
// the calls. They are asynchronous and they return on the main queue. Every mount, unmount
// and mount-table call runs on the engine's own queue, never on the main thread.
//
// QUIT. On `NSApplication.willTerminateNotification` the service unmounts every account
// (bounded by `LuskoMountDeadlines.quitBudget`, off the main thread, the main thread only
// waits) and then stops the rcd. Files that have not uploaded stay recorded and upload on
// the next launch. A mount that cannot be cleared in time leaves the rcd running: the stop
// is REFUSED while a recorded mount is in the mount table (E1/E3), and the next launch
// recovers it.
//
// SLEEP. Nothing is unmounted (§6.4.6). Wake re-checks the mounts and the sign-ins.

import AppKit
import Network

extension LuskoCloudMountFeature {
    static func sync() {
        // H5: the quit question (uploads still in progress) is wired on the first sync.
        LuskoCloudQuitPrompt.install()
        MainActor.assumeIsolated { LuskoCloudMountService.shared.sync() }
    }
}

@MainActor
final class LuskoCloudMountService: ObservableObject {
    static let shared = LuskoCloudMountService()

    /// One snapshot per account that has ever been mounted or failed this run.
    @Published private(set) var snapshots: [String: LuskoMountSnapshot] = [:]
    @Published private(set) var networkOffline = false

    private var built: LuskoRcloneSupervisor?
    private var builtEngine: LuskoMountEngine?
    private var observingSystem = false
    private var launchHandled = false
    private var pathMonitor: NWPathMonitor?
    private let work = DispatchQueue(label: "cloud.noet.lusko.cloud.service", qos: .utility)

    private init() {}

    var isInstalled: Bool { AppFeature.cloudMount.isAvailable }

    /// The paths of this build. nil only if the socket path would not fit (§5).
    private var paths: LuskoCloudPaths? {
        LuskoCloudPaths.make(
            variant: LuskoCloudVariant.forBundleIdentifier(Bundle.main.bundleIdentifier),
            home: NSHomeDirectory())
    }

    private var config: LuskoCloudMountConfig {
        LuskoCloudMountConfig(document: LuskoConfigStore.shared.document)
    }

    /// The supervisor, created on first need. Creating it touches nothing.
    func supervisor() -> LuskoRcloneSupervisor? {
        if let built { return built }
        guard let paths else { return nil }
        let helper = LuskoRcloneHelperLocation.locate(
            bundlePath: Bundle.main.bundlePath,
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
        let made = LuskoRcloneSupervisor(
            paths: paths, helper: helper,
            keychain: LuskoCloudKeychain(service: paths.keychainService),
            randomBytes: LuskoCloudRandom.bytes)
        built = made
        return made
    }

    /// The mount engine, created on first need. Creating it starts nothing: the rcd is
    /// started by the first `mount`, by recovery that has something to serve, or by a
    /// drain of files that did not upload.
    func engine() -> LuskoMountEngine? {
        if let builtEngine { return builtEngine }
        guard let paths, let supervisor = supervisor() else { return nil }
        // WP-H/MEGA M3: the MEGA side of a MEGA mount. Nothing starts until a MEGA account is mounted.
        let megaOwner = LuskoMegaService.shared.owner
        let megaHost = LuskoMegaMountHost(owner: megaOwner, serverProvider: {
            #if LUSKO_MEGA_SDK
            return (megaOwner.liveClient() as? LuskoMegaSDKClient)?.webDavServer
            #else
            return nil
            #endif
        })
        var options = LuskoMountEngine.Options()
        options.log = { LuskoAppLog.shared.addOnce("cloud", $0) }
        let engine = LuskoMountEngine(
            paths: paths,
            store: LuskoCloudStateStore(path: paths.stateFile),
            runner: LuskoProcessRunner(),
            environment: LuskoMountLiveEnvironment(),
            transport: { startIfNeeded in
                if startIfNeeded {
                    switch supervisor.ensureRunning() {
                    case .success(let transport): return .success(transport)
                    case .failure(.parked):       return .failure(.helperParked)
                    case .failure(.unavailable):  return .failure(.helperUnavailable)
                    }
                }
                if let transport = supervisor.currentTransport() { return .success(transport) }
                return .failure(.helperUnavailable)
            }, mega: megaHost, options: options)
        engine.onChange = { [weak self] snapshot in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.publish(snapshot) } }
        }
        builtEngine = engine
        return engine
    }

    // MARK: API for the UI (H5)

    /// The chip an account shows: the H1 reducer over the engine's facts.
    func chip(for accountID: String) -> LuskoCloudChip {
        let parked = built?.state == .parked
        return (snapshots[accountID] ?? LuskoMountSnapshot(accountID: accountID))
            .chip(helperParked: parked, offline: networkOffline)
    }

    /// "Retry" on an account whose uploads keep failing.
    func retryUploads(accountID: String) {
        guard let engine = engine() else { return }
        work.async { engine.retryUploads(accountID: accountID) }
    }

    /// Mounts an account from `config.json`. `completion` runs on the main queue.
    func mount(accountID: String, completion: ((LuskoMountOutcome) -> Void)? = nil) {
        guard let account = config.account(id: accountID), let request = request(for: account),
              let engine = engine() else {
            completion?(.failed(.helperUnavailable))
            return
        }
        if account.type == .mega, let email = account.megaAccount { claimMega(accountID: account.id, email: email) }
        observeSystemOnce()
        startNetworkMonitor()
        work.async {
            let result = engine.mount(request)
            DispatchQueue.main.async { completion?(result) }
        }
    }

    /// `force` is `umount -f`: only after a `busy` answer and the user's say-so.
    func unmount(accountID: String, force: Bool = false,
                 completion: ((LuskoMountOutcome) -> Void)? = nil) {
        guard let engine = engine() else { completion?(.failed(.helperUnavailable)); return }
        work.async {
            let result = engine.unmount(accountID: accountID, force: force)
            DispatchQueue.main.async { completion?(result) }
        }
    }

    private func request(for account: LuskoCloudAccount) -> LuskoMountRequest? {
        guard let paths,
              let root = LuskoCloudPaths.mountRoot(configured: config.mountRoot, variant: paths.variant,
                                                   home: paths.home) else { return nil }
        // A MEGA mount needs its account; a `mega` entry without one is not mountable.
        if account.type == .mega && account.megaAccount == nil { return nil }
        var request = LuskoMountRequest(
            accountID: account.id,
            mountPoint: LuskoCloudPaths.mountPoint(root: root, mountName: account.mountName),
            readOnly: account.readOnly, cacheMode: account.cacheMode, cacheMaxGB: account.cacheMaxGB)
        if account.type == .mega { request.megaAccount = account.megaAccount }
        return request
    }

    // MARK: MEGA claims (WP-H/MEGA M1, M4)

    /// A MEGA mount holds the shared account: sign-out and a switch to another account are refused
    /// while it is up, and sign-out asks it to unmount first (`LuskoMegaAccount.signOut`).
    private func claimMega(accountID: String, email: String) {
        LuskoMegaService.shared.owner.claim(LuskoMegaClaim(
            consumer: .cloudMount(id: accountID), account: LuskoMegaKeychainSpec.account(forEmail: email),
            unmount: { [weak self] in
                await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                    Task { @MainActor in
                        guard let self else { continuation.resume(returning: true); return }
                        self.unmount(accountID: accountID) { outcome in
                            // Uploads still finishing need the session: that is a refusal, not a success.
                            let draining: Bool
                            if case .finishingUploads = self.snapshots[accountID]?.status { draining = true } else { draining = false }
                            continuation.resume(returning: outcome == .done && !draining)
                        }
                    }
                }
            }))
    }

    /// The claim goes when the account has no mount and no files left to upload.
    private func releaseMegaIfDone(_ snapshot: LuskoMountSnapshot) {
        guard let account = config.account(id: snapshot.accountID), account.type == .mega,
              let email = account.megaAccount else { return }
        switch snapshot.status {
        case .unmounted:
            LuskoMegaService.shared.owner.release(.cloudMount(id: account.id), account: email)
        case .failed where !LuskoCloudSurface.isMounted(snapshot.status):
            LuskoMegaService.shared.owner.release(.cloudMount(id: account.id), account: email)
        default:
            break
        }
    }

    /// After "Sign in again" on a MEGA mount that stayed up: look at the session again now.
    func recheckSignIn() {
        guard let engine = builtEngine else { return }
        work.async { engine.recheckSignIn() }
    }

    private func publish(_ snapshot: LuskoMountSnapshot) {
        snapshots[snapshot.accountID] = snapshot
        releaseMegaIfDone(snapshot)
        if !snapshots.values.contains(where: { $0.status == .mounted || $0.status == .reconnecting }) {
            stopNetworkMonitor()
        }
    }

    // MARK: sync (idempotent, lazy, main thread; upstream's binding contract)

    func sync() {
        observeSystemOnce()
        let action = LuskoCloudSyncPlan.action(
            installed: isInstalled,
            supervisorExists: built != nil,
            stateFileExists: paths.map { FileManager.default.fileExists(atPath: $0.stateFile) } ?? false)
        switch action {
        case .adoptLeftover:
            guard let supervisor = supervisor(), let engine = engine() else { return }
            let atLaunch: [LuskoMountRequest] = launchHandled ? [] : config.accounts
                .filter(\.mountAtLaunch).compactMap(request(for:))
            launchHandled = true
            if !atLaunch.isEmpty { startNetworkMonitor() }
            work.async {
                _ = supervisor.adoptOrphan()
                // Recover first: a stale mount from a crash must be cleared (or its uploads
                // finished) before the same account is mounted again. With no record this
                // is a no-op that starts nothing.
                engine.recover()
                // A MEGA mount that survived a crash keeps its account from being signed out under it.
                let recorded = engine.recordedMounts().compactMap { record in
                    record.megaAccount.map { (record.accountID, $0) }
                }
                if !recorded.isEmpty {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { for (id, email) in recorded { self.claimMega(accountID: id, email: email) } }
                    }
                }
                for request in atLaunch { _ = engine.mount(request) }
            }
        case .stopDaemon:
            // A running supervisor, or a record left by a previous run: end the mounts,
            // then the rcd. `stop` ends an rcd only if it is ours and refuses under a live mount.
            let engine = engine()
            let supervisor = supervisor()
            work.async {
                engine?.unmountAll()
                supervisor?.stop()
            }
        case .nothing:
            break
        }
    }

    // MARK: Quit, sleep, wake, network

    private func observeSystemOnce() {
        guard !observingSystem else { return }
        observingSystem = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.terminate() }
        }
        // Sleep is deliberately not observed: nothing is unmounted (LuskoMountSleepPolicy).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
    }

    private func didWake() {
        // Only an engine that exists can have a mount; waking never starts anything.
        guard let engine = builtEngine else { return }
        let hasMounts = snapshots.values.contains { $0.status == .mounted || $0.status == .reconnecting }
        if !LuskoMountSleepPolicy.onWake(hasMounts: hasMounts).isEmpty { engine.systemDidWake() }
    }

    private func terminate() {
        LuskoShareService.shared.shutdown()  // first: a share must not start the helper again once it is stopped
        guard let paths else { return }
        let hasRecord = FileManager.default.fileExists(atPath: paths.stateFile)
        guard builtEngine != nil || hasRecord else { return }
        let engine = engine()
        let supervisor = supervisor()
        // The work runs off the main thread; the main thread only waits, with a bound,
        // because the process is about to end and the mount must not outlive its server.
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            engine?.unmountAll()
            supervisor?.stop()
            done.signal()
        }
        _ = done.wait(timeout: .now() + LuskoMountDeadlines.quitBudget + 4)
    }

    private func startNetworkMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.networkOffline = offline } }
        }
        monitor.start(queue: work)
        pathMonitor = monitor
    }

    private func stopNetworkMonitor() {
        pathMonitor?.cancel()
        pathMonitor = nil
        networkOffline = false
    }
}
