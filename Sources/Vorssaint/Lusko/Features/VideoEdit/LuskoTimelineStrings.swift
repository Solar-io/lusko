// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the video editor's timeline. English and German; every other language gets the English. Same rules as
// `LuskoVideoEditStrings`.

import Foundation

struct LuskoTimelineStrings {
    let split: String
    let splitHint: String
    let timeline: String
    let partTitle: String
    let partHint: String
    let deletePart: String
    let moveEarlier: String
    let moveLater: String
    let zoomIn: String
    let zoomOut: String
    let speed: String
    let fades: String
    let fadeFromBlack: String
    let fadeToBlack: String
    let fadeOff: String
    let add: String
    let addClip: String
    let transition: String
    let transitionNone: String
    let dissolve: String
    let fadeThroughBlack: String
    let titleCard: String
    /// What a new card says until it is changed.
    let cardTitle: String
    let stillPicture: String
    let stillPrompt: String
    let cardText: String
    let cardBackground: String
    let cardLength: String
    /// In the order of `RecorderTextOverlay.Palette`.
    let cardColors: [String]

    func cardColor(_ palette: RecorderTextOverlay.Palette) -> String {
        let index = RecorderTextOverlay.Palette.allCases.firstIndex(of: palette) ?? 0
        return cardColors.indices.contains(index) ? cardColors[index] : palette.rawValue
    }

    static func `for`(_ language: AppLanguage) -> LuskoTimelineStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoTimelineStrings(
        split: "Split",
        splitHint: "Split at the playhead (⌘B)",
        timeline: "Timeline",
        partTitle: "Part",
        partHint: "Drag a part to move it, or one of its ends to trim it.",
        deletePart: "Delete part",
        moveEarlier: "Move earlier",
        moveLater: "Move later",
        zoomIn: "Zoom in",
        zoomOut: "Zoom out",
        speed: "Speed",
        fades: "Fades",
        fadeFromBlack: "Fade in from black",
        fadeToBlack: "Fade out to black",
        fadeOff: "Off",
        add: "Add",
        addClip: "Video clip…",
        transition: "Transition",
        transitionNone: "None",
        dissolve: "Dissolve",
        fadeThroughBlack: "Fade through black",
        titleCard: "Title card",
        cardTitle: "Title",
        stillPicture: "Still picture…",
        stillPrompt: "Choose the picture to add",
        cardText: "Words",
        cardBackground: "Background",
        cardLength: "Length",
        cardColors: ["White", "Black", "Blue", "Yellow", "Red", "Green"]
    )

    static let de = LuskoTimelineStrings(
        split: "Teilen",
        splitHint: "An der Abspielposition teilen (⌘B)",
        timeline: "Zeitleiste",
        partTitle: "Abschnitt",
        partHint: "Ziehe einen Abschnitt, um ihn zu verschieben, oder eines seiner Enden, um ihn zu kürzen.",
        deletePart: "Abschnitt löschen",
        moveEarlier: "Nach vorn",
        moveLater: "Nach hinten",
        zoomIn: "Vergrößern",
        zoomOut: "Verkleinern",
        speed: "Tempo",
        fades: "Blenden",
        fadeFromBlack: "Aus Schwarz einblenden",
        fadeToBlack: "Nach Schwarz ausblenden",
        fadeOff: "Aus",
        add: "Hinzufügen",
        addClip: "Videoclip…",
        transition: "Übergang",
        transitionNone: "Ohne",
        dissolve: "Überblenden",
        fadeThroughBlack: "Über Schwarz blenden",
        titleCard: "Titelkarte",
        cardTitle: "Titel",
        stillPicture: "Standbild…",
        stillPrompt: "Bild zum Hinzufügen wählen",
        cardText: "Text",
        cardBackground: "Hintergrund",
        cardLength: "Dauer",
        cardColors: ["Weiß", "Schwarz", "Blau", "Gelb", "Rot", "Grün"]
    )
}
