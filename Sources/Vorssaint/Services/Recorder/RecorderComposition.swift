// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation

/// The two sound sources a take can carry. Their stable identifiers live in
/// track metadata so new recordings never depend on track order.
enum RecorderAudioSource: String, CaseIterable, Hashable {
    case system
    case microphone

    private var contentIdentifier: String {
        "com.vorssaint.recorder.audio." + rawValue
    }

    var trackMetadata: [AVMetadataItem] {
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataContentIdentifier
        item.value = contentIdentifier as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return [item]
    }

    static func tracks(in asset: AVAsset) async -> [RecorderAudioSource: AVAssetTrack] {
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        var result: [RecorderAudioSource: AVAssetTrack] = [:]
        var unmatched: [AVAssetTrack] = []

        for track in tracks {
            let metadata = (try? await track.load(.metadata)) ?? []
            var source: RecorderAudioSource?
            for item in metadata where item.identifier == .quickTimeMetadataContentIdentifier {
                guard let value = try? await item.load(.stringValue) else { continue }
                source = allCases.first { $0.contentIdentifier == value }
                if source != nil { break }
            }
            if let source, result[source] == nil {
                result[source] = track
            } else {
                unmatched.append(track)
            }
        }

        // Takes from before track metadata existed carried only system sound.
        // The fallback also keeps hand-authored files usable in the editor.
        for source in allCases where result[source] == nil {
            guard !unmatched.isEmpty else { break }
            result[source] = unmatched.removeFirst()
        }
        return result
    }
}

/// Turns the stretches of a recording named by its time map into one
/// continuous asset.
///
/// Both the editor preview and the export read from this, which is what makes
/// the preview honest: a piece cut out of the middle is genuinely absent while
/// scrubbing, not hidden by a player that skips over it.
enum RecorderComposition {

    struct Result {
        let asset: AVMutableComposition
        let audioTrackIDs: [RecorderAudioSource: CMPersistentTrackID]
        /// The sound of the parts on the second lane, which only a dissolve has.
        var incomingAudioTrackIDs: [RecorderAudioSource: CMPersistentTrackID] = [:]
        let duration: CMTime
        /// What was really built, which the picture has to be drawn against.
        let timeMap: RecorderTimeMap
        /// The music and voice-over added over it.
        let sounds: RecorderSoundTracks
    }

    /// How loud a source is in the finished video. Zero when switched off.
    static func volume(of source: RecorderAudioSource, in document: RecorderEditDocument) -> Float {
        let (kept, gain) = source == .system
            ? (document.keepsSystemAudio, document.systemAudioGain)
            : (document.keepsMicrophone, document.microphoneGain)
        return kept ? Float(RecorderSupport.sanitizedAudioGain(gain)) : 0
    }

    /// How long the sound takes to fade out before, and in after, a join that
    /// does not carry straight on: without it the jump in the wave clicks. Not
    /// shorter: the audio mix never moves from full to silent in under 25 ms, so
    /// a shorter ramp would leave the sound loud on the join itself.
    static let joinFade = 0.025

    /// `fades` is off for a save, which turns the finished sound down itself.
    static func audioMix(trackIDs: [RecorderAudioSource: CMPersistentTrackID],
                         incoming: [RecorderAudioSource: CMPersistentTrackID] = [:],
                         document: RecorderEditDocument,
                         timeMap: RecorderTimeMap,
                         sounds: RecorderSoundTracks = RecorderSoundTracks(),
                         fades: Bool = true) -> AVAudioMix? {
        guard !trackIDs.isEmpty || !incoming.isEmpty || !sounds.placed.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        let master = fades ? RecorderFade(document, timeMap) : RecorderFade(duration: timeMap.duration.seconds)
        var inputs: [AVMutableAudioMixInputParameters] = []
        for (lane, tracks) in [trackIDs, incoming].enumerated() {
            for source in RecorderAudioSource.allCases {
                guard let trackID = tracks[source] else { continue }
                let parameters = AVMutableAudioMixInputParameters()
                parameters.trackID = trackID
                let level = Double(volume(of: source, in: document))
                // The voice goes quiet under its retakes. Joins dip only in a list of parts: an edit saved as a trim
                // and cuts sounds as it did.
                let retaken = source == sounds.voiceSource ? sounds.silenced(for: document) : []
                var points = quietPoints(level, under: retaken, joinsOf: document.parts.isEmpty ? nil : timeMap,
                                         lane: timeMap.hasDissolve ? lane : nil, duration: master.duration)
                points.append(.init(time: master.duration, volume: level))
                apply(master.applied(to: points), to: parameters, timescale: 60_000)
                inputs.append(parameters)
            }
        }
        mix.inputParameters = inputs + sounds.mixParameters(for: document, fade: master)
        return mix
    }

