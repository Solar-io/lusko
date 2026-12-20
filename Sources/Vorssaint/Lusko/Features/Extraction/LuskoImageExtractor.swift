// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1, §4.3). Photos and screenshots, on this Mac:
//   * EXIF: date taken, camera, pixel size, GPS (kept locally, never put into text for a model);
//   * the picture sent to a model: downscaled to `imageMaxSide` on the long side and re-encoded as JPEG with
//     NO metadata at all (a new CGImageDestination is given no properties), so GPS cannot leave the Mac.
// Test-linked (ImageIO and CoreGraphics only).

import CoreGraphics
import Foundation
import ImageIO

enum LuskoImageExtractor {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "bmp", "webp"]

    private static func source(_ url: URL) -> CGImageSource? { CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) }

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    static func metadata(_ url: URL) -> LuskoImageMetadata? {
        guard let source = source(url), let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        var meta = LuskoImageMetadata()
        meta.width = props[kCGImagePropertyPixelWidth] as? Int
        meta.height = props[kCGImagePropertyPixelHeight] as? Int
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any], let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            meta.dateTaken = exifDate.date(from: text)
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            meta.cameraMake = tiff[kCGImagePropertyTIFFMake] as? String
            meta.cameraModel = tiff[kCGImagePropertyTIFFModel] as? String
        }
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            meta.latitude = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -lat : lat
            meta.longitude = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lon : lon
        }
        return meta
    }

    /// Above this many pixels a picture is not decoded at all (a header can claim anything; 100 megapixels of RGBA is
    /// 400 MB). Real photos top out well below it.
    static let maxPixels: Int64 = 100_000_000

    /// Width times height from the file header alone (no pixel is decoded), or nil if there is no readable header.
    static func pixelCount(_ url: URL) -> Int64? {
        guard let source = source(url), let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w >= 0, h >= 0 else { return nil }
        let (product, overflow) = Int64(w).multipliedReportingOverflow(by: Int64(h))
        return overflow ? Int64.max : product
    }

    /// The picture scaled so its long side is at most `maxSide`, orientation applied. Nil when it cannot be opened or
    /// its header claims more than `maxPixels`.
    static func scaled(_ url: URL, maxSide: Int) -> CGImage? {
        if let pixels = pixelCount(url), pixels > maxPixels { return nil }
        guard let source = source(url) else { return nil }
        // Decoded now and not cached by ImageIO: the caller owns the only copy, and it goes when the caller lets go of it.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide,
                                        kCGImageSourceShouldCache: false,
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// What is sent to a model: downscaled, flattened onto white (JPEG has no alpha), JPEG, and carrying no
    /// metadata whatsoever (no EXIF, no GPS, no camera, no thumbnail).
    static func imageForModel(_ url: URL, maxSide: Int, quality: Double) -> LuskoAIImage? {
        guard let original = source(url), CGImageSourceGetCount(original) > 0, let small = scaled(url, maxSide: maxSide) else { return nil }
        guard let context = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: small.width, height: small.height))
        context.draw(small, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        guard let flat = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        // The only properties are the encoder settings. No EXIF, no GPS, no camera: this is a NEW image from pixels, and
        // nothing from the source is carried over.
        let carriedFromSource: [CFString: Any] = [:]
        var settings: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, quality)),
                                         kCGImageDestinationImageMaxPixelSize: maxSide]
        settings.merge(carriedFromSource) { current, _ in current }
        let properties = settings as CFDictionary
        CGImageDestinationAddImage(destination, flat, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return LuskoAIImage(data: data as Data, mediaType: "image/jpeg")
    }
}
