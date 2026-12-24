// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The running side of the PDF pages: reads files onto the board, draws the page pictures, saves. One save at a time, off the
// main thread. The rules are `LuskoConvertPDFBoard` and `LuskoConvertPDF.run`. APP-ONLY.

import AppKit

@MainActor
final class LuskoConvertPDFDesk: ObservableObject {
    static let shared = LuskoConvertPDFDesk()

    enum Phase: Equatable {
        case idle
        case saving(Double)
        /// Only pictures of the pages fit. Nothing is saved until the person says so.
        case asking(bytes: Int, hasText: Bool)
        case saved([URL], String)
        case failed(String)
    }

    @Published private(set) var board = LuskoConvertPDFBoard()
    @Published private var reads = LuskoConvertPDFReads()
    /// How many PDFs are still being read.
    var opening: Int { reads.count }
    @Published private(set) var phase = Phase.idle
    /// The pages a drag carries.
    var dragging: Set<UUID> = []

    let pictures = LuskoConvertPDFPictures()
    private var flag = LuskoConvertFlag()
    private var asked: LuskoConvertPDFJob?
    private var waiting = LuskoConvertPDFWaiting()
    /// Changed files being read again.
    private var rereading: Set<URL> = []
    private static let saving = DispatchQueue(label: "cloud.noet.lusko.convert.pdf", qos: .userInitiated)
    private var words: LuskoConvertStrings { .current }

    init() {}

    var isSaving: Bool { if case .saving = phase { return true } else { return false } }

    /// Every change to the pages goes through here: it is refused while saving, it withdraws a question about the old ones,
    /// and what was said about saving them goes once they differ.
    func change(_ body: (inout LuskoConvertPDFBoard) -> Void) {
        guard !isSaving else { return }
        let before = board.chosen
        body(&board)
        switch phase {
        case .asking: decline()
        case .saved, .failed: if board.chosen != before { phase = .idle }
        case .idle, .saving: break
        }
    }

    // MARK: Files

    func add(_ urls: [URL], refused: @escaping (String) -> Void) {
        for url in urls {
            let read = reads.start()
            pictures.open(url) { result in
                MainActor.assumeIsolated {
                    guard self.reads.finish(read) else { return }
                    switch result {
                    case .success(let read):
                        switch self.phase {
                        case .saving, .asking: self.waiting.hold(url, sizes: read.sizes, stamp: read.stamp)
                        default: self.change { $0.add(url, sizes: read.sizes, stamp: read.stamp) }
                        }
                    case .failure(let error): refused(self.words.pdfFailure(error))
                    }
                }
            }
        }
    }

    func clear() {
        guard !isSaving else { return }
        board.clear()
        reads.clear()
        phase = .idle
        asked = nil
        waiting = LuskoConvertPDFWaiting()
        rereading = []
        pictures.forget()
    }

    /// Reads again any PDF that changed on disk since its pages were read, and says so.
    func refresh() {
        guard !isSaving else { return }
        for url in board.changedSources() where rereading.insert(url).inserted {
            pictures.open(url) { result in
                MainActor.assumeIsolated {
                    // Cleared meanwhile, or a save began: the next look finds the change again.
                    guard self.rereading.remove(url) != nil, !self.isSaving else { return }
                    switch result {
                    case .success(let read):
                        self.change { $0.reload(url, sizes: read.sizes, stamp: read.stamp) }
                        self.phase = .failed(self.words.pdfFailure(.changed(url)))
                    case .failure(let error): self.phase = .failed(self.words.pdfFailure(error))
                    }
                }
            }
        }
    }

    // MARK: Saving

    func save(_ options: LuskoConvertOptions) {
        guard !isSaving, !board.isEmpty else { return }
        let words = words, folder = options.target
        run(LuskoConvertPDFJob(pages: board.chosen.map(\.page), format: options.pages, limit: options.limit,
                               untouched: board.untouched, stamps: board.stamps, folder: { folder ?? LuskoConvertPlace.beside($0) },
                               word: words.copyWord, pageWord: words.pageWord))
    }

    /// The person agreed that the pages become pictures.
    func agree() {
        guard case .asking = phase, var job = asked else { return }
        job.allowRasterizing = true
        run(job)
    }

    func decline() {
        asked = nil
        if case .asking = phase {
            phase = .idle
            takeWaiting()
        }
    }

    private func takeWaiting() {
        guard !waiting.isEmpty else { return }
        // Not through `change`: this follows a save at once, and what was just said about it has to be seen.
        waiting.drain(into: &board)
    }

    func cancel() { flag.set() }

