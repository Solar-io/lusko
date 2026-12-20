// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. MEGA thumbnail (120 px) and preview (1000 px) JPEGs made
// with ImageIO (docs/lusko/WPG-SHOTTR.md §5.3.3). The SDK's CoreGraphics
// thumbnailer (`GfxProcCG.mm`) is compiled for iOS only, so on macOS the SDK
// attaches nothing and Lusko supplies both, after the upload, with
// `setThumbnailNode` / `setPreviewNode` (Dash ADR-008's pattern).
//
// TEST-LINKED. ImageIO is a system framework; no SDK.

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LuskoMegaThumbnails {
    static let thumbnailSide = 120
    static let previewSide = 1000

    struct Pair: Equatable, Sendable {
        var thumbnail: Data
        var preview: Data
    }

    /// JPEG thumbnail and preview from PNG bytes; nil when the data is not an
    /// image. The thumbnail is centre-cropped square (MEGA's thumbnails are
    /// square); the preview keeps the aspect ratio and is never enlarged.
    static func make(from imageData: Data) -> Pair? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let thumbnail = jpeg(source: source, maxPixel: thumbnailSide, square: true),
              let preview = jpeg(source: source, maxPixel: previewSide, square: false) else { return nil }
        return Pair(thumbnail: thumbnail, preview: preview)
    }

    private static func jpeg(source: CGImageSource, maxPixel: Int, square: Bool) -> Data? {
        var longest = maxPixel
        if square, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int, min(width, height) > 0 {
            // Scale so the SHORTER side is `maxPixel`, then crop the longer one.
            longest = Int((Double(maxPixel) * Double(max(width, height)) / Double(min(width, height))).rounded(.up))
            longest = min(longest, max(width, height))   // never enlarge
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if square, image.width != image.height {
            let side = min(image.width, image.height)
            let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
            guard let cropped = image.cropping(to: crop) else { return nil }
            image = cropped
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
