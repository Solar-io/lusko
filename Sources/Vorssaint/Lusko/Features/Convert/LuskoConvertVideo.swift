// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Video. What macOS reads goes through Media tools' own `MediaService` (avconvert, the target-size encoder and the GIF
// writer); WebM, and containers macOS does not read, go to ffmpeg, with the same size plan. TEST-LINKED.

import Combine
import Foundation

extension LuskoConvertEngine {
    static let gifFramesPerSecond = 12.0
    static let gifWidth = 640

    func video(_ job: LuskoConvertJob, _ run: LuskoConvertRun) throws -> Made {
        let ext = job.source.pathExtension.lowercased()
        let native = !LuskoConvertKind.ffmpegOnlyExtensions.contains(ext)
        if job.format == .webm || !native { return try videoByFFmpeg(job, run) }
        do {
            return try videoByMacOS(job, run)
        } catch let failure as LuskoConvertFailure {
            // An MP4 can hold what macOS does not read, and ffmpeg's encoder squeezes harder than the Mac's.
            guard ffmpeg != nil, failure == .unreadable || failure == .cannotFit else { throw failure }
            return try videoByFFmpeg(job, run)
        }
    }

    private func videoByMacOS(_ job: LuskoConvertJob, _ run: LuskoConvertRun) throws -> Made {
        let out = run.file(job.format.fileExtension)
        let sizing: MediaSizingMode = job.limit == nil ? .resolution : .targetSize
        let target = Int64(job.limit ?? 0)
        if job.format == .animatedGIF {
            // Where the picture ends, not the file: sound often runs on, and there is nothing to draw there.
            guard let seconds = LuskoConvertMedia.pictureEnd(of: job.source) ?? LuskoConvertMedia.seconds(of: job.source),
                  seconds > 0 else { throw LuskoConvertFailure.unreadable }
            let fps = try Self.gifRate(seconds: seconds)
            try media(run) {
                $0.makeGIF(inputURL: job.source, outputURL: out,
                           options: MediaGIFOptions(start: 0, end: seconds, quality: 0.8, width: Self.gifWidth, fps: fps,
                                                    loops: true, sizing: sizing, targetBytes: target))
            }
        } else {
            try media(run) {
                $0.compressVideo(inputURL: job.source, outputURL: out,
                                 options: MediaVideoOptions(start: 0, end: 0, quality: 0.75, maxDimension: 7680, fps: 30,
                                                            keepAudio: true, codec: .h264, sizing: sizing, targetBytes: target))
            }
        }
        guard job.format != .animatedGIF, let sound = LuskoConvertMedia.sound(of: job.source) else { return (out, []) }
        // `avconvert` keeps the first track as it is. Fitting under a size mixes every track down to stereo.
        let fitted = job.limit != nil
        return (out, LuskoConvertNote.sound(tracks: sound.tracks.count, firstOnly: !fitted, channels: sound.channels,
                                            most: fitted ? 2 : sound.channels))
    }

    /// Twelve a second, fewer for a long clip, and none for one too long to be a GIF at all.
    static func gifRate(seconds: Double) throws -> Double {
        let most = Double(MediaSupport.maximumGIFFrames)
        let rate = min(gifFramesPerSecond, (most / seconds).rounded(.down))
        guard rate >= MediaSupport.minimumTargetGIFFPS else {
            throw LuskoConvertFailure.gifTooLong(seconds: Int(most / MediaSupport.minimumTargetGIFFPS))
        }
        return rate
    }

