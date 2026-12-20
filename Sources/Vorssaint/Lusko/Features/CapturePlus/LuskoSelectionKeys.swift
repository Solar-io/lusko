// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. The keys that adjust an area selection while it is being
// dragged (matrix rows C10, C12, C13; docs/lusko/WPG-SHOTTR.md section 23) and the
// square-drag rule. TEST-LINKED and PURE (CoreGraphics geometry only).
//
// The overlay owns the selection rectangle in VIEW points, top-left origin (a
// flipped view), so "down" is +y here. Every number the live half uses comes from
// this file; the live half only reads the event and writes the rectangle back.

import CoreGraphics
import Foundation

/// What a key press means to a selection in progress.
enum LuskoSelectionKeyAction: Equatable, Sendable {
    /// Move the whole rectangle by this many points.
    case nudge(dx: Int, dy: Int)
    /// Move the right and bottom edges (the default pair).
    case resizeFar(dx: Int, dy: Int)
    /// Move the left and top edges (Option held).
    case resizeNear(dx: Int, dy: Int)
    /// Grow (positive) or shrink (negative) on all four sides.
    case enlarge(by: Int)
    /// Trim the rectangle to its content (press A).
    case smartSelect
}

/// The parts of a key event the mapping needs, so a test needs no `NSEvent`.
struct LuskoKeyPress: Equatable, Sendable {
    var keyCode: Int
    /// `charactersIgnoringModifiers`, lower-cased by the caller or not.
    var character: String?
    var command = false
    var shift = false
    var option = false
    var control = false
}

enum LuskoSelectionKeys {
    // Carbon virtual key codes (Events.h). Literals so this file needs no Carbon.
    static let keyLeft = 123, keyRight = 124, keyDown = 125, keyUp = 126
    static let keyA = 0, keyLeftBracket = 33, keyRightBracket = 30

    /// Points moved per press, and per press with Shift.
    static let step = 1
    static let bigStep = 10
    /// A selection never shrinks below this (the overlay ignores anything under 2).
    static let minimumSide: CGFloat = 2

    /// The action for a key press, or nil when the key is not one of ours.
    /// Control always means "not ours"; so does a bare Option.
    static func action(for press: LuskoKeyPress) -> LuskoSelectionKeyAction? {
        if press.control { return nil }
        let amount = press.shift ? bigStep : step
        let isLetterA = press.character?.lowercased() == "a" || press.keyCode == keyA
        if isLetterA, !press.command, !press.option, !press.shift { return .smartSelect }

        let arrow: (dx: Int, dy: Int)?
        switch press.keyCode {
        case keyLeft: arrow = (-1, 0)
        case keyRight: arrow = (1, 0)
        case keyUp: arrow = (0, -1)
        case keyDown: arrow = (0, 1)
        default: arrow = nil
        }
        if let arrow {
            let dx = arrow.dx * amount, dy = arrow.dy * amount
            if press.command { return press.option ? .resizeNear(dx: dx, dy: dy) : .resizeFar(dx: dx, dy: dy) }
            return press.option ? nil : .nudge(dx: dx, dy: dy)
        }
        if press.command || press.option { return nil }
        if press.keyCode == keyRightBracket || press.character == "]" { return .enlarge(by: amount) }
        if press.keyCode == keyLeftBracket || press.character == "[" { return .enlarge(by: -amount) }
        return nil
    }

