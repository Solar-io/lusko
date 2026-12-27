// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H3. The NFS mount driver's orchestration (docs/lusko/WPH-CLOUD-MOUNT.md
// §2, §6.2 to §6.6, §10 E1 to E7, §11 H3): per account it starts rclone's NFS server
// through rc, mounts it with Apple's `mount_nfs`, records the mount in `state.json`
// BEFORE the mount happens, unmounts with `umount` (never `diskutil`, never rclone's own
// unmount), recovers a stale mount after a crash, and keeps a server up until its dirty
// cache has uploaded.
//
// TEST-LINKED. Foundation only. Every effect goes through a seam (`LuskoCommandRunning`,
// `LuskoMountEnvironment`, `LuskoMountStateStoring`, `LuskoRcTransport`), so the ORDER of
// effects is what the unit suite pins; the real child processes, the real mount table
// and the real helper are what `Tools/lusko-wph-live-check.sh --nfs` pins.
//
// RULES THIS FILE ENFORCES (each is a named mutation in the as-built section):
//   * the record is saved BEFORE `mount_nfs` runs (a crash between the two is recoverable);
//   * a server is never stopped while its mount is in the mount table (E1, E3);
//   * an unmount is `/sbin/umount`, and `-f` only when asked for (E4, E6);
//   * a stale mount is cleared by serving the account again on the recorded port, then
//     `umount` (E4); a taken port falls back to `umount -f` in a killable child;
//   * a mount is "mounted" only if `getfsstat` says so, not because a command exited 0;
//   * an unmounted account with uploads still queued keeps its server (E10, E10b).
//
// THREADING. One serial queue runs every operation. The public calls BLOCK (a mount can
// take up to ~25 s on a bad day), so callers run them off the main thread; the Live
// service does. Nothing here is ever called on the main thread by design, and the
// `snapshots()` read does not touch the queue.

import Foundation

// MARK: Seams

struct LuskoCommandResult: Equatable, Sendable {
    /// nil when the command could not be started, or was killed at its deadline.
    var exit: Int32?
    var timedOut: Bool
    /// stdout and stderr together. Small; only ever classified, never shown.
    var output: String

    var succeeded: Bool { exit == 0 && !timedOut }
}

/// Runs one command as a child with a hard deadline. A command that outlives its
/// deadline is killed and abandoned: a process stuck in the kernel on a dead NFS
/// server can survive SIGKILL (E1), so the caller never waits for it twice.
protocol LuskoCommandRunning: AnyObject {
    func run(_ argv: [String], deadline: TimeInterval) -> LuskoCommandResult
}

protocol LuskoMountStateStoring: AnyObject {
    func load() -> LuskoCloudStateFile?
    @discardableResult
    func update(_ change: (inout LuskoCloudStateFile) -> Void) -> Bool
}

protocol LuskoMountEnvironment: AnyObject {
    /// Mount points in the kernel table (`getfsstat`, never blocks on a server).
    func mountTable() -> [String]
    /// Only called for a path that is NOT in the mount table.
    func inspect(mountPoint: String) -> LuskoMountPointFacts
    /// Creates the folder (and the root above it) as the current user, 0700.
    func createMountPoint(_ path: String) -> Bool
    /// A private directory (the NFS handle cache of one account).
    func ensureDirectory(_ path: String) -> Bool
    func isPortFree(_ port: Int) -> Bool
    var uid: UInt32 { get }
    var gid: UInt32 { get }
    func now() -> Date
    func sleep(_ seconds: TimeInterval)
}

/// What one mount needs to know about its account.
struct LuskoMountRequest: Equatable, Sendable {
    var accountID: String
    var mountPoint: String
    var readOnly = false
    var cacheMode: LuskoCloudCacheMode = .cacheFiles
    var cacheMaxGB = LuskoCloudAccount.defaultCacheMaxGB
    /// nil serves the account's own remote, `lusko-<id>:`. The live checks pass a
    /// `local` or `memory` remote.
    var fs: String?
    /// WP-H/MEGA M3. The normalised MEGA email when this is a MEGA mount: the engine then brings up
    /// the SDK's WebDAV server and points the account's rclone remote at it before serving.
    var megaAccount: String?

    var remote: String { fs ?? "mixer-\(accountID):" }
}

// MARK: Engine

final class LuskoMountEngine {
    struct Options {
        /// The watchdog serves a vanished server again on its recorded port (§6.4.5).
        /// The AC2 live check turns it off to observe the dead server and then recover.
        var reviveServers = true
        /// Extra `serve/start` parameters (the live checks lengthen the write-back window).
        var extraServeParams: [String: LuskoJSONValue] = [:]
        var tickInterval: TimeInterval = LuskoMountDeadlines.tick
        /// The end of the helper's log, for why an upload failed. nil reads `rcd.log`.
        var helperLog: (() -> String)?
        /// Whether the server at host and port answers. Never blocks the caller.
        var probe: (String, Int, @escaping (Bool) -> Void) -> Void = { host, port, done in
            DispatchQueue.global(qos: .utility).async { done(LuskoServerProbe.answers(host: host, port: port)) }
        }
        /// The app log. Lines carry no file name, path or upstream text.
        var log: (String) -> Void = { _ in }
    }

