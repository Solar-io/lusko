// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Resize maths (matrix row E21), the print layout (E24) and the
// pinned window's scroll-to-resize maths (O5) (docs/lusko/WPG-SHOTTR.md
// section 22).
//
// TEST-LINKED and PURE (CoreGraphics geometry only). The live halves draw the
// pixels and own the windows; every decision about a number is here.

import CoreGraphics
import Foundation

// MARK: - Resize

struct LuskoPixelSize: Equatable, Sendable {
    var width: Int
    var height: Int
}

/// What the person typed in the resize sheet.
enum LuskoResizeEdit: Equatable, Sendable {
    case width(Int)
    /// A new height in pixels.
    case height(Int)
    /// A percentage of the current size; 100 is no change.
    case percent(Double)
}

enum LuskoImageOps {
    /// The largest side, in pixels, a resize may produce. 16384 is the limit a
    /// GPU texture and most image tools share.
    static let maxSide = 16_384
    /// The most pixels a resize may produce (about 134 million): a 4 GB RGBA
    /// bitmap is refused rather than attempted.
    static let maxPixels = 134_217_728

    /// The new pixel size after `edit`.
    ///
    /// * Locked aspect: the edited side is the one the person chose and the other
    ///   follows the ORIGINAL aspect ratio (width -> height = width x H / W).
    /// * Unlocked: only the edited side changes; `other` (the value in the other
    ///   box, if any) is kept for the side not edited.
    /// * A percentage always keeps the aspect ratio.
    ///
    /// Each side is at least 1. A result past `maxSide` or `maxPixels` is brought
    /// back under the limit; when the aspect is locked (or the edit is a
    /// percentage) both sides shrink by the same factor so the shape survives.
    static func resized(_ original: LuskoPixelSize, edit: LuskoResizeEdit,
                        lockAspect: Bool, other: Int? = nil) -> LuskoPixelSize {
        let originalWidth = max(original.width, 1)
        let originalHeight = max(original.height, 1)
        var width = Double(originalWidth)
        var height = Double(originalHeight)
        var keepsShape = lockAspect
        switch edit {
        case .width(let value):
            width = Double(max(value, 1))
            height = lockAspect ? width * Double(originalHeight) / Double(originalWidth)
                                : Double(max(other ?? originalHeight, 1))
        case .height(let value):
            height = Double(max(value, 1))
            width = lockAspect ? height * Double(originalWidth) / Double(originalHeight)
                               : Double(max(other ?? originalWidth, 1))
        case .percent(let value):
            let fraction = value.isFinite ? max(value, 0) / 100 : 1
            width = Double(originalWidth) * fraction
            height = Double(originalHeight) * fraction
            keepsShape = true
        }
        width = width.rounded()
        height = height.rounded()

        var factor = 1.0
        factor = min(factor, Double(maxSide) / max(width, 1), Double(maxSide) / max(height, 1))
        factor = min(factor, (Double(maxPixels) / max(width * height, 1)).squareRoot())
        if factor < 1 {
            if keepsShape {
                // The epsilon keeps 16383.999999999998 from becoming 16383.
                width = (width * factor + 1e-6).rounded(.down)
                height = (height * factor + 1e-6).rounded(.down)
            } else {
                width = min(width, Double(maxSide))
                height = min(height, Double(maxSide))
                let over = (Double(maxPixels) / max(width * height, 1)).squareRoot()
                if over < 1 {
                    width = (width * over + 1e-6).rounded(.down)
                    height = (height * over + 1e-6).rounded(.down)
                }
            }
        }
        return LuskoPixelSize(width: max(Int(width), 1), height: max(Int(height), 1))
    }

