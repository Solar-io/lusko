// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A file's own facts for deep read (docs/lusko/WPN-FILER-REBUILD.md §0.9 "Dates and properties", "Unknown binary"): the dates the file system
// keeps, a picture's EXIF, IPTC and GPS, a PDF's info dictionary, an Office file's `docProps/core.xml`, a media file's tags, and the printable
// strings in the front of a file nobody can read. TEST-LINKED: Foundation, ImageIO, PDFKit.
//
// Each is a list of `label: value` facts. They become one DATA block, and every value goes through `FilerOutbound.check` with the rest.
// Reading a property never opens more than the property: Office files are read through `unzip -p` for the one XML part, bounded.

import Foundation
import ImageIO
import PDFKit

struct FilerFact: Equatable, Sendable {
    var label: String
    var value: String

    static func lines(_ facts: [FilerFact]) -> String { facts.map { "\($0.label): \($0.value)" }.joined(separator: "\n") }
}

enum FilerProperties {
    static func iso(_ date: Date) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format.string(from: date)
    }

    // MARK: file system

    /// Created, modified and added, from the file system. `added` is when it arrived in its folder.
    static func fileDates(path: String) -> [FilerFact] {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]) else { return [] }
        var out: [FilerFact] = []
        if let date = values.creationDate { out.append(FilerFact(label: "File created", value: iso(date))) }
        if let date = values.contentModificationDate { out.append(FilerFact(label: "File modified", value: iso(date))) }
        if let date = values.addedToDirectoryDate { out.append(FilerFact(label: "File added to its folder", value: iso(date))) }
        return out
    }

    // MARK: pictures

    private static func string(_ value: Any?) -> String? {
        if let s = value as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        if let n = value as? NSNumber { return n.stringValue }
        if let list = value as? [Any] { let parts = list.compactMap { string($0) }; return parts.isEmpty ? nil : parts.joined(separator: ", ") }
        return nil
    }

    /// The picture's own properties as facts. GPS only with `sendLocation`.
    static func pictureFacts(url: URL, sendLocation: Bool) -> [FilerFact] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [] }
        var out: [FilerFact] = []
        func add(_ label: String, _ value: Any?) { if let text = string(value) { out.append(FilerFact(label: label, value: text)) } }
        if let w = props[kCGImagePropertyPixelWidth], let h = props[kCGImagePropertyPixelHeight], let ws = string(w), let hs = string(h) { out.append(FilerFact(label: "Size in pixels", value: "\(ws) x \(hs)")) }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            add("Camera make", tiff[kCGImagePropertyTIFFMake]); add("Camera model", tiff[kCGImagePropertyTIFFModel]); add("Software", tiff[kCGImagePropertyTIFFSoftware])
            add("Picture date", tiff[kCGImagePropertyTIFFDateTime]); add("Artist", tiff[kCGImagePropertyTIFFArtist]); add("Copyright", tiff[kCGImagePropertyTIFFCopyright])
            add("Description", tiff[kCGImagePropertyTIFFImageDescription])
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            add("Photo taken", exif[kCGImagePropertyExifDateTimeOriginal]); add("Photo digitized", exif[kCGImagePropertyExifDateTimeDigitized])
            add("Lens", exif[kCGImagePropertyExifLensModel])
        }
        if let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            add("Caption", iptc[kCGImagePropertyIPTCCaptionAbstract]); add("Title", iptc[kCGImagePropertyIPTCObjectName]); add("Keywords", iptc[kCGImagePropertyIPTCKeywords])
            add("City", iptc[kCGImagePropertyIPTCContentLocationName]); add("Country", iptc[kCGImagePropertyIPTCCountryPrimaryLocationName])
        }
        if sendLocation, let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            let signedLat = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -lat : lat
            let signedLon = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lon : lon
            out.append(FilerFact(label: "GPS", value: String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"), signedLat, signedLon)))
            add("GPS altitude", gps[kCGImagePropertyGPSAltitude])
        }
        return out
    }

    // MARK: PDF

    static func pdfFacts(_ document: PDFDocument) -> [FilerFact] {
        var out: [FilerFact] = [FilerFact(label: "Pages", value: String(document.pageCount))]
        let attributes = document.documentAttributes ?? [:]
        func add(_ label: String, _ key: AnyHashable) { if let text = string(attributes[key]) { out.append(FilerFact(label: label, value: text)) } }
        add("PDF title", PDFDocumentAttribute.titleAttribute); add("PDF author", PDFDocumentAttribute.authorAttribute)
        add("PDF subject", PDFDocumentAttribute.subjectAttribute); add("PDF keywords", PDFDocumentAttribute.keywordsAttribute)
        add("PDF creator", PDFDocumentAttribute.creatorAttribute)
        if let date = attributes[PDFDocumentAttribute.creationDateAttribute] as? Date { out.append(FilerFact(label: "PDF created", value: iso(date))) }
        if let date = attributes[PDFDocumentAttribute.modificationDateAttribute] as? Date { out.append(FilerFact(label: "PDF modified", value: iso(date))) }
        return out
    }

    // MARK: Office

    private static let coreLabels: [(String, String)] = [
        ("dc:title", "Document title"), ("dc:subject", "Document subject"), ("dc:creator", "Document author"), ("cp:keywords", "Document keywords"),
        ("dc:description", "Document description"), ("cp:lastModifiedBy", "Last modified by"), ("dcterms:created", "Document created"),
        ("dcterms:modified", "Document modified"),
    ]

    /// The facts in an Office file's `docProps/core.xml`, in a fixed order.
    static func officeFacts(coreXML data: Data) -> [FilerFact] {
        let parser = XMLParser(data: data)
        let collector = CoreCollector()
        parser.delegate = collector
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return coreLabels.compactMap { key, label in
            guard let value = collector.values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return FilerFact(label: label, value: String(value.prefix(1_000)))
        }
    }

    static func officeFacts(url: URL, timeout: TimeInterval = 10) -> [FilerFact] {
        let run = BoundedProcessRunner.run("/usr/bin/unzip", ["-p", url.path, "docProps/core.xml"], timeout: timeout, maxOutputBytes: 256 * 1_024)
        guard run.status == 0, !run.timedOut, !run.output.isEmpty else { return [] }
        return officeFacts(coreXML: run.output)
    }

    private final class CoreCollector: NSObject, XMLParserDelegate {
        var values: [String: String] = [:]
        private var current: String?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) { current = name }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if let current { values[current, default: ""] += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { current = nil }
    }

    // MARK: media

    static func mediaFacts(_ media: LuskoMediaMetadata) -> [FilerFact] {
        var out: [FilerFact] = []
        for (label, value) in [("Title", media.title), ("Artist", media.artist), ("Album", media.album)] { if let value, !value.isEmpty { out.append(FilerFact(label: label, value: value)) } }
        if let date = media.created { out.append(FilerFact(label: "Media created", value: iso(date))) }
        if let duration = media.duration { out.append(FilerFact(label: "Duration", value: "\(LuskoTextBudget.wholeSeconds(duration)) seconds")) }
        return out
    }

    // MARK: unknown binary

    /// Runs of printable ASCII (at least `minimum` long) from the first `bytes` bytes of a file, one per line, like `strings`. Empty when
    /// the front of the file holds none. A binary STL's title sits in its header this way.
    static func headerStrings(path: String, bytes: Int, minimum: Int = 5) -> String {
        guard bytes > 0, let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: bytes)) ?? Data()
        return printableRuns(data, minimum: minimum).joined(separator: "\n")
    }

    static func printableRuns(_ data: Data, minimum: Int) -> [String] {
        var runs: [String] = []
        var current: [UInt8] = []
        func flush() { if current.count >= minimum { runs.append(String(decoding: current, as: UTF8.self)) }; current.removeAll(keepingCapacity: true) }
        for byte in data {
            if byte >= 0x20 && byte < 0x7F { current.append(byte) } else { flush() }
        }
        flush()
        return runs
    }
}
