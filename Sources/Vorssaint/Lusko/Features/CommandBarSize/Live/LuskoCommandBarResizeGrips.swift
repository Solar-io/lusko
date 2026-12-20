// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The command bar's resize edges. The bar's window is borderless, so it has
// no frame of its own to grab: this invisible overlay gives it one, on the two
// sides and the bottom, and leaves every other point to the bar. Outside the
// test build's `Features/*/*.swift` glob on purpose (it needs the service);
// the rules it applies are LuskoCommandBarSize's, which the tests cover.

import AppKit
import SwiftUI

struct LuskoCommandBarResizeGrips: NSViewRepresentable {
    /// The compact bar is as tall as its field, so only its sides resize it.
    var heightLocked: Bool

    func makeNSView(context: Context) -> GripView {
        let view = GripView()
        view.heightLocked = heightLocked
        return view
    }

    func updateNSView(_ view: GripView, context: Context) {
        guard view.heightLocked != heightLocked else { return }
        view.heightLocked = heightLocked
        view.window?.invalidateCursorRects(for: view)
    }

    final class GripView: NSView {
        var heightLocked = false

        /// As wide as the system's own grab area outside a window's edge, and
        /// inside the bar's 8 pt list inset, so no row loses a point to it.
        private let band: CGFloat = 6
        /// The bar's corners are rounded at 22 pt, so a corner grab has to
        /// reach in far enough to land on the visible curve.
        private let corner: CGFloat = 18

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            guard bounds.width > corner * 2, bounds.height > corner + band else { return }
            let sideHeight = bounds.height - (heightLocked ? 0 : corner)
            let sideY = heightLocked ? 0 : corner
            addCursorRect(NSRect(x: 0, y: sideY, width: band, height: sideHeight), cursor: cursor(.left))
            addCursorRect(NSRect(x: bounds.maxX - band, y: sideY, width: band, height: sideHeight),
                          cursor: cursor(.right))
            guard !heightLocked else { return }
            addCursorRect(NSRect(x: corner, y: 0, width: bounds.width - corner * 2, height: band),
                          cursor: cursor(.bottom))
            addCursorRect(NSRect(x: 0, y: 0, width: corner, height: corner), cursor: cursor(.bottomLeft))
            addCursorRect(NSRect(x: bounds.maxX - corner, y: 0, width: corner, height: corner),
                          cursor: cursor(.bottomRight))
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? convert(point, from: nil)
            guard bounds.contains(local), edge(at: local) != nil else { return nil }
            return self
        }

        private func edge(at point: NSPoint) -> LuskoCommandBarSize.Edge? {
            let nearLeft = point.x <= band
            let nearRight = point.x >= bounds.width - band
            if heightLocked {
                return nearLeft ? .left : nearRight ? .right : nil
            }
            let inCornerRow = point.y <= corner
            if inCornerRow, point.x <= corner { return .bottomLeft }
            if inCornerRow, point.x >= bounds.width - corner { return .bottomRight }
            if nearLeft { return .left }
            if nearRight { return .right }
            if point.y <= band { return .bottom }
            return nil
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard let window, let edge = edge(at: point) else {
                super.mouseDown(with: event)
                return
            }
            let service = CommandBarService.shared
            let origin = NSEvent.mouseLocation
            service.beginPanelResize(from: edge)
            defer { service.finishPanelResize() }
            // The same tracking loop the scratchpad's edges use: the window
            // follows the pointer on every drag event, and the size is saved
            // once, when the button comes up.
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]),
                  next.type != .leftMouseUp {
                let now = NSEvent.mouseLocation
                service.resizePanel(by: CGSize(width: now.x - origin.x, height: now.y - origin.y))
            }
        }

        private func cursor(_ edge: LuskoCommandBarSize.Edge) -> NSCursor {
            if #available(macOS 15.0, *) {
                let position: NSCursor.FrameResizePosition
                switch edge {
                case .left: position = .left
                case .right: position = .right
                case .bottom: position = .bottom
                case .bottomLeft: position = .bottomLeft
                case .bottomRight: position = .bottomRight
                }
                return NSCursor.frameResize(position: position, directions: .all)
            }
            return edge == .bottom ? .resizeUpDown : .resizeLeftRight
        }
    }
}
