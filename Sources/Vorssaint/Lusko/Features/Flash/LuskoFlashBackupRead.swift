// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §1 "Channels", §2.2). The app's side of the root
// tool's `read` mode: launch `sudo -k -A … lusko-flash read --source …` with the SAME argv rules as a
// write (`FlashElevation.argv(helperPath:read:)`), take the drive's bytes from the tool's STDOUT
// into a `BackupRawWriter`, and take the JSON events from its STDERR (write/clone use the opposite
// arrangement). sudo's own stderr text is ignored: only lines that start `{"v":2,` are events.
//
// `BackupReadLaunching` is the seam: the real one spawns the process; the tests launch a stand-in
// that produces a known byte stream and a known event stream. Foundation only.

import Darwin
import Foundation

// MARK: - Process seam

protocol BackupReadProcess: AnyObject {
    /// SIGTERM (sudo relays it to the tool).
    func terminate()
    /// Blocks until the process has exited and both of its streams have been delivered.
    func waitForExit() -> Int32
    /// The last few KB of unrecognised stderr (sudo's own diagnostics).
    var stderrTail: String { get }
}

protocol BackupReadLaunching {
    /// `onData` receives the stdout bytes, in order, on a background thread; it returns false to stop
    /// the read (the process is terminated and the rest of the stream is discarded). `onEventLine` gets
    /// each complete stderr line.
    func launch(argv: [String], environment: [String: String],
                onData: @escaping (UnsafeRawBufferPointer) -> Bool,
                onEventLine: @escaping (String) -> Void) throws -> BackupReadProcess
}

/// Spawns the real process: stdin is /dev/null, stdout and stderr are pipes.
final class BackupReadSystemLauncher: BackupReadLaunching {
    func launch(argv: [String], environment: [String: String],
                onData: @escaping (UnsafeRawBufferPointer) -> Bool,
                onEventLine: @escaping (String) -> Void) throws -> BackupReadProcess {
        guard let executable = argv.first else { throw FlashSessionError.launchFailed("empty command") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(argv.dropFirst())
        process.environment = environment
        let stdout = Pipe(), stderr = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        let handle = Handle(process: process, stdout: stdout, stderr: stderr, onData: onData, onEventLine: onEventLine)
        do { try process.run() } catch { throw FlashSessionError.launchFailed(error.localizedDescription) }
        // The child owns these ends now; keeping them would hide its death from the readers.
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        handle.startReaders()
        return handle
    }

    private final class Handle: BackupReadProcess {
        let process: Process
        let stdout: Pipe, stderr: Pipe
        let onData: (UnsafeRawBufferPointer) -> Bool
        let onEventLine: (String) -> Void
        private let lock = NSLock()
        private var tail = Data()
        private let readersDone = DispatchGroup()

        init(process: Process, stdout: Pipe, stderr: Pipe, onData: @escaping (UnsafeRawBufferPointer) -> Bool,
             onEventLine: @escaping (String) -> Void) {
            self.process = process; self.stdout = stdout; self.stderr = stderr
            self.onData = onData; self.onEventLine = onEventLine
        }

        func startReaders() {
            readersDone.enter()
            Thread.detachNewThread { [self] in
                let fd = stdout.fileHandleForReading.fileDescriptor
                let size = 1 << 20
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 4096)
                defer { buffer.deallocate(); readersDone.leave() }
                var stopped = false
                while true {
                    let n = Darwin.read(fd, buffer, size)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    // After a stop the stream is still drained, so the tool never blocks on a full pipe.
                    if !stopped, !onData(UnsafeRawBufferPointer(start: buffer, count: n)) {
                        stopped = true
                        terminate()
                    }
                }
            }
            readersDone.enter()
            Thread.detachNewThread { [self] in
                defer { readersDone.leave() }
                var pending = Data()
                let fd = stderr.fileHandleForReading.fileDescriptor
                var buffer = [UInt8](repeating: 0, count: 4096)
                func deliver(_ line: Data) {
                    let text = String(decoding: line, as: UTF8.self)
                    if text.hasPrefix(FlashJSON.linePrefix) {
                        onEventLine(text)
                    } else {
                        lock.lock()
                        tail.append(line); tail.append(0x0A)
                        if tail.count > 4096 { tail = tail.suffix(4096) }
                        lock.unlock()
                    }
                }
                while true {
                    let n = Darwin.read(fd, &buffer, buffer.count)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    pending.append(buffer, count: n)
                    while let newline = pending.firstIndex(of: 0x0A) {
                        deliver(pending[pending.startIndex..<newline])
                        pending.removeSubrange(pending.startIndex...newline)
                    }
                }
                if !pending.isEmpty { deliver(pending) }
            }
        }

        func terminate() {
            if process.isRunning { kill(process.processIdentifier, SIGTERM) }
        }

        func waitForExit() -> Int32 {
            process.waitUntilExit()
            // A grandchild (the askpass dialog) can keep our stderr open after sudo is gone.
            _ = readersDone.wait(timeout: .now() + 2)
            return process.terminationStatus
        }

        var stderrTail: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: tail, as: UTF8.self)
        }
    }
}

