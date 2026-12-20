// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5 (docs/plans/LUSKO_FLASH_DESIGN.md §2). One flash: launch
// `sudo -k -A … lusko-flash write …` with inherited pipes, stream the decoded image to its stdin,
// parse its JSON-line stdout, cancel with SIGTERM, and turn the exit status into a run record.
//
// There is no filesystem rendezvous: the image reaches the root helper through a pipe the app
// created, so there is no path for root to open. `FlashLaunching` is the seam: the real one spawns
// the process; the tests launch a stand-in script with the same argv and watch the same pipes.
//
// Foundation only.

import Darwin
import Foundation

// MARK: - Process seam

protocol FlashProcessHandle: AnyObject {
    /// Blocking write to the helper's stdin. Throws when the pipe is closed (the helper exited).
    func write(_ bytes: UnsafeRawBufferPointer) throws
    func closeStdin()
    /// SIGTERM. `sudo` relays it to the helper.
    func terminate()
    /// Blocks until the process has exited and all its output has been delivered.
    func waitForExit() -> Int32
    /// The last few KB of stderr (sudo's own diagnostics).
    var stderrTail: String { get }
}

protocol FlashLaunching {
    /// `onLine` is called, on a background thread, once per complete stdout line.
    func launch(argv: [String], environment: [String: String], onLine: @escaping (String) -> Void) throws -> FlashProcessHandle
}

enum FlashSessionError: Error, Equatable {
    case stdinClosed
    case launchFailed(String)
}

/// Spawns a real process with pipes on all three standard streams.
final class FlashSystemLauncher: FlashLaunching {
    func launch(argv: [String], environment: [String: String],
                onLine: @escaping (String) -> Void) throws -> FlashProcessHandle {
        guard let executable = argv.first else { throw FlashSessionError.launchFailed("empty command") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(argv.dropFirst())
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // A write to a pipe whose reader is gone must fail with EPIPE, not kill Lusko with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let handle = SystemHandle(process: process, stdin: stdin, stdout: stdout, stderr: stderr, onLine: onLine)
        do { try process.run() } catch {
            throw FlashSessionError.launchFailed(error.localizedDescription)
        }
        // The child owns these ends now. If the parent kept them open, the helper's death would
        // never reach the writer as EPIPE and never reach the reader as EOF.
        try? stdin.fileHandleForReading.close()
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        handle.startReaders()
        return handle
    }

    private final class SystemHandle: FlashProcessHandle {
        let process: Process
        let stdin: Pipe, stdout: Pipe, stderr: Pipe
        let onLine: (String) -> Void
        private let lock = NSLock()
        private var tail = Data()
        private let readersDone = DispatchGroup()
        private var stdinOpen = true

        init(process: Process, stdin: Pipe, stdout: Pipe, stderr: Pipe, onLine: @escaping (String) -> Void) {
            self.process = process; self.stdin = stdin; self.stdout = stdout; self.stderr = stderr; self.onLine = onLine
        }

        func startReaders() {
            readersDone.enter()
            Thread.detachNewThread { [self] in
                var pending = Data()
                let fd = stdout.fileHandleForReading.fileDescriptor
                var buffer = [UInt8](repeating: 0, count: 16384)
                while true {
                    let n = Darwin.read(fd, &buffer, buffer.count)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    pending.append(buffer, count: n)
                    while let newline = pending.firstIndex(of: 0x0A) {
                        let line = pending[pending.startIndex..<newline]
                        onLine(String(decoding: line, as: UTF8.self))
                        pending.removeSubrange(pending.startIndex...newline)
                    }
                }
                if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
                readersDone.leave()
            }
            readersDone.enter()
            Thread.detachNewThread { [self] in
                let fd = stderr.fileHandleForReading.fileDescriptor
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = Darwin.read(fd, &buffer, buffer.count)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    lock.lock()
                    tail.append(buffer, count: n)
                    if tail.count > 4096 { tail = tail.suffix(4096) }
                    lock.unlock()
                }
                readersDone.leave()
            }
        }

        func write(_ bytes: UnsafeRawBufferPointer) throws {
            let fd = stdin.fileHandleForWriting.fileDescriptor
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress! + offset, bytes.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw FlashSessionError.stdinClosed
                }
                offset += n
            }
        }

        func closeStdin() {
            lock.lock(); defer { lock.unlock() }
            guard stdinOpen else { return }
            stdinOpen = false
            try? stdin.fileHandleForWriting.close()
        }

        func terminate() {
            if process.isRunning { kill(process.processIdentifier, SIGTERM) }
        }

        func waitForExit() -> Int32 {
            process.waitUntilExit()
            // A grandchild (the askpass dialog) can still hold our stderr after sudo is gone; the
            // lines already read are all there will be, so do not wait for it forever.
            _ = readersDone.wait(timeout: .now() + 2)
            return process.terminationStatus
        }

        var stderrTail: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: tail, as: UTF8.self)
        }
    }
}

