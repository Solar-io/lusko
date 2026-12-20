// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D3. `config.json` -> `extras["downloader"]` (docs/lusko/WPI-DOWNLOADER.md §3.1,
// LuskoDLSettings). The same arrangement as Cloud Mount and Capture+: no edit to
// `LuskoConfigDocument`, which keeps unknown top-level keys verbatim, and this codec does the
// same one level down.
//
//   "downloader": { "version": 1, "destination": "~/Downloads", "format": "1080" }
//
// Owner decision (2026-10-17): the destination is a LOCAL folder only. A value that is not an
// absolute or `~/` path falls back to the default instead of failing, like every other
// user-editable Lusko setting. A newer `version` is read for what this build understands but
// never rewritten.
//
// D5 adds optional keys to the same section (all back-compatible, see `init(json:)`):
//   "mp4Compatible": false, "audioQuality": "best", "subtitles": false, "subtitleLanguages": ["en"],
//   "embedThumbnail": false, "embedMetadata": false, "engineAutoUpdate": true
//
// The format picker offers exactly the modes `LuskoDLOptions.Mode` can plan: best, a height cap,
// or audio only (m4a/mp3). `.format(id)` needs a probe BEFORE the job is queued, which the queue
// does not do (it probes inside the job), so it is not offered here.
//
// TEST-LINKED and PURE.

import Foundation

/// One choice in the format picker. `storageValue` is what `config.json` holds.
enum LuskoDLFormatChoice: Equatable, Sendable, CaseIterable {
    case best
    case height2160
    case height1440
    case height1080
    case height720
    case height480
    case audioM4A
    case audioMP3
    case audioOpus

    static let `default` = LuskoDLFormatChoice.best

    var mode: LuskoDLOptions.Mode {
        switch self {
        case .best:       return .best
        case .height2160: return .maxHeight(2160)
        case .height1440: return .maxHeight(1440)
        case .height1080: return .maxHeight(1080)
        case .height720:  return .maxHeight(720)
        case .height480:  return .maxHeight(480)
        case .audioM4A:   return .audioOnly(.m4a)
        case .audioMP3:   return .audioOnly(.mp3)
        case .audioOpus:  return .audioOnly(.opus)
        }
    }

    var isAudioOnly: Bool { if case .audioOnly = mode { return true } else { return false } }

    var storageValue: String {
        switch self {
        case .best:       return "best"
        case .height2160: return "2160"
        case .height1440: return "1440"
        case .height1080: return "1080"
        case .height720:  return "720"
        case .height480:  return "480"
        case .audioM4A:   return "m4a"
        case .audioMP3:   return "mp3"
        case .audioOpus:  return "opus"
        }
    }

    init?(storageValue: String) {
        guard let match = Self.allCases.first(where: { $0.storageValue == storageValue }) else { return nil }
        self = match
    }

    /// The choice a job's mode came from, for its row. nil for a probed format id.
    init?(mode: LuskoDLOptions.Mode) {
        guard let match = Self.allCases.first(where: { $0.mode == mode }) else { return nil }
        self = match
    }

    /// The menu item.
    var title: String { LuskoDLStrings.formatTitle(self) }
    /// The closed picker and the row's subline: a word or two.
    var shortTitle: String { LuskoDLStrings.formatShortTitle(self) }
}

struct LuskoDLSettings: Equatable, Sendable {
    static let extrasKey = "downloader"
    static let currentVersion = 1
    static let defaultDestination = "~/Downloads"
    static let defaultSubtitleLanguages = ["en"]

    var version = LuskoDLSettings.currentVersion
    /// As written: `~/…` or an absolute path. Use `resolvedDestination(home:)` for a real path.
    var destination = LuskoDLSettings.defaultDestination
    var format = LuskoDLFormatChoice.default
    /// D5. H.264 + AAC in an .mp4 that plays on an iPhone or iPad (`LuskoDLOutputProfile.mp4Compatible`).
    /// Ignored for the audio formats. Off by default, which keeps the pre-D5 behaviour.
    var compatibleMP4 = false
    /// D5. Used when `format` is an audio format.
    var audioQuality = LuskoDLAudioQuality.default
    /// D5. Subtitles are off by default; `subtitleLanguages` is remembered while they are off.
    var subtitlesEnabled = false
    var subtitleLanguages = LuskoDLSettings.defaultSubtitleLanguages
    var embedThumbnail = false
    var embedMetadata = false
    /// D5. Check GitHub once a day for a newer yt-dlp (`LuskoDLUpdater`). On by default.
    var autoUpdateEngine = true
    /// F14. Whose logins yt-dlp may use; nil = None. Only a name from the enum is ever stored or sent.
    var loginBrowser: LuskoDLBrowser?
    /// Keys of the section this build does not know, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]
    var isNewerVersion = false

