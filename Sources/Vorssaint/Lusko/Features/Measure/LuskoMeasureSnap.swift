// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: what a drag measures (docs/lusko/MEASURE.md §4.4). TEST-LINKED.
// The pixel work is Capture+'s `LuskoSmartSelect.trimUniformBorder`; this file
// only decides when it applies.

import Foundation

enum LuskoMeasureSnapMode: Equatable {
    case snap
    case free
}

enum LuskoMeasureSnap {
    /// Inclusive pixel rect spanning the drag, clamped to the start display's
    /// image. nil for an image with no pixels.
    static func dragRect(from a: (x: Int, y: Int), to b: (x: Int, y: Int),
                         imageWidth: Int, imageHeight: Int) -> LuskoPixelRect? {
        guard imageWidth > 0, imageHeight > 0 else { return nil }
        func clamp(_ p: (x: Int, y: Int)) -> (x: Int, y: Int) {
            (min(max(p.x, 0), imageWidth - 1), min(max(p.y, 0), imageHeight - 1))
        }
        return LuskoPixelRect(from: clamp(a), to: clamp(b))
    }

    /// What the area measures. `.snap` trims the uniform border (the backdrop
    /// colour is the commonest corner) so the box lands on the object's outer
    /// pixels; a drag over one flat colour keeps the raw drag. `.free` is the raw
    /// drag.
    static func measured(_ buffer: LuskoPixelBuffer, drag: LuskoPixelRect,
                         mode: LuskoMeasureSnapMode, sensitivity: Int) -> LuskoPixelRect {
        switch mode {
        case .free:
            return drag
        case .snap:
            return LuskoSmartSelect.trimUniformBorder(buffer, rect: drag, sensitivity: sensitivity) ?? drag
        }
    }

    /// `.free` when Command is held or the drag is with the right (or
    /// Control-left) button.
    /// A square (M3, Shift) is never trimmed: the trim would undo the square.
    static func mode(commandHeld: Bool, secondaryButton: Bool, square: Bool = false) -> LuskoMeasureSnapMode {
        commandHeld || secondaryButton || square ? .free : .snap
    }

    /// M3, Shift: the far corner of a drag from `a` that makes a square. The side is
    /// the longer of the two travelled distances, towards the side the pointer is on
    /// (right and down when it is level), cut back so the square stays on the image.
    static func squared(from a: (x: Int, y: Int), to b: (x: Int, y: Int),
                        imageWidth: Int, imageHeight: Int) -> (x: Int, y: Int) {
        guard imageWidth > 0, imageHeight > 0 else { return b }
        let dx = b.x - a.x, dy = b.y - a.y
        let sx = dx < 0 ? -1 : 1, sy = dy < 0 ? -1 : 1
        let roomX = sx > 0 ? imageWidth - 1 - a.x : a.x
        let roomY = sy > 0 ? imageHeight - 1 - a.y : a.y
        let side = max(0, min(max(abs(dx), abs(dy)), roomX, roomY))
        return (a.x + sx * side, a.y + sy * side)
    }

    /// M3, Space: how far the drag's rectangle may actually move for a requested
    /// (`dx`, `dy`): the whole rectangle stays on the image, so a request past an
    /// edge is cut to the room left (each axis on its own).
    static func clampedTranslation(of rect: LuskoPixelRect, dx: Int, dy: Int,
                                   imageWidth: Int, imageHeight: Int) -> (dx: Int, dy: Int) {
        (min(max(dx, -rect.x), max(imageWidth - rect.x - rect.width, 0)),
         min(max(dy, -rect.y), max(imageHeight - rect.y - rect.height, 0)))
    }
}
