// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import CoreGraphics
import Foundation

/// Captions: how words become lines, what trim and cuts do to them, what an older saved edit opens as, what the exported file
/// shows, and (when this Mac has the English speech reader) real speech all the way to the exported picture.
enum RecorderCaptionsTests {
    static func run(_ suite: TestSuite) {
        lineBreaking(suite)
        edges(suite)
        trimAndCuts(suite)
        documents(suite)
        wait(suite, "caption export") { try await exported(suite) }
        wait(suite, "spoken clip") { try await spoken(suite) }
    }

    private static func wait(_ suite: TestSuite, _ name: String, _ work: @escaping () async throws -> Void) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await work() } catch { suite.expect(false, "\(name) failed: \(error)") }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 600) == .success, "\(name) finishes within its deadline")
    }

    private typealias Word = RecorderTranscript.Word

    /// Words half a second long, one after the other from `start`.
    private static func words(_ texts: [String], from start: Double, length: Double = 0.5) -> [Word] {
        texts.enumerated().map { order, text in
            Word(text: " " + text, start: start + Double(order) * length, end: start + Double(order + 1) * length)
        }
    }

    private static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

    // MARK: - Lines

    private static func lineBreaking(_ suite: TestSuite) {
        // A sentence end, then a pause of 1.5 s.
        let transcript = RecorderTranscript(language: "en_US", words:
            words(["First", "we", "open."], from: 1) + words(["Then", "we", "wait"], from: 2.6) + words(["and", "go."], from: 5.6))
        let lines = transcript.captionLines()
        suite.expect(lines.map(\.wordCount) == [3, 3, 2], "a sentence end and a pause each break a line, got \(lines.map(\.wordCount))")
        suite.expect(lines.map(\.firstWord) == [0, 3, 6], "each line starts at its first word")
        if lines.count == 3 {
            suite.expect(close(lines[0].start, 1) && close(lines[0].end, 2.6), "a line ends where the next word starts, got \(lines[0].end)")
            suite.expect(close(lines[1].start, 2.6) && close(lines[1].end, 4.5), "a line holds 0.4 s after its last word, got \(lines[1].end)")
            suite.expect(close(lines[2].start, 5.6) && close(lines[2].end, 7.0), "the last line holds 0.4 s, got \(lines[2].end)")
        }

        // Twenty words of seven characters with no punctuation: two rows are 70 characters.
        let long = RecorderTranscript(language: "en_US", words: words(Array(repeating: "seventy", count: 20), from: 0, length: 0.2))
        let parts = long.captionLines()
        suite.expect(parts.map(\.wordCount) == [8, 8, 4], "a line breaks before 70 characters, got \(parts.map(\.wordCount))")

        var commas = Array(repeating: "seventy", count: 12)
        commas[5] = "seventy,"
        let clause = RecorderTranscript(language: "en_US", words: words(commas, from: 0, length: 0.2)).captionLines()
        suite.expect(clause.map(\.wordCount) == [6, 6], "a full line breaks at its comma, got \(clause.map(\.wordCount))")

        let slow = RecorderTranscript(language: "en_US", words: words(["a", "b", "c", "d", "e"], from: 0, length: 1.6)).captionLines()
        suite.expect(slow.map(\.wordCount) == [3, 2], "no line lasts longer than six seconds, got \(slow.map(\.wordCount))")

        suite.expect(RecorderTranscript(language: "en_US", words: []).captionLines().isEmpty, "no words, no lines")
    }

    private static func edges(_ suite: TestSuite) {
        // Loud for 0.00-0.50, quiet 0.50-0.56, loud to 1.0. The engine put the shared edge at 0.45.
        var loudness = [Float](repeating: 0.5, count: 100)
        for index in 50..<56 { loudness[index] = 0 }
        let transcript = RecorderTranscript(language: "en_US", words: [Word(text: "one", start: 0, end: 0.45),
                                                                       Word(text: " two", start: 0.45, end: 1.0)])
        let snapped = transcript.snapped(toQuietIn: loudness, step: 0.01)
        suite.expect(abs(snapped.words[0].end - 0.505) < 0.006, "the edge moves into the quiet, got \(snapped.words[0].end)")
        suite.expect(snapped.words[1].start == snapped.words[0].end, "words that touched still touch")

        let far = RecorderTranscript(language: "en_US", words: [Word(text: "one", start: 0.2, end: 0.8)])
            .snapped(toQuietIn: loudness, step: 0.01)
        suite.expect(abs(far.words[0].start - 0.2) <= 0.12 && abs(far.words[0].end - 0.8) <= 0.12, "an edge moves at most 0.12 s")
    }

    // MARK: - Trim and cuts

    private static func trimAndCuts(_ suite: TestSuite) {
        let transcript = RecorderTranscript(language: "en_US", words:
            words(["one", "two", "three."], from: 1) + words(["four", "five."], from: 4) + words(["six."], from: 7))
        var captions = RecorderCaptions()
        captions.lines = transcript.captionLines()
        func cues(_ start: Double = 0, _ end: Double = 10, _ cuts: [RecorderTimeline.Cut] = []) -> [RecorderCaptionCue] {
            RecorderCaptionCue.cues(for: captions, transcript: transcript,
                                    kept: RecorderTimeline.keptRanges(trim: RecorderSupport.Trim(start: start, end: end),
                                                                      cuts: cuts))
        }
        suite.expect(cues().map(\.text) == ["one two three.", "four five.", "six."], "uncut, every line shows, got \(cues().map(\.text))")
        // "two" is 1.5-2.0.
        suite.expect(cues(0, 10, [.init(start: 1.5, end: 2.0)]).map(\.text) == ["one three.", "four five.", "six."],
                     "a cut removes its words")
        suite.expect(cues(0, 10, [.init(start: 3.5, end: 5.5)]).map(\.text) == ["one two three.", "six."],
                     "a line cut whole is gone")
        suite.expect(cues(4.5, 6).map(\.text) == ["five."], "trim drops the words outside it, got \(cues(4.5, 6).map(\.text))")

        captions.lines[1].editedText = "for five"
        suite.expect(cues(0, 10, [.init(start: 4.0, end: 4.5)]).map(\.text) == ["one two three.", "for five", "six."],
                     "typed text stays when some of its line is cut")
        suite.expect(cues(0, 10, [.init(start: 3.5, end: 5.5)]).count == 2, "typed text goes with a line cut whole")

        captions.lines.append(.init(start: 8, end: 9, editedText: "typed"))
        suite.expect(cues().last?.text == "typed", "a typed line needs no words")
        suite.expect(cues(0, 10, [.init(start: 7.9, end: 9.1)]).last?.text == "six.", "a typed line goes when cut")

        let shown = cues()
        suite.expect(RecorderCaptionCue.index(at: 0.9, in: shown) == nil, "nothing before the first word")
        suite.expect(RecorderCaptionCue.index(at: 1.0, in: shown) == 0, "a line shows from its start")
        suite.expect(RecorderCaptionCue.index(at: 3.0, in: shown) == nil, "nothing in the gap")
        suite.expect(RecorderCaptionCue.index(at: 4.1, in: shown) == 1, "the second line")
    }

    // MARK: - Documents

    private static func documents(_ suite: TestSuite) {
        let old = Data(#"{"trimStart":1.5,"quality":"balanced","texts":[],"cuts":[{"start":2,"end":3}]}"#.utf8)
        let opened = RecorderEditDocument.decoded(old)
        suite.expect(opened.trimStart == 1.5 && opened.cuts.count == 1, "an edit saved before captions still opens")
        suite.expect(opened.captions == RecorderCaptions() && opened.captions.shown, "and has no captions")

        var document = RecorderEditDocument()
        document.captions.lines = [.init(start: 1, end: 2, firstWord: 3, wordCount: 2, editedText: "hi")]
        document.captions.transcript = "words-1.json"
        document.captions.size = .large
        document.captions.place = .top
        document.captions.palette = .yellow
        suite.expect(RecorderEditDocument.decoded(document.encoded()).captions == document.captions, "captions survive saving")
        suite.expect(document.isEdited(duration: 10), "captions are an edit")
        suite.expect(RecorderEditDocument().affectsPicture(document), "captions redraw the preview")
        suite.expect(!RecorderEditDocument().affectsTiming(document), "captions leave the timing alone")

        let odd = Data(#"{"captions":{"size":"huge","lines":[]}}"#.utf8)
        suite.expect(RecorderEditDocument.decoded(odd).captions.size == .medium, "an unknown size falls back")

        document.captions.transcript = "../../words-x.json"
        document.captions.lines.append(.init(start: 50, end: 60))
        let clean = document.sanitized(duration: 10)
        suite.expect(clean.captions.transcript == nil, "a transcript cannot point outside the take")
        suite.expect(clean.captions.lines.count == 1, "a line past the end is dropped")

        for language in [LuskoCaptionStrings.en, LuskoCaptionStrings.de] {
            suite.expect(language.downloadQuestion.contains("%@") && language.unsupported.contains("%@"),
                         "the sentences that name a language have room for it")
        }
    }

    // MARK: - The exported file

    private static func exported(_ suite: TestSuite) async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = RecorderTakeStore.Take(id: UUID(), folder: folder)
        try await blackMovie(seconds: 8, to: take.videoURL)

        let transcript = RecorderTranscript(language: "en_US", words:
            words(["alpha", "beta."], from: 1) + words(["gamma", "delta."], from: 5))
        let name = RecorderTranscript.newFileName()
        try transcript.write(named: name, in: folder)
        var document = RecorderEditDocument(showsPointer: false, zoomEnabled: false)
        document.captions.transcript = name
        document.captions.lines = transcript.captionLines()

        // Lines: 1.0-2.4 and 5.0-6.4.
        let plain = folder.appendingPathComponent("plain.mp4")
        try await export(suite, take, document, to: plain)
        let before = try await ink(plain, at: 0.85)
        let first = try await ink(plain, at: 1.15)
        let between = try await ink(plain, at: 3.5)
        let second = try await ink(plain, at: 5.15)
        suite.expect(before == 0 && between == 0, "no caption between lines, got \(before) and \(between)")
        suite.expect(first > 200 && second > 200, "captions are in the file at their words, got \(first) and \(second)")

        // An edited line shows its typed text.
        var edited = document
        edited.captions.lines[0].editedText = "alpha beta and a good deal more than was said"
        let typed = folder.appendingPathComponent("typed.mp4")
        try await export(suite, take, edited, to: typed)
        let longer = try await ink(typed, at: 1.15)
        suite.expect(longer > first * 2, "the typed line is what the file shows, \(longer) against \(first)")

        // Cutting 0.5-3.0 removes the first line and moves the second 2.5 s earlier.
        var cut = document
        cut.cuts = [.init(start: 0.5, end: 3.0)]
        let shorter = folder.appendingPathComponent("cut.mp4")
        try await export(suite, take, cut, to: shorter)
        var lit: [Double] = []
        for time in [0.3, 0.7, 1.2, 2.35, 2.65] { if try await ink(shorter, at: time) > 0 { lit.append(time) } }
        suite.expect(lit == [2.65], "the cut words are gone and the rest keeps to its words, lit at \(lit)")

        var hidden = document
        hidden.captions.shown = false
        let without = folder.appendingPathComponent("hidden.mp4")
        try await export(suite, take, hidden, to: without)
        let none = try await ink(without, at: 1.15)
        suite.expect(none == 0, "captions switched off are not in the file")
    }

    // MARK: - Real speech

    private static func spoken(_ suite: TestSuite) async throws {
        let language = Locale(identifier: "en_US")
        guard #available(macOS 26.0, *), !TestSuite.isCI, await RecorderTranscriber.readiness(for: language) == .ready else {
            suite.skip("no installed English speech reader on this Mac (needs macOS 26)")
            return
        }
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let speech = folder.appendingPathComponent("speech.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-o", speech.path,
                         "[[slnc 1000]] First we open the settings page. [[slnc 1500]] Then we choose the captions. [[slnc 1500]] Finally, save the video."]
        try say.run()
        say.waitUntilExit()
        let onsets = try onsets(in: speech)
        suite.expect(onsets.count == 3, "the clip has three stretches of speech, got \(onsets)")
        guard onsets.count == 3 else { return }
        let length = try await CMTimeGetSeconds(AVURLAsset(url: speech).load(.duration))

        let silent = folder.appendingPathComponent("black.mov")
        try await blackMovie(seconds: length + 0.5, to: silent)
        let take = RecorderTakeStore.Take(id: UUID(), folder: folder)
        try await join(video: silent, sound: speech, to: take.videoURL)

        let transcript = try await RecorderTranscriber.transcribe(AVURLAsset(url: take.videoURL), language: language)
        let lines = transcript.captionLines()
        suite.expect(lines.count == 3, "three sentences make three lines, got \(lines.map(\.wordCount))")
        guard lines.count == 3 else { return }
        for (line, onset) in zip(lines, onsets) {
            suite.expect(abs(line.start - onset.start) <= 0.2, "a line starts within 0.2 s of its words: \(line.start) against \(onset.start)")
            suite.expect(line.end >= onset.end - 0.2 && line.end <= onset.end + 0.6,
                         "a line leaves after its words: \(line.end) against \(onset.end)")
            print("captions: speech \(onset.start)-\(onset.end), line \(line.start)-\(line.end)")
        }

        let name = RecorderTranscript.newFileName()
        try transcript.write(named: name, in: folder)
        var document = RecorderEditDocument(showsPointer: false, zoomEnabled: false)
        document.captions.transcript = name
        document.captions.lines = lines
        let output = folder.appendingPathComponent("spoken.mp4")
        try await export(suite, take, document, to: output)
        for onset in onsets {
            let early = try await ink(output, at: onset.start - 0.25)
            let there = try await ink(output, at: onset.start + 0.2)
            suite.expect(early == 0 && there > 200,
                         "the exported caption appears with its words at \(onset.start), got \(early) then \(there)")
        }
    }

    /// Where sound starts and stops, taking half a second of quiet as a break.
    private static func onsets(in url: URL) throws -> [(start: Double, end: Double)] {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buffer)
        guard let samples = buffer.floatChannelData?[0] else { return [] }
        let rate = file.processingFormat.sampleRate
        var found: [(start: Double, end: Double)] = []
        for index in 0..<Int(buffer.frameLength) where abs(samples[index]) > 0.02 {
            let time = Double(index) / rate
            if let last = found.last, time - last.end < 0.5 {
                found[found.count - 1].end = time
            } else {
                found.append((time, time))
            }
        }
        return found
    }

    // MARK: - Fixtures

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-captions-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private enum FixtureFailure: Error { case write }

    private static func blackMovie(seconds: Double, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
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
        memset(CVPixelBufferGetBaseAddress(buffer), 0, CVPixelBufferGetDataSize(buffer))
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

    private static func join(video: URL, sound: URL, to url: URL) async throws {
        let composition = AVMutableComposition()
        for (source, type) in [(video, AVMediaType.video), (sound, AVMediaType.audio)] {
            let asset = AVURLAsset(url: source)
            guard let track = try await asset.loadTracks(withMediaType: type).first,
                  let added = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw FixtureFailure.write }
            try added.insertTimeRange(try await track.load(.timeRange), of: track, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw FixtureFailure.write
        }
        session.outputURL = url
        session.outputFileType = .mov
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        guard session.status == .completed else { throw FixtureFailure.write }
    }

    private static func export(_ suite: TestSuite, _ take: RecorderTakeStore.Take,
                               _ document: RecorderEditDocument, to url: URL) async throws {
        let failure = await RecorderExporter().export(take: take, document: document, output: .video, to: url, progress: { _ in })
        suite.expect(failure == nil, "the export finishes, got \(String(describing: failure))")
    }

    /// How many pixels of one frame are lit. The picture is black, so any lit pixel is caption.
    private static func ink(_ url: URL, at seconds: Double) async throws -> Int {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        pixels.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels.reduce(0) { $0 + ($1 > 160 ? 1 : 0) }
    }
}
