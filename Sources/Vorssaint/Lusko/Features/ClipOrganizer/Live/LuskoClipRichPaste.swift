// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, QR (docs/lusko/WPQ-CLIPBOARD.md §2.6, §11). The two app-only halves of rich text: the lane the rich read runs on, and the
// formatted paste. APP-ONLY; the decisions themselves (what is armed, for whom, how it is built) are `LuskoClipRichPlan` and the bridge, which the
// tests run.
//
// The lane is upstream's `GeneralPasteboardAccess`, the one serial lane every pasteboard access in the app shares, so the rich read never races
// upstream's poll or its writes. Its deadline limits delivery only; it cannot interrupt a call already blocked in AppKit (§14 risks).

import AppKit

extension LuskoClipRichLane {
    static let general = LuskoClipRichLane { work, then, didFinish in
        GeneralPasteboardAccess.shared.async(timeout: LuskoClipRich.readDeadline, { _ in work() }, then: then, didFinish: { _ in didFinish() })
    }
}

@MainActor
enum LuskoClipRichPaste {
    /// Upstream's copy call for these entries, with the formatted write armed for the single-entry case when the store had formatting for it.
    /// Arming and the call are one synchronous run on the main thread: `plannedWrite` runs inside the call (Q46), takes the arm, and whatever
    /// it did not take is removed straight after, so no later paste can find it (S5: upstream's own surfaces never get formatting).
    static func copy(_ entries: [ClipboardHistoryEntry], payload: LuskoClipRichPayload?, copyOnly: Bool, original: Bool = false,
                     history: ClipboardHistoryService) {
        let armed = LuskoClipRichPlan.arm(payload: payload, entries: entries)
        defer { if armed { LuskoClipBridge.disarm() } }
        switch (entries.count == 1, copyOnly) {
        case (true, false): history.copyQuickEntry(entries[0], original: original, formatted: armed)
        case (true, true): history.copyOnlyQuickEntry(entries[0])
        case (false, false): history.copyQuickEntries(entries, original: original, formatted: armed)
        case (false, true): history.copyOnlyQuickEntries(entries)
        }
    }
}
