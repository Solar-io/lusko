// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter's decisions: what kind a file is, what it can become, which jobs need ffmpeg, the size limit, and what a new
// copy is called. TEST-LINKED and PURE except `install`, which the tests run in a folder of their own.

import Foundation

enum LuskoConvertKind: String, CaseIterable, Equatable, Sendable {
    case picture, video, audio

    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "ts",
                                               "mts", "m2ts", "3gp"]
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "oga", "opus", "wma",
                                               "caf", "amr"]
    /// Containers macOS does not read, so they go straight to ffmpeg.
    static let ffmpegOnlyExtensions: Set<String> = ["mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "mts", "m2ts",
                                                    "ogg", "oga", "opus", "wma"]

    /// Judged by the name. What is inside is checked when it is read.
    static func of(_ url: URL) -> LuskoConvertKind? {
        let ext = url.pathExtension.lowercased()
        if LuskoEditFilePlan.pictureExtensions.contains(ext) { return .picture }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        return nil
    }

    static var allExtensions: Set<String> {
        LuskoEditFilePlan.pictureExtensions.union(videoExtensions).union(audioExtensions).union(["pdf"])
    }

    /// PDFs are not a kind: their pages are laid out on a board of their own (`LuskoConvertPDFBoard`).
    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// Whether to offer the Converter for a file, by its name. What the Shelf and the command bar ask. Not for .ts, which is
    /// far more often source code than video; dropped on the window it is still tried.
    static func takes(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext != "ts" && allExtensions.contains(ext)
    }
}

/// What a file can become. The raw value is what is remembered.
enum LuskoConvertFormat: String, CaseIterable, Equatable, Sendable {
    case jpeg, png, heic, webp, avif, tiff, gif, pdf
    case mp4, webm, animatedGIF
    case m4a, mp3, wav, flac, aiff, opus

    /// The kind of file that comes out.
    var output: LuskoConvertKind {
        switch self {
        case .jpeg, .png, .heic, .webp, .avif, .tiff, .gif, .pdf: return .picture
        case .mp4, .webm, .animatedGIF: return .video
        case .m4a, .mp3, .wav, .flac, .aiff, .opus: return .audio
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .animatedGIF: return "gif"
        default: return rawValue
        }
    }

    /// The same word in every language.
    var name: String {
        switch self {
        case .animatedGIF: return "GIF"
        case .jpeg: return "JPEG"
        default: return rawValue.uppercased()
        }
    }

    /// The type Edit File writes, for the pictures macOS itself writes.
    var pictureFormat: LuskoEditFileFormat? {
        output == .picture ? LuskoEditFileFormat(rawValue: rawValue) : nil
    }

    /// macOS cannot write these.
    var writtenByFFmpeg: Bool { [.webp, .webm, .mp3, .opus].contains(self) }

    /// Takes the sound out of a video, or converts a sound file.
    var isSound: Bool { output == .audio }

    /// What a file of `kind` can become on this Mac. Formats that need ffmpeg are listed even without it, and say so when
    /// they are run.
    static func choices(for kind: LuskoConvertKind,
                        writable: Set<String> = LuskoEditFileFormat.writableTypes) -> [LuskoConvertFormat] {
        switch kind {
        case .picture:
            return allCases.filter { format in
                guard format.output == .picture else { return false }
                guard let own = format.pictureFormat else { return true }
                return own == .pdf || writable.contains(own.typeIdentifier)
            }
        case .video: return allCases.filter { $0.output == .video || $0.output == .audio }
        case .audio: return allCases.filter { $0.output == .audio }
        }
    }

    static func starting(for kind: LuskoConvertKind) -> LuskoConvertFormat {
        switch kind {
        case .picture: return .jpeg
        case .video: return .mp4
        case .audio: return .m4a
        }
    }
}

enum LuskoConvertLimit {
    /// The sizes offered, in MB of a million bytes.
    static let presets: [Double] = [1, 2, 5, 10, 25, 100]

    /// Nil when it is not a size: zero, negative, not a number, or past a terabyte.
    static func bytes(megabytes: Double) -> Int? {
        guard megabytes.isFinite, megabytes >= 0.01, megabytes <= 1_000_000 else { return nil }
        return Int((megabytes * 1_000_000).rounded())
    }

    /// What somebody typed: "2.5", or "2,5" where a comma is the decimal point.
    static func megabytes(typed: String) -> Double? {
        guard let value = Double(typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              bytes(megabytes: value) != nil else { return nil }
        return value
    }
}

/// What a video will come out as, said before it is converted.
enum LuskoConvertExpectation: Equatable, Sendable {
    /// The size picked, or the source's own.
    case exact(width: Int, height: Int, limit: Int?)
    /// Lusko chooses: the first pass is written at this size, and a picture that is easy to encode is taken higher.
    case atLeast(width: Int, height: Int, limit: Int)
    /// Nothing that could be watched fits.
    case cannotFit

