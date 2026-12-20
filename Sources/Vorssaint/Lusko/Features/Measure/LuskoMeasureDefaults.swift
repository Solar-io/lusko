// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: Measure's persisted preferences (docs/lusko/MEASURE.md §6).
// TEST-LINKED: Foundation and Carbon key codes only.
//
// Every key is REGISTERED (see `registered`), so it enters SettingsBackup through
// `SettingsBackupSupport.exportKeys()`, which starts from
// `Defaults.registeredDefaults`. The values are plist primitives so the import
// type-check accepts them. Garbage in any of them falls back to the default
// instead of failing.

import Carbon.HIToolbox
import Foundation

enum LuskoMeasureDefaults {
    static let hotkeyEnabledKey = "mixer.measure.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.measure.hotkey"
    static let unitsKey = "mixer.measure.units"
    static let sensitivityKey = "mixer.measure.sensitivity"
    static let lineColorKey = "mixer.measure.lineColor"
    static let labelColorKey = "mixer.measure.labelColor"
    static let showUnitsKey = "mixer.measure.showUnits"
    /// M4: true (default) photographs the screen once and measures the still; false is live mode.
    static let freezeKey = "mixer.measure.freeze"
    /// M4: points of margin around the marks in a saved image.
    static let savePaddingKey = "mixer.measure.savePadding"
    /// M4: downscale a saved image on a 2x display to 1 pixel per point.
    static let saveOneXKey = "mixer.measure.saveOneX"
    /// M5: true (default) lets B keep the held marks on screen in the background.
    static let backgroundKey = "mixer.measure.background"
    /// M5: reopen the previous session's held marks (doc section 6: default off).
    static let restoreSessionKey = "mixer.measure.restoreSession"

    /// Every `mixer.measure.*` key this slice owns.
    static let allKeys = [hotkeyEnabledKey, hotkeyShortcutKey, unitsKey, sensitivityKey,
                          lineColorKey, labelColorKey, showUnitsKey,
                          freezeKey, savePaddingKey, saveOneXKey,
                          backgroundKey, restoreSessionKey]

    /// Control-Option-Shift-Command-M. All four modifiers, the same shape as the
    /// Capture+ ruler's Control-Option-Shift-Command-R.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_M),
                                              modifiers: [.control, .option, .shift, .command])

    /// What `Defaults.register()` registers for Measure (through
    /// `LuskoRegistry.preferenceDefaults`).
    static var registered: [String: Any] {
        [hotkeyEnabledKey: true,
         hotkeyShortcutKey: defaultHotkey.storageValue,
         unitsKey: LuskoRulerUnits.logical.rawValue,
         sensitivityKey: LuskoRulerSensitivity.default,
         lineColorKey: LuskoMeasureAppearance.defaultLineHex,
         labelColorKey: LuskoMeasureAppearance.defaultLabelHex,
         showUnitsKey: true,
         freezeKey: true,
         savePaddingKey: LuskoMeasureSave.defaultPadding,
         saveOneXKey: false,
         backgroundKey: true,
         restoreSessionKey: false]
    }

    /// The hotkey IS the feature, and the feature ships uninstalled, so it is on
    /// unless the user turned it off.
    static func hotkeyEnabled(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: hotkeyEnabledKey) as? Bool) ?? true
    }

    /// The recorded shortcut, or the default when none is saved or it will not parse.
    static func hotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }

    static func units(defaults: UserDefaults = .standard) -> LuskoRulerUnits {
        defaults.string(forKey: unitsKey).flatMap(LuskoRulerUnits.init(rawValue:)) ?? .logical
    }

    static func sensitivity(defaults: UserDefaults = .standard) -> Int {
        LuskoRulerSensitivity.clamped((defaults.object(forKey: sensitivityKey) as? Int) ?? LuskoRulerSensitivity.default)
    }

    /// Colours and the show-units switch, each falling back to its default on garbage.
    static func appearance(defaults: UserDefaults = .standard) -> LuskoMeasureAppearance {
        LuskoMeasureAppearance(
            line: LuskoMeasureAppearance.color(hex: defaults.string(forKey: lineColorKey),
                                               fallback: LuskoMeasureAppearance.defaultLineHex),
            label: LuskoMeasureAppearance.color(hex: defaults.string(forKey: labelColorKey),
                                                fallback: LuskoMeasureAppearance.defaultLabelHex),
            showUnits: (defaults.object(forKey: showUnitsKey) as? Bool) ?? true)
    }

    /// True unless the user turned live mode on.
    static func freeze(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: freezeKey) as? Bool) ?? true
    }

    static func savePadding(defaults: UserDefaults = .standard) -> Int {
        LuskoMeasureSave.clampedPadding((defaults.object(forKey: savePaddingKey) as? Int) ?? LuskoMeasureSave.defaultPadding)
    }

    static func saveOneX(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: saveOneXKey) as? Bool) ?? false
    }

    /// True unless the user turned background mode off.
    static func background(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: backgroundKey) as? Bool) ?? true
    }

    /// False unless the user turned restoring the last session on.
    static func restoreSession(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: restoreSessionKey) as? Bool) ?? false
    }

    /// Written when U or the sensitivity keys change them in the overlay.
    static func save(units: LuskoRulerUnits, sensitivity: Int, defaults: UserDefaults = .standard) {
        defaults.set(units.rawValue, forKey: unitsKey)
        defaults.set(LuskoRulerSensitivity.clamped(sensitivity), forKey: sensitivityKey)
    }
}
