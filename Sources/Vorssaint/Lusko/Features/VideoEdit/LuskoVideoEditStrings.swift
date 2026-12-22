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
        joining: "Joining clips…",
        joinFailed: "That clip could not be added. Check that it is a video with a picture.",
        joinPrompt: "Choose the video to add to the end",
        joinNote: "The original file is not changed. Joined clips are saved as a new copy.",
        cropFourFive: "4:5",
        cropPositionHint: "Drag the picture to choose the part that is kept.",
        cropCentre: "Center",
        soundLabel: "Sound",
        cutStart: "Cut out a part",
        cutAdjustHint: "Drag the red ends over the part to remove.",
        moreBelow: "More options below",
        copied: "Video copied",
        exportFailed: "The video could not be saved"
    )

    static let de = LuskoVideoEditStrings(
        sectionTitle: "Video",
        rotateLeft: "Nach links drehen",
        rotateRight: "Nach rechts drehen",
        flipHorizontal: "Horizontal spiegeln",
        flipVertical: "Vertikal spiegeln",
        cropLabel: "Zuschneiden",
        joinButton: "Am Ende einen Clip anhängen",
        joining: "Clips werden verbunden …",
        joinFailed: "Der Clip konnte nicht angehängt werden. Prüfe, ob es ein Video mit Bild ist.",
        joinPrompt: "Wähle das Video, das am Ende angehängt wird",
        joinNote: "Die Originaldatei bleibt unverändert. Verbundene Clips werden als neue Kopie gespeichert.",
        cropFourFive: "4:5",
        cropPositionHint: "Ziehe das Bild, um den sichtbaren Teil zu wählen.",
        cropCentre: "Mitte",
        soundLabel: "Ton",
        cutStart: "Teil herausschneiden",
        cutAdjustHint: "Ziehe die roten Enden über den Teil, der wegfallen soll.",
        moreBelow: "Weitere Optionen unten",
        copied: "Video kopiert",
        exportFailed: "Das Video konnte nicht gesichert werden"
    )
}