    /// Hands out the rc transport. `startIfNeeded` false only reports a running rcd.
    typealias TransportProvider = (_ startIfNeeded: Bool) -> Result<LuskoRcTransport, LuskoMountFailure>

    private let paths: LuskoCloudPaths
    private let store: LuskoMountStateStoring
    private let runner: LuskoCommandRunning
    private let env: LuskoMountEnvironment
    private let provider: TransportProvider
    private let mega: LuskoMegaMountHosting?
    private let options: Options
    private let queue = DispatchQueue(label: "cloud.noet.lusko.cloud.mount")

    private let lock = NSLock()
    private var snapshotsByID: [String: LuskoMountSnapshot] = [:]
    private var timer: DispatchSourceTimer?
    /// The strings registered with `LuskoRedaction` for the live MEGA URL (engine queue only).
    private var megaRedaction: [String] = []
    /// Per account, the failed attempts each queued file had when "Retry" was pressed (engine queue only).
    private var retried: [String: [Int: Int]] = [:]
    /// Per account, what asking its server directly has found while uploads run (engine queue only).
    private var reach: [String: LuskoServerReach] = [:]

    /// Called on the engine queue after every snapshot change. Hop threads inside.
    var onChange: ((LuskoMountSnapshot) -> Void)?

    init(paths: LuskoCloudPaths, store: LuskoMountStateStoring, runner: LuskoCommandRunning,
         environment: LuskoMountEnvironment, transport: @escaping TransportProvider,
         mega: LuskoMegaMountHosting? = nil, options: Options = Options()) {
        self.mega = mega
        self.paths = paths
        self.store = store
        self.runner = runner
        self.env = environment
        self.provider = transport
        self.options = options
    }

    // MARK: Observation (safe from any thread, never waits on the queue)

    func snapshots() -> [String: LuskoMountSnapshot] {
        lock.lock(); defer { lock.unlock() }
        return snapshotsByID
    }

    func snapshot(for id: String) -> LuskoMountSnapshot {
        lock.lock(); defer { lock.unlock() }
        return snapshotsByID[id] ?? LuskoMountSnapshot(accountID: id)
    }

    // MARK: Public operations (blocking)

    func mount(_ request: LuskoMountRequest) -> LuskoMountOutcome {
        queue.sync { mountLocked(request) }
    }

    /// `force` is `umount -f`, for the "Unmount anyway" button after a `busy` answer.
    func unmount(accountID: String, force: Bool = false) -> LuskoMountOutcome {
        queue.sync { unmountLocked(accountID, force: force) }
    }

    /// Launch recovery (§6.4.3): every recorded mount is brought to a known state.
    /// `drainWait` is how long to wait for dirty files to upload (0 leaves that to the
    /// watchdog). Returns what was done per account.
    @discardableResult
    func recover(drainWait: TimeInterval = 0) -> [String: LuskoMountRecoveryAction] {
        queue.sync {
            var done: [String: LuskoMountRecoveryAction] = [:]
            for record in records() {
                done[record.accountID] = recoverOneLocked(record, keepMounted: false, force: false,
                                                          drainWait: drainWait).action
            }
            return done
        }
    }

    /// Quit (§6.5): unmount everything within `budget`. Dirty files are not waited for;
    /// they stay recorded and upload on the next launch. Returns the accounts still mounted.
    @discardableResult
    func unmountAll(budget: TimeInterval = LuskoMountDeadlines.quitBudget) -> [String] {
        queue.sync {
            let end = env.now().addingTimeInterval(budget)
            for record in records() where env.now() < end {
                _ = recoverOneLocked(record, keepMounted: false, force: false, drainWait: 0)
            }
            return records().filter { ($0.phase ?? .mounted) != .draining && isMounted($0.mountPoint) }
                .map(\.accountID)
        }
    }

    /// One pass of the watchdog (§6.4.5, §6.4.7). The timer calls this; tests call it.
    func tick() {
        queue.sync { tickLocked() }
    }

    /// Wake from sleep: nothing was unmounted (§6.4.6), so look again at everything and
    /// ask each mounted provider whether the sign-in still works.
    func systemDidWake() {
        queue.async { [self] in
            // MEGA (§3.4): the SDK first retries its pending connections, then the usual passes run.
            mega?.retryConnections()
            tickLocked()
            refreshAccessLocked()
        }
    }

    /// After "Sign in again": look at every mounted account's sign-in now, not at the next wake.
    func recheckSignIn() {
        queue.async { [self] in refreshAccessLocked() }
    }

    /// "Retry" on a failing upload: every queued file that is waiting out its delay goes now.
    func retryUploads(accountID id: String) {
        queue.sync {
            guard let record = record(id), case .success(let transport) = provider(false) else { return }
            let fs = record.fs ?? "mixer-\(id):"
            guard let items = queuedUploads(transport, fs: fs) else { return }
            for item in items where !item.uploading && item.tries > 0 {
                retried[id, default: [:]][item.id] = item.failedAttempts
                // A time long past: the writeback takes it at once.
                _ = try? transport.send(LuskoRcRequest(.vfsQueueSetExpiry, [
                    "fs": .string(fs), "id": .int(item.id), "expiry": .int(-1_000_000_000)]))
            }
            reach[id] = nil
            update(id) { $0.uploadFailure = nil }
        }
    }

