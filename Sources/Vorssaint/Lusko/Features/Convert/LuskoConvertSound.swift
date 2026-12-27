// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Sound, from a sound file or out of a video. M4A, WAV, FLAC and AIFF are read and written by macOS; MP3 and Opus, and
// files macOS does not read, go to ffmpeg. TEST-LINKED.

import AVFoundation
import Foundation

enum LuskoConvertMedia {
    /// Waits for AVFoundation's async work, for so long and no longer.
    static func wait<T>(seconds: Double = 60, _ work: @escaping () async throws -> T) throws -> T {
        let done = DispatchSemaphore(value: 0)
        var result: Result<T, Error>?
        Task.detached {
            do { result = .success(try await work()) } catch { result = .failure(error) }
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else {
            throw LuskoConvertFailure.failed("The file took too long to read")
        }
        return try result!.get()
    }

    static func seconds(of url: URL) -> Double? {
        try? wait { try await AVURLAsset(url: url).load(.duration).seconds }
    }

    /// When the last picture ends. Nil without a picture track, or when macOS does not read the file.
    static func pictureEnd(of url: URL) -> Double? {
        let asset = AVURLAsset(url: url)
        let end = try? wait { try await asset.loadTracks(withMediaType: .video).first?.load(.timeRange).end.seconds }
        return end ?? nil
    }

    /// A video's picture, as it is shown.
    struct Picture: Equatable, Sendable {
        var size: CGSize
        var seconds: Double
        var frameRate: Double
        var hasSound: Bool
        var bytes: Int
    }

    /// Nil without a picture track, or when macOS does not read the file.
    static func picture(of url: URL) -> Picture? {
        let asset = AVURLAsset(url: url)
        let found: Picture?? = try? wait {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let natural = try await track.load(.naturalSize), turn = try await track.load(.preferredTransform)
            let shown = CGRect(origin: .zero, size: natural).applying(turn)
            return Picture(size: CGSize(width: abs(shown.width), height: abs(shown.height)),
                           seconds: try await asset.load(.duration).seconds,
                           frameRate: Double(try await track.load(.nominalFrameRate)),
                           hasSound: !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
                           bytes: LuskoConvertEngine.size(of: url))
        }
        return found ?? nil
    }

    struct Sound {
        var asset: AVURLAsset
        var tracks: [AVAssetTrack]
        var seconds: Double
        var sampleRate: Double
        var channels: Int
        /// 16 or 24: what a copy that loses nothing is written with.
        var bits: Int
    }

    /// Nil when macOS does not read the file.
    static func sound(of url: URL) -> Sound? {
        let asset = AVURLAsset(url: url)
        return try? wait {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let seconds = try await asset.load(.duration).seconds
            var sound = Sound(asset: asset, tracks: tracks, seconds: seconds, sampleRate: 44_100, channels: 2, bits: 16)
            if let track = tracks.first, let description = try await track.load(.formatDescriptions).first,
               let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                sound.sampleRate = basic.mSampleRate
                sound.channels = Int(basic.mChannelsPerFrame)
                // Lossless sources say how many bits in one of these two places.
                let flags = basic.mFormatFlags
                let lossless = basic.mFormatID == kAudioFormatFLAC || basic.mFormatID == kAudioFormatAppleLossless
                if basic.mBitsPerChannel > 16 || (lossless && flags >= kAppleLosslessFormatFlag_24BitSourceData) { sound.bits = 24 }
            }
            return sound
        }
    }
}

