// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I (docs/plans/LUSKO_FLASH_DESIGN.md §3, steps 5-8; docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §1).
// The write/verify/read engine of the root helper, over plain file descriptors so the same code
// runs against a regular file in the unit tests and against /dev/rdiskN in the helper. Every system
// call goes through `FlashIO`, which is how the tests inject short reads, write faults and a
// corrupted read-back.
//
// v2: one reader fills a ring of page-aligned buffers; one writer thread per target `pwrite`s in
// order; a buffer is recycled when every LIVE target has written it (the slowest target paces the
// copy, memory stays bounded). A target whose write or flush fails is dropped and the others carry
// on. The image is hashed once, in flight. Verify re-reads every surviving target on its own thread.
//
// Foundation + CryptoKit only.

import CryptoKit
import Foundation

/// What to do when a raw device refuses DKIOCSYNCHRONIZE. Found on a real stick (SanDisk 3.2 Gen1 behind a
/// USB bridge, 2026-10-17): the ioctl answers EINVAL, so a strict release tool failed every write at
/// its last step. A device that does not implement the request still honours fsync, and the read-back verify
/// (uncached raw reads) is what proves the data reached the media, so these errors fall back to fsync. Any
/// other errno (EIO, ENXIO, ...) means the drive really went away and stays a failure.
enum FlashSync {
    static func fallsBackToFsync(afterIoctlErrno code: Int32) -> Bool {
        code == EINVAL || code == ENOTTY || code == ENOTSUP || code == EOPNOTSUPP
    }
}

/// The system calls the engine makes. `system` is the real thing.
struct FlashIO {
    var read: (Int32, UnsafeMutableRawPointer, Int) -> Int
    var pread: (Int32, UnsafeMutableRawPointer, Int, Int64) -> Int
    var pwrite: (Int32, UnsafeRawPointer, Int, Int64) -> Int
    /// Sequential write to the data channel of `read` (stdout).
    var write: (Int32, UnsafeRawPointer, Int) -> Int
    /// Flush to the device (DKIOCSYNCHRONIZE on a raw disk; fsync on a regular file). True on success.
    var synchronize: (Int32) -> Bool

    static let system = FlashIO(
        read: { Darwin.read($0, $1, $2) },
        pread: { Darwin.pread($0, $1, $2, off_t($3)) },
        pwrite: { Darwin.pwrite($0, $1, $2, off_t($3)) },
        write: { Darwin.write($0, $1, $2) },
        synchronize: { fsync($0) == 0 })
}

struct FlashEngineConfig {
    var size: UInt64
    /// The hash the image must have. nil (clone): there is no expectation, and every target must read
    /// back what the in-flight hash saw.
    var expectedSHA256: String?
    var verify: Bool
    /// Device block size (DKIOCGETBLOCKSIZE). Every device I/O is a multiple of it.
    var blockSize: Int
    var chunkBytes: Int = 1 << 20
    /// Buffers in the ring (design: 16 x 1 MiB).
    var ringSlots: Int = 16
}

struct FlashEngineOutcome: Equatable {
    var exit: FlashExit
    /// Bytes of the image written (the unpadded count).
    var written: UInt64
    var sha256: String
    var verified: Bool
    var message: String
}

/// One target of a copy.
struct FlashSink {
    var fd: Int32
    var label: String
}

struct FlashSinkOutcome: Equatable {
    var label: String
    var outcome: FlashEngineOutcome
}

struct FlashMultiOutcome: Equatable {
    var sinks: [FlashSinkOutcome]
    /// SHA-256 of the whole stream; empty when the stream did not complete.
    var sha256: String
    var exit: FlashExit { FlashEngine.overallExit(sinks.map { $0.outcome.exit }) }
}

struct FlashReadConfig {
    var size: UInt64
    var blockSize: Int
    var chunkBytes: Int = 1 << 20
    /// Read and hash without writing the data anywhere.
    var hashOnly: Bool
}

struct FlashReadOutcome: Equatable {
    var exit: FlashExit
    var bytes: UInt64
    var sha256: String
    var message: String
}

