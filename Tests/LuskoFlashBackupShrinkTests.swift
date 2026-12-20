// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5: the backup pipeline WITH the shrink stage, against the real pinned e2fsck/resize2fs and the
// same ext fixtures as the shrink suite (Tests/Fixtures/shrink/make-fixtures.sh). The drive is a scripted
// stand-in for the root tool that streams a fixture image; everything after the read is the real code.
// Oracles are independent of the code under test: `e2fsck -fn` on the decoded artifact, `debugfs cat`
// hashes of files (one in the LAST block group), exact sizes, the source file's SHA-256. Without the
// pinned build every case reports SKIPPED; LUSKO_SHRINK_REQUIRE_HELPERS=1 turns a skip into a failure.
// Run by `--test-suite=lusko-flash-shrink`. Mutation X1 (Tests/LuskoFlashBackupMutations.sh --shrink).

import Foundation

enum LuskoFlashBackupShrinkTests {
    typealias T = LuskoFlashShrinkSessionTests
    typealias S = BackupTestSupport

    static func environment(_ free: UInt64 = 100 << 30) -> BackupPreflightEnvironment { S.environment(free: free) }

    static func request(_ dir: String, media: UInt64, format: BackupArchiveFormat, shrink: Bool = true, keepRaw: Bool = false) -> BackupRequest {
        var request = S.request(media: media, dir: dir, format: format, shrink: shrink)
        request.extraFreeMiB = 16
        request.keepRaw = keepRaw
        return request
    }

    static func backup(_ env: T.Env, image: URL, dir: String, format: BackupArchiveFormat, shrink: Bool = true, keepRaw: Bool = false,
                       progress: @escaping (BackupProgress) -> Void = { _ in }) -> (BackupResult, BackupPipeline) {
        let media = T.size(image) ?? 0
        let launcher = FakeBackupReadLauncher(.init(imagePath: image.path, pieceSize: 1 << 20))
        let engine = BackupPipeline(launcher: launcher, e2fs: env.helpers, environment: environment())
        return (engine.run(request(dir, media: media, format: format, shrink: shrink, keepRaw: keepRaw), progress: progress), engine)
    }

    /// Decodes an artifact with the RESTORE decoder into a plain image file.
    static func decode(_ artifact: String, to url: URL) -> Bool {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        do {
            try FlashSourceReader.decode(plan: FlashSourceReader.plan(path: artifact), cancel: { false }) { bytes in
                var done = 0
                while done < bytes.count {
                    let n = write(fd, bytes.baseAddress! + done, bytes.count - done)
                    if n <= 0 { throw FlashSourceError.unreadable("write") }
                    done += n
                }
            }
            return true
        } catch { return false }
    }

