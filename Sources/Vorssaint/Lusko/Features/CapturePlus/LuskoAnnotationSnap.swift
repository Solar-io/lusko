// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25, matrix E13). Snapping of a
// point being dragged to the lines other things already sit on: the picture's edges
// and middle, and the edges and middle of every other annotation. The maths only.
// It is NOT wired into the editor (that needs one more upstream line, listed in
// section 25), so nothing calls `LuskoSnap` from a live drag yet.
//
// TEST-LINKED: no AppKit.

import CoreGraphics
import Foundation

enum LuskoSnap {
    /// The snap distance on screen, in points; callers convert to image pixels with
    /// the zoom, so a snap feels the same size however far in the person has zoomed.
    static let screenThreshold: CGFloat = 6

    /// At most this many annotations are looked at, so a crowded capture cannot make
    /// a drag slow.
    static let annotationLimit = 200

    struct Result: Equatable {
        var point: CGPoint
        /// The vertical line (an x) the point landed on, if it snapped across.
        var guideX: CGFloat?
        /// The horizontal line (a y) it landed on, if it snapped down.
        var guideY: CGFloat?
    }

    /// Vertical lines (x values) and horizontal lines (y values) things sit on.
    struct Lines: Equatable {
        var xs: [CGFloat] = []
        var ys: [CGFloat] = []
    }

    /// The point pulled onto the nearest line on each axis that is within
    /// `threshold`; an axis with no line that close is left alone. On a tie the
    /// smaller coordinate wins, so the answer never depends on the order of `lines`.
    /// Nil for a point that is not finite or a threshold that is not positive.
    static func snap(_ point: CGPoint, to lines: Lines, threshold: CGFloat) -> Result? {
        guard LuskoGeo.sane(point), LuskoGeo.sane(threshold), threshold > 0 else { return nil }
        func nearest(_ value: CGFloat, in candidates: [CGFloat]) -> CGFloat? {
            var best: CGFloat?
            for candidate in candidates where LuskoGeo.sane(candidate) {
                let distance = abs(candidate - value)
                guard distance <= threshold else { continue }
                if let current = best {
                    let currentDistance = abs(current - value)
                    if distance < currentDistance || (distance == currentDistance && candidate < current) {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
            }
            return best
        }
        let x = nearest(point.x, in: lines.xs)
        let y = nearest(point.y, in: lines.ys)
        return Result(point: CGPoint(x: x ?? point.x, y: y ?? point.y), guideX: x, guideY: y)
    }

    /// The lines to snap to: the picture's edges and middle, and the edges and middle
    /// of each annotation but `excluding` (the one being drawn or moved).
    static func lines(imageSize: CGSize, annotations: [ScreenshotSupport.Annotation],
                      excluding: UUID?) -> Lines {
        guard LuskoGeo.sane(imageSize), imageSize.width > 0, imageSize.height > 0 else { return Lines() }
        var lines = Lines(xs: [0, imageSize.width / 2, imageSize.width],
                          ys: [0, imageSize.height / 2, imageSize.height])
        for annotation in annotations.prefix(annotationLimit) where annotation.id != excluding {
            guard let box = LuskoAnnotationBox.bounds(of: annotation) else { continue }
            lines.xs.append(contentsOf: [box.minX, box.midX, box.maxX])
            lines.ys.append(contentsOf: [box.minY, box.midY, box.maxY])
        }
        return lines
    }

    /// The snap distance in image pixels for the current zoom (view points per image
    /// pixel). Nil when the zoom is not usable.
    static func threshold(zoom: CGFloat) -> CGFloat? {
        guard zoom.isFinite, zoom > 0 else { return nil }
        let pixels = screenThreshold / zoom
        return pixels.isFinite ? pixels : nil
    }
}
