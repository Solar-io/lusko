// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Video frames and PDF page images for deep read (docs/lusko/WPN-FILER-REBUILD.md §0.9). TEST-LINKED: Foundation, CoreGraphics, ImageIO,
// AVFoundation, PDFKit.
//
// Both run in the picture helper process (`FilerOCRHelper`), so a decoder that crashes or a video that eats memory takes the helper down and
// not Lusko: the file comes back with no frames. Every shot is a FRESH JPEG: scaled, flattened onto white and carrying no metadata at all,
// the same as a picture sent to a model. The text of each shot is read on this Mac (Vision) so it can be checked for secrets and sent as text
// even when pictures themselves may not leave.

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import PDFKit

/// One rendered frame or page: the picture, what it is, and the text recognised in it.
struct FilerShot: Equatable, Sendable {
    var jpeg: Data
    var label: String
    var text: String
}

/// Who renders frames and pages. The real one is the helper process; a test may supply one that fails.
protocol FilerRendering: Sendable {
    func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot]
    func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot]
    /// Frames from a video where the picture changes, mixed with an even spread, `count` in all. `probes` is how many moments are compared.
    func sceneFrames(path: String, count: Int, probes: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot]
}

extension FilerRendering {
    /// A renderer that does not look for scene changes gives the even spread.
    func sceneFrames(path: String, count: Int, probes: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] {
        frames(path: path, count: count, side: side, quality: quality, timeout: timeout)
    }
}

enum FilerRender {
    /// Scaled so the longest side is at most `side`, flattened onto white, encoded as JPEG with no metadata. nil when it cannot be encoded.
    static func jpeg(_ image: CGImage, side: Int, quality: Double) -> Data? {
        let longest = max(image.width, image.height)
        let scale = side > 0 && longest > side ? Double(side) / Double(longest) : 1
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let flat = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The times to take frames at: the middle of `count` equal parts of the duration.
    static func frameTimes(duration: Double, count: Int) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        return (0..<count).map { duration * (Double($0) + 0.5) / Double(count) }
    }