    static func leftovers(_ dir: String) -> [String] { S.listing(dir).filter { $0.hasPrefix(".mixer-shrink") } }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: @escaping (T.Env) -> Void) {
            count += 1
            suite.run(name) {
                guard let env = T.shared else {
                    if T.requireHelpers {
                        suite.expect(false, "\(name): the pinned e2fsprogs build or the fixtures are unavailable (LUSKO_SHRINK_REQUIRE_HELPERS=1)")
                    } else {
                        print("\(name): SKIPPED (no Vendor/build-e2fsprogs; run Tools/lusko-build-e2fsprogs.sh)")
                        suite.expect(true, "skipped")
                    }
                    return
                }
                body(env)
            }
        }

        named("backup.shrinkThenArchiveRestorable") { env in
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            guard let input = T.makeImage(env, ws, fixture: "ext4"), let before = T.sha256(file: input), let media = T.size(input) else { suite.expect(false, "image built"); return }
            let (result, _) = backup(env, image: input, dir: dir, format: .tarXz)
            guard case .completed(let done) = result else { suite.expect(false, "the backup completes: \(result)"); return }
            suite.expect(done.shrunk && !done.repaired && done.shrinkNote == nil, "shrunk, nothing repaired: \(done)")
            suite.expect(S.listing(dir) == ["pi.tar.xz", "pi.tar.xz.lusko.json", "pi.tar.xz.sha256"], "intermediates are gone, no work directory is left: \(S.listing(dir))")
            suite.expect(done.imageBytes < media * 8 / 10, "the image is smaller than the card: \(done.imageBytes) of \(media)")
            let restored = ws.file("restored.img")
            suite.expect(decode(done.artifactPath, to: restored), "the artifact decodes with the restore decoder")
            suite.expect(T.size(restored) == done.imageBytes, "decoded size is the shrunk image's size: \(String(describing: T.size(restored)))")
            suite.expect(T.sha256(file: restored) == done.imageSHA256, "decoded hash equals the recorded image hash")
            suite.expect(T.fsckStatus(env, restored, offset: T.rootOffset) == 0, "e2fsck -fn on the restored filesystem exits 0")
            let want = T.expectations(env, "ext4")
            suite.expect(T.debugfsCatSHA(env, restored, offset: T.rootOffset, "/data/tail.bin") == want["tail"], "the file in the last block group survived")
            suite.expect(T.debugfsCatSHA(env, restored, offset: T.rootOffset, "/data/blob.bin") == want["blob"], "so did the blob")
            guard let source = LuskoFlashFileSource(url: restored) else { suite.expect(false, "reopen"); return }
            suite.expect(source.read(at: 0x1B8, count: 4)?.flashLE32(0) == 0xA1B2_C3D4, "the MBR disk signature is unchanged")
            if let prepared = try? LuskoFlashRestoreSource.prepare(path: done.artifactPath) {
                suite.expect(prepared.checksum == .verified && prepared.meta?.shrunk == true && prepared.meta?.table == "mbr"
                             && prepared.meta?.sourceMediaBytes == media && prepared.meta?.repaired == nil, "sidecar metadata: \(String(describing: prepared.meta))")
            } else { suite.expect(false, "the restore path accepts the sidecars") }
            suite.expect(T.sha256(file: input) == before, "the source image was never touched")
        }

        named("backup.keepUnshrunkImageIsTheDrivesBytes") { env in
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            guard let input = T.makeImage(env, ws, fixture: "ext4"), let before = T.sha256(file: input) else { suite.expect(false, "image built"); return }
            let (result, _) = backup(env, image: input, dir: dir, format: .img, keepRaw: true)
            guard case .completed(let done) = result else { suite.expect(false, "completes: \(result)"); return }
            suite.expect(done.shrunk && done.keptImages == [dir + "/pi.raw.img"], "the unshrunk image is reported: \(done.keptImages)")
            suite.expect(S.listing(dir) == ["pi.img", "pi.img.lusko.json", "pi.img.sha256", "pi.raw.img"], "\(S.listing(dir))")
            suite.expect(T.sha256(file: URL(fileURLWithPath: dir + "/pi.raw.img")) == before, "the kept image is byte-identical to the drive")
            suite.expect((T.size(URL(fileURLWithPath: dir + "/pi.img")) ?? .max) < (T.size(input) ?? 0), "and the artifact is the smaller shrunk image")
        }

        named("backup.withoutShrinkIsByteIdentical") { env in
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            guard let input = T.makeImage(env, ws, fixture: "ext4"), let before = T.sha256(file: input) else { suite.expect(false, "image built"); return }
            let (result, _) = backup(env, image: input, dir: dir, format: .img, shrink: false)
            guard case .completed(let done) = result else { suite.expect(false, "completes: \(result)"); return }
            suite.expect(!done.shrunk && done.imageSHA256 == before && T.sha256(file: URL(fileURLWithPath: done.artifactPath)) == before, "the Shrink option off leaves the drive's bytes alone")
        }

        named("backup.unsupportedLayoutBacksUpUnshrunkWithTheReason") { env in
            let ws = T.Workspace()
            let cases: [(String, LuskoFlashSparseSource, LuskoFlashShrinkRefusal, String)] = [
                ("btrfs", LuskoFlashShrinkFixtures.mbrImage(parts: [.init(type: 0x0C, start: 2048, sectors: 8192, probe: nil), .init(start: 10_240, sectors: 118_784, probe: LuskoFlashShrinkFixtures.btrfs)], diskSectors: 131_072),
                 .notExt(.btrfs), "only ext2, ext3 and ext4"),
                ("logical", LuskoFlashShrinkFixtures.mbrImage(parts: [.init(type: 0x0C, start: 2048, sectors: 8192, probe: nil), .init(type: 0x05, start: 10_240, sectors: 118_784, probe: nil)], diskSectors: 131_072),
                 .logicalPartitions, "logical"),
            ]
            for (name, image, refusal, words) in cases {
                let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
                let input = ws.file("\(name).img")
                guard T.materialize(image, to: input), let before = T.sha256(file: input) else { suite.expect(false, "\(name) image written"); continue }
                let (result, _) = backup(env, image: input, dir: dir, format: .zip)
                guard case .completed(let done) = result else { suite.expect(false, "\(name): the backup still completes: \(result)"); continue }
                suite.expect(!done.shrunk && done.shrinkNote == refusal.message && done.shrinkNote?.contains(words) == true, "\(name): the reason is shown: \(String(describing: done.shrinkNote))")
                suite.expect(done.imageSHA256 == before, "\(name): the archive holds the drive's exact bytes")
                suite.expect(S.listing(dir) == ["pi.zip", "pi.zip.lusko.json", "pi.zip.sha256"], "\(name): \(S.listing(dir))")
            }
        }

        named("backup.repairedFlagSurfaces") { env in  // X1
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            // A filesystem whose free-block count is wrong: `e2fsck -f -y` fixes it and exits 1.
            let fixtures = ws.file("fx")
            try? FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: env.fixtures.appendingPathComponent("ext4.part"), to: fixtures.appendingPathComponent("damaged.part"))
            try? FileManager.default.copyItem(at: env.fixtures.appendingPathComponent("ext4.expect"), to: fixtures.appendingPathComponent("damaged.expect"))
            let poke = T.exec(env.debugfs, ["-w", "-R", "ssv free_blocks_count 5", fixtures.appendingPathComponent("damaged.part").path])
            suite.expect(poke.status == 0, "precondition: the fixture was damaged")
            let local = T.Env(helpers: env.helpers, debugfs: env.debugfs, fixtures: fixtures)
            guard let input = T.makeImage(local, ws, fixture: "damaged") else { suite.expect(false, "image built"); return }
            let probe = ws.file("probe.part")
            try? FileManager.default.copyItem(at: fixtures.appendingPathComponent("damaged.part"), to: probe)
            suite.expect(T.exec(env.helpers.e2fsck, ["-f", "-y", probe.path]).status == 1, "precondition: `e2fsck -f -y` repairs the fixture and exits 1")
            let (result, _) = backup(env, image: input, dir: dir, format: .tarGz)
            guard case .completed(let done) = result else { suite.expect(false, "completes: \(result)"); return }
            suite.expect(done.shrunk && done.repaired, "the result says the filesystem was repaired: \(done)")
            if let prepared = try? LuskoFlashRestoreSource.prepare(path: done.artifactPath) {
                suite.expect(prepared.meta?.repaired == true, "and so does the sidecar: \(String(describing: prepared.meta))")
            } else { suite.expect(false, "restore path reads the artifact") }
            let restored = ws.file("restored.img")
            suite.expect(decode(done.artifactPath, to: restored) && T.fsckStatus(env, restored, offset: T.rootOffset) == 0, "the repaired, shrunk filesystem is clean")
            suite.expect(T.debugfsCatSHA(env, restored, offset: T.rootOffset, "/data/tail.bin") == T.expectations(env, "ext4")["tail"], "and its data is intact")
        }

        named("backup.shrinkFailureKeepsTheRawImage") { env in
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            guard let input = T.makeImage(env, ws, fixture: "corrupt"), let before = T.sha256(file: input) else { suite.expect(false, "image built"); return }
            let (result, _) = backup(env, image: input, dir: dir, format: .tarXz)
            guard case .failed(let failure) = result else { suite.expect(false, "an unrepairable filesystem fails the shrink: \(result)"); return }
            suite.expect(failure.stage == .shrinking, "at the shrink stage: \(failure.stage)")
            if case .shrink(let text) = failure.reason { suite.expect(text.contains("exited 8"), "the reason names e2fsck's status: \(text)") } else { suite.expect(false, "reason: \(failure.reason)") }
            suite.expect(failure.keptImages == [dir + "/pi.raw.img"], "the complete raw image is kept and reported: \(failure.keptImages)")
            suite.expect(T.sha256(file: URL(fileURLWithPath: dir + "/pi.raw.img")) == before, "and it is the drive's exact bytes")
            suite.expect(S.listing(dir) == ["pi.raw.img"], "no artifact, no sidecars, no work files: \(S.listing(dir))")
        }

        named("backup.cancelDuringShrinkKeepsTheRawImage") { env in
            let ws = T.Workspace()
            let dir = S.tempDir("bshrink"); defer { S.remove(dir) }
            guard let input = T.makeImage(env, ws, fixture: "ext4"), let before = T.sha256(file: input) else { suite.expect(false, "image built"); return }
            let media = T.size(input) ?? 0
            let launcher = FakeBackupReadLauncher(.init(imagePath: input.path, pieceSize: 1 << 20))
            let engine = BackupPipeline(launcher: launcher, e2fs: env.helpers, environment: environment())
            var cancelled = false
            let result = engine.run(request(dir, media: media, format: .tarXz)) { progress in
                if progress.stage == .shrinking, (progress.fraction ?? 0) > 0.3, !cancelled { cancelled = true; engine.cancel() }
            }
            suite.expect(cancelled, "the cancel landed inside the shrink")
            guard case .cancelled(let cancellation) = result else { suite.expect(false, "cancelled: \(result)"); return }
            suite.expect(cancellation.stage == .shrinking && cancellation.keptImages == [dir + "/pi.raw.img"], "\(cancellation)")
            suite.expect(T.sha256(file: URL(fileURLWithPath: dir + "/pi.raw.img")) == before, "the complete raw image is kept, byte-identical")
            suite.expect(S.listing(dir) == ["pi.raw.img"], "the shrink's partial output and work directory are deleted: \(S.listing(dir))")
        }

        named("backup.standaloneShrinkTool") { env in
            let ws = T.Workspace()
            guard let input = T.makeImage(env, ws, fixture: "ext4"), let before = T.sha256(file: input), let inputBytes = T.size(input) else { suite.expect(false, "image built"); return }
            let shrinker = BackupImageShrinker(helpers: env.helpers)
            let output = ws.file("small.img")
            var fractions: [Double] = []
            let result = shrinker.run(input: input, output: output, extraFreeMiB: 16) { fraction, _ in fractions.append(fraction) }
            guard case .shrunk(let inBytes, let outBytes, let repaired, let path) = result else { suite.expect(false, "shrinks: \(result)"); return }
            suite.expect(inBytes == inputBytes && outBytes == T.size(output) && outBytes < inputBytes && !repaired && path == output.path, "\(result)")
            suite.expect(T.fsckStatus(env, output, offset: T.rootOffset) == 0, "the output filesystem is clean")
            suite.expect(T.sha256(file: input) == before, "the input is untouched")
            suite.expect(!fractions.isEmpty && fractions.last ?? 0 > 0.5, "progress is reported")
            // Same file in and out is refused, an unsupported layout is explained, a cancel leaves nothing.
            if case .failed = shrinker.run(input: input, output: input) { suite.expect(true, "output = input refused") } else { suite.expect(false, "output = input must be refused") }
            let btrfs = ws.file("btrfs.img")
            let image = LuskoFlashShrinkFixtures.mbrImage(parts: [.init(type: 0x0C, start: 2048, sectors: 8192, probe: nil), .init(start: 10_240, sectors: 118_784, probe: LuskoFlashShrinkFixtures.btrfs)], diskSectors: 131_072)
            suite.expect(T.materialize(image, to: btrfs), "btrfs image written")
            if case .refused(let message) = shrinker.run(input: btrfs, output: ws.file("b-out.img")) { suite.expect(message.contains("btrfs"), "explained: \(message)") } else { suite.expect(false, "btrfs is refused") }
            let again = BackupImageShrinker(helpers: env.helpers)
            let cancelOut = ws.file("cancelled.img")
            var requested = false
            let cancelResult = again.run(input: input, output: cancelOut, extraFreeMiB: 16) { fraction, _ in
                if fraction > 0.3, !requested { requested = true; again.cancel() }
            }
            suite.expect(cancelResult == .cancelled && !FileManager.default.fileExists(atPath: cancelOut.path) && ws.leftovers().isEmpty, "cancelled leaves no output: \(cancelResult)")
        }

        return count
    }
}
