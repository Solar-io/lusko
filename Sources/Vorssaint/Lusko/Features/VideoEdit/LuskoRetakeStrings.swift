// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of Fix That Line in the video editor. English and German; every other language gets the English. Same rules as
// `LuskoVideoEditStrings`. TEST-LINKED.

import Foundation

struct LuskoRetakeStrings {
    let title: String
    let explain: String
    let find: String
    let none: String
    let play: String
    let again: String
    let restore: String
    let cameraHint: String
    let mixedWarning: String
    let getReady: String
    let speak: String
    let done: String
    let working: String
    let listen: String
    let keep: String
    let retry: String
    let cancel: String
    /// %@ is a number of seconds.
    let tooLong: String
    let nothingHeard: String
    let cannotRecord: String
    let noMicrophone: String
    let openSettings: String
    let oldWords: String

    static func `for`(_ language: AppLanguage) -> LuskoRetakeStrings {
        language == .de ? german : english
    }

    static let english = LuskoRetakeStrings(
        title: "Fix That Line",
        explain: "Say one sentence again. The picture and the Mac's sound stay.",
        find: "Find the sentences",
        none: "No sentences in what is left of the video.",
        play: "Listen",
        again: "Record again",
        restore: "Put the old line back",
        cameraHint: "If the speaker is on camera, their lips will not match new words.",
        mixedWarning: "This video has a single sound track: everything heard during the sentence is replaced, not only the voice.",
        getReady: "Get ready",
        speak: "Say the line",
        done: "Done",
        working: "Fitting your take…",
        listen: "This is how it sounds now.",
        keep: "Keep",
        retry: "Again",
        cancel: "Cancel",
        tooLong: "That was %@ s too long for the room there is.",
        nothingHeard: "Nothing was heard. Check the microphone and try again.",
        cannotRecord: "Recording could not start.",
        noMicrophone: "Lusko may not use the microphone.",
        openSettings: "Open Settings",
        oldWords: "The new words could not be read, so captions keep the old ones.")

    static let german = LuskoRetakeStrings(
        title: "Satz neu sprechen",
        explain: "Einen Satz noch einmal sprechen. Bild und Mac-Ton bleiben.",
        find: "Sätze suchen",
        none: "Im verbliebenen Video gibt es keine Sätze.",
        play: "Anhören",
        again: "Neu aufnehmen",
        restore: "Alten Satz zurückholen",
        cameraHint: "Ist die sprechende Person im Bild, passen die Lippen nicht zu neuen Worten.",
        mixedWarning: "Dieses Video hat nur eine Tonspur: Während des Satzes wird alles Hörbare ersetzt, nicht nur die Stimme.",
        getReady: "Gleich geht es los",
        speak: "Jetzt sprechen",
        done: "Fertig",
        working: "Aufnahme wird eingepasst…",
        listen: "So klingt es jetzt.",
        keep: "Behalten",
        retry: "Noch einmal",
        cancel: "Abbrechen",
        tooLong: "Das war %@ s zu lang für den vorhandenen Platz.",
        nothingHeard: "Nichts zu hören. Mikrofon prüfen und noch einmal versuchen.",
        cannotRecord: "Die Aufnahme konnte nicht starten.",
        noMicrophone: "Lusko darf das Mikrofon nicht verwenden.",
        openSettings: "Einstellungen öffnen",
        oldWords: "Die neuen Worte konnten nicht gelesen werden, die Untertitel behalten die alten.")
}
