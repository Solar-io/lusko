// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R4 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.2 "Moving"). The borderless panel has no title bar to drag, and the panel is never movable by its
// background (that swallows ⌘-click in the list). A drag region is a small view put BEHIND a band's empty area: a press on it starts the system window drag,
// and a press on anything drawn over it goes to that control. Rows are never one. APP-ONLY.

import AppKit
import SwiftUI

struct LuskoClipDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> LuskoClipDragRegionView { LuskoClipDragRegionView() }
    func updateNSView(_ view: LuskoClipDragRegionView, context: Context) {}
}

final class LuskoClipDragRegionView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
