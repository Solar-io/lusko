// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's engine, with no window: a job in, a new file out. The Converter's page runs it, and so can anything else
// (the Shelf, the command bar, the editors). Pictures here, video in `LuskoConvertVideo`, sound in `LuskoConvertSound`.
// TEST-LINKED.
//
// The source is only ever read. A copy is made in a private folder first and moved into place under a free name, so a
// cancelled or failed job leaves nothing behind, and with a size limit nothing over it is ever handed out.

import CoreGraphics
import Foundation
import PDFKit

struct LuskoConvertJob: Equatable, Sendable {
    var source: URL
    var format: LuskoConvertFormat
    /// The copy must be this many bytes or fewer. Nil for no limit.
    var limit: Int?
    /// Video only: the size picked. Nil leaves it to Lusko.
    var resolution: MediaResolution?
    /// Video only: the shape cut from the middle of the picture.
    var crop = MediaCrop.original
    /// Where the copy goes. Nil for beside the source.
    var folder: URL?
    /// What tells a copy apart when its plain name is taken, in the person's language.
    var word = "converted"
}

/// What was given up, or left out, to make the copy.
enum LuskoConvertNote: Equatable, Sendable {
    case lowerQuality
    case smaller(width: Int, height: Int)
    case bitRate(kilobits: Int)
    case firstFrameOnly
    /// Surround sound was mixed down to two channels.
    case stereo
    /// The file has more sound tracks, and only the first was kept.
    case firstSoundOnly

    /// What a copy leaves out of sound with `tracks` tracks of `channels` channels, when it keeps the first track
    /// alone (`firstOnly`) or mixes them, into at most `most` channels.
    static func sound(tracks: Int, firstOnly: Bool, channels: Int, most: Int) -> [LuskoConvertNote] {
        (firstOnly && tracks > 1 ? [.firstSoundOnly] : []) + (channels > 2 && most <= 2 ? [.stereo] : [])
    }
}

struct LuskoConvertOutput: Equatable, Sendable {
    var url: URL
    var bytes: Int
    var notes: [LuskoConvertNote] = []
}

enum LuskoConvertFailure: Error, Equatable, Sendable {
    /// Not a kind of file the Converter takes, or not into that format.
    case unsupported
    case missing
    case unreadable
    case tooLarge
    /// This build of Lusko has no ffmpeg, and macOS cannot do this one.
    case needsFFmpeg
    /// Nothing under the size limit could be made.
    case cannotFit
    case noSound
    case noPicture
    case gifTooLong(seconds: Int)
    /// The folder could not be written to.
    case folder
    case cancelled
    case failed(String)
}

/// What one job is given while it runs.
struct LuskoConvertRun {
    var work: URL
    var progress: (Double) -> Void
    var isCancelled: () -> Bool

    /// A new name in the work folder.
    func file(_ fileExtension: String) -> URL { work.appendingPathComponent("\(UUID().uuidString).\(fileExtension)") }
    func checkCancelled() throws { if isCancelled() { throw LuskoConvertFailure.cancelled } }
}

struct LuskoConvertEngine: Sendable {
    var ffmpeg: LuskoConvertFFmpeg?
    /// How long an encode may go without saying anything before it is given up on.
    var stallSeconds = 180.0

    /// The engine as the app has it.
    static var app: LuskoConvertEngine { LuskoConvertEngine(ffmpeg: .locate()) }

    /// Blocks until the copy is made, so keep it off the main thread in an app. It waits on nothing that the main thread does.
    func convert(_ job: LuskoConvertJob, progress: @escaping (Double) -> Void = { _ in },
                 isCancelled: @escaping () -> Bool = { false }) -> Result<LuskoConvertOutput, LuskoConvertFailure> {
        finish(job.source, to: job.folder, word: job.word, fileExtension: job.format.fileExtension, limit: job.limit,
               progress: progress, isCancelled: isCancelled) { run in
            guard let kind = try Self.kind(of: job.source), LuskoConvertFormat.choices(for: kind).contains(job.format) else {
                throw LuskoConvertFailure.unsupported
            }
            switch job.format.output {
            case .picture: return try picture(job, run)
            case .video: return try video(job, run)
            case .audio: return try sound(job, run)
            }
        }
    }

