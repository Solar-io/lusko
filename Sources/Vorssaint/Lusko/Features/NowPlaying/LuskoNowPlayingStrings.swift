// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing's words, in English and German. TEST-LINKED.

import Foundation

struct LuskoNowPlayingStrings: Equatable, Sendable {
    let language: AppLanguage

    static let english = LuskoNowPlayingStrings(language: .enUS)
    static var current: LuskoNowPlayingStrings { LuskoNowPlayingStrings(language: LuskoLocale.language) }

    private func t(_ english: String, _ german: String) -> String { language == .de ? german : english }

    var title: String { t("Now Playing", "Jetzt läuft") }
    var summary: String {
        t("See and control what is playing in Apple Music and Spotify, from the menu bar or a small floating player.",
          "Sieh und steuere, was in Apple Music und Spotify läuft, in der Menüleiste oder in einem kleinen schwebenden Player.")
    }

    // MARK: Styles

    func name(_ style: LuskoNowPlayingStyle) -> String {
        switch style {
        case .card: return t("Card", "Karte")
        case .text: return t("Text", "Text")
        case .art: return t("Album cover", "Albumcover")
        case .buttons: return t("Buttons", "Tasten")
        }
    }

    func note(_ style: LuskoNowPlayingStyle) -> String {
        switch style {
        case .card: return t("One small icon. Click it for the card.", "Ein kleines Symbol. Ein Klick öffnet die Karte.")
        case .text: return t("The artist and song, written out.", "Künstler und Titel, ausgeschrieben.")
        case .art: return t("The cover of the song that is on.", "Das Cover des laufenden Titels.")
        case .buttons: return t("Previous, play and next, one click each.", "Zurück, Start und Weiter mit einem Klick.")
        }
    }

    var miniPlayer: String { t("Floating mini player", "Schwebender Mini-Player") }
    var miniNote: String {
        t("The cover with its buttons, above your other windows. Drag it anywhere; it remembers its place.",
          "Das Cover mit Tasten, über allen Fenstern. Du kannst es überallhin ziehen; es merkt sich seinen Platz.")
    }
    var miniSize: String { t("Size", "Größe") }
    func name(_ size: LuskoNowPlayingMiniSize) -> String {
        switch size {
        case .small: return t("Small", "Klein")
        case .medium: return t("Medium", "Mittel")
        case .large: return t("Large", "Groß")
        }
    }

    // MARK: Settings

    var menuBarSection: String { t("In the menu bar", "In der Menüleiste") }
    var desktopSection: String { t("On the desktop", "Auf dem Schreibtisch") }
    var playersSection: String { t("Players", "Player") }
    var showInMenuBar: String { t("Show in the menu bar", "In der Menüleiste anzeigen") }
    var everyStyleOpensTheCard: String {
        t("A click opens the card. With Buttons, that is the small arrow.",
          "Ein Klick öffnet die Karte. Bei „Tasten“ ist es der kleine Pfeil.")
    }
    var nothingShown: String {
        t("The menu bar item and the mini player are both off, so nothing is shown.",
          "Menüleiste und Mini-Player sind aus, daher ist nichts zu sehen.")
    }
    var textFields: String { t("Write", "Anzeigen") }
    func name(_ fields: LuskoNowPlayingTextFields) -> String {
        switch fields {
        case .artistTitle: return t("Artist and title", "Künstler und Titel")
        case .title: return t("Title only", "Nur Titel")
        case .artistTitleAlbum: return t("Artist, title and album", "Künstler, Titel und Album")
        }
    }
    var textLength: String { t("Longest text", "Längster Text") }
    func name(_ length: LuskoNowPlayingTextLength) -> String {
        switch length {
        case .short: return t("Short", "Kurz")
        case .medium: return t("Medium", "Mittel")
        case .long: return t("Long", "Lang")
        }
    }
    var buttonsTitle: String { t("Show the title beside the buttons", "Titel neben den Tasten anzeigen") }
    var whenBothPlay: String { t("When both are playing", "Wenn beide laufen") }
    func name(_ preference: LuskoNowPlayingPreference) -> String {
        guard let app = preference.app else { return t("Show the one that started last", "Den zuletzt gestarteten zeigen") }
        return t("Show \(app.name)", "\(app.name) zeigen")
    }
    var covers: String { t("Show album covers", "Albumcover anzeigen") }
    var coversNote: String {
        t("Spotify's covers are downloaded from Spotify. Nothing else is sent or fetched.",
          "Spotify-Cover werden von Spotify geladen. Sonst wird nichts gesendet oder geladen.")
    }

    // MARK: Permission

    var allow: String { t("Allow", "Erlauben") }
    var allowed: String { t("Allowed", "Erlaubt") }
    var notOpen: String { t("Not open", "Nicht geöffnet") }
    var notInstalled: String { t("Not installed", "Nicht installiert") }
    var needsYourOK: String { t("Needs your OK", "Braucht dein OK") }
    var blocked: String { t("Blocked", "Blockiert") }
    var openSystemSettings: String { t("Open System Settings", "Systemeinstellungen öffnen") }

