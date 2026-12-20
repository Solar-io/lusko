// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §6.1): carrying out a `LuskoOTPPasteboardPlan` on an `NSPasteboard`. TEST-LINKED (AppKit),
// so a test can run the shipped write against a private pasteboard. The app calls it on the general pasteboard,
// on upstream's lane (`Live/LuskoOTPCopier.swift`).

import AppKit
import Foundation

extension NSPasteboard {
    /// Writes the plan as one item and returns the change count that results. `prepareForNewContents(with:
    /// .currentHostOnly)` starts the item (so the code does not go to Universal Clipboard) and clears the old one.
    @discardableResult
    func writeOTPPlan(_ plan: LuskoOTPPasteboardPlan) -> Int {
        if plan.currentHostOnly { _ = prepareForNewContents(with: .currentHostOnly) } else { clearContents() }
        setString(plan.code, forType: .string)
        // The marks are empty items: their presence is the message (nspasteboard.org).
        for mark in plan.marks { setData(Data(), forType: NSPasteboard.PasteboardType(mark)) }
        declareVorssaintSource()
        return changeCount
    }
}
