// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Every word Desk setups shows, in English and German (`LuskoLocale.language`). The hub name and description are
// in `LuskoLocale`'s tables. TEST-LINKED.

import Foundation

struct LuskoDeskSetupsStrings {
    let language: AppLanguage

    static var current: LuskoDeskSetupsStrings { LuskoDeskSetupsStrings(language: LuskoLocale.language) }

    private func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { t("Desk setups", "Schreibtisch-Setups") }
    var intro: String {
        t("Arrange your windows, then save them. A setup brings them back to the same places.",
          "Ordne deine Fenster an und speichere sie. Ein Setup bringt sie an dieselben Plätze zurück.")
    }
    var save: String { t("Save current windows", "Aktuelle Fenster speichern") }
    var full: String {
        t("Nine setups are saved, which is the most. Delete one to save another.",
          "Neun Setups sind gespeichert, mehr gehen nicht. Lösche eines, um ein neues zu speichern.")
    }
    var openClosedApps: String { t("Open apps that are closed", "Geschlossene Apps öffnen") }
    var openClosedAppsDetail: String {
        t("Bringing a setup back also opens its apps if you have quit them.",
          "Beim Zurückholen eines Setups werden auch seine beendeten Apps geöffnet.")
    }
    var bringBack: String { t("Bring back", "Zurückholen") }
    var update: String { t("Update", "Aktualisieren") }
    var updateHelp: String {
        t("Replace this setup with the windows as they are now.", "Ersetzt dieses Setup durch die jetzigen Fenster.")
    }
    var delete: String { t("Delete", "Löschen") }
    var namePlaceholder: String { t("Setup name", "Name des Setups") }
    var shortcut: String { t("Shortcut", "Kurzbefehl") }
    var noShortcut: String { t("Record shortcut", "Kurzbefehl aufnehmen") }
    var shortcutRefused: String {
        t("macOS refused this shortcut. Another app probably has it.",
          "macOS hat diesen Kurzbefehl abgelehnt. Wahrscheinlich nutzt ihn eine andere App.")
    }
    var needsAccessibility: String {
        t("Accessibility is off. Desk setups cannot see or move windows until you allow Lusko in System Settings, "
            + "Privacy and Security, Accessibility.",
          "Die Bedienungshilfen sind aus. Schreibtisch-Setups kann Fenster erst sehen und bewegen, wenn du Lusko in "
            + "den Systemeinstellungen unter Datenschutz & Sicherheit, Bedienungshilfen erlaubst.")
    }
    var needsAccessibilityShort: String {
        t("Desk setups needs Accessibility.", "Schreibtisch-Setups braucht die Bedienungshilfen.")
    }
    var grantAccessibility: String { t("Allow Accessibility", "Bedienungshilfen erlauben") }
    var nothingToSave: String { t("There are no windows to save.", "Es gibt keine Fenster zum Speichern.") }
    var saveFailed: String { t("The setup could not be saved.", "Das Setup konnte nicht gespeichert werden.") }
    var keywords: String {
        "desk setup windows monitors arrangement layout restore fenster monitore anordnung schreibtisch"
    }

    func defaultName(_ number: Int) -> String { "Setup \(number)" }

    func bringBack(_ name: String) -> String { t("Bring back \(name)", "\(name) zurückholen") }

    func saved(_ name: String) -> String { t("Saved \(name).", "\(name) gespeichert.") }

    func summary(monitors: Int, windows: Int) -> String {
        let screens = monitors == 1 ? t("1 monitor", "1 Monitor") : t("\(monitors) monitors", "\(monitors) Monitore")
        let count = windows == 1 ? t("1 window", "1 Fenster") : t("\(windows) windows", "\(windows) Fenster")
        return "\(screens), \(count)"
    }

    func usedBy(_ owner: String) -> String {
        t("\(owner) already uses this shortcut.", "\(owner) verwendet diesen Kurzbefehl bereits.")
    }

    func reason(_ reason: LuskoDeskMissReason, _ count: Int) -> String {
        let one = count == 1
        switch reason {
        case .missingMonitor:
            return t("\(count) \(one ? "belongs" : "belong") to a monitor that is not connected.",
                     "\(count) \(one ? "gehört" : "gehören") zu einem Monitor, der nicht angeschlossen ist.")
        case .otherDesktop:
            return t("\(count) \(one ? "is" : "are") on another desktop.",
                     "\(count) \(one ? "liegt" : "liegen") auf einem anderen Schreibtisch.")
        case .fullScreen:
            return t("\(count) \(one ? "is" : "are") in full screen.",
                     "\(count) \(one ? "ist" : "sind") im Vollbildmodus.")
        case .appClosed:
            return t("\(count) \(one ? "belongs" : "belong") to an app that is closed.",
                     "\(count) \(one ? "gehört" : "gehören") zu einer beendeten App.")
        case .couldNotOpen:
            return t("\(count) \(one ? "belongs" : "belong") to an app that could not be opened.",
                     "\(count) \(one ? "gehört" : "gehören") zu einer App, die sich nicht öffnen ließ.")
        case .noWindow:
            return t("\(count) \(one ? "window was" : "windows were") not found.",
                     "\(count) Fenster \(one ? "wurde" : "wurden") nicht gefunden.")
        case .refused:
            return t("\(count) would not move.", "\(count) \(one ? "ließ" : "ließen") sich nicht bewegen.")
        }
    }

    /// The one short note after a restore; nil when everything went back.
    func note(_ outcomes: [LuskoDeskOutcome?]) -> String? {
        let placed = outcomes.filter { $0 == .placed }.count
        guard placed < outcomes.count else { return nil }
        let reasons = LuskoDeskMissReason.allCases.compactMap { reason -> String? in
            let count = outcomes.filter { $0 == .missed(reason) }.count
            return count > 0 ? self.reason(reason, count) : nil
        }
        let head = t("\(placed) of \(outcomes.count) windows placed.",
                     "\(placed) von \(outcomes.count) Fenstern platziert.")
        return ([head] + reasons).joined(separator: " ")
    }
}
