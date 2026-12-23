// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The edits the timeline makes to the list of parts: split, delete, move, speed up or slow down, trim one, and cut a stretch out. Each takes a
// document and gives the next one, or nil when it cannot be done. TEST-LINKED and PURE.

import Foundation

extension RecorderEditDocument {

    /// The same video said as parts, which is what every edit on the timeline starts from. A trim and cuts become the
    /// stretches they keep. The names are the same every time, so a part can be selected before anything is changed.
    func asParts(duration: Double) -> RecorderEditDocument {
        guard parts.isEmpty, duration > 0 else { return self }
        var next = self
        next.parts = RecorderTimeline.normalized(
            parts: keptRanges(duration: duration).enumerated().map { index, range in
                RecorderTimeline.Part(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index)) ?? UUID(),
                                      start: range.lowerBound,
                                      end: range.upperBound >= duration - 0.001 ? 0 : range.upperBound)
            },
            duration: duration)
        guard !next.parts.isEmpty else { return self }
        next.trimStart = 0
        next.trimEnd = 0
        next.cuts = []
        return next
    }

    /// One part made two that touch, at a moment of the recording inside it.
    func splitting(part index: Int, at source: Double, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard next.parts.indices.contains(index),
              let range = next.parts[index].range(duration: duration) else { return nil }
        let at = (source * 600).rounded() / 600
        let shortest = RecorderTimeline.minimumCut
        guard at - range.lowerBound >= shortest, range.upperBound - at >= shortest else { return nil }
        var second = next.parts[index]
        second.id = UUID()
        second.start = at
        second.transition = nil
        next.parts[index].end = at
        next.parts.insert(second, at: index + 1)
        return next
    }

    /// The video never loses its last part.
    func removing(part index: Int, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard next.parts.count > 1, next.parts.indices.contains(index) else { return nil }
        next.parts.remove(at: index)
        return next
    }

    /// One part faster or slower, picture and sound; the others keep their own speed.
    func speeding(part index: Int, to speed: Double, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        let speed = RecorderExportTiming(speed: speed).speed
        guard next.parts.indices.contains(index), next.parts[index].speed != speed else { return nil }
        next.parts[index].speed = speed
        return next
    }

    /// The part at `index` moved so that it is the `target`th.
    func moving(part index: Int, to target: Int, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard next.parts.indices.contains(index), next.parts.indices.contains(target), index != target else { return nil }
        next.parts.insert(next.parts.remove(at: index), at: target)
        return next
    }

    /// One end of a part moved to a moment of the recording. It stops at what another part shows, so dragging an end never
    /// shows a moment twice, and short of its own other end.
    func trimming(part index: Int, _ edge: RecorderTimeline.Edge, to source: Double,
                  duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard next.parts.indices.contains(index),
              let range = next.parts[index].range(duration: duration), source.isFinite else { return nil }
        let others = next.parts.indices.filter { $0 != index }.compactMap { next.parts[$0].range(duration: duration) }
        let shortest = min(RecorderTimeline.minimumSegment, range.upperBound - range.lowerBound)
        // And never past its own clip into the next file on the reel.
        let clip = next.clip(at: range.lowerBound)
        switch edge {
        case .start:
            let floor = max(clip?.start ?? 0, others.filter { $0.upperBound <= range.lowerBound + 0.001 }
                .map(\.upperBound).max() ?? 0)
            next.parts[index].start = max(floor, min(source, range.upperBound - shortest))
        case .end:
            let ceiling = min(clip?.end ?? duration, others.filter { $0.lowerBound >= range.upperBound - 0.001 }
                .map(\.lowerBound).min() ?? duration)
            let end = min(ceiling, max(source, range.lowerBound + shortest))
            next.parts[index].end = end >= duration - 0.001 && next.reel.isEmpty ? 0 : end
        }
        return next
    }

    /// How long the card or still that the `index`th part shows stays up.
    func lasting(part index: Int, _ seconds: Double, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard next.parts.indices.contains(index), let range = next.parts[index].range(duration: duration),
              let clip = next.clip(at: range.lowerBound), clip.kind != .movie, seconds.isFinite else { return nil }
        let end = min(clip.end, range.lowerBound + max(RecorderTimeline.minimumSegment, seconds))
        guard abs(end - range.upperBound) > 0.001 else { return nil }
        next.parts[index].end = end
        return next
    }

    /// How the `index`th part arrives from the one before it. The first has nothing before it.
    func transitioning(part index: Int, _ kind: RecorderTimeline.Transition.Kind?,
                       duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        guard index > 0, next.parts.indices.contains(index), next.parts[index].transition?.kind != kind else { return nil }
        next.parts[index].transition = kind.map { RecorderTimeline.Transition(kind: $0) }
        return next
    }

    /// A stretch of the recording taken out of whichever parts show it. Nil when that would leave next to nothing.
    func cutting(_ cut: ClosedRange<Double>, duration: Double) -> RecorderEditDocument? {
        var next = asParts(duration: duration)
        let shortest = RecorderTimeline.minimumCut
        var changed = false
        next.parts = next.parts.flatMap { part -> [RecorderTimeline.Part] in
            guard let range = part.range(duration: duration),
                  cut.upperBound > range.lowerBound, cut.lowerBound < range.upperBound else { return [part] }
            changed = true
            var kept: [RecorderTimeline.Part] = []
            if cut.lowerBound - range.lowerBound >= shortest {
                var before = part
                before.end = cut.lowerBound
                kept.append(before)
            }
            if range.upperBound - cut.upperBound >= shortest {
                var after = part
                if !kept.isEmpty {
                    after.id = UUID()
                    after.transition = nil
                }
                after.start = cut.upperBound
                kept.append(after)
            }
            return kept
        }
        let left = next.parts.compactMap { $0.range(duration: duration) }.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return changed && left >= RecorderTimeline.minimumSegment ? next : nil
    }
}