    /// The rectangle after `action`, always inside `bounds` and never smaller than
    /// `minimumSide`. A rectangle that is already smaller than that (nothing drawn
    /// yet) comes back unchanged: there is no selection to adjust.
    /// `.smartSelect` is not geometry; it returns the rectangle unchanged.
    static func apply(_ action: LuskoSelectionKeyAction, to rect: CGRect, within bounds: CGRect) -> CGRect {
        let rect = rect.standardized
        let bounds = bounds.standardized
        // A non-finite rectangle (NaN, infinity) is not a selection.
        guard [rect.minX, rect.minY, rect.width, rect.height, bounds.minX, bounds.minY, bounds.width, bounds.height]
            .allSatisfy(\.isFinite) else { return rect }
        guard rect.width >= minimumSide, rect.height >= minimumSide,
              bounds.width >= minimumSide, bounds.height >= minimumSide else { return rect }
        switch action {
        case .smartSelect:
            return rect
        case .nudge(let dx, let dy):
            var moved = rect.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy))
            // Slide back inside rather than shrink: a nudge never changes the size.
            moved.origin.x = min(max(moved.minX, bounds.minX), bounds.maxX - moved.width)
            moved.origin.y = min(max(moved.minY, bounds.minY), bounds.maxY - moved.height)
            return moved
        case .resizeFar(let dx, let dy):
            let right = clamp(rect.maxX + CGFloat(dx), rect.minX + minimumSide, bounds.maxX)
            let bottom = clamp(rect.maxY + CGFloat(dy), rect.minY + minimumSide, bounds.maxY)
            return CGRect(x: rect.minX, y: rect.minY, width: right - rect.minX, height: bottom - rect.minY)
        case .resizeNear(let dx, let dy):
            let left = clamp(rect.minX + CGFloat(dx), bounds.minX, rect.maxX - minimumSide)
            let top = clamp(rect.minY + CGFloat(dy), bounds.minY, rect.maxY - minimumSide)
            return CGRect(x: left, y: top, width: rect.maxX - left, height: rect.maxY - top)
        case .enlarge(let by):
            let grow = CGFloat(by)
            // Shrinking stops at the minimum, centred; growing stops at the image.
            let maxShrink = max(0, (min(rect.width, rect.height) - minimumSide) / 2)
            let delta = grow < 0 ? -min(-grow, maxShrink) : grow
            let enlarged = rect.insetBy(dx: -delta, dy: -delta)
            return enlarged.intersection(bounds)
        }
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        // `high` can fall under `low` when the rectangle already touches the bound.
        high < low ? low : min(max(value, low), high)
    }

    // MARK: Drag rectangle with Shift (square) and Option (from centre)

    /// The rectangle a drag from `origin` to `point` draws.
    ///
    /// Without Shift this is the plain corner-to-corner (or centre-out) rectangle.
    /// With Shift it is a square, and a square that would run past `bounds` gets a
    /// SMALLER side instead of being clipped into a rectangle, so Shift keeps its
    /// promise at the edge of the screen. The caller still clamps; nothing here
    /// depends on that.
    static func dragRect(from origin: CGPoint, to point: CGPoint, square: Bool, fromCenter: Bool,
                         within bounds: CGRect) -> CGRect {
        guard origin.x.isFinite, origin.y.isFinite, point.x.isFinite, point.y.isFinite else { return .zero }
        var dx = point.x - origin.x
        var dy = point.y - origin.y
        if square {
            var side = max(abs(dx), abs(dy))
            let signX: CGFloat = dx < 0 ? -1 : 1
            let signY: CGFloat = dy < 0 ? -1 : 1
            let bounds = bounds.standardized
            let roomX: CGFloat, roomY: CGFloat
            if fromCenter {
                roomX = min(origin.x - bounds.minX, bounds.maxX - origin.x)
                roomY = min(origin.y - bounds.minY, bounds.maxY - origin.y)
            } else {
                roomX = signX < 0 ? origin.x - bounds.minX : bounds.maxX - origin.x
                roomY = signY < 0 ? origin.y - bounds.minY : bounds.maxY - origin.y
            }
            side = max(0, min(side, roomX, roomY))
            dx = signX * side
            dy = signY * side
        }
        if fromCenter {
            return CGRect(x: origin.x - abs(dx), y: origin.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2)
        }
        return CGRect(x: min(origin.x, origin.x + dx), y: min(origin.y, origin.y + dy),
                      width: abs(dx), height: abs(dy))
    }
}
