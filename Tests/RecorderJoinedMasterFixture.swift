// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import CoreMedia

/// Writes a joined master the way the editor did before clips were added without encoding. Saved edits from then name
/// such a file, and have to keep opening.
extension RecorderClipJoin {

    enum Failure: Error, Equatable {
        case noVideo
        case compositionFailed
        case exportFailed
        case cancelled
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
