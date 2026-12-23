// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Fix That Line: saying one sentence of the narration again. The new take is a sound of kind `retake`, pinned to the picture it
// covers; the voice track is silent under it and every other sound is left alone. This file holds the decisions: which sentences
// there are, how much room one has, how a recording is fitted into it, and what the words and captions become. TEST-LINKED.

import AVFoundation

enum RecorderRetake {
    // MARK: - Sentences

    struct Sentence: Equatable, Identifiable {
        let firstWord: Int
        let wordCount: Int
        let text: String
        /// In the recording's own time.
        let start, end: Double
        var id: Int { firstWord }
    }

    /// A sentence with no end in sight is broken here.
    static let longestSentence = 15.0

    /// The transcript's words as sentences: after closing punctuation or at a pause. `kept` leaves out what the edit dropped.
    static func sentences(in transcript: RecorderTranscript, kept: [ClosedRange<Double>]) -> [Sentence] {
        let words = transcript.words
        var found: [Sentence] = []
        var first = 0
        for index in words.indices {
            let next = index + 1
            guard next == words.count || RecorderTranscript.endsSentence(words[index].text)
                    || words[next].start - words[index].end >= RecorderTranscript.pause
                    || words[next].end - words[first].start > longestSentence else { continue }
            let group = words[first..<next]
            let heard = group.contains { word in kept.contains { $0.contains((word.start + word.end) / 2) } }
            if heard {
                found.append(Sentence(firstWord: first, wordCount: group.count, text: RecorderTranscript.joined(Array(group)),
                                      start: words[first].start, end: words[index].end))
            }
            first = next
        }
        return found
    }

    // MARK: - Room

    /// `start...end` is what the old words cover and is silenced at least; a longer take may run on to `limit`.
    struct Slot: Equatable {
        let start, end, limit: Double
    }

    /// Word times are close, not exact, so a little more than the words is covered, never into a neighbouring word.
    static func slot(for sentence: Sentence, in words: [RecorderTranscript.Word], duration: Double) -> Slot {
        let before = sentence.firstWord > 0 ? words[sentence.firstWord - 1].end : 0
        let after = sentence.firstWord + sentence.wordCount
        let next = after < words.count ? words[after].start : duration
        let start = max(0, min(sentence.start, max(before, sentence.start - 0.05)))
        let limit = max(sentence.end, min(duration, next - 0.03))
        return Slot(start: start, end: min(limit, sentence.end + 0.08), limit: limit)
    }

    // MARK: - Fitting

    /// The most a take that ran long is hurried up.
    static let fastest = 1.12

    enum Fit: Equatable {
        /// Play `take` seconds of the recording from `from`, `speed` times as fast, over `length` seconds.
        case fits(from: Double, take: Double, speed: Double, length: Double)
        /// Seconds more than there is room for.
        case tooLong(by: Double)
    }

    /// `spoken` is where talking was heard in the recording. It starts as far into the slot as the old words did.
    static func fit(spoken: ClosedRange<Double>, sentenceStart: Double, slot: Slot) -> Fit {
        let from = max(0, spoken.lowerBound - max(0.03, sentenceStart - slot.start))
        let take = spoken.upperBound + 0.05 - from
        let room = slot.limit - slot.start
        if take > room {
            let speed = take / max(0.001, room)
            guard speed <= fastest else { return .tooLong(by: take - room) }
            return .fits(from: from, take: take, speed: speed, length: room)
        }
        return .fits(from: from, take: take, speed: 1, length: max(slot.end - slot.start, take))
    }

    static let rate = 48_000.0
    private static let window = 0.01

    static func samples(of url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate == rate, file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData?[0]
        else { return nil }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }

