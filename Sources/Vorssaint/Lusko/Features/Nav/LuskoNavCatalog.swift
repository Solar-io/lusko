// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The navigation catalog: every thing a person can install, favourite, open or
// put in the menu bar, as DATA. Foundation-only so the test binary drives the
// shipped table.
//
// An ITEM is a nav entry, not an `AppFeature`. Most items are one feature.
// System Monitor groups the monitor features plus processes, killProcess and
// portManager; Dynamic Island groups `notch` and its 12 extensions. An item's
// id is its primary feature's raw value, except `systemMonitor`. No new
// `AppFeature` cases exist for this.
//
// Sorted from docs/design/ia/build.py (APPS / MONITOR / UTILS) and the maintainer's
// answers: Strike, Measure, Capture+ and Media tools are APPS; Processes is only
// a tab of System Monitor. Where the mockup nav and build.py disagree, build.py
// wins. Placing the four software items (App updates, Homebrew, Uninstaller,
// Cleaner) under System is this table's own call: build.py sorts them as apps
// but gives them no category.
//
// A new upstream `AppFeature` case belongs to no item and fails
// `LuskoNavTests` loudly, the way `LuskoRegistryIntegrity` does.

import Foundation

enum LuskoNavKind: String, Equatable {
    case app, utility, monitor
}

/// The ten sidebar categories, in display order, plus the gear page.
enum LuskoNavCategory: String, CaseIterable, Equatable {
    case clipboardText, files, webMedia, capture, windowsDock, mouseKeyboard,
         soundCamera, displayEnergy, launchers, system
    /// Lusko Config: lives under the Lusko settings gear, never in the list.
    case gear

    /// The name in the language the app speaks (`LuskoLocale`).
    var title: String { LuskoLocale.categoryTitle(self) }

    var englishTitle: String {
        switch self {
        case .clipboardText: return "Clipboard & Text"
        case .files: return "Files"
        case .webMedia: return "Web & Media"
        case .capture: return "Capture"
        case .windowsDock: return "Windows & Dock"
        case .mouseKeyboard: return "Mouse & Keyboard"
        case .soundCamera: return "Sound & Camera"
        case .displayEnergy: return "Display & Energy"
        case .launchers: return "Launchers"
        case .system: return "System"
        case .gear: return "Lusko settings"
        }
    }

    /// The ten categories the sidebar lists.
    static var navigable: [LuskoNavCategory] { allCases.filter { $0 != .gear } }
}

/// How an item shows in the menu bar. The two lists in `LuskoMenuPlacement`
/// are the storage; this is only the answer.
enum LuskoMenuPlacementMode: String, CaseIterable, Equatable {
    case ownIcon, inMenu, off
}

struct LuskoNavItem: Equatable, Identifiable {
    let id: String
    /// The name as the catalog writes it; `title` is the one to show.
    let englishTitle: String
    let symbolName: String
    let kind: LuskoNavKind
    let category: LuskoNavCategory
    /// Every `AppFeature` raw value this item stands for. Contains `primary`.
    let members: [String]
    /// The feature install and the on/off switch act on.
    let primary: String
    /// Where a fresh install puts it. `.inMenu` is the curated Lusko-menu set.
    let defaultPlacement: LuskoMenuPlacementMode
    /// The modes the 3-way picker offers. Empty: no picker at all.
    let supportedPlacements: [LuskoMenuPlacementMode]

    var isApp: Bool { kind == .app }

    /// The name in the language the app speaks (`LuskoLocale`).
    var title: String { LuskoLocale.itemTitle(id: id, english: englishTitle) }

    init(id: String, title: String, symbolName: String, kind: LuskoNavKind, category: LuskoNavCategory,
         members: [String], primary: String, defaultPlacement: LuskoMenuPlacementMode,
         supportedPlacements: [LuskoMenuPlacementMode]) {
        self.id = id
        self.englishTitle = title
        self.symbolName = symbolName
        self.kind = kind
        self.category = category
        self.members = members
        self.primary = primary
        self.defaultPlacement = defaultPlacement
        self.supportedPlacements = supportedPlacements
    }
}

enum LuskoNavCatalog {
    private static let everywhere: [LuskoMenuPlacementMode] = [.ownIcon, .inMenu, .off]

