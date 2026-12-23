// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Puts music and voice-over into the composition and writes their volume into the audio mix. The preview and the export both
// come through here. Added after the parts are retimed, so the whole video's speed never touches them. TEST-LINKED.

import AVFoundation

struct RecorderSoundTracks {
    /// Where the talking is that music lowers under: the take's own voice, or a voice-over.
    enum Voice: Hashable {
        case source(RecorderAudioSource)
        case clip(UUID)
    }

    struct Placed {
        let id: UUID
        let trackID: CMPersistentTrackID
        /// Where it is heard in the finished video.
        let start, length: Double
        /// A retake's edges; other sounds take their fades from the document.
        var fadeIn = 0.0
        var fadeOut = 0.0
    }

    /// The track a retake silences: the microphone when there is one, otherwise the mixed sound.
    var voiceSource = RecorderAudioSource.system
    var placed: [Placed] = []
    var speech: [Voice: [ClosedRange<Double>]] = [:]
    /// Sounds whose file could not be read. A save must not go on without them.
    var missing: Set<UUID> = []

    static func insert(_ clips: [RecorderSoundClip], from folder: URL, into composition: AVMutableComposition,
                       over end: CMTime, timeMap: RecorderTimeMap, source: AVAsset) async -> RecorderSoundTracks {
        var result = RecorderSoundTracks()
        guard !clips.isEmpty else { return result }
        let lowers = clips.contains(where: \.lowersUnderSpeech)
        if lowers || clips.contains(where: { $0.kind == .retake }) {
            // The microphone when there is one, otherwise the mixed sound.
            let tracks = await RecorderAudioSource.tracks(in: source)
            let voice = tracks[.microphone] != nil ? RecorderAudioSource.microphone : .system
            result.voiceSource = voice
            if lowers, let track = tracks[voice] {
                let heard = await RecorderSpeechLevels.speech(in: source, track: track)
                result.speech[.source(voice)] = RecorderSoundEnvelope.output(ofSource: heard, in: timeMap)
            }
        }
        for clip in RecorderSoundClip.sanitized(clips) {
            if clip.kind == .retake {
                await result.insertRetake(clip, from: folder, into: composition, over: end, timeMap: timeMap)
                continue
            }
            let begins = clip.kind == .music ? clip.start
                : RecorderSoundEnvelope.outputStart(pinnedTo: clip.start, in: timeMap)
            guard let begins else { continue }
            let at = CMTime(seconds: begins, preferredTimescale: 48_000)
            guard at < end else { continue }
            let asset = AVURLAsset(url: folder.appendingPathComponent(clip.file))
            guard let from = try? await asset.loadTracks(withMediaType: .audio).first,
                  let range = try? await from.load(.timeRange)
            else {
                result.missing.insert(clip.id)
                continue
            }
            let wanted = CMTimeRange(start: CMTime(seconds: clip.fileStart, preferredTimescale: 48_000),
                                     duration: CMTimeMinimum(CMTime(seconds: clip.length, preferredTimescale: 48_000), end - at))
            let heard = CMTimeRangeGetIntersection(wanted, otherRange: range)
            guard heard.isValid, !heard.isEmpty,
                  let track = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            let into = at + (heard.start - wanted.start)
            do {
                try track.insertTimeRange(heard, of: from, at: into)
            } catch {
                composition.removeTrack(track)
                result.missing.insert(clip.id)
                continue
            }
            result.placed.append(Placed(id: clip.id, trackID: track.trackID,
                                        start: into.seconds, length: heard.duration.seconds))
            if clip.kind == .voice, lowers {
                let offset = into.seconds - heard.start.seconds
                result.speech[.clip(clip.id)] = await RecorderSpeechLevels.speech(in: asset, track: from).compactMap {
                    let low = max($0.lowerBound + offset, into.seconds)
                    let high = min($0.upperBound + offset, into.seconds + heard.duration.seconds)
                    return high > low ? low...high : nil
                }
            }
        }
        return result
    }

