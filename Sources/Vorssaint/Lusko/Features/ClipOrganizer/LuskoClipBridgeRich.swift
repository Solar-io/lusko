// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, QR (docs/lusko/WPQ-CLIPBOARD.md §2.3, §2.6, §11). The members that upstream's lines 5 and 6 call. TEST-LINKED, and like the
// rest of the bridge it names only what the test binary links, because both lines sit in methods the generated fixtures compile.
//
//   line 5  captureIfChanged  -> `LuskoClipBridge.noteAccepted(_:)`   the change count the poll accepted, remembered for the rich read
//   line 6  plannedWrite      -> `LuskoClipBridge.plannedWrite(for:)` the armed formatted write, once, or nil and upstream carries on
//   (7, 8)  `ClipboardHistoryWrite.flavors`, the case the armed write is returned as
//
// Both are inert unless the feature is installed and its store opened (line 5), or a formatted paste armed a write for this very call (line 6).
// Uninstalling is upstream's own code path: the route is nil, nothing is ever armed, and `plannedWrite` returns nil.

import AppKit
import Foundation

private let oneShotLock = NSLock()
private var oneShotEntry: (id: UUID, objects: [NSPasteboardWriting])?

extension LuskoClipBridge {
    /// Line 5. Main thread, inside the poll, after upstream adopted the count and before any filter or `promote` runs.
    static func noteAccepted(_ changeCount: Int) {
        current?.rich?.noteAccepted(changeCount)
    }

    /// Line 6. Main thread, the first statement of upstream's `plannedWrite`. The armed write is for ONE entry and is used up by the first call that
    /// asks for it; a list of any other shape (a batch, another entry) gets nil, so a multi-selection and upstream's own surfaces paste as today (S5).
    static func plannedWrite(for list: [ClipboardHistoryEntry]) -> ClipboardHistoryWrite? {
        guard list.count == 1, let entry = list.first, let objects = takeOneShot(for: entry.id) else { return nil }
        return .flavors(objects)
    }

    /// Arms one write for this entry. `LuskoClipRichPaste` calls it immediately before upstream's copy and `disarm()` immediately after, so an
    /// arm that upstream never asked for (a copy already in flight) cannot reach a later paste.
    static func arm(entryID: UUID, objects: [NSPasteboardWriting]) {
        oneShotLock.lock(); oneShotEntry = (entryID, objects); oneShotLock.unlock()
    }

    static func disarm() {
        oneShotLock.lock(); oneShotEntry = nil; oneShotLock.unlock()
    }

    static var isArmed: Bool {
        oneShotLock.lock(); defer { oneShotLock.unlock() }
        return oneShotEntry != nil
    }

    private static func takeOneShot(for id: UUID) -> [NSPasteboardWriting]? {
        oneShotLock.lock(); defer { oneShotLock.unlock() }
        guard let armed = oneShotEntry, armed.id == id else { return nil }
        oneShotEntry = nil
        return armed.objects
    }
}
