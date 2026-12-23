// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// JotCalc: a calculator notepad in its own window. The descriptor and the persisted preferences. TEST-LINKED
// (build.sh's `Features/*/*.swift`); the running side is `Live/`, the settings page `Surface/`.
//
// The app itself is JotCalc (AGPL-3.0-only), built from a pinned commit (Vendor/jotcalc/PIN), bundled as files in
// Contents/Resources/JotCalc and shown in a web view. Sheets stay in that web view's own storage on this Mac, with a
// copy in Lusko's folder so Lusko's backup carries them (LuskoJotCalcBackup).
//
// Ships UNINSTALLED, like the other tools someone chooses.

import Foundation

enum LuskoJotCalcFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "jotCalc",
        group: .tools,
        symbolName: "function",
        title: LuskoJotCalcStrings.english.title,
        summary: LuskoJotCalcStrings.english.summary,
        // Works on demand: installed means on. Nothing runs while its window is closed.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "jotCalc",
        panelSectionID: nil,
        isInstanced: false)
}

enum LuskoJotCalcDefaults {
    /// Whether JotCalc may ask for exchange rates while its window is open.
    static let liveRatesKey = "mixer.jotCalc.liveRates"
    /// True once the tool has been given its row in the Lusko menu (`LuskoJotCalcPlacement`).
    static let placedKey = "mixer.jotCalc.menuPlaced"

    static let allKeys = [liveRatesKey, placedKey]

    static var registered: [String: Any] { [liveRatesKey: true, placedKey: false] }

    /// On unless someone turned it off.
    static func liveRates(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: liveRatesKey) as? Bool ?? true
    }
}

/// A row in the Lusko menu on first install, once (the same rule as Edit File).
enum LuskoJotCalcPlacement {
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoJotCalcDefaults.placedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoJotCalcDefaults.placedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoJotCalcFeature.descriptor.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.inMenu, for: LuskoJotCalcFeature.descriptor.id, in: defaults,
                                      persistentDomain: persistentDomain)
    }
}
