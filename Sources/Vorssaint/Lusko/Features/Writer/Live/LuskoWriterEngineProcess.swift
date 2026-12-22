// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3.1, §3.2, §9). Owns the helper process.
//
//   * The helper is the vendored llama.cpp server (Contents/Helpers/lusko-llm), built with HTTPS compiled out, so it
//     cannot download anything. It listens ONLY on a unix socket inside a 0700 directory, with a random API key per
//     launch. It is started with --offline and --log-disable, its stdout goes to /dev/null, its stderr is filtered to REASON lines only
//     (`LuskoWriterEngineLog`: why it stopped or refused, never a request or a reply) in a bounded 0600 file, and its environment is a
//     short fixed list: no typed text can reach a log, and no token can reach the helper.
//   * RELIABILITY (2026-10-26): a circuit breaker (`LuskoWriterEngineHealth`) counts timeouts, bad replies and refused connections;
//     two in a row make the engine report "not ready" for 30 s (every caller then runs rules only, instantly), restart the helper, and
//     probe it once before trusting it again. The helper is also recycled while idle before the call count where it was measured to fail.
//   * Launched lazily (`prewarm`), unloaded after the idle time, restarted with backoff, faulted after three crashes
//     in ten minutes. The decisions are LuskoWriterEngineLifecycle's; this file performs them.
//   * FAIL-OPEN: `complete` returns .failed(.unavailable) at once when the engine is not ready, and starts it in the
//     background. It never waits for a cold start and never blocks past its timeout.
//
// The wire is raw AF_UNIX + HTTP/1.1 (LuskoWriterEngineWire). Network.framework's NWEndpoint.unix is asynchronous;
// Writer's callers are synchronous and time-boxed, so a blocking socket with a deadline is the smaller design.

import AppKit
import Foundation

final class LuskoWriterEngineProcess: LuskoWriterCompleting {
    struct Status: Equatable {
        var state: String
        var pid: Int32?
        var rssBytes: UInt64?
        /// Launch to /health 200 of the most recent start, ms.
        var coldStartMs: Int?
        /// Wall time of the most recent job that returned text, ms.
        var lastJobMs: Int?
    }

    /// Where a dev build or a test points at a helper that is not inside a bundle.
    static let helperOverrideEnvironment = "LUSKO_WRITER_HELPER"
    static let helperRelativePath = "Contents/Helpers/lusko-llm"