    func startWatching() {
        queue.async { [self] in startWatchingLocked() }
    }

    func stopWatching() {
        queue.sync { stopWatchingLocked() }
    }

    /// The records still in `state.json`, for the service and the checks.
    func recordedMounts() -> [LuskoCloudMountRecord] {
        queue.sync { records() }
    }

    // MARK: Mount

    private func mountLocked(_ request: LuskoMountRequest) -> LuskoMountOutcome {
        let id = request.accountID
        if let existing = record(id) {
            let live = (existing.phase ?? .mounted) == .mounted
                && isMounted(existing.mountPoint) && serverAnswering(existing)
            if live { return .failed(.alreadyMounted) }
            // Whatever an earlier run left: unmount it, or finish its uploads.
            _ = recoverOneLocked(existing, keepMounted: false, force: false, drainWait: 0)
        }
        update(id) { $0.status = .mounting }

        let transport: LuskoRcTransport
        switch provider(true) {
        case .failure(let failure): return fail(id, failure)
        case .success(let t): transport = t
        }

        if isMounted(request.mountPoint) { return fail(id, .mountPoint(.inMountTable)) }
        switch LuskoMountPointPolicy.decide(facts: env.inspect(mountPoint: request.mountPoint),
                                            inMountTable: false, ourUID: env.uid) {
        case .refuse(let issue): return fail(id, .mountPoint(issue))
        case .create:
            guard env.createMountPoint(request.mountPoint) else { return fail(id, .mountPoint(.cannotCreate)) }
        case .usable: break
        }
        guard env.ensureDirectory(paths.nfsHandleDirectory(accountID: id)) else {
            return fail(id, .serveFailed)
        }

        // WP-H/MEGA M3 (§3.3): the SDK's WebDAV server comes up and is probed BEFORE anything is recorded
        // or served, so an account that cannot list its top folder never gets as far as a mount.
        var megaHandle: LuskoMegaServerHandle?
        let prior = record(id)
        if let account = request.megaAccount {
            switch startMega(account: account, preferredPort: prior?.megaPort) {
            case .failure(let failure): return fail(id, failure)
            case .success(let handle): megaHandle = handle
            }
        }
        let draining = record(id).flatMap { $0.phase == .draining && serverAnswering($0) ? $0 : nil }
        if let handle = megaHandle, draining == nil {
            // The SDK port is recorded before rclone is given the URL (§3.3 step 2): a crash after this
            // line leaves a record that recovery can start the server for again.
            let early = LuskoCloudMountRecord(
                accountID: id, port: 0, serveID: "", mountPoint: request.mountPoint,
                mountedAt: Self.timestamp(env.now()), phase: .mounting, fs: request.remote,
                readOnly: request.readOnly, cacheMode: request.cacheMode.rawValue,
                cacheMaxGB: request.cacheMaxGB, megaAccount: request.megaAccount, megaPort: handle.port)
            guard save(early) else {
                stopMegaIfIdle()
                return fail(id, .stateNotSaved)
            }
        }
        if let handle = megaHandle, !writeMegaRemote(transport, accountID: id, url: handle.url) {
            rollbackMegaRecord(prior, id)
            return fail(id, .serveFailed)
        }

        // An unmounted account that is still uploading keeps its server: mount on it.
        var serveID: String, port: Int
        var reused = false
        if let draining {
            serveID = draining.serveID; port = draining.port; reused = true
        } else if let started = startServer(transport, request: request, port: 0) {
            serveID = started.id; port = started.port
        } else {
            if megaHandle != nil { rollbackMegaRecord(prior, id) }
            return fail(id, .serveFailed)
        }

        // The record is written BEFORE the mount (§6.4.1): a crash after this line leaves
        // something recovery can find.
        let entry = LuskoCloudMountRecord(
            accountID: id, port: port, serveID: serveID, mountPoint: request.mountPoint,
            mountedAt: Self.timestamp(env.now()), phase: .mounting, fs: request.remote,
            readOnly: request.readOnly, cacheMode: request.cacheMode.rawValue,
            cacheMaxGB: request.cacheMaxGB, megaAccount: request.megaAccount, megaPort: megaHandle?.port)
        guard save(entry) else {
            stopServerIfSafe(transport, serveID: serveID, mountPoint: request.mountPoint)
            stopMegaIfIdle()
            return fail(id, .stateNotSaved)
        }

        let argv = LuskoNFSMountPolicy.mountArgv(port: port, mountPoint: request.mountPoint,
                                                 readOnly: request.readOnly)
        let result = runner.run(argv, deadline: LuskoMountDeadlines.mountNFS)
        // The mount table is the witness, not the exit code: a command killed at its
        // deadline may still have mounted.
        guard isMounted(request.mountPoint) else {
            if reused {
                // Its uploads are not finished: the server stays, as a draining record.
                var back = entry
                back.phase = .draining
                _ = save(back)
            } else {
                stopServerIfSafe(transport, serveID: serveID, mountPoint: request.mountPoint)
                dropRecord(id)
            }
            return fail(id, result.timedOut ? .mountTimedOut : .mountFailed)
        }

        var mounted = entry
        mounted.phase = .mounted
        _ = save(mounted)
        update(id) { $0.status = .mounted; $0.pendingUploads = 0; $0.loginReason = nil; $0.uploadFailure = nil }
        startWatchingLocked()
        return .done
    }

