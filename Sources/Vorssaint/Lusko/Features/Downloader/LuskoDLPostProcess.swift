// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. The pure planner: (options, URL) -> yt-dlp argv (docs/lusko/WPI-DOWNLOADER.md §3.2,
// §4.5). Every flag combination is testable without a network or a binary.
//
// SECURITY RULES this file enforces (each has a test that fails when it is broken):
//   * The result is an argv ARRAY. Nothing here builds a shell string.
//   * The URL is the LAST element and is preceded by `--`, so a URL can never become a flag.
//   * The URL must already be a validated http(s) URL (`LuskoDLInput`); the planner takes a `URL`,
//     not a `String`, and re-checks the scheme.
//   * The destination folder goes through `-P` (never into the `-o` template, where a `%` in the
//     folder name would be expanded) and filenames are `--restrict-filenames` ASCII, so a title
//     cannot carry a path separator out of the chosen folder.
//   * `--ignore-config` so a user's own yt-dlp config cannot add `--exec` behind our back.
//
// TEST-LINKED and PURE.

import Foundation

struct LuskoDLOptions: Codable, Equatable, Sendable {
    enum Mode: Codable, Equatable, Sendable {
        /// Best video and audio, merged to MP4.
        case best
        /// Best at or below this height, merged to MP4.
        case maxHeight(Int)
        /// One format id from the probe (it may need an audio stream added by yt-dlp).
        case format(String)
        /// Audio only, extracted to this container.
        case audioOnly(AudioFormat)
    }

    enum AudioFormat: String, Codable, Equatable, Sendable { case m4a, mp3, opus }

    /// Absolute path of the folder the file lands in.
    var destination: String
    var mode: Mode = .best
    /// Prefer H.264/AAC so the file plays on an iPhone (spec §7.5: default order picks AV1+Opus).
    var preferCompatible: Bool = true
    /// Playlists are off by default (F12 is a Plus feature).
    var playlist: Bool = false
    /// Bytes per second cap, or nil for none.
    var rateLimit: Int?
    /// D4. `.best` keeps the behaviour above (`mode`, `preferCompatible`); the other profiles
    /// decide the format selection themselves and the result is verified against them.
    var profile: LuskoDLOutputProfile = .best
    /// D4. Subtitles, thumbnail, metadata, height cap. All off by default.
    var extras: LuskoDLExtras = LuskoDLExtras()
    /// F14. The browser whose logins yt-dlp may use for this job (its NAME only; never a cookie).
    /// nil = none, which is what every job from before F14 decodes to.
    var browser: LuskoDLBrowser?
    /// Page resolver: the page a resolved media id came from, sent as `--referer`. Validated on
    /// the way in (`LuskoDLReferer`) and again in the planner; nil for every ordinary job.
    var referer: String?
    /// Page resolver: the page's own title, used as the file-name stem instead of the media's
    /// (`ScreenRecorderProject65`). Plain characters only (`LuskoDLPageResolver.filenameStem`).
    var filenameTitle: String?

    init(destination: String, mode: Mode = .best, preferCompatible: Bool = true,
         playlist: Bool = false, rateLimit: Int? = nil,
         profile: LuskoDLOutputProfile = .best, extras: LuskoDLExtras = LuskoDLExtras(),
         browser: LuskoDLBrowser? = nil, referer: String? = nil, filenameTitle: String? = nil) {
        self.destination = destination
        self.mode = mode
        self.preferCompatible = preferCompatible
        self.playlist = playlist
        self.rateLimit = rateLimit
        self.profile = profile
        self.extras = extras
        self.browser = browser
        self.referer = referer
        self.filenameTitle = filenameTitle
    }

    /// Queue files written before D4 have no `profile` or `extras`; they decode as `.best` / none.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        destination = try c.decode(String.self, forKey: .destination)
        mode = try c.decode(Mode.self, forKey: .mode)
        preferCompatible = try c.decode(Bool.self, forKey: .preferCompatible)
        playlist = try c.decode(Bool.self, forKey: .playlist)
        rateLimit = try c.decodeIfPresent(Int.self, forKey: .rateLimit)
        profile = try c.decodeIfPresent(LuskoDLOutputProfile.self, forKey: .profile) ?? .best
        extras = try c.decodeIfPresent(LuskoDLExtras.self, forKey: .extras) ?? LuskoDLExtras()
        // An unknown browser name in a queue file means "none", never a guess.
        browser = (try? c.decodeIfPresent(LuskoDLBrowser.self, forKey: .browser)) ?? nil
        referer = LuskoDLReferer.validated(try? c.decodeIfPresent(String.self, forKey: .referer))
        filenameTitle = (try? c.decodeIfPresent(String.self, forKey: .filenameTitle)) ?? nil
    }
}

