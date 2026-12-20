// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. Starts and supervises ONE `lusko-rclone rcd` on a private unix
// socket (docs/lusko/WPH-CLOUD-MOUNT.md §3, §6.1, §6.4; port of Stash
// `rclone-daemon.ts`). APP-ONLY: this is the `Process` half. Every DECISION it makes
// is a pure function that the test suite covers: `LuskoRcloneSupervisorPolicy`
// (backoff, park, orphan rule), `LuskoRcloneLaunchPlan` (argv, environment, stdin),
// `LuskoCloudConfigFile` (encrypted or refuse), `LuskoCloudPassphrase` (Keychain rule),
// `LuskoCloudShutdownPolicy` (never stop under a live mount).
//
// WHAT IT PROMISES
//   * Nothing runs until `ensureRunning()`. Construction touches no file and no
//     process. A Lusko with no mounted account never has an rcd.
//   * The config is ALWAYS encrypted (0600). A plaintext config is refused and
//     never overwritten. The passphrase comes from the Keychain and goes to rclone
//     on STDIN. It is in no argv and no environment.
//   * An rcd is started only from the bundled helper, by absolute path, with a
//     fresh minimal environment.
//   * A leftover rcd is adopted only if pid, uid, exact `--rc-addr` argv element and
//     resolved executable path ALL match. Anything else (Stash's rcd, a recycled pid)
//     is never signalled. Before any signal to an adopted pid the facts are re-read.
//   * Crashes restart with the H1 backoff and PARK after 5 in 5 minutes.
//   * Stopping while a recorded mount is still in the mount table is refused
//     (E1/E3: a dead server under a live mount hangs processes).
//
// THREADING. One serial queue owns every field. The public calls block the calling
// thread (a start waits up to `startDeadline`), so call them OFF the main thread.

import Foundation
import Darwin

final class LuskoRcloneSupervisor {
    /// Test knobs. The defaults are the shipped values.
    struct Tuning {
        var healthInterval: TimeInterval = LuskoRcloneSupervisorPolicy.healthInterval
        var pingTimeout: TimeInterval = 5
        var startDeadline: TimeInterval = LuskoRcloneSupervisorPolicy.startDeadline
        /// Maps a backoff delay to the delay actually waited. Tests scale it down.
        var retryDelay: (TimeInterval) -> TimeInterval = { $0 }
        var quitWait: TimeInterval = 3
        var termWait: TimeInterval = 2
        var killWait: TimeInterval = 1
    }

    enum StartFailure: Error, Equatable {
        case unavailable(LuskoRcloneUnavailableReason)
        case parked
    }

    enum OrphanOutcome: Equatable {
        /// No record, or the recorded process is gone.
        case none
        case adopted(pid: Int32)
        /// The recorded pid is alive but not ours (a recycled pid, Stash's rcd). Untouched.
        case foreignIgnored(pid: Int32)
        /// Ours, but it did not answer and no mount depended on it: ended.
        case terminated(pid: Int32)
        /// Ours, did not answer, and a mount is recorded: left alone for H3's recovery.
        case unresponsive(pid: Int32)
    }

    enum StopOutcome: Equatable {
        case notRunning
        case stopped
        case refusedMountsLive
    }

    private let paths: LuskoCloudPaths
    private let helper: LuskoRcloneHelperLocation
    private let keychain: LuskoCloudKeychainStoring
    private let randomBytes: (Int) -> [UInt8]
    private let tuning: Tuning
    private let inspect: (Int32) -> LuskoRcloneSupervisorPolicy.ProcessFacts?
    private let mountTable: () -> [String]
    private let uid: UInt32
    private let store: LuskoCloudStateStore
    private let queue = DispatchQueue(label: "cloud.noet.lusko.cloud.supervisor")

    // Everything below is owned by `queue`.
    private var currentState: LuskoRcloneState = .idle
    private var process: Process?
    private var trackedPID: Int32?
    private var adopted = false
    private var generation = 0
    private var transport: LuskoUnixSocketTransport?
    private var passphrase: Data?
    private var crashes: [Date] = []
    private var reconciled = false
    private var healthTimer: DispatchSourceTimer?
    private var exitSource: DispatchSourceProcess?
    private var retryItem: DispatchWorkItem?