// MARK: - The read

/// Why a read did not produce a complete image.
enum BackupReadFailure: Equatable {
    /// The tool refused or failed; `code` is its `error` event's code ("busy" = the drive could not be
    /// unmounted without force, so the UI offers "Force unmount and retry").
    case tool(code: String, message: String, exit: Int32)
    /// The tool ended without a `result` line (killed, or sudo failed before it ran).
    case noResult(exit: Int32, detail: String)
    /// The password dialog was cancelled or the password was wrong: the tool never started.
    case notAuthorised
    /// The process could not be started at all.
    case launch(String)
    /// Writing the image failed (disk full is `ENOSPC`).
    case writer(BackupRawWriterError)
    /// Free space on the destination fell under the watch threshold; the read was stopped.
    case destinationFull(freeBytes: UInt64)
}

enum BackupReadOutcome: Equatable {
    case complete(BackupRawSummary)
    case cancelled
    case failed(BackupReadFailure)
}

final class BackupReadSession {
    /// The free-space watch: below this the read stops and the partial is deleted (design §2.2).
    static let minimumFreeBytes: UInt64 = 512 << 20
    /// How often (in received bytes) the watch looks at the volume.
    static let watchInterval: UInt64 = 32 << 20

    private let launcher: BackupReadLaunching
    private let helperPath: String
    private let args: FlashReadArgs
    private let driveLabel: String
    private let writer: BackupRawWriter
    private let freeSpace: () -> UInt64?
    private let lock = NSLock()
    private var process: BackupReadProcess?
    private var cancelRequested = false
    private var writerError: BackupRawWriterError?
    private var fullAtBytes: UInt64?
    private var result: (bytes: UInt64, sha256: String)?
    private var toolError: (code: String, message: String)?
    private var sawEvent = false
    private var nextWatch: UInt64 = BackupReadSession.watchInterval
    private var lastReport = Date.distantPast

    /// `freeSpace` reports the free bytes on the volume the partial lives on (nil = unknown, no watch).
    init(helperPath: String, args: FlashReadArgs, driveLabel: String, writer: BackupRawWriter,
         launcher: BackupReadLaunching, freeSpace: @escaping () -> UInt64? = { nil }) {
        self.helperPath = helperPath
        self.args = args
        self.driveLabel = driveLabel
        self.writer = writer
        self.launcher = launcher
        self.freeSpace = freeSpace
    }

    /// Stops the read at any point: before the tool starts it prevents the launch, after, SIGTERM.
    func cancel() {
        lock.lock()
        cancelRequested = true
        let current = process
        lock.unlock()
        current?.terminate()
    }

