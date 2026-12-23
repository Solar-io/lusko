// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 and Q4 (docs/lusko/WPQ-CLIPBOARD.md §11). Pasting goes through UPSTREAM's own public methods: the write on the pasteboard
// lane with its timeout, the change-count handshake that stops the paste being recaptured, activating the target, the Accessibility prompt, ⌘V
// and the beep on stale content all stay upstream's. This file builds the `ClipboardHistoryEntry` for each row and calls `copyQuickEntry` (one row),
// `copyQuickEntries` (a batch: all files as files, any image as rich text, otherwise joined text, upstream's `pasteMode`) or the copy-only twins.
// APP-ONLY.
//
// The target app must be remembered BEFORE the window shows (`rememberPasteTarget`), which `LuskoClipPanelController.show` does.
//
// With paste that fits on, `original` (⌥Return, Paste Original) skips the fit.
//
// `plain` is ⌥Return. A single text row captured with formatting pastes formatted on Return (`LuskoClipRichPlan`, armed for upstream's own write
// path by `LuskoClipRichPaste`); ⌥Return, a multi-selection and copy-only paste as plain text, exactly as upstream's surfaces do (S5).

import AppKit

@MainActor
enum LuskoClipPaste {
    /// Pastes one row into the app that was in front when the window opened.
    static func paste(rowID: String, original: Bool = false, service: LuskoClipService) {
        paste(rowIDs: [rowID], plain: false, copyOnly: false, original: original, service: service)
    }

    /// Pastes (or, with `copyOnly`, only copies) these rows, in order. The window is already gone when this is called.
    static func paste(rowIDs: [String], plain: Bool, copyOnly: Bool, text override: String? = nil, original: Bool = false,
                      service: LuskoClipService) {
        guard !rowIDs.isEmpty, let engine = service.engine, let store = engine.store else { return }
        // Link cleaning (R1, G51): the setting and the URL Cleaner's rules as they are when the key is pressed. Option-Return, which is `plain`, sends the
        // version the setting did not choose; a copy only (no paste) sends the chosen one.
        let cleaning = LuskoClipDefaults.cleanLinks()
        let rules = LuskoClipLinkPaste.currentRules()
        engine.queue.async {
            let items = rowIDs.compactMap { store.item(id: $0) }
            // R10: one row written as another colour format; the text stands in for the row's own and the stored formatting does not go with it.
            let texts = override.map { [$0] } ?? LuskoClipLinkPaste.texts(items: items, enabled: cleaning, other: plain && !copyOnly, rules: rules)
            // Read here, on the store queue: blobs reach the main thread only in the moment a formatted paste builds its pasteboard item (§3.5).
            let payload = LuskoClipRichPlan.payload(plain: plain || copyOnly, items: items, textRewritten: texts.contains { $0 != nil }) { id in
                store.rich(forItem: id).map { LuskoClipRichPayload(rtf: $0.rtf, html: $0.html) }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !items.isEmpty else { NSSound.beep(); return }
                    let history = ClipboardHistoryService.shared
                    // Everything from here to the copy is one synchronous run on the main thread: an image upstream has forgotten is linked into
                    // its folder, and its `plannedWrite` reads it inside that call (Q46).
                    let entries = items.indices.compactMap {
                        LuskoClipReseat.entry(for: items[$0], store: store, upstreamEntries: history.entries, upstreamImages: engine.paths.upstreamImages, text: texts[$0])
                    }
                    guard entries.count == items.count else { NSSound.beep(); return }
                    let upstreamBefore = history.entries
                    LuskoClipRichPaste.copy(entries, payload: payload, copyOnly: copyOnly, original: original || plain, history: history)
                    LuskoClipReseat.release(entries, upstreamEntries: upstreamBefore, upstreamImages: engine.paths.upstreamImages)
                    if !copyOnly {
                        let ids = items.map(\.row.id)
                        engine.queue.async { for id in ids { try? store.markPasted(id) } }
                    }
                }
            }
        }
    }
}