    private static func item(_ id: String, _ title: String, _ symbol: String, _ kind: LuskoNavKind,
                             _ category: LuskoNavCategory, members: [String]? = nil, primary: String? = nil,
                             placement: LuskoMenuPlacementMode = .off,
                             supports: [LuskoMenuPlacementMode]? = nil) -> LuskoNavItem {
        let main = primary ?? id
        return LuskoNavItem(id: id, title: title, symbolName: symbol, kind: kind, category: category,
                            members: members ?? [main], primary: main, defaultPlacement: placement,
                            supportedPlacements: supports ?? everywhere)
    }

    private static let notchMembers = ["notch", "notchCalendar", "notchNotifications", "notchGestures", "notchTimer",
                                       "notchAccessories", "notchLyrics", "notchQueue", "notchLiveEqualizer",
                                       "notchDownloads", "notchAgents", "notchWatch", "notchMascot"]

    private static let monitorMembers = ["monitorCPU", "monitorGPU", "monitorMemory", "monitorNetwork", "monitorDisk",
                                         "monitorPower", "connectedDevices", "fanControl", "processes",
                                         "killProcess", "portManager"]

    /// Display order inside a category is this order.
    static let all: [LuskoNavItem] = [
        // Clipboard & Text
        item("clipboardHistory", "Clipboard History", "doc.on.clipboard", .app, .clipboardText, placement: .inMenu),
        item("clipboardOrganizer", "Clipboard Organizer", "rectangle.stack", .app, .clipboardText),
        item("scratchpad", "Scratchpad", "note.text", .app, .clipboardText, placement: .inMenu),
        item("writer", "Strike", "text.cursor", .app, .clipboardText),
        item("dictation", "Dictation", "mic.fill", .app, .clipboardText),
        item("askAI", "Ask AI", "text.bubble", .app, .clipboardText),
        item("textSnippets", "Text snippets", "text.badge.plus", .utility, .clipboardText),
        item("noticed", "Lusko noticed", "sparkles", .utility, .clipboardText),
        item("pastePlain", "Paste as plain text", "doc.plaintext", .utility, .clipboardText),
        item("urlCleaner", "Clean URLs", "link", .utility, .clipboardText),
        // Files
        item("folderRules", "Filer", "folder.badge.gearshape", .app, .files),
        item("flash", "Flash", "externaldrive.badge.plus", .app, .files),
        item("renamer", "Renamer", "pencil.line", .app, .files),
        item("diskUsage", "Disk Usage", "chart.pie", .app, .files),
        item("cloudMount", "Cloud Mount", "icloud", .utility, .files, placement: .inMenu),
        item("shareFiles", "Share Files", "arrow.up.doc", .utility, .files, placement: .ownIcon, supports: [.ownIcon, .off]),
        item("finderCutPaste", "Cut and paste in Finder", "scissors", .utility, .files),
        item("finderRename", "Rename in Finder", "pencil", .utility, .files),
        item("shelf", "Shelf", "tray", .utility, .files),
        item("diskImageInstaller", "Disk image installer", "opticaldiscdrive", .utility, .files),
        // Web & Media
        item("downloader", "Downloader", "arrow.down.circle", .app, .webMedia, placement: .inMenu),
        item("player", "Player", "play.circle", .app, .webMedia, placement: .ownIcon),
        // Its own page picks how it looks in the menu bar, so no placement here.
        item("nowPlaying", "Now Playing", "music.quarternote.3", .utility, .webMedia, supports: []),
        // Web Portal has no icon and no menu row of its own: each site is its own icon or row (WEB-PORTAL-REDESIGN §0).
        item("webPortal", "Web Portal", "globe", .utility, .webMedia, supports: []),
        item("editFile", "Edit File", "crop.rotate", .app, .webMedia, placement: .inMenu),
        item("convert", "Converter", "arrow.triangle.2.circlepath", .app, .webMedia, placement: .inMenu),
        item("mediaTools", "Media tools", "wand.and.stars", .app, .webMedia),
        // Capture
        item("capturePlus", "Capture+", "camera.viewfinder", .app, .capture),
        item("measure", "Measure", "ruler", .app, .capture),
        item("meetingNotes", "Meeting Notes", "person.2.wave.2", .app, .capture, placement: .inMenu),
        item("screenshot", "Screenshot", "camera", .utility, .capture),
        item("screenRecorder", "Screen recorder", "record.circle", .utility, .capture),
        item("screenOCR", "Copy text from screen", "text.viewfinder", .utility, .capture),
        item("colorPicker", "Color picker", "eyedropper", .utility, .capture),
        // Windows & Dock
        item("float", "Float", "pip", .app, .windowsDock),
        item("switcher", "Window switcher", "rectangle.on.rectangle", .utility, .windowsDock),
        item("windowLayout", "Window layout", "square.grid.2x2", .utility, .windowsDock),
        item("dockPreview", "Dock preview", "dock.rectangle", .utility, .windowsDock),
        item("dockClick", "Dock clicks", "cursorarrow.click", .utility, .windowsDock),
        item("windowMaximizer", "Maximize", "arrow.up.left.and.arrow.down.right", .utility, .windowsDock),
        item("deskSetups", "Desk setups", "macwindow.on.rectangle", .utility, .windowsDock),
        item("autoQuit", "Auto quit", "power", .utility, .windowsDock),
        item("quitWindowProtection", "Quit protection", "shield", .utility, .windowsDock),
        item("spacesOrder", "Spaces order", "rectangle.3.group", .utility, .windowsDock),
        // Mouse & Keyboard
        item("scrollInverter", "Reverse scroll", "arrow.up.arrow.down", .utility, .mouseKeyboard),
        item("scrollHorizontal", "Horizontal scroll", "arrow.left.arrow.right", .utility, .mouseKeyboard),
        item("smoothScroll", "Smooth scroll", "scroll", .utility, .mouseKeyboard),
        item("linearScroll", "Linear scroll", "line.diagonal", .utility, .mouseKeyboard),
        item("mouseAcceleration", "Mouse acceleration", "computermouse", .utility, .mouseKeyboard),
        item("focusFollowsMouse", "Focus follows mouse", "cursorarrow.motionlines", .utility, .mouseKeyboard),
        item("mouseNavigation", "Side buttons", "computermouse", .utility, .mouseKeyboard),
        item("mouseButtonShortcuts", "Mouse button shortcuts", "computermouse.fill", .utility, .mouseKeyboard),
        item("middleClick", "Middle click", "cursorarrow.click.2", .utility, .mouseKeyboard),
        item("mouseClickDebounce", "Click debounce", "timer", .utility, .mouseKeyboard),
        item("keyboardDebounce", "Keyboard debounce", "keyboard", .utility, .mouseKeyboard),
        item("superKey", "Super key", "command", .utility, .mouseKeyboard),
        item("jiggler", "Jiggler", "cursorarrow.motionlines", .utility, .mouseKeyboard),
        // Sound & Camera
        item("mixer", "Volume mixer", "speaker.wave.2", .utility, .soundCamera, placement: .inMenu),
        item("soundOutputSwitcher", "Output switcher", "hifispeaker", .utility, .soundCamera),
        item("audioPriority", "Audio priority", "slider.horizontal.3", .utility, .soundCamera),
        item("micMute", "Mic mute", "mic.slash", .utility, .soundCamera),
        item("musicBlock", "Music block", "music.note", .utility, .soundCamera),
        item("cameraMic", "Camera & Mic", "web.camera", .utility, .soundCamera, placement: .inMenu),
        item("cameraPreview", "Camera preview", "video", .utility, .soundCamera),
        // Display & Energy
        item("keepAwake", "Keep awake", "moon.zzz", .utility, .displayEnergy, placement: .inMenu),
        item("brightness", "Brightness", "sun.max", .utility, .displayEnergy, placement: .inMenu),
        item("extraBrightness", "Extra brightness", "sun.max.fill", .utility, .displayEnergy),
        item("wallpaper", "Wallpaper", "photo.on.rectangle", .utility, .displayEnergy),
        item("bluetoothSleep", "Bluetooth sleep", "wave.3.right", .utility, .displayEnergy),
        item("cleaningMode", "Cleaning mode", "sparkles", .utility, .displayEnergy),
        item("notch", "Dynamic Island", "rectangle.topthird.inset.filled", .utility, .displayEnergy,
             members: notchMembers),
        item("shareShield", "Share shield", "shield.lefthalf.filled", .utility, .displayEnergy),
        // Launchers
        item("quickLauncher", "Quick panel", "square.grid.3x3", .utility, .launchers),
        item("commandBar", "Command bar", "command.square", .utility, .launchers),
        item("radialMenu", "Radial menu", "circle.grid.cross", .utility, .launchers),
        item("quickToggles", "Quick toggles", "switch.2", .utility, .launchers),
        item("quitApps", "Quit apps", "xmark.app", .utility, .launchers),
        // System
        item("systemMonitor", "System Monitor", "chart.xyaxis.line", .monitor, .system,
             members: monitorMembers, primary: "monitorCPU", placement: .inMenu, supports: [.inMenu, .off]),
        item("appUpdates", "App updates", "arrow.triangle.2.circlepath", .app, .system),
        item("homebrew", "Homebrew", "shippingbox", .app, .system),
        item("uninstaller", "Uninstaller", "trash", .app, .system),
        item("cleaner", "Cleaner", "wand.and.rays", .app, .system),
        item("jotCalc", "JotCalc", "function", .app, .system, placement: .inMenu),
        item("otp", "One-time codes", "lock.rotation", .utility, .system, placement: .ownIcon, supports: [.ownIcon, .off]),
        item("timeZones", "Time Zones", "clock", .utility, .system, placement: .ownIcon, supports: [.ownIcon, .off]),
        // Under the Lusko settings gear
        item("mixerConfig", "Lusko Config", "gearshape", .utility, .gear, supports: []),
    ]

