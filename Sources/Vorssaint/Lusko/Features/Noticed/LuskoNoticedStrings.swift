// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: its words, English and German. TEST-LINKED.

import Foundation

struct LuskoNoticedStrings {
    let title: String
    let summary: String

    let masterToggle: String
    let masterDetail: String
    let sourcesHeader: String
    let typedToggle: String
    let typedDetail: String
    let copiedToggle: String
    let copiedDetail: String

    let listHeader: String
    let listEmpty: String
    let listOff: String
    /// "%@" is the number of times.
    let typedCountFormat: String
    let copiedCountFormat: String
    let makeIt: String
    let notNow: String
    let never: String
    let makeHelp: String
    let notNowHelp: String
    let neverHelp: String

    let streakTyped: String
    let streakCopied: String
    let streakOff: String
    let streakKeep: String

    let heldHeader: String
    /// "%@" is a number.
    let heldCountingFormat: String
    let heldNeverFormat: String
    let heldSuggestionsFormat: String
    let heldDetail: String
    let forget: String
    let forgetQuestion: String
    let forgetMessage: String
    let cancel: String

    let appsHeader: String
    let appsDetail: String
    let addApp: String
    /// "%@" is an app's name.
    let removeAppFormat: String

    let snippetsOffTitle: String
    let snippetsOffMessage: String
    let turnOn: String
    let openSettings: String

    let noticeTitle: String
    let noticeTypedFormat: String
    let noticeCopiedFormat: String

    // Moved files.
    let movedToggle: String
    let movedDetail: String
    /// %1$d times, %2$@ file type, %3$@ from-folder, %4$@ to-folder.
    let movedCountFormat: String
    let noticeMovedFormat: String
    let streakMoved: String
    let makeRuleHelp: String
    /// %1$@ file type, %2$@ from-folder, %3$@ to-folder, and %4$@ the shared word.
    let ruleFormat: String
    let ruleWordFormat: String
    /// %1$@ file name, %2$@ folder.
    let questionFormat: String
    let noticeAskFormat: String
    let movedFormat: String
    let moveIt: String
    let moveItHelp: String
    let leaveIt: String
    let leaveItHelp: String
    let undo: String
    let undoHelp: String
    let rulesHeader: String
    let rulesDetail: String
    let ruleMode: String
    let askEachTime: String
    let moveOnItsOwn: String
    let alwaysAsks: String
    let removeRule: String
    let movedHeader: String
    let foldersHeader: String
    let addFolder: String
    let problemTaken: String
    let problemNoFolder: String
    let problemChanged: String
    let problemFailed: String

    static var current: LuskoNoticedStrings { LuskoLocale.language == .de ? de : en }

    func count(_ suggestion: LuskoNoticedSuggestion) -> String { sentence(suggestion, typedCountFormat, copiedCountFormat, movedCountFormat) }

    func notice(_ suggestion: LuskoNoticedSuggestion) -> String { sentence(suggestion, noticeTypedFormat, noticeCopiedFormat, noticeMovedFormat) }

    private func sentence(_ suggestion: LuskoNoticedSuggestion, _ typed: String, _ copied: String, _ moved: String) -> String {
        if case .moveRule(let move) = suggestion.offer {
            return String(format: moved, suggestion.count, move.ext.uppercased(), folder(move.from), folder(move.to))
        }
        return (suggestion.source == .typed ? typed : copied).replacingOccurrences(of: "%@", with: String(suggestion.count))
    }

    func streak(_ source: LuskoNoticedSource) -> String {
        switch source {
        case .typed: return streakTyped
        case .copied: return streakCopied
        case .moved: return streakMoved
        }
    }

    private func folder(_ path: String) -> String { (path as NSString).lastPathComponent }

    func rule(_ move: LuskoNoticedMove) -> String {
        String(format: move.word == nil ? ruleFormat : ruleWordFormat,
               move.ext.uppercased(), folder(move.from), folder(move.to), move.word ?? "")
    }

    func question(_ waiting: LuskoNoticedWaiting) -> String { String(format: questionFormat, folder(waiting.path), folder(waiting.to)) }

