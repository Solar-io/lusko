// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L (L-Q3, approved). The upstream toggles Raycast may flip: Keep Awake and Mic Mute, and nothing
// else. They CHANGE STATE, so by the plan's rule they are reachable only through AppleScript
// (`toggle feature`), which needs the owner's Automation consent for the calling app. They are never
// a `mixer://` URL, and they are not modules. The allowlist is closed: an unknown name is refused.

import Foundation

enum LuskoToggleFeature: String, CaseIterable, Sendable {
    case keepAwake
    case micMute

    /// The `AppFeature` raw value that has to be installed for the toggle to do anything.
    var appFeatureID: String { rawValue }

    init?(name: String) {
        self.init(rawValue: name.trimmingCharacters(in: .whitespaces))
    }

    /// What the reply says after a toggle, from the state the toggle was ASKED for.
    func reply(requestedOn: Bool) -> String {
        switch self {
        case .keepAwake: return requestedOn ? "on" : "off"
        case .micMute: return requestedOn ? "muted" : "unmuted"
        }
    }
}
