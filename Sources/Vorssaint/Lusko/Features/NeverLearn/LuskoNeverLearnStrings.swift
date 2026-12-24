// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of Lusko settings › Never learn from these apps (docs/plans/app-exclusions.md, "Settings page"), in English and German. Every
// other language gets the English, as `LuskoSettingsStrings` does. A field ending in `Format` takes the `%@` and `%d` its English does;
// `LuskoLocaleTests` checks that for German. TEST-LINKED.

import Foundation

struct LuskoNeverLearnStrings {
    /// The page's id in the Settings router (`LuskoNavRoute.neverLearnPageID`).
    static let pageID = "neverLearn"

    // The page
    let pageTitle: String
    let pageCaption: String

    // Your apps
    let yourApps: String
    let noApps: String
    let addApp: String
    let removeFormat: String
    let notOnThisMac: String
    let alreadyOnFormat: String
    let cannotAddFormat: String
    let pickerNote: String

    // Always on
    let alwaysOn: String
    let everyOther: String
    let limits: String

    // Already saved
    let alreadySaved: String
    let deleteOne: String
    let deleteFormat: String
    let savedWhere: String
    let confirmOne: String
    let confirmFormat: String
    let confirmMessage: String
    let delete: String
    let cancel: String
    let deleting: String
    let deletedOne: String
    let deletedFormat: String
    let deleteFailed: String

    /// Deleting always says how many, so it is never a surprise how much goes.
    func deleteTitle(_ count: Int) -> String { count == 1 ? deleteOne : String(format: deleteFormat, count) }
    func confirmTitle(_ count: Int) -> String { count == 1 ? confirmOne : String(format: confirmFormat, count) }
    func deletedText(_ count: Int) -> String { count == 1 ? deletedOne : String(format: deletedFormat, count) }

    static func `for`(_ language: AppLanguage) -> LuskoNeverLearnStrings {
        language == .de ? .de : .en
    }

    static var current: LuskoNeverLearnStrings { .for(LuskoLocale.language) }

    static let en = LuskoNeverLearnStrings(
        pageTitle: "Never learn from these apps",
        pageCaption: "Lusko does not save, learn from or send anything from these apps, and leaves their windows out of screenshots and recordings.",
        yourApps: "Your apps",
        noApps: "You have not added any apps.",
        addApp: "Add app",
        removeFormat: "Remove %@",
        notOnThisMac: "Not on this Mac",
        alreadyOnFormat: "%@ is a password manager, so it is always on.",
        cannotAddFormat: "%@ cannot be added, because macOS gives Lusko no way to recognize it.",
        pickerNote: "Password managers are always on, so they are not listed here. Neither are apps you already added.",
        alwaysOn: "Always on",
        everyOther: "And every other password manager Lusko knows",
        limits: "A password manager's browser extension may look like the browser to Lusko. To be sure, add the browser as well. "
            + "A copy from a small floating panel, such as 1Password Quick Access, may look like it came from the app behind it.",
        alreadySaved: "Already saved",
        deleteOne: "Delete 1 saved item from these apps",
        deleteFormat: "Delete %d saved items from these apps",
        savedWhere: "Saved earlier in clipboard history, the Clipboard Organizer or Recent Captures.",
        confirmOne: "Delete 1 saved item?",
        confirmFormat: "Delete %d saved items?",
        confirmMessage: "Everything Lusko saved from these apps goes, pinned items included. Everything else stays, including "
            + "pictures and recordings you saved as files. This cannot be undone.",
        delete: "Delete",
        cancel: "Cancel",
        deleting: "Deleting…",
        deletedOne: "Deleted 1 saved item.",
        deletedFormat: "Deleted %d saved items.",
        deleteFailed: "Not everything could be deleted. Try again.")

    static let de = LuskoNeverLearnStrings(
        pageTitle: "Nie von diesen Apps lernen",
        pageCaption: "Lusko speichert nichts aus diesen Apps, lernt nichts daraus, sendet nichts davon und lässt ihre Fenster in "
            + "Bildschirmfotos und Bildschirmaufnahmen weg.",
        yourApps: "Deine Apps",
        noApps: "Du hast noch keine Apps hinzugefügt.",
        addApp: "App hinzufügen",
        removeFormat: "%@ entfernen",
        notOnThisMac: "Nicht auf diesem Mac",
        alreadyOnFormat: "%@ ist ein Passwortmanager und deshalb immer aktiv.",
        cannotAddFormat: "%@ lässt sich nicht hinzufügen, weil Lusko die App in macOS nicht erkennen kann.",
        pickerNote: "Passwortmanager sind immer aktiv und stehen deshalb nicht hier, ebenso wenig bereits hinzugefügte Apps.",
        alwaysOn: "Immer aktiv",
        everyOther: "Und jeder andere Passwortmanager, den Lusko kennt",
        limits: "Die Browser-Erweiterung eines Passwortmanagers kann für Lusko wie der Browser aussehen. Um sicherzugehen, füge auch den "
            + "Browser hinzu. Eine Kopie aus einem kleinen schwebenden Fenster, etwa dem Schnellzugriff von 1Password, kann so aussehen, "
            + "als käme sie aus der App dahinter.",
        alreadySaved: "Bereits gespeichert",
        deleteOne: "1 gespeicherten Eintrag aus diesen Apps löschen",
        deleteFormat: "%d gespeicherte Einträge aus diesen Apps löschen",
        savedWhere: "Früher gespeichert im Zwischenablage-Verlauf, im Zwischenablage-Organizer oder in „Letzte Aufnahmen“.",
        confirmOne: "1 gespeicherten Eintrag löschen?",
        confirmFormat: "%d gespeicherte Einträge löschen?",
        confirmMessage: "Alles, was Lusko aus diesen Apps gespeichert hat, wird entfernt, auch Angeheftetes. Alles andere bleibt, auch "
            + "Bilder und Aufnahmen, die du als Dateien gesichert hast. Das lässt sich nicht widerrufen.",
        delete: "Löschen",
        cancel: "Abbrechen",
        deleting: "Wird gelöscht …",
        deletedOne: "1 gespeicherter Eintrag gelöscht.",
        deletedFormat: "%d gespeicherte Einträge gelöscht.",
        deleteFailed: "Nicht alles konnte gelöscht werden. Versuch es noch einmal.")
}
