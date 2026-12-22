// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.2 (docs/lusko/PLAN-AI-ORGANIZER.md §2.6 "Runner"). A bounded process runner that
// `BoundedProcessRunner` is not: it has STDIN (the prompt never goes in argv, where any local process can
// read it through `ps`), SEPARATE stdout and stderr, a stdout cap, and it kills the whole PROCESS GROUP on
// timeout or cancel (SIGTERM, then SIGKILL after a grace period), because `claude` may spawn helpers.
//
// The child is spawned with POSIX_SPAWN_SETPGROUP so it leads a group of its own. The exit is watched by a
// dedicated thread blocked in waitpid (not the shared GCD pool, which `BoundedProcessRunner`'s notes explain
// is easy to starve). Test-linked; Foundation and Darwin only.

import Darwin
import Foundation

struct LuskoAIProcessResult: Sendable, Equatable {
    var status: Int32
    var stdout: Data
    var stderr: Data
    var timedOut = false
    var cancelled = false
    var stdoutTruncated = false
    /// errno when the process could not be started at all (ENOENT, EACCES, ...).
    var spawnError: Int32?
}

private final class LuskoAIProcessRun: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()
    private var truncated = false
    private var pid: pid_t = 0
    private var exited = false
    private var timedOut = false
    private var cancelled = false
    /// The read ends. `readabilityHandler` does not retain its handle, so the run must, or the pipe closes under the child.
    var handles: [FileHandle] = []
    private let maxStdout: Int
    private let maxStderr = 256 * 1_024

    init(maxStdout: Int) { self.maxStdout = maxStdout }

    func appendOut(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        let room = max(0, maxStdout - out.count)
        if chunk.count > room { truncated = true }
        if room > 0 { out.append(chunk.prefix(room)) }
    }
    func appendErr(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        let room = max(0, maxStderr - err.count)
        if room > 0 { err.append(chunk.prefix(room)) }
    }
    /// Records the leader's pid. Returns true when a stop (cancel or timeout) was asked for before the child existed:
    /// `terminate` had no group to signal then, so the caller must stop the child now.
    func started(_ pid: pid_t) -> Bool { lock.lock(); defer { lock.unlock() }; self.pid = pid; return cancelled || timedOut }
    func markExited() { lock.lock(); exited = true; lock.unlock() }
    var snapshot: (out: Data, err: Data, truncated: Bool, timedOut: Bool, cancelled: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (out, err, truncated, timedOut, cancelled)
    }

    /// SIGTERM to the group now; SIGKILL after `grace` if the leader has not exited.
    func terminate(timedOut: Bool, grace: TimeInterval) {
        lock.lock()
        let group = pid
        let alreadyGone = exited
        if timedOut { self.timedOut = true } else { cancelled = true }
        lock.unlock()
        guard group > 0, !alreadyGone else { return }
        killpg(group, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) { [self] in
            lock.lock(); let gone = exited; lock.unlock()
            if !gone { killpg(group, SIGKILL) }
        }
    }
}

enum LuskoAIProcess {
    static let killGrace: TimeInterval = 3

    private static let counterLock = NSLock()
    nonisolated(unsafe) private static var started = 0
    /// How many processes this runner has been asked to start. Tests read it to prove a closed gate starts none.
    static var startCount: Int { counterLock.lock(); defer { counterLock.unlock() }; return started }
    private static func noteStart() { counterLock.lock(); started += 1; counterLock.unlock() }

