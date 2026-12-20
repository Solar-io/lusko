// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WP-O, docs/lusko/WPO-OTP.md): the descriptor and the persisted preferences.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): Foundation only. The `sync()` witness lives in
// `Live/LuskoOTPService.swift` and the surfaces in `Surface/`, both app-only.
//
// Ships UNINSTALLED: the module stores credentials, so someone chooses it. It is a utility whose nav item defaults
// to an Own icon, and the Own icon opens the panel section (`panelSectionID`), not a window.

import Foundation

enum LuskoOTPFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "otp",
        group: .tools,
        symbolName: "lock.rotation",
        title: LuskoOTPStrings.title,
        summary: LuskoOTPStrings.summary,
        // Works on demand: installed means on. The lock preferences are not an on/off switch.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "otp",
        panelSectionID: "otp",
        isInstanced: false)
}

/// How long one authentication keeps the codes readable. `.everyOpen` asks each time the panel opens.
enum LuskoOTPLockWindow: Equatable {
    case everyOpen
    case minutes(Int)

    static let choices: [LuskoOTPLockWindow] = [.everyOpen, .minutes(1), .minutes(5), .minutes(15)]
    static let `default`: LuskoOTPLockWindow = .minutes(5)

    /// The stored form: 0 is every open, otherwise the minutes.
    var stored: Int {
        switch self {
        case .everyOpen: return 0
        case .minutes(let minutes): return minutes
        }
    }

    /// Anything that is not one of the choices reads as the default, so a hand-edited value cannot lengthen the
    /// window past what the picker offers.
    init(stored value: Any?) {
        guard let number = value as? Int,
              let match = LuskoOTPLockWindow.choices.first(where: { $0.stored == number }) else {
            self = LuskoOTPLockWindow.default
            return
        }
        self = match
    }

    /// Seconds the unlock lasts, or nil for `.everyOpen`.
    var seconds: TimeInterval? {
        if case .minutes(let minutes) = self { return TimeInterval(minutes * 60) }
        return nil
    }
}

/// True only for a stored Boolean false. An integer 0, the string "NO" or any other value keeps the lock on:
/// `as? Bool` would read an NSNumber 0 as false, so the type is checked.
private func isExplicitFalse(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
    return !number.boolValue
}

/// What the user chose for the lock. Every read goes through `read`.
struct LuskoOTPLockSettings: Equatable {
    var requireUnlock: Bool
    var window: LuskoOTPLockWindow

    static func read(_ defaults: UserDefaults = .standard) -> LuskoOTPLockSettings {
        LuskoOTPLockSettings(
            requireUnlock: !isExplicitFalse(defaults.object(forKey: LuskoOTPDefaults.requireUnlockKey)),
            window: LuskoOTPLockWindow(stored: defaults.object(forKey: LuskoOTPDefaults.lockWindowKey)))
    }
}

enum LuskoOTPDefaults {
    static let requireUnlockKey = "mixer.otp.requireUnlock"
    /// Minutes the unlock lasts; 0 asks on every open. See `LuskoOTPLockWindow.stored`.
    static let lockWindowKey = "mixer.otp.lockWindowMinutes"
    /// Set once the Own icon has been placed on first install (WPO-OTP §8.3), so a user who later moves the
    /// module to Off is not overridden.
    static let ownIconPlacedKey = "mixer.otp.ownIconPlaced"

    static let allKeys = [requireUnlockKey, lockWindowKey, ownIconPlacedKey]

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`). All plist primitives.
    static var registered: [String: Any] {
        [requireUnlockKey: true, lockWindowKey: LuskoOTPLockWindow.default.stored, ownIconPlacedKey: false]
    }

    /// Registered but NEVER carried by the settings backup (D6): an imported backup must not switch the lock off or
    /// lengthen it. Track A adds this list to `SettingsBackupSupport.machineStateKeys`.
    static let backupExcluded = [requireUnlockKey, lockWindowKey]
}