    /// A line of volumes as the mix's own ramps.
    static func apply(_ points: [RecorderSoundEnvelope.Point], to parameters: AVMutableAudioMixInputParameters,
                      timescale: CMTimeScale) {
        let first = points.first?.volume ?? 0
        parameters.setVolume(Float(first), at: .zero)
        guard points.contains(where: { $0.volume != first }) else { return }
        for (from, to) in zip(points, points.dropFirst()) {
            let range = CMTimeRange(start: CMTime(seconds: from.time, preferredTimescale: timescale),
                                    end: CMTime(seconds: to.time, preferredTimescale: timescale))
            guard range.duration > .zero else { continue }
            parameters.setVolumeRamp(fromStartVolume: Float(from.volume), toEndVolume: Float(to.volume), timeRange: range)
        }
    }

    /// The volume line up to the end, dipping at joins and staying down under retakes. Ramps may not overlap, so both
    /// are one list of quiet stretches, run together where they touch.
    private static func quietPoints(_ level: Double, under ranges: [ClosedRange<Double>], joinsOf map: RecorderTimeMap?,
                                    lane: Int?, duration: Double) -> [RecorderSoundEnvelope.Point] {
        var quiet = ranges.map { (low: $0.lowerBound, high: $0.upperBound, down: joinFade, up: joinFade) }
        for (before, after) in zip(map?.segments ?? [], map?.segments.dropFirst() ?? [])
        where abs(after.sourceStart - before.sourceEnd) > 0.002 && after.dissolve == .zero
            && (lane == nil || after.lane == lane) {
            // Never past the middle of a part, so two fades cannot overlap.
            let length = min(joinFade, before.outputLength.seconds / 2, after.outputLength.seconds / 2)
            let at = after.outputStart.seconds
            quiet.append((at, at, length, length))
        }
        // With two lanes, each is silent between its own parts, and crosses over to the other through a dissolve.
        if let map, let lane {
            var end = 0.0
            var out = joinFade
            var previous = -1
            for (index, segment) in map.segments.enumerated() where segment.lane == lane {
                let start = segment.outputStart.seconds
                // Parts that follow each other on a lane are a plain join. Any other is reached through a dissolve,
                // even where one ends just as the next begins.
                if index != previous + 1 || (previous < 0 && start > 0) {
                    quiet.append((end, max(end, start), out, max(joinFade, segment.dissolve.seconds)))
                }
                previous = index
                end = segment.outputEnd
                let next = map.segments.indices.contains(index + 1) ? map.segments[index + 1].dissolve.seconds : 0
                out = max(joinFade, next)
            }
            if duration > end + 0.000_1 { quiet.append((end, duration, out, joinFade)) }
        }
        // A part wholly taken by its two dissolves goes up and straight down again: ramps that only touch stay apart.
        let apart = lane == nil ? 0 : -0.000_1
        var merged: [(low: Double, high: Double, down: Double, up: Double)] = []
        for next in quiet.sorted(by: { $0.low < $1.low }) {
            guard let last = merged.last, next.low - next.down <= last.high + last.up + apart else {
                merged.append(next)
                continue
            }
            if next.high >= last.high {
                merged[merged.count - 1].high = next.high
                merged[merged.count - 1].up = next.up
            }
        }
        var points: [RecorderSoundEnvelope.Point] = []
        func add(_ time: Double, _ volume: Double) {
            points.append(.init(time: min(max(0, time), duration), volume: volume))
        }
        if let first = merged.first, first.low - first.down <= 0.0001 { add(0, 0) } else { add(0, level) }
        for stretch in merged {
            if stretch.low - stretch.down > 0.0001 {
                add(stretch.low - stretch.down, level)
                add(stretch.low, 0)
            }
            add(stretch.high, 0)
            add(stretch.high + stretch.up, level)
        }
        return points
    }
    static func build(from asset: AVAsset,
                      timeMap: RecorderTimeMap,
                      includesAudio: Bool,
                      sounds: [RecorderSoundClip] = [],
                      soundFolder: URL? = nil,
                      reel: RecorderReel? = nil) async -> Result? {
        // Added clips and dissolves need their own tracks; everything else is built as it always was.
        if let reel {
            return await buildLanes(reel: reel, timeMap: timeMap, includesAudio: includesAudio, sounds: sounds,
                                    soundFolder: soundFolder)
        }
        guard !timeMap.segments.isEmpty, !timeMap.hasDissolve else { return nil }
        let composition = AVMutableComposition()
        guard let sourceVideo = try? await asset.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        video.preferredTransform = (try? await sourceVideo.load(.preferredTransform)) ?? .identity

        let sourceAudio = includesAudio ? await RecorderAudioSource.tracks(in: asset) : [:]
        var audio: [(source: RecorderAudioSource, from: AVAssetTrack,
                     sourceRange: CMTimeRange, to: AVMutableCompositionTrack)] = []
        for source in RecorderAudioSource.allCases {
            guard let from = sourceAudio[source] else { continue }
            guard let track = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let sourceRange = (try? await from.load(.timeRange)) ?? .invalid
            audio.append((source, from, sourceRange, track))
        }

        var cursor = CMTime.zero
        var inserted: [RecorderTimeMap.Piece] = []
        for segment in timeMap.segments {
            let piece = segment.piece
            let window = CMTimeRange(start: piece.start, duration: piece.length)
            do {
                try video.insertTimeRange(window, of: sourceVideo, at: cursor)
            } catch {
                // A range the source cannot serve is skipped rather than
                // failing the whole export; the rest of the recording is still
                // worth having.
                continue
            }
            for pair in audio {
                let overlap = CMTimeRangeGetIntersection(window,
                                                         otherRange: pair.sourceRange)
                guard overlap.isValid, !overlap.isEmpty else { continue }
                let offset = CMTimeSubtract(overlap.start, window.start)
                try? pair.to.insertTimeRange(overlap,
                                             of: pair.from,
                                             at: CMTimeAdd(cursor, offset))
            }
            cursor = CMTimeAdd(cursor, piece.length)
            inserted.append(piece)
        }
        guard cursor.seconds > 0 else { return nil }
        let built = inserted.count == timeMap.segments.count
            ? timeMap : RecorderTimeMap(pieces: inserted)
        // Retiming only video timestamps would leave PCM audio at its old
        // duration, so the composition itself is scaled, sound gaps and offsets
        // with it. The default preview path stays untouched.
        if let speed = built.wholeSpeed {
            if speed != 1 {
                composition.scaleTimeRange(CMTimeRange(start: .zero, duration: cursor),
                                           toDuration: built.duration)
            }
        } else {
            // From the last part back, so the ones still to do have not moved.
            for segment in built.segments.reversed() where segment.piece.speed != 1 {
                composition.scaleTimeRange(CMTimeRange(start: segment.insertedAt,
                                                       duration: segment.piece.length),
                                           toDuration: segment.outputLength)
            }
        }
        var added = RecorderSoundTracks()
        if let soundFolder {
            // They stop with the picture, whose end the scaling may have rounded.
            added = await RecorderSoundTracks.insert(sounds, from: soundFolder, into: composition,
                                                     over: CMTimeMinimum(built.duration, video.timeRange.end),
                                                     timeMap: built, source: asset)
        }
        return Result(asset: composition,
                      audioTrackIDs: Dictionary(uniqueKeysWithValues: audio.map {
                          ($0.source, $0.to.trackID)
                      }),
                      duration: built.duration,
                      timeMap: built,
                      sounds: added)
    }
}

