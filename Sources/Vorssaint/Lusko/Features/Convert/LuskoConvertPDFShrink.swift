// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Making a PDF fit a size. Ways that keep the text are tried first; turning pages into pictures happens only when the
// caller says the person agreed to it. Every attempt is compared with the original as it looks on screen, so one that
// loses a logo or a mark is thrown away however small it is.

import CoreGraphics
import Foundation
import PDFKit

enum LuskoConvertPDFShrinkResult: Equatable, Sendable {
    /// Nothing written: the file is within the limit as it is.
    case alreadyFits(bytes: Int)
    /// `rasterized` says the pages are now pictures: no selectable text, links or editable annotations.
    case saved(URL, bytes: Int, rasterized: Bool)
    /// Nothing written. Only pictures of the pages fit, which would be `bytes` long. Ask, then call again with
    /// `allowRasterizing`. `hasText` says there is selectable text to lose.
    case needsRasterizing(bytes: Int, hasText: Bool)
    /// Nothing written. The smallest that could be made is still too big.
    case cannotFit(smallestBytes: Int)
}

extension LuskoConvertPDF {
    /// Dots per inch and JPEG quality, best looking first. Under 72 dpi small print stops being readable.
    private static let rasterSteps: [(dpi: CGFloat, quality: Double)] = [
        (200, 0.8), (150, 0.75), (150, 0.55), (120, 0.55), (100, 0.45), (72, 0.45), (72, 0.25),
    ]

    static func shrink(_ source: URL, toAtMost limit: Int, in folder: URL, word: String,
                       allowRasterizing: Bool = false, progress: (Double) -> Void = { _ in },
                       isCancelled: () -> Bool = { false }) throws -> LuskoConvertPDFShrinkResult {
        let document = try LuskoConvertPDFDocument(source)
        guard document.byteCount > limit else { return .alreadyFits(bytes: document.byteCount) }
        var smallest = document.byteCount

        func save(_ data: Data, rasterized: Bool) throws -> LuskoConvertPDFShrinkResult {
            let url = try LuskoEditFilePlan.writeCopy(data, of: source, to: folder, word: word, fileExtension: "pdf")
            return .saved(url, bytes: data.count, rasterized: rasterized)
        }

        // PDFKit applies these only to a document put together anew, and only when asked for its data.
        let ways: [[PDFDocumentWriteOption: Any]] = [
            [:],
            [.saveImagesAsJPEGOption: true],
            [.optimizeImagesForScreenOption: true],
            [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true],
        ]
        var tried = 0
        func next() throws {
            if isCancelled() { throw LuskoConvertPDFError.cancelled }
            progress(Double(tried) / Double(ways.count + rasterSteps.count))
            tried += 1
        }
        for options in ways {
            try next()
            let kept: Data? = try autoreleasepool {
                let fresh = try LuskoConvertPDFDocument(source)
                let output = try build((0..<fresh.pageCount).map { (fresh, $0, 0) })
                output.documentAttributes = fresh.document.documentAttributes
                return withExtendedLifetime(fresh) { output.dataRepresentation(options: options) }
            }
            guard let data = kept, data.count < document.byteCount, let made = PDFDocument(data: data),
                  sameText(document.document, made), looksSame(document.document, made) else { continue }
            if data.count <= limit { return try save(data, rasterized: false) }
            smallest = min(smallest, data.count)
        }

        for step in rasterSteps {
            try next()
            let pictures: Data? = autoreleasepool {
                rasterized(document.document, dpi: step.dpi, quality: step.quality, isCancelled: isCancelled)
            }
            guard let data = pictures, let made = PDFDocument(data: data), looksSame(document.document, made) else { continue }
            smallest = min(smallest, data.count)
            guard data.count <= limit else { continue }
            guard allowRasterizing else {
                let text = document.pages().contains { $0.hasText }
                return .needsRasterizing(bytes: data.count, hasText: text)
            }
            return try save(data, rasterized: true)
        }
        if isCancelled() { throw LuskoConvertPDFError.cancelled }
        return .cannotFit(smallestBytes: smallest)
    }

    private static func rasterized(_ document: PDFDocument, dpi: CGFloat, quality: Double, isCancelled: () -> Bool) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            return nil
        }
        for index in 0..<document.pageCount {
            let done: Bool = autoreleasepool {
                guard !isCancelled(), let page = document.page(at: index), let image = render(page, scale: dpi / 72),
                      let packed = jpeg(image, quality: quality) else { return false }
                addPage(packed, size: shownSize(page), to: context)
                return true
            }
            guard done else { return nil }
        }
        context.closePDF()
        return data as Data
    }

    private static func sameText(_ a: PDFDocument, _ b: PDFDocument) -> Bool {
        func words(_ document: PDFDocument, _ index: Int) -> [Substring] {
            (document.page(at: index)?.string ?? "").split(whereSeparator: \.isWhitespace)
        }
        return a.pageCount == b.pageCount && (0..<a.pageCount).allSatisfy { words(a, $0) == words(b, $0) }
    }

    /// Whether every page looks the same, judged by the average colour of small squares: blur and JPEG noise average out,
    /// a missing logo, line of text or highlight does not.
    static func looksSame(_ a: PDFDocument, _ b: PDFDocument) -> Bool {
        guard a.pageCount == b.pageCount else { return false }
        return (0..<a.pageCount).allSatisfy { index in
            autoreleasepool {
                guard let first = a.page(at: index), let second = b.page(at: index) else { return false }
                let size = shownSize(first), other = shownSize(second)
                guard abs(size.width - other.width) < 1, abs(size.height - other.height) < 1 else { return false }
                let scale = 800 / max(size.width, size.height, 1)
                guard let x = squares(render(first, scale: scale)), let y = squares(render(second, scale: scale)),
                      x.count == y.count else { return false }
                return zip(x, y).allSatisfy { abs($0 - $1) <= 40 }
            }
        }
    }

    /// Red, green and blue of each 8 by 8 square.
    private static func squares(_ image: CGImage?) -> [Int]? {
        guard let image, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let across = (image.width + 7) / 8, down = (image.height + 7) / 8
        var sums = [Int](repeating: 0, count: across * down * 3)
        var counts = [Int](repeating: 0, count: across * down)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let pixel = y * image.bytesPerRow + x * 4, square = (y / 8) * across + x / 8
                counts[square] += 1
                for channel in 0..<3 { sums[square * 3 + channel] += Int(bytes[pixel + channel]) }
            }
        }
        return sums.indices.map { sums[$0] / counts[$0 / 3] }
    }
}
