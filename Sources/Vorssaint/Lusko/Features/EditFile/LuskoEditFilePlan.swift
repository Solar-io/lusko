// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's decisions about files: what may be opened, what a copy is called, and that nothing is ever written over the
// file it came from. TEST-LINKED and PURE except `write`, which the tests run in a folder of their own.

import CoreGraphics
import Foundation
import ImageIO

/// The file types a copy can be saved as. WebP and BMP open but are not offered: macOS cannot write WebP, and BMP is not
/// what somebody saving a picture to send wants.
enum LuskoEditFileFormat: String, CaseIterable, Equatable, Sendable {
    case jpeg, png, heic, pdf, tiff, gif, avif

    /// The ones shown at once. The rest are behind More.
    static let common: [LuskoEditFileFormat] = [.jpeg, .png, .heic]
    /// The rest, those this Mac can write. Which ImageIO writes differs between versions of macOS (AVIF most of all).
    static func more(writable: Set<String>) -> [LuskoEditFileFormat] {
        allCases.filter { !common.contains($0) && ($0 == .pdf || writable.contains($0.typeIdentifier)) }
    }

    static let writableTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        default: return rawValue
        }
    }

    var typeIdentifier: String {
        switch self {
        case .jpeg: return "public.jpeg"
        case .png: return "public.png"
        case .heic: return "public.heic"
        case .pdf: return "com.adobe.pdf"
        case .tiff: return "public.tiff"
        case .gif: return "com.compuserve.gif"
        case .avif: return "public.avif"
        }
    }

    /// The same word in every language.
    var name: String { rawValue.uppercased() }

    /// PNG and TIFF keep every pixel and GIF has its own way, so they have no quality to choose.
    var hasQuality: Bool { [.jpeg, .heic, .avif, .pdf].contains(self) }
    /// JPEG cannot be see-through, and a PDF page is paper: those parts are saved white.
    var keepsSeeThrough: Bool { self != .jpeg && self != .pdf }

    /// The type a copy of a file starts on: its own when it is one of these, else PNG when it is see-through or was a type
    /// that keeps every pixel, else JPEG. A see-through picture never starts on a type that would fill it in.
    static func starting(_ choice: LuskoEditFileStartingFormat, typeIdentifier: String, seeThrough: Bool) -> LuskoEditFileFormat {
        let wanted: LuskoEditFileFormat
        switch choice {
        case .jpeg: wanted = .jpeg
        case .png: wanted = .png
        case .heic: wanted = .heic
        case .same:
            switch typeIdentifier {
            case "public.jpeg": wanted = .jpeg
            case "public.heic", "public.heif": wanted = .heic
            case "public.png", "public.tiff", "com.microsoft.bmp", "com.compuserve.gif": wanted = .png
            default: wanted = .jpeg
            }
        }
        return seeThrough && !wanted.keepsSeeThrough ? .png : wanted
    }
}

enum LuskoEditFilePlan {
    /// One gesture opens at most this many windows.
    static let maxFilesAtOnce = 8
    static let maxPictureBytes: Int64 = LuskoOpenImage.maxBytes

    static let pictureExtensions: Set<String> = LuskoOpenImage.allowedExtensions.union(["heif", "avif"]).union(rawExtensions)
    /// Camera RAW files. They open and are developed by macOS; what is saved is always an ordinary copy.
    static let rawExtensions: Set<String> = ["3fr", "arw", "cr2", "cr3", "crw", "dng", "erf", "fff", "iiq", "mef", "mos", "mrw",
                                             "nef", "nrw", "orf", "pef", "raf", "raw", "rw2", "rwl", "sr2", "srf", "srw", "x3f"]
    /// What the recorder's editor reads.
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    enum Kind: Equatable, Sendable { case picture, video }

    enum Refusal: Equatable, Sendable {
        /// Not a picture or a video this tool edits (a text file, an .mkv, a folder).
        case unsupported
        case missing
        case tooBig
    }

    /// Decides from the name and the file's facts, before anything reads it. What is inside is checked again on opening.
    static func check(path: String, facts: LuskoFileFacts) -> Result<Kind, RefusalError> {
        let ext = (path as NSString).pathExtension.lowercased()
        let kind: Kind
        if pictureExtensions.contains(ext) { kind = .picture }
        else if videoExtensions.contains(ext) { kind = .video }
        else { return .failure(RefusalError(refusal: .unsupported)) }
        guard path.hasPrefix("/"), !path.contains("\0"), facts.exists else { return .failure(RefusalError(refusal: .missing)) }
        guard facts.isRegularFile else { return .failure(RefusalError(refusal: .unsupported)) }
        guard kind == .video || facts.size <= maxPictureBytes else { return .failure(RefusalError(refusal: .tooBig)) }
        return .success(kind)
    }

