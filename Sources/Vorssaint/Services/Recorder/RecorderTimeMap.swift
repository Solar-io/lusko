// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreMedia

/// Answers every question about which moment of the recording is on screen
/// when. The composition, the composer's plan, the export and the editor all
/// read the same one, so they cannot disagree.
///
/// There are three clocks:
/// - source: the recording's own, which zooms, texts and blurs are keyed to;
/// - edited: the kept parts laid end to end, each at the speed it was recorded,
///   which the composer's per-frame plan is solved on;
/// - output: the finished video, with each part's speed and the whole video's.
///
/// A source moment can be in the output not at all, once, or several times.
struct RecorderTimeMap: Equatable, Sendable {
    /// One stretch of the source to be shown, in the order it is shown.
    struct Piece: Equatable, Sendable {
        /// What the composition inserts.
        let start: CMTime
        let length: CMTime
        /// What lookups read. A trim's and cuts' own times are kept unrounded
        /// here, so an edit saved before parts draws the frames it always did.
        let source: ClosedRange<Double>
        let speed: Double
        var transition: RecorderTimeline.Transition?
    }

    struct Segment: Equatable, Sendable {
        let piece: Piece
        /// Where the composition inserts it, before any retiming.
        let insertedAt: CMTime
        let editedStart: Double
        let outputStart: CMTime
        let outputLength: CMTime
        /// Which of the two video tracks holds it: a dissolve puts the incoming part on the other one.
        var lane = 0
        /// How much of its beginning is mixed with the end of the part before.
        var dissolve = CMTime.zero
        /// How long it takes to go to black and back at its beginning, on each side.
        var dip = 0.0

        var sourceStart: Double { piece.source.lowerBound }
        var sourceEnd: Double { piece.source.upperBound }
        var editedEnd: Double { editedStart + (sourceEnd - sourceStart) }
        var outputEnd: Double { (outputStart + outputLength).seconds }
    }

    /// What is on screen at a moment of the edited clock. Exactly on a join
    /// there are two answers, and an area kept unreadable has to honour both.
    struct Moment: Equatable {
        let source: Double
        let other: Double?
    }

    let segments: [Segment]
    let editedDuration: Double
    let duration: CMTime
    /// The one speed every part runs at, when they all agree.
    private let uniformSpeed: Double?

    /// A stretch the trim and the cuts keep.
    static func piece(keeping range: ClosedRange<Double>, speed: Double) -> Piece {
        Piece(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
              length: CMTime(seconds: range.upperBound - range.lowerBound,
                             preferredTimescale: 600),
              source: range,
              speed: speed)
    }

    /// A part of a list. Its times are rounded once, here, so that however many
    /// there are, the frames never drift from what the composition holds.
    static func piece(part range: ClosedRange<Double>, speed: Double,
                      transition: RecorderTimeline.Transition? = nil) -> Piece {
        let rounded = piece(keeping: range, speed: speed)
        let start = rounded.start.seconds
        return Piece(start: rounded.start,
                     length: rounded.length,
                     source: start...(start + rounded.length.seconds),
                     speed: speed,
                     transition: transition)
    }

    init(pieces: [Piece]) {
        let pieces = pieces.filter { $0.length.seconds > 0 && $0.speed > 0 }
        let first = pieces.first?.speed
        // Parts that overlap cannot be placed by scaling the whole line.
        let dissolves = pieces.dropFirst().contains { $0.transition?.kind == .dissolve && $0.transition!.duration > 0 }
        let shared = !dissolves && pieces.allSatisfy { $0.speed == first } ? first ?? 1 : nil
        uniformSpeed = shared
        var lane = 0

        var segments: [Segment] = []
        var inserted = CMTime.zero
        var edited = 0.0
        var output = CMTime.zero
        for piece in pieces {
            let end = inserted + piece.length
            var dissolve = CMTime.zero
            var dip = 0.0
            if let previous = segments.last, let transition = piece.transition, transition.duration > 0 {
                // Never more than half of either neighbour, so no more than two parts are ever on screen.
                let limit = min(previous.outputLength.seconds / 2, piece.length.seconds / piece.speed / 2)
                switch transition.kind {
                case .dissolve:
                    dissolve = CMTime(seconds: min(transition.duration, limit), preferredTimescale: 60_000)
                    output = output - dissolve
                    lane = 1 - lane
                case .fadeThroughBlack:
                    dip = min(transition.duration / 2, limit)
                }
            }
            let outputEnd: CMTime
            if let speed = shared {
                // Scaled from the start of the video, so that rounding does not
                // add up from one part to the next.
                outputEnd = Self.scaled(end, by: speed)
            } else {
                outputEnd = output + Self.scaled(piece.length, by: piece.speed)
            }
            let segment = Segment(piece: piece,
                                  insertedAt: inserted,
                                  editedStart: edited,
                                  outputStart: output,
                                  outputLength: outputEnd - output,
                                  lane: lane,
                                  dissolve: dissolve,
                                  dip: dip)
            segments.append(segment)
            inserted = end
            edited = segment.editedEnd
            output = outputEnd
        }
        self.segments = segments
        editedDuration = edited
        duration = output
    }

