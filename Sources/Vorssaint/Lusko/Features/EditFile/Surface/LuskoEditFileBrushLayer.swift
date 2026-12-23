// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's brush on the picture: it takes the mouse, shows a ring as large as what it covers, and lays red over what has
// been painted. It is its own layer, so painting never draws the picture again. APP-ONLY.

import AppKit
import SwiftUI

struct LuskoEditFileBrushLayer: View {
    @ObservedObject var brush: LuskoEditFileBrush
    /// Points on screen for each of the picture's pixels.
    let zoom: CGFloat
    /// How far beside the picture a stroke may start, so its edge is as easy to paint as its middle.
    private static let reach: CGFloat = 60

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: Self.reach, y: Self.reach)
            let painted = path(wider: 0)
            // A light edge around the red, which alone would not show on something red.
            context.drawLayer { edge in
                edge.clip(to: painted, options: .inverse)
                edge.fill(path(wider: 1.5), with: .color(.white.opacity(0.9)))
            }
            context.fill(painted, with: .color(Color(.sRGB, red: 0.93, green: 0.2, blue: 0.16, opacity: 0.5)))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { brush.paint(at: onPicture($0.location), zoom: zoom) }
            .onEnded { _ in brush.lift() })
        .onContinuousHover { phase in
            switch phase {
            case .active: LuskoEditFileBrushCursor.of(size: brush.size).set()
            case .ended: NSCursor.arrow.set()
            }
        }
        .padding(-Self.reach)
        .onDisappear { NSCursor.arrow.set() }
        .accessibilityHidden(true)
    }

    private func onPicture(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - Self.reach, y: point.y - Self.reach) }

    /// Everything painted as one shape, so strokes that cross are no darker there.
    private func path(wider extra: CGFloat) -> Path {
        let all = CGMutablePath()
        for stroke in brush.strokes {
            guard let first = stroke.points.first else { continue }
            let line = CGMutablePath()
            line.move(to: CGPoint(x: first.x * zoom, y: first.y * zoom))
            for point in stroke.points.dropFirst() { line.addLine(to: CGPoint(x: point.x * zoom, y: point.y * zoom)) }
            // A click alone is a line to where it already is, which a round cap turns into a dot.
            if stroke.points.count == 1 { line.addLine(to: CGPoint(x: first.x * zoom + 0.01, y: first.y * zoom)) }
            all.addPath(line.copy(strokingWithWidth: (stroke.radius * zoom + extra) * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
        }
        return Path(all)
    }
}

/// The brush's size over the middle of the picture while its slider moves.
struct LuskoEditFileBrushSize: View {
    @ObservedObject var brush: LuskoEditFileBrush

    var body: some View {
        if brush.isSizing {
            Image(nsImage: LuskoEditFileBrushCursor.ring(size: brush.size))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A ring with a dark and a light line, to be seen on any picture.
enum LuskoEditFileBrushCursor {
    private static var last: (size: Double, cursor: NSCursor)?

    static func of(size: Double) -> NSCursor {
        if let last, last.size == size { return last.cursor }
        let image = ring(size: size)
        let cursor = NSCursor(image: image, hotSpot: NSPoint(x: image.size.width / 2, y: image.size.height / 2))
        last = (size, cursor)
        return cursor
    }

    static func ring(size: Double) -> NSImage {
        // The middle of the light line is the edge of what is painted.
        let side = (size + 6).rounded(.up)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            let circle = NSBezierPath(ovalIn: NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size))
            NSColor.black.withAlphaComponent(0.55).setStroke()
            circle.lineWidth = 3.5
            circle.stroke()
            NSColor.white.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            return true
        }
    }
}
