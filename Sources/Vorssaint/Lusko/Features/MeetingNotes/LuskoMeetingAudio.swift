// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A meeting's audio file: CAF, 16 kHz mono 16-bit, written by hand so that it is readable at every moment. The data chunk's size
// is left open (-1, which CAF allows for the last chunk) until `close`, so a crash or power cut leaves a file that still reads.
// A sample's place in the file is its time since the recording began, which is what puts the two tracks on one clock.
// PURE, TEST-LINKED.

import Foundation

enum LuskoMeetingAudio {
    static let sampleRate = 16_000.0
    /// "caff" header, `desc` chunk, `data` chunk header and its edit count.
    static let headerBytes = 68
    /// A gap shorter than this (a tenth of a second) is timing jitter, not missing sound.
    static let tolerance = 1_600

    /// Interleaved samples of `channels` as one channel.
    static func downmix(_ samples: [Float], channels: Int) -> [Float] {
        guard channels > 1 else { return samples }
        return (0..<(samples.count / channels)).map { frame in
            var sum: Float = 0
            for channel in 0..<channels { sum += samples[frame * channels + channel] }
            return sum / Float(channels)
        }
    }

    /// What to do with a buffer that starts `seconds` after the recording began when `written` frames are in the file:
    /// silence to add first, and frames of the buffer to skip (sound from before the start).
    static func placement(seconds: Double, written: Int) -> (silence: Int, skip: Int) {
        guard seconds.isFinite, abs(seconds) < 43_200 else { return (0, 0) }  // half a day off is a broken timestamp, not a gap
        let expected = Int((seconds * sampleRate).rounded())
        if expected < 0 { return (0, -expected) }
        let gap = expected - written
        return (gap > tolerance ? gap : 0, 0)
    }

    static func frames(at url: URL) -> Int {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        return max(0, ((size ?? 0) - headerBytes) / 2)
    }

    static func seconds(at url: URL) -> Double { Double(frames(at: url)) / sampleRate }

    /// Whether anything but digital silence is in the file (a refused permission records zeros). Read in pieces.
    static func hasSound(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        try? handle.seek(toOffset: UInt64(headerBytes))
        while let piece = try? handle.read(upToCount: 65_536), !piece.isEmpty {
            if piece.contains(where: { $0 != 0 }) { return true }
        }
        return false
    }

    /// The header with the data chunk's size open.
    static func header() -> Data {
        var data = Data("caff".utf8)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        put(UInt16(1)); put(UInt16(0))
        data.append(contentsOf: Array("desc".utf8)); put(Int64(32))
        put(sampleRate.bitPattern)
        data.append(contentsOf: Array("lpcm".utf8))
        put(UInt32(2))  // little-endian integer
        put(UInt32(2)); put(UInt32(1)); put(UInt32(1)); put(UInt32(16))
        data.append(contentsOf: Array("data".utf8)); put(Int64(-1))
        put(UInt32(0))  // edit count
        return data
    }

    enum WriteError: Error { case cannotCreate, failed }

    /// Not thread-safe: one queue owns it.
    final class Writer {
        private var descriptor: Int32
        private(set) var frames = 0
        private var synced = 0

        /// Creates the file readable by this user only. An existing file is never written over.
        init(url: URL) throws {
            descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard descriptor >= 0 else { throw WriteError.cannotCreate }
            try write(LuskoMeetingAudio.header())
        }

        deinit { close() }

        /// `samples` are 16 kHz mono; `seconds` is when the first one was heard, counted from the start of the recording.
        func append(_ samples: [Float], at seconds: Double) throws {
            guard descriptor >= 0 else { return }
            var (silence, skip) = LuskoMeetingAudio.placement(seconds: seconds, written: frames)
            while silence > 0 {
                let count = min(silence, Int(LuskoMeetingAudio.sampleRate))
                try write(Data(count: count * 2))
                frames += count
                silence -= count
            }
            guard skip < samples.count else { return }
            var pcm = [Int16]()
            pcm.reserveCapacity(samples.count - skip)
            for sample in samples[skip...] {
                pcm.append(Int16(max(-1, min(1, sample.isFinite ? sample : 0)) * 32_767).littleEndian)
            }
            try pcm.withUnsafeBytes { try write(Data($0)) }
            frames += pcm.count
            // Every five seconds of sound reaches the disk, so a power cut loses little.
            if frames - synced >= Int(LuskoMeetingAudio.sampleRate) * 5 {
                fsync(descriptor)
                synced = frames
            }
        }

        /// Writes the data chunk's real size and closes.
        func close() {
            guard descriptor >= 0 else { return }
            var size = Int64(frames * 2 + 4).bigEndian
            _ = withUnsafeBytes(of: &size) { pwrite(descriptor, $0.baseAddress, $0.count, off_t(LuskoMeetingAudio.headerBytes - 12)) }
            fsync(descriptor)
            _ = Darwin.close(descriptor)
            descriptor = -1
        }

        private func write(_ data: Data) throws {
            try data.withUnsafeBytes { raw in
                var done = 0
                while done < raw.count {
                    let count = Darwin.write(descriptor, raw.baseAddress! + done, raw.count - done)
                    guard count > 0 else { throw WriteError.failed }
                    done += count
                }
            }
        }
    }
}
