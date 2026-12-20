// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// macOS's own typing helpers, as Strike has to live with them (2026-10-26: "Correct spelling automatically" fights a corrector; Charm's
// setup tells people to turn it off). PURE and TEST-LINKED apart from `current()`, which reads the global preferences. Strike WORKS with the
// helpers on (it plans on the field, so a word the host already fixed is a benign `hostAlreadyFixed` skip) but says so: a row in the panel
// with a button to Keyboard settings, informational rows for capitalisation and double-space periods, and `hostAutocorrect` in `writer status`.

import Foundation

struct LuskoWriterHostTyping: Equatable {
    /// System Settings > Keyboard > Input Sources > Edit: "Correct spelling automatically".
    var autocorrect: Bool
    /// "Capitalize words automatically".
    var capitalize: Bool
    /// "Add period with double-space".
    var periodSubstitution: Bool
    /// "Use smart quotes and dashes".
    var smartQuotes: Bool

    static let autocorrectKey = "NSAutomaticSpellingCorrectionEnabled"
    static let capitalizeKey = "NSAutomaticCapitalizationEnabled"
    static let periodKey = "NSAutomaticPeriodSubstitutionEnabled"
    static let quoteKey = "NSAutomaticQuoteSubstitutionEnabled"

    /// A missing key is the macOS default: on.
    static func read(_ lookup: (String) -> Bool?) -> LuskoWriterHostTyping {
        LuskoWriterHostTyping(autocorrect: lookup(autocorrectKey) ?? true, capitalize: lookup(capitalizeKey) ?? true,
                              periodSubstitution: lookup(periodKey) ?? true, smartQuotes: lookup(quoteKey) ?? true)
    }

    /// The global preferences right now (any app's value falls back to these).
    static func current() -> LuskoWriterHostTyping {
        read { key in
            guard let value = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            else { return nil }
            return (value as? Bool) ?? (value as? NSNumber)?.boolValue
        }
    }

    static let keyboardSettingsURL = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"

    /// What the panel shows: nothing when autocorrect is off or the person dismissed the row for as long as it stays on.
    struct Card: Equatable {
        var headline: String
        var detail: String
        /// Informational rows ("Capitalize words automatically: on").
        var rows: [String]
    }

    static func card(_ typing: LuskoWriterHostTyping, dismissed: Bool) -> Card? {
        guard typing.autocorrect, !dismissed else { return nil }
        return Card(headline: "macOS autocorrect is on",
                    detail: "macOS and Strike will fix the same words. Strike still works: it leaves a word macOS already fixed. Turning it off in System Settings > Keyboard > Input Sources > Edit avoids the overlap.",
                    rows: ["Capitalize words automatically: \(typing.capitalize ? "on" : "off")",
                           "Add period with double-space: \(typing.periodSubstitution ? "on" : "off")"])
    }
}
