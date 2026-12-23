// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The fades from black at the start of the finished video and to black at its end. The picture and every sound follow the
// same line, on the finished video's clock. Pure; TEST-LINKED.

import CoreMedia
import Foundation

struct RecorderFade: Equatable {
    /// The longest fade the editor keeps.
    static let longest = 5.0

    /// Seconds up from black, seconds down to it, and the finished video's length.
    let rise, fall, duration: Double

    /// Through black and back, between two parts.
    struct Dip: Equatable {
        let at, half: Double
    }
    var dips: [Dip] = []

    init(_ document: RecorderEditDocument, _ timeMap: RecorderTimeMap) {
        self.init(opening: document.openingFade, closing: document.closingFade, duration: timeMap.duration.seconds)
        dips = timeMap.dips
    }

    init(opening: Double = 0, closing: Double = 0, duration: Double = 0) {
        let opening = Self.clamped(opening), closing = Self.clamped(closing)
        // Fades longer than the video share it in proportion.
        let share = min(1, max(0, duration) / max(opening + closing, .ulpOfOne))
        rise = opening * share
        fall = closing * share
        self.duration = max(0, duration)
    }

    static func clamped(_ seconds: Double) -> Double {
        seconds.isFinite ? min(longest, max(0, seconds)) : 0
    }

    var isNone: Bool { rise <= 0 && fall <= 0 && dips.isEmpty }

    /// Zero is black and silent, one is untouched. `hold` is how long before the end it is already down: the last frame
    /// starts that long before the end, and it has to be black.
    func level(at time: Double, hold: Double = 0) -> Double {
        var level = 1.0
        if rise > 0 { level = min(level, time / rise) }
        if fall > 0 { level = min(level, (duration - hold - time) / fall) }
        for dip in dips { level = min(level, abs(time - dip.at) / dip.half) }
        // A frame's time and the end are not the same sum of the same fractions.
        return level < 0.000_1 ? 0 : min(1, level)
    }

    /// Turns a buffer of the finished sound (32 bit float, interleaved) down in place. The save does it here and not in the
    /// audio mix: the mix works on the sound before it is retimed, which lets a little through at the end of a faster video.
    func apply(to sample: CMSampleBuffer) {
        guard !isNone, let block = CMSampleBufferGetDataBuffer(sample),
              let format = CMSampleBufferGetFormatDescription(sample),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return }
        let channels = max(1, Int(description.mChannelsPerFrame))
        let start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        var offset = 0
        while offset < CMBlockBufferGetDataLength(block) {
            var length = 0
            var bytes: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: offset, lengthAtOffsetOut: &length, totalLengthOut: nil,
                                              dataPointerOut: &bytes) == kCMBlockBufferNoErr,
                  let bytes, length >= 4 else { return }
            bytes.withMemoryRebound(to: Float.self, capacity: length / 4) { values in
                for index in 0..<length / 4 {
                    let frame = (offset / 4 + index) / channels
                    values[index] *= Float(level(at: start + Double(frame) / description.mSampleRate))
                }
            }
            offset += length
        }
    }

    /// A line of volumes, straight between its points and level outside them, turned down by the fades.
    func applied(to points: [RecorderSoundEnvelope.Point]) -> [RecorderSoundEnvelope.Point] {
        guard !isNone, let first = points.first, let last = points.last else { return points }
        var times = points.map(\.time)
        times += ([rise, duration - fall] + dips.flatMap { [$0.at - $0.half, $0.at, $0.at + $0.half] }).filter { $0 > first.time && $0 < last.time }
        times.sort()

        func volume(_ time: Double) -> Double {
            guard let next = points.firstIndex(where: { $0.time >= time }) else { return last.volume }
            guard next > 0 else { return first.volume }
            let from = points[next - 1], to = points[next]
            return from.volume + (to.volume - from.volume) * (time - from.time) / max(to.time - from.time, .ulpOfOne)
        }
        var result: [RecorderSoundEnvelope.Point] = []
        func add(_ time: Double) { result.append(.init(time: time, volume: volume(time) * level(at: time))) }
        for (index, time) in times.enumerated() {
            if let previous = result.last, time - previous.time < 0.000_001 { continue }
            add(time)
            // A fade over a changing volume is a curve, followed in short straight steps.
            guard index + 1 < times.count else { break }
            let next = times[index + 1]
            if level(at: time) != level(at: next), abs(volume(time) - volume(next)) > 0.000_1 {
                let steps = Int(((next - time) / 0.01).rounded(.up))
                for step in 1..<max(1, steps) { add(time + (next - time) * Double(step) / Double(steps)) }
            }
        }
        return result
    }
}
