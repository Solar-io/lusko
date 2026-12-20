// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25): the geometry behind
// Lusko's annotation kinds. Pure CoreGraphics numbers in, numbers out: the curve
// of a bendable arrow and its head, a spotlight's lit area, a magnifier's source
// and lens and leader, where a callout's tail leaves its body, hit-testing for
// each, the wobble of a hand-drawn outline, and where a pasted image sits.
//
// TEST-LINKED: no AppKit. Every entry point refuses a point or size that is not
// finite or is absurdly large (`LuskoGeo.limit`) BEFORE it squares, divides or
// converts anything, so a corrupt annotation can only draw nothing: it can never
// trap, hang or allocate.

import CoreGraphics
import Foundation

enum LuskoGeo {
    /// No coordinate is meaningfully past this; it also keeps every square below
    /// from overflowing a Double.
    static let limit: CGFloat = 1e7

    static func sane(_ value: CGFloat) -> Bool { value.isFinite && abs(value) <= limit }

    static func sane(_ point: CGPoint) -> Bool { sane(point.x) && sane(point.y) }

    static func sane(_ size: CGSize) -> Bool { sane(size.width) && sane(size.height) }

    static func sane(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && sane(rect.origin) && sane(rect.size)
    }

    static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }

    /// A rectangle spanned by two corners, whichever way round they are.
    static func rect(from first: CGPoint, to second: CGPoint) -> CGRect? {
        guard sane(first), sane(second) else { return nil }
        return CGRect(x: min(first.x, second.x), y: min(first.y, second.y),
                      width: abs(second.x - first.x), height: abs(second.y - first.y))
    }

    static func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(second.x - first.x, second.y - first.y)
    }

    static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(point, start) }
        let t = clamp(((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared, 0, 1)
        return distance(point, CGPoint(x: start.x + t * dx, y: start.y + t * dy))
    }
}

// MARK: - Bendable arrow

enum LuskoCurve {
    static let segments = 24

    /// The one control point of a quadratic curve from `start` to `end` that bows
    /// out by `bend` of the distance between them, positive to the left of the
    /// direction of travel (image space has y pointing down). Zero length gives
    /// the point itself; a bend that is not finite is no bend.
    static func control(start: CGPoint, end: CGPoint, bend: Double) -> CGPoint? {
        guard LuskoGeo.sane(start), LuskoGeo.sane(end) else { return nil }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        guard length > 0 else { return mid }
        let amount = bend.isFinite ? CGFloat(min(max(bend, -1), 1)) : 0
        // (dy, -dx) / length is the unit normal to the left of travel.
        return CGPoint(x: mid.x + dy / length * amount * length,
                       y: mid.y - dx / length * amount * length)
    }

