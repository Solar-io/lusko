// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The sound of a file as plain samples, decoded without an audio queue. `AVAssetReader`, asked for samples, makes one,
// and that can bring up the microphone prompt and stall until it is answered. So the reader only ever hands over the
// packets as they are stored, and `AVAudioFile` and `AVAudioConverter` decode them. TEST-LINKED.

import AVFoundation
import Foundation

final class LuskoConvertPCM {
    struct Unreadable: Error {}

    /// What `next` hands out: 32-bit float, interleaved.
    let format: AVAudioFormat
    private var streams: [Stream] = []
    private var left: Int
    private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("lusko-pcm-\(UUID().uuidString)", isDirectory: true)
    private static let chunk = 8192

    /// `tracks` are mixed together. `start` and `duration` are in seconds of the asset.
    init(asset: AVAsset, tracks: [AVAssetTrack], sampleRate: Double, channels: Int,
         start: Double = 0, duration: Double? = nil, isCancelled: () -> Bool) throws {
        guard !tracks.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: AVAudioChannelCount(channels), interleaved: true)
        else { throw Unreadable() }
        self.format = format
        left = duration.map { Int(($0 * sampleRate).rounded()) } ?? .max
        for (index, track) in tracks.enumerated() {
            // A sound file is read where it lies; a video, or one track of several, is first copied out packet by packet.
            var file = tracks.count == 1 ? (asset as? AVURLAsset).flatMap { try? AVAudioFile(forReading: $0.url) } : nil
            if file == nil {
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                let copy = scratch.appendingPathComponent("\(index).caf")
                try Self.copy(track, of: asset, to: copy, isCancelled: isCancelled)
                file = try AVAudioFile(forReading: copy)
            }
            let range = try LuskoConvertMedia.wait { try await track.load(.timeRange) }
            let offset = max(0, range.start.seconds)
            streams.append(try Stream(file: file!, to: format,
                                      lead: Int((max(0, offset - start) * sampleRate).rounded()),
                                      skip: Int((max(0, start - offset) * sampleRate).rounded())))
        }
    }

    deinit { try? FileManager.default.removeItem(at: scratch) }

    /// Nil when every track has run out.
    func next() throws -> AVAudioPCMBuffer? {
        let wanted = min(Self.chunk, left)
        guard wanted > 0 else { return nil }
        let width = Int(format.channelCount)
        var mix = [Float](repeating: 0, count: wanted * width)
        var filled = 0
        for stream in streams {
            let samples = try stream.take(frames: wanted)
            for (index, sample) in samples.enumerated() { mix[index] += sample }
            filled = max(filled, samples.count / width)
        }
        guard filled > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(filled)),
              let out = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(filled)
        mix.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: filled * width) }
        left -= filled
        return buffer
    }

    /// One track, decoded and brought to the wanted rate and channels.
    private final class Stream {
        private let file: AVAudioFile
        private let converter: AVAudioConverter
        private let format: AVAudioFormat
        private var held: [Float]
        private var skip: Int
        private var ended = false

        init(file: AVAudioFile, to format: AVAudioFormat, lead: Int, skip: Int) throws {
            guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw Unreadable() }
            let source = file.processingFormat.channelCount
            if source == 1, format.channelCount == 2 { converter.channelMap = [0, 0] }
            if source > format.channelCount { converter.downmix = true }
            self.file = file
            self.converter = converter
            self.format = format
            self.skip = skip
            held = [Float](repeating: 0, count: lead * Int(format.channelCount))
        }

        /// Interleaved samples, fewer than asked for only at the end.
        func take(frames: Int) throws -> [Float] {
            let width = Int(format.channelCount)
            while held.count < frames * width, !ended {
                try decode()
                let dropped = min(skip, held.count / width)
                held.removeFirst(dropped * width)
                skip -= dropped
            }
            let count = min(held.count, frames * width)
            defer { held.removeFirst(count) }
            return Array(held.prefix(count))
        }

        private func decode() throws {
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(LuskoConvertPCM.chunk))
            else { throw Unreadable() }
            var failure: Error?
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { [file] _, state in
                guard file.framePosition < file.length,
                      let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(LuskoConvertPCM.chunk))
                else {
                    state.pointee = .endOfStream
                    return nil
                }
                do { try file.read(into: input) } catch { failure = error }
                state.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                return input.frameLength > 0 ? input : nil
            }
            if let failure { throw failure }
            if let error { throw error }
            if status == .error { throw Unreadable() }
            if status == .endOfStream || out.frameLength == 0 { ended = true }
            if let data = out.floatChannelData?[0] {
                held.append(contentsOf: UnsafeBufferPointer(start: data,
                                                            count: Int(out.frameLength) * Int(format.channelCount)))
            }
        }
    }

    private static func copy(_ track: AVAssetTrack, of asset: AVAsset, to destination: URL,
                             isCancelled: () -> Bool) throws {
        let hint = try LuskoConvertMedia.wait { try await track.load(.formatDescriptions) }.first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        let writer = try AVAssetWriter(outputURL: destination, fileType: .caf)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else { throw Unreadable() }
        reader.add(output)
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw Unreadable() }
        defer {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
        }
        var started = false
        while let buffer = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            if !started {
                writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
                started = true
            }
            while !input.isReadyForMoreMediaData {
                if isCancelled() { throw LuskoConvertFailure.cancelled }
                guard writer.status == .writing else { throw Unreadable() }
                Thread.sleep(forTimeInterval: 0.002)
            }
            if isCancelled() { throw LuskoConvertFailure.cancelled }
            guard input.append(buffer) else { throw Unreadable() }
        }
        guard started, reader.status != .failed else { throw Unreadable() }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw Unreadable() }
    }

    /// A buffer from `next` as `AVAssetWriter` takes it, `frame` samples after `start`.
    static func sampleBuffer(_ pcm: AVAudioPCMBuffer, start: CMTime, frame: Int) throws -> CMSampleBuffer {
        let rate = CMTimeScale(pcm.format.sampleRate)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: start + CMTime(value: CMTimeValue(frame), timescale: rate),
                                        decodeTimeStamp: .invalid)
        var made: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                                   makeDataReadyCallback: nil, refcon: nil,
                                   formatDescription: pcm.format.formatDescription,
                                   sampleCount: CMItemCount(pcm.frameLength), sampleTimingEntryCount: 1,
                                   sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                                   sampleBufferOut: &made) == noErr, let made,
              CMSampleBufferSetDataBufferFromAudioBufferList(made, blockBufferAllocator: kCFAllocatorDefault,
                                                             blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0,
                                                             bufferList: pcm.audioBufferList) == noErr
        else { throw Unreadable() }
        return made
    }
}
