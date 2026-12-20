// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. Add Capture (combine two pictures on one canvas, matrix C14) and
// Expand canvas (C15); docs/lusko/WPG-SHOTTR.md sections 4.5 and 23.
// TEST-LINKED and PURE (CoreGraphics only).
//
// Both are FLATTENING operations, like resize (G5): the result is a new picture
// that is opened in a new editor, so crop, blur and measure keep working on it.
// The geometry is decided here and returns nil rather than a canvas past the
// limits `LuskoImageOps` already enforces for resize.

import CoreGraphics
import Foundation

/// Which side of the existing picture the added one goes on.
enum LuskoCombineEdge: String, CaseIterable, Equatable, Sendable {
    case right, below, left, above
}

/// How the shorter picture sits along the shared edge.
enum LuskoCombineAlign: String, CaseIterable, Equatable, Sendable {
    /// Top for left/right, left for above/below.
    case start
    case center
    /// Bottom for left/right, right for above/below.
    case end
}

/// Where each picture goes on the new canvas, in pixels from the top left.
struct LuskoCombinePlan: Equatable, Sendable {
    var canvas: LuskoPixelSize
    var base: CGRect
    var added: CGRect
}

/// Why a canvas was not built. Every refusal happens BEFORE any bitmap is
/// allocated, and none of them traps.
enum LuskoCanvasRefusal: Error, Equatable, Sendable {
    /// A picture with no pixels, or a size that is zero or negative.
    case emptyPicture
    /// A scale that is zero, negative, NaN or infinite.
    case badScale
    /// A negative gap or padding.
    case negativeAmount
    /// Expand with nothing to add.
    case noChange
    /// The result would pass the side or pixel limit, or the arithmetic overflowed.
    case overLimit
}

enum LuskoCanvasOps {
    // MARK: Combine

    /// The layout for adding a picture to the one in the editor.
    ///
    /// * The ADDED picture is resampled so its on-screen size matches the base: a
    ///   picture taken on a 1x display added to one from a 2x display is doubled,
    ///   not left half the size. `baseScale` and `addedScale` are the pictures'
    ///   backing scales (pixels per point).
    /// * `gap` pixels separate the two (0 or more).
    /// * The canvas is exactly big enough for both: it grows in the direction of
    ///   the join by the added size plus the gap, and across it to the taller (or
    ///   wider) of the two.
    ///
    /// A refusal (never a trap, never an allocation) when either picture is empty,
    /// a scale is not positive and finite, the gap is negative, or the canvas would
    /// pass `LuskoImageOps.maxSide` / `maxPixels`. Sums and products are checked, so
    /// sizes near `Int.max` are an `overLimit` refusal, not an overflow. Each call
    /// joins exactly ONE picture, so a chain of Add Capture steps is bounded by the
    /// same canvas limits at every step.
    static func combine(base: LuskoPixelSize, baseScale: CGFloat, added: LuskoPixelSize, addedScale: CGFloat,
                        edge: LuskoCombineEdge, align: LuskoCombineAlign = .start,
                        gap: Int = 0) -> Result<LuskoCombinePlan, LuskoCanvasRefusal> {
        guard base.width > 0, base.height > 0, added.width > 0, added.height > 0 else { return .failure(.emptyPicture) }
        guard baseScale > 0, addedScale > 0, baseScale.isFinite, addedScale.isFinite else { return .failure(.badScale) }
        guard gap >= 0 else { return .failure(.negativeAmount) }
        guard gap <= LuskoImageOps.maxSide, base.width <= LuskoImageOps.maxSide, base.height <= LuskoImageOps.maxSide
        else { return .failure(.overLimit) }
        let factor = Double(baseScale) / Double(addedScale)
        let rawWidth = (Double(added.width) * factor).rounded()
        let rawHeight = (Double(added.height) * factor).rounded()
        // Decided in Double BEFORE converting: Int(1e300) traps.
        guard factor.isFinite, rawWidth.isFinite, rawHeight.isFinite,
              rawWidth <= Double(LuskoImageOps.maxSide), rawHeight <= Double(LuskoImageOps.maxSide)
        else { return .failure(.overLimit) }
        let addedWidth = max(1, Int(rawWidth))
        let addedHeight = max(1, Int(rawHeight))

        func offset(_ outer: Int, _ inner: Int) -> Int {
            switch align {
            case .start: return 0
            case .center: return (outer - inner) / 2
            case .end: return outer - inner
            }
        }
        // Every operand is now at most 16384, so these sums cannot overflow; the limit
        // check below still bounds the result.
        let canvas: LuskoPixelSize
        var baseOrigin = (x: 0, y: 0)
        var addedOrigin = (x: 0, y: 0)
        switch edge {
        case .right, .left:
            let height = max(base.height, addedHeight)
            canvas = LuskoPixelSize(width: base.width + gap + addedWidth, height: height)
            baseOrigin.y = offset(height, base.height)
            addedOrigin.y = offset(height, addedHeight)
            if edge == .right { addedOrigin.x = base.width + gap } else { baseOrigin.x = addedWidth + gap }
        case .below, .above:
            let width = max(base.width, addedWidth)
            canvas = LuskoPixelSize(width: width, height: base.height + gap + addedHeight)
            baseOrigin.x = offset(width, base.width)
            addedOrigin.x = offset(width, addedWidth)
            if edge == .below { addedOrigin.y = base.height + gap } else { baseOrigin.y = addedHeight + gap }
        }
        guard withinLimits(canvas) else { return .failure(.overLimit) }
        return .success(LuskoCombinePlan(
            canvas: canvas,
            base: CGRect(x: baseOrigin.x, y: baseOrigin.y, width: base.width, height: base.height),
            added: CGRect(x: addedOrigin.x, y: addedOrigin.y, width: addedWidth, height: addedHeight)))
    }

