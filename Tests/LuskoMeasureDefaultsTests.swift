// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: Measure's preferences and their path into SettingsBackup
// (docs/lusko/MEASURE.md §6, §4.6). Hand-worked values; see `LuskoMeasureTests`.

import Foundation

enum LuskoMeasureDefaultsTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureDefaultsTests.testRegisteredDefaultsAndGarbageFallback") { testRegisteredAndGarbage(suite) }
        suite.run("MeasureDefaultsTests.testPreferencesAreInTheBackup") { testBackup(suite) }
        suite.run("MeasureDefaultsTests.testHotkeyDefaultAndSaved") { testHotkey(suite) }
    }

    private static func testRegisteredAndGarbage(_ suite: TestSuite) {
        let name = "MeasureDefaultsTests.testRegisteredDefaultsAndGarbageFallback"
        let registered = LuskoMeasureDefaults.registered
        suite.expect(registered.count == 12, "\(name): twelve registered keys: \(registered.keys.sorted())")
        suite.expect(registered["mixer.measure.hotkeyEnabled"] as? Bool == true,
                     "\(name): the hotkey switch is a Bool, on")
        suite.expect(registered["mixer.measure.hotkey"] as? String == "control+option+shift+command:46",
                     "\(name): the hotkey is a String")
        suite.expect(registered["mixer.measure.units"] as? String == "logical",
                     "\(name): units are the String logical")
        suite.expect(registered["mixer.measure.sensitivity"] as? Int == 12,
                     "\(name): sensitivity is the Int 12")
        suite.expect(registered["mixer.measure.lineColor"] as? String == "#FF375F"
                        && registered["mixer.measure.labelColor"] as? String == "#1C1C1E"
                        && registered["mixer.measure.showUnits"] as? Bool == true,
                     "\(name): the two colours are hex Strings and show-units is a Bool, on")

        let (d, domain) = LuskoMeasureFixtures.scratchDefaults()
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoMeasureDefaults.units(defaults: d) == .logical && LuskoMeasureDefaults.sensitivity(defaults: d) == 12,
                     "\(name): nothing saved gives logical and 12")
        LuskoMeasureDefaults.save(units: .physical, sensitivity: 60, defaults: d)
        suite.expect(LuskoMeasureDefaults.units(defaults: d) == .physical && LuskoMeasureDefaults.sensitivity(defaults: d) == 60,
                     "\(name): saved values come back")
        d.set("banana", forKey: "mixer.measure.units")
        d.set(900, forKey: "mixer.measure.sensitivity")
        suite.expect(LuskoMeasureDefaults.units(defaults: d) == .logical && LuskoMeasureDefaults.sensitivity(defaults: d) == 100,
                     "\(name): unknown units fall back to logical, 900 clamps to 100")
        d.set(-7, forKey: "mixer.measure.sensitivity")
        suite.expect(LuskoMeasureDefaults.sensitivity(defaults: d) == 0, "\(name): -7 clamps to 0")
        d.set("loud", forKey: "mixer.measure.sensitivity")
        suite.expect(LuskoMeasureDefaults.sensitivity(defaults: d) == 12, "\(name): a non-number falls back to 12")
        // M4: live mode, padding and 1x.
        suite.expect(registered["mixer.measure.freeze"] as? Bool == true
                        && registered["mixer.measure.savePadding"] as? Int == 40
                        && registered["mixer.measure.saveOneX"] as? Bool == false,
                     "\(name): frozen, 40 pt of padding and no 1x downscale by default")
        // M5: background mode is on, restoring the last session is off, both Bools.
        suite.expect(registered["mixer.measure.background"] as? Bool == true
                        && registered["mixer.measure.restoreSession"] as? Bool == false,
                     "\(name): background mode on, restore the last session off, both Bools")
        suite.expect(LuskoMeasureDefaults.freeze(defaults: d) && LuskoMeasureDefaults.savePadding(defaults: d) == 40
                        && !LuskoMeasureDefaults.saveOneX(defaults: d), "\(name): nothing saved gives those")
        d.set(false, forKey: "mixer.measure.freeze")
        d.set(true, forKey: "mixer.measure.saveOneX")
        d.set(12, forKey: "mixer.measure.savePadding")
        suite.expect(!LuskoMeasureDefaults.freeze(defaults: d) && LuskoMeasureDefaults.saveOneX(defaults: d)
                        && LuskoMeasureDefaults.savePadding(defaults: d) == 12, "\(name): saved values come back")
        d.set(900, forKey: "mixer.measure.savePadding")
        suite.expect(LuskoMeasureDefaults.savePadding(defaults: d) == 200, "\(name): 900 pt of padding clamps to 200")
        d.set(-3, forKey: "mixer.measure.savePadding")
        suite.expect(LuskoMeasureDefaults.savePadding(defaults: d) == 0, "\(name): negative padding clamps to 0")
        d.set("wide", forKey: "mixer.measure.savePadding")
        d.set("maybe", forKey: "mixer.measure.freeze")
        d.set("yes", forKey: "mixer.measure.saveOneX")
        suite.expect(LuskoMeasureDefaults.savePadding(defaults: d) == 40 && LuskoMeasureDefaults.freeze(defaults: d)
                        && !LuskoMeasureDefaults.saveOneX(defaults: d), "\(name): garbage falls back to the defaults")
        LuskoMeasureDefaults.save(units: .logical, sensitivity: 5000, defaults: d)
        suite.expect(d.integer(forKey: "mixer.measure.sensitivity") == 100,
                     "\(name): saving clamps too, so the stored value is always in range")
    }

    private static func testBackup(_ suite: TestSuite) {
        let name = "MeasureDefaultsTests.testPreferencesAreInTheBackup"
        let exported = SettingsBackupSupport.exportKeys()
        for key in ["mixer.measure.hotkeyEnabled", "mixer.measure.hotkey",
                    "mixer.measure.units", "mixer.measure.sensitivity",
                    "mixer.measure.lineColor", "mixer.measure.labelColor", "mixer.measure.showUnits",
                    "mixer.measure.freeze", "mixer.measure.savePadding", "mixer.measure.saveOneX",
                    "mixer.measure.background", "mixer.measure.restoreSession"] {
            suite.expect(exported.contains(key), "\(name): the backup carries \(key)")
        }
        suite.expect(exported.contains("mixer.float.hotkeysEnabled") && exported.contains("mixer.float.defaultUnpinMinutes"),
                     "\(name): and still carries Float's keys")
        let registeredByUpstream = Defaults.registeredDefaults
        suite.expect(registeredByUpstream["mixer.measure.sensitivity"] as? Int == 12
                        && registeredByUpstream["mixer.measure.units"] as? String == "logical",
                     "\(name): Defaults.register() registers them with their types, not just the keys")
    }

    private static func testHotkey(_ suite: TestSuite) {
        let name = "MeasureDefaultsTests.testHotkeyDefaultAndSaved"
        let (d, domain) = LuskoMeasureFixtures.scratchDefaults()
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoMeasureDefaults.hotkeyEnabled(defaults: d), "\(name): the hotkey is on unless turned off")
        suite.expect(LuskoMeasureDefaults.hotkey(defaults: d) == LuskoMeasureDefaults.defaultHotkey,
                     "\(name): nothing saved gives the default")
        suite.expect(LuskoMeasureDefaults.defaultHotkey.storageValue == "control+option+shift+command:46",
                     "\(name): the default is control-option-shift-command-M (key code 46): "
                        + LuskoMeasureDefaults.defaultHotkey.storageValue)
        d.set("control+command:15", forKey: "mixer.measure.hotkey")
        d.set(false, forKey: "mixer.measure.hotkeyEnabled")
        let saved = LuskoMeasureDefaults.hotkey(defaults: d)
        suite.expect(saved.keyCode == 15 && saved.modifiers == [.control, .command]
                        && !LuskoMeasureDefaults.hotkeyEnabled(defaults: d),
                     "\(name): a saved shortcut and switch are read back: \(saved.storageValue)")
        d.set("not a shortcut", forKey: "mixer.measure.hotkey")
        suite.expect(LuskoMeasureDefaults.hotkey(defaults: d) == LuskoMeasureDefaults.defaultHotkey,
                     "\(name): an unparseable value falls back to the default")
    }
}
