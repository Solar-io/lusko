// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1). PDF text from the first pages. A PDF whose
// text layer is thin (under 200 non-space characters on those pages) is a scan: its pages are rendered at
// 150 dpi and OCRed on this Mac. Rendering uses CoreGraphics' CGPDFDocument, so no AppKit image types are
// needed. Test-linked.

import CoreGraphics
import Foundation
import PDFKit

struct LuskoPDFResult: Equatable, Sendable {
    var text = ""
    var ocrText = ""
    var pagesRead = 0
    var truncated = false
    var notes: [String] = []
}

enum LuskoPDFExtractor {
    static func nonSpaceCount(_ text: String) -> Int { text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count }

    static func extract(_ url: URL, options: LuskoExtractionOptions, vision: LuskoVisionPerforming) -> LuskoPDFResult {
        var result = LuskoPDFResult()
        guard let document = PDFDocument(url: url) else { result.notes.append("The PDF could not be opened."); return result }
        if document.isLocked { result.notes.append("The PDF is password protected, so only its name is used."); return result }
        let pages = min(document.pageCount, options.pdfPages)
        result.pagesRead = pages
        var layer = ""
        // How much REAL text the layer holds: a line that already stood on an earlier page (a watermark or a running header such as
        // "OceanofPDF.com" on every page) is counted once, not once a page, so it cannot make a thin start look like enough.
        var earlier = Set<String>()
        var realCharacters = 0
        var realBytes = 0
        func absorb(_ pageText: String) {
            layer += pageText + "\n"
            var onThisPage = Set<String>()
            for line in pageText.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                onThisPage.insert(trimmed)
                if earlier.contains(trimmed) { continue }
                realCharacters += nonSpaceCount(trimmed)
                realBytes += trimmed.utf8.count + 1
            }
            earlier.formUnion(onThisPage)
        }
        for index in 0..<pages { absorb(document.page(at: index)?.string ?? "") }
        // A thin start (a cover, a watermark, a title page) is not a scan if the text layer starts later: keep reading pages until the text
        // budget is filled or the page cap is reached. This is still inside the one bounded job `LuskoExtractor` starts.
        if realCharacters < options.pdfMinCharacters, document.pageCount > pages {
            let last = min(document.pageCount, max(pages, options.pdfMaxPages))
            var index = pages
            while index < last, realBytes < options.maxTextBytes {
                absorb(document.page(at: index)?.string ?? "")
                index += 1
            }
            result.pagesRead = index
        }
        let layerCut = LuskoTextBudget.cut(layer.trimmingCharacters(in: .whitespacesAndNewlines), toBytes: options.maxTextBytes)
        result.text = layerCut.text
        result.truncated = layerCut.truncated
        guard realCharacters < options.pdfMinCharacters, pages > 0 else { return result }
        result.pagesRead = pages

        // A scan: OCR the rendered pages. The whole extraction (open, text layer, render, OCR) runs inside ONE bounded
        // job started by `LuskoExtractor`, so nothing here is outside the time budget.
        var all: [String] = []
        if let pdf = CGPDFDocument(url as CFURL) {
            for number in 1...max(1, pages) {
                guard let page = pdf.page(at: number), let image = render(page, dpi: options.pdfRenderDPI) else { continue }
                let text = vision.recognizeText(in: image)
                if !text.isEmpty { all.append(text) }
                if all.joined(separator: "\n\n").utf8.count >= options.maxTextBytes { break }
            }
        }
        let recognised = all.joined(separator: "\n\n")
        let ocrCut = LuskoTextBudget.cut(recognised, toBytes: options.maxTextBytes)
        result.ocrText = ocrCut.text
        result.truncated = result.truncated || ocrCut.truncated
        if result.ocrText.isEmpty && result.text.isEmpty { result.notes.append("The PDF has no text layer and no text could be recognised.") }
        return result
    }

    /// One page drawn onto white at `dpi` (PDF points are 1/72 inch), at most 4,000 pixels on the long side.
    static func render(_ page: CGPDFPage, dpi: Double) -> CGImage? {
        let box = page.getBoxRect(.mediaBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }   // the media box comes from the file
        var scale = dpi / 72.0
        let longest = max(box.width, box.height) * scale
        if longest > 4_000 { scale *= 4_000 / longest }
        let width = Int((box.width * scale).rounded()), height = Int((box.height * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