enum FlashEngine {
    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Reads until `count` bytes arrive, EOF, or an error. A pipe returns whatever the writer
    /// wrote, so ONE read() is not enough; this is the loop that makes 1-byte writers work.
    /// Returns the byte count, or -1 on error.
    static func readFull(fd: Int32, into buffer: UnsafeMutableRawPointer, count: Int, io: FlashIO,
                         abort: () -> Bool = { false }) -> Int {
        var total = 0
        while total < count {
            let n = io.read(fd, buffer + total, count - total)
            if n < 0 {
                // A signal (SIGTERM from the cancel button) interrupts a read that is waiting on a
                // quiet pipe; stop waiting if a cancel is pending, else go on reading.
                if errno == EINTR { if abort() { return total } else { continue } }
                return -1
            }
            if n == 0 { break }
            total += n
        }
        return total
    }

    /// True when the descriptor that was actually opened is the device the policy approved:
    /// same BSD major/minor, and the registry id looked up again right now is still the one the
    /// user confirmed. Closes the gap between the policy check and the open (design §3 step 5).
    static func confirmOpenedDevice(openedRdev: (major: UInt32, minor: UInt32)?,
                                    expectedRdev: (major: UInt32, minor: UInt32),
                                    registryIDNow: UInt64?, expectedRegistryID: UInt64) -> Bool {
        guard let openedRdev, let registryIDNow else { return false }
        return openedRdev.major == expectedRdev.major && openedRdev.minor == expectedRdev.minor
            && registryIDNow == expectedRegistryID
    }

    /// One exit code for a multi-target run: every target ok -> ok; some ok and some not -> partial (9);
    /// none ok -> the first failure's code (so one drive behaves exactly like v1).
    static func overallExit(_ exits: [FlashExit]) -> FlashExit {
        guard !exits.isEmpty else { return .usage }
        let succeeded = exits.filter { $0 == .ok }.count
        if succeeded == exits.count { return .ok }
        if succeeded > 0 { return .partial }
        return exits.first { $0 != .ok } ?? .usage
    }

    // MARK: - one target (v1 shape)

    static func run(source: Int32, sink: Int32, config: FlashEngineConfig, io: FlashIO,
                    cancelled: @escaping () -> Bool,
                    phase: @escaping (String) -> Void,
                    progress: @escaping (String, UInt64, UInt64) -> Void) -> FlashEngineOutcome {
        run(source: source, sinks: [FlashSink(fd: sink, label: "")], config: config, io: io, cancelled: cancelled,
            phase: phase, progress: progress).sinks[0].outcome
    }

    // MARK: - many targets

    /// Shared between the reader (the calling thread) and one writer thread per sink.
    private final class Ring {
        let condition = NSCondition()
        let slots: Int
        let chunk: Int
        let buffers: [UnsafeMutableRawPointer]
        var lengths: [Int]
        var produced = 0
        var finished = false
        var next: [Int]
        var alive: [Bool]
        var written: [UInt64]
        var failure: [FlashEngineOutcome?]

        init(slots: Int, chunk: Int, sinks: Int) {
            self.slots = slots
            self.chunk = chunk
            buffers = (0..<slots).map { _ in UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384) }
            lengths = Array(repeating: 0, count: slots)
            next = Array(repeating: 0, count: sinks)
            alive = Array(repeating: true, count: sinks)
            written = Array(repeating: 0, count: sinks)
            failure = Array(repeating: nil, count: sinks)
        }

        deinit { buffers.forEach { $0.deallocate() } }

        var anyAlive: Bool { alive.contains(true) }

        /// The slot the NEXT chunk will use is free when every live sink has consumed what it held.
        func slotIsFree(forChunk n: Int) -> Bool {
            guard n >= slots else { return true }
            for k in alive.indices where alive[k] && next[k] <= n - slots { return false }
            return true
        }

