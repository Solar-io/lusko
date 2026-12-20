// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. How the selection controller's key monitor reaches the overlay
// view's selection keys without naming the overlay's type (docs/lusko/WPG-SHOTTR.md
// section 23).
//
// WHY A PROTOCOL AND A RELAY. The key monitor's body is copied verbatim into a test
// contract by `Tests/generate_sources.py`, where the overlay view is a stub with
// one member. A line in the monitor that names a Lusko method on the overlay
// breaks that copy. A line that hands the view over as `Any?` to a function of ours
// compiles in both places; the real view adopts `LuskoKeyHandling`, the stub does
// not, and the relay does nothing for a view that does not.
//
// TEST-LINKED: AppKit for `NSEvent` only.

import AppKit

/// Adopted by the selection overlay's view.
protocol LuskoKeyHandling: AnyObject {
    /// True when the key was used to adjust the selection in progress.
    func luskoHandleKey(_ event: NSEvent) -> Bool
}

enum LuskoKeyRelay {
    /// Offers `event` to `view` if it takes selection keys. False otherwise, which
    /// leaves the key to the rest of the monitor.
    /// `event` is `Any` for the same reason `view` is: the test contract has a stub
    /// event type of its own, and a stub is not an `NSEvent`, so it is refused.
    static func offer(_ event: Any, to view: Any?) -> Bool {
        guard let event = event as? NSEvent else { return false }
        return (view as? LuskoKeyHandling)?.luskoHandleKey(event) ?? false
    }
}
