// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation

/// Sound whose speed changed, rendered here rather than by the asset reader. Before macOS 27, reading a composition
/// with scaled sound gave silence, another moment's sound, a short track or no end at all, differently run to run.
enum RecorderAudioStretch {
    static let rate = 48_000.0

    /// Fills each channel's buffer with its next samples and returns how many there were; none at the end.
    typealias Source = (_ channels: [UnsafeMutablePointer<Float>], _ count: Int) -> Int

    /// `inputFrames` of `source` played in `frames`, at the same pitch, handed to `sink` a buffer at a time.
    static func stretch(channels: Int, inputFrames: Int, frames: Int, source: @escaping Source,
                        sink: (AVAudioPCMBuffer) -> Bool) -> Bool {
        guard inputFrames > 0, frames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels))
        else { return false }
        let input = AVAudioSourceNode(format: format) { _, _, count, list in
            let pointers = UnsafeMutableAudioBufferListPointer(list).compactMap {
                $0.mData?.assumingMemoryBound(to: Float.self)
            }
            var filled = 0
            while filled < Int(count) {
                let got = source(pointers.map { $0 + filled }, Int(count) - filled)
                if got <= 0 { break }
                filled += got
            }
            for pointer in pointers { (pointer + filled).update(repeating: 0, count: Int(count) - filled) }
            return noErr
        }
        let engine = AVAudioEngine()
        let pitch = AVAudioUnitTimePitch()
        pitch.rate = Float(Double(inputFrames) / Double(frames))
        engine.attach(input)
        engine.attach(pitch)
        engine.connect(input, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
        } catch { return false }
        defer { engine.stop() }
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
              let data = out.floatChannelData else { return false }
        // The unit's own delay comes out first and is not part of the sound.
        var skip = Int((pitch.auAudioUnit.latency * rate).rounded())
        var left = frames
        while left > 0 {
            guard (try? engine.renderOffline(4096, to: out)) == .success, out.frameLength > 0 else { return false }
            let dropped = min(skip, Int(out.frameLength))
            skip -= dropped
            let kept = min(Int(out.frameLength) - dropped, left)
            guard kept > 0 else { continue }
            if dropped > 0 {
                for channel in 0..<channels { data[channel].update(from: data[channel] + dropped, count: kept) }
            }
            out.frameLength = AVAudioFrameCount(kept)
            guard sink(out) else { return false }
            left -= kept
        }
        return true
    }

    /// Replaces every retimed stretch of the composition's sound with a file rendered into `folder`, so that whatever
    /// reads the composition afterwards plays all of its sound at the speed it is stored at. False when one could not
    /// be rendered. The files have to outlive the reading.
    static func render(_ composition: AVMutableComposition, into folder: URL,
                       isCancelled: @escaping () -> Bool = { false }) async -> Bool {
        for track in composition.tracks(withMediaType: .audio) {
            var segments: [AVCompositionTrackSegment] = []
            var changed = false
            for segment in track.segments ?? [] {
                let source = segment.timeMapping.source
                let target = segment.timeMapping.target
                guard !segment.isEmpty, let url = segment.sourceURL,
                      CMTimeCompare(source.duration, target.duration) != 0 else {
                    segments.append(segment)
                    continue
                }
                changed = true
                // A rounding's worth of difference is not a change of speed.
                if abs(source.duration.seconds - target.duration.seconds) < 0.001 {
                    segments.append(AVCompositionTrackSegment(
                        url: url, trackID: segment.sourceTrackID,
                        sourceTimeRange: CMTimeRange(start: source.start, duration: target.duration),
                        targetTimeRange: target))
                    continue
                }
                let file = folder.appendingPathComponent("\(UUID().uuidString).caf")
                guard !isCancelled(),
                      await write(source, of: segment.sourceTrackID, in: url, lasting: target.duration, to: file,
                                  isCancelled: isCancelled),
                      let rendered = try? await AVURLAsset(url: file).loadTracks(withMediaType: .audio).first
                else { return false }
                segments.append(AVCompositionTrackSegment(
                    url: file, trackID: rendered.trackID,
                    sourceTimeRange: CMTimeRange(start: .zero, duration: target.duration), targetTimeRange: target))
            }
            guard changed else { continue }
            do {
                try track.validateSegments(segments)
            } catch { return false }
            track.segments = segments
        }
        return true
    }

    private static func write(_ range: CMTimeRange, of trackID: CMPersistentTrackID, in url: URL,
                              lasting duration: CMTime, to file: URL,
                              isCancelled: () -> Bool) async -> Bool {
        let asset = AVURLAsset(url: url)
        // The track does not keep its asset.
        defer { withExtendedLifetime(asset) {} }
        guard let track = try? await asset.loadTrack(withTrackID: trackID),
              let formats = try? await track.load(.formatDescriptions),
              let reader = try? AVAssetReader(asset: asset) else { return false }
        let stored = formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0) }
        let channels = min(2, max(1, Int(stored?.pointee.mChannelsPerFrame ?? 1)))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.timeRange = range
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading() else { return false }
        defer { reader.cancelReading() }

        // Interleaved samples read and not yet played.
        var pending: [Float] = []
        var next = 0
        let source: Source = { pointers, count in
            while next >= pending.count {
                guard let sample = output.copyNextSampleBuffer() else { return 0 }
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                pending = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
                next = 0
                guard !pending.isEmpty, pending.withUnsafeMutableBytes({
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                }) == kCMBlockBufferNoErr else { return 0 }
            }
            let got = min(count, (pending.count - next) / channels)
            for frame in 0..<got {
                for channel in 0..<channels { pointers[channel][frame] = pending[next + frame * channels + channel] }
            }
            next += got * channels
            return got
        }
        guard let audio = try? AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        ]) else { return false }
        // Rounded up, so the file never ends before the stretch it stands in for.
        let frames = Int((duration.seconds * rate).rounded(.up))
        let done = stretch(channels: channels, inputFrames: Int((range.duration.seconds * rate).rounded()),
                           frames: frames, source: source) {
            !isCancelled() && (try? audio.write(from: $0)) != nil
        }
        return done && reader.status != .failed
    }
}