    /// Called on the supervisor queue after every state change. Hop threads inside.
    var onStateChange: ((LuskoRcloneState) -> Void)?

    init(paths: LuskoCloudPaths,
         helper: LuskoRcloneHelperLocation,
         keychain: LuskoCloudKeychainStoring,
         randomBytes: @escaping (Int) -> [UInt8],
         tuning: Tuning = Tuning(),
         inspect: @escaping (Int32) -> LuskoRcloneSupervisorPolicy.ProcessFacts? = LuskoProcessInspector.facts,
         mountTable: @escaping () -> [String] = LuskoProcessInspector.mountTable,
         uid: UInt32 = getuid()) {
        self.paths = paths
        self.helper = helper
        self.keychain = keychain
        self.randomBytes = randomBytes
        self.tuning = tuning
        self.inspect = inspect
        self.mountTable = mountTable
        self.uid = uid
        self.store = LuskoCloudStateStore(path: paths.stateFile)
        if case .missing = helper { currentState = .unavailable(.helperMissing) }
    }

    // MARK: Observation

    var state: LuskoRcloneState { queue.sync { currentState } }
    /// The pid of the rcd this supervisor runs or adopted, if any.
    var runningPID: Int32? { queue.sync { trackedPID } }
    /// How many crashes are inside the 5-minute window (for the UI and the tests).
    var recentCrashCount: Int { queue.sync { crashes.count } }

    // MARK: Public operations (blocking; call off the main thread)

    /// Starts the rcd if it is not running and returns a transport to it. Also the
    /// first-use orphan reconciliation. Fails closed with a reason.
    func ensureRunning() -> Result<LuskoRcTransport, StartFailure> {
        queue.sync {
            if !reconciled { _ = reconcileLocked() }
            switch currentState {
            case .parked:
                return .failure(.parked)
            case .unavailable(.orphanUnresponsive):
                // A live rcd of ours holds the socket. Starting a second one would
                // unlink the socket from under it.
                return .failure(.unavailable(.orphanUnresponsive))
            case .ready:
                if let transport { return .success(transport) }
            default:
                break
            }
            retryItem?.cancel(); retryItem = nil
            return startLocked()
        }
    }

    /// The transport to the rcd that is running now, WITHOUT starting one (WP-H H3: the
    /// mount watchdog asks this every few seconds and must never be what starts an rcd).
    func currentTransport() -> LuskoRcTransport? {
        queue.sync { currentState == .ready ? transport : nil }
    }

    /// Looks for a leftover rcd of ours (see the rule at the top) and adopts it.
    /// Creates no directory and starts nothing. Safe at launch.
    @discardableResult
    func adoptOrphan() -> OrphanOutcome {
        queue.sync { reconcileLocked() }
    }

    /// Ends the rcd cleanly: rc `core/quit`, then SIGTERM, then SIGKILL. Refused while
    /// a recorded mount is still in the mount table, unless `force`.
    @discardableResult
    func stop(force: Bool = false) -> StopOutcome {
        queue.sync { stopLocked(force: force) }
    }

    /// The same, off the calling thread. For `sync()` on the main thread.
    func stopAsync(force: Bool = false) {
        queue.async { [self] in _ = stopLocked(force: force) }
    }

    /// Clears a parked state and starts again (the "Restart" action).
    func restart() -> Result<LuskoRcTransport, StartFailure> {
        queue.sync {
            _ = stopLocked(force: false)
            crashes = []
            setState(.idle)
            return startLocked()
        }
    }

    // MARK: Start

