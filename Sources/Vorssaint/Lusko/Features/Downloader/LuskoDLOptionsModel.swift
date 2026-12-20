// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D5. What the output-profile controls and the engine section SHOW, decided without
// drawing anything (same split as `LuskoDLSurface`). The SwiftUI in `Surface/` reads these values
// and never decides which control is visible, a label, or whether a button is enabled.
//
//   * `LuskoDLProfileForm`   the D4 profile, subtitles, thumbnail/metadata controls in the panel's
//                            options menu and on the Settings page;
//   * `LuskoDLEngineSection` the D5 updater block of the Settings page.
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLOptionStrings {
    static let outputSection = "Output"
    static let optionsMenu = "Output options"
    static let compatibleLabel = "Plays on iPhone and iPad"
    static let compatibleHelp = "MP4 with H.264 video and AAC sound. If the site's best format is something else, Lusko converts it after the download."
    static let audioQualityLabel = "Audio quality"
    static let subtitlesLabel = "Subtitles"
    static let subtitleLanguagesLabel = "Languages"
    static let subtitleLanguagesPlaceholder = "en, fr"
    static let subtitlesHelp = "Saved inside the video where the site has them. Use two or three letter codes, separated by commas."
    static let embedThumbnailLabel = "Embed thumbnail"
    static let embedMetadataLabel = "Embed title and details"
    static let audioNote = "Audio formats have no picture or subtitles."

    static func audioQualityTitle(_ quality: LuskoDLAudioQuality) -> String {
        switch quality {
        case .best: return "Best"
        case .high: return "High"
        case .standard: return "Standard"
        case .small: return "Small file"
        }
    }

    static func languagesIgnored(_ codes: [String]) -> String {
        "Not a language code: " + codes.joined(separator: ", ")
    }
}

// MARK: - Output profile controls

struct LuskoDLProfileForm: Equatable, Sendable {
    /// Audio-only formats: quality is offered, picture and subtitle controls are not.
    var isAudio: Bool
    var showsCompatible: Bool
    var compatibleMP4: Bool
    var showsAudioQuality: Bool
    var audioQuality: LuskoDLAudioQuality
    var showsSubtitles: Bool
    var subtitlesEnabled: Bool
    /// The languages field is shown only while subtitles are on.
    var showsLanguages: Bool
    var languagesText: String
    var embedThumbnail: Bool
    var embedMetadata: Bool
    /// One line for a closed menu or a tooltip: "iPhone-ready MP4 · subtitles en, fr · thumbnail".
    var summary: String

    static func make(settings: LuskoDLSettings) -> LuskoDLProfileForm {
        let audio = settings.format.isAudioOnly
        var parts: [String] = []
        if audio {
            parts.append(settings.format.shortTitle)
            parts.append(LuskoDLOptionStrings.audioQualityTitle(settings.audioQuality))
        } else if settings.compatibleMP4 {
            parts.append("iPhone-ready MP4")
        }
        if !audio, settings.subtitlesEnabled { parts.append("subtitles " + settings.subtitleLanguages.joined(separator: ", ")) }
        if settings.embedThumbnail { parts.append("thumbnail") }
        if settings.embedMetadata { parts.append("details") }
        return LuskoDLProfileForm(
            isAudio: audio,
            showsCompatible: !audio, compatibleMP4: settings.compatibleMP4,
            showsAudioQuality: audio, audioQuality: settings.audioQuality,
            showsSubtitles: !audio, subtitlesEnabled: settings.subtitlesEnabled,
            showsLanguages: !audio && settings.subtitlesEnabled,
            languagesText: settings.subtitleLanguagesText,
            embedThumbnail: settings.embedThumbnail, embedMetadata: settings.embedMetadata,
            summary: parts.joined(separator: " · "))
    }

    /// The note under the languages field for what the person typed, or nil when all of it is usable.
    static func languageMessage(for text: String) -> String? {
        let parsed = LuskoDLSettings.parseLanguages(text)
        if !parsed.rejected.isEmpty { return LuskoDLOptionStrings.languagesIgnored(parsed.rejected) }
        return nil
    }
}

// MARK: - Engine section

/// What the service knows about the engine, as plain values.
struct LuskoDLEngineInfo: Equatable, Sendable {
    /// The version in use: the updated engine's, else the bundled engine's. nil = not known yet.
    var version: String?
    /// True when an updated engine is in use.
    var updated: Bool
    var status: LuskoDLUpdateStatus?
    var isChecking: Bool

    static let unknown = LuskoDLEngineInfo(version: nil, updated: false, status: nil, isChecking: false)
}

struct LuskoDLEngineSection: Equatable, Sendable {
    var versionLine: String
    /// "Up to date (2026.08.19)", the failure message, or nil before any check.
    var resultLine: String?
    var resultIsFailure: Bool
    var lastCheckLine: String
    var autoCheck: Bool
    var checkTitle: String
    var canCheck: Bool

    static func make(info: LuskoDLEngineInfo, autoCheck: Bool, engineAvailable: Bool, now: Date) -> LuskoDLEngineSection {
        var result: String?
        var failed = false
        var last = LuskoDLUpdateStrings.neverChecked
        if let status = info.status {
            last = LuskoDLUpdateStrings.lastCheck(status.lastCheck, now: now)
            if let outcome = status.outcome {
                result = LuskoDLUpdateStrings.result(outcome, version: status.version)
                if case .failed = outcome { failed = true }
            }
        }
        return LuskoDLEngineSection(
            versionLine: LuskoDLUpdateStrings.versionLine(version: info.version, updated: info.updated),
            resultLine: result, resultIsFailure: failed, lastCheckLine: last,
            autoCheck: autoCheck,
            checkTitle: info.isChecking ? LuskoDLUpdateStrings.checking : LuskoDLUpdateStrings.checkNow,
            canCheck: engineAvailable && !info.isChecking)
    }
}
