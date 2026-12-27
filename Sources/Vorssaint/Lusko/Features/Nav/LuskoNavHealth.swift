// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Whether a tool page's status line must stop saying the tool is on. TEST-LINKED and PURE.

enum LuskoNavHealth {
    /// A switch can be on while the tool does nothing: a permission is missing, macOS refused Super key's
    /// key mapping, or Bluetooth access was refused (the page says why underneath).
    static func isNotReady(itemID: String, missesPermission: Bool, superKeyFailure: SuperKeyMappingFailure?,
                           bluetoothRefused: Bool = false) -> Bool {
        missesPermission || (itemID == "superKey" && superKeyFailure != nil)
            || (itemID == "bluetoothSleep" && bluetoothRefused)
    }

    /// The not-ready status line. It names what the tool needs only while a grant is missing: macOS can
    /// refuse Super key with everything granted, and the page says why underneath.
    static func notReadyText(_ notReady: String, needsSentence: String, missesPermission: Bool) -> String {
        missesPermission ? notReady + needsSentence : notReady
    }
}