    private func startLocked() -> Result<LuskoRcTransport, StartFailure> {
        guard case .available(let helperPath) = helper else {
            setState(.unavailable(.helperMissing))
            return .failure(.unavailable(.helperMissing))
        }
        func fail(_ reason: LuskoRcloneUnavailableReason) -> Result<LuskoRcTransport, StartFailure> {
            setState(.unavailable(reason))
            return .failure(.unavailable(reason))
        }
        setState(.starting)
        guard prepareDirectories() else { return fail(.invalidDirectory) }

        if passphrase == nil {
            do {
                passphrase = try LuskoCloudPassphrase.loadOrCreate(
                    store: keychain,
                    generate: { LuskoCloudPassphrase.generate(randomBytes: self.randomBytes) })
            } catch {
                return fail(.passphraseUnavailable)
            }
        }
        guard let secret = passphrase, LuskoRcloneLaunchPlan.passphraseIsUsable(secret) else {
            return fail(.passphraseUnavailable)
        }

        if let refusal = prepareConfig(helperPath: helperPath, passphrase: secret) { return fail(refusal) }

        let user = hex(randomBytes(32)), pass = hex(randomBytes(32))
        unlink(paths.socket)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: helperPath)
        child.arguments = LuskoRcloneLaunchPlan.rcdArguments(paths: paths)
        child.environment = LuskoRcloneLaunchPlan.environment(paths: paths, rcUser: user, rcPass: pass)
        child.currentDirectoryURL = URL(fileURLWithPath: paths.supportDirectory)
        let stdin = Pipe()
        child.standardInput = stdin
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        generation += 1
        let gen = generation
        child.terminationHandler = { [weak self] _ in
            self?.queue.async { self?.exited(generation: gen) }
        }
        do { try child.run() } catch { return fail(.spawnFailed) }
        // The passphrase goes to the child on stdin, once, then the pipe is closed.
        writeAll(LuskoRcloneLaunchPlan.stdinLine(secret), to: stdin.fileHandleForWriting)

        process = child
        trackedPID = child.processIdentifier
        adopted = false
        store.update {
            $0.rcdPID = child.processIdentifier
            $0.socket = paths.socket
            $0.rcUser = user
            $0.rcPass = pass
        }