    private func fail(_ id: String, _ failure: LuskoMountFailure) -> LuskoMountOutcome {
        update(id) { $0.status = .failed(failure) }
        return .failed(failure)
    }

    // MARK: Unmount

    private func unmountLocked(_ id: String, force: Bool) -> LuskoMountOutcome {
        guard let record = record(id) else { return .failed(.notMounted) }
        if (record.phase ?? .mounted) == .draining { return .done }
        update(id) { $0.status = .unmounting }
        let outcome = recoverOneLocked(record, keepMounted: false, force: force, drainWait: 0)
        if let failure = outcome.failure {
            // Still mounted: say so, and say why.
            update(id) { $0.status = .failed(failure) }
            return .failed(failure)
        }
        return .done
    }

    // MARK: Recovery (one record)

    struct RecoveryOutcome {
        var action: LuskoMountRecoveryAction
        var failure: LuskoMountFailure?
    }

    /// The single path for unmount, launch recovery, quit and an ejected volume:
    /// observe, decide with the pure table, apply.
    private func recoverOneLocked(_ record: LuskoCloudMountRecord, keepMounted: Bool, force: Bool,
                                  drainWait: TimeInterval) -> RecoveryOutcome {
        let id = record.accountID
        // WP-H/MEGA M4: a MEGA mount's server is useless until the SDK's own server answers on the
        // recorded port (or the remote is pointed at the new one). Launch recovery, an unmount and the
        // watchdog all come through here, so this is the one place that does it first.
        let record = ensureMegaServing(record)
        let inTable = isMounted(record.mountPoint)
        let answering = serverAnswering(record)
        let observation = LuskoStaleRecovery.Observation(
            record: record, mountedInTable: inTable, serverAnswering: answering,
            recordedPortFree: env.isPortFree(record.port))
        let action = LuskoMountRecoveryPlan.decide(observation, phase: record.phase, keepMounted: keepMounted)

        switch action {
        case .keep:
            update(id) { $0.status = .mounted }
            return .init(action: action, failure: nil)

        case .clear:
            if answering, case .success(let t) = provider(false) {
                stopServerIfSafe(t, serveID: record.serveID, mountPoint: record.mountPoint)
            }
            dropRecord(id)
            update(id) { $0.status = .unmounted; $0.pendingUploads = 0 }
            return .init(action: action, failure: nil)

        case .drain:
            drainLocked(record, wait: drainWait)
            return .init(action: action, failure: nil)

        case .unmount:
            return finishUnmount(record, action: action, force: force, drainWait: drainWait)

        case .reviveThenUnmount(let port):
            if !reviveLocked(record, port: port) {
                return forceUnmountLocked(record, action: .forceUnmount, drainWait: drainWait)
            }
            return finishUnmount(record, action: action, force: force, drainWait: drainWait)

        case .reviveKeepMounted(let port):
            if reviveLocked(record, port: port) {
                update(id) { $0.status = .mounted }
                return .init(action: action, failure: nil)
            }
            update(id) { $0.status = .reconnecting }
            return .init(action: action, failure: .serveFailed)

        case .forceUnmount:
            return forceUnmountLocked(record, action: action, drainWait: drainWait)
        }
    }

    /// `umount` (or `umount -f` when asked), then the drain.
    private func finishUnmount(_ record: LuskoCloudMountRecord, action: LuskoMountRecoveryAction,
                               force: Bool, drainWait: TimeInterval) -> RecoveryOutcome {
        let argv = LuskoMountPlan.umountArgv(mountPoint: record.mountPoint, force: force)
        let result = runner.run(argv, deadline: force ? LuskoMountDeadlines.forceUmount : LuskoMountDeadlines.umount)
        let verdict = LuskoUnmountClassifier.classify(exit: result.exit, timedOut: result.timedOut,
                                                      output: result.output)
        // The table decides, not the exit code.
        if isMounted(record.mountPoint) {
            let failure: LuskoMountFailure
            switch verdict {
            case .busy:     failure = .busy
            case .timedOut: failure = .unmountTimedOut
            default:        failure = .unmountFailed
            }
            update(record.accountID) { $0.status = .mounted }
            return .init(action: action, failure: failure)
        }
        drainLocked(record, wait: drainWait)
        return .init(action: action, failure: nil)
    }

    /// The server is gone and its port is taken: nothing can answer the mount, so
    /// `umount -f` in a child that can be killed (§6.4.3). The cache is kept as
    /// possibly dirty and drained as soon as a server can run.
    private func forceUnmountLocked(_ record: LuskoCloudMountRecord, action: LuskoMountRecoveryAction,
                                    drainWait: TimeInterval) -> RecoveryOutcome {
        let result = runner.run(LuskoMountPlan.umountArgv(mountPoint: record.mountPoint, force: true),
                                deadline: LuskoMountDeadlines.forceUmount)
        if isMounted(record.mountPoint) {
            update(record.accountID) { $0.status = .failed(result.timedOut ? .unmountTimedOut : .unmountFailed) }
            return .init(action: action, failure: result.timedOut ? .unmountTimedOut : .unmountFailed)
        }
        drainLocked(record, wait: drainWait)
        return .init(action: action, failure: nil)
    }

