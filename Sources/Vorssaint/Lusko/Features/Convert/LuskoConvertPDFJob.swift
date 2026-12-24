// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's page board, saved: the chosen pages as a new PDF (under a size, if one is set) or as one picture a page.
// TEST-LINKED. It blocks, so the caller keeps it off the main thread.

import Foundation

/// What pages become. The raw value is what is remembered.
enum LuskoConvertPDFFormat: String, CaseIterable, Equatable, Sendable {
    case pdf, jpeg, png

    var name: String { rawValue.uppercased() }

    var picture: LuskoConvertPDFImageFormat? {
        switch self {
        case .pdf: return nil
        case .jpeg: return .jpeg
        case .png: return .png
        }
    }
}

struct LuskoConvertPDFJob: Sendable {
    var pages: [LuskoConvertPDFPage]
    var format: LuskoConvertPDFFormat
    /// The new PDF must be this many bytes or fewer. Nil for no limit; pictures have none.
    var limit: Int?
    /// The one PDF these pages are, unchanged. Only its size is worked on then, so all it holds besides pages is kept.
    var untouched: URL?
    /// How each PDF looked when its pages were read. One that differs now is not saved from.
    var stamps: [URL: LuskoConvertPDFStamp] = [:]
    /// Where the copy of a PDF goes.
    var folder: @Sendable (URL) -> URL = LuskoConvertPlace.beside
    /// Added to a new PDF's name, and to a picture's before its page number, in the person's language.
    var word = "converted"
    var pageWord = "page"
    /// Set once the person agreed that the pages become pictures.
    var allowRasterizing = false
}

enum LuskoConvertPDFOutcome: Equatable, Sendable {
    case saved([URL], bytes: Int, rasterized: Bool)
    /// Nothing written: the PDF is within the limit as it is.
    case alreadyFits(URL, bytes: Int)
    /// Nothing written. Only pictures of the pages fit; ask, then run again with `allowRasterizing`.
    case mustAsk(bytes: Int, hasText: Bool)
    case cannotFit(smallestBytes: Int)
}

extension LuskoConvertPDF {
    static func run(_ job: LuskoConvertPDFJob, progress: (Double) -> Void = { _ in },
                    isCancelled: () -> Bool = { false }) throws -> LuskoConvertPDFOutcome {
        guard let first = job.pages.first else { throw LuskoConvertPDFError.noPages }
        for page in job.pages {
            guard let read = job.stamps[page.source] else { continue }
            guard let now = LuskoConvertPDFStamp(page.source) else { throw LuskoConvertPDFError.unreadable(page.source) }
            guard now == read else { throw LuskoConvertPDFError.changed(page.source) }
        }
        if let format = job.format.picture {
            let urls = try images(of: job.pages, as: format, in: job.folder, word: job.pageWord, progress: progress,
                                  isCancelled: isCancelled)
            return .saved(urls, bytes: urls.map(LuskoConvertEngine.size).reduce(0, +), rasterized: false)
        }
        let folder = job.folder(first.source)
        guard let limit = job.limit else {
            let url = try assemble(job.pages, in: folder, word: job.word, isCancelled: isCancelled)
            return .saved([url], bytes: LuskoConvertEngine.size(of: url), rasterized: false)
        }
        // Put together somewhere private first, so a PDF over the limit is never handed out.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-convert-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let whole: URL
        if let untouched = job.untouched { whole = untouched } else {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            whole = try assemble(job.pages, in: work, word: job.word, isCancelled: isCancelled)
        }
        switch try shrink(whole, toAtMost: limit, in: folder, word: job.word, allowRasterizing: job.allowRasterizing,
                          progress: progress, isCancelled: isCancelled) {
        case .alreadyFits(let bytes):
            guard job.untouched == nil else { return .alreadyFits(whole, bytes: bytes) }
            let url = try LuskoEditFilePlan.writeCopy(try Data(contentsOf: whole), of: whole, to: folder, word: job.word,
                                                      fileExtension: "pdf")
            return .saved([url], bytes: bytes, rasterized: false)
        case .saved(let url, let bytes, let rasterized): return .saved([url], bytes: bytes, rasterized: rasterized)
        case .needsRasterizing(let bytes, let hasText): return .mustAsk(bytes: bytes, hasText: hasText)
        case .cannotFit(let bytes): return .cannotFit(smallestBytes: bytes)
        }
    }
}

/// "Next to the original", for originals that are somewhere a person can go.
enum LuskoConvertPlace {
    /// Lusko's own folder, where the Shelf keeps pasted pictures and files handed over by other apps, and the temporary one.
    static var hidden: [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return [support?.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Lusko", isDirectory: true),
                FileManager.default.temporaryDirectory].compactMap { $0 }
    }

    static var downloads: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    @Sendable static func beside(_ source: URL) -> URL { beside(source, hidden: hidden, downloads: downloads) }

    static func beside(_ source: URL, hidden: [URL], downloads: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        func parts(_ url: URL) -> [String] { url.resolvingSymlinksInPath().standardizedFileURL.pathComponents }
        let place = parts(folder)
        return hidden.contains { place.starts(with: parts($0)) } ? downloads : folder
    }
}
