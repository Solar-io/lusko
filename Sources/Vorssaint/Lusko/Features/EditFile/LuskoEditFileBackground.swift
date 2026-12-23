// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Edit File can put behind the subject of a picture: nothing, the picture's own background out of focus, a plain colour or
// another picture. TEST-LINKED (Vision and Core Image, both part of macOS and run on this Mac).
//
// The subject is cut out once, from the untouched picture, and each background goes behind that same cut-out, so changing
// from one to another never leaves a trace of the last. Hair and soft edges carry some of the old background in them; that is
// taken out while cutting (`LuskoEditFileSoftEdge` and `cleaned`), or a rim of it would show on the new one.

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

/// A plain colour in sRGB, 0 to 1.
struct LuskoEditFileColor: Equatable, Sendable {
    var red: Double, green: Double, blue: Double

    static let white = LuskoEditFileColor(.white)

    init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    init(_ id: ScreenshotSupport.ColorID) { (red, green, blue) = id.components }

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// A picture to go behind the subject. The same one only when it is the very same picture.
final class LuskoEditFileBackdrop: Equatable, @unchecked Sendable {
    let image: CGImage

    init(_ image: CGImage) { self.image = image }

    static func == (a: LuskoEditFileBackdrop, b: LuskoEditFileBackdrop) -> Bool { a.image === b.image }
}

enum LuskoEditFileBackground: Equatable, Sendable {
    /// The picture's own.
    case kept
    case removed
    /// The picture's own, out of focus, 0 to 1.
    case blurred(Double)
    case color(LuskoEditFileColor)
    case picture(LuskoEditFileBackdrop)

    /// The four ways to change it, as they are offered.
    enum Kind: CaseIterable, Sendable { case remove, blur, color, picture }

    /// Nil for the picture's own.
    var kind: Kind? {
        switch self {
        case .kept: return nil
        case .removed: return .remove
        case .blurred: return .blur
        case .color: return .color
        case .picture: return .picture
        }
    }
}

extension LuskoEditFilePicture {
    enum CutoutError: Error, Equatable {
        /// Vision found nothing that stands out from its background.
        case noSubject
        /// The picture has no background to take away: it is see-through there already.
        case alreadyClear
        case failed
    }

    // MARK: The subject

