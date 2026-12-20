// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I1/I4: the source side of a flash. Pure rules (extension table, zip entry pick, source-on-
// target) plus the real decoders against the fixtures in Tests/Fixtures/flash (regenerate with
// make-source-fixtures.py). The dmg row needs `hdiutil attach`, which works on a test Mac but not on
// every host: it is pinned in Tests/LuskoFlashDeviceTests.sh and here only up to `plan`.
// Mutation M15 in Tests/LuskoFlashMutations.sh.

import Foundation

enum LuskoFlashSourcesTests {
    static let imageSHA = "f0b65d997937764656ea93a270f9df706fff64c59552ef5dd3b736847b802504"
    static let imageBytes: UInt64 = 4_194_304
    static var dir: URL { LuskoFlashPolicyTests.fixtures }
    static func path(_ name: String) -> String { dir.appendingPathComponent(name).path }

    static func prepared(_ name: String) throws -> FlashPreparedSource {
        try FlashSourceReader.prepare(plan: FlashSourceReader.plan(path: path(name)))
    }

    static func fails(_ name: String, _ matches: (FlashSourceError) -> Bool) -> Bool {
        do { _ = try prepared(name); return false } catch let error as FlashSourceError { return matches(error) } catch { return false }
    }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        named("FlashSources.testExtensionTable") {
            let table: [(String, FlashSourceKind?)] = [
                ("a.img", .raw), ("a.ISO", .raw), ("a.bin", .raw), ("a.raw", .raw),
                ("a.img.gz", .gzip), ("a.GZ", .gzip), ("a.img.bz2", .bzip2), ("a.img.xz", .xz),
                ("a.zip", .zip), ("a.dmg", .dmg), ("a.DMG", .dmg),
                ("a.txt", nil), ("a", nil), ("a.img.7z", .archive), ("a.tar", .archive), ("a.sparseimage", nil)]
            for (name, kind) in table {
                suite.expect(FlashSources.kind(forPath: name) == kind, "\(name) -> \(String(describing: kind))")
            }
        }

        named("FlashSources.testZipEntryPick") {
            func pick(_ names: [String]) -> Result<String, FlashSourceError> { FlashSources.pickZipEntry(names) }
            suite.expect(pick(["README.txt", "__MACOSX/._image.img", "pi/image.img"]) == .success("pi/image.img"),
                         "one image among noise")
            suite.expect(pick(["a.iso"]) == .success("a.iso"), "an iso")
            suite.expect(pick(["notes.txt"]) == .failure(.zipHasNoImage), "no image")
            suite.expect(pick([]) == .failure(.zipHasNoImage), "an empty archive")
            suite.expect(pick(["img/"]) == .failure(.zipHasNoImage), "a directory named like an image is ignored")
            suite.expect(pick(["__MACOSX/._a.img"]) == .failure(.zipHasNoImage), "resource-fork entries are ignored")
            suite.expect(pick(["x/._b.img"]) == .failure(.zipHasNoImage), "._ files are ignored anywhere")
            suite.expect(pick(["a.img", "b.iso"]) == .failure(.zipHasSeveralImages(["a.img", "b.iso"])), "two images are ambiguous")
            suite.expect(FlashSources.unzipLiteral("a[1]*?\\.img") == "a\\[1\\]\\*\\?\\\\.img", "glob characters in an entry name are escaped")
        }

        named("FlashSources.testSourceOnTargetRefused") {  // M15
            suite.expect(FlashSources.sourceIsOnTarget(sourceWholeDisks: ["disk6"], target: "disk6"), "an image on the target is refused")
            suite.expect(!FlashSources.sourceIsOnTarget(sourceWholeDisks: ["disk3", "disk0"], target: "disk6"), "an image elsewhere is fine")
            suite.expect(!FlashSources.sourceIsOnTarget(sourceWholeDisks: [], target: "disk6"), "no known source disk is not 'on the target'")
            let data = LuskoFlashPolicyTests.fixture("root.plist")
            suite.expect(FlashSources.wholeDisks(infoPlist: data) == ["disk0", "disk3"],
                         "a file on the boot volume lives on disk3 AND its physical store's disk0: \(FlashSources.wholeDisks(infoPlist: data))")
            suite.expect(FlashSources.wholeDisks(infoPlist: Data("x".utf8)).isEmpty, "garbage yields no disks")
            let here = FlashSources.deviceIdentifier(ofPath: NSTemporaryDirectory())
            suite.expect(here?.hasPrefix("disk") == true, "statfs maps a real path to a BSD device: \(String(describing: here))")
        }

        named("FlashSourceReader.testRawFileIsMeasuredExactly") {
            let p = try? prepared("image.img")
            suite.expect(p?.bytes == imageBytes && p?.sha256 == imageSHA, "raw image: 4194304 bytes, pinned hash: \(String(describing: p))")
            suite.expect(p?.plan.kind == .raw, "classified raw")
        }

