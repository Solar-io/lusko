// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. The before/after GIF (matrix row E20; docs/lusko/WPG-SHOTTR.md
// sections 4.5 and 23): the plan (common size, hold times, loop, limits) and the
// encoder. TEST-LINKED. Apple's ImageIO only: no private API, no network, no
// subprocess.
//
// LIMITS, because a GIF is the one output where a careless request can allocate
// gigabytes: at most `maxFrames` frames; no side over `maxSide`; no frame over
// `maxFramePixels`; no more than `maxTotalPixels` across all frames (that is what
// ImageIO holds while it encodes: about 4 bytes each, so 128 MB at the limit);
// and no output over `maxOutputBytes`. A picture past a size limit is scaled DOWN
// (same shape) rather than refused; a count past a limit is refused.

import CoreGraphics
import Foundation
import ImageIO

/// Why a GIF was not made.
enum LuskoGIFRefusal: Error, Equatable, Sendable {
    case tooFewFrames
    case tooManyFrames
    case emptyFrame
    case encodeFailed
    case outputTooLarge
    /// A layout whose canvas passes the side, per-frame or total pixel limit.
    /// `plan` never produces one; a hand-built layout can, and is refused before
    /// any bitmap is allocated.
    case overLimit
}

struct LuskoGIFLayout: Equatable, Sendable {
    struct Frame: Equatable, Sendable {
        /// Where the picture sits on the canvas, in pixels from the top left. It
        /// keeps its own aspect ratio and is centred; the rest of the canvas is white.
        var fit: CGRect
        /// How long the frame shows, in hundredths of a second (what the file stores).
        var delayCentiseconds: Int
    }
    var canvas: LuskoPixelSize
    var frames: [Frame]
    /// 0 = repeat forever, which is what a before/after wants.
    var loopCount: Int
    /// True when the canvas is smaller than the first picture because of a limit.
    var downscaled: Bool
}

enum LuskoGIFPlan {
    static let minFrames = 2
    static let maxFrames = 8
    static let maxSide = 4096
    static let maxFramePixels = 8_388_608
    static let maxTotalPixels = 33_554_432
    static let maxOutputBytes = 64 * 1024 * 1024

    /// A frame's hold is kept inside this range (seconds). Below 0.02 s viewers
    /// disagree about what to do; above 30 s is not an animation.
    static let holdRange: ClosedRange<Double> = 0.02...30
    static let defaultHold = 1.0

    /// The hold in hundredths of a second: clamped, non-finite values become the default.
    static func centiseconds(forHold seconds: Double) -> Int {
        let value = seconds.isFinite ? seconds : defaultHold
        let clamped = min(max(value, holdRange.lowerBound), holdRange.upperBound)
        return Int((clamped * 100).rounded())
    }

    /// Whether a layout stays inside every size limit. Products are checked, so a
    /// canvas near `Int.max` is simply over the limit.
    static func layoutIsWithinLimits(_ layout: LuskoGIFLayout) -> Bool {
        let canvas = layout.canvas
        guard canvas.width >= 1, canvas.height >= 1, canvas.width <= maxSide, canvas.height <= maxSide,
              layout.frames.count >= minFrames, layout.frames.count <= maxFrames else { return false }
        let (area, overflow) = canvas.width.multipliedReportingOverflow(by: canvas.height)
        guard !overflow, area <= maxFramePixels else { return false }
        let (total, totalOverflow) = area.multipliedReportingOverflow(by: layout.frames.count)
        return !totalOverflow && total <= maxTotalPixels
    }

    /// The canvas and frame placement for pictures of these sizes, in order.
    ///
    /// The canvas has the shape of the FIRST picture (the "before"). Each other
    /// picture is fitted inside it, whole and centred, so a picture of a different
    /// size is not stretched. If the first picture is past a size limit, the canvas
    /// and every frame are scaled down together by the same factor.
    static func plan(sizes: [LuskoPixelSize], holds: [Double]) -> Result<LuskoGIFLayout, LuskoGIFRefusal> {
        guard sizes.count >= minFrames else { return .failure(.tooFewFrames) }
        guard sizes.count <= maxFrames else { return .failure(.tooManyFrames) }
        guard sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return .failure(.emptyFrame) }