    static func point(at t: CGFloat, start: CGPoint, control: CGPoint, end: CGPoint) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }

    /// The curve as a polyline, ends included.
    static func flattened(start: CGPoint, end: CGPoint, bend: Double) -> [CGPoint]? {
        guard let control = control(start: start, end: end, bend: bend) else { return nil }
        return (0...segments).map {
            point(at: CGFloat($0) / CGFloat(segments), start: start, control: control, end: end)
        }
    }

    static func length(of polyline: [CGPoint]) -> CGFloat {
        zip(polyline, polyline.dropFirst()).reduce(0) { $0 + LuskoGeo.distance($1.0, $1.1) }
    }

    /// Distance from `point` to the curve, or nil when the curve is not drawable.
    static func distance(from point: CGPoint, start: CGPoint, end: CGPoint, bend: Double) -> CGFloat? {
        guard LuskoGeo.sane(point), let line = flattened(start: start, end: end, bend: bend) else { return nil }
        return zip(line, line.dropFirst())
            .map { LuskoGeo.distance(from: point, toSegment: $0.0, $0.1) }
            .min()
    }

    /// Everything needed to draw one curved arrow.
    struct Plan: Equatable {
        /// The shaft: a quadratic curve. It stops where a head starts.
        var shaftStart: CGPoint
        var control: CGPoint
        var shaftEnd: CGPoint
        /// Triangles as tip, then the two base corners. Empty for no head.
        var endHead: [CGPoint]
        var startHead: [CGPoint]
        /// The whole curve's flattened length, in pixels.
        var length: CGFloat
    }

    /// The head's length for a line of this width on a curve of this length: about
    /// 3.5 widths, never under 12, never more than half the curve (so a short arrow
    /// keeps a visible shaft).
    static func headLength(strokeWidth: CGFloat, pathLength: CGFloat) -> CGFloat {
        let wanted = max(3.5 * max(strokeWidth, 0), 12)
        return min(wanted, max(pathLength, 0) * 0.5)
    }

    /// Nil for an arrow that has no length (both ends the same point), or ends
    /// that are not finite. `strokeWidth` is in pixels.
    static func plan(start: CGPoint, end: CGPoint, bend: Double, strokeWidth: CGFloat,
                     heads: LuskoArrowHeads) -> Plan? {
        guard strokeWidth.isFinite,
              let control = control(start: start, end: end, bend: bend),
              let line = flattened(start: start, end: end, bend: bend) else { return nil }
        let total = length(of: line)
        guard total >= 1 else { return nil }
        let headLen = heads == .none ? 0 : headLength(strokeWidth: strokeWidth, pathLength: total)
        var shaftStart = start
        var shaftEnd = end
        var endHead: [CGPoint] = []
        var startHead: [CGPoint] = []
        if heads != .none {
            // The tangent at an end points along the curve; when the control point
            // sits on that end (bend 0 at zero offset) fall back to the chord.
            let endDirection = unit(from: control, to: end) ?? unit(from: start, to: end)
            let startDirection = unit(from: control, to: start) ?? unit(from: end, to: start)
            if let endDirection {
                endHead = head(tip: end, direction: endDirection, length: headLen)
                shaftEnd = CGPoint(x: end.x - endDirection.dx * headLen * 0.85,
                                   y: end.y - endDirection.dy * headLen * 0.85)
            }
            if heads == .both, let startDirection {
                startHead = head(tip: start, direction: startDirection, length: headLen)
                shaftStart = CGPoint(x: start.x - startDirection.dx * headLen * 0.85,
                                     y: start.y - startDirection.dy * headLen * 0.85)
            }
        }
        return Plan(shaftStart: shaftStart, control: control, shaftEnd: shaftEnd,
                    endHead: endHead, startHead: startHead, length: total)
    }

    static func unit(from first: CGPoint, to second: CGPoint) -> CGVector? {
        let dx = second.x - first.x
        let dy = second.y - first.y
        let length = hypot(dx, dy)
        guard length.isFinite, length > 1e-9 else { return nil }
        return CGVector(dx: dx / length, dy: dy / length)
    }

    /// A head: the tip, then two corners `length` back and `0.45 * length` to each
    /// side.
    static func head(tip: CGPoint, direction: CGVector, length: CGFloat) -> [CGPoint] {
        let back = CGPoint(x: tip.x - direction.dx * length, y: tip.y - direction.dy * length)
        let half = length * 0.45
        return [tip,
                CGPoint(x: back.x - direction.dy * half, y: back.y + direction.dx * half),
                CGPoint(x: back.x + direction.dy * half, y: back.y - direction.dx * half)]
    }
}

// MARK: - Spotlight

enum LuskoSpotlight {
    /// The lit area: the rectangle between the two corners, cut to the picture.
    /// Nil when the corners are not finite, the area is under one pixel in either
    /// direction, or none of it is on the picture (so a spotlight dragged off the
    /// edge draws nothing rather than blacking the whole capture out).
    static func hole(from first: CGPoint, to second: CGPoint, imageSize: CGSize) -> CGRect? {
        guard let rect = LuskoGeo.rect(from: first, to: second),
              LuskoGeo.sane(imageSize), imageSize.width >= 1, imageSize.height >= 1 else { return nil }
        let clipped = rect.intersection(CGRect(origin: .zero, size: imageSize))
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        return clipped
    }

    static func corner(of hole: CGRect, shape: LuskoShape) -> CGFloat {
        shape == .rounded ? min(hole.width, hole.height) * 0.18 : 0
    }

    /// Hit-test: the lit area (with the tolerance), never the dimmed rest.
    static func hits(_ point: CGPoint, from first: CGPoint, to second: CGPoint,
                     tolerance: CGFloat) -> Bool {
        guard LuskoGeo.sane(point), LuskoGeo.sane(tolerance),
              let rect = LuskoGeo.rect(from: first, to: second) else { return false }
        return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }
}

// MARK: - Magnifier

