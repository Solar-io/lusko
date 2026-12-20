// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3: generators for the extraction suite's fixtures. Every file is built at test time from
// code (a real PDF with a text layer, a scan with none, Office zips, a geotagged JPEG, a WAV), so no binary
// fixture is committed and each one can be varied to make a test fail on purpose.

import CoreGraphics
import CoreText
import Foundation
import ImageIO

enum LuskoExtractionFixtures {
    // MARK: Pixels

    /// Black text on white, large enough for Vision to read.
    static func textBitmap(_ text: String, size: CGSize = CGSize(width: 1_200, height: 360), fontSize: CGFloat = 96) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        draw(text, in: context, at: CGPoint(x: 40, y: size.height / 2 - fontSize / 3), fontSize: fontSize)
        return context.makeImage()
    }

    static func draw(_ text: String, in context: CGContext, at point: CGPoint, fontSize: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, fontSize, nil),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    static func writeImage(_ image: CGImage, to url: URL, type: String, properties: [CFString: Any]? = nil) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary?)
        CGImageDestinationFinalize(destination)
    }

    // MARK: PDF

    /// A PDF with a real text layer: one string per page.
    static func textPDF(_ dir: URL, _ name: String, pages: [String]) -> URL {
        let url = dir.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return url }
        for text in pages {
            context.beginPDFPage(nil)
            // Wrap long text over several lines so a big budget test has real volume.
            var y: CGFloat = 740
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                draw(String(line), in: context, at: CGPoint(x: 40, y: y), fontSize: 11)
                y -= 14
                if y < 40 { break }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// A PDF that is only a picture of text: no text layer at all.
    static func scanPDF(_ dir: URL, _ name: String, text: String, pages: Int = 1) -> URL {
        let url = dir.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil), let image = textBitmap(text, size: CGSize(width: 1_800, height: 2_300), fontSize: 150) else { return url }
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.draw(image, in: box)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    // MARK: Office

    private static func zip(_ dir: URL, _ name: String, entries: [String: String]) -> URL {
        let stage = dir.appendingPathComponent("stage-" + UUID().uuidString, isDirectory: true)
        for (path, content) in entries {
            let file = stage.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? content.write(to: file, atomically: true, encoding: .utf8)
        }
        let out = dir.appendingPathComponent(name)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = stage
        p.arguments = ["-q", "-r", out.path, "."]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        try? FileManager.default.removeItem(at: stage)
        return out
    }

    static func docx(_ dir: URL, _ name: String, paragraphs: [String]) -> URL {
        let body = paragraphs.map { "<w:p><w:r><w:t>\(xml($0))</w:t></w:r></w:p>" }.joined()
        return zip(dir, name, entries: ["word/document.xml": #"<?xml version="1.0"?><w:document xmlns:w="w"><w:body>"# + body + "</w:body></w:document>"])
    }

    static func xlsx(_ dir: URL, _ name: String, strings: [String]) -> URL {
        let body = strings.map { "<si><t>\(xml($0))</t></si>" }.joined()
        return zip(dir, name, entries: ["xl/sharedStrings.xml": #"<?xml version="1.0"?><sst>"# + body + "</sst>"])
    }

    /// A workbook written the way openpyxl writes one: NO sharedStrings part, text in the sheets as inline strings (`t="inlineStr"`). A cell of
    /// all digits is a number, a cell starting with "=" is a formula whose cached text result follows it (`t="str"`), a cell starting with "#" is a
    /// shared-string reference (`t="s"`, the index follows it), anything else is inline text. `sharedStrings` adds that part when given.
    static func xlsxInline(_ dir: URL, _ name: String, sheets: [[[String]]], sharedStrings: [String]? = nil) -> URL {
        var entries: [String: String] = [:]
        for (i, rows) in sheets.enumerated() {
            let body = rows.enumerated().map { r, cells in
                let cs = cells.enumerated().map { c, cell -> String in
                    let ref = "\(Character(UnicodeScalar(65 + c)!))\(r + 1)"
                    if cell.hasPrefix("=") { return #"<c r="\#(ref)" t="str"><f>A1</f><v>\#(xml(String(cell.dropFirst())))</v></c>"# }
                    if cell.hasPrefix("#") { return #"<c r="\#(ref)" t="s"><v>\#(cell.dropFirst())</v></c>"# }
                    if Int(cell) != nil { return #"<c r="\#(ref)"><v>\#(cell)</v></c>"# }
                    return #"<c r="\#(ref)" t="inlineStr"><is><t>\#(xml(cell))</t></is></c>"#
                }.joined()
                return #"<row r="\#(r + 1)">\#(cs)</row>"#
            }.joined()
            entries["xl/worksheets/sheet\(i + 1).xml"] = #"<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"# + body + "</sheetData></worksheet>"
        }
        if let sharedStrings {
            entries["xl/sharedStrings.xml"] = #"<?xml version="1.0"?><sst>"# + sharedStrings.map { "<si><t>\(xml($0))</t></si>" }.joined() + "</sst>"
        }
        return zip(dir, name, entries: entries)
    }

    static func pptx(_ dir: URL, _ name: String, slides: [String]) -> URL {
        var entries: [String: String] = [:]
        for (i, text) in slides.enumerated() {
            entries["ppt/slides/slide\(i + 1).xml"] = #"<?xml version="1.0"?><p:sld xmlns:a="a" xmlns:p="p"><p:txBody><a:p><a:r><a:t>"# + xml(text) + "</a:t></a:r></a:p></p:txBody></p:sld>"
        }
        return zip(dir, name, entries: entries)
    }

    /// A docx whose document.xml is huge, to prove the 2 MB cap and the time limit hold.
    static func hugeDocx(_ dir: URL, _ name: String, megabytes: Int) -> URL {
        let chunk = String(repeating: "<w:p><w:r><w:t>Filler paragraph number one two three</w:t></w:r></w:p>", count: 1_000)
        let body = String(repeating: chunk, count: megabytes * 1_024 * 1_024 / chunk.utf8.count)
        return zip(dir, name, entries: ["word/document.xml": #"<?xml version="1.0"?><w:document xmlns:w="w"><w:body>"# + body + "</w:body></w:document>"])
    }

    private static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Photos and audio

    static func photo(_ dir: URL, _ name: String, width: Int = 3_000, height: Int = 2_000, south: Bool = false, west: Bool = true) -> URL {
        let url = dir.appendingPathComponent(name)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return url }
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.9, green: 0.8, blue: 0.1, alpha: 1)); context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        guard let image = context.makeImage() else { return url }
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:07:14 09:30:15"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Acme", kCGImagePropertyTIFFModel: "PhotoMaster 3000"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.7749, kCGImagePropertyGPSLatitudeRef: south ? "S" : "N",
                                            kCGImagePropertyGPSLongitude: 122.4194, kCGImagePropertyGPSLongitudeRef: west ? "W" : "E"],
        ]
        writeImage(image, to: url, type: "public.jpeg", properties: properties)
        return url
    }

    // MARK: A valid PNG that claims a huge size and is tiny on disk

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for n in 0..<256 { var c = UInt32(n); for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; table[n] = c }
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    private static func bigEndian(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)] }

    private static func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let t = Array(type.utf8)
        return bigEndian(UInt32(body.count)) + t + body + bigEndian(crc32(t + body))
    }

    /// A VALID 1-bit grayscale PNG of `width` x `height` all black: the pixel data is zeros, so it deflates to a few
    /// kilobytes while the header claims millions of pixels (ImageIO refuses to describe a malformed PNG, so the
    /// fixture has to be well formed to reach the code under test).
    static func hugePNG(_ dir: URL, _ name: String, width: Int, height: Int) -> URL {
        let rowBytes = (width + 7) / 8
        var raw = Data(count: height * (rowBytes + 1))               // filter byte 0 + zero pixels, per row
        var a: UInt32 = 1, b: UInt32 = 0                              // Adler-32 of the raw data (the zlib trailer)
        raw.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            var i = 0
            while i < p.count {
                let end = min(i + 5_552, p.count)
                while i < end { a &+= UInt32(p[i]); b &+= a; i += 1 }
                a %= 65_521; b %= 65_521
            }
        }
        let deflated = (try? (raw as NSData).compressed(using: .zlib)) as Data? ?? Data()
        var zlibStream: [UInt8] = [0x78, 0x01]
        zlibStream += Array(deflated) + bigEndian((b << 16) | a)
        var png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        png += chunk("IHDR", bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + [1, 0, 0, 0, 0])
        png += chunk("IDAT", zlibStream)
        png += chunk("IEND", [])
        let url = dir.appendingPathComponent(name)
        try? Data(png).write(to: url)
        return url
    }

    /// 16-bit mono PCM WAV of silence.
    static func wav(_ dir: URL, _ name: String, seconds: Double, rate: Int = 8_000) -> URL {
        let samples = Int(seconds * Double(rate))
        var data = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + samples * 2); data.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(samples * 2); data.append(Data(count: samples * 2))
        let url = dir.appendingPathComponent(name)
        try? data.write(to: url)
        return url
    }
}

/// Counts what the extractor asks Vision to do, and answers with fixed text.
final class LuskoCountingVision: LuskoVisionPerforming, @unchecked Sendable {
    private let lock = NSLock()
    private var recognised = 0, classified = 0
    let answer: String
    init(answer: String = "") { self.answer = answer }
    func recognizeText(in image: CGImage) -> String { lock.lock(); recognised += 1; lock.unlock(); return answer }
    func classify(_ image: CGImage, limit: Int) -> [String] { lock.lock(); classified += 1; lock.unlock(); return [] }
    var recognizeCalls: Int { lock.lock(); defer { lock.unlock() }; return recognised }
    var classifyCalls: Int { lock.lock(); defer { lock.unlock() }; return classified }
}