        let probe = LuskoUnixSocketTransport(socketPath: paths.socket, user: user, password: pass, timeout: 1)
        let end = Date().addingTimeInterval(tuning.startDeadline)
        while Date() < end, child.isRunning {
            if (try? probe.send(LuskoRcRequest(.version))) != nil {
                transport = LuskoUnixSocketTransport(socketPath: paths.socket, user: user, password: pass,
                                                     timeout: tuning.pingTimeout)
                setState(.ready)
                startHealthTimer()
                return .success(transport!)
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        // Not answering in time, or it died. The exit handler does the crash accounting
        // (it runs right after this call, on this queue) and schedules the retry.
        setState(.unavailable(.startTimeout))
        if child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
        return .failure(.unavailable(.startTimeout))
    }

    // MARK: Files

    private func prepareDirectories() -> Bool {
        let directories = [paths.supportDirectory, paths.temporaryDirectory, paths.rcloneCacheDirectory,
                           paths.logDirectory, paths.vfsCacheRoot, paths.nfsHandleRoot]
        for directory in directories {
            do {
                try FileManager.default.createDirectory(
                    atPath: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch { return false }
            var info = stat()
            guard lstat(directory, &info) == 0,
                  (info.st_mode & S_IFMT) == S_IFDIR,        // a directory, not a symlink to one
                  info.st_uid == getuid() else { return false }
            guard chmod(directory, 0o700) == 0 else { return false }
        }
        return true
    }

    /// nil when the config is ready (encrypted, 0600). Otherwise the refusal.
    private func prepareConfig(helperPath: String, passphrase: Data) -> LuskoRcloneUnavailableReason? {
        let file = paths.configFile
        var info = stat()
        if lstat(file, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else { return .invalidConfigFile }
            guard chmod(file, 0o600) == 0 else { return .invalidConfigFile }
            let text = String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self)
            switch LuskoCloudConfigFile.classify(text) {
            case .encrypted: return nil
            case .plaintext: return .unencryptedConfig          // never overwritten
            case .empty:     break
            }
        } else if errno != ENOENT {
            return .invalidConfigFile
        }
        guard initialiseConfig(helperPath: helperPath, passphrase: passphrase) else { return .configInitFailed }
        guard chmod(file, 0o600) == 0 else { return .configInitFailed }
        let written = String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self)
        return LuskoCloudConfigFile.classify(written) == .encrypted ? nil : .configInitFailed
    }

    /// `lusko-rclone config encryption set`, passphrase and confirmation on stdin.
    private func initialiseConfig(helperPath: String, passphrase: Data) -> Bool {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: helperPath)
        child.arguments = LuskoRcloneLaunchPlan.configInitArguments(paths: paths)
        child.environment = LuskoRcloneLaunchPlan.configInitEnvironment(paths: paths)
        child.currentDirectoryURL = URL(fileURLWithPath: paths.supportDirectory)
        let stdin = Pipe()
        child.standardInput = stdin
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in done.signal() }
        do { try child.run() } catch { return false }
        writeAll(LuskoRcloneLaunchPlan.configInitStdin(passphrase), to: stdin.fileHandleForWriting)
        if done.wait(timeout: .now() + 5) == .timedOut {
            _ = kill(child.processIdentifier, SIGKILL)
            _ = done.wait(timeout: .now() + 1)
            return false
        }
        return child.terminationStatus == 0
    }

    // MARK: Exit, health, retry

    private func exited(generation gen: Int) {
        guard gen == generation else { return }     // stale, or an exit we asked for
        stopMonitors()
        process = nil
        trackedPID = nil
        transport = nil
        adopted = false
        store.update { $0.rcdPID = nil; $0.socket = nil; $0.rcUser = nil; $0.rcPass = nil }
        crashes = LuskoRcloneSupervisorPolicy.recordCrash(previous: crashes, now: Date())
        switch LuskoRcloneSupervisorPolicy.nextStep(crashes: crashes) {
        case .park:
            setState(.parked)
        case .restart(let delay):
            setState(.restarting)
            let item = DispatchWorkItem { [weak self] in self?.retryFired() }
            retryItem = item
            queue.asyncAfter(deadline: .now() + tuning.retryDelay(delay), execute: item)
        }
    }

    private func retryFired() {
        retryItem = nil
        guard currentState == .restarting else { return }
        _ = startLocked()
    }

    private func startHealthTimer() {
        stopHealthTimer()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + tuning.healthInterval, repeating: tuning.healthInterval)
        timer.setEventHandler { [weak self] in self?.healthCheck() }
        healthTimer = timer
        timer.resume()
    }

    private func stopHealthTimer() {
        healthTimer?.cancel()
        healthTimer = nil
    }

    private func stopMonitors() {
        stopHealthTimer()
        exitSource?.cancel()
        exitSource = nil
    }

    /// A rcd that does not answer is killed; the exit handler restarts it.
    private func healthCheck() {
        guard currentState == .ready, let transport, let pid = trackedPID else { return }
        if (try? transport.send(LuskoRcRequest(.version))) == nil {
            signalVerified(pid, SIGKILL)
        }
    }

    // MARK: Orphan

    private func expectation(forPID pid: Int32, helperPath: String) -> LuskoRcloneSupervisorPolicy.OrphanExpectation {
        LuskoRcloneLaunchPlan.orphanExpectation(
            paths: paths, recordedPID: pid, ourUID: uid,
            resolvedHelperPath: LuskoProcessInspector.resolved(helperPath))
    }

    /// The only gate in front of a signal to a process we did not just spawn.
    private func isOurs(_ pid: Int32) -> Bool {
        guard case .available(let helperPath) = helper, let facts = inspect(pid) else { return false }
        return LuskoRcloneSupervisorPolicy.decideOrphan(facts, expecting: expectation(forPID: pid, helperPath: helperPath)) == .adopt
    }

    private func signalVerified(_ pid: Int32, _ signal: Int32) {
        guard isOurs(pid) else { return }
        _ = kill(pid, signal)
    }

    private func clearRecordedProcess() {
        guard FileManager.default.fileExists(atPath: paths.stateFile) else { return }
        store.update { $0.rcdPID = nil; $0.socket = nil; $0.rcUser = nil; $0.rcPass = nil }
    }

    private func reconcileLocked() -> OrphanOutcome {
        reconciled = true
        if trackedPID != nil { return .none }
        guard let recorded = store.load(), let pid = recorded.rcdPID else { return .none }
        guard case .available(let helperPath) = helper else {
            // No bundled helper, so nothing we could have started is running. The record is stale.
            clearRecordedProcess()
            return .none
        }
        guard let facts = inspect(pid) else { clearRecordedProcess(); return .none }
        let decision = LuskoRcloneSupervisorPolicy.decideOrphan(
            facts, expecting: expectation(forPID: pid, helperPath: helperPath))
        guard decision == .adopt else {
            // Not ours (a recycled pid, another app's rcd). Never signalled; the stale record goes.
            clearRecordedProcess()
            return .foreignIgnored(pid: pid)
        }
        if let user = recorded.rcUser, let pass = recorded.rcPass {
            let probe = LuskoUnixSocketTransport(socketPath: paths.socket, user: user, password: pass, timeout: 1.5)
            if (try? probe.send(LuskoRcRequest(.version))) != nil {
                adopt(pid: pid, user: user, pass: pass)
                return .adopted(pid: pid)
            }
        }
        // Ours, but not answering. Ending it is safe only if no mount depends on it.
        if recorded.mounts.isEmpty {
            terminateVerified(pid)
            unlink(paths.socket)
            clearRecordedProcess()
            return .terminated(pid: pid)
        }
        setState(.unavailable(.orphanUnresponsive))
        return .unresponsive(pid: pid)
    }

    private func adopt(pid: Int32, user: String, pass: String) {
        generation += 1
        let gen = generation
        trackedPID = pid
        adopted = true
        process = nil
        transport = LuskoUnixSocketTransport(socketPath: paths.socket, user: user, password: pass,
                                             timeout: tuning.pingTimeout)
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler { [weak self] in self?.exited(generation: gen) }
        exitSource = source
        source.resume()
        setState(.ready)
        startHealthTimer()
        if !LuskoProcessInspector.isAlive(pid: pid) { exited(generation: gen) }
    }

    private func terminateVerified(_ pid: Int32) {
        signalVerified(pid, SIGTERM)
        if !waitForExit(pid, tuning.termWait) { signalVerified(pid, SIGKILL); _ = waitForExit(pid, tuning.killWait) }
    }

    // MARK: Stop

    private func stopLocked(force: Bool) -> StopOutcome {
        if !reconciled { _ = reconcileLocked() }
        retryItem?.cancel(); retryItem = nil
        guard let pid = trackedPID else {
            if case .restarting = currentState { setState(.stopped) }
            return .notRunning
        }
        if !force, let recorded = store.load(),
           LuskoCloudShutdownPolicy.mountsBlockStop(recorded: recorded.mounts, mountTable: mountTable()) {
            return .refusedMountsLive
        }
        generation += 1                     // the exit that follows is ours, not a crash
        stopMonitors()
        _ = try? transport?.withTimeout(1.5).send(LuskoRcRequest(.quit))
        if !waitForExit(pid, tuning.quitWait) {
            terminateVerified(pid)
        }
        unlink(paths.socket)
        clearRecordedProcess()
        process = nil
        trackedPID = nil
        transport = nil
        adopted = false
        setState(.stopped)
        return .stopped
    }

    private func waitForExit(_ pid: Int32, _ seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if !LuskoProcessInspector.isAlive(pid: pid) { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return !LuskoProcessInspector.isAlive(pid: pid)
    }

    // MARK: Small helpers

    private func setState(_ new: LuskoRcloneState) {
        guard new != currentState else { return }
        currentState = new
        onStateChange?(new)
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Writes all of `data` to a pipe and closes it. SIGPIPE is turned into EPIPE for
    /// this descriptor, so a child that died early cannot kill Lusko.
    private func writeAll(_ data: Data, to handle: FileHandle) {
        let fd = handle.fileDescriptor
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        var written = 0
        data.withUnsafeBytes { buffer in
            while written < data.count {
                let n = write(fd, buffer.baseAddress! + written, data.count - written)
                if n < 0 { if errno == EINTR { continue }; return }
                written += n
            }
        }
        try? handle.close()
    }
}
