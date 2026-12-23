// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The same edits on many pictures: what was done to the picture just edited that makes sense on another one (turns, a new
// size, the light and filter, the file type and size limit), and nothing that belongs to that one picture (marks, erasing,
// crop, background). Every result is a new copy; no file is written over. TEST-LINKED.

import CoreGraphics
import Foundation

/// The whole-picture steps behind a picture in the editor that can be made to another one.
struct LuskoEditFileSteps: Equatable, Sendable {
    enum Size: Equatable, Sendable {
        /// Of the picture's own size, 1 being all of it.
        case share(Double)
        /// The longest side, in pixels. A smaller picture is left as it is.
        case longest(Int)
    }

    var turns: [LuskoEditFileTurn] = []
    var size: Size?
    /// Light that was already made part of the picture, by Improve for one, before the sliders were moved again.
    var baked: [LuskoEditFileLight] = []

    mutating func resize(_ next: Size) {
        switch (size, next) {
        case (.share(let a)?, .share(let b)): size = .share(a * b)
        case (.longest(let a)?, .share(let b)): size = .longest(max(1, Int((Double(a) * b).rounded())))
        default: size = next
        }
    }

    /// The size a picture of `width` by `height` comes out at.
    func sized(_ width: Int, _ height: Int) -> LuskoPixelSize {
        let factor: Double
        switch size {
        case nil: factor = 1
        case .share(let share): factor = share
        case .longest(let longest): factor = min(1, Double(longest) / Double(max(width, height)))
        }
        return LuskoPixelSize(width: max(1, Int((Double(width) * factor).rounded())), height: max(1, Int((Double(height) * factor).rounded())))
    }
}

struct LuskoEditFileBatch: Equatable, Sendable {
    var steps = LuskoEditFileSteps()
    var light = LuskoEditFileLight()
    var format = LuskoEditFileFormat.jpeg
    var quality = LuskoEditFilePicture.startingQuality
    var limit = LuskoEditFileLimit.none

    enum Problem: Error, Equatable, Sendable { case notAPicture, unreadable, tooLarge, tooBigForLimit, notSaved }

    struct Failure: Equatable, Sendable {
        var name: String
        var problem: Problem
    }

    struct Report: Equatable, Sendable {
        var saved: [URL] = []
        var failed: [Failure] = []
        var cancelled = false
    }

    /// The picture after the steps. Nil when it cannot be drawn.
    func edited(_ image: CGImage) -> CGImage? {
        var image = image
        for turn in steps.turns {
            guard let turned = LuskoEditFilePicture.turned(image, turn) else { return nil }
            image = turned
        }
        var unit = LuskoEditFilePicture.detailUnit(of: image)
        let size = steps.sized(image.width, image.height)
        if size != LuskoPixelSize(width: image.width, height: image.height) {
            unit *= Double(size.width) / Double(image.width)
            guard let resized = LuskoEditFilePicture.resized(image, to: size) else { return nil }
            image = resized
        }
        for light in steps.baked + [light] {
            guard let lit = LuskoEditFilePicture.lit(image, light, unit: unit) else { return nil }
            image = lit
        }
        return image
    }

    /// One file, read, edited and saved as a new copy in `folder`.
    func copy(of url: URL, to folder: URL, word: String, isCancelled: () -> Bool = { false }) -> Result<URL, Problem> {
        let ext = url.pathExtension.lowercased()
        guard LuskoEditFilePlan.pictureExtensions.contains(ext) else { return .failure(.notAPicture) }
        let size = (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard Int64(size) <= LuskoEditFilePlan.maxPictureBytes else { return .failure(.tooLarge) }
        let picture: (image: CGImage, header: LuskoEditFileHeader)
        switch LuskoEditFilePicture.read(url) {
        case .success(let read): picture = read
        case .failure(.unreadable): return .failure(.unreadable)
        case .failure(.tooLarge): return .failure(.tooLarge)
        }
        guard let image = edited(picture.image) else { return .failure(.notSaved) }
        // As in the editor: a see-through picture is never filled in by the file type.
        let format = !self.format.keepsSeeThrough && LuskoEditFilePicture.isSeeThrough(image) ? .png : self.format
        guard let made = LuskoEditFileFit.copy(image, as: format, quality: quality, dpi: picture.header.dpi, under: limit.bytes,
                                               isCancelled: isCancelled)
        else { return .failure(limit == .none ? .notSaved : .tooBigForLimit) }
        do {
            return .success(try LuskoEditFilePlan.writeCopy(made.data, of: url, to: folder, word: word,
                                                            fileExtension: format.fileExtension))
        } catch {
            return .failure(.notSaved)
        }
    }

    /// Every file in turn. A file that fails does not stop the rest. `progress` is told how many are done.
    func run(_ urls: [URL], folder: (URL) -> URL, word: String, isCancelled: () -> Bool = { false },
             progress: (Int) -> Void = { _ in }) -> Report {
        var report = Report()
        for (index, url) in urls.enumerated() {
            guard !isCancelled() else {
                report.cancelled = true
                break
            }
            switch autoreleasepool(invoking: { copy(of: url, to: folder(url), word: word, isCancelled: isCancelled) }) {
            case .success(let saved): report.saved.append(saved)
            // Stopped in the middle of fitting is not a failure of the file.
            case .failure where isCancelled(): report.cancelled = true
            case .failure(let problem): report.failed.append(Failure(name: url.lastPathComponent, problem: problem))
            }
            progress(index + 1)
        }
        return report
    }
}