        named("FlashSourceReader.testGzipDecodesToThePinnedImage") {
            let p = try? prepared("image.img.gz")
            suite.expect(p?.bytes == imageBytes && p?.sha256 == imageSHA, "gz: \(String(describing: p))")
        }

        named("FlashSourceReader.testBzip2DecodesToThePinnedImage") {
            let p = try? prepared("image.img.bz2")
            suite.expect(p?.bytes == imageBytes && p?.sha256 == imageSHA, "bz2: \(String(describing: p))")
        }

        named("FlashSourceReader.testXZDecodesToThePinnedImage") {
            let p = try? prepared("image.img.xz")
            suite.expect(p?.bytes == imageBytes && p?.sha256 == imageSHA, "xz via libcompression: \(String(describing: p))")
        }

        named("FlashSourceReader.testZipPicksTheOneImageEntry") {
            let p = try? prepared("image.zip")
            suite.expect(p?.bytes == imageBytes && p?.sha256 == imageSHA, "zip: \(String(describing: p))")
            suite.expect(p?.plan.zipEntry == "pi/image.img", "the entry is pi/image.img: \(String(describing: p?.plan.zipEntry))")
        }

        named("FlashSourceReader.testZipWithZeroOrSeveralImagesIsRefused") {
            suite.expect(fails("no-image.zip") { $0 == .zipHasNoImage }, "no image entry")
            suite.expect(fails("two-images.zip") { $0 == .zipHasSeveralImages(["a.img", "b.iso"]) }, "two image entries")
        }

        named("FlashSourceReader.testTruncatedArchivesFailTheDecodePass") {
            suite.expect(fails("truncated.img.xz") { if case .decoderFailed = $0 { return true } else { return false } },
                         "a truncated .xz fails before anything is erased")
            suite.expect(fails("truncated.img.gz") { if case .decoderFailed = $0 { return true } else { return false } },
                         "a truncated .gz fails before anything is erased")
        }

        named("FlashSourceReader.testRefusals") {
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-flash-src-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let text = scratch.appendingPathComponent("notes.txt"); try? Data("x".utf8).write(to: text)
            let empty = scratch.appendingPathComponent("empty.img"); try? Data().write(to: empty)
            let bundle = scratch.appendingPathComponent("disk.sparsebundle")
            try? FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)

            func plan(_ url: URL) -> FlashSourceError? {
                do { _ = try FlashSourceReader.plan(path: url.path); return nil } catch { return error as? FlashSourceError }
            }
            suite.expect(plan(text) == .unsupported(".txt"), "an unknown extension is unsupported")
            suite.expect(plan(bundle) == .sparseBundle, "a sparsebundle directory is refused")
            suite.expect(plan(scratch.appendingPathComponent("missing.img")) == .unreadable("no such file"), "a missing file")
            do { _ = try FlashSourceReader.prepare(plan: FlashSourceReader.plan(path: empty.path)); suite.expect(false, "empty image accepted") }
            catch { suite.expect((error as? FlashSourceError) == .emptyImage, "an empty image is refused: \(error)") }
        }

        named("FlashSourceReader.testCancelAndSinkFailureStopTheDecoder") {
            let plan = try! FlashSourceReader.plan(path: path("image.img.gz"))
            var chunks = 0
            do {
                try FlashSourceReader.decode(plan: plan, cancel: { chunks > 0 }) { _ in chunks += 1 }
                suite.expect(false, "cancel was ignored")
            } catch { suite.expect((error as? FlashSourceError) == .cancelled && chunks == 1, "cancel stops after the first chunk: \(error), \(chunks)") }

            struct PipeClosed: Error {}
            do {
                try FlashSourceReader.decode(plan: plan, cancel: { false }) { _ in throw PipeClosed() }
                suite.expect(false, "sink failure was ignored")
            } catch { suite.expect(error is PipeClosed, "a failing sink (the helper's stdin closing) propagates: \(error)") }
        }

        named("FlashSourceReader.testDMGPlanAndAttachPlistParsing") {
            let plan = try? FlashSourceReader.plan(path: path("image-udzo.dmg"))
            suite.expect(plan?.kind == .dmg && plan?.zipEntry == nil, "the UDZO fixture plans as a dmg (and is not encrypted): \(String(describing: plan))")
            let attach: [String: Any] = ["system-entities": [
                ["dev-entry": "/dev/disk7s1"], ["dev-entry": "/dev/disk7"], ["content-hint": "no dev entry"]]]
            let data = (try? PropertyListSerialization.data(fromPropertyList: attach, format: .xml, options: 0)) ?? Data()
            suite.expect(FlashSourceReader.wholeDevice(fromAttachPlist: data) == "disk7", "the whole disk, not its slice, is chosen")
            suite.expect(FlashSourceReader.wholeDevice(fromAttachPlist: Data("x".utf8)) == nil, "garbage yields nothing")
        }

        return count
    }
}
