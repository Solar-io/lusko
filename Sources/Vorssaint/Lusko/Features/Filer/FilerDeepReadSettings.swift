// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What deep read does and how much it sends (docs/lusko/WPN-FILER-REBUILD.md §0.6 `read`, §0.9). PURE and TEST-LINKED: Foundation and CryptoKit.
//
// Every number here is a SETTING. The person turns them up or down; nothing in the code caps them below what the machine can do, apart from
// the safety rules of §0.2 (the secrets check, picture consent, fenced data). Defaults are the plan's. `readHash` is what a stored record is
// keyed on: change anything that changes what the model is shown or asked and the file is read again; change anything else (the organizing
// prompt, concurrency, timeouts) and the record is reused.

import CryptoKit
import Foundation

struct FilerDeepReadSettings: Codable, Equatable, Sendable {
    /// Text sent per file, UTF-8 bytes. Over this, head, spaced samples and tail go, and the model is told how much was skipped.
    var textBytes = 65_536
    /// Page images for a PDF whose pages hold little text.
    var pageImages = 6
    /// Longest side of a picture, a page image or a video frame.
    var imageSide = 1_536
    var imageQuality = 0.7
    var videoFrames = 8
    /// Half of a video's frames are taken where the picture changes (a new scene, a title card, a slide), the rest evenly spread. Off: all spread evenly.
    var sceneFrames = true
    /// How many moments of a video are compared to find those changes. More finds more and takes longer.
    var sceneProbes = 120
    /// A video or recording is turned into words on this Mac and the words are part of what is read.
    var speech = true
    /// Minutes of a recording that are turned into words; 0 is all of it.
    var speechMinutes = 0
    /// The language spoken, e.g. "fr-FR"; empty is this Mac's own.
    var speechLanguage = ""
    /// Seconds one recording may take to turn into words before only its pictures and properties are used.
    var speechTimeout: TimeInterval = 3_600
    /// 1 isolates every file in its own request. Above 1, a hostile file can reach the others in its request.
    var filesPerRequest = 1
    /// Characters of record kept.
    var recordCharacters = 4_000
    /// Characters kept of each other thing the model writes about a file: an item worth attention, a field, where a date came from.
    var fieldCharacters = 4_000
    /// GPS and the rest of a file's own metadata go to the model (decision 32, solar.io changed: on by default).
    var sendLocation = true
    /// The provider's web search and fetch (decision 34, solar.io changed: on by default).
    var webTools = true
    var concurrent = 2
    var picturesPerRequest = 12
    /// A PDF page with fewer non-space characters than this is rendered.
    var thinPageCharacters = 40
    /// Bytes read from the front of a file nobody can read, for its printable strings.
    var headerBytes = 4_096
    var helperTimeout: TimeInterval = 120
    var requestTimeout: TimeInterval = 600
    var maxOutputTokens = 8_000
    /// Failures in a row that stop a run (the existing breaker).
    var stopAfterFailures = 10
    /// Files over this keep identity, size and time and no SHA-256 (the row says so).
    var hashLimitBytes: Int64 = 2_147_483_648
    /// Names and dates only: nothing in any file is read or sent, and no read request is made. The organize pass is given each file's name, created and modified dates and size.
    var namesOnly = false

