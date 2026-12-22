// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the descriptor and the persisted preferences. A menu bar clock for the cities you work with, a panel that
// shows them all at one moment, reads "3pm berlin", and finds a time everyone can meet.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): Foundation and Carbon key codes only. The live half (ticker, menu bar
// text, panel, shortcut) is in `Live/`, the views in `Surface/`, both app-only.
//
// Everything is computed on this Mac from macOS's own time zone data: no network, no account, no location. Ships
// UNINSTALLED like the other tools someone chooses; the first install gives it its own menu bar icon, once.

import Carbon.HIToolbox
import Foundation

enum LuskoTimeZonesFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "timeZones",
        group: .tools,
        symbolName: "clock",
        title: LuskoTimeZonesStrings.en.title,
        summary: LuskoTimeZonesStrings.en.summary,
        // Works on demand: installed means on. The shortcut's switch is not the tool's switch.
        enabledKeys: [],
        permissions: [],
        // The menu bar clock wakes once a minute, on the minute, and only while it shows a time.
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "timeZones",
        panelSectionID: "timeZones",
        isInstanced: false)
}

/// What the menu bar shows.
enum LuskoTimeZonesMenuBarStyle: String, CaseIterable {
    /// Just the icon.
    case icon
    /// The first pinned city.
    case one
    /// The first two, on two small lines.
    case two

    var cityCount: Int {
        switch self {
        case .icon: return 0
        case .one: return 1
        case .two: return 2
        }
    }
}

enum LuskoTimeZonesDefaults {
    /// The pinned cities in order, each "America/New_York|New York" (`LuskoCity.stored`).
    static let citiesKey = "mixer.timeZones.cities"
    static let menuBarKey = "mixer.timeZones.menuBar"
    /// Minutes after midnight.
    static let workStartKey = "mixer.timeZones.workStart"
    static let workEndKey = "mixer.timeZones.workEnd"
    static let awakeStartKey = "mixer.timeZones.awakeStart"
    static let awakeEndKey = "mixer.timeZones.awakeEnd"
    /// Minutes between meeting starts: 15 or 30.
    static let stepKey = "mixer.timeZones.step"
    static let hotkeyEnabledKey = "mixer.timeZones.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.timeZones.hotkey"
    /// Set once the Own icon has been placed on first install, so someone who later turns it off is not overridden.
    static let ownIconPlacedKey = "mixer.timeZones.ownIconPlaced"

    static let allKeys = [citiesKey, menuBarKey, workStartKey, workEndKey, awakeStartKey, awakeEndKey, stepKey,
                          hotkeyEnabledKey, hotkeyShortcutKey, ownIconPlacedKey]

    /// The name Lusko gives this shortcut when it names a conflict (`LuskoShortcutOwners`).
    static let shortcutOwnerTitle = "Time Zones"

