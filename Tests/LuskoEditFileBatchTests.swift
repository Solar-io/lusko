// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File: the further file types, making a copy fit a size, camera RAW files, the same edits on many pictures, and
// several pictures in one. Expected values are HARDCODED and read from real files in a folder of the test's own. What no
// test here can do: printing, the share menu and the windows (see the VM walkthrough in the report).

import CoreGraphics
import Foundation
import ImageIO

enum LuskoEditFileBatchTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testEveryFurtherFormatIsWritten", formats),
            ("testAPDFIsOnePageOfThePictureOnly", pdf),
            ("testFittingLowersQualityBeforeSize", fit),
            ("testGermanSaysWhatFittingTook", words),
            ("testACameraRAWFileOpensAndIsNeverWritten", raw),
            ("testAnImpossibleRAWSizeIsRefused", rawSizes),
            ("testTurnsAndSizesAddUp", steps),
            ("testTheSameEditsOnManyPicturesMakeCopies", batch),
            ("testStoppingKeepsWhatWasSaved", stopping),
            ("testSeveralPicturesAreLaidOut", layouts),
            ("testSeveralPicturesBecomeOne", combined),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileBatchTests.\(name)") { body(suite) } }
        return cases.count
    }

    private typealias Files = LuskoEditFileTests

    /// Every pixel different from the next, the same on every run: nothing compresses it away.
    private static func noise(_ width: Int, _ height: Int) -> CGImage {
        var seed: UInt64 = 0x2545F4914F6CDD1D
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in bytes.indices where i % 4 != 3 {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            bytes[i] = UInt8(truncatingIfNeeded: seed)
        }
        return bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: Files.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        }
    }

    /// Red, green, blue and alpha at a place counted from the top left.
    static func color(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: Files.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return bytes.map(Int.init)
    }

    /// The nearest of a handful of plain colours.
    static func letter(_ pixel: [Int]) -> String {
        if pixel[3] < 40 { return "-" }
        let names: [(String, [Int])] = [("R", [255, 0, 0]), ("G", [0, 255, 0]), ("B", [0, 0, 255]), ("Y", [255, 255, 0]),
                                        ("W", [255, 255, 255]), ("K", [0, 0, 0])]
        return names.min { a, b in
            zip(a.1, pixel).map { abs($0 - $1) }.reduce(0, +) < zip(b.1, pixel).map { abs($0 - $1) }.reduce(0, +)
        }!.0
    }

    /// The first page of a PDF as a picture, one pixel a point, on white.
    private static func page(_ data: Data) -> (image: CGImage, box: CGRect, pages: Int)? {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        let image = Files.picture(Int(box.width), Int(box.height)) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            $0.fill(box)
            $0.drawPDFPage(page)
        }
        return (image, box, document.numberOfPages)
    }

    private static func formats(_ s: TestSuite) {
        let writable = LuskoEditFileFormat.writableTypes
        for (format, type) in [(LuskoEditFileFormat.tiff, "public.tiff"), (.gif, "com.compuserve.gif"), (.avif, "public.avif")] {
            // AVIF is written by newer versions of macOS only, and offered only there.
            guard format != .avif || writable.contains(type) else { continue }
            let copy = LuskoEditFilePicture.data(Files.quarters(), as: format, quality: 0.9, dpi: nil).flatMap(Files.reopened)
            s.expect(copy?.type == type, "\(format.name) is written as \(type), got \(copy?.type ?? "nothing")")
            s.expect(copy.map { letter(color($0.image, 10, 10)) + letter(color($0.image, 70, 30)) } == "RY", "\(format.name) has the picture")
        }
        s.expect(LuskoEditFileFormat.more(writable: ["public.tiff", "com.compuserve.gif"]) == [.pdf, .tiff, .gif],
                 "a Mac that cannot write AVIF is not offered it")
        s.expect(LuskoEditFileFormat.common == [.jpeg, .png, .heic], "the three shown at once")
        s.expect([LuskoEditFileFormat.tiff, .gif, .avif].allSatisfy(\.keepsSeeThrough) && !LuskoEditFileFormat.pdf.keepsSeeThrough,
                 "only PDF and JPEG fill in")
    }

    private static func pdf(_ s: TestSuite) {
        // A covered-up middle: the page holds the flat picture, and no other object under it.
        let covered = Files.picture(80, 40) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
            $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 20, y: 10, width: 40, height: 20))
        }
        let data = LuskoEditFilePicture.data(covered, as: .pdf, quality: 1, dpi: nil)
        let shown = data.flatMap(page)
        s.expect(shown?.pages == 1 && shown?.box == CGRect(x: 0, y: 0, width: 80, height: 40), "one page the size of the picture")
        s.expect(shown.map { letter(color($0.image, 40, 20)) + letter(color($0.image, 5, 5)) } == "KR", "as it looked")
        let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        s.expect(text.components(separatedBy: "/Subtype /Image").count == 2, "exactly one image in the file")
        let dense = LuskoEditFilePicture.data(covered, as: .pdf, quality: 1, dpi: 144).flatMap(page)
        s.expect(dense?.box == CGRect(x: 0, y: 0, width: 40, height: 20), "the same size on paper as its density says")
        let hole = Files.picture(80, 40, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let white = LuskoEditFilePicture.data(hole, as: .pdf, quality: 1, dpi: nil).flatMap(page)
        s.expect(white.map { letter(color($0.image, 60, 20)) } == "W", "see-through parts are white paper")
    }

    private static func fit(_ s: TestSuite) {
        let photo = noise(600, 400)
        func made(_ format: LuskoEditFileFormat, _ limit: Int?) -> LuskoEditFileCopy? {
            LuskoEditFileFit.copy(photo, as: format, quality: 1, dpi: nil, under: limit)
        }
        guard let whole = made(.jpeg, nil)?.data.count,
              let lower = LuskoEditFilePicture.data(photo, as: .jpeg, quality: 0.5, dpi: nil)?.count else { return s.expect(false, "encodes") }
        s.expect(made(.jpeg, whole)?.quality == nil && made(.jpeg, whole)?.size == nil, "nothing is given up when it already fits")
        let between = (whole + lower) / 2
        let a = made(.jpeg, between)
        s.expect(a != nil && a!.data.count <= between && a!.size == nil, "quality alone is enough")
        s.expect(a?.quality.map { $0 >= 0.5 && $0 < 1 } == true, "and the quality that was lowered is told")
        let b = made(.jpeg, lower / 3)
        s.expect(b != nil && b!.data.count <= lower / 3 && b!.quality == 0.5, "then the lowest quality")
        s.expect(b?.size.map { $0.width < 600 && $0.height < 400 } == true, "and a smaller picture")
        let shape = b?.size.map { Double($0.width) / Double($0.height) } ?? 0
        s.expect(abs(shape - 1.5) < 0.03, "of the same shape, got \(shape)")
        s.expect(b.flatMap { Files.reopened($0.data) }?.image.width == b?.size?.width, "the file is the size said")
        let c = made(.png, 100_000)
        s.expect(c != nil && c!.data.count <= 100_000 && c!.quality == nil && c!.size != nil, "a PNG can only get smaller")
        s.expect(made(.jpeg, 10) == nil, "nothing fits 10 bytes")
        // Noise smooths away when shrunk, so the first guess lands far under; the picture must not stay that small.
        let large = LuskoEditFileFit.copy(noise(1600, 1200), as: .jpeg, quality: 0.85, dpi: nil, under: 500_000)
        let used = large?.data.count ?? 0
        s.expect(used > 350_000 && used <= 500_000, "close under the limit, got \(used)")
        s.expect(LuskoEditFileLimit.allCases.map(\.bytes) == [nil, 500_000, 1_000_000, 2_000_000, 5_000_000, 10_000_000], "the limits")
    }

    /// A bare DNG as a camera might write it (macOS does not read very small ones): a 16-bit colour filter array, red in the left half and blue in the
    /// right, with a colour matrix that reads it as sRGB.
    static func dng(_ width: Int = 1024, _ height: Int = 768, orientation: Int = 1) -> Data {
        var pixels = Data()
        for y in 0..<height {
            for x in 0..<width {
                // RGGB: which colour this photosite sees.
                let channel = y % 2 == 0 ? (x % 2 == 0 ? 0 : 1) : (x % 2 == 0 ? 1 : 2)
                let value: UInt16 = channel == (x < width / 2 ? 0 : 2) ? 40_000 : 1_000
                pixels.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
            }
        }
        func short(_ values: [Int]) -> (Int, Int, Data) { (3, values.count, Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })) }
        func four(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func long(_ value: Int) -> (Int, Int, Data) { (4, 1, Data(four(value))) }
        func byte(_ values: [UInt8]) -> (Int, Int, Data) { (1, values.count, Data(values)) }
        func ascii(_ text: String) -> (Int, Int, Data) { (2, text.utf8.count + 1, Data(text.utf8) + [0]) }
        func ratio(_ values: [Int], signed: Bool) -> (Int, Int, Data) {
            (signed ? 10 : 5, values.count, Data(values.flatMap { four($0) + four(10_000) }))
        }
        var tags: [(Int, (Int, Int, Data))] = [
            (254, long(0)), (256, long(width)), (257, long(height)), (258, short([16])), (259, short([1])),
            (262, short([32_803])), (271, ascii("Lusko")), (272, ascii("Test")), (273, long(0)), (274, short([orientation])),
            (277, short([1])), (278, long(height)), (279, long(pixels.count)), (284, short([1])), (33_421, short([2, 2])),
            (33_422, byte([0, 1, 1, 2])), (50_706, byte([1, 4, 0, 0])), (50_708, ascii("Lusko Test")), (50_714, short([0])),
            (50_717, long(65_535)),
            (50_721, ratio([32_406, -15_372, -4_986, -9_689, 18_758, 415, 557, -2_040, 10_570], signed: true)),
            (50_728, ratio([10_000, 10_000, 10_000], signed: false)), (50_778, short([21])),
        ]
        // Header, directory, the values too long for their entry, then the pixels.
        var extraStart = 8 + 2 + tags.count * 12 + 4
        let pixelsStart = extraStart + tags.reduce(0) { $0 + ($1.1.2.count > 4 ? ($1.1.2.count + 1) / 2 * 2 : 0) }
        tags[tags.firstIndex { $0.0 == 273 }!].1 = long(pixelsStart)
        var directory = Data([UInt8(tags.count & 0xFF), UInt8(tags.count >> 8)]), extra = Data()
        for (tag, (type, count, value)) in tags {
            directory.append(contentsOf: [UInt8(tag & 0xFF), UInt8(tag >> 8), UInt8(type), 0] + four(count))
            if value.count > 4 {
                directory.append(contentsOf: four(extraStart))
                extra.append(value)
                if value.count % 2 == 1 { extra.append(0) }
                extraStart += (value.count + 1) / 2 * 2
            } else {
                directory.append(value + Data(count: 4 - value.count))
            }
        }
        return Data([0x49, 0x49, 42, 0, 8, 0, 0, 0]) + directory + Data(count: 4) + extra + pixels
    }

    private static func raw(_ s: TestSuite) {
        let place = Files.folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let url = place.appendingPathComponent("IMG_1.DNG")
        try? dng().write(to: url)
        let before = Files.sha(url)
        let facts = LuskoFileFacts(exists: true, isRegularFile: true, size: 100_000)
        for name in ["a.dng", "a.CR3", "a.cr2", "a.nef", "a.arw", "a.raf", "a.orf", "a.rw2"] {
            s.expect((try? LuskoEditFilePlan.check(path: "/tmp/\(name)", facts: facts).get()) == .picture, "\(name) opens as a picture")
        }
        guard case .success(let read) = LuskoEditFilePicture.read(url) else { return s.expect(false, "the RAW file opens") }
        s.expect(read.image.width == 1024 && read.image.height == 768, "its size, got \(read.image.width) x \(read.image.height)")
        s.expect(letter(color(read.image, 240, 384)) + letter(color(read.image, 784, 384)) == "RB",
                 "developed in colour, got \(color(read.image, 240, 384)) \(color(read.image, 784, 384))")
        s.expect(!LuskoEditFilePicture.hasAlpha(read.image), "a photo, not a see-through one")
        s.expect(LuskoEditFileFormat.starting(.same, typeIdentifier: read.header.typeIdentifier, seeThrough: false) == .jpeg,
                 "saved as a JPEG unless asked otherwise")
        let turned = place.appendingPathComponent("turned.dng")
        try? dng(orientation: 6).write(to: turned)
        if case .success(let upright) = LuskoEditFilePicture.read(turned) {
            s.expect(upright.image.width == 768 && upright.image.height == 1024, "upright")
            s.expect(letter(color(upright.image, 384, 240)) + letter(color(upright.image, 384, 784)) == "RB", "red on top")
        } else {
            s.expect(false, "the turned one opens")
        }
        let data = LuskoEditFilePicture.data(read.image, as: .jpeg, quality: 0.9, dpi: nil) ?? Data()
        let copy = try? LuskoEditFilePlan.writeCopy(data, of: url, to: place, word: "edited", fileExtension: "jpg")
        s.expect(copy?.lastPathComponent == "IMG_1 edited.jpg", "an ordinary copy")
        s.expect(Files.sha(url) == before, "the RAW file is as it was")
        let junk = place.appendingPathComponent("junk.cr3")
        try? Data("not a picture".utf8).write(to: junk)
        if case .failure(let error) = LuskoEditFilePicture.read(junk) {
            s.expect(error == .unreadable, "a damaged one is said to be")
        } else {
            s.expect(false, "a damaged one is refused")
        }
    }

    private static func rawSizes(_ s: TestSuite) {
        func read(_ width: Double, _ height: Double) -> String {
            switch LuskoEditFilePicture.rawSize(CGSize(width: width, height: height)) {
            case .success(let size): return "\(size.width) x \(size.height)"
            case .failure(.unreadable): return "unreadable"
            case .failure(.tooLarge(let size)): return "too large \(size.width) x \(size.height)"
            }
        }
        s.expect(read(6000, 4000) == "6000 x 4000", "an ordinary camera")
        s.expect(read(1e300, 4000) == "too large 1000000 x 4000", "a number no Int holds, got \(read(1e300, 4000))")
        s.expect(read(1e19, 1e19) == "too large 1000000 x 1000000", "both sides")
        s.expect(read(16_385, 10) == "too large 16385 x 10", "one side over")
        s.expect(read(16_000, 16_000) == "too large 16000 x 16000", "too many pixels")
        s.expect(read(.infinity, 10) == "unreadable" && read(.nan, 10) == "unreadable", "not numbers")
        s.expect(read(0, 10) == "unreadable" && read(10, -5) == "unreadable", "nothing there")
    }

    private static func steps(_ s: TestSuite) {
        var steps = LuskoEditFileSteps()
        s.expect(steps.sized(800, 600) == LuskoPixelSize(width: 800, height: 600), "no size asked")
        steps.resize(.share(0.5))
        steps.resize(.share(0.5))
        s.expect(steps.size == .share(0.25) && steps.sized(800, 600) == LuskoPixelSize(width: 200, height: 150), "half of half")
        steps.resize(.longest(400))
        s.expect(steps.sized(800, 600) == LuskoPixelSize(width: 400, height: 300), "the longest side")
        s.expect(steps.sized(600, 800) == LuskoPixelSize(width: 300, height: 400), "whichever it is")
        s.expect(steps.sized(100, 50) == LuskoPixelSize(width: 100, height: 50), "a smaller picture is not blown up")
        steps.resize(.share(0.5))
        s.expect(steps.size == .longest(200), "half of that")
    }

    private static func batch(_ s: TestSuite) {
        let place = Files.folder(), out = Files.folder()
        defer { for folder in [place, out] { try? FileManager.default.removeItem(at: folder) } }
        let one = Files.file(Files.quarters(80, 40), "public.png", at: place.appendingPathComponent("one.png"))
        let two = Files.file(Files.quarters(160, 80), "public.jpeg", at: place.appendingPathComponent("two.jpg"))
        let junk = place.appendingPathComponent("broken.jpg"), note = place.appendingPathComponent("notes.txt")
        try? Data("no".utf8).write(to: junk)
        try? Data("no".utf8).write(to: note)
        let before = [one, two].map(Files.sha)
        var recipe = LuskoEditFileBatch()
        recipe.steps.turns = [.right]
        recipe.steps.size = .share(0.5)
        recipe.format = .png
        var counted: [Int] = []
        let report = recipe.run([one, junk, two, note], folder: { _ in out }, word: "edited", progress: { counted.append($0) })
        s.expect(counted == [1, 2, 3, 4] && !report.cancelled, "progress for every file")
        s.expect(report.saved.map(\.lastPathComponent) == ["one edited.png", "two edited.png"], "two copies, got \(report.saved)")
        s.expect(report.failed == [LuskoEditFileBatch.Failure(name: "broken.jpg", problem: .unreadable),
                                   LuskoEditFileBatch.Failure(name: "notes.txt", problem: .notAPicture)], "and what failed, and why")
        let made = report.saved.compactMap { (try? Data(contentsOf: $0)).flatMap(Files.reopened)?.image }
        s.expect(made.map { "\($0.width)x\($0.height)" } == ["20x40", "40x80"], "turned and halved")
        // RG over BY, turned right, is BR over YG.
        s.expect(made.first.map { letter(color($0, 5, 10)) + letter(color($0, 15, 10)) } == "BR", "turned the right way")
        let again = recipe.run([one], folder: { _ in out }, word: "edited")
        s.expect(again.saved.map(\.lastPathComponent) == ["one edited 2.png"], "a second run writes over nothing")
        let beside = recipe.run([one], folder: { $0.deletingLastPathComponent() }, word: "edited")
        s.expect(beside.saved.first?.deletingLastPathComponent().lastPathComponent == place.lastPathComponent, "beside each file")
        s.expect([one, two].map(Files.sha) == before, "the originals are as they were")

        var dark = LuskoEditFileBatch()
        dark.light.brightness = -0.5
        dark.format = .png
        let grey = Files.file(Files.grey(0.6), "public.png", at: place.appendingPathComponent("grey.png"))
        let lit = dark.run([grey], folder: { _ in out }, word: "edited").saved.first
            .flatMap { (try? Data(contentsOf: $0)).flatMap(Files.reopened)?.image }
        s.expect(lit.map { color($0, 20, 20)[0] < 130 } == true, "the light is applied")
        var small = LuskoEditFileBatch()
        small.limit = .kb500
        let big = Files.file(noise(1200, 900), "public.png", at: place.appendingPathComponent("big.png"))
        let fitted = small.run([big], folder: { _ in out }, word: "edited").saved.first
        let bytes = fitted.flatMap { (try? Data(contentsOf: $0))?.count } ?? .max
        s.expect(fitted?.pathExtension == "jpg" && bytes <= 500_000, "under the limit, got \(bytes)")
        let hole = Files.file(Files.picture(80, 40, alpha: true) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }, "public.png", at: place.appendingPathComponent("hole.png"))
        let kept = LuskoEditFileBatch().run([hole], folder: { _ in out }, word: "edited").saved.first
        s.expect(kept?.pathExtension == "png", "a see-through picture is not filled in")
    }

    private static func stopping(_ s: TestSuite) {
        let place = Files.folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let urls = (1...3).map { Files.file(Files.quarters(), "public.png", at: place.appendingPathComponent("\($0).png")) }
        var done = 0
        let report = LuskoEditFileBatch().run(urls, folder: { _ in place }, word: "edited", isCancelled: { done >= 1 }, progress: { done = $0 })
        s.expect(report.cancelled && report.saved.map(\.lastPathComponent) == ["1 edited.jpg"] && report.failed.isEmpty, "stopped after one")
        let words = LuskoEditFileStrings(language: .de)
        s.expect(words.finished(report) == "1 Kopie gesichert, dann abgebrochen", "said so: \(words.finished(report))")
    }

    private static func problem(_ result: Result<CGImage, LuskoEditFileCombine.Problem>) -> LuskoEditFileCombine.Problem? {
        if case .failure(let problem) = result { return problem }
        return nil
    }

    private static func layouts(_ s: TestSuite) {
        let sizes = [LuskoPixelSize(width: 400, height: 200), LuskoPixelSize(width: 100, height: 100),
                     LuskoPixelSize(width: 200, height: 400)]
        var options = LuskoEditFileCombine(arrangement: .sideBySide, spacing: .large, background: .white)
        // All 100 tall, 10 apart and around.
        let row = options.layout(sizes)
        s.expect(row?.canvas == LuskoPixelSize(width: 390, height: 120), "side by side, got \(String(describing: row?.canvas))")
        s.expect(row?.frames == [CGRect(x: 10, y: 10, width: 200, height: 100), CGRect(x: 220, y: 10, width: 100, height: 100),
                                 CGRect(x: 330, y: 10, width: 50, height: 100)], "each keeps its shape")
        options.arrangement = .stacked
        options.spacing = .none
        let column = options.layout(sizes)
        s.expect(column?.canvas == LuskoPixelSize(width: 100, height: 350), "stacked, all 100 wide")
        s.expect(column?.frames.map(\.minY) == [0, 50, 150], "one under the other")
        options.arrangement = .grid
        let grid = options.layout(sizes)
        s.expect(grid?.canvas == LuskoPixelSize(width: 200, height: 200), "three make two by two")
        s.expect(grid?.frames == [CGRect(x: 0, y: 25, width: 100, height: 50), CGRect(x: 100, y: 0, width: 100, height: 100),
                                  CGRect(x: 25, y: 100, width: 50, height: 100)], "each inside its cell")
        s.expect(options.layout([sizes[0]]) == nil, "one is not several")
        let huge = LuskoEditFileCombine().layout(Array(repeating: LuskoPixelSize(width: 8000, height: 6000), count: 4))
        s.expect(huge.map { $0.canvas.width <= 16_000 && $0.canvas.width * $0.canvas.height <= 50_000_000 } == true,
                 "a very large result is made smaller")
    }

    private static func combined(_ s: TestSuite) {
        let place = Files.folder()
        defer { try? FileManager.default.removeItem(at: place) }
        func block(_ name: String, _ red: CGFloat, _ blue: CGFloat) -> URL {
            Files.file(Files.picture(100, 100) {
                $0.setFillColor(CGColor(srgbRed: red, green: 0, blue: blue, alpha: 1))
                $0.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            }, "public.png", at: place.appendingPathComponent(name))
        }
        let urls = [block("r.png", 1, 0), block("b.png", 0, 1)]
        let before = urls.map(Files.sha)
        var options = LuskoEditFileCombine(arrangement: .sideBySide, spacing: .large, background: .white)
        let image = try? options.combined(urls).get()
        s.expect(image?.width == 230 && image?.height == 120, "both with room around")
        s.expect(image.map { made in [5, 60, 115, 170].map { letter(color(made, $0, 60)) }.joined() } == "WRWB", "in order")
        options.arrangement = .stacked
        options.background = nil
        let clear = try? options.combined(urls).get()
        s.expect(clear.map { letter(color($0, 60, 60)) + letter(color($0, 60, 170)) + letter(color($0, 2, 2)) } == "RB-",
                 "stacked, see-through around")
        s.expect(urls.map(Files.sha) == before, "the files are only read")
        let target = place.appendingPathComponent("r.png")
        let other = place.appendingPathComponent("Combined.png")
        do {
            try LuskoEditFilePlan.write(Data(), of: other, to: target, alsoKeeping: urls)
            s.expect(false, "a picture that went in is not written over")
        } catch {
            s.expect(error as? LuskoEditFilePlan.WriteError == .original, "refused as an original")
        }
        s.expect(urls.map(Files.sha) == before, "still as they were")
        s.expect(problem(options.combined([urls[0], place.appendingPathComponent("gone.png")])) == .unreadable("gone.png"),
                 "the file that cannot be read is named")
    }

    private static func words(_ s: TestSuite) {
        let german = LuskoEditFileStrings(language: .de)
        s.expect(german.name(.mb2) == "Unter 2 MB" && german.name(.kb500) == "Unter 500 KB", "the limits in German")
        s.expect(german.fitted(quality: nil, size: nil) == nil, "nothing to say")
        s.expect(german.fitted(quality: 0.62, size: nil) == "Damit es passt, sinkt die Qualität auf 62 %.", "quality")
        s.expect(LuskoEditFileStrings.english.fitted(quality: 0.5, size: LuskoPixelSize(width: 300, height: 200))
            == "To fit: quality 50%, and smaller: 300 × 200.", "both")
    }
}
