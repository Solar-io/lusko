// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Clips added without encoding, and dissolves, measured in saved files. The take is the time map tests' two seconds:
/// red, a checkerboard standing for something private, green, blue, half a second and a tone each.
enum RecorderReelTests {
    static func run(_ suite: TestSuite) {
        documents(suite)
        clocks(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await addedClips(suite)
                try await dissolves(suite)
                try await cards(suite)
            } catch {
                suite.expect(false, "reel fixtures failed \(error)")
            }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 600) == .success, "reel tests finish within their deadline")
    }

    private typealias Part = RecorderTimeline.Part

    private static func plain() -> RecorderEditDocument {
        var document = RecorderEditDocument()
        document.backdrop = ""
        document.showsPointer = false
        document.zoomEnabled = false
        document.quality = RecorderSupport.Quality.current.rawValue
        return document
    }

    // MARK: - The document

    private static func documents(_ suite: TestSuite) {
        var trimmed = plain()
        trimmed.trimStart = 1
        let clip = RecorderClip(file: "clip-aaaaaaaa.mov", start: 0, duration: 3)
        guard let added = trimmed.inserting(clip, shown: 3, at: 1, duration: 10) else {
            suite.expect(false, "a clip is added to a trimmed video")
            return
        }
        let next = added.document
        suite.expect(next.reel.map(\.start) == [0, 10] && next.reel.map(\.duration) == [10, 3],
                     "the reel is the take's file and the clip after it")
        suite.expect(next.parts.map(\.start) == [1, 10] && next.parts.map(\.end) == [10, 13],
                     "a part that ran to the end stops where its file does, and the clip follows")
        suite.expect(next.reelDuration(base: 10) == 13, "the clock is the reel's length")
        suite.expect(RecorderEditDocument.decoded(next.encoded()) == next, "the clips are saved with the edit")
        suite.expect(next.sanitized(duration: 13).reel == next.reel && next.sanitized(duration: 13).parts == next.parts,
                     "a reopened edit keeps its clips")
        suite.expect(next.isEdited(duration: 13) && trimmed.affectsTiming(next), "adding a clip rebuilds the preview")

        let first = next.inserting(RecorderClip(file: "clip-bbbbbbbb.mov", start: 0, duration: 2), shown: 2, at: 0,
                                   duration: 13)?.document
        suite.expect(first?.reel.map(\.start) == [0, 10, 13] && first?.parts.map(\.start) == [13, 1, 10],
                     "a clip put first is last on the reel, and nothing else moves")

        for name in ["../clip-a.mov", "clip-/a.mov", "secret.mov"] {
            var damaged = next
            damaged.reel[1].file = name
            suite.expect(damaged.sanitized(duration: 13).reel.isEmpty, "\(name) is not a file of the take")
        }

        // Dragging an end stops at its own file.
        var alone = next
        alone.parts.remove(at: 1)
        let longer = alone.trimming(part: 0, .end, to: 12, duration: 13)
        suite.expect((longer ?? alone).parts[0].end == 10, "a part cannot be dragged into the next file")

        suite.expect(next.transitioning(part: 0, .dissolve, duration: 13) == nil, "the first part has nothing before it")
        let dissolved = next.transitioning(part: 1, .dissolve, duration: 13)
        suite.expect(dissolved?.parts[1].transition?.kind == .dissolve && next.affectsTiming(dissolved!),
                     "a dissolve is part of the timing")
        suite.expect(RecorderEditDocument.decoded(dissolved?.encoded()) == dissolved, "a dissolve is saved")
        let split = dissolved?.splitting(part: 1, at: 11, duration: 13)
        suite.expect(split?.parts.map { $0.transition?.kind } == [nil, .dissolve, nil],
                     "splitting a part does not dissolve its halves into each other")
    }

    // MARK: - The clocks

    private static func clocks(_ suite: TestSuite) {
        var document = plain()
        document.parts = [Part(start: 0, end: 4), Part(start: 4, end: 6, transition: .init(kind: .dissolve)),
                          Part(start: 6, end: 10, speed: 2, transition: .init(kind: .dissolve, duration: 3))]
        let map = document.timeMap(duration: 10)
        // 4 + 2 - 0.5 + 2 - 1: the last is limited to half of its shorter neighbour.
        suite.expectClose(map.duration.seconds, 6.5, "a dissolve shortens the video by its length", tol: 0.001)
        suite.expect(map.segments.map(\.lane) == [0, 1, 0], "the incoming part takes the other lane")
        suite.expect(zip(map.segments.map(\.outputStart.seconds), [0, 3.5, 4.5]).allSatisfy { abs($0 - $1) < 0.001 },
                     "each part starts its dissolve early \(map.segments.map(\.outputStart.seconds))")
        suite.expectClose(map.editedDuration, 10, "the frames are still solved on the parts end to end", tol: 0.001)
        suite.expectClose(map.sourceTime(atOutput: 5), 7, "the playhead in the last part", tol: 0.001)

        document.parts[1].transition = .init(kind: .fadeThroughBlack)
        document.parts[2].transition = nil
        let black = document.timeMap(duration: 10)
        suite.expectClose(black.duration.seconds, 8, "a fade through black takes nothing from the length", tol: 0.001)
        let fade = RecorderFade(document, black)
        suite.expect(fade.level(at: 4) == 0 && abs(fade.level(at: 3.875) - 0.5) < 0.001 && fade.level(at: 3) == 1,
                     "the picture and sound go to black at the join and back")
        suite.expect(!black.hasDissolve, "which needs one track only")
    }

    // MARK: - Saved files

    private struct Shot {
        let time: Double
        /// Red, green and blue at the points asked for.
        let pixels: [(r: Int, g: Int, b: Int)]
        /// Spread of the green in the middle: high only while the checkerboard can be made out.
        let contrast: Double
    }

    private static func shots(_ url: URL, at points: [(Int, Int)] = []) async throws -> [Shot] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        reader.startReading()
        var result: [Shot] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let pixel = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(pixel, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
            let pointer = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixel)
            func read(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
                let at = y * stride + x * 4
                return (Int(pointer[at + 2]), Int(pointer[at + 1]), Int(pointer[at]))
            }
            var sum = 0.0, squares = 0.0, count = 0.0
            for y in 40..<88 { for x in 40..<88 {
                let green = Double(read(x, y).g)
                sum += green
                squares += green * green
                count += 1
            } }
            result.append(Shot(time: CMSampleBufferGetPresentationTimeStamp(sample).seconds,
                               pixels: points.map { read($0.0, $0.1) },
                               contrast: sqrt(max(0, squares / count - pow(sum / count, 2)))))
        }
        return result
    }

    private static func name(_ pixel: (r: Int, g: Int, b: Int)) -> String {
        if pixel.r < 40, pixel.g < 40, pixel.b < 40 { return "K" }
        if pixel.r > 150, pixel.g < 90, pixel.b < 90 { return "R" }
        if pixel.g > 150, pixel.r < 90, pixel.b < 90 { return "G" }
        if pixel.b > 150, pixel.r < 90, pixel.g < 90 { return "B" }
        return "?(\(pixel.r),\(pixel.g),\(pixel.b))"
    }

    /// How loud one pitch is in the forty milliseconds around a moment.
    private static func tone(_ samples: [Float], _ frequency: Double, at time: Double) -> Double {
        let lower = max(0, Int((time - 0.02) * 48_000)), upper = min(samples.count, Int((time + 0.02) * 48_000))
        var real = 0.0, imaginary = 0.0
        for index in lower..<max(lower, upper) {
            let angle = 2 * Double.pi * frequency * Double(index) / 48_000
            real += Double(samples[index]) * cos(angle)
            imaginary += Double(samples[index]) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(1, upper - lower))
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-reel-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func save(_ take: RecorderTakeStore.Take, _ document: RecorderEditDocument, to output: URL,
                             _ suite: TestSuite, _ label: String) async -> Bool {
        let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: output,
                                                      progress: { _ in })
        suite.expect(failure == nil, "\(label) is saved, got \(String(describing: failure))")
        return failure == nil
    }

    /// A landscape clip and a phone's portrait one: red in its own top left quarter, blue elsewhere, one second each.
    private static func clips(in folder: URL) async throws -> (landscape: URL, portrait: URL) {
        let landscape = try await RecorderVideoEditTests.makeMovie(.init(
            name: "clip-landscape.mov", fileType: .mov, width: 192, height: 128, fps: 30, frames: 30, audio: true),
            in: folder)
        let portrait = try await RecorderVideoEditTests.makeMovie(.init(
            name: "clip-portrait.mov", fileType: .mov, width: 192, height: 128, fps: 30, frames: 30, audio: false,
            phoneRotation: true), in: folder)
        return (landscape, portrait)
    }

    private static func addedClips(_ suite: TestSuite) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await RecorderTimeMapTests.makeMaster(in: folder)
        let files = try await clips(in: folder)

        guard let one = plain().inserting(RecorderClip(file: files.landscape.lastPathComponent, start: 0, duration: 1),
                                          shown: 1, at: 1, duration: 2),
              let two = one.document.inserting(RecorderClip(file: files.portrait.lastPathComponent, start: 0, duration: 1),
                                               shown: 1, at: 0, duration: 3) else {
            suite.expect(false, "two clips are added")
            return
        }
        let document = two.document
        // Reopened from the file the editor writes.
        try document.encoded()!.write(to: take.editURL)
        let reopened = RecorderEditDocument.decoded(try Data(contentsOf: take.editURL)).sanitized(duration: 4)
        suite.expect(reopened.reel == document.reel && reopened.parts == document.parts,
                     "a kept edit reopens with its added clips")

        let output = folder.appendingPathComponent("added.mp4")
        guard await save(take, reopened, to: output, suite, "a video with two added clips") else { return }
        suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, 4,
                          "the portrait clip, the recording and the landscape clip", tol: 0.05)
        // Left edge, top edge, upper left, upper right, lower left.
        let saved = try await shots(output, at: [(8, 64), (50, 8), (40, 40), (90, 30), (40, 90)])
        func look(_ time: Double) -> [String] { saved.last { $0.time <= time }?.pixels.map(name) ?? [] }
        let tall = look(0.5)
        suite.expect(tall.count == 5 && tall[0] == "K" && tall[1] == "B" && tall[2] == "B" && tall[3] == "R" && tall[4] == "B",
                     "the portrait clip is upright, with bars at its sides \(tall)")
        let own = look(1.25)
        suite.expect(own == ["R", "R", "R", "R", "R"], "the recording fills its own frame \(own)")
        let wide = look(3.5)
        suite.expect(wide.count == 5 && wide[1] == "K" && wide[2] == "R" && wide[3] == "B" && wide[4] == "B",
                     "the landscape clip is upright, with bars above and below \(wide)")
        let samples = try await RecorderTimeMapTests.audio(of: output)
        suite.expectClose(RecorderTimeMapTests.pitch(samples, from: 1.1, to: 1.4), 440,
                          "the recording's sound moved with it", tol: 60)

        // The preview draws the same pictures.
        let map = reopened.finishedTimeMap(duration: 4)
        guard let reel = await RecorderReel.load(reopened, base: take.videoURL, folder: folder),
              let built = await RecorderComposition.build(from: AVURLAsset(url: take.videoURL), timeMap: map,
                                                          includesAudio: true, reel: reel),
              let video = await RecorderCompositor.videoComposition(asset: built.asset, reel: reel, timeMap: built.timeMap,
                                                                    composer: nil, frameRate: reel.frameRate,
                                                                    renderSize: reel.frameSize) else {
            suite.expect(false, "the preview composes")
            return
        }
        suite.expect(reel.frameSize == CGSize(width: 128, height: 128) && reel.frameRate == 60,
                     "the first file decides the frame, the fastest the rate")
        let generator = AVAssetImageGenerator(asset: built.asset)
        generator.videoComposition = video
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        suite.expect(image.width == 128 && image.height == 128, "at the frame's size")
    }

    /// A green title card first, a red picture in the middle and a yellow card last, each half a second or more.
    private static func cards(_ suite: TestSuite) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await RecorderTimeMapTests.makeMaster(in: folder)
        // Twice as wide as the frame, so it sits between bars.
        let picture = folder.appendingPathComponent("clip-picture.png")
        let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        let destination = CGImageDestinationCreateWithURL(picture as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)

        func card(_ text: String, _ background: RecorderTextOverlay.Palette) -> RecorderClip {
            RecorderClip(kind: .card, start: 0, duration: 30, text: text, background: background)
        }
        var base = plain()
        base.parts = [Part(start: 0, end: 0.5), Part(start: 1, end: 1.5)]
        let still = RecorderClip(kind: .still, file: picture.lastPathComponent, start: 0, duration: 30)
        guard let first = base.inserting(card("", .green), shown: 1, at: 0, duration: 2)?.document,
              let middle = first.inserting(still, shown: 0.5, at: 2, duration: first.reelDuration(base: 2))?.document,
              let document = middle.inserting(card("A long title that has to be broken over lines", .yellow), shown: 1,
                                              at: 4, duration: middle.reelDuration(base: 2))?.document else {
            suite.expect(false, "three cards and stills are added")
            return
        }
        let reopened = RecorderEditDocument.decoded(document.encoded())
            .sanitized(duration: document.reelDuration(base: 2))
        suite.expect(reopened.reel == document.reel && reopened.parts == document.parts, "cards are saved with the edit")
        suite.expect(document.lasting(part: 0, 5, duration: document.reelDuration(base: 2))?.parts[0].end == 7,
                     "a card is made longer without moving what follows")
        suite.expect(document.lasting(part: 1, 5, duration: document.reelDuration(base: 2)) == nil,
                     "a stretch of the recording has its own length")
        var reworded = document
        reworded.reel[1].text = "New"
        suite.expect(!document.affectsTiming(reworded) && document.affectsPicture(reworded),
                     "new words only redraw the preview")

        let output = folder.appendingPathComponent("cards.mp4")
        guard await save(take, reopened, to: output, suite, "a video with cards") else { return }
        // 1 s card, 0.5 s red, 0.5 s picture, 0.5 s green, 1 s card.
        suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, 3.5,
                          "every card lasts its full length, the last too", tol: 0.02)
        let saved = try await shots(output, at: [(16, 16), (64, 64)])
        suite.expect(saved.count == 210, "every frame is there, got \(saved.count)")
        func pixels(_ frame: Int) -> [(r: Int, g: Int, b: Int)] { saved.indices.contains(frame) ? saved[frame].pixels : [] }
        for frame in [0, 30, 59] {
            let pixel = pixels(frame).first ?? (0, 0, 0)
            suite.expect(pixel.g > 150 && pixel.r < 100 && pixel.b < 130, "the first card at frame \(frame) \(pixel)")
        }
        suite.expect(pixels(75).first.map(name) == "R", "then the recording")
        let still75 = pixels(105).map(name)
        suite.expect(still75 == ["K", "R"], "the picture whole, between bars \(still75)")
        suite.expect(pixels(135).first.map(name) == "G", "the recording again")
        for frame in [150, 180, 209] {
            let pixel = pixels(frame).first ?? (0, 0, 0)
            suite.expect(pixel.r > 200 && pixel.g > 150 && pixel.b < 90, "the last card at frame \(frame) \(pixel)")
        }
        let words = saved.indices.contains(180) ? saved[180].contrast : 0
        suite.expect(words > 30, "the title is written on it, contrast \(words)")

        let gif = folder.appendingPathComponent("cards.gif")
        let failure = await RecorderExporter().export(take: take, document: reopened, output: .gif, to: gif,
                                                      progress: { _ in })
        suite.expect(failure == nil, "a GIF with cards is saved, got \(String(describing: failure))")
        if let source = CGImageSourceCreateWithURL(gif as CFURL, nil) {
            suite.expect(CGImageSourceGetCount(source) == 42, "3.5 seconds at 12, got \(CGImageSourceGetCount(source))")
        }

        try FileManager.default.removeItem(at: picture)
        let lost = await RecorderExporter().export(take: take, document: reopened, output: .video,
                                                   to: folder.appendingPathComponent("lost.mp4"), progress: { _ in })
        suite.expect(lost == .readFailed, "a video is never saved without one of its pictures")
    }

    /// Red, the private checkerboard and the rest, each dissolving into the next, with the checkerboard blurred.
    private static func dissolves(_ suite: TestSuite) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await RecorderTimeMapTests.makeMaster(in: folder)

        var document = plain()
        document.parts = [Part(start: 0, end: 0.5), Part(start: 0.5, end: 1, transition: .init(kind: .dissolve)),
                          Part(start: 1, end: 1.5, transition: .init(kind: .dissolve))]
        document.blurs = [RecorderBlurRegion(start: 0.5, end: 1, rect: CGRect(x: 0, y: 0, width: 1, height: 1))]
        let output = folder.appendingPathComponent("dissolve.mp4")
        guard await save(take, document, to: output, suite, "two dissolves") else { return }
        suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, 1,
                          "1.5 seconds of parts, less two quarter second dissolves", tol: 0.02)
        let saved = try await shots(output, at: [(16, 16)])
        suite.expect(saved.count == 60, "every frame is there, got \(saved.count)")
        let readable = saved.filter { $0.contrast > 30 }
        suite.expect(readable.isEmpty, "the private part is unreadable on every frame, readable at \(readable.map(\.time))")
        let halfway = saved.min { abs($0.time - 0.375) < abs($1.time - 0.375) }!.pixels[0]
        suite.expect(halfway.r > 100 && halfway.g > 40, "halfway through, both parts are in the picture \(halfway)")
        suite.expect(name(saved[5].pixels[0]) == "R" && name(saved.last!.pixels[0]) == "G", "from red to green")

        // Without the blur the same frames can be read, so the measure above can fail.
        var bare = document
        bare.blurs = []
        let open = folder.appendingPathComponent("open.mp4")
        if await save(take, bare, to: open, suite, "the same without a blur") {
            let shown = try await shots(open).filter { $0.contrast > 30 }
            suite.expect(shown.count > 20, "the checkerboard is readable when nothing hides it, \(shown.count) frames")
        }

        // The sound crosses over with the picture: one tone alone, then both, each about half as loud.
        let sound = try await RecorderTimeMapTests.audio(of: output)
        let alone = (tone(sound, 440, at: 0.1), tone(sound, 880, at: 0.1))
        let both = (tone(sound, 440, at: 0.375), tone(sound, 880, at: 0.375))
        suite.expect(alone.0 > 0.3 && alone.1 < 0.05, "one part's sound before the dissolve \(alone)")
        suite.expect(both.0 > 0.1 && both.0 < 0.3 && both.1 > 0.1 && both.1 < 0.3, "both halfway through it \(both)")

        let gif = folder.appendingPathComponent("dissolve.gif")
        let failure = await RecorderExporter().export(take: take, document: document, output: .gif, to: gif,
                                                      progress: { _ in })
        suite.expect(failure == nil, "a GIF with dissolves is saved, got \(String(describing: failure))")

        var black = document
        black.parts[1].transition = .init(kind: .fadeThroughBlack)
        black.parts[2].transition = nil
        let through = folder.appendingPathComponent("black.mp4")
        if await save(take, black, to: through, suite, "a fade through black") {
            let shown = try await shots(through, at: [(16, 16)])
            suite.expect(shown.count == 90, "which keeps the whole length, got \(shown.count)")
            suite.expect(name(shown[30].pixels[0]) == "K" && name(shown[5].pixels[0]) == "R",
                         "black at the join \(shown[30].pixels[0])")
        }
    }
}
