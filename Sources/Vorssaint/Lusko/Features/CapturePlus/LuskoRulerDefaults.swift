// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. The ruler's persisted settings and the readout lines under
// its size (docs/lusko/WPG-SHOTTR.md §4.8). TEST-LINKED: Foundation and Carbon
// key codes only.
//
// The settings live in UserDefaults under keys of our own, not in `config.json`:
// they are display preferences the inspector changes with a slider while it is
// open, and `--config-validate` has nothing to say about them. Garbage in any
// of them falls back to the default instead of failing.

import Carbon.HIToolbox
import Foundation

enum LuskoRulerDefaults {
    static let sensitivityKey = "mixer.capturePlus.rulerSensitivity"
    static let unitsKey = "mixer.capturePlus.rulerUnits"
    static let hotkeyEnabledKey = "mixer.capturePlus.rulerHotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.capturePlus.rulerHotkey"

    /// Control-Option-Shift-Command-R. All four modifiers, on a key no role
    /// uses with them (checked against `GlobalShortcutRole.conflict` when
    /// recorded, and the hotkey ships OFF).
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_R),
                                              modifiers: [.control, .option, .shift, .command])

    /// The saved sensitivity and units on top of `scale`. Ruler starts off.
    static func state(scale: Double, defaults: UserDefaults = .standard) -> LuskoRulerState {
        let sensitivity = (defaults.object(forKey: sensitivityKey) as? Int) ?? LuskoRulerSensitivity.default
        let units = defaults.string(forKey: unitsKey).flatMap(LuskoRulerUnits.init(rawValue:)) ?? .logical
        return LuskoRulerState(scale: scale, units: units, sensitivity: sensitivity)
    }

    static func save(_ ruler: LuskoRulerState, defaults: UserDefaults = .standard) {
        defaults.set(ruler.sensitivity, forKey: sensitivityKey)
        defaults.set(ruler.units.rawValue, forKey: unitsKey)
    }

    static func hotkeyEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: hotkeyEnabledKey)
    }

    /// The recorded shortcut, or the default when none is saved or it will not parse.
    static func hotkey(defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }
}

enum LuskoRulerReadout {
    /// The lines under the headline size: each direction's distance from the
    /// pointer pixel to the edge (the pixels between them), marked when the
    /// scan ran into the image border; or the top-left pixel of a region or
    /// area.
    static func lines(for measure: LuskoMeasure, scale: Double, units: LuskoRulerUnits) -> [String] {
        func distance(_ label: String, _ ray: LuskoRulerRay) -> String {
            label + " " + LuskoRulerUnitMath.text(pixels: ray.steps, scale: scale, units: units)
                + (ray.hitImageEdge ? " (image edge)" : "")
        }
        switch measure {
        case .axes(let m):
            return [distance("Left", m.left), distance("Right", m.right),
                    distance("Up", m.up), distance("Down", m.down)]
        case .region(let r):
            return ["Top-left \(r.bounds.x), \(r.bounds.y) px", "\(r.pixelCount) px in the region"]
        case .area(let r):
            return ["Top-left \(r.x), \(r.y) px"]
        }
    }
}