    // MARK: Drain (§6.5)

    /// The account is not mounted. If a write may not have reached the provider, serve
    /// the account (no mount) until the cache is empty, then stop the server and drop
    /// the record. With `wait` 0 it checks once and leaves the rest to the watchdog.
    private func drainLocked(_ original: LuskoCloudMountRecord, wait: TimeInterval) {
        let id = original.accountID
        // The stored record, not the caller's copy: a revive may have given it a new serve id.
        var record = self.record(id) ?? original
        guard !isMounted(record.mountPoint) else { return }      // never under a live mount
        guard case .success(let transport) = provider(true) else {
            markDraining(&record, pending: 0)
            return
        }
        record = ensureMegaServing(record)
        if !serverAnswering(record) {
            // Serve it again, on the recorded port if that is free, so a client of the old
            // mount (none now) or a second recovery finds it where it was.
            let port = env.isPortFree(record.port) ? record.port : 0
            guard let started = startServer(transport, record: record, port: port) else {
                markDraining(&record, pending: 0)
                return
            }
            record.port = started.port
            record.serveID = started.id
        }
        let end = env.now().addingTimeInterval(wait)
        while true {
            guard let stats = vfsStats(transport, fs: record.fs ?? "mixer-\(id):") else {
                markDraining(&record, pending: 0)
                return
            }
            if stats.pending == 0 {
                stopServerIfSafe(transport, serveID: record.serveID, mountPoint: record.mountPoint)
                dropRecord(id)
                retried[id] = nil
                reach[id] = nil
                update(id) { $0.status = .unmounted; $0.pendingUploads = 0; $0.outOfSpace = false; $0.uploadFailure = nil }
                return
            }
            checkUploads(transport, id: id, fs: record.fs ?? "mixer-\(id):", pending: stats.pending)
            markDraining(&record, pending: stats.pending, outOfSpace: stats.outOfSpace)
            if env.now() >= end { return }
            env.sleep(0.25)
        }
    }

    private func markDraining(_ record: inout LuskoCloudMountRecord, pending: Int, outOfSpace: Bool = false) {
        record.phase = .draining
        _ = save(record)
        update(record.accountID) {
            $0.status = .finishingUploads(pending)
            $0.pendingUploads = pending
            $0.outOfSpace = outOfSpace
        }
    }

    // MARK: Server (rc)

    private struct RcServer { var id: String; var port: Int }

    private func startServer(_ transport: LuskoRcTransport, request: LuskoMountRequest, port: Int) -> RcServer? {
        startServer(transport, accountID: request.accountID, remote: request.remote,
                    cacheMode: request.cacheMode, readOnly: request.readOnly,
                    cacheMaxGB: request.cacheMaxGB, port: port)
    }

    private func startServer(_ transport: LuskoRcTransport, record: LuskoCloudMountRecord, port: Int) -> RcServer? {
        startServer(transport, accountID: record.accountID, remote: record.fs ?? "mixer-\(record.accountID):",
                    cacheMode: LuskoCloudCacheMode(rawValue: record.cacheMode ?? "") ?? .cacheFiles,
                    readOnly: record.readOnly ?? false,
                    cacheMaxGB: record.cacheMaxGB ?? LuskoCloudAccount.defaultCacheMaxGB, port: port)
    }

    private func startServer(_ transport: LuskoRcTransport, accountID: String, remote: String,
                             cacheMode: LuskoCloudCacheMode, readOnly: Bool, cacheMaxGB: Int,
                             port: Int) -> RcServer? {
        guard env.ensureDirectory(paths.nfsHandleDirectory(accountID: accountID)) else { return nil }
        var params = LuskoMountPlan.serveStartParams(
            accountID: accountID, cacheMode: cacheMode, readOnly: readOnly,
            nfsHandleDirectory: paths.nfsHandleDirectory(accountID: accountID),
            fs: remote, port: port, uid: env.uid, gid: env.gid, cacheMaxGB: cacheMaxGB)
        for (key, value) in options.extraServeParams { params[key] = value }
        guard let reply = try? transport.send(LuskoRcRequest(.serveStart, params)),
              let id = reply["id"]?.stringValue,
              let addr = reply["addr"]?.stringValue,
              let port = Self.port(ofAddress: addr) else { return nil }
        return RcServer(id: id, port: port)
    }

    /// Serves a recorded mount again. On its recorded port the old mount reconnects (E4).
    /// `port` is that port; a server that came up elsewhere is useless to the mount.
    private func reviveLocked(_ record: LuskoCloudMountRecord, port: Int) -> Bool {
        guard case .success(let transport) = provider(true) else { return false }
        guard let started = startServer(transport, record: record, port: port), started.port == port else {
            return false
        }
        var revived = record
        revived.serveID = started.id
        _ = save(revived)
        return true
    }

