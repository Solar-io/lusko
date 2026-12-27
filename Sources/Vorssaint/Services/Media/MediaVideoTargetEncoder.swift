// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import CoreMedia
import Foundation

/// Encodes a video to a chosen file size.
///
/// The resolution mode drives `avconvert`, which only takes presets and so can
/// never aim at a number of megabytes. Reading into a writer can: the bitrate
/// is an explicit setting there, and a bitrate held for a known duration is a
/// file size. Rate control lands near the budget on ordinary footage and far
/// under it on a still screen, so passes are measured and corrected both ways.
/// A crop is the writer filling a differently shaped frame from the middle.
enum MediaVideoTargetEncoder {
    struct Source {
        let asset: AVAsset
        let videoTrack: AVAssetTrack
        let audioTracks: [AVAssetTrack]
        let naturalSize: CGSize
        let preferredTransform: CGAffineTransform
        let frameRate: Double
        /// What the source spends a second on its picture; zero when it does not say.
        var bitRate: Double = 0
        /// The source file's size, for the stretch being encoded; zero when not known.
        var bytes: Int64 = 0
    }

    enum EncodeError: Error {
        case unsupported
        case targetTooSmall
        case cancelled
        case failed(String)
    }

    /// Writes a copy at `targetBytes` or under, and close under whenever the pictures can fill it. Without a target,
    /// one pass at the given resolution and crop. Returns the size of the file it wrote.
    static func encode(source: Source,
                       trim: MediaTrimRange,
                       targetBytes: Int64?,
                       resolution: MediaResolution? = nil,
                       crop: MediaCrop = .original,
                       destination: URL,
                       isCancelled: () -> Bool,
                       progress: (Double) -> Void) throws -> Int64 {
        // Sizes are chosen as the video is shown; the frames are written as they are stored, with the turn beside them.
        let turned = abs(source.preferredTransform.b) == 1 && abs(source.preferredTransform.c) == 1
        func upright(_ size: CGSize) -> CGSize { turned ? CGSize(width: size.height, height: size.width) : size }
        func stored(_ plan: MediaVideoSizePlan) -> MediaVideoSizePlan {
            MediaVideoSizePlan(size: upright(plan.size), videoBitRate: plan.videoBitRate, audioBitRate: plan.audioBitRate)
        }
        let shown = upright(source.naturalSize)

        var reached = 0.0
        /// One pass of several: the bar only ever moves forward.
        func pass(_ plan: MediaVideoSizePlan, to url: URL, share: Double) throws {
            let start = reached, span = (1 - start) * share
            try runPass(source: source, trim: trim, plan: stored(plan), destination: url, isCancelled: isCancelled) {
                progress(start + $0 * span)
            }
            reached = start + span
        }

        guard let targetBytes else {
            try pass(MediaSupport.videoQualityPlan(sourceSize: shown, frameRate: source.frameRate, sourceBitRate: source.bitRate,
                                                   resolution: resolution, crop: crop), to: destination, share: 1)
            return fileSize(destination)
        }

        // A source that already fits has no use for many times its own bits.
        let budget = source.bytes > 0 ? min(targetBytes, max(1_000_000, source.bytes * 3 / 2)) : targetBytes
        let passFile = { (index: Int) in destination.appendingPathExtension("pass\(index).mp4") }
        func planned(_ scale: Double) -> MediaVideoSizePlan? {
            MediaSupport.videoSizePlan(targetBytes: budget, duration: trim.duration, sourceSize: shown,
                                       frameRate: source.frameRate, hasAudio: !source.audioTracks.isEmpty,
                                       scale: scale, resolution: resolution, crop: crop)
        }
        // With no size picked, the rule's is only the least: what a sample really looks like may carry more.
        var sharpest: CGSize?
        if resolution == nil, let least = planned(1) {
            let audio = Double(least.audioBitRate) * trim.duration / 8
            sharpest = try sharpestSize(source: source, trim: trim, least: least, full: crop.size(in: shown), stored: stored,
                                        room: Double(targetBytes) - audio,
                                        sample: destination.appendingPathExtension("sample.mp4"), isCancelled: isCancelled)
        }
        func search(_ size: CGSize?) throws -> (output: URL, plan: MediaVideoSizePlan)? {
            try MediaSupport.fitVideo(
            targetBytes: targetBytes,
            goalBytes: source.bytes > 0 ? source.bytes : nil,
            plan: { scale in
                guard let plan = planned(scale) else { return nil }
                return size.map { MediaVideoSizePlan(size: $0, videoBitRate: plan.videoBitRate, audioBitRate: plan.audioBitRate) }
                    ?? plan
            },
            encode: { plan, index in
                let url = passFile(index)
                do { try pass(plan, to: url, share: 0.6) } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                return (url, fileSize(url))
            },
            discard: { try? FileManager.default.removeItem(at: $0) })
        }
        var found = try search(sharpest)
        // A size the encoder cannot keep within the limit at any rate gives way to the rule's.
        if found == nil, sharpest != nil { found = try search(nil) }
        guard let found else { throw EncodeError.targetTooSmall }
        try? FileManager.default.removeItem(at: destination)
        do { try FileManager.default.moveItem(at: found.output, to: destination) } catch {
            throw EncodeError.failed(error.localizedDescription)
        }
        return fileSize(destination)
    }

