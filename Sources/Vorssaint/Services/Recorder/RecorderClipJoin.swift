// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import CoreMedia

/// Joins two movies end to end into one new movie.
///
/// Both inputs are only read. The second clip is scaled to fit the first clip's
/// frame, with bars where the shapes differ, and the frame rate of the result is
/// the faster of the two. Its sound follows the picture; a clip with no sound
/// leaves silence for its length.
enum RecorderClipJoin {

    enum Failure: Error, Equatable {
        case noVideo
        case compositionFailed
        case exportFailed
        case cancelled
    }

    /// The frame rate of a joined movie: the faster input, kept between 24 and
    /// 60, and 30 when neither input says what its rate is.
    static func frameRate(for rates: [Double]) -> Int {
        let fastest = rates.filter { $0.isFinite && $0 > 0 }.max() ?? 30
        return min(60, max(24, Int(fastest.rounded())))
    }

    /// Where a clip's picture sits in the joined frame: its own orientation,
    /// then scaled to fit and centred. A clip that already fills the frame is
    /// untouched apart from its orientation.
    static func fitTransform(for geometry: RecorderSupport.VideoGeometry,
                             into frame: CGSize) -> CGAffineTransform {
        guard geometry.size.width > 0, geometry.size.height > 0 else { return .identity }
        let scale = min(frame.width / geometry.size.width, frame.height / geometry.size.height)
        let translateX = (frame.width - geometry.size.width * scale) / 2
        let translateY = (frame.height - geometry.size.height * scale) / 2
        return geometry.transform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: translateX, y: translateY))
    }

    /// Writes `first` followed by `second` to `output`, which must not exist.
    /// Cancelling the task stops the export and leaves no file behind.
    static func join(_ first: URL, _ second: URL, to output: URL) async -> Failure? {
        var clips: [Clip] = []
        for url in [first, second] {
            guard let clip = await Clip(url: url) else { return .noVideo }
            clips.append(clip)
        }
        let frame = RecorderSupport.evenSize(clips[0].geometry.size)
        let rate = frameRate(for: clips.map(\.frameRate))

        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return .compositionFailed }
        let hasAudio = clips.contains { $0.audio != nil }
        let audio = hasAudio
            ? composition.addMutableTrack(withMediaType: .audio,
                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        var instructions: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero
        for clip in clips {
            do {
                try video.insertTimeRange(clip.window, of: clip.video, at: cursor)
            } catch {
                return .compositionFailed
            }
            if let audio, let source = clip.audio {
                let overlap = CMTimeRangeGetIntersection(clip.window, otherRange: clip.audioRange)
                if overlap.isValid, !overlap.isEmpty {
                    let offset = CMTimeSubtract(overlap.start, clip.window.start)
                    try? audio.insertTimeRange(overlap, of: source, at: CMTimeAdd(cursor, offset))
                }
            }

            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(fitTransform(for: clip.geometry, into: frame), at: cursor)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cursor, duration: clip.window.duration)
            instruction.layerInstructions = [layer]
            instructions.append(instruction)
            cursor = CMTimeAdd(cursor, clip.window.duration)
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = frame
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        videoComposition.instructions = instructions

        guard let session = AVAssetExportSession(asset: composition,
                                                 presetName: AVAssetExportPresetHighestQuality)
        else { return .exportFailed }
        session.outputURL = output
        session.outputFileType = .mov
        session.videoComposition = videoComposition
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: output)
            return .cancelled
        }

        nonisolated(unsafe) let exporting = session
        let finished = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                exporting.exportAsynchronously {
                    continuation.resume(returning: exporting.status == .completed)
                }
            }
        } onCancel: {
            exporting.cancelExport()
        }
        guard finished, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: output)
            return Task.isCancelled ? .cancelled : .exportFailed
        }
        return nil
    }

    /// One input, read once: its video and sound tracks and how long it runs.
    private struct Clip {
        /// Held so the tracks stay readable while the composition is built.
        let asset: AVURLAsset
        let video: AVAssetTrack
        let audio: AVAssetTrack?
        let window: CMTimeRange
        let audioRange: CMTimeRange
        let geometry: RecorderSupport.VideoGeometry
        let frameRate: Double

        init?(url: URL) async {
            let asset = AVURLAsset(url: url)
            guard let video = try? await asset.loadTracks(withMediaType: .video).first,
                  let window = try? await video.load(.timeRange),
                  window.duration.isNumeric, window.duration.seconds > 0
            else { return nil }
            let naturalSize = (try? await video.load(.naturalSize)) ?? .zero
            let preferredTransform = (try? await video.load(.preferredTransform)) ?? .identity
            let geometry = RecorderSupport.videoGeometry(naturalSize: naturalSize,
                                                         preferredTransform: preferredTransform)
            guard geometry.size.width > 0, geometry.size.height > 0 else { return nil }
            let audio = try? await asset.loadTracks(withMediaType: .audio).first
            let audioRange = (try? await audio?.load(.timeRange)) ?? .invalid
            self.asset = asset
            self.video = video
            self.audio = audio
            self.window = window
            self.audioRange = audioRange
            self.geometry = geometry
            frameRate = Double((try? await video.load(.nominalFrameRate)) ?? 30)
        }
    }
}
