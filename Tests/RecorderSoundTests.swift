// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AVFoundation
import Foundation

/// Music, voice-over and volume above 100% in the video editor: what an older saved edit opens as, the volume line, and what
/// is really heard in saved files. Every sound here is its own pure tone, so each can be measured on its own.
enum RecorderSoundTests {
    private typealias Fixtures = RecorderVideoEditTests

    private static let talk = 1500.0
    private static let tune = 440.0
    private static let spoken = 2500.0

    static func run(_ suite: TestSuite) {
        documents(suite)
        envelope(suite)
        speech(suite)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { try await files(suite) } catch { suite.expect(false, "sound fixtures failed: \(error)") }
            done.signal()
        }
        suite.expect(done.wait(timeout: .now() + 600) == .success, "sound exports finish within their deadline")
    }

    // MARK: - Saved edits

    private static func documents(_ suite: TestSuite) {
        let old = RecorderEditDocument.decoded(Data(#"{"trimStart":1,"trimEnd":6,"microphoneGain":0.5,"backdrop":""}"#.utf8))
        suite.expect(old.sounds.isEmpty && old.trimStart == 1 && old.trimEnd == 6 && old.microphoneGain == 0.5,
                     "an edit saved before sound opens unchanged")

        var document = RecorderEditDocument()
        let plain = document
        document.sounds = [.music(file: "sound-AB12.mp3", name: "Song", length: 30)]
        suite.expect(document.isEdited(duration: 8), "music alone is an edit")
        suite.expect(document.placesSoundsDifferently(plain) && document.affectsAudio(plain), "adding rebuilds")
        suite.expect(!document.affectsTiming(plain) && !document.affectsPicture(plain), "and changes neither timing nor picture")
        var quieter = document
        quieter.sounds[0].gain = 0.2
        quieter.sounds[0].fadeOut = 4
        suite.expect(quieter.affectsAudio(document) && !quieter.placesSoundsDifferently(document), "volume and fades only remix")
        suite.expect(RecorderEditDocument.decoded(document.encoded()).sounds == document.sounds, "sounds are saved and read back")

        var wild = RecorderEditDocument()
        wild.systemAudioGain = 3
        wild.sounds = [.music(file: "../song.mp3", name: "", length: 3), .music(file: "/etc/sound-a.mp3", name: "", length: 3),
                       .music(file: "sound-a.txt", name: "", length: 3), .voice(file: "sound-ok.m4a", at: -2, length: 3)]
        wild.sounds[3].gain = 9
        let clean = wild.sanitized(duration: 8)
        suite.expect(clean.sounds.map(\.file) == ["sound-ok.m4a"], "only the take's own sound files survive")
        suite.expect(clean.sounds.first?.gain == 2 && clean.sounds.first?.start == 0, "values are held in range")
        suite.expect(clean.systemAudioGain == 2, "volume goes to 200% and no further")
    }

    // MARK: - The volume line

    private static func level(_ points: [RecorderSoundEnvelope.Point], at time: Double) -> Double {
        guard let next = points.firstIndex(where: { $0.time >= time }) else { return points.last?.volume ?? 0 }
        guard next > 0 else { return points[0].volume }
        let from = points[next - 1], to = points[next]
        return from.volume + (to.volume - from.volume) * (time - from.time) / (to.time - from.time)
    }

    private static func envelope(_ suite: TestSuite) {
        let points = RecorderSoundEnvelope.points(gain: 0.8, fadeIn: 1, fadeOut: 2, start: 0, length: 10, speech: [4...5])
        for (time, volume) in [(0.0, 0.0), (0.5, 0.4), (2, 0.8), (3.75, 0.8), (4, 0.2), (5, 0.2), (5.25, 0.5), (5.5, 0.8),
                               (8, 0.8), (9, 0.4), (10, 0)] {
            suite.expectClose(level(points, at: time), volume, "volume at \(time)", tol: 0.001)
        }
        suite.expect(zip(points, points.dropFirst()).allSatisfy { $0.time < $1.time }, "ramps never overlap")
        let close = RecorderSoundEnvelope.points(gain: 1, fadeIn: 0, fadeOut: 0, start: 0, length: 10, speech: [2...3, 3.5...4])
        suite.expectClose(level(close, at: 3.25), 0.25, "music stays down through a short pause", tol: 0.001)
        let short = RecorderSoundEnvelope.points(gain: 1, fadeIn: 3, fadeOut: 3, start: 5, length: 2, speech: [])
        suite.expectClose(level(short, at: 6), 1, "fades longer than the sound share it", tol: 0.001)
        suite.expectClose(level(short, at: 5.5), 0.5, "halfway up", tol: 0.001)

        var document = RecorderEditDocument(cuts: [RecorderTimeline.Cut(start: 1, end: 4)])
        let map = document.timeMap(duration: 8, speed: 2)
        suite.expectClose(RecorderSoundEnvelope.outputStart(pinnedTo: 6, in: map) ?? -1, 1.5,
                          "a voice-over follows its picture through a cut and 2x", tol: 0.001)
        suite.expectClose(RecorderSoundEnvelope.outputStart(pinnedTo: 2, in: map) ?? -1, 0.5,
                          "one whose moment was cut starts at the next kept moment", tol: 0.001)
        document.cuts = [RecorderTimeline.Cut(start: 5, end: 8)]
        suite.expect(RecorderSoundEnvelope.outputStart(pinnedTo: 6, in: document.timeMap(duration: 8)) == nil,
                     "with nothing kept after it, it is not heard")
    }

    private static func speech(_ suite: TestSuite) {
        var levels = [Float](repeating: 0.001, count: 100)
        for index in 20..<40 { levels[index] = 0.2 }
        for index in 45..<50 { levels[index] = 0.2 }
        levels[80] = 0.5
        let found = RecorderSoundEnvelope.speech(levels: levels, window: 0.05)
        suite.expect(found.count == 1, "a breath is bridged and a knock is dropped, got \(found)")
        suite.expectClose(found.first?.lowerBound ?? -1, 1, "talk starts", tol: 0.001)
        suite.expectClose(found.first?.upperBound ?? -1, 2.5, "talk ends", tol: 0.001)
    }

    // MARK: - Saved files

    private static func files(_ suite: TestSuite) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // Eight seconds of picture with "talking" from the second to the fourth.
        let silent = try await Fixtures.makeMovie(.init(name: "picture.mov", fileType: .mov, width: 320, height: 240,
                                                        fps: 30, frames: 240, audio: false), in: folder)
        let voiceTrack = folder.appendingPathComponent("talk.wav")
        try tone(talk, amplitude: 0.2, seconds: 8, during: 2...4, to: voiceTrack)
        let clip = folder.appendingPathComponent("clip.mov")
        try await join(silent, voiceTrack, to: clip)
        let take = try Fixtures.importedTake(of: clip, in: folder)

        let song = folder.appendingPathComponent("song.wav")
        try tone(tune, amplitude: 0.4, seconds: 20, during: 0...20, to: song)
        guard let music = await RecorderSoundClip.importing(song, into: take.folder) else {
            suite.expect(false, "music is copied into the take")
            return
        }
        suite.expectClose(music.length, 20, "its length is read", tol: 0.01)
        suite.expect(FileManager.default.fileExists(atPath: song.path), "the original stays where it was")
        let notSound = folder.appendingPathComponent("notes.wav")
        try Data("not a sound".utf8).write(to: notSound)
        let refused = await RecorderSoundClip.importing(notSound, into: take.folder)
        suite.expect(refused == nil, "a file with no sound is refused")

        var document = RecorderEditDocument(exportSpeed: 2, showsPointer: false, zoomEnabled: false)
        var clipped = RecorderSoundClip.music(file: music.file, name: "Song", length: music.length)
        clipped.gain = 0.5
        clipped.fadeIn = 0.5
        clipped.fadeOut = 0.5
        document.sounds = [clipped]
        // As a kept video is: written beside the take and read back.
        try document.encoded()?.write(to: take.editURL)
        document = RecorderEditDocument.decoded(try Data(contentsOf: take.editURL))

        func save(_ name: String, _ change: (inout RecorderEditDocument) -> Void = { _ in }) async throws -> Heard {
            var edited = document
            change(&edited)
            let url = folder.appendingPathComponent(name)
            let failure = await Fixtures.export(take, edited, to: url)
            suite.expect(failure == nil, "\(name) saves, got \(String(describing: failure))")
            return try await Heard(url)
        }

        let mixed = try await save("music.mp4")
        suite.expectClose(mixed.videoSeconds, 4, "eight seconds at 2x are four", tol: 0.05)
        suite.expectClose(mixed.seconds, 4, "the music stops with the video", tol: 0.06)
        let full = mixed.level(tune, at: 0.7)
        suite.expectClose(full, 0.2, "music plays at half its own level", tol: 0.03)
        suite.expect(mixed.level(tune, at: 0.02) < full * 0.3, "it fades in, got \(mixed.level(tune, at: 0.02))")
        suite.expectClose(mixed.level(tune, at: 1.45), 0.05, "it drops under speech", tol: 0.02)
        suite.expectClose(mixed.level(tune, at: 3), 0.2, "and comes back", tol: 0.03)
        suite.expect(mixed.level(tune, at: 3.88) < full * 0.4, "it fades out at the end, got \(mixed.level(tune, at: 3.88))")
        suite.expect(mixed.level(tune * 2, at: 3) < 0.02, "its pitch is not doubled by 2x")
        suite.expect(mixed.level(talk, at: 1.45) > 0.12, "the speech keeps its pitch, got \(mixed.level(talk, at: 1.45))")

        let unmuted = try await save("talk.mp4") { $0.sounds = [] }
        let loud = try await save("double.mp4") {
            $0.sounds = []
            $0.systemAudioGain = 2
        }
        suite.expectClose(loud.level(talk, at: 1.45) / max(0.001, unmuted.level(talk, at: 1.45)), 2,
                          "200% is twice as loud", tol: 0.15)

        let muted = try await save("muted.mp4") { $0.keepsSystemAudio = false }
        suite.expectClose(muted.level(tune, at: 1.45), 0.2, "muted speech does not lower the music", tol: 0.03)
        suite.expect(muted.level(talk, at: 1.45) < 0.02, "and is not heard")

        // A voice-over pinned to a moment that is then cut out.
        let spokenFile = take.folder.appendingPathComponent("sound-voice.wav")
        try tone(spoken, amplitude: 0.3, seconds: 1, during: 0...1, to: spokenFile)
        let voiced = try await save("voice.mp4") {
            $0.exportSpeed = 1
            $0.cuts = [RecorderTimeline.Cut(start: 1, end: 5)]
            $0.keepsSystemAudio = false
            $0.sounds = [.voice(file: "sound-voice.wav", at: 2, length: 1)]
        }
        suite.expectClose(voiced.videoSeconds, 4, "four seconds are left", tol: 0.05)
        suite.expect(voiced.level(spoken, at: 0.5) < 0.02 && voiced.level(spoken, at: 2.2) < 0.02, "silent before and after")
        suite.expectClose(voiced.level(spoken, at: 1.45), 0.3, "it is heard from the next kept moment", tol: 0.05)

        var gone = document
        gone.sounds = [.music(file: "sound-gone.wav", name: "", length: 3)]
        let target = folder.appendingPathComponent("gone.mp4")
        let failure = await Fixtures.export(take, gone, to: target)
        suite.expect(failure == .readFailed && !FileManager.default.fileExists(atPath: target.path),
                     "a video is not saved without its music, got \(String(describing: failure))")
    }

    /// A saved file's sound, mixed to one channel on the file's own clock.
    private struct Heard {
        var samples: [Float] = []
        var seconds = 0.0
        var videoSeconds = 0.0

        init(_ url: URL) async throws {
            let asset = AVURLAsset(url: url)
            videoSeconds = try await asset.loadTracks(withMediaType: .video)[0].load(.timeRange).duration.seconds
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return }
            seconds = try await track.load(.timeRange).duration.seconds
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

        /// The height of one tone over the tenth of a second from `time`.
        func level(_ frequency: Double, at time: Double) -> Double {
            let first = Int(time * 48_000), count = 4_800
            guard first + count <= samples.count else { return -1 }
            var real = 0.0, imaginary = 0.0
            for index in 0..<count {
                let angle = 2 * Double.pi * frequency * Double(index) / 48_000
                real += Double(samples[first + index]) * cos(angle)
                imaginary += Double(samples[first + index]) * sin(angle)
            }
            return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(count)
        }
    }

    private enum FixtureFailure: Error { case write }

    private static func tone(_ frequency: Double, amplitude: Float, seconds: Double, during: ClosedRange<Double>,
                             to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ])
        let frames = AVAudioFrameCount(seconds * 48_000)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let data = buffer.floatChannelData else { throw FixtureFailure.write }
        buffer.frameLength = frames
        for index in 0..<Int(frames) {
            let time = Double(index) / 48_000
            data[0][index] = during.contains(time) ? amplitude * Float(sin(2 * Double.pi * frequency * time)) : 0
        }
        try file.write(from: buffer)
    }

    private static func join(_ picture: URL, _ sound: URL, to url: URL) async throws {
        let composition = AVMutableComposition()
        for (source, type) in [(picture, AVMediaType.video), (sound, .audio)] {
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
