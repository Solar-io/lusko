// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File: which files open, that pictures come in upright, each whole-picture edit, where marks go when the picture
// under them turns, crops that keep a shape, the copy's bytes and name, that the original is never written, and the German
// words. Expected values are HARDCODED and read from real pixels in real files, in a folder of the test's own. What no test
// here can do: the window itself, drawing on it, and Finder's Open With (see the VM walkthrough in the report).

import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LuskoEditFileTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testNothingAppearsUntilItIsAdded", registration),
            ("testAddingItPutsItInTheMenuOnce", placement),
            ("testChoicesSurviveARestart", options),
            ("testWhichFilesOpen", files),
            ("testVideosKeepTheirOwnDefaultApp", videoDefault),
            ("testPicturesOpenUpright", orientations),
            ("testATurnedPhotoIsReadAtItsShownSize", bigPhoto),
            ("testEveryFormatOpens", formats),
            ("testAnOversizedPictureIsRefusedFromItsHeader", oversized),
            ("testADamagedPictureIsRefused", damaged),
            ("testTurnAndFlip", turns),
            ("testFourTurnsAreTheOriginal", fourTurns),
            ("testResize", resizing),
            ("testBrightnessAndContrast", light),
            ("testImproveBrightensADarkPicture", improve),
            ("testACutoutKeepsOnlyTheSubject", cutout),
            ("testTheSubjectOfARealPhoto", realCutout),
            ("testSeeThroughIsReadFromThePixels", seeThrough),
            ("testTheCopyInEveryFormat", copies),
            ("testJPEGFillsSeeThroughWithWhite", whiteFill),
            ("testTheCopyLeavesOutPlaceAndCamera", metadata),
            ("testTheStartingFormat", startingFormat),
            ("testMarksStayOnWhatTheyPointAt", marksAfterTurn),
            ("testMarksGrowWithThePicture", marksScaled),
            ("testAMarkIsDrawnWhereTheTurnedPictureHasIt", marksInPixels),
            ("testBlurredWritingCannotBeRead", blur),
            ("testCropsKeepTheirShape", crops),
            ("testCopyNames", names),
            ("testSavingTwiceMakesTwoFilesAndLeavesTheOriginal", savingTwice),
            ("testTheOriginalIsNeverWritten", original),
            ("testFiveEditsAndFiveUndosAreTheOriginal", undoing),
            ("testUndoForgetsOldStepsOnlyWhenLarge", undo),
            ("testGermanHasItsOwnWords", german),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileTests.\(name)") { body(suite) } }
        return cases.count
    }

    /// Finder prefers the app that names a file's exact type over one that names a wider type, whatever their ranks. An
    /// entry for MP4 or MOV made Lusko the default for them, ahead of QuickTime Player's entry for all movies.
    private static func videoDefault(_ suite: TestSuite) {
        guard let data = FileManager.default.contents(atPath: "Resources/Info.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = plist["CFBundleDocumentTypes"] as? [[String: Any]] else {
            return suite.expect(false, "Info.plist lists the file types")
        }
        let types = entries.map { $0["LSItemContentTypes"] as? [String] ?? [] }
        suite.expect(types.filter { $0 == ["public.movie"] }.count == 1, "videos are offered as public.movie, alone")
        let narrow = types.joined().filter { $0 != "public.movie" && UTType($0)?.conforms(to: .movie) == true }
        suite.expect(narrow.isEmpty, "no entry names one kind of video: \(narrow)")
        suite.expect(entries.map { $0["LSHandlerRank"] as? String } == ["Alternate", "Alternate"], "Lusko is an alternative for both")
    }

    // MARK: Fixtures

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Red, green over blue, yellow: turning or flipping it any way gives a different picture.
    static func quarters(_ width: Int = 80, _ height: Int = 40, alpha: Bool = false) -> CGImage {
        picture(width, height, alpha: alpha) { context in
            let w = CGFloat(width) / 2, h = CGFloat(height) / 2
            for (x, y, color) in [(0, 1, (1, 0, 0)), (1, 1, (0, 1, 0)), (0, 0, (0, 0, 1)), (1, 0, (1, 1, 0))] as [(CGFloat, CGFloat, (CGFloat, CGFloat, CGFloat))] {
                context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
                context.fill(CGRect(x: x * w, y: y * h, width: w, height: h))
            }
        }
    }

    static func picture(_ width: Int, _ height: Int, alpha: Bool = false, _ draw: (CGContext) -> Void) -> CGImage {
        let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                bitmapInfo: info.rawValue)!
        draw(context)
        return context.makeImage()!
    }

    static func grey(_ level: CGFloat, _ width: Int = 40, _ height: Int = 40) -> CGImage {
        picture(width, height) {
            $0.setFillColor(CGColor(srgbRed: level, green: level, blue: level, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Every pixel as red, green, blue, alpha from the top left, as sRGB unless another space is asked for.
    struct Pixels {
        let width: Int, height: Int
        private var bytes: [UInt8]

        init(_ image: CGImage) { self.init(image, in: sRGB) }

        init(_ image: CGImage, in space: CGColorSpace) {
            width = image.width
            height = image.height
            bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let (w, h) = (image.width, image.height)
            bytes.withUnsafeMutableBytes { raw in
                CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }

        subscript(x: Int, y: Int) -> [Int] {
            let at = (y * width + x) * 4
            return bytes[at..<at + 4].map(Int.init)
        }
    }

    /// R, G, B, Y, W (white), K (black) or "-" (see-through); "?" for anything else.
    private static func letter(_ pixel: [Int]) -> String {
        if pixel[3] < 20 { return "-" }
        switch pixel.prefix(3).map({ $0 > 170 ? 1 : ($0 < 85 ? 0 : 9) }) {
        case [1, 0, 0]: return "R"
        case [0, 1, 0]: return "G"
        case [0, 0, 1]: return "B"
        case [1, 1, 0]: return "Y"
        case [1, 1, 1]: return "W"
        case [0, 0, 0]: return "K"
        default: return "?"
        }
    }

    /// The middle of the top left, top right, bottom left and bottom right quarter.
    private static func corners(_ image: CGImage) -> String {
        let pixels = Pixels(image)
        let (w, h) = (image.width, image.height)
        return [(w / 4, h / 4), (w * 3 / 4, h / 4), (w / 4, h * 3 / 4), (w * 3 / 4, h * 3 / 4)]
            .map { letter(pixels[$0.0, $0.1]) }.joined()
    }

    static func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-edit-file-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file as another app would have made it: straight through ImageIO, none of the code under test.
    @discardableResult
    static func file(_ image: CGImage, _ type: String, at url: URL, _ properties: [CFString: Any] = [:]) -> URL {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return url
    }

    static func sha(_ url: URL) -> String {
        SHA256.hash(data: (try? Data(contentsOf: url)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }

    static func reopened(_ data: Data) -> (image: CGImage, properties: [CFString: Any], type: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let type = CGImageSourceGetType(source) as String? else { return nil }
        return (image, properties, type)
    }

    // MARK: Registration and preferences

    private static func registration(_ s: TestSuite) {
        let feature = LuskoEditFileFeature.descriptor
        s.expect(feature.id == "editFile" && feature.title == "Edit File", "one identity and one name")
        s.expect(!feature.availableByDefault, "it is added by the person, because it then answers Finder's Open With")
        s.expect(feature.permissions.isEmpty, "it needs no macOS permission")
        s.expect(LuskoRegistry.all.filter { $0.descriptor.id == "editFile" }.count == 1, "registered once")
        s.expect(LuskoRegistry.settingsPages.map(\.pageID).filter { $0 == "editFile" } == ["editFile"], "one settings page")
    }

    private static func placement(_ s: TestSuite) {
        let name = "com.vorssaint.tests.edit-file-menu.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { return s.expect(false, "a defaults suite") }
        defer { defaults.removePersistentDomain(forName: name) }
        func place(_ installed: Bool) -> Bool {
            LuskoEditFilePlacement.placeOnFirstInstall(isInstalled: installed, in: defaults, persistentDomain: name)
        }
        // A profile from before the tool: its menu has already been worked out, without Edit File in it.
        defaults.set(["mixer"], forKey: LuskoNavDefaults.menuItems)
        defaults.set(LuskoNavDefaults.currentPlacementVersion, forKey: LuskoNavDefaults.menuPlacementVersion)
        s.expect(!place(false) && LuskoMenuPlacement.mode(for: "editFile", in: defaults) == .off, "not added, not in the menu")
        s.expect(place(true) && LuskoMenuPlacement.menuItemIDs(in: defaults) == ["mixer", "editFile"], "added, it is in the Lusko menu")
        LuskoMenuPlacement.set(.off, for: "editFile", in: defaults, persistentDomain: name)
        s.expect(!place(true) && LuskoMenuPlacement.mode(for: "editFile", in: defaults) == .off, "turned off by hand, it stays off")
    }

    private static func options(_ s: TestSuite) {
        let name = "com.vorssaint.tests.edit-file.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { return s.expect(false, "a defaults suite") }
        defer { defaults.removePersistentDomain(forName: name) }
        s.expect(LuskoEditFileDefaults.load(defaults) == LuskoEditFileOptions(place: .beside, folder: "", format: .same),
                 "it starts beside the original, in the same file type")

        LuskoEditFileDefaults.save(LuskoEditFileOptions(place: .folder, folder: "/tmp/Edited", format: .heic), defaults)
        s.expect(LuskoEditFileDefaults.load(defaults) == LuskoEditFileOptions(place: .folder, folder: "/tmp/Edited", format: .heic),
                 "each choice reads back")

        defaults.set("sideways", forKey: "mixer.editFile.saveTo")
        defaults.set(7, forKey: "mixer.editFile.fileType")
        s.expect(LuskoEditFileDefaults.load(defaults).place == .beside && LuskoEditFileDefaults.load(defaults).format == .same,
                 "anything unreadable is how the tool starts")
        defaults.set("folder", forKey: "mixer.editFile.saveTo")
        defaults.set("", forKey: "mixer.editFile.folder")
        s.expect(LuskoEditFileDefaults.load(defaults).place == .beside, "no folder picked means beside the original")

        let source = URL(fileURLWithPath: "/Users/me/Pictures/Beach.heic")
        s.expect(LuskoEditFileOptions().destination(for: source).path == "/Users/me/Pictures", "beside the original")
        s.expect(LuskoEditFileOptions(place: .folder, folder: "/tmp/Edited").destination(for: source).path == "/tmp/Edited", "in the folder")
        s.expect(Set(LuskoEditFileDefaults.registered.keys) == Set(LuskoEditFileDefaults.allKeys), "every key has a starting value")
    }

    // MARK: Opening

    private static func files(_ s: TestSuite) {
        let fine = LuskoFileFacts(exists: true, isRegularFile: true, size: 5_000_000)
        func kind(_ path: String, _ facts: LuskoFileFacts = fine) -> String {
            switch LuskoEditFilePlan.check(path: path, facts: facts) {
            case .success(.picture): return "picture"
            case .success(.video): return "video"
            case .failure(let error): return "\(error.refusal)"
            }
        }
        for name in ["a.png", "a.jpg", "a.JPEG", "a.heic", "a.webp", "a.gif", "a.tiff", "a.bmp"] {
            s.expect(kind("/tmp/\(name)") == "picture", "\(name) opens as a picture")
        }
        for name in ["a.mp4", "a.MOV", "a.m4v"] { s.expect(kind("/tmp/\(name)") == "video", "\(name) opens as a video") }
        for name in ["notes.txt", "film.mkv", "page.pdf", "archive", "drawing.svg", "sound.mp3"] {
            s.expect(kind("/tmp/\(name)") == "unsupported", "\(name) is refused with a message")
        }
        s.expect(kind("/tmp/a.png", LuskoFileFacts(exists: false, isRegularFile: false, size: 0)) == "missing", "a file that is gone")
        s.expect(kind("/tmp/a.png", LuskoFileFacts(exists: true, isRegularFile: false, size: 0)) == "unsupported", "a folder called a.png")
        s.expect(kind("/tmp/a.png", LuskoFileFacts(exists: true, isRegularFile: true, size: 209_715_201)) == "tooBig", "a picture over 200 MB")
        s.expect(kind("/tmp/a.mov", LuskoFileFacts(exists: true, isRegularFile: true, size: 4_000_000_000)) == "video", "a video of 4 GB")
        s.expect(kind("a.png") == "missing", "a path that does not start at the root")
    }

    private static func orientations(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        // The stored picture is always red, green over blue, yellow and 80 x 40. This is how each is meant to be seen.
        let shown = ["RGBY", "GRYB", "YBGR", "BYRG", "RBGY", "BRYG", "YGBR", "GYRB"]
        for (index, expected) in shown.enumerated() {
            let orientation = index + 1
            let url = file(quarters(), "public.jpeg", at: place.appendingPathComponent("\(orientation).jpg"),
                           [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 1])
            guard case .success(let read) = LuskoEditFilePicture.read(url) else { s.expect(false, "orientation \(orientation) opens"); continue }
            s.expect(corners(read.image) == expected, "orientation \(orientation): \(corners(read.image)), expected \(expected)")
            let size = orientation >= 5 ? LuskoPixelSize(width: 40, height: 80) : LuskoPixelSize(width: 80, height: 40)
            s.expect(LuskoPixelSize(width: read.image.width, height: read.image.height) == size && read.header.size == size,
                     "orientation \(orientation) is \(size.width) x \(size.height)")
        }
    }

    private static func bigPhoto(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let url = file(quarters(4000, 3000), "public.jpeg", at: place.appendingPathComponent("photo.jpg"), [kCGImagePropertyOrientation: 6])
        guard case .success(let read) = LuskoEditFilePicture.read(url) else { return s.expect(false, "the photo opens") }
        s.expect(read.image.width == 3000 && read.image.height == 4000, "a 4000 x 3000 phone photo held upright opens at 3000 x 4000")
        s.expect(corners(read.image) == "BRYG", "and upright")
        guard let turned = LuskoEditFilePicture.turned(read.image, .left),
              let data = LuskoEditFilePicture.data(turned, as: .jpeg, quality: 0.85, dpi: nil), let copy = reopened(data)
        else { return s.expect(false, "it turns and saves") }
        s.expect(copy.image.width == 4000 && copy.image.height == 3000, "turned left it is 4000 x 3000")
        s.expect(corners(copy.image) == "RGBY", "and the right way round")
        s.expect((copy.properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "the copy carries no turn of its own")
    }

    /// 8 x 8, red, green over blue, yellow, written by cwebp 1.6 without loss: macOS reads WebP and cannot write it.
    private static let webP = Data(base64Encoded: "UklGRjYAAABXRUJQVlA4TCoAAAAvB8ABAB8gEEjaH3qN+RcQFPk/2vwHXyRAQds2TEmWZEm+DURE/8P80Ac=")!

    private static func formats(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        var files: [(String, URL)] = [("public.png", "png"), ("public.jpeg", "jpg"), ("public.heic", "heic"), ("public.tiff", "tiff"),
                                      ("com.microsoft.bmp", "bmp"), ("com.compuserve.gif", "gif")].map { type, ext in
            (type, file(quarters(), type, at: place.appendingPathComponent("a.\(ext)")))
        }
        let web = place.appendingPathComponent("a.webp")
        try? webP.write(to: web)
        files.append(("org.webmproject.webp", web))
        for (type, url) in files {
            guard case .success(let read) = LuskoEditFilePicture.read(url) else { s.expect(false, "\(url.lastPathComponent) opens"); continue }
            s.expect(corners(read.image) == "RGBY", "\(url.lastPathComponent) has its colors in place: \(corners(read.image))")
            s.expect(read.header.typeIdentifier == type, "\(url.lastPathComponent) is \(read.header.typeIdentifier)")
            let edited = LuskoEditFilePicture.turned(read.image, .right).flatMap { LuskoEditFilePicture.lit($0, LuskoEditFileLight(brightness: 0.1)) }
            s.expect(edited.map(corners) == "BRYG", "\(url.lastPathComponent) can be edited")
        }
    }

    private static func oversized(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        for (width, height) in [(16385, 100), (100, 16385), (16000, 12000)] {
            // One bit a pixel, so the test itself never holds the picture it is about.
            let row = (width + 7) / 8
            guard let provider = CGDataProvider(data: Data(repeating: 0xAA, count: row * height) as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: row,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent) else { s.expect(false, "a fixture"); continue }
            let url = file(image, "public.png", at: place.appendingPathComponent("\(width)x\(height).png"))
            guard case .failure(let error) = LuskoEditFilePicture.read(url) else { s.expect(false, "\(width) x \(height) is refused"); continue }
            s.expect(error == .tooLarge(LuskoPixelSize(width: width, height: height)), "\(width) x \(height) is refused for its size: \(error)")
        }
    }

    private static func damaged(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let words = place.appendingPathComponent("words.png")
        try? Data("This is not a picture.".utf8).write(to: words)
        let empty = place.appendingPathComponent("empty.jpg")
        try? Data().write(to: empty)
        for url in [words, empty, place.appendingPathComponent("nowhere.heic")] {
            guard case .failure(let error) = LuskoEditFilePicture.read(url) else { s.expect(false, "\(url.lastPathComponent) is refused"); continue }
            s.expect(error == .unreadable, "\(url.lastPathComponent) says it could not be read")
        }
    }

    // MARK: Whole-picture edits

    private static func turns(_ s: TestSuite) {
        let expected: [(LuskoEditFileTurn, String, Int, Int)] = [(.right, "BRYG", 40, 80), (.left, "GYRB", 40, 80),
                                                                (.flipSideways, "GRYB", 80, 40), (.flipUpDown, "BYRG", 80, 40)]
        for (turn, colors, width, height) in expected {
            guard let turned = LuskoEditFilePicture.turned(quarters(), turn) else { s.expect(false, "\(turn) works"); continue }
            s.expect(corners(turned) == colors, "\(turn): \(corners(turned)), expected \(colors)")
            s.expect(turned.width == width && turned.height == height, "\(turn) is \(turned.width) x \(turned.height)")
        }
    }

    private static func fourTurns(_ s: TestSuite) {
        // One odd pixel in a corner shows a turn that is a pixel off.
        let start = picture(7, 5) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 7, height: 5))
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 4, width: 1, height: 1))
        }
        let once = LuskoEditFilePicture.turned(start, .right)
        s.expect(once.map { letter(Pixels($0)[4, 0]) } == "R", "the top left pixel is now the top right one")
        var image: CGImage? = start
        for _ in 0..<4 { image = image.flatMap { LuskoEditFilePicture.turned($0, .right) } }
        guard let image else { return s.expect(false, "four turns work") }
        let before = Pixels(start), after = Pixels(image)
        let same = (0..<5).allSatisfy { y in (0..<7).allSatisfy { x in before[x, y] == after[x, y] } }
        s.expect(image.width == 7 && image.height == 5 && same, "four turns are the picture it started as")
    }

    private static func resizing(_ s: TestSuite) {
        guard let half = LuskoEditFilePicture.resized(quarters(800, 400), to: LuskoPixelSize(width: 400, height: 200)) else {
            return s.expect(false, "it resizes")
        }
        s.expect(half.width == 400 && half.height == 200 && corners(half) == "RGBY", "half the size, the same picture")
        s.expect(LuskoEditFilePicture.resized(quarters(), to: LuskoPixelSize(width: 0, height: 10)) == nil, "nothing is not a size")
        s.expect(LuskoEditFilePicture.resized(quarters(), to: LuskoPixelSize(width: 16385, height: 10)) == nil, "nor is more than a side may have")
        s.expect(LuskoEditFilePicture.resized(quarters(), to: LuskoPixelSize(width: 16384, height: 16384)) == nil, "nor more than a picture may have")
    }

    private static func light(_ s: TestSuite) {
        func level(_ start: CGFloat, _ light: LuskoEditFileLight) -> Int {
            LuskoEditFilePicture.lit(grey(start), light).map { Pixels($0)[20, 20][0] } ?? -1
        }
        let middle = grey(0.4)
        s.expect(LuskoEditFilePicture.lit(middle, LuskoEditFileLight()) === middle, "both sliders in the middle change nothing at all")
        s.expect(level(0.4, .init()) == 102, "40% grey is 102")
        let steps = [-1, -0.5, 0, 0.5, 1].map { level(0.4, LuskoEditFileLight(brightness: $0)) }
        s.expect(steps == steps.sorted() && Set(steps).count == 5, "brightness only ever goes one way: \(steps)")
        s.expect(steps[0] < 60 && steps[4] > 150, "and far enough to see: \(steps)")
        s.expect(level(0, LuskoEditFileLight(brightness: 1)) <= 1 && level(1, LuskoEditFileLight(brightness: -1)) >= 254,
                 "black stays black and white stays white")
        s.expect(level(0.25, LuskoEditFileLight(contrast: 0.7)) < 50 && level(0.75, LuskoEditFileLight(contrast: 0.7)) > 205,
                 "more contrast moves dark and bright apart")
        s.expect(level(0.25, LuskoEditFileLight(contrast: -0.7)) > 78 && level(0.75, LuskoEditFileLight(contrast: -0.7)) < 177,
                 "less brings them together")
        s.expect(abs(level(0.5, LuskoEditFileLight(contrast: 1)) - 128) <= 2, "the middle grey stays where it is")
        s.expect(LuskoEditFileLight(brightness: 5, contrast: .nan) == LuskoEditFileLight(brightness: 1, contrast: 0), "nothing past the ends")
        s.expect(LuskoEditFilePicture.lit(quarters(), LuskoEditFileLight(brightness: 0.3)).map(LuskoEditFilePicture.hasAlpha) == false,
                 "a photo does not become see-through")
    }

    private static func improve(_ s: TestSuite) {
        // A dark ramp from 0 to 28% grey: what macOS's own correction is for.
        let dark = picture(256, 64) { context in
            for x in 0..<256 {
                let level = CGFloat(x) / 255 * 0.28
                context.setFillColor(CGColor(srgbRed: level, green: level, blue: level, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 1, height: 64))
            }
        }
        guard let better = LuskoEditFilePicture.improved(dark) else { return s.expect(false, "a dark picture can be improved") }
        let before = Pixels(dark)[230, 32][1], after = Pixels(better)[230, 32][1]
        s.expect(after >= before + 15, "its bright end is brighter: \(before) to \(after)")
        s.expect(better.width == 256 && better.height == 64 && !LuskoEditFilePicture.hasAlpha(better), "the same size, and still a photo")
    }

    private static func cutout(_ s: TestSuite) {
        // White on the left half: the mask Vision would give for a subject there, at a quarter of the picture's size.
        let mask = picture(20, 10) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        guard let cut = LuskoEditFilePicture.cutOut(quarters(), mask: CIImage(cgImage: mask, options: [.colorSpace: NSNull()])) else {
            return s.expect(false, "it cuts out")
        }
        s.expect(cut.width == 80 && cut.height == 40, "the picture keeps its size")
        s.expect(corners(cut) == "R-B-", "the subject stays, the rest is see-through: \(corners(cut))")
        s.expect(LuskoEditFilePicture.isSeeThrough(cut), "and it is known to be see-through")
        s.expect(Pixels(cut)[10, 10] == [255, 0, 0, 255], "the subject's color is untouched")
        let png = LuskoEditFilePicture.data(cut, as: .png, quality: 1, dpi: nil).flatMap(reopened)
        s.expect(png.map { corners($0.image) } == "R-B-", "a PNG keeps it see-through")
        let heic = LuskoEditFilePicture.data(cut, as: .heic, quality: 0.9, dpi: nil).flatMap(reopened)
        s.expect(heic.map { corners($0.image) } == "R-B-", "so does a HEIC")
    }

    /// The parrot every Mac has as an account picture. Vision's own model decides, so only the plain facts are checked.
    private static func realCutout(_ s: TestSuite) {
        let url = URL(fileURLWithPath: "/Library/User Pictures/Animals/Parrot.heic")
        guard case .success(let read) = LuskoEditFilePicture.read(url) else { return s.skip("no parrot picture on this Mac") }
        switch LuskoEditFilePicture.withoutBackground(read.image) {
        case .failure(.failed): s.skip("Vision cannot separate a subject on this Mac")
        case .failure: s.expect(false, "the parrot is found")
        case .success(let cut):
            let pixels = Pixels(cut)
            let points = stride(from: 0, to: cut.height, by: 8).flatMap { y in stride(from: 0, to: cut.width, by: 8).map { ($0, y) } }
            let clear = points.filter { pixels[$0.0, $0.1][3] < 20 }.count, solid = points.filter { pixels[$0.0, $0.1][3] > 235 }.count
            s.expect(cut.width == read.image.width && cut.height == read.image.height, "the same size")
            s.expect(clear * 100 > points.count * 10 && solid * 100 > points.count * 10,
                     "part is see-through and part is not: \(clear) and \(solid) of \(points.count)")
        }
        guard case .failure(let error) = LuskoEditFilePicture.withoutBackground(grey(0.5, 400, 300)) else {
            return s.expect(false, "a plain grey picture has no subject")
        }
        s.expect(error == .noSubject, "a plain grey picture says so: \(error)")
    }

    private static func seeThrough(_ s: TestSuite) {
        s.expect(!LuskoEditFilePicture.isSeeThrough(quarters()), "no transparency channel")
        s.expect(!LuskoEditFilePicture.isSeeThrough(quarters(alpha: true)), "one that is not used, as in most screenshots")
        let hole = picture(400, 400, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 400, height: 360))
        }
        s.expect(LuskoEditFilePicture.isSeeThrough(hole), "one that is")
    }

    // MARK: The copy

    private static func copies(_ s: TestSuite) {
        for (format, type) in [(LuskoEditFileFormat.jpeg, "public.jpeg"), (.png, "public.png"), (.heic, "public.heic")] {
            guard let data = LuskoEditFilePicture.data(quarters(1200, 800), as: format, quality: 0.85, dpi: 300), let copy = reopened(data) else {
                s.expect(false, "\(format.name) reopens"); continue
            }
            s.expect(copy.type == type, "\(format.name) is really \(copy.type)")
            s.expect(copy.image.width == 1200 && copy.image.height == 800, "\(format.name) is 1200 x 800")
            s.expect(corners(copy.image) == "RGBY", "\(format.name) is the right way round")
            s.expect((copy.properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "\(format.name) carries no turn")
            s.expect((copy.properties[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 300) < 1 } == true, "\(format.name) keeps 300 dpi")
        }
        // Noise, which compresses badly, so the slider shows.
        var state: UInt32 = 7
        let noisy = picture(300, 300) { context in
            for y in 0..<100 { for x in 0..<100 {
                state = state &* 1_664_525 &+ 1_013_904_223
                let level = CGFloat(state >> 24) / 255
                context.setFillColor(CGColor(srgbRed: level, green: 1 - level, blue: level, alpha: 1))
                context.fill(CGRect(x: x * 3, y: y * 3, width: 3, height: 3))
            } }
        }
        for format in [LuskoEditFileFormat.jpeg, .heic] {
            let sizes = [0.2, 0.6, 1].map { LuskoEditFilePicture.data(noisy, as: format, quality: $0, dpi: nil)?.count ?? 0 }
            s.expect(sizes[0] > 0 && sizes[0] < sizes[1] && sizes[1] < sizes[2], "\(format.name) gets smaller with the slider: \(sizes)")
        }
        let wide = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        let kept = LuskoEditFilePicture.turned(wide, .left).flatMap { LuskoEditFilePicture.data($0, as: .jpeg, quality: 1, dpi: nil) }.flatMap(reopened)
        s.expect(kept?.properties[kCGImagePropertyProfileName] as? String == "Display P3", "a wide-color photo keeps its colors")
    }

    private static func whiteFill(_ s: TestSuite) {
        let hole = picture(80, 40, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        s.expect(corners(hole) == "R-R-", "see-through on the right")
        let copy = LuskoEditFilePicture.data(hole, as: .jpeg, quality: 1, dpi: nil).flatMap(reopened)
        s.expect(copy.map { corners($0.image) } == "RWRW", "white on the right, not black")
    }

    private static func metadata(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let url = file(quarters(), "public.jpeg", at: place.appendingPathComponent("home.jpg"), [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.1, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 11.5, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera", kCGImagePropertyTIFFModel: "One"],
        ])
        let before = (try? Data(contentsOf: url)).flatMap(reopened)
        s.expect(before?.properties[kCGImagePropertyGPSDictionary] != nil, "the original says where it was taken")
        guard case .success(let read) = LuskoEditFilePicture.read(url),
              let copy = LuskoEditFilePicture.data(read.image, as: .jpeg, quality: 0.85, dpi: read.header.dpi).flatMap(reopened)
        else { return s.expect(false, "it saves") }
        s.expect(copy.properties[kCGImagePropertyGPSDictionary] == nil, "the copy does not")
        let camera = copy.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        s.expect(camera?[kCGImagePropertyTIFFMake] == nil && camera?[kCGImagePropertyTIFFModel] == nil, "nor with what")
    }

    private static func startingFormat(_ s: TestSuite) {
        func start(_ type: String, _ clear: Bool = false, _ choice: LuskoEditFileStartingFormat = .same) -> LuskoEditFileFormat {
            .starting(choice, typeIdentifier: type, seeThrough: clear)
        }
        s.expect(start("public.jpeg") == .jpeg && start("public.png") == .png && start("public.heic") == .heic, "its own type")
        s.expect(start("org.webmproject.webp") == .jpeg && start("org.webmproject.webp", true) == .png, "a WebP becomes a JPEG, or a PNG when see-through")
        s.expect(start("public.tiff") == .png && start("com.compuserve.gif") == .png, "types that keep every pixel become a PNG")
        s.expect(start("public.png", false, .jpeg) == .jpeg && start("public.jpeg", false, .heic) == .heic, "the chosen type")
        s.expect(start("public.png", true, .jpeg) == .png && start("public.png", true, .heic) == .heic, "but never one that fills it in")
        s.expect(LuskoEditFileFormat.allCases.map(\.fileExtension) == ["jpg", "png", "heic", "pdf", "tiff", "gif", "avif"], "the names people know")
    }

    // MARK: Marks

    private typealias Mark = ScreenshotSupport.Annotation

    private static func marksAfterTurn(_ s: TestSuite) {
        let size = CGSize(width: 800, height: 400)
        let arrow = Mark(tool: .arrow, points: [CGPoint(x: 100, y: 50), CGPoint(x: 300, y: 80)])
        let box = Mark(tool: .rect, rect: CGRect(x: 100, y: 50, width: 200, height: 30))
        let text = Mark(tool: .text, rect: CGRect(x: 700, y: 20, width: 80, height: 40), text: "Here")
        func after(_ turn: LuskoEditFileTurn) -> [Mark] { LuskoEditFileMarks.marks([arrow, box, text], in: size, after: turn) }

        s.expect(after(.right)[0].points == [CGPoint(x: 350, y: 100), CGPoint(x: 320, y: 300)], "an arrow, turned right")
        s.expect(after(.right)[1].rect == CGRect(x: 320, y: 100, width: 30, height: 200), "a box, turned right")
        s.expect(after(.left)[0].points == [CGPoint(x: 50, y: 700), CGPoint(x: 80, y: 500)], "an arrow, turned left")
        s.expect(after(.left)[1].rect == CGRect(x: 50, y: 500, width: 30, height: 200), "a box, turned left")
        s.expect(after(.flipSideways)[1].rect == CGRect(x: 500, y: 50, width: 200, height: 30), "a box, flipped sideways")
        s.expect(after(.flipUpDown)[0].points == [CGPoint(x: 100, y: 350), CGPoint(x: 300, y: 320)], "an arrow, flipped up and down")
        s.expect(after(.right)[2].rect.size == CGSize(width: 80, height: 40) && after(.right)[2].text == "Here", "words stay upright")
        // Its middle was 740, 40; turned right that is 360, 740. The box fits as it is, so it is centred there.
        s.expect(after(.right)[2].rect.origin == CGPoint(x: 320, y: 720), "on the spot they were on: \(after(.right)[2].rect.origin)")
        let edge = Mark(tool: .text, rect: CGRect(x: 300, y: 0, width: 200, height: 40), text: "Top edge")
        s.expect(LuskoEditFileMarks.marks([edge], in: size, after: .right)[0].rect.maxX == 400, "and inside the picture")
        let there = LuskoEditFileMarks.marks([arrow, box], in: size, after: .right)
        let home = LuskoEditFileMarks.marks(there, in: CGSize(width: 400, height: 800), after: .left)
        s.expect(home == [arrow, box], "right and then left is where they were")
    }

    private static func marksScaled(_ s: TestSuite) {
        var blur = Mark(tool: .pixelate, rect: CGRect(x: 100, y: 40, width: 60, height: 20))
        blur.renderReferenceSize = CGSize(width: 800, height: 400)
        let arrow = Mark(tool: .arrow, points: [CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)])
        let half = LuskoEditFileMarks.marks([blur, arrow], scaledBy: 0.5)
        s.expect(half[0].rect == CGRect(x: 50, y: 20, width: 30, height: 10), "a box halves with the picture")
        s.expect(half[0].renderReferenceSize == CGSize(width: 400, height: 200), "and so does what its blur is measured against")
        s.expect(half[1].points == [CGPoint(x: 5, y: 10), CGPoint(x: 15, y: 20)], "so does an arrow")
        s.expect(LuskoEditFileMarks.weight(for: CGSize(width: 600, height: 400)) == 1, "a small picture has ordinary lines")
        s.expect(LuskoEditFileMarks.weight(for: CGSize(width: 2000, height: 3000)) == 5, "a large photo has lines five times as thick")
    }

    /// Draws `marks` on white as the saved copy does.
    private static func drawn(_ marks: [Mark], on base: CGImage, scale: CGFloat = 1) -> CGImage? {
        var mosaics: [Int: CGImage] = [:]
        for level in Set(marks.filter { $0.tool == .pixelate }.map(\.blurLevel)) {
            mosaics[level] = ScreenshotRenderer.pixelatedImage(from: base, level: level)
        }
        return ScreenshotRenderer.renderExport(
            baseImage: base, annotations: marks, blurSources: .init(mosaics: mosaics, image: base), scale: scale,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(), watermarkImage: nil,
            style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0), fill: .none, downscaleTo1x: false)?.image
    }

    private static func marksInPixels(_ s: TestSuite) {
        let white = picture(400, 200) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        }
        let line = Mark(tool: .line, points: [CGPoint(x: 40, y: 40), CGPoint(x: 160, y: 40)], color: .blue, stroke: .large)
        guard let before = drawn([line], on: white),
              let turned = LuskoEditFilePicture.turned(white, .right),
              let after = drawn(LuskoEditFileMarks.marks([line], in: CGSize(width: 400, height: 200), after: .right), on: turned)
        else { return s.expect(false, "marks draw") }
        s.expect(Pixels(before)[100, 40][0] < 100, "the line is on the picture")
        // 100, 40 on 400 x 200 is 159, 100 once turned right.
        s.expect(after.width == 200 && Pixels(after)[159, 100][0] < 100, "and on the same spot after turning")
        s.expect(Pixels(after)[100, 40] == [255, 255, 255, 255], "and nowhere else")
    }

    private static func blur(_ s: TestSuite) {
        // Black and white stripes 4 pixels wide stand in for writing.
        let stripes = picture(400, 200) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for x in stride(from: 0, to: 400, by: 8) { context.fill(CGRect(x: x, y: 0, width: 4, height: 200)) }
        }
        func contrast(_ image: CGImage, _ xs: Range<Int>) -> Int {
            let pixels = Pixels(image)
            let row = xs.map { pixels[$0, 100][0] }
            return row.max()! - row.min()!
        }
        for level in LuskoEditFileMarkStyle.blurLevels {
            let mark = Mark(tool: .pixelate, rect: CGRect(x: 100, y: 50, width: 200, height: 100), blurLevel: level)
            guard let hidden = drawn([mark], on: stripes) else { s.expect(false, "blur draws"); continue }
            s.expect(contrast(hidden, 120..<280) < 140, "strength \(level) leaves no stripes: \(contrast(hidden, 120..<280))")
            s.expect(contrast(hidden, 10..<60) == 255, "and the rest is as it was")
        }
    }

    private static func crops(_ s: TestSuite) {
        let whole = CGRect(x: 0, y: 0, width: 1200, height: 800)
        s.expect(LuskoEditFileCrop.largest(ratio: 1, in: whole) == CGRect(x: 200, y: 0, width: 800, height: 800), "a square in the middle")
        s.expect(LuskoEditFileCrop.largest(ratio: 16.0 / 9, in: whole) == CGRect(x: 0, y: 63, width: 1200, height: 675), "16:9")
        s.expect(LuskoEditFileCrop.largest(ratio: 9.0 / 16, in: whole) == CGRect(x: 375, y: 0, width: 450, height: 800), "9:16")

        let square = CGRect(x: 200, y: 0, width: 800, height: 800)
        s.expect(LuskoEditFileCrop.dragged(square, handle: .bottomRight, to: CGPoint(x: 600, y: 300), ratio: 1, in: whole)
                    == CGRect(x: 200, y: 0, width: 400, height: 400), "a corner keeps the opposite corner still")
        s.expect(LuskoEditFileCrop.dragged(CGRect(x: 900, y: 100, width: 100, height: 100), handle: .bottomRight,
                                           to: CGPoint(x: 5000, y: 5000), ratio: 1, in: whole)
                    == CGRect(x: 900, y: 100, width: 300, height: 300), "it stops at the edge and stays square")
        s.expect(LuskoEditFileCrop.dragged(square, handle: .topLeft, to: CGPoint(x: 5000, y: 5000), ratio: 1, in: whole)
                    == CGRect(x: 992, y: 792, width: 8, height: 8), "it never turns inside out")
        let drawn = LuskoEditFileCrop.drawn(from: CGPoint(x: 600, y: 400), to: CGPoint(x: 200, y: 390), ratio: 4.0 / 3, in: whole)
        s.expect(drawn == CGRect(x: 200, y: 100, width: 400, height: 300), "a new area, drawn up and to the left: \(drawn)")
    }

    // MARK: Files

    private static func names(_ s: TestSuite) {
        func name(_ file: String, _ number: Int = 1, _ word: String = "edited") -> String {
            LuskoEditFilePlan.copyName(of: file, word: word, fileExtension: "jpg", number: number)
        }
        s.expect(name("Beach.heic") == "Beach edited.jpg" && name("Beach.heic", 2) == "Beach edited 2.jpg", "a copy says so")
        s.expect(name("Beach edited.jpg", 2) == "Beach edited 2.jpg" && name("Beach edited 7.jpg") == "Beach edited.jpg", "a copy of a copy counts on")
        s.expect(name("Beach edited by Ann.png") == "Beach edited by Ann edited.jpg", "a name that only has the word in it is left alone")
        s.expect(name("IMG.2041.png") == "IMG.2041 edited.jpg", "dots in a name stay")
        s.expect(name("Strand.png", 3, "bearbeitet") == "Strand bearbeitet 3.jpg", "in German")
    }

    private static func savingTwice(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let source = file(quarters(), "public.jpeg", at: place.appendingPathComponent("Beach.jpg"), [kCGImagePropertyOrientation: 6])
        let before = sha(source)
        s.expect(before.count == 64 && before != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "the original is there")
        guard case .success(let read) = LuskoEditFilePicture.read(source),
              let turned = LuskoEditFilePicture.turned(read.image, .right),
              let better = LuskoEditFilePicture.lit(turned, LuskoEditFileLight(brightness: 0.2)),
              let data = LuskoEditFilePicture.data(better, as: .jpeg, quality: 0.85, dpi: nil)
        else { return s.expect(false, "it opens and is edited") }
        let first = try? LuskoEditFilePlan.writeCopy(data, of: source, to: place, word: "edited", fileExtension: "jpg")
        let second = try? LuskoEditFilePlan.writeCopy(data, of: source, to: place, word: "edited", fileExtension: "jpg")
        s.expect(first?.lastPathComponent == "Beach edited.jpg" && second?.lastPathComponent == "Beach edited 2.jpg", "two new files")
        s.expect(sha(source) == before, "the original's bytes are the same")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: place.path))?.sorted() ?? []
        s.expect(names == ["Beach edited 2.jpg", "Beach edited.jpg", "Beach.jpg"], "and nothing half-written is left: \(names)")
        s.expect(first.flatMap { try? Data(contentsOf: $0) } == data, "the copy is all there")
        s.expect((try? LuskoEditFilePlan.writeCopy(data, of: source, to: place.appendingPathComponent("gone"), word: "edited", fileExtension: "jpg")) == nil,
                 "a folder that is not there is an error, not a crash")
    }

    private static func original(_ s: TestSuite) {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let files = FileManager.default
        let source = file(quarters(), "public.png", at: place.appendingPathComponent("Plan.png"))
        let before = sha(source)
        let link = place.appendingPathComponent("link.png"), twin = place.appendingPathComponent("twin.png")
        try? files.createSymbolicLink(at: link, withDestinationURL: source)
        try? files.linkItem(at: source, to: twin)
        let other = place.appendingPathComponent("Other.png")
        try? Data("old".utf8).write(to: other)
        for (target, what) in [(source, "its own name"), (link, "a link to it"), (twin, "a second name for it"),
                               (place.appendingPathComponent("./x/../Plan.png"), "the long way round")] {
            do {
                try LuskoEditFilePlan.write(Data("new".utf8), of: source, to: target)
                s.expect(false, "\(what) is refused")
            } catch { s.expect(error as? LuskoEditFilePlan.WriteError == .original, "\(what) is refused as the original") }
        }
        s.expect(sha(source) == before && sha(twin) == before, "the original's bytes are the same")
        s.expect((try? LuskoEditFilePlan.write(Data("new".utf8), of: source, to: other)) != nil
                    && (try? Data(contentsOf: other)) == Data("new".utf8), "another file, once agreed to in the panel, is replaced")
    }

    /// The editor's own undo, taken from its source as `ScreenshotCanvasModelTests` does.
    private static func undoing(_ s: TestSuite) {
        let start = quarters(800, 400)
        let host = ScreenshotCanvasModelTests.Host(image: start)
        host.luskoIsFile = true
        func step(_ image: CGImage?, _ marks: [Mark], scale: CGFloat) {
            host.registerUndo()
            if let image { host.baseImage = image }
            (host.annotations, host.scale) = (marks, scale)
        }
        let arrow = Mark(tool: .arrow, points: [CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)])
        step(nil, [arrow], scale: 1)
        step(LuskoEditFilePicture.turned(host.baseImage, .right), LuskoEditFileMarks.marks([arrow], in: host.imageSize, after: .right), scale: 1)
        step(LuskoEditFilePicture.lit(host.baseImage, LuskoEditFileLight(brightness: 0.4)), host.annotations, scale: 1)
        step(LuskoEditFilePicture.resized(host.baseImage, to: LuskoPixelSize(width: 200, height: 400)), LuskoEditFileMarks.marks(host.annotations, scaledBy: 0.5), scale: 0.5)
        step(LuskoEditFilePicture.turned(host.baseImage, .flipUpDown), host.annotations, scale: 0.5)
        s.expect(host.baseImage.width == 200 && host.scale == 0.5 && host.undoStack.count == 5, "five edits, five steps")
        let edited = host.baseImage
        for _ in 0..<5 { host.undo() }
        s.expect(host.baseImage === start && host.annotations.isEmpty && host.scale == 1 && !host.canUndo, "five undos are the original")
        for _ in 0..<5 { host.redo() }
        s.expect(host.baseImage === edited && host.scale == 0.5 && !host.canRedo, "and five redos are the edited picture")
    }

    private static func undo(_ s: TestSuite) {
        final class Picture {}
        let pictures = (0..<100).map { _ in Picture() }
        func steps(_ count: Int, bytes: Int, shared: Bool = false, layers: Int = 0) -> [[LuskoEditFileUndo.Held]] {
            (0..<count).map { step in
                [(ObjectIdentifier(pictures[shared ? 0 : step]), bytes)] + (0..<layers).map { (ObjectIdentifier(pictures[60 + (shared ? 0 : step) + $0 * 20]), bytes) }
            }
        }
        s.expect(LuskoEditFileUndo.stepsToForget(steps(60, bytes: 10_000_000)) == 0, "60 steps of a phone photo's size are kept")
        s.expect(LuskoEditFileUndo.stepsToForget(steps(61, bytes: 1)) == 1, "the 61st forgets the first")
        s.expect(LuskoEditFileUndo.stepsToForget(steps(20, bytes: 200_000_000)) == 13, "a very large picture keeps what fits in 1.5 GB")
        s.expect(LuskoEditFileUndo.stepsToForget(steps(20, bytes: 500_000_000)) == 15, "and never fewer than five")
        s.expect(LuskoEditFileUndo.stepsToForget(steps(50, bytes: 500_000_000, shared: true)) == 0, "steps that only moved a mark cost nothing")
        // 100 MB a picture: 15 fit. With another kept beside each of 20, seven steps of two do.
        s.expect(LuskoEditFileUndo.stepsToForget(steps(20, bytes: 100_000_000)) == 5, "what a step keeps to work from counts too")
        s.expect(LuskoEditFileUndo.stepsToForget(steps(20, bytes: 100_000_000, layers: 1)) == 13, "for as much as the picture itself")
    }

    // MARK: Words

    private static func german(_ s: TestSuite) {
        let en = LuskoEditFileStrings.english, de = LuskoEditFileStrings(language: .de)
        func words(_ t: LuskoEditFileStrings) -> [String] {
            [t.title, t.summary, t.dropTitle, t.dropPictures, t.pictures, t.dropVideos, t.neverChanged, t.chooseFile, t.open, t.opening,
             t.refusal(.unsupported, name: "a.txt"), t.refusal(.missing, name: "a.png"), t.refusal(.tooBig, name: "a.png"), t.unreadable("a.png"),
             t.tooLarge("a.png", LuskoPixelSize(width: 1, height: 2)), t.notAVideo("a.mp4"), t.openedFirst(8), t.notAdded,
             t.cropHint, t.cropApply, t.cancel, t.exactSize, t.width, t.height, t.resizeApply, t.brightness, t.contrast, t.reset,
             t.straighten, t.tiltUpDown, t.tiltSideways, t.saturation, t.warmth, t.highlights, t.shadows, t.tint, t.sharpness, t.smoothing,
             t.more, t.less, t.startOver, t.startOverHelp, t.holdOriginal, t.showOriginal, t.originalShown,
             t.arrow, t.line, t.box, t.circle, t.blur, t.marksHint, t.textHint, t.blurHint, t.color, t.thickness, t.textSize, t.strength,
             t.delete, t.nothingToImprove, t.noSubject, t.cutoutFailed, t.alreadyClear, t.nothingToBlur, t.editFailed,
             t.erase, t.eraseNote, t.eraseHint, t.brushSize, t.erasing, t.eraseFailed, t.redEyes, t.noRedEyes, t.otherColor, t.otherPicture,
             t.backdropMessage, t.useBackdrop, t.copied, t.saveCopy, t.saveFailed, t.isOriginal,
             t.closeTitle, t.closeMessage, t.closeAnyway, t.editedWord]
                + LuskoEditFileTool.allCases.map { t.name($0) } + LuskoEditFileBackground.Kind.allCases.map { t.name($0) } + LuskoEditFileTurn.allCases.map { t.name($0) }
                + [t.name(.free), t.name(.square)]
                + [LuskoEditFileLook.none, .vivid, .cool, .faded, .mono, .boldMono].map { t.name($0) }
        }
        let pairs = Array(zip(words(en), words(de)))
        s.expect(pairs.count == 109, "every sentence is looked at: \(pairs.count)")
        for (english, german) in pairs { s.expect(!german.isEmpty && english != german, "“\(english)” has a German of its own") }
        s.expect(de.title == "Datei bearbeiten" && de.saveCopy == "Kopie sichern", "the two that matter most")
        s.expect(de.name(.crop) == "Zuschneiden und begradigen" && de.name(.light) == "Licht und Farbe" && de.name(.filters) == "Filter", "and the rows")
        s.expect(de.name(.retouch) == "Retuschieren" && de.name(LuskoEditFileTool.background) == "Hintergrund" && de.name(.blur) == "Unscharf", "and the new ones")
        s.expect(LuskoEditFileTool.allCases.filter(\.isOneClick) == [.improve], "only Improve is done with one click")
        s.expect(en.unchanged(.alreadyClear, .removed) == en.alreadyClear && en.unchanged(.alreadyClear, .blurred(1)) == en.nothingToBlur
                 && en.unchanged(.noSubject, .removed) == en.noSubject && en.unchanged(.failed, .kept) == en.editFailed, "each reason has its sentence")
        let refused = en.refusal(.unsupported, name: "notes.txt")
        s.expect(refused.contains("notes.txt") && refused.contains("JPG"), "a refusal names the file and what does work")
        let all = (words(en) + words(de)).joined(separator: " ").lowercased()
        s.expect(!all.contains("vorssaint") && !all.contains("ai-powered"), "and no other product's name")
    }
}
