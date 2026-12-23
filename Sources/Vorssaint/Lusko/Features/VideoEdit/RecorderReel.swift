// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The reel: the take's files laid end to end on one clock. Parts, zooms, texts and blurs keep their one time on it, so
// adding a clip appends here and encodes nothing. It is append-only: offsets never move, and reordering changes only the
// parts. TEST-LINKED.

import AVFoundation
import CoreImage

struct RecorderClip: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case movie, still, card }
    /// A card or a still is laid on the reel this long, so it can be made longer without moving what follows.
    static let cardCapacity = 30.0
    static let cardLength = 3.0

    var id = UUID()
    var kind = Kind.movie
    /// A file in the take's folder, by name: a clip's movie or a still's picture. Nil for a card, and for the first
    /// clip: the file the editor already works from.
    var file: String?
    /// Where it lies on the reel.
    var start: Double
    var duration: Double
    /// A card's words and the colour behind them.
    var text: String?
    var background: RecorderTextOverlay.Palette?

    /// Where it lies and what it is read from: what the composition is built from.
    var placement: RecorderClip {
        var copy = self
        copy.text = nil
        copy.background = nil
        return copy
    }

    var end: Double { start + duration }

    /// Names the files the editor copies in, and nothing else, so a document cannot point outside its own take.
    static func isFileName(_ name: String) -> Bool {
        name.hasPrefix("clip-") && !name.contains("/") && !name.contains("..") && name.count <= 64
    }

    static func newFileName(extension ext: String) -> String {
        "clip-" + String(UUID().uuidString.prefix(8)) + (ext.isEmpty ? "" : "." + ext.lowercased())
    }

    /// Stored lengths, cut down to the composition's clock so a clip never claims more than its file holds.
    static func stored(_ seconds: Double) -> Double { (seconds * 600 + 0.000_1).rounded(.down) / 600 }

    /// A reel that is not as this app writes it is dropped whole: with one clip gone every later time would be wrong.
    static func sanitized(_ reel: [RecorderClip]) -> [RecorderClip] {
        var end = 0.0
        for (index, clip) in reel.enumerated() {
            guard clip.start.isFinite, clip.duration.isFinite, clip.duration > 0, abs(clip.start - end) < 0.01,
                  index == 0 ? clip.file == nil && clip.kind == .movie
                    : clip.kind == .card ? clip.file == nil : clip.file.map(isFileName) == true else { return [] }
            end = clip.end
        }
        return reel.map { clip in
            var copy = clip
            copy.text = clip.text.map { String($0.prefix(200)) }
            return copy
        }
    }
}

extension RecorderEditDocument {

    /// The length of the clock everything is keyed to. `base` is the first file's own.
    func reelDuration(base: Double) -> Double { reel.last?.end ?? base }

    /// The clip a moment of the reel lies in. Nil without added clips.
    func clip(at time: Double) -> RecorderClip? {
        reel.last { $0.start <= time + 0.000_001 } ?? reel.first
    }

    /// Where something new that "runs to the end" stops: the end of the picture it was put on.
    func end(ofPictureAt time: Double, duration: Double) -> Double {
        clip(at: time)?.end ?? duration
    }

    /// The video with a clip put in before the `index`th part. `duration` is the clock's length now. The new part shows
    /// `shown` seconds of the clip.
    func inserting(_ clip: RecorderClip, shown: Double, at index: Int,
                   duration: Double) -> (document: RecorderEditDocument, part: UUID)? {
        var next = asParts(duration: duration)
        guard !next.parts.isEmpty, duration > 0 else { return nil }
        if next.reel.isEmpty {
            next.reel = [RecorderClip(start: 0, duration: RecorderClip.stored(duration))]
        }
        let start = next.reelDuration(base: duration)
        // Parts that ran to the end stop where the clock did.
        next.parts = next.parts.map { part in
            var copy = part
            if copy.end == 0 { copy.end = start }
            return copy
        }
        var added = clip
        added.start = start
        added.duration = RecorderClip.stored(clip.duration)
        let length = RecorderClip.stored(min(shown, added.duration))
        guard length >= RecorderTimeline.minimumCut else { return nil }
        next.reel.append(added)
        let part = RecorderTimeline.Part(start: start, end: start + length)
        next.parts.insert(part, at: max(0, min(index, next.parts.count)))
        return (next, part.id)
    }
}

