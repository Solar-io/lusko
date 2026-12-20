// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H3. The real effects behind `LuskoMountEngine`'s seams
// (docs/lusko/WPH-CLOUD-MOUNT.md §7.2 `LuskoNFSMountDriver`, `LuskoFsWatcher`).
// APP-ONLY (`Live/`). Every DECISION is in the test-linked `LuskoMountPolicy.swift` and
// `LuskoMountEngine.swift`; this file only runs things:
//
//   * `LuskoProcessRunner`   a child process with a hard deadline that is killed, and then
//                            ABANDONED, when it overruns. A process stuck in the kernel on a
//                            dead NFS server can survive SIGKILL (E1), so nothing ever
//                            waits on one a second time.
//   * `LuskoMountLiveEnvironment`  `getfsstat`, `lstat`, `mkdir`, a port bind probe.
//   * `LuskoMainThreadStallProbe`  the hang detector: a timer on the MAIN queue that
//                            measures how late the main thread wakes (AC5).
//
// Nothing here calls `unmount(2)`, `stat`s a mount point that is in the mount table, or
// runs on the main thread. A command's environment is a minimal fixed one.

import Darwin
import Foundation

// MARK: Process runner

final class LuskoProcessRunner: LuskoCommandRunning {
    /// How long a killed child is given to disappear before it is abandoned.
    private let killWait: TimeInterval

    init(killWait: TimeInterval = 1) { self.killWait = killWait }

    func run(_ argv: [String], deadline: TimeInterval) -> LuskoCommandResult {
        guard let executable = argv.first else { return .init(exit: nil, timedOut: false, output: "") }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: executable)
        child.arguments = Array(argv.dropFirst())
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"]
        let output = Pipe()
        child.standardOutput = output
        child.standardError = output
        child.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in finished.signal() }
        do { try child.run() } catch { return .init(exit: nil, timedOut: false, output: "") }
        let pid = child.processIdentifier

        if finished.wait(timeout: .now() + deadline) == .timedOut {
            kill(pid, SIGKILL)
            // If it is stuck in the kernel it will not die; do not wait for it again.
            _ = finished.wait(timeout: .now() + killWait)
            return .init(exit: nil, timedOut: true, output: "")
        }
        // The child has exited, so the write end is closed and this cannot block.
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        return .init(exit: child.terminationStatus, timedOut: false,
                     output: String(decoding: data.prefix(4096), as: UTF8.self))
    }
}

// MARK: Environment

final class LuskoMountLiveEnvironment: LuskoMountEnvironment {
    let uid = getuid()
    let gid = getgid()

    func mountTable() -> [String] { LuskoProcessInspector.mountTable() }

    func inspect(mountPoint: String) -> LuskoMountPointFacts {
        var info = stat()
        guard lstat(mountPoint, &info) == 0 else { return .absent }
        let kind = info.st_mode & S_IFMT
        let entries = (kind == S_IFDIR)
            ? (try? FileManager.default.contentsOfDirectory(atPath: mountPoint)) : []
        return LuskoMountPointFacts(exists: true, isDirectory: kind == S_IFDIR, isSymlink: kind == S_IFLNK,
                                    ownerUID: info.st_uid, entries: entries)
    }

    /// The root and the mount point, both user-owned and 0700. Never a root-owned folder:
    /// an existing parent that is not ours is a refusal, not something to work around.
    func createMountPoint(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        for directory in [parent, path] {
            if !ensureDirectory(directory) { return false }
        }
        return true
    }

    func ensureDirectory(_ path: String) -> Bool {
        var info = stat()
        if lstat(path, &info) != 0 {
            do {
                try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch { return false }
            guard lstat(path, &info) == 0 else { return false }
        }
        return (info.st_mode & S_IFMT) == S_IFDIR && info.st_uid == getuid()
    }

    func isPortFree(_ port: Int) -> Bool {
        guard port > 0, port <= Int(UInt16.max) else { return false }
        return LuskoLoopbackPort.isFree(UInt16(port))
    }

    func now() -> Date { Date() }
    func sleep(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}

extension LuskoCloudStateStore: LuskoMountStateStoring {}

// MARK: Hang detector (AC5)

/// A timer on the main queue. If anything blocks the main thread (a `stat` of a dead
/// mount, a synchronous child, a wait on the engine), the next tick is late, and the
/// lateness is `LuskoStallMeter.maxBlocked`. Start it before the operation under test.
final class LuskoMainThreadStallProbe {
    private let lock = NSLock()
    private var meter: LuskoStallMeter
    private var timer: DispatchSourceTimer?
    private let interval: TimeInterval

    init(interval: TimeInterval = 0.02) {
        self.interval = interval
        self.meter = LuskoStallMeter(interval: interval)
    }

    func start() {
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.lock.lock(); self.meter.tick(at: now); self.lock.unlock()
        }
        timer = source
        source.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    var result: LuskoStallMeter {
        lock.lock(); defer { lock.unlock() }
        return meter
    }
}
