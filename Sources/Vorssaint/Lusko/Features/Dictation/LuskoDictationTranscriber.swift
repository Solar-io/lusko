// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's speech to text: the on-device engine Filer already uses (`FilerSpeech`: SpeechAnalyzer + SpeechTranscriber
// on macOS 26, SFSpeechRecognizer before that, on device only). Nothing is sent anywhere. TEST-LINKED.
//
// `FilerSpeech.transcribe` blocks its caller until the engine answers, so it runs on a background queue here.

import Foundation

struct LuskoDictationOnDeviceTranscriber: LuskoDictationTranscribing {
    /// The longest the engine gets before the person is told it could not finish; nil scales with the recording limit setting.
    var timeout: TimeInterval?

    func transcribe(audio: URL, language: String, contextualStrings: [String]) async -> LuskoDictationTranscript {
        let timeout = timeout ?? LuskoDictationDefaults.transcriptionTimeout()
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<FilerSpeechOutcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: FilerSpeech.transcribe(path: audio.path, language: language, maxSeconds: 0, timeout: timeout,
                                                                     contextualStrings: contextualStrings))
            }
        }
        return Self.map(outcome)
    }

    static func map(_ outcome: FilerSpeechOutcome) -> LuskoDictationTranscript {
        switch outcome {
        case .text(let words, _): return .text(words)
        case .silent: return .silent
        case .unavailable(let reason), .unreadable(let reason): return .unavailable(plain(reason))
        }
    }

    /// Filer's reasons end in "so only the pictures and properties are used", which means nothing for a spoken note.
    static func plain(_ reason: String) -> String {
        if let cut = reason.range(of: ", so only the pictures") { return String(reason[..<cut.lowerBound]) + "." }
        return reason
    }
}