    /// Runs one `MediaService` job and waits for its answer, which arrives on a queue of this job's own.
    private func media(_ run: LuskoConvertRun, start: (MediaService) -> Void) throws {
        let answers = DispatchQueue(label: "cloud.noet.lusko.convert.media")
        let service = MediaService(replacesExistingOutputs: false, publishQueue: answers)
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var end: MediaServiceState?
        var heard = Date()
        let watching = service.$state.sink { state in
            lock.withLock { heard = Date() }
            switch state {
            case .running(let progress, _): run.progress(progress)
            case .completed, .failed, .cancelled:
                if lock.withLock({ () -> Bool in
                    guard end == nil else { return false }
                    end = state
                    return true
                }) { done.signal() }
            case .idle, .ready: break
            }
        }
        defer { watching.cancel() }
        start(service)
        while done.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            if run.isCancelled() {
                service.cancel(immediately: true)
                throw LuskoConvertFailure.cancelled
            }
            if Date().timeIntervalSince(lock.withLock { heard }) > stallSeconds {
                service.cancel(immediately: true)
                throw LuskoConvertFailure.failed("The encoder stopped responding")
            }
        }
        // A cancel asked for while the last step was finishing.
        try run.checkCancelled()
        switch lock.withLock({ end }) {
        case .completed: return
        case .failed(let failure):
            switch failure {
            case .targetTooSmall: throw LuskoConvertFailure.cannotFit
            case .noVideoTrack: throw LuskoConvertFailure.noPicture
            case .gifTooLong(let seconds): throw LuskoConvertFailure.gifTooLong(seconds: Int(seconds))
            case .unsupported: throw LuskoConvertFailure.unreadable
            case .cancelled: throw LuskoConvertFailure.cancelled
            case .failed(let message): throw LuskoConvertFailure.failed(message)
            default: throw LuskoConvertFailure.failed("Video")
            }
        default: throw LuskoConvertFailure.cancelled
        }
    }

    private func videoByFFmpeg(_ job: LuskoConvertJob, _ run: LuskoConvertRun) throws -> Made {
        guard let ffmpeg else { throw LuskoConvertFailure.needsFFmpeg }
        guard let probe = ffmpeg.probe(job.source, isCancelled: run.isCancelled) else {
            try run.checkCancelled()
            throw LuskoConvertFailure.unreadable
        }
        guard probe.hasPicture else { throw LuskoConvertFailure.noPicture }
        let input = LuskoConvertFFmpeg.input(job.source)
        func encode(_ arguments: [String]) throws -> URL {
            let out = run.file(job.format.fileExtension)
            try ffmpeg.run(input + arguments + [out.path], seconds: probe.seconds, progress: run.progress,
                           isCancelled: run.isCancelled, stallSeconds: stallSeconds)
            return out
        }

        if job.format == .animatedGIF {
            var fps = try Self.gifRate(seconds: max(probe.seconds, 0.1))
            var width = min(Self.gifWidth, probe.width)
            for _ in 0..<MediaSupport.maximumTargetGIFPasses {
                let filter = "fps=\(Int(fps)),scale=\(width):-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse"
                let out = try encode(["-an", "-filter_complex", filter, "-loop", "0"])
                guard let limit = job.limit, Self.size(of: out) > limit else { return (out, []) }
                guard let smaller = MediaSupport.gifSizePlan(width: width, fps: fps, actualBytes: Int64(Self.size(of: out)),
                                                             targetBytes: Int64(limit)) else { break }
                (width, fps) = (smaller.width, smaller.fps)
            }
            throw LuskoConvertFailure.cannotFit
        }

        let webm = job.format == .webm
        let video = webm ? ["-c:v", "libvpx-vp9", "-row-mt", "1", "-deadline", "good", "-cpu-used", "3"]
            : ["-c:v", "libx264", "-preset", "medium", "-movflags", "+faststart"]
        // Both codecs want even sides, and 4:2:0 is what everything plays. No place or camera is carried over.
        let common = ["-map", "0:V:0", "-map", "0:a:0?", "-pix_fmt", "yuv420p", "-map_metadata", "-1",
                      "-c:a", webm ? "libopus" : "aac", "-ac", "2"]
        let notes = LuskoConvertNote.sound(tracks: probe.soundTracks, firstOnly: true, channels: probe.channels, most: 2)
        guard let limit = job.limit else {
            let quality = webm ? ["-crf", "32", "-b:v", "0"] : ["-crf", "22"]
            return (try encode(common + video + quality + ["-b:a", "160k", "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]), notes)
        }
        var scale = 1.0
        for _ in 0..<MediaVideoTargetEncoder.maximumPasses {
            guard let plan = MediaSupport.videoSizePlan(targetBytes: Int64(limit), duration: probe.seconds,
                                                        sourceSize: CGSize(width: probe.width, height: probe.height),
                                                        frameRate: probe.frameRate, hasAudio: probe.hasSound, scale: scale)
            else { break }
            let rate = plan.videoBitRate
            let sides = "scale=\(max(2, Int(plan.size.width) / 2 * 2)):\(max(2, Int(plan.size.height) / 2 * 2))"
            let out = try encode(common + video + ["-b:v", "\(rate)", "-maxrate", "\(rate * 6 / 5)", "-bufsize", "\(rate * 2)",
                                                   "-b:a", "\(max(plan.audioBitRate, 32_000))", "-vf", sides])
            guard Self.size(of: out) > limit else { return (out, notes) }
            guard let next = MediaSupport.targetRetryScale(current: scale, actualBytes: Int64(Self.size(of: out)),
                                                           targetBytes: Int64(limit)) else { break }
            scale = next
        }
        throw LuskoConvertFailure.cannotFit
    }
}