    /// Frames spread evenly through a video. Stops at the deadline or when the pictures add up to `maxBytes`, and returns what it has.
    static func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval, maxBytes: Int = 200 * 1_048_576, vision: LuskoVisionPerforming) -> [FilerShot] {
        let deadline = Date().addingTimeInterval(timeout)
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let times = frameTimes(duration: CMTimeGetSeconds(asset.duration), count: count).map { (time: $0, scene: false) }
        return shots(asset: asset, at: times, side: side, quality: quality, deadline: deadline, maxBytes: maxBytes, vision: vision)
    }

    /// Frames where the picture changes (a new scene, a new slide, a title card) plus an even spread, `count` in all. The moments are compared at a
    /// tiny size, so looking at `probes` of them costs little even in a two-hour video. A video that does not change gets the even spread.
    static func sceneFrames(path: String, count: Int, probes: Int, side: Int, quality: Double, timeout: TimeInterval, maxBytes: Int = 200 * 1_048_576,
                            vision: LuskoVisionPerforming) -> [FilerShot] {
        let deadline = Date().addingTimeInterval(timeout)
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let duration = CMTimeGetSeconds(asset.duration)
        // Looking may use up to half the time, so the frames themselves can still be made.
        let lookUntil = Date().addingTimeInterval(timeout / 2)
        let times = pickTimes(duration: duration, count: count, changes: changes(asset: asset, duration: duration, probes: probes, until: lookUntil))
        return shots(asset: asset, at: times, side: side, quality: quality, deadline: deadline, maxBytes: maxBytes, vision: vision)
    }

    private static func shots(asset: AVURLAsset, at times: [(time: Double, scene: Bool)], side: Int, quality: Double, deadline: Date, maxBytes: Int,
                              vision: LuskoVisionPerforming) -> [FilerShot] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if side > 0 { generator.maximumSize = CGSize(width: side, height: side) }
        // Keyframes are close enough and avoid decoding from the start of a two-hour video.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        var shots: [FilerShot] = []
        var bytes = 0
        for pick in times where Date() < deadline && bytes < maxBytes {
            autoreleasepool {
                guard let image = try? generator.copyCGImage(at: CMTime(seconds: pick.time, preferredTimescale: 600), actualTime: nil),
                      let data = jpeg(image, side: side, quality: quality) else { return }
                bytes += data.count
                shots.append(FilerShot(jpeg: data, label: "frame at \(Int(pick.time)) s" + (pick.scene ? " (the picture changes)" : ""), text: vision.recognizeText(in: image)))
            }
        }
        return shots
    }

    /// How much the picture differs from the moment before, at each of `probes` moments (0 to 1).
    private static func changes(asset: AVURLAsset, duration: Double, probes: Int, until: Date) -> [(time: Double, change: Double)] {
        guard duration.isFinite, duration > 0, probes > 1 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 96, height: 96)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        var found: [(time: Double, change: Double)] = []
        var previous: [UInt8]?
        for time in frameTimes(duration: duration, count: probes) where Date() < until {
            autoreleasepool {
                guard let image = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil), let mark = signature(of: image) else { return }
                if let previous { found.append((time, difference(previous, mark))) }
                previous = mark
            }
        }
        return found
    }

    /// A 16 by 16 grey picture of the frame: enough to tell one scene from another.
    static func signature(of image: CGImage) -> [UInt8]? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }

    /// The mean difference of two signatures, 0 (the same) to 1 (black against white).
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var total = 0
        for i in 0..<a.count { total += abs(Int(a[i]) - Int(b[i])) }
        return Double(total) / Double(a.count * 255)
    }

    /// The moments to take frames at: up to half of `count` at the biggest changes (each at least `minimum` different and spaced apart), the rest evenly
    /// spread, so the moment that matters and the whole length are both covered. Time order. Exactly `count` when the duration is known.
    static func pickTimes(duration: Double, count: Int, changes: [(time: Double, change: Double)], minimum: Double = 0.08) -> [(time: Double, scene: Bool)] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        let spacing = duration / Double(max(1, count) * 2)
        var scenes: [Double] = []
        for item in changes.sorted(by: { $0.change > $1.change }) where item.change >= minimum && scenes.count < (count + 1) / 2 {
            if scenes.contains(where: { abs($0 - item.time) < spacing }) { continue }
            scenes.append(item.time)
        }
        let spread = frameTimes(duration: duration, count: count - scenes.count)
        return (scenes.map { (time: $0, scene: true) } + spread.map { (time: $0, scene: false) }).sorted { $0.time < $1.time }
    }

    /// The pages `pages` (0-based) of a PDF, rendered so the longest side is about `side`. PDFKit draws them, because Core Graphics' own page drawing leaves out what
    /// sits on the page: a filled-in form would come out with its boxes empty.
    static func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval, maxBytes: Int = 200 * 1_048_576, vision: LuskoVisionPerforming) -> [FilerShot] {
        let deadline = Date().addingTimeInterval(timeout)
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)), !document.isLocked || document.unlock(withPassword: "") else { return [] }
        var shots: [FilerShot] = []
        var bytes = 0
        for index in pages where Date() < deadline && bytes < maxBytes {
            autoreleasepool {
                guard index >= 0, index < document.pageCount, let page = document.page(at: index),
                      let image = image(of: page, side: side), let data = jpeg(image, side: side, quality: quality) else { return }
                bytes += data.count
                shots.append(FilerShot(jpeg: data, label: "page \(index + 1)", text: vision.recognizeText(in: image)))
            }
        }
        return shots
    }

    /// One page on white, annotations and all, with its longest side about `side` and never more than 4,000 pixels.
    static func image(of page: PDFPage, side: Int) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }   // the media box comes from the file
        let turned = abs(page.rotation) % 180 == 90
        let shown = CGSize(width: turned ? box.height : box.width, height: turned ? box.width : box.height)
        let scale = Double(min(max(side, 64), 4_000)) / Double(max(shown.width, shown.height))
        let width = Int((Double(shown.width) * scale).rounded()), height = Int((Double(shown.height) * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    /// Runs one helper operation. Shared by the helper process and the in-process fallback.
    static func perform(op: String, header: [String: Any], vision: LuskoVisionPerforming) -> [FilerShot]? {
        guard let path = header["path"] as? String else { return nil }
        let side = header["side"] as? Int ?? 1_536, quality = header["quality"] as? Double ?? 0.7
        let timeout = header["timeout"] as? Double ?? 120
        switch op {
        case "frames":
            let count = header["count"] as? Int ?? 8
            if header["scenes"] as? Bool == true {
                return sceneFrames(path: path, count: count, probes: header["probes"] as? Int ?? 120, side: side, quality: quality, timeout: timeout, vision: vision)
            }
            return frames(path: path, count: count, side: side, quality: quality, timeout: timeout, vision: vision)
        case "pages": return pages(path: path, pages: header["pages"] as? [Int] ?? [], side: side, quality: quality, timeout: timeout, vision: vision)
        default: return nil
        }
    }
}
