// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's user-visible strings. English only, ours. TEST-LINKED.

import Foundation

enum LuskoDictationStrings {
    static let title = "Dictation"
    static let summary = "Hold a shortcut, speak, let go: what you said is typed into the app you are in, copied, or both. The words are read on this Mac."

    // MARK: Indicator (read by VoiceOver; the pill itself shows only a waveform)

    static let listening = "Listening\u{2026}"
    static let stopHint = "Click to stop"

    // MARK: Results (the settings page shows the latest; the indicator pops up only the ones in
    // `LuskoDictationResult.indicatorMessage`. The words themselves are never shown or kept.)

    static let pasted = "Pasted"
    static let copied = "Copied to the clipboard"
    static let pastedAndCopied = "Pasted and copied"
    static let copiedNoAccessibility = "Copied. Allow Accessibility in System Settings to paste automatically."
    static let copiedPasteBusy = "Copied. Another paste was still running, so press Command-V."
    static let nothingHeard = "Nothing heard"
    static let tooShort = "Hold the shortcut while you speak"
    static let microphoneAsked = "Allow the microphone, then hold the shortcut again"
    static let microphoneDenied = "The microphone is off for Lusko. Turn it on in System Settings."
    static let speechAsked = "Allow Speech Recognition, then hold the shortcut again"
    static let speechDenied = "Speech Recognition is off for Lusko. Turn it on in System Settings."
    static func failed(_ reason: String) -> String { "Dictation could not start: \(reason)" }
    static let cleanupNotReady = "The chosen model is not ready for this, so the words are as spoken."
    static func cleanupSkipped(_ reason: String) -> String { "Not tidied by the model (\(reason)). The words are as spoken." }

    // MARK: Settings page

    static let shortcutHeader = "Shortcut"
    static let hotkeyToggle = "Hold a shortcut to dictate"
    static let hotkeyDetail = "Press and hold to record; let go to stop. A tap shorter than a moment is ignored. A single modifier key works too, such as Right ⌘: press it and let go in the field. That needs the Input Monitoring permission."
    static let hotkeyRegistrationFailed = "Another app already uses this shortcut. Pick a different one."
    static let dictateNow = "Start dictating"
    static let stopDictating = "Stop"
    static let dictateNowDetail = "From here or the Command Bar there is no key to let go of, so recording runs until you click the indicator, press the shortcut, or reach the recording limit below."

    static let limitPicker = "Stop recording after"
    static func limitChoice(_ minutes: Int) -> String { minutes == 1 ? "1 minute" : "\(minutes) minutes" }
    static let limitDetail = "A recording ends by itself at this length, so a stuck key or a forgotten toggle cannot keep the microphone open. Longer limits use more memory while recording."

    static let outputHeader = "What happens to the words"
    static let outputPicker = "When you let go"
    static let outputPaste = "Paste into the app"
    static let outputCopy = "Copy to the clipboard"
    static let outputBoth = "Paste and copy"
    static let outputDetail = "Pasting types into the app you are in and needs Accessibility. Without it Lusko copies instead and says so."
    static let accessibilityGranted = "Accessibility is allowed, so pasting works."
    static let accessibilityMissing = "Accessibility is not allowed yet, so the words are copied instead of pasted."
    static let allowAccessibility = "Allow Accessibility"

    static let cleanupHeader = "Tidy with my AI model"
    static let cleanupToggle = "Clean up with my AI model"
    static let cleanupDetail = "Off by default. When on, the model named below fixes punctuation, capitals and filler words. It starts as the on-device model, so the words stay on this Mac. A model on the internet is used only after you agree to it for Dictation in AI Models. If the model is not ready, you get the words as spoken."

    static let privacyNote = "Speech is turned into text by Apple's engine on this Mac. The recording is deleted as soon as it is read, and the words are not kept: they go only where you chose above."
    static let permissionsHeader = "Microphone"
    static let microphoneOK = "The microphone is allowed."
    static let microphoneNotYet = "The microphone has not been allowed yet. Lusko asks the first time you dictate."
    static let microphoneOff = "The microphone is off for Lusko."
    static let openMicrophoneSettings = "Open Microphone settings"

    static let microphonePicker = "Input"
    static let microphoneSystemDefault = "System default"
    static let microphoneDetail = "System default follows the input chosen in macOS, even if it changes later. A microphone that is not connected is replaced by the system default for that recording."
    static func microphoneNotConnected(_ name: String) -> String {
        "\(name.isEmpty ? "Unplugged microphone" : name) (not connected, using System default)"
    }

    static let wordsHeader = "Custom words"
    static let wordsDetail = "Lusko hints these words to the speech engine and fixes the listed mishearings after it."
    static let wordsWordPlaceholder = "Word or name (zenith)"
    static let wordsHeardPlaceholder = "Often heard as (be spent), optional"
    static let wordsAdd = "Add a word"
    static let wordsRemove = "Remove"

    // MARK: Command Bar

    static let commandBarTitle = "Start dictation"
    static let commandBarKeywords = "dictate dictation speech voice talk type microphone"
}
