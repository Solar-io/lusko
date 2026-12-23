// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where an added sound plays in the finished video, and how loud it is from moment to moment: its volume, its fades and the
// lowering under speech, as one line of points the audio mix ramps between. Pure; TEST-LINKED.

import Foundation

enum RecorderSoundEnvelope {
    struct Point: Equatable {
        let time: Double
        let volume: Double
    }

    /// How loud lowered music is, against its own volume.
    static let loweredLevel = 0.25
    /// Seconds to get down before speech starts, and back up after it ends.
    static let attack = 0.25
    static let release = 0.5

    /// Where a moment of the recording is first shown, or for one that was cut out, the next moment that is kept. Nil when
    /// nothing after it is kept.
    static func outputStart(pinnedTo source: Double, in map: RecorderTimeMap) -> Double? {
        if let shown = map.outputTimes(forSource: source).first { return shown }
        return map.segments.filter { $0.sourceStart > source }
            .min { $0.sourceStart < $1.sourceStart }?.outputStart.seconds
    }

    /// Stretches of the recording's clock as stretches of the finished video.
    static func output(ofSource ranges: [ClosedRange<Double>], in map: RecorderTimeMap) -> [ClosedRange<Double>] {
        map.segments.flatMap { segment in
            ranges.compactMap { range -> ClosedRange<Double>? in
                let low = max(range.lowerBound, segment.sourceStart)
                let high = min(range.upperBound, segment.sourceEnd)
                guard high > low else { return nil }
                let start = segment.outputStart.seconds
                return (start + (low - segment.sourceStart) / segment.piece.speed)
                    ... (start + (high - segment.sourceStart) / segment.piece.speed)
            }
        }
    }

    /// `start`, `length` and `speech` are on the finished video's clock.
    static func points(gain: Double, fadeIn: Double, fadeOut: Double, start: Double, length: Double,
                       speech: [ClosedRange<Double>]) -> [Point] {
        guard length > 0 else { return [] }
        let end = start + length
        // Fades longer than what is heard share it in proportion.
        let share = min(1, length / max(fadeIn + fadeOut, .ulpOfOne))
        let rise = fadeIn * share, fall = fadeOut * share

        // Speech too close together to come back up between is one stretch.
        var spoken: [ClosedRange<Double>] = []
        for range in speech.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = spoken.last, range.lowerBound - last.upperBound <= attack + release {
                spoken[spoken.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                spoken.append(range)
            }
        }
        spoken.removeAll { $0.upperBound + release <= start || $0.lowerBound - attack >= end }

        func faded(_ time: Double) -> Double {
            var level = 1.0
            if rise > 0 { level = min(level, (time - start) / rise) }
            if fall > 0 { level = min(level, (end - time) / fall) }
            return max(0, level)
        }
        func lowered(_ time: Double) -> Double {
            var level = 1.0
            for range in spoken {
                let into = time < range.lowerBound ? (range.lowerBound - time) / attack
                    : time > range.upperBound ? (time - range.upperBound) / release : 0
                level = min(level, loweredLevel + (1 - loweredLevel) * min(1, into))
            }
            return level
        }

        var times = [start, end, start + rise, end - fall]
        for range in spoken {
            times += [range.lowerBound - attack, range.lowerBound, range.upperBound, range.upperBound + release]
        }
        times = times.map { min(end, max(start, $0)) }.sorted()
        var unique: [Double] = []
        for time in times where unique.last.map({ time - $0 > 0.001 }) ?? true { unique.append(time) }

        var points: [Point] = []
        func add(_ time: Double) { points.append(Point(time: time, volume: gain * faded(time) * lowered(time))) }
        for (index, time) in unique.enumerated() {
            add(time)
            // A fade and a lowering at once make a curve, followed in short straight steps.
            guard index + 1 < unique.count else { break }
            let next = unique[index + 1]
            if faded(time) != faded(next), lowered(time) != lowered(next) {
                let steps = Int(((next - time) / 0.05).rounded(.up))
                for step in 1..<max(1, steps) { add(time + (next - time) * Double(step) / Double(steps)) }
            }
        }
        return points
    }

    // MARK: - Speech

    /// Stretches that sound like somebody talking, from the loudness of each `window`: above the room's own noise, with the
    /// breaths between words bridged and single knocks dropped. It hears level, not words.
    static func speech(levels: [Float], window: Double) -> [ClosedRange<Double>] {
        guard !levels.isEmpty else { return [] }
        let floor = levels.sorted()[levels.count / 10]
        // Capped, so a track that is talk from end to end is not taken for its own noise.
        let threshold = min(0.05, max(0.01, floor * 3))
        var ranges: [ClosedRange<Double>] = []
        for (index, level) in levels.enumerated() where level > threshold {
            let low = Double(index) * window, high = Double(index + 1) * window
            if let last = ranges.last, low - last.upperBound <= 0.6 {
                ranges[ranges.count - 1] = last.lowerBound...high
            } else {
                ranges.append(low...high)
            }
        }
        return ranges.filter { $0.upperBound - $0.lowerBound >= 0.15 }
    }
}
