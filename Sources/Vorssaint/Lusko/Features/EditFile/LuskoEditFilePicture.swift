// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's pixels: reading a picture safely, each whole-picture edit, and the bytes of the copy. TEST-LINKED (Core
// Graphics, ImageIO, Core Image and Vision, all on this Mac), so the tests read real files and check real pixels.
//
// Every edit takes a picture and returns a new one, in the same colour space it came in, and never touches the one it was
// given: that is what undo keeps.

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

/// What a picture file says about itself, read without decoding it.
struct LuskoEditFileHeader: Equatable, Sendable {
    /// As shown, with the camera's rotation applied.
    var size: LuskoPixelSize
    /// The Exif orientation, 1 to 8.
    var orientation: Int
    var typeIdentifier: String
    /// Pictures in the file. A GIF's first is the one edited.
    var frames: Int
    /// Dots per inch, kept in the copy so it prints at the same size. Nil when the file does not say.
    var dpi: Double?
}

enum LuskoEditFilePicture {
    enum ReadError: Error, Equatable {
        case unreadable
        /// More pixels than this Mac should be asked to hold.
        case tooLarge(LuskoPixelSize)
    }

    // MARK: Reading

    static func header(of source: CGImageSource) -> Result<LuskoEditFileHeader, ReadError> {
        let frames = CGImageSourceGetCount(source)
        guard frames > 0, let type = CGImageSourceGetType(source) as String? else { return .failure(.unreadable) }
        let index = min(CGImageSourceGetPrimaryImageIndex(source), frames - 1)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return .failure(.unreadable) }
        let given = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientation = (1...8).contains(given) ? given : 1
        let size = orientation >= 5 ? LuskoPixelSize(width: height, height: width) : LuskoPixelSize(width: width, height: height)
        guard width <= LuskoImageOps.maxSide, height <= LuskoImageOps.maxSide,
              width * height <= LuskoImageOps.maxPixels else { return .failure(.tooLarge(size)) }
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        return .success(LuskoEditFileHeader(size: size, orientation: orientation, typeIdentifier: type, frames: frames,
                                            dpi: dpi.flatMap { (1...10_000).contains($0) ? $0 : nil }))
    }

    /// Reads the file: its header first, and its pixels only when their number is one this tool takes. The picture comes
    /// back upright, already decoded, and with nothing left open on the file.
    static func read(_ url: URL) -> Result<(image: CGImage, header: LuskoEditFileHeader), ReadError> {
        if LuskoEditFilePlan.rawExtensions.contains(url.pathExtension.lowercased()) { return readRaw(url) }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return .failure(.unreadable) }
        switch header(of: source) {
        case .failure(let error): return .failure(error)
        case .success(let header):
            let index = min(CGImageSourceGetPrimaryImageIndex(source), header.frames - 1)
            guard let raw = CGImageSourceCreateImageAtIndex(source, index, options) else { return .failure(.unreadable) }
            let sideways = header.orientation >= 5
            guard raw.width == (sideways ? header.size.height : header.size.width),
                  raw.height == (sideways ? header.size.width : header.size.height),
                  let image = upright(raw, orientation: header.orientation) else { return .failure(.unreadable) }
            return .success((image, header))
        }
    }

    /// Whether a size read from a RAW file is one to work on. The numbers are whatever the file says, so they are held to
    /// the limits while still Doubles: turning a huge one into an Int would stop the app.
    static func rawSize(_ size: CGSize) -> Result<LuskoPixelSize, ReadError> {
        let width = Double(size.width), height = Double(size.height)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { return .failure(.unreadable) }
        let side = Double(LuskoImageOps.maxSide)
        guard width <= side, height <= side, width.rounded(.down) * height.rounded(.down) <= Double(LuskoImageOps.maxPixels) else {
            // Only said in a sentence, so anything past the clamp is as good as the clamp.
            let most = 1_000_000.0
            return .failure(.tooLarge(LuskoPixelSize(width: Int(min(width, most)), height: Int(min(height, most)))))
        }
        return .success(LuskoPixelSize(width: Int(width), height: Int(height)))
    }

    /// A camera's RAW file, developed by macOS with the camera's own settings. It is read and never written.
    private static func readRaw(_ url: URL) -> Result<(image: CGImage, header: LuskoEditFileHeader), ReadError> {
        guard let raw = CIRAWFilter(imageURL: url) else { return .failure(.unreadable) }
        if case .failure(let error) = rawSize(raw.nativeSize) { return .failure(error) }
        guard let output = raw.outputImage, !output.extent.isInfinite else { return .failure(.unreadable) }
        // What is developed can differ from what the file said, so it is held to the same limits.
        if case .failure(let error) = rawSize(output.extent.integral.size) { return .failure(error) }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let developed = managedContext.createCGImage(output, from: output.extent.integral, format: .RGBA8, colorSpace: space),
              let image = overWhite(developed) else { return .failure(.unreadable) }
        let header = LuskoEditFileHeader(size: LuskoPixelSize(width: image.width, height: image.height), orientation: 1,
                                         typeIdentifier: "public.camera-raw-image", frames: 1, dpi: nil)
        return .success((image, header))
    }

    // MARK: Canvases

    /// Whether some of the picture is see-through. A file can carry a transparency channel and use none of it, as most
    /// screenshots do, so the pixels are asked, on a small version.
    static func isSeeThrough(_ image: CGImage) -> Bool {
        guard hasAlpha(image) else { return false }
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn && stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 250 }
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// The colour space edits run in: the picture's own when it is an ordinary RGB one, so a wide-colour photo stays one.
    static func space(for image: CGImage) -> CGColorSpace {
        if let own = image.colorSpace, own.model == .rgb, own.supportsOutput, own.name != nil || own.copyICCData() != nil,
           !CGColorSpaceUsesExtendedRange(own), !CGColorSpaceUsesITUR_2100TF(own) { return own }
        if let own = image.colorSpace, CGColorSpaceUsesITUR_2100TF(own), let p3 = CGColorSpace(name: CGColorSpace.displayP3) { return p3 }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    static func canvas(_ width: Int, _ height: Int, like image: CGImage, seeThrough: Bool? = nil) -> CGContext? {
        guard width > 0, height > 0, width <= LuskoImageOps.maxSide, height <= LuskoImageOps.maxSide,
              width * height <= LuskoImageOps.maxPixels else { return nil }
        let alpha: CGImageAlphaInfo = seeThrough ?? hasAlpha(image) ? .premultipliedLast : .noneSkipLast
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space(for: image), bitmapInfo: alpha.rawValue)
    }

    /// The picture as the camera meant it, redrawn into memory of our own.
    static func upright(_ image: CGImage, orientation: Int) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let sideways = orientation >= 5
        guard let context = canvas(sideways ? image.height : image.width, sideways ? image.width : image.height, like: image)
        else { return nil }
        // From the stored picture to the upright one, in Core Graphics' bottom-left coordinates.
        switch orientation {
        case 2: context.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0))
        case 3: context.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h))
        case 4: context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h))
        case 5: context.concatenate(CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w))
        case 6: context.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w))
        case 7: context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
        case 8: context.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0))
        default: break
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    // MARK: Rotate, flip, resize

    static func turned(_ image: CGImage, _ turn: LuskoEditFileTurn) -> CGImage? {
        // The same eight positions a camera records.
        switch turn {
        case .right: return upright(image, orientation: 6)
        case .left: return upright(image, orientation: 8)
        case .flipSideways: return upright(image, orientation: 2)
        case .flipUpDown: return upright(image, orientation: 4)
        }
    }

    static func resized(_ image: CGImage, to size: LuskoPixelSize) -> CGImage? {
        guard let context = canvas(size.width, size.height, like: image) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }

    // MARK: Light

    /// Works on the stored values as they are, so the middle of the contrast slider is the middle grey people see, and
    /// nothing is converted on the way in or out.
    static let plainContext = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    /// Core Image's own analysis expects its own working space.
    private static let managedContext = CIContext(options: [.cacheIntermediates: false])

    /// macOS's own correction for one picture: levels, shadows and colour, worked out from what is in it. Nil when it finds
    /// nothing to change.
    static func improved(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filters = input.autoAdjustmentFilters(options: [.redEye: false, .enhance: true])
        guard !filters.isEmpty else { return nil }
        var output = input
        for filter in filters {
            filter.setValue(output, forKey: kCIInputImageKey)
            output = filter.outputImage ?? output
        }
        return rendered(output, like: image, managedContext)
    }

    static func rendered(_ output: CIImage, like image: CGImage, size: LuskoPixelSize? = nil, _ context: CIContext) -> CGImage? {
        let size = size ?? LuskoPixelSize(width: image.width, height: image.height)
        let extent = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        guard let result = context.createCGImage(output.cropped(to: extent), from: extent, format: .RGBA8,
                                                 colorSpace: space(for: image)) else { return nil }
        // Core Image hands back a transparency channel whatever went in. A photo stays a photo.
        guard !hasAlpha(image), let canvas = canvas(size.width, size.height, like: image) else { return result }
        canvas.interpolationQuality = .none
        canvas.draw(result, in: extent)
        return canvas.makeImage() ?? result
    }

    /// A smaller stand-in for showing a slider's effect while it moves.
    static func preview(of image: CGImage, longestSide: Int = previewSide) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > longestSide else { return image }
        let factor = Double(longestSide) / Double(longest)
        let size = LuskoPixelSize(width: max(1, Int((Double(image.width) * factor).rounded())),
                                  height: max(1, Int((Double(image.height) * factor).rounded())))
        return resized(image, to: size) ?? image
    }

    // MARK: The copy's bytes

    static let qualityRange: ClosedRange<Double> = 0.2...1
    static let startingQuality = 0.85

    /// The picture as a file. The copy carries its colour profile and print density and nothing else from the original: no
    /// place, no date, no camera.
    static func data(_ image: CGImage, as format: LuskoEditFileFormat, quality: Double, dpi: Double?) -> Data? {
        var source = image
        if !format.keepsSeeThrough, hasAlpha(image) {
            guard let flat = overWhite(image) else { return nil }
            source = flat
        }
        if format == .pdf { return pdf(source, quality: quality, dpi: dpi) }
        var properties: [CFString: Any] = [:]
        if let dpi {
            properties[kCGImagePropertyDPIWidth] = dpi
            properties[kCGImagePropertyDPIHeight] = dpi
        }
        if format.hasQuality { properties[kCGImageDestinationLossyCompressionQuality] = clamped(quality) }
        // LZW, which loses nothing and every TIFF reader knows.
        if format == .tiff { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        return encoded(source, format.typeIdentifier, properties)
    }

    static func clamped(_ quality: Double) -> Double {
        min(max(quality.isFinite ? quality : startingQuality, qualityRange.lowerBound), qualityRange.upperBound)
    }

    private static func encoded(_ image: CGImage, _ type: String, _ properties: [CFString: Any]) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// One page that is the picture and nothing else: no text, layers or anything under it, so what was covered or blurred
    /// is gone. The picture goes in as a JPEG, which Quartz keeps as it is.
    private static func pdf(_ image: CGImage, quality: Double, dpi: Double?) -> Data? {
        guard let jpeg = encoded(image, "public.jpeg", [kCGImageDestinationLossyCompressionQuality: clamped(quality)]),
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let page = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // PDF pages stop at 200 inches.
        let points = min(72 / (dpi ?? 72), 14_400 / Double(max(image.width, image.height)))
        var box = CGRect(x: 0, y: 0, width: Double(image.width) * points, height: Double(image.height) * points)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.draw(page, in: box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    static func overWhite(_ image: CGImage) -> CGImage? {
        guard let context = canvas(image.width, image.height, like: image, seeThrough: false) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .none
        context.draw(image, in: rect)
        return context.makeImage()
    }
}

/// The four buttons under Rotate and flip.
enum LuskoEditFileTurn: CaseIterable, Equatable, Sendable {
    case left, right, flipSideways, flipUpDown
}