    private func serverAnswering(_ record: LuskoCloudMountRecord) -> Bool {
        guard case .success(let transport) = provider(false) else { return false }
        return servers(transport)?.contains { $0.port == record.port } ?? false
    }

    private func servers(_ transport: LuskoRcTransport) -> [RcServer]? {
        guard let reply = try? transport.send(LuskoRcRequest(.serveList)),
              let list = reply["list"]?.arrayValue else { return nil }
        return list.compactMap { entry in
            guard let id = entry["id"]?.stringValue, let addr = entry["addr"]?.stringValue,
                  let port = Self.port(ofAddress: addr) else { return nil }
            return RcServer(id: id, port: port)
        }
    }

    /// Stops one server, unless its mount is in the mount table: a dead server under a
    /// live mount hangs every process that touches it (E1, E3).
    private func stopServerIfSafe(_ transport: LuskoRcTransport, serveID: String, mountPoint: String) {
        guard !LuskoServerStopPolicy.refuseStop(mountPoint: mountPoint, mountTable: env.mountTable()) else { return }
        _ = try? transport.send(LuskoRcRequest(.serveStop, ["id": .string(serveID)]))
    }

    private struct VFSStats { var pending: Int; var outOfSpace: Bool }

    /// `uploadsQueued + uploadsInProgress` (E5), and whether the disk is full.
    private func vfsStats(_ transport: LuskoRcTransport, fs: String) -> VFSStats? {
        guard let reply = try? transport.send(LuskoRcRequest(.vfsStats, ["fs": .string(fs)])),
              let disk = reply["diskCache"] else { return nil }
        let dirty = LuskoCloudDirtyCounts(uploadsQueued: disk["uploadsQueued"]?.intValue ?? 0,
                                          uploadsInProgress: disk["uploadsInProgress"]?.intValue ?? 0)
        return VFSStats(pending: dirty.pending, outOfSpace: disk["outOfSpace"]?.boolValue ?? false)
    }

    private func queuedUploads(_ transport: LuskoRcTransport, fs: String) -> [LuskoUploadQueueItem]? {
        (try? transport.send(LuskoRcRequest(.vfsQueue, ["fs": .string(fs)]))).map(LuskoUploadQueue.items)
    }

    /// Sets or clears the snapshot's upload failure. A queue that cannot be read changes nothing.
    private func checkUploads(_ transport: LuskoRcTransport, id: String, fs: String, pending: Int) {
        var failure: LuskoCloudUploadFailure?
        if pending > 0 {
            guard let items = queuedUploads(transport, fs: fs) else { return }
            let failing = LuskoUploadQueue.failing(items, retried: retried[id] ?? [:])
            let started = items.filter { $0.tries > 0 }.count
            if started > 0 { askServer(transport, id: id, fs: fs) } else { reach[id] = nil }
            if let first = failing.first {
                let log = options.helperLog?() ?? LuskoUploadQueue.tail(of: paths.logDirectory + "/rcd.log")
                let reason = LuskoUploadFailureReason.classify(LuskoUploadQueue.lastError(for: first.name, in: log))
                failure = LuskoCloudUploadFailure(files: failing.count, reason: reason)
            } else if started > 0, reach[id]?.isDown == true {
                failure = LuskoCloudUploadFailure(files: started, reason: .network)
            }
        } else {
            retried[id] = nil
            reach[id] = nil
        }
        if let failure, snapshot(for: id).uploadFailure?.reason != failure.reason {
            options.log("Upload failing (\(failure.files) file(s)): \(failure.reason.sentence)")
        }
        update(id) { $0.uploadFailure = failure }
    }

    /// rclone takes many minutes to give up on an SFTP server: it retries each connection 10 times inside each
    /// of 10 copy attempts. So while an upload runs the server is also asked directly. Only what is reported
    /// changes; the upload itself is left to rclone.
    private func askServer(_ transport: LuskoRcTransport, id: String, fs: String) {
        var state = reach[id] ?? LuskoServerReach()
        let began = env.now()
        guard !state.isAsking, began.timeIntervalSince(state.askedAt) >= LuskoServerReach.interval else { return }
        state.askedAt = began
        reach[id] = state
        let name = LuskoJSONValue.string(String(fs.prefix { $0 != ":" }))
        guard let remote = try? transport.send(LuskoRcRequest(.configGet, ["name": name])),
              remote["type"]?.stringValue == "sftp", let host = remote["host"]?.stringValue else { return }
        reach[id]?.isAsking = true
        options.probe(host, remote["port"]?.stringValue.flatMap(Int.init) ?? 22) { [weak self] answered in
            guard let self else { return }
            queue.async {
                self.reach[id]?.record(answered: answered, began: began, now: self.env.now())
            }
        }
    }

    static func port(ofAddress addr: String) -> Int? {
        guard let colon = addr.lastIndex(of: ":") else { return nil }
        return Int(addr[addr.index(after: colon)...])
    }

    // MARK: Watchdog (§6.4.5, §6.4.7)

