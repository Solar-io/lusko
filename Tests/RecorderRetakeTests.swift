// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import Foundation

/// Fix That Line: which sentences there are, how a take is fitted, what words and captions become, and what is really heard
/// in saved files. The Mac's sound, the voice and the new take are each a tone of their own.
enum RecorderRetakeTests {
    private typealias Fixtures = RecorderVideoEditTests
    private typealias Word = RecorderTranscript.Word

    private static let mac = 440.0
    private static let voice = 1500.0
    private static let redone = 2500.0

    static func run(_ suite: TestSuite) {
        sentences(suite)
        fitting(suite)
        editing(suite)
        words(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                try await rendering(suite)
                try await files(suite)
            } catch { suite.expect(false, "retake fixtures failed: \(error)") }
            done.signal()
        }
        let finished = done.wait(timeout: .now() + 600) == .success
        // A save here has stalled once, in a full run, and never on demand: keep the stacks of the next time.
        suite.expect(finished, "retake exports finish within their deadline\(finished ? "" : "; stacks in \(stacks())")")
    }

    private static func stacks() -> String {
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("retake-stall-\(UUID().uuidString).txt")
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "3", "-file", report.path]
        sample.standardOutput = FileHandle.nullDevice
        do { try sample.run() } catch { return "none (\(error))" }
        sample.waitUntilExit()
        return report.path
    }

    private static let spokenWords = [
        Word(text: "Open", start: 0.5, end: 0.9), Word(text: " the", start: 0.9, end: 1.0), Word(text: " menu.", start: 1.0, end: 1.4),
        Word(text: " Then", start: 2.0, end: 2.6), Word(text: " choose", start: 2.6, end: 3.3), Word(text: " save.", start: 3.3, end: 4.0),
        Word(text: " Done", start: 5.0, end: 5.5), Word(text: " now.", start: 5.5, end: 6.0),
    ]

    private static func sentences(_ suite: TestSuite) {
        let transcript = RecorderTranscript(language: "en", words: spokenWords)
        let all = RecorderRetake.sentences(in: transcript, kept: [0...8])
        suite.expect(all.map(\.text) == ["Open the menu.", "Then choose save.", "Done now."], "sentences, got \(all.map(\.text))")
        suite.expect(all[1].firstWord == 3 && all[1].wordCount == 3 && all[1].start == 2 && all[1].end == 4, "with their words and times")
        let cut = RecorderRetake.sentences(in: transcript, kept: [0...1.5, 4.5...8])
        suite.expect(cut.map(\.text) == ["Open the menu.", "Done now."], "a sentence that was cut out is not offered")

        let slot = RecorderRetake.slot(for: all[1], in: spokenWords, duration: 8)
        suite.expectClose(slot.start, 1.95, "a little before the first word", tol: 0.001)
        suite.expectClose(slot.end, 4.08, "a little after the last", tol: 0.001)
        suite.expectClose(slot.limit, 4.97, "may run on to just before the next word", tol: 0.001)
        let last = RecorderRetake.slot(for: all[2], in: spokenWords, duration: 6)
        suite.expect(last.end == 6 && last.limit == 6, "never past the end of the recording")
    }

    private static func fitting(_ suite: TestSuite) {
        let slot = RecorderRetake.Slot(start: 2, end: 4, limit: 5)
        func fit(_ spoken: ClosedRange<Double>) -> RecorderRetake.Fit {
            RecorderRetake.fit(spoken: spoken, sentenceStart: 2.05, slot: slot)
        }
        if case .fits(let from, let take, let speed, let length) = fit(0.6...1.6) {
            suite.expectClose(from, 0.55, "starts as far in as the old words did", tol: 0.001)
            suite.expectClose(take, 1.1, "to just after the last sound", tol: 0.001)
            suite.expect(speed == 1 && length == 2, "a short take covers the old line, got \(speed) \(length)")
        } else { suite.expect(false, "a short take fits") }
        if case .fits(_, _, let speed, let length) = fit(0.6...3.1) {
            suite.expect(speed == 1, "into the pause at normal speed")
            suite.expectClose(length, 2.6, "as long as it is", tol: 0.001)
        } else { suite.expect(false, "a take that fits with the pause") }
        if case .fits(_, _, let speed, let length) = fit(0.6...3.8) {
            suite.expectClose(speed, 1.1, "a little long is hurried", tol: 0.001)
            suite.expectClose(length, 3, "into all the room", tol: 0.001)
        } else { suite.expect(false, "a slightly long take is hurried") }
        if case .tooLong(let by) = fit(0.6...4.6) {
            suite.expectClose(by, 1.1, "how much too long", tol: 0.001)
        } else { suite.expect(false, "more than 12% is refused") }
    }

    private static func editing(_ suite: TestSuite) {
        let old = RecorderSoundClip.retake(file: "sound-old.wav", at: 1, length: 4)
        let music = RecorderSoundClip.music(file: "sound-song.mp3", name: "", length: 9)
        let placed = RecorderRetake.placing(.retake(file: "sound-new.wav", at: 2, length: 1), among: [music, old])
        suite.expect(placed.map(\.file) == ["sound-song.mp3", "sound-old.wav", "sound-old.wav", "sound-new.wav"],
                     "a newer take cuts into the older, got \(placed.map(\.file))")
        suite.expect(placed[1].start == 1 && placed[1].length == 1 && placed[2].start == 3 && placed[2].fileStart == 2
                     && placed[2].length == 2 && placed[1].id != placed[2].id, "keeping what lies outside it")

        var document = RecorderEditDocument(cuts: [RecorderTimeline.Cut(start: 2.5, end: 3)])
        let spans = RecorderRetake.spans(of: .retake(file: "sound-a.wav", at: 2, length: 2), in: document.timeMap(duration: 8))
        suite.expect(spans.count == 2 && spans[0].fadesOut && spans[1].fadesIn, "a cut leaves two stretches, got \(spans)")
        suite.expectClose(spans.last?.file ?? -1, 1, "the second starts after what was cut", tol: 0.01)
        suite.expectClose(spans.last?.start ?? -1, 2.5, "where the cut closed up", tol: 0.01)
        document = RecorderEditDocument(parts: [.init(start: 0, end: 3), .init(start: 3, end: 8)])
        let joined = RecorderRetake.spans(of: .retake(file: "sound-a.wav", at: 2, length: 2), in: document.timeMap(duration: 8))
        suite.expect(joined.count == 2 && !joined[0].fadesOut && !joined[1].fadesIn, "a split that runs straight on has no dip")

        document = RecorderEditDocument()
        document.sounds = [.retake(file: "sound-a.wav", at: 2, length: 2)]
        suite.expect(document.isEdited(duration: 8), "a retake is an edit")
        suite.expect(RecorderEditDocument.decoded(document.encoded()).sounds == document.sounds, "and is saved and read back")
        suite.expect(document.sanitized(duration: 8).sounds == document.sounds, "and survives the check on opening")
    }

    private static func words(_ suite: TestSuite) {
        let transcript = RecorderTranscript(language: "en", words: spokenWords)
        var captions = RecorderCaptions()
        captions.lines = transcript.captionLines()
        captions.lines.append(.init(start: 6.5, end: 7.5, editedText: "typed"))
        let said = [Word(text: "Now", start: 0.05, end: 0.5), Word(text: " press", start: 0.5, end: 0.9),
                    Word(text: " the", start: 0.9, end: 1.0), Word(text: " button.", start: 1.0, end: 1.6)]
        let (next, shown) = RecorderRetake.splicing(said, at: 1.95, length: 2.13, into: transcript, captions: captions)
        suite.expect(RecorderTranscript.joined(next.words) == "Open the menu. Now press the button. Done now.",
                     "the new words take the old ones' place, got \(RecorderTranscript.joined(next.words))")
        suite.expectClose(next.words[3].start, 2, "timed from the start of the take", tol: 0.001)
        let cues = RecorderCaptionCue.cues(for: shown, transcript: next, kept: [0...8])
        suite.expect(cues.map(\.text) == ["Open the menu.", "Now press the button.", "Done now.", "typed"],
                     "captions show the new line and keep the others, got \(cues.map(\.text))")
        let none = RecorderRetake.splicing(said, at: 1.95, length: 2.13, into: transcript, captions: RecorderCaptions())
        suite.expect(none.1.lines.isEmpty, "a video without captions gets none")
    }

    // MARK: - Fitting the sound

    private static func tone(_ frequency: Double, amplitude: Float, seconds: Double, during: [ClosedRange<Double>]) -> [Float] {
        (0..<Int(seconds * 48_000)).map { index in
            let time = Double(index) / 48_000
            return during.contains { $0.contains(time) } ? amplitude * Float(sin(2 * Double.pi * frequency * time)) : 0
        }
    }

    private static func rendering(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("retake-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let recording = tone(redone, amplitude: 0.3, seconds: 4, during: [0.6...3.9])
        let spoken = RecorderRetake.spoken(in: recording)
        suite.expectClose(spoken?.lowerBound ?? -1, 0.6, "talking starts", tol: 0.02)
        suite.expectClose(spoken?.upperBound ?? -1, 3.9, "talking ends", tol: 0.02)
        suite.expect(RecorderRetake.spoken(in: [Float](repeating: 0, count: 48_000)) == nil, "a silent recording has no talking")

        let hurried = folder.appendingPathComponent("hurried.wav")
        let made = await RecorderRetake.render(recording, from: 0.55, take: 3.4, speed: 1.1, length: 3, to: hurried)
        let samples = RecorderRetake.samples(of: hurried) ?? []
        suite.expect(made && samples.count == 144_000, "a hurried take is exactly as long as its room, got \(samples.count)")
        var heard = Heard()
        heard.samples = samples
        suite.expectClose(heard.level(redone, at: 1.5), 0.3, "and keeps its pitch", tol: 0.05)

        let short = folder.appendingPathComponent("short.wav")
        var noisy = tone(redone, amplitude: 0.3, seconds: 2, during: [0.6...1])
        for index in noisy.indices { noisy[index] += 0.002 * Float(sin(Double(index) * 0.7)) }
        let filled = await RecorderRetake.render(noisy, from: 0.55, take: 0.5, speed: 1, length: 2, to: short)
        let whole = RecorderRetake.samples(of: short) ?? []
        suite.expect(filled && whole.count == 96_000, "a short take is filled out, got \(whole.count)")
        let tail = whole.suffix(24_000)
        let loudness = (tail.reduce(0) { $0 + $1 * $1 } / Float(max(1, tail.count))).squareRoot()
        suite.expect(loudness > 0.0008 && loudness < 0.003, "with the room's own sound, got \(loudness)")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        suite.expect(left == ["hurried.wav", "short.wav"], "no working files are left, got \(left)")
    }

    // MARK: - Saved files

    private static func files(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("retake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let silent = try await Fixtures.makeMovie(.init(name: "picture.mov", fileType: .mov, width: 320, height: 240,
                                                        fps: 30, frames: 240, audio: false), in: folder)
        func wav(_ name: String, _ samples: [Float]) throws -> URL {
            let url = folder.appendingPathComponent(name)
            guard RecorderRetake.write(samples, to: url) else { throw FixtureFailure.write }
            return url
        }
        // The Mac's sound all the way through, and a voice saying two things.
        let macSound = try wav("mac.wav", tone(mac, amplitude: 0.2, seconds: 8, during: [0...8]))
        let voiceSound = try wav("voice.wav", tone(voice, amplitude: 0.2, seconds: 8, during: [0.5...6]))
        let twoTracks = folder.appendingPathComponent("two.mov")
        try await join(silent, [macSound, voiceSound], to: twoTracks)
        let take = try Fixtures.importedTake(of: twoTracks, in: folder)
        let sources = await RecorderAudioSource.tracks(in: AVURLAsset(url: take.masterURL(named: nil)))
        suite.expect(sources[.system] != nil && sources[.microphone] != nil, "the fixture has both sounds apart")

        // Nothing but tone from end to end: the hardest case for the edges.
        let newFile = "sound-new.wav"
        _ = try wav("sound-new.wav", tone(redone, amplitude: 0.3, seconds: 2, during: [0...2]))
        try FileManager.default.copyItem(at: folder.appendingPathComponent(newFile),
                                         to: take.folder.appendingPathComponent(newFile))

        let before = RecorderEditDocument(showsPointer: false, zoomEnabled: false)
        var after = before
        after.sounds = RecorderRetake.placing(.retake(file: newFile, at: 2, length: 2), among: after.sounds)

        func save(_ name: String, _ document: RecorderEditDocument, of source: RecorderTakeStore.Take) async throws -> Heard {
            let url = folder.appendingPathComponent(name)
            let failure = await Fixtures.export(source, document, to: url)
            suite.expect(failure == nil, "\(name) saves, got \(String(describing: failure))")
            return try await Heard(url)
        }

        let plain = try await save("before.mp4", before, of: take)
        let fixed = try await save("after.mp4", after, of: take)
        for time in [2.05, 2.9, 3.85] {
            suite.expect(fixed.level(voice, at: time) < 0.01, "the old line is gone at \(time), got \(fixed.level(voice, at: time))")
            suite.expectClose(fixed.level(redone, at: time), 0.3, "the new one is heard at \(time)", tol: 0.03)
        }
        for time in [1.0, 1.85, 4.05, 5.5] {
            suite.expectClose(fixed.level(voice, at: time), plain.level(voice, at: time), "the voice stays at \(time)", tol: 0.01)
            suite.expect(fixed.level(redone, at: time) < 0.01, "and the take is not heard at \(time)")
        }
        for time in [0.2, 1.93, 2.0, 2.9, 3.95, 4.03, 6.5] {
            suite.expectClose(fixed.level(mac, at: time), plain.level(mac, at: time), "the Mac's sound is unchanged at \(time)",
                              tol: 0.01)
        }
        // Each edge is a ramp, not a step: halfway down the old voice, halfway up the new, and the other way round at the end.
        for (tone, time, full, name) in [(voice, 1.9875, 0.2, "the voice fades out"), (redone, 2.0125, 0.3, "the take fades in"),
                                         (redone, 3.9875, 0.3, "the take fades out"), (voice, 4.0125, 0.2, "the voice fades in")] {
            let level = fixed.level(tone, at: time - 0.005, over: 0.01)
            suite.expect(level > full * 0.15 && level < full * 0.85, "\(name), got \(level) of \(full)")
        }
        // A step in the wave shows as a jump in its slope far above what these tones have.
        for edge in [2.0, 4.0] {
            let jump = fixed.sharpest(from: edge - 0.06, to: edge + 0.06)
            suite.expect(jump < 0.05, "no click at \(edge), got \(jump)")
        }

        var history = RecorderEditHistory()
        history.record(before)
        suite.expect(history.undo(after) == before && !history.canUndo(before), "one undo takes the take out")

        var faster = after
        faster.parts = [.init(start: 0, end: 8, speed: 2)]
        let quick = try await save("fast.mp4", faster, of: take)
        suite.expect(quick.level(voice, at: 1.45) < 0.01, "at 2x the old line is silent where it now falls")
        suite.expectClose(quick.level(redone, at: 1.45), 0.3, "and the take runs with it, at its pitch", tol: 0.05)
        suite.expect(quick.level(redone, at: 2.2) < 0.01 && quick.level(voice, at: 2.2) > 0.12, "and ends with it")

        var quiet = after
        quiet.keepsMicrophone = false
        let muted = try await save("muted.mp4", quiet, of: take)
        suite.expect(muted.level(redone, at: 2.9) < 0.01 && muted.level(voice, at: 1) < 0.01, "a muted voice mutes its retake")
        suite.expectClose(muted.level(mac, at: 2.9), plain.level(mac, at: 2.9), "not the Mac", tol: 0.01)

        var cut = after
        cut.cuts = [RecorderTimeline.Cut(start: 2.5, end: 3.5)]
        let trimmed = try await save("cut.mp4", cut, of: take)
        suite.expectClose(trimmed.level(redone, at: 2.2), 0.3, "the take plays over what is left of its range", tol: 0.05)
        suite.expectClose(trimmed.level(redone, at: 2.7), 0.3, "on both sides of a cut", tol: 0.05)
        suite.expect(trimmed.level(redone, at: 3.2) < 0.01 && trimmed.level(voice, at: 3.2) > 0.12, "and no further")

        // One mixed track: everything under the line is replaced, which the panel warns of.
        let mixed = folder.appendingPathComponent("one.mov")
        try await join(silent, [voiceSound], to: mixed)
        let single = try Fixtures.importedTake(of: mixed, in: folder)
        try FileManager.default.copyItem(at: folder.appendingPathComponent(newFile),
                                         to: single.folder.appendingPathComponent(newFile))
        let one = try await save("single.mp4", after, of: single)
        suite.expect(one.level(voice, at: 2.9) < 0.01 && one.level(voice, at: 1) > 0.12, "a single track is silent under the take")
        suite.expectClose(one.level(redone, at: 2.9), 0.3, "which is heard", tol: 0.03)
    }

    /// A saved file's sound, mixed to one channel on the file's own clock.
    private struct Heard {
        var samples: [Float] = []

        init() {}

        init(_ url: URL) async throws {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
                AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            ])
            reader.add(output)
            guard reader.startReading() else { throw FixtureFailure.write }
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                _ = values.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                }
                samples += values
            }
        }

        /// The height of one tone over `over` seconds from `time`.
        func level(_ frequency: Double, at time: Double, over: Double = 0.1) -> Double {
            let first = Int(time * 48_000), count = Int(over * 48_000)
            guard first >= 0, first + count <= samples.count else { return -1 }
            var real = 0.0, imaginary = 0.0
            for index in 0..<count {
                let angle = 2 * Double.pi * frequency * Double(index) / 48_000
                real += Double(samples[first + index]) * cos(angle)
                imaginary += Double(samples[first + index]) * sin(angle)
            }
            return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(count)
        }

        /// The largest change of slope between neighbouring samples.
        func sharpest(from: Double, to: Double) -> Float {
            let low = max(1, Int(from * 48_000)), high = min(samples.count - 1, Int(to * 48_000))
            guard low < high else { return .infinity }
            let changes: [Float] = (low..<high).map { index in
                let middle: Float = 2 * samples[index]
                let change: Float = samples[index + 1] - middle + samples[index - 1]
                return abs(change)
            }
            return changes.max() ?? .infinity
        }
    }

    private enum FixtureFailure: Error { case write }

    /// The picture with each sound as a track of its own, in the order given.
    private static func join(_ picture: URL, _ sounds: [URL], to url: URL) async throws {
        let composition = AVMutableComposition()
        for (source, type) in [(picture, AVMediaType.video)] + sounds.map({ ($0, .audio) }) {
            let asset = AVURLAsset(url: source)
            guard let from = try await asset.loadTracks(withMediaType: type).first,
                  let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw FixtureFailure.write }
            try track.insertTimeRange(try await from.load(.timeRange), of: from, at: .zero)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw FixtureFailure.write }
        export.outputURL = url
        export.outputFileType = .mov
        await export.export()
        guard export.status == .completed else { throw FixtureFailure.write }
    }
}