// MARK: - The job

struct FlashJob: Equatable {
    var plan: FlashSourcePlan
    var args: FlashWriteArgs
    var helperPath: String
    var driveLabel: String
    /// Set for a disk-to-disk clone: the root tool reads the source drive itself, so nothing is streamed to its stdin
    /// and `plan`/`args` only carry placeholders (`args.targets` and `args.size` mirror the clone).
    var clone: FlashCloneArgs? = nil

    /// The elevation dialog's verb: erase for a write, "erase and copy a drive onto it" for a clone.
    var action: FlashAction { clone == nil ? .erase : .clone }

    /// A clone job. The placeholder plan is never read (a clone job streams nothing); `args.size` is the source medium.
    static func clone(_ clone: FlashCloneArgs, helperPath: String, driveLabel: String) -> FlashJob {
        FlashJob(plan: FlashSourcePlan(path: "", kind: .raw, zipEntry: nil),
                 args: FlashWriteArgs(targets: clone.targets, size: clone.source.mediaBytes,
                                      sha256: String(repeating: "0", count: 64), verify: clone.verify,
                                      protocolVersion: clone.protocolVersion, noEject: clone.noEject),
                 helperPath: helperPath, driveLabel: driveLabel, clone: clone)
    }
}

final class FlashSession {
    /// Process-wide: one flash at a time (mirrors AdminShell.prompting).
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

    let job: FlashJob
    private let launcher: FlashLaunching
    private let onEvent: (FlashEvent) -> Void
    private let lock = NSLock()
    private var handle: FlashProcessHandle?
    private var cancelRequested = false
    private var skipRequested = false
    private var lastPhase: String?
    private var lastError: (code: String, message: String, wrote: UInt64)?
    private var result: (written: UInt64, sha256: String, verified: Bool)?
    private var sourceFailure: String?
    private var devices: [FlashDeviceRecord] = []

    init(job: FlashJob, launcher: FlashLaunching, onEvent: @escaping (FlashEvent) -> Void) {
        self.job = job
        self.launcher = launcher
        self.onEvent = onEvent
    }

    /// Cancel at any point. Before the helper starts it prevents the launch; after, SIGTERM.
    func cancel() {
        lock.lock()
        cancelRequested = true
        let current = handle
        lock.unlock()
        current?.terminate()
    }

    /// Stops the helper during validation only. False (and nothing happens) in any other phase.
    @discardableResult
    func skipValidation() -> Bool {
        lock.lock()
        guard lastPhase == "verify", !cancelRequested, !skipRequested else { lock.unlock(); return false }
        skipRequested = true
        let current = handle
        lock.unlock()
        current?.terminate()
        return true
    }

