// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6. Copy for the `mixer://` confirmation, the pairing token and the clipboard prompt.
// Kept out of LuskoDLStrings.swift so the D3 settings branch and this one do not collide.

import Foundation

enum LuskoDLIntakeStrings {
    static let confirmTitle = "Download from a web page?"
    static let confirmBurstTitle = "Several downloads requested at once"
    static let confirmUnpaired = "A web page or an unpaired extension asked Lusko to download:"
    static let confirmBurst = "Your browser extension sent a burst of requests. Lusko will queue all of them if you continue:"
    static let confirmFootnote = "Only continue if you just asked for this."
    static let download = "Download"
    static let cancel = "Cancel"

    // Pairing (one-line hookup for Settings)
    static let pairingTitle = "Browser extension token"
    static let pairingDetail = "Paste this token into the Lusko extension's options page. Requests that carry it skip the confirmation."
    static let copyToken = "Copy token"
    static let resetToken = "Make a new token"

    // Clipboard watcher
    static let clipboardToggle = "Offer to download copied video links"
    static let clipboardAnyLink = "Offer for any web link"
    static let clipboardPrompt = "Download this link?"
    static let clipboardDismiss = "Dismiss"
}
