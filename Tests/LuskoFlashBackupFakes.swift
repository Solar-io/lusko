// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5: test doubles for the backup pipeline. `FakeBackupReadLauncher` stands in for
// `sudo -k -A lusko-flash read …`: it feeds a scripted byte stream to the app's `onData` and scripted
// JSON lines to `onEventLine`, exactly the two channels the real tool uses, so the real
// BackupReadSession / BackupRawWriter / BackupPipeline run unchanged on top of it.

import CryptoKit
import Foundation

final class FakeBackupReadLauncher: BackupReadLaunching {
    struct Script {
        /// The bytes the "drive" holds. `streamBytes` (when set) overrides it with that many zero bytes.
        var image = Data()
        /// Stream this file instead of `image` (large fixture images).
        var imagePath: String? = nil
        var streamBytes: UInt64? = nil
        var pieceSize = 100_003
        /// Seconds to wait before each piece (so a cancel can land mid-stream).
        var pieceDelay: TimeInterval = 0
        /// Stop streaming after this many bytes and wait (until terminated) instead of finishing.
        var stallAfter: UInt64? = nil
        /// Event lines the tool prints, in order (before any result).
        var events: [String] = [FlashJSON.encode(.phase("validate")), FlashJSON.encode(.phase("read"))]
        /// nil = a correct `result` line for the data; otherwise this one is sent verbatim.
        var resultLine: String? = nil
        var omitResult = false
        var exit: Int32 = 0
        var stderrTail = ""
        /// Emit this error event after streaming `failAfter` bytes and exit with `exit`.
        var failAfter: UInt64? = nil
        var errorLine: String? = nil
    }

    var script: Script
    private(set) var launches: [(argv: [String], environment: [String: String])] = []
    private(set) var terminated = false
    private let lock = NSLock()
    init(_ script: Script) { self.script = script }

    var wasTerminated: Bool { lock.lock(); defer { lock.unlock() }; return terminated }

    func launch(argv: [String], environment: [String: String],
                onData: @escaping (UnsafeRawBufferPointer) -> Bool,
                onEventLine: @escaping (String) -> Void) throws -> BackupReadProcess {
        launches.append((argv, environment))
        let process = FakeProcess(owner: self)
        let script = self.script
        Thread.detachNewThread {
            for line in script.events { onEventLine(line) }
            let file = script.imagePath.flatMap { FileHandle(forReadingAtPath: $0) }
            let fileSize = script.imagePath.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? NSNumber)?.uint64Value } ?? 0
            let total = script.streamBytes ?? (file != nil ? fileSize : UInt64(script.image.count))
            var hasher = SHA256()
            var sent: UInt64 = 0
            var stopped = false
            let zeros = Data(count: script.pieceSize)
            while sent < total, !process.isTerminated {
                if let stall = script.stallAfter, sent >= stall {
                    while !process.isTerminated { Thread.sleep(forTimeInterval: 0.01) }
                    break
                }
                if let fail = script.failAfter, sent >= fail { break }
                let count = Int(min(UInt64(script.pieceSize), total - sent))
                let piece: Data
                if script.streamBytes != nil { piece = zeros.prefix(count) }
                else if let file { piece = file.readData(ofLength: count) }
                else { piece = script.image.subdata(in: Int(sent)..<Int(sent) + count) }
                hasher.update(data: piece)
                let keepGoing = piece.withUnsafeBytes { onData($0) }
                sent += UInt64(count)
                if !keepGoing { stopped = true; process.terminate() }  // what the real launcher does
                if script.pieceDelay > 0 { Thread.sleep(forTimeInterval: script.pieceDelay) }
                if stopped { break }
            }
            var status = script.exit
            if process.isTerminated || stopped {
                status = 143
            } else if let error = script.errorLine, script.failAfter != nil {
                onEventLine(error)
            } else if !script.omitResult {
                let digest = FlashEngine.hex(hasher.finalize())
                onEventLine(script.resultLine ?? FlashJSON.encode(.readResult(bytes: sent, sha256: digest)))
            }
            process.finish(status: status, tail: script.stderrTail)
        }
        return process
    }

    final class FakeProcess: BackupReadProcess {
        unowned let owner: FakeBackupReadLauncher
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var status: Int32 = 0
        private var tail = ""
        private var flag = false
        init(owner: FakeBackupReadLauncher) { self.owner = owner }
        var isTerminated: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        func terminate() {
            lock.lock(); flag = true; lock.unlock()
            owner.lock.lock(); owner.terminated = true; owner.lock.unlock()
        }
        func finish(status: Int32, tail: String) {
            lock.lock(); self.status = status; self.tail = tail; lock.unlock()
            done.signal()
        }
        func waitForExit() -> Int32 { done.wait(); lock.lock(); defer { lock.unlock() }; return status }
        var stderrTail: String { lock.lock(); defer { lock.unlock() }; return tail }
    }
}

/// Records the commands the pipeline runs unprivileged after the read (mount / eject).
final class RecordingRunner: FlashCommandRunning {
    private let lock = NSLock()
    private(set) var commands: [[String]] = []
    func run(_ argv: [String]) -> Data? {
        lock.lock(); commands.append(argv); lock.unlock()
        return Data()
    }
}

enum BackupTestSupport {
    /// A directory of our own under the temp folder.
    static func tempDir(_ label: String) -> String {
        let path = NSTemporaryDirectory() + "lusko-backup-\(label)-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func remove(_ path: String) { try? FileManager.default.removeItem(atPath: path) }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func listing(_ dir: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
    }

    /// The image of a "drive": `mebibytes` MiB with a chosen layout of random and all-zero 1 MiB chunks
    /// ("r" random, "z" zero, "e" zero except for the very last byte of the chunk).
    static func drive(layout: String) -> Data {
        var data = Data()
        for (index, kind) in layout.enumerated() {
            switch kind {
            case "r": data.append(LuskoFlashShrinkSessionTests.pattern(1 << 20, seed: UInt64(0xA5A5 + index * 977)))
            case "e":
                var chunk = Data(count: 1 << 20)
                chunk[chunk.count - 1] = 0x7F
                data.append(chunk)
            default: data.append(Data(count: 1 << 20))
            }
        }
        return data
    }

    static func request(device: String = "disk5", media: UInt64, dir: String, name: String = "pi",
                        format: BackupArchiveFormat, shrink: Bool = false) -> BackupRequest {
        BackupRequest(source: FlashTarget(device: device, registryID: 4242, mediaBytes: media),
                      sourceLabel: "Test Card, \(media / (1 << 20)) MiB", helperPath: "/test/lusko-flash",
                      destinationDirectory: dir, baseName: name, format: format, shrink: shrink)
    }

    /// An environment that approves everything unless a closure is replaced.
    static func environment(free: UInt64 = 100 << 30, hosting: Set<String> = ["disk1"]) -> BackupPreflightEnvironment {
        BackupPreflightEnvironment(freeSpace: { _ in free }, isWritableDirectory: { _ in true },
                                   directoryExists: { _ in true }, wholeDisksHosting: { _ in hosting }, jobRunning: { false })
    }
}
