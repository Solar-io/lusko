// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The language switch LuskoStrings.swift promised: Lusko's own words in the
// language the app speaks, without an edit to any of upstream's 13
// localisation files.
//
// German covers the first run, the menu bar menu and the Settings chrome:
// the sidebar, the Lusko settings page, every item page's header, Additional
// applications and the search (Astra kzdss: choosing Deutsch left those in
// English between German screens). Every other language falls back to
// English, as it did before. The words of each tool's own page are still
// English in every language.
//
// Names are keyed by id and carry the English they translate, so
// `LuskoLocaleTests` fails when an English name changes and its German was
// not looked at. Descriptions are keyed by id, one for every Lusko feature.
// TEST-LINKED.

import Foundation

enum LuskoLocale {
    /// The language the app speaks now.
    static var language: AppLanguage { L10n.shared.language }

    /// The name of a sidebar item, or of a Lusko feature, in `language`.
    static func itemTitle(id: String, english: String, language: AppLanguage = language) -> String {
        // "Lusko noticed" is a phrase rather than a name, and the welcome screen shows it in every language.
        if id == LuskoNoticedFeature.descriptor.id, let title = LuskoWelcome.noticedTitles[language] { return title }
        guard language == .de, let entry = LuskoGerman.itemTitles[id] else { return english }
        return entry.de
    }

    /// The hub name of a Lusko feature: its sidebar name where it has one.
    static func featureTitle(_ descriptor: LuskoFeatureDescriptor, language: AppLanguage = language) -> String {
        itemTitle(id: descriptor.id, english: descriptor.title, language: language)
    }

    /// The one-line description of a Lusko feature.
    static func featureSummary(_ descriptor: LuskoFeatureDescriptor, language: AppLanguage = language) -> String {
        guard language == .de, let german = LuskoGerman.featureSummaries[descriptor.id] else { return descriptor.summary }
        return german
    }

    static func categoryTitle(_ category: LuskoNavCategory, language: AppLanguage = language) -> String {
        guard language == .de else { return category.englishTitle }
        return LuskoGerman.categoryTitles[category] ?? category.englishTitle
    }

    /// "A, B and C" in the language of the sentence around it (German, else English), not the Mac's.
    static func list(_ items: [String], language: AppLanguage = language) -> String {
        let formatter = ListFormatter()
        formatter.locale = Locale(identifier: language == .de ? "de" : "en-US")
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }

    static func disclaimerTitle(_ language: AppLanguage = language) -> String {
        language == .de ? LuskoGerman.disclaimerTitle : LuskoDisclaimer.title
    }

    /// The notice's paragraphs. docs/DISCLAIMER.md stays the English text.
    static func disclaimerBlocks(_ language: AppLanguage = language) -> [String] {
        language == .de ? LuskoGerman.disclaimerBlocks : LuskoDisclaimer.blocks
    }
}

// MARK: - German