enum LuskoMagnifier {
    struct Plan: Equatable {
        /// The part of the picture that is enlarged, inside the picture.
        var source: CGRect
        /// The lens: a square around the lens centre, sides twice the radius.
        var lens: CGRect
        /// The enlargement actually used (less than asked when the source had to
        /// shrink to fit a small picture).
        var effectiveZoom: CGFloat
        /// A line from the lens edge to the spot being enlarged; nil when the spot
        /// is under the lens.
        var leaderFrom: CGPoint?
        var leaderTo: CGPoint?
    }

    /// `target` is the spot to enlarge, `lensCenter` where the enlargement shows,
    /// `radius` the lens radius in pixels, `zoom` the enlargement (clamped to
    /// 1.25...10). The source square keeps its size and slides to stay inside the
    /// picture; only a picture smaller than the square shrinks it. Nil for points
    /// that are not finite, a radius that is not positive, or a picture with no
    /// area.
    static func plan(target: CGPoint, lensCenter: CGPoint, radius: CGFloat, zoom: Double,
                     imageSize: CGSize) -> Plan? {
        guard LuskoGeo.sane(target), LuskoGeo.sane(lensCenter), LuskoGeo.sane(radius), radius > 0,
              LuskoGeo.sane(imageSize), imageSize.width >= 1, imageSize.height >= 1 else { return nil }
        let shorter = min(imageSize.width, imageSize.height)
        // A lens larger than the picture could never show more than the picture.
        let r = min(radius, shorter / 2)
        let z = zoom.isFinite ? CGFloat(min(max(zoom, 1.25), 10)) : 2.5
        let side = min(max(2 * r / z, 2), shorter)
        let origin = CGPoint(x: LuskoGeo.clamp(target.x - side / 2, 0, imageSize.width - side),
                             y: LuskoGeo.clamp(target.y - side / 2, 0, imageSize.height - side))
        let source = CGRect(x: origin.x, y: origin.y, width: side, height: side)
        let lens = CGRect(x: lensCenter.x - r, y: lensCenter.y - r, width: 2 * r, height: 2 * r)
        var from: CGPoint?
        var to: CGPoint?
        let gap = LuskoGeo.distance(target, lensCenter)
        if gap > r + 1e-6 {
            from = CGPoint(x: lensCenter.x + (target.x - lensCenter.x) / gap * r,
                           y: lensCenter.y + (target.y - lensCenter.y) / gap * r)
            to = CGPoint(x: LuskoGeo.clamp(target.x, source.minX, source.maxX),
                         y: LuskoGeo.clamp(target.y, source.minY, source.maxY))
        }
        return Plan(source: source, lens: lens, effectiveZoom: 2 * r / side, leaderFrom: from, leaderTo: to)
    }

    /// The pixels to copy from the picture: whole pixels containing the source,
    /// kept inside the picture. Nil when nothing is left.
    static func pixelRect(of source: CGRect, imageSize: CGSize) -> CGRect? {
        guard LuskoGeo.sane(source), LuskoGeo.sane(imageSize) else { return nil }
        let whole = source.integral.intersection(CGRect(origin: .zero, size: imageSize))
        guard !whole.isNull, whole.width >= 1, whole.height >= 1 else { return nil }
        return whole
    }

    static func hits(_ point: CGPoint, target: CGPoint, lensCenter: CGPoint, radius: CGFloat,
                     tolerance: CGFloat) -> Bool {
        guard LuskoGeo.sane(point), LuskoGeo.sane(target), LuskoGeo.sane(lensCenter),
              LuskoGeo.sane(radius), LuskoGeo.sane(tolerance), radius > 0 else { return false }
        if LuskoGeo.distance(point, lensCenter) <= radius + tolerance / 2 { return true }
        // The leader and the spot being enlarged: a person grabs those too.
        if LuskoGeo.distance(point, target) <= tolerance { return true }
        return LuskoGeo.distance(from: point, toSegment: lensCenter, target) <= tolerance / 2
    }
}

// MARK: - Callout (pointy label)

enum LuskoCallout {
    struct Plan: Equatable {
        var body: CGRect
        var corner: CGFloat
        /// Base corner, tip, base corner; nil when the tip is inside the body.
        var tail: [CGPoint]?
    }

