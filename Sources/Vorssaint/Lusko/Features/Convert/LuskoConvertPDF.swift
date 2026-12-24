// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's PDF engine: what is in a PDF, a new PDF from chosen pages, pictures into a PDF and pages into pictures.
// TEST-LINKED. Sources are only read, and every result is a new file under a free name (`LuskoEditFilePlan.writeCopy`).
// Everything here blocks, so the caller keeps it off the main thread.

import CoreGraphics
import Foundation
import ImageIO
import PDFKit

enum LuskoConvertPDFError: Error, Equatable {
    case unreadable(URL)
    /// Password protected or otherwise encrypted, including a PDF that opens without a password but restricts its use.
    case locked(URL)
    /// Nothing was chosen, or the file has no pages.
    case noPages
    case badPage(URL, Int)
    /// Only whole quarter turns.
    case badRotation(Int)
    case cancelled
    case failed
    /// The file is not the one the pages were read from any more.
    case changed(URL)
}

/// One page of a new PDF. `rotation` is a clockwise turn in degrees on top of the page's own.
struct LuskoConvertPDFPage: Equatable, Sendable {
    var source: URL
    /// Counted from 0.
    var index: Int
    var rotation: Int = 0
}

struct LuskoConvertPDFPageInfo: Equatable, Sendable {
    var index: Int
    /// In points, as the page is shown (turned).
    var size: CGSize
    var rotation: Int
    var hasText: Bool
}

enum LuskoConvertPDFImageFormat: String, CaseIterable, Sendable {
    case jpeg, png

    var file: LuskoEditFileFormat { self == .jpeg ? .jpeg : .png }
}

/// An opened PDF, for listing and thumbnails. Not safe to use from two threads at once.
struct LuskoConvertPDFDocument {
    let url: URL
    let byteCount: Int
    let document: PDFDocument

    init(_ url: URL) throws {
        guard let data = try? Data(contentsOf: url), let document = PDFDocument(data: data) else {
            throw LuskoConvertPDFError.unreadable(url)
        }
        guard !document.isEncrypted, !document.isLocked else { throw LuskoConvertPDFError.locked(url) }
        guard document.pageCount > 0 else { throw LuskoConvertPDFError.noPages }
        self.url = url
        self.byteCount = data.count
        self.document = document
    }

    var pageCount: Int { document.pageCount }

    func page(_ index: Int) throws -> PDFPage {
        guard index >= 0, index < pageCount, let page = document.page(at: index) else {
            throw LuskoConvertPDFError.badPage(url, index)
        }
        return page
    }

    func pages() -> [LuskoConvertPDFPageInfo] {
        (0..<pageCount).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            return LuskoConvertPDFPageInfo(index: index, size: LuskoConvertPDF.shownSize(page), rotation: page.rotation,
                                           hasText: LuskoConvertPDF.hasText(page))
        }
    }

    /// The page on white, its longer side `maxSide` pixels.
    func thumbnail(_ index: Int, rotation: Int = 0, maxSide: Int) throws -> CGImage {
        let page = try LuskoConvertPDF.turned(try self.page(index), by: rotation)
        let size = LuskoConvertPDF.shownSize(page)
        guard let image = LuskoConvertPDF.render(page, scale: CGFloat(maxSide) / max(size.width, size.height, 1)) else {
            throw LuskoConvertPDFError.failed
        }
        return image
    }
}

enum LuskoConvertPDF {
    /// What "1 MB" means for a size limit.
    static let megabyte = 1_000_000
    /// No side of a rendered page is longer, whatever the page claims.
    private static let largestSide: CGFloat = 10_000
    /// The largest page a PDF reader has to accept, in points.
    private static let largestPage: CGFloat = 14_400

    // MARK: A new PDF from chosen pages

    /// Pick, reorder, delete, rotate and merge: the new PDF holds exactly these pages in this order. It is named after the
    /// first page's file with `word` added, in `folder`. Annotations, links and bookmarks between kept pages come along.
    static func assemble(_ pages: [LuskoConvertPDFPage], in folder: URL, word: String,
                         isCancelled: () -> Bool = { false }) throws -> URL {
        guard let first = pages.first else { throw LuskoConvertPDFError.noPages }
        var opened: [URL: LuskoConvertPDFDocument] = [:]
        let chosen = try pages.map { spec in
            let document = try opened[spec.source] ?? LuskoConvertPDFDocument(spec.source)
            opened[spec.source] = document
            return (document: document, index: spec.index, rotation: spec.rotation)
        }
        // The opened files must outlive the writing: a copied page still reads from them.
        return try withExtendedLifetime(opened) {
            let output = try build(chosen, isCancelled: isCancelled)
            guard let data = output.dataRepresentation() else { throw LuskoConvertPDFError.failed }
            // Putting a large PDF into bytes takes a while; a Cancel during it still writes nothing.
            if isCancelled() { throw LuskoConvertPDFError.cancelled }
            return try LuskoEditFilePlan.writeCopy(data, of: first.source, to: folder, word: word, fileExtension: "pdf")
        }
    }