    static func run(_ path: String, arguments: [String], environment: [String: String], currentDirectory: String?,
                    stdin: Data, timeout: TimeInterval, maxStdoutBytes: Int = 4 * 1_024 * 1_024,
                    killGrace: TimeInterval = LuskoAIProcess.killGrace) async -> LuskoAIProcessResult {
        noteStart()
        let run = LuskoAIProcessRun(maxStdout: maxStdoutBytes)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<LuskoAIProcessResult, Never>) in
                start(run, path, arguments, environment, currentDirectory, stdin, timeout, killGrace, continuation)
            }
        } onCancel: {
            run.terminate(timedOut: false, grace: killGrace)
        }
    }

    private static func start(_ run: LuskoAIProcessRun, _ path: String, _ arguments: [String], _ environment: [String: String],
                              _ cwd: String?, _ stdin: Data, _ timeout: TimeInterval, _ grace: TimeInterval,
                              _ continuation: CheckedContinuation<LuskoAIProcessResult, Never>) {
        var inPipe: [Int32] = [0, 0], outPipe: [Int32] = [0, 0], errPipe: [Int32] = [0, 0]
        guard pipe(&inPipe) == 0, pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
            continuation.resume(returning: LuskoAIProcessResult(status: -1, stdout: Data(), stderr: Data(), spawnError: errno))
            return
        }
        // A write to a child that has already exited must be an error, not a SIGPIPE that ends the app.
        _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t(); sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaultSignals = sigset_t(); sigfillset(&defaultSignals); sigdelset(&defaultSignals, SIGKILL); sigdelset(&defaultSignals, SIGSTOP)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], STDERR_FILENO)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }

        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }

        var pid: pid_t = 0
        let spawnStatus = posix_spawn(&pid, path, &actions, &attributes, argv, envp)
        // The parent keeps only its own ends.
        close(inPipe[0]); close(outPipe[1]); close(errPipe[1])
        guard spawnStatus == 0 else {
            close(inPipe[1]); close(outPipe[0]); close(errPipe[0])
            continuation.resume(returning: LuskoAIProcessResult(status: -1, stdout: Data(), stderr: Data(), spawnError: spawnStatus))
            return
        }
        if run.started(pid) {
            // Cancelled while posix_spawn was running: the signal found no group then, so stop it now, not at the timeout.
            run.terminate(timedOut: run.snapshot.timedOut, grace: grace)
        }

        // The prompt: written on a thread of its own so a prompt bigger than the pipe buffer cannot deadlock
        // against a child that writes before it reads.
        let writeFD = inPipe[1]
        Thread.detachNewThread {
            stdin.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = write(writeFD, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                    if n < 0 { if errno == EINTR { continue }; break }
                    offset += n
                }
            }
            close(writeFD)
        }

        let drained = DispatchSemaphore(value: 0)
        func drain(_ fd: Int32, _ sink: @escaping @Sendable (Data) -> Void) {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            run.handles.append(handle)
            handle.readabilityHandler = { h in
                let chunk = h.availableData
                if chunk.isEmpty { h.readabilityHandler = nil; try? h.close(); drained.signal() } else { sink(chunk) }
            }
        }
        drain(outPipe[0]) { run.appendOut($0) }
        drain(errPipe[0]) { run.appendErr($0) }

        if timeout.isFinite {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0, timeout)) { [weak run] in
                run?.terminate(timedOut: true, grace: grace)
            }
        }

        Thread.detachNewThread {
            var raw: Int32 = 0
            while waitpid(pid, &raw, 0) == -1 && errno == EINTR {}
            run.markExited()
            // Anything the leader left behind in its group goes too (a helper it started and forgot).
            killpg(pid, SIGKILL)
            // Give EOF a moment to deliver the tail. A grandchild that kept a pipe open cannot hold us.
            _ = drained.wait(timeout: .now() + 1)
            _ = drained.wait(timeout: .now() + 0.2)
            let s = run.snapshot
            let signal = raw & 0x7f
            let status: Int32 = signal == 0 ? (raw >> 8) & 0xff : 128 + signal
            continuation.resume(returning: LuskoAIProcessResult(status: status, stdout: s.out, stderr: s.err, timedOut: s.timedOut,
                                                                 cancelled: s.cancelled, stdoutTruncated: s.truncated))
        }
    }
}