    /// The body is `textSize` plus `padding` all round, centred on `center`; the
    /// tail runs from the side of the body that faces `tip` to `tip`. The side is
    /// the one the tip lies furthest towards measured in half-sides, so a wide label
    /// and a tall one both pick the side a person would expect. Nil for anything
    /// not finite or a size that is not positive.
    static func plan(tip: CGPoint, center: CGPoint, textSize: CGSize, padding: CGFloat,
                     baseWidth: CGFloat) -> Plan? {
        guard LuskoGeo.sane(tip), LuskoGeo.sane(center), LuskoGeo.sane(textSize),
              LuskoGeo.sane(padding), LuskoGeo.sane(baseWidth),
              textSize.width > 0, textSize.height > 0, padding >= 0, baseWidth > 0,
              textSize.width <= 20000, textSize.height <= 20000 else { return nil }
        let width = textSize.width + 2 * padding
        let height = textSize.height + 2 * padding
        let body = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        let corner = min(padding * 1.2, min(width, height) / 2)
        guard !body.contains(tip) else { return Plan(body: body, corner: corner, tail: nil) }
        let dx = (tip.x - center.x) / (width / 2)
        let dy = (tip.y - center.y) / (height / 2)
        let horizontal = abs(dx) >= abs(dy)
        let sideLength = horizontal ? height : width
        let half = min(baseWidth / 2, sideLength / 4)
        // Keep the base off the rounded corners when the side is long enough.
        let lowest = (horizontal ? body.minY : body.minX) + corner + half
        let highest = (horizontal ? body.maxY : body.maxX) - corner - half
        let wanted = horizontal ? tip.y : tip.x
        let middle = lowest <= highest ? LuskoGeo.clamp(wanted, lowest, highest)
                                       : (horizontal ? body.midY : body.midX)
        let first: CGPoint
        let second: CGPoint
        if horizontal {
            let x = dx > 0 ? body.maxX : body.minX
            first = CGPoint(x: x, y: middle - half)
            second = CGPoint(x: x, y: middle + half)
        } else {
            let y = dy > 0 ? body.maxY : body.minY
            first = CGPoint(x: middle - half, y: y)
            second = CGPoint(x: middle + half, y: y)
        }
        return Plan(body: body, corner: corner, tail: [first, tip, second])
    }

    static func hits(_ point: CGPoint, plan: Plan, tolerance: CGFloat) -> Bool {
        guard LuskoGeo.sane(point), LuskoGeo.sane(tolerance) else { return false }
        if plan.body.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point) { return true }
        guard let tail = plan.tail, tail.count == 3 else { return false }
        if contains(point, triangle: tail) { return true }
        return LuskoGeo.distance(point, tail[1]) <= tolerance
    }

    /// Point-in-triangle by signs of the edge cross products (either winding).
    static func contains(_ point: CGPoint, triangle: [CGPoint]) -> Bool {
        guard triangle.count == 3 else { return false }
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let one = cross(triangle[0], triangle[1], point)
        let two = cross(triangle[1], triangle[2], point)
        let three = cross(triangle[2], triangle[0], point)
        let negative = one < 0 || two < 0 || three < 0
        let positive = one > 0 || two > 0 || three > 0
        return !(negative && positive)
    }
}

// MARK: - Shapes

enum LuskoShapeGeometry {
    /// Hit-test the way upstream's boxes do: the edge ring always answers; the
    /// inside answers only when `includeInterior`, so a tap inside a box can still
    /// place something new.
    static func hits(_ point: CGPoint, shape: LuskoShape, rect: CGRect, tolerance: CGFloat,
                     includeInterior: Bool) -> Bool {
        guard LuskoGeo.sane(point), LuskoGeo.sane(rect), LuskoGeo.sane(tolerance) else { return false }
        let box = rect.standardized
        switch shape {
        case .rectangle, .rounded:
            guard box.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point) else { return false }
            if includeInterior { return true }
            let inner = box.insetBy(dx: tolerance, dy: tolerance)
            return inner.width <= 0 || inner.height <= 0 || !inner.contains(point)
        case .oval:
            let outerA = box.width / 2 + tolerance / 2
            let outerB = box.height / 2 + tolerance / 2
            guard outerA > 0, outerB > 0 else { return false }
            let nx = (point.x - box.midX) / outerA
            let ny = (point.y - box.midY) / outerB
            guard nx * nx + ny * ny <= 1 else { return false }
            if includeInterior { return true }
            let innerA = box.width / 2 - tolerance
            let innerB = box.height / 2 - tolerance
            guard innerA > 0, innerB > 0 else { return true }
            let ix = (point.x - box.midX) / innerA
            let iy = (point.y - box.midY) / innerB
            return ix * ix + iy * iy > 1
        }
    }
}

