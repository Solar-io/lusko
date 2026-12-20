// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The black-out tool's pixels. Rectangles the user drew on the preview are painted into the image itself and the
// result is re-encoded as a new PNG, so what is sent has no trace of what was underneath (it is not an overlay,
// a layer or metadata). The preview shows this same output, so it is exactly what will be sent.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ReportRedaction {
    /// `rects` are fractions of the image (0...1) with the origin at the top left, as drawn on the preview.
    /// No rectangles: the PNG is returned unchanged. Nil if the data is not an image.
    static func burn(_ png: Data, rects: [CGRect]) -> Data? {
        guard !rects.isEmpty else { return png }
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let w = image.width, h = image.height
        // Opaque RGB: no alpha channel is kept, so nothing can show through a blacked-out area.
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(image, in: full)
        ctx.setShouldAntialias(false)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for r in rects {
            // Top-left fractions to bottom-left pixels, rounded outwards so a box never leaves a sliver.
            let px = CGRect(x: r.minX * CGFloat(w), y: (1 - r.maxY) * CGFloat(h),
                            width: r.width * CGFloat(w), height: r.height * CGFloat(h)).integral.intersection(full)
            if !px.isNull && !px.isEmpty { ctx.fill(px) }
        }
        guard let out = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Pixel size of a PNG (nil if it is not an image).
    static func pixelSize(_ png: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }

    /// Where a `scaledToFit` image of `imagePixels` is actually drawn inside a container of `container` (centred).
    /// Letterboxing leaves bars on two sides; the screenshot occupies only this rectangle.
    static func displayedRect(imagePixels: CGSize, in container: CGSize) -> CGRect? {
        guard imagePixels.width > 0, imagePixels.height > 0, container.width > 0, container.height > 0 else { return nil }
        let scale = min(container.width / imagePixels.width, container.height / imagePixels.height)
        let w = imagePixels.width * scale, h = imagePixels.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    /// The box dragged between two points in the overlay's coordinates, as fractions of the IMAGE (not of the overlay):
    /// points are mapped through the displayed image rectangle and clamped to it. A drag that does not touch the
    /// image (it is entirely in the letterbox bars), a click or a sliver gives nil.
    static func rect(from a: CGPoint, to b: CGPoint, container: CGSize, imagePixels: CGSize) -> CGRect? {
        guard let shown = displayedRect(imagePixels: imagePixels, in: container) else { return nil }
        let rawMinX = min(a.x, b.x), rawMaxX = max(a.x, b.x), rawMinY = min(a.y, b.y), rawMaxY = max(a.y, b.y)
        guard rawMaxX > shown.minX, rawMinX < shown.maxX, rawMaxY > shown.minY, rawMinY < shown.maxY else { return nil }
        func clampX(_ v: CGFloat) -> CGFloat { min(max(v, shown.minX), shown.maxX) }
        func clampY(_ v: CGFloat) -> CGFloat { min(max(v, shown.minY), shown.maxY) }
        let x0 = (clampX(rawMinX) - shown.minX) / shown.width, x1 = (clampX(rawMaxX) - shown.minX) / shown.width
        let y0 = (clampY(rawMinY) - shown.minY) / shown.height, y1 = (clampY(rawMaxY) - shown.minY) / shown.height
        let r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        return r.width * shown.width >= 4 && r.height * shown.height >= 4 ? r : nil
    }
}