enum LuskoGerman {
    /// Item id (the catalog's, or a Lusko feature's) to its English name and its German one.
    static let itemTitles: [String: (en: String, de: String)] = [
        "clipboardHistory": ("Clipboard History", "Zwischenablage-Verlauf"),
        "clipboardOrganizer": ("Clipboard Organizer", "Zwischenablage-Organizer"),
        "scratchpad": ("Scratchpad", "Notizblock"),
        "writer": ("Strike", "Strike"),
        "dictation": ("Dictation", "Diktat"),
        "askAI": ("Ask AI", "KI fragen"),
        "nowPlaying": ("Now Playing", "Jetzt läuft"),
        "textSnippets": ("Text snippets", "Textbausteine"),
        "pastePlain": ("Paste as plain text", "Als reinen Text einsetzen"),
        "urlCleaner": ("Clean URLs", "URLs bereinigen"),
        "folderRules": ("Filer", "Filer"),
        "flash": ("Flash", "Flash"),
        "renamer": ("Renamer", "Umbenennen"),
        "diskUsage": ("Disk Usage", "Speicherbelegung"),
        "cloudMount": ("Cloud Mount", "Cloud-Laufwerke"),
        "finderCutPaste": ("Cut and paste in Finder", "Ausschneiden und Einsetzen im Finder"),
        "finderRename": ("Rename in Finder", "Umbenennen im Finder"),
        "shelf": ("Shelf", "Ablage"),
        "diskImageInstaller": ("Disk image installer", "Disk-Image-Installer"),
        "downloader": ("Downloader", "Downloader"),
        "player": ("Player", "Player"),
        "webPortal": ("Web Portal", "Webportal"),
        "mediaTools": ("Media tools", "Medienwerkzeuge"),
        "capturePlus": ("Capture+", "Capture+"),
        "measure": ("Measure", "Messen"),
        "screenshot": ("Screenshot", "Bildschirmfoto"),
        "screenRecorder": ("Screen recorder", "Bildschirmaufnahme"),
        "screenOCR": ("Copy text from screen", "Text vom Bildschirm kopieren"),
        "colorPicker": ("Color picker", "Farbpipette"),
        "float": ("Float", "Float"),
        "switcher": ("Window switcher", "Fensterumschalter"),
        "windowLayout": ("Window layout", "Fensterlayout"),
        "dockPreview": ("Dock preview", "Dock-Vorschau"),
        "dockClick": ("Dock clicks", "Dock-Klicks"),
        "windowMaximizer": ("Maximize", "Maximieren"),
        "autoQuit": ("Auto quit", "Automatisch beenden"),
        "quitWindowProtection": ("Quit protection", "Schutz vor Beenden"),
        "spacesOrder": ("Spaces order", "Reihenfolge der Spaces"),
        "scrollInverter": ("Reverse scroll", "Scrollrichtung umkehren"),
        "scrollHorizontal": ("Horizontal scroll", "Horizontal scrollen"),
        "smoothScroll": ("Smooth scroll", "Sanftes Scrollen"),
        "linearScroll": ("Linear scroll", "Lineares Scrollen"),
        "mouseAcceleration": ("Mouse acceleration", "Mausbeschleunigung"),
        "focusFollowsMouse": ("Focus follows mouse", "Fokus folgt Maus"),
        "mouseNavigation": ("Side buttons", "Seitentasten"),
        "mouseButtonShortcuts": ("Mouse button shortcuts", "Kurzbefehle für Maustasten"),
        "middleClick": ("Middle click", "Mittelklick"),
        "mouseClickDebounce": ("Click debounce", "Klick-Entprellung"),
        "keyboardDebounce": ("Keyboard debounce", "Tastatur-Entprellung"),
        "superKey": ("Super key", "Super-Taste"),
        "jiggler": ("Jiggler", "Jiggler"),
        "deskSetups": ("Desk setups", "Schreibtisch-Setups"),
        "mixer": ("Volume mixer", "Lautstärkemixer"),
        "soundOutputSwitcher": ("Output switcher", "Ausgabeumschalter"),
        "audioPriority": ("Audio priority", "Audio-Priorität"),
        "micMute": ("Mic mute", "Mikrofon stumm"),
        "musicBlock": ("Music block", "Musik-App blockieren"),
        "cameraMic": ("Camera & Mic", "Kamera & Mikrofon"),
        "cameraPreview": ("Camera preview", "Kameravorschau"),
        "keepAwake": ("Keep awake", "Wachhalten"),
        "brightness": ("Brightness", "Helligkeit"),
        "extraBrightness": ("Extra brightness", "Extra Helligkeit"),
        "wallpaper": ("Wallpaper", "Hintergrundbild"),
        "bluetoothSleep": ("Bluetooth sleep", "Bluetooth im Ruhezustand"),
        "cleaningMode": ("Cleaning mode", "Reinigungsmodus"),
        "notch": ("Dynamic Island", "Dynamic Island"),
        "quickLauncher": ("Quick panel", "Schnellpanel"),
        "commandBar": ("Command bar", "Befehlsleiste"),
        "radialMenu": ("Radial menu", "Kreismenü"),
        "quickToggles": ("Quick toggles", "Schnellschalter"),
        "quitApps": ("Quit apps", "Apps beenden"),
        "systemMonitor": ("System Monitor", "Systemmonitor"),
        "appUpdates": ("App updates", "App-Updates"),
        "homebrew": ("Homebrew", "Homebrew"),
        "uninstaller": ("Uninstaller", "Deinstallation"),
        "cleaner": ("Cleaner", "Aufräumen"),
        "otp": ("One-time codes", "Einmalcodes"),
        "timeZones": ("Time Zones", "Zeitzonen"),
        "editFile": ("Edit File", "Datei bearbeiten"),
        "convert": ("Converter", "Konverter"),
        "shareFiles": ("Share Files", "Dateien teilen"),
        "meetingNotes": ("Meeting Notes", "Besprechungsnotizen"),
        "jotCalc": ("JotCalc", "JotCalc"),
        "shareShield": ("Share shield", "Freigabeschutz"),
        "noticed": ("Lusko noticed", "Lusko ist aufgefallen"),
        "mixerConfig": ("Lusko Config", "Lusko-Konfiguration"),
        // A Lusko feature that is a tab of System Monitor rather than an item.
        "processes": ("Processes", "Prozesse"),
    ]

    static let categoryTitles: [LuskoNavCategory: String] = [
        .clipboardText: "Zwischenablage & Text",
        .files: "Dateien",
        .webMedia: "Web & Medien",
        .capture: "Aufnahme",
        .windowsDock: "Fenster & Dock",
        .mouseKeyboard: "Maus & Tastatur",
        .soundCamera: "Ton & Kamera",
        .displayEnergy: "Display & Energie",
        .launchers: "Starter",
        .system: "System",
        .gear: "Lusko-Einstellungen",
    ]

