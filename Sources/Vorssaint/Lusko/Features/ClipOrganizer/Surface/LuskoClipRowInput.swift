// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R1 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.7, G34). One AppKit view on each card that owns the left mouse: a press, a 4 pt
// threshold, and a release. A release reports the gesture to `LuskoClipPointer`; passing the threshold starts a dragging session with one item per file and
// per text of the whole selection, which SwiftUI's `.onDrag` (one provider) cannot do. APP-ONLY; the decisions are in `LuskoClipDragPlan` and
// `LuskoClipPointer`, which the tests run.
//
// It lies over the card, and the card's hover marks are above it, so they still take their own clicks. A right-click (and a Control-click) is not its: `hitTest` declines
// them, so the card's menu works. It registers for no dragged types, so the SwiftUI drop targets under it keep receiving drops. The session is
// COPY only, whatever keys are held: a move from an image row could otherwise take the store's own file.

import AppKit

/// What a drag out of the list carries once it is ready, and what to do when the session ends.
struct LuskoClipDragStart {
    let items: [LuskoClipDragPlan.Staged.Item]
    let end: () -> Void
}

struct LuskoClipRowInput {
    let batchCount: () -> Int
    let gesture: (LuskoClipPointerAction) -> Void
    let beginDrag: () -> LuskoClipDragStart?

    final class InputView: NSView, NSDraggingSource {
        var input: LuskoClipRowInput?
        private var pressed: NSPoint?
        private var drag: LuskoClipDragStart?

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent {
                switch event.type {
                case .rightMouseDown, .rightMouseUp, .otherMouseDown: return nil
                case .leftMouseDown where event.modifierFlags.contains(.control): return nil
                default: break
                }
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }

        override func mouseUp(with event: NSEvent) {
            guard pressed != nil, let input else { return }
            pressed = nil
            input.gesture(LuskoClipPointer.action(modifiers: Self.modifiers(event.modifierFlags), batchCount: input.batchCount()))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed, let input, hypot(event.locationInWindow.x - pressed.x, event.locationInWindow.y - pressed.y) >= 4 else { return }
            self.pressed = nil
            guard let start = input.beginDrag() else { return }
            drag = start
            let point = convert(pressed, from: nil)
            let frame = NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
            let items = start.items.map { item -> NSDraggingItem in
                let writer: NSPasteboardWriting
                let icon: NSImage
                switch item {
                case .text(let text):
                    writer = text as NSString
                    icon = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil) ?? NSImage(size: frame.size)
                case .file(let url):
                    writer = url as NSURL
                    icon = NSWorkspace.shared.icon(forFile: url.path)
                }
                let dragging = NSDraggingItem(pasteboardWriter: writer)
                // Overlapping frames make AppKit stack them with a count badge.
                dragging.setDraggingFrame(frame, contents: icon)
                return dragging
            }
            beginDraggingSession(with: items, event: event, source: self)
        }

        static func modifiers(_ flags: NSEvent.ModifierFlags) -> LuskoClipPointerModifiers {
            var out: LuskoClipPointerModifiers = []
            if flags.contains(.shift) { out.insert(.shift) }
            if flags.contains(.command) { out.insert(.command) }
            if flags.contains(.option) { out.insert(.option) }
            if flags.contains(.control) { out.insert(.control) }
            return out
        }

        // MARK: NSDraggingSource

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

        func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            drag?.end()
            drag = nil
        }
    }
}
