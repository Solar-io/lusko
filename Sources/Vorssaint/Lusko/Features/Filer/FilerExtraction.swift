// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Local extraction for Describe (docs/lusko/WPN-FILER-REBUILD.md §7 steps 2 and 3): what Filer can learn about one file ON THIS MAC, and
// what that means for its read state. Foundation, TEST-LINKED. It wraps `LuskoExtractor` (text, PDF text layer, Office, OCR, picture labels)
// and adds the three things that are Filer's: the dataless guard, the archive listing, and the verdict (read, listing, name only,
// unreadable) so that a file Filer could not read is never described from a guess.

import Foundation

struct FilerExtraction: Sendable {
    enum Verdict: Equatable, Sendable {
        /// Content or an archive listing is available to describe.
        case describe(state: String)
        /// Nothing to send: the state and the note to show.
        case final(state: String, note: String)
    }

    var verdict: Verdict
    var blocks: [LuskoExtractedContent.ModelBlock] = []
    var kind: LuskoExtractionKind = .other
    var localFields: [String: String] = [:]
    /// The file as it was when read: size and modification time, so a changed file is read again.
    var forHash: String = ""
    var type: String?
    var size: Int64 = 0
    var modified: Date?
}

enum FilerExtractor {
    /// The identity of a file's content for "has it changed": its size and modification time.
    static func hash(size: Int64, modified: Double) -> String { "\(size):\(String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), modified))" }

    /// Extracts one file. Never throws; every failure is a verdict. A dataless file is NOT opened (decision 10), whatever else is true.
    static func extract(_ row: FilerFileRow, options: LuskoExtractionOptions, extractor: LuskoExtractor, listingBudget: Int = 8_192,
                        isDataless: (stat) -> Bool = { ($0.st_flags & FilerDataless.flag) != 0 }) -> FilerExtraction {
        FilerDataless.refuseMaterializationOnThisThread()
        var info = stat()
        guard lstat(row.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            return FilerExtraction(verdict: .final(state: FilerReadState.unreadable, note: "The file is no longer there."))
        }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        var result = FilerExtraction(verdict: .final(state: FilerReadState.nameOnly, note: ""), forHash: hash(size: Int64(info.st_size), modified: modified),
                                     size: Int64(info.st_size), modified: Date(timeIntervalSince1970: modified))
        if isDataless(info) {
            result.verdict = .final(state: FilerReadState.nameOnly, note: FilerDataless.note)
            return result
        }
        // An archive: its names, never its contents.
        if FilerArchiveListing.isArchive(extension: row.ext), let listing = FilerArchiveListing.listing(path: row.path) {
            var lines = ["\(listing.kind) archive with \(listing.names.count)\(listing.truncated ? "+" : "") file names:"]
            lines += listing.names
            let text = LuskoTextBudget.cut(lines.joined(separator: "\n"), toBytes: listingBudget).text
            result.blocks = [LuskoExtractedContent.ModelBlock(label: "archive file names", text: text)]
            result.kind = .other
            result.verdict = .describe(state: FilerReadState.listing)
            return result
        }
        guard let facts = LuskoRuleFactsReader.facts(for: URL(fileURLWithPath: row.path)) else {
            result.verdict = .final(state: FilerReadState.unreadable, note: "The file could not be opened.")
            return result
        }
        result.type = facts.contentType
        let outcome = extractor.extract(facts).content
        result.kind = outcome.kind
        if outcome.notes.contains(where: { $0.localizedCaseInsensitiveContains("password protected") }) {
            result.verdict = .final(state: FilerReadState.unreadable, note: "Password protected, so Filer could not read it.")
            return result
        }
        let blocks = outcome.modelBlocks(budget: options.maxTextBytes)
        // Before anything is sent: text (or text read off a picture) that holds a credential keeps the file on this Mac. It becomes name only, the
        // picture is not attached (the reader only attaches for a `describe` verdict), and nothing derived from the text is kept.
        if blocks.contains(where: { FilerSecretCheck.looksLikeSecret($0.text) }) {
            result.verdict = .final(state: FilerReadState.nameOnly, note: FilerSecretCheck.note)
            return result
        }
        var fields: [String: String] = [:]
        if let date = outcome.fields.date { fields["date"] = ISO8601DateFormatter().string(from: date) }
        if let amount = outcome.fields.amount { fields["amount"] = amount + (outcome.fields.currency.map { " " + $0 } ?? "") }
        if let invoice = outcome.fields.invoiceNumber { fields["invoice"] = invoice }
        result.localFields = fields
        // Only real content counts: a file whose blocks hold nothing but metadata about itself (a disk image, a movie with no tags) is
        // name-only, and is described by nobody.
        let hasContent = blocks.contains { $0.label == "file text" || $0.label == "recognised text" || $0.label == "image contents" || $0.label == "media metadata" || $0.label == "photo metadata" }
        if !hasContent {
            result.verdict = .final(state: FilerReadState.nameOnly, note: outcome.notes.first ?? "Only its name and type could be read.")
            return result
        }
        result.blocks = blocks
        result.verdict = .describe(state: FilerReadState.content)
        return result
    }
}
