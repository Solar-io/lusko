// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. Runs one child process and can stop the WHOLE TREE (docs/lusko/WPI-DOWNLOADER.md §3.1,
// LuskoDLEngine). yt-dlp starts ffmpeg to merge and convert, so signalling only the process we
// launched leaves an ffmpeg writing into the destination folder after the user pressed Cancel.
//
// The child is started with `posix_spawn` in its own process group (`POSIX_SPAWN_SETPGROUP`, group
// = the child's pid), and cancellation is `killpg`: SIGTERM first, SIGKILL after a grace period.
// `POSIX_SPAWN_CLOEXEC_DEFAULT` means the child inherits only stdin (/dev/null), stdout and stderr,
// never one of Lusko's own descriptors. The environment is passed explicitly and is minimal.
//
// Output is read on two background threads (stdout by line, stderr kept as a bounded tail), so a
// chatty child can never fill a pipe and stall.
//
// TEST-LINKED. The tests run a real fake child script through this (Tests/LuskoDLTests.swift).

import Foundation

/// Cancel switch for one run. Safe to call from any thread, before or after the child exists.
final class LuskoDLProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var cancelled = false
    private var finished = false
    private let grace: TimeInterval

    init(grace: TimeInterval = 2) { self.grace = grace }

    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    fileprivate func attach(pid: pid_t) {
        lock.lock()
        self.pid = pid
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled { terminateGroup(pid) }
    }

    fileprivate func markFinished() {
        lock.lock(); finished = true; lock.unlock()
    }

    /// Stop the child and everything it started.
    func cancel() {
        lock.lock()
        cancelled = true
        let target = pid
        let done = finished
        lock.unlock()
        if target > 0, !done { terminateGroup(target) }
    }

    private func terminateGroup(_ group: pid_t) {
        killpg(group, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            guard let self else { return }
            self.lock.lock(); let done = self.finished; self.lock.unlock()
            if !done { killpg(group, SIGKILL) }
        }
    }

    /// After the leader is reaped: kill whatever of its group is left (an ffmpeg that outlived it, or
    /// a grandchild still holding our pipes open). ESRCH when the group is already empty.
    fileprivate func sweepGroup(_ group: pid_t) {
        killpg(group, SIGKILL)
    }
}

struct LuskoDLProcessResult: Sendable {
    enum Termination: Equatable, Sendable {
        case exited(Int32)
        case signaled(Int32)
        case launchFailed(Int32)
    }
    var termination: Termination
    var cancelled: Bool
    var timedOut: Bool
    /// Whole stdout, only when the caller asked for it (the probe's JSON).
    var stdout: Data
    /// The last part of stderr, bounded.
    var stderrTail: String

    var succeeded: Bool { termination == .exited(0) && !cancelled && !timedOut }
}

/// What to do about a download child that outlived a Lusko that was killed (`kill -9`, crash,
/// power loss). Its pid was written to the queue file when it started. The pid is signalled ONLY if
/// the live process at that pid is still our executable, because pids are reused.
enum LuskoDLOrphan {
    /// True when a process group was signalled.
    @discardableResult
    static func reap(pid: Int32, expectedExecutable: String) -> Bool {
        guard pid > 1 else { return false }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return false }
        let running = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
        let expected = URL(fileURLWithPath: expectedExecutable).resolvingSymlinksInPath().path
        guard running == expected else { return false }
        killpg(pid, SIGKILL)
        return true
    }
}

enum LuskoDLProcessRunner {
    static let stderrLimit = 64 * 1024