    /// The size, from the rule's up to the whole picture, whose sample looks most like the source at this bitrate.
    /// A screen full of text stays readable at its own size on a fraction of the bits a camera's picture needs, so no
    /// fixed rule fits both. A size whose sample already spends more than `room` allows over the whole length is out:
    /// the encoder has a floor under what a large picture costs. Nil when the rule already keeps every pixel, or
    /// nothing could be measured.
    private static func sharpestSize(source: Source, trim: MediaTrimRange, least: MediaVideoSizePlan, full: CGSize,
                                     stored: (MediaVideoSizePlan) -> MediaVideoSizePlan, room: Double, sample: URL,
                                     isCancelled: () -> Bool) throws -> CGSize? {
        guard least.size.width < full.width else { return nil }
        let between = MediaResolution.allCases.map { $0.size(for: full) }
            .filter { $0.width > least.size.width * 1.15 && $0.width < full.width }
        let sizes = [full] + between + [least.size]
        let length = min(trim.duration, 8)
        let stretch = MediaTrimRange(start: trim.start + (trim.duration - length) / 2, end: trim.start + (trim.duration + length) / 2)
        let silent = Source(asset: source.asset, videoTrack: source.videoTrack, audioTracks: [], naturalSize: source.naturalSize,
                            preferredTransform: source.preferredTransform, frameRate: source.frameRate)
        defer { try? FileManager.default.removeItem(at: sample) }
        let times = [0.2, 0.5, 0.8].map { $0 * length }
        let originals = times.compactMap { frame(of: source.asset, at: stretch.start + $0) }
        guard originals.count == times.count else { return nil }
        let cropped = stored(MediaVideoSizePlan(size: full, videoBitRate: 0, audioBitRate: 0)).size
        let references = originals.map { luma($0, cropping: cropped) }

        var best: (size: CGSize, score: Double)?
        // Largest first, and a smaller one has to look clearly better to win.
        for size in sizes {
            let plan = MediaVideoSizePlan(size: size, videoBitRate: least.videoBitRate, audioBitRate: 0)
            try runPass(source: silent, trim: stretch, plan: stored(plan), destination: sample, isCancelled: isCancelled) { _ in }
            guard Double(fileSize(sample)) * trim.duration / length <= room else { continue }
            let copy = AVURLAsset(url: sample)
            var error = 0.0, measured = 0
            for (time, reference) in zip(times, references) {
                guard let image = frame(of: copy, at: time) else { continue }
                error += meanSquaredError(reference, luma(image, cropping: cropped))
                measured += 1
            }
            guard measured == times.count else { continue }
            let score = 10 * log10(255 * 255 / max(0.01, error / Double(measured)))
            if score > (best?.score ?? -.infinity) + 0.5 { best = (size, score) }
        }
        return best?.size
    }

