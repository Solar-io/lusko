// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The timeline: the finished video as a row of parts, each with its pictures and sound. Click to select, drag to move,
// drag an end to trim. The ruler above scrubs; zoomed in, the bar below scrolls.

import AppKit
import SwiftUI

struct RecorderTimelineView: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject private var thumbnails: RecorderThumbnailCache
    @ObservedObject private var l10n = L10n.shared

    /// The part being moved and how far it has been dragged.
    @State private var moving: (index: Int, by: CGFloat)?
    /// The end being trimmed, with the line as it was when the drag began: trimming changes the line under the pointer.
    @State private var trimming: (index: Int, edge: RecorderTimeline.Edge, source: Double, secondsPerPoint: Double)?
    @State private var scrollGrab: Double?
    @State private var hovering = false
    @State private var scrollMonitor: Any?

    private static let space = "recorderTimeline"
    private static let handleWidth: CGFloat = 9
    private static let partHeight: CGFloat = 66
    private static let tileWidth: CGFloat = 84

    init(model: RecorderEditorModel) {
        self.model = model
        thumbnails = model.timelineThumbnails
    }

    private var strings: LuskoTimelineStrings { LuskoTimelineStrings.for(l10n.language) }

    var body: some View {
        let layout = model.timelineLayout
        VStack(spacing: 3) {
            ruler(layout).frame(height: 16)
            parts(layout).frame(height: Self.partHeight)
            scrollRow(layout).frame(height: 28)
        }
        .onHover { hovering = $0 }
        .onChange(of: model.currentTime) { _, time in follow(time) }
        .onAppear { watchScrolling() }
        .onDisappear {
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            scrollMonitor = nil
        }
    }

    // MARK: - Ruler

    private func ruler(_ layout: RecorderTimelineLayout) -> some View {
        GeometryReader { proxy in
            let width = Double(proxy.size.width)
            let step = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
                .first { $0 / layout.span * width >= 64 } ?? 1_200
            let marks = Array(stride(from: (layout.first / step).rounded(.up) * step,
                                     through: layout.first + layout.span, by: step))
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        model.seekOutput(to: layout.time(atX: Double(value.location.x), width: width))
                    })
                ForEach(marks, id: \.self) { mark in
                    Text(label(mark, step: step))
                        .font(.system(size: 9, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: CGFloat(layout.x(mark, width: width)) + 2, y: 2)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
        }
    }

    private func label(_ seconds: Double, step: Double) -> String {
        let whole = RecorderSupport.elapsedLabel(seconds: Int(seconds))
        return step < 1 && seconds != seconds.rounded() ? whole + ".5" : whole
    }

    // MARK: - Parts

    private func parts(_ layout: RecorderTimelineLayout) -> some View {
        GeometryReader { proxy in
            let width = Double(proxy.size.width)
            let segments = layout.map?.segments ?? []
            let ids = model.timelineParts.map(\.id)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(ids, segments.indices)), id: \.0) { id, index in
                    part(id, index: index, segment: segments[index], layout: layout, width: width)
                }
                joins(ids, segments: segments, layout: layout, width: width)
                fades(layout, width: width)
                if let selection = model.cutSelection {
                    cutSelection(selection, layout: layout, width: width)
                }
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: Self.partHeight)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .offset(x: CGFloat(layout.x(model.currentTime, width: width)) - 1)
                    .allowsHitTesting(false)
            }
            .frame(width: proxy.size.width, height: Self.partHeight, alignment: .topLeading)
            .coordinateSpace(.named(Self.space))
            .clipped()
        }
    }

    /// Between two parts: how one gives way to the next.
    private func joins(_ ids: [UUID], segments: [RecorderTimeMap.Segment], layout: RecorderTimelineLayout,
                       width: Double) -> some View {
        ForEach(Array(zip(ids, segments.indices).dropFirst()), id: \.0) { id, index in
            let segment = segments[index]
            // The middle of a dissolve, where the two parts share the line.
            let x = layout.x(segment.outputStart.seconds + segment.dissolve.seconds / 2, width: width)
            let kind = model.timelineParts.first { $0.id == id }?.transition?.kind
            if x > 0, x < width, moving == nil {
                Menu {
                    Picker(strings.transition, selection: Binding(
                        get: { kind }, set: { model.setTransition(index, to: $0) })) {
                        Text(strings.transitionNone).tag(RecorderTimeline.Transition.Kind?.none)
                        Text(strings.dissolve).tag(RecorderTimeline.Transition.Kind?.some(.dissolve))
                        Text(strings.fadeThroughBlack).tag(RecorderTimeline.Transition.Kind?.some(.fadeThroughBlack))
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: kind == nil ? "arrow.left.and.right" : "square.on.square.intersection.dashed")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(kind == nil ? Color.black.opacity(0.6) : Color.accentColor))
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .screenshotSafeHelp(strings.transition)
                .accessibilityLabel(strings.transition)
                .offset(x: CGFloat(x) - 14, y: (Self.partHeight - 28) / 2)
                .zIndex(2)
            }
        }
    }

    /// Where the video comes up from black and goes down to it.
    @ViewBuilder
    private func fades(_ layout: RecorderTimelineLayout, width: Double) -> some View {
        let fade = RecorderFade(opening: model.document.openingFade, closing: model.document.closingFade,
                                duration: layout.length)
        ForEach([(0, fade.rise, true), (layout.length - fade.fall, fade.fall, false)], id: \.2) { start, length, rising in
            if length > 0 {
                let from = layout.x(start, width: width), to = layout.x(start + length, width: width)
                LinearGradient(colors: [.black, .black.opacity(0)],
                               startPoint: rising ? .leading : .trailing, endPoint: rising ? .trailing : .leading)
                    .frame(width: CGFloat(to - from), height: Self.partHeight)
                    .offset(x: CGFloat(from))
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func part(_ id: UUID, index: Int, segment: RecorderTimeMap.Segment,
                      layout: RecorderTimelineLayout, width: Double) -> some View {
        let from = layout.x(segment.outputStart.seconds, width: width)
        let to = layout.x(segment.outputEnd, width: width)
        // Only what is in view is drawn: zoomed in, a part can be many windows wide.
        let lower = max(from + 1, -Double(Self.handleWidth))
        let upper = min(to - 1, width + Double(Self.handleWidth))
        let dragged = moving?.index == index
        if upper > lower || dragged {
            let shown = CGFloat(max(2, upper - lower))
            let selected = model.selectedPartID == id
            ZStack(alignment: .topLeading) {
                pictures(segment, from: lower, width: Double(shown), layout: layout, lineWidth: width)
                waveform(from: lower, layout: layout, lineWidth: width, segment: segment)
                    .frame(width: shown, height: 22)
                    .offset(y: Self.partHeight - 22)
                    .allowsHitTesting(false)
                if let speed = speed(of: id), speed != 1 {
                    Text(RecorderExportSpeedControl.label(speed, l10n.language))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
                        .offset(x: Self.handleWidth + 3, y: 4)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: shown, height: Self.partHeight, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.28), lineWidth: selected ? 3 : 1)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if moving == nil { model.selectPart(id) }
                        moving = (index, value.translation.width)
                    }
                    .onEnded { value in
                        moving = nil
                        let middle = (from + to) / 2 + Double(value.translation.width)
                        model.movePart(index, to: layout.index(droppingPart: index,
                                                               at: layout.time(atX: middle, width: width)))
                    }
            )
            .onTapGesture(coordinateSpace: .named(Self.space)) { location in
                model.selectPart(id)
                model.seekOutput(to: layout.time(atX: Double(location.x), width: width))
            }
            .overlay(alignment: .leading) { handle(index, .start, segment: segment, layout: layout, width: width) }
            .overlay(alignment: .trailing) { handle(index, .end, segment: segment, layout: layout, width: width) }
            .opacity(dragged ? 0.75 : 1)
            .offset(x: CGFloat(lower) + (dragged ? moving?.by ?? 0 : 0))
            .zIndex(dragged ? 1 : 0)
        }
    }

    private func speed(of id: UUID) -> Double? {
        model.timelineParts.first { $0.id == id }?.speed
    }

    private func handle(_ index: Int, _ edge: RecorderTimeline.Edge, segment: RecorderTimeMap.Segment,
                        layout: RecorderTimelineLayout, width: Double) -> some View {
        Capsule()
            .fill(Color.white.opacity(0.85))
            .frame(width: 3, height: Self.partHeight * 0.4)
            .frame(width: Self.handleWidth, height: Self.partHeight)
            .background(Color.black.opacity(0.35))
            .contentShape(Rectangle().inset(by: -3))
            .onHover { inside in (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let held = trimming ?? (index, edge, edge == .start ? segment.sourceStart : segment.sourceEnd,
                                                layout.span / max(1, width) * segment.piece.speed)
                        if trimming == nil {
                            model.selectPart(model.timelineParts.indices.contains(index) ? model.timelineParts[index].id : nil)
                            model.beginDrag()
                        }
                        trimming = held
                        model.trimPart(held.index, held.edge,
                                       to: held.source + Double(value.translation.width) * held.secondsPerPoint)
                    }
                    .onEnded { _ in
                        trimming = nil
                        model.endDrag()
                    }
            )
    }

    /// Pictures on a grid fixed to the line, so scrolling slides them instead of swapping them.
    private func pictures(_ segment: RecorderTimeMap.Segment, from: Double, width: Double,
                          layout: RecorderTimelineLayout, lineWidth: Double) -> some View {
        let tile = Double(Self.tileWidth)
        let origin = layout.x(0, width: lineWidth)
        let first = Int(((from - origin) / tile).rounded(.down))
        let last = max(first, Int(((from + width - origin) / tile).rounded(.down)))
        return ZStack(alignment: .topLeading) {
            Color(white: 0.18)
            ForEach(first...last, id: \.self) { number in
                let left = origin + Double(number) * tile
                let middle = layout.time(atX: left + tile / 2, width: lineWidth)
                let source = min(segment.sourceEnd - 0.01,
                                 max(segment.sourceStart,
                                     segment.sourceStart + (middle - segment.outputStart.seconds) * segment.piece.speed))
                if let image = picture(at: source) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: Self.tileWidth, height: Self.partHeight)
                        .clipped()
                        .offset(x: CGFloat(left - from))
                }
            }
        }
        .frame(width: CGFloat(width), height: Self.partHeight, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    /// A moment of the reel, from whichever file it lies in.
    private func picture(at source: Double) -> CGImage? {
        guard let clip = model.document.clip(at: source) else {
            return thumbnails.image(of: model.sourceAsset.url, at: source)
        }
        guard clip.kind == .movie else { return thumbnails.image(of: clip, folder: model.take.folder) }
        return thumbnails.image(of: model.clipURL(clip), at: max(0, source - clip.start))
    }

    private func waveform(from: Double, layout: RecorderTimelineLayout, lineWidth: Double,
                          segment: RecorderTimeMap.Segment) -> some View {
        let tracks = RecorderAudioSource.allCases.compactMap { source -> (Color, [Float])? in
            guard let peaks = model.audioWaveforms[source], !peaks.isEmpty else { return nil }
            let tint: Color = source == .system ? .blue : .purple
            return (model.keepsAudio(source) ? tint : tint.opacity(0.25), peaks)
        }
        let duration = max(0.001, model.duration)
        return Canvas { context, size in
            guard !tracks.isEmpty else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.55)))
            let step = 3.0
            for x in stride(from: 0.0, to: Double(size.width), by: step) {
                func source(_ at: Double) -> Double {
                    segment.sourceStart + (layout.time(atX: from + at, width: lineWidth) - segment.outputStart.seconds)
                        * segment.piece.speed
                }
                let lower = source(x), upper = source(x + step)
                for (tint, peaks) in tracks {
                    let count = Double(peaks.count)
                    let start = max(0, min(peaks.count - 1, Int(lower / duration * count)))
                    let end = max(start, min(peaks.count - 1, Int(upper / duration * count)))
                    let peak = peaks[start...end].max() ?? 0
                    let height = max(1, CGFloat(peak) * (size.height - 2))
                    context.fill(Path(CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height)),
                                 with: .color(tint.opacity(0.85)))
                }
            }
        }
    }

    // MARK: - The part to cut

    @ViewBuilder
    private func cutSelection(_ selection: ClosedRange<Double>, layout: RecorderTimelineLayout,
                              width: Double) -> some View {
        ForEach(Array(layout.pieces(of: selection).enumerated()), id: \.offset) { _, piece in
            let from = CGFloat(layout.x(piece.line.lowerBound, width: width))
            let to = CGFloat(layout.x(piece.line.upperBound, width: width))
            Rectangle()
                .fill(Color.red.opacity(0.35))
                .overlay { Rectangle().strokeBorder(Color.red, lineWidth: 1.5) }
                .frame(width: max(2, to - from), height: Self.partHeight)
                .offset(x: from)
                .allowsHitTesting(false)
            ForEach([RecorderTimeline.Edge.start, .end], id: \.self) { edge in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.red)
                    .frame(width: 12, height: Self.partHeight)
                    .contentShape(Rectangle().inset(by: -5))
                    .offset(x: edge == .start ? from : to - 12)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            model.moveCutEdge(edge,
                                              to: layout.source(atX: Double(value.location.x), width: width),
                                              shortest: 28 / max(1, width) * layout.span)
                        })
            }
        }
    }

    // MARK: - Zoom and scroll

    private func scrollRow(_ layout: RecorderTimelineLayout) -> some View {
        HStack(spacing: 6) {
            GeometryReader { proxy in
                let width = Double(proxy.size.width)
                let thumb = max(28, width * layout.span / layout.length)
                let travel = max(0.001, layout.length - layout.span)
                if layout.zoom > 1 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.06))
                        Capsule().fill(Color.white.opacity(0.32))
                            .frame(width: CGFloat(thumb))
                            .offset(x: CGFloat(layout.first / travel * (width - thumb)))
                    }
                    .frame(height: 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            // Taken where it was grabbed; a press beside the thumb brings its middle there.
                            let left = layout.first / travel * (width - thumb)
                            let start = Double(value.startLocation.x)
                            let grab = scrollGrab ?? (start >= left && start <= left + thumb ? start - left : thumb / 2)
                            scrollGrab = grab
                            model.scrollTimeline(to: (Double(value.location.x) - grab) / max(1, width - thumb) * travel)
                        }
                        .onEnded { _ in scrollGrab = nil })
                }
            }
            zoomButton("minus.magnifyingglass", help: strings.zoomOut, factor: 0.5)
                .disabled(layout.zoom <= 1)
            zoomButton("plus.magnifyingglass", help: strings.zoomIn, factor: 2)
                .disabled(layout.zoom >= model.maximumTimelineZoom)
        }
    }

    private func zoomButton(_ symbol: String, help: String, factor: Double) -> some View {
        Button { model.zoomTimeline(by: factor) } label: {
            Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .screenshotSafeHelp(help)
        .accessibilityLabel(help)
    }

    /// Playing past the edge turns the page.
    private func follow(_ time: Double) {
        guard model.isPlaying else { return }
        let layout = model.timelineLayout
        if layout.zoom > 1, time < layout.first || time > layout.first + layout.span { model.scrollTimeline(to: time) }
    }

    private func watchScrolling() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let layout = model.timelineLayout
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : 0
            guard hovering, layout.zoom > 1, delta != 0 else { return event }
            model.scrollTimeline(to: layout.first - Double(delta) / 600 * layout.span)
            return nil
        }
    }
}