    /// Control-Option-Shift-Command-T (without Shift it is Copy text from screen). Off until someone turns it on.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_T), modifiers: [.control, .option, .shift, .command])

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`). All plist primitives, so the
    /// settings backup carries the cities and hours to another Mac.
    static var registered: [String: Any] {
        let hours = LuskoClockHours.standard
        return [citiesKey: [String](), menuBarKey: LuskoTimeZonesMenuBarStyle.one.rawValue,
                workStartKey: hours.workStart, workEndKey: hours.workEnd,
                awakeStartKey: hours.awakeStart, awakeEndKey: hours.awakeEnd,
                stepKey: LuskoTimeZonesSettings.steps[0],
                hotkeyEnabledKey: false, hotkeyShortcutKey: defaultHotkey.storageValue, ownIconPlacedKey: false]
    }

    static func hotkeyEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: hotkeyEnabledKey)
    }

    static func hotkey(_ defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }
}

/// Everything the person chose, read and written as one value.
struct LuskoTimeZonesSettings: Equatable {
    static let maxCities = 12
    static let steps = [15, 30]

    var cities: [LuskoCity] = []
    var menuBar: LuskoTimeZonesMenuBarStyle = .one
    var hours: LuskoClockHours = .standard
    var step = 15

    /// Anything missing, damaged or out of range reads as its default, so a hand-edited or imported value can never
    /// give a working day that ends before it starts.
    static func read(_ defaults: UserDefaults = .standard) -> LuskoTimeZonesSettings {
        typealias Key = LuskoTimeZonesDefaults
        var settings = LuskoTimeZonesSettings()
        var seen: Set<LuskoCity> = []
        settings.cities = Array((defaults.stringArray(forKey: Key.citiesKey) ?? [])
            .compactMap(LuskoCity.init(stored:))
            .filter { seen.insert($0).inserted }
            .prefix(maxCities))
        settings.menuBar = defaults.string(forKey: Key.menuBarKey)
            .flatMap(LuskoTimeZonesMenuBarStyle.init(rawValue:)) ?? .one
        func pair(_ startKey: String, _ endKey: String, _ fallback: (Int, Int)) -> (Int, Int) {
            guard let start = defaults.object(forKey: startKey) as? Int,
                  let end = defaults.object(forKey: endKey) as? Int,
                  start >= 0, end <= 24 * 60, end - start >= 60 else { return fallback }
            return (start, end)
        }
        let standard = LuskoClockHours.standard
        (settings.hours.workStart, settings.hours.workEnd) =
            pair(Key.workStartKey, Key.workEndKey, (standard.workStart, standard.workEnd))
        (settings.hours.awakeStart, settings.hours.awakeEnd) =
            pair(Key.awakeStartKey, Key.awakeEndKey, (standard.awakeStart, standard.awakeEnd))
        let step = defaults.object(forKey: Key.stepKey) as? Int ?? steps[0]
        settings.step = steps.contains(step) ? step : steps[0]
        return settings
    }

    /// Writes what differs from what is stored, so an unchanged value does not wake every defaults observer.
    func write(to defaults: UserDefaults = .standard) {
        typealias Key = LuskoTimeZonesDefaults
        let stored = LuskoTimeZonesSettings.read(defaults)
        if stored.cities != cities { defaults.set(cities.map(\.stored), forKey: Key.citiesKey) }
        if stored.menuBar != menuBar { defaults.set(menuBar.rawValue, forKey: Key.menuBarKey) }
        if stored.hours.workStart != hours.workStart || stored.hours.workEnd != hours.workEnd {
            defaults.set(hours.workStart, forKey: Key.workStartKey)
            defaults.set(hours.workEnd, forKey: Key.workEndKey)
        }
        if stored.hours.awakeStart != hours.awakeStart || stored.hours.awakeEnd != hours.awakeEnd {
            defaults.set(hours.awakeStart, forKey: Key.awakeStartKey)
            defaults.set(hours.awakeEnd, forKey: Key.awakeEndKey)
        }
        if stored.step != step { defaults.set(step, forKey: Key.stepKey) }
    }
}

extension LuskoTimeZonesSettings {
    /// Whether the menu bar clock is ticking: the tool has its own icon, and the icon shows at least one city.
    static func showsClock(_ defaults: UserDefaults = .standard) -> Bool {
        let settings = read(defaults)
        return !settings.cities.prefix(settings.menuBar.cityCount).isEmpty
            && LuskoMenuPlacement.mode(for: LuskoTimeZonesFeature.id, in: defaults) == .ownIcon
    }

    /// The page header's sentence while the clock ticks, short enough for one line: the switch that ends it is on the
    /// same page and must not move under the pointer. Nil without the clock: the tool then works on demand, and the
    /// header says what it says for every such tool.
    static func runningSentence(language: AppLanguage, in defaults: UserDefaults = .standard) -> String? {
        showsClock(defaults) ? (language == .de ? LuskoTimeZonesStrings.de : .en).statusClock : nil
    }
}

/// Its own menu bar icon on first install, once (the same rule as One-time codes): the tool ships uninstalled, so
/// installing it from the list would otherwise leave it with no way in from the menu bar it exists for.
enum LuskoTimeZonesPlacement {
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoTimeZonesDefaults.ownIconPlacedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoTimeZonesDefaults.ownIconPlacedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoTimeZonesFeature.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.ownIcon, for: LuskoTimeZonesFeature.id, in: defaults,
                                      persistentDomain: persistentDomain)
    }
}

/// The menu bar text: a short code and the time for the first one or two cities.
struct LuskoTimeZonesMenuBarText: Equatable {
    struct Line: Equatable {
        let code: String
        let time: String
    }

    let lines: [Line]
    /// The widest a time can be in this style. The item keeps this width all day, so nothing beside it moves.
    let widestTimes: [String]
    /// For VoiceOver and the tooltip: "Tokyo, 3:45 PM".
    let spoken: String

    /// Nil shows the icon: that style was chosen, or no city is pinned yet.
    static func make(settings: LuskoTimeZonesSettings, now: Date, format: LuskoClockFormat) -> LuskoTimeZonesMenuBarText? {
        let cities = settings.cities.prefix(settings.menuBar.cityCount)
        guard !cities.isEmpty else { return nil }
        let times = cities.map { format.time(now, in: $0.timeZone) }
        // 10:00 in the morning and in the evening: two-digit hours, both halves of the day. The figures all have one
        // width in the menu bar's font, so these two are as wide as it gets.
        let samples = [36_000.0, 79_200.0].map { format.time(Date(timeIntervalSince1970: $0), in: .gmt) }
        return LuskoTimeZonesMenuBarText(
            lines: zip(cities, times).map { Line(code: $0.code, time: $1) },
            widestTimes: samples,
            spoken: zip(cities, times).map { "\($0.name), \($1)" }.joined(separator: "; "))
    }
}