    private static let byID: [String: LuskoNavItem] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static let byFeature: [String: LuskoNavItem] = {
        var map: [String: LuskoNavItem] = [:]
        for entry in all { for member in entry.members { map[member] = entry } }
        return map
    }()

    /// What is wrong with the table, empty when it is sound: every feature
    /// belongs to exactly one item, no item names a feature that does not
    /// exist, ids are unique and each primary is one of its members. The
    /// arguments exist so a test can prove the check discriminates.
    static func integrityProblems(features: [String] = AppFeature.allCases.map(\.rawValue),
                                  items: [LuskoNavItem] = all) -> [String] {
        var problems: [String] = []
        var owner: [String: String] = [:]
        var ids = Set<String>()
        for entry in items {
            if !ids.insert(entry.id).inserted { problems.append("duplicate item id \(entry.id)") }
            if !entry.members.contains(entry.primary) { problems.append("\(entry.id): primary \(entry.primary) is not a member") }
            for member in entry.members {
                if let first = owner[member] {
                    problems.append("feature \(member) is in both \(first) and \(entry.id)")
                } else {
                    owner[member] = entry.id
                }
                if !features.contains(member) { problems.append("\(entry.id): \(member) is not an AppFeature") }
            }
        }
        for feature in features where owner[feature] == nil { problems.append("feature \(feature) belongs to no item") }
        return problems
    }

    static func item(forID id: String) -> LuskoNavItem? { byID[id] }

    /// The item an `AppFeature` raw value belongs to.
    static func item(forFeature feature: String) -> LuskoNavItem? { byFeature[feature] }

    static func items(in category: LuskoNavCategory) -> [LuskoNavItem] {
        all.filter { $0.category == category }
    }

    /// A menu-bar entry can name an item by its id or, for entries an older
    /// build wrote, by the panel section id of its feature (`tool:config`).
    static func item(forLegacyToolID id: String) -> LuskoNavItem? {
        if let found = byID[id] { return found }
        guard let section = LuskoPanelSections.all.first(where: { $0.panelSectionID == id }) else { return nil }
        return byFeature[section.featureID]
    }

    /// The id an older build used for this item's own menu bar icon: the panel
    /// section id of its feature when it has one, the item id otherwise.
    static func legacyToolID(for entry: LuskoNavItem) -> String {
        if let section = LuskoPanelSections.all.first(where: { entry.members.contains($0.featureID) }) {
            return section.panelSectionID
        }
        return entry.id
    }
}
