// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Draws the per-reading menu bar indicators (columns, graphs, meters,
/// gauges, pies and two-line rate text) from a `MenuBarIndicatorSpec`.
///
/// Images draw lazily, so `labelColor` and the translucent wells resolve
/// against whichever appearance the menu bar has when macOS draws them,
/// light or dark, the same way the existing metric blocks do.
enum MenuBarIndicatorDrawing {
    private static let labelFont = NSFont.systemFont(ofSize: 6.1, weight: .semibold)
    private static let meterFont = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .semibold)
    static let textFont = NSFont.monospacedDigitSystemFont(ofSize: 9.4, weight: .medium)
    private static let arrowFont = NSFont.systemFont(ofSize: 9.6, weight: .bold)
    private static let textLineHeight: CGFloat = 10
    private static let markerWidth: CGFloat = 7
    private static let markerGap: CGFloat = 3
    private static let titleGap: CGFloat = 4

    /// Track behind a fill, and the faint well and rim of a graph frame.
    private static var trackColor: NSColor { NSColor.labelColor.withAlphaComponent(0.22) }
    private static var wellColor: NSColor { NSColor.labelColor.withAlphaComponent(0.10) }
    private static var rimColor: NSColor { NSColor.labelColor.withAlphaComponent(0.45) }
    private static var baselineColor: NSColor { NSColor.labelColor.withAlphaComponent(0.30) }

    static func size(of spec: MenuBarIndicatorSpec) -> NSSize {
        let body = MenuBarIndicatorGeometry.bodyWidth(of: spec.shape) ?? textPairWidth(spec.shape)
        let width = MenuBarIndicatorGeometry.labelColumn(spec.label) + body
        return NSSize(width: ceil(width), height: MenuBarIndicatorGeometry.height)
    }

    static func image(for spec: MenuBarIndicatorSpec) -> NSImage {
        let size = size(of: spec)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()
            draw(spec, in: rect)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = spec.label
        return image
    }

    /// A bitmap of `image` as drawn under `appearance`, for previews that sit
    /// on a fixed background instead of the real menu bar.
    static func rasterized(_ image: NSImage, appearance: NSAppearance, scale: CGFloat = 2) -> NSImage {
        let size = image.size
        guard size.width > 0, size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(ceil(size.width * scale)),
                                         pixelsHigh: Int(ceil(size.height * scale)),
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0) else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        appearance.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        let output = NSImage(size: size)
        output.addRepresentation(rep)
        return output
    }

    // MARK: - Layout

    private static func draw(_ spec: MenuBarIndicatorSpec, in rect: NSRect) {
        var x: CGFloat = 0
        if let label = spec.label {
            drawStackedLabel(label, height: rect.height)
            x = CGFloat(MenuBarIndicatorGeometry.labelWidth + MenuBarIndicatorGeometry.labelGap)
        }
        let bodyHeight = CGFloat(MenuBarIndicatorGeometry.bodyHeight)
        let bodyY = (rect.height - bodyHeight) / 2
        let bodyWidth = rect.width - x
        let body = NSRect(x: x, y: bodyY, width: bodyWidth, height: bodyHeight)

        switch spec.shape {
        case let .column(level, tint):
            drawColumn(level: level, tint: tint, in: body)
        case let .meter(level, text, tint):
            drawMeter(level: level, text: text, tint: tint, in: body)
        case let .gauge(level, segments):
            drawGauge(level: level, segments: segments, in: body)
        case let .pie(level, tint):
            drawPie(level: level, tint: tint, in: body)
        case let .graph(levels, tint):
            drawGraph(levels: levels, tint: tint, in: body)
        case let .textPair(rows, reserve):
            drawTextPair(rows: rows, reserve: reserve, in: NSRect(x: x, y: 0, width: bodyWidth, height: rect.height))
        case let .rateGraph(up, down, upTint, downTint, framed):
            drawRateGraph(up: up, down: down, upTint: upTint, downTint: downTint, framed: framed, in: body)
        }
    }

    /// Three letters stacked in a narrow column, as the Bars style does.
    private static func drawStackedLabel(_ label: String, height: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.labelColor]
        let width = CGFloat(MenuBarIndicatorGeometry.labelWidth)
        let rowHeight = (height - 2) / 3
        for (index, character) in label.prefix(3).map(String.init).enumerated() {
            let size = (character as NSString).size(withAttributes: attributes)
            let y = height - 1 - rowHeight * CGFloat(index + 1) + (rowHeight - size.height) / 2
            (character as NSString).draw(at: NSPoint(x: (width - size.width) / 2, y: y), withAttributes: attributes)
        }
    }

    private static func color(_ tint: MenuBarIndicatorTint) -> NSColor {
        switch tint {
        case .label:
            return .labelColor
        case let .rgb(hex):
            let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            let value = UInt64(digits, radix: 16) ?? 0
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: 1)
        }
    }

    /// A short dash across an empty track: the reading is missing, not zero.
    private static func drawMissing(in rect: NSRect) {
        NSColor.secondaryLabelColor.setStroke()
        let dash = NSBezierPath()
        dash.move(to: NSPoint(x: rect.midX - 2.5, y: rect.midY))
        dash.line(to: NSPoint(x: rect.midX + 2.5, y: rect.midY))
        dash.lineWidth = 1
        dash.stroke()
    }

    // MARK: - Shapes

    private static func drawColumn(level: Int?, tint: MenuBarIndicatorTint, in body: NSRect) {
        let track = NSRect(x: body.minX, y: body.minY,
                           width: CGFloat(MenuBarIndicatorGeometry.columnWidth), height: body.height)
        let path = NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5)
        trackColor.setFill()
        path.fill()
        guard let level else { return drawMissing(in: track) }
        guard level > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let fillHeight = track.height * CGFloat(level) / CGFloat(MenuBarIndicatorGeometry.columnSteps)
        color(tint).setFill()
        NSRect(x: track.minX, y: track.minY, width: track.width, height: max(1, fillHeight)).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawMeter(level: Int?, text: String, tint: MenuBarIndicatorTint, in body: NSRect) {
        let barHeight: CGFloat = 6
        let bar = NSRect(x: body.minX, y: body.minY + 1, width: body.width, height: barHeight)
        let path = NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2)
        trackColor.setFill()
        path.fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: meterFont, .foregroundColor: NSColor.labelColor]
        let textSize = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: body.maxX - textSize.width, y: bar.maxY + 0.5),
                                withAttributes: attributes)
        guard let level else { return drawMissing(in: bar) }
        guard level > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        color(tint).setFill()
        let width = bar.width * CGFloat(level) / CGFloat(MenuBarIndicatorGeometry.meterSteps)
        NSRect(x: bar.minX, y: bar.minY, width: max(1, width), height: bar.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A half disc swept from the left edge over the top, like a dial.
    private static func drawGauge(level: Int?, segments: [MenuBarGaugeSegment], in body: NSRect) {
        let radius = CGFloat(MenuBarIndicatorGeometry.gaugeWidth) / 2
        // The half disc's own box (radius tall) sits centred in the body.
        let center = NSPoint(x: body.minX + radius, y: body.minY + (body.height - radius) / 2)
        func sector(from start: Double, to end: Double) -> NSBezierPath {
            let path = NSBezierPath()
            path.move(to: center)
            path.appendArc(withCenter: center, radius: radius,
                           startAngle: CGFloat(180 - 180 * start), endAngle: CGFloat(180 - 180 * end),
                           clockwise: true)
            path.close()
            return path
        }
        trackColor.setFill()
        sector(from: 0, to: 1).fill()
        guard level != nil else {
            return drawMissing(in: NSRect(x: body.minX, y: center.y, width: radius * 2, height: radius))
        }
        let steps = Double(MenuBarIndicatorGeometry.gaugeSteps)
        for segment in segments where segment.to > segment.from {
            color(segment.tint).setFill()
            sector(from: Double(segment.from) / steps, to: Double(segment.to) / steps).fill()
        }
    }

    /// A full disc filled clockwise from twelve o'clock.
    private static func drawPie(level: Int?, tint: MenuBarIndicatorTint, in body: NSRect) {
        let diameter = CGFloat(MenuBarIndicatorGeometry.pieDiameter)
        let circle = NSRect(x: body.minX, y: body.midY - diameter / 2, width: diameter, height: diameter)
        trackColor.setFill()
        NSBezierPath(ovalIn: circle).fill()
        guard let level else { return drawMissing(in: circle) }
        guard level > 0 else { return }
        let steps = MenuBarIndicatorGeometry.pieSteps
        color(tint).setFill()
        if level >= steps {
            NSBezierPath(ovalIn: circle).fill()
            return
        }
        let center = NSPoint(x: circle.midX, y: circle.midY)
        let path = NSBezierPath()
        path.move(to: center)
        path.appendArc(withCenter: center, radius: diameter / 2, startAngle: 90,
                       endAngle: 90 - 360 * CGFloat(level) / CGFloat(steps), clockwise: true)
        path.close()
        path.fill()
    }

    /// The faint rounded well with a rim that frames a graph.
    private static func drawWell(_ rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        wellColor.setFill()
        path.fill()
        rimColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        return NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 2.5, yRadius: 2.5)
    }

    /// Points for samples placed one per point, newest at the right edge.
    private static func points(_ levels: [Int], steps: Int, in rect: NSRect, upward: Bool = true,
                               baseline: CGFloat? = nil) -> [NSPoint] {
        guard !levels.isEmpty, steps > 0 else { return [] }
        let base = baseline ?? rect.minY
        let span = baseline == nil ? rect.height : rect.height / 2
        let startX = rect.maxX - CGFloat(levels.count - 1)
        return levels.enumerated().map { index, level in
            let offset = span * CGFloat(level) / CGFloat(steps)
            return NSPoint(x: startX + CGFloat(index), y: upward ? base + offset : base - offset)
        }
    }

    private static func area(_ points: [NSPoint], base: CGFloat) -> NSBezierPath? {
        guard let first = points.first, let last = points.last else { return nil }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: first.x, y: base))
        points.forEach { path.line(to: $0) }
        path.line(to: NSPoint(x: last.x, y: base))
        path.close()
        return path
    }

    private static func line(_ points: [NSPoint], width: CGFloat) -> NSBezierPath? {
        guard let first = points.first else { return nil }
        let path = NSBezierPath()
        path.move(to: first)
        points.dropFirst().forEach { path.line(to: $0) }
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        return path
    }

    private static func drawGraph(levels: [Int], tint: MenuBarIndicatorTint, in body: NSRect) {
        let frame = NSRect(x: body.minX, y: body.minY,
                           width: CGFloat(MenuBarIndicatorGeometry.graphWidth), height: body.height)
        let clip = drawWell(frame)
        let inset = CGFloat(MenuBarIndicatorGeometry.graphInset)
        let inner = frame.insetBy(dx: inset, dy: inset)
        let samples = points(levels, steps: MenuBarIndicatorGeometry.graphSteps, in: inner)
        guard !samples.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        let fill = color(tint)
        fill.withAlphaComponent(tint == .label ? 0.32 : 0.45).setFill()
        area(samples, base: inner.minY - 1)?.fill()
        fill.setStroke()
        line(samples, width: 1.1)?.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Upload above the middle line, download below, on one shared scale.
    private static func drawRateGraph(up: [Int], down: [Int], upTint: MenuBarIndicatorTint,
                                      downTint: MenuBarIndicatorTint, framed: Bool, in body: NSRect) {
        let width = CGFloat(framed ? MenuBarIndicatorGeometry.rateGraphWidth : MenuBarIndicatorGeometry.rateLineWidth)
        let frame = NSRect(x: body.minX, y: body.minY, width: width, height: body.height)
        let inset = CGFloat(MenuBarIndicatorGeometry.graphInset)
        let inner = framed ? frame.insetBy(dx: inset, dy: inset) : frame.insetBy(dx: 0, dy: inset)
        let clip = framed ? drawWell(frame) : NSBezierPath(rect: frame)
        let mid = (inner.midY * 2).rounded() / 2
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        baselineColor.setFill()
        NSRect(x: inner.minX, y: mid - 0.25, width: inner.width, height: 0.5).fill()
        let steps = MenuBarIndicatorGeometry.rateGraphHalfSteps
        let halves: [([Int], MenuBarIndicatorTint, Bool)] = [(up, upTint, true), (down, downTint, false)]
        for (levels, tint, upward) in halves {
            let samples = points(levels, steps: steps, in: inner, upward: upward, baseline: mid)
            guard !samples.isEmpty else { continue }
            let tone = color(tint)
            tone.withAlphaComponent(framed ? 0.40 : 0.25).setFill()
            area(samples, base: mid)?.fill()
            tone.setStroke()
            line(samples, width: framed ? 1.0 : 1.1)?.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Text pairs

    private static var textAttributes: [NSAttributedString.Key: Any] {
        [.font: textFont, .foregroundColor: NSColor.labelColor]
    }

    private static func textPairWidth(_ shape: MenuBarIndicatorSpec.Shape) -> Double {
        guard case let .textPair(rows, reserve) = shape else { return 0 }
        let sizing: [NSAttributedString.Key: Any] = [.font: textFont]
        let values = rows.map(\.value) + [reserve]
        let valueWidth = values.map { ($0 as NSString).size(withAttributes: sizing).width }.max() ?? 0
        let lead = leadWidth(rows)
        return Double(ceil(lead + valueWidth + 1))
    }

    /// Room on the left for markers or titles ("F:", "U:"), if any row has one.
    private static func leadWidth(_ rows: [MenuBarIndicatorTextRow]) -> CGFloat {
        let sizing: [NSAttributedString.Key: Any] = [.font: textFont]
        if rows.contains(where: { $0.marker != .none }) { return markerWidth + markerGap }
        let titles = rows.map(\.title).filter { !$0.isEmpty }
        guard !titles.isEmpty else { return 0 }
        return (titles.map { ($0 as NSString).size(withAttributes: sizing).width }.max() ?? 0) + titleGap
    }

    private static func drawTextPair(rows: [MenuBarIndicatorTextRow], reserve: String, in rect: NSRect) {
        let attributes = textAttributes
        let sample = ((rows.first?.value ?? reserve) as NSString).size(withAttributes: attributes)
        let contentHeight = textLineHeight + sample.height
        let bottomY = (rect.height - contentHeight) / 2
        // Markers hug the widest value on screen now, not the reserved
        // width, so the spare room sits to their left instead of between
        // the dot/arrow and its number.
        let widestValue = rows.prefix(2).map { ($0.value as NSString).size(withAttributes: attributes).width }.max() ?? 0
        let markerX = max(rect.minX, rect.maxX - 0.5 - widestValue - markerGap - markerWidth)
        for (index, row) in rows.prefix(2).enumerated() {
            let y = bottomY + textLineHeight * CGFloat(1 - index)
            let valueSize = (row.value as NSString).size(withAttributes: attributes)
            (row.value as NSString).draw(at: NSPoint(x: rect.maxX - valueSize.width - 0.5, y: y),
                                         withAttributes: attributes)
            let middle = y + sample.height / 2
            switch row.marker {
            case .none:
                // Titles share the value color: a dimmed system color
                // washes out over a translucent menu bar.
                if !row.title.isEmpty {
                    (row.title as NSString).draw(at: NSPoint(x: rect.minX, y: y), withAttributes: attributes)
                }
            case .dot, .ring:
                let diameter: CGFloat = 5
                let dot = NSRect(x: markerX + (markerWidth - diameter) / 2, y: middle - diameter / 2,
                                 width: diameter, height: diameter)
                if row.marker == .dot {
                    color(row.tint).setFill()
                    NSBezierPath(ovalIn: dot).fill()
                } else {
                    color(row.tint).setStroke()
                    let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.6, dy: 0.6))
                    ring.lineWidth = 1.2
                    ring.stroke()
                }
            case .upArrow, .downArrow:
                let glyph = row.marker == .upArrow ? "↑" : "↓"
                let arrowAttributes: [NSAttributedString.Key: Any] = [.font: arrowFont,
                                                                       .foregroundColor: color(row.tint)]
                let size = (glyph as NSString).size(withAttributes: arrowAttributes)
                (glyph as NSString).draw(at: NSPoint(x: markerX + (markerWidth - size.width) / 2,
                                                     y: middle - size.height / 2),
                                         withAttributes: arrowAttributes)
            }
        }
    }
}
