// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// JotCalc's words in Lusko, in English and German. JotCalc's own screens are its own (English). TEST-LINKED.

import Foundation

struct LuskoJotCalcStrings: Equatable, Sendable {
    let language: AppLanguage

    static let english = LuskoJotCalcStrings(language: .enUS)
    static var current: LuskoJotCalcStrings { LuskoJotCalcStrings(language: LuskoLocale.language) }

    private func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { "JotCalc" }
    var summary: String {
        t("A calculator notepad: write sums in plain lines, with units and currencies, and keep your sheets.",
          "Ein Rechen-Notizblock: in einfachen Zeilen rechnen, mit Einheiten und Währungen, und die Blätter behalten.")
    }

    // MARK: Settings

    var ratesSection: String { t("Exchange rates", "Wechselkurse") }
    var liveRates: String { t("Fetch live exchange rates", "Aktuelle Wechselkurse abrufen") }
    var ratesOn: String {
        t("When its window opens, and about hourly while it is open, JotCalc asks api.frankfurter.dev (European Central Bank rates) and api.coingecko.com (crypto prices). Your sheets are never sent.",
          "Beim Öffnen des Fensters und etwa stündlich, solange es offen ist, fragt JotCalc api.frankfurter.dev (Kurse der Europäischen Zentralbank) und api.coingecko.com (Kryptokurse) ab. Deine Blätter werden nie gesendet.")
    }
    var ratesOff: String {
        t("JotCalc connects to nothing. Currency conversions use the rates it last fetched or the ones it came with.",
          "JotCalc verbindet sich mit nichts. Währungen werden mit den zuletzt abgerufenen oder den mitgelieferten Kursen umgerechnet.")
    }
    var ecbCredit: String {
        t("Currency rates: European Central Bank, via Frankfurter", "Währungskurse: Europäische Zentralbank, über Frankfurter")
    }
    var coinGeckoCredit: String { "Powered by CoinGecko" }
    var sheetsSection: String { t("Your sheets", "Deine Blätter") }
    var sheetsKept: String {
        t("Sheets stay on this Mac. Lusko's settings backup includes them.",
          "Die Blätter bleiben auf diesem Mac. Die Einstellungssicherung von Lusko enthält sie.")
    }
    var aboutSection: String { t("About JotCalc", "Über JotCalc") }
    func licence(version: String) -> String {
        t("JotCalc \(version) is free software under the GNU Affero General Public License 3.0. Lusko includes a slightly changed version. The source link below has the changes.",
          "JotCalc \(version) ist freie Software unter der GNU Affero General Public License 3.0. Lusko enthält eine leicht geänderte Version. Der Quellcode-Link unten zeigt die Änderungen.")
    }
    var sourceCode: String { t("Source code", "Quellcode") }
    var licenceText: String { t("License", "Lizenz") }
    var credits: String { t("Credits", "Mitwirkende und Bibliotheken") }

    // MARK: The window

    var ok: String { "OK" }
    var cancel: String { t("Cancel", "Abbrechen") }
    var save: String { t("Save", "Sichern") }
    var choose: String { t("Open", "Öffnen") }
    var cannotOpen: String { t("JotCalc could not be opened.", "JotCalc konnte nicht geöffnet werden.") }
    var saveFailed: String { t("The file could not be saved.", "Die Datei konnte nicht gesichert werden.") }
}
