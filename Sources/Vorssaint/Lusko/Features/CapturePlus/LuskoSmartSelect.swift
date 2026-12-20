// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. Smart selection (matrix rows C10, C11; docs/lusko/WPG-SHOTTR.md
// section 23): press A to trim a selection to its content and snap it to the
// edges of UI elements, Command-click to select the object under the pointer.
// TEST-LINKED and PURE (CoreGraphics only).
//
// Everything works on a `LuskoPixelBuffer` (the G2 sRGB copy) and `LuskoPixelRect`
// (inclusive whole pixels), and reuses the ruler's colour distance and flood fill
// so "an edge" means the same thing in the ruler, here, and in the inspector.
//
// MEMORY. A capture of a 5K display is 59 MB as RGBA; copying it whole for one
// key press would be wasteful and its flood-fill bitmap as large again. The live
// half asks `analysisWindow` for a square no bigger than `maxWindowSide` around
// the pointer and only that is copied.

import CoreGraphics
import Foundation

enum LuskoSmartSelect {
    /// Largest side, in pixels, of the part of a capture analysed for one
    /// Command-click. 2048 x 2048 x (4 bytes + 1 flag) is 21 MB at most.
    static let maxWindowSide = 2048
    /// A selection or object must have at least this many pixels on each side.
    static let minimumSide = 2
    /// Default distance, in pixels, within which a trimmed edge snaps to an
    /// element's edge.
    static let defaultSnap = 6
    /// A region covering at least this percentage of the analysed window is the
    /// backdrop, not an object.
    static let backdropPercent = 95

    // MARK: Trim

