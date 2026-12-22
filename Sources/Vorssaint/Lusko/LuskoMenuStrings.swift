// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words of the Lusko menu under the menu bar icon: System Monitor's
// cards, what each row says it is doing, the editor and the menu's own rows.
// English and German (Astra kzdss); every other language gets the English.
// Same rules as `LuskoSettingsStrings`. TEST-LINKED.

import Foundation

struct LuskoMenuStrings {
    // System Monitor
    let systemMonitor: String
    let open: String
    let monitorLabelFormat: String
    let monitorHint: String
    let measuring: String
    let openTabFormat: String
    let opensTabFormat: String
    let tabCPU: String
    let tabMemory: String
    let tabDisk: String
    let tabNetwork: String
    let tabBattery: String
    let tabProcesses: String
    let tabGPU: String
    let tabFans: String
    let tabDevices: String
    let freeFormat: String
    let mainsValue: String
    let mainsUnit: String

    // The menu's own rows
    let openLuskoMenuItem: String
    let openLusko: String
    let editThisMenu: String
    let updating: String
    let checkForUpdates: String
    let quitLusko: String
    let back: String

    // The list
    let nothingElse: String
    let nothingAtAll: String
    let addItems: String
    let inThisMenu: String
    let sites: String
    let opensUnderMenuBar: String
    let hintOpensWindow: String
    let hintShowsHere: String
    let hintStarts: String
    let hintToggles: String
    let hintOpensPage: String

    // What a row is doing
    let off: String
    let on: String
    let onUntilFormat: String
    let recording: String
    let downloadingFormat: String
    let queuedFormat: String
    let mountedFormat: String
    let offline: String
    let uploadingOne: String
    let uploadingFormat: String
    let clipboardOne: String
    let clipboardFormat: String

    // Editing the menu
    let editMenu: String
    let done: String
    let addToThisMenu: String
    let nothingYet: String
    let ownIconNote: String
    let alwaysFirst: String
    let removeFromMenu: String
    let removeItemFromMenuFormat: String
    let addItemToMenuFormat: String
    let moveUp: String
    let moveDown: String

    static func `for`(_ language: AppLanguage) -> LuskoMenuStrings {
        language == .de ? .de : .en
    }

    static var current: LuskoMenuStrings { .for(LuskoLocale.language) }

    static let en = LuskoMenuStrings(
        systemMonitor: "System Monitor",
        open: "Open",
        monitorLabelFormat: "System Monitor, %d tabs",
        monitorHint: "Opens the monitor window",
        measuring: "Measuring",
        openTabFormat: "Open the %@ tab",
        opensTabFormat: "Opens the %@ tab",
        tabCPU: "CPU",
        tabMemory: "Memory",
        tabDisk: "Disk",
        tabNetwork: "Network",
        tabBattery: "Battery",
        tabProcesses: "Processes",
        tabGPU: "GPU",
        tabFans: "Fans",
        tabDevices: "Devices",
        freeFormat: "%@ free",
        mainsValue: "AC",
        mainsUnit: "power",
        openLuskoMenuItem: "Open Lusko…",
        openLusko: "Open Lusko",
        editThisMenu: "Edit this menu…",
        updating: "Updating",
        checkForUpdates: "Check for updates…",
        quitLusko: "Quit Lusko",
        back: "Back to the Lusko menu",
        nothingElse: "Nothing else is in this menu.",
        nothingAtAll: "Nothing is in this menu.",
        addItems: "Add items…",
        inThisMenu: "In this menu",
        sites: "Sites",
        opensUnderMenuBar: "Opens it under the menu bar",
        hintOpensWindow: "Opens its window",
        hintShowsHere: "Shows it in this menu",
        hintStarts: "Starts it and closes the menu",
        hintToggles: "Turns it on or off",
        hintOpensPage: "Opens its page in Lusko",
        off: "Off",
        on: "On",
        onUntilFormat: "On until %@",
        recording: "Recording. Click to stop",
        downloadingFormat: "%d downloading",
        queuedFormat: "%d queued",
        mountedFormat: "%d mounted",
        offline: "offline",
        uploadingOne: "uploading 1 file",
        uploadingFormat: "uploading %d files",
        clipboardOne: "1 item",
        clipboardFormat: "%@ items",
        editMenu: "Edit menu",
        done: "Done",
        addToThisMenu: "Add to this menu",
        nothingYet: "Nothing yet. Add something below.",
        ownIconNote: "Items with their own menu bar icon are set on their page in Lusko.",
        alwaysFirst: "Always first",
        removeFromMenu: "Remove from this menu",
        removeItemFromMenuFormat: "Remove %@ from this menu",
        addItemToMenuFormat: "Add %@ to this menu",
        moveUp: "Move up",
        moveDown: "Move down")