    /// A frame as it is stored, without the track's turn.
    private static func frame(of asset: AVAsset, at seconds: Double) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    }

    /// The brightness of `image`, stretched so that its middle `size` is what is returned.
    private static func luma(_ image: CGImage, cropping size: CGSize) -> [UInt8] {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: max(0, width * height))
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .high
            // A smaller copy is already cut to its shape; the source is cut here, the same way.
            let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
            let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            context.draw(image, in: CGRect(x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2,
                                           width: drawn.width, height: drawn.height))
        }
        return pixels
    }

    private static func meanSquaredError(_ first: [UInt8], _ second: [UInt8]) -> Double {
        var sum = 0
        for index in stride(from: 0, to: min(first.count, second.count), by: 3) {
            let difference = Int(first[index]) - Int(second[index])
            sum += difference * difference
        }
        return Double(sum) / Double(max(1, min(first.count, second.count) / 3))
    }

    private static func runPass(source: Source,
                                trim: MediaTrimRange,
                                plan: MediaVideoSizePlan,
                                destination: URL,
                                isCancelled: () -> Bool,
                                progress: (Double) -> Void) throws {
        try? FileManager.default.removeItem(at: destination)
        guard let reader = try? AVAssetReader(asset: source.asset),
              let writer = try? AVAssetWriter(outputURL: destination, fileType: .mp4)
        else { throw EncodeError.unsupported }

        let start = CMTime(seconds: trim.start, preferredTimescale: 600)
        reader.timeRange = CMTimeRange(start: start,
                                       duration: CMTime(seconds: trim.duration, preferredTimescale: 600))
        // A file that exists to be uploaded is read from the front.
        writer.shouldOptimizeForNetworkUse = true

        let videoOutput = AVAssetReaderTrackOutput(track: source.videoTrack, outputSettings: [
            // The encoder's own layout: going through RGB made a 4K pass far slower.
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw EncodeError.unsupported }
        reader.add(videoOutput)

        // LUSKO: the sound is decoded apart from the reader, which would make an audio queue (see LuskoConvertPCM).
        var audio: LuskoConvertPCM?
        if !source.audioTracks.isEmpty {
            do {
                audio = try LuskoConvertPCM(asset: source.asset, tracks: source.audioTracks, sampleRate: 48_000,
                                            channels: 2, start: trim.start, duration: trim.duration,
                                            isCancelled: isCancelled)
            } catch LuskoConvertFailure.cancelled {
                throw EncodeError.cancelled
            }
        }
        var audioFrames = 0
        func nextAudio() throws -> CMSampleBuffer? {
            guard let pcm = try audio?.next() else { return nil }
            defer { audioFrames += Int(pcm.frameLength) }
            return try LuskoConvertPCM.sampleBuffer(pcm, start: start, frame: audioFrames)
        }

        let settings = videoSettings(plan: plan, frameRate: source.frameRate)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw EncodeError.unsupported
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = false
        // The frames are encoded at their natural orientation and the rotation
        // travels as metadata, so a portrait source stays portrait.
        videoInput.transform = source.preferredTransform
        guard writer.canAdd(videoInput) else { throw EncodeError.unsupported }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audio != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: plan.audioBitRate,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard reader.startReading(), writer.startWriting() else {
            throw EncodeError.failed(writer.error?.localizedDescription ?? "Encoder unavailable.")
        }
        writer.startSession(atSourceTime: start)

        let expectedFrames = max(1, Int((trim.duration * max(1, source.frameRate)).rounded()))
        var appendedFrames = 0
        var pendingVideo = videoOutput.copyNextSampleBuffer()
        var pendingAudio = try nextAudio()
        // LUSKO: an input is told it is finished as soon as its track runs out. The writer holds one input back until the
        // other catches up, so a track that ended without saying so left this loop waiting for ever.
        var videoEnded = false, audioEnded = false
        func finishEnded() {
            if pendingVideo == nil, !videoEnded {
                videoEnded = true
                videoInput.markAsFinished()
            }
            if pendingAudio == nil, !audioEnded {
                audioEnded = true
                audioInput?.markAsFinished()
            }
        }
        finishEnded()

        // Both tracks are drained by whichever holds the earlier sample, so the
        // writer receives them interleaved the way it would from a live source.
        // It answers by holding one input back while it waits on the other,
        // which is why a pass never waits on the input it would have preferred:
        // it hands the sample to whichever input can take one.
        while pendingVideo != nil || pendingAudio != nil {
            if isCancelled() {
                reader.cancelReading()
                writer.cancelWriting()
                throw EncodeError.cancelled
            }
            let videoTime = pendingVideo.map { CMSampleBufferGetPresentationTimeStamp($0) }
            let audioTime = pendingAudio.map { CMSampleBufferGetPresentationTimeStamp($0) }
            let prefersVideo: Bool
            switch (videoTime, audioTime) {
            case let (video?, audio?): prefersVideo = video <= audio
            case (_?, nil): prefersVideo = true
            default: prefersVideo = false
            }
            let takesVideo = pendingVideo != nil && videoInput.isReadyForMoreMediaData
            let takesAudio = pendingAudio != nil && audioInput?.isReadyForMoreMediaData == true

            if takesVideo, prefersVideo || !takesAudio, let buffer = pendingVideo {
                guard videoInput.append(buffer) else { throw writeFailure(writer) }
                appendedFrames += 1
                progress(min(0.99, Double(appendedFrames) / Double(expectedFrames)))
                pendingVideo = videoOutput.copyNextSampleBuffer()
                finishEnded()
            } else if takesAudio, let input = audioInput, let buffer = pendingAudio {
                guard input.append(buffer) else { throw writeFailure(writer) }
                pendingAudio = try nextAudio()
                finishEnded()
            } else if pendingAudio != nil, audioInput == nil {
                // The audio track was read but the writer refused an input for
                // it, so the samples are dropped instead of piling up.
                pendingAudio = nil
            } else {
                guard writer.status == .writing else { throw writeFailure(writer) }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }

        finishEnded()
        guard reader.status != .failed else {
            writer.cancelWriting()
            throw EncodeError.failed(reader.error?.localizedDescription ?? "Video could not be read.")
        }

        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        while semaphore.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            if isCancelled() {
                writer.cancelWriting()
                throw EncodeError.cancelled
            }
        }
        guard writer.status == .completed else { throw writeFailure(writer) }
    }

    private static func writeFailure(_ writer: AVAssetWriter) -> EncodeError {
        .failed(writer.error?.localizedDescription ?? "Video could not be encoded.")
    }

    private static func videoSettings(plan: MediaVideoSizePlan, frameRate: Double) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(plan.size.width),
            AVVideoHeightKey: Int(plan.size.height),
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitRate,
                AVVideoExpectedSourceFrameRateKey: Int(MediaSupport.sanitizedFPS(frameRate,
                                                                                fallback: 30,
                                                                                maxFPS: 60)),
                AVVideoMaxKeyFrameIntervalDurationKey: 4,
                AVVideoAllowFrameReorderingKey: true,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
    }

    private static func fileSize(_ url: URL) -> Int64 {
        // LUSKO: not `resourceValues`, which keeps the first answer on a queue with no run loop.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
