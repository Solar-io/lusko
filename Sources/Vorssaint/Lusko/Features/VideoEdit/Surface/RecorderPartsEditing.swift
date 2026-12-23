// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the timeline does to the editor: the parts it shows, the selected one, and each edit as one step of undo.

import Foundation

extension RecorderEditorModel {

    var showsTimeline: Bool { timelineOn || !document.parts.isEmpty }

    /// The parts on the timeline; for an edit that is still a trim and cuts, the ones it would become.
    var timelineParts: [RecorderTimeline.Part] { document.asParts(duration: duration).parts }

    var timelineLayout: RecorderTimelineLayout {
        guard showsTimeline else { return RecorderTimelineLayout(duration: duration) }
        return RecorderTimelineLayout(duration: duration,
                                      map: document.asParts(duration: duration).finishedTimeMap(duration: duration),
                                      zoom: timelineZoom,
                                      start: timelineStart)
    }

    var selectedPartIndex: Int? {
        guard let selectedPartID else { return nil }
        return timelineParts.firstIndex { $0.id == selectedPartID }
    }

    func selectPart(_ id: UUID?) {
        if id != nil {
            for kind in [RecorderZoomLane.Kind.zoom, .text, .image, .blur] { selectLaneItem(kind, id: nil) }
            setCutSelection(nil)
        }
        selectedPartID = id
    }

    /// Up to where a part is about half a second wide on a narrow window.
    var maximumTimelineZoom: Double { max(1, outputDuration / 4) }

    /// Zooms about the playhead, so it stays where it was looked at.
    func zoomTimeline(by factor: Double) {
        let layout = timelineLayout
        let zoom = max(1, min(maximumTimelineZoom, layout.zoom * factor))
        let inView = currentTime >= layout.first && currentTime <= layout.first + layout.span
        let anchor = inView ? currentTime : layout.first + layout.span / 2
        let span = layout.length / zoom
        timelineStart = max(0, anchor - (anchor - layout.first) / layout.span * span)
        timelineZoom = zoom
    }

    func scrollTimeline(to start: Double) {
        let layout = timelineLayout
        timelineStart = max(0, min(start, layout.length - layout.span))
    }

    /// The part under the playhead and the moment of the recording there.
    private var splitPoint: (index: Int, source: Double)? {
        guard duration > 0 else { return nil }
        let map = document.asParts(duration: duration).finishedTimeMap(duration: duration)
        guard let index = map.segments.lastIndex(where: { $0.outputStart.seconds <= currentTime }) else { return nil }
        return (index, map.sourceTime(atOutput: currentTime))
    }

    var canSplit: Bool {
        guard let point = splitPoint else { return false }
        return document.splitting(part: point.index, at: point.source, duration: duration) != nil
    }

    func split() {
        guard let point = splitPoint,
              let next = document.splitting(part: point.index, at: point.source, duration: duration) else { return }
        applyParts(next)
    }

    func removeSelectedPart() {
        guard let index = selectedPartIndex, let next = document.removing(part: index, duration: duration) else { return }
        applyParts(next)
        // The neighbour is selected, so a second Delete still means a part.
        let neighbour = min(index, next.parts.count - 1)
        selectedPartID = next.parts[neighbour].id
        seekToPart(neighbour)
    }

    func setPartSpeed(_ index: Int, to speed: Double) {
        guard let next = document.speeding(part: index, to: speed, duration: duration) else { return }
        applyParts(next)
        selectedPartID = next.parts[index].id
        seekToPart(index)
    }

    func movePart(_ index: Int, to target: Int) {
        guard let next = document.moving(part: index, to: target, duration: duration) else { return }
        applyParts(next)
        selectedPartID = next.parts[target].id
        seekToPart(target)
    }

    /// One step of a drag on a part's end, between `beginDrag` and `endDrag`. The picture follows the end.
    func trimPart(_ index: Int, _ edge: RecorderTimeline.Edge, to source: Double) {
        guard let next = document.trimming(part: index, edge, to: source, duration: duration),
              next.parts != timelineParts else { return }
        pause()
        document = next
        let segments = timeMap.segments
        guard segments.indices.contains(index) else { return }
        let segment = segments[index]
        seekOutput(to: edge == .start ? segment.outputStart.seconds : max(segment.outputStart.seconds, segment.outputEnd - 0.05))
    }

    /// The stretch a part to cut can be moved in: the part it is in, or what the trim keeps.
    func cutBounds(around source: Double) -> ClosedRange<Double> {
        guard !document.parts.isEmpty else { return trim.start...trim.end }
        return document.parts.compactMap { $0.range(duration: duration) }.first { $0.contains(source) }
            ?? 0...max(0, duration)
    }

    func cutFromParts(_ range: ClosedRange<Double>) {
        guard let next = document.cutting(range, duration: duration) else { return }
        setCutSelection(nil)
        applyParts(next)
        seek(to: range.lowerBound)
    }

    private func seekToPart(_ index: Int) {
        let segments = timeMap.segments
        guard segments.indices.contains(index) else { return }
        seekOutput(to: segments[index].outputStart.seconds)
    }

    private func applyParts(_ next: RecorderEditDocument) {
        pause()
        endDrag()
        document = next
    }
}
