// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import Foundation
import ImageIO

enum RecorderTimeMapTests {
    static func run(_ suite: TestSuite) {
        mapBothWays(suite)
        joinsAndSplits(suite)
        documents(suite)
        partEdits(suite)
        timelineLine(suite)
        captionsAcrossMovedParts(suite)
        fades(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await realFiles(suite)
                try await splitAndSwapped(suite)
                try await fadedFiles(suite)
                try await onePartFaster(suite)
            } catch {
                suite.expect(false, "time map fixture failed \(error)")
            }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 300) == .success,
                     "time map saves finish within their deadline")
    }

    private enum FixtureFailure: Error { case writeFailed }

    private static func part(_ start: Double, _ end: Double,
                             speed: Double = 1) -> RecorderTimeline.Part {
        RecorderTimeline.Part(start: start, end: end, speed: speed)
    }

    private static func close(_ values: [Double], _ expected: [Double]) -> Bool {
        values.count == expected.count && zip(values, expected).allSatisfy { abs($0 - $1) < 0.0001 }
    }

    // MARK: - The map

    /// Reordered, repeated, sped up and slowed parts of a ten second
    /// recording: 6-8, 0-2 at 2x, 6-8 again, then 2-3 at half speed.
    private static func mapBothWays(_ suite: TestSuite) {
        var document = RecorderEditDocument()
        document.parts = [part(6, 8), part(0, 2, speed: 2), part(6, 8), part(2, 3, speed: 0.5)]
        let map = document.timeMap(duration: 10)
        suite.expectClose(map.duration.seconds, 7, "2 + 1 + 2 + 2 seconds of parts", tol: 0.0001)
        suite.expectClose(map.editedDuration, 7, "7 seconds of source are shown", tol: 0.0001)
        suite.expectClose(document.outputDuration(duration: 10), 7,
                          "the editor's length counts each part's speed", tol: 0.0001)
        for (output, source) in [(0.0, 6.0), (1, 7), (2.5, 1), (4, 7), (6, 2.5), (7, 3), (9, 3)] {
            suite.expectClose(map.sourceTime(atOutput: output), source,
                              "output \(output) shows source \(source)", tol: 0.0001)
        }
        suite.expectClose(map.editedTime(atOutput: 2.5), 3,
                          "half a second into a 2x part is a second of source", tol: 0.0001)
        suite.expectClose(map.editedTime(atOutput: 6), 6.5,
                          "a second into a half speed part is half a second of source", tol: 0.0001)
        suite.expect(close(map.outputTimes(forSource: 7), [1, 4]),
                     "a repeated moment is in the video twice \(map.outputTimes(forSource: 7))")
        suite.expect(close(map.outputTimes(forSource: 1), [2.5]), "a sped up moment is found")
        suite.expect(close(map.outputTimes(forSource: 2.5), [6]), "a slowed moment is found")
        suite.expect(map.outputTimes(forSource: 5).isEmpty, "a moment left out is nowhere")
        suite.expectClose(map.nearestOutput(toSource: 7, near: 3.9) ?? -1, 4,
                          "seeking takes the showing nearest the playhead", tol: 0.0001)
        suite.expectClose(map.nearestOutput(toSource: 5, near: 4) ?? -1, 0,
                          "a moment left out lands on the part starting nearest it", tol: 0.0001)

        let faster = document.timeMap(duration: 10, speed: 2)
        suite.expectClose(faster.duration.seconds, 3.5,
                          "the whole video's speed multiplies each part's", tol: 0.0001)
        suite.expectClose(faster.sourceTime(atOutput: 2), 7,
                          "the third part at twice the speed", tol: 0.0001)
        suite.expectClose(faster.editedTime(atOutput: 1.25), 3,
                          "a 2x part in a 2x video runs at 4x", tol: 0.0001)
        suite.expect(close(faster.outputTimes(forSource: 7), [0.5, 2]),
                     "both showings move with the whole video's speed")
    }

    private static func joinsAndSplits(_ suite: TestSuite) {
        var split = RecorderEditDocument()
        split.parts = [part(0, 1), part(1, 2)]
        let splitMap = split.timeMap(duration: 10)
        suite.expect(splitMap.segments.count == 2, "a split stays two parts")
        suite.expect(close(splitMap.outputTimes(forSource: 1), [1]),
                     "where two parts touch there is one frame, not two")
        suite.expectClose(splitMap.sourceTime(atOutput: 1.5), 1.5, "a split changes nothing", tol: 0.0001)

        var cut = RecorderEditDocument()
        cut.cuts = [.init(start: 1, end: 2)]
        let atCut = cut.timeMap(duration: 3).moment(atEdited: 1)
        suite.expect(atCut.source == 1 && atCut.other == 2,
                     "on a cut the ending side leads and the other side is still reported \(atCut)")
        suite.expect(cut.timeMap(duration: 3).moment(atEdited: 0.5).other == nil,
                     "away from a join there is one answer")

        var swapped = RecorderEditDocument()
        swapped.parts = [part(2, 3), part(0, 1)]
        let atJump = swapped.timeMap(duration: 3).moment(atEdited: 1)
        suite.expect(atJump.source == 0 && atJump.other == 3,
                     "on a jump back the starting part leads \(atJump)")
    }

    // MARK: - The document

    private static func documents(_ suite: TestSuite) {
        let saved = Data(#"{"trimStart":0.5,"trimEnd":4,"cuts":[{"start":1,"end":2}],"exportSpeed":2}"#.utf8)
        let old = RecorderEditDocument.decoded(saved)
        suite.expect(old.parts.isEmpty, "a saved edit has no parts")
        suite.expect(old.keptRanges(duration: 10) == [0.5...1.0, 2.0...4.0],
                     "a saved edit keeps what its trim and cut kept")
        let oldMap = old.timeMap(duration: 10, speed: old.exportTiming.speed)
        suite.expectClose(oldMap.duration.seconds, 1.25, "2.5 kept seconds at 2x", tol: 0.0001)
        suite.expectClose(oldMap.sourceTime(atOutput: 0.5), 2.5, "past the cut", tol: 0.0001)
        suite.expectClose(old.exportDuration(duration: 10), 1.25, "the shown length agrees", tol: 0.0001)

        var document = RecorderEditDocument()
        document.parts = [part(4, 6, speed: 2), part(1, 3), part(5, 0)]
        let reopened = RecorderEditDocument.decoded(document.encoded())
        suite.expect(reopened.parts == document.parts, "parts are saved and opened again")
        suite.expect(reopened.keptRanges(duration: 10) == [4.0...6.0, 1.0...3.0, 5.0...10.0],
                     "parts keep their order, and an end of zero is the end")
        suite.expect(reopened.isEdited(duration: 10), "a list of parts is an edit")
        let plain = RecorderEditDocument()
        suite.expect(document.affectsTiming(plain) && document.affectsPicture(plain),
                     "changing the parts rebuilds the preview")

        var rough = RecorderEditDocument()
        rough.parts = [part(-1, 2), part(3, 3.02), part(9, 20, speed: 100), part(.nan, 4)]
        let clean = rough.sanitized(duration: 10).parts
        suite.expect(clean.map(\.start) == [0, 9] && clean.map(\.end) == [2, 10]
                        && clean.map(\.speed) == [1, 4],
                     "parts are kept inside the recording, and slivers dropped")

        var joining = RecorderEditDocument()
        joining.parts = [part(5, 0), part(0, 2)]
        let joined = joining.inserting(RecorderClip(file: "clip-aaaaaaaa.mov", start: 0, duration: 4), shown: 4, at: 2,
                                       duration: 8)?.document
        suite.expect(joined?.keptRanges(duration: 12) == [5.0...8.0, 0.0...2.0, 8.0...12.0],
                     "an added clip follows the parts, and none of them grows into it")
    }

    // MARK: - The timeline's edits

    private static func ranges(_ document: RecorderEditDocument?, _ duration: Double = 10) -> [ClosedRange<Double>] {
        document?.keptRanges(duration: duration) ?? []
    }

    private static func partEdits(_ suite: TestSuite) {
        var saved = RecorderEditDocument(trimStart: 1, trimEnd: 10)
        saved.cuts = [.init(start: 4, end: 5)]
        let asParts = saved.asParts(duration: 10)
        suite.expect(ranges(asParts) == [1.0...4.0, 5.0...10.0] && asParts.cuts.isEmpty && asParts.trimStart == 0,
                     "a trim and a cut become the parts they keep \(ranges(asParts))")
        suite.expect(asParts.parts.last?.end == 0, "a part that runs to the end still does")
        suite.expect(saved.asParts(duration: 10).parts == asParts.parts, "the same parts have the same names each time")

        let split = saved.splitting(part: 0, at: 2.5, duration: 10)
        suite.expect(ranges(split) == [1.0...2.5, 2.5...4.0, 5.0...10.0] && split?.sanitized(duration: 10).parts.count == 3,
                     "the first split turns the edit into parts, and two that touch stay two")
        suite.expect(Set(split?.parts.map(\.id) ?? []).count == 3, "each part has its own name")
        suite.expect(saved.splitting(part: 0, at: 1.05, duration: 10) == nil
                        && saved.splitting(part: 0, at: 3.95, duration: 10) == nil
                        && saved.splitting(part: 0, at: 4.5, duration: 10) == nil,
                     "no split that would leave a sliver, or outside the part")

        var three = RecorderEditDocument()
        three.parts = [part(0, 3), part(3, 6), part(6, 0)]
        suite.expect(ranges(three.moving(part: 2, to: 1, duration: 10)) == [0.0...3.0, 6.0...10.0, 3.0...6.0],
                     "two parts swap")
        suite.expect(three.moving(part: 1, to: 1, duration: 10) == nil && three.moving(part: 1, to: 3, duration: 10) == nil,
                     "a move to nowhere is not a step")
        suite.expect(ranges(three.removing(part: 1, duration: 10)) == [0.0...3.0, 6.0...10.0], "a deleted part's gap closes")
        suite.expect(RecorderEditDocument().removing(part: 0, duration: 10) == nil, "the last part cannot be deleted")

        let shorter = three.trimming(part: 1, .start, to: 4, duration: 10)
        suite.expect(ranges(shorter) == [0.0...3.0, 4.0...6.0, 6.0...10.0], "an end is dragged in")
        suite.expect(ranges(shorter?.trimming(part: 1, .start, to: 1, duration: 10)) == ranges(three),
                     "and back out, no further than what the part before shows")
        suite.expect(ranges(three.trimming(part: 1, .end, to: 1, duration: 10))[1] == 3.0...3.4,
                     "an end stops short of the other")
        suite.expect(three.trimming(part: 2, .end, to: 99, duration: 10)?.parts[2].end == 0,
                     "dragged past the end, it runs to the end")

        let cut = three.cutting(2...4, duration: 10)
        suite.expect(ranges(cut) == [0.0...2.0, 4.0...6.0, 6.0...10.0], "a cut comes out of every part it touches")
        suite.expect(ranges(three.cutting(4...5, duration: 10)) == [0.0...3.0, 3.0...4.0, 5.0...6.0, 6.0...10.0],
                     "a cut inside a part leaves both sides")
        suite.expect(three.cutting(0...10, duration: 10) == nil, "a cut never takes everything")
    }

    private static func timelineLine(_ suite: TestSuite) {
        var document = RecorderEditDocument()
        document.parts = [part(0, 2), part(6, 8), part(2, 4)]
        var layout = RecorderTimelineLayout(duration: 10, map: document.timeMap(duration: 10))
        suite.expectClose(layout.length, 6, "the timeline is as long as the video", tol: 0.0001)
        suite.expectClose(layout.source(atX: 250, width: 600), 6.5, "a point is a moment of the part under it", tol: 0.001)
        let pieces = layout.pieces(of: 1...3)
        suite.expect(pieces.map(\.source) == [1.0...2.0, 2.0...3.0]
                        && close(pieces.map(\.line.lowerBound), [1, 4]) && close(pieces.map(\.line.upperBound), [2, 5]),
                     "a block across a moved join is in two pieces \(pieces)")
        layout.map = {
            var split = document
            split.parts = [part(0, 2), part(2, 4)]
            return split.timeMap(duration: 10)
        }()
        suite.expect(layout.pieces(of: 1...3).count == 1, "across a plain split it is one piece")

        layout = RecorderTimelineLayout(duration: 10, map: document.timeMap(duration: 10))
        suite.expect(layout.index(droppingPart: 2, at: 0.5) == 0 && layout.index(droppingPart: 2, at: 2.5) == 1
                        && layout.index(droppingPart: 0, at: 5.5) == 2 && layout.index(droppingPart: 1, at: 2.8) == 1,
                     "a dropped part goes before the parts whose middle it has not passed")
        layout.zoom = 3
        layout.start = 99
        suite.expectClose(layout.first, 4, "zoomed in, the view stays inside the video", tol: 0.0001)
        suite.expectClose(layout.time(atX: 300, width: 600), 5, "and a point is read in what is in view", tol: 0.0001)

        let film = RecorderTimelineLayout(duration: 10)
        suite.expect(film.x(2.5, width: 400) == 100 && film.pieces(of: 1...3).count == 1,
                     "the simple film is the recording itself")
    }

    /// Three parts with the last two swapped, and a spoken line across the second split.
    private static func captionsAcrossMovedParts(_ suite: TestSuite) {
        func word(_ text: String, _ start: Double) -> RecorderTranscript.Word {
            RecorderTranscript.Word(text: text, start: start, end: start + 0.1)
        }
        let transcript = RecorderTranscript(language: "en_US",
                                            words: [word("one", 0.2), word(" two", 0.6), word(" three", 0.85),
                                                    word(" four", 1.6)])
        var document = RecorderEditDocument()
        document.showsPointer = false
        document.zoomEnabled = false
        document.captions.lines = [.init(start: 0.2, end: 0.95, firstWord: 0, wordCount: 3),
                                   .init(start: 1.6, end: 1.7, firstWord: 3, wordCount: 1)]
        document.parts = [part(0, 0.75), part(1.25, 2), part(0.75, 1.25)]
        guard let plan = RecorderComposer.makePlan(document: document, track: RecorderPointerTrack(),
                                                   sourceSize: CGSize(width: 128, height: 128), frameRate: 60,
                                                   duration: 2, transcript: transcript) else {
            suite.expect(false, "captioned parts make a plan")
            return
        }
        func shown(_ output: Double) -> String? {
            let index = plan.captionIndex[Int((output * 60).rounded())]
            return index < 0 ? nil : plan.captionCues[index].text
        }
        // Output 0...0.75 is source 0...0.75, 0.75...1.5 is 1.25...2, 1.5...2 is 0.75...1.25.
        let expected: [(Double, String?)] = [(0.1, nil), (0.4, "one two"), (0.7, "one two"), (0.9, nil), (1.15, "four"),
                                             (1.55, "three"), (1.65, "three"), (1.8, nil)]
        for (output, text) in expected {
            suite.expect(shown(output) == text, "at \(output) the caption is \(text ?? "none"), got \(shown(output) ?? "none")")
        }
    }

    // MARK: - Real files

    /// Two seconds at 60 frames a second, in four half seconds: red, a fine
    /// checkerboard standing for something private, green, blue. Each half
    /// second also has its own tone.
    /// `block` makes each of the four stretches longer.
    static func makeMaster(in folder: URL, block: Double = 0.5) async throws -> RecorderTakeStore.Take {
        let perBlock = Int(block * 60), samples = Int(block * 48_000)
        let silent = folder.appendingPathComponent("picture.mov")
        let writer = try AVAssetWriter(outputURL: silent, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128,
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 128,
            ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<perBlock * 4 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var maybe: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adapter.pixelBufferPool!, &maybe)
            guard let pixel = maybe else { throw FixtureFailure.writeFailed }
            CVPixelBufferLockBaseAddress(pixel, [])
            let pointer = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixel)
            for y in 0..<128 { for x in 0..<128 {
                let check: UInt8 = ((x / 4 + y / 4) % 2 == 0) ? 0 : 255
                let bgr: (UInt8, UInt8, UInt8)
                switch frame / perBlock {
                case 0: bgr = (0, 0, 220)
                case 1: bgr = (check, check, check)
                case 2: bgr = (0, 220, 0)
                default: bgr = (220, 0, 0)
                }
                let offset = y * stride + x * 4
                pointer[offset] = bgr.0
                pointer[offset + 1] = bgr.1
                pointer[offset + 2] = bgr.2
                pointer[offset + 3] = 255
            } }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adapter.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 60))
            else { throw FixtureFailure.writeFailed }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw FixtureFailure.writeFailed }

        let sound = folder.appendingPathComponent("tones.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples * 4))!
        buffer.frameLength = AVAudioFrameCount(samples * 4)
        for index in 0..<samples * 4 {
            let frequency = [440.0, 880, 1320, 1760][index / samples]
            buffer.floatChannelData![0][index] = Float(0.4 * sin(2 * .pi * frequency
                * Double(index) / 48_000))
        }
        do {
            let file = try AVAudioFile(forWriting: sound, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            try file.write(from: buffer)
        }

        let composition = AVMutableComposition()
        for (url, type) in [(silent, AVMediaType.video), (sound, .audio)] {
            let asset = AVURLAsset(url: url)
            let track = try await asset.loadTracks(withMediaType: type)[0]
            let target = composition.addMutableTrack(withMediaType: type,
                                                     preferredTrackID: kCMPersistentTrackID_Invalid)!
            try target.insertTimeRange(CMTimeRange(start: .zero,
                                                   duration: CMTime(seconds: block * 4, preferredTimescale: 600)),
                                       of: track, at: .zero)
        }
        let take = RecorderTakeStore.Take(id: UUID(), folder: folder)
        let mux = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)!
        mux.outputURL = take.videoURL
        mux.outputFileType = .mov
        await mux.export()
        guard mux.status == .completed else { throw FixtureFailure.writeFailed }
        return take
    }

    struct Frame {
        let time: Double
        let red: Double, green: Double, blue: Double
        /// Spread of the middle of the picture: high only when the
        /// checkerboard can still be made out.
        let contrast: Double

        var colour: String {
            if red > 100, green < 80, blue < 80 { return "R" }
            if green > 100, red < 80, blue < 80 { return "G" }
            if blue > 100, red < 80, green < 80 { return "B" }
            return "P"
        }
    }

    static func frames(of url: URL) async throws -> [Frame] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        reader.startReading()
        var result: [Frame] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let pixel = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(pixel, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
            let pointer = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixel)
            var sums = (0.0, 0.0, 0.0), squares = 0.0, count = 0.0
            for y in 32..<96 { for x in 32..<96 {
                let offset = y * stride + x * 4
                let green = Double(pointer[offset + 1])
                sums.0 += Double(pointer[offset + 2])
                sums.1 += green
                sums.2 += Double(pointer[offset])
                squares += green * green
                count += 1
            } }
            let mean = sums.1 / count
            result.append(Frame(time: CMSampleBufferGetPresentationTimeStamp(sample).seconds,
                                red: sums.0 / count, green: mean, blue: sums.2 / count,
                                contrast: sqrt(max(0, squares / count - mean * mean))))
        }
        return result
    }

    static func audio(of url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .audio)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var result: [Float] = []
        while let sample = output.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(sample) {
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = floats.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count,
                                           destination: $0.baseAddress!)
            }
            result.append(contentsOf: floats)
        }
        return result
    }

    static func pitch(_ samples: [Float], from start: Double, to end: Double) -> Double {
        let lower = min(samples.count, Int(start * 48_000))
        let upper = min(samples.count, Int(end * 48_000))
        let window = samples[lower..<upper]
        let crossings = zip(window, window.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(crossings) * 48_000 / Double(max(1, window.count))
    }

    private static func realFiles(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-timemap-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await makeMaster(in: folder)

        var base = RecorderEditDocument()
        base.backdrop = ""
        base.showsPointer = false
        base.zoomEnabled = false
        base.quality = RecorderSupport.Quality.current.rawValue

        // Blue, then the private part at 4x, red at half speed, the private
        // part again, green sped up, and a slowed piece from inside the
        // private part.
        var shuffled = base
        shuffled.parts = [part(1.5, 2), part(0.5, 1, speed: 4), part(0, 0.5, speed: 0.5),
                          part(0.5, 1), part(1, 1.5, speed: 1.25), part(0.6, 0.9, speed: 0.25)]
        // Where each part lands in the finished video, and what it shows.
        let layout: [(start: Double, end: Double, colour: String, tone: Double)] = [
            (0, 0.5, "B", 1760), (0.5, 0.625, "P", 880), (0.625, 1.625, "R", 440),
            (1.625, 2.125, "P", 880), (2.125, 2.525, "G", 1320), (2.525, 3.725, "P", 880),
        ]

        // The composition is built to the map's times.
        let asset = AVURLAsset(url: take.videoURL)
        let map = shuffled.timeMap(duration: 2)
        if let built = await RecorderComposition.build(from: asset, timeMap: map, includesAudio: true),
           let track = try await built.asset.loadTracks(withMediaType: .video).first {
            let targets = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
            suite.expectClose(built.duration.seconds, 3.725, "the composition lasts what the map says",
                              tol: 0.001)
            suite.expect(targets.count == layout.count
                            && zip(targets, layout).allSatisfy {
                                abs($0.start.seconds - $1.start) < 0.002
                                    && abs($0.end.seconds - $1.end) < 0.002
                            },
                         "each part starts and ends where the map puts it "
                            + "\(targets.map { ($0.start.seconds, $0.end.seconds) })")
        } else {
            suite.expect(false, "shuffled parts compose")
        }

        for speed in [1.0, 2.0] {
            var open = shuffled
            open.exportSpeed = speed
            var hidden = open
            // Exactly the private half second, in the recording's own time.
            hidden.blurs = [RecorderBlurRegion(start: 0.5, end: 1,
                                               rect: CGRect(x: 0, y: 0, width: 1, height: 1))]
            for (document, blurred) in [(open, false), (hidden, true)] {
                let label = "parts at \(speed)x blurred \(blurred)"
                let output = folder.appendingPathComponent("parts-\(speed)-\(blurred).mp4")
                let failure = await RecorderExporter().export(take: take, document: document,
                    output: .video, to: output, progress: { _ in })
                suite.expect(failure == nil, "\(label) are saved")
                guard failure == nil else { continue }
                let saved = try await frames(of: output)
                let length = 3.725 / speed
                suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, length,
                                  "\(label) last what the parts add up to", tol: 1.0 / 60 + 0.001)
                suite.expect(Double(saved.count) > length * 60 - 2,
                             "\(label) have their frames (\(saved.count))")
                for piece in layout {
                    let middle = (piece.start + piece.end) / 2 / speed
                    let frame = saved.last { $0.time <= middle }
                    let expected = blurred || piece.colour != "P" ? piece.colour : "P"
                    suite.expect(frame?.colour == expected,
                                 "\(label): \(expected) at \(middle), got \(frame?.colour ?? "nothing")")
                }
                // Every single frame, not a sample: one that shows through is
                // the failure.
                let worst = saved.max { $0.contrast < $1.contrast }
                if blurred {
                    suite.expect(!saved.isEmpty && (worst?.contrast ?? 999) < 40,
                                 "\(label): the blur covers its moments wherever they were moved, "
                                    + "worst \(worst?.contrast ?? -1) at \(worst?.time ?? -1)")
                } else {
                    suite.expect((worst?.contrast ?? 0) > 100,
                                 "\(label): without the blur the private picture is readable")
                }
                let samples = try await audio(of: output)
                suite.expect(Double(samples.count) / 48_000 < length + 0.05,
                             "\(label): sound stops with the picture "
                                + "(\(Double(samples.count) / 48_000) for \(length))")
                for piece in layout {
                    let span = (piece.end - piece.start) / speed
                    // Too short a stretch to read a tone from.
                    guard span > 0.15 else { continue }
                    suite.expectClose(pitch(samples, from: piece.start / speed + span * 0.25,
                                            to: piece.end / speed - span * 0.25),
                                      piece.tone, "\(label): tone at \(piece.start / speed)", tol: 100)
                }
            }
        }

        let gifOutput = folder.appendingPathComponent("parts.gif")
        let gifFailure = await RecorderExporter().export(take: take, document: shuffled, output: .gif,
                                                         to: gifOutput, progress: { _ in })
        let frameCount = CGImageSourceCreateWithURL(gifOutput as CFURL, nil).map(CGImageSourceGetCount)
        suite.expect(gifFailure == nil && frameCount == 44,
                     "a GIF of 3.725 seconds of parts at 12 a second has 44 frames (\(frameCount ?? -1))")

        // A cut that ends where a blurred stretch begins, with the splice
        // falling exactly on a frame: that frame shows the moment after the cut.
        var spliced = base
        spliced.cuts = [.init(start: 0.25, end: 0.5)]
        spliced.blurs = [RecorderBlurRegion(start: 0.5, end: 1,
                                            rect: CGRect(x: 0, y: 0, width: 1, height: 1))]
        let splicedOutput = folder.appendingPathComponent("spliced.mp4")
        let splicedFailure = await RecorderExporter().export(take: take, document: spliced,
            output: .video, to: splicedOutput, progress: { _ in })
        suite.expect(splicedFailure == nil, "a cut up to a blur is saved")
        if splicedFailure == nil {
            let worst = try await frames(of: splicedOutput).max { $0.contrast < $1.contrast }
            suite.expect((worst?.contrast ?? 999) < 40,
                         "the frame on the splice is covered too, worst \(worst?.contrast ?? -1) "
                            + "at \(worst?.time ?? -1)")
        }
    }

    private static func level(_ samples: [Float], around time: Double, width: Double = 0.003) -> Double {
        let lower = max(0, Int((time - width / 2) * 48_000))
        let upper = min(samples.count, Int((time + width / 2) * 48_000))
        guard upper > lower else { return -1 }
        return sqrt(samples[lower..<upper].reduce(0) { $0 + Double($1 * $1) } / Double(upper - lower))
    }

    /// Split into three, swap the last two, save: what the person does, down to the file. The private half second lies on
    /// the frames before the first join and after the second.
    private static func splitAndSwapped(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-split-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await makeMaster(in: folder)

        var base = RecorderEditDocument()
        base.backdrop = ""
        base.showsPointer = false
        base.zoomEnabled = false
        base.quality = RecorderSupport.Quality.current.rawValue
        base.blurs = [RecorderBlurRegion(start: 0.5, end: 1, rect: CGRect(x: 0, y: 0, width: 1, height: 1))]

        guard let split = base.splitting(part: 0, at: 0.75, duration: 2)?.splitting(part: 1, at: 1.25, duration: 2),
              let swapped = split.moving(part: 2, to: 1, duration: 2) else {
            suite.expect(false, "a two second recording splits into three and two swap")
            return
        }
        // Output: red and private, then green and blue, then private and green.
        let shown: [(Double, String, Double)] = [(0.25, "R", 440), (0.625, "P", 880), (0.875, "G", 1320),
                                                 (1.25, "B", 1760), (1.625, "P", 880), (1.875, "G", 1320)]
        let joins = [0.75, 1.5]
        for (document, moved) in [(split, false), (swapped, true)] {
            let label = moved ? "swapped parts" : "split parts"
            let output = folder.appendingPathComponent("\(label).mp4")
            let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: output,
                                                          progress: { _ in })
            suite.expect(failure == nil, "\(label) are saved")
            guard failure == nil else { continue }
            let saved = try await frames(of: output)
            suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, 2,
                              "\(label) last as long as the recording", tol: 1.0 / 60 + 0.001)
            let worst = saved.max { $0.contrast < $1.contrast }
            suite.expect(saved.count > 118 && (worst?.contrast ?? 999) < 40,
                         "\(label): no frame shows the private picture, on either side of a join, "
                            + "worst \(worst?.contrast ?? -1) at \(worst?.time ?? -1)")
            let samples = try await audio(of: output)
            if moved {
                for (time, colour, tone) in shown {
                    let frame = saved.last { $0.time <= time }
                    suite.expect(frame?.colour == colour, "\(label): \(colour) at \(time), got \(frame?.colour ?? "nothing")")
                    suite.expectClose(pitch(samples, from: time - 0.08, to: time + 0.08), tone,
                                      "\(label): its own sound at \(time)", tol: 100)
                }
            }
            let steady = level(samples, around: 0.3, width: 0.1)
            for join in joins {
                let dip = level(samples, around: join) / max(0.000_1, steady)
                suite.expect(moved ? dip < 0.2 : dip > 0.75,
                             "\(label): the sound \(moved ? "fades through" : "runs straight over") \(join), level \(dip)")
                if moved {
                    for side in [-0.04, 0.04] {
                        let level = level(samples, around: join + side) / max(0.000_1, steady)
                        suite.expect(level > 0.75, "\(label): and is full again at \(join + side), level \(level)")
                    }
                }
            }
        }

        // An edit that is still a trim and cuts sounds as it did before there were parts.
        var cut = base
        cut.cuts = [.init(start: 0.5, end: 1)]
        for (document, ramps) in [(cut, false), (cut.asParts(duration: 2), true)] {
            let mix = RecorderComposition.audioMix(trackIDs: [.system: 1], document: document,
                                                   timeMap: document.timeMap(duration: 2))
            var from: Float = -1, to: Float = -1, range = CMTimeRange.zero
            let found = mix?.inputParameters.first?.getVolumeRamp(for: CMTime(seconds: 0.49, preferredTimescale: 48_000),
                                                                  startVolume: &from, endVolume: &to, timeRange: &range)
            if ramps {
                suite.expect(found == true && from == 1 && to == 0 && abs(range.duration.seconds - 0.025) < 0.0001
                                && abs(range.end.seconds - 0.5) < 0.0001,
                             "a list of parts fades out in the 25 ms before a jump \(from) \(to) \(range.end.seconds)")
            } else {
                suite.expect(from == to, "a saved cut has no fade \(from) \(to)")
            }
        }
    }

    // MARK: - Fades to and from black

    private static func fades(_ suite: TestSuite) {
        let fade = RecorderFade(opening: 1, closing: 2, duration: 10)
        suite.expect(close([0, 0.5, 1, 5, 8, 9, 10].map { fade.level(at: $0) }, [0, 0.5, 1, 1, 1, 0.5, 0]),
                     "up over a second, down over two")
        let short = RecorderFade(opening: 2, closing: 2, duration: 1)
        suite.expect(short.rise == 0.5 && short.fall == 0.5, "fades longer than the video share it")
        let line = fade.applied(to: [.init(time: 0, volume: 2), .init(time: 10, volume: 2)])
        suite.expect(close(line.map(\.time), [0, 1, 8, 10]) && close(line.map(\.volume), [0, 2, 2, 0]),
                     "a steady sound follows the fades \(line)")

        var document = RecorderEditDocument()
        document.openingFade = 0.5
        document.closingFade = 99
        suite.expect(RecorderEditDocument.decoded(document.encoded()) == document, "fades are kept with the edit")
        suite.expect(document.sanitized(duration: 10).closingFade == 5, "a fade is no longer than five seconds")
        let plain = RecorderEditDocument()
        suite.expect(document.isEdited(duration: 10) && plain.affectsPicture(document) && plain.affectsAudio(document)
                        && !plain.affectsTiming(document),
                     "a fade is an edit that redraws and remixes without rebuilding")
    }

    private static func light(_ frame: Frame?) -> Double {
        frame.map { $0.red + $0.green + $0.blue } ?? -1
    }

    private static func fadedFiles(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-fade-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await makeMaster(in: folder)

        var base = RecorderEditDocument()
        base.backdrop = ""
        base.showsPointer = false
        base.zoomEnabled = false
        base.quality = RecorderSupport.Quality.current.rawValue
        base.openingFade = 0.4
        base.closingFade = 0.4

        var fast = base
        fast.exportSpeed = 2
        fast.openingFade = 0.2
        fast.closingFade = 0.2
        // Parts out of order, so a join's own dip and the closing fade both act on the sound.
        var moved = base
        moved.parts = [part(1.5, 2), part(0, 0.5), part(1, 1.5), part(0.5, 0.7)]
        // Music alone.
        var music = base
        music.keepsSystemAudio = false
        guard let song = await RecorderSoundClip.importing(folder.appendingPathComponent("tones.wav"),
                                                           into: take.folder) else {
            suite.expect(false, "the music is copied in")
            return
        }
        music.sounds = [.music(file: song.file, name: "Tones", length: song.length)]

        for (document, name, length) in [(base, "faded", 2.0), (fast, "faded at 2x", 1.0),
                                         (moved, "faded parts", 1.7), (music, "faded music", 2.0)] {
            let output = folder.appendingPathComponent("\(name).mp4")
            let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: output,
                                                          progress: { _ in })
            suite.expect(failure == nil, "\(name) is saved, got \(String(describing: failure))")
            guard failure == nil else { continue }
            let saved = try await frames(of: output)
            suite.expect(light(saved.first) >= 0 && light(saved.first) < 12,
                         "\(name): the first frame is black, \(light(saved.first))")
            suite.expect(light(saved.last) >= 0 && light(saved.last) < 12,
                         "\(name): the last frame is black, \(light(saved.last))")
            let middle = light(saved.last { $0.time <= length / 2 })
            suite.expect(middle > 150, "\(name): the middle is untouched, \(middle)")
            let rising = light(saved.last { $0.time <= document.openingFade / 2 })
            suite.expect(rising > 30 && rising < 190, "\(name): half way up it is half lit, \(rising)")
            let samples = try await audio(of: output)
            let full = level(samples, around: length * 0.4, width: 0.05)
            suite.expect(full > 0.15, "\(name): the sound is there, \(full)")
            for time in [0.02, length - 0.02] {
                let quiet = level(samples, around: time, width: 0.02) / max(0.000_1, full)
                suite.expect(quiet >= 0 && quiet < 0.2, "\(name): the sound is faded at \(time), \(quiet)")
            }
        }

        // The preview fades by its mix, which the save does not use.
        let mix = RecorderComposition.audioMix(trackIDs: [.system: 1], document: base,
                                               timeMap: base.timeMap(duration: 2))
        for (time, expected) in [(0.0, Float(0)), (0.2, 0.5), (1, 1), (1.8, 0.5)] {
            var from: Float = -1, to: Float = -1, range = CMTimeRange.zero
            let at = CMTime(seconds: time, preferredTimescale: 48_000)
            let found = mix?.inputParameters.first?.getVolumeRamp(for: at, startVolume: &from, endVolume: &to,
                                                                  timeRange: &range) == true
            let share = found ? Float((at - range.start).seconds / range.duration.seconds) : 0
            let volume = from + (to - from) * share
            suite.expect(found && abs(volume - expected) < 0.02, "the preview's sound at \(time) is \(volume)")
        }

        let gif = folder.appendingPathComponent("faded.gif")
        let failure = await RecorderExporter().export(take: take, document: base, output: .gif, to: gif,
                                                      progress: { _ in })
        suite.expect(failure == nil, "a faded GIF is saved")
        if let source = CGImageSourceCreateWithURL(gif as CFURL, nil) {
            let count = CGImageSourceGetCount(source)
            func brightness(_ index: Int) -> Double {
                guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return -1 }
                var pixel = [UInt8](repeating: 0, count: 4)
                pixel.withUnsafeMutableBytes {
                    let context = CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    context?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])
            }
            suite.expect(count == 24, "two seconds at 12 a second are 24 frames, got \(count)")
            suite.expect(brightness(0) >= 0 && brightness(0) < 12, "the GIF starts black, \(brightness(0))")
            suite.expect(brightness(count - 1) >= 0 && brightness(count - 1) < 12,
                         "the GIF ends black, \(brightness(count - 1))")
            suite.expect(brightness(count / 2) > 150, "and is lit between, \(brightness(count / 2))")
        } else {
            suite.expect(false, "the GIF can be read")
        }
    }

    // MARK: - One part's speed

    /// Eight seconds, two of each colour and tone. The middle four seconds at 2x take two, and what follows them moves up.
    private static func onePartFaster(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorder-speed-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = try await makeMaster(in: folder, block: 2)

        var base = RecorderEditDocument()
        base.backdrop = ""
        base.showsPointer = false
        base.zoomEnabled = false
        base.quality = RecorderSupport.Quality.current.rawValue
        guard let split = base.splitting(part: 0, at: 2, duration: 8)?.splitting(part: 1, at: 6, duration: 8),
              let faster = split.speeding(part: 1, to: 2, duration: 8) else {
            suite.expect(false, "the middle of an eight second recording takes a speed of its own")
            return
        }
        suite.expect(faster.parts.map(\.speed) == [1, 2, 1], "only that part changes")
        suite.expect(split.speeding(part: 1, to: 1, duration: 8) == nil && split.speeding(part: 7, to: 2, duration: 8) == nil,
                     "the speed it has, or a part that is not there, is not a step")
        suite.expect(RecorderEditDocument.decoded(faster.encoded()) == faster && split.affectsTiming(faster),
                     "the speed is kept and rebuilds the preview")

        // What the preview plays.
        let map = faster.finishedTimeMap(duration: 8)
        let built = await RecorderComposition.build(from: AVURLAsset(url: take.videoURL), timeMap: map,
                                                    includesAudio: true)
        suite.expectClose(built?.duration.seconds ?? -1, 6, "the preview lasts six seconds", tol: 0.001)
        if let track = try await built?.asset.loadTracks(withMediaType: .video).first {
            let targets = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping.target)
            suite.expect(close(targets.map(\.duration.seconds), [2, 2, 2]),
                         "the four second part takes two in the preview \(targets.map(\.duration.seconds))")
        } else {
            suite.expect(false, "the preview composes")
        }

        // With the whole video at 2x as well, the preview runs at both.
        var both = faster
        both.exportSpeed = 2
        suite.expectClose(both.finishedTimeMap(duration: 8).duration.seconds, 3, "both speeds multiply", tol: 0.001)

        for (document, factor) in [(faster, 1.0), (both, 2.0)] {
            let label = "a faster part, whole video \(factor)x"
            let output = folder.appendingPathComponent("speed-\(factor).mp4")
            let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: output,
                                                          progress: { _ in })
            suite.expect(failure == nil, "\(label) is saved, got \(String(describing: failure))")
            guard failure == nil else { continue }
            suite.expectClose(try await AVURLAsset(url: output).load(.duration).seconds, 6 / factor,
                              "\(label): the file is that long", tol: 1.0 / 60 + 0.001)
            let saved = try await frames(of: output)
            let samples = try await audio(of: output)
            // Red, then the private checkerboard and green at twice the speed, then blue.
            for (time, colour, tone) in [(1.0, "R", 440.0), (2.5, "P", 880), (3.5, "G", 1320), (5.0, "B", 1760)] {
                let frame = saved.last { $0.time <= time / factor }
                suite.expect(frame?.colour == colour, "\(label): \(colour) at \(time / factor), got \(frame?.colour ?? "none")")
                suite.expectClose(pitch(samples, from: (time - 0.2) / factor, to: (time + 0.2) / factor), tone,
                                  "\(label): its own sound at its own pitch at \(time / factor)", tol: 60)
            }
            let blue = saved.first { $0.colour == "B" }?.time ?? -1
            suite.expectClose(blue, 4 / factor, "\(label): the later part's picture starts on time", tol: 1.0 / 60 + 0.001)
            suite.expectClose(pitch(samples, from: 4 / factor - 0.12, to: 4 / factor - 0.04), 1320,
                              "\(label): the sound before it is still the faster part's", tol: 100)
            suite.expectClose(pitch(samples, from: 4 / factor + 0.04, to: 4 / factor + 0.12), 1760,
                              "\(label): and the later part's sound starts with its picture", tol: 100)
        }
    }
}
