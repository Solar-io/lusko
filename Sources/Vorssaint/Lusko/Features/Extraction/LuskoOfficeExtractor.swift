// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1). Text from docx, xlsx and pptx. The file is a
// zip; ONLY the named XML entries are read, through `/usr/bin/unzip -p` run by BoundedProcessRunner with a
// 10 s limit and a 2 MB output cap (which also stops a zip bomb: unzip is killed when the cap is hit by time,
// and nothing past the cap is kept). The XML is parsed with XMLParser and only text nodes are used.
// Test-linked.

import Foundation

enum LuskoOfficeExtractor {
    static let timeout: TimeInterval = 10
    static let maxXMLBytes = 2 * 1_024 * 1_024
    /// All the XML read from ONE workbook, whatever its sheets hold (sheet parts are read after the shared strings, each under `maxXMLBytes`).
    static let maxWorkbookXMLBytes = 8 * 1_024 * 1_024
    /// Sheets read at most.
    static let maxSheets = 64

    static func kind(forExtension ext: String) -> [String]? {
        switch ext.lowercased() {
        case "docx": return ["word/document.xml"]
        case "xlsx": return ["xl/sharedStrings.xml"]
        case "pptx": return nil   // slides are numbered; see `entries`
        default: return nil
        }
    }

    static func isOffice(_ ext: String) -> Bool { ["docx", "xlsx", "pptx"].contains(ext.lowercased()) }

    static func entries(forExtension ext: String, slides: Int) -> [String] {
        switch ext.lowercased() {
        case "docx": return ["word/document.xml"]
        case "xlsx": return ["xl/sharedStrings.xml"]
        case "pptx": return (1...max(1, slides)).map { "ppt/slides/slide\($0).xml" }
        default: return []
        }
    }

    static func extract(_ url: URL, options: LuskoExtractionOptions) -> (text: String, truncated: Bool, notes: [String]) {
        var pieces: [String] = []
        var notes: [String] = []
        var xmlRead = 0
        var entryNames = entries(forExtension: url.pathExtension, slides: options.officeSlides)
        // A workbook keeps its text in the sheets as well as in the shared strings: a writer such as openpyxl puts it ONLY in the sheets, as
        // inline strings. The sheets come after the shared strings, in sheet order, and all of them together are read under a total cap.
        let isWorkbook = url.pathExtension.lowercased() == "xlsx"
        if isWorkbook { entryNames += sheetEntries(in: url) }
        for entry in entryNames {
            let sheet = entry.hasPrefix(sheetPrefix)
            if sheet, xmlRead >= maxWorkbookXMLBytes { break }
            let run = BoundedProcessRunner.run("/usr/bin/unzip", ["-p", url.path, entry], timeout: timeout, maxOutputBytes: maxXMLBytes)
            if run.timedOut { notes.append("Reading \(entry) took too long."); break }
            // unzip exits non-zero when an entry is missing (a deck with fewer slides): not an error for slides.
            guard run.status == 0, !run.output.isEmpty else { continue }
            xmlRead += run.output.count
            let text = plainText(fromXML: run.output)
            if !text.isEmpty { pieces.append(text) }
            if pieces.joined(separator: "\n\n").utf8.count >= options.maxTextBytes { break }
        }
        let joined = pieces.joined(separator: "\n\n")
        let cut = LuskoTextBudget.cut(joined, toBytes: options.maxTextBytes)
        if cut.text.isEmpty { notes.append("No text was found in this Office file.") }
        return (cut.text, cut.truncated, notes)
    }

    static let sheetPrefix = "xl/worksheets/sheet"

    /// The worksheet parts of a workbook (`xl/worksheets/sheetN.xml`) in sheet-number order, at most `maxSheets`. The names come from the zip's
    /// own listing (`unzip -Z1`, output capped), never from the sheets' content, and only names of exactly that shape are used.
    static func sheetEntries(in url: URL) -> [String] {
        let run = BoundedProcessRunner.run("/usr/bin/unzip", ["-Z1", url.path], timeout: timeout, maxOutputBytes: 512 * 1_024)
        guard !run.timedOut, run.status == 0 else { return [] }
        var numbered: [(number: Int, name: String)] = []
        for line in String(decoding: run.output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let name = String(line)
            guard name.hasPrefix(sheetPrefix), name.hasSuffix(".xml") else { continue }
            let digits = name.dropFirst(sheetPrefix.count).dropLast(4)
            guard !digits.isEmpty, digits.count <= 6, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), let number = Int(digits) else { continue }
            numbered.append((number, name))
        }
        return numbered.sorted { $0.number < $1.number }.prefix(maxSheets).map(\.name)
    }

    /// The text nodes of an OOXML part: `w:t` (Word), `a:t` (PowerPoint) and `t` (Excel shared strings and inline strings), and the cached
    /// text of a formula cell (`t="str"`). Paragraphs, shared strings and table rows end a line; the cells of a row are joined with " | ".
    /// The number in a shared-string cell (`t="s"`) is an index, not text, and numbers are left out.
    static func plainText(fromXML data: Data) -> String {
        let parser = XMLParser(data: data)
        let collector = Collector()
        parser.delegate = collector
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        return collector.output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private final class Collector: NSObject, XMLParserDelegate {
        var output = ""
        private var inText = false
        // A worksheet cell (`c`): its text is held until the cell ends, so a row can join its cells.
        private var inCell = false
        private var cellType = ""
        private var cellText = ""
        private var rowCells: [String] = []
        private static let textNames: Set<String> = ["w:t", "a:t", "t"]
        private static let lineEnds: Set<String> = ["w:p", "a:p", "si", "w:tr", "row", "w:br"]

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "c" { inCell = true; cellType = attributes["t"] ?? ""; cellText = "" }
            else if name == "v", inCell, cellType == "str" { inText = true }
            else if Self.textNames.contains(name) { inText = true }
            if name == "w:tab" { output += " " }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inText else { return }
            if inCell { cellText += string } else { output += string }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if Self.textNames.contains(name) || name == "v" { inText = false }
            if name == "c" {
                inCell = false
                let text = cellText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { rowCells.append(text) }
                cellText = ""
            }
            if name == "row", !rowCells.isEmpty { output += rowCells.joined(separator: " | "); rowCells = [] }
            if Self.lineEnds.contains(name) { output += "\n" }
        }
    }
}
