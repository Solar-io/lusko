// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's seams: everything the session does to the outside world goes through one of these, so the hotkey ->
// record -> release -> paste/copy path runs in tests with a fake audio source and the real transcriber. TEST-LINKED.
//
// Privacy: nothing in this feature logs or stores the words. They exist in memory between the transcriber's answer
// and the output port, and the recording file is removed as soon as it has been read.

import Foundation

/// The microphone. `start` begins collecting; `stop` ends it and returns the recording as a file the transcriber can
/// read (nil when nothing was captured). The caller owns the file and deletes it.
@MainActor
protocol LuskoDictationAudioSource: AnyObject {
    func start() throws
    func stop() -> URL?
    /// Ends the capture and throws the recording away.
    func cancel()
}

enum LuskoDictationTranscript: Equatable, Sendable {
    case text(String)
    /// Sound, but no words.
    case silent
    /// This Mac could not read it; the reason is plain.
    case unavailable(String)
}

/// Speech to text. The shipped one is `LuskoDictationOnDeviceTranscriber`.
protocol LuskoDictationTranscribing: Sendable {
    /// `contextualStrings` are the person's own words, hinted to the engine.
    func transcribe(audio: URL, language: String, contextualStrings: [String]) async -> LuskoDictationTranscript
}

enum LuskoDictationPermissionState: Equatable, Sendable {
    case ready, needsPrompt, denied
}

@MainActor
protocol LuskoDictationPermissions: AnyObject {
    func microphone() -> LuskoDictationPermissionState
    func speech() -> LuskoDictationPermissionState
    func requestMicrophone(_ done: @escaping @MainActor (Bool) -> Void)
    func requestSpeech(_ done: @escaping @MainActor (Bool) -> Void)
    /// Whether this app may type into other apps (Accessibility).
    var canPaste: Bool { get }
}

/// Where the words go. Real: the general pasteboard and a Command-V into the focused app.
@MainActor
protocol LuskoDictationOutput: AnyObject {
    func copy(_ text: String)
    /// Types `text` into the focused app. `keepOnClipboard` leaves it on the clipboard; otherwise the clipboard is put
    /// back as it was. Returns false when the paste could not be started.
    func paste(_ text: String, keepOnClipboard: Bool) -> Bool
}

/// What the indicator shows. There is no state for reading, tidying or pasting: once the recording ends the pill goes and the
/// words simply arrive (2026-11-21).
enum LuskoDictationIndicatorState: Equatable {
    /// Recording: a small waveform and nothing else.
    case listening(canClickToStop: Bool)
    /// One short line the person needs, gone by itself after a moment.
    case message(String)
}

@MainActor
protocol LuskoDictationIndicating: AnyObject {
    func show(_ state: LuskoDictationIndicatorState)
    func hide()
}

/// The optional "clean up with my AI model" pass. It never throws: a pass that cannot run says why and the words stay as spoken.
enum LuskoDictationCleanOutcome: Equatable, Sendable {
    case cleaned(String)
    case skipped(String)
}

protocol LuskoDictationCleaning: Sendable {
    /// `preferredSpellings` are the person's own words, for the model to spell as given.
    func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome
}

/// What one dictation did. Carries a count and never the words.
enum LuskoDictationDelivery: Equatable, Sendable {
    case pasted, copied, pastedAndCopied
    /// Wanted to paste but Accessibility is off: copied instead.
    case copiedNoAccessibility
    /// Wanted to paste but a paste was already running: copied instead.
    case copiedPasteBusy
}

enum LuskoDictationResult: Equatable, Sendable {
    case delivered(LuskoDictationDelivery, characters: Int, cleanupNote: String?)
    case nothingHeard
    case tooShort
    case microphoneAsked, microphoneDenied
    case speechAsked, speechDenied
    case unavailable(String)
    case failed(String)

    /// What happened, in one line. The settings page shows the latest; never the words.
    var message: String {
        switch self {
        case .delivered(let delivery, _, let note):
            let base: String
            switch delivery {
            case .pasted: base = LuskoDictationStrings.pasted
            case .copied: base = LuskoDictationStrings.copied
            case .pastedAndCopied: base = LuskoDictationStrings.pastedAndCopied
            case .copiedNoAccessibility: base = LuskoDictationStrings.copiedNoAccessibility
            case .copiedPasteBusy: base = LuskoDictationStrings.copiedPasteBusy
            }
            return note.map { "\(base) \($0)" } ?? base
        case .nothingHeard: return LuskoDictationStrings.nothingHeard
        case .tooShort: return LuskoDictationStrings.tooShort
        case .microphoneAsked: return LuskoDictationStrings.microphoneAsked
        case .microphoneDenied: return LuskoDictationStrings.microphoneDenied
        case .speechAsked: return LuskoDictationStrings.speechAsked
        case .speechDenied: return LuskoDictationStrings.speechDenied
        case .unavailable(let reason): return reason
        case .failed(let reason): return LuskoDictationStrings.failed(reason)
        }
    }

    /// The line the indicator pops up, or nil for none. Words that arrived need no confirmation (2026-11-21: other apps
    /// "won't show anything like pasting"), and a clean-up that could not run does not interrupt either: the words still arrived,
    /// as spoken, and the note stays in `message` for the settings page. A line appears only when the words did not arrive where
    /// the person expects them: nothing was heard, a permission is missing, the engine could not read, or the paste fell back to
    /// the clipboard.
    var indicatorMessage: String? {
        switch self {
        case .delivered(.pasted, _, _), .delivered(.copied, _, _), .delivered(.pastedAndCopied, _, _): return nil
        case .delivered(.copiedNoAccessibility, _, _): return LuskoDictationStrings.copiedNoAccessibility
        case .delivered(.copiedPasteBusy, _, _): return LuskoDictationStrings.copiedPasteBusy
        default: return message
        }
    }
}

/// The preferences a session reads when a recording starts and again when it ends.
struct LuskoDictationSettings: Equatable, Sendable {
    var output: LuskoDictationOutputMode = .both
    var cleanup = false
    /// "" is this Mac's own language.
    var language = ""
    /// The person's custom words.
    var words: [LuskoDictationWord] = []

    static func current(defaults: UserDefaults = .standard) -> LuskoDictationSettings {
        LuskoDictationSettings(output: LuskoDictationDefaults.output(defaults: defaults),
                               cleanup: LuskoDictationDefaults.cleanup(defaults: defaults),
                               words: LuskoDictationDefaults.words(defaults: defaults))
    }
}
