// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Why an outside quit request (System Settings' "Quit & Reopen", AppleScript
/// `quit`, `osascript`) came back "User canceled" and left the app running.
///
/// AppKit answers a quit request with -128 while any window has a sheet
/// attached, and it does so before `applicationShouldTerminate` runs, so the
/// delegate never gets to decide. Granting Screen Recording from a sheet such
/// as "Add an account" is exactly that state. The quit handler therefore ends
/// the sheets first and then terminates the usual way, which leaves the real
/// holds in `applicationShouldTerminate` in charge.
enum ExternalQuitSupport {
    /// The sheets to end before quitting, innermost first, so a sheet that
    /// opened another sheet is closed from the top down. `attachedSheet` is
    /// `NSWindow.attachedSheet` in the app. A sheet reached twice is listed
    /// once.
    static func sheetsToEnd<W: AnyObject>(in windows: [W],
                                          attachedSheet: (W) -> W?) -> [(parent: W, sheet: W)] {
        var seen = Set<ObjectIdentifier>()
        var result: [(parent: W, sheet: W)] = []
        for window in windows {
            var chain: [(parent: W, sheet: W)] = []
            var parent = window
            while let sheet = attachedSheet(parent), seen.insert(ObjectIdentifier(sheet)).inserted {
                chain.append((parent: parent, sheet: sheet))
                parent = sheet
            }
            result.append(contentsOf: chain.reversed())
        }
        return result
    }
}