    init() {}

    init(document: LuskoConfigDocument) {
        self.init(json: document.extras[Self.extrasKey])
    }

    private static let knownKeys: Set<String> = [
        "version", "destination", "format", "mp4Compatible", "audioQuality", "subtitles", "subtitleLanguages",
        "embedThumbnail", "embedMetadata", "engineAutoUpdate", "loginBrowser",
    ]

    init(json: LuskoJSONValue?) {
        guard let object = json?.objectValue else { return }
        extras = object.filter { !Self.knownKeys.contains($0.key) }
        if let v = object["version"]?.intValue { version = v }
        isNewerVersion = version > Self.currentVersion
        if let text = object["destination"]?.stringValue, Self.isUsableDestination(text) {
            destination = text
        }
        if let text = object["format"]?.stringValue, let choice = LuskoDLFormatChoice(storageValue: text) {
            format = choice
        }
        // D5. Every key is optional and a wrong-typed or unusable value falls back to its default,
        // so a config written before D5 (or edited by hand) loads without complaint.
        if let flag = object["mp4Compatible"]?.boolValue { compatibleMP4 = flag }
        if let text = object["audioQuality"]?.stringValue, let quality = LuskoDLAudioQuality(storageValue: text) {
            audioQuality = quality
        }
        if let flag = object["subtitles"]?.boolValue { subtitlesEnabled = flag }
        if let list = object["subtitleLanguages"]?.arrayValue {
            let codes = Self.cleanLanguages(list.compactMap(\.stringValue))
            if !codes.isEmpty { subtitleLanguages = codes }
        }
        if let flag = object["embedThumbnail"]?.boolValue { embedThumbnail = flag }
        if let flag = object["embedMetadata"]?.boolValue { embedMetadata = flag }
        if let flag = object["engineAutoUpdate"]?.boolValue { autoUpdateEngine = flag }
        // F14. Anything that is not one of the five names (hand edit, wrong type) means None.
        if let text = object["loginBrowser"]?.stringValue { loginBrowser = LuskoDLBrowser(storageValue: text) }
    }

    /// `~/x`, `~` or an absolute path that is not the root folder, with no NUL.
    static func isUsableDestination(_ text: String) -> Bool {
        guard !text.contains("\0"), text.utf8.count < 1024 else { return false }
        if text == "~" || text.hasPrefix("~/") { return true }
        return text.hasPrefix("/") && text != "/"
    }

    /// The absolute folder to save into.
    func resolvedDestination(home: String) -> String {
        Self.resolve(destination, home: home)
    }

    static func resolve(_ text: String, home: String) -> String {
        if text == "~" { return home }
        if text.hasPrefix("~/") { return home + String(text.dropFirst(1)) }
        return text
    }

