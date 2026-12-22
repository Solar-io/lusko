// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AppKit
import CoreImage
import Foundation

/// Overlay text keeps every letter inside the frame. Drawn through the
/// composer, which is what both the preview and the export draw with, and
/// measured on the pixels that come out: white words on black, so every lit
/// pixel is text.
enum RecorderTextWrapTests {

    private static let wide = CGSize(width: 1920, height: 1080)
    /// Room for a long caption on one line, at the same height as the crop.
    private static let roomy = CGSize(width: 3000, height: 1080)
    private static let sentence = "A long caption that runs well past both edges of a tall video"

    static func run(_ suite: TestSuite) {
        longCaptions(suite)
        shortCaptions(suite)
        longWords(suite)
        crowdedFrames(suite)
        smallerExports(suite)
        repeatedCaptions(suite)
    }

    // MARK: - Wrapping

    private static func longCaptions(_ suite: TestSuite) {
        guard let whole = ink(sentence, source: roomy, aspect: .original) else {
            suite.expect(false, "the reference caption draws")
            return
        }
        for anchor in RecorderTextOverlay.Anchor.allCases {
            guard let cropped = ink(sentence, anchor: anchor, source: wide, aspect: .vertical) else {
                suite.expect(false, "a long caption draws at \(anchor.rawValue)")
                continue
            }
            suite.expect(cropped.size == CGSize(width: 606, height: 1080),
                         "the 9:16 crop of a 1920 x 1080 video is 606 x 1080")
            suite.expect(cropped.isInside(by: 20),
                         "a long caption keeps clear of all four edges at \(anchor.rawValue), got \(cropped.box)")
            suite.expect(abs(cropped.amount / whole.amount - 1) < 0.03,
                         "every letter of a long caption is drawn, at its own size, at \(anchor.rawValue): "
                         + "\(cropped.amount) of \(whole.amount)")
            suite.expect(cropped.box.height > whole.box.height * 3,
                         "a long caption takes several lines at \(anchor.rawValue)")
        }

        // What the tester saw: a 1920 x 360 clip turned upright.
        let strip = CGSize(width: 360, height: 1920)
        let placeholder = ink("Your text here", source: strip, aspect: .original)
        let placeholderWhole = ink("Your text here", source: CGSize(width: 1920, height: 1920), aspect: .original)
        suite.expect(placeholder?.isInside(by: 8) == true,
                     "the placeholder stays inside a very narrow video")
        if let placeholder, let placeholderWhole {
            suite.expect(abs(placeholder.amount / placeholderWhole.amount - 1) < 0.03,
                         "words that fit on a line of their own wrap and are not made smaller")
        }

        // No spaces to break at, and still many places where a line may end.
        let japanese = "これは縦長の動画でも画面の端からはみ出さない長い字幕です"
        let japaneseWhole = ink(japanese, source: roomy, aspect: .original)
        let japaneseCropped = ink(japanese, source: wide, aspect: .vertical)
        suite.expect(japaneseCropped?.isInside(by: 20) == true, "Japanese text stays inside the frame")
        if let japaneseWhole, let japaneseCropped {
            suite.expect(abs(japaneseCropped.amount / japaneseWhole.amount - 1) < 0.03,
                         "Japanese text wraps between characters and is not made smaller")
        }

        // Each side of the frame lines the text up with itself.
        let left = ink(sentence, anchor: .leading, source: wide, aspect: .vertical)
        let right = ink(sentence, anchor: .trailing, source: wide, aspect: .vertical)
        if let left, let right {
            suite.expect(left.leftEdges < right.leftEdges, "text on the left edge is lined up on the left")
        }
    }

    // MARK: - Text that already fits

    /// The drawing as it was before text wrapped, kept here as the reference:
    /// a caption with room must come out pixel for pixel the same.
    private static func shortCaptions(_ suite: TestSuite) {
        let cases: [(String, RecorderTextOverlay.Anchor, Double, RecorderSupport.Aspect)] = [
            ("Your text here", .bottom, 0.06, .original),
            ("Your text here", .topLeading, 0.1, .original),
            ("Two lines\nof different length", .trailing, 0.06, .original),
            ("Hello", .bottomTrailing, 0.06, .vertical),
        ]
        for (text, anchor, size, aspect) in cases {
            let overlay = RecorderTextOverlay(text: text, start: 0, end: 4, anchor: anchor, size: size)
            guard let drawn = frame(overlay, source: wide, aspect: aspect),
                  let words = beforeWrapping(text, pointSize: (1080 * CGFloat(size)).rounded())
            else {
                suite.expect(false, "\(text) draws")
                continue
            }
            let canvas = CGSize(width: drawn.width, height: drawn.height)
            let origin = anchor.origin(of: CGSize(width: words.width, height: words.height), in: canvas)
            let expected = CIImage(cgImage: words)
                .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
                .composited(over: black(canvas))
            let before = render(expected, size: canvas).map(luminance)
            suite.expect(before == luminance(drawn) && luminance(drawn).contains { $0 > 200 },
                         "\"\(text)\" at \(anchor.rawValue) looks the way it did before text wrapped")
        }
    }

