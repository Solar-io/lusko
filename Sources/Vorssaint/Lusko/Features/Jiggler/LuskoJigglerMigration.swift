// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Keep Awake used to carry a mouse jiggle (a switch and an interval in minutes) that ran only during a Keep Awake
// session. It lives in the Jiggler module now. This carries an existing user's choice over once, then removes the
// old keys so nothing reads them again. Idempotent: with the old keys gone a second run changes nothing.
//
// What changes for a migrated user: the new jiggle no longer waits for a Keep Awake session, so it is not switched on
// for them. The module is installed and the interval kept; they turn the mouse jiggle on themselves.

import Foundation

enum LuskoJigglerMigration {
    static let oldEnabledKey = "keepAwakeMouseJiggleEnabled"
    static let oldIntervalKey = "keepAwakeMouseJiggleIntervalMinutes"

    /// True when anything was migrated.
    @discardableResult
    static func run(defaults: UserDefaults = .standard) -> Bool {
        let oldEnabled = defaults.object(forKey: oldEnabledKey) as? Bool
        let oldMinutes = defaults.object(forKey: oldIntervalKey) as? Int
        guard oldEnabled != nil || oldMinutes != nil else { return false }

        // A value the user already chose in the new module wins over the old one.
        if let minutes = oldMinutes,
           defaults.object(forKey: LuskoJigglerDefaults.mouseIntervalKey) == nil,
           LuskoJigglerDefaults.intervalChoices.contains(minutes * 60) {
            defaults.set(minutes * 60, forKey: LuskoJigglerDefaults.mouseIntervalKey)
        }
        // The old jiggle ran only inside a Keep Awake session; the new one runs whenever its switch is on. That is a
        // wider scope, so the switch is NOT turned on for the user: the module is installed (so they find it) with the
        // interval carried over, and they turn it on themselves.
        if oldEnabled == true {
            defaults.set(true, forKey: DefaultsKey.featureAvailable(LuskoJigglerFeature.descriptor.id))
        }
        defaults.removeObject(forKey: oldEnabledKey)
        defaults.removeObject(forKey: oldIntervalKey)
        return true
    }
}