    /// The form to store: a folder inside home is written as `~/…`, so config.json reads the same
    /// on both Macs.
    static func storedForm(of path: String, home: String) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + String(path.dropFirst(home.count)) }
        return path
    }

    /// What a person reads: `~/Downloads` stays as is, `/Volumes/X/Videos` is shown whole.
    var displayDestination: String { destination }

    /// The last path component, for a short line ("Saved to Downloads").
    static func folderName(_ path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if trimmed == "~" { return LuskoDLStrings.homeFolder }
        return trimmed.split(separator: "/").last.map(String.init) ?? trimmed
    }

    /// The job options a new download gets. Video formats keep `format.mode` (best or a height cap,
    /// which the planner turns into `height<=N`); `compatibleMP4` selects the verified H.264 + AAC
    /// profile; the audio formats select the audio-only profile with the chosen quality. Subtitles
    /// apply to video only (the planner ignores them for audio anyway; they are left out here too so
    /// the saved job says what will happen).
    func options(home: String) -> LuskoDLOptions {
        var options = LuskoDLOptions(destination: resolvedDestination(home: home), mode: format.mode)
        if case .audioOnly(let audio) = format.mode {
            options.profile = .audioOnly(format: audio, quality: audioQuality.value)
        } else {
            options.profile = compatibleMP4 ? .mp4Compatible : .best
        }
        options.extras = LuskoDLExtras(subtitleLanguages: format.isAudioOnly ? [] : effectiveSubtitleLanguages,
                                       embedThumbnail: embedThumbnail, embedMetadata: embedMetadata)
        options.browser = loginBrowser
        return options
    }

    /// The codes sent to yt-dlp: none while subtitles are off.
    var effectiveSubtitleLanguages: [String] { subtitlesEnabled ? subtitleLanguages : [] }

    /// What a person types: "en, fr".
    var subtitleLanguagesText: String { subtitleLanguages.joined(separator: ", ") }

    /// Codes from free text: split on commas, spaces and semicolons; only safe codes
    /// (`LuskoDLExtras.isSafeLanguageCode`), no duplicates, at most `LuskoDLExtras.maxLanguages`.
    static func parseLanguages(_ text: String) -> (codes: [String], rejected: [String]) {
        let pieces = text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        let safe = pieces.filter(LuskoDLExtras.isSafeLanguageCode)
        let rejected = pieces.filter { !LuskoDLExtras.isSafeLanguageCode($0) }
        return (cleanLanguages(safe), rejected)
    }

    static func cleanLanguages(_ codes: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for code in codes where LuskoDLExtras.isSafeLanguageCode(code) && seen.insert(code).inserted {
            out.append(code)
            if out.count == LuskoDLExtras.maxLanguages { break }
        }
        return out
    }

    func json() -> LuskoJSONValue {
        var object = extras
        object["version"] = .int(Self.currentVersion)
        object["destination"] = .string(destination)
        object["format"] = .string(format.storageValue)
        // D5 keys are written only when they differ from the default, so a section nobody touched
        // keeps its pre-D5 shape and an older Lusko reading this file sees nothing it does not know.
        if compatibleMP4 { object["mp4Compatible"] = .bool(true) }
        if audioQuality != .default { object["audioQuality"] = .string(audioQuality.storageValue) }
        if subtitlesEnabled { object["subtitles"] = .bool(true) }
        if subtitleLanguages != Self.defaultSubtitleLanguages {
            object["subtitleLanguages"] = .array(subtitleLanguages.map { .string($0) })
        }
        if embedThumbnail { object["embedThumbnail"] = .bool(true) }
        if embedMetadata { object["embedMetadata"] = .bool(true) }
        if !autoUpdateEngine { object["engineAutoUpdate"] = .bool(false) }
        if let loginBrowser { object["loginBrowser"] = .string(loginBrowser.storageValue) }
        return .object(object)
    }

    /// Writes this section into `document.extras["downloader"]`. Other keys untouched. A section
    /// from a newer Lusko is left alone.
    func store(into document: inout LuskoConfigDocument) {
        guard !isNewerVersion else { return }
        document.extras[Self.extrasKey] = json()
    }
}

/// D5. The audio quality picker; yt-dlp's `--audio-quality` is 0 (best) to 10 (worst).
enum LuskoDLAudioQuality: Equatable, Sendable, CaseIterable {
    case best, high, standard, small

    static let `default` = LuskoDLAudioQuality.best

    var value: Int {
        switch self {
        case .best: return 0
        case .high: return 2
        case .standard: return 5
        case .small: return 8
        }
    }

    var storageValue: String {
        switch self {
        case .best: return "best"
        case .high: return "high"
        case .standard: return "standard"
        case .small: return "small"
        }
    }

    init?(storageValue: String) {
        guard let match = Self.allCases.first(where: { $0.storageValue == storageValue }) else { return nil }
        self = match
    }
}

/// D5. One edit from the panel or the Settings page, applied the same way everywhere so it can be
/// tested without a view.
enum LuskoDLSettingChange: Equatable, Sendable {
    case format(LuskoDLFormatChoice)
    case compatibleMP4(Bool)
    case audioQuality(LuskoDLAudioQuality)
    case subtitles(Bool)
    /// Free text from the field; unusable codes are dropped, and text with no usable code is ignored.
    case subtitleLanguages(String)
    case embedThumbnail(Bool)
    case embedMetadata(Bool)
    case autoUpdateEngine(Bool)
    /// F14. nil = None.
    case loginBrowser(LuskoDLBrowser?)

    func apply(to settings: inout LuskoDLSettings) {
        switch self {
        case .format(let choice): settings.format = choice
        case .compatibleMP4(let on): settings.compatibleMP4 = on
        case .audioQuality(let quality): settings.audioQuality = quality
        case .subtitles(let on): settings.subtitlesEnabled = on
        case .subtitleLanguages(let text):
            let codes = LuskoDLSettings.parseLanguages(text).codes
            if !codes.isEmpty { settings.subtitleLanguages = codes }
        case .embedThumbnail(let on): settings.embedThumbnail = on
        case .embedMetadata(let on): settings.embedMetadata = on
        case .autoUpdateEngine(let on): settings.autoUpdateEngine = on
        case .loginBrowser(let browser): settings.loginBrowser = browser
        }
    }
}
