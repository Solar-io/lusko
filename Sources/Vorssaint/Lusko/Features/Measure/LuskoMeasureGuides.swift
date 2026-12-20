// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M3: guides, the distances between them, and the gaps between held
// objects (docs/lusko/MEASURE.md §2 rows 11-12). TEST-LINKED: no AppKit.
//
// A guide is a `LuskoGuide` (Capture+'s value type): the pixel column (vertical)
// or row (horizontal) it runs along the leading edge of. In Measure a guide is a
// HELD MARK (`LuskoMeasureMark.Kind.guide`), so it is added, picked, deleted one
// at a time, cleared all at once and undone by exactly the same `LuskoMeasureHeldSet`
// code as a held measurement; nothing here stores guides of its own.
//
// All coordinates are the capture's own pixels, top-left origin, on one display.

import CoreGraphics
import Foundation

/// A distance to draw: a line from `from` to `to` along `direction`, at pixel
/// `cross` on the other axis, with its length as the label.
struct LuskoMeasureDimension: Equatable {
    enum Kind: Equatable {
        /// Between two guides, or from the first / last guide to the display edge.
        case guideSpan
        /// Between two objects, or an object and a guide.
        case gap
    }

    enum Direction: Equatable {
        /// Measured left to right (the line is horizontal).
        case horizontal
        /// Measured top to bottom (the line is vertical).
        case vertical
    }

    let kind: Kind
    let direction: Direction
    /// Edge coordinates along `direction`, `from` < `to`.
    let from: Int
    let to: Int
    /// The row (for a horizontal line) or column (vertical) the line is drawn on.
    let cross: Int
    /// The label, filled in by the session (it knows units and scale).
    var text = ""

    var length: Int { to - from }
}

enum LuskoMeasureGuides {
    /// A guide within this many pixels of an edge found at the pointer snaps to it
    /// (same constant as `LuskoSmartSelect.defaultSnap`).
    static let snapRadius = 6

    /// Where a guide placed at pixel `at` lands. The edges of the uniform run
    /// through the pointer are the candidates: for a vertical guide, the leading edge
    /// of the run's first column (`left.stop`) and the edge just past its last
    /// (`right.stop + 1`); likewise for a horizontal guide with `up` and `down`. The
    /// nearest one within `radius` wins, the lower on a tie; a candidate off the
    /// capture (`width` for a run that reaches the right edge) is not a column. With
    /// no edge near, the guide stays on the pointer's own pixel.
    static func position(axis: LuskoGuide.Axis, buffer: LuskoPixelBuffer, at p: (x: Int, y: Int),
                         sensitivity: Int, radius: Int = snapRadius) -> Int {
        let raw = axis == .vertical ? p.x : p.y
        let limit = axis == .vertical ? buffer.width : buffer.height
        guard let m = LuskoRuler.measure(buffer, x: p.x, y: p.y, sensitivity: sensitivity) else { return raw }
        let candidates = axis == .vertical ? [m.left.stop, m.right.stop + 1] : [m.up.stop, m.down.stop + 1]
        var best: Int?
        for c in candidates where c >= 0 && c < limit && abs(c - raw) <= radius {
            if best == nil || abs(c - raw) < abs(best! - raw) { best = c }
        }
        return best ?? raw
    }

    /// The distances a set of guides on one display define. Vertical guides give
    /// horizontal distances (display left edge, each guide in order, display right
    /// edge); horizontal guides give vertical ones. Each is drawn on the row (or
    /// column) of the pointer, so it follows the pointer. A guide on the display's
    /// own edge, or two on the same pixel, make no zero-length distance. No guides on
    /// an axis, no distances on it.
    static func spans(of guides: [LuskoGuide], imageWidth: Int, imageHeight: Int,
                      crossX: Int, crossY: Int) -> [LuskoMeasureDimension] {
        func along(_ axis: LuskoGuide.Axis, limit: Int, cross: Int,
                   direction: LuskoMeasureDimension.Direction) -> [LuskoMeasureDimension] {
            let positions = Set(guides.filter { $0.axis == axis && $0.position >= 0 && $0.position < limit }
                .map(\.position))
            guard !positions.isEmpty else { return [] }
            let stops = Array(positions.union([0, limit])).sorted()
            return zip(stops, stops.dropFirst()).map { a, b in
                LuskoMeasureDimension(kind: .guideSpan, direction: direction, from: a, to: b, cross: cross)
            }
        }
        return along(.vertical, limit: imageWidth, cross: crossY, direction: .horizontal)
            + along(.horizontal, limit: imageHeight, cross: crossX, direction: .vertical)
    }
}