    static let de = LuskoMenuStrings(
        systemMonitor: "Systemmonitor",
        open: "Öffnen",
        monitorLabelFormat: "Systemmonitor, %d Tabs",
        monitorHint: "Öffnet das Monitorfenster",
        measuring: "Messung …",
        openTabFormat: "Tab „%@“ öffnen",
        opensTabFormat: "Öffnet den Tab „%@“",
        tabCPU: "CPU",
        tabMemory: "Speicher",
        tabDisk: "Festplatte",
        tabNetwork: "Netzwerk",
        tabBattery: "Batterie",
        tabProcesses: "Prozesse",
        tabGPU: "GPU",
        tabFans: "Lüfter",
        tabDevices: "Geräte",
        freeFormat: "%@ frei",
        mainsValue: "Netzteil",
        mainsUnit: "",
        openLuskoMenuItem: "Lusko öffnen …",
        openLusko: "Lusko öffnen",
        editThisMenu: "Dieses Menü bearbeiten …",
        updating: "Wird aktualisiert",
        checkForUpdates: "Nach Updates suchen …",
        quitLusko: "Lusko beenden",
        back: "Zurück zum Lusko-Menü",
        nothingElse: "Sonst ist nichts in diesem Menü.",
        nothingAtAll: "In diesem Menü ist nichts.",
        addItems: "Objekte hinzufügen …",
        inThisMenu: "In diesem Menü",
        sites: "Websites",
        opensUnderMenuBar: "Öffnet es unter der Menüleiste",
        hintOpensWindow: "Öffnet sein Fenster",
        hintShowsHere: "Zeigt es in diesem Menü",
        hintStarts: "Startet es und schließt das Menü",
        hintToggles: "Schaltet es ein oder aus",
        hintOpensPage: "Öffnet seine Seite in Lusko",
        off: "Aus",
        on: "Ein",
        onUntilFormat: "Ein bis %@",
        recording: "Nimmt auf. Zum Stoppen klicken",
        downloadingFormat: "%d werden geladen",
        queuedFormat: "%d warten",
        mountedFormat: "%d verbunden",
        offline: "offline",
        uploadingOne: "1 Datei wird hochgeladen",
        uploadingFormat: "%d Dateien werden hochgeladen",
        clipboardOne: "1 Eintrag",
        clipboardFormat: "%@ Einträge",
        editMenu: "Menü bearbeiten",
        done: "Fertig",
        addToThisMenu: "Zu diesem Menü hinzufügen",
        nothingYet: "Noch nichts. Füge unten etwas hinzu.",
        ownIconNote: "Objekte mit eigenem Menüleistensymbol stellst du auf ihrer Seite in Lusko ein.",
        alwaysFirst: "Immer zuerst",
        removeFromMenu: "Aus diesem Menü entfernen",
        removeItemFromMenuFormat: "%@ aus diesem Menü entfernen",
        addItemToMenuFormat: "%@ zu diesem Menü hinzufügen",
        moveUp: "Nach oben",
        moveDown: "Nach unten")

    func format(_ format: String, _ arguments: CVarArg...) -> String {
        String(format: format, arguments: arguments)
    }

    func title(of tab: LuskoMonitorTab) -> String {
        switch tab {
        case .cpu: return tabCPU
        case .memory: return tabMemory
        case .disk: return tabDisk
        case .network: return tabNetwork
        case .battery: return tabBattery
        case .processes: return tabProcesses
        case .gpu: return tabGPU
        case .fans: return tabFans
        case .devices: return tabDevices
        }
    }
}