        let first = sizes[0]
        let area = Double(first.width) * Double(first.height)
        var factor = 1.0
        factor = min(factor, Double(maxSide) / Double(max(first.width, first.height)))
        factor = min(factor, (Double(maxFramePixels) / area).squareRoot())
        factor = min(factor, (Double(maxTotalPixels) / (area * Double(sizes.count))).squareRoot())
        let canvas: LuskoPixelSize
        if factor < 1 {
            canvas = LuskoPixelSize(width: max(1, Int((Double(first.width) * factor).rounded(.down))),
                                    height: max(1, Int((Double(first.height) * factor).rounded(.down))))
        } else {
            canvas = first
        }

        var frames: [LuskoGIFLayout.Frame] = []
        for (index, size) in sizes.enumerated() {
            let fit = min(Double(canvas.width) / Double(size.width), Double(canvas.height) / Double(size.height))
            let width = max(1, min(canvas.width, Int((Double(size.width) * fit).rounded())))
            let height = max(1, min(canvas.height, Int((Double(size.height) * fit).rounded())))
            let rect = CGRect(x: (canvas.width - width) / 2, y: (canvas.height - height) / 2,
                              width: width, height: height)
            let hold = index < holds.count ? holds[index] : defaultHold
            frames.append(.init(fit: rect, delayCentiseconds: centiseconds(forHold: hold)))
        }
        return .success(LuskoGIFLayout(canvas: canvas, frames: frames, loopCount: 0, downscaled: factor < 1))
    }
}

enum LuskoGIFEncoder {
    static let typeIdentifier = "com.compuserve.gif"

    /// The GIF bytes for `images` laid out by `layout`. Frames are drawn one at a
    /// time onto a white canvas (GIF has no partial transparency), then handed to
    /// ImageIO, which quantises each to a 256-colour palette.
    static func data(images: [CGImage], layout: LuskoGIFLayout,
                     maxBytes: Int = LuskoGIFPlan.maxOutputBytes) -> Result<Data, LuskoGIFRefusal> {
        guard images.count == layout.frames.count else { return .failure(.encodeFailed) }
        guard images.count >= LuskoGIFPlan.minFrames else { return .failure(.tooFewFrames) }
        guard images.count <= LuskoGIFPlan.maxFrames else { return .failure(.tooManyFrames) }
        guard LuskoGIFPlan.layoutIsWithinLimits(layout) else { return .failure(.overLimit) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, typeIdentifier as CFString, images.count, nil) else { return .failure(.encodeFailed) }
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: layout.loopCount],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for (image, frame) in zip(images, layout.frames) {
            guard let canvas = LuskoCanvasOps.render(
                layers: [.init(image: image, rect: frame.fit)], size: layout.canvas, fill: .white) else {
                return .failure(.encodeFailed)
            }
            let delay = Double(frame.delayCentiseconds) / 100
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay],
            ]
            CGImageDestinationAddImage(destination, canvas, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return .failure(.encodeFailed) }
        guard output.length <= maxBytes else { return .failure(.outputTooLarge) }
        return .success(output as Data)
    }

    /// Plans and encodes in one step, the way the editor calls it.
    static func beforeAfter(before: CGImage, after: CGImage, holdSeconds: Double = LuskoGIFPlan.defaultHold,
                            maxBytes: Int = LuskoGIFPlan.maxOutputBytes) -> Result<Data, LuskoGIFRefusal> {
        let images = [before, after]
        let sizes = images.map { LuskoPixelSize(width: $0.width, height: $0.height) }
        switch LuskoGIFPlan.plan(sizes: sizes, holds: [holdSeconds, holdSeconds]) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let layout): return data(images: images, layout: layout, maxBytes: maxBytes)
        }
    }
}