    private func run(_ job: LuskoConvertPDFJob) {
        asked = nil
        phase = .saving(0)
        flag = LuskoConvertFlag()
        let flag = flag
        Self.saving.async {
            var shown = 0
            let result = Result {
                try LuskoConvertPDF.run(job, progress: { value in
                    let percent = Int(value * 100)
                    guard percent != shown else { return }
                    shown = percent
                    DispatchQueue.main.async { MainActor.assumeIsolated { if self.isSaving { self.phase = .saving(value) } } }
                }, isCancelled: { flag.isSet })
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(job, result) } }
        }
    }

    private func finish(_ job: LuskoConvertPDFJob, _ result: Result<LuskoConvertPDFOutcome, Error>) {
        switch result {
        case .success(.saved(let urls, let bytes, let rasterized)):
            phase = .saved(urls, words.saved(urls, format: job.format, bytes: bytes, rasterized: rasterized))
        case .success(.alreadyFits(let url, let bytes)):
            phase = .saved([url], words.alreadyFits(url.lastPathComponent, bytes: bytes))
        case .success(.mustAsk(let bytes, let hasText)):
            asked = job
            phase = .asking(bytes: bytes, hasText: hasText)
        case .success(.cannotFit(let smallest)): phase = .failed(words.cannotFit(smallest: smallest))
        case .failure(LuskoConvertPDFError.cancelled): phase = .idle
        case .failure(LuskoConvertPDFError.changed(let url)):
            phase = .failed(words.pdfFailure(.changed(url)))
            refresh()
        case .failure(let error as LuskoConvertPDFError): phase = .failed(words.pdfFailure(error))
        case .failure(is LuskoEditFilePlan.WriteError): phase = .failed(words.failure(.folder))
        case .failure: phase = .failed(words.pdfFailure(.failed))
        }
        // A question is answered first: more pages would withdraw it.
        if case .asking = phase { return }
        takeWaiting()
    }

    /// The size the question is about.
    var askedLimit: Int { asked?.limit ?? 0 }

    func show(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
}

/// The opened PDFs and their page pictures. PDFKit is used from this one queue only, and pictures scrolled out of sight before
/// their turn are never drawn.
final class LuskoConvertPDFPictures: @unchecked Sendable {
    /// Pixels on the longer side: a page on the board at twice its size, for Retina.
    static let side = 320

    private let queue = DispatchQueue(label: "cloud.noet.lusko.convert.pages", qos: .userInitiated)
    private var documents: [URL: LuskoConvertPDFDocument] = [:]
    private let cache = NSCache<NSString, CGImage>()

    init() { cache.totalCostLimit = 150_000_000 }

    private static func key(_ url: URL, _ index: Int) -> NSString { "\(index) \(url.path)" as NSString }

    /// The size of every page, or why there are none. Answers on the main thread.
    typealias Read = (sizes: [CGSize], stamp: LuskoConvertPDFStamp?)

    func open(_ url: URL, _ then: @escaping (Result<Read, LuskoConvertPDFError>) -> Void) {
        queue.async {
            let result = Result { () throws -> Read in
                // Taken before the read, so a change made during it is still noticed.
                let stamp = LuskoConvertPDFStamp(url)
                let document = try LuskoConvertPDFDocument(url)
                // Opened again: the pictures drawn from it before may be out of date.
                if self.documents[url] != nil { self.cache.removeAllObjects() }
                self.documents[url] = document
                return (try (0..<document.pageCount).map { LuskoConvertPDF.shownSize(try document.page($0)) }, stamp)
            }
            DispatchQueue.main.async { then(result.mapError { $0 as? LuskoConvertPDFError ?? .unreadable(url) }) }
        }
    }

    func ready(_ url: URL, _ index: Int) -> CGImage? { cache.object(forKey: Self.key(url, index)) }

    func picture(_ url: URL, _ index: Int) async -> CGImage? {
        if let made = ready(url, index) { return made }
        let flag = LuskoConvertFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    guard !flag.isSet else { return continuation.resume(returning: nil) }
                    // Closing the window lets go of the files; they are opened again when it comes back.
                    if self.documents[url] == nil { self.documents[url] = try? LuskoConvertPDFDocument(url) }
                    let image = autoreleasepool { try? self.documents[url]?.thumbnail(index, maxSide: Self.side) }
                    if let image { self.cache.setObject(image, forKey: Self.key(url, index), cost: image.bytesPerRow * image.height) }
                    continuation.resume(returning: image)
                }
            }
        } onCancel: { flag.set() }
    }

    func forget() {
        cache.removeAllObjects()
        queue.async { self.documents = [:] }
    }
}
