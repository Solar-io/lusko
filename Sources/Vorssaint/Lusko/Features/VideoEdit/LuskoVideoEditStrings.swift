// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the video tools in the editor for a file that was opened from
// Finder, the menu or a drop: turn, mirror, crop, cut and join. English and German;
// every other language gets the English. Same rules as `LuskoMenuStrings`.

import Foundation

struct LuskoVideoEditStrings {
    let sectionTitle: String
    let rotateLeft: String
    let rotateRight: String
    let flipHorizontal: String
    let flipVertical: String
    let cropLabel: String
    let joinButton: String
    let joining: String
    let joinFailed: String
    let joinPrompt: String
    let joinNote: String
    let cropFourFive: String
    let cropPositionHint: String
    let cropCentre: String
    let soundLabel: String
    let cutStart: String
    let cutAdjustHint: String
    let moreBelow: String
    let copied: String
    let exportFailed: String
    let quitWhileSavingTitle: String
    let quitWhileSavingMessage: String
    let keepSaving: String
    let quitAnyway: String

    static func `for`(_ language: AppLanguage) -> LuskoVideoEditStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoVideoEditStrings(
        sectionTitle: "Video",
        rotateLeft: "Rotate left",
        rotateRight: "Rotate right",
        flipHorizontal: "Flip horizontal",
        flipVertical: "Flip vertical",
        cropLabel: "Crop",
        joinButton: "Add a clip to the end",
        joining: "Adding the clip…",
        joinFailed: "That clip could not be added. Check that it is a video with a picture.",
        joinPrompt: "Choose the video to add",
        joinNote: "The original files are not changed. A clip is copied in as it is, without re-encoding.",
        cropFourFive: "4:5",
        cropPositionHint: "Drag the picture to choose the part that is kept.",
        cropCentre: "Center",
        soundLabel: "Sound",
        cutStart: "Cut out a part",
        cutAdjustHint: "Drag the red ends over the part to remove.",
        moreBelow: "More options below",
        copied: "Video copied",
        exportFailed: "The video could not be saved",
        quitWhileSavingTitle: "A video is still being saved",
        quitWhileSavingMessage: "If you quit Lusko now, the save stops and the file is not written.",
        keepSaving: "Keep Saving",
        quitAnyway: "Quit Anyway"
    )

    static let de = LuskoVideoEditStrings(
        sectionTitle: "Video",
        rotateLeft: "Nach links drehen",
        rotateRight: "Nach rechts drehen",
        flipHorizontal: "Horizontal spiegeln",
        flipVertical: "Vertikal spiegeln",
        cropLabel: "Zuschneiden",
        joinButton: "Am Ende einen Clip anhängen",
        joining: "Clip wird hinzugefügt…",
        joinFailed: "Der Clip konnte nicht angehängt werden. Prüfe, ob es ein Video mit Bild ist.",
        joinPrompt: "Video zum Hinzufügen wählen",
        joinNote: "Die Originaldateien bleiben unverändert. Ein Clip wird so kopiert, wie er ist, ohne neu zu kodieren.",
        cropFourFive: "4:5",
        cropPositionHint: "Ziehe das Bild, um den sichtbaren Teil zu wählen.",
        cropCentre: "Mitte",
        soundLabel: "Ton",
        cutStart: "Teil herausschneiden",
        cutAdjustHint: "Ziehe die roten Enden über den Teil, der wegfallen soll.",
        moreBelow: "Weitere Optionen unten",
        copied: "Video kopiert",
        exportFailed: "Das Video konnte nicht gesichert werden",
        quitWhileSavingTitle: "Ein Video wird noch gesichert",
        quitWhileSavingMessage: "Wenn du Lusko jetzt beendest, wird das Sichern abgebrochen und die Datei nicht geschrieben.",
        keepSaving: "Weiter sichern",
        quitAnyway: "Trotzdem beenden"
    )
}
