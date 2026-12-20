// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. Zoom and pan for the inspector, the guides, and the pointer
// loupe's source window (docs/lusko/WPG-SHOTTR.md §4.4). TEST-LINKED: no AppKit.
// View coordinates are TOP-LEFT origin (flip before calling).

import Foundation

/// Where an image sits in a view: `scale` view points per image pixel, and the
/// view position of the image's top-left corner.
struct LuskoViewport: Equatable {
    static let minScale = 0.02
    static let maxScale = 64.0

    var viewWidth: Double
    var viewHeight: Double
    let imageWidth: Int
    let imageHeight: Int
    private(set) var scale: Double
    private(set) var originX: Double
    private(set) var originY: Double
    /// True while the image is simply fitted, so a resize keeps it fitted.
    private(set) var isFit: Bool

    /// Fitted and centred. Same geometry as `LuskoFitGeometry`.
    init(viewWidth: Double, viewHeight: Double, imageWidth: Int, imageHeight: Int) {
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        let fit = LuskoFitGeometry(viewWidth: viewWidth, viewHeight: viewHeight,
                                   imageWidth: imageWidth, imageHeight: imageHeight)
        scale = fit.scale
        originX = fit.originX
        originY = fit.originY
        isFit = true
    }

    // MARK: Reading

    /// The pixel under a view point; nil outside the image.
    func pixel(atX x: Double, y: Double) -> (x: Int, y: Int)? {
        guard imageWidth > 0, imageHeight > 0, scale > 0 else { return nil }
        let px = ((x - originX) / scale).rounded(.down)
        let py = ((y - originY) / scale).rounded(.down)
        guard px >= 0, py >= 0, px < Double(imageWidth), py < Double(imageHeight) else { return nil }
        return (Int(px), Int(py))
    }

    /// The view rectangle of a pixel rectangle.
    func viewRect(of r: LuskoPixelRect) -> (x: Double, y: Double, width: Double, height: Double) {
        (originX + Double(r.x) * scale, originY + Double(r.y) * scale,
         Double(r.width) * scale, Double(r.height) * scale)
    }

    /// View x of the left edge of image pixel column `x` (a vertical line).
    func viewX(ofPixelEdge x: Double) -> Double { originX + x * scale }
    func viewY(ofPixelEdge y: Double) -> Double { originY + y * scale }

    // MARK: Changing

    /// Fit the whole image (Cmd-1).
    mutating func fit() {
        self = LuskoViewport(viewWidth: viewWidth, viewHeight: viewHeight,
                             imageWidth: imageWidth, imageHeight: imageHeight)
    }

    /// One image pixel per view point, centred on the view point `anchor` keeps
    /// under it (Cmd-0). `anchor` nil = the view centre.
    mutating func actualSize(around anchor: (x: Double, y: Double)? = nil) {
        setScale(1, around: anchor)
    }

    /// Fit `rect` (in pixels) to the view and centre it (Cmd-2).
    mutating func zoom(toFit rect: LuskoPixelRect) {
        guard rect.width > 0, rect.height > 0, viewWidth > 0, viewHeight > 0 else { return }
        let s = min(max(min(viewWidth / Double(rect.width), viewHeight / Double(rect.height)),
                        Self.minScale), Self.maxScale)
        scale = s
        originX = (viewWidth - Double(rect.width) * s) / 2 - Double(rect.x) * s
        originY = (viewHeight - Double(rect.height) * s) / 2 - Double(rect.y) * s
        isFit = false
        clamp()
    }

    /// Multiply the scale by `factor`, keeping the image point under `anchor`
    /// where it is (pinch, +/-).
    mutating func zoom(by factor: Double, around anchor: (x: Double, y: Double)? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        setScale(scale * factor, around: anchor)
    }

    /// Z-click: fitted -> 100 % (or 2x if fitting was already above 100 %) at
    /// the point; anything else -> back to fit.
    mutating func toggleZoom(around anchor: (x: Double, y: Double)) {
        if isFit {
            setScale(max(1, scale * 2), around: anchor)
        } else {
            fit()
        }
    }