    struct RefusalError: Error, Equatable { let refusal: Refusal }

    // MARK: Names

    /// "Beach.heic" becomes "Beach edited.jpg", then "Beach edited 2.jpg". A copy of a copy counts on instead of becoming
    /// "Beach edited edited".
    static func copyName(of fileName: String, word: String, fileExtension: String, number: Int) -> String {
        var stem = (fileName as NSString).deletingPathExtension
        let suffix = " \(word)"
        if let range = stem.range(of: suffix, options: .backwards) {
            let rest = stem[range.upperBound...]
            if range.lowerBound > stem.startIndex,
               rest.isEmpty || (rest.first == " " && rest.dropFirst().allSatisfy(\.isNumber) && rest.count > 1) {
                stem = String(stem[..<range.lowerBound])
            }
        }
        if stem.isEmpty { stem = "Lusko" }
        return name(stem: stem, ending: number <= 1 ? "\(suffix).\(fileExtension)" : "\(suffix) \(number).\(fileExtension)")
    }

    /// The longest name the file system takes, in bytes.
    static let longestName = 255

    /// `stem` and `ending`, with the stem cut short when the two together would be too long for a file.
    static func name(stem: String, ending: String) -> String {
        var stem = stem
        while !stem.isEmpty, stem.utf8.count + ending.utf8.count > longestName { stem.removeLast() }
        return stem + ending
    }

    // MARK: Writing

    enum WriteError: Error, Equatable {
        /// The chosen file is the one being edited.
        case original
        case failed
    }

    /// True when both names lead to the same file: the same path, a link to it, or a second name for it.
    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        let a = a.resolvingSymlinksInPath(), b = b.resolvingSymlinksInPath()
        if a.standardizedFileURL.path == b.standardizedFileURL.path { return true }
        let key = URLResourceKey.fileResourceIdentifierKey
        guard let first = try? a.resourceValues(forKeys: [key]).fileResourceIdentifier,
              let second = try? b.resourceValues(forKeys: [key]).fileResourceIdentifier else { return false }
        return first.isEqual(second)
    }

    /// Writes a new file beside or away from the original under the first free name. It lands complete or not at all, and
    /// moving it into place fails rather than replacing whatever took the name meanwhile.
    static func writeCopy(_ data: Data, of source: URL, to folder: URL, word: String, fileExtension: String) throws -> URL {
        let files = FileManager.default
        let working = folder.appendingPathComponent(".lusko-edit-\(UUID().uuidString)")
        do { try data.write(to: working, options: .withoutOverwriting) } catch { throw WriteError.failed }
        for number in 1...9_999 {
            let target = folder.appendingPathComponent(copyName(of: source.lastPathComponent, word: word,
                                                                fileExtension: fileExtension, number: number))
            if files.fileExists(atPath: target.path) { continue }
            do {
                try files.moveItem(at: working, to: target)
                return target
            } catch {
                if files.fileExists(atPath: target.path) { continue }
                break
            }
        }
        try? files.removeItem(at: working)
        throw WriteError.failed
    }

    /// Writes to the exact place a save panel gave, whose own question already covered replacing another file. Never the
    /// original, whatever name it was reached by.
    static func write(_ data: Data, of source: URL, to target: URL, alsoKeeping originals: [URL] = []) throws {
        guard !([source] + originals).contains(where: { isSameFile($0, target) }) else { throw WriteError.original }
        do { try data.write(to: target, options: .atomic) } catch { throw WriteError.failed }
    }
}

/// How many undo steps of a large picture are kept. Each step holds a whole picture, and what its sliders and background are
/// worked out from (`LuskoEditFileRecipe.layers`). What a step shares with the one before costs nothing.
enum LuskoEditFileUndo {
    static let limit = 60
    static let budget = 1_500_000_000
    /// Always kept, however large the picture is.
    static let leastSteps = 5

    typealias Held = (picture: ObjectIdentifier, bytes: Int)

    static func held(_ pictures: [CGImage]) -> [Held] { pictures.map { (ObjectIdentifier($0), $0.bytesPerRow * $0.height) } }

    /// How many of the oldest steps to forget. `steps` are the pictures each step in the undo list holds, oldest first.
    static func stepsToForget(_ steps: [[Held]],
                              limit: Int = limit, budget: Int = budget) -> Int {
        var forget = max(0, steps.count - limit)
        while steps.count - forget > leastSteps {
            var seen: Set<ObjectIdentifier> = []
            let total = steps.dropFirst(forget).joined().reduce(0) { seen.insert($1.picture).inserted ? $0 + $1.bytes : $0 }
            if total <= budget { break }
            forget += 1
        }
        return forget
    }
}
