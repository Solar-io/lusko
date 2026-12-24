// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's PDF engine, on real PDFs and pictures in a folder of the test's own. Expected values are HARDCODED.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit

enum LuskoConvertPDFTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite, URL) throws -> Void)] = [
            ("testPagesAreListedWithThumbnails", listing),
            ("testPickReorderRotateAndMerge", assembly),
            ("testAnnotationsLinksAndBookmarksSurvive", marks),
            ("testEncryptedAndBrokenFilesAreRefused", refusals),
            ("testPicturesBecomeOnePDF", fromPictures),
            ("testPagesBecomePictures", toPictures),
            ("testShrinkingKeepsTextWhenItCan", shrinkKeepingText),
            ("testShrinkingAsksBeforeLosingText", shrinkAsking),
            ("testAnImpossibleSizeLeavesNothing", shrinkImpossible),
            ("testALostLogoIsNoticed", lostLogo),
            ("testPickingMovingTurningAndUndoOnTheBoard", board),
            ("testUndoAfterEveryPageWasTakenOutKeepsNewFilesApart", undoAfterEmptying),
            ("testPagesLetGoBelowTheLastOneGoToTheEnd", dropBelow),
            ("testClearForgetsFilesStillBeingRead", clearedReads),
            ("testTheBoardSavesThePickedPages", boardSaves),
            ("testTheBoardFitsUnderASize", boardFits),
            ("testTheBoardAsksBeforeLosingText", boardAsks),
            ("testTurnedPagesOfSeveralFilesBecomePictures", boardPictures),
            ("testCancellingLeavesNothing", boardCancels),
            ("testNewFilesNeverLandInAHiddenFolder", hiddenFolders),
            ("testOnlyAPageDragIsTakenForPages", pageDrag),
            ("testAChangedPDFIsNotSavedFrom", changedOnDisk),
            ("testAChangedPDFIsReadAgain", readAgain),
            ("testWhatWasSaidAboutSavingGoesWhenThePagesChange", staleMessage),
        ]
        for (name, body) in cases {
            suite.run("LuskoConvertPDFTests.\(name)") {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("lusko-convert-pdf-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: folder) }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try body(suite, folder)
                } catch {
                    suite.expect(false, "\(name) threw \(error)")
                }
            }
        }
        return cases.count
    }

    private static func pageDrag(_ s: TestSuite, _ folder: URL) throws {
        let page = LuskoConvertPageDrag.provider(UUID()), text = NSItemProvider(object: "words" as NSString)
        let type = LuskoConvertPageDrag.type.identifier
        s.expect(page.hasItemConformingToTypeIdentifier(type), "a page carries its own type")
        s.expect(!page.hasItemConformingToTypeIdentifier("public.plain-text"), "and is not text")
        s.expect(!page.hasItemConformingToTypeIdentifier("public.file-url"), "nor a file")
        s.expect(!text.hasItemConformingToTypeIdentifier(type), "a drag of text is not a page")
    }

    /// Runs the main run loop, where the desk's answers arrive, until `done`.
    private static func wait(_ s: TestSuite, _ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        s.expect(done(), "waited for \(what)")
    }

    private static func changedOnDisk(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two"], folder.appendingPathComponent("a.pdf"))
        var job = LuskoConvertPDFJob(pages: [LuskoConvertPDFPage(source: file, index: 0)], format: .pdf)
        job.stamps[file] = LuskoConvertPDFStamp(file)
        _ = try makePDF(["Three", "Four", "Five"], file)
        s.expect(error { _ = try LuskoConvertPDF.run(job) } == .changed(file), "not saved from a changed file")
        s.expect(names(folder) == ["a.pdf"], "and nothing written")
        try FileManager.default.removeItem(at: file)
        s.expect(error { _ = try LuskoConvertPDF.run(job) } == .unreadable(file), "nor from one that is gone")
    }

    private static func readAgain(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two"], folder.appendingPathComponent("a.pdf"))
        MainActor.assumeIsolated {
            let desk = LuskoConvertPDFDesk()
            desk.add([file]) { s.expect(false, "refused: \($0)") }
            wait(s, "the pages") { desk.board.cards.count == 2 }
            desk.change { $0.turn([$0.cards[1].id], by: 90) }
            desk.change { $0.send([$0.cards[1].id], .before) }
            let before = desk.board.cards.map(\.id)
            desk.refresh()
            s.expect(desk.phase == .idle && desk.board.changedSources() == [], "an unchanged file is left alone")

            _ = try? makePDF(["Three", "Four"], file, logo: true)
            s.expect(desk.board.changedSources() == [file], "the change is seen")
            desk.refresh()
            wait(s, "the second read") { desk.board.changedSources().isEmpty }
            s.expect(desk.board.cards.map(\.index) == [1, 0] && desk.board.cards.map(\.rotation) == [90, 0],
                     "as many pages: order and turns stay")
            s.expect(Set(desk.board.cards.map(\.id)).isDisjoint(with: before), "drawn again")
            s.expect(!desk.board.canUndo, "no way back to the old file's pages")
            s.expect(desk.phase == .failed(LuskoConvertStrings.current.pdfFailure(.changed(file))), "and it is said")

            _ = try? makePDF(["Five", "Six", "Seven"], file)
            var options = LuskoConvertOptions()
            (options.place, options.folder) = (.folder, folder.path)
            desk.save(options)
            wait(s, "the third read") { desk.board.cards.count == 3 }
            s.expect(desk.board.cards.map(\.index) == [0, 1, 2], "another number of pages: they start over")
            s.expect(desk.phase == .failed(LuskoConvertStrings.current.pdfFailure(.changed(file))), "nothing was saved")
            s.expect(names(folder) == ["a.pdf"], "no new file")
        }
    }

    private static func staleMessage(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two"], folder.appendingPathComponent("a.pdf"), art: .lossless)
        MainActor.assumeIsolated {
            let desk = LuskoConvertPDFDesk()
            desk.add([file]) { s.expect(false, "refused: \($0)") }
            wait(s, "the pages") { desk.board.cards.count == 2 }
            var options = LuskoConvertOptions()
            (options.place, options.folder) = (.folder, folder.path)
            @MainActor func saved() -> Bool { if case .saved = desk.phase { return true } else { return false } }
            @MainActor func failed() -> Bool { if case .failed = desk.phase { return true } else { return false } }

            desk.save(options)
            wait(s, "the save", saved)
            desk.change { $0.pickAll() }
            s.expect(saved(), "picking everything changes nothing that would be saved")
            desk.change { $0.turn([$0.cards[0].id], by: 90) }
            s.expect(desk.phase == .idle, "a turned page withdraws Saved, got \(desk.phase)")

            options.megabytes = 0.01
            desk.save(options)
            wait(s, "the question") { if case .asking = desk.phase { return true } else { return failed() } }
            desk.agree()
            wait(s, "cannot fit", failed)
            desk.change { $0.remove([$0.cards[1].id]) }
            s.expect(desk.phase == .idle, "a removed page withdraws cannot fit, got \(desk.phase)")
        }
    }

    // MARK: Fixtures

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private static let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private enum Art { case none, lossless, photo }

    /// A 300 by 400 page per word, each with the word, a red square bottom left and a blue one top right.
    private static func makePDF(_ words: [String], _ url: URL, art: Art = .none, logo: Bool = false) throws -> URL {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for word in words {
            context.beginPDFPage(nil)
            if art != .none {
                var picture = noise(900, 1200)
                if art == .photo { picture = LuskoConvertPDF.jpeg(picture, quality: 1)! }
                context.draw(picture, in: CGRect(x: 0, y: 100, width: 300, height: 250))
            }
            context.setFillColor(red)
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
            context.setFillColor(blue)
            context.fill(CGRect(x: 250, y: 350, width: 50, height: 50))
            if logo { context.fillEllipse(in: CGRect(x: 250, y: 20, width: 20, height: 20)) }
            context.textPosition = CGPoint(x: 70, y: 40)
            let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: word, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
            context.endPDFPage()
        }
        context.closePDF()
        try (data as Data).write(to: url)
        return url
    }

    /// A smooth gradient with a little grain, the same every run: large when stored exactly, small as a JPEG.
    private static func noise(_ width: Int, _ height: Int) -> CGImage {
        var seed: UInt64 = 0x2545F4914F6CDD1D
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                let grain = Int(seed % 24)
                bytes[i] = UInt8(x * 230 / width + grain)
                bytes[i + 1] = UInt8(y * 230 / height + grain)
                bytes[i + 2] = UInt8(100 + grain)
            }
        }
        return bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        }
    }

    /// Red left half, blue right half.
    private static func halves(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(blue)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return context.makeImage()!
    }

    private static func save(_ image: CGImage, _ type: String, _ url: URL,
                             _ properties: [CFString: Any] = [:]) throws -> URL {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        try (data as Data).write(to: url)
        return url
    }

    /// "R", "B", "W" or "?" at a place given as fractions from the top left.
    private static func color(_ image: CGImage, _ x: Double, _ y: Double) -> String {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let px = Int(x * Double(image.width)), py = Int(y * Double(image.height))
            context.draw(image, in: CGRect(x: -px, y: py - image.height + 1, width: image.width, height: image.height))
        }
        switch (bytes[0] > 180, bytes[1] > 180, bytes[2] > 180) {
        case (true, false, false): return "R"
        case (false, false, true): return "B"
        case (true, true, true): return "W"
        default: return "?"
        }
    }

    /// The colours of the corners: top left, top right, bottom left, bottom right.
    private static func corners(_ image: CGImage) -> String {
        color(image, 0.05, 0.05) + color(image, 0.95, 0.05) + color(image, 0.05, 0.95) + color(image, 0.95, 0.95)
    }

    private static func words(_ url: URL) -> [String] {
        guard let document = PDFDocument(url: url) else { return [] }
        return (0..<document.pageCount).map {
            (document.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private static func error(_ body: () throws -> Void) -> LuskoConvertPDFError? {
        do { try body() } catch { return error as? LuskoConvertPDFError }
        return nil
    }

    private static func size(_ url: URL) -> Int { (try? Data(contentsOf: url))?.count ?? -1 }

    // MARK: Cases

    private static func listing(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two"], folder.appendingPathComponent("a.pdf"))
        let document = try LuskoConvertPDFDocument(file)
        let pages = document.pages()
        s.expect(pages.map(\.index) == [0, 1], "two pages listed")
        s.expect(pages.first?.size == CGSize(width: 300, height: 400) && pages.first?.rotation == 0, "size and turn")
        s.expect(pages.allSatisfy(\.hasText), "both have text")
        let upright = try document.thumbnail(0, maxSide: 200)
        s.expect(upright.width == 150 && upright.height == 200, "thumbnail is 150x200, got \(upright.width)x\(upright.height)")
        s.expect(corners(upright) == "WBRW", "upright corners, got \(corners(upright))")
        let turned = try document.thumbnail(0, rotation: 90, maxSide: 200)
        s.expect(turned.width == 200 && turned.height == 150, "turned thumbnail is wide")
        s.expect(corners(turned) == "RWWB", "a clockwise turn, got \(corners(turned))")
        s.expect(document.pages().first?.rotation == 0, "a turned thumbnail does not turn the page")
        s.expect(error { _ = try document.thumbnail(2, maxSide: 100) } == .badPage(file, 2), "no third page")
    }

    private static func assembly(_ s: TestSuite, _ folder: URL) throws {
        let a = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("a.pdf"))
        let b = try makePDF(["Four"], folder.appendingPathComponent("b.pdf"))
        let before = [try Data(contentsOf: a), try Data(contentsOf: b)]
        let chosen = [LuskoConvertPDFPage(source: a, index: 2), LuskoConvertPDFPage(source: b, index: 0, rotation: 90),
                      LuskoConvertPDFPage(source: a, index: 0, rotation: -90), LuskoConvertPDFPage(source: a, index: 2)]
        let made = try LuskoConvertPDF.assemble(chosen, in: folder, word: "pages")
        s.expect(made.lastPathComponent == "a pages.pdf", "named after the first source, got \(made.lastPathComponent)")
        s.expect(words(made) == ["Three", "Four", "One", "Three"], "order, got \(words(made))")
        let result = try LuskoConvertPDFDocument(made)
        s.expect(result.pages().map(\.rotation) == [0, 90, 270, 0], "turns, got \(result.pages().map(\.rotation))")
        s.expect(try corners(result.thumbnail(1, maxSide: 200)) == "RWWB", "the second page is shown turned clockwise")
        s.expect(try corners(result.thumbnail(2, maxSide: 200)) == "BWWR", "the third is turned the other way")

        // A page's own turn is added to, not replaced.
        let again = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: made, index: 1, rotation: 270)],
                                                 in: folder, word: "pages")
        s.expect(try LuskoConvertPDFDocument(again).pages().map(\.rotation) == [0], "90 and 270 make upright")

        let first = try Data(contentsOf: made)
        let second = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: a, index: 1)], in: folder, word: "pages")
        s.expect(second.lastPathComponent == "a pages 3.pdf", "takes a free name, got \(second.lastPathComponent)")
        s.expect(try Data(contentsOf: made) == first, "the earlier result is not replaced")
        s.expect([try Data(contentsOf: a), try Data(contentsOf: b)] == before, "sources are byte identical")

        let files = names(folder)
        s.expect(error { _ = try LuskoConvertPDF.assemble([], in: folder, word: "x") } == .noPages, "no pages")
        s.expect(error {
            _ = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: a, index: 9)], in: folder, word: "x")
        } == .badPage(a, 9), "a page that is not there")
        s.expect(error {
            _ = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: a, index: 0, rotation: 45)], in: folder, word: "x")
        } == .badRotation(45), "half a quarter turn")
        s.expect(!LuskoConvertPDF.fitsInMemory(width: 100_000, height: 100_000)
                 && LuskoConvertPDF.fitsInMemory(width: 12_000, height: 9_000), "an enormous picture is refused, a large photo is not")
        s.expect(names(folder) == files, "refusals write nothing")
    }

    /// Two pages with a filled box, a form field, a link to the second page and a bookmark for it.
    private static func marked(_ url: URL, art: Art = .none) throws -> URL {
        let plain = try makePDF(["One", "Two"], url, art: art)
        // PDFKit only saves new links and bookmarks in a document put together anew.
        let source = PDFDocument(data: try Data(contentsOf: plain))!
        let document = PDFDocument()
        for index in 0..<2 { document.insert(source.page(at: index)!.copy() as! PDFPage, at: index) }
        let first = document.page(at: 0)!, second = document.page(at: 1)!
        let box = PDFAnnotation(bounds: CGRect(x: 120, y: 360, width: 60, height: 30), forType: .square, withProperties: nil)
        box.color = .red
        box.interiorColor = .red
        first.addAnnotation(box)
        let field = PDFAnnotation(bounds: CGRect(x: 60, y: 70, width: 150, height: 24), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "name"
        field.widgetStringValue = "Filled in"
        field.backgroundColor = .yellow
        first.addAnnotation(field)
        let link = PDFAnnotation(bounds: CGRect(x: 70, y: 40, width: 60, height: 24), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: second, at: CGPoint(x: 0, y: 400)))
        first.addAnnotation(link)
        let root = PDFOutline(), bookmark = PDFOutline()
        bookmark.label = "Second"
        bookmark.destination = PDFDestination(page: second, at: CGPoint(x: 0, y: 400))
        root.insertChild(bookmark, at: 0)
        document.outlineRoot = root
        try document.dataRepresentation()!.write(to: url)
        return url
    }

    /// The page the link on `page` and the first bookmark lead to.
    private static func targets(_ url: URL, linkOn page: Int) -> (link: Int?, bookmark: Int?) {
        guard let document = PDFDocument(url: url) else { return (nil, nil) }
        func index(_ destination: PDFDestination?) -> Int? {
            guard let target = destination?.page else { return nil }
            let index = document.index(for: target)
            return index == NSNotFound ? nil : index
        }
        let link = document.page(at: page)?.annotations.first { $0.type == "Link" }
        return (index((link?.action as? PDFActionGoTo)?.destination ?? link?.destination),
                index(document.outlineRoot?.child(at: 0)?.destination))
    }

    private static func marks(_ s: TestSuite, _ folder: URL) throws {
        let file = try marked(folder.appendingPathComponent("m.pdf"))
        let original = PDFDocument(url: file)!
        s.expect(targets(file, linkOn: 0) == (1, 1), "the fixture links to its second page")
        let made = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: file, index: 1),
                                                 LuskoConvertPDFPage(source: file, index: 0)], in: folder, word: "pages")
        let result = PDFDocument(url: made)!
        let kinds = (result.page(at: 1)?.annotations.compactMap(\.type) ?? []).sorted()
        s.expect(kinds == ["Link", "Square", "Widget"], "annotations come along, got \(kinds)")
        s.expect(targets(made, linkOn: 1) == (0, 0), "link and bookmark follow the page, got \(targets(made, linkOn: 1))")
        let shown = try LuskoConvertPDFDocument(made).thumbnail(1, maxSide: 800)
        s.expect(color(shown, 0.5, 0.0625) == "R", "the box is drawn")
        let expected = PDFDocument()
        expected.insert(original.page(at: 1)!.copy() as! PDFPage, at: 0)
        expected.insert(original.page(at: 0)!.copy() as! PDFPage, at: 1)
        s.expect(LuskoConvertPDF.looksSame(expected, result), "pages look as they did, field included")

        let alone = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: file, index: 0)], in: folder, word: "one")
        let left = (PDFDocument(url: alone)?.page(at: 0)?.annotations.compactMap(\.type) ?? []).sorted()
        s.expect(left == ["Square", "Widget"], "a link to a page left out is dropped, got \(left)")
        s.expect(PDFDocument(url: alone)?.outlineRoot == nil, "and so is its bookmark")

        // A link as other programs write one, by name.
        let printed = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = CGContext(consumer: CGDataConsumer(data: printed)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setDestination("two" as CFString, for: CGRect(x: 70, y: 40, width: 60, height: 24))
        context.endPDFPage()
        context.beginPDFPage(nil)
        context.addDestination("two" as CFString, at: CGPoint(x: 0, y: 400))
        context.endPDFPage()
        context.closePDF()
        let linked = folder.appendingPathComponent("named.pdf")
        try (printed as Data).write(to: linked)
        let swapped = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: linked, index: 1),
                                                    LuskoConvertPDFPage(source: linked, index: 0)], in: folder, word: "pages")
        s.expect(targets(swapped, linkOn: 1).link == 0, "a named link follows the page")
    }

    private static func refusals(_ s: TestSuite, _ folder: URL) throws {
        let plain = try makePDF(["Secret"], folder.appendingPathComponent("p.pdf"))
        let locked = folder.appendingPathComponent("locked.pdf")
        let restricted = folder.appendingPathComponent("restricted.pdf")
        let document = PDFDocument(url: plain)!
        s.expect(document.write(to: locked, withOptions: [.userPasswordOption: "u", .ownerPasswordOption: "o"]), "locked")
        s.expect(document.write(to: restricted, withOptions: [.ownerPasswordOption: "o"]), "restricted")
        let junk = folder.appendingPathComponent("junk.pdf")
        try Data("not a pdf".utf8).write(to: junk)
        let files = names(folder)
        for file in [locked, restricted] {
            s.expect(error { _ = try LuskoConvertPDFDocument(file) } == .locked(file), "\(file.lastPathComponent) listing")
            s.expect(error {
                _ = try LuskoConvertPDF.assemble([LuskoConvertPDFPage(source: plain, index: 0),
                                                  LuskoConvertPDFPage(source: file, index: 0)], in: folder, word: "x")
            } == .locked(file), "\(file.lastPathComponent) merging")
            s.expect(error { _ = try LuskoConvertPDF.shrink(file, toAtMost: 10, in: folder, word: "x") } == .locked(file),
                     "\(file.lastPathComponent) shrinking")
            s.expect(error {
                _ = try LuskoConvertPDF.images(from: file, pages: [0], as: .png, in: folder, word: "page")
            } == .locked(file), "\(file.lastPathComponent) to pictures")
        }
        s.expect(error { _ = try LuskoConvertPDFDocument(junk) } == .unreadable(junk), "not a PDF")
        s.expect(error { _ = try LuskoConvertPDF.pdf(fromImages: [junk], in: folder, word: "x") } == .unreadable(junk),
                 "not a picture")
        s.expect(names(folder) == files, "nothing is written")
    }

    private static func fromPictures(_ s: TestSuite, _ folder: URL) throws {
        // 200x100 at 144 dpi is a 100x50 point page. The second says it lies on its side (EXIF 6).
        let png = try save(halves(200, 100), "public.png", folder.appendingPathComponent("a.png"),
                           [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144])
        let turned = try save(halves(120, 80), "public.jpeg", folder.appendingPathComponent("b.jpg"),
                              [kCGImagePropertyOrientation: 6])
        let photo = try save(noise(900, 600), "public.jpeg", folder.appendingPathComponent("c.jpg"),
                             [kCGImageDestinationLossyCompressionQuality: 0.8])
        let before = try [png, turned, photo].map { try Data(contentsOf: $0) }
        let made = try LuskoConvertPDF.pdf(fromImages: [png, turned, photo], in: folder, word: "combined")
        s.expect(made.lastPathComponent == "a combined.pdf", "named after the first, got \(made.lastPathComponent)")
        let document = try LuskoConvertPDFDocument(made)
        let sizes = document.pages().map(\.size)
        s.expect(sizes == [CGSize(width: 100, height: 50), CGSize(width: 80, height: 120), CGSize(width: 900, height: 600)],
                 "page sizes in order, got \(sizes)")
        let first = try document.thumbnail(0, maxSide: 100)
        s.expect(color(first, 0.25, 0.5) + color(first, 0.75, 0.5) == "RB", "the first picture")
        let second = try document.thumbnail(1, maxSide: 120)
        s.expect(color(second, 0.5, 0.25) + color(second, 0.5, 0.75) == "RB", "the EXIF turn is applied")
        s.expect(size(made) < before[2].count + 20_000, "a JPEG goes in as it is, got \(size(made))")
        s.expect(try [png, turned, photo].map { try Data(contentsOf: $0) } == before, "sources are byte identical")
    }

    private static func toPictures(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("a.pdf"))
        let before = try Data(contentsOf: file)
        let pngs = try LuskoConvertPDF.images(from: file, pages: [2, 0], as: .png, dpi: 144, in: folder, word: "page")
        s.expect(pngs.map(\.lastPathComponent) == ["a page 3.png", "a page 1.png"], "names, got \(pngs.map(\.lastPathComponent))")
        for url in pngs {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                s.expect(false, "\(url.lastPathComponent) opens")
                continue
            }
            s.expect(image.width == 600 && image.height == 800, "144 dpi is twice the points")
            s.expect(corners(image) == "WBRW", "the page, got \(corners(image))")
        }
        let jpegs = try LuskoConvertPDF.images(from: file, pages: [0], as: .jpeg, in: folder, word: "page")
        s.expect(jpegs.map(\.lastPathComponent) == ["a page 1.jpg"], "JPEG name")
        let type = jpegs.first.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap(CGImageSourceGetType)
        s.expect(type as String? == "public.jpeg", "is a JPEG")
        let again = try LuskoConvertPDF.images(from: file, pages: [0], as: .jpeg, in: folder, word: "page")
        s.expect(again.map(\.lastPathComponent) == ["a page 1 2.jpg"], "a free name, got \(again.map(\.lastPathComponent))")
        let files = names(folder)
        s.expect(error { _ = try LuskoConvertPDF.images(from: file, pages: [0, 7], as: .png, in: folder, word: "p") }
                 == .badPage(file, 7), "a missing page")
        s.expect(names(folder) == files, "and none of the others is left")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    private static func shrinkKeepingText(_ s: TestSuite, _ folder: URL) throws {
        let file = try marked(folder.appendingPathComponent("big.pdf"), art: .lossless)
        let before = try Data(contentsOf: file)
        s.expect(before.count > 2_000_000, "the fixture is large, got \(before.count)")
        s.expect(try LuskoConvertPDF.shrink(file, toAtMost: before.count, in: folder, word: "small")
                 == .alreadyFits(bytes: before.count), "already small enough")
        s.expect(names(folder) == ["big.pdf"], "and nothing written")

        // No permission to rasterise, so a saved result has kept its text.
        guard case let .saved(url, bytes, rasterized) =
            try LuskoConvertPDF.shrink(file, toAtMost: LuskoConvertPDF.megabyte, in: folder, word: "small") else {
            s.expect(false, "fits 1 MB with its text")
            return
        }
        s.expect(!rasterized && url.lastPathComponent == "big small.pdf", "kept as a PDF with text")
        s.expect(bytes <= 1_000_000 && size(url) == bytes, "within 1 MB, got \(bytes)")
        s.expect(words(url).count == 2 && words(url)[0].contains("One") && words(url)[1] == "Two", "text, got \(words(url))")
        let kinds = (PDFDocument(url: url)?.page(at: 0)?.annotations.compactMap(\.type) ?? []).sorted()
        s.expect(kinds == ["Link", "Square", "Widget"], "annotations survive, got \(kinds)")
        s.expect(targets(url, linkOn: 0) == (1, 1), "link and bookmark survive, got \(targets(url, linkOn: 0))")
        s.expect(LuskoConvertPDF.looksSame(PDFDocument(url: file)!, PDFDocument(url: url)!), "looks the same")
        let page = try LuskoConvertPDFDocument(url).thumbnail(0, maxSide: 800)
        s.expect(color(page, 0.5, 0.0625) + color(page, 0.05, 0.95) == "RR", "box and printed square are there")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    private static func shrinkAsking(_ s: TestSuite, _ folder: URL) throws {
        // Its pictures are already JPEG at full quality, which PDFKit leaves alone.
        let file = try makePDF(["One", "Two"], folder.appendingPathComponent("scan.pdf"), art: .photo, logo: true)
        let before = try Data(contentsOf: file)
        // Less than any way of keeping the text reaches (about 180 KB).
        let limit = 120_000
        s.expect(before.count > 800_000, "the fixture is large, got \(before.count)")
        guard case let .needsRasterizing(estimate, hasText) =
            try LuskoConvertPDF.shrink(file, toAtMost: limit, in: folder, word: "small") else {
            let got = try LuskoConvertPDF.shrink(file, toAtMost: limit, in: folder, word: "small")
            s.expect(false, "asks before losing text, got \(got) from \(before.count)")
            return
        }
        s.expect(hasText && estimate <= limit, "says there is text to lose")
        s.expect(names(folder) == ["scan.pdf"], "nothing written before the answer")
        guard case let .saved(url, bytes, rasterized) = try LuskoConvertPDF.shrink(
            file, toAtMost: limit, in: folder, word: "small", allowRasterizing: true) else {
            s.expect(false, "saves once allowed")
            return
        }
        s.expect(rasterized && bytes == estimate && size(url) == bytes && bytes <= limit, "within the limit, got \(bytes)")
        s.expect(words(url) == ["", ""], "pages are pictures now")
        let document = try LuskoConvertPDFDocument(url)
        s.expect(document.pages().map(\.size) == [CGSize(width: 300, height: 400), CGSize(width: 300, height: 400)],
                 "same page sizes")
        let page = try document.thumbnail(1, maxSide: 800)
        s.expect(corners(page) == "WBRW" && color(page, 260.0 / 300, 370.0 / 400) == "B", "squares and logo are there")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    private static func shrinkImpossible(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One"], folder.appendingPathComponent("a.pdf"), art: .photo)
        let before = try Data(contentsOf: file)
        for allowed in [false, true] {
            let result = try LuskoConvertPDF.shrink(file, toAtMost: 500, in: folder, word: "small", allowRasterizing: allowed)
            guard case let .cannotFit(smallest) = result else {
                s.expect(false, "refused, got \(result)")
                continue
            }
            s.expect(smallest > 500 && smallest < before.count, "says how small it got, \(smallest)")
        }
        s.expect(names(folder) == ["a.pdf"], "nothing is left behind, got \(names(folder))")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    // MARK: The board

    private static let a = URL(fileURLWithPath: "/pages/a.pdf"), b = URL(fileURLWithPath: "/pages/b.pdf")
    private static let sheet = CGSize(width: 300, height: 400)

    /// "a1 a2 b1", with ">" for each quarter turn.
    private static func layout(_ board: LuskoConvertPDFBoard) -> String {
        board.cards.map { card in
            card.source.deletingPathExtension().lastPathComponent + "\(card.index + 1)"
                + String(repeating: ">", count: ((card.rotation / 90) % 4 + 4) % 4)
        }.joined(separator: " ")
    }

    private static func board(_ s: TestSuite, _ folder: URL) throws {
        var board = LuskoConvertPDFBoard()
        board.add(a, sizes: [sheet, sheet, sheet])
        s.expect(layout(board) == "a1 a2 a3" && board.untouched == a && !board.canUndo, "one PDF, as it is")
        s.expect(board.chosen.count == 3, "nothing picked means every page")
        board.add(b, sizes: [sheet, sheet])
        s.expect(layout(board) == "a1 a2 a3 b1 b2" && board.sources == [a, b] && board.untouched == nil, "two PDFs in one")
        let ids = board.cards.map(\.id)

        board.toggle(ids[1])
        board.extend(to: ids[3])
        s.expect(board.chosen.map(\.id) == Array(ids[1...3]), "a click and a shift-click pick what lies between")
        board.toggle(ids[2])
        s.expect(board.chosen.map(\.id) == [ids[1], ids[3]], "a second click lets go")

        board.move(board.picked, .before, ids[0])
        s.expect(layout(board) == "a2 b1 a1 a3 b2", "picked pages move together, got \(layout(board))")
        board.move(board.picked, .after, ids[4])
        s.expect(layout(board) == "a1 a3 b2 a2 b1", "and to the end, got \(layout(board))")
        board.move(board.picked, .after, ids[1])
        s.expect(layout(board) == "a1 a3 b2 a2 b1", "onto one of themselves changes nothing")
        board.step([ids[1], ids[3]], .before)
        s.expect(layout(board) == "a1 a3 a2 b1 b2", "one place earlier, got \(layout(board))")
        board.step([ids[0]], .before)
        s.expect(layout(board) == "a1 a3 a2 b1 b2", "the first page stays first")
        board.step([ids[0]], .after)
        s.expect(layout(board) == "a3 a1 a2 b1 b2", "one place later, got \(layout(board))")
        board.send([ids[4]], .before)
        s.expect(layout(board) == "b2 a3 a1 a2 b1", "straight to the start, got \(layout(board))")

        board.turn([ids[4], ids[0]], by: 90)
        board.turn([ids[0]], by: 90)
        board.turn([ids[2]], by: -90)
        s.expect(layout(board) == "b2> a3>>> a1>> a2 b1", "turned, got \(layout(board))")
        board.remove([ids[4], ids[1]])
        s.expect(layout(board) == "a3>>> a1>> b1" && board.picked == [ids[3]], "taken out, and no longer picked")
        board.undo()
        s.expect(layout(board) == "b2> a3>>> a1>> a2 b1", "undo brings them back, got \(layout(board))")
        for _ in 0..<20 { board.undo() }
        s.expect(layout(board) == "a1 a2 a3" && !board.canUndo && board.untouched == a, "all the way back to the first PDF, whole")

        board.remove([board.cards[1].id])
        board.add(a, sizes: [sheet, sheet, sheet])
        s.expect(layout(board) == "a1 a3 a2", "a PDF added again only brings back what is missing, got \(layout(board))")
        board.add(a, sizes: [sheet, sheet, sheet])
        s.expect(layout(board) == "a1 a3 a2", "and nothing twice")
        board.turn([board.cards[0].id], by: 45)
        s.expect(layout(board) == "a1 a3 a2", "only quarter turns")
        board.pickAll()
        board.remove(board.picked)
        s.expect(board.isEmpty && board.isInUse, "every page out can still be undone")
        board.clear()
        s.expect(board.isEmpty && !board.isInUse, "a cleared board has nothing to undo")
    }

    private static func undoAfterEmptying(_ s: TestSuite, _ folder: URL) throws {
        var board = LuskoConvertPDFBoard()
        board.add(a, sizes: [sheet, sheet])
        board.remove(Set(board.cards.map(\.id)))
        board.add(b, sizes: [sheet])
        s.expect(layout(board) == "b1", "the new file alone, got \(layout(board))")
        board.undo()
        s.expect(layout(board) == "" && board.canUndo, "undo takes the new file off first, got \(layout(board))")
        board.undo()
        s.expect(layout(board) == "a1 a2", "then brings back what was taken out, got \(layout(board))")
    }

    private static func dropBelow(_ s: TestSuite, _ folder: URL) throws {
        var board = LuskoConvertPDFBoard()
        board.add(a, sizes: [sheet, sheet, sheet, sheet])
        let ids = board.cards.map(\.id)
        board.move([ids[0], ids[3]], .after, nil)
        s.expect(layout(board) == "a2 a3 a1 a4", "both go to the end, got \(layout(board))")
    }

    private static func clearedReads(_ s: TestSuite, _ folder: URL) throws {
        var reads = LuskoConvertPDFReads()
        let old = reads.start()
        reads.clear()
        let new = reads.start()
        s.expect(!reads.finish(old) && reads.count == 1, "a read from before Clear is dropped, \(reads.count) pending")
        s.expect(reads.finish(new) && reads.count == 0, "a later one is taken")
    }

    private static func job(_ pages: [LuskoConvertPDFPage], _ format: LuskoConvertPDFFormat = .pdf, limit: Int? = nil,
                            untouched: URL? = nil, to folder: URL) -> LuskoConvertPDFJob {
        LuskoConvertPDFJob(pages: pages, format: format, limit: limit, untouched: untouched, folder: { _ in folder })
    }

    private static func boardSaves(_ s: TestSuite, _ folder: URL) throws {
        let one = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("one.pdf"))
        let two = try makePDF(["Four"], folder.appendingPathComponent("two.pdf"))
        let before = (try Data(contentsOf: one), try Data(contentsOf: two))
        var board = LuskoConvertPDFBoard()
        board.add(one, sizes: [sheet, sheet, sheet])
        board.add(two, sizes: [sheet])
        let ids = board.cards.map(\.id)
        board.send([ids[3]], .before)
        board.turn([ids[2]], by: 90)
        for id in [ids[0], ids[2], ids[3]] { board.toggle(id) }
        guard case let .saved(urls, bytes, rasterized) =
            try LuskoConvertPDF.run(job(board.chosen.map(\.page), untouched: board.untouched, to: folder)) else {
            return s.expect(false, "saves")
        }
        s.expect(urls.map(\.lastPathComponent) == ["two converted.pdf"] && !rasterized, "named after its first page's file")
        s.expect(words(urls[0]) == ["Four", "One", "Three"], "the picked pages in their order, got \(words(urls[0]))")
        s.expect(PDFDocument(url: urls[0])?.page(at: 2)?.rotation == 90 && size(urls[0]) == bytes, "the turn and the size")
        s.expect(try Data(contentsOf: one) == before.0 && Data(contentsOf: two) == before.1, "sources are byte identical")
        s.expect(names(folder) == ["one.pdf", "two converted.pdf", "two.pdf"], "and nothing else, got \(names(folder))")
    }

    private static func boardFits(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("big.pdf"), art: .lossless)
        let before = try Data(contentsOf: file)
        let all = (0...2).map { LuskoConvertPDFPage(source: file, index: $0) }
        s.expect(try LuskoConvertPDF.run(job(all, limit: before.count, untouched: file, to: folder))
                 == .alreadyFits(file, bytes: before.count), "an unchanged PDF that fits needs no copy")
        s.expect(names(folder) == ["big.pdf"], "and gets none")
        var steps: [Double] = []
        guard case let .saved(urls, bytes, rasterized) = try LuskoConvertPDF.run(
            job([all[2], all[0]], limit: 1_000_000, to: folder), progress: { steps.append($0) }) else {
            return s.expect(false, "two pages fit 1 MB with their text")
        }
        s.expect(bytes <= 1_000_000 && size(urls[0]) == bytes && !rasterized, "under 1 MB, got \(bytes)")
        s.expect(words(urls[0]) == ["Three", "One"] && urls[0].lastPathComponent == "big converted.pdf", "the pages asked for")
        s.expect(!steps.isEmpty && steps == steps.sorted() && steps.allSatisfy { (0...1).contains($0) }, "progress only grows")
        // Changed pages that fit as they are still have to be written.
        guard case let .saved(more, _, _) = try LuskoConvertPDF.run(job([all[1]], limit: 50_000_000, to: folder)) else {
            return s.expect(false, "one page fits 50 MB")
        }
        s.expect(more.map(\.lastPathComponent) == ["big converted 2.pdf"] && words(more[0]) == ["Two"], "one page of three")
        guard case let .cannotFit(smallest) = try LuskoConvertPDF.run(job([all[1]], limit: 500, to: folder)) else {
            return s.expect(false, "500 bytes is refused")
        }
        s.expect(smallest > 500, "says how small it got")
        s.expect(names(folder) == ["big converted 2.pdf", "big converted.pdf", "big.pdf"], "nothing else, got \(names(folder))")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    private static func boardAsks(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("scan.pdf"), art: .photo)
        let before = try Data(contentsOf: file)
        var request = job([1, 0].map { LuskoConvertPDFPage(source: file, index: $0) }, limit: 120_000, to: folder)
        guard case let .mustAsk(estimate, hasText) = try LuskoConvertPDF.run(request) else {
            return s.expect(false, "asks before the pages become pictures")
        }
        s.expect(hasText && estimate <= 120_000 && names(folder) == ["scan.pdf"], "nothing is written before the answer")
        request.allowRasterizing = true
        guard case let .saved(urls, bytes, rasterized) = try LuskoConvertPDF.run(request) else {
            return s.expect(false, "saves once agreed")
        }
        s.expect(rasterized && bytes <= 120_000 && size(urls[0]) == bytes, "under the limit, got \(bytes)")
        s.expect(words(urls[0]) == ["", ""], "two pictures")
        s.expect(try Data(contentsOf: file) == before, "source is byte identical")
    }

    private static func boardPictures(_ s: TestSuite, _ folder: URL) throws {
        let one = try makePDF(["One", "Two"], folder.appendingPathComponent("one.pdf"))
        let two = try makePDF(["Three"], folder.appendingPathComponent("two.pdf"))
        var request = job([LuskoConvertPDFPage(source: two, index: 0), LuskoConvertPDFPage(source: one, index: 1, rotation: 90)],
                          .png, limit: 10, to: folder)
        request.pageWord = "Seite"
        guard case let .saved(urls, _, _) = try LuskoConvertPDF.run(request) else { return s.expect(false, "saves") }
        s.expect(urls.map(\.lastPathComponent) == ["two Seite 1.png", "one Seite 2.png"],
                 "each named after its own PDF and page, got \(urls.map(\.lastPathComponent))")
        let shown = urls.map { url in
            CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.map(corners) ?? "-"
        }
        s.expect(shown == ["WBRW", "RWWB"], "the second is turned clockwise, got \(shown)")
    }

    private static func boardCancels(_ s: TestSuite, _ folder: URL) throws {
        let file = try makePDF(["One", "Two", "Three"], folder.appendingPathComponent("a.pdf"), art: .photo)
        let all = (0...2).map { LuskoConvertPDFPage(source: file, index: $0) }
        for format in [LuskoConvertPDFFormat.jpeg, .pdf] {
            var asked = 0
            let got = error {
                _ = try LuskoConvertPDF.run(job(all, format, limit: 500, untouched: file, to: folder), isCancelled: {
                    asked += 1
                    return asked > 2
                })
            }
            s.expect(got == .cancelled, "\(format) stops, got \(String(describing: got))")
            s.expect(names(folder) == ["a.pdf"], "and leaves nothing, got \(names(folder))")
        }
        // Without a size limit the pages are only put together, and that stops too.
        var asked = 0
        let got = error {
            _ = try LuskoConvertPDF.run(job(all, to: folder), isCancelled: {
                asked += 1
                return asked > 2
            })
        }
        s.expect(got == .cancelled, "a plain PDF stops, got \(String(describing: got))")
        s.expect(names(folder) == ["a.pdf"], "and leaves nothing, got \(names(folder))")
    }

    private static func hiddenFolders(_ s: TestSuite, _ folder: URL) throws {
        func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
        let hidden = [url("/Users/me/Library/Application Support/app"), url("/private/tmp/shelf")]
        func place(_ path: String) -> String {
            LuskoConvertPlace.beside(url(path), hidden: hidden, downloads: url("/Users/me/Downloads")).path
        }
        s.expect(place("/Users/me/Documents/a.pdf") == "/Users/me/Documents", "beside the original")
        s.expect(place("/Users/me/Library/Application Support/app/ShelfFiles/1/a.png") == "/Users/me/Downloads",
                 "a picture pasted on the Shelf goes to Downloads")
        s.expect(place("/private/tmp/shelf/a.png") == "/Users/me/Downloads", "so does a temporary one")
        s.expect(place("/Users/me/Library/Application Support/apple/a.png") == "/Users/me/Library/Application Support/apple",
                 "a folder that only starts the same is not hidden")
    }

    private static func lostLogo(_ s: TestSuite, _ folder: URL) throws {
        let with = try makePDF(["One"], folder.appendingPathComponent("a.pdf"), logo: true)
        let without = try makePDF(["One"], folder.appendingPathComponent("b.pdf"))
        s.expect(LuskoConvertPDF.looksSame(PDFDocument(url: with)!, PDFDocument(url: with)!), "a page is like itself")
        s.expect(!LuskoConvertPDF.looksSame(PDFDocument(url: with)!, PDFDocument(url: without)!), "a lost logo is seen")
    }
}
