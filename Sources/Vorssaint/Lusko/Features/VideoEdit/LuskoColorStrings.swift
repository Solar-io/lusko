// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the colour controls in the video editor. English and German; every other language gets the English. Same rules as
// `LuskoVideoEditStrings`. TEST-LINKED.

import Foundation

struct LuskoColorStrings {
    let title: String
    let improve: String
    let improveHint: String
    let working: String
    let alreadyGood: String
    let failed: String
    let brightness: String
    let contrast: String
    let saturation: String
    let warmth: String
    let reset: String

    static func `for`(_ language: AppLanguage) -> LuskoColorStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoColorStrings(
        title: "Color",
        improve: "Improve",
        improveHint: "Set the sliders from a few frames of this video",
        working: "Looking at the video…",
        alreadyGood: "This video already looks good.",
        failed: "The video could not be read.",
        brightness: "Brightness",
        contrast: "Contrast",
        saturation: "Saturation",
        warmth: "Warmth",
        reset: "Reset color"
    )

    static let de = LuskoColorStrings(
        title: "Farbe",
        improve: "Verbessern",
        improveHint: "Regler nach einigen Bildern dieses Videos einstellen",
        working: "Video wird geprüft …",
        alreadyGood: "Dieses Video sieht schon gut aus.",
        failed: "Das Video konnte nicht gelesen werden.",
        brightness: "Helligkeit",
        contrast: "Kontrast",
        saturation: "Sättigung",
        warmth: "Wärme",
        reset: "Farbe zurücksetzen"
    )
}