    /// Drag the image by a view-space delta.
    mutating func pan(dx: Double, dy: Double) {
        originX += dx
        originY += dy
        isFit = false
        clamp()
    }

    /// The view changed size: a fitted image stays fitted, a zoomed one keeps
    /// its centre.
    mutating func resize(viewWidth w: Double, viewHeight h: Double) {
        guard w > 0, h > 0, w != viewWidth || h != viewHeight else { return }
        if isFit {
            viewWidth = w
            viewHeight = h
            fit()
        } else {
            let cx = (viewWidth / 2 - originX) / scale, cy = (viewHeight / 2 - originY) / scale
            viewWidth = w
            viewHeight = h
            originX = w / 2 - cx * scale
            originY = h / 2 - cy * scale
            clamp()
        }
    }

    // MARK: Private

    private mutating func setScale(_ target: Double, around anchor: (x: Double, y: Double)?) {
        let s = min(max(target, Self.minScale), Self.maxScale)
        let ax = anchor?.x ?? viewWidth / 2, ay = anchor?.y ?? viewHeight / 2
        // The image point under the anchor must stay under it.
        let ix = (ax - originX) / scale, iy = (ay - originY) / scale
        scale = s
        originX = ax - ix * s
        originY = ay - iy * s
        isFit = false
        clamp()
    }

    /// An image narrower than the view is centred; a larger one cannot be
    /// dragged so far that a gap opens between its edge and the view's.
    private mutating func clamp() {
        let w = Double(imageWidth) * scale, h = Double(imageHeight) * scale
        originX = w <= viewWidth ? (viewWidth - w) / 2 : min(0, max(viewWidth - w, originX))
        originY = h <= viewHeight ? (viewHeight - h) / 2 : min(0, max(viewHeight - h, originY))
    }
}

// MARK: Guides

/// A guide line fixed to the image (Option-S vertical, Option-D horizontal),
/// stored in image PIXELS so it stays put when the view zooms.
struct LuskoGuide: Equatable {
    enum Axis: Equatable { case vertical, horizontal }
    let axis: Axis
    /// Pixel column (vertical) or row (horizontal) the line runs along the
    /// leading edge of.
    let position: Int
}

enum LuskoGuides {
    /// Adds a guide unless an identical one exists (a second press on the same
    /// pixel removes it, so a guide can be undone without a mouse).
    static func toggled(_ guides: [LuskoGuide], axis: LuskoGuide.Axis, at position: Int,
                        imageWidth: Int, imageHeight: Int) -> [LuskoGuide] {
        let limit = axis == .vertical ? imageWidth : imageHeight
        guard position >= 0, position < limit else { return guides }
        let guide = LuskoGuide(axis: axis, position: position)
        if guides.contains(guide) { return guides.filter { $0 != guide } }
        return guides + [guide]
    }
}

// MARK: Loupe

enum LuskoLoupe {
    /// The pixels a loupe around (x, y) shows: a (2r+1) square centred on the
    /// pointer, SLID (not shrunk) back inside the image at its borders so the
    /// magnified grid keeps one size; smaller than that only when the image
    /// itself is.
    static func sourceRect(centerX x: Int, centerY y: Int, radius: Int,
                           imageWidth: Int, imageHeight: Int) -> LuskoPixelRect? {
        guard imageWidth > 0, imageHeight > 0, radius >= 0,
              x >= 0, y >= 0, x < imageWidth, y < imageHeight else { return nil }
        let side = 2 * radius + 1
        let w = min(side, imageWidth), h = min(side, imageHeight)
        let left = min(max(x - radius, 0), imageWidth - w)
        let top = min(max(y - radius, 0), imageHeight - h)
        return LuskoPixelRect(x: left, y: top, width: w, height: h)
    }
}
