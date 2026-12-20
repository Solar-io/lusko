// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Jiggler module: the descriptor and the persisted preferences.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary links. The `sync()` witness
// lives in `Live/LuskoJigglerService.swift`, the surfaces in `Surface/`, both app-only.
//
// Two independent jigglers: a mouse nudge and a key tap. Each has its own switch and interval; "only while
// idle" is shared. Both post synthetic events, which macOS only delivers to a process with Accessibility.
// Ships UNINSTALLED so the Accessibility ask is made by someone who chose the module.

import Foundation

enum LuskoJigglerFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "jiggler",
        group: .mouseKeyboard,
        symbolName: "cursorarrow.motionlines",
        title: LuskoJigglerStrings.title,
        summary: LuskoJigglerStrings.summary,
        // Either switch means the module is "on" (hub row, menu row, Accessibility use).
        enabledKeys: [LuskoJigglerDefaults.mouseEnabledKey, LuskoJigglerDefaults.keyEnabledKey],
        permissions: [.accessibility],
        energy: .periodic,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "jiggler",
        panelSectionID: "jiggler",
        isInstanced: false)
}

/// What the user chose. Every read goes through `read`, so a hand-edited value cannot make the ticker spin.
struct LuskoJigglerSettings: Equatable {
    var mouseEnabled: Bool
    var mouseInterval: Int
    var keyEnabled: Bool
    var keyInterval: Int
    var key: LuskoJigglerKey
    var onlyWhileIdle: Bool

    var anyEnabled: Bool { mouseEnabled || keyEnabled }

    static func read(_ defaults: UserDefaults = .standard) -> LuskoJigglerSettings {
        LuskoJigglerSettings(
            mouseEnabled: (defaults.object(forKey: LuskoJigglerDefaults.mouseEnabledKey) as? Bool) ?? false,
            mouseInterval: LuskoJigglerDefaults.interval(defaults.object(forKey: LuskoJigglerDefaults.mouseIntervalKey)),
            keyEnabled: (defaults.object(forKey: LuskoJigglerDefaults.keyEnabledKey) as? Bool) ?? false,
            keyInterval: LuskoJigglerDefaults.interval(defaults.object(forKey: LuskoJigglerDefaults.keyIntervalKey)),
            key: LuskoJigglerKey.resolve(defaults.object(forKey: LuskoJigglerDefaults.keyCodeKey)),
            onlyWhileIdle: (defaults.object(forKey: LuskoJigglerDefaults.onlyWhileIdleKey) as? Bool) ?? false)
    }
}

enum LuskoJigglerDefaults {
    static let mouseEnabledKey = "mixer.jiggler.mouse.enabled"
    static let mouseIntervalKey = "mixer.jiggler.mouse.intervalSeconds"
    static let keyEnabledKey = "mixer.jiggler.key.enabled"
    static let keyIntervalKey = "mixer.jiggler.key.intervalSeconds"
    static let keyCodeKey = "mixer.jiggler.key.code"
    static let onlyWhileIdleKey = "mixer.jiggler.onlyWhileIdle"

    static let allKeys = [mouseEnabledKey, mouseIntervalKey, keyEnabledKey, keyIntervalKey, keyCodeKey, onlyWhileIdleKey]

    /// Seconds. Every Keep Awake choice (1, 2, 5, 10, 15 minutes) is in here, so the migration loses nothing.
    static let intervalChoices = [15, 30, 60, 120, 300, 600, 900]
    /// Two minutes: inside the five-minute away timers of chat apps, with room to spare.
    static let defaultInterval = 120

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`), so every key enters the
    /// settings backup. All plist primitives.
    static var registered: [String: Any] {
        [mouseEnabledKey: false, mouseIntervalKey: defaultInterval,
         keyEnabledKey: false, keyIntervalKey: defaultInterval,
         keyCodeKey: LuskoJigglerKey.default.code, onlyWhileIdleKey: false]
    }

    /// Anything that is not one of the choices reads as the default.
    static func interval(_ stored: Any?) -> Int {
        guard let seconds = stored as? Int, intervalChoices.contains(seconds) else { return defaultInterval }
        return seconds
    }
}
