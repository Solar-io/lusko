// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meeting Notes: records a call on this Mac with no bot joining it, as two files (the microphone and the Mac's own sound), then
// turns them into a transcript and a summary with to-dos. TEST-LINKED (build.sh's `Features/*/*.swift`): the store, the audio
// file, the session, the merge and the summary are here; capture, the indicator and the service are in `Live/`.
// Ships UNINSTALLED: it records other people, so a person chooses it first.

import Carbon.HIToolbox
import Foundation

enum LuskoMeetingNotesFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "meetingNotes",
        group: .tools,
        symbolName: "person.2.wave.2",
        title: LuskoMeetingStrings.en.title,
        summary: LuskoMeetingStrings.en.summary,
        enabledKeys: [LuskoMeetingDefaults.hotkeyEnabledKey],
        permissions: [.microphone, .audioCapture],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "meetingNotes",
        panelSectionID: nil,
        isInstanced: false)
}

enum LuskoMeetingDefaults {
    static let hotkeyEnabledKey = "mixer.meetingNotes.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.meetingNotes.hotkey"
    /// The speech language for new transcripts as a locale identifier; "" is the Mac's.
    static let languageKey = "mixer.meetingNotes.language"
    static let deleteAudioKey = "mixer.meetingNotes.deleteAudioAfterTranscript"
    /// Set once the person has read that they must tell the others. Deliberately NOT registered, so a settings backup
    /// cannot carry it to another Mac or person.
    static let noticeSeenKey = "mixer.meetingNotes.noticeSeen"

    /// Must be no other tool's (`QuickToolHotkey`).
    static let hotkeyID: UInt32 = 4100

    static let shortcutOwnerTitle = "Meeting Notes"
    /// Control-Option-Command-J. No Lusko default uses it.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_J), modifiers: [.control, .option, .command])

    static var registered: [String: Any] {
        [hotkeyEnabledKey: true, hotkeyShortcutKey: defaultHotkey.storageValue, languageKey: "", deleteAudioKey: false]
    }

    static func language(_ defaults: UserDefaults = .standard, mac: Locale = .current) -> Locale {
        let saved = defaults.string(forKey: languageKey) ?? ""
        return saved.isEmpty ? mac : Locale(identifier: saved)
    }
}
