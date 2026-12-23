// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

/// Colour in the video editor: what an older saved edit opens as, what Improve decides, that the saved file shows what the
/// preview shows, and that the sliders look as Edit File's do on a photo.
enum RecorderColorTests {
    static func run(_ suite: TestSuite) {
        documents(suite)
        improving(suite)
        wait(suite, "colour export") { try await exported(suite) }
    }

    private static func wait(_ suite: TestSuite, _ name: String, _ work: @escaping () async throws -> Void) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await work() } catch { suite.expect(false, "\(name) failed: \(error)") }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 600) == .success, "\(name) finishes within its deadline")
    }

    // MARK: - Saved edits

    private static func documents(_ suite: TestSuite) {
        let old = RecorderEditDocument.decoded(Data(#"{"trimStart":1.5,"trimEnd":6,"backdrop":""}"#.utf8))
        suite.expect(old.trimStart == 1.5 && old.trimEnd == 6, "an edit saved before colour still opens")
        suite.expect(old.color == RecorderColorLook() && old.color.isNeutral, "and its colour is unchanged")

        var document = RecorderEditDocument(showsPointer: false, zoomEnabled: false)
        suite.expect(!document.isEdited(duration: 8), "nothing changed yet")
        let plain = document
        document.color = RecorderColorLook(brightness: 0.25, contrast: -0.5, saturation: 0.1, warmth: -0.2)
        suite.expect(document.isEdited(duration: 8), "colour alone is an edit")
        suite.expect(document.affectsPicture(plain) && !document.affectsTiming(plain), "colour redraws and keeps the timing")
        suite.expect(RecorderEditDocument.decoded(document.encoded()).color == document.color, "colour is saved and read back")
        let wild = RecorderEditDocument.decoded(Data(#"{"color":{"brightness":7,"warmth":-3}}"#.utf8))
        suite.expect(wild.color == RecorderColorLook(brightness: 1, warmth: -1), "a hand-edited value stays in range, got \(wild.color)")
    }

    // MARK: - Improve

    private static func picture(_ levels: [(Double, Double, Double)]) -> [SIMD3<Double>] {
        levels.flatMap { Array(repeating: SIMD3($0.0, $0.1, $0.2), count: 100) }
    }

    private static func greys(_ levels: [Double]) -> [SIMD3<Double>] { picture(levels.map { ($0, $0, $0) }) }

    private static func improving(_ suite: TestSuite) {
        let screen = RecorderColorLook.improving(greys([0, 0.96, 0.96, 0.96, 1]))
        suite.expect(screen.isNeutral, "black text on a white page is left alone, got \(screen)")
        let dark = RecorderColorLook.improving(greys([0, 0.08, 0.1, 0.12, 0.95]))
        suite.expect(dark.isNeutral, "a dark theme with white text is left alone, got \(dark)")
        let blank = RecorderColorLook.improving(greys([0.2, 0.2]))
        suite.expect(blank.isNeutral, "one flat colour is left alone")

        let dim = RecorderColorLook.improving(greys([0.02, 0.1, 0.2, 0.3, 0.45]))
        suite.expect(dim.brightness > 0.2 && dim.contrast >= 0, "a dim picture is brightened, got \(dim)")
        let washed = RecorderColorLook.improving(greys([0.4, 0.6, 0.7, 0.75, 0.85]))
        suite.expect(washed.brightness < 0 && washed.contrast > 0, "a washed-out picture gets darker and stronger, got \(washed)")
        let blue = RecorderColorLook.improving(picture([(0, 0, 0), (0.4, 0.47, 0.55), (0.55, 0.62, 0.72), (1, 1, 1)]))
        suite.expect(blue.warmth > 0.1, "a blue cast is warmed, got \(blue)")
        suite.expect(blue.saturation >= 0 && blue.saturation <= 0.25, "saturation only ever goes up a little, got \(blue)")
    }

    // MARK: - Files

    private static func exported(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-colour-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = RecorderTakeStore.Take(id: UUID(), folder: folder)
        try await dimMovie(seconds: 3, to: take.videoURL)
        let asset = AVURLAsset(url: take.videoURL)

        var document = RecorderEditDocument(showsPointer: false, zoomEnabled: false)
        let map = document.timeMap(duration: 3)
        let found = try await RecorderColorLook.improved(for: asset, timeMap: map)
        let again = try await RecorderColorLook.improved(for: asset, timeMap: map)
        suite.expect(found.brightness > 0 && !found.isNeutral, "Improve brightens a dim clip, got \(found)")
        suite.expect(found == again, "Improve gives the same values each time")

        let source = try await patches(asset, at: 1)
        for look in [found, RecorderColorLook(brightness: 0.3, contrast: 0.4, saturation: -0.4, warmth: 0.5)] {
            document.color = look
            let preview = try await preview(document, asset, at: 1)
            let url = folder.appendingPathComponent("\(UUID().uuidString).mp4")
            let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: url, progress: { _ in })
            suite.expect(failure == nil, "the export finishes, got \(String(describing: failure))")
            let saved = try await patches(AVURLAsset(url: url), at: 1)
            suite.expect(far(preview, saved) <= 6, "the saved frame matches the preview: \(preview) against \(saved)")
            suite.expect(far(source, saved) > 15, "and the colour is really in it: \(source) against \(saved)")
        }

        // Brightness and contrast at the same setting look as they do on a photo.
        document.color = RecorderColorLook(brightness: 0.4, contrast: 0.3)
        let video = try await preview(document, asset, at: 1)
        let generator = exact(asset)
        let frame = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        guard let photo = LuskoEditFilePicture.lit(frame, LuskoEditFileLight(brightness: 0.4, contrast: 0.3)) else {
            suite.expect(false, "the photo editor lights the frame")
            return
        }
        suite.expect(far(video, means(photo)) <= 5, "video \(video) matches photo \(means(photo))")
    }

    /// The preview's own composition over the recording.
    private static func preview(_ document: RecorderEditDocument, _ asset: AVURLAsset, at seconds: Double) async throws -> [Int] {
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let size = try await track.load(.naturalSize)
        let map = document.timeMap(duration: 3)
        guard let plan = RecorderComposer.makePlan(document: document, track: RecorderPointerTrack.decoded(nil), sourceSize: size,
                                                   frameRate: 20, duration: 3, timeMap: map) else { throw FixtureFailure.write }
        let composer = RecorderComposer(plan: plan)
        let generator = exact(asset)
        generator.videoComposition = await RecorderComposer.videoComposition(
            track: track, asset: asset, duration: CMTime(seconds: 3, preferredTimescale: 600), frameRate: 20,
            composer: composer, sourceSize: size, outputSize: composer.canvasSize, timeMap: map)
        return means(try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image)
    }

    private static func exact(_ asset: AVAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    private static func patches(_ asset: AVAsset, at seconds: Double) async throws -> [Int] {
        means(try await exact(asset).image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image)
    }

    /// Red, green and blue at the middle of each of the four upright stripes.
    private static func means(_ image: CGImage) -> [Int] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (0..<4).flatMap { stripe -> [Int] in
            let middle = image.width * (stripe * 2 + 1) / 8
            var sum = [0, 0, 0]
            for y in (image.height / 2 - 8)..<(image.height / 2 + 8) {
                for x in (middle - 8)..<(middle + 8) {
                    for channel in 0..<3 { sum[channel] += Int(bytes[(y * image.width + x) * 4 + channel]) }
                }
            }
            return sum.map { $0 / 256 }
        }
    }

    private static func far(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max() ?? 255 }

    private enum FixtureFailure: Error { case write }

    /// Four dim stripes: near black, a muted orange, a muted blue and a middle grey.
    private static func dimMovie(seconds: Double, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw FixtureFailure.write }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw FixtureFailure.write }
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        // Blue, green, red.
        let stripes: [[UInt8]] = [[8, 8, 8], [40, 70, 110], [110, 70, 40], [90, 90, 90]]
        for y in 0..<360 {
            for x in 0..<640 {
                for channel in 0..<3 { base[y * row + x * 4 + channel] = stripes[x / 160][channel] }
                base[y * row + x * 4 + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for frame in 0..<Int(seconds * 20) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 20)) else {
                throw FixtureFailure.write
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw FixtureFailure.write }
    }
}