    /// Lusko feature id to its German description. Every registry feature has one (`LuskoLocaleTests`).
    static let featureSummaries: [String: String] = [
        "mixerConfig": "Eine einzige Datei, in der Luskos eigene Funktionen eingestellt werden. Lesbar, vergleichbar "
                            + "und sicher von Hand oder per Skript zu bearbeiten, während die App läuft.",
        "webPortal": "Websites einen Klick entfernt in der Menüleiste, jede in ihrem eigenen Panel mit eigener Anmeldung.",
        "cameraMic": "Behält den Weißabgleich und andere Einstellungen deiner Webcam nach dem erneuten Anschließen "
                          + "oder Aufwachen bei, legt das Mikrofon für deine Anrufe fest und prüft, ob es für einen "
                          + "Anruf bereit ist.",
        "float": "Heftet ein beliebiges Fenster als kleine, immer oben liegende Ansicht an, die sich weiter "
                      + "aktualisiert, während du in etwas anderem arbeitest. Braucht Bildschirmaufnahme. Geschütztes "
                      + "Streaming-Video (Netflix, Disney+, Apple TV+) erscheint schwarz; ungeschütztes Video, auch "
                      + "lokale Dateien und YouTube, funktioniert.",
        "capturePlus": "Sendet ein Bildschirmfoto direkt in einen Ordner deiner Wahl oder an dein MEGA-Konto und "
                            + "blendet den eingebauten Cloud-Freigabelink aus. Nichts wird irgendwohin gesendet, bis "
                            + "du ein Ziel wählst.",
        "cloudMount": "Verbinde Cloud-Konten und binde sie als Ordner im Finder ein. Eingebundene Konten werden über "
                           + "das Netzwerk erreicht, und auch andere Apps auf diesem Mac können sie erreichen.",
        "flash": "Schreibt ein Disk-Image auf einen USB-Stick oder eine SD-Karte. Fragt jedes Mal nach deinem "
                      + "Administratorpasswort; danach läuft nichts weiter.",
        "renamer": "Benennt viele Dateien und Ordner auf einmal um: Suchen und Ersetzen, Text hinzufügen, "
                        + "Nummerierung, Groß- und Kleinschreibung und Datum, mit einer Vorschau, bevor sich etwas "
                        + "ändert, und Widerrufen für den letzten Durchgang.",
        "diskUsage": "Zeigt, wo der Platz auf einem Ordner oder Laufwerk geblieben ist: Scanne es und sieh dir dann "
                          + "die größten Ordner und Dateien als Ringdiagramm, Treemap oder Spalten an, zeige sie im "
                          + "Finder oder lege sie in den Papierkorb.",
        "downloader": "Lädt Videos und Audio von Webseiten in einen Ordner deiner Wahl. Mit yt-dlp und ffmpeg, die "
                           + "nur laufen, solange ein Download aktiv ist.",
        "measure": "Drücke einen Kurzbefehl und miss alles auf dem Bildschirm: Zeige auf etwas für Breite und Höhe "
                        + "des Raums unter dem Zeiger, oder ziehe einen Rahmen, der am Objekt darin einrastet.",
        "folderRules": "Sortiert die Dateien in Ordnern deiner Wahl und benennt sie um. Du schreibst die Regeln und "
                            + "eine allgemeine Anweisung; die KI liest jede Datei, auch ihren Inhalt, und schlägt vor, "
                            + "wohin sie gehört und wie sie heißt. Jeder Vorschlag ist eine Vorschau, die du "
                            + "bestätigst, außer du schaltest für diesen Ordner Auto ein. Jeder Durchlauf lässt sich "
                            + "widerrufen, und nichts wird je gelöscht: Weiter als bis in den Papierkorb geht es nie. "
                            + "Das ist Organizer, den Filer enthält; sein KI-Teil bleibt aus, bis du ihn einschaltest "
                            + "und einen Anbieter wählst.",
        "writer": "Korrigiert beim Tippen Satzenden und offensichtliche Rechtschreibfehler, in jeder App, auf diesem "
                       + "Mac. Das Sprachmodell läuft standardmäßig auf dem Gerät; ins Netzwerk geht nur ein "
                       + "Modell-Download, den du startest, oder ein Server, den du in KI-Modelle wählst und dem du zustimmst.",
        "player": "Spielt den Ton eines YouTube-Videos, einer Playlist oder eines Livestreams aus der Menüleiste ab. "
                       + "Nur Audio.",
        "clipboardOrganizer": "Behält viel mehr Zwischenablage-Verlauf als die eingebaute Liste, sortiert ihn nach "
                                   + "Art in Spalten und hebt Favoriten in festen Sammlungen auf. Alles bleibt auf "
                                   + "diesem Mac. Es liest nur, was der Zwischenablage-Verlauf schon erfasst hat; "
                                   + "ignorierte Apps, verborgene Kopien und der Filter für sensible Texte gelten "
                                   + "also wie dort.",
        "processes": "Zeigt, wie viel Speicher jede App wirklich nutzt, mit all ihren Hilfsprozessen zusammengerechnet, "
                          + "und von wo jeder Prozess startet.",
        "nowPlaying": "Sieh und steuere, was in Apple Music und Spotify läuft, in der Menüleiste oder in einem kleinen "
                          + "schwebenden Player.",
        "askAI": "Markiere Text in einer beliebigen App und übersetze, kürze oder erkläre ihn mit dem KI-Modell deiner Wahl. Ersetzt wird nichts, bevor du Ersetzen drückst.",
        "dictation": "Kurzbefehl halten, sprechen, loslassen: Was du gesagt hast, wird in die App getippt, in der du "
                          + "bist, kopiert oder beides. Die Wörter werden auf diesem Mac erkannt.",
        "jiggler": "Hält deinen Mac und deinen Chat-Status wach, indem er ab und zu den Zeiger anstupst oder eine "
                        + "harmlose Taste drückt. Maus und Tastatur haben jeweils einen eigenen Schalter und ein "
                        + "eigenes Intervall.",
        "deskSetups": "Merkt sich, welche Fenster wo auf deinen Monitoren liegen, und holt alles mit einem "
                           + "Kurzbefehl zurück.",
        "timeZones": LuskoTimeZonesStrings.de.summary,
        "editFile": LuskoEditFileStrings(language: .de).summary,
        "convert": LuskoConvertStrings(language: .de).summary,
        "shareFiles": LuskoShareStrings(language: .de).summary,
        "meetingNotes": LuskoMeetingStrings.de.summary,
        "jotCalc": LuskoJotCalcStrings(language: .de).summary,
        "shareShield": LuskoShareShieldStrings.de.summary,
        "noticed": LuskoNoticedStrings.de.summary,
        "otp": "Hält deine Codes für die Anmeldung in zwei Schritten in der Menüleiste bereit. Klicke auf einen Code, "
                    + "um ihn zu kopieren. Die Schlüssel bleiben in deinem Anmelde-Schlüsselbund, und Touch ID oder "
                    + "dein Passwort entsperrt sie.",
    ]