    /// The environment every child gets. No inherited secrets, no PATH beyond the system's.
    static func minimalEnvironment(home: String = NSHomeDirectory()) -> [String: String] {
        ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
         "TMPDIR": NSTemporaryDirectory(), "PYTHONUNBUFFERED": "1"]
    }

    /// Blocking run. Call from a background queue (the async wrapper below does).
    static func runBlocking(executable: String, arguments: [String],
                            environment: [String: String] = minimalEnvironment(),
                            handle: LuskoDLProcessHandle,
                            captureStdout: Bool = false,
                            timeout: TimeInterval? = nil,
                            onSpawn: @escaping @Sendable (Int32) -> Void = { _ in },
                            onStdoutLine: @escaping @Sendable (String) -> Void = { _ in }) -> LuskoDLProcessResult {
        var outPipe: [Int32] = [0, 0]
        var errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
            return LuskoDLProcessResult(termination: .launchFailed(errno), cancelled: false, timedOut: false,
                                        stdout: Data(), stderrTail: "")
        }
        for fd in outPipe + errPipe { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(outPipe[1]); close(errPipe[1])
        guard status == 0 else {
            close(outPipe[0]); close(errPipe[0])
            return LuskoDLProcessResult(termination: .launchFailed(status), cancelled: false, timedOut: false,
                                        stdout: Data(), stderrTail: "")
        }
        handle.attach(pid: pid)
        onSpawn(pid)

        let timedOut = TimeoutFlag()
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                timedOut.set()
                handle.cancel()
            }
        }

        let readers = DispatchGroup()
        let outCollector = OutputCollector(keepAll: captureStdout, limit: .max)
        let errCollector = OutputCollector(keepAll: true, limit: stderrLimit)
        readers.enter()
        DispatchQueue.global().async {
            drain(fd: outPipe[0], into: outCollector, onLine: onStdoutLine)
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global().async {
            drain(fd: errPipe[0], into: errCollector, onLine: { _ in })
            readers.leave()
        }

        var waitStatus: Int32 = 0
        while waitpid(pid, &waitStatus, 0) == -1 && errno == EINTR {}
        handle.sweepGroup(pid)
        handle.markFinished()
        // The group's other members (an ffmpeg we killed) close the pipes when they die.
        readers.wait()
        close(outPipe[0]); close(errPipe[0])

        let termination: LuskoDLProcessResult.Termination
        if (waitStatus & 0x7f) == 0 {
            termination = .exited((waitStatus >> 8) & 0xff)
        } else {
            termination = .signaled(waitStatus & 0x7f)
        }
        return LuskoDLProcessResult(termination: termination,
                                    cancelled: handle.wasCancelled && !timedOut.isSet,
                                    timedOut: timedOut.isSet,
                                    stdout: outCollector.data,
                                    stderrTail: String(decoding: errCollector.data, as: UTF8.self))
    }

    /// Async wrapper: Task cancellation stops the child tree.
    static func run(executable: String, arguments: [String],
                    environment: [String: String] = minimalEnvironment(),
                    handle: LuskoDLProcessHandle = LuskoDLProcessHandle(),
                    captureStdout: Bool = false,
                    timeout: TimeInterval? = nil,
                    onSpawn: @escaping @Sendable (Int32) -> Void = { _ in },
                    onStdoutLine: @escaping @Sendable (String) -> Void = { _ in }) async -> LuskoDLProcessResult {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: runBlocking(executable: executable, arguments: arguments,
                                                              environment: environment, handle: handle,
                                                              captureStdout: captureStdout, timeout: timeout,
                                                              onSpawn: onSpawn, onStdoutLine: onStdoutLine))
                }
            }
        } onCancel: {
            handle.cancel()
        }
    }

    // MARK: Pipe reading

    private final class TimeoutFlag: @unchecked Sendable {
        private let lock = NSLock(); private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    private final class OutputCollector: @unchecked Sendable {
        let keepAll: Bool
        let limit: Int
        var data = Data()
        init(keepAll: Bool, limit: Int) { self.keepAll = keepAll; self.limit = limit }
        func append(_ chunk: Data) {
            guard keepAll else { return }
            data.append(chunk)
            if data.count > limit { data = data.suffix(limit) }
        }
    }

    private static func drain(fd: Int32, into collector: OutputCollector, onLine: (String) -> Void) {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            let chunk = Data(buffer[0..<n])
            collector.append(chunk)
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                onLine(String(decoding: line, as: UTF8.self))
                pending = Data(pending[(newline + 1)...])
            }
        }
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
    }
}
