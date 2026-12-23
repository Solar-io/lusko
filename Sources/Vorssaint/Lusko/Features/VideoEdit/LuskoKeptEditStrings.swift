// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words about keeping a video after its editor closes. English and German; every other language gets the English.
// Same rules as `LuskoVideoEditStrings`. TEST-LINKED.

import Foundation

struct LuskoKeptEditStrings {
    let askTitle: String
    let askMessage: String
    let askTwoWeeks: String
    let askUntilDeleted: String
    let askNever: String
    let setting: String
    let notChosen: String
    let twoWeeks: String
    let untilDeleted: String
    let never: String
    let limit: String
    let noLimit: String
    let note: String
    let listTitle: String
    let empty: String
    let recording: String
    let open: String
    let deleteNow: String
    let deleteTitle: String
    let deleteMessage: String
    let cancel: String
    let keptHUD: String
    /// %d is how many videos.
    let shrinkTitle: String
    let shrinkMessage: String
    let shrinkConfirm: String

    func name(_ retention: LuskoEditRetention) -> String {
        switch retention {
        case .twoWeeks: return twoWeeks
        case .untilDeleted: return untilDeleted
        case .never: return never
        }
    }

    static func `for`(_ language: AppLanguage) -> LuskoKeptEditStrings {
        language == .de ? .de : .en
    }

    static let en = LuskoKeptEditStrings(
        askTitle: "Keep videos after you close the editor?",
        askMessage: "Lusko can keep a closed video on this Mac so you can open it again from Recent captures and fix something. Kept videos use up to 10 GB; past that the oldest are deleted. You can change this in the settings.",
        askTwoWeeks: "Keep for 14 Days",
        askUntilDeleted: "Keep Until I Delete Them",
        askNever: "Don’t Keep",
        setting: "Keep videos after closing",
        notChosen: "Not chosen yet",
        twoWeeks: "For 14 days",
        untilDeleted: "Until I delete them",
        never: "Don’t keep",
        limit: "Size limit",
        noLimit: "No limit",
        note: "Kept videos stay on this Mac. With 14 days chosen they are deleted after that, and past the size limit the oldest go first. Files you saved and originals are never touched.",
        listTitle: "Videos you can still edit",
        empty: "No kept videos",
        recording: "Screen recording",
        open: "Open",
        deleteNow: "Delete now",
        deleteTitle: "Delete this kept video?",
        deleteMessage: "Its edits are deleted with it. Files you saved and the original file are not touched.",
        cancel: "Cancel",
        keptHUD: "Kept under Recent captures",
        shrinkTitle: "Delete %d kept videos now?",
        shrinkMessage: "They do not fit the new setting. Files you saved and originals are not touched.",
        shrinkConfirm: "Delete and Change")

    static let de = LuskoKeptEditStrings(
        askTitle: "Videos nach dem Schließen des Editors behalten?",
        askMessage: "Lusko kann ein geschlossenes Video auf diesem Mac behalten, damit du es unter den letzten Aufnahmen wieder öffnen und etwas korrigieren kannst. Behaltene Videos belegen höchstens 10 GB; darüber werden die ältesten gelöscht. Du kannst das in den Einstellungen ändern.",
        askTwoWeeks: "14 Tage behalten",
        askUntilDeleted: "Behalten, bis ich sie lösche",
        askNever: "Nicht behalten",
        setting: "Videos nach dem Schließen behalten",
        notChosen: "Noch nicht gewählt",
        twoWeeks: "14 Tage",
        untilDeleted: "Bis ich sie lösche",
        never: "Nicht behalten",
        limit: "Größenlimit",
        noLimit: "Kein Limit",
        note: "Behaltene Videos bleiben auf diesem Mac. Bei 14 Tagen werden sie danach gelöscht, über dem Größenlimit die ältesten zuerst. Gesicherte Dateien und Originale bleiben unberührt.",
        listTitle: "Videos, die du noch bearbeiten kannst",
        empty: "Keine behaltenen Videos",
        recording: "Bildschirmaufnahme",
        open: "Öffnen",
        deleteNow: "Jetzt löschen",
        deleteTitle: "Dieses behaltene Video löschen?",
        deleteMessage: "Seine Bearbeitungen werden mit gelöscht. Gesicherte Dateien und die Originaldatei bleiben unberührt.",
        cancel: "Abbrechen",
        keptHUD: "Unter den letzten Aufnahmen behalten",
        shrinkTitle: "%d behaltene Videos jetzt löschen?",
        shrinkMessage: "Sie passen nicht zur neuen Einstellung. Gesicherte Dateien und Originale bleiben unberührt.",
        shrinkConfirm: "Löschen und ändern")
}
