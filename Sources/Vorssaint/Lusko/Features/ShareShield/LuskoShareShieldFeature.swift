// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield: the descriptor and the persisted preferences. One switch that clears the desk before a screen share and
// puts it back afterwards.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): Foundation and Carbon key codes only. What it does to the Mac is in
// `Live/`, the views in `Surface/`, both app-only.

import Carbon.HIToolbox
import Foundation

enum LuskoShareShieldFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "shareShield",
        group: .tools,
        symbolName: "shield.lefthalf.filled",
        title: LuskoShareShieldStrings.en.title,
        summary: LuskoShareShieldStrings.en.summary,
        // Works on demand: installed means available. Whether the shield is on is never a preference.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "shareShield",
        panelSectionID: "shareShield",
        isInstanced: false)
}

/// What the person chose the shield to do. Every part is optional.
struct LuskoShareShieldSettings: Equatable {
    var coversDesktop = true
    /// Bundle identifiers of the apps to hide.
    var apps: [String] = []
    /// Shortcut identifiers, nil for none.
    var onShortcut: String?
    var offShortcut: String?

    static func read(_ defaults: UserDefaults = .standard) -> LuskoShareShieldSettings {
        typealias Key = LuskoShareShieldDefaults
        // Only an identifier: an imported settings file must not be able to hand `shortcuts run` an option or a name.
        func shortcut(_ key: String) -> String? {
            defaults.string(forKey: key).flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
        }
        return LuskoShareShieldSettings(
            coversDesktop: (defaults.object(forKey: Key.coverDesktopKey) as? Bool) ?? true,
            apps: defaults.stringArray(forKey: Key.appsKey) ?? [],
            onShortcut: shortcut(Key.onShortcutKey),
            offShortcut: shortcut(Key.offShortcutKey))
    }
}

enum LuskoShareShieldDefaults {
    static let coverDesktopKey = "mixer.shareShield.coverDesktop"
    static let appsKey = "mixer.shareShield.apps"
    static let onShortcutKey = "mixer.shareShield.onShortcut"
    static let offShortcutKey = "mixer.shareShield.offShortcut"
    static let hotkeyEnabledKey = "mixer.shareShield.hotkeyEnabled"
    static let hotkeyShortcutKey = "mixer.shareShield.hotkey"

    /// Set once the menu row has been placed on first install, so someone who later removes it is not overridden.
    static let menuRowPlacedKey = "mixer.shareShield.menuRowPlaced"

    static let allKeys = [coverDesktopKey, appsKey, onShortcutKey, offShortcutKey, hotkeyEnabledKey, hotkeyShortcutKey,
                          menuRowPlacedKey]

    /// Hot key ids are one namespace for the whole app (`QuickToolHotkey`): a shared id sends one tool's key to the other.
    static let hotkeyID: UInt32 = 4000

    /// The name Lusko gives this shortcut when it names a conflict (`LuskoShortcutOwners`).
    static let shortcutOwnerTitle = "Share shield"

    /// Control-Option-Shift-Command-H ("hide"). On once the tool is installed.
    static let defaultHotkey = GlobalShortcut(keyCode: Int64(kVK_ANSI_H), modifiers: [.control, .option, .shift, .command])

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`), so it all enters the
    /// settings backup.
    static var registered: [String: Any] {
        [coverDesktopKey: true, appsKey: [String](), onShortcutKey: "", offShortcutKey: "",
         hotkeyEnabledKey: true, hotkeyShortcutKey: defaultHotkey.storageValue, menuRowPlacedKey: false]
    }

    static func hotkeyEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: hotkeyEnabledKey) as? Bool) ?? true
    }

    static func hotkey(_ defaults: UserDefaults = .standard) -> GlobalShortcut {
        defaults.string(forKey: hotkeyShortcutKey).flatMap { GlobalShortcut(storageValue: $0) } ?? defaultHotkey
    }
}

enum LuskoShareShieldPlacement {
    /// The first install gives it a row in the Lusko menu, where the switch is.
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoShareShieldDefaults.menuRowPlacedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoShareShieldDefaults.menuRowPlacedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoShareShieldFeature.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.inMenu, for: LuskoShareShieldFeature.id, in: defaults,
                                      persistentDomain: persistentDomain)
    }
}