    // MARK: Expand canvas

    /// Extra pixels on each side of the picture.
    struct Padding: Equatable, Sendable {
        var top = 0, left = 0, bottom = 0, right = 0
        init(top: Int = 0, left: Int = 0, bottom: Int = 0, right: Int = 0) {
            self.top = top; self.left = left; self.bottom = bottom; self.right = right
        }
        static func all(_ pixels: Int) -> Padding { Padding(top: pixels, left: pixels, bottom: pixels, right: pixels) }
        var isEmpty: Bool { top == 0 && left == 0 && bottom == 0 && right == 0 }
    }

    /// The canvas after adding `padding`, and where the picture sits on it; a
    /// refusal for an empty picture, a negative amount (that is a crop, not an
    /// expand), no change at all, or a result past the limits. Every amount is
    /// bounded before anything is added, so sizes near `Int.max` cannot overflow.
    static func expanded(_ size: LuskoPixelSize, padding: Padding)
        -> Result<(canvas: LuskoPixelSize, picture: CGRect), LuskoCanvasRefusal> {
        guard size.width > 0, size.height > 0 else { return .failure(.emptyPicture) }
        guard padding.top >= 0, padding.left >= 0, padding.bottom >= 0, padding.right >= 0
        else { return .failure(.negativeAmount) }
        guard !padding.isEmpty else { return .failure(.noChange) }
        let limit = LuskoImageOps.maxSide
        guard size.width <= limit, size.height <= limit,
              padding.top <= limit, padding.bottom <= limit, padding.left <= limit, padding.right <= limit
        else { return .failure(.overLimit) }
        let canvas = LuskoPixelSize(width: size.width + padding.left + padding.right,
                                    height: size.height + padding.top + padding.bottom)
        guard withinLimits(canvas) else { return .failure(.overLimit) }
        return .success((canvas, CGRect(x: padding.left, y: padding.top, width: size.width, height: size.height)))
    }

    /// Same limits as resize: a side of at most `maxSide`, at most `maxPixels` in all.
    /// The product is checked, so no pair of sizes can overflow it.
    static func withinLimits(_ size: LuskoPixelSize) -> Bool {
        guard size.width >= 1, size.height >= 1,
              size.width <= LuskoImageOps.maxSide, size.height <= LuskoImageOps.maxSide else { return false }
        let (pixels, overflow) = size.width.multipliedReportingOverflow(by: size.height)
        return !overflow && pixels <= LuskoImageOps.maxPixels
    }

    // MARK: Fill

    enum Fill: String, CaseIterable, Equatable, Sendable {
        case transparent, white, black
        /// The colour of the picture's top left pixel: padding that blends in.
        case edge
    }

    // MARK: Render

    /// One picture and where it goes (top-left pixel coordinates).
    struct Layer {
        var image: CGImage
        var rect: CGRect
    }

    /// Draws `layers` in order on a canvas of `size` filled with `fill`. The
    /// canvas is sRGB with alpha, so `.transparent` stays transparent.
    /// `edgeColor` is used for `.edge` (an sRGB RGBA quadruple, 0...1).
    static func render(layers: [Layer], size: LuskoPixelSize, fill: Fill,
                       edgeColor: [CGFloat]? = nil) -> CGImage? {
        guard withinLimits(size), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let canvasRect = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        switch fill {
        case .transparent: context.clear(canvasRect)
        case .white: context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); context.fill(canvasRect)
        case .black: context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); context.fill(canvasRect)
        case .edge:
            let c = edgeColor ?? [1, 1, 1, 1]
            context.setFillColor(CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c.count > 3 ? c[3] : 1))
            context.fill(canvasRect)
        }
        for layer in layers {
            // CoreGraphics' origin is the bottom left; the plan's is the top left.
            let flipped = CGRect(x: layer.rect.minX, y: CGFloat(size.height) - layer.rect.maxY,
                                 width: layer.rect.width, height: layer.rect.height)
            context.draw(layer.image, in: flipped)
        }
        return context.makeImage()
    }
}