    private func startWatchingLocked() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + options.tickInterval, repeating: options.tickInterval)
        source.setEventHandler { [weak self] in self?.tickLocked() }
        timer = source
        source.resume()
    }

    private func stopWatchingLocked() {
        timer?.cancel()
        timer = nil
    }

    private func tickLocked() {
        let all = records()
        guard !all.isEmpty else { stopWatchingLocked(); return }
        let table = env.mountTable()
        let transport: LuskoRcTransport?
        if case .success(let t) = provider(false) { transport = t } else { transport = nil }
        let served = transport.flatMap { servers($0) }

        for record in all {
            let id = record.accountID
            switch record.phase ?? .mounted {
            case .mounting:
                break                                           // a mount() call owns this one
            case .draining:
                drainLocked(record, wait: 0)
            case .mounted:
                guard LuskoMountPath.isMounted(record.mountPoint, in: table) else {
                    // Unmounted behind our back (Disk Utility, `umount`): stop the server,
                    // upload what is left (§6.4.7).
                    _ = recoverOneLocked(record, keepMounted: false, force: false, drainWait: 0)
                    continue
                }
                let record = record.megaAccount == nil ? record : megaWatch(record)
                guard let transport, let served else {
                    // The server (or the whole helper) is gone while the volume is up.
                    // Access fails fast on a soft mount; say so (§6.4.5).
                    update(id) { $0.status = .reconnecting }
                    continue
                }
                if !served.contains(where: { $0.port == record.port }) {
                    update(id) { $0.status = .reconnecting }
                    if options.reviveServers, env.isPortFree(record.port) {
                        _ = recoverOneLocked(record, keepMounted: true, force: false, drainWait: 0)
                    }
                    continue
                }
                let stats = vfsStats(transport, fs: record.fs ?? "mixer-\(id):")
                if let stats { checkUploads(transport, id: id, fs: record.fs ?? "mixer-\(id):", pending: stats.pending) }
                update(id) {
                    $0.status = .mounted
                    if let stats { $0.pendingUploads = stats.pending; $0.outOfSpace = stats.outOfSpace }
                }
            }
        }
    }

    /// `operations/about` for each mounted account: the cheapest call that fails with the
    /// provider's sign-in or quota error. Called at wake, never on a timer (it reaches the provider).
    private func refreshAccessLocked() {
        guard case .success(let transport) = provider(false) else { return }
        for record in records() where (record.phase ?? .mounted) == .mounted && isMounted(record.mountPoint) {
            if let account = record.megaAccount, let mega {
                // The WebDAV remote has no `about`; the SDK knows whether the session still stands.
                update(record.accountID) { $0.loginReason = Self.loginReason(of: mega.sessionState(account: account)) }
                continue
            }
            let fs = record.fs ?? "mixer-\(record.accountID):"
            var reason: LuskoCloudLoginReason?
            do { _ = try transport.send(LuskoRcRequest(.about, ["fs": .string(fs)])) }
            catch let error as LuskoRcError { reason = error.loginReason }
            catch { reason = nil }
            update(record.accountID) { $0.loginReason = reason }
        }
    }

    // MARK: MEGA (WP-H/MEGA M3 and M4, docs/lusko/WPH-MEGA-MOUNT.md §3.3, §3.4)

    /// Steps 1 and 2 of the mount sequence plus the bounded listing of the root (§11.4): resume the
    /// session, wait for the tree, start the loopback server, and refuse a root the SDK cannot list.
    private func startMega(account: String, preferredPort: Int?) -> Result<LuskoMegaServerHandle, LuskoMountFailure> {
        guard let mega else { return .failure(.megaServerUnavailable) }
        switch mega.startServer(account: account, preferredPort: preferredPort) {
        case .failure(let failure):
            return .failure(failure.mountFailure)
        case .success(let handle):
            registerMegaURL(handle.url)
            if case .failure(let failure) = LuskoMegaListingVerdict.of(mega.probe(handle.url)) {
                mega.stopServer()
                unregisterMegaURL()
                return .failure(failure)
            }
            return .success(handle)
        }
    }

    /// Step 3: the account's rclone remote becomes a `webdav` remote at the server's URL. It goes over
    /// the rc socket, never argv, and replaces the whole section every time.
    private func writeMegaRemote(_ transport: LuskoRcTransport, accountID: String, url: URL) -> Bool {
        (try? transport.send(LuskoMegaRemote.configRequest(remote: "mixer-\(accountID)", url: url))) != nil
    }

    private enum MegaServing { case notMega, up, movedPort, failed }

    /// Brings the SDK's server up on the record's port. A different port rewrites the remote and the
    /// record; a rclone server already running keeps the old URL in its cached Fs, so the caller
    /// serves it again (`ensureMegaServing`).
    private func bringMegaUp(_ record: LuskoCloudMountRecord) -> (MegaServing, LuskoCloudMountRecord) {
        guard let account = record.megaAccount, let mega else { return (.notMega, record) }
        if let running = mega.serverPort(), running == record.megaPort { return (.up, record) }
        switch mega.startServer(account: account, preferredPort: record.megaPort) {
        case .failure(let failure):
            if failure == .signedOut {
                update(record.accountID) { $0.loginReason = .authExpired }
            }
            return (.failed, record)
        case .success(let handle):
            registerMegaURL(handle.url)
            if handle.port == record.megaPort { return (.up, record) }
            // The recorded port was taken: a new port, a new URL.
            guard case .success(let transport) = provider(true),
                  writeMegaRemote(transport, accountID: record.accountID, url: handle.url) else {
                return (.failed, record)
            }
            var moved = record
            moved.megaPort = handle.port
            _ = save(moved)
            return (.movedPort, moved)
        }
    }

    /// The §3.4 "Lusko crash, rcd survives" step, first: the SDK server on the recorded port, so the
    /// remote rclone already holds answers again. On a new port the remote is rewritten and a rclone
    /// server that is running gets restarted on its own NFS port (the mount reconnects, E4).
    private func ensureMegaServing(_ record: LuskoCloudMountRecord) -> LuskoCloudMountRecord {
        guard record.megaAccount != nil else { return record }
        let (state, updated) = bringMegaUp(record)
        guard state == .movedPort, serverAnswering(updated),
              case .success(let transport) = provider(false) else { return updated }
        rebindServe(transport, updated)
        return self.record(updated.accountID) ?? updated
    }

    /// serve/stop then serve/start on the same NFS port, so the new Fs (new URL) is used. Only for a
    /// server that is being moved to a new SDK port on purpose.
    private func rebindServe(_ transport: LuskoRcTransport, _ record: LuskoCloudMountRecord) {
        _ = try? transport.send(LuskoRcRequest(.serveStop, ["id": .string(record.serveID)]))
        guard let started = startServer(transport, record: record, port: record.port),
              started.port == record.port else {
            update(record.accountID) { $0.status = .reconnecting }
            return
        }
        var rebound = record
        rebound.serveID = started.id
        _ = save(rebound)
    }

    /// The watchdog's MEGA pass for a mounted record: keep the SDK server on its port, and surface the
    /// session, the PUTs and the quota. Returns the record as it stands afterwards.
    private func megaWatch(_ record: LuskoCloudMountRecord) -> LuskoCloudMountRecord {
        guard let account = record.megaAccount, let mega else { return record }
        var current = record
        if mega.serverPort() != record.megaPort {
            let (state, updated) = bringMegaUp(record)
            current = updated
            if state == .movedPort, serverAnswering(updated), case .success(let transport) = provider(false) {
                rebindServe(transport, updated)
                current = self.record(updated.accountID) ?? updated
            }
        }
        let reason = Self.loginReason(of: mega.sessionState(account: account))
        let puts = mega.inFlightPuts()
        let quota = mega.transferQuotaReached()
        let tooLarge = mega.listingTooLarge()
        update(record.accountID) {
            $0.listingTooLarge = tooLarge
            $0.loginReason = reason
            $0.sdkPuts = puts
            $0.transferQuota = quota
        }
        return current
    }

    /// The session state as the chip reducer reads it: an expired or missing session is "signed out".
    static func loginReason(of state: LuskoMegaSessionState) -> LuskoCloudLoginReason? {
        switch state {
        case .ok:                  return nil
        case .expired, .signedOut: return .authExpired
        }
    }

    /// Stops the SDK server once no record needs it (the last MEGA record has gone).
    private func stopMegaIfIdle() {
        guard let mega, !records().contains(where: { $0.megaAccount != nil }) else { return }
        if mega.serverPort() != nil { mega.stopServer() }
        unregisterMegaURL()
    }

    /// A mount that failed before its server was up goes back to the record it replaced (a draining
    /// account keeps its dirty cache); with none, the record goes, and so does an idle SDK server.
    private func rollbackMegaRecord(_ prior: LuskoCloudMountRecord?, _ id: String) {
        if let prior {
            _ = save(prior)
            stopMegaIfIdle()
        } else {
            dropRecord(id)
        }
    }

    private func registerMegaURL(_ url: URL) {
        for token in LuskoMegaRemote.redactionTokens(for: url) where !megaRedaction.contains(token) {
            LuskoRedaction.register(token)
            megaRedaction.append(token)
        }
    }

    private func unregisterMegaURL() {
        megaRedaction.forEach(LuskoRedaction.unregister)
        megaRedaction = []
    }

    // MARK: Records and snapshots

    private func records() -> [LuskoCloudMountRecord] { store.load()?.mounts ?? [] }

    private func record(_ id: String) -> LuskoCloudMountRecord? {
        records().first { $0.accountID == id }
    }

    private func save(_ record: LuskoCloudMountRecord) -> Bool {
        store.update { state in
            if let index = state.mounts.firstIndex(where: { $0.accountID == record.accountID }) {
                state.mounts[index] = record
            } else {
                state.mounts.append(record)
            }
        }
    }

    private func dropRecord(_ id: String) {
        _ = store.update { $0.mounts.removeAll { $0.accountID == id } }
        stopMegaIfIdle()
    }

    private func isMounted(_ mountPoint: String) -> Bool {
        LuskoMountPath.isMounted(mountPoint, in: env.mountTable())
    }

    private func update(_ id: String, _ change: (inout LuskoMountSnapshot) -> Void) {
        lock.lock()
        var snapshot = snapshotsByID[id] ?? LuskoMountSnapshot(accountID: id)
        let before = snapshot
        change(&snapshot)
        snapshotsByID[id] = snapshot
        lock.unlock()
        if snapshot != before { onChange?(snapshot) }
    }

    private static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
