// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where the mouse jiggler moves the pointer: one point away, never off the display. Moved here from Keep Awake.

import Foundation

enum LuskoJigglerGeometry {
    /// A point one pixel from `original`, kept two pixels inside `bounds`: right first, then left, down, up.
    /// Nil when the display is too small to move in.
    static func target(from original: CGPoint, in bounds: CGRect) -> CGPoint? {
        // Too small to keep two pixels in from every edge and still move (`insetBy` would answer a null rect).
        guard bounds.width > 4, bounds.height > 4 else { return nil }
        let safe = bounds.insetBy(dx: 2, dy: 2)
        let x = min(max(original.x, safe.minX), safe.maxX)
        let y = min(max(original.y, safe.minY), safe.maxY)
        if x + 1 <= safe.maxX { return CGPoint(x: x + 1, y: y) }
        if x - 1 >= safe.minX { return CGPoint(x: x - 1, y: y) }
        if y + 1 <= safe.maxY { return CGPoint(x: x, y: y + 1) }
        if y - 1 >= safe.minY { return CGPoint(x: x, y: y - 1) }
        return nil
    }
}