extension LuskoConvertEngine {
    func sound(_ job: LuskoConvertJob, _ run: LuskoConvertRun) throws -> Made {
        let ext = job.source.pathExtension.lowercased()
        let native = LuskoConvertKind.ffmpegOnlyExtensions.contains(ext) ? nil : LuskoConvertMedia.sound(of: job.source)
        if let native, !job.format.writtenByFFmpeg {
            guard !native.tracks.isEmpty else { throw LuskoConvertFailure.noSound }
            do {
                let made = try encode(job, run, seconds: native.seconds) { rung, out in
                    try writeByMacOS(native, as: job.format, rung: rung, to: out, run)
                }
                // Several tracks are mixed here, so none is lost.
                return (made.0, made.1 + LuskoConvertNote.sound(tracks: native.tracks.count, firstOnly: false,
                                                                channels: native.channels, most: 2))
            } catch let failure as LuskoConvertFailure {
                guard ffmpeg != nil, failure == .unreadable else { throw failure }
            }
        }
        guard let ffmpeg else {
            throw job.format.writtenByFFmpeg || LuskoConvertKind.ffmpegOnlyExtensions.contains(ext)
                ? LuskoConvertFailure.needsFFmpeg : .unreadable
        }
        guard let probe = ffmpeg.probe(job.source, isCancelled: run.isCancelled) else {
            try run.checkCancelled()
            throw LuskoConvertFailure.unreadable
        }
        guard probe.hasSound else { throw LuskoConvertFailure.noSound }
        let made = try encode(job, run, seconds: probe.seconds) { rung, out in
            var arguments = LuskoConvertFFmpeg.input(job.source) + ["-map", "0:a:0", "-vn"]
            // A video says where and with what it was taken; its sound alone must not. A sound file keeps its own tags.
            if LuskoConvertKind.of(job.source) == .video { arguments += ["-map_metadata", "-1"] }
            switch job.format {
            case .mp3: arguments += ["-c:a", "libmp3lame", "-b:a", "\(rung.kilobits)k"]
            case .opus: arguments += ["-c:a", "libopus", "-b:a", "\(rung.kilobits)k"]
            case .m4a: arguments += ["-c:a", "aac", "-b:a", "\(rung.kilobits)k"]
            case .wav: arguments += ["-c:a", "pcm_s\(probe.bits)le"]
            case .aiff: arguments += ["-c:a", "pcm_s\(probe.bits)be"]
            case .flac: arguments += ["-c:a", "flac", "-sample_fmt", probe.bits > 16 ? "s32" : "s16"]
            default: throw LuskoConvertFailure.unsupported
            }
            arguments += ["-ac", "\(min(rung.channels, max(1, probe.channels)))"]
            // Opus runs at its own rate; a copy that loses nothing keeps the source's.
            if job.limit != nil, job.format == .mp3 || job.format == .m4a { arguments += ["-ar", "\(rung.sampleRate)"] }
            try ffmpeg.run(arguments + [out.path], seconds: probe.seconds, progress: run.progress, isCancelled: run.isCancelled,
                           stallSeconds: stallSeconds)
        }
        return (made.0, made.1 + LuskoConvertNote.sound(tracks: probe.soundTracks, firstOnly: true,
                                                        channels: probe.channels, most: 2))
    }

    /// Writes once, or, under a limit, down the bit rates until one fits. A copy that loses nothing has one size.
    private func encode(_ job: LuskoConvertJob, _ run: LuskoConvertRun, seconds: Double,
                        write: (LuskoConvertSoundRung, URL) throws -> Void) throws -> Made {
        let lossy = [.m4a, .mp3, .opus].contains(job.format)
        // With no limit the first rung the encoder takes is the one: AAC refuses the usual rate for an 8, 16 or 22 kHz source.
        let ladder = lossy && job.limit == nil ? LuskoConvertSoundRung.all
            : LuskoConvertSoundRung.ladder(seconds: seconds, limit: lossy ? job.limit : nil)
        var refused: Error?
        for rung in ladder {
            try run.checkCancelled()
            let out = run.file(job.format.fileExtension)
            do { try write(rung, out) } catch let error as LuskoConvertFailure where error == .cancelled {
                throw error
            } catch LuskoConvertFFmpeg.RunError.cancelled {
                throw LuskoConvertFailure.cancelled
            } catch {
                // An encoder can turn a rate down for one kind of source: the next one may do.
                refused = error
                continue
            }
            if let limit = job.limit, Self.size(of: out) > limit { continue }
            let lowered = lossy && rung.kilobits < LuskoConvertSoundRung.usual && job.limit != nil
            return (out, lowered ? [.bitRate(kilobits: rung.kilobits)] : [])
        }
        if let refused, job.limit == nil { throw refused }
        throw LuskoConvertFailure.cannotFit
    }

    private func writeByMacOS(_ sound: LuskoConvertMedia.Sound, as format: LuskoConvertFormat, rung: LuskoConvertSoundRung,
                              to out: URL, _ run: LuskoConvertRun) throws {
        let lossy = format == .m4a
        let channels = max(1, min(sound.channels, lossy ? rung.channels : 2))
        let sampleRate = lossy ? min(sound.sampleRate, Double(rung.sampleRate)) : sound.sampleRate
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch format {
        case .m4a:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            // A mono stream holds less than a stereo one.
            settings[AVEncoderBitRateKey] = min(rung.kilobits, channels == 1 ? 128 : 320) * 1000
        case .wav, .aiff:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = sound.bits
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = format == .aiff
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = sound.bits
        default: throw LuskoConvertFailure.unsupported
        }

        let samples: LuskoConvertPCM
        do {
            samples = try LuskoConvertPCM(asset: sound.asset, tracks: sound.tracks, sampleRate: sampleRate,
                                          channels: channels, isCancelled: run.isCancelled)
        } catch let failure as LuskoConvertFailure {
            throw failure
        } catch {
            throw LuskoConvertFailure.unreadable
        }

        // The file is complete once this goes out of scope.
        let file = try AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: true)
        var frames = 0.0
        while let pcm = try samples.next() {
            try run.checkCancelled()
            try autoreleasepool {
                try file.write(from: pcm)
                frames += Double(pcm.frameLength)
                if sound.seconds > 0 { run.progress(min(0.99, frames / sampleRate / sound.seconds)) }
            }
        }
        guard frames > 0 else { throw LuskoConvertFailure.unreadable }
    }
}