        var slowestWritten: UInt64 {
            var low: UInt64?
            for k in alive.indices where alive[k] { low = min(low ?? written[k], written[k]) }
            return low ?? 0
        }
    }

    static func run(source: Int32, sinks: [FlashSink], config: FlashEngineConfig, io: FlashIO,
                    cancelled: @escaping () -> Bool,
                    sourceStillTheSame: @escaping () -> Bool = { true },
                    phase: @escaping (String) -> Void,
                    progress: @escaping (String, UInt64, UInt64) -> Void) -> FlashMultiOutcome {
        let block = config.blockSize
        let chunk = config.chunkBytes
        func failAll(_ exit: FlashExit, _ message: String) -> FlashMultiOutcome {
            FlashMultiOutcome(sinks: sinks.map {
                FlashSinkOutcome(label: $0.label, outcome: FlashEngineOutcome(exit: exit, written: 0, sha256: "", verified: false, message: message))
            }, sha256: "")
        }
        guard !sinks.isEmpty, block > 0, chunk > 0, chunk % block == 0, config.size > 0, config.ringSlots > 0 else {
            return failAll(.usage, "bad block/chunk/size geometry")
        }

        let ring = Ring(slots: config.ringSlots, chunk: chunk, sinks: sinks.count)
        phase("write")

        // One writer per sink. Each takes chunk n from the ring, writes it, and reports back.
        let group = DispatchGroup()
        for (k, sink) in sinks.enumerated() {
            group.enter()
            let thread = Thread {
                defer { group.leave() }
                var seq = 0
                while true {
                    ring.condition.lock()
                    while seq >= ring.produced && !ring.finished { ring.condition.wait() }
                    if seq >= ring.produced {  // finished and drained
                        ring.condition.unlock()
                        return
                    }
                    let slot = seq % ring.slots
                    let length = ring.lengths[slot]
                    ring.condition.unlock()

                    let buffer = ring.buffers[slot]
                    let padded = (length + block - 1) / block * block
                    var done = 0
                    var failed: String?
                    while done < padded {
                        let n = io.pwrite(sink.fd, buffer + done, padded - done, Int64(seq) * Int64(chunk) + Int64(done))
                        if n <= 0 {
                            if n < 0 && errno == EINTR { continue }
                            failed = "write failed at byte \(ring.written[k]) (errno \(errno))"
                            break
                        }
                        done += n
                    }
                    if let failed {
                        _ = io.synchronize(sink.fd)
                        ring.condition.lock()
                        ring.failure[k] = FlashEngineOutcome(exit: .ioError, written: ring.written[k], sha256: "", verified: false, message: failed)
                        ring.alive[k] = false
                        ring.condition.broadcast()
                        ring.condition.unlock()
                        return
                    }
                    ring.condition.lock()
                    ring.written[k] += UInt64(length)
                    ring.next[k] = seq + 1
                    ring.condition.broadcast()
                    // Progress is what the SLOWEST live target has landed (under the lock: one report at a time).
                    progress("write", ring.slowestWritten, config.size)
                    ring.condition.unlock()
                    seq += 1
                }
            }
            thread.stackSize = 1 << 20
            thread.start()
        }

        // The reader (this thread): pull the image through the ring.
        var hasher = SHA256()
        var offset: UInt64 = 0
        var chunkNumber = 0
        var readerFailure: (exit: FlashExit, message: String)?
        readerLoop: while offset < config.size {
            if cancelled() { readerFailure = (.cancelledOrShortInput, "cancelled"); break }
            // Wait for a free buffer (a slow target paces everyone), polling for cancel.
            ring.condition.lock()
            while !ring.slotIsFree(forChunk: chunkNumber) && ring.anyAlive {
                if !ring.condition.wait(until: Date(timeIntervalSinceNow: 0.05)) {
                    ring.condition.unlock()
                    if cancelled() { readerFailure = (.cancelledOrShortInput, "cancelled"); break readerLoop }
                    ring.condition.lock()
                }
            }
            let anyLive = ring.anyAlive
            ring.condition.unlock()
            if !anyLive { break }  // every target has failed; their own errors are reported

            let buffer = ring.buffers[chunkNumber % ring.slots]
            let want = Int(min(UInt64(chunk), config.size - offset))
            let got = readFull(fd: source, into: buffer, count: want, io: io, abort: cancelled)
            if got < 0 { readerFailure = (.cancelledOrShortInput, "reading the image failed (errno \(errno))"); break }
            if got < want && cancelled() { readerFailure = (.cancelledOrShortInput, "cancelled"); break }
            if got < want {
                readerFailure = (.cancelledOrShortInput, "the image ended after \(offset + UInt64(got)) of \(config.size) bytes")
                break
            }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: got))
            let padded = (got + block - 1) / block * block
            if padded > got { (buffer + got).initializeMemory(as: UInt8.self, repeating: 0, count: padded - got) }

            ring.condition.lock()
            ring.lengths[chunkNumber % ring.slots] = got
            ring.produced = chunkNumber + 1
            ring.condition.broadcast()
            ring.condition.unlock()
            offset += UInt64(got)
            chunkNumber += 1
        }

        // The image must end exactly at --size.
        if readerFailure == nil, offset == config.size {
            var probe: UInt8 = 0
            if io.read(source, &probe, 1) > 0 {
                readerFailure = (.cancelledOrShortInput, "the image is longer than the announced \(config.size) bytes")
            }
        }

        ring.condition.lock()
        ring.finished = true
        ring.condition.broadcast()
        ring.condition.unlock()
        group.wait()

        func sinkFailure(_ k: Int) -> FlashEngineOutcome? { ring.failure[k] }
        func outcomes(_ build: (Int) -> FlashEngineOutcome) -> [FlashSinkOutcome] {
            sinks.indices.map { FlashSinkOutcome(label: sinks[$0].label, outcome: sinkFailure($0) ?? build($0)) }
        }
        func flushLive() {
            let live = sinks.indices.filter { ring.alive[$0] }
            DispatchQueue.concurrentPerform(iterations: live.count) { _ = io.synchronize(sinks[live[$0]].fd) }
        }

        if readerFailure == nil, !sourceStillTheSame() {
            readerFailure = (.identityMismatch, "the source drive changed while it was being read")
        }
        if let readerFailure {
            flushLive()
            return FlashMultiOutcome(sinks: outcomes {
                FlashEngineOutcome(exit: readerFailure.exit, written: ring.written[$0], sha256: "", verified: false, message: readerFailure.message)
            }, sha256: "")
        }
        if !ring.anyAlive {
            return FlashMultiOutcome(sinks: outcomes { _ in
                FlashEngineOutcome(exit: .ioError, written: 0, sha256: "", verified: false, message: "no target is left")
            }, sha256: "")
        }
        progress("write", config.size, config.size)

        phase("sync")
        var syncFailed = Array(repeating: false, count: sinks.count)
        var syncErrno = Array(repeating: Int32(0), count: sinks.count)
        let live = sinks.indices.filter { ring.alive[$0] }
        let syncLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: live.count) { i in
            let ok = io.synchronize(sinks[live[i]].fd)
            let code = errno
            syncLock.lock(); if !ok { syncFailed[live[i]] = true; syncErrno[live[i]] = code }; syncLock.unlock()
        }
        for k in live where syncFailed[k] {
            ring.failure[k] = FlashEngineOutcome(exit: .ioError, written: ring.written[k], sha256: "", verified: false,
                                                 message: "flushing the device failed (errno \(syncErrno[k]))")
            ring.alive[k] = false
        }
        let wroteHash = hex(hasher.finalize())
        if !ring.anyAlive {
            return FlashMultiOutcome(sinks: outcomes { _ in
                FlashEngineOutcome(exit: .ioError, written: 0, sha256: wroteHash, verified: false, message: "no target is left")
            }, sha256: wroteHash)
        }
        if let expected = config.expectedSHA256, wroteHash != expected {
            return FlashMultiOutcome(sinks: outcomes {
                FlashEngineOutcome(exit: .verifyMismatch, written: ring.written[$0], sha256: wroteHash, verified: false,
                                   message: "the image changed after it was checked")
            }, sha256: wroteHash)
        }
        guard config.verify else {
            return FlashMultiOutcome(sinks: outcomes {
                FlashEngineOutcome(exit: .ok, written: ring.written[$0], sha256: wroteHash, verified: false, message: "")
            }, sha256: wroteHash)
        }

        // Verify: every surviving target re-reads its own descriptor.
        phase("verify")
        let want = config.expectedSHA256 ?? wroteHash
        var verdict = Array<FlashEngineOutcome?>(repeating: nil, count: sinks.count)
        var positions = Array(repeating: UInt64(0), count: sinks.count)
        let lock = NSLock()
        let survivors = sinks.indices.filter { ring.alive[$0] }
        DispatchQueue.concurrentPerform(iterations: survivors.count) { i in
            let k = survivors[i]
            let verifyBuffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
            defer { verifyBuffer.deallocate() }
            var readHasher = SHA256()
            var position: UInt64 = 0
            let total = ring.written[k]
            func finish(_ outcome: FlashEngineOutcome) { lock.lock(); verdict[k] = outcome; lock.unlock() }
            while position < config.size {
                lock.lock(); let stop = cancelled(); lock.unlock()
                if stop { return finish(FlashEngineOutcome(exit: .cancelledOrShortInput, written: total, sha256: wroteHash, verified: false, message: "cancelled during verify")) }
                let wanted = Int(min(UInt64(chunk), config.size - position))
                let padded = (wanted + block - 1) / block * block
                var done = 0
                while done < padded {
                    let n = io.pread(sinks[k].fd, verifyBuffer + done, padded - done, Int64(position) + Int64(done))
                    if n <= 0 {
                        if n < 0 && errno == EINTR { continue }
                        return finish(FlashEngineOutcome(exit: .ioError, written: total, sha256: wroteHash, verified: false,
                                                         message: "read-back failed at byte \(position) (errno \(errno))"))
                    }
                    done += n
                }
                readHasher.update(bufferPointer: UnsafeRawBufferPointer(start: verifyBuffer, count: wanted))
                position += UInt64(wanted)
                lock.lock()
                positions[k] = position
                let low = survivors.map { positions[$0] }.min() ?? position
                progress("verify", low, config.size)
                lock.unlock()
            }
            let readHash = hex(readHasher.finalize())
            if readHash != want {
                return finish(FlashEngineOutcome(exit: .verifyMismatch, written: total, sha256: readHash, verified: false,
                                                 message: "the drive does not hold the image that was written"))
            }
            finish(FlashEngineOutcome(exit: .ok, written: total, sha256: wroteHash, verified: true, message: ""))
        }
        return FlashMultiOutcome(sinks: sinks.indices.map { k in
            FlashSinkOutcome(label: sinks[k].label, outcome: ring.failure[k] ?? verdict[k]
                ?? FlashEngineOutcome(exit: .ioError, written: 0, sha256: "", verified: false, message: "not verified"))
        }, sha256: wroteHash)
    }

    // MARK: - read

    /// Reads `config.size` bytes of a device (aligned `pread`s), hashes them in flight and writes them to
    /// `output` unless `hashOnly`. `deviceStillTheSame` is asked once after the last chunk: a drive that
    /// was swapped or replugged during the read makes the whole copy untrustworthy (exit 4).
    static func read(source: Int32, output: Int32, config: FlashReadConfig, io: FlashIO,
                     cancelled: () -> Bool,
                     deviceStillTheSame: () -> Bool,
                     phase: (String) -> Void,
                     progress: (String, UInt64, UInt64) -> Void) -> FlashReadOutcome {
        let block = config.blockSize
        let chunk = config.chunkBytes
        func fail(_ exit: FlashExit, _ bytes: UInt64, _ message: String) -> FlashReadOutcome {
            FlashReadOutcome(exit: exit, bytes: bytes, sha256: "", message: message)
        }
        guard block > 0, chunk > 0, chunk % block == 0, config.size > 0, config.size % UInt64(block) == 0 else {
            return fail(.usage, 0, "bad block/chunk/size geometry")
        }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buffer.deallocate() }

        phase("read")
        var hasher = SHA256()
        var offset: UInt64 = 0
        while offset < config.size {
            if cancelled() { return fail(.cancelledOrShortInput, offset, "cancelled") }
            let want = Int(min(UInt64(chunk), config.size - offset))
            var done = 0
            while done < want {
                let n = io.pread(source, buffer + done, want - done, Int64(offset) + Int64(done))
                if n < 0 && errno == EINTR { if cancelled() { return fail(.cancelledOrShortInput, offset, "cancelled") }; continue }
                if n <= 0 { return fail(.ioError, offset, "read failed at byte \(offset + UInt64(done)) (errno \(errno))") }
                done += n
            }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: want))
            if !config.hashOnly {
                var sent = 0
                while sent < want {
                    let n = io.write(output, buffer + sent, want - sent)
                    if n < 0 && errno == EINTR { if cancelled() { return fail(.cancelledOrShortInput, offset, "cancelled") }; continue }
                    // EPIPE: the app closed its end. Nothing more to deliver; the copy is incomplete.
                    if n <= 0 { return fail(.cancelledOrShortInput, offset, "the reader of the data stopped (errno \(errno))") }
                    sent += n
                    // A signal that interrupts a blocked write() can surface as a short count, not EINTR.
                    if sent < want && cancelled() { return fail(.cancelledOrShortInput, offset, "cancelled") }
                }
            }
            offset += UInt64(want)
            progress("read", offset, config.size)
        }
        guard deviceStillTheSame() else {
            return fail(.identityMismatch, offset, "the drive changed while it was being read")
        }
        return FlashReadOutcome(exit: .ok, bytes: offset, sha256: hex(hasher.finalize()), message: "")
    }
}