    private static func beforeWrapping(_ text: String, pointSize: CGFloat) -> CGImage? {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = pointSize * 0.18
        shadow.shadowOffset = CGSize(width: 0, height: -pointSize * 0.04)
        let words = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: pointSize, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            .shadow: shadow,
        ])
        let bounds = words.boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin])
        let padding = pointSize * 0.5
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil,
                                      width: Int((bounds.width + padding * 2).rounded(.up)),
                                      height: Int((bounds.height + padding * 2).rounded(.up)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        words.draw(with: CGRect(x: padding, y: padding, width: bounds.width, height: bounds.height),
                   options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    // MARK: - Text that has to shrink

    private static func longWords(_ suite: TestSuite) {
        let word = "Donaudampfschifffahrtsgesellschaft"
        let drawn = ink(word, size: 0.12, source: wide, aspect: .vertical)
        suite.expect(drawn?.isInside(by: 20) == true,
                     "a word wider than the frame is made small enough to stay inside")
        if let drawn {
            suite.expect(drawn.box.height < 80 && drawn.box.width > 380,
                         "a word that shrank is on one line and uses the width it has, got \(drawn.box)")
        }
    }

    private static func crowdedFrames(_ suite: TestSuite) {
        let paragraph = String(repeating: "Everything there is to say ", count: 7)
        let drawn = ink(paragraph, size: 0.16, source: wide, aspect: .vertical)
        suite.expect(drawn?.isInside(by: 20) == true,
                     "the longest text at the largest size still fits the frame from top to bottom")
        let tiny = ink(paragraph, size: 0.16, source: CGSize(width: 160, height: 90), aspect: .original)
        suite.expect(tiny?.isInside(by: 1) == true, "long text stays inside a very small video")
    }

    // MARK: - A smaller file

    /// "Small" and GIF draw on a smaller canvas than the preview. The lines have to end at the same words, or the saved
    /// video does not look like what was edited.
    private static func smallerExports(_ suite: TestSuite) {
        for size in [0.05, 0.06, 0.08, 0.11] {
            guard let preview = ink(sentence, size: size, source: wide, aspect: .vertical) else {
                suite.expect(false, "the caption draws at \(size)")
                continue
            }
            for scale in [0.5, 0.37] {
                let small = ink(sentence, size: size, source: wide, aspect: .vertical, outputScale: scale)
                guard let small else {
                    suite.expect(false, "the caption draws at \(size) on a \(scale) canvas")
                    continue
                }
                suite.expect(small.size.width < preview.size.width * scale + 2, "the smaller canvas is smaller")
                let widthOff = abs(small.box.width - preview.box.width * scale)
                let heightOff = abs(small.box.height - preview.box.height * scale)
                suite.expect(widthOff < 6 && heightOff < 6,
                             "lines end where they did in the preview, text \(size) on a \(scale) canvas: "
                             + "\(small.box) of \(preview.box)")
                suite.expect(small.isInside(by: 20 * scale), "and stay inside, text \(size) on a \(scale) canvas")
            }
        }
    }

    // MARK: - The cache

    /// The same words at the same size, in a wide frame first: the drawing kept
    /// from it must not come back for the narrow one, nor the reverse.
    private static func repeatedCaptions(_ suite: TestSuite) {
        RecorderTextRenderer.clearCache()
        let words = "The same words in a wide frame and then in a narrow one"
        let first = ink(words, source: roomy, aspect: .original)
        let narrow = ink(words, source: wide, aspect: .vertical)
        let second = ink(words, source: roomy, aspect: .original)
        suite.expect(narrow?.isInside(by: 20) == true,
                     "a caption already drawn for a wide frame is laid out again for a narrow one")
        suite.expect(first != nil && first?.box == second?.box,
                     "a caption drawn for a narrow frame does not come back for a wide one")
    }

    // MARK: - Measuring

    private struct Ink {
        let size: CGSize
        /// The lit pixels, counted from the top left.
        let box: CGRect
        /// How much light there is, in whole white pixels.
        let amount: Double
        /// Where each lit row starts, on average.
        let leftEdges: Double

        func isInside(by margin: CGFloat) -> Bool {
            box.minX >= margin && box.minY >= margin
                && box.maxX <= size.width - margin && box.maxY <= size.height - margin
        }
    }

    private static func ink(_ text: String,
                            anchor: RecorderTextOverlay.Anchor = .bottom,
                            size: Double = 0.06,
                            source: CGSize,
                            aspect: RecorderSupport.Aspect,
                            outputScale: CGFloat = 1) -> Ink? {
        let overlay = RecorderTextOverlay(text: text, start: 0, end: 4, anchor: anchor, size: size)
        guard let image = frame(overlay, source: source, aspect: aspect, outputScale: outputScale) else { return nil }
        let light = luminance(image)
        var left = image.width, right = -1, top = image.height, bottom = -1
        var total = 0.0, starts = 0.0, rows = 0.0
        for y in 0..<image.height {
            var start: Int?
            for x in 0..<image.width {
                let value = light[y * image.width + x]
                guard value > 24 else { continue }
                total += Double(value) / 255
                if start == nil { start = x }
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
            if let start {
                starts += Double(start)
                rows += 1
            }
        }
        guard right >= 0 else { return nil }
        return Ink(size: CGSize(width: image.width, height: image.height),
                   box: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1),
                   amount: total,
                   leftEdges: starts / rows)
    }

    /// One frame from the middle of the caption, over a black video.
    private static func frame(_ overlay: RecorderTextOverlay,
                              source: CGSize,
                              aspect: RecorderSupport.Aspect,
                              outputScale: CGFloat = 1) -> CGImage? {
        var document = RecorderEditDocument()
        document.texts = [overlay]
        document.aspect = aspect.rawValue
        guard let plan = RecorderComposer.makePlan(document: document,
                                                   track: RecorderPointerTrack(),
                                                   sourceSize: source,
                                                   frameRate: 10,
                                                   duration: 4,
                                                   outputScale: outputScale) else { return nil }
        let composer = RecorderComposer(plan: plan)
        return render(composer.render(black(source), at: 2), size: composer.canvasSize)
    }

    private static func black(_ size: CGSize) -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
    }

    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    private static func render(_ image: CIImage, size: CGSize) -> CGImage? {
        context.createCGImage(image, from: CGRect(origin: .zero, size: size))
    }

    private static func luminance(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width,
                                    space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }
}