    /// Nil for a copy without pictures.
    static func video(_ picture: LuskoConvertMedia.Picture, format: LuskoConvertFormat, limit: Int?,
                      resolution: MediaResolution?, crop: MediaCrop) -> LuskoConvertExpectation? {
        guard format.output == .video else { return nil }
        let shape = crop.size(in: picture.size)
        var chosen = resolution?.size(for: shape) ?? shape
        if format == .animatedGIF {
            if resolution == nil, chosen.width > CGFloat(LuskoConvertEngine.gifWidth) {
                let width = CGFloat(LuskoConvertEngine.gifWidth)
                chosen = CGSize(width: width, height: (chosen.height * width / chosen.width).rounded())
            }
            // A GIF over its limit drops frames and then pixels, so no size is promised for one.
            return limit.map { .atLeast(width: Int(chosen.width), height: Int(chosen.height), limit: $0) }
                ?? .exact(width: Int(chosen.width), height: Int(chosen.height), limit: nil)
        }
        guard let limit else { return .exact(width: Int(chosen.width), height: Int(chosen.height), limit: nil) }
        let budget = min(Int64(limit), max(1_000_000, Int64(picture.bytes) * 3 / 2))
        guard let plan = MediaSupport.videoSizePlan(targetBytes: budget, duration: picture.seconds, sourceSize: picture.size,
                                                    frameRate: picture.frameRate, hasAudio: picture.hasSound,
                                                    resolution: resolution, crop: crop) else { return .cannotFit }
        let width = Int(plan.size.width), height = Int(plan.size.height)
        return resolution != nil || plan.size == shape ? .exact(width: width, height: height, limit: limit)
            : .atLeast(width: width, height: height, limit: limit)
    }
}

/// One way to write sound: kbit/s, and the most samples a second and channels it is given.
struct LuskoConvertSoundRung: Equatable, Sendable {
    var kilobits: Int
    var sampleRate: Int
    var channels: Int

    static let usual = 192
    static let all: [LuskoConvertSoundRung] = [
        .init(kilobits: 192, sampleRate: 48_000, channels: 2), .init(kilobits: 160, sampleRate: 48_000, channels: 2),
        .init(kilobits: 128, sampleRate: 48_000, channels: 2), .init(kilobits: 96, sampleRate: 48_000, channels: 2),
        .init(kilobits: 64, sampleRate: 44_100, channels: 2), .init(kilobits: 48, sampleRate: 32_000, channels: 2),
        .init(kilobits: 32, sampleRate: 22_050, channels: 1), .init(kilobits: 24, sampleRate: 22_050, channels: 1),
        .init(kilobits: 16, sampleRate: 16_000, channels: 1),
    ]

    /// Best first. With a limit, only the rates the whole length has room for. Empty when none has.
    static func ladder(seconds: Double, limit: Int?) -> [LuskoConvertSoundRung] {
        guard let limit else { return [all[0]] }
        guard seconds.isFinite, seconds > 0 else { return [] }
        // A little under, for the container around the sound.
        let room = Double(limit) * 8 * 0.98 / seconds / 1000
        return all.filter { Double($0.kilobits) <= room }
    }
}

enum LuskoConvertNaming {
    /// Moves a finished file into `folder` as "Beach.png" if that name is free, else "Beach converted.png", then "Beach
    /// converted 2.png". A move fails rather than replacing whatever has the name, so nothing is ever written over.
    static func install(_ staged: URL, of source: URL, to folder: URL, word: String, fileExtension: String) -> URL? {
        let files = FileManager.default
        let stem = (source.lastPathComponent as NSString).deletingPathExtension
        for number in 0...9_999 {
            let name = number == 0 ? LuskoEditFilePlan.name(stem: stem.isEmpty ? "Lusko" : stem, ending: ".\(fileExtension)")
                : LuskoEditFilePlan.copyName(of: source.lastPathComponent, word: word, fileExtension: fileExtension, number: number)
            let target = folder.appendingPathComponent(name)
            // A broken link has no file behind it but still holds the name.
            if (try? files.attributesOfItem(atPath: target.path)) != nil { continue }
            do {
                try files.moveItem(at: staged, to: target)
                return target
            } catch {
                if (try? files.attributesOfItem(atPath: target.path)) != nil { continue }
                return nil
            }
        }
        return nil
    }
}