enum LuskoDLPlanError: Error, Equatable, Sendable {
    case badURL
    case badDestination
    case badFormat
    case badLanguage
}

enum LuskoDLPostProcess {
    /// `%(title).120B` caps the title at 120 BYTES so a long title cannot exceed the filesystem's
    /// 255-byte name limit once ` [id].ext` and `.part` are added.
    static let outputTemplate = "%(title).120B [%(id)s].%(ext)s"

    static let downloadProgressTemplate = "download:" + LuskoDLProgressParser.downloadMarker + "%(progress)j"
    static let postprocessProgressTemplate =
        "postprocess:" + LuskoDLProgressParser.postprocessMarker
        + "{\"p\":%(progress.postprocessor)j,\"s\":%(progress.status)j,\"f\":%(info.filepath)j}"

    /// Format ids come from yt-dlp's probe output; accept only the characters it uses so an id can
    /// never smuggle in a selector operator or a flag. It must also start with a letter or digit,
    /// so no id can look like an option.
    static func isSafeFormatID(_ id: String) -> Bool {
        func alnum(_ v: UInt32) -> Bool { (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122) }
        guard !id.isEmpty, id.count <= 64, let first = id.unicodeScalars.first, alnum(first.value) else { return false }
        return id.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 97 && $0.value <= 122) || $0 == "-" || $0 == "_" || $0 == "."
        }
    }

    /// Flags shared by the probe and the download.
    /// F14: `--cookies-from-browser <name>` comes from the `LuskoDLBrowser` enum only.
    /// Page resolver: `--referer <url>` only when `LuskoDLReferer` accepts the value.
    static func commonArguments(ffmpegDirectory: String, browser: LuskoDLBrowser? = nil,
                                referer: String? = nil) -> [String] {
        var args = ["--ignore-config", "--no-colors", "--ffmpeg-location", ffmpegDirectory]
        if let referer = LuskoDLReferer.validated(referer) { args += ["--referer", referer] }
        if let browser { args += ["--cookies-from-browser", browser.ytdlpName] }
        return args
    }

    /// The probe: `-J --no-playlist`, JSON on stdout.
    /// With a browser set the warnings stay on: a Keychain or cookie-decrypt failure is only
    /// reported as a WARNING, and `LuskoDLFailure.classify` needs it to tell the person why.
    static func probeArguments(url: URL, ffmpegDirectory: String, browser: LuskoDLBrowser? = nil,
                               referer: String? = nil) throws -> [String] {
        try requireHTTP(url)
        var args = commonArguments(ffmpegDirectory: ffmpegDirectory, browser: browser, referer: referer)
            + ["-J", "--no-playlist"]
        if browser == nil { args.append("--no-warnings") }
        return args + ["--", url.absoluteString]
    }

    /// The download.
    static func downloadArguments(url: URL, options: LuskoDLOptions, ffmpegDirectory: String) throws -> [String] {
        try requireHTTP(url)
        guard LuskoDLInput.validateDestination(options.destination) else { throw LuskoDLPlanError.badDestination }

        var args = commonArguments(ffmpegDirectory: ffmpegDirectory, browser: options.browser,
                                   referer: options.referer)
        args += [options.playlist ? "--yes-playlist" : "--no-playlist",
                 "--continue",          // resume a .part file after a pause, crash or relaunch
                 "--newline",
                 "--progress-template", downloadProgressTemplate,
                 "--progress-template", postprocessProgressTemplate,
                 "--restrict-filenames",
                 "-P", options.destination,
                 "-o", outputTemplate(for: options)]
        if let limit = options.rateLimit, limit > 0 { args += ["--limit-rate", String(limit)] }

        let extras = options.extras
        let cap = try effectiveCap(mode: options.mode, extras: extras)
        switch options.profile {
        case .audioOnly(let format, let quality):
            guard LuskoDLOutputProfile.audioQualityRange.contains(quality) else { throw LuskoDLPlanError.badFormat }
            args += audioSelection(format: format, quality: quality)
        case .mp4Compatible:
            if case .format(let id) = options.mode {
                guard isSafeFormatID(id) else { throw LuskoDLPlanError.badFormat }
                args += ["-f", "\(id)+ba/\(id)", "-S", "vcodec:h264,acodec:aac,res,ext:mp4:m4a", "--merge-output-format", "mp4"]
            } else {
                args += LuskoDLOutputProfile.videoSelection(profile: .mp4Compatible, cap: cap)
            }
        case .best:
            switch options.mode {
            case .best, .maxHeight:
                args += videoSelection(maxHeight: cap, compatible: options.preferCompatible)
            case .format(let id):
                guard isSafeFormatID(id) else { throw LuskoDLPlanError.badFormat }
                // `+ba/b`: a video-only format gets the best audio added; a combined one stands alone.
                args += ["-f", "\(id)+ba/\(id)", "--merge-output-format", "mp4"]
            case .audioOnly(let format):
                args += audioSelection(format: format, quality: 0)
            }
        }
        var isAudio = false
        if case .audioOnly = options.profile { isAudio = true }
        if options.profile == .best, case .audioOnly = options.mode { isAudio = true }
        args += try extras.arguments(forAudioOnly: isAudio)
        args += ["--", url.absoluteString]
        return args
    }

    /// The page's title as the stem when the resolver supplied one; the media's own otherwise.
    /// `filenameStem` never lets a `%` or a path separator through, so it cannot be expanded.
    static func outputTemplate(for options: LuskoDLOptions) -> String {
        guard let title = options.filenameTitle, let stem = LuskoDLPageResolver.filenameStem(title) else { return outputTemplate }
        return stem + " [%(id)s].%(ext)s"
    }

    private static func audioSelection(format: LuskoDLOptions.AudioFormat, quality: Int) -> [String] {
        ["-f", "ba/b", "-x", "--audio-format", format.rawValue, "--audio-quality", String(quality)]
    }

    /// The tighter of the legacy `.maxHeight` mode and the extras' cap; both range-checked.
    private static func effectiveCap(mode: LuskoDLOptions.Mode, extras: LuskoDLExtras) throws -> Int? {
        var caps: [Int] = []
        if case .maxHeight(let h) = mode { caps.append(h) }
        if let h = extras.maxHeight { caps.append(h) }
        guard caps.allSatisfy({ LuskoDLExtras.heightRange.contains($0) }) else { throw LuskoDLPlanError.badFormat }
        return caps.min()
    }

    private static func videoSelection(maxHeight: Int?, compatible: Bool) -> [String] {
        var args: [String] = []
        if let h = maxHeight {
            args += ["-f", "bv*[height<=\(h)]+ba/b[height<=\(h)]"]
        } else {
            args += ["-f", "bv*+ba/b"]
        }
        // Resolution before audio codec: otherwise YouTube's combined 360p format (H.264 + AAC) beats 1080p video-only.
        if compatible { args += ["-S", "vcodec:h264,res,acodec:aac"] }
        args += ["--merge-output-format", "mp4"]
        return args
    }

    // MARK: Re-encode (D4)

    /// Where the re-encoded file goes: `<stem>.recode.mp4` beside the original. nil unless the
    /// input is an absolute path with an extension.
    static func recodeTemporaryPath(for input: String) -> String? {
        stem(of: input).map { $0 + ".recode.mp4" }
    }

    /// The final name after a re-encode: the same stem with `.mp4`.
    static func recodeFinalPath(for input: String) -> String? {
        stem(of: input).map { $0 + ".mp4" }
    }

    private static func stem(of input: String) -> String? {
        guard input.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: input)
        guard !url.pathExtension.isEmpty else { return nil }
        return url.deletingPathExtension().path
    }

    /// yt-dlp's own `--recode-video` skips a file that is already in the target container, which
    /// is exactly the case here (AV1 + Opus inside an .mp4), so Lusko runs the bundled ffmpeg
    /// itself, and only when ffprobe showed the result is not H.264 + AAC.
    /// `-map 0:V:0` is the first REAL video stream (cover art is left out), `-pix_fmt yuv420p`
    /// is what iOS decodes, `+faststart` puts the index first so it plays while it streams.
    static func recodeArguments(input: String, output: String) -> [String]? {
        guard input.hasPrefix("/"), output.hasPrefix("/") else { return nil }
        return ["-nostdin", "-y", "-v", "error", "-i", input,
                "-map", "0:V:0", "-map", "0:a:0?", "-map", "0:s?",
                "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-b:a", "192k", "-c:s", "mov_text",
                "-map_metadata", "0", "-movflags", "+faststart",
                "-f", "mp4", output]
    }

    private static func requireHTTP(_ url: URL) throws {
        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https", url.host?.isEmpty == false else { throw LuskoDLPlanError.badURL }
    }
}