    static func write(_ samples: [Float], to url: URL) -> Bool {
        guard !samples.isEmpty,
              let file = try? AVAudioFile(forWriting: url, settings: [
                  AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                  AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
              ], commonFormat: .pcmFormatFloat32, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData?[0]
        else { return false }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { data.update(from: $0.baseAddress!, count: samples.count) }
        return (try? file.write(from: buffer)) != nil
    }

    /// Where the talking is in a recording. Nil when nothing was said.
    static func spoken(in samples: [Float]) -> ClosedRange<Double>? {
        let found = RecorderSoundEnvelope.speech(levels: levels(of: samples), window: window)
        guard let first = found.first, let last = found.last else { return nil }
        return first.lowerBound...last.upperBound
    }

    private static func levels(of samples: [Float]) -> [Float] {
        let size = Int(rate * window)
        return stride(from: 0, to: samples.count, by: size).map { start in
            let part = samples[start..<min(samples.count, start + size)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
        }
    }

    /// Writes the take as it will play: cut out, hurried with its pitch kept when it ran long, and filled up to `length` with the
    /// recording's own room sound when it is short.
    static func render(_ recording: [Float], from: Double, take: Double, speed: Double, length: Double,
                       to url: URL) async -> Bool {
        let first = min(recording.count, Int(from * rate))
        var cut = Array(recording[first..<min(recording.count, first + Int(take * rate))])
        guard !cut.isEmpty else { return false }
        if speed != 1 {
            guard let hurried = await stretched(cut, by: speed, beside: url) else { return false }
            cut = hurried
        }
        let wanted = Int((length * rate).rounded())
        if cut.count > wanted { cut.removeLast(cut.count - wanted) }
        fill(&cut, to: wanted, from: room(of: recording))
        return write(cut, to: url)
    }

    /// The quietest third of a second of the recording.
    private static func room(of recording: [Float]) -> [Float] {
        let size = Int(rate * 0.3)
        guard recording.count > size else { return recording }
        let step = Int(rate * 0.05)
        var best = (start: 0, energy: Float.greatestFiniteMagnitude)
        for start in stride(from: 0, through: recording.count - size, by: step) {
            var energy: Float = 0
            for index in start..<(start + size) { energy += recording[index] * recording[index] }
            if energy < best.energy { best = (start, energy) }
        }
        return Array(recording[best.start..<(best.start + size)])
    }

    /// Lays the room sound end to end, each piece crossing into what is there so the joins do not click.
    private static func fill(_ samples: inout [Float], to count: Int, from room: [Float]) {
        let cross = min(Int(rate * 0.01), room.count / 4)
        while samples.count < count {
            let overlap = min(cross, samples.count)
            guard room.count > overlap else { break }
            for index in 0..<overlap {
                let share = Float(index + 1) / Float(overlap + 1)
                let at = samples.count - overlap + index
                samples[at] = samples[at] * (1 - share) + room[index] * share
            }
            samples += room[overlap..<min(room.count, overlap + count - samples.count)]
        }
        if samples.count < count { samples += [Float](repeating: 0, count: count - samples.count) }
    }

    private static func stretched(_ samples: [Float], by speed: Double, beside url: URL) async -> [Float]? {
        let temporary = url.deletingLastPathComponent().appendingPathComponent("stretch-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard write(samples, to: temporary) else { return nil }
        let asset = AVURLAsset(url: temporary)
        let composition = AVMutableComposition()
        guard let from = try? await asset.loadTracks(withMediaType: .audio).first,
              let range = try? await from.load(.timeRange),
              let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? track.insertTimeRange(range, of: from, at: .zero)) != nil
        else { return nil }
        track.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration),
                             toDuration: CMTime(seconds: range.duration.seconds / speed, preferredTimescale: 48_000))
        guard let reader = try? AVAssetReader(asset: composition) else { return nil }
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
        ])
        output.audioTimePitchAlgorithm = .spectral
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var result: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            guard !values.isEmpty, values.withUnsafeMutableBytes({
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }) == kCMBlockBufferNoErr else { continue }
            result += values
        }
        return reader.status == .completed && !result.isEmpty ? result : nil
    }

    // MARK: - In the edit

    static func overlaps(_ clip: RecorderSoundClip, _ range: ClosedRange<Double>) -> Bool {
        clip.kind == .retake && clip.start < range.upperBound - 0.001 && clip.start + clip.length > range.lowerBound + 0.001
    }

    /// The sounds with `range` given back: an older take there is cut down to what lies outside it.
    static func clearing(_ range: ClosedRange<Double>, from sounds: [RecorderSoundClip]) -> [RecorderSoundClip] {
        sounds.flatMap { clip -> [RecorderSoundClip] in
            guard overlaps(clip, range) else { return [clip] }
            var left: [RecorderSoundClip] = []
            if range.lowerBound - clip.start > 0.05 {
                var before = clip
                before.length = range.lowerBound - clip.start
                left.append(before)
            }
            if clip.start + clip.length - range.upperBound > 0.05 {
                var after = clip
                after.id = UUID()
                after.start = range.upperBound
                after.fileStart += range.upperBound - clip.start
                after.length = clip.start + clip.length - range.upperBound
                left.append(after)
            }
            return left
        }
    }

    static func placing(_ clip: RecorderSoundClip, among sounds: [RecorderSoundClip]) -> [RecorderSoundClip] {
        clearing(clip.start...(clip.start + clip.length), from: sounds) + [clip]
    }

    /// One stretch of a take as it plays in the finished video. Cuts and moved parts can leave several.
    struct Span: Equatable {
        /// Seconds into the take's file, and how many of them.
        let file, length: Double
        /// Where it is heard, and for how long: parts that run faster or slower take it with them.
        let start, duration: Double
        /// Whether the sound jumps here, so it needs a fade.
        var fadesIn = true
        var fadesOut = true
    }

    static func spans(of clip: RecorderSoundClip, in map: RecorderTimeMap) -> [Span] {
        var spans: [Span] = []
        for segment in map.segments {
            let low = max(clip.start, segment.sourceStart)
            let high = min(clip.start + clip.length, segment.sourceEnd)
            guard high - low > 0.002 else { continue }
            var span = Span(file: clip.fileStart + low - clip.start, length: high - low,
                            start: segment.outputStart.seconds + (low - segment.sourceStart) / segment.piece.speed,
                            duration: (high - low) / segment.piece.speed)
            if let last = spans.last, abs(last.file + last.length - span.file) < 0.002,
               abs(last.start + last.duration - span.start) < 0.002 {
                spans[spans.count - 1].fadesOut = false
                span.fadesIn = false
            }
            spans.append(span)
        }
        return spans
    }

    // MARK: - Words and captions

    /// The words and captions with a new take's words in place of what it covers. `said` is timed from the start of the take.
    static func splicing(_ said: [RecorderTranscript.Word], at start: Double, length: Double,
                         into transcript: RecorderTranscript,
                         captions: RecorderCaptions) -> (RecorderTranscript, RecorderCaptions) {
        guard !said.isEmpty else { return (transcript, captions) }
        let words = transcript.words
        let low = words.firstIndex { ($0.start + $0.end) / 2 >= start } ?? words.count
        let high = words[low...].firstIndex { ($0.start + $0.end) / 2 > start + length } ?? words.count
        var fresh = said.map { word -> RecorderTranscript.Word in
            let from = start + min(length, max(0, word.start))
            return .init(text: word.text, start: from, end: max(from, start + min(length, max(0, word.end))))
        }
        // Words carry their own leading space where the language has one.
        if low > 0, words.contains(where: { $0.text.hasPrefix(" ") }), fresh[0].text.first?.isWhitespace == false {
            fresh[0].text = " " + fresh[0].text
        }
        var next = transcript
        next.words.replaceSubrange(low..<high, with: fresh)
        let shift = fresh.count - (high - low)

        var lines = captions.lines
        let touched = lines.filter { $0.wordCount > 0 && $0.firstWord < high && $0.firstWord + $0.wordCount > low }
        let ids = Set(touched.map(\.id))
        lines.removeAll { ids.contains($0.id) }
        for index in lines.indices where lines[index].wordCount > 0 && lines[index].firstWord >= high {
            lines[index].firstWord += shift
        }
        if let from = touched.map(\.firstWord).min(), let to = touched.map({ $0.firstWord + $0.wordCount }).max() {
            let first = min(from, low)
            let end = min(max(to, high) + shift, next.words.count)
            let part = RecorderTranscript(language: next.language, words: Array(next.words[first..<end]))
            lines += part.captionLines().map { line in
                var line = line
                line.firstWord += first
                return line
            }
        }
        var shown = captions
        shown.lines = lines.sorted { $0.start < $1.start }
        return (next, shown)
    }
}