    /// Runs the whole read and blocks until the tool has exited. `progress` gets (bytes received,
    /// total) at most every 100 ms, and the tool's phase names ("validate", "unmount", "read").
    func run(progress: @escaping (UInt64, UInt64) -> Void = { _, _ in },
             phase: @escaping (String) -> Void = { _ in }) -> BackupReadOutcome {
        lock.lock(); let earlyCancel = cancelRequested; lock.unlock()
        if earlyCancel { writer.abandon(); return .cancelled }

        let total = args.source.mediaBytes
        let argv = FlashElevation.argv(helperPath: helperPath, read: args)
        let environment = FlashElevation.environment(helperPath: helperPath, driveLabel: driveLabel, action: .read)
        let started: BackupReadProcess
        do {
            started = try launcher.launch(argv: argv, environment: environment, onData: { [self] bytes in
                receive(bytes, total: total, progress: progress)
            }, onEventLine: { [self] line in
                handle(line, phase: phase)
            })
        } catch {
            writer.abandon()
            return .failed(.launch("\(error)"))
        }
        lock.lock(); process = started; let cancelledNow = cancelRequested; lock.unlock()
        if cancelledNow { started.terminate() }

        let status = started.waitForExit()
        lock.lock()
        let cancelled = cancelRequested, writerFailure = writerError, full = fullAtBytes
        let finished = result, failure = toolError, helperRan = sawEvent
        lock.unlock()

        if let writerFailure { writer.abandon(); return .failed(.writer(writerFailure)) }
        if let full { writer.abandon(); return .failed(.destinationFull(freeBytes: full)) }
        if cancelled { writer.abandon(); return .cancelled }
        if status != 0 {
            writer.abandon()
            if let failure { return .failed(.tool(code: failure.code, message: failure.message, exit: status)) }
            if !helperRan, Self.looksUnauthorised(started.stderrTail) { return .failed(.notAuthorised) }
            return .failed(.noResult(exit: status, detail: started.stderrTail))
        }
        guard let finished else { writer.abandon(); return .failed(.noResult(exit: status, detail: started.stderrTail)) }
        do {
            return .complete(try writer.finish(mediaBytes: total, toolBytes: finished.bytes, toolSHA256: finished.sha256))
        } catch let error as BackupRawWriterError {
            return .failed(.writer(error))
        } catch {
            return .failed(.writer(.io(EIO)))
        }
    }

    /// sudo's own words for "the password dialog was cancelled / the password was wrong".
    static func looksUnauthorised(_ stderrTail: String) -> Bool {
        let tail = stderrTail.lowercased()
        return ["no password was provided", "a password is required", "incorrect password", "authentication failure"]
            .contains { tail.contains($0) }
    }

    // MARK: stream callbacks (background threads)

    private func receive(_ bytes: UnsafeRawBufferPointer, total: UInt64, progress: (UInt64, UInt64) -> Void) -> Bool {
        lock.lock()
        let stop = cancelRequested || writerError != nil || fullAtBytes != nil
        lock.unlock()
        if stop { return false }
        do {
            try writer.append(bytes)
        } catch {
            lock.lock(); writerError = error as? BackupRawWriterError ?? .io(EIO); lock.unlock()
            return false
        }
        let received = writer.bytesReceived
        if received >= nextWatch {
            nextWatch = received + Self.watchInterval
            if let free = freeSpace(), free < Self.minimumFreeBytes {
                lock.lock(); fullAtBytes = free; lock.unlock()
                return false
            }
        }
        let now = Date()
        if now.timeIntervalSince(lastReport) >= 0.1 {
            lastReport = now
            progress(received, total)
        }
        return true
    }

    private func handle(_ line: String, phase: (String) -> Void) {
        guard let event = FlashJSON.decode(line: line) else { return }
        lock.lock()
        sawEvent = true
        switch event {
        case .readResult(let bytes, let sha): result = (bytes, sha)
        case .error(let code, let message, _): toolError = (code, message)
        default: break
        }
        lock.unlock()
        if case .phase(let name) = event { phase(name) }
    }
}