    static func build(_ chosen: [(document: LuskoConvertPDFDocument, index: Int, rotation: Int)],
                      isCancelled: () -> Bool = { false }) throws -> PDFDocument {
        let output = PDFDocument()
        /// Where each source page landed, the first time it was chosen.
        var places: [ObjectIdentifier: [Int: Int]] = [:]
        for (position, item) in chosen.enumerated() {
            if isCancelled() { throw LuskoConvertPDFError.cancelled }
            let page = try turned(try item.document.page(item.index), by: item.rotation)
            output.insert(page, at: position)
            let key = ObjectIdentifier(item.document.document)
            if places[key]?[item.index] == nil { places[key, default: [:]][item.index] = position }
        }
        relink(chosen, in: output, places: places)
        return output
    }

    static func turned(_ page: PDFPage, by rotation: Int) throws -> PDFPage {
        guard rotation % 90 == 0 else { throw LuskoConvertPDFError.badRotation(rotation) }
        guard let copy = page.copy() as? PDFPage else { throw LuskoConvertPDFError.failed }
        copy.rotation = ((page.rotation + rotation) % 360 + 360) % 360
        return copy
    }

    /// Copied links and bookmarks still point into the files they came from. Points them at the new pages, and drops those
    /// whose page was left out.
    private static func relink(_ chosen: [(document: LuskoConvertPDFDocument, index: Int, rotation: Int)],
                               in output: PDFDocument, places: [ObjectIdentifier: [Int: Int]]) {
        func moved(_ destination: PDFDestination, of source: PDFDocument) -> PDFDestination? {
            guard let page = destination.page else { return nil }
            let index = source.index(for: page)
            guard index != NSNotFound, let place = places[ObjectIdentifier(source)]?[index],
                  let target = output.page(at: place) else { return nil }
            return PDFDestination(page: target, at: destination.point)
        }
        for (position, item) in chosen.enumerated() {
            guard let old = item.document.document.page(at: item.index), let new = output.page(at: position),
                  old.annotations.count == new.annotations.count else { continue }
            for (before, after) in zip(old.annotations, new.annotations) where before.type == "Link" {
                guard let destination = (before.action as? PDFActionGoTo)?.destination ?? before.destination else { continue }
                if let target = moved(destination, of: item.document.document) {
                    after.action = PDFActionGoTo(destination: target)
                } else {
                    new.removeAnnotation(after)
                }
            }
        }
        func copy(_ outline: PDFOutline, of source: PDFDocument) -> PDFOutline? {
            let result = PDFOutline()
            result.label = outline.label
            for index in 0..<outline.numberOfChildren {
                if let child = outline.child(at: index), let kept = copy(child, of: source) {
                    result.insertChild(kept, at: result.numberOfChildren)
                }
            }
            let target = (outline.destination ?? (outline.action as? PDFActionGoTo)?.destination)
                .flatMap { moved($0, of: source) }
            if let target { result.destination = target } else if result.numberOfChildren == 0 { return nil }
            result.isOpen = outline.isOpen
            return result
        }
        let root = PDFOutline()
        var seen: Set<ObjectIdentifier> = []
        for item in chosen where seen.insert(ObjectIdentifier(item.document.document)).inserted {
            guard let outline = item.document.document.outlineRoot else { continue }
            for index in 0..<outline.numberOfChildren {
                if let child = outline.child(at: index), let kept = copy(child, of: item.document.document) {
                    root.insertChild(kept, at: root.numberOfChildren)
                }
            }
        }
        if root.numberOfChildren > 0 { output.outlineRoot = root }
    }

    // MARK: Pictures into a PDF

