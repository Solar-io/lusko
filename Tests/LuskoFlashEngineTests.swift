// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I1: the write/verify engine, run over REGULAR FILES (F_NOCACHE, as the design asks) and
// pipes, with the system calls injected where a test needs a fault. No device is ever opened.
// Mutations M8, M10, M11, M12 in Tests/LuskoFlashMutations.sh.

import CryptoKit
import Foundation

enum LuskoFlashEngineTests {
    /// Deterministic pseudo-random bytes, so a failure reproduces.
    static func image(_ count: Int, seed: UInt64 = 7) -> Data {
        var state = seed
        var out = Data(count: count)
        out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            for i in 0..<count {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                raw[i] = UInt8(truncatingIfNeeded: state >> 33)
            }
        }
        return out
    }

    static func sha(_ data: Data) -> String { FlashEngine.hex(SHA256.hash(data: data)) }

    final class Scratch {
        let dir: URL
        init() {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-flash-engine-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: dir) }

        func source(_ data: Data) -> Int32 {
            let url = dir.appendingPathComponent("src-\(UUID().uuidString)")
            try? data.write(to: url)
            return open(url.path, O_RDONLY)
        }
        /// A regular-file sink with F_NOCACHE, standing in for /dev/rdiskN.
        func sink() -> (fd: Int32, url: URL) {
            let url = dir.appendingPathComponent("sink-\(UUID().uuidString)")
            let fd = open(url.path, O_RDWR | O_CREAT, 0o600)
            _ = fcntl(fd, F_NOCACHE, 1)
            return (fd, url)
        }
    }

    static func config(_ data: Data, size: UInt64? = nil, block: Int = 512, verify: Bool = true,
                       expected: String? = nil, chunk: Int = 1 << 20) -> FlashEngineConfig {
        FlashEngineConfig(size: size ?? UInt64(data.count), expectedSHA256: expected ?? sha(data),
                          verify: verify, blockSize: block, chunkBytes: chunk)
    }

    @discardableResult
    static func go(_ s: Scratch, _ data: Data, sourceData: Data? = nil, config cfg: FlashEngineConfig,
                   io: FlashIO = .system, cancelled: @escaping () -> Bool = { false },
                   log: ((String) -> Void)? = nil) -> (outcome: FlashEngineOutcome, sinkURL: URL) {
        let src = s.source(sourceData ?? data)
        let sink = s.sink()
        defer { close(src); close(sink.fd) }
        let outcome = FlashEngine.run(source: src, sink: sink.fd, config: cfg, io: io, cancelled: cancelled,
                                      phase: { log?("phase:\($0)") }, progress: { _, _, _ in })
        return (outcome, sink.url)
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashEngine.testWritesTheImageAndVerifiesIt") {
            let s = Scratch()
            let data = image(3 * 1024 * 1024 + 100)
            let (outcome, url) = go(s, data, config: config(data))
            suite.expect(outcome.exit == .ok && outcome.verified && outcome.written == 3_145_828, "ok, verified, 3145828 bytes: \(outcome)")
            suite.expect(outcome.sha256 == sha(data), "result carries the image hash")
            let written = (try? Data(contentsOf: url)) ?? Data()
            suite.expect(written.count == 3_146_240, "the sink holds the image padded to a 512-byte block: \(written.count)")
            suite.expect(written.prefix(data.count) == data, "the image bytes are intact")
            suite.expect(written.suffix(written.count - data.count).allSatisfy { $0 == 0 }, "the tail is zero padded")
        }

        named("FlashEngine.testTailIsPaddedToTheDeviceBlockSize") {
            let s = Scratch()
            let data = image(10_000)
            // One ring slot and 8192-byte chunks: the short last chunk reuses a buffer that still holds the
            // previous chunk's bytes, so only real zero padding leaves a zero tail.
            var cfg = config(data, block: 4096, chunk: 8192); cfg.ringSlots = 1
            let (outcome, url) = go(s, data, config: cfg)
            let written = (try? Data(contentsOf: url)) ?? Data()
            suite.expect(outcome.exit == .ok && written.count == 12_288, "10000 bytes become three 4096-byte blocks: \(written.count)")
            suite.expect(written.suffix(written.count - data.count).allSatisfy { $0 == 0 }, "and the tail of the last block is zero, not stale data")
        }

        named("FlashEngine.testWritesAreBlockAlignedAndSequential") {
            let s = Scratch()
            let data = image(5 * 4096 + 1)
            var calls: [(Int64, Int)] = []
            var io = FlashIO.system
            let real = io.pwrite
            io.pwrite = { fd, buf, n, off in calls.append((off, n)); return real(fd, buf, n, off) }
            go(s, data, config: config(data, block: 4096, chunk: 8192), io: io)
            suite.expect(calls.count == 3, "three chunks of 8192 (the last only 4096+1 -> 8192): \(calls.count)")
            suite.expect(calls.allSatisfy { $0.0 % 4096 == 0 && $0.1 % 4096 == 0 }, "every offset and length is a multiple of the block size: \(calls)")
            suite.expect(calls.map { $0.0 } == [0, 8192, 16384], "offsets are sequential: \(calls)")
        }

        named("FlashEngine.testShortReadsAccumulate") {  // M11
            let s = Scratch()
            let data = image(100_000)
            var io = FlashIO.system
            let real = io.read
            io.read = { fd, buf, n in real(fd, buf, min(n, 7)) }
            let (outcome, url) = go(s, data, config: config(data, chunk: 4096), io: io)
            suite.expect(outcome.exit == .ok && outcome.verified, "a source that returns 7 bytes per read still writes every byte: \(outcome)")
            suite.expect(((try? Data(contentsOf: url)) ?? Data()).prefix(data.count) == data, "and the bytes are right")
        }

        named("FlashEngine.testARealPipeWithAOneByteWriter") {
            let s = Scratch()
            let data = image(20_000)
            // If the engine stops early the writer thread meets a closed pipe: that must be a failed
            // assertion below, not a SIGPIPE that kills the whole test binary silently.
            signal(SIGPIPE, SIG_IGN)
            var fds: [Int32] = [0, 0]
            suite.expect(pipe(&fds) == 0, "pipe created")
            let writer = Thread {
                data.withUnsafeBytes { raw in
                    for i in 0..<data.count { _ = write(fds[1], raw.baseAddress! + i, 1) }
                }
                close(fds[1])
            }
            writer.start()
            let sink = s.sink()
            defer { close(fds[0]); close(sink.fd) }
            let outcome = FlashEngine.run(source: fds[0], sink: sink.fd, config: config(data, chunk: 4096), io: .system,
                                          cancelled: { false }, phase: { _ in }, progress: { _, _, _ in })
            suite.expect(outcome.exit == .ok && outcome.verified && outcome.written == 20_000, "a 1-byte-at-a-time pipe writes the whole image: \(outcome)")
        }

        named("FlashEngine.testShortInputExits6") {  // M12
            let s = Scratch()
            let data = image(50_000)
            let (outcome, _) = go(s, data, sourceData: data.prefix(40_000), config: config(data, chunk: 4096))
            suite.expect(outcome.exit == .cancelledOrShortInput && !outcome.verified, "input that ends early is exit 6, not success: \(outcome)")
            suite.expect(outcome.message.contains("ended"), "and says so: \(outcome.message)")
        }

        named("FlashEngine.testLongInputExits6") {
            let s = Scratch()
            let data = image(50_000)
            let (outcome, _) = go(s, data, sourceData: data + Data([1]), config: config(data, chunk: 4096))
            suite.expect(outcome.exit == .cancelledOrShortInput, "one byte past --size is exit 6: \(outcome)")
        }

        named("FlashEngine.testVerifyMismatchExits7") {  // M10
            let s = Scratch()
            let data = image(100_000)
            var io = FlashIO.system
            let real = io.pread
            io.pread = { fd, buf, n, off in
                let got = real(fd, buf, n, off)
                if off == 0 && got > 0 { buf.storeBytes(of: buf.load(as: UInt8.self) ^ 0xff, as: UInt8.self) }
                return got
            }
            let (outcome, _) = go(s, data, config: config(data, chunk: 4096), io: io)
            suite.expect(outcome.exit == .verifyMismatch && !outcome.verified, "a corrupted read-back is exit 7: \(outcome)")
        }

        named("FlashEngine.testAChangedSourceExits7BeforeVerifying") {
            let s = Scratch()
            let data = image(30_000)
            var preads = 0
            var io = FlashIO.system
            let real = io.pread
            io.pread = { fd, buf, n, off in preads += 1; return real(fd, buf, n, off) }
            let (outcome, _) = go(s, data, config: config(data, expected: sha(Data("other".utf8))), io: io)
            suite.expect(outcome.exit == .verifyMismatch && preads == 0, "bytes that do not match --sha256 are caught from the in-flight hash: \(outcome), preads \(preads)")
        }

        named("FlashEngine.testNoVerifySkipsTheReadBack") {
            let s = Scratch()
            let data = image(30_000)
            var preads = 0
            var io = FlashIO.system
            let real = io.pread
            io.pread = { fd, buf, n, off in preads += 1; return real(fd, buf, n, off) }
            let (outcome, _) = go(s, data, config: config(data, verify: false), io: io)
            suite.expect(outcome.exit == .ok && !outcome.verified && preads == 0, "no read-back, verified=false: \(outcome), preads \(preads)")
        }

        named("FlashEngine.testSynchronizeHappensBeforeTheReadBack") {
            let s = Scratch()
            let data = image(30_000)
            var events: [String] = []
            var io = FlashIO.system
            let realSync = io.synchronize, realPread = io.pread
            io.synchronize = { events.append("sync"); return realSync($0) }
            io.pread = { fd, buf, n, off in if events.last != "pread" { events.append("pread") }; return realPread(fd, buf, n, off) }
            go(s, data, config: config(data), io: io)
            suite.expect(events == ["sync", "pread"], "the flush precedes the first read-back: \(events)")
        }

        named("FlashEngine.testSyncFailureIsAnIOError") {
            let s = Scratch()
            let data = image(30_000)
            var io = FlashIO.system
            io.synchronize = { _ in false }
            let (outcome, _) = go(s, data, config: config(data), io: io)
            suite.expect(outcome.exit == .ioError, "a failed flush is exit 5: \(outcome)")
        }

        // Real stick, a test Mac 2026-10-17: the drive answered DKIOCSYNCHRONIZE with EINVAL and every restore failed
        // at the flush. EINVAL (and the "not implemented" family) must fall back to fsync; a drive that really
        // went away (EIO, ENXIO, ENODEV) must not.
        named("FlashSync.testADriveThatRefusesTheCacheFlushRequestFallsBackButARealFaultDoesNot") {
            for code in [EINVAL, ENOTTY, ENOTSUP, EOPNOTSUPP] {
                suite.expect(FlashSync.fallsBackToFsync(afterIoctlErrno: code), "errno \(code) falls back to fsync")
            }
            for code in [EIO, ENXIO, ENODEV, EBADF, EPERM, EBUSY] {
                suite.expect(!FlashSync.fallsBackToFsync(afterIoctlErrno: code), "errno \(code) stays a failure")
            }
        }

        named("FlashEngine.testWriteFaultExits5WithTheOffset") {
            let s = Scratch()
            let data = image(100_000)
            var io = FlashIO.system
            let real = io.pwrite
            io.pwrite = { fd, buf, n, off in
                if off >= 8192 { errno = EIO; return -1 }
                return real(fd, buf, n, off)
            }
            let (outcome, _) = go(s, data, config: config(data, chunk: 4096), io: io)
            suite.expect(outcome.exit == .ioError && outcome.written == 8192, "an I/O error is exit 5 with the bytes that did land: \(outcome)")
        }

        named("FlashEngine.testCancelStopsAndReportsThePartialWrite") {
            let s = Scratch()
            let data = image(100_000)
            var polls = 0
            let (outcome, _) = go(s, data, config: config(data, chunk: 4096), cancelled: { polls += 1; return polls > 2 })
            suite.expect(outcome.exit == .cancelledOrShortInput && outcome.written == 8192 && !outcome.verified,
                         "cancel before the third chunk: exit 6, 8192 written: \(outcome)")
        }

        named("FlashEngine.testCancelDuringABlockedReadStopsInsteadOfRetrying") {
            let s = Scratch()
            let data = image(100_000)
            var polls = 0
            var reads = 0
            var io = FlashIO.system
            // One interrupted read, then EOF: a mutant that retries after the signal ends the run
            // (with reads == 2) instead of spinning forever on a scripted EINTR.
            io.read = { _, _, _ in reads += 1; if reads == 1 { errno = EINTR; return -1 }; return 0 }
            let (outcome, _) = go(s, data, config: config(data, chunk: 4096), io: io, cancelled: { polls += 1; return polls > 1 })
            suite.expect(outcome.exit == .cancelledOrShortInput && outcome.message == "cancelled" && outcome.written == 0 && reads == 1,
                         "SIGTERM while waiting on a quiet pipe ends the write at once: \(outcome), reads \(reads)")
        }

        named("FlashEngine.testFdDeviceMismatchRefused") {  // M8
            let expected = (major: UInt32(1), minor: UInt32(16))
            suite.expect(FlashEngine.confirmOpenedDevice(openedRdev: (1, 16), expectedRdev: expected, registryIDNow: 77, expectedRegistryID: 77),
                         "the same device and registry id is accepted")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: (1, 17), expectedRdev: expected, registryIDNow: 77, expectedRegistryID: 77),
                         "a different minor number is refused")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: (2, 16), expectedRdev: expected, registryIDNow: 77, expectedRegistryID: 77),
                         "a different major number is refused")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: (1, 16), expectedRdev: expected, registryIDNow: 78, expectedRegistryID: 77),
                         "a registry id that changed since the policy check is refused")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: nil, expectedRdev: expected, registryIDNow: 77, expectedRegistryID: 77),
                         "an fstat that failed is refused")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: (1, 16), expectedRdev: expected, registryIDNow: nil, expectedRegistryID: 77),
                         "a registry lookup that failed is refused")
        }

        named("FlashEngine.testBadGeometryIsRefusedBeforeAnyIO") {
            let s = Scratch()
            let data = image(1000)
            var writes = 0
            var io = FlashIO.system
            let real = io.pwrite
            io.pwrite = { fd, buf, n, off in writes += 1; return real(fd, buf, n, off) }
            let (a, _) = go(s, data, config: config(data, block: 0), io: io)
            let (b, _) = go(s, data, config: config(data, block: 512, chunk: 1000), io: io)
            let (c, _) = go(s, data, config: config(data, size: 0), io: io)
            suite.expect(a.exit == .usage && b.exit == .usage && c.exit == .usage && writes == 0, "zero block, unaligned chunk and zero size are usage errors: \(a.exit) \(b.exit) \(c.exit) writes \(writes)")
        }

        // MARK: many targets, clone, read (v2)

        /// Runs the multi-target engine over `n` regular-file sinks. `makeIO` sees the sinks' descriptors so a
        /// fault can be aimed at one of them.
        func goMulti(_ s: Scratch, _ data: Data, sinks n: Int, config cfg: FlashEngineConfig,
                     makeIO: ([Int32]) -> FlashIO = { _ in .system },
                     cancelled: @escaping () -> Bool = { false },
                     sourceStillTheSame: @escaping () -> Bool = { true }) -> (outcome: FlashMultiOutcome, urls: [URL]) {
            let src = s.source(data)
            let made = (0..<n).map { _ in s.sink() }
            defer { close(src); made.forEach { close($0.fd) } }
            let io = makeIO(made.map(\.fd))
            let outcome = FlashEngine.run(source: src, sinks: made.enumerated().map { FlashSink(fd: $1.fd, label: "disk\(10 + $0)") },
                                          config: cfg, io: io, cancelled: cancelled, sourceStillTheSame: sourceStillTheSame,
                                          phase: { _ in }, progress: { _, _, _ in })
            return (outcome, made.map(\.url))
        }
        func bytes(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }

        named("FlashEngine.testTwoTargetsGetTheSameBytesAndBothVerify") {
            let s = Scratch()
            let data = image(300_000)
            let (out, urls) = goMulti(s, data, sinks: 2, config: config(data, chunk: 65536))
            suite.expect(out.exit == .ok && out.sinks.count == 2, "both targets ok: \(out)")
            suite.expect(out.sinks.allSatisfy { $0.outcome.verified && $0.outcome.written == 300_000 && $0.outcome.sha256 == sha(data) }, "each verified with the image hash")
            suite.expect(urls.allSatisfy { bytes($0).prefix(data.count) == data }, "and each holds the image")
            suite.expect(out.sinks.map(\.label) == ["disk10", "disk11"], "outcomes keep argv order")
        }

        named("FlashEngine.testASlowTargetPacesTheRingWithoutLosingData") {
            let s = Scratch()
            let data = image(40 * 4096)
            var cfg = config(data, chunk: 4096); cfg.ringSlots = 3
            let (out, urls) = goMulti(s, data, sinks: 2, config: cfg, makeIO: { fds in
                var io = FlashIO.system
                let real = io.pwrite
                io.pwrite = { fd, buf, n, off in if fd == fds[1] { usleep(1500) }; return real(fd, buf, n, off) }
                return io
            })
            suite.expect(out.exit == .ok, "a 3-slot ring with a slow second target still completes: \(out)")
            suite.expect(urls.allSatisfy { bytes($0).prefix(data.count) == data }, "no chunk was overwritten before every live target wrote it")
        }

        named("FlashEngine.testOneTargetFailsOthersVerify") {  // B17
            let s = Scratch()
            let data = image(100_000)
            var failing: Int32 = -1
            let (out, urls) = goMulti(s, data, sinks: 3, config: config(data, chunk: 4096), makeIO: { fds in
                failing = fds[1]
                var io = FlashIO.system
                let real = io.pwrite
                io.pwrite = { fd, buf, n, off in
                    if fd == fds[1] && off >= 8192 { errno = EIO; return -1 }
                    return real(fd, buf, n, off)
                }
                return io
            })
            _ = failing
            suite.expect(out.sinks[1].outcome.exit == .ioError && out.sinks[1].outcome.written == 8192, "the failing target is exit 5 with its offset: \(out.sinks[1].outcome)")
            suite.expect(out.sinks[0].outcome.exit == .ok && out.sinks[0].outcome.verified && out.sinks[0].outcome.written == 100_000, "the first target carries on and verifies: \(out.sinks[0].outcome)")
            suite.expect(out.sinks[2].outcome.exit == .ok && out.sinks[2].outcome.verified, "so does the third: \(out.sinks[2].outcome)")
            suite.expect(out.exit == .partial, "overall: partial (9), not a failure: \(out.exit)")
            suite.expect(bytes(urls[0]).prefix(data.count) == data && bytes(urls[2]).prefix(data.count) == data, "and their bytes are the whole image")
        }

        named("FlashEngine.testAllTargetsFailingIsTheFirstFailureNotPartial") {
            let s = Scratch()
            let data = image(50_000)
            let (out, _) = goMulti(s, data, sinks: 2, config: config(data, chunk: 4096), makeIO: { _ in
                var io = FlashIO.system
                io.pwrite = { _, _, _, _ in errno = EIO; return -1 }
                return io
            })
            suite.expect(out.exit == .ioError && out.sinks.allSatisfy { $0.outcome.exit == .ioError && $0.outcome.written == 0 }, "every target failed: exit 5 like v1, got \(out.exit)")
        }

        named("FlashEngine.testAFlushFailureDropsOnlyThatTarget") {
            let s = Scratch()
            let data = image(30_000)
            let (out, _) = goMulti(s, data, sinks: 2, config: config(data), makeIO: { fds in
                var io = FlashIO.system
                io.synchronize = { $0 == fds[0] ? false : true }
                return io
            })
            suite.expect(out.sinks[0].outcome.exit == .ioError && out.sinks[1].outcome.exit == .ok && out.exit == .partial,
                         "target 0's flush fails, target 1 is fine: \(out.sinks.map(\.outcome.exit))")
        }

        named("FlashEngine.testOnlyTheCorruptedTargetFailsVerification") {
            let s = Scratch()
            let data = image(100_000)
            let (out, _) = goMulti(s, data, sinks: 2, config: config(data, chunk: 4096), makeIO: { fds in
                var io = FlashIO.system
                let real = io.pread
                io.pread = { fd, buf, n, off in
                    let got = real(fd, buf, n, off)
                    if fd == fds[1] && off == 0 && got > 0 { buf.storeBytes(of: buf.load(as: UInt8.self) ^ 0xff, as: UInt8.self) }
                    return got
                }
                return io
            })
            suite.expect(out.sinks[0].outcome.verified && out.sinks[1].outcome.exit == .verifyMismatch && out.exit == .partial,
                         "target 1 reads back wrong, target 0 does not: \(out.sinks.map(\.outcome.exit)) \(out.exit)")
        }

        named("FlashEngine.testCancelStopsEveryTarget") {
            let s = Scratch()
            let data = image(100_000)
            var polls = 0
            let (out, _) = goMulti(s, data, sinks: 2, config: config(data, chunk: 4096), cancelled: { polls += 1; return polls > 2 })
            suite.expect(out.exit == .cancelledOrShortInput && out.sinks.allSatisfy { $0.outcome.written == 8192 && !$0.outcome.verified },
                         "both targets stop at the same chunk: \(out.sinks.map(\.outcome))")
        }

        named("FlashEngine.testCloneEngineOverRegularFilesNeedsNoExpectedHash") {
            let s = Scratch()
            let data = image(200_000)
            var cfg = config(data, chunk: 8192); cfg.expectedSHA256 = nil
            let (out, urls) = goMulti(s, data, sinks: 2, config: cfg)
            suite.expect(out.exit == .ok && out.sha256 == sha(data), "no --sha256: the targets verify against the in-flight hash: \(out)")
            suite.expect(out.sinks.allSatisfy(\.outcome.verified) && urls.allSatisfy { bytes($0).prefix(data.count) == data }, "both targets hold the source bytes")
            // A target that reads back differently is caught against the IN-FLIGHT hash, though none was supplied.
            let (bad, _) = goMulti(s, data, sinks: 2, config: cfg, makeIO: { fds in
                var io = FlashIO.system
                let real = io.pread
                io.pread = { fd, buf, n, off in
                    let got = real(fd, buf, n, off)
                    if fd == fds[0] && off == 0 && got > 0 { buf.storeBytes(of: buf.load(as: UInt8.self) ^ 0x01, as: UInt8.self) }
                    return got
                }
                return io
            })
            suite.expect(bad.sinks[0].outcome.exit == .verifyMismatch && bad.sinks[1].outcome.verified, "clone verify has teeth: \(bad.sinks.map(\.outcome.exit))")
        }

        named("FlashEngine.testCloneSourceSwappedDuringTheCopyIsRefused") {
            let s = Scratch()
            let data = image(100_000)
            var cfg = config(data, chunk: 4096); cfg.expectedSHA256 = nil
            let (out, _) = goMulti(s, data, sinks: 2, config: cfg, sourceStillTheSame: { false })
            suite.expect(out.exit == .identityMismatch && out.sinks.allSatisfy { !$0.outcome.verified },
                         "a source that changed identity makes every target untrustworthy: \(out.exit)")
        }

        named("FlashEngine.testOverallExitTable") {
            suite.expect(FlashEngine.overallExit([.ok]) == .ok && FlashEngine.overallExit([.ok, .ok, .ok]) == .ok, "all ok")
            suite.expect(FlashEngine.overallExit([.ok, .ioError]) == .partial && FlashEngine.overallExit([.verifyMismatch, .ok, .ioError]) == .partial, "some ok, some not: 9")
            suite.expect(FlashEngine.overallExit([.ioError, .verifyMismatch]) == .ioError, "none ok: the first failure")
            suite.expect(FlashEngine.overallExit([.cancelledOrShortInput, .cancelledOrShortInput]) == .cancelledOrShortInput, "cancelled stays 6")
            suite.expect(FlashEngine.overallExit([.identityMismatch]) == .identityMismatch, "one drive behaves as in v1")
            suite.expect(FlashEngine.overallExit([]) == .usage, "no targets is a usage error")
        }

        /// Runs `FlashEngine.read` over a regular file; the output is another regular file.
        func goRead(_ s: Scratch, _ data: Data, hashOnly: Bool = false, block: Int = 512, chunk: Int = 65536,
                    io: FlashIO = .system, cancelled: @escaping () -> Bool = { false },
                    same: @escaping () -> Bool = { true }) -> (outcome: FlashReadOutcome, output: Data) {
            let src = s.source(data)
            let out = s.sink()
            defer { close(src); close(out.fd) }
            let outcome = FlashEngine.read(source: src, output: out.fd,
                                           config: FlashReadConfig(size: UInt64(data.count), blockSize: block, chunkBytes: chunk, hashOnly: hashOnly),
                                           io: io, cancelled: cancelled, deviceStillTheSame: same, phase: { _ in }, progress: { _, _, _ in })
            return (outcome, (try? Data(contentsOf: out.url)) ?? Data())
        }

        named("FlashEngine.testReadStreamsTheWholeDriveAndHashesIt") {
            let s = Scratch()
            let data = image(200_192)  // 391 blocks of 512
            let (outcome, output) = goRead(s, data)
            suite.expect(outcome.exit == .ok && outcome.bytes == 200_192 && outcome.sha256 == sha(data), "read ok, size and hash: \(outcome)")
            suite.expect(output == data, "the stream is the drive, byte for byte")
            let (hashOnly, nothing) = goRead(s, data, hashOnly: true)
            suite.expect(hashOnly.exit == .ok && hashOnly.sha256 == sha(data) && nothing.isEmpty, "--hash-only hashes and writes nothing: \(hashOnly), \(nothing.count) bytes")
        }

        named("FlashEngine.testReadRdevMismatch") {  // B6
            let s = Scratch()
            let data = image(100_352)
            let (swapped, _) = goRead(s, data, same: { false })
            suite.expect(swapped.exit == .identityMismatch && swapped.sha256.isEmpty,
                         "a drive swapped or replugged during the read is exit 4 and carries no hash: \(swapped)")
            var asked = 0
            let (fine, _) = goRead(s, data, same: { asked += 1; return true })
            suite.expect(fine.exit == .ok && asked == 1, "the recheck runs once, after the last chunk: asked \(asked)")
            suite.expect(!FlashEngine.confirmOpenedDevice(openedRdev: (1, 16), expectedRdev: (1, 16), registryIDNow: 78, expectedRegistryID: 77),
                         "and the post-open check is the same registry comparison the writer uses")
        }

        named("FlashEngine.testReadCancelBrokenPipeAndShortDrive") {
            let s = Scratch()
            let data = image(300_032)
            var polls = 0
            let (cancelled, _) = goRead(s, data, chunk: 4096, cancelled: { polls += 1; return polls > 3 })
            suite.expect(cancelled.exit == .cancelledOrShortInput && cancelled.bytes == 12_288 && cancelled.sha256.isEmpty,
                         "cancel is exit 6 with no hash: \(cancelled)")
            var io = FlashIO.system
            io.write = { _, _, _ in errno = EPIPE; return -1 }
            let (pipe, _) = goRead(s, data, io: io)
            suite.expect(pipe.exit == .cancelledOrShortInput && pipe.sha256.isEmpty, "a closed pipe is exit 6 and never a success: \(pipe)")
            // A SIGTERM that interrupts a blocked write() can come back as a short count: the loop must notice the cancel.
            var trickle = FlashIO.system
            var polls2 = 0
            trickle.write = { _, _, _ in polls2 += 1; return 1 }
            let (slow, _) = goRead(s, data, chunk: 4096, io: trickle, cancelled: { polls2 >= 5 })
            suite.expect(slow.exit == .cancelledOrShortInput && slow.message == "cancelled" && polls2 == 5,
                         "a cancel noticed between short writes ends the read at once: \(slow), writes \(polls2)")
            var short = FlashIO.system
            let realPread = short.pread
            short.pread = { fd, buf, n, off in off >= 65536 ? 0 : realPread(fd, buf, n, off) }
            let (cut, _) = goRead(s, data, io: short)
            suite.expect(cut.exit == .ioError && cut.sha256.isEmpty, "a drive that ends early is an I/O error, not a short image: \(cut)")
        }

        return count
    }
}