    /// The subject on a see-through ground. Vision's model is part of macOS and runs on this Mac.
    static func withoutBackground(_ image: CGImage) -> Result<CGImage, CutoutError> {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return .failure(.noSubject) }
            let mask = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
            return cutOut(image, mask: CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()]))
                .map { .success($0) } ?? .failure(.failed)
        } catch {
            return .failure(.failed)
        }
    }

    /// Whether the picture came without a background, as a logo or a cut-out does. The see-through corners of a window's
    /// screenshot are too little to say so.
    static func isCutOut(_ image: CGImage) -> Bool {
        guard hasAlpha(image), let small = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 96,
                                                     space: CGColorSpaceCreateDeviceGray(),
                                                     bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
        small.interpolationQuality = .medium
        small.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 96))
        guard let data = small.data else { return false }
        let clear = UnsafeRawBufferPointer(start: data, count: 96 * 96).reduce(0) { $0 + ($1 < 26 ? 1 : 0) }
        return clear * 20 >= 96 * 96
    }

    /// `image` where `mask` is white, see-through where it is black.
    static func cutOut(_ image: CGImage, mask: CIImage) -> CGImage? {
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard mask.extent.width > 0, mask.extent.height > 0 else { return nil }
        let fitted = mask
            .transformed(by: CGAffineTransform(translationX: -mask.extent.minX, y: -mask.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width, y: extent.height / mask.extent.height))
        let photo = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
        let span = Double(max(image.width, image.height))
        // Vision's mask fades at the picture's own border, which would leave a see-through line there.
        let inner = extent.insetBy(dx: min(3, extent.width / 4), dy: min(3, extent.height / 4))
        let solid = photo.settingAlphaOne(in: extent)
        let alpha = LuskoEditFileSoftEdge.tightened(fitted.cropped(to: inner).clampedToExtent().cropped(to: extent), around: solid,
                                                    in: extent, context: plainContext)
        let filter = CIFilter.blendWithRedMask()
        filter.inputImage = cleaned(solid, mask: alpha, span: span, in: extent)
        filter.backgroundImage = CIImage(color: .clear).cropped(to: extent)
        filter.maskImage = alpha
        guard var output = filter.outputImage else { return nil }
        if hasAlpha(image) { output = output.applyingFilter("CISourceInCompositing", parameters: ["inputBackgroundImage": photo]) }
        return plainContext.createCGImage(output.cropped(to: extent), from: extent, format: .RGBA8, colorSpace: space(for: image), deferred: false)
    }

    /// The subject's own colour, without what shines through from behind at soft edges. Every pixel there is part subject and
    /// part background; the average subject and the average background around it say how much of each, and what is left over is
    /// the pixel's own detail. Once with a wide look around, and once more with a near one.
    private static func cleaned(_ photo: CIImage, mask: CIImage, span: Double, in extent: CGRect) -> CIImage {
        func blend(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: b, kCIInputMaskImageKey: mask]).cropped(to: extent)
        }
        func average(_ image: CIImage, _ radius: Double) -> CIImage {
            image.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent).unpremultiplyingAlpha().settingAlphaOne(in: extent)
        }
        let clear = CIImage(color: .clear).cropped(to: extent), black = CIImage(color: .black).cropped(to: extent)
        var (front, back) = (photo, photo)
        for radius in [max(8, span * 0.02), max(1.5, span * 0.002)] {
            // Blended twice, so that the surest pixels say the most about what each side looks like.
            let subject = average(blend(blend(front, clear), clear), radius)
            back = average(blend(clear, blend(clear, back)), radius)
            let mixed = blend(subject, back)
            // CISubtractBlendMode takes the image from its background and stops at 0, so more and less go separately.
            let more = blend(mixed.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: photo]), black)
            let less = blend(photo.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: mixed]), black)
            let raised = more.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: subject])
            front = less.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: raised]).cropped(to: extent)
        }
        return front
    }

    // MARK: What goes behind it

    /// `picture` with `background` behind its subject. `span` is the longest side its blur is measured on, which stays as it
    /// was when a crop makes the picture smaller.
    static func composed(_ picture: CGImage, subject: CGImage, _ background: LuskoEditFileBackground, span: Double) -> CGImage? {
        let whole = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        guard subject.width == picture.width, subject.height == picture.height else { return nil }
        let behind: (CGContext) -> Bool
        switch background {
        case .kept: return picture
        case .removed: return subject
        case .color(let color):
            behind = { $0.setFillColor(color.cgColor); $0.fill(whole); return true }
        case .picture(let backdrop):
            behind = { context in
                draw(backdrop.image, filling: context, of: whole.size)
                return true
            }
        case .blurred(let strength):
            behind = { context in
                guard let soft = outOfFocus(picture, without: subject, sigma: blurSigma(strength, span: span), span: span) else { return false }
                context.draw(soft, in: whole)
                return true
            }
        }
        var isBlur = false
        if case .blurred = background { isBlur = true }
        // Only a blur leaves the round corners of a window's screenshot see-through: the others are there to fill them.
        guard let context = canvas(picture.width, picture.height, like: picture, seeThrough: isBlur && hasAlpha(picture)),
              behind(context) else { return nil }
        context.interpolationQuality = .none
        context.draw(subject, in: whole)
        if isBlur, hasAlpha(picture) {
            context.setBlendMode(.destinationIn)
            context.draw(picture, in: whole)
        }
        return context.makeImage()
    }

    /// `image` covering a picture as large and as coloured as `picture`, the way it is seen behind the subject.
    static func filled(with image: CGImage, like picture: CGImage) -> CGImage? {
        guard let context = canvas(picture.width, picture.height, like: picture, seeThrough: false) else { return nil }
        draw(image, filling: context, of: CGSize(width: picture.width, height: picture.height))
        return context.makeImage()
    }

    /// A see-through picture stands on white, as it does in every file that cannot be see-through.
    private static func draw(_ image: CGImage, filling context: CGContext, of size: CGSize) {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = image.width == Int(size.width) && image.height == Int(size.height) ? .none : .high
        context.draw(image, in: filling(size, with: image))
    }

    /// Where a picture of another shape goes so that it covers `size`: its middle stays in the middle.
    static func filling(_ size: CGSize, with image: CGImage) -> CGRect {
        let factor = max(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
        let (width, height) = (CGFloat(image.width) * factor, CGFloat(image.height) * factor)
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    /// Slow at the start, where a little already shows, and strong enough at the end that nothing can be made out.
    static func blurSigma(_ strength: Double, span: Double) -> Double {
        let strength = strength.isFinite ? min(max(strength, 0), 1) : 0
        return span * 0.032 * pow(strength, 1.5)
    }

    /// The picture's background alone, blurred. The subject is taken out of it first and the hole filled with what is around
    /// it, or its own colours would glow around it. What fills the hole is soft anyway, so a small version is enough for it,
    /// and for all of it once the blur is wider than the small version's own detail.
    private static func outOfFocus(_ picture: CGImage, without subject: CGImage, sigma: Double, span: Double) -> CGImage? {
        let extent = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        let smallPicture = preview(of: picture, longestSide: 1024), smallSubject = preview(of: subject, longestSide: 1024)
        let factor = Double(max(smallPicture.width, smallPicture.height)) / Double(max(picture.width, picture.height))
        let small = CGRect(x: 0, y: 0, width: smallPicture.width, height: smallPicture.height), span = span * factor
        func image(_ picture: CGImage) -> CIImage { CIImage(cgImage: picture, options: [.colorSpace: NSNull()]) }
        func large(_ image: CIImage) -> CIImage {
            image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: extent.width / small.width, y: extent.height / small.height)).cropped(to: extent)
        }
        // A little more than the subject, because hair reaches past its edge, and all of a pixel that is partly subject.
        let wide = image(smallSubject).clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(1, span * 0.003)])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 6)])
            .applyingFilter("CIColorClamp").cropped(to: small)
        let around = image(smallPicture).applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: wide]).cropped(to: small)
        func soft(_ share: Double) -> CIImage {
            around.clampedToExtent().applyingGaussianBlur(sigma: max(1, span * share)).cropped(to: small)
        }
        var filled = soft(0.25).unpremultiplyingAlpha().settingAlphaOne(in: small)
        for share in [0.06, 0.015, 0.004] { filled = soft(share).composited(over: filled) }
        if sigma * factor >= 2 || factor == 1 {
            filled = around.composited(over: filled)
            if sigma * factor > 0.3 { filled = filled.clampedToExtent().applyingGaussianBlur(sigma: sigma * factor).cropped(to: small) }
            if factor < 1 { filled = large(filled) }
        } else {
            let ground = image(picture).applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: large(wide)]).cropped(to: extent)
            filled = ground.composited(over: large(filled))
            if sigma > 0.3 { filled = filled.clampedToExtent().applyingGaussianBlur(sigma: sigma) }
        }
        return plainContext.createCGImage(filled.cropped(to: extent), from: extent, format: .RGBA8, colorSpace: space(for: picture), deferred: false)
    }

    // MARK: Retouching a picture whose background is changed

    /// How much of the subject lies under what was painted, 0 to 1.
    static func share(of subject: CGImage, under mask: LuskoEditFileMask) -> Double {
        let (width, height) = (subject.width, subject.height)
        guard let box = mask.bounds(width: width, height: height),
              let context = canvas(width, height, like: subject, seeThrough: true), let data = context.data else { return 0 }
        context.interpolationQuality = .none
        context.draw(subject, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
        let covered = mask.coverage(width: width, height: height)
        var (painted, solid) = (0, 0)
        for y in box.y..<box.maxY {
            for x in box.x..<box.maxX where covered[y * width + x] == 255 {
                painted += 1
                solid += Int(pixels[y * context.bytesPerRow + x * 4 + 3])
            }
        }
        return painted == 0 ? 0 : Double(solid) / Double(painted) / 255
    }

    /// `subject` with every pixel that differs between `before` and `after` taken from `after`, as solid as it was.
    static func taking(changesFrom before: CGImage, to after: CGImage, into subject: CGImage) -> CGImage? {
        let (width, height) = (subject.width, subject.height)
        guard before.width == width, before.height == height, after.width == width, after.height == height else { return nil }
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let canvases = [before, after, subject].compactMap { image -> CGContext? in
            let context = canvas(width, height, like: subject, seeThrough: true)
            context?.interpolationQuality = .none
            context?.draw(image, in: whole)
            return context
        }
        guard canvases.count == 3, let a = canvases[0].data, let b = canvases[1].data, let out = canvases[2].data else { return nil }
        let (old, new, own) = (a.assumingMemoryBound(to: UInt8.self), b.assumingMemoryBound(to: UInt8.self), out.assumingMemoryBound(to: UInt8.self))
        let row = canvases[2].bytesPerRow
        for y in 0..<height {
            for i in stride(from: y * row, to: y * row + width * 4, by: 4) where memcmp(old + i, new + i, 4) != 0 {
                let solid = Int(own[i + 3])
                for c in i..<(i + 3) { own[c] = UInt8(min(Int(new[c]) * solid / 255, solid)) }
            }
        }
        return canvases[2].makeImage()
    }
}