    private static func scaled(_ time: CMTime, by speed: Double) -> CMTime {
        speed == 1 ? time : CMTime(seconds: time.seconds / speed, preferredTimescale: 60_000)
    }

    var hasDissolve: Bool { segments.contains { $0.dissolve > .zero } }

    /// The moments the finished video passes through black, and how long each side takes.
    var dips: [RecorderFade.Dip] {
        segments.filter { $0.dip > 0 }.map { RecorderFade.Dip(at: $0.outputStart.seconds, half: $0.dip) }
    }

    var changesSpeed: Bool { segments.contains { $0.piece.speed != 1 } }

    /// Set when the whole video can be retimed in one step.
    var wholeSpeed: Double? { uniformSpeed }

    // MARK: - Lookups

    /// How close counts as on a join: far below one frame.
    private static let onJoin = 0.000_001
    /// One tick of the source times, which callers' own times may miss by.
    private static let tick = 1.0 / 600

    func editedTime(atOutput seconds: Double) -> Double {
        if let uniformSpeed { return seconds * uniformSpeed }
        guard let segment = segments.last(where: { $0.outputStart.seconds <= seconds + Self.onJoin })
        else { return 0 }
        let within = (seconds - segment.outputStart.seconds) * segment.piece.speed
        return min(segment.editedEnd, segment.editedStart + max(0, within))
    }

    /// On a join that only skips forward, as a cut does, the moment belongs to
    /// the part that is ending. On one that jumps back, it belongs to the part
    /// that is starting.
    func moment(atEdited seconds: Double) -> Moment {
        guard let index = segments.firstIndex(where: { seconds <= $0.editedEnd + Self.onJoin }) else {
            return Moment(source: segments.last?.sourceEnd ?? 0, other: nil)
        }
        let segment = segments[index]
        if seconds >= segment.editedEnd - Self.onJoin, segments.indices.contains(index + 1) {
            let ending = segment.sourceEnd
            let starting = segments[index + 1].sourceStart
            return starting >= ending
                ? Moment(source: ending, other: starting)
                : Moment(source: starting, other: ending)
        }
        let within = max(0, seconds - segment.editedStart)
        return Moment(source: min(segment.sourceEnd, segment.sourceStart + within), other: nil)
    }

    func sourceTime(atOutput seconds: Double) -> Double {
        moment(atEdited: editedTime(atOutput: max(0, seconds))).source
    }

    /// Every place in the finished video that shows a moment of the source, in
    /// order.
    func outputTimes(forSource source: Double) -> [Double] {
        var result: [Double] = []
        for segment in segments
        where source >= segment.sourceStart - Self.tick && source <= segment.sourceEnd + Self.tick {
            let within = min(segment.sourceEnd - segment.sourceStart,
                             max(0, source - segment.sourceStart))
            let output = segment.outputStart.seconds + within / segment.piece.speed
            // Where two parts touch, both ends name the same frame.
            if let last = result.last, abs(output - last) <= Self.tick { continue }
            result.append(output)
        }
        return result
    }

    /// Where to put the playhead for a moment of the source: the showing nearest
    /// to where it is now, or for a moment that is gone, the start of the part
    /// that begins nearest to it.
    func nearestOutput(toSource source: Double, near output: Double) -> Double? {
        if let time = outputTimes(forSource: source).min(by: {
            abs($0 - output) < abs($1 - output)
        }) {
            return time
        }
        return segments.min {
            abs($0.sourceStart - source) < abs($1.sourceStart - source)
        }?.outputStart.seconds
    }
}