    /// The pixels-per-point of the resized picture.
    ///
    /// * `keepOnScreenSize` true: the picture keeps its size in points, so the
    ///   density scales with the width (a 2x capture halved in pixels becomes 1x).
    /// * false: the density is unchanged and the picture's size in points changes
    ///   with its pixels, which is what "make this image smaller" means.
    /// Never below 1/72 (an almost-zero density would write a meaningless DPI).
    static func resultScale(oldScale: CGFloat, oldWidth: Int, newWidth: Int,
                            keepOnScreenSize: Bool) -> CGFloat {
        guard keepOnScreenSize, oldWidth > 0, newWidth > 0 else { return max(oldScale, 1.0 / 72) }
        return max(oldScale * CGFloat(newWidth) / CGFloat(oldWidth), 1.0 / 72)
    }

    /// DPI as written to a file: pixels per point x 72.
    static func dpi(forScale scale: CGFloat) -> Double { Double(scale) * 72 }
}

// MARK: - Print

enum LuskoPrintOrientation: Equatable, Sendable {
    case portrait
    case landscape
}

enum LuskoPrintPlan {
    /// A picture wider than tall prints landscape; tall or square prints
    /// portrait.
    static func orientation(pixelWidth: Int, pixelHeight: Int) -> LuskoPrintOrientation {
        pixelWidth > pixelHeight ? .landscape : .portrait
    }

    /// The paper size turned to `orientation`: the long side is the width for
    /// landscape and the height for portrait.
    static func paper(_ paper: CGSize, for orientation: LuskoPrintOrientation) -> CGSize {
        let long = max(paper.width, paper.height)
        let short = min(paper.width, paper.height)
        return orientation == .landscape ? CGSize(width: long, height: short)
                                         : CGSize(width: short, height: long)
    }

    /// Where the picture goes inside `printable` (the page minus margins), in
    /// points: scaled DOWN to fit, never enlarged past its own size, centred.
    /// A zero or negative size on either side returns an empty rectangle.
    static func fit(imagePoints: CGSize, in printable: CGSize) -> CGRect {
        guard imagePoints.width > 0, imagePoints.height > 0,
              printable.width > 0, printable.height > 0 else { return .zero }
        let factor = min(1, printable.width / imagePoints.width, printable.height / imagePoints.height)
        let size = CGSize(width: imagePoints.width * factor, height: imagePoints.height * factor)
        return CGRect(x: (printable.width - size.width) / 2, y: (printable.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

// MARK: - Pinned picture, scroll to resize

enum LuskoPinResize {
    /// Each scroll unit changes the size by 1%. A mouse wheel notch reports a few
    /// units and a trackpad swipe tens, so the step is capped per event.
    static let percentPerUnit = 1.0
    static let maxUnitsPerEvent = 30.0

    /// The window size after a scroll of `delta` (positive grows, negative
    /// shrinks), keeping the picture's aspect ratio. The width, rounded to a whole
    /// point, is the driver:
    /// it is kept within the smallest and largest width that keep BOTH sides
    /// inside `minimum` and `maximum`. If those limits cannot be met together
    /// (a minimum larger than a maximum) the current size is returned.
    static func newSize(current: CGSize, delta: Double, minimum: CGSize, maximum: CGSize) -> CGSize {
        guard current.width > 0, current.height > 0, delta.isFinite, delta != 0 else { return current }
        let units = min(max(delta, -maxUnitsPerEvent), maxUnitsPerEvent)
        let factor = max(1 + units * percentPerUnit / 100, 0.01)
        // Width limits that keep BOTH sides inside the limits, worked as
        // products and quotients of the original numbers so whole sizes stay whole.
        let lowest = max(minimum.width, minimum.height * current.width / current.height)
        let highest = min(maximum.width, maximum.height * current.width / current.height)
        guard lowest <= highest else { return current }
        let width = min(max((current.width * factor).rounded(), lowest), highest)
        return CGSize(width: width, height: width * current.height / current.width)
    }

    /// `frame` resized to `size` around its own centre.
    static func frame(_ frame: CGRect, resizedTo size: CGSize) -> CGRect {
        CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
               width: size.width, height: size.height)
    }
}