    static let disclaimerTitle = "Hinweise zur Nutzung von Lusko"

    /// The same paragraphs as `LuskoDisclaimer.blocks`, in the same order, bullets where it has bullets.
    static let disclaimerBlocks: [String] = [
        "**Lusko wird so bereitgestellt, wie es ist: kostenlos, ohne Gewährleistung und ohne Support.** Es ist ein persönliches Projekt, das geteilt wird, falls es dir nützt. Es gibt keine Garantie, dass es funktioniert, dass es weiter funktioniert oder dass es sich für einen bestimmten Zweck eignet.",
        "**Für deine Daten bist du selbst verantwortlich.**",
        "- Lusko speichert deine Daten auf deinem eigenen Mac.",
        "- Software kann versagen. Ein Update, ein Fehler oder ein Versehen kann deine Daten beschädigen oder löschen.",
        "- Mach deine eigenen Backups. Nutze den eingebauten Export und das automatische nächtliche Backup und kopiere sie an einen sicheren Ort.",
        "- Wir bewahren keine Backups deiner Daten auf und können sie nicht für dich wiederherstellen.",
        "**Deine Daten bleiben auf deinem Mac, solange du sie nicht sendest.** Problemberichte und die Kurzlinks von Share Files laufen über einen Lusko-Dienst; was du auf diesem Weg sendest, erreicht uns also. Andere Funktionen verbinden sich mit externen Diensten oder Servern, die du einrichtest. Wenn du die Notiz-Synchronisierung von Filer einschaltest, werden deine Notizen an den Server gesendet, den du einrichtest; nimm also einen, dem du vertraust. Sie ist anfangs aus.",
        "**Kein Support.** Ein Problem oder eine Idee kannst du gern über „Problem oder Idee melden“ in der App schicken. Meldungen werden gelesen, aber es gibt kein Versprechen auf eine Antwort, eine Korrektur oder einen Zeitplan.",
        "**Haftungsbeschränkung.** Soweit gesetzlich zulässig, haften die Autoren nicht für Verluste oder Schäden, einschließlich Datenverlust, die aus der Nutzung von Lusko oder daraus entstehen, dass Lusko nicht genutzt werden kann.",
        "Mit der Nutzung von Lusko akzeptierst du diese Bedingungen.",
    ]
}
