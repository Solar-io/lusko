// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield's visible words, in English and German. One field per string, so a language that misses one does not
// build. TEST-LINKED.

import Foundation

struct LuskoShareShieldStrings {
    let title: String
    let summary: String

    let turnOn: String
    let turnOff: String
    let isOn: String
    let isOff: String
    let statusTooltip: String
    let settings: String

    let desktopHeader: String
    let desktopToggle: String
    let desktopDetail: String

    let appsHeader: String
    let appsDetail: String
    let appsEmpty: String
    let addApp: String
    let notRunning: String

    let notificationsHeader: String
    let onShortcut: String
    let offShortcut: String
    let none: String
    let missingShortcut: String
    let howTo: String
    let openShortcuts: String
    let systemSetting: String
    let openNotifications: String

    let shortcutHeader: String
    let shortcutToggle: String
    let shortcutDetail: String
    let shortcutTaken: String
    let shortcutConflict: String
    let shortcutReset: String

    let notSaved: String
    let onShortcutFailed: String
    let offShortcutFailed: String

    func text(for problem: LuskoShareShieldEngine.Problem) -> String {
        switch problem {
        case .notSaved: return notSaved
        case .onShortcutFailed: return onShortcutFailed
        case .offShortcutFailed: return offShortcutFailed
        }
    }

    static let en = LuskoShareShieldStrings(
        title: "Share shield",
        summary: "Start a screen share with a clean desk: one key covers the desktop icons, hides the apps you picked and can turn on a Focus. Everything comes back afterwards.",
        turnOn: "Turn shield on",
        turnOff: "Turn shield off",
        isOn: "Shield on",
        isOff: "Shield off",
        statusTooltip: "Share shield is on. Click to turn it off.",
        settings: "Share shield settings",
        desktopHeader: "Desktop",
        desktopToggle: "Cover desktop icons",
        desktopDetail: "Lays each display's wallpaper over its desktop. No file is moved and no setting is changed.",
        appsHeader: "Apps to hide",
        appsDetail: "Those that are running are hidden. Turning the shield off brings back only the ones it hid.",
        appsEmpty: "No apps are running that could be hidden.",
        addApp: "Add an app…",
        notRunning: "Not running",
        notificationsHeader: "Notifications",
        onShortcut: "Shortcut to run when the shield goes on",
        offShortcut: "Shortcut to run when it goes off",
        none: "None",
        missingShortcut: "A shortcut that is not in the list",
        howTo: "macOS does not let apps switch Focus, so use two shortcuts. In Shortcuts, make one with the Set Focus action turned On for Do Not Disturb, and a second one turned Off. Then pick them here.",
        openShortcuts: "Open Shortcuts",
        systemSetting: "macOS can also silence notifications by itself while your screen is shared or mirrored: in System Settings, Notifications, turn off notifications when mirroring or sharing the display.",
        openNotifications: "Open Notification settings",
        shortcutHeader: "Keyboard shortcut",
        shortcutToggle: "Turn the shield on and off with a shortcut",
        shortcutDetail: "Works from any app.",
        shortcutTaken: "Another app has this shortcut. Record a different one.",
        shortcutConflict: "That shortcut is already used in Lusko.",
        shortcutReset: "Reset",
        notSaved: "The shield stayed off: Lusko could not save what it would have to put back.",
        onShortcutFailed: "The shortcut for turning on did not finish. Check it in Shortcuts.",
        offShortcutFailed: "The shortcut for turning off did not finish. Check your Focus in Control Center.")

    static let de = LuskoShareShieldStrings(
        title: "Freigabeschutz",
        summary: "Starte eine Bildschirmfreigabe mit aufgeräumtem Schreibtisch: Eine Taste verdeckt die Schreibtischsymbole, blendet die gewählten Apps aus und kann einen Fokus einschalten. Danach kommt alles zurück.",
        turnOn: "Schutz einschalten",
        turnOff: "Schutz ausschalten",
        isOn: "Schutz ein",
        isOff: "Schutz aus",
        statusTooltip: "Der Freigabeschutz ist ein. Zum Ausschalten klicken.",
        settings: "Einstellungen für den Freigabeschutz",
        desktopHeader: "Schreibtisch",
        desktopToggle: "Schreibtischsymbole verdecken",
        desktopDetail: "Legt das Hintergrundbild jedes Displays über seinen Schreibtisch. Keine Datei wird bewegt und keine Einstellung geändert.",
        appsHeader: "Auszublendende Apps",
        appsDetail: "Die laufenden werden ausgeblendet. Beim Ausschalten kommen nur die zurück, die der Schutz ausgeblendet hat.",
        appsEmpty: "Es laufen keine Apps, die ausgeblendet werden könnten.",
        addApp: "App hinzufügen…",
        notRunning: "Läuft nicht",
        notificationsHeader: "Mitteilungen",
        onShortcut: "Kurzbefehl beim Einschalten",
        offShortcut: "Kurzbefehl beim Ausschalten",
        none: "Keiner",
        missingShortcut: "Ein Kurzbefehl, der nicht in der Liste ist",
        howTo: "macOS lässt Apps den Fokus nicht umschalten, deshalb braucht es zwei Kurzbefehle. Erstelle in Kurzbefehle einen mit der Aktion „Fokus konfigurieren“, der Nicht stören einschaltet, und einen zweiten, der es ausschaltet. Wähle sie dann hier aus.",
        openShortcuts: "Kurzbefehle öffnen",
        systemSetting: "macOS kann Mitteilungen auch selbst stummschalten, während dein Bildschirm geteilt oder gespiegelt wird: Schalte in den Systemeinstellungen unter Mitteilungen die Mitteilungen beim Spiegeln oder Teilen des Displays aus.",
        openNotifications: "Mitteilungseinstellungen öffnen",
        shortcutHeader: "Tastaturkurzbefehl",
        shortcutToggle: "Schutz per Kurzbefehl ein- und ausschalten",
        shortcutDetail: "Funktioniert aus jeder App.",
        shortcutTaken: "Eine andere App verwendet diesen Kurzbefehl. Nimm einen anderen auf.",
        shortcutConflict: "Dieser Kurzbefehl wird in Lusko schon verwendet.",
        shortcutReset: "Zurücksetzen",
        notSaved: "Der Schutz blieb aus: Lusko konnte nicht speichern, was zurückzusetzen wäre.",
        onShortcutFailed: "Der Kurzbefehl zum Einschalten wurde nicht beendet. Prüfe ihn in Kurzbefehle.",
        offShortcutFailed: "Der Kurzbefehl zum Ausschalten wurde nicht beendet. Prüfe den Fokus im Kontrollzentrum.")

    static var current: LuskoShareShieldStrings { LuskoLocale.language == .de ? .de : .en }
}
