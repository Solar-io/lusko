// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: displays, points and pixels (docs/lusko/MEASURE.md §4.3).
// TEST-LINKED: no AppKit. `Live/` builds `LuskoMeasureDisplay` from `NSScreen`
// and the captured image's size; this file never sees AppKit.

import CoreGraphics
import Foundation

/// One display as Measure sees it.
struct LuskoMeasureDisplay: Equatable {
    /// CGDirectDisplayID.
    let id: UInt32
    /// Cocoa global points: origin bottom-left of the primary display.
    let frame: CGRect
    /// Pixels per point of THIS display's capture.
    let scale: Double
    /// The captured image's size.
    let pixelWidth: Int
    let pixelHeight: Int
}

enum LuskoMeasureGeometry {
    /// The display whose frame contains `p`, half-open [minX, maxX) x [minY, maxY):
    /// a point on a shared edge belongs to the display to its right or above.
    static func display(containing p: CGPoint, in displays: [LuskoMeasureDisplay]) -> LuskoMeasureDisplay? {
        displays.first { d in
            p.x >= d.frame.minX && p.x < d.frame.maxX && p.y >= d.frame.minY && p.y < d.frame.maxY
        }
    }

    /// Global point to a pixel in that display's capture, origin top-left,
    /// clamped to the image (a point outside the display lands on its edge, which
    /// is what a drag that wandered onto another display needs). nil for a
    /// display with no pixels.
    static func pixel(of p: CGPoint, on d: LuskoMeasureDisplay) -> (x: Int, y: Int)? {
        guard d.pixelWidth > 0, d.pixelHeight > 0 else { return nil }
        let x = Int(((p.x - d.frame.minX) * d.scale).rounded(.down))
        let y = Int(((d.frame.maxY - p.y) * d.scale).rounded(.down))
        return (min(max(x, 0), d.pixelWidth - 1), min(max(y, 0), d.pixelHeight - 1))
    }

    /// A pixel rect (inclusive pixels) as a rect in the panel's FLIPPED view
    /// space, in points. The far edge is computed from the far pixel EDGE so a
    /// 10 px run is 10 px long, not 9.
    static func viewRect(of r: LuskoPixelRect, on d: LuskoMeasureDisplay) -> CGRect {
        let s = d.scale > 0 ? d.scale : 1
        let x0 = Double(r.x) / s, y0 = Double(r.y) / s
        let x1 = Double(r.x + r.width) / s, y1 = Double(r.y + r.height) / s
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The scale actually used: the image's width over the frame's when that
    /// disagrees with the backing scale by more than 1 px (scaled display modes,
    /// capture rounding); otherwise the backing scale.
    static func effectiveScale(imageWidth: Int, frameWidth: Double, backingScale: Double) -> Double {
        guard imageWidth > 0, frameWidth > 0 else { return backingScale > 0 ? backingScale : 1 }
        if abs(Double(imageWidth) - frameWidth * backingScale) > 1 {
            return Double(imageWidth) / frameWidth
        }
        return backingScale > 0 ? backingScale : 1
    }
}