    /// The rectangle with its uniform border removed, or nil when nothing but the
    /// border is there (or the rectangle misses the image).
    ///
    /// The border colour is the commonest of the four corners (ties go to the
    /// first of top-left, top-right, bottom-left, bottom-right). A row or column
    /// is removed only when EVERY pixel of it, within the part still standing,
    /// is within `tolerance` (the ruler's linear colour distance) of that colour.
    /// A row holding any content stays, and so does everything past it.
    static func trimUniformBorder(_ buffer: LuskoPixelBuffer, rect: LuskoPixelRect,
                                  sensitivity: Int = LuskoRulerSensitivity.default) -> LuskoPixelRect? {
        guard let clipped = clip(rect, to: buffer), clipped.width >= 1, clipped.height >= 1 else { return nil }
        let tolerance = LuskoRulerSensitivity.tolerance(sensitivity)
        var left = clipped.x, top = clipped.y
        var right = clipped.x + clipped.width - 1, bottom = clipped.y + clipped.height - 1
        let background = backgroundCorner(buffer, left: left, top: top, right: right, bottom: bottom, tolerance: tolerance)

        func rowIsBackground(_ y: Int) -> Bool {
            (left...right).allSatisfy { isBackground(buffer, $0, y, background, tolerance) }
        }
        func columnIsBackground(_ x: Int) -> Bool {
            (top...bottom).allSatisfy { isBackground(buffer, x, $0, background, tolerance) }
        }
        while top <= bottom, rowIsBackground(top) { top += 1 }
        guard top <= bottom else { return nil }
        while bottom > top, rowIsBackground(bottom) { bottom -= 1 }
        while left <= right, columnIsBackground(left) { left += 1 }
        guard left <= right else { return nil }
        while right > left, columnIsBackground(right) { right -= 1 }
        return LuskoPixelRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    private static func isBackground(_ buffer: LuskoPixelBuffer, _ x: Int, _ y: Int,
                                     _ reference: (x: Int, y: Int), _ tolerance: Double) -> Bool {
        (LuskoRuler.difference(buffer, (x, y), reference) ?? .infinity) <= tolerance
    }

    private static func backgroundCorner(_ buffer: LuskoPixelBuffer, left: Int, top: Int, right: Int,
                                         bottom: Int, tolerance: Double) -> (x: Int, y: Int) {
        let corners = [(x: left, y: top), (x: right, y: top), (x: left, y: bottom), (x: right, y: bottom)]
        var best = corners[0]
        var bestVotes = 0
        for candidate in corners {
            let votes = corners.filter { isBackground(buffer, $0.x, $0.y, candidate, tolerance) }.count
            if votes > bestVotes { best = candidate; bestVotes = votes }
        }
        return best
    }

    private static func clip(_ rect: LuskoPixelRect, to buffer: LuskoPixelBuffer) -> LuskoPixelRect? {
        // Checked sums: a hostile rectangle near Int.max is clipped, never an overflow.
        let (farX, overX) = rect.x.addingReportingOverflow(rect.width)
        let (farY, overY) = rect.y.addingReportingOverflow(rect.height)
        let x0 = max(rect.x, 0), y0 = max(rect.y, 0)
        let x1 = min(overX ? Int.max : farX, buffer.width), y1 = min(overY ? Int.max : farY, buffer.height)
        guard rect.width > 0, rect.height > 0, x1 > x0, y1 > y0 else { return nil }
        return LuskoPixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    // MARK: Proposal

    /// What pressing A proposes for `selection`: trim it to its content, then pull
    /// each edge onto the nearest edge of an overlapping UI element (a window, a
    /// panel) that lies within `snap` pixels of it. An edge with no element edge
    /// that close stays where the trim put it. nil when there is nothing to trim
    /// to (the selection is one flat colour), so the caller can say so.
    ///
    /// Elements that do not overlap the trimmed rectangle are ignored: another
    /// window's edge is not a reason to move this one.
    static func propose(_ buffer: LuskoPixelBuffer, selection: LuskoPixelRect, elements: [LuskoPixelRect],
                        sensitivity: Int = LuskoRulerSensitivity.default,
                        snap: Int = defaultSnap) -> LuskoPixelRect? {
        guard let trimmed = trimUniformBorder(buffer, rect: selection, sensitivity: sensitivity) else { return nil }
        let near = elements.filter { isBounded($0) && $0.width > 0 && $0.height > 0 && overlaps($0, trimmed) }
        let snap = max(snap, 0)
        func nearest(_ value: Int, _ candidates: [Int]) -> Int {
            var best = value
            var bestDistance = Int.max
            for candidate in candidates {
                let distance = abs(candidate - value)
                if distance <= snap, distance < bestDistance { best = candidate; bestDistance = distance }
            }
            return best
        }
        // Edges are measured as pixel positions: left/top are the first pixel,
        // right/bottom one past the last, so two rectangles that share an edge
        // compare equal.
        let left = nearest(trimmed.x, near.map(\.x))
        let top = nearest(trimmed.y, near.map(\.y))
        let right = nearest(trimmed.x + trimmed.width, near.map { $0.x + $0.width })
        let bottom = nearest(trimmed.y + trimmed.height, near.map { $0.y + $0.height })
        guard right - left >= 1, bottom - top >= 1 else { return trimmed }
        let snapped = LuskoPixelRect(x: left, y: top, width: right - left, height: bottom - top)
        return clip(snapped, to: buffer) ?? trimmed
    }

    /// Element edges close enough to the image for their sums to be safe.
    private static func isBounded(_ r: LuskoPixelRect) -> Bool {
        let limit = Int.max / 4
        // Comparisons, not abs(): abs(Int.min) traps.
        return r.x > -limit && r.x < limit && r.y > -limit && r.y < limit && r.width < limit && r.height < limit
    }

    private static func overlaps(_ a: LuskoPixelRect, _ b: LuskoPixelRect) -> Bool {
        a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
    }

    // MARK: Object under the pointer

    /// The square of the capture to analyse for a click at `point`: `side` pixels
    /// (never more than `maxWindowSide`, never more than the image), centred on
    /// the point and slid back inside the image at an edge rather than shrunk.
    static func analysisWindow(around point: (x: Int, y: Int), imageWidth: Int, imageHeight: Int,
                               side: Int = maxWindowSide) -> LuskoPixelRect? {
        guard imageWidth > 0, imageHeight > 0,
              point.x >= 0, point.y >= 0, point.x < imageWidth, point.y < imageHeight else { return nil }
        let width = min(max(side, 1), maxWindowSide, imageWidth)
        let height = min(max(side, 1), maxWindowSide, imageHeight)
        let x = min(max(point.x - width / 2, 0), imageWidth - width)
        let y = min(max(point.y - height / 2, 0), imageHeight - height)
        return LuskoPixelRect(x: x, y: y, width: width, height: height)
    }

    /// The bounding box of the near-uniform object at `point` (buffer pixels), or
    /// nil when there is none: the click is outside the buffer, the region is
    /// smaller than `minimumSide` in either direction, or it fills `backdropPercent`
    /// or more of the buffer (the backdrop is not an object).
    static func objectBounds(_ buffer: LuskoPixelBuffer, at point: (x: Int, y: Int),
                             sensitivity: Int = LuskoRulerSensitivity.default) -> LuskoPixelRect? {
        guard let region = LuskoRuler.region(buffer, x: point.x, y: point.y, sensitivity: sensitivity) else { return nil }
        let bounds = region.bounds
        guard bounds.width >= minimumSide, bounds.height >= minimumSide else { return nil }
        let boxArea = bounds.width * bounds.height
        let windowArea = buffer.width * buffer.height
        if boxArea * 100 >= windowArea * backdropPercent { return nil }
        return bounds
    }

    // MARK: View <-> pixel

    /// The pixels a view rectangle covers: the smallest whole-pixel rectangle that
    /// contains it, inside the image.
    static func pixelRect(fromView rect: CGRect, viewSize: CGSize, imageWidth: Int, imageHeight: Int) -> LuskoPixelRect? {
        guard viewSize.width > 0, viewSize.height > 0, imageWidth > 0, imageHeight > 0 else { return nil }
        let scaleX = CGFloat(imageWidth) / viewSize.width
        let scaleY = CGFloat(imageHeight) / viewSize.height
        let r = rect.standardized
        guard r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite,
              scaleX.isFinite, scaleY.isFinite else { return nil }
        // Clamped in CGFloat before converting: Int(1e30) and Int(.nan) trap.
        func pixel(_ value: CGFloat, _ limit: Int) -> Int { Int(min(max(value, 0), CGFloat(limit))) }
        let x0 = pixel((r.minX * scaleX).rounded(.down), imageWidth)
        let y0 = pixel((r.minY * scaleY).rounded(.down), imageHeight)
        let x1 = pixel((r.maxX * scaleX).rounded(.up), imageWidth)
        let y1 = pixel((r.maxY * scaleY).rounded(.up), imageHeight)
        guard x1 > x0, y1 > y0 else { return nil }
        return LuskoPixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The view rectangle a block of pixels covers.
    static func viewRect(fromPixels rect: LuskoPixelRect, viewSize: CGSize, imageWidth: Int, imageHeight: Int) -> CGRect {
        guard imageWidth > 0, imageHeight > 0 else { return .zero }
        let scaleX = viewSize.width / CGFloat(imageWidth)
        let scaleY = viewSize.height / CGFloat(imageHeight)
        return CGRect(x: CGFloat(rect.x) * scaleX, y: CGFloat(rect.y) * scaleY,
                      width: CGFloat(rect.width) * scaleX, height: CGFloat(rect.height) * scaleY)
    }

    /// The pixel under a view point, nil outside the image.
    static func pixel(fromView point: CGPoint, viewSize: CGSize, imageWidth: Int, imageHeight: Int) -> (x: Int, y: Int)? {
        guard viewSize.width > 0, viewSize.height > 0, imageWidth > 0, imageHeight > 0 else { return nil }
        let fx = (point.x * CGFloat(imageWidth) / viewSize.width).rounded(.down)
        let fy = (point.y * CGFloat(imageHeight) / viewSize.height).rounded(.down)
        guard fx.isFinite, fy.isFinite, fx >= 0, fy >= 0, fx < CGFloat(imageWidth), fy < CGFloat(imageHeight) else { return nil }
        let x = Int(fx), y = Int(fy)
        guard x >= 0, y >= 0, x < imageWidth, y < imageHeight else { return nil }
        return (x, y)
    }
}