enum LuskoMeasureGap {
    /// The empty run between two pixel rects on one axis: edge to edge.
    struct Gap: Equatable {
        let from: Int
        let to: Int
        var length: Int { to - from }
    }

    /// The gap between `a` and `b` on each axis, in either order. nil on an axis
    /// where they overlap or touch. (Diagonal rects have both.)
    static func between(_ a: LuskoPixelRect, _ b: LuskoPixelRect) -> (horizontal: Gap?, vertical: Gap?) {
        func gap(_ aStart: Int, _ aLength: Int, _ bStart: Int, _ bLength: Int) -> Gap? {
            if bStart > aStart + aLength { return Gap(from: aStart + aLength, to: bStart) }
            if aStart > bStart + bLength { return Gap(from: bStart + bLength, to: aStart) }
            return nil
        }
        return (gap(a.x, a.width, b.x, b.width), gap(a.y, a.height, b.y, b.height))
    }

    /// The gaps to show for `reference`: in each of the four directions, the
    /// nearest other object or guide it faces (an object counts only when it
    /// overlaps the reference on the other axis, so a diagonal neighbour is not a
    /// gap in either direction). Drawn through the middle of the overlap (or of the
    /// reference, for a guide). Order: right, left, below, above.
    static func dimensions(reference r: LuskoPixelRect, others: [LuskoPixelRect],
                           guides: [LuskoGuide]) -> [LuskoMeasureDimension] {
        struct Candidate { let from: Int; let to: Int; let cross: Int }
        var right: Candidate?, left: Candidate?, below: Candidate?, above: Candidate?
        func nearer(_ current: Candidate?, _ c: Candidate) -> Candidate {
            guard let current else { return c }
            return c.to - c.from < current.to - current.from ? c : current
        }

        let rRight = r.x + r.width, rBottom = r.y + r.height
        for o in others {
            let gaps = between(r, o)
            let yOverlap = max(r.y, o.y) < min(rBottom, o.y + o.height)
            let xOverlap = max(r.x, o.x) < min(rRight, o.x + o.width)
            if let g = gaps.horizontal, yOverlap {
                let c = Candidate(from: g.from, to: g.to, cross: (max(r.y, o.y) + min(rBottom, o.y + o.height)) / 2)
                if g.from == rRight { right = nearer(right, c) } else { left = nearer(left, c) }
            }
            if let g = gaps.vertical, xOverlap {
                let c = Candidate(from: g.from, to: g.to, cross: (max(r.x, o.x) + min(rRight, o.x + o.width)) / 2)
                if g.from == rBottom { below = nearer(below, c) } else { above = nearer(above, c) }
            }
        }
        for g in guides {
            switch g.axis {
            case .vertical:
                let c = r.y + r.height / 2
                if g.position > rRight { right = nearer(right, Candidate(from: rRight, to: g.position, cross: c)) }
                if g.position < r.x { left = nearer(left, Candidate(from: g.position, to: r.x, cross: c)) }
            case .horizontal:
                let c = r.x + r.width / 2
                if g.position > rBottom { below = nearer(below, Candidate(from: rBottom, to: g.position, cross: c)) }
                if g.position < r.y { above = nearer(above, Candidate(from: g.position, to: r.y, cross: c)) }
            }
        }
        var out: [LuskoMeasureDimension] = []
        for c in [right, left] {
            if let c { out.append(LuskoMeasureDimension(kind: .gap, direction: .horizontal, from: c.from, to: c.to, cross: c.cross)) }
        }
        for c in [below, above] {
            if let c { out.append(LuskoMeasureDimension(kind: .gap, direction: .vertical, from: c.from, to: c.to, cross: c.cross)) }
        }
        return out
    }
}