    /// The override is honoured by the DEVELOPER build only (`LuskoWriterHelperResolution`): a release build never reads it, so nothing in a
    /// person's environment can swap the helper (the test-only stub engine is reached this way).
    static func bundledHelper() -> URL? {
        LuskoWriterHelperResolution.resolve(
            override: ProcessInfo.processInfo.environment[helperOverrideEnvironment], bundleIdentifier: Bundle.main.bundleIdentifier,
            bundled: Bundle.main.bundleURL.appendingPathComponent(helperRelativePath),
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    /// The running helper is not the bundled one (the developer-build override): reported in `writer status` so no result can pass a stub
    /// off as the model.
    var usesHelperOverride: Bool {
        guard let helper else { return false }
        return helper.path != Bundle.main.bundleURL.appendingPathComponent(Self.helperRelativePath).path
    }

    /// For `writer status`: the breaker is open right now, and how often it has tripped.
    var breakerStatus: (open: Bool, trips: Int) { lock.withLock { (health.isOpen(now: now()), health.trips) } }

    private let helper: URL?
    private let modelFile: URL
    /// The vision projector, when the model has one (`--mmproj`). Its presence is what lets Strike take pictures.
    private let projectorFile: URL?
    private let contextTokens: Int
    private let queue = DispatchQueue(label: "cloud.noet.lusko.writer.engine")
    private let lock = NSLock()
    private var lifecycle: LuskoWriterEngineLifecycle
    private var process: Process?
    private var socketDirectory: URL?
    private var apiKey = ""
    private var timer: DispatchSourceTimer?
    private var launchedAt: TimeInterval?
    private var coldStartMs: Int?
    private var lastJobMs: Int?
    private var observers = [NSObjectProtocol]()
    private var health = LuskoWriterEngineHealth()
    /// Set while a restart (breaker trip, recycle) waits for the old helper to exit; the exit then starts the new one.
    private var relaunchAfterExit = false
    private let logURL: URL?
    /// The timeline file (restarts and breaker trips, as reason codes).
    var eventLog: LuskoWriterEventLog?
    private var stderrBuffer = Data()
    /// The supervisor that ends the helper if this app dies (see `LuskoWriterWatchdog`).
    private var watchdog: Process?
    /// Helpers (and socket folders) left by an app that died, ended at launch. Reported in `writer status`.
    nonisolated(unsafe) static var orphansReaped = 0

    /// Whether this engine can read pictures: it was started with a vision projector. Strike's provider asks this before sending one.
    var acceptsImages: Bool { projectorFile != nil }

    init(helper: URL? = LuskoWriterEngineProcess.bundledHelper(), modelFile: URL, projectorFile: URL? = nil, modelPresent: Bool,
         idleSeconds: TimeInterval? = LuskoWriterEngineLifecycle.defaultIdleSeconds, contextTokens: Int = 4096, logURL: URL? = nil) {
        self.helper = helper
        self.modelFile = modelFile
        self.projectorFile = projectorFile
        self.contextTokens = contextTokens
        self.logURL = logURL
        lifecycle = LuskoWriterEngineLifecycle(modelPresent: modelPresent && helper != nil, idleSeconds: idleSeconds)
        if let helper { Self.reapOrphans(helper: helper) }
        installObservers()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        stop()
    }

    private func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// WPW-8: the "unload after" setting. Takes effect on the next idle tick; nil keeps the model loaded.
    func setIdleSeconds(_ seconds: TimeInterval?) {
        lock.withLock { lifecycle.idleSeconds = seconds }
    }

    var isAvailable: Bool { helper != nil && FileManager.default.fileExists(atPath: modelFile.path) }

    // MARK: control

    /// Start the engine in the background if it is stopped. Cheap and idempotent; called on the first key in an active app.
    func prewarm() {
        let action = lock.withLock { lifecycle.want(now: now()) }
        perform(action)
    }

    /// For the CLI: start and wait until `/health` answers (or `timeout`). Returns the seconds it took, or nil.
    func startAndWait(timeout: TimeInterval) -> TimeInterval? {
        let started = now()
        prewarm()
        while now() - started < timeout {
            if lock.withLock({ lifecycle.canServe }) { return now() - started }
            if lock.withLock({ lifecycle.state == .faulted || lifecycle.state == .noModel }) { return nil }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return nil
    }

    /// Stop now (sleep, lock, quit, Writer switched off). The model is released with the process.
    func stop() {
        let action = lock.withLock { lifecycle.stopNow(now: now()) }
        perform(action)
        if action == .terminate { waitForExit(timeout: 3) }
    }

    func clearFault() {
        lock.withLock { lifecycle.clearFault(now: now(), modelPresent: isAvailable) }
    }

    func status() -> Status {
        let (state, pid, cold, job) = lock.withLock { (lifecycle.state, process?.processIdentifier, coldStartMs, lastJobMs) }
        let label: String
        switch state {
        case .noModel: label = helper == nil ? "engine unavailable (no helper)" : "no model"
        case .stopped: label = "stopped"
        case .starting: label = "starting"
        case .ready: label = "ready"
        case .stopping: label = "stopping"
        case .faulted: label = "faulted"
        }
        return Status(state: label, pid: pid, rssBytes: pid.flatMap { Self.residentBytes(of: $0) },
                      coldStartMs: cold, lastJobMs: job)
    }

    var processID: Int32? { lock.withLock { process?.processIdentifier } }

    /// The engine can answer right now (WPW-5). The Return path asks this and never waits for a cold start. A tripped breaker says no.
    var isReady: Bool { lock.withLock { lifecycle.canServe && !health.isOpen(now: now()) } }

    /// Counts only, for `writer status`: breaker trips, failures by kind, calls since the helper started.
    var healthSummary: (trips: Int, failures: [String: Int], callsSinceStart: Int) {
        lock.withLock { (health.trips, health.failures, health.callsSinceStart) }
    }

    // MARK: LuskoWriterCompleting

    func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
        chat(body: LuskoWriterEngineWire.chatBody(request), timeout: timeout)
    }

    /// One chat-completions call with a ready-made body: the path Strike's own jobs take (`complete`) and the one the Clipboard Organizer's AI takes
    /// (`LuskoWriterStrikeBridge`, which starts the engine and waits first). Same lifecycle use, same breaker, same fail-open when the engine is not ready.
    func chat(body: Data, timeout: TimeInterval, onCutOff: () -> Void = {}) -> LuskoWriterCompletionResult {
        let ready = lock.withLock { () -> Bool in
            if lifecycle.canServe { lifecycle.used(now: now()); return true }
            return false
        }
        guard ready else {
            prewarm()                        // never wait for a cold start
            return .failed(.unavailable)
        }
        // The breaker: a helper that has just failed twice is not asked again until its pause is over (then once, as a probe).
        guard lock.withLock({ health.allows(now: now()) }) else { return .failed(.unavailable) }
        guard let directory = lock.withLock({ socketDirectory }) else { return .failed(.unavailable) }
        let key = lock.withLock { apiKey }
        let jobStart = now()
        let http = LuskoWriterEngineWire.httpRequest(method: "POST", path: "/v1/chat/completions", body: body, apiKey: key)
        let result: LuskoWriterCompletionResult
        let outcome: LuskoWriterEngineHealth.Outcome
        switch LuskoWriterUnixSocket.exchange(socketPath: directory.appendingPathComponent("engine.sock").path, request: http, timeout: timeout) {
        case .timedOut:
            result = .failed(.timeout)
            outcome = .timeout
        case .failed:
            result = .failed(.unavailable)
            outcome = .transport
        case .response(let response):
            if response.status == 200, let content = LuskoWriterEngineWire.content(fromChat: response.body) {
                lock.withLock { lastJobMs = Int(((now() - jobStart) * 1000).rounded()) }
                if LuskoWriterEngineWire.cutOff(fromChat: response.body) { onCutOff() }
                result = .text(content)
                outcome = .success
            } else {
                result = .failed(.badResponse)
                outcome = .badReply
            }
        }
        let action = lock.withLock { health.record(outcome, now: now()) }
        if action == .restart { restartHelper(reason: "breaker tripped after \(outcome)") }
        return result
    }

    /// A clean restart: the old helper is stopped the ordinary way (not a crash, so the lifecycle's crash limit is untouched) and the exit
    /// starts the new one. Used by the breaker and by the idle recycle.
    private func restartHelper(reason: String) {
        appendLog(["engine restart: \(reason)"])
        eventLog?.record(.init(kind: "engine", outcome: "restart", note: reason.replacingOccurrences(of: " ", with: "_")))
        let action = lock.withLock { () -> LuskoWriterEngineLifecycle.Action in
            relaunchAfterExit = true
            return lifecycle.stopNow(now: now())
        }
        if action == .none {
            // Nothing running to stop: just ask for one.
            lock.withLock { relaunchAfterExit = false }
            prewarm()
        } else {
            perform(action)
        }
    }

    // MARK: the log (reason lines only)

    private func appendLog(_ lines: [String]) {
        guard let logURL, !lines.isEmpty else { return }
        let clean = lines.compactMap { LuskoWriterEngineLog.reasonLine($0) }
        guard !clean.isEmpty else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let existing = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        let text = LuskoWriterEngineLog.appending(clean.map { "\(stamp) \($0)" }, to: existing)
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = text.data(using: .utf8) {
            try? data.write(to: logURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logURL.path)
        }
    }

    /// The helper's stderr, a chunk at a time: whole lines go through the reason filter, a partial line waits for the rest.
    private func handleStderr(_ chunk: Data) {
        queue.async { [self] in
            stderrBuffer.append(chunk)
            if stderrBuffer.count > 64 * 1024 { stderrBuffer.removeFirst(stderrBuffer.count - 64 * 1024) }
            var lines = [String]()
            while let newline = stderrBuffer.firstIndex(of: 10) {
                lines.append(String(decoding: stderrBuffer[stderrBuffer.startIndex..<newline], as: UTF8.self))
                stderrBuffer.removeSubrange(stderrBuffer.startIndex...newline)
            }
            appendLog(lines)
        }
    }

    // MARK: performing lifecycle actions

    private func perform(_ action: LuskoWriterEngineLifecycle.Action) {
        switch action {
        case .none: return
        case .launch: queue.async { self.launch() }
        case .terminate: lock.withLock { process }?.terminate()
        case .kill: if let pid = processID { Foundation.kill(pid, SIGKILL) }
        }
    }

    private func launch() {
        guard let helper else { return }
        // Never two model processes for one app instance.
        if lock.withLock({ process?.isRunning == true }) { return }
        guard let directory = Self.makeSocketDirectory() else { return failLaunch() }
        let key = Self.randomKey()
        let child = Process()
        child.executableURL = helper
        child.arguments = LuskoWriterEngineArguments.arguments(
            modelPath: modelFile.path, socketPath: directory.appendingPathComponent("engine.sock").path, apiKey: key,
            contextTokens: contextTokens, projectorPath: projectorFile?.path)
        // A fixed environment: nothing inherited, so no HF token or proxy setting reaches the helper.
        child.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        if logURL != nil {
            let pipe = Pipe()
            child.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil } else { self?.handleStderr(data) }
            }
        } else {
            child.standardError = FileHandle.nullDevice
        }
        child.terminationHandler = { [weak self] finished in
            self?.queue.async { self?.didExit(finished, directory: directory) }
        }
        lock.withLock { socketDirectory = directory; apiKey = key; process = child; launchedAt = now(); health.helperStarted() }
        do { try child.run() } catch {
            lock.withLock { process = nil }
            try? FileManager.default.removeItem(at: directory)
            return failLaunch()
        }
        startWatchdog(helperPID: child.processIdentifier)
        startTimerIfNeeded()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.pollHealth(child: child, directory: directory, key: key) }
    }

    /// One model process per app instance, and none after the app is gone: a `/bin/sh` loop beside the helper ends it when this process dies.
    private func startWatchdog(helperPID: Int32) {
        let dog = Process()
        dog.executableURL = URL(fileURLWithPath: "/bin/sh")
        dog.arguments = LuskoWriterWatchdog.arguments(appPID: ProcessInfo.processInfo.processIdentifier, helperPID: helperPID)
        dog.standardInput = FileHandle.nullDevice
        dog.standardOutput = FileHandle.nullDevice
        dog.standardError = FileHandle.nullDevice
        dog.environment = ["PATH": "/usr/bin:/bin"]
        do { try dog.run() } catch { return }
        lock.withLock {
            watchdog?.terminate()
            watchdog = dog
        }
    }

    private func failLaunch() {
        lock.withLock { lifecycle.processExited(now: now()) }
    }

    /// Polls /health until it answers 200, the child dies, or the lifecycle gives up on the start.
    private func pollHealth(child: Process, directory: URL, key: String) {
        let socket = directory.appendingPathComponent("engine.sock").path
        let http = LuskoWriterEngineWire.httpRequest(method: "GET", path: "/health", body: nil, apiKey: key)
        let started = now()
        while child.isRunning, now() - started < LuskoWriterEngineLifecycle.startTimeout {
            if case .response(let r) = LuskoWriterUnixSocket.exchange(socketPath: socket, request: http, timeout: 0.25), r.status == 200 {
                lock.withLock {
                    lifecycle.becameHealthy(now: now())
                    if let launchedAt { coldStartMs = Int(((now() - launchedAt) * 1000).rounded()) }
                }
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    private func didExit(_ finished: Process, directory: URL) {
        try? FileManager.default.removeItem(at: directory)
        let relaunch = lock.withLock { () -> Bool in
            if process === finished { process = nil; socketDirectory = nil; apiKey = ""; watchdog?.terminate(); watchdog = nil }
            lifecycle.processExited(now: now())
            let again = relaunchAfterExit
            relaunchAfterExit = false
            return again
        }
        if relaunch { prewarm() }
    }

    private func waitForExit(timeout: TimeInterval) {
        let started = now()
        while now() - started < timeout, let child = lock.withLock({ process }), child.isRunning { Thread.sleep(forTimeInterval: 0.02) }
        if let child = lock.withLock({ process }), child.isRunning { Foundation.kill(child.processIdentifier, SIGKILL) }
    }

    private func startTimerIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + 1, repeating: 1)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let action = self.lock.withLock { self.lifecycle.tick(now: self.now()) }
            self.perform(action)
            // Recycle: past the call count where the helper was measured to fail, and idle, restart it cleanly before it can.
            if self.lock.withLock({ self.lifecycle.canServe && self.health.shouldRecycle(now: self.now()) }) {
                self.restartHelper(reason: "recycled after \(self.healthSummary.callsSinceStart) calls")
            }
        }
        source.resume()
        timer = source
    }

    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.stop() })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                                queue: nil) { [weak self] _ in self?.stop() })
    }

    // MARK: orphans

    /// A helper whose app crashed (or was killed) is still holding 2.8 GB. When an engine object is created, end any copy
    /// of OUR helper whose parent is launchd (pid 1), i.e. one nobody owns any more. A helper that belongs to a live app
    /// or CLI run has that process as its parent and is left alone.
    static func reapOrphans(helper: URL) {
        let target = helper.resolvingSymlinksInPath().path      // proc_pidpath reports the real path (/tmp is /private/tmp)
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        for pid in pids.prefix(Int(max(0, filled))) where pid > 1 {
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let real = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            // Matched by what it is, not by which build started it: a copy left by another build is reaped too. A live parent is never touched.
            if LuskoWriterOrphanRule.shouldReap(path: real, parentPID: Int32(info.pbi_ppid), ourHelperPath: target) {
                Foundation.kill(pid, SIGTERM)
                orphansReaped += 1
            }
        }
        removeStaleSocketDirectories()
    }

    /// `lusko-writer-<8 hex>` (or older `lusko-writer-<8 hex>`) folders in the temporary directory whose socket nobody answers any more.
    static func removeStaleSocketDirectories() {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return }
        for name in names where LuskoWriterOrphanRule.isEngineSocketDirectory(name) {
            let directory = base.appendingPathComponent(name, isDirectory: true)
            let socket = directory.appendingPathComponent("engine.sock").path
            // A live helper answers a connection; only a dead one leaves a socket that refuses.
            if FileManager.default.fileExists(atPath: socket), socketAnswers(socket) { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private static func socketAnswers(_ path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return true }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in for (i, b) in bytes.enumerated() { raw[i] = UInt8(bitPattern: b) } }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return result == 0
    }

    // MARK: socket

    private static func makeSocketDirectory() -> URL? {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let directory = base.appendingPathComponent("lusko-writer-" + String(UUID().uuidString.prefix(8)).lowercased(), isDirectory: true)
        // sockaddr_un.sun_path holds 104 bytes
        guard directory.appendingPathComponent("engine.sock").path.utf8.count < 100 else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return directory
        } catch { return nil }
    }

    private static func randomKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            return UUID().uuidString + UUID().uuidString
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: measurement

    static func residentBytes(of pid: Int32) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return info.pti_resident_size
    }
}
