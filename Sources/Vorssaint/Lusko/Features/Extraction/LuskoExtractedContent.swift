// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4). What on-device extraction learned about one
// file, as a plain Codable value (so it can be cached). PURE, TEST-LINKED. Nothing in here leaves the Mac
// by itself: the AI layer is handed `modelText` only, and only after the gate opens.

import Foundation

enum LuskoExtractionKind: String, Codable, Sendable { case text, pdf, office, image, media, other }

struct LuskoExtractionOptions: Equatable, Sendable {
    /// Text sent per file (UTF-8 bytes). Matches `organizer.ai.privacy.maxTextBytesPerFile`.
    var maxTextBytes = 8_192
    var pdfPages = 3
    /// A PDF whose first `pdfPages` pages hold too little real text is read on, page by page, up to this many pages in all.
    var pdfMaxPages = 40
    /// A PDF whose first pages hold fewer non-space characters than this is treated as a scan and OCRed.
    var pdfMinCharacters = 200
    var pdfRenderDPI = 150.0
    var officeSlides = 5
    /// Wall-clock budget for one OCR or PDF job.
    var ocrTimeout: TimeInterval = 20
    var mediaTimeout: TimeInterval = 5
    /// Wall-clock budget for reading a text file (a file on a stalled network volume can block a read).
    var readTimeout: TimeInterval = 5
    var imageMaxSide = 1_024
    var imageJPEGQuality = 0.7
    /// A picture with this many characters of recognised text or more is not also classified: its text says what it is, and loading the
    /// classifier costs memory that is never given back. 0 = always classify (Organizer's behaviour).
    var skipLabelsWhenTextAtLeast = 0

    init() {}
    init(privacy: LuskoAIPrivacy) {
        maxTextBytes = privacy.maxTextBytesPerFile
        imageMaxSide = privacy.imageMaxSide
        imageJPEGQuality = privacy.imageJPEGQuality
    }

    /// Part of the cache key: a changed budget must not reuse a result cut to another size.
    /// `x` and `w` are the reading rules (how far a thin PDF is read on, and that a workbook's sheets are read), so a result cached under the old rules is not reused.
    var cacheTag: String { "b\(maxTextBytes)p\(pdfPages)x\(pdfMaxPages)w2m\(pdfMinCharacters)s\(officeSlides)" }
}

struct LuskoImageMetadata: Codable, Equatable, Sendable {
    var width: Int?
    var height: Int?
    var dateTaken: Date?
    var cameraMake: String?
    var cameraModel: String?
    /// Kept on this Mac. NEVER put into `modelText` and never sent: a location needs decision D4.
    var latitude: Double?
    var longitude: Double?

    var camera: String? {
        let parts = [cameraMake, cameraModel].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

struct LuskoMediaMetadata: Codable, Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var created: Date?
    var duration: Double?
}

/// Values found by pattern matching, with no AI.
struct LuskoLocalFieldValues: Codable, Equatable, Sendable {
    var date: Date?
    var amount: String?
    var currency: String?
    var invoiceNumber: String?
    var organization: String?
    var person: String?
    /// Last four digits only.
    var account: String?

    var isEmpty: Bool { self == LuskoLocalFieldValues() }
}

struct LuskoExtractedContent: Codable, Equatable, Sendable {
    var kind: LuskoExtractionKind
    /// Text read from the file itself (text file, PDF text layer, Office XML), cut to the budget.
    var text = ""
    /// Text recognised from pixels (scan, screenshot). Cut to the budget.
    var ocrText = ""
    var image: LuskoImageMetadata?
    var media: LuskoMediaMetadata?
    /// On-device image classification, best first.
    var labels: [String] = []
    var fields = LuskoLocalFieldValues()
    /// True when the file had more text than the budget allows.
    var truncated = false
    /// Things a person should know ("PDF has no text layer and OCR found nothing").
    var notes: [String] = []
    var pagesRead = 0

    init(kind: LuskoExtractionKind) { self.kind = kind }

    /// What may be sent to a model: file text, else recognised text, then the labels and non-location
    /// metadata, never more than `budget` UTF-8 bytes.
    /// One labelled piece of untrusted text. Slice 1.4 wraps each as a data block for the model (and strips
    /// delimiter-like sequences there); they are deliberately NOT merged into one anonymous string here.
    struct ModelBlock: Equatable, Sendable {
        var label: String
        var text: String
    }

    /// The separately labelled pieces that may go to a model, in priority order, sharing `budget` UTF-8 bytes.
    /// A GPS position is never one of them.
    func modelBlocks(budget: Int) -> [ModelBlock] {
        var raw: [ModelBlock] = []
        if !text.isEmpty { raw.append(ModelBlock(label: "file text", text: text)) }
        else if !ocrText.isEmpty { raw.append(ModelBlock(label: "recognised text", text: ocrText)) }
        if !labels.isEmpty { raw.append(ModelBlock(label: "image contents", text: labels.joined(separator: ", "))) }
        if let image {
            var lines: [String] = []
            if let date = image.dateTaken { lines.append("Photo taken: " + ISO8601DateFormatter().string(from: date)) }
            if let camera = image.camera { lines.append("Camera: " + camera) }
            if !lines.isEmpty { raw.append(ModelBlock(label: "photo metadata", text: lines.joined(separator: "\n"))) }
        }
        if let media {
            var lines: [String] = []
            for (label, value) in [("Title", media.title), ("Artist", media.artist), ("Album", media.album)] { if let value, !value.isEmpty { lines.append("\(label): \(value)") } }
            if let duration = media.duration { lines.append("Duration: \(LuskoTextBudget.wholeSeconds(duration)) s") }
            if !lines.isEmpty { raw.append(ModelBlock(label: "media metadata", text: lines.joined(separator: "\n"))) }
        }
        var remaining = max(0, budget)
        var out: [ModelBlock] = []
        for block in raw where remaining > 0 {
            let cut = LuskoTextBudget.cut(block.text, toBytes: remaining).text
            if cut.isEmpty { continue }
            out.append(ModelBlock(label: block.label, text: cut))
            remaining -= cut.utf8.count + 2   // the blank line that joins blocks in modelText
        }
        return out
    }

    /// The blocks as plain text, never more than `budget` UTF-8 bytes.
    func modelText(budget: Int) -> String {
        LuskoTextBudget.cut(modelBlocks(budget: budget).map(\.text).joined(separator: "\n\n"), toBytes: budget).text
    }
}

enum LuskoTextBudget {
    /// A whole number of seconds from a duration that came out of a file. Never traps: NaN and infinity are 0,
    /// and anything beyond 1e9 s (about 31 years) is clamped, so hostile metadata cannot crash the app.
    static func wholeSeconds(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return Int(min(value, 1e9))
    }

    /// The longest prefix of `text` that fits in `bytes` UTF-8 bytes, cut on a character boundary.
    static func cut(_ text: String, toBytes bytes: Int) -> (text: String, truncated: Bool) {
        guard bytes >= 0 else { return ("", !text.isEmpty) }
        if text.utf8.count <= bytes { return (text, false) }
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let size = String(text[index]).utf8.count
            if used + size > bytes { break }
            used += size
            end = text.index(after: index)
        }
        return (String(text[..<end]), true)
    }
}
