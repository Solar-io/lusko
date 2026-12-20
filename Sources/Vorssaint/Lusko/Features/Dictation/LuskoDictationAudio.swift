// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's audio plumbing that needs no microphone: a thread-safe sample collector (the capture's tap fills it
// from the audio thread) and the writer that turns the samples into a file the speech engine reads. TEST-LINKED.
// The recording lives in the temporary folder under a name of its own, and the session deletes it as soon as it has been read.

import AVFoundation
import Foundation

/// Collects mono samples from the audio thread up to a limit.
final class LuskoDictationSamples: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var limit = 0
    private(set) var sampleRate: Double = 0

    func begin(sampleRate: Double, maxSeconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        self.sampleRate = sampleRate
        limit = Int(sampleRate * maxSeconds)
        samples = []
        samples.reserveCapacity(min(limit, Int(sampleRate * 30)))
    }

    func append(_ block: UnsafeBufferPointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        guard samples.count < limit else { return }
        samples.append(contentsOf: block.prefix(limit - samples.count))
    }

    func append(_ block: [Float]) {
        block.withUnsafeBufferPointer { append($0) }
    }

    /// Everything collected so far, and empties the collector.
    func take() -> (samples: [Float], sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        defer { samples = []; limit = 0 }
        return (samples, sampleRate)
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return samples.count }
}

enum LuskoDictationRecording {
    /// A recording shorter than this has no speech worth reading.
    static let minimumSeconds = 0.25

    /// A unique file in the temporary folder.
    static func newURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lusko-dictation-\(UUID().uuidString).wav")
    }

    /// 32-bit float mono WAV at `url`; nil when there is too little sound or the write fails.
    static func write(_ samples: [Float], sampleRate: Double, to url: URL = newURL()) -> URL? {
        guard sampleRate > 0, Double(samples.count) / sampleRate >= minimumSeconds,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    /// Reads any audio file the system opens back into mono float samples (used by tests to build a recording from speech made by `say`).
    static func samples(of url: URL) -> (samples: [Float], sampleRate: Double)? {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { return nil }
        do { try file.read(into: buffer) } catch { return nil }
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        return (Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))), file.processingFormat.sampleRate)
    }
}
