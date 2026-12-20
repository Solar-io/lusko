// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4). Dispatch: one file in, one `LuskoExtractedContent`
// out, by type, with per-file byte and time budgets and the cache. Everything runs on this Mac; this type has
// no network code and no provider. READ-ONLY: it never writes next to, moves or changes a file.
//
// EVERY read and decode happens after a regular-file check and inside a bounded job (`LuskoExtractionClock`):
// a FIFO, device or socket is never opened, a picture whose header claims more than 100 megapixels is never
// decoded, and a job that overruns its budget is abandoned and keeps counting against the pool's cap. Test-linked.

import Foundation
import UniformTypeIdentifiers

struct LuskoExtractionOutcome: Equatable, Sendable {
    var content: LuskoExtractedContent
    var fromCache: Bool
}

struct LuskoExtractor: Sendable {
    var options = LuskoExtractionOptions()
    var vision: LuskoVisionPerforming = LuskoVisionOCR()
    var cache: LuskoExtractionCache?

    init(options: LuskoExtractionOptions = LuskoExtractionOptions(), vision: LuskoVisionPerforming = LuskoVisionOCR(), cache: LuskoExtractionCache? = nil) {
        self.options = options; self.vision = vision; self.cache = cache
    }

    static func kind(for facts: LuskoRuleFacts) -> LuskoExtractionKind {
        if facts.isFolder { return .other }
        let ext = facts.fileExtension.lowercased()
        let type = facts.contentType.flatMap { UTType($0) }
        if ext == "pdf" || type?.conforms(to: .pdf) == true { return .pdf }
        if LuskoOfficeExtractor.isOffice(ext) { return .office }
        if LuskoImageExtractor.imageExtensions.contains(ext) || type?.conforms(to: .image) == true { return .image }
        if LuskoMediaExtractor.mediaExtensions.contains(ext) || type?.conforms(to: .audiovisualContent) == true { return .media }
        if LuskoTextExtractor.textExtensions.contains(ext) || type?.conforms(to: .text) == true || type?.conforms(to: .json) == true { return .text }
        return .other
    }

    /// Extracts (or reads from the cache) what is in the file named by `facts`.
    func extract(_ facts: LuskoRuleFacts) -> LuskoExtractionOutcome {
        let key = LuskoExtractionCache.key(fileKey: facts.fileKey, factsHash: facts.factsHash, tag: options.cacheTag)
        if !facts.fileKey.isEmpty, let hit = cache?.load(key) { return LuskoExtractionOutcome(content: hit, fromCache: true) }
        let content = compute(facts)
        if !facts.fileKey.isEmpty { cache?.store(content, key: key) }
        return LuskoExtractionOutcome(content: content, fromCache: false)
    }

    /// What the bounded image job learns about a picture.
    private struct ImageJob: Sendable {
        var metadata: LuskoImageMetadata?
        var ocr = ""
        var labels: [String] = []
        var note: String?
    }

    private func compute(_ facts: LuskoRuleFacts) -> LuskoExtractedContent {
        let url = URL(fileURLWithPath: facts.path)
        var content = LuskoExtractedContent(kind: Self.kind(for: facts))
        // Only regular files are ever opened. A FIFO, a device or a socket can block a reader forever.
        if content.kind != .other, !LuskoFileGuard.isRegularFile(facts.path) {
            content.notes.append("This is not a regular file (a link, pipe, device or socket), so only its name is used.")
            return content
        }
        let options = self.options, vision = self.vision
        switch content.kind {
        case .text:
            // The read runs inside the clock too: a regular file on a stalled network volume can still block.
            let read = LuskoExtractionClock.run(timeout: options.readTimeout) { LuskoTextExtractor.read(url, maxBytes: options.maxTextBytes) }
            switch read {
            case .text(let text, let truncated)?: content.text = text; content.truncated = truncated
            case .notRegular?: content.notes.append("This is not a regular file (a link, pipe, device or socket), so only its name is used.")
            case .unreadable?: content.notes.append("The file could not be read.")
            case nil: content.notes.append("Reading the file took too long, so only its name is used.")
            }

        case .pdf:
            // Open, text layer, page rendering and OCR are ONE job with ONE deadline.
            if let pdf = LuskoExtractionClock.run(timeout: options.ocrTimeout, { LuskoPDFExtractor.extract(url, options: options, vision: vision) }) {
                content.text = pdf.text; content.ocrText = pdf.ocrText; content.pagesRead = pdf.pagesRead
                content.truncated = pdf.truncated; content.notes = pdf.notes
            } else { content.notes.append("Reading the PDF took too long, so only its name is used.") }

        case .office:
            let office = LuskoOfficeExtractor.extract(url, options: options)
            content.text = office.text; content.truncated = office.truncated; content.notes = office.notes

        case .image:
            // Header check, EXIF, decode, OCR and classification are ONE job with ONE deadline, and a picture whose
            // header claims more than `maxPixels` is never decoded.
            let job = LuskoExtractionClock.run(timeout: options.ocrTimeout) { () -> ImageJob in
                var result = ImageJob()
                result.metadata = LuskoImageExtractor.metadata(url)
                if let pixels = LuskoImageExtractor.pixelCount(url), pixels > LuskoImageExtractor.maxPixels {
                    let size = result.metadata.map { "\($0.width ?? 0) x \($0.height ?? 0)" } ?? "unknown size"
                    result.note = "The picture is too large to read (\(size)), so only its name is used."
                    return result
                }
                guard let small = LuskoImageExtractor.scaled(url, maxSide: 2_048) else { result.note = "The picture could not be opened."; return result }
                result.ocr = LuskoTextBudget.cut(vision.recognizeText(in: small), toBytes: options.maxTextBytes).text
                if options.skipLabelsWhenTextAtLeast == 0 || result.ocr.count < options.skipLabelsWhenTextAtLeast {
                    result.labels = vision.classify(small, limit: 5)
                }
                return result
            }
            if let job {
                content.image = job.metadata; content.ocrText = job.ocr; content.labels = job.labels
                if let note = job.note { content.notes.append(note) }
            } else { content.notes.append("Reading the picture took too long, so only its name is used.") }

        case .media:
            content.media = LuskoMediaExtractor.extract(url, timeout: options.mediaTimeout)

        case .other:
            break
        }
        // Local fields come from whatever text there is. Facts-only files get none.
        let basis = content.text.isEmpty ? content.ocrText : content.text
        if !basis.isEmpty { content.fields = LuskoLocalFields.extract(from: basis) }
        return content
    }
}
