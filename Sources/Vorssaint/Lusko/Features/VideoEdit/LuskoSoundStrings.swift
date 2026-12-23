// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words about music and voice-over in the video editor. English and German; every other language gets the English. Same
// rules as `LuskoVideoEditStrings`. TEST-LINKED.

import Foundation

struct LuskoSoundStrings {
    let title: String
    let addMusic: String
    let chooseMusic: String
    let recordVoice: String
    let stopRecording: String
    let recordHint: String
    let music: String
    let voiceOver: String
    let volume: String
    let fadeIn: String
    let fadeOut: String
    let lowers: String
    let lowersHint: String
    let startHere: String
    let startHereHint: String
    /// %@ is a time.
    let startsAt: String
    let remove: String
    let cannotRead: String
    let cannotRecord: String
    let noMicrophone: String
    let openSettings: String

    static func `for`(_ language: AppLanguage) -> LuskoSoundStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoSoundStrings(
        title: "Music and voice-over",
        addMusic: "Add music",
        chooseMusic: "Choose a sound file",
        recordVoice: "Record voice-over",
        stopRecording: "Stop recording",
        recordHint: "Plays the video from the playhead without sound and records your microphone over it.",
        music: "Music",
        voiceOver: "Voice-over",
        volume: "Volume",
        fadeIn: "Fade in",
        fadeOut: "Fade out",
        lowers: "Lower under speech",
        lowersHint: "Turns the music down while somebody is talking.",
        startHere: "Start at playhead",
        startHereHint: "Moves this sound so that it begins where the playhead is.",
        startsAt: "Starts at %@",
        remove: "Remove",
        cannotRead: "That file has no sound Lusko can read.",
        cannotRecord: "The recording could not be made.",
        noMicrophone: "Lusko may not use the microphone.",
        openSettings: "Open System Settings")

    static let de = LuskoSoundStrings(
        title: "Musik und Sprachaufnahme",
        addMusic: "Musik hinzufügen",
        chooseMusic: "Tondatei auswählen",
        recordVoice: "Sprache aufnehmen",
        stopRecording: "Aufnahme beenden",
        recordHint: "Spielt das Video ab der Abspielposition ohne Ton und nimmt dein Mikrofon dazu auf.",
        music: "Musik",
        voiceOver: "Sprachaufnahme",
        volume: "Lautstärke",
        fadeIn: "Einblenden",
        fadeOut: "Ausblenden",
        lowers: "Bei Sprache leiser",
        lowersHint: "Macht die Musik leiser, während jemand spricht.",
        startHere: "Ab Abspielposition",
        startHereHint: "Verschiebt diesen Ton so, dass er an der Abspielposition beginnt.",
        startsAt: "Beginnt bei %@",
        remove: "Entfernen",
        cannotRead: "Diese Datei enthält keinen Ton, den Lusko lesen kann.",
        cannotRecord: "Die Aufnahme ist nicht möglich.",
        noMicrophone: "Lusko darf das Mikrofon nicht verwenden.",
        openSettings: "Systemeinstellungen öffnen")
}
