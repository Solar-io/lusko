// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's persisted preferences. TEST-LINKED: Foundation and Carbon key codes only. Every key is registered
// (`registered`), so it travels with SettingsBackup. Garbage in any of them falls back to the default.

import Carbon.HIToolbox
import Foundation

/// What happens to the words when the hotkey is let go.
enum LuskoDictationOutputMode: String, CaseIterable, Sendable {
    case paste, copy, both
}

enum LuskoDictationDefaults {
    static let hotkeyEnabledKey = "mixer.dictation.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.dictation.hotkey"
    static let outputKey = "mixer.dictation.output"
    static let cleanupKey = "mixer.dictation.cleanup"
    /// The chosen microphone's stable identifier (UID); "" is the System default.
    static let inputDeviceKey = "mixer.dictation.inputDevice"
    /// That microphone's name when it was chosen, only so the picker can still name it when it is unplugged.
    static let inputDeviceNameKey = "mixer.dictation.inputDeviceName"
    /// The custom words, as JSON (`LuskoDictationVocabulary`).
    static let wordsKey = "mixer.dictation.words"

    /// The longest a recording may run, in minutes (one of `maxMinutesChoices`).
    static let maxMinutesKey = "mixer.dictation.maxMinutes"

    static let allKeys = [hotkeyEnabledKey, hotkeyShortcutKey, outputKey, cleanupKey, inputDeviceKey, inputDeviceNameKey, wordsKey, maxMinutesKey]

    /// A recording ends by itself at this length, so a stuck key or a forgotten toggle cannot keep the microphone open.
    /// The person picks the length; there is always an upper bound, and the top choice also bounds the audio held in memory.
    static let maxMinutesChoices = [1, 2, 5, 10]
    static let defaultMaxMinutes = 2

    /// The chosen length in seconds; anything that is not one of the choices is the default.
    static func maxSeconds(defaults: UserDefaults = .standard) -> TimeInterval {
        let stored = defaults.object(forKey: maxMinutesKey) as? Int
        return TimeInterval(stored.flatMap { maxMinutesChoices.contains($0) ? $0 : nil } ?? defaultMaxMinutes) * 60
    }

    /// How long the engine gets to transcribe: as long as the longest recording, and never under two minutes.
    static func transcriptionTimeout(defaults: UserDefaults = .standard) -> TimeInterval {
        max(120, maxSeconds(defaults: defaults))
    }
    /// A press shorter than this is a slip of the finger, not dictation.
    static let minimumHold: TimeInterval = 0.4

    /// Control-Option-D.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_D), modifiers: [.control, .option])

    static var registered: [String: Any] {
        [hotkeyEnabledKey: true,
         hotkeyShortcutKey: defaultHotkey.storageValue,
         outputKey: LuskoDictationOutputMode.both.rawValue,
         cleanupKey: false,
         inputDeviceKey: "",
         inputDeviceNameKey: "",
         wordsKey: "[]",
         maxMinutesKey: defaultMaxMinutes]
    }

    static func hotkeyEnabled(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: hotkeyEnabledKey) as? Bool) ?? true
    }

    static func hotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(modifierStorageValue: $0) } ?? defaultHotkey  // LUSKO: also a lone modifier
    }

    static func output(defaults: UserDefaults = .standard) -> LuskoDictationOutputMode {
        defaults.string(forKey: outputKey).flatMap(LuskoDictationOutputMode.init(rawValue:)) ?? .both
    }

    static func inputDevice(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: inputDeviceKey) ?? ""
    }

    static func words(defaults: UserDefaults = .standard) -> [LuskoDictationWord] {
        LuskoDictationVocabulary.decode(defaults.string(forKey: wordsKey) ?? "[]")
    }

    static func cleanup(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: cleanupKey) as? Bool) ?? false
    }
}
