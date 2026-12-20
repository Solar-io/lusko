// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: its own menu bar icon on first install (WPO-OTP §8.3). The nav item's `defaultPlacement` only
// shapes a fresh profile, and the module ships uninstalled, so installing it later from the hub would leave it Off
// and the module unreachable from the menu bar it exists for. The first time it is installed and has never been
// placed, it gets its Own icon, once: the stamp means a person who later sets it to Off is not overridden.
//
// TEST-LINKED (Foundation only). Called from `LuskoOTPFeature.sync()`, which the hub runs whenever availability
// flips and at launch for installed features.

import Foundation

enum LuskoOTPPlacement {
    static let itemID = "otp"

    /// Gives the module its Own icon the first time it is installed. Returns true when it placed the icon.
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoOTPDefaults.ownIconPlacedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoOTPDefaults.ownIconPlacedKey) }
        // Already placed somewhere (a fresh profile's default, or by hand): leave it where it is.
        guard LuskoMenuPlacement.mode(for: itemID, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.ownIcon, for: itemID, in: defaults, persistentDomain: persistentDomain)
    }
}
