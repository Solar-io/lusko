// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5: output extras (docs/lusko/WPG-SHOTTR.md section 9 M18, M21 and
// section 22): the output format and JPEG encoder, resize maths, print layout,
// pinned-picture scroll resize, OCR line joining, Open File planning, the undo
// walk behind Reset crop, and the config keys.
//
// Every expectation is a hard-coded value worked out by hand, never read back
// from the constant it pins. The encoder tests encode real pixels and read the
// real bytes back.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation
import ImageIO

enum LuskoCapturePlusOutputTests {
    static func run(_ suite: TestSuite) {
        suite.run("OutputTests.testQualityClampedAndNonFiniteFallsBack") { testQuality(suite) }
        suite.run("OutputTests.testFormatFromExtensionIsExactAndCaseInsensitive") { testExtensions(suite) }
        suite.run("OutputTests.testFileNameExtensionDecidesEncoding") { testFormatForFileName(suite) }
        suite.run("OutputTests.testRetargetSwapsOnlyAnImageExtension") { testRetarget(suite) }
        suite.run("OutputTests.testFlattenNeededOnlyWhenAlphaIsStored") { testFlattenRule(suite) }
        suite.run("OutputTests.testPNGSignatureCheck") { testPNGSignature(suite) }
        suite.run("EncoderTests.testPropertiesHoldOnlyDensityAndQuality") { testProperties(suite) }
        suite.run("EncoderTests.testJPEGIsJPEGWithDensity") { testJPEGBasics(suite) }
        suite.run("EncoderTests.testQualityChangesTheFileSize") { testQualityEffect(suite) }
        suite.run("EncoderTests.testJPEGFlattensTransparencyOverWhite") { testFlatten(suite) }
        suite.run("EncoderTests.testJPEGCarriesNoPathUserNameOrExtraMetadata") { testNoExtraMetadata(suite) }
        suite.run("EncoderTests.testTranscodeAcceptsOnlyPNGBytes") { testTranscode(suite) }
        suite.run("EncoderTests.testResampledSizeAndRefusals") { testResampled(suite) }
        suite.run("SendNamingTests.testOutputExtensionIsOneOfTwoLiterals") { testOutputExtension(suite) }
        suite.run("FolderSinkTests.testJPEGNameKeepsItsExtensionAndHostileOnesBecomePNG") { testSinkExtensions(suite) }
        suite.run("ImageOpsTests.testResizeKeepsAspectWhenLocked") { testResizeLocked(suite) }
        suite.run("ImageOpsTests.testResizeUnlockedKeepsTheOtherSide") { testResizeUnlocked(suite) }
        suite.run("ImageOpsTests.testResizePercentAndLimits") { testResizeLimits(suite) }
        suite.run("ImageOpsTests.testResultScaleAndDPI") { testResultScale(suite) }
        suite.run("PrintTests.testOrientationFollowsTheShape") { testOrientation(suite) }
        suite.run("PrintTests.testFitNeverEnlargesAndCentres") { testFit(suite) }
        suite.run("PinResizeTests.testScrollGrowsShrinksAndKeepsAspect") { testPinScroll(suite) }
        suite.run("PinResizeTests.testSizeStaysWithinTheLimits") { testPinLimits(suite) }
        suite.run("PinResizeTests.testFrameKeepsItsCentre") { testPinFrame(suite) }
        suite.run("OCRTextTests.testJoinLinesKeepsParagraphs") { testJoinParagraphs(suite) }
        suite.run("OCRTextTests.testHyphenatedWordsAreMendedOnlyBeforeLowercase") { testJoinHyphen(suite) }
        suite.run("OCRTextTests.testCJKJoinsWithoutASpaceAndHangulKeepsOne") { testJoinCJK(suite) }
        suite.run("OCRTextTests.testWhitespaceAndLineEndingsAreNormalised") { testJoinWhitespace(suite) }
        suite.run("OpenFileTests.testPlanAcceptsImagesInOrderAndCapsTheCount") { testOpenCap(suite) }
        suite.run("OpenFileTests.testPlanRefusesFoldersRelativePathsAndNonImages") { testOpenRefusals(suite) }
        suite.run("OpenFileTests.testPlanOpensTheSameFileOnce") { testOpenDedup(suite) }
        suite.run("UndoWalkTests.testReachesTheTargetAndStops") { testWalkReaches(suite) }
        suite.run("UndoWalkTests.testUnreachableTargetRestoresEverything") { testWalkRestores(suite) }
        suite.run("UndoWalkTests.testGivesUpAtTheLimit") { testWalkLimit(suite) }
        suite.run("OutputConfigTests.testDefaultsRoundTripAndWrongValues") { testConfig(suite) }
        suite.run("OutputConfigTests.testCaptureReplyNamesTheFormatOfTheSavedFile") { testReplyFormat(suite) }
    }

    // MARK: Fixtures

