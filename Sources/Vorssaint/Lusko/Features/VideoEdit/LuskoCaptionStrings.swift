// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the captions panel in the video editor. English and German; every other language gets the English. Same rules as
// `LuskoVideoEditStrings`. TEST-LINKED.

import Foundation

struct LuskoCaptionStrings {
    let title: String
    let show: String
    let make: String
    let again: String
    let type: String
    let addHere: String
    let privacy: String
    let language: String
    /// %@ is the language.
    let downloadQuestion: String
    let download: String
    let downloading: String
    let cancel: String
    let working: String
    let noSound: String
    let noWords: String
    /// %@ is the language.
    let unsupported: String
    let notAllowed: String
    let failed: String
    let size: String
    let small: String
    let medium: String
    let large: String
    let place: String
    let bottom: String
    let top: String
    let colour: String
    let start: String
    let end: String
    let earlier: String
    let later: String
    let delete: String
    let removeAll: String
    let linePlaceholder: String

    func sizeName(_ size: RecorderCaptions.Size) -> String {
        switch size {
        case .small: return small
        case .medium: return medium
        case .large: return large
        }
    }

    static func `for`(_ language: AppLanguage) -> LuskoCaptionStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoCaptionStrings(
        title: "Captions",
        show: "Show captions",
        make: "Make captions from speech",
        again: "Read the speech again",
        type: "Type a caption",
        addHere: "Add a caption here",
        privacy: "Speech is read on this Mac. Nothing is sent anywhere.",
        language: "Spoken language",
        downloadQuestion: "The speech reader for %@ is not on this Mac yet. macOS can download it from Apple once. This uses the network; your video and its sound stay here.",
        download: "Download",
        downloading: "Downloading…",
        cancel: "Cancel",
        working: "Reading the speech…",
        noSound: "This video has no sound. You can still type captions.",
        noWords: "No words were heard. You can still type captions.",
        unsupported: "This Mac cannot read speech in %@. You can still type captions.",
        notAllowed: "Lusko is not allowed to use Speech Recognition. Allow it in System Settings, Privacy & Security, or type captions.",
        failed: "The speech could not be read. You can still type captions.",
        size: "Size",
        small: "Small",
        medium: "Medium",
        large: "Large",
        place: "Place",
        bottom: "Bottom",
        top: "Top",
        colour: "Color",
        start: "Start",
        end: "End",
        earlier: "0.1 seconds earlier",
        later: "0.1 seconds later",
        delete: "Delete caption",
        removeAll: "Remove all captions",
        linePlaceholder: "Caption text"
    )

    static let de = LuskoCaptionStrings(
        title: "Untertitel",
        show: "Untertitel zeigen",
        make: "Untertitel aus Sprache erstellen",
        again: "Sprache neu lesen",
        type: "Untertitel eintippen",
        addHere: "Untertitel hier einfügen",
        privacy: "Die Sprache wird auf diesem Mac gelesen. Nichts wird verschickt.",
        language: "Gesprochene Sprache",
        downloadQuestion: "Die Spracherkennung für %@ ist noch nicht auf diesem Mac. macOS kann sie einmal von Apple laden. Dafür wird das Netzwerk genutzt; Video und Ton bleiben hier.",
        download: "Laden",
        downloading: "Wird geladen …",
        cancel: "Abbrechen",
        working: "Sprache wird gelesen …",
        noSound: "Dieses Video hat keinen Ton. Untertitel lassen sich trotzdem eintippen.",
        noWords: "Es wurden keine Wörter gehört. Untertitel lassen sich trotzdem eintippen.",
        unsupported: "Dieser Mac kann Sprache auf %@ nicht lesen. Untertitel lassen sich trotzdem eintippen.",
        notAllowed: "Lusko darf die Spracherkennung nicht nutzen. Erlaube sie in den Systemeinstellungen unter Datenschutz & Sicherheit oder tippe die Untertitel ein.",
        failed: "Die Sprache konnte nicht gelesen werden. Untertitel lassen sich trotzdem eintippen.",
        size: "Größe",
        small: "Klein",
        medium: "Mittel",
        large: "Groß",
        place: "Position",
        bottom: "Unten",
        top: "Oben",
        colour: "Farbe",
        start: "Anfang",
        end: "Ende",
        earlier: "0,1 Sekunden früher",
        later: "0,1 Sekunden später",
        delete: "Untertitel löschen",
        removeAll: "Alle Untertitel entfernen",
        linePlaceholder: "Untertiteltext"
    )
}