    /// A retake takes the same way through the edit as the voice it replaces: a track of its own for each stretch.
    private mutating func insertRetake(_ clip: RecorderSoundClip, from folder: URL, into composition: AVMutableComposition,
                                       over end: CMTime, timeMap: RecorderTimeMap) async {
        let spans = RecorderRetake.spans(of: clip, in: timeMap)
        guard !spans.isEmpty else { return }
        let asset = AVURLAsset(url: folder.appendingPathComponent(clip.file))
        guard let from = try? await asset.loadTracks(withMediaType: .audio).first,
              let range = try? await from.load(.timeRange)
        else {
            missing.insert(clip.id)
            return
        }
        for span in spans {
            let at = CMTime(seconds: span.start, preferredTimescale: 48_000)
            let wanted = CMTimeRange(start: CMTime(seconds: span.file, preferredTimescale: 48_000),
                                     duration: CMTime(seconds: span.length, preferredTimescale: 48_000))
            let heard = CMTimeRangeGetIntersection(wanted, otherRange: range)
            guard at < end, heard.isValid, !heard.isEmpty,
                  let track = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            do {
                try track.insertTimeRange(heard, of: from, at: at)
            } catch {
                composition.removeTrack(track)
                missing.insert(clip.id)
                continue
            }
            var length = heard.duration.seconds
            if abs(span.duration - span.length) > 0.0005 {
                length *= span.duration / span.length
                track.scaleTimeRange(CMTimeRange(start: at, duration: heard.duration),
                                     toDuration: CMTime(seconds: length, preferredTimescale: 48_000))
            }
            length = min(length, (end - at).seconds)
            let fade = min(RecorderComposition.joinFade, length / 2)
            placed.append(Placed(id: clip.id, trackID: track.trackID, start: at.seconds, length: length,
                                 fadeIn: span.fadesIn ? fade : 0, fadeOut: span.fadesOut ? fade : 0))
            speech[.clip(clip.id), default: []].append(at.seconds...(at.seconds + length))
        }
    }

    /// Where the voice track is silent for the retakes the document still has, in the finished video's time.
    func silenced(for document: RecorderEditDocument) -> [ClosedRange<Double>] {
        let retakes = Set(document.sounds.filter { $0.kind == .retake }.map(\.id))
        return placed.filter { retakes.contains($0.id) }.map { $0.start...($0.start + $0.length) }
    }

    /// One set of ramps for each added track, from the document as it is now, so volume and fades change without a rebuild.
    /// `fade` is the whole video's fade from and to black.
    func mixParameters(for document: RecorderEditDocument, fade: RecorderFade) -> [AVAudioMixInputParameters] {
        placed.map { placed in
            let parameters = AVMutableAudioMixInputParameters()
            parameters.trackID = placed.trackID
            guard let clip = document.sounds.first(where: { $0.id == placed.id }) else {
                parameters.setVolume(0, at: .zero)
                return parameters
            }
            if clip.kind == .retake {
                // It is the voice: as loud as the track it replaces.
                let level = Double(RecorderComposition.volume(of: voiceSource, in: document))
                let points = RecorderSoundEnvelope.points(gain: level, fadeIn: placed.fadeIn, fadeOut: placed.fadeOut,
                                                          start: placed.start, length: placed.length, speech: [])
                RecorderComposition.apply(fade.applied(to: points), to: parameters, timescale: 48_000)
                return parameters
            }
            // Only what is heard is lowered for: a muted microphone does not duck the music.
            let talking = !clip.lowersUnderSpeech ? [] : speech.flatMap { voice, ranges -> [ClosedRange<Double>] in
                switch voice {
                case .source(let source):
                    return RecorderComposition.volume(of: source, in: document) > 0 ? ranges : []
                case .clip(let id):
                    guard id != clip.id, let other = document.sounds.first(where: { $0.id == id }), other.gain > 0,
                          other.kind != .retake || RecorderComposition.volume(of: voiceSource, in: document) > 0
                    else { return [] }
                    return ranges
                }
            }
            let points = RecorderSoundEnvelope.points(gain: RecorderSupport.sanitizedAudioGain(clip.gain),
                                                      fadeIn: clip.fadeIn, fadeOut: clip.fadeOut,
                                                      start: placed.start, length: placed.length, speech: talking)
            RecorderComposition.apply(fade.applied(to: points), to: parameters, timescale: 48_000)
            return parameters
        }
    }
}

/// Reads where the talking is in a sound, once per file and track.
enum RecorderSpeechLevels {
    private static let window = 0.05
    private static let rate = 16_000
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: [ClosedRange<Double>]] = [:]

    static func speech(in asset: AVAsset, track: AVAssetTrack) async -> [ClosedRange<Double>] {
        let key = (asset as? AVURLAsset).map { "\($0.url.path)#\(track.trackID)" }
        if let key, let found = lock.withLock({ known[key] }) { return found }
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        let perWindow = Int(Double(rate) * window)
        var squares: [Float] = []
        var counts: [Int] = []
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return []
            }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            guard !values.isEmpty, values.withUnsafeMutableBytes({
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }) == kCMBlockBufferNoErr else { continue }
            let first = Int((max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds) * Double(rate)).rounded())
            for (offset, value) in values.enumerated() {
                let index = (first + offset) / perWindow
                while squares.count <= index {
                    squares.append(0)
                    counts.append(0)
                }
                squares[index] += value * value
                counts[index] += 1
            }
        }
        guard reader.status == .completed else { return [] }
        let levels = zip(squares, counts).map { $1 > 0 ? ($0 / Float($1)).squareRoot() : 0 }
        let found = RecorderSoundEnvelope.speech(levels: levels, window: window)
        if let key { lock.withLock { known[key] = found } }
        return found
    }
}