    private static func srgb() -> CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB)! }

    /// A solid image; `alpha` gives it an alpha channel holding `fillAlpha`.
    private static func solid(_ width: Int, _ height: Int, alpha: Bool, red: UInt8 = 200, green: UInt8 = 40,
                              blue: UInt8 = 40, fillAlpha: UInt8 = 255) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            let a = Int(fillAlpha)
            // Premultiplied when an alpha channel exists.
            bytes[index * 4] = UInt8(Int(red) * a / 255)
            bytes[index * 4 + 1] = UInt8(Int(green) * a / 255)
            bytes[index * 4 + 2] = UInt8(Int(blue) * a / 255)
            bytes[index * 4 + 3] = fillAlpha
        }
        return make(bytes, width, height, info: alpha ? .premultipliedLast : .noneSkipLast)
    }

    /// Deterministic noise (a linear congruential sequence), so quality matters.
    private static func noisy(_ width: Int, _ height: Int) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt32 = 12345
        for index in 0..<(width * height) {
            for channel in 0..<3 {
                state = state &* 1_664_525 &+ 1_013_904_223
                bytes[index * 4 + channel] = UInt8(truncatingIfNeeded: state >> 24)
            }
        }
        return make(bytes, width, height, info: .noneSkipLast)
    }

    private static func make(_ bytes: [UInt8], _ width: Int, _ height: Int, info: CGImageAlphaInfo) -> CGImage {
        var copy = bytes
        let context = copy.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: srgb(), bitmapInfo: info.rawValue)!
        }
        return context.makeImage()!
    }

    /// The decoded image's average colour (the picture drawn into one pixel).
    private static func average(_ data: Data) -> (r: Int, g: Int, b: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: srgb(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return drawn ? (Int(pixel[0]), Int(pixel[1]), Int(pixel[2])) : nil
    }

    private static func properties(_ data: Data) -> [String: Any]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        return raw
    }

    private static func scratch(_ suite: TestSuite, _ name: String) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lusko-g5-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.resolvingSymlinksInPath()
        } catch {
            suite.expect(false, "\(name): a scratch directory could be created: \(error)")
            return nil
        }
    }

    // MARK: Output format

    private static func testQuality(_ suite: TestSuite) {
        let name = "OutputTests.testQualityClampedAndNonFiniteFallsBack"
        suite.expect(LuskoOutputFormat.clampedQuality(0.5) == 0.5, "\(name): in range is kept")
        suite.expect(LuskoOutputFormat.clampedQuality(0.1) == 0.1, "\(name): the lower bound itself is kept")
        suite.expect(LuskoOutputFormat.clampedQuality(1.0) == 1.0, "\(name): the upper bound itself is kept")
        suite.expect(LuskoOutputFormat.clampedQuality(0.0) == 0.1, "\(name): zero rises to 0.1")
        suite.expect(LuskoOutputFormat.clampedQuality(-3) == 0.1, "\(name): negative rises to 0.1")
        suite.expect(LuskoOutputFormat.clampedQuality(7) == 1.0, "\(name): above 1 falls to 1.0")
        suite.expect(LuskoOutputFormat.clampedQuality(.nan) == 0.85, "\(name): NaN is the default 0.85")
        suite.expect(LuskoOutputFormat.clampedQuality(.infinity) == 0.85, "\(name): infinity is the default 0.85")
    }

    private static func testExtensions(_ suite: TestSuite) {
        let name = "OutputTests.testFormatFromExtensionIsExactAndCaseInsensitive"
        suite.expect(LuskoOutputFormat(fileExtension: "png") == .png, "\(name): png")
        suite.expect(LuskoOutputFormat(fileExtension: "PNG") == .png, "\(name): PNG")
        suite.expect(LuskoOutputFormat(fileExtension: "jpg") == .jpeg, "\(name): jpg")
        suite.expect(LuskoOutputFormat(fileExtension: "JPEG") == .jpeg, "\(name): JPEG")
        suite.expect(LuskoOutputFormat(fileExtension: "gif") == nil, "\(name): gif is not written")
        suite.expect(LuskoOutputFormat(fileExtension: "pngx") == nil, "\(name): a longer word is not png")
        suite.expect(LuskoOutputFormat(fileExtension: "") == nil, "\(name): empty is nothing")
        suite.expect(LuskoOutputFormat.png.fileExtension == "png" && LuskoOutputFormat.jpeg.fileExtension == "jpg",
                     "\(name): the written extensions are png and jpg")
        suite.expect(LuskoOutputFormat.jpeg.typeIdentifier == "public.jpeg", "\(name): jpeg type id")
    }

    private static func testFormatForFileName(_ suite: TestSuite) {
        let name = "OutputTests.testFileNameExtensionDecidesEncoding"
        suite.expect(LuskoOutputFormat.format(forFileName: "x.jpg", configured: .png) == .jpeg,
                     "\(name): a typed .jpg is a JPEG even when PNG is configured")
        suite.expect(LuskoOutputFormat.format(forFileName: "x.PNG", configured: .jpeg) == .png,
                     "\(name): a typed .png is a PNG even when JPEG is configured")
        suite.expect(LuskoOutputFormat.format(forFileName: "x", configured: .jpeg) == .jpeg,
                     "\(name): no extension takes the setting")
        suite.expect(LuskoOutputFormat.format(forFileName: "x.gif", configured: .jpeg) == .jpeg,
                     "\(name): an extension we do not write takes the setting")
    }

    private static func testRetarget(_ suite: TestSuite) {
        let name = "OutputTests.testRetargetSwapsOnlyAnImageExtension"
        suite.expect(LuskoOutputFormat.retarget(fileName: "Screenshot 2026-10-11 at 10.00.00.png", to: .jpeg)
                        == "Screenshot 2026-10-11 at 10.00.00.jpg", "\(name): png to jpg")
        suite.expect(LuskoOutputFormat.retarget(fileName: "a.JPEG", to: .png) == "a.png", "\(name): JPEG to png")
        suite.expect(LuskoOutputFormat.retarget(fileName: "a.jpg", to: .jpeg) == "a.jpg", "\(name): same stays")
        suite.expect(LuskoOutputFormat.retarget(fileName: "shot.final", to: .jpeg) == "shot.final.jpg",
                     "\(name): an unknown extension is part of the stem")
        suite.expect(LuskoOutputFormat.retarget(fileName: "noext", to: .png) == "noext.png", "\(name): none gains one")
        suite.expect(LuskoOutputFormat.retarget(fileName: "a.png.exe", to: .jpeg) == "a.png.exe.jpg",
                     "\(name): a double extension is not unwrapped")
        let hostile = "x/../y 2.png"
        let result = LuskoOutputFormat.retarget(fileName: hostile, to: .jpeg)
        suite.expect(result == "x/../y 2.jpg", "\(name): the stem is never rewritten: \(result)")
        suite.expect(result.filter { $0 == "/" }.count == hostile.filter { $0 == "/" }.count,
                     "\(name): no separator is added or removed")
    }

    private static func testFlattenRule(_ suite: TestSuite) {
        let name = "OutputTests.testFlattenNeededOnlyWhenAlphaIsStored"
        suite.expect(!LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.none.rawValue), "\(name): none")
        suite.expect(!LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.noneSkipLast.rawValue), "\(name): skip last")
        suite.expect(!LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.noneSkipFirst.rawValue), "\(name): skip first")
        suite.expect(LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.premultipliedLast.rawValue), "\(name): premultiplied last")
        suite.expect(LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.premultipliedFirst.rawValue), "\(name): premultiplied first")
        suite.expect(LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.last.rawValue), "\(name): last")
        suite.expect(LuskoJPEGFlatten.needsFlatten(alphaInfoRawValue: CGImageAlphaInfo.first.rawValue), "\(name): first")
    }

    private static func testPNGSignature(_ suite: TestSuite) {
        let name = "OutputTests.testPNGSignatureCheck"
        suite.expect(LuskoOutputFormat.isPNG(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])), "\(name): a PNG header")
        suite.expect(!LuskoOutputFormat.isPNG(Data([0xFF, 0xD8, 0xFF, 0xE0])), "\(name): a JPEG header is not")
        suite.expect(!LuskoOutputFormat.isPNG(Data([0x89, 0x50, 0x4E, 0x47])), "\(name): a truncated header is not")
        suite.expect(!LuskoOutputFormat.isPNG(Data()), "\(name): empty is not")
    }

    // MARK: Encoder

    private static func testProperties(_ suite: TestSuite) {
        let name = "EncoderTests.testPropertiesHoldOnlyDensityAndQuality"
        let png = LuskoImageEncoder.properties(format: .png, scale: 2, quality: 0.5)
        suite.expect(Set(png.keys.map { $0 as String }) == ["DPIWidth", "DPIHeight"],
                     "\(name): a PNG gets density only: got \(png.keys)")
        let jpeg = LuskoImageEncoder.properties(format: .jpeg, scale: 1, quality: 0.5)
        suite.expect(jpeg.keys.count == 3, "\(name): a JPEG gets density and quality only: got \(jpeg.keys)")
        suite.expect((jpeg[kCGImagePropertyDPIWidth] as? Double) == 72, "\(name): scale 1 is 72 dpi")
        suite.expect((jpeg[kCGImageDestinationLossyCompressionQuality] as? Double) == 0.5, "\(name): quality 0.5 passed through")
        let clamped = LuskoImageEncoder.properties(format: .jpeg, scale: 1, quality: 9)
        suite.expect((clamped[kCGImageDestinationLossyCompressionQuality] as? Double) == 1.0, "\(name): quality is clamped")
    }

    private static func testJPEGBasics(_ suite: TestSuite) {
        let name = "EncoderTests.testJPEGIsJPEGWithDensity"
        let image = solid(40, 20, alpha: false)
        guard let data = LuskoImageEncoder.data(from: image, scale: 2, format: .jpeg, quality: 0.8) else {
            suite.expect(false, "\(name): a JPEG was produced")
            return
        }
        suite.expect(data.starts(with: [0xFF, 0xD8, 0xFF]), "\(name): starts with the JPEG marker")
        suite.expect(!LuskoOutputFormat.isPNG(data), "\(name): it is not a PNG")
        let info = properties(data)
        suite.expect((info?["PixelWidth"] as? Int) == 40 && (info?["PixelHeight"] as? Int) == 20,
                     "\(name): 40 x 20 pixels: got \(String(describing: info?["PixelWidth"]))")
        suite.expect((info?["DPIWidth"] as? Double) == 144, "\(name): scale 2 is 144 dpi: got \(String(describing: info?["DPIWidth"]))")
        guard let png = LuskoImageEncoder.data(from: image, scale: 1, format: .png) else {
            suite.expect(false, "\(name): a PNG was produced")
            return
        }
        suite.expect(LuskoOutputFormat.isPNG(png), "\(name): the PNG path writes a PNG")
        suite.expect((properties(png)?["DPIWidth"] as? Double) == 72, "\(name): PNG scale 1 is 72 dpi")
    }

    private static func testQualityEffect(_ suite: TestSuite) {
        let name = "EncoderTests.testQualityChangesTheFileSize"
        let image = noisy(96, 96)
        let low = LuskoImageEncoder.data(from: image, scale: 1, format: .jpeg, quality: 0.1)
        let high = LuskoImageEncoder.data(from: image, scale: 1, format: .jpeg, quality: 1.0)
        suite.expect(low != nil && high != nil, "\(name): both encoded")
        guard let low, let high else { return }
        suite.expect(low.count * 2 < high.count,
                     "\(name): quality 0.1 is less than half the size of 1.0 on noise: got \(low.count) vs \(high.count)")
    }

    private static func testFlatten(_ suite: TestSuite) {
        let name = "EncoderTests.testJPEGFlattensTransparencyOverWhite"
        let clear = solid(24, 24, alpha: true, red: 0, green: 0, blue: 0, fillAlpha: 0)
        guard let data = LuskoImageEncoder.data(from: clear, scale: 1, format: .jpeg, quality: 0.9),
              let color = average(data) else {
            suite.expect(false, "\(name): encoded and decoded")
            return
        }
        suite.expect(color.r > 240 && color.g > 240 && color.b > 240,
                     "\(name): a fully transparent picture is white, not black: got \(color)")
        let half = solid(24, 24, alpha: true, red: 0, green: 0, blue: 0, fillAlpha: 128)
        guard let halfData = LuskoImageEncoder.data(from: half, scale: 1, format: .jpeg, quality: 0.9),
              let mixed = average(halfData) else {
            suite.expect(false, "\(name): half-transparent encoded")
            return
        }
        // Black at 50% over white is mid-grey, about 127.
        suite.expect(mixed.r > 110 && mixed.r < 145, "\(name): half-transparent black over white is mid grey: got \(mixed)")
        let opaque = solid(24, 24, alpha: false, red: 10, green: 200, blue: 30)
        guard let opaqueData = LuskoImageEncoder.data(from: opaque, scale: 1, format: .jpeg, quality: 1.0),
              let green = average(opaqueData) else {
            suite.expect(false, "\(name): opaque encoded")
            return
        }
        suite.expect(green.g > 185 && green.r < 40, "\(name): an opaque picture keeps its colour: got \(green)")
    }

    private static func testNoExtraMetadata(_ suite: TestSuite) {
        let name = "EncoderTests.testJPEGCarriesNoPathUserNameOrExtraMetadata"
        let image = solid(32, 32, alpha: false)
        for format in LuskoOutputFormat.allCases {
            guard let data = LuskoImageEncoder.data(from: image, scale: 2, format: format, quality: 0.9),
                  let info = properties(data) else {
                suite.expect(false, "\(name): \(format) encoded and read back")
                continue
            }
            let extra = Set(info.keys).subtracting(LuskoImageEncoder.allowedTopLevelKeys)
            suite.expect(extra.isEmpty, "\(name): \(format) top-level keys are all allowed: unexpected \(extra)")
            if let exif = info["{Exif}"] as? [String: Any] {
                let more = Set(exif.keys).subtracting(LuskoImageEncoder.allowedExifKeys)
                suite.expect(more.isEmpty, "\(name): \(format) Exif keys are all allowed: unexpected \(more)")
            }
            if let tiff = info["{TIFF}"] as? [String: Any] {
                let more = Set(tiff.keys).subtracting(LuskoImageEncoder.allowedTIFFKeys)
                suite.expect(more.isEmpty, "\(name): \(format) TIFF keys are all allowed: unexpected \(more)")
            }
            let text = String(decoding: data, as: UTF8.self)
            suite.expect(!text.contains(NSHomeDirectory()), "\(name): \(format) bytes hold no home directory")
            suite.expect(!text.contains(NSUserName()), "\(name): \(format) bytes hold no user name")
            suite.expect(!text.contains("/Users/"), "\(name): \(format) bytes hold no /Users/ path")
            suite.expect(!text.contains("Software") && !text.contains("Artist") && !text.contains("HostComputer"),
                         "\(name): \(format) bytes name no software, artist or host")
        }
    }

    private static func testTranscode(_ suite: TestSuite) {
        let name = "EncoderTests.testTranscodeAcceptsOnlyPNGBytes"
        let image = solid(16, 16, alpha: false)
        guard let png = LuskoImageEncoder.data(from: image, scale: 2, format: .png) else {
            suite.expect(false, "\(name): a PNG was made")
            return
        }
        guard let jpeg = LuskoImageEncoder.transcode(png: png, to: .jpeg, scale: 2, quality: 0.8) else {
            suite.expect(false, "\(name): PNG bytes transcode")
            return
        }
        suite.expect(jpeg.starts(with: [0xFF, 0xD8, 0xFF]), "\(name): the result is a JPEG")
        suite.expect((properties(jpeg)?["DPIWidth"] as? Double) == 144, "\(name): the density survives the conversion")
        suite.expect(LuskoImageEncoder.transcode(png: png, to: .png, scale: 2) == png, "\(name): PNG to PNG hands the bytes back untouched")
        suite.expect(LuskoImageEncoder.transcode(png: jpeg, to: .jpeg, scale: 2) == nil, "\(name): JPEG bytes are refused")
        suite.expect(LuskoImageEncoder.transcode(png: Data("not an image".utf8), to: .jpeg, scale: 1) == nil, "\(name): text is refused")
        var broken = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        broken.append(contentsOf: [1, 2, 3, 4])
        suite.expect(LuskoImageEncoder.transcode(png: broken, to: .jpeg, scale: 1) == nil, "\(name): a PNG header with garbage is refused")
    }

    private static func testResampled(_ suite: TestSuite) {
        let name = "EncoderTests.testResampledSizeAndRefusals"
        let image = solid(8, 4, alpha: true)
        let half = LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 4, height: 2))
        suite.expect(half?.width == 4 && half?.height == 2, "\(name): 8 x 4 to 4 x 2")
        let bigger = LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 20, height: 10))
        suite.expect(bigger?.width == 20 && bigger?.height == 10, "\(name): and up to 20 x 10")
        suite.expect(LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 0, height: 5)) == nil, "\(name): zero width refused")
        suite.expect(LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 5, height: -1)) == nil, "\(name): negative height refused")
        suite.expect(LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 16_385, height: 1)) == nil, "\(name): past the side limit refused")
        suite.expect(LuskoImageEncoder.resampled(image, to: LuskoPixelSize(width: 16_384, height: 16_384)) == nil,
                     "\(name): past the pixel limit refused")
    }

    // MARK: Names and the sink

    private static func testOutputExtension(_ suite: TestSuite) {
        let name = "SendNamingTests.testOutputExtensionIsOneOfTwoLiterals"
        suite.expect(LuskoSendNaming.outputExtension(of: "a.jpg") == "jpg", "\(name): jpg")
        suite.expect(LuskoSendNaming.outputExtension(of: "a.JPEG") == "jpg", "\(name): JPEG becomes the literal jpg")
        suite.expect(LuskoSendNaming.outputExtension(of: "a.png") == "png", "\(name): png")
        suite.expect(LuskoSendNaming.outputExtension(of: "a.sh") == "png", "\(name): a script extension becomes png")
        suite.expect(LuskoSendNaming.outputExtension(of: "a.jpg/../../x") == "png", "\(name): path trickery becomes png")
        suite.expect(LuskoSendNaming.outputExtension(of: "noext") == "png", "\(name): none becomes png")
        // The default name and a pattern both keep the chosen extension.
        let date = Date(timeIntervalSince1970: 0)
        let fromPattern = LuskoSendNaming.fileName(pattern: "shot %Y", defaultName: "ignored.jpg", date: date,
                                                   number: 0, fileExtension: "jpg")
        suite.expect(fromPattern.hasSuffix(".jpg") && !fromPattern.hasSuffix(".png.jpg"), "\(name): a pattern name ends .jpg: got \(fromPattern)")
        let fromDefault = LuskoSendNaming.fileName(pattern: "", defaultName: "Screenshot 1.jpg", date: date,
                                                   number: 0, fileExtension: "jpg")
        suite.expect(fromDefault == "Screenshot 1.jpg", "\(name): the default name keeps .jpg: got \(fromDefault)")
    }

    private static func testSinkExtensions(_ suite: TestSuite) {
        let name = "FolderSinkTests.testJPEGNameKeepsItsExtensionAndHostileOnesBecomePNG"
        guard let folder = scratch(suite, name) else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        let sink = LuskoFolderSink(folder: folder)
        let jpeg = sink.send(data: Data("J".utf8), preferredName: "shot.jpg")
        suite.expect(jpeg == .saved(url: folder.appendingPathComponent("shot.jpg")), "\(name): a .jpg name is written as .jpg: got \(jpeg)")
        let again = sink.send(data: Data("K".utf8), preferredName: "shot.jpg")
        suite.expect(again == .saved(url: folder.appendingPathComponent("shot 2.jpg")), "\(name): the second one is 'shot 2.jpg': got \(again)")
        let script = sink.send(data: Data("S".utf8), preferredName: "run.command")
        suite.expect(script == .saved(url: folder.appendingPathComponent("run.command.png")),
                     "\(name): a hostile extension gets .png appended and is not kept: got \(script)")
        let escape = sink.send(data: Data("E".utf8), preferredName: "../../outside.jpg")
        if case .saved(let url) = escape {
            suite.expect(url.deletingLastPathComponent().path == folder.path && url.pathExtension == "jpg",
                         "\(name): a path in the name stays inside the folder: got \(url.path)")
        } else {
            suite.expect(false, "\(name): the escape attempt was written inside the folder: got \(escape)")
        }
        suite.expect(!FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent("outside.jpg").path),
                     "\(name): nothing was written outside the folder")
    }

    // MARK: Resize

    private static func size(_ w: Int, _ h: Int) -> LuskoPixelSize { LuskoPixelSize(width: w, height: h) }

    private static func testResizeLocked(_ suite: TestSuite) {
        let name = "ImageOpsTests.testResizeKeepsAspectWhenLocked"
        let original = size(1000, 500)
        suite.expect(LuskoImageOps.resized(original, edit: .width(400), lockAspect: true) == size(400, 200),
                     "\(name): width 400 of 1000 x 500 gives 400 x 200")
        suite.expect(LuskoImageOps.resized(original, edit: .height(100), lockAspect: true) == size(200, 100),
                     "\(name): height 100 gives 200 x 100")
        suite.expect(LuskoImageOps.resized(size(300, 200), edit: .width(100), lockAspect: true) == size(100, 67),
                     "\(name): 300 x 200 at width 100 rounds the height to 67")
        suite.expect(LuskoImageOps.resized(size(300, 200), edit: .height(100), lockAspect: true) == size(150, 100),
                     "\(name): 300 x 200 at height 100 gives width 150")
        suite.expect(LuskoImageOps.resized(original, edit: .width(2000), lockAspect: true) == size(2000, 1000),
                     "\(name): enlarging keeps the shape")
        suite.expect(LuskoImageOps.resized(original, edit: .width(1), lockAspect: true) == size(1, 1),
                     "\(name): a tiny width gives at least one pixel of height")
    }

    private static func testResizeUnlocked(_ suite: TestSuite) {
        let name = "ImageOpsTests.testResizeUnlockedKeepsTheOtherSide"
        let original = size(1000, 500)
        suite.expect(LuskoImageOps.resized(original, edit: .width(400), lockAspect: false, other: 300) == size(400, 300),
                     "\(name): width changes, the height box value is kept")
        suite.expect(LuskoImageOps.resized(original, edit: .width(400), lockAspect: false) == size(400, 500),
                     "\(name): with no other value the original height stays")
        suite.expect(LuskoImageOps.resized(original, edit: .height(80), lockAspect: false, other: 900) == size(900, 80),
                     "\(name): height changes, the width box value is kept")
        suite.expect(LuskoImageOps.resized(original, edit: .width(0), lockAspect: false, other: 0) == size(1, 1),
                     "\(name): zero becomes one on both sides")
        suite.expect(LuskoImageOps.resized(original, edit: .width(-5), lockAspect: false, other: -9) == size(1, 1),
                     "\(name): negative becomes one on both sides")
    }

    private static func testResizeLimits(_ suite: TestSuite) {
        let name = "ImageOpsTests.testResizePercentAndLimits"
        let original = size(1000, 500)
        suite.expect(LuskoImageOps.resized(original, edit: .percent(50), lockAspect: false) == size(500, 250),
                     "\(name): 50% halves both sides, even with the lock off")
        suite.expect(LuskoImageOps.resized(original, edit: .percent(100), lockAspect: true) == original,
                     "\(name): 100% is no change")
        suite.expect(LuskoImageOps.resized(original, edit: .percent(0), lockAspect: true) == size(1, 1),
                     "\(name): 0% is one pixel")
        suite.expect(LuskoImageOps.resized(original, edit: .percent(.nan), lockAspect: true) == original,
                     "\(name): NaN percent is no change")
        // A percentage keeps the shape even with the lock off: 20000% of 1000 x 500 is
        // 200000 x 100000, brought under the side limit by one factor.
        let huge = LuskoImageOps.resized(original, edit: .percent(20_000), lockAspect: false)
        suite.expect(huge == size(16_384, 8_192), "\(name): a huge percentage keeps 2:1 under the limit: got \(huge)")
        // Side limit 16384: 10000 x 100 at width 20000 would be 20000 x 200.
        let wide = LuskoImageOps.resized(size(10_000, 100), edit: .width(20_000), lockAspect: true)
        suite.expect(wide == size(16_384, 163), "\(name): the side limit scales both sides: got \(wide)")
        // Unlocked: the edited side is capped; the other is left.
        let capped = LuskoImageOps.resized(size(100, 100), edit: .width(40_000), lockAspect: false, other: 50)
        suite.expect(capped == size(16_384, 50), "\(name): unlocked, only the oversize side is capped: got \(capped)")
        // Pixel limit 134,217,728: 16384 x 16384 = 268M is over.
        let area = LuskoImageOps.resized(size(100, 100), edit: .width(16_384), lockAspect: true)
        suite.expect(area.width * area.height <= 134_217_728 && area.width == 11_585 && area.height == 11_585,
                     "\(name): the pixel limit scales a square to 11585 x 11585: got \(area)")
        let unlockedArea = LuskoImageOps.resized(size(100, 100), edit: .width(16_384), lockAspect: false, other: 16_384)
        suite.expect(unlockedArea.width * unlockedArea.height <= 134_217_728,
                     "\(name): unlocked, the pixel limit still holds: got \(unlockedArea)")
    }

    private static func testResultScale(_ suite: TestSuite) {
        let name = "ImageOpsTests.testResultScaleAndDPI"
        suite.expect(LuskoImageOps.resultScale(oldScale: 2, oldWidth: 1000, newWidth: 500, keepOnScreenSize: true) == 1,
                     "\(name): keeping the on-screen size halves the density with the width")
        suite.expect(LuskoImageOps.resultScale(oldScale: 2, oldWidth: 1000, newWidth: 500, keepOnScreenSize: false) == 2,
                     "\(name): otherwise the density is unchanged")
        suite.expect(LuskoImageOps.resultScale(oldScale: 1, oldWidth: 100, newWidth: 300, keepOnScreenSize: true) == 3,
                     "\(name): enlarging triples the density")
        suite.expect(LuskoImageOps.resultScale(oldScale: 2, oldWidth: 0, newWidth: 5, keepOnScreenSize: true) == 2,
                     "\(name): a zero old width falls back to the old scale")
        suite.expect(LuskoImageOps.resultScale(oldScale: 1, oldWidth: 100_000, newWidth: 1, keepOnScreenSize: true) == CGFloat(1) / 72,
                     "\(name): the density never drops below 1/72")
        suite.expect(LuskoImageOps.dpi(forScale: 2) == 144 && LuskoImageOps.dpi(forScale: 1) == 72, "\(name): dpi is 72 x scale")
    }

    // MARK: Print

    private static func testOrientation(_ suite: TestSuite) {
        let name = "PrintTests.testOrientationFollowsTheShape"
        suite.expect(LuskoPrintPlan.orientation(pixelWidth: 300, pixelHeight: 200) == .landscape, "\(name): wide is landscape")
        suite.expect(LuskoPrintPlan.orientation(pixelWidth: 200, pixelHeight: 300) == .portrait, "\(name): tall is portrait")
        suite.expect(LuskoPrintPlan.orientation(pixelWidth: 200, pixelHeight: 200) == .portrait, "\(name): square is portrait")
        let letter = CGSize(width: 612, height: 792)
        suite.expect(LuskoPrintPlan.paper(letter, for: .landscape) == CGSize(width: 792, height: 612), "\(name): landscape paper is wide")
        suite.expect(LuskoPrintPlan.paper(CGSize(width: 792, height: 612), for: .portrait) == letter, "\(name): portrait paper is tall")
    }

    private static func testFit(_ suite: TestSuite) {
        let name = "PrintTests.testFitNeverEnlargesAndCentres"
        let small = LuskoPrintPlan.fit(imagePoints: CGSize(width: 100, height: 50), in: CGSize(width: 400, height: 400))
        suite.expect(small == CGRect(x: 150, y: 175, width: 100, height: 50), "\(name): a small picture stays its size, centred: got \(small)")
        let big = LuskoPrintPlan.fit(imagePoints: CGSize(width: 800, height: 400), in: CGSize(width: 400, height: 400))
        suite.expect(big == CGRect(x: 0, y: 100, width: 400, height: 200), "\(name): a wide picture shrinks to the width: got \(big)")
        let tall = LuskoPrintPlan.fit(imagePoints: CGSize(width: 200, height: 1000), in: CGSize(width: 400, height: 500))
        suite.expect(tall == CGRect(x: 150, y: 0, width: 100, height: 500), "\(name): a tall picture shrinks to the height: got \(tall)")
        suite.expect(LuskoPrintPlan.fit(imagePoints: .zero, in: CGSize(width: 10, height: 10)) == .zero, "\(name): empty image gives empty rect")
        suite.expect(LuskoPrintPlan.fit(imagePoints: CGSize(width: 10, height: 10), in: CGSize(width: -1, height: 10)) == .zero,
                     "\(name): negative page gives empty rect")
    }

    // MARK: Pin scroll resize

    private static func testPinScroll(_ suite: TestSuite) {
        let name = "PinResizeTests.testScrollGrowsShrinksAndKeepsAspect"
        let current = CGSize(width: 400, height: 200)
        let min = CGSize(width: 90, height: 60)
        let max = CGSize(width: 2000, height: 2000)
        let grown = LuskoPinResize.newSize(current: current, delta: 10, minimum: min, maximum: max)
        suite.expect(grown == CGSize(width: 440, height: 220), "\(name): +10 units is +10%: got \(grown)")
        let shrunk = LuskoPinResize.newSize(current: current, delta: -10, minimum: min, maximum: max)
        suite.expect(shrunk == CGSize(width: 360, height: 180), "\(name): -10 units is -10%: got \(shrunk)")
        let capped = LuskoPinResize.newSize(current: current, delta: 500, minimum: min, maximum: max)
        suite.expect(capped == CGSize(width: 520, height: 260), "\(name): one event is capped at 30 units (+30%): got \(capped)")
        suite.expect(LuskoPinResize.newSize(current: current, delta: 0, minimum: min, maximum: max) == current, "\(name): zero changes nothing")
        suite.expect(LuskoPinResize.newSize(current: current, delta: .nan, minimum: min, maximum: max) == current, "\(name): NaN changes nothing")
        let odd = LuskoPinResize.newSize(current: CGSize(width: 300, height: 100), delta: 5, minimum: min, maximum: max)
        suite.expect(odd.width / odd.height == 3, "\(name): the 3:1 aspect is kept: got \(odd)")
    }

    private static func testPinLimits(_ suite: TestSuite) {
        let name = "PinResizeTests.testSizeStaysWithinTheLimits"
        let min = CGSize(width: 90, height: 60)
        let max = CGSize(width: 1000, height: 600)
        let current = CGSize(width: 900, height: 450)
        let atMax = LuskoPinResize.newSize(current: current, delta: 30, minimum: min, maximum: max)
        suite.expect(atMax == CGSize(width: 1000, height: 500), "\(name): width limit 1000 holds: got \(atMax)")
        let tall = LuskoPinResize.newSize(current: CGSize(width: 200, height: 500), delta: 30, minimum: min, maximum: max)
        suite.expect(tall == CGSize(width: 240, height: 600), "\(name): the height limit 600 holds a tall picture: got \(tall)")
        let atMin = LuskoPinResize.newSize(current: CGSize(width: 100, height: 80), delta: -30, minimum: min, maximum: max)
        suite.expect(atMin == CGSize(width: 90, height: 72), "\(name): the width minimum 90 holds: got \(atMin)")
        let flat = LuskoPinResize.newSize(current: CGSize(width: 300, height: 60), delta: -30, minimum: min, maximum: max)
        suite.expect(flat == CGSize(width: 300, height: 60), "\(name): the height minimum 60 holds a wide picture: got \(flat)")
        let impossible = LuskoPinResize.newSize(current: current, delta: 5, minimum: CGSize(width: 2000, height: 2000), maximum: max)
        suite.expect(impossible == current, "\(name): limits that cannot be met return the current size")
    }

    private static func testPinFrame(_ suite: TestSuite) {
        let name = "PinResizeTests.testFrameKeepsItsCentre"
        let frame = LuskoPinResize.frame(CGRect(x: 100, y: 100, width: 200, height: 100), resizedTo: CGSize(width: 400, height: 200))
        suite.expect(frame == CGRect(x: 0, y: 50, width: 400, height: 200), "\(name): centre (200,150) is kept: got \(frame)")
    }

    // MARK: OCR join

    private static func testJoinParagraphs(_ suite: TestSuite) {
        let name = "OCRTextTests.testJoinLinesKeepsParagraphs"
        let text = "The quick brown\nfox jumps over\n\n\nthe lazy dog.\nEnd."
        suite.expect(LuskoOCRText.joinLines(text) == "The quick brown fox jumps over\n\nthe lazy dog. End.",
                     "\(name): lines of a paragraph are joined and the blank lines become one: got \(LuskoOCRText.joinLines(text))")
        suite.expect(LuskoOCRText.joinLines("one\ntwo\nthree") == "one two three", "\(name): no blank line is one paragraph")
        suite.expect(LuskoOCRText.joinLines("a\n\nb\n\nc") == "a\n\nb\n\nc", "\(name): three paragraphs stay three")
        suite.expect(LuskoOCRText.joinLines("") == "", "\(name): empty is empty")
        suite.expect(LuskoOCRText.joinLines("\n\n\n") == "", "\(name): only blank lines is empty")
    }

    private static func testJoinHyphen(_ suite: TestSuite) {
        let name = "OCRTextTests.testHyphenatedWordsAreMendedOnlyBeforeLowercase"
        suite.expect(LuskoOCRText.joinLines("an exam-\nple of it") == "an example of it", "\(name): exam- + ple is example")
        suite.expect(LuskoOCRText.joinLines("well-\nKnown fact") == "well- Known fact", "\(name): a capital after the hyphen keeps it")
        suite.expect(LuskoOCRText.joinLines("5-\n7 apples") == "5- 7 apples", "\(name): a digit before the hyphen keeps it")
        suite.expect(LuskoOCRText.joinLines("item -\nnext") == "item - next", "\(name): a spaced dash is not a split word")
        suite.expect(LuskoOCRText.joinLines("end-\n\nstart") == "end-\n\nstart", "\(name): a paragraph break is not mended across")
        suite.expect(LuskoOCRText.joinLines("co-\n2 3") == "co- 2 3", "\(name): a digit after the hyphen keeps it")
        suite.expect(LuskoOCRText.joinLines("v2-\nbeta") == "v2- beta", "\(name): a digit before the hyphen keeps it even before a lowercase word")
    }

    private static func testJoinCJK(_ suite: TestSuite) {
        let name = "OCRTextTests.testCJKJoinsWithoutASpaceAndHangulKeepsOne"
        suite.expect(LuskoOCRText.joinLines("今日は\n天気です") == "今日は天気です", "\(name): Japanese joins tight")
        suite.expect(LuskoOCRText.joinLines("你好\n世界") == "你好世界", "\(name): Chinese joins tight")
        suite.expect(LuskoOCRText.joinLines("안녕\n하세요") == "안녕 하세요", "\(name): Hangul keeps its space")
        suite.expect(LuskoOCRText.joinLines("hello\n世界") == "hello 世界", "\(name): Latin to CJK keeps a space")
    }

    private static func testJoinWhitespace(_ suite: TestSuite) {
        let name = "OCRTextTests.testWhitespaceAndLineEndingsAreNormalised"
        suite.expect(LuskoOCRText.joinLines("  a  \r\n  b\r\n\r\nc  ") == "a b\n\nc", "\(name): CRLF, padding and a blank CRLF line")
        suite.expect(LuskoOCRText.joinLines("a\rb") == "a b", "\(name): a lone CR is a line break")
        suite.expect(LuskoOCRText.joinLines("a\n \t \nb") == "a\n\nb", "\(name): a whitespace-only line is a blank line")
        suite.expect(LuskoOCRText.joinLines("two  spaces\ninside") == "two  spaces inside", "\(name): inner spacing is left alone")
    }

    // MARK: Open file

    private static func facts(_ table: [String: LuskoFileFacts]) -> (String) -> LuskoFileFacts {
        { table[$0] ?? LuskoFileFacts(exists: false, isRegularFile: false, size: 0) }
    }

    private static func testOpenCap(_ suite: TestSuite) {
        let name = "OpenFileTests.testPlanAcceptsImagesInOrderAndCapsTheCount"
        var table: [String: LuskoFileFacts] = [:]
        var paths: [String] = []
        for index in 0..<11 {
            let path = "/pics/p\(index).png"
            paths.append(path)
            table[path] = LuskoFileFacts(exists: true, isRegularFile: true, size: 10)
        }
        let plan = LuskoOpenFile.plan(paths: paths, home: "/h", facts: facts(table))
        suite.expect(plan.accepted == Array(paths.prefix(8)), "\(name): the first eight, in order: got \(plan.accepted)")
        suite.expect(plan.skippedOverCap == 3 && plan.rejected == 0, "\(name): three skipped, none rejected: got \(plan)")
        let exact = LuskoOpenFile.plan(paths: Array(paths.prefix(8)), home: "/h", facts: facts(table))
        suite.expect(exact.accepted.count == 8 && exact.skippedOverCap == 0, "\(name): exactly eight are all opened: got \(exact)")
    }

    private static func testOpenRefusals(_ suite: TestSuite) {
        let name = "OpenFileTests.testPlanRefusesFoldersRelativePathsAndNonImages"
        let table: [String: LuskoFileFacts] = [
            "/pics/ok.jpg": LuskoFileFacts(exists: true, isRegularFile: true, size: 5),
            "/pics/folder.png": LuskoFileFacts(exists: true, isRegularFile: false, size: 0),
            "/pics/notes.txt": LuskoFileFacts(exists: true, isRegularFile: true, size: 5),
            "/pics/huge.png": LuskoFileFacts(exists: true, isRegularFile: true, size: 200 * 1024 * 1024 + 1),
            "/home/me/in-home.png": LuskoFileFacts(exists: true, isRegularFile: true, size: 5),
        ]
        let plan = LuskoOpenFile.plan(
            paths: ["/pics/ok.jpg", "/pics/folder.png", "/pics/notes.txt", "/pics/huge.png", "rel/x.png",
                    "/pics/missing.png", "/pics/nul\0.png", "~/in-home.png"],
            home: "/home/me", facts: facts(table))
        suite.expect(plan.accepted == ["/pics/ok.jpg", "/home/me/in-home.png"],
                     "\(name): only the real image files, with ~ expanded: got \(plan.accepted)")
        suite.expect(plan.rejected == 6, "\(name): six refused: got \(plan.rejected)")
    }

    private static func testOpenDedup(_ suite: TestSuite) {
        let name = "OpenFileTests.testPlanOpensTheSameFileOnce"
        let table = ["/pics/a.png": LuskoFileFacts(exists: true, isRegularFile: true, size: 5)]
        let plan = LuskoOpenFile.plan(paths: ["/pics/a.png", "/pics/./a.png", "/pics/x/../a.png"], home: "/h", facts: facts(table))
        suite.expect(plan.accepted == ["/pics/a.png"], "\(name): three spellings of one path open once: got \(plan.accepted)")
        suite.expect(plan.rejected == 0 && plan.skippedOverCap == 0, "\(name): nothing counted as refused: got \(plan)")
    }

    // MARK: Undo walk

    private final class Document {
        var position: Int
        var undoSteps: Int
        var redoSteps = 0
        init(position: Int, undoSteps: Int) {
            self.position = position
            self.undoSteps = undoSteps
        }
        func undo() { position -= 1; undoSteps -= 1; redoSteps += 1 }
        func redo() { position += 1; undoSteps += 1; redoSteps -= 1 }
    }

    private static func walk(_ document: Document, target: Int, limit: Int = 200) -> LuskoUndoWalk.Result {
        LuskoUndoWalk.walk(limit: limit,
                           isAtTarget: { document.position == target },
                           canUndo: { document.undoSteps > 0 }, canRedo: { document.redoSteps > 0 },
                           undo: { document.undo() }, redo: { document.redo() })
    }

    private static func testWalkReaches(_ suite: TestSuite) {
        let name = "UndoWalkTests.testReachesTheTargetAndStops"
        let document = Document(position: 5, undoSteps: 5)
        let result = walk(document, target: 2)
        suite.expect(result == LuskoUndoWalk.Result(reached: true, steps: 3), "\(name): three undos reach it: got \(result)")
        suite.expect(document.position == 2 && document.redoSteps == 3, "\(name): it stops at the target and the rest is redoable: \(document.position)")
        let already = walk(Document(position: 4, undoSteps: 4), target: 4)
        suite.expect(already == LuskoUndoWalk.Result(reached: true, steps: 0), "\(name): already there takes no step: got \(already)")
    }

    private static func testWalkRestores(_ suite: TestSuite) {
        let name = "UndoWalkTests.testUnreachableTargetRestoresEverything"
        let document = Document(position: 5, undoSteps: 3)   // can only reach position 2
        let result = walk(document, target: 0)
        suite.expect(result == LuskoUndoWalk.Result(reached: false, steps: 0), "\(name): not reached: got \(result)")
        suite.expect(document.position == 5 && document.undoSteps == 3 && document.redoSteps == 0,
                     "\(name): the document is exactly as it was: position \(document.position)")
    }

    private static func testWalkLimit(_ suite: TestSuite) {
        let name = "UndoWalkTests.testGivesUpAtTheLimit"
        let document = Document(position: 1000, undoSteps: 1000)
        let result = walk(document, target: 0, limit: 5)
        suite.expect(result.reached == false, "\(name): 1000 steps away with a limit of 5 is not reached")
        suite.expect(document.position == 1000, "\(name): and everything is put back: position \(document.position)")
        let near = walk(Document(position: 10, undoSteps: 10), target: 5, limit: 5)
        suite.expect(near == LuskoUndoWalk.Result(reached: true, steps: 5), "\(name): exactly the limit still reaches: got \(near)")
    }

    // MARK: Config and reply

    private static func testConfig(_ suite: TestSuite) {
        let name = "OutputConfigTests.testDefaultsRoundTripAndWrongValues"
        let defaults = LuskoCapturePlusConfig(json: nil)
        suite.expect(defaults.output == LuskoOutputSettings(format: .png, jpegQuality: 0.85, ocrJoinLines: false),
                     "\(name): PNG, 0.85, no join by default: got \(defaults.output)")
        let set = LuskoCapturePlusConfig(json: .object([
            "format": .string("jpeg"), "jpegQuality": .double(0.5), "ocrJoinLines": .bool(true),
        ]))
        suite.expect(set.output.format == .jpeg && set.output.jpegQuality == 0.5 && set.output.ocrJoinLines,
                     "\(name): the three keys decode: got \(set.output)")
        let again = LuskoCapturePlusConfig(json: set.json)
        suite.expect(again.output == set.output, "\(name): they survive a round trip")
        suite.expect(set.json.objectValue?["format"]?.stringValue == "jpeg"
                        && set.json.objectValue?["jpegQuality"]?.doubleValue == 0.5
                        && set.json.objectValue?["ocrJoinLines"]?.boolValue == true,
                     "\(name): they are written under the documented flat keys")
        suite.expect(defaults.json.objectValue?["format"]?.stringValue == "png", "\(name): the default format is written too")
        suite.expect(set.extras["format"] == nil, "\(name): known keys are not left in extras")

        let wrong = LuskoCapturePlusConfig(json: .object([
            "format": .string("bmp"), "jpegQuality": .string("high"), "ocrJoinLines": .string("yes"),
        ]))
        suite.expect(wrong.output == LuskoOutputSettings(), "\(name): wrong values degrade to the defaults: got \(wrong.output)")
        let scopes = wrong.problems(resolves: { _ in true }).map(\.scope).sorted()
        suite.expect(scopes == ["capturePlus.format", "capturePlus.jpegQuality", "capturePlus.ocrJoinLines"],
                     "\(name): each is reported by name: got \(scopes)")

        let outOfRange = LuskoCapturePlusConfig(json: .object(["jpegQuality": .double(3.0)]))
        suite.expect(outOfRange.output.jpegQuality == 1.0, "\(name): 3.0 is clamped to 1.0: got \(outOfRange.output.jpegQuality)")
        let rangeScopes = outOfRange.problems(resolves: { _ in true }).map(\.scope)
        suite.expect(rangeScopes == ["capturePlus.jpegQuality"], "\(name): and the clamp is reported: got \(rangeScopes)")
        let low = LuskoCapturePlusConfig(json: .object(["jpegQuality": .int(0)]))
        suite.expect(low.output.jpegQuality == 0.1, "\(name): an integer 0 is clamped to 0.1: got \(low.output.jpegQuality)")
        let inRange = LuskoCapturePlusConfig(json: .object(["jpegQuality": .double(0.7)]))
        suite.expect(inRange.problems(resolves: { _ in true }).isEmpty, "\(name): an in-range quality reports nothing")
    }

    private static func testReplyFormat(_ suite: TestSuite) {
        let name = "OutputConfigTests.testCaptureReplyNamesTheFormatOfTheSavedFile"
        let jpg = LuskoCaptureReply.Captured(id: "a", kind: .area, width: 1, height: 2, path: "/tmp/s.jpg", link: nil, actions: [.save])
        suite.expect(LuskoCaptureReply.captured(jpg) == #"{"actions":["save"],"format":"jpeg","height":2,"id":"a","kind":"area","path":"/tmp/s.jpg","width":1}"#,
                     "\(name): a .jpg path reports jpeg: \(LuskoCaptureReply.captured(jpg))")
        let png = LuskoCaptureReply.Captured(id: "a", kind: .area, width: 1, height: 2, path: "/tmp/s.PNG", link: nil, actions: [])
        suite.expect(LuskoCaptureReply.captured(png).contains(#""format":"png""#), "\(name): a .PNG path reports png")
        let other = LuskoCaptureReply.Captured(id: "a", kind: .area, width: 1, height: 2, path: "/tmp/s.tiff", link: nil, actions: [])
        suite.expect(!LuskoCaptureReply.captured(other).contains("format"), "\(name): an extension we do not write adds no format")
        let none = LuskoCaptureReply.Captured(id: "a", kind: .area, width: 1, height: 2, path: nil, link: nil, actions: [])
        suite.expect(!LuskoCaptureReply.captured(none).contains("format"), "\(name): no path, no format")
    }
}
