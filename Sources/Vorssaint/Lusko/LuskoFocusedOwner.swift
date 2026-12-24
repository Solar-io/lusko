// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Who owns the focused element. A non-activating floating panel (a password manager's quick window) takes the keys while another app stays in
// front, so the app in front does not name what is being typed, copied or dictated into.

import AppKit
import ApplicationServices

enum LuskoFocusedOwner {
    /// The bundle id of the app the focused element belongs to; nil when Accessibility cannot tell. A call into another process that may take
    /// up to `timeout`: never on an event tap's thread.
    static func bundleID(timeout: Float = 0.1) -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(focused as! AXUIElement, &pid) == .success else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    /// The focused element belongs to a "never learn from" app.
    static func isCovered(owner: () -> String? = { bundleID() }, in defaults: UserDefaults = .standard) -> Bool {
        LuskoNeverLearn.covers(owner(), in: defaults)
    }

    /// The app being typed into is covered: the one in front, or the one whose panel holds the focus.
    static func targetIsCovered(front: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                                owner: () -> String? = { bundleID() }, in defaults: UserDefaults = .standard) -> Bool {
        LuskoNeverLearn.covers(front(), in: defaults) || isCovered(owner: owner, in: defaults)
    }
}
