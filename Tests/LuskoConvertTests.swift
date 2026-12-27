// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter: real pictures, video and sound made here, converted by the engine the app runs, then opened and measured.
// Every source is hashed before and after. The ffmpeg cases use the binaries fetched into Vendor/ytdlp/build (the ones the
// app ships), else Homebrew's; without either they are skipped and say so. What no test here can do: the window itself.

import AVFoundation
import Combine
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit

enum LuskoConvertTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testNothingAppearsUntilItIsAdded", registration),
            ("testChoicesSurviveARestartAndAPresetApplies", options),
            ("testKindsFormatsAndSizes", kinds),
            ("testANewFileNeverReplacesOne", naming),
            ("testPicturesInEveryFormat", pictures),
            ("testAPictureFitsUnderASizeOrNothingIsSaved", pictureLimit),
            ("testPicturesIntoOnePDF", onePDF),
            ("testVideo", video),
            ("testAVideoWhoseSoundRunsLongerBecomesAGIF", longerSound),
            ("testSoundOutOfAVideo", soundFromVideo),
            ("testAStillScreenFillsItsLimit", stillScreen),
            ("testResolutionAndCrop", resolutionAndCrop),
            ("testWhatAVideoWillBecomeIsSaid", expectations),
            ("testSoundFiles", sound),
            ("testSoundSamplesWithoutAnAudioQueue", samples),
            ("testLowRateSoundBecomesM4A", lowRateSound),
            ("testSoundFromAVideoLeavesThePlaceBehind", soundWithoutPlace),
            ("testWithoutFFmpegItSaysSo", withoutFFmpeg),
            ("testWithFFmpeg", withFFmpeg),
            ("testCancelLeavesNothing", cancelling),
            ("testCancelDoesNotWaitForFFprobe", cancellingProbe),
            ("testLongNames", longNames),
            ("testTwentyFourBitsStayTwentyFour", deepSound),
            ("testWhatSoundIsLeftOutIsSaid", leftOut),
            ("testAPDFOpenedDuringASaveWaits", waitingPages),
            ("testAPDFDroppedDuringASaveIsAdded", droppedDuringSave),
            ("testGermanHasItsOwnWords", german),
        ]
        // Real encoders: if one ever hangs, the run ends here and says where, instead of holding the build slot.
        var current = ""
        let lock = NSLock()
        let watchdog = DispatchSource.makeTimerSource(queue: .global())
        watchdog.schedule(deadline: .now() + 240)
        watchdog.setEventHandler {
            print("TESTS FAILED: LuskoConvertTests hung in \(lock.withLock { current }) after 240 s")
            fflush(stdout)
            _exit(1)
        }
        watchdog.resume()
        defer { watchdog.cancel() }
        for (name, body) in cases {
            lock.withLock { current = name }
            suite.run("LuskoConvertTests.\(name)") { body(suite) }
            fflush(stdout)
        }
        return cases.count
    }

    // MARK: Decisions

    private static func registration(_ suite: TestSuite) {
        suite.expect(AppFeature(rawValue: "convert") != nil, "the catalog has it")
        suite.expect(!LuskoConvertFeature.descriptor.availableByDefault, "it is not added until somebody adds it")
        suite.expect(LuskoRegistry.kind(forID: "convert") != nil, "the registry claims it")
        suite.expect(LuskoNavCatalog.all.contains { $0.id == "convert" }, "it is listed")
    }

    private static func options(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.lusko-convert.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoConvertDefaults.load(defaults) == LuskoConvertOptions(), "the start")
        var options = LuskoConvertOptions()
        options.formats = [.picture: .png, .video: .webm, .audio: .flac]
        options.megabytes = 2.5
        options.place = .folder
        options.folder = "/tmp/out"
        options.onePDF = true
        options.pages = .png
        options.resolution = .p720
        options.crop = .square
        LuskoConvertDefaults.save(options, defaults)
        suite.expect(LuskoConvertDefaults.load(defaults) == options, "everything comes back")
        suite.expect(options.limit == 2_500_000, "2.5 MB is 2,500,000 bytes")
        defaults.set("mp3", forKey: LuskoConvertDefaults.formatKey(.picture))
        suite.expect(LuskoConvertDefaults.load(defaults).format(for: .picture) == .jpeg, "a picture cannot become an MP3")

        let preset = LuskoConvertPreset(formats: [.video: .m4a, .audio: .png], megabytes: 0)
        let applied = preset.applied(to: options)
        suite.expect(applied.format(for: .video) == .m4a && applied.format(for: .audio) == .flac && applied.limit == nil,
                     "a preset takes what fits and leaves the rest")
        suite.expect(LuskoConvertPreset().applied(to: options) == options, "an empty preset changes nothing")
    }

    private static func kinds(_ suite: TestSuite) {
        func kind(_ name: String) -> LuskoConvertKind? { LuskoConvertKind.of(URL(fileURLWithPath: "/x/\(name)")) }
        suite.expect(kind("a.HEIC") == .picture && kind("a.mkv") == .video && kind("a.flac") == .audio, "kinds by name")
        suite.expect(kind("a.pdf") == nil && kind("a.txt") == nil, "a PDF goes to the page board; text is not taken")
        let offered = ["a.pdf", "A.PDF", "a.heic", "a.mkv", "a.flac"].map { LuskoConvertKind.takes(URL(fileURLWithPath: "/" + $0)) }
        suite.expect(offered == [true, true, true, true, true], "the Shelf and the bar offer it for these")
        let not = ["a.txt", "a", "a.app", "index.ts"].map { LuskoConvertKind.takes(URL(fileURLWithPath: "/" + $0)) }
        suite.expect(not == [false, false, false, false], "and not for these, source code included")
        suite.expect(LuskoConvertFormat.choices(for: .audio) == [.m4a, .mp3, .wav, .flac, .aiff, .opus], "sound formats")
        suite.expect(LuskoConvertFormat.choices(for: .video) == [.mp4, .webm, .animatedGIF, .m4a, .mp3, .wav, .flac, .aiff, .opus],
                     "video formats, and its sound alone")
        suite.expect(LuskoConvertFormat.choices(for: .picture, writable: ["public.jpeg"]) == [.jpeg, .webp, .pdf],
                     "only what can be written")
        suite.expect(LuskoConvertLimit.megabytes(typed: " 2,5 ") == 2.5 && LuskoConvertLimit.megabytes(typed: "0") == nil
                         && LuskoConvertLimit.megabytes(typed: "lots") == nil, "typed sizes")
        suite.expect(LuskoConvertSoundRung.ladder(seconds: 10, limit: 100_000).first?.kilobits == 64, "100 kB holds 10 s at 64")
        suite.expect(LuskoConvertSoundRung.ladder(seconds: 10, limit: 5_000).isEmpty, "5 kB holds 10 s of nothing")
    }

    private static func naming(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = folder.appendingPathComponent("Beach.png")
            try Data("source".utf8).write(to: source)
            func put(_ text: String, _ ext: String) throws -> URL? {
                let staged = folder.appendingPathComponent(".staged-\(text)")
                try Data(text.utf8).write(to: staged)
                return LuskoConvertNaming.install(staged, of: source, to: folder, word: "converted", fileExtension: ext)
            }
            suite.expect(try put("one", "jpg")?.lastPathComponent == "Beach.jpg", "the plain name while it is free")
            suite.expect(try put("two", "png")?.lastPathComponent == "Beach converted.png", "never the source's")
            suite.expect(try put("three", "png")?.lastPathComponent == "Beach converted 2.png", "and on")
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Beach.gif"),
                                                       withDestinationURL: folder.appendingPathComponent("nowhere"))
            suite.expect(try put("four", "gif")?.lastPathComponent == "Beach converted.gif", "a broken link keeps its name")
            suite.expect(try Data(contentsOf: source) == Data("source".utf8), "the source is as it was")
        }
    }

    // MARK: Pictures

    private static func pictures(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try picture(in: folder, "Quarters.png", LuskoEditFileTests.quarters(120, 80))
            let before = hash(source)
            let types: [(LuskoConvertFormat, String)] = [(.jpeg, "public.jpeg"), (.png, "public.png"), (.heic, "public.heic"),
                                                        (.tiff, "public.tiff"), (.gif, "com.compuserve.gif"), (.avif, "public.avif")]
            for (format, type) in types where LuskoConvertFormat.choices(for: .picture).contains(format) {
                guard let output = expectSuccess(suite, engine(), source, format) else { continue }
                let read = CGImageSourceCreateWithURL(output.url as CFURL, nil)
                suite.expect(read.flatMap(CGImageSourceGetType) as String? == type, "\(format) is a \(type)")
                let image = read.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                suite.expect(image?.width == 120 && image?.height == 80, "\(format) keeps its size")
                suite.expect(output.url.pathExtension == format.fileExtension && output.bytes == LuskoConvertEngine.size(of: output.url),
                             "\(format) is named and measured")
            }
            if let pdf = expectSuccess(suite, engine(), source, .pdf) {
                suite.expect(PDFDocument(url: pdf.url)?.pageCount == 1, "one page")
            }
            suite.expect(hash(source) == before, "the source is byte for byte what it was")
        }
    }

    private static func pictureLimit(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try picture(in: folder, "Noise.png", noise(1200, 900))
            let before = hash(source)
            suite.expect(LuskoConvertEngine.size(of: source) > 2_000_000, "the fixture is large")
            for format in [LuskoConvertFormat.jpeg, .png, .pdf] {
                guard let output = expectSuccess(suite, engine(), source, format, limit: 200_000) else { continue }
                suite.expect(output.bytes <= 200_000, "\(format) is under 200 kB: \(output.bytes)")
                suite.expect(!output.notes.isEmpty, "\(format) says what it gave up")
                if format == .pdf { suite.expect(PDFDocument(url: output.url)?.pageCount == 1, "the PDF opens") }
                else { suite.expect(CGImageSourceCreateWithURL(output.url as CFURL, nil).map(CGImageSourceGetCount) == 1, "it opens") }
            }
            let names = contents(folder)
            expectFailure(suite, engine(), source, .jpeg, limit: 100, .cannotFit)
            suite.expect(contents(folder) == names, "nothing was saved or changed")
            suite.expect(hash(source) == before, "the source is untouched")

            let other = folder.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
            let there = engine().convert(LuskoConvertJob(source: source, format: .jpeg, folder: other))
            suite.expect((try? there.get())?.url.deletingLastPathComponent().lastPathComponent == "out", "into the chosen folder")
            let gone = engine().convert(LuskoConvertJob(source: source, format: .jpeg, folder: folder.appendingPathComponent("no")))
            suite.expect(gone == .failure(.folder), "a folder that is not there is said")
            expectFailure(suite, engine(), folder.appendingPathComponent("Gone.png"), .jpeg, .missing)
            let text = folder.appendingPathComponent("Broken.png")
            try Data("not a picture".utf8).write(to: text)
            expectFailure(suite, engine(), text, .jpeg, .unreadable)
            expectFailure(suite, engine(), source, .mp3, .unsupported)
        }
    }

    private static func onePDF(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let sources = try (1...3).map { try picture(in: folder, "Page\($0).png", noise(800, 600)) }
            let before = sources.map(hash)
            for limit in [Int?.none, 300_000] {
                switch engine().combinePDF(sources, limit: limit, folder: nil) {
                case .success(let output):
                    suite.expect(PDFDocument(url: output.url)?.pageCount == 3, "three pages")
                    suite.expect(output.url.lastPathComponent.hasPrefix("Page1"), "named after the first")
                    if let limit { suite.expect(output.bytes <= limit, "under the limit: \(output.bytes)") }
                case .failure(let failure): suite.expect(false, "one PDF: \(failure)")
                }
            }
            // A TIFF of two pages gives one page here, and that is said.
            let tiff = folder.appendingPathComponent("Scan.tiff")
            let two = CGImageDestinationCreateWithURL(tiff as CFURL, "public.tiff" as CFString, 2, nil)!
            for _ in 0..<2 { CGImageDestinationAddImage(two, noise(80, 60), nil) }
            suite.expect(CGImageDestinationFinalize(two), "the two-page TIFF")
            let mixed = try? engine().combinePDF([sources[0], tiff], limit: nil, folder: nil).get()
            suite.expect(mixed?.notes == [.firstFrameOnly], "says only the first frame: \(String(describing: mixed?.notes))")
            suite.expect(sources.map(hash) == before, "the sources are untouched")
        }
    }

    // MARK: Video and sound

    private static func video(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try movie(in: folder, holding: 6)
            let before = hash(source)
            suite.expect(LuskoConvertEngine.size(of: source) > 400_000, "the fixture is large: \(LuskoConvertEngine.size(of: source))")
            for limit in [Int?.none, 400_000] {
                // macOS alone: no ffmpeg to fall back on.
                guard let output = expectSuccess(suite, LuskoConvertEngine(ffmpeg: nil), source, .mp4, limit: limit) else { continue }
                let (seconds, pictures, sounds) = tracks(output.url)
                suite.expect(abs(seconds - 3) < 0.3 && pictures == 1 && sounds == 1,
                             "the MP4 opens: \(seconds) s, \(pictures) video, \(sounds) audio")
                if let limit { suite.expect(output.bytes <= limit, "under 400 kB: \(output.bytes)") }
            }
            if let gif = expectSuccess(suite, engine(), source, .animatedGIF, limit: 2_000_000) {
                let read = CGImageSourceCreateWithURL(gif.url as CFURL, nil)
                suite.expect((read.map(CGImageSourceGetCount) ?? 0) > 5 && gif.bytes <= 2_000_000, "a moving GIF under 2 MB")
            }
            // Blocks that change every frame hold more than 500 kB at the Mac encoder's coarsest: ffmpeg gets it there.
            if testFFmpeg() != nil {
                let busy = try movie(in: folder, name: "Busy.mp4", holding: 1)
                if let output = expectSuccess(suite, engine(), busy, .mp4, limit: 500_000) {
                    suite.expect(output.bytes <= 500_000 && tracks(output.url).1 == 1, "busy video under 500 kB: \(output.bytes)")
                }
            }
            let names = contents(folder)
            expectFailure(suite, engine(), source, .mp4, limit: 20_000, .cannotFit)
            suite.expect(contents(folder) == names, "nothing was saved")
            suite.expect(hash(source) == before, "the source is untouched")
        }
    }

    /// The bug this guards: a still screen came out at a fraction of its limit, scaled down and blurred, because the
    /// size was chosen before the first pass and never raised.
    private static func stillScreen(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try screen(in: folder, width: 1920, height: 1080, seconds: 6)
            let limit = 700_000
            suite.expect(LuskoConvertEngine.size(of: source) > 10 * limit, "the fixture is large: \(LuskoConvertEngine.size(of: source))")
            guard let first = MediaSupport.videoSizePlan(targetBytes: Int64(limit), duration: 6,
                                                         sourceSize: CGSize(width: 1920, height: 1080), frameRate: 30,
                                                         hasAudio: false) else { return suite.expect(false, "a first guess") }
            suite.expect(first.size.height < 1080, "the first guess is a smaller picture: \(first.size)")
            // The Mac's H.264 encoder does not repeat itself while it is shared or the Mac is busy: the same frames at the
            // same bitrate came out 620 kB idle and 0.9 to 1.2 MB with other encodes running, and the search then rightly
            // settles on a smaller picture. So how sharp the copy is gets three tries; the limit holds on every one.
            // Code that never raises the size fails all three.
            var made = CGSize.zero, bytes = 0, sharp = false
            for _ in 1...3 where !sharp {
                guard let output = expectSuccess(suite, LuskoConvertEngine(ffmpeg: nil), source, .mp4, limit: limit),
                      let picture = LuskoConvertMedia.picture(of: output.url) else { return suite.expect(false, "converted") }
                (made, bytes) = (picture.size, output.bytes)
                suite.expect(bytes <= limit, "under the limit: \(bytes)")
                sharp = made.height > first.size.height
                    && (bytes >= limit * 8 / 10 || made == CGSize(width: 1920, height: 1080))
            }
            suite.expect(sharp, "sharper than the first guess, and close under the limit or all the picture there is: \(bytes), \(made)")
            suite.expect(contents(folder).filter { $0.contains("pass") }.isEmpty, "no pass is left behind")
        }
    }

    private static func resolutionAndCrop(_ suite: TestSuite) {
        inFolder(suite) { folder in
            // Red in the middle square, green either side of it.
            let source = try screen(in: folder, width: 1280, height: 720, seconds: 1)
            func made(_ resolution: MediaResolution?, _ crop: MediaCrop, limit: Int?, of source: URL,
                      format: LuskoConvertFormat = .mp4, engine: LuskoConvertEngine = LuskoConvertEngine(ffmpeg: nil))
                -> (CGSize, LuskoConvertOutput)? {
                let job = LuskoConvertJob(source: source, format: format, limit: limit, resolution: resolution, crop: crop)
                guard case .success(let output) = engine.convert(job),
                      let picture = LuskoConvertMedia.picture(of: output.url) else {
                    suite.expect(false, "\(format) \(String(describing: resolution)) \(crop): \(engine.convert(job))")
                    return nil
                }
                return (picture.size, output)
            }
            for limit in [Int?.none, 600_000] {
                if let (size, output) = made(.p480, .original, limit: limit, of: source) {
                    suite.expect(size == CGSize(width: 854, height: 480), "480p, limit \(limit ?? 0): \(size)")
                    suite.expect(output.notes.contains(.smaller(width: 854, height: 480)), "and it says so: \(output.notes)")
                }
                if let (size, output) = made(nil, .square, limit: limit, of: source) {
                    suite.expect(size == CGSize(width: 720, height: 720), "square, limit \(limit ?? 0): \(size)")
                    let corner = color(of: output.url, x: 0.02, y: 0.5)
                    suite.expect(corner.red > 150 && corner.green < 100, "cut from the middle, not squeezed: \(corner)")
                }
            }
            // A phone's video: stored wide, shown tall.
            let turned = try screen(in: folder, width: 1280, height: 720, seconds: 1, turned: true)
            suite.expect(LuskoConvertMedia.picture(of: turned)?.size == CGSize(width: 720, height: 1280), "the fixture is tall")
            if let (size, _) = made(.p480, .original, limit: nil, of: turned) {
                suite.expect(size == CGSize(width: 480, height: 854), "stays tall: \(size)")
            }
            if let (size, _) = made(nil, .wide, limit: nil, of: turned) {
                suite.expect(size == CGSize(width: 720, height: 404) || size == CGSize(width: 720, height: 406),
                             "16:9 cut from a tall picture: \(size)")
            }
            if testFFmpeg() != nil {
                let job = LuskoConvertJob(source: source, format: .animatedGIF, resolution: .p480, crop: .square)
                guard case .success(let output) = engine().convert(job) else { return suite.expect(false, "a GIF") }
                let read = CGImageSourceCreateWithURL(output.url as CFURL, nil)
                let image = read.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                suite.expect(image?.width == 480 && image?.height == 480, "a square GIF: \(image?.width ?? 0)")
            }
        }
    }

    private static func expectations(_ suite: TestSuite) {
        let picture = LuskoConvertMedia.Picture(size: CGSize(width: 3840, height: 1976), seconds: 120, frameRate: 60,
                                                hasSound: true, bytes: 125_000_000)
        func said(_ limit: Int?, _ resolution: MediaResolution? = nil, _ crop: MediaCrop = .original,
                  format: LuskoConvertFormat = .mp4) -> LuskoConvertExpectation? {
            .video(picture, format: format, limit: limit, resolution: resolution, crop: crop)
        }
        suite.expect(said(nil) == .exact(width: 3840, height: 1976, limit: nil), "as it is")
        suite.expect(said(25_000_000, .p1080) == .exact(width: 2098, height: 1080, limit: 25_000_000), "the picked size")
        if case .atLeast(let width, let height, 25_000_000) = said(25_000_000) {
            suite.expect(width > 1200 && width < 3840 && height > 600, "a sharp first size for 25 MB: \(width) × \(height)")
        } else {
            suite.expect(false, "Lusko's choice is said as a least: \(String(describing: said(25_000_000)))")
        }
        suite.expect(said(1_000_000) == .cannotFit, "two minutes do not fit 1 MB")
        suite.expect(said(nil, nil, .square) == .exact(width: 1976, height: 1976, limit: nil), "cropped")
        suite.expect(said(25_000_000, format: .m4a) == nil, "sound has no picture")
        suite.expect(LuskoConvertStrings.english.expectation(picture, said(nil, .p720))
                         .hasPrefix("3840 × 1976 · 125 MB → 1400 × 720"), "the line under the file")
    }

    /// One pixel of the first frame, at a share of its width and height.
    private static func color(of url: URL, x: Double, y: Double) -> (red: Int, green: Int, blue: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return (0, 0, 0) }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: LuskoEditFileTests.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.draw(image, in: CGRect(x: -Double(image.width) * x, y: -Double(image.height) * y,
                                            width: Double(image.width), height: Double(image.height)))
        }
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// A screen that mostly sits still, written large: rows of small marks on red with green sides, and a pointer that
    /// moves. ProRes, so the file is far bigger than what it shows needs.
    private static func screen(in folder: URL, width: Int, height: Int, seconds: Int, turned: Bool = false) throws -> URL {
        let url = folder.appendingPathComponent("Screen-\(width)-\(seconds)\(turned ? "-tall" : "").mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        if turned { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let side = (width - min(width, height)) / 2
        var page = [UInt32](repeating: 0, count: width * height)
        var seed: UInt32 = 3
        for row in 0..<height {
            for column in 0..<width {
                if column % 3 == 0 { seed = seed &* 1_664_525 &+ 1_013_904_223 }
                let ink = row % 14 < 9 && (seed >> 24) % 3 == 0
                // BGRA, little end first: 0xAARRGGBB.
                page[row * width + column] = column < side || column >= width - side ? 0xff00_c800
                    : ink ? 0xffff_b4b4 : 0xffd2_1414
            }
        }
        for frame in 0..<(seconds * 30) {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw LuskoConvertFailure.failed("pixel buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer) / 4
            page.withUnsafeBufferPointer { page in
                for row in 0..<height { (base + row * stride).update(from: page.baseAddress! + row * width, count: width) }
            }
            for row in height / 2..<height / 2 + 24 {
                for column in 0..<16 { base[row * stride + side + 20 + frame * 3 % (width / 3) + column] = 0xffff_ffff }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        let written = DispatchSemaphore(value: 0)
        writer.finishWriting { written.signal() }
        written.wait()
        return url
    }

    /// The sound of a recording often runs past its last picture. There is nothing to draw there.
    private static func longerSound(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try movie(in: folder, soundSeconds: 5)
            suite.expect(abs(tracks(source).0 - 5) < 0.3, "the sound is the longer of the two: \(tracks(source).0) s")
            for limit in [Int?.none, 2_000_000] {
                guard let gif = expectSuccess(suite, engine(), source, .animatedGIF, limit: limit) else { continue }
                let read = CGImageSourceCreateWithURL(gif.url as CFURL, nil)
                suite.expect((read.map(CGImageSourceGetCount) ?? 0) > 5, "a moving GIF, limit \(limit ?? 0)")
            }
        }
    }

    private static func soundFromVideo(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try movie(in: folder)
            let before = hash(source)
            for format in [LuskoConvertFormat.m4a, .wav] {
                guard let output = expectSuccess(suite, engine(), source, format) else { continue }
                suite.expect(abs(length(output.url) - 3) < 0.2, "\(format) holds the three seconds: \(length(output.url))")
            }
            let silent = try movie(in: folder, name: "Silent.mp4", withSound: false)
            expectFailure(suite, engine(), silent, .m4a, .noSound)
            suite.expect(hash(source) == before, "the source is untouched")
        }
    }

    private static func sound(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try tone(in: folder, "Tone.wav", seconds: 10)
            let before = hash(source)
            for format in [LuskoConvertFormat.m4a, .flac, .aiff, .wav] {
                guard let output = expectSuccess(suite, engine(), source, format) else { continue }
                suite.expect(abs(length(output.url) - 10) < 0.2, "\(format) opens with ten seconds: \(length(output.url))")
                suite.expect(output.url.pathExtension == format.fileExtension, "\(format) is named")
            }
            if let small = expectSuccess(suite, engine(), source, .m4a, limit: 100_000) {
                suite.expect(small.bytes <= 100_000 && abs(length(small.url) - 10) < 0.3, "M4A under 100 kB: \(small.bytes)")
                suite.expect(small.notes.contains { if case .bitRate = $0 { return true } else { return false } }, "says the rate")
            }
            let names = contents(folder)
            expectFailure(suite, engine(), source, .m4a, limit: 5_000, .cannotFit)
            expectFailure(suite, engine(), source, .wav, limit: 100_000, .cannotFit)
            suite.expect(contents(folder) == names, "nothing was saved")
            suite.expect(hash(source) == before, "the source is untouched")
        }
    }

    private static func samples(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let wav = try tone(in: folder, "Tone.wav", seconds: 2)
            let film = try movie(in: folder)
            for (url, times, what) in [(wav, 1, "a sound file"), (wav, 2, "two tracks"), (film, 1, "a video")] {
                let asset = AVURLAsset(url: url)
                let track = try LuskoConvertMedia.wait { try await asset.loadTracks(withMediaType: .audio) }[0]
                let pcm = try LuskoConvertPCM(asset: asset, tracks: Array(repeating: track, count: times), sampleRate: 48_000,
                                              channels: 2, start: 0.5, duration: 1, isCancelled: { false })
                var frames = 0
                var peaks: [Float] = [0, 0]
                while let buffer = try pcm.next() {
                    let data = buffer.floatChannelData![0]
                    for frame in 0..<Int(buffer.frameLength) {
                        for channel in 0..<2 { peaks[channel] = max(peaks[channel], abs(data[frame * 2 + channel])) }
                    }
                    frames += Int(buffer.frameLength)
                }
                suite.expect(frames == 48_000, "\(what): one second at 48 kHz, got \(frames)")
                if url == wav {
                    let wanted: Float = times == 2 ? 0.6 : 0.3
                    suite.expect(peaks.allSatisfy { abs($0 - wanted) < 0.02 }, "\(what): both channels at \(wanted): \(peaks)")
                } else {
                    suite.expect(peaks.allSatisfy { $0 > 0.05 }, "\(what): both channels are heard: \(peaks)")
                }
            }
        }
    }

    /// Voice memos and old recordings: 8 and 16 kHz, one channel. The usual bit rate is more than AAC takes for those.
    private static func lowRateSound(_ suite: TestSuite) {
        inFolder(suite) { folder in
            for (rate, channels) in [(8_000.0, 1), (16_000.0, 1), (22_050.0, 2)] {
                let source = folder.appendingPathComponent("Voice-\(Int(rate)).wav")
                try voice(source, rate: rate, channels: channels)
                guard let output = expectSuccess(suite, LuskoConvertEngine(ffmpeg: nil), source, .m4a) else { continue }
                suite.expect(abs(length(output.url) - 3) < 0.3, "\(Int(rate)) Hz holds the three seconds: \(length(output.url))")
                suite.expect(output.notes.isEmpty, "no limit was asked for, so nothing to report: \(output.notes)")
            }
        }
    }

    /// A phone writes where a video was taken into the file; the sound taken out of it must not say.
    private static func soundWithoutPlace(_ suite: TestSuite) {
        guard let ffmpeg = testFFmpeg() else { return suite.skip("no ffmpeg: tags of sound copies not checked") }
        inFolder(suite) { folder in
            let movieFile = try movie(in: folder)
            for (name, flags) in [("Placed.mov", ["-movflags", "use_metadata_tags"]), ("Placed.mkv", [])] {
                let placed = folder.appendingPathComponent(name)
                try ffmpeg.run(LuskoConvertFFmpeg.input(movieFile) + ["-c", "copy"] + flags
                                   + ["-metadata", "location=+48.8584+002.2945/",
                                      "-metadata", "com.apple.quicktime.location.ISO6709=+48.8584+002.2945/", placed.path],
                               seconds: 0, progress: { _ in }, isCancelled: { false })
                suite.expect(tags(of: placed, ffmpeg).contains("48.8584"), "\(name) says where")
                for format in [LuskoConvertFormat.mp3, .opus, .flac, .m4a, .wav, .aiff] {
                    guard let output = expectSuccess(suite, LuskoConvertEngine(ffmpeg: ffmpeg), placed, format) else { continue }
                    suite.expect(!tags(of: output.url, ffmpeg).contains("48.8584"), "\(format) from \(name) does not")
                }
            }
            // A song's own tags stay with it.
            let song = folder.appendingPathComponent("Song.mp3")
            try ffmpeg.run(LuskoConvertFFmpeg.input(try tone(in: folder, "Tone.wav", seconds: 1))
                               + ["-metadata", "artist=Somebody", song.path], seconds: 0, progress: { _ in }, isCancelled: { false })
            if let output = expectSuccess(suite, LuskoConvertEngine(ffmpeg: ffmpeg), song, .opus) {
                suite.expect(tags(of: output.url, ffmpeg).contains("Somebody"), "a sound file keeps its artist")
            }
        }
    }

    /// Every tag of a file, as ffprobe prints them.
    private static func tags(of url: URL, _ ffmpeg: LuskoConvertFFmpeg) -> String {
        let probe = Process(), pipe = Pipe()
        probe.executableURL = URL(fileURLWithPath: ffmpeg.ffprobe)
        probe.arguments = ["-v", "error", "-show_entries", "format_tags:stream_tags", url.path]
        probe.standardOutput = pipe
        guard (try? probe.run()) != nil else { return "" }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        probe.waitUntilExit()
        return text
    }

    private static func voice(_ url: URL, rate: Double, channels: Int) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(rate * 3))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<channels {
            for frame in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / rate)) * 0.3
            }
        }
        try file.write(from: buffer)
    }

    private static func withoutFFmpeg(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let none = LuskoConvertEngine(ffmpeg: nil)
            let wav = try tone(in: folder, "Tone.wav", seconds: 1)
            let png = try picture(in: folder, "A.png", LuskoEditFileTests.quarters())
            let mkv = folder.appendingPathComponent("A.mkv")
            try Data("x".utf8).write(to: mkv)
            do {
                expectFailure(suite, none, wav, .mp3, .needsFFmpeg)
                expectFailure(suite, none, png, .webp, .needsFFmpeg)
                expectFailure(suite, none, mkv, .mp4, .needsFFmpeg)
                expectFailure(suite, none, mkv, .m4a, .needsFFmpeg)
            }
            suite.expect(LuskoConvertFFmpeg.locate(bundlePath: "/x.app", isExecutable: { _ in false }) == nil, "no helpers")
            suite.expect(LuskoConvertFFmpeg.locate(bundlePath: "/x.app", isExecutable: { _ in true })?.ffmpeg
                             == "/x.app/Contents/Helpers/ffmpeg", "the app's own")
        }
    }

    private static func withFFmpeg(_ suite: TestSuite) {
        guard let ffmpeg = testFFmpeg() else {
            return suite.skip("no ffmpeg in Vendor/ytdlp/build or /opt/homebrew/bin: MP3, Opus, WebM, WebP and MKV not converted")
        }
        let engine = LuskoConvertEngine(ffmpeg: ffmpeg)
        inFolder(suite) { folder in
            let wav = try tone(in: folder, "Tone.wav", seconds: 10)
            let movieFile = try movie(in: folder)
            let png = try picture(in: folder, "Noise.png", noise(800, 600))
            let before = [wav, movieFile, png].map(hash)
            do {
                for (source, format, codec) in [(wav, LuskoConvertFormat.mp3, "mp3"), (wav, .opus, "opus"), (movieFile, .mp3, "mp3")] {
                    guard let output = expectSuccess(suite, engine, source, format) else { continue }
                    let probe = ffmpeg.probe(output.url)
                    suite.expect(probe?.hasSound == true && abs((probe?.seconds ?? 0) - (source == wav ? 10 : 3)) < 0.3,
                                 "\(codec) opens at full length")
                }
                if let small = expectSuccess(suite, engine, wav, .mp3, limit: 100_000) {
                    suite.expect(small.bytes <= 100_000 && ffmpeg.probe(small.url)?.hasSound == true, "MP3 under 100 kB: \(small.bytes)")
                }
                for limit in [Int?.none, 500_000] {
                    guard let webm = expectSuccess(suite, engine, movieFile, .webm, limit: limit) else { continue }
                    let probe = ffmpeg.probe(webm.url)
                    suite.expect(probe?.hasPicture == true && probe?.hasSound == true && abs((probe?.seconds ?? 0) - 3) < 0.3,
                                 "the WebM opens")
                    if let limit { suite.expect(webm.bytes <= limit, "under 500 kB: \(webm.bytes)") }
                }
                if encodesWebP(ffmpeg) {
                    for limit in [Int?.none, 60_000] {
                        guard let webp = expectSuccess(suite, engine, png, .webp, limit: limit) else { continue }
                        let read = CGImageSourceCreateWithURL(webp.url as CFURL, nil)
                        suite.expect(read.flatMap(CGImageSourceGetType) as String? == "org.webmproject.webp", "it is WebP")
                        if let limit { suite.expect(webp.bytes <= limit, "under 60 kB: \(webp.bytes)") }
                    }
                } else {
                    suite.skip("\(ffmpeg.ffmpeg) has no libwebp encoder: WebP not converted")
                }
            }
            // An MKV, which macOS does not read, made from the movie.
            let mkv = folder.appendingPathComponent("Clip.mkv")
            try ffmpeg.run(LuskoConvertFFmpeg.input(movieFile) + ["-c", "copy", mkv.path], seconds: 0,
                           progress: { _ in }, isCancelled: { false })
            let mkvBefore = hash(mkv)
            do {
                for limit in [Int?.none, 500_000] {
                    guard let mp4 = expectSuccess(suite, engine, mkv, .mp4, limit: limit) else { continue }
                    let (seconds, pictures, sounds) = tracks(mp4.url)
                    suite.expect(abs(seconds - 3) < 0.3 && pictures == 1 && sounds == 1, "MKV to MP4: \(seconds) s")
                    if let limit { suite.expect(mp4.bytes <= limit, "under 500 kB: \(mp4.bytes)") }
                }
                if let sound = expectSuccess(suite, engine, mkv, .m4a) { suite.expect(abs(length(sound.url) - 3) < 0.3, "its sound") }
                if let gif = expectSuccess(suite, engine, mkv, .animatedGIF) {
                    let read = CGImageSourceCreateWithURL(gif.url as CFURL, nil)
                    suite.expect((read.map(CGImageSourceGetCount) ?? 0) > 5, "a moving GIF")
                }
                expectFailure(suite, engine, mkv, .mp4, limit: 20_000, .cannotFit)
            }
            suite.expect([wav, movieFile, png].map(hash) == before && hash(mkv) == mkvBefore, "the sources are untouched")
        }
    }

    private static func cancelling(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let source = try movie(in: folder)
            let wav = try tone(in: folder, "Tone.wav", seconds: 10)
            let names = contents(folder)
            do {
                let before = engine().convert(LuskoConvertJob(source: wav, format: .m4a), isCancelled: { true })
                suite.expect(before == .failure(.cancelled), "cancelled before it starts")
                for (file, format) in [(wav, LuskoConvertFormat.flac), (source, .mp4)] {
                    let flag = LuskoConvertFlag()
                    let result = engine().convert(LuskoConvertJob(source: file, format: format, limit: nil),
                                                  progress: { _ in flag.set() }, isCancelled: { flag.isSet })
                    suite.expect(result == .failure(.cancelled), "\(format) cancelled midway: \(result)")
                }
                if let ffmpeg = testFFmpeg() {
                    let flag = LuskoConvertFlag()
                    let result = LuskoConvertEngine(ffmpeg: ffmpeg).convert(LuskoConvertJob(source: source, format: .webm),
                                                                            progress: { _ in flag.set() }, isCancelled: { flag.isSet })
                    suite.expect(result == .failure(.cancelled), "ffmpeg cancelled midway: \(result)")
                }
            }
            suite.expect(contents(folder) == names, "nothing is left behind")

            // An encoder that says nothing is given up on.
            let silent = folder.appendingPathComponent("silent-ffmpeg")
            try "#!/bin/sh\nexec sleep 30\n".write(to: silent, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: silent.path)
            let started = Date()
            var ran: Error?
            do {
                try LuskoConvertFFmpeg(ffmpeg: silent.path, ffprobe: silent.path)
                    .run([], seconds: 1, progress: { _ in }, isCancelled: { false }, stallSeconds: 1)
            } catch { ran = error }
            suite.expect(ran as? LuskoConvertFFmpeg.RunError == .failed("ffmpeg stopped responding"), "given up: \(String(describing: ran))")
            suite.expect(Date().timeIntervalSince(started) < 10, "and soon")
        }
    }

    private static func cancellingProbe(_ suite: TestSuite) {
        inFolder(suite) { folder in
            let silent = folder.appendingPathComponent("silent-ffprobe")
            try "#!/bin/sh\nexec sleep 30\n".write(to: silent, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: silent.path)
            let engine = LuskoConvertEngine(ffmpeg: LuskoConvertFFmpeg(ffmpeg: silent.path, ffprobe: silent.path))
            for (name, format) in [("Clip.mkv", LuskoConvertFormat.mp4), ("Song.ogg", .m4a)] {
                let source = folder.appendingPathComponent(name)
                try Data("x".utf8).write(to: source)
                let flag = LuskoConvertFlag()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { flag.set() }
                let started = Date()
                let result = engine.convert(LuskoConvertJob(source: source, format: format), isCancelled: { flag.isSet })
                suite.expect(result == .failure(.cancelled), "\(name) cancelled while being read: \(result)")
                suite.expect(Date().timeIntervalSince(started) < 5, "\(name): without waiting for ffprobe")
            }
        }
    }

    private static func longNames(_ suite: TestSuite) {
        inFolder(suite) { folder in
            // The plain name is the source's own, then one byte too long for a longer extension.
            for (stem, format) in [(String(repeating: "a", count: 251), LuskoConvertFormat.wav),
                                   (String(repeating: "é", count: 125) + "b", .flac)] {
                let source = try tone(in: folder, stem + ".wav", seconds: 1)
                guard let output = expectSuccess(suite, engine(), source, format) else { continue }
                let name = output.url.lastPathComponent
                suite.expect(name.utf8.count <= 255 && name.hasSuffix("." + format.fileExtension),
                             "a name that fits: \(name.utf8.count) bytes")
                try FileManager.default.removeItem(at: source)
            }
        }
        let cut = LuskoEditFilePlan.copyName(of: String(repeating: "a", count: 251) + ".png", word: "converted",
                                             fileExtension: "png", number: 12)
        suite.expect(cut.utf8.count == 255 && cut.hasSuffix(" converted 12.png"), "the word and number stay: \(cut.suffix(20))")
    }

    private static func deepSound(_ suite: TestSuite) {
        guard let ffmpeg = testFFmpeg() else { return suite.skip("no ffmpeg: 24-bit sound not converted") }
        let engine = LuskoConvertEngine(ffmpeg: ffmpeg)
        inFolder(suite) { folder in
            for (codec, bits) in [("pcm_s24le", 24), ("pcm_s16le", 16)] {
                // MKV, which macOS does not read, so ffmpeg writes the copy.
                let source = folder.appendingPathComponent("\(codec).mkv")
                try ffmpeg.run(["-f", "lavfi", "-i", "sine=duration=1", "-c:a", codec, source.path], seconds: 0,
                               progress: { _ in }, isCancelled: { false })
                suite.expect(ffmpeg.probe(source)?.bits == bits, "\(codec) read as \(bits) bits")
                for format in [LuskoConvertFormat.wav, .aiff, .flac] {
                    guard let output = expectSuccess(suite, engine, source, format) else { continue }
                    let written = ffmpeg.probe(output.url)?.bits
                    suite.expect(written == bits, "\(codec) to \(format): \(bits) bits, got \(String(describing: written))")
                }
            }
        }
    }

    private static func leftOut(_ suite: TestSuite) {
        guard let ffmpeg = testFFmpeg() else { return suite.skip("no ffmpeg: extra sound tracks not tried") }
        let engine = LuskoConvertEngine(ffmpeg: ffmpeg)
        inFolder(suite) { folder in
            let movieFile = try movie(in: folder)
            let tone = ["-f", "lavfi", "-i", "sine=duration=3"]
            func clip(_ name: String, _ arguments: [String]) throws -> URL {
                let url = folder.appendingPathComponent(name)
                try ffmpeg.run(LuskoConvertFFmpeg.input(movieFile) + arguments + [url.path], seconds: 0,
                               progress: { _ in }, isCancelled: { false })
                return url
            }
            let two = ["-map", "0:v:0", "-map", "1:a", "-map", "2:a", "-c:v", "copy", "-c:a", "aac", "-shortest"]
            let twoMKV = try clip("Two.mkv", tone + tone + two), twoMP4 = try clip("Two.mp4", tone + tone + two)
            let sixMKV = try clip("Six.mkv", tone + ["-map", "0:v:0", "-map", "1:a", "-c:v", "copy", "-c:a", "aac",
                                                     "-ac", "6", "-shortest"])
            let wanted: [(URL, LuskoConvertFormat, Int?, [LuskoConvertNote])] = [
                (twoMKV, .mp4, nil, [.firstSoundOnly]), (twoMKV, .m4a, nil, [.firstSoundOnly]),
                (twoMP4, .mp4, nil, [.firstSoundOnly]), (twoMP4, .m4a, nil, []), (twoMP4, .mp4, 2_000_000, []),
                (sixMKV, .mp4, nil, [.stereo]), (sixMKV, .m4a, nil, [.stereo]), (movieFile, .mp4, nil, []),
            ]
            for (source, format, limit, notes) in wanted {
                guard let output = expectSuccess(suite, engine, source, format, limit: limit) else { continue }
                suite.expect(output.notes == notes,
                             "\(source.lastPathComponent) to \(format), limit \(limit ?? 0): \(output.notes), wanted \(notes)")
            }
        }
    }

    private static func waitingPages(_ suite: TestSuite) {
        var board = LuskoConvertPDFBoard()
        var waiting = LuskoConvertPDFWaiting()
        let page = CGSize(width: 612, height: 792)
        waiting.hold(URL(fileURLWithPath: "/x/One.pdf"), sizes: [page, page])
        waiting.hold(URL(fileURLWithPath: "/x/Two.pdf"), sizes: [page])
        waiting.drain(into: &board)
        suite.expect(board.cards.count == 3 && waiting.isEmpty, "held files reach the board once: \(board.cards.count)")
        waiting.drain(into: &board)
        suite.expect(board.cards.count == 3, "and not again")
    }

    /// The running PDF desk itself: a second PDF is read while the first one's pages are being saved.
    private static func droppedDuringSave(_ suite: TestSuite) {
        inFolder(suite) { folder in
            func pdf(_ name: String, pages: Int) throws -> URL {
                let url = folder.appendingPathComponent(name)
                guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else { throw CocoaError(.fileWriteUnknown) }
                for _ in 0..<pages { context.beginPDFPage(nil); context.endPDFPage() }
                context.closePDF()
                return url
            }
            let one = try pdf("One.pdf", pages: 2), two = try pdf("Two.pdf", pages: 1)
            MainActor.assumeIsolated {
                let desk = LuskoConvertPDFDesk.shared
                desk.clear()
                defer { desk.clear() }
                func wait(_ done: () -> Bool) {
                    let end = Date().addingTimeInterval(20)
                    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                }
                desk.add([one]) { suite.expect(false, $0) }
                wait { desk.opening == 0 }
                suite.expect(desk.board.cards.count == 2, "the first PDF is on the board: \(desk.board.cards.count)")

                desk.add([two]) { suite.expect(false, $0) }
                // Without running the main loop: the read finishes and its answer queues there, ahead of the save's.
                Thread.sleep(forTimeInterval: 0.5)
                var readDuringSave = false
                let watch = desk.objectWillChange.sink { if desk.opening == 1 { readDuringSave = desk.isSaving } }
                defer { watch.cancel() }
                var options = LuskoConvertOptions()
                options.place = .folder   // Beside a temporary file would mean Downloads.
                options.folder = folder.path
                desk.save(options)
                wait { !desk.isSaving && desk.opening == 0 }

                suite.expect(readDuringSave, "the second PDF was read while the save ran")
                if case .saved(let urls, _) = desk.phase {
                    suite.expect(urls.first.flatMap { PDFDocument(url: $0) }?.pageCount == 2, "the save holds the first PDF only")
                } else {
                    suite.expect(false, "saved: \(desk.phase)")
                }
                suite.expect(desk.board.cards.map(\.source.lastPathComponent) == ["One.pdf", "One.pdf", "Two.pdf"],
                             "the dropped PDF is added afterwards: \(desk.board.cards.map(\.source.lastPathComponent))")
            }
        }
    }

    private static func german(_ suite: TestSuite) {
        let english = LuskoConvertStrings.english, german = LuskoConvertStrings(language: .de)
        suite.expect(german.title != english.title && german.summary != english.summary && german.convert != english.convert,
                     "German")
        for failure: LuskoConvertFailure in [.unsupported, .missing, .unreadable, .tooLarge, .needsFFmpeg, .cannotFit, .noSound,
                                             .noPicture, .gifTooLong(seconds: 50), .folder, .cancelled] {
            suite.expect(german.failure(failure) != english.failure(failure), "German for \(failure)")
        }
        let file = URL(fileURLWithPath: "/Users/me/Papers/Scan.pdf")
        for error: LuskoConvertPDFError in [.unreadable(file), .locked(file), .noPages, .badPage(file, 1), .cancelled, .failed] {
            suite.expect(german.pdfFailure(error) != english.pdfFailure(error), "German for \(error)")
        }
        for note: LuskoConvertNote in [.stereo, .firstSoundOnly] {
            suite.expect(german.note(note) != english.note(note), "German for \(note)")
        }
        suite.expect(english.savePages(1, as: .pdf) == "Save 1 page as PDF" && english.savePages(3, as: .jpeg) == "Save 3 pages as JPEG"
                         && german.savePages(3, as: .pdf) == "3 Seiten als PDF sichern", "the button says what it saves")
        suite.expect(english.saved([file], format: .pdf, bytes: 1_200_000, rasterized: false).hasPrefix("Saved “Scan.pdf” in “Papers”, 1"),
                     "and the line under it where")
    }

    // MARK: Help

    private static func engine() -> LuskoConvertEngine { LuskoConvertEngine(ffmpeg: testFFmpeg()) }

    private static func testFFmpeg() -> LuskoConvertFFmpeg? {
        for folder in [FileManager.default.currentDirectoryPath + "/Vendor/ytdlp/build", "/opt/homebrew/bin"] {
            let found = LuskoConvertFFmpeg(ffmpeg: folder + "/ffmpeg", ffprobe: folder + "/ffprobe")
            if FileManager.default.isExecutableFile(atPath: found.ffmpeg),
               FileManager.default.isExecutableFile(atPath: found.ffprobe) { return found }
        }
        return nil
    }

    /// Homebrew's ffmpeg can be built without WebP; the one the app ships has it.
    private static func encodesWebP(_ ffmpeg: LuskoConvertFFmpeg) -> Bool {
        let list = Process(), pipe = Pipe()
        list.executableURL = URL(fileURLWithPath: ffmpeg.ffmpeg)
        list.arguments = ["-hide_banner", "-encoders"]
        list.standardOutput = pipe
        list.standardError = FileHandle.nullDevice
        guard (try? list.run()) != nil else { return false }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        list.waitUntilExit()
        return text.contains("libwebp")
    }

    private static func expectSuccess(_ suite: TestSuite, _ engine: LuskoConvertEngine, _ source: URL,
                                      _ format: LuskoConvertFormat, limit: Int? = nil) -> LuskoConvertOutput? {
        switch engine.convert(LuskoConvertJob(source: source, format: format, limit: limit)) {
        case .success(let output): return output
        case .failure(let failure):
            suite.expect(false, "\(source.lastPathComponent) to \(format), limit \(limit ?? 0): \(failure)")
            return nil
        }
    }

    private static func expectFailure(_ suite: TestSuite, _ engine: LuskoConvertEngine, _ source: URL,
                                      _ format: LuskoConvertFormat, limit: Int? = nil, _ wanted: LuskoConvertFailure) {
        let result = engine.convert(LuskoConvertJob(source: source, format: format, limit: limit))
        suite.expect(result == .failure(wanted), "\(source.lastPathComponent) to \(format): wanted \(wanted), got \(result)")
    }

    private static func inFolder(_ suite: TestSuite, _ body: (URL) throws -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-convert-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try body(folder)
        } catch { suite.expect(false, "fixture: \(error)") }
    }

    private static func contents(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private static func hash(_ url: URL) -> String {
        (try? Data(contentsOf: url)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? "missing"
    }

    private static func tracks(_ url: URL) -> (Double, Int, Int) {
        let asset = AVURLAsset(url: url)
        return (try? LuskoConvertMedia.wait {
            (try await asset.load(.duration).seconds, try await asset.loadTracks(withMediaType: .video).count,
             try await asset.loadTracks(withMediaType: .audio).count)
        }) ?? (0, 0, 0)
    }

    private static func length(_ url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private static func picture(in folder: URL, _ name: String, _ image: CGImage) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try LuskoEditFilePicture.data(image, as: .png, quality: 1, dpi: nil)!.write(to: url)
        return url
    }

    /// Every pixel different, so it compresses badly.
    private static func noise(_ width: Int, _ height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 1
        for index in pixels.indices where index % 4 != 3 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            pixels[index] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: LuskoEditFileTests.sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func tone(in folder: URL, _ name: String, seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(44_100 * seconds))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            for frame in 0..<Int(buffer.frameLength) {
                buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 44_100)) * 0.3
            }
        }
        try file.write(from: buffer)
        return url
    }

    /// Three seconds of 640 by 360 coloured blocks, with a tone unless `withSound` is off.
    private static func movie(in folder: URL, name: String = "Clip.mp4", withSound: Bool = true, holding: Int = 3,
                              soundSeconds: Int64 = 3) throws -> URL {
        let pictures = folder.appendingPathComponent(".pictures-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: pictures) }
        let writer = try AVAssetWriter(outputURL: pictures, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var seed: UInt32 = 7, pattern: UInt32 = 7
        for frame in 0..<90 {
            if frame % holding == 0 { pattern = seed }
            seed = pattern
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw LuskoConvertFailure.failed("pixel buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer) / 4
            // New blocks of colour every frame: far harder to compress than a camera's picture, though not hopeless.
            for top in Swift.stride(from: 0, to: 360, by: 8) {
                for left in Swift.stride(from: 0, to: 640, by: 8) {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    for row in top..<min(top + 8, 360) {
                        for column in left..<min(left + 8, 640) { base[row * stride + column] = seed | 0xff00_0000 }
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        let written = DispatchSemaphore(value: 0)
        writer.finishWriting { written.signal() }
        written.wait()

        let url = folder.appendingPathComponent(name)
        let sound = withSound ? try tone(in: folder, ".tone-\(UUID().uuidString).wav",
                                        seconds: Double(soundSeconds)) : nil
        defer { if let sound { try? FileManager.default.removeItem(at: sound) } }
        try LuskoConvertMedia.wait {
            let composition = AVMutableComposition()
            let range = CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 1))
            // The assets are held until the export is over: a track does not keep its asset.
            var assets: [AVURLAsset] = []
            defer { withExtendedLifetime(assets) {} }
            for (file, type) in [(Optional(pictures), AVMediaType.video), (sound, .audio)] {
                guard let file else { continue }
                assets.append(AVURLAsset(url: file))
                guard let from = try await assets[assets.count - 1].loadTracks(withMediaType: type).first,
                      let into = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { continue }
                let whole = CMTimeRange(start: .zero, duration: CMTime(value: soundSeconds, timescale: 1))
                try into.insertTimeRange(type == .audio ? whole : range, of: from, at: .zero)
            }
            guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                throw LuskoConvertFailure.failed("export")
            }
            export.outputURL = url
            export.outputFileType = .mp4
            await export.export()
            if export.status != .completed { throw export.error ?? LuskoConvertFailure.failed("export") }
        }
        return url
    }
}