    init() {}

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case preset, textBytes, pageImages, imageSide, imageQuality, videoFrames, sceneFrames, sceneProbes, speech, speechMinutes, speechLanguage, speechTimeout, filesPerRequest, recordCharacters, fieldCharacters, sendLocation, webTools, concurrent, picturesPerRequest,
             thinPageCharacters, headerBytes, helperTimeout, requestTimeout, maxOutputTokens, stopAfterFailures, hashLimitBytes, namesOnly
    }

    /// `preset` fills the numbers first (§0.6), and any number named beside it wins. A key this build does not know is a named error.
    init(from decoder: Decoder) throws {
        try LuskoRuleDecoding.rejectUnknownKeys(decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), what: "filer read settings")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self = FilerDeepReadSettings()
        if let name = try c.decodeIfPresent(String.self, forKey: .preset), name != FilerDeepReadSettings.customPreset {
            guard let filled = Self.preset(name) else { throw LuskoRuleDecoding.fail(decoder, "read preset must be light, deep or full, got \"\(name)\"") }
            self = filled
        }
        textBytes = try c.decodeIfPresent(Int.self, forKey: .textBytes) ?? textBytes
        pageImages = try c.decodeIfPresent(Int.self, forKey: .pageImages) ?? pageImages
        imageSide = try c.decodeIfPresent(Int.self, forKey: .imageSide) ?? imageSide
        imageQuality = try c.decodeIfPresent(Double.self, forKey: .imageQuality) ?? imageQuality
        videoFrames = try c.decodeIfPresent(Int.self, forKey: .videoFrames) ?? videoFrames
        sceneFrames = try c.decodeIfPresent(Bool.self, forKey: .sceneFrames) ?? sceneFrames
        sceneProbes = try c.decodeIfPresent(Int.self, forKey: .sceneProbes) ?? sceneProbes
        speech = try c.decodeIfPresent(Bool.self, forKey: .speech) ?? speech
        speechMinutes = try c.decodeIfPresent(Int.self, forKey: .speechMinutes) ?? speechMinutes
        speechLanguage = try c.decodeIfPresent(String.self, forKey: .speechLanguage) ?? speechLanguage
        speechTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .speechTimeout) ?? speechTimeout
        filesPerRequest = try c.decodeIfPresent(Int.self, forKey: .filesPerRequest) ?? filesPerRequest
        recordCharacters = try c.decodeIfPresent(Int.self, forKey: .recordCharacters) ?? recordCharacters
        fieldCharacters = try c.decodeIfPresent(Int.self, forKey: .fieldCharacters) ?? fieldCharacters
        sendLocation = try c.decodeIfPresent(Bool.self, forKey: .sendLocation) ?? sendLocation
        webTools = try c.decodeIfPresent(Bool.self, forKey: .webTools) ?? webTools
        concurrent = try c.decodeIfPresent(Int.self, forKey: .concurrent) ?? concurrent
        picturesPerRequest = try c.decodeIfPresent(Int.self, forKey: .picturesPerRequest) ?? picturesPerRequest
        thinPageCharacters = try c.decodeIfPresent(Int.self, forKey: .thinPageCharacters) ?? thinPageCharacters
        headerBytes = try c.decodeIfPresent(Int.self, forKey: .headerBytes) ?? headerBytes
        helperTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .helperTimeout) ?? helperTimeout
        requestTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .requestTimeout) ?? requestTimeout
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens) ?? maxOutputTokens
        stopAfterFailures = try c.decodeIfPresent(Int.self, forKey: .stopAfterFailures) ?? stopAfterFailures
        hashLimitBytes = try c.decodeIfPresent(Int64.self, forKey: .hashLimitBytes) ?? hashLimitBytes
        namesOnly = try c.decodeIfPresent(Bool.self, forKey: .namesOnly) ?? namesOnly
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(presetName, forKey: .preset)
        try c.encode(textBytes, forKey: .textBytes)
        try c.encode(pageImages, forKey: .pageImages)
        try c.encode(imageSide, forKey: .imageSide)
        try c.encode(imageQuality, forKey: .imageQuality)
        try c.encode(videoFrames, forKey: .videoFrames)
        try c.encode(sceneFrames, forKey: .sceneFrames)
        try c.encode(sceneProbes, forKey: .sceneProbes)
        try c.encode(speech, forKey: .speech)
        try c.encode(speechMinutes, forKey: .speechMinutes)
        try c.encode(speechLanguage, forKey: .speechLanguage)
        try c.encode(speechTimeout, forKey: .speechTimeout)
        try c.encode(filesPerRequest, forKey: .filesPerRequest)
        try c.encode(recordCharacters, forKey: .recordCharacters)
        try c.encode(fieldCharacters, forKey: .fieldCharacters)
        try c.encode(sendLocation, forKey: .sendLocation)
        try c.encode(webTools, forKey: .webTools)
        try c.encode(concurrent, forKey: .concurrent)
        try c.encode(picturesPerRequest, forKey: .picturesPerRequest)
        try c.encode(thinPageCharacters, forKey: .thinPageCharacters)
        try c.encode(headerBytes, forKey: .headerBytes)
        try c.encode(helperTimeout, forKey: .helperTimeout)
        try c.encode(requestTimeout, forKey: .requestTimeout)
        try c.encode(maxOutputTokens, forKey: .maxOutputTokens)
        try c.encode(stopAfterFailures, forKey: .stopAfterFailures)
        try c.encode(hashLimitBytes, forKey: .hashLimitBytes)
        try c.encode(namesOnly, forKey: .namesOnly)
    }

    static let customPreset = "custom"
    static let presetNames = ["light", "deep", "full"]

    /// The depth a preset would give, keeping everything a preset does not set (web tools, location, pace) as it is here.
    func applying(preset name: String) -> FilerDeepReadSettings {
        guard let filled = Self.preset(name) else { return self }
        var next = self
        next.textBytes = filled.textBytes
        next.pageImages = filled.pageImages
        next.imageSide = filled.imageSide
        next.videoFrames = filled.videoFrames
        next.recordCharacters = filled.recordCharacters
        return next
    }

    /// `light`, `deep` or `full` when the depth numbers are exactly that preset's, else `custom`.
    var presetName: String { Self.presetNames.first { applying(preset: $0) == self } ?? Self.customPreset }

    /// `light`, `deep` or `full`: shorthand that fills the numbers. Any number can be changed afterwards.
    static func preset(_ name: String) -> FilerDeepReadSettings? {
        var s = FilerDeepReadSettings()
        switch name {
        case "light": s.textBytes = 8_192; s.pageImages = 0; s.imageSide = 1_024; s.videoFrames = 0
        case "deep": break
        case "full": s.textBytes = 262_144; s.pageImages = 12; s.imageSide = 2_048; s.videoFrames = 24; s.recordCharacters = 8_000
        default: return nil
        }
        return s
    }

    /// What a stored record depends on. `picturesAllowed` is part of it because a record made without pictures is a different record.
    func readHash(readingPrompt: String, provider: String, model: String, picturesAllowed: Bool) -> String {
        var parts = ["text=\(textBytes)", "pages=\(pageImages)", "side=\(imageSide)", "quality=\(imageQuality)", "frames=\(videoFrames)", "chars=\(recordCharacters)",
                     "location=\(sendLocation)", "web=\(webTools)", "pictures=\(picturesAllowed)", "thin=\(thinPageCharacters)", "header=\(headerBytes)",
                     "provider=\(provider)", "model=\(model)", "prompt=\(readingPrompt)"]
        // Only when it was changed, so raising the default did not make every record stale.
        if fieldCharacters != FilerDeepReadSettings().fieldCharacters { parts.append("fields=\(fieldCharacters)") }
        // The same for what a video is read with: the defaults add nothing, and `FilerDeepReader.forgetOldMediaRecords` re-reads videos once for speech.
        let standard = FilerDeepReadSettings()
        if sceneFrames != standard.sceneFrames { parts.append("scenes=\(sceneFrames)") }
        if sceneProbes != standard.sceneProbes { parts.append("probes=\(sceneProbes)") }
        if speech != standard.speech { parts.append("speech=\(speech)") }
        if speechMinutes != standard.speechMinutes { parts.append("speechMinutes=\(speechMinutes)") }
        if speechLanguage != standard.speechLanguage { parts.append("speechLanguage=\(speechLanguage)") }
        if namesOnly { parts.append("namesOnly=true") }
        return SHA256.hash(data: Data(parts.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// The one place every text about to leave the Mac is checked (§0.2): file text, OCR of pages and frames, document properties, EXIF text, header
/// strings. A hit keeps the whole file on this Mac: name only, no picture.
enum FilerOutbound {
    /// The label of the first source that looks like a credential, or nil. Labels are for the note shown to the person, never the text.
    static func firstHit(in sources: [(label: String, text: String)]) -> String? {
        for source in sources where FilerSecretCheck.looksLikeSecret(source.text) { return source.label }
        return nil
    }

    static func note(for label: String) -> String { FilerSecretCheck.note + " (found in the \(label))" }
}
