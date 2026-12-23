// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where a moment sits along the editor's lanes. On the simple film the line is the recording itself; on the timeline it is
// the finished video, zoomed and scrolled, and a stretch of the recording can lie in several pieces. TEST-LINKED and PURE.

import Foundation

struct RecorderTimelineLayout: Equatable {
    /// The recording's length.
    let duration: Double
    /// Nil on the simple film.
    var map: RecorderTimeMap?
    var zoom: Double = 1
    var start: Double = 0

    /// One piece of a stretch: where it is on the line, and which of the recording it is.
    struct Piece: Equatable {
        var line: ClosedRange<Double>
        var source: ClosedRange<Double>
    }

    var length: Double { max(0.001, map?.duration.seconds ?? duration) }
    /// How much of the line is in view.
    var span: Double { length / max(1, zoom) }
    var first: Double { max(0, min(start, length - span)) }

    /// Not clamped: what is scrolled out of view is outside 0...width.
    func x(_ time: Double, width: Double) -> Double { (time - first) / span * width }

    func time(atX x: Double, width: Double) -> Double {
        guard width > 0 else { return first }
        return max(0, min(length, first + x / width * span))
    }

    func source(atX x: Double, width: Double) -> Double {
        source(at: time(atX: x, width: width))
    }

    func source(at time: Double) -> Double {
        map?.sourceTime(atOutput: time) ?? time
    }

    /// Where a moment of the recording is; for one that was left out, where the nearest part to it begins.
    func time(ofSource source: Double, near playhead: Double = 0) -> Double {
        guard let map else { return source }
        return map.nearestOutput(toSource: source, near: playhead) ?? 0
    }

    /// A stretch of the recording as it lies on the line, in order. Parts that carry on from each other make one piece.
    func pieces(of source: ClosedRange<Double>) -> [Piece] {
        guard let map else { return [Piece(line: source, source: source)] }
        var pieces: [Piece] = []
        for segment in map.segments {
            let lower = max(source.lowerBound, segment.sourceStart)
            let upper = min(source.upperBound, segment.sourceEnd)
            guard upper - lower > 0.000_5 else { continue }
            let speed = segment.piece.speed
            let from = segment.outputStart.seconds + (lower - segment.sourceStart) / speed
            let to = from + (upper - lower) / speed
            if let last = pieces.last, abs(last.line.upperBound - from) < 0.002,
               abs(last.source.upperBound - lower) < 0.002 {
                pieces[pieces.count - 1] = Piece(line: last.line.lowerBound...to, source: last.source.lowerBound...upper)
            } else {
                pieces.append(Piece(line: from...to, source: lower...upper))
            }
        }
        return pieces
    }

    /// Where a part dropped with its middle at `time` goes among the others.
    func index(droppingPart part: Int, at time: Double) -> Int {
        guard let map else { return part }
        return map.segments.enumerated().filter { index, segment in
            index != part && segment.outputStart.seconds + segment.outputLength.seconds / 2 < time
        }.count
    }
}
