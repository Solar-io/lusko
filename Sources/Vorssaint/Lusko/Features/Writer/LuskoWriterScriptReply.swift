// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §8 sdef). PURE and TEST-LINKED: what the AppleScript commands `writer check text`,
// `writer status` and `writer pause` say, with no AppleScript in it, so every reply and every refusal is pinned by a
// test. `Live/LuskoWriterScripting.swift` only carries these across the Apple Event.
//
//   writer check text "<s>"   the shipped pipeline on a string, no Accessibility, no clipboard: JSON with the fixed
//                             text, whether it changed, the edits and whether the model took part.
//   writer status             enabled, paused, engine state, frontmost mode. NEVER any text.

import Foundation

enum LuskoWriterScriptReply {
    /// `writer check text` takes at most what Manual takes.
    static let maxCheckUnits = LuskoWriterManualLimits.maxUnits

    enum CheckInput: Equatable {
        case text(String)
        case empty
        case tooLong(Int)
    }

    static func checkInput(_ raw: Any?) -> CheckInput {
        guard let text = raw as? String, !text.isEmpty else { return .empty }
        return text.utf16.count > maxCheckUnits ? .tooLong(text.utf16.count) : .text(text)
    }

    static func checkInputError(_ input: CheckInput) -> String? {
        switch input {
        case .text: return nil
        case .empty: return "Give the text to check, for example: writer check text \"its fine.\""
        case .tooLong(let n): return "That is \(n) characters; writer check text accepts at most \(maxCheckUnits)."
        }
    }

    /// Runs the pipeline exactly as `--writer-check "<text>"` does (body pass on, 3 s).
    static func check(_ text: String, settings: LuskoWriterSettings, spell: LuskoWriterSpellChecking,
                      engine: LuskoWriterCompleting?,
                      dictionary: LuskoWriterDictionary = LuskoWriterDictionary()) -> LuskoWriterPipelineResult {
        var options = LuskoWriterPipelineOptions()
        options.dialect = settings.dialect
        options.dictionary = dictionary
        options.commas = settings.commas
        options.useModel = engine != nil
        options.bodyPass = true
        options.bodyTimeout = 3
        return LuskoWriterPipeline.run(text, options: options, spell: spell, engine: engine)
    }

    static func checkJSON(_ result: LuskoWriterPipelineResult) -> String {
        let edits: [[String: Any]] = result.edits.map { ["kind": $0.kind.rawValue, "old": $0.old, "new": $0.new] }
        let object: [String: Any] = [
            "text": result.text,
            "changed": result.changed,
            "edits": edits,
            "rejected": result.rejected.count,
            "engine": result.rulesOnly ? "rules-only" : "model",
        ]
        return LuskoWriterJSON.string(object)
    }

    // MARK: status

    struct Status: Equatable {
        var installed = true
        var enabled = true
        var paused = false
        var pausedUntil: Date?
        /// `ready`, `starting`, `stopped`, ... or `rules-only` when there is no engine object at all.
        var engine = "rules-only"
        var modelReady = false
        /// Helper resident size, whole megabytes. nil while no helper process is running.
        var rssMB: Int?
        /// How long the last launch took to answer /health, ms. nil until the helper has started once.
        var coldStartMs: Int?
        /// How long the last completed job took, ms. nil until one has run.
        var lastJobMs: Int?
        var tapRunning = false
        var frontmostApp: String?
        var frontmostMode: LuskoWriterMode?
        var frontmostModeSource: LuskoWriterModeSource?
        /// RW3: automatic sentence rewrites that landed, skips by code, and the most recent skip code. Counts and codes only.
        var rewrites = 0
        var rewriteSkips: [String: Int] = [:]
        var lastRewriteSkip: String?
        /// Decision 9: rewrite offers shown, accepted and dismissed, and the code of the last offer that was not made. No text.
        var offersShown = 0
        var offersAccepted = 0
        var offersDismissed = 0
        var lastOfferSkip: String?
        /// Times the fix and the rewrite hotkeys fired this session (counted before any gate, so a press that was refused still counts).
        var fixHotkeyFires = 0
        var rewriteHotkeyFires = 0
        /// The last Manual press from any door. Codes only.
        var lastManual: LuskoWriterManualRecord?
    }

    static func statusJSON(_ status: Status) -> String {
        var object: [String: Any] = [
            "installed": status.installed,
            "enabled": status.enabled,
            "paused": status.paused,
            "engine": status.engine,
            "modelReady": status.modelReady,
            "tapRunning": status.tapRunning,
        ]
        object["rssMB"] = status.rssMB.map { $0 as Any } ?? NSNull()
        object["coldStartMs"] = status.coldStartMs.map { $0 as Any } ?? NSNull()
        object["lastJobMs"] = status.lastJobMs.map { $0 as Any } ?? NSNull()
        object["pausedUntil"] = status.pausedUntil.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()
        object["frontmostApp"] = status.frontmostApp ?? NSNull()
        object["frontmostMode"] = status.frontmostMode?.rawValue ?? NSNull()
        object["frontmostModeSource"] = status.frontmostModeSource?.rawValue ?? NSNull()
        object["rewrites"] = status.rewrites
        object["rewriteSkips"] = status.rewriteSkips
        object["lastRewriteSkip"] = status.lastRewriteSkip ?? NSNull()
        object["offersShown"] = status.offersShown
        object["offersAccepted"] = status.offersAccepted
        object["offersDismissed"] = status.offersDismissed
        object["lastOfferSkip"] = status.lastOfferSkip ?? NSNull()
        object["fixHotkeyFires"] = status.fixHotkeyFires
        object["rewriteHotkeyFires"] = status.rewriteHotkeyFires
        object["lastManual"] = status.lastManual?.json ?? NSNull()
        return LuskoWriterJSON.string(object)
    }

    // MARK: pause

    /// `writer pause` takes minutes or nothing. A number outside 1...1440 is kept inside it; anything else is an error.
    static func pauseMinutes(_ raw: Any?) -> Result<Int?, LuskoWriterScriptError> {
        guard let raw else { return .success(nil) }
        // `raw is Bool` is true for the numbers 0 and 1 (NSNumber bridges), so a real boolean is told apart by its CF type.
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return .success(LuskoWriterPause.clampMinutes(number.intValue))
        }
        if let text = raw as? String, let minutes = Int(text.trimmingCharacters(in: .whitespaces)) {
            return .success(LuskoWriterPause.clampMinutes(minutes))
        }
        return .failure(LuskoWriterScriptError("Pause for a number of minutes, such as: writer pause 30."))
    }

    static func pauseReply(until: Date, minutes: Int) -> String {
        LuskoWriterJSON.string(["paused": true, "minutes": minutes, "until": ISO8601DateFormatter().string(from: until)])
    }

    static let resumeReply = LuskoWriterJSON.string(["paused": false])
}

struct LuskoWriterScriptError: Error, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
}