/// The reel's files opened, for the composition and the compositor. Only an edit that needs a second picture loads one.
struct RecorderReel {
    struct Source {
        let clip: RecorderClip
        /// Nil, like the track, for a card or a still, which are drawn.
        let asset: AVURLAsset?
        let video: AVAssetTrack?
        let videoRange: CMTimeRange
        let audio: [RecorderAudioSource: (track: AVAssetTrack, range: CMTimeRange)]
        /// From the file's own pixels, top-left origin, into the frame: upright, fitted and centred.
        let fit: CGAffineTransform
        let naturalSize: CGSize
        /// The card or the still, already at the frame's size.
        var picture: CIImage?
    }

    let sources: [Source]
    /// The first clip decides the frame.
    let frameSize: CGSize
    let frameRate: Int

    var audioSources: Set<RecorderAudioSource> { Set(sources.flatMap { $0.audio.keys }) }

    func index(at time: Double) -> Int {
        sources.lastIndex { $0.clip.start <= time + 0.000_001 } ?? 0
    }

    static func isNeeded(_ document: RecorderEditDocument, timeMap: RecorderTimeMap) -> Bool {
        !document.reel.isEmpty || timeMap.hasDissolve
    }

    /// Nil when a file is missing or unreadable: the video is never made without one of its clips.
    static func load(_ document: RecorderEditDocument, base: URL, folder: URL) async -> RecorderReel? {
        var clips = document.reel
        if clips.isEmpty {
            guard let seconds = try? await AVURLAsset(url: base).load(.duration).seconds, seconds > 0 else { return nil }
            clips = [RecorderClip(start: 0, duration: seconds)]
        }
        var sources: [Source] = []
        var frame = CGSize.zero
        var rates: [Double] = []
        for clip in clips {
            guard clip.kind == .movie else {
                // The first clip is a movie, so the frame is known by now.
                guard let drawn = RecorderCardRenderer.image(for: clip, size: frame, folder: folder) else { return nil }
                sources.append(Source(clip: clip, asset: nil, video: nil, videoRange: .zero, audio: [:], fit: .identity,
                                      naturalSize: frame, picture: CIImage(cgImage: drawn)))
                continue
            }
            let url = clip.file.map { folder.appendingPathComponent($0) } ?? base
            let asset = AVURLAsset(url: url)
            guard let video = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await video.load(.timeRange),
                  let naturalSize = try? await video.load(.naturalSize) else { return nil }
            let transform = (try? await video.load(.preferredTransform)) ?? .identity
            let geometry = RecorderSupport.videoGeometry(naturalSize: naturalSize, preferredTransform: transform)
            guard geometry.size.width > 0, geometry.size.height > 0 else { return nil }
            if sources.isEmpty { frame = RecorderSupport.evenSize(geometry.size) }
            rates.append(Double((try? await video.load(.nominalFrameRate)) ?? 30))
            var audio: [RecorderAudioSource: (track: AVAssetTrack, range: CMTimeRange)] = [:]
            for (source, track) in await RecorderAudioSource.tracks(in: asset) {
                guard let range = try? await track.load(.timeRange) else { continue }
                audio[source] = (track, range)
            }
            sources.append(Source(clip: clip, asset: asset, video: video, videoRange: range, audio: audio,
                                  fit: RecorderClipJoin.fitTransform(for: geometry, into: frame),
                                  naturalSize: naturalSize))
        }
        return RecorderReel(sources: sources, frameSize: frame,
                            frameRate: sources.count > 1 ? RecorderClipJoin.frameRate(for: rates)
                                : RecorderSupport.sanitizedFrameRate(Int((rates.first ?? 60).rounded())))
    }
}
