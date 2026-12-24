// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Make it fit": the copy under a size somebody picked, such as 2 MB. The quality goes down first, and only when that is not
// enough does the picture get smaller. What had to be done is said. TEST-LINKED.

import CoreGraphics
import Foundation

enum LuskoEditFileLimit: CaseIterable, Equatable, Sendable {
    case none, kb500, mb1, mb2, mb5, mb10

    /// In the Finder's units, where 1 MB is a million bytes.
    var bytes: Int? {
        switch self {
        case .none: return nil
        case .kb500: return 500_000
        case .mb1: return 1_000_000
        case .mb2: return 2_000_000
        case .mb5: return 5_000_000
        case .mb10: return 10_000_000
        }
    }
}

/// A copy's bytes, and what was given up to get there.
struct LuskoEditFileCopy: Equatable, Sendable {
    var data: Data
    /// The quality used, when it had to be lower than the one asked for.
    var quality: Double?
    /// The picture's size, when it had to be made smaller.
    var size: LuskoPixelSize?
}

enum LuskoEditFileFit {
    /// Below this a photo looks broken, so the picture gets smaller instead.
    static let lowestQuality = 0.5

    /// Nil when the picture cannot be written, or cannot be got under `limit` however small.
    static func copy(_ image: CGImage, as format: LuskoEditFileFormat, quality: Double, dpi: Double?, under limit: Int?,
                     isCancelled: () -> Bool = { false }) -> LuskoEditFileCopy? {
        fit(image, quality: quality, hasQuality: format.hasQuality, dpi: dpi, under: limit, isCancelled: isCancelled) {
            LuskoEditFilePicture.data($0, as: format, quality: $1, dpi: $2)
        }
    }

    /// The same, for any way of writing a picture: the Converter's WebP is written by ffmpeg.
    static func fit(_ image: CGImage, quality: Double, hasQuality: Bool, dpi: Double?, under limit: Int?,
                    isCancelled: () -> Bool = { false }, encode: (CGImage, Double, Double?) -> Data?) -> LuskoEditFileCopy? {
        func write(_ image: CGImage, _ quality: Double, _ dpi: Double?) -> Data? {
            autoreleasepool { encode(image, quality, dpi) }
        }
        guard let whole = write(image, quality, dpi) else { return nil }
        guard let limit, whole.count > limit else { return LuskoEditFileCopy(data: whole) }
        var used = quality
        if hasQuality, quality > lowestQuality {
            used = lowestQuality
            guard let least = write(image, used, dpi) else { return nil }
            if least.count <= limit {
                // The best quality that still fits.
                var (low, high, best) = (lowestQuality, quality, least)
                for _ in 0..<5 where !isCancelled() {
                    let middle = (low + high) / 2
                    guard let data = write(image, middle, dpi) else { return nil }
                    if data.count <= limit { (low, best) = (middle, data) } else { high = middle }
                }
                return LuskoEditFileCopy(data: best, quality: low)
            }
        }
        let lowered = used < quality ? used : nil
        var factor = 1.0, bytes = whole.count, tooBig = 1.0
        func shrunk(by factor: Double) -> LuskoEditFileCopy? {
            let size = LuskoPixelSize(width: max(1, Int(Double(image.width) * factor)), height: max(1, Int(Double(image.height) * factor)))
            guard let small = LuskoEditFilePicture.resized(image, to: size),
                  // The same size on paper as before.
                  let data = write(small, used, dpi.map { $0 * factor }) else { return nil }
            return LuskoEditFileCopy(data: data, quality: lowered, size: size)
        }
        for _ in 0..<16 where !isCancelled() {
            // Bytes go roughly with the number of pixels. A little under, so it takes few tries.
            factor *= min(0.9, (Double(limit) / Double(bytes)).squareRoot() * 0.95)
            guard var best = shrunk(by: factor), let size = best.size else { return nil }
            if best.data.count <= limit {
                // Smoothing can save far more than the pixel count says. Take back what was given up for nothing.
                for _ in 0..<5 where best.data.count < limit / 5 * 4 && !isCancelled() {
                    let middle = (factor + tooBig) / 2
                    guard let larger = shrunk(by: middle) else { break }
                    if larger.data.count <= limit { (factor, best) = (middle, larger) } else { tooBig = middle }
                }
                return best
            }
            if size.width == 1 || size.height == 1 { break }
            (bytes, tooBig) = (best.data.count, factor)
        }
        return nil
    }
}
