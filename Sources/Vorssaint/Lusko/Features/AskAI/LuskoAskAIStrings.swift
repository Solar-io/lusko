// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI's visible words, in English and German. One field per string, so a language that misses one does not build. A field ending in
// `Format` takes `%@` in the same place as its English. TEST-LINKED (the German is checked for `%@` by `LuskoAskAITests`).

import Foundation

struct LuskoAskAIStrings {
    let title: String
    let summary: String
    let cardTitle: String
    let translate: String
    let shorten: String
    let explain: String
    let replace: String
    let copy: String
    let close: String
    let cancel: String
    let working: String
    let escHint: String
    let answerHeading: String
    let languageLabel: String
    let modelLineFormat: String
    let openModels: String
    let copied: String

    // Refusals and outcomes
    let nothingSelected: String
    let ownWindow: String
    let passwordManager: String
    let passwordField: String
    let unreadable: String
    let tooLongFormat: String
    let notAllowedFormat: String
    let noModelChosen: String
    let onDeviceNotReady: String
    let notReachable: String
    let timedOut: String
    let noAnswer: String
    let cutOff: String
    let cancelled: String
    let replaceUnavailable: String
    let replaceWithheld: String
    let replaceMoved: String
    let readOnlyNote: String

    // Settings page
    let shortcutHeader: String
    let enabledToggle: String
    let enabledDetail: String
    let modelHeader: String
    let translateLanguage: String
    let shortcutReset: String
    let shortcutConflict: String

    /// Language names for the Translate menu, in the order of `LuskoAskAIPolicy.languages`.
    let languageNames: [String]

    static let en = LuskoAskAIStrings(
        title: "Ask AI",
        summary: "Select text in any app, then translate, shorten or explain it with the AI model you chose. Nothing is replaced until you press Replace.",
        cardTitle: "Ask AI",
        translate: "Translate",
        shorten: "Shorten",
        explain: "Explain",
        replace: "Replace",
        copy: "Copy",
        close: "Close",
        cancel: "Cancel",
        working: "Working…",
        escHint: "Esc closes",
        answerHeading: "Answer",
        languageLabel: "Language",
        modelLineFormat: "Model: %@",
        openModels: "Open AI Models",
        copied: "Copied",
        nothingSelected: "Select some text first.",
        ownWindow: "Ask AI does not work on Lusko's own windows.",
        passwordManager: "Ask AI never works in password managers or apps Lusko never learns from.",
        passwordField: "A password field is active, so Ask AI did nothing.",
        unreadable: "Ask AI could not read the selection in this app. Nothing was sent.",
        tooLongFormat: "This selection is longer than %@ characters, the limit for this model. Select less.",
        notAllowedFormat: "Ask AI may not send text to %@ yet. Check its address and your agreement on the AI Models page.",
        noModelChosen: "No model is chosen for Ask AI. Choose one on the AI Models page.",
        onDeviceNotReady: "Lusko's on-device model is not ready. Strike must be installed and on, and its model downloaded.",
        notReachable: "The model could not be reached.",
        timedOut: "The model took longer than a minute.",
        noAnswer: "The model gave no usable answer.",
        cutOff: "The model ran out of room before it finished. Select less text, or choose another model on AI Models.",
        cancelled: "Cancelled.",
        replaceUnavailable: "The app in front changed, so the answer stays here. Copy it instead.",
        replaceWithheld: "Replace is not offered here: this may be a terminal, or the answer has several lines in a code editor. Copy it instead.",
        replaceMoved: "The cursor is in another field now, so the answer stays here. Copy it instead.",
        readOnlyNote: "This text cannot be replaced here. Copy the answer instead.",
        shortcutHeader: "Shortcut",
        enabledToggle: "Ask AI about selected text",
        enabledDetail: "Select text, press the shortcut, then choose Translate, Shorten or Explain. Escape closes the card and cancels a reply still running.",
        modelHeader: "Model",
        translateLanguage: "Translate into",
        shortcutReset: "Reset",
        shortcutConflict: "Another app or feature already uses this shortcut. Pick a different one.",
        languageNames: ["German", "English", "French", "Spanish", "Italian", "Dutch", "Portuguese", "Polish"])