// MARK: - Hand-drawn outlines

enum LuskoHandDrawn {
    /// SplitMix64: small, fixed, and the same on every machine, so a hand-drawn
    /// outline looks the same on screen, in the file and after a paste.
    struct Generator {
        var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// A value in -1...1.
        mutating func signed() -> CGFloat {
            CGFloat(Double(next() >> 11) / Double(1 << 53)) * 2 - 1
        }
    }

    static let maxVertices = 4000

    /// Moves every point by up to `amplitude` in each direction. The ends are moved
    /// too, which is the point: a hand never lands exactly. Empty for a polyline
    /// that is not finite.
    static func jittered(_ points: [CGPoint], seed: UInt64, amplitude: CGFloat) -> [CGPoint] {
        guard amplitude.isFinite, amplitude >= 0, points.count <= maxVertices,
              points.allSatisfy({ LuskoGeo.sane($0) }) else { return [] }
        var generator = Generator(seed: seed)
        return points.map {
            CGPoint(x: $0.x + generator.signed() * amplitude, y: $0.y + generator.signed() * amplitude)
        }
    }

    /// A rectangle's outline as a closed loop that overshoots its start by a little,
    /// each side broken into pieces no longer than `step` and wobbled.
    static func rectOutline(_ rect: CGRect, seed: UInt64, amplitude: CGFloat, step: CGFloat) -> [CGPoint] {
        guard LuskoGeo.sane(rect), rect.width > 0, rect.height > 0, step.isFinite, step >= 1 else { return [] }
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.minY)]
        var points: [CGPoint] = []
        for index in 0..<4 {
            let from = corners[index]
            let to = corners[index + 1]
            let length = LuskoGeo.distance(from, to)
            let pieces = min(max(Int((length / step).rounded(.up)), 1), 200)
            for piece in 0..<pieces {
                let t = CGFloat(piece) / CGFloat(pieces)
                points.append(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            }
        }
        // Back past the start, along the first side, so the loop does not close.
        points.append(CGPoint(x: rect.minX + (rect.maxX - rect.minX) * 0.04, y: rect.minY))
        return jittered(points, seed: seed, amplitude: amplitude)
    }

    /// An ellipse's outline: points on the ellipse, wobbled, running a little past
    /// a full turn.
    static func ovalOutline(_ rect: CGRect, seed: UInt64, amplitude: CGFloat) -> [CGPoint] {
        guard LuskoGeo.sane(rect), rect.width > 0, rect.height > 0 else { return [] }
        let count = 48
        var points: [CGPoint] = []
        for index in 0...(count + 2) {
            let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(count)
            points.append(CGPoint(x: rect.midX + cos(angle) * rect.width / 2,
                                  y: rect.midY + sin(angle) * rect.height / 2))
        }
        return jittered(points, seed: seed, amplitude: amplitude)
    }
}

// MARK: - Image overlay

enum LuskoOverlayGeometry {
    /// Where a picture of `imageSize` sits in `box`: as large as fits with its shape
    /// kept, centred. Nil for a size or box that is not positive and finite.
    static func fit(imageSize: CGSize, in box: CGRect) -> CGRect? {
        guard LuskoGeo.sane(imageSize), LuskoGeo.sane(box),
              imageSize.width > 0, imageSize.height > 0, box.width > 0, box.height > 0 else { return nil }
        let factor = min(box.width / imageSize.width, box.height / imageSize.height)
        guard factor.isFinite, factor > 0 else { return nil }
        let size = CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
        return CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The box for a pasted picture: no larger than 60 percent of the shorter side
    /// of the capture, no bigger than it is, centred.
    static func initialBox(imageSize: CGSize, in canvas: CGSize) -> CGRect? {
        guard LuskoGeo.sane(imageSize), LuskoGeo.sane(canvas),
              imageSize.width > 0, imageSize.height > 0, canvas.width > 0, canvas.height > 0 else { return nil }
        let longest = max(imageSize.width, imageSize.height)
        let limit = min(canvas.width, canvas.height) * 0.6
        let factor = min(1, limit / longest)
        let size = CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
        return CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
