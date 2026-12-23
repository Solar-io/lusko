// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Draws the frames the Core Image handler cannot: two parts at once in a dissolve, and clips of different sizes. Each
// picture is brought upright into the first clip's frame, drawn by the same composer as every other frame, with its own
// zoom, pointer, colour and blur, and only then mixed. The preview, the export and the GIF all come through here.
// TEST-LINKED.

import AVFoundation
import CoreImage

/// The composition with a video track per lane, and the sound to match.
extension RecorderComposition {
    static func buildLanes(reel: RecorderReel, timeMap: RecorderTimeMap, includesAudio: Bool,
                           sounds: [RecorderSoundClip], soundFolder: URL?) async -> Result? {
        guard !timeMap.segments.isEmpty else { return nil }
        let composition = AVMutableComposition()
        var video: [AVMutableCompositionTrack] = []
        for _ in 0...(timeMap.hasDissolve ? 1 : 0) {
            guard let track = composition.addMutableTrack(withMediaType: .video,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return nil }
            video.append(track)
        }
        var audio: [[RecorderAudioSource: AVMutableCompositionTrack]] = [[:], [:]]
        var ends = [CMTime.zero, CMTime.zero]

        // An empty stretch at the end of a composition is dropped, so a card or a still holds one real frame of the
        // first file, stretched to its length. The compositor draws over it without looking.
        guard let base = reel.sources.first, let baseVideo = base.video else { return nil }
        let frame = CMTimeRange(start: base.videoRange.start,
                                duration: CMTimeMinimum(base.videoRange.duration, CMTime(value: 1, timescale: 30)))

        for segment in timeMap.segments {
            let piece = segment.piece
            let window = CMTimeRange(start: piece.start, duration: piece.length)
            for source in reel.sources {
                let start = CMTime(seconds: source.clip.start, preferredTimescale: 600)
                let span = CMTimeRange(start: start,
                                       duration: CMTime(seconds: source.clip.duration, preferredTimescale: 600))
                let shown = CMTimeRangeGetIntersection(window, otherRange: span)
                guard shown.isValid, shown.duration > .zero else { continue }
                /// Where a moment of the reel inside this part falls in the finished video.
                func finished(_ time: CMTime) -> CMTime {
                    let into = (time - window.start).seconds / piece.speed
                    return segment.outputStart + CMTime(seconds: into, preferredTimescale: 60_000)
                }
                let from = CMTimeMaximum(finished(shown.start), ends[segment.lane])
                let to = shown.end == window.end ? segment.outputStart + segment.outputLength : finished(shown.end)
                guard to > from else { continue }
                // The clip's own clock.
                let local = CMTimeRange(start: shown.start - start + source.videoRange.start, duration: shown.duration)

                func insert(_ range: CMTimeRange, of track: AVAssetTrack, into target: AVMutableCompositionTrack,
                            from: CMTime, to: CMTime) -> Bool {
                    do { try target.insertTimeRange(range, of: track, at: from) } catch { return false }
                    if range.duration != to - from {
                        target.scaleTimeRange(CMTimeRange(start: from, duration: range.duration), toDuration: to - from)
                    }
                    return true
                }
                guard insert(source.video == nil ? frame : local, of: source.video ?? baseVideo,
                             into: video[segment.lane], from: from, to: to) else { return nil }
                ends[segment.lane] = to

                guard includesAudio else { continue }
                for (kind, sound) in source.audio {
                    let heard = CMTimeRangeGetIntersection(local, otherRange: sound.range)
                    guard heard.isValid, heard.duration > .zero else { continue }
                    let track: AVMutableCompositionTrack
                    if let existing = audio[segment.lane][kind] {
                        track = existing
                    } else {
                        guard let added = composition.addMutableTrack(withMediaType: .audio,
                                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
                        else { continue }
                        audio[segment.lane][kind] = added
                        track = added
                    }
                    let lead = (heard.start - local.start).seconds / piece.speed
                    let length = heard.duration.seconds / piece.speed
                    let at = from + CMTime(seconds: lead, preferredTimescale: 60_000)
                    _ = insert(heard, of: sound.track, into: track, from: at,
                               to: CMTimeMinimum(to, at + CMTime(seconds: length, preferredTimescale: 60_000)))
                }
            }
        }
        let end = CMTimeMaximum(ends[0], ends[1])
        guard end > .zero, let first = base.asset else { return nil }
        var added = RecorderSoundTracks()
        if let soundFolder {
            added = await RecorderSoundTracks.insert(sounds, from: soundFolder, into: composition,
                                                     over: CMTimeMinimum(timeMap.duration, end),
                                                     timeMap: timeMap, source: first)
        }
        return Result(asset: composition,
                      audioTrackIDs: audio[0].mapValues(\.trackID),
                      incomingAudioTrackIDs: audio[1].mapValues(\.trackID),
                      duration: timeMap.duration,
                      timeMap: timeMap,
                      sounds: added)
    }
}

/// What one stretch of the finished video is made of. Everything in it is fixed when it is made, and only read while frames are drawn.
final class RecorderCompositorInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    struct Layer {
        let trackID: CMPersistentTrackID
        let segment: RecorderTimeMap.Segment
    }

    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    /// The part on its way out first.
    let layers: [Layer]
    let reel: RecorderReel
    let timeMap: RecorderTimeMap
    /// Nil shows the clips as they are, for drawing an area on them.
    let composer: RecorderComposer?

    init(timeRange: CMTimeRange, layers: [Layer], reel: RecorderReel, timeMap: RecorderTimeMap,
         composer: RecorderComposer?) {
        self.timeRange = timeRange
        self.layers = layers
        self.reel = reel
        self.timeMap = timeMap
        self.composer = composer
        requiredSourceTrackIDs = layers.map { NSNumber(value: $0.trackID) }
    }