/// A small, fixed summary of an audio track for the editor timeline. Reading
/// happens once off the main thread and keeps no decoded audio afterwards.
enum RecorderAudioWaveform {
    static func load(asset: AVAsset,
                     track: AVAssetTrack,
                     duration: Double,
                     count: Int) -> [Float] {
        guard duration > 0, count > 0,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var peaks = Array(repeating: Float.zero, count: count)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return []
            }
            guard let block = CMSampleBufferGetDataBuffer(sample),
                  let format = CMSampleBufferGetFormatDescription(sample),
                  let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)
            else { continue }
            var lengthAtOffset = 0
            var totalLength = 0
            var bytes: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block,
                                              atOffset: 0,
                                              lengthAtOffsetOut: &lengthAtOffset,
                                              totalLengthOut: &totalLength,
                                              dataPointerOut: &bytes) == kCMBlockBufferNoErr,
                  let bytes else { continue }
            let channels = max(1, Int(description.pointee.mChannelsPerFrame))
            let frames = min(CMSampleBufferGetNumSamples(sample), totalLength / (4 * channels))
            let sampleRate = max(1, description.pointee.mSampleRate)
            let start = max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            bytes.withMemoryRebound(to: Float.self, capacity: frames * channels) { values in
                for frame in 0..<frames {
                    let time = start + Double(frame) / sampleRate
                    let index = min(count - 1, max(0, Int(time / duration * Double(count))))
                    var peak = peaks[index]
                    for channel in 0..<channels {
                        peak = max(peak, abs(values[frame * channels + channel]))
                    }
                    peaks[index] = min(1, peak)
                }
            }
        }
        return peaks
    }
}
