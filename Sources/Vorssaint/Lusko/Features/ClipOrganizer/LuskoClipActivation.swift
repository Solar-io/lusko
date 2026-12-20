// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R14 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R14, S19; design gap G58). Double-tap a modifier to open the panel. PURE and
// TEST-LINKED: the setting keys and the one rule that matters. The monitor that listens is `Live/LuskoClipDoubleTap.swift`.
//
// Offered, OFF by default (S19). The tap recogniser is Strike's (`LuskoWriterDoubleTapRecogniser`). A modifier Strike already uses for one of its
// own double-tap actions is REFUSED: the choice is not saved as active, the monitor stays off, and the settings text says why. Both ways round
// is Strike's job to match; here the Organizer never takes a modifier Strike holds.
//
// Listening needs Input Monitoring (the same permission Strike's tap needs). Without it the key-down half never arrives, so the settings text says so.

import Foundation

enum LuskoClipActivation {
    /// Bool. Off by default.
    static let enabledKey = "mixer.clip.doubleTap.enabled"
    /// String, one of `LuskoWriterDoubleTapModifier.rawValue`: "shift", "control", "option", "command". `command` when absent or unknown.
    static let modifierKey = "mixer.clip.doubleTap.modifier"
    static let allKeys = [enabledKey, modifierKey, LuskoClipExclusionDefaults.excludedURLsKey]

    static let defaultModifier = LuskoWriterDoubleTapModifier.command

    static func enabled(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: enabledKey) as? Bool) ?? false
    }

    static func modifier(_ defaults: UserDefaults = .standard) -> LuskoWriterDoubleTapModifier {
        defaults.string(forKey: modifierKey).flatMap { LuskoWriterDoubleTapModifier(rawValue: $0) } ?? defaultModifier
    }

    /// Every modifier a Strike action is double-tapped on, whether or not Strike is switched on: a stored binding is a claim.
    static func strikeModifiers(_ bindings: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding]) -> Set<LuskoWriterDoubleTapModifier> {
        var held = Set<LuskoWriterDoubleTapModifier>()
        for binding in bindings.values {
            if case .doubleTap(let modifier) = binding { held.insert(modifier) }
        }
        return held
    }

    static func strikeModifiers(_ defaults: UserDefaults = .standard) -> Set<LuskoWriterDoubleTapModifier> {
        strikeModifiers(LuskoWriterSettings.load(from: defaults).hotkeyBindings)
    }

    enum Decision: Equatable {
        /// Nothing is listening.
        case off
        /// Listen for this modifier.
        case listen(LuskoWriterDoubleTapModifier)
        /// The person turned it on, but Strike already uses this modifier. Nothing is listening.
        case refused(LuskoWriterDoubleTapModifier)
    }

    static func decide(enabled: Bool, modifier: LuskoWriterDoubleTapModifier, strike: Set<LuskoWriterDoubleTapModifier>) -> Decision {
        guard enabled else { return .off }
        return strike.contains(modifier) ? .refused(modifier) : .listen(modifier)
    }

    static func decide(_ defaults: UserDefaults = .standard) -> Decision {
        decide(enabled: enabled(defaults), modifier: modifier(defaults), strike: strikeModifiers(defaults))
    }

    /// The modifiers the picker may offer: every one Strike does not use. The picker can grey out the rest and show `refusal(for:)`.
    static func available(strike: Set<LuskoWriterDoubleTapModifier>) -> [LuskoWriterDoubleTapModifier] {
        LuskoWriterDoubleTapModifier.allCases.filter { !strike.contains($0) }
    }

    static func name(_ modifier: LuskoWriterDoubleTapModifier) -> String {
        switch modifier {
        case .shift: return "Shift"
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        }
    }

    /// The message for a refused choice.
    static func refusal(for modifier: LuskoWriterDoubleTapModifier) -> String {
        "Strike already uses double \(name(modifier)). Pick another modifier, or change it in Strike."
    }

    /// What the settings row says.
    static let explanation = "Double-tap a modifier key to open the panel. Off unless you turn it on. It needs Input Monitoring in System Settings, Privacy & Security, because the app has to see key presses in other apps to tell a tap from typing."
}