    /// One instruction for each stretch between the places a part begins or ends.
    static func instructions(tracks: [CMPersistentTrackID], covering length: CMTime, reel: RecorderReel,
                             timeMap: RecorderTimeMap, composer: RecorderComposer?) -> [RecorderCompositorInstruction] {
        var marks = timeMap.segments.flatMap { [$0.outputStart, $0.outputStart + $0.outputLength] }
        marks.sort { $0 < $1 }
        marks = marks.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        var result: [RecorderCompositorInstruction] = []
        for (index, (from, to)) in zip(marks, marks.dropFirst()).enumerated() {
            let layers = timeMap.segments.filter { $0.outputStart <= from && from < $0.outputStart + $0.outputLength }
                .compactMap { segment -> Layer? in
                    tracks.indices.contains(segment.lane) ? Layer(trackID: tracks[segment.lane], segment: segment) : nil
                }
            // Retiming can leave the composition a hair longer than the map, and nothing may be left uncovered.
            let end = index == marks.count - 2 ? CMTimeMaximum(to, length) : to
            result.append(RecorderCompositorInstruction(timeRange: CMTimeRange(start: from, end: end), layers: layers,
                                                        reel: reel, timeMap: timeMap, composer: composer))
        }
        return result
    }
}

final class RecorderCompositor: NSObject, AVVideoCompositing {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    let sourcePixelBufferAttributes: [String: any Sendable]? =
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] =
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    /// The videoComposition for a composition built in lanes.
    static func videoComposition(asset: AVAsset, reel: RecorderReel, timeMap: RecorderTimeMap,
                                 composer: RecorderComposer?, frameRate: Int,
                                 renderSize: CGSize) async -> AVMutableVideoComposition? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
              let length = try? await asset.load(.duration) else { return nil }
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = RecorderCompositor.self
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate)))
        composition.renderSize = renderSize
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        composition.instructions = RecorderCompositorInstruction.instructions(
            tracks: tracks.map(\.trackID).sorted(), covering: length, reel: reel, timeMap: timeMap, composer: composer)
        return composition
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? RecorderCompositorInstruction,
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: CocoaError(.featureUnsupported))
            return
        }
        let seconds = request.compositionTime.seconds
        let size = request.renderContext.size
        let bounds = CGRect(origin: .zero, size: size)
        var picture: CIImage?
        var space: CGColorSpace?
        for (order, layer) in instruction.layers.enumerated() {
            let segment = layer.segment
            // The plan's clock: each part's own, so both sides of a dissolve are drawn as they are anywhere else.
            let edited = instruction.layers.count == 1 && !instruction.timeMap.hasDissolve
                ? instruction.timeMap.editedTime(atOutput: seconds)
                : min(segment.editedEnd, segment.editedStart
                    + max(0, seconds - segment.outputStart.seconds) * segment.piece.speed)
            let buffer = request.sourceFrame(byTrackID: layer.trackID)
            if let buffer, space == nil {
                space = CVImageBufferGetColorSpace(buffer)?.takeUnretainedValue()
                CVBufferPropagateAttachments(buffer, output)
            }
            var drawn = Self.frame(of: buffer, layer: layer, edited: edited, reel: instruction.reel)
            if let composer = instruction.composer {
                drawn = composer.render(drawn, at: edited)
            } else {
                drawn = drawn.transformed(by: CGAffineTransform(scaleX: size.width / instruction.reel.frameSize.width,
                                                                y: size.height / instruction.reel.frameSize.height))
            }
            drawn = drawn.cropped(to: bounds)
            if order == 0 {
                picture = drawn
            } else if let under = picture {
                // The incoming part, over the outgoing one, as solid as the dissolve is far along.
                let overlap = max(0.000_001, segment.dissolve.seconds)
                let progress = min(1, max(0, (seconds - segment.outputStart.seconds) / overlap))
                picture = under.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: drawn, kCIInputTimeKey: progress,
                ]).cropped(to: bounds)
            }
        }
        var result = picture ?? CIImage(color: .black).cropped(to: bounds)
        if let composer = instruction.composer { result = composer.faded(result, atOutput: seconds) }
        Self.context.render(result, to: output, bounds: bounds,
                            colorSpace: space ?? CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: output)
    }

    /// A layer's picture, upright in the reel's frame with bars where the shapes differ. A frame that is not there is
    /// black: nothing is ever shown that the composer has not drawn over.
    private static func frame(of buffer: CVPixelBuffer?, layer: RecorderCompositorInstruction.Layer,
                              edited: Double, reel: RecorderReel) -> CIImage {
        let bounds = CGRect(origin: .zero, size: reel.frameSize)
        let black = CIImage(color: .black).cropped(to: bounds)
        let segment = layer.segment
        // Short of the part's end, which on the reel is the next clip's beginning.
        let moment = min(segment.sourceEnd - 0.001, segment.sourceStart + max(0, edited - segment.editedStart))
        let source = reel.sources[reel.index(at: moment)]
        if let picture = source.picture { return picture }
        guard let buffer else { return black }
        var image = CIImage(cvPixelBuffer: buffer)
        let natural = source.naturalSize
        guard image.extent.width > 0, image.extent.height > 0, natural.height > 0 else { return black }
        image = image.transformed(by: CGAffineTransform(scaleX: natural.width / image.extent.width,
                                                        y: natural.height / image.extent.height))
        // The fit counts down from the top, Core Image up from the bottom.
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: reel.frameSize.height)
        return image.transformed(by: flipIn.concatenating(source.fit).concatenating(flipOut))
            .composited(over: black)
            .cropped(to: bounds)
    }
}
