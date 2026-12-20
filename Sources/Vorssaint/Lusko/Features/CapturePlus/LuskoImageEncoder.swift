// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Encodes a finished capture as PNG or JPEG
// (docs/lusko/WPG-SHOTTR.md section 22).
//
// TEST-LINKED (CoreGraphics and ImageIO only), so the tests encode real pixels
// and read the real bytes back.
//
// WHAT A FILE CARRIES. The only metadata is what makes the picture display
// right: pixels-per-point as DPI (the convention upstream's PNG writer and the
// system screenshot tool use), the colour profile ImageIO attaches, and the
// structural Exif ImageIO writes by itself (colour space, pixel size). Nothing
// is added: no Software, no Artist, no HostComputer, no document name, no file
// path, no user name, no date, no location. `allowedMetadataKeys` is the list
// a test pins, so a new key cannot arrive unnoticed.

import CoreGraphics
import Foundation
import ImageIO

enum LuskoImageEncoder {
    /// Top-level and nested property names a written file may carry.
    static let allowedTopLevelKeys: Set<String> = [
        "ColorModel", "DPIHeight", "DPIWidth", "Depth", "PixelHeight", "PixelWidth",
        "ProfileName", "HasAlpha", "{Exif}", "{JFIF}", "{TIFF}", "{PNG}", "IsIndexed", "Orientation",
    ]
    static let allowedExifKeys: Set<String> = ["ColorSpace", "PixelXDimension", "PixelYDimension"]
    static let allowedTIFFKeys: Set<String> = ["ResolutionUnit", "XResolution", "YResolution", "Orientation"]

    /// The destination's property dictionary: density and, for JPEG, quality.
    /// Nothing else is ever put in it.
    static func properties(format: LuskoOutputFormat, scale: CGFloat, quality: Double) -> [CFString: Any] {
        let dpi = Double(max(scale, 0.01)) * 72
        var result: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format == .jpeg {
            result[kCGImageDestinationLossyCompressionQuality] = LuskoOutputFormat.clampedQuality(quality)
        }
        return result
    }

    static func data(from image: CGImage, scale: CGFloat, format: LuskoOutputFormat,
                     quality: Double = LuskoOutputFormat.defaultQuality) -> Data? {
        var source = image
        if format == .jpeg, LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: image.alphaInfo.rawValue) {
            guard let flat = flattenedOverWhite(image) else { return nil }
            source = flat
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, format.typeIdentifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(
            destination, source,
            properties(format: format, scale: scale, quality: quality) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// A JPEG (or PNG) rewrite of PNG bytes upstream already produced. Returns
    /// nil if the bytes are not a PNG or do not decode, so the caller keeps its
    /// own bytes rather than writing a half-converted file.
    static func transcode(png: Data, to format: LuskoOutputFormat, scale: CGFloat,
                          quality: Double = LuskoOutputFormat.defaultQuality) -> Data? {
        guard LuskoOutputFormat.isPNG(png) else { return nil }
        if format == .png { return png }
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return data(from: image, scale: scale, format: .jpeg, quality: quality)
    }

    /// The picture resampled to `size` pixels (high-quality interpolation), in
    /// sRGB with straight handling of transparency. nil if `size` is not positive
    /// or the bitmap cannot be made.
    static func resampled(_ image: CGImage, to size: LuskoPixelSize) -> CGImage? {
        guard size.width > 0, size.height > 0,
              size.width <= LuskoImageOps.maxSide, size.height <= LuskoImageOps.maxSide,
              size.width * size.height <= LuskoImageOps.maxPixels,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }

    /// The picture painted over opaque white, in sRGB.
    static func flattenedOverWhite(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .none
        context.draw(image, in: rect)
        return context.makeImage()
    }
}