    /// One page a picture, in this order (every page of a multi-page TIFF). A page is as large as the picture at its own
    /// resolution, 72 dpi if it names none. JPEG files go in as they are.
    static func pdf(fromImages images: [URL], in folder: URL, word: String) throws -> URL {
        guard let first = images.first else { throw LuskoConvertPDFError.noPages }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw LuskoConvertPDFError.failed
        }
        for url in images {
            guard let file = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(file as CFData, nil),
                  let type = CGImageSourceGetType(source) as String? else { throw LuskoConvertPDFError.unreadable(url) }
            let count = type == "public.tiff" ? CGImageSourceGetCount(source) : min(CGImageSourceGetCount(source), 1)
            guard count > 0 else { throw LuskoConvertPDFError.unreadable(url) }
            for index in 0..<count {
                try autoreleasepool {
                    guard let (image, size) = picture(source, index: index, type: type, file: file) else {
                        throw LuskoConvertPDFError.unreadable(url)
                    }
                    addPage(image, size: size, to: context)
                }
            }
        }
        context.closePDF()
        return try LuskoEditFilePlan.writeCopy(data as Data, of: first, to: folder, word: word, fileExtension: "pdf")
    }

    /// A small file can name an enormous picture; nothing this large is decoded. Well past any camera or scanner page.
    static func fitsInMemory(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 250_000_000 / height
    }

    /// The picture the right way up, and the page it needs in points.
    private static func picture(_ source: CGImageSource, index: Int, type: String, file: Data) -> (CGImage, CGSize)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              fitsInMemory(width: width, height: height) else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        func dpi(_ key: CFString) -> CGFloat {
            let value = properties[key] as? Double ?? 0
            return value >= 1 ? CGFloat(value) : 72
        }
        var size = CGSize(width: CGFloat(width) * 72 / dpi(kCGImagePropertyDPIWidth),
                          height: CGFloat(height) * 72 / dpi(kCGImagePropertyDPIHeight))
        if orientation >= 5 { size = CGSize(width: size.height, height: size.width) }
        let shrink = min(1, largestPage / max(size.width, size.height, 1))
        size = CGSize(width: size.width * shrink, height: size.height * shrink)

        if type == "public.jpeg", orientation == 1, let provider = CGDataProvider(data: file as CFData),
           let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) {
            return (image, size)
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        guard var image = orientation == 1
            ? CGImageSourceCreateImageAtIndex(source, index, nil)
            : CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        // Photos that were already lossy stay lossy, or one page would be many times the file it came from.
        let lossy = ["public.jpeg", "public.heic", "public.heif", "public.avif"].contains(type)
        if lossy, [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), let packed = jpeg(image, quality: 0.9) {
            image = packed
        }
        return (image, size)
    }

    /// The picture as a JPEG that a PDF takes in unchanged.
    static func jpeg(_ image: CGImage, quality: Double) -> CGImage? {
        guard let data = LuskoEditFilePicture.data(image, as: .jpeg, quality: quality, dpi: nil),
              let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func addPage(_ image: CGImage, size: CGSize, to context: CGContext) {
        var box = CGRect(origin: .zero, size: size)
        let info = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
        context.beginPDFPage(info as CFDictionary)
        context.draw(image, in: box)
        context.endPDFPage()
    }

    // MARK: Pages into pictures

    /// One picture a chosen page, named after the PDF with `word` and the page number ("Scan page 3.jpg"). All of them are
    /// written or none is left.
    static func images(from source: URL, pages: [Int], as format: LuskoConvertPDFImageFormat, dpi: Double = 150,
                       quality: Double = 0.9, in folder: URL, word: String) throws -> [URL] {
        try images(of: pages.map { LuskoConvertPDFPage(source: source, index: $0) }, as: format, dpi: dpi, quality: quality,
                   in: { _ in folder }, word: word)
    }

    /// The same for pages of several PDFs, turned as asked. `folder` answers where the pictures of a PDF go.
    static func images(of pages: [LuskoConvertPDFPage], as format: LuskoConvertPDFImageFormat, dpi: Double = 150,
                       quality: Double = 0.9, in folder: (URL) -> URL, word: String,
                       progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws -> [URL] {
        guard !pages.isEmpty, dpi > 0 else { throw LuskoConvertPDFError.noPages }
        var opened: [URL: LuskoConvertPDFDocument] = [:]
        let chosen = try pages.map { spec in
            let document = try opened[spec.source] ?? LuskoConvertPDFDocument(spec.source)
            opened[spec.source] = document
            return (spec: spec, page: try turned(try document.page(spec.index), by: spec.rotation))
        }
        var written: [URL] = []
        do {
            // The opened files must outlive the drawing: a copied page still reads from them.
            try withExtendedLifetime(opened) {
                for (done, item) in chosen.enumerated() {
                    if isCancelled() { throw LuskoConvertPDFError.cancelled }
                    try autoreleasepool {
                        guard let image = render(item.page, scale: CGFloat(dpi) / 72),
                              let data = LuskoEditFilePicture.data(image, as: format.file, quality: quality, dpi: dpi) else {
                            throw LuskoConvertPDFError.failed
                        }
                        written.append(try LuskoEditFilePlan.writeCopy(data, of: item.spec.source, to: folder(item.spec.source),
                                                                       word: "\(word) \(item.spec.index + 1)",
                                                                       fileExtension: format.file.fileExtension))
                    }
                    progress(Double(done + 1) / Double(chosen.count))
                }
            }
        } catch {
            for url in written { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        return written
    }

    // MARK: Looking at a page

    static func shownSize(_ page: PDFPage) -> CGSize {
        let size = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    static func hasText(_ page: PDFPage) -> Bool {
        !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The page as it is shown, annotations included, on white.
    static func render(_ page: PDFPage, scale: CGFloat) -> CGImage? {
        let size = shownSize(page)
        let scale = min(scale, largestSide / max(size.width, size.height, 1))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }
}