    static let de = LuskoAskAIStrings(
        title: "KI fragen",
        summary: "Markiere Text in einer beliebigen App und übersetze, kürze oder erkläre ihn mit dem KI-Modell deiner Wahl. Ersetzt wird nichts, bevor du Ersetzen drückst.",
        cardTitle: "KI fragen",
        translate: "Übersetzen",
        shorten: "Kürzen",
        explain: "Erklären",
        replace: "Ersetzen",
        copy: "Kopieren",
        close: "Schließen",
        cancel: "Abbrechen",
        working: "Arbeitet…",
        escHint: "Esc schließt",
        answerHeading: "Antwort",
        languageLabel: "Sprache",
        modelLineFormat: "Modell: %@",
        openModels: "KI-Modelle öffnen",
        copied: "Kopiert",
        nothingSelected: "Markiere zuerst einen Text.",
        ownWindow: "KI fragen arbeitet nicht in Lusko-Fenstern.",
        passwordManager: "KI fragen arbeitet nie in Passwort-Managern oder Apps, von denen Lusko nie lernt.",
        passwordField: "Ein Passwortfeld ist aktiv, daher hat KI fragen nichts getan.",
        unreadable: "KI fragen konnte die Auswahl in dieser App nicht lesen. Es wurde nichts gesendet.",
        tooLongFormat: "Diese Auswahl ist länger als %@ Zeichen, die Grenze für dieses Modell. Markiere weniger.",
        notAllowedFormat: "KI fragen darf an %@ noch keinen Text senden. Prüfe auf der Seite KI-Modelle die Adresse und deine Zustimmung.",
        noModelChosen: "Für KI fragen ist kein Modell gewählt. Wähle eines auf der Seite KI-Modelle.",
        onDeviceNotReady: "Das Modell auf dem Mac ist nicht bereit. Strike muss installiert und eingeschaltet sein, und sein Modell muss geladen sein.",
        notReachable: "Das Modell war nicht erreichbar.",
        timedOut: "Das Modell hat länger als eine Minute gebraucht.",
        noAnswer: "Das Modell hat keine brauchbare Antwort gegeben.",
        cutOff: "Dem Modell ging der Platz aus, bevor es fertig war. Markiere weniger Text oder wähle unter KI-Modelle ein anderes Modell.",
        cancelled: "Abgebrochen.",
        replaceUnavailable: "Die App im Vordergrund hat sich geändert, daher bleibt die Antwort hier. Kopiere sie stattdessen.",
        replaceWithheld: "Ersetzen gibt es hier nicht: Das könnte ein Terminal sein, oder die Antwort hat mehrere Zeilen in einem Code-Editor. Kopiere sie stattdessen.",
        replaceMoved: "Der Cursor steht jetzt in einem anderen Feld, daher bleibt die Antwort hier. Kopiere sie stattdessen.",
        readOnlyNote: "Dieser Text lässt sich hier nicht ersetzen. Kopiere die Antwort stattdessen.",
        shortcutHeader: "Kurzbefehl",
        enabledToggle: "KI zu markiertem Text fragen",
        enabledDetail: "Markiere Text, drücke den Kurzbefehl und wähle Übersetzen, Kürzen oder Erklären. Escape schließt die Karte und bricht eine laufende Antwort ab.",
        modelHeader: "Modell",
        translateLanguage: "Übersetzen in",
        shortcutReset: "Zurücksetzen",
        shortcutConflict: "Eine andere App oder Funktion nutzt diesen Kurzbefehl schon. Wähle einen anderen.",
        languageNames: ["Deutsch", "Englisch", "Französisch", "Spanisch", "Italienisch", "Niederländisch", "Portugiesisch", "Polnisch"])

    static var current: LuskoAskAIStrings { LuskoLocale.language == .de ? .de : .en }

    func format(_ format: String, _ value: String) -> String { String(format: format, value) }

    func message(for refusal: LuskoAskAIRefusal) -> String {
        switch refusal {
        case .ownWindow: return ownWindow
        case .passwordManager: return passwordManager
        case .passwordField: return passwordField
        case .unreadable: return unreadable
        case .nothingSelected: return nothingSelected
        case .tooLong(let limit): return format(tooLongFormat, String(limit))
        }
    }

    /// The words for a failed or unsent request. The text of an error from a provider is never shown: it can hold file or message content.
    func message(for error: LuskoAIError, providerTitle: String?) -> String {
        switch error {
        // The AI section could not be read, so every AI tool is held: the way forward is the same page.
        case .notEnabled: return noModelChosen
        case .policyBlocked: return format(notAllowedFormat, providerTitle ?? "—")
        case .unsupported(let why) where why.hasPrefix("Strike") || why.hasPrefix("This build"): return onDeviceNotReady
        case .unsupported: return noModelChosen
        case .timedOut: return timedOut
        case .cancelled: return cancelled
        case .badOutput: return noAnswer
        default: return notReachable
        }
    }

    func message(for outcome: LuskoAskAIOutcome, providerTitle: String?) -> String? {
        switch outcome {
        case .refused(let refusal): return message(for: refusal)
        case .notSent(let error), .failed(let error): return message(for: error, providerTitle: providerTitle)
        case .noAnswer: return noAnswer
        case .cutOff: return cutOff
        case .unreachable: return notReachable
        case .cancelled: return cancelled
        case .answer: return nil
        }
    }

    func languageName(_ code: String) -> String {
        guard let index = LuskoAskAIPolicy.languages.firstIndex(where: { $0.code == code }) else { return languageNames[1] }
        return languageNames[index]
    }
}