    func ask(_ waiting: LuskoNoticedWaiting) -> String { String(format: noticeAskFormat, folder(waiting.path), folder(waiting.to)) }

    func moved(_ op: LuskoRuleJournalOp) -> String {
        String(format: movedFormat, folder(op.to ?? ""), folder(((op.to ?? "") as NSString).deletingLastPathComponent))
    }

    func problem(_ problem: LuskoNoticedMoveProblem) -> String {
        switch problem {
        case .taken: return problemTaken
        case .noFolder: return problemNoFolder
        case .changed: return problemChanged
        case .failed: return problemFailed
        }
    }

    static let en = LuskoNoticedStrings(
        title: "Lusko noticed",
        summary: "Spots what you keep doing and offers to do it for you: a snippet for a line you repeat, a rule for files you keep moving the same way. Off until you turn it on, and everything stays on this Mac.",
        masterToggle: "Notice what I repeat",
        masterDetail: "Lusko only offers. Nothing is created or moved until you say yes. Move rules run only while this is on.",
        sourcesHeader: "What it watches",
        typedToggle: "Text you type",
        typedDetail: "Reads your typing in every app to find lines you repeat. Never in password fields, password managers, terminals, remote desktop or virtual machines. Lines are not saved while they are being counted.",
        copiedToggle: "Text you copy",
        copiedDetail: "Looks at what you copy to find text you copy again. Never what a password manager marks as secret. Text is not saved while it is being counted.",
        listHeader: "Noticed",
        listEmpty: "Nothing yet. A line shows up here after 5 times on 2 different days, a move after 4 files.",
        listOff: "Lusko is not watching anything.",
        typedCountFormat: "You've typed this %@ times. Make it a snippet?",
        copiedCountFormat: "You've copied this %@ times. Make it a snippet?",
        makeIt: "Make it",
        notNow: "Not now",
        never: "Never",
        makeHelp: "Open it as a new snippet, ready to save",
        notNowHelp: "Ask again after 14 days",
        neverHelp: "Never offer this again",
        streakTyped: "You said Never 3 times in a row. Stop watching what you type?",
        streakCopied: "You said Never 3 times in a row. Stop watching what you copy?",
        streakOff: "Stop watching",
        streakKeep: "Keep watching",
        heldHeader: "What Lusko noticed",
        heldCountingFormat: "Lines and moves being counted: %@",
        heldNeverFormat: "Never offer: %@",
        heldSuggestionsFormat: "Waiting for your answer: %@",
        heldDetail: "Counted lines are kept only as scrambled fingerprints that cannot be read back. Text is readable only while it is a suggestion, and is removed when you answer.",
        forget: "Forget everything",
        forgetQuestion: "Forget everything Lusko noticed?",
        forgetMessage: "Counts, suggestions, the list of moved files and your Never answers are deleted. Your snippets and move rules stay.",
        cancel: "Cancel",
        appsHeader: "Apps never looked at",
        appsDetail: "Password managers, Keychain Access, terminals and code editors, remote desktop apps, virtual machines and Lusko are always left alone. Add any others here.",
        addApp: "Add app",
        removeAppFormat: "Remove %@",
        snippetsOffTitle: "Turn on Text snippets?",
        snippetsOffMessage: "Making this a snippet needs Text snippets, which is off.",
        turnOn: "Turn on",
        openSettings: "Open settings",
        noticeTitle: "Lusko noticed something",
        noticeTypedFormat: "You've typed the same line %@ times. Open Lusko to make it a snippet.",
        noticeCopiedFormat: "You've copied the same text %@ times. Open Lusko to make it a snippet.",
        movedToggle: "Files you move",
        movedDetail: "Watches the folders below for files you move somewhere else. While counting, it keeps only scrambled fingerprints of the folders, file type and name words.",
        movedCountFormat: "You've moved %1$d %2$@ files from %3$@ to %4$@. Want Lusko to do it?",
        noticeMovedFormat: "You've moved %1$d %2$@ files from %3$@ to %4$@. Open Lusko to make it a rule.",
        streakMoved: "You said Never 3 times in a row. Stop watching the files you move?",
        makeRuleHelp: "Make a rule that asks before each move",
        ruleFormat: "%1$@ files in %2$@ go to %3$@",
        ruleWordFormat: "%1$@ files with “%4$@” in %2$@ go to %3$@",
        questionFormat: "Move %1$@ to %2$@?",
        noticeAskFormat: "Lusko can move %1$@ to %2$@. Open Lusko to say yes.",
        movedFormat: "Moved %1$@ to %2$@",
        moveIt: "Move",
        moveItHelp: "Move this file",
        leaveIt: "Leave it",
        leaveItHelp: "Keep this file where it is",
        undo: "Undo",
        undoHelp: "Put the file back",
        rulesHeader: "Move rules",
        rulesDetail: "A rule only acts on files that arrive after it was made, and never replaces a file.",
        ruleMode: "How this rule moves files",
        askEachTime: "Ask me each time",
        moveOnItsOwn: "Move on its own",
        alwaysAsks: "These file names share no word, so this rule always asks",
        removeRule: "Remove rule",
        movedHeader: "Moved by Lusko",
        foldersHeader: "Folders watched for moves",
        addFolder: "Add folder",
        problemTaken: "A file with that name is already there, so nothing was moved.",
        problemNoFolder: "The folder is not there, so nothing was moved.",
        problemChanged: "The file has been moved or replaced since, so it was left alone.",
        problemFailed: "The file could not be moved.")

