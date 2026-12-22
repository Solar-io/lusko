// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D4. What the finished file must BE (docs/lusko/WPI-DOWNLOADER.md F4, F5, F13): an output
// profile (best / MP4 that plays on an iPhone / audio only) plus the optional extras (subtitles,
// thumbnail, metadata, a height cap). The panel binds to these values; the planner
// (`LuskoDLPostProcess.downloadArguments`) turns them into argv; `LuskoDLProbeReport` checks the
// result against them after the download.
//
// SECURITY: nothing here carries a free string into argv. Languages are matched against a strict
// code pattern, heights and qualities are range-checked, formats are enums.
//
// TEST-LINKED and PURE.

import Foundation

// MARK: - Strings (own enum: D4 does not touch LuskoDLStrings)

enum LuskoDLProfileStrings {
    static let profileUnmet = "The download finished, but the file is not in the format you chose."
    static let noVideo = "The file has no video."
    static let videoNotH264 = "The video is not H.264, so an iPhone or iPad may not play it."
    static let noAudio = "The file has no sound."
    static let audioNotAAC = "The sound is not AAC, so an iPhone or iPad may not play it."
    static let hasVideo = "An audio-only download still contains a video stream."
    static let wrongContainer = "The file is not in the container you chose (MP4, or the chosen audio format)."
    static let wrongAudioCodec = "The audio is not in the chosen format."
    static let unreadable = "The finished file could not be checked."
}

// MARK: - Profile and extras

enum LuskoDLOutputProfile: Codable, Equatable, Sendable {
    /// Whatever yt-dlp's default order picks, merged to MP4 (the original D1 behaviour).
    case best
    /// H.264 video + AAC audio in an .mp4 that an iPhone or iPad plays (spec section 7 finding 5).
    case mp4Compatible
    /// No video: the audio extracted to `format`; `quality` is yt-dlp's 0 (best) to 10 (worst) scale.
    case audioOnly(format: LuskoDLOptions.AudioFormat, quality: Int)

    static let audioQualityRange = 0...10

    /// A file name extension the profile promises, or nil for `.best`.
    var requiredExtension: String? {
        switch self {
        case .best: return nil
        case .mp4Compatible: return "mp4"
        case .audioOnly(let format, _): return format.rawValue
        }
    }
}

struct LuskoDLExtras: Codable, Equatable, Sendable {
    /// Subtitle language codes to download and embed. Empty = subtitles off (the default).
    var subtitleLanguages: [String] = []
    var embedThumbnail: Bool = false
    var embedMetadata: Bool = false
    /// Largest video height wanted, e.g. 1080. nil = no cap. Ignored for audio-only.
    var maxHeight: Int?

    static let maxLanguages = 8
    static let heightRange = 1...8640

    init(subtitleLanguages: [String] = [], embedThumbnail: Bool = false,
         embedMetadata: Bool = false, maxHeight: Int? = nil) {
        self.subtitleLanguages = subtitleLanguages
        self.embedThumbnail = embedThumbnail
        self.embedMetadata = embedMetadata
        self.maxHeight = maxHeight
    }

    /// Old queue files have no `extras` at all and new ones may omit any key.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subtitleLanguages = try c.decodeIfPresent([String].self, forKey: .subtitleLanguages) ?? []
        embedThumbnail = try c.decodeIfPresent(Bool.self, forKey: .embedThumbnail) ?? false
        embedMetadata = try c.decodeIfPresent(Bool.self, forKey: .embedMetadata) ?? false
        maxHeight = try c.decodeIfPresent(Int.self, forKey: .maxHeight)
    }

    /// `en`, `fr`, `pt-BR`, `zh-Hans`, `es-419`: a 2 or 3 letter primary tag plus up to two
    /// alphanumeric subtags. No commas, dots, stars, dashes at the edges or anything else a
    /// yt-dlp `--sub-langs` pattern (which is a regex list) could read as syntax.
    static func isSafeLanguageCode(_ code: String) -> Bool {
        let parts = code.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), code.utf8.count <= 12 else { return false }
        func ascii(_ s: Substring, letters: Bool) -> Bool {
            !s.isEmpty && s.unicodeScalars.allSatisfy {
                ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
                    || (!letters && $0.value >= 48 && $0.value <= 57)
            }
        }
        guard (2...3).contains(parts[0].count), ascii(parts[0], letters: true) else { return false }
        return parts.dropFirst().allSatisfy { (1...8).contains($0.count) && ascii($0, letters: false) }
    }

    /// The argv fragment for the extras, or a plan error naming what was wrong.
    func arguments(forAudioOnly audioOnly: Bool) throws -> [String] {
        var args: [String] = []
        if !audioOnly && !subtitleLanguages.isEmpty {
            guard subtitleLanguages.count <= Self.maxLanguages,
                  subtitleLanguages.allSatisfy(Self.isSafeLanguageCode) else { throw LuskoDLPlanError.badLanguage }
            args += ["--write-subs", "--sub-langs", subtitleLanguages.joined(separator: ","), "--embed-subs"]
        }
        if embedThumbnail {
            // YouTube serves WebP, which cannot be embedded in MP4/M4A/MP3; JPEG can.
            args += ["--convert-thumbnails", "jpg", "--embed-thumbnail"]
        }
        if embedMetadata { args += ["--embed-metadata"] }
        return args
    }
}

// MARK: - Planning helpers

extension LuskoDLOutputProfile {
    /// The format-selection flags for a video download under this profile and height cap.
    static func videoSelection(profile: LuskoDLOutputProfile, cap: Int?) -> [String] {
        var args = ["-f", cap.map { "bv*[height<=\($0)]+ba/b[height<=\($0)]" } ?? "bv*+ba/b"]
        if profile == .mp4Compatible {
            // H.264 before resolution; resolution before audio, so a combined 360p H.264+AAC format cannot beat
            // 1080p video-only; then AAC, then MP4/M4A containers.
            args += ["-S", "vcodec:h264,res,acodec:aac,ext:mp4:m4a"]
        }
        args += ["--merge-output-format", "mp4"]
        return args
    }

    /// True when `media` has no H.264 video plus AAC audio (separate or combined) at or under `cap`,
    /// i.e. an `.mp4Compatible` download will have to be re-encoded after it arrives. For the panel
    /// to say so before the user starts it; the engine checks the real file regardless.
    static func needsReencode(media: LuskoDLMedia, cap: Int?) -> Bool {
        func isH264(_ c: String?) -> Bool { c?.lowercased().hasPrefix("avc1") == true || c?.lowercased() == "h264" }
        func isAAC(_ c: String?) -> Bool { c?.lowercased().hasPrefix("mp4a") == true || c?.lowercased() == "aac" }
        let videos = media.formats.filter { $0.hasVideo && isH264($0.videoCodec) && (cap == nil || ($0.height ?? 0) <= cap!) }
        guard !videos.isEmpty else { return true }
        if videos.contains(where: { isAAC($0.audioCodec) }) { return false }
        return !media.formats.contains { $0.isAudioOnly && isAAC($0.audioCodec) }
    }
}