    private func record(_ event: FlashEvent) {
        lock.lock()
        switch event {
        case .phase(let name): lastPhase = name
        case .progress(let phase, _, _): lastPhase = phase
        case .result(let written, let sha, let verified): result = (written, sha, verified)
        case .error(let code, let message, let wrote): lastError = (code, message, wrote)
        case .deviceResult(let dev, let written, let sha, let verified):
            result = (written, sha, verified)
            withDevice(dev) { $0.written = written; $0.sha256 = sha; $0.verified = verified; $0.completed = true }
        case .target(let dev, let state, let code, let message, let wrote):
            switch state {
            case "failed":
                withDevice(dev) { $0.failureCode = code; $0.failureMessage = message; $0.failureWrote = wrote }
            case "notExpanded":
                withDevice(dev) { $0.notExpandedCode = code; $0.notExpandedMessage = message }
            default: break
            }
        case .readResult: break
        }
        lock.unlock()
        onEvent(event)
    }

    /// Caller holds `lock`.
    private func withDevice(_ dev: String, _ body: (inout FlashDeviceRecord) -> Void) {
        if let index = devices.firstIndex(where: { $0.dev == dev }) {
            body(&devices[index])
        } else {
            var record = FlashDeviceRecord(dev: dev)
            body(&record)
            devices.append(record)
        }
    }

    /// Runs the whole flash and blocks until the helper has exited. Call it on a worker thread.
    /// nil means another flash is already running and nothing was started.
    func run() -> FlashRunRecord? {
        guard Self.acquire() else { return nil }
        defer { Self.release() }

        lock.lock(); let cancelledEarly = cancelRequested; lock.unlock()
        func finished(_ status: Int32, _ stderr: String) -> FlashRunRecord {
            lock.lock(); defer { lock.unlock() }
            return FlashRunRecord(exitStatus: status, lastError: lastError, result: result, lastPhase: lastPhase,
                                  cancelRequested: cancelRequested, skipValidationRequested: skipRequested,
                                  imageBytes: job.args.size, stderrTail: stderr, sourceFailure: sourceFailure,
                                  devices: devices)
        }
        if cancelledEarly { return finished(-1, "") }

        let argv = job.clone.map { FlashElevation.argv(helperPath: job.helperPath, clone: $0) }
            ?? FlashElevation.argv(helperPath: job.helperPath, args: job.args)
        let environment = FlashElevation.environment(helperPath: job.helperPath, driveLabel: job.driveLabel, action: job.action)
        let started: FlashProcessHandle
        do {
            started = try launcher.launch(argv: argv, environment: environment) { [weak self] line in
                if let event = FlashJSON.decode(line: line) { self?.record(event) }
            }
        } catch {
            return finished(-1, "\(error)")
        }
        lock.lock(); handle = started; let cancelledNow = cancelRequested; lock.unlock()
        if cancelledNow { started.terminate() }

        // A clone reads its source drive in the tool: there is no image to stream, and the tool never reads stdin.
        if job.clone != nil {
            started.closeStdin()
            let status = started.waitForExit()
            return finished(status, started.stderrTail)
        }

        // Stream the image on its own thread, so a helper that exits (a refusal, a cancelled
        // password dialog) is noticed by waitForExit while the writer is still blocked in write().
        let streamed = DispatchSemaphore(value: 0)
        let plan = job.plan
        Thread.detachNewThread { [self] in
            defer { started.closeStdin(); streamed.signal() }
            do {
                try FlashSourceReader.decode(plan: plan, cancel: { [self] in
                    self.lock.lock(); defer { self.lock.unlock() }
                    return self.cancelRequested
                }, sink: { try started.write($0) })
            } catch FlashSessionError.stdinClosed {
                // The helper is gone; its exit status explains why.
            } catch FlashSourceError.cancelled {
                // The cancel flag is already recorded.
            } catch {
                lock.lock(); sourceFailure = describe(error); lock.unlock()
            }
        }
        let status = started.waitForExit()
        // The helper is gone, so a streamer blocked in write() has already failed with EPIPE.
        streamed.wait()
        return finished(status, started.stderrTail)
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case FlashSourceError.unreadable(let what): return "unreadable (\(what))"
        case FlashSourceError.decoderFailed(let what): return "decoder failed (\(what))"
        default: return "\(error)"
        }
    }
}