    static let de = LuskoNoticedStrings(
        title: "Lusko ist aufgefallen",
        summary: "Bemerkt, was du immer wieder tust, und bietet an, es zu übernehmen: einen Textbaustein für eine wiederholte Zeile, eine Regel für Dateien, die du immer gleich bewegst. Aus, bis du es einschaltest, und alles bleibt auf diesem Mac.",
        masterToggle: "Wiederholungen bemerken",
        masterDetail: "Lusko bietet nur an. Nichts wird angelegt oder bewegt, bevor du zustimmst. Verschieberegeln laufen nur, solange dies an ist.",
        sourcesHeader: "Was beobachtet wird",
        typedToggle: "Getippter Text",
        typedDetail: "Liest dein Tippen in allen Apps, um wiederholte Zeilen zu finden. Nie in Passwortfeldern, Passwortmanagern, Terminals, Fernzugriff oder virtuellen Maschinen. Beim Zählen werden die Zeilen nicht gespeichert.",
        copiedToggle: "Kopierter Text",
        copiedDetail: "Sieht sich an, was du kopierst, um wiederholt Kopiertes zu finden. Nie, was ein Passwortmanager als geheim markiert. Beim Zählen wird der Text nicht gespeichert.",
        listHeader: "Aufgefallen",
        listEmpty: "Noch nichts. Eine Zeile erscheint hier nach 5 Mal an 2 verschiedenen Tagen, eine Verschiebung nach 4 Dateien.",
        listOff: "Lusko beobachtet gerade nichts.",
        typedCountFormat: "Das hast du %@ Mal getippt. Als Textbaustein anlegen?",
        copiedCountFormat: "Das hast du %@ Mal kopiert. Als Textbaustein anlegen?",
        makeIt: "Anlegen",
        notNow: "Nicht jetzt",
        never: "Nie",
        makeHelp: "Als neuen Textbaustein öffnen, bereit zum Sichern",
        notNowHelp: "In 14 Tagen wieder fragen",
        neverHelp: "Das nie wieder anbieten",
        streakTyped: "Du hast 3 Mal nacheinander Nie gewählt. Getippten Text nicht mehr beobachten?",
        streakCopied: "Du hast 3 Mal nacheinander Nie gewählt. Kopierten Text nicht mehr beobachten?",
        streakOff: "Nicht mehr beobachten",
        streakKeep: "Weiter beobachten",
        heldHeader: "Was Lusko aufgefallen ist",
        heldCountingFormat: "Gezählte Zeilen und Verschiebungen: %@",
        heldNeverFormat: "Nie anbieten: %@",
        heldSuggestionsFormat: "Warten auf deine Antwort: %@",
        heldDetail: "Gezählte Zeilen werden nur als unlesbare Fingerabdrücke gehalten. Lesbar ist Text nur, solange er ein Vorschlag ist, und er wird entfernt, sobald du antwortest.",
        forget: "Alles vergessen",
        forgetQuestion: "Alles vergessen, was Lusko aufgefallen ist?",
        forgetMessage: "Zählungen, Vorschläge, die Liste der bewegten Dateien und deine Nie-Antworten werden gelöscht. Deine Textbausteine und Verschieberegeln bleiben.",
        cancel: "Abbrechen",
        appsHeader: "Nie beobachtete Apps",
        appsDetail: "Passwortmanager, Schlüsselbundverwaltung, Terminals und Code-Editoren, Fernzugriff, virtuelle Maschinen und Lusko bleiben immer außen vor. Weitere kannst du hier hinzufügen.",
        addApp: "App hinzufügen",
        removeAppFormat: "%@ entfernen",
        snippetsOffTitle: "Textbausteine einschalten?",
        snippetsOffMessage: "Dafür werden Textbausteine gebraucht, und die sind aus.",
        turnOn: "Einschalten",
        openSettings: "Einstellungen öffnen",
        noticeTitle: "Lusko ist etwas aufgefallen",
        noticeTypedFormat: "Du hast dieselbe Zeile %@ Mal getippt. Öffne Lusko, um daraus einen Textbaustein zu machen.",
        noticeCopiedFormat: "Du hast denselben Text %@ Mal kopiert. Öffne Lusko, um daraus einen Textbaustein zu machen.",
        movedToggle: "Bewegte Dateien",
        movedDetail: "Beobachtet die Ordner unten auf Dateien, die du woandershin bewegst. Beim Zählen werden nur unlesbare Fingerabdrücke von Ordnern, Dateityp und Wörtern im Namen gehalten.",
        movedCountFormat: "Du hast %1$d %2$@-Dateien von %3$@ nach %4$@ bewegt. Soll Lusko das übernehmen?",
        noticeMovedFormat: "Du hast %1$d %2$@-Dateien von %3$@ nach %4$@ bewegt. Öffne Lusko, um eine Regel daraus zu machen.",
        streakMoved: "Du hast 3 Mal nacheinander Nie gewählt. Bewegte Dateien nicht mehr beobachten?",
        makeRuleHelp: "Eine Regel anlegen, die vor jedem Bewegen fragt",
        ruleFormat: "%1$@-Dateien in %2$@ kommen nach %3$@",
        ruleWordFormat: "%1$@-Dateien mit „%4$@“ in %2$@ kommen nach %3$@",
        questionFormat: "%1$@ nach %2$@ bewegen?",
        noticeAskFormat: "Lusko kann %1$@ nach %2$@ bewegen. Öffne Lusko, um zuzustimmen.",
        movedFormat: "%1$@ nach %2$@ bewegt",
        moveIt: "Bewegen",
        moveItHelp: "Diese Datei bewegen",
        leaveIt: "Liegen lassen",
        leaveItHelp: "Die Datei bleibt, wo sie ist",
        undo: "Rückgängig",
        undoHelp: "Die Datei zurücklegen",
        rulesHeader: "Verschieberegeln",
        rulesDetail: "Eine Regel wirkt nur auf Dateien, die nach ihrem Anlegen ankommen, und ersetzt nie eine Datei.",
        ruleMode: "Wie diese Regel Dateien bewegt",
        askEachTime: "Jedes Mal fragen",
        moveOnItsOwn: "Selbst bewegen",
        alwaysAsks: "Diese Dateinamen haben kein gemeinsames Wort, darum fragt die Regel immer",
        removeRule: "Regel entfernen",
        movedHeader: "Von Lusko bewegt",
        foldersHeader: "Auf Verschiebungen beobachtete Ordner",
        addFolder: "Ordner hinzufügen",
        problemTaken: "Dort liegt schon eine Datei mit diesem Namen, darum wurde nichts bewegt.",
        problemNoFolder: "Der Ordner ist nicht da, darum wurde nichts bewegt.",
        problemChanged: "Die Datei wurde seitdem bewegt oder ersetzt und blieb unberührt.",
        problemFailed: "Die Datei konnte nicht bewegt werden.")
}