    /// The same for async callers; cancelling the task cancels the job.
    func convert(_ job: LuskoConvertJob, progress: @escaping @Sendable (Double) -> Void = { _ in }) async
        -> Result<LuskoConvertOutput, LuskoConvertFailure> {
        let flag = LuskoConvertFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: convert(job, progress: progress, isCancelled: { flag.isSet }))
                }
            }
        } onCancel: { flag.set() }
    }

    /// Several pictures as the pages of one PDF, named after the first. A limit is shared between the pages.
    func combinePDF(_ sources: [URL], limit: Int?, folder: URL?, word: String = "converted",
                    progress: @escaping (Double) -> Void = { _ in },
                    isCancelled: @escaping () -> Bool = { false }) -> Result<LuskoConvertOutput, LuskoConvertFailure> {
        guard let first = sources.first else { return .failure(.missing) }
        return finish(first, to: folder, word: word, fileExtension: "pdf", limit: limit,
                      progress: progress, isCancelled: isCancelled) { run in
            let document = PDFDocument()
            var notes: [LuskoConvertNote] = []
            // A little is kept back for what holds the pages together.
            let each = limit.map { max(1, $0 * 95 / 100 / sources.count) }
            for (index, source) in sources.enumerated() {
                try run.checkCancelled()
                guard try Self.kind(of: source) == .picture else { throw LuskoConvertFailure.unsupported }
                try autoreleasepool {
                    let copy = try copy(of: source, as: .pdf, under: each, run)
                    guard let page = PDFDocument(data: copy.data)?.page(at: 0) else { throw LuskoConvertFailure.failed("PDF") }
                    document.insert(page, at: document.pageCount)
                    // A size is one page's own, so it is not said for the whole.
                    for note in copy.notes where (note == .lowerQuality || note == .firstFrameOnly) && !notes.contains(note) {
                        notes.append(note)
                    }
                }
                run.progress(Double(index + 1) / Double(sources.count + 1))
            }
            let out = run.file("pdf")
            guard document.write(to: out) else { throw LuskoConvertFailure.failed("PDF") }
            return (out, notes)
        }
    }

    // MARK: The frame around every job

    typealias Made = (URL, [LuskoConvertNote])

    /// Nil for a kind the Converter does not take. Throws when there is no file.
    static func kind(of source: URL) throws -> LuskoConvertKind? {
        var folder: ObjCBool = false
        guard source.isFileURL, FileManager.default.fileExists(atPath: source.path, isDirectory: &folder) else {
            throw LuskoConvertFailure.missing
        }
        return folder.boolValue ? nil : LuskoConvertKind.of(source)
    }

    static func size(of url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func finish(_ source: URL, to folder: URL?, word: String, fileExtension: String, limit: Int?,
                        progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool,
                        make: (LuskoConvertRun) throws -> Made) -> Result<LuskoConvertOutput, LuskoConvertFailure> {
        let files = FileManager.default
        let folder = folder ?? source.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue,
              files.isWritableFile(atPath: folder.path) else { return .failure(.folder) }
        guard let work = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: folder, create: true) else { return .failure(.folder) }
        defer { try? files.removeItem(at: work) }
        do {
            let run = LuskoConvertRun(work: work, progress: progress, isCancelled: isCancelled)
            try run.checkCancelled()
            let (made, notes) = try make(run)
            try run.checkCancelled()
            let bytes = Self.size(of: made)
            guard bytes > 0 else { return .failure(.failed("Empty file")) }
            // Whatever made it, nothing over the limit leaves the work folder.
            if let limit, bytes > limit { return .failure(.cannotFit) }
            guard let url = LuskoConvertNaming.install(made, of: source, to: folder, word: word,
                                                       fileExtension: fileExtension) else { return .failure(.folder) }
            progress(1)
            return .success(LuskoConvertOutput(url: url, bytes: bytes, notes: notes))
        } catch let failure as LuskoConvertFailure {
            return .failure(failure)
        } catch LuskoConvertFFmpeg.RunError.cancelled {
            return .failure(.cancelled)
        } catch LuskoConvertFFmpeg.RunError.failed(let message) {
            return .failure(.failed(message))
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    // MARK: Pictures

    private func picture(_ job: LuskoConvertJob, _ run: LuskoConvertRun) throws -> Made {
        let copy = try copy(of: job.source, as: job.format, under: job.limit, run)
        let out = run.file(job.format.fileExtension)
        try copy.data.write(to: out, options: .withoutOverwriting)
        return (out, copy.notes)
    }

    /// The bytes of a picture's copy. Reading, writing and fitting under a size are Edit File's own.
    private func copy(of source: URL, as format: LuskoConvertFormat, under limit: Int?,
                      _ run: LuskoConvertRun) throws -> (data: Data, notes: [LuskoConvertNote]) {
        guard Int64(Self.size(of: source)) <= LuskoEditFilePlan.maxPictureBytes else { throw LuskoConvertFailure.tooLarge }
        if format == .webp, ffmpeg == nil { throw LuskoConvertFailure.needsFFmpeg }
        let read: (image: CGImage, header: LuskoEditFileHeader)
        switch LuskoEditFilePicture.read(source) {
        case .success(let value): read = value
        case .failure(.unreadable): throw LuskoConvertFailure.unreadable
        case .failure(.tooLarge): throw LuskoConvertFailure.tooLarge
        }
        run.progress(0.2)
        let quality = LuskoEditFilePicture.startingQuality
        var broke: Error?
        let made: LuskoEditFileCopy?
        if let own = format.pictureFormat {
            made = LuskoEditFileFit.copy(read.image, as: own, quality: quality, dpi: read.header.dpi, under: limit,
                                         isCancelled: run.isCancelled)
        } else {
            made = LuskoEditFileFit.fit(read.image, quality: quality, hasQuality: true, dpi: read.header.dpi, under: limit,
                                        isCancelled: run.isCancelled) { image, quality, _ in
                do { return try webP(image, quality: quality, run) } catch {
                    broke = error
                    return nil
                }
            }
        }
        try run.checkCancelled()
        if let broke { throw broke }
        guard let made else { throw limit == nil ? LuskoConvertFailure.failed("Could not be written") : .cannotFit }
        var notes: [LuskoConvertNote] = []
        if made.quality != nil { notes.append(.lowerQuality) }
        if let size = made.size { notes.append(.smaller(width: size.width, height: size.height)) }
        if read.header.frames > 1 { notes.append(.firstFrameOnly) }
        return (made.data, notes)
    }

    /// macOS reads WebP and does not write it: a PNG goes to ffmpeg, which does.
    private func webP(_ image: CGImage, quality: Double, _ run: LuskoConvertRun) throws -> Data {
        guard let ffmpeg else { throw LuskoConvertFailure.needsFFmpeg }
        guard let png = LuskoEditFilePicture.data(image, as: .png, quality: 1, dpi: nil) else {
            throw LuskoConvertFailure.failed("PNG")
        }
        let input = run.file("png"), output = run.file("webp")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }
        try png.write(to: input)
        try ffmpeg.run(LuskoConvertFFmpeg.input(input) + ["-c:v", "libwebp", "-quality", String(Int((quality * 100).rounded())),
                                                          "-frames:v", "1", output.path],
                       seconds: 0, progress: { _ in }, isCancelled: run.isCancelled, stallSeconds: stallSeconds)
        return try Data(contentsOf: output)
    }
}

/// A cancel switch two threads can share.
final class LuskoConvertFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