    // MARK: States

    var barAllow: String { t("Allow access", "Zugriff erlauben") }
    var askTitle: String { t("One question from macOS", "Eine Frage von macOS") }
    func askBody(_ app: LuskoNowPlayingApp) -> String {
        t("macOS asks once whether Lusko may control \(app.name).",
          "macOS fragt einmal, ob Lusko \(app.name) steuern darf.")
    }
    var waiting: String { t("Waiting for your answer…", "Warte auf deine Antwort …") }
    func blockedTitle(_ app: LuskoNowPlayingApp) -> String {
        t("macOS is blocking \(app.name)", "macOS blockiert \(app.name)")
    }
    func blockedBody(_ app: LuskoNowPlayingApp) -> String {
        t("In Privacy & Security, open Automation and turn on \(app.bundleName) under Lusko.",
          "Öffne in „Datenschutz & Sicherheit“ den Punkt „Automation“ und schalte unter Lusko \(app.bundleName) ein.")
    }
    var idleTitle: String { t("Nothing is playing", "Es läuft nichts") }
    func idleBody(_ app: LuskoNowPlayingApp) -> String {
        t("\(app.name) is open. Press play, or pick a song there.",
          "\(app.name) ist geöffnet. Drücke Start oder wähle dort einen Titel.")
    }
    func closedTitle(_ apps: [LuskoNowPlayingApp]) -> String {
        guard !apps.isEmpty else { return t("No music app found", "Keine Musik-App gefunden") }
        guard apps.count == 1 else { return t("No music app is open", "Keine Musik-App ist geöffnet") }
        return t("\(apps[0].name) is not open", "\(apps[0].name) ist nicht geöffnet")
    }
    func closedBody(_ apps: [LuskoNowPlayingApp]) -> String {
        switch apps.count {
        case 0: return t("Install Spotify, or turn on Apple Music in the settings.",
                         "Installiere Spotify oder schalte Apple Music in den Einstellungen ein.")
        case 1: return t("Open it, and what you play shows up here.", "Öffne \(apps[0].name), dann erscheint hier, was läuft.")
        default: return t("Open one, and what you play shows up here.", "Öffne eine davon, dann erscheint hier, was läuft.")
        }
    }
    var noPlayersTitle: String { t("Both players are off", "Beide Player sind aus") }
    var noPlayersBody: String { t("Turn on Apple Music or Spotify in the settings.",
                                  "Schalte in den Einstellungen Apple Music oder Spotify ein.") }

    // MARK: Controls

    func open(_ app: LuskoNowPlayingApp) -> String { t("Open \(app.name)", "\(app.name) öffnen") }
    func show(_ app: LuskoNowPlayingApp) -> String { t("Show \(app.name)", "\(app.name) anzeigen") }
    var play: String { t("Play", "Start") }
    var pause: String { t("Pause", "Pause") }
    var next: String { t("Next song", "Nächster Titel") }
    var previous: String { t("Previous song", "Vorheriger Titel") }
    func shuffle(_ on: Bool) -> String {
        on ? t("Shuffle is on", "Zufall ist an") : t("Shuffle is off", "Zufall ist aus")
    }
    func repeats(_ mode: LuskoNowPlayingRepeat) -> String {
        switch mode {
        case .off: return t("Repeat is off", "Wiederholen ist aus")
        case .all: return t("Repeat is on", "Wiederholen ist an")
        case .one: return t("Repeats this song", "Wiederholt diesen Titel")
        }
    }
    var position: String { t("Position in the song", "Position im Titel") }
    var noCover: String { t("No cover", "Kein Cover") }
    var player: String { t("Player to show", "Angezeigter Player") }
    var settings: String { t("Now Playing settings", "Einstellungen für „Jetzt läuft“") }
    var settingsMenu: String { t("Settings…", "Einstellungen …") }
    var menuBarStyle: String { t("Menu bar style", "Stil in der Menüleiste") }
    var openCard: String { t("Open the card", "Karte öffnen") }
    var showMini: String { t("Show the mini player", "Mini-Player anzeigen") }
    var hideMini: String { t("Hide the mini player", "Mini-Player ausblenden") }

    /// The menu bar item for someone who cannot see it, and its tooltip.
    func described(_ state: LuskoNowPlayingState) -> String {
        guard let reading = state.reading, let track = reading.track else {
            switch state {
            case .ask(let app): return "\(title): \(app.name), \(needsYourOK)"
            case .blocked(let app): return "\(title): \(blockedTitle(app))"
            case .idle: return "\(title): \(idleTitle)"
            case .closed(let apps): return "\(title): \(closedTitle(apps))"
            case .noPlayers, .track: return title
            }
        }
        let song = [track.title, track.artist].compactMap { $0 }.joined(separator: ", ")
        return reading.isPlaying ? "\(title): \(song)" : "\(title): \(song) (\(t("paused", "angehalten")))"
    }
}

extension LuskoNowPlayingApp {
    /// The name in Privacy & Security, which is the app's file name.
    var bundleName: String { self == .music ? "Music" : "Spotify" }
}
