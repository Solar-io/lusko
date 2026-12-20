// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M2: the outer size of the object under the pointer (Shift), and
// the arrow-key nudge of the measuring point (docs/lusko/MEASURE.md §4.4, §5.4).
// TEST-LINKED: no AppKit.

import CoreGraphics
import Foundation

enum LuskoMeasureObject {
    /// The bounding box of the near-uniform object at `point`, in `buffer`'s
    /// pixels, or nil when there is none (see `LuskoSmartSelect.objectBounds`).
    ///
    /// The flood runs over `LuskoSmartSelect.analysisWindow` around the point
    /// (at most 2048 x 2048) and not the whole capture, so one press never
    /// floods a 5K display. The answer is shifted back into the capture's own
    /// coordinates.
    static func bounds(_ buffer: LuskoPixelBuffer, at point: (x: Int, y: Int),
                       sensitivity: Int) -> LuskoPixelRect? {
        guard let window = LuskoSmartSelect.analysisWindow(around: point, imageWidth: buffer.width,
                                                           imageHeight: buffer.height) else { return nil }
        if window.width == buffer.width, window.height == buffer.height {
            return LuskoSmartSelect.objectBounds(buffer, at: point, sensitivity: sensitivity)
        }
        guard let cropped = crop(buffer, to: window),
              let local = LuskoSmartSelect.objectBounds(cropped, at: (point.x - window.x, point.y - window.y),
                                                        sensitivity: sensitivity) else { return nil }
        return LuskoPixelRect(x: local.x + window.x, y: local.y + window.y,
                              width: local.width, height: local.height)
    }

    /// The pixels of `window` as a buffer of their own. nil when it is empty or
    /// not inside the buffer.
    static func crop(_ buffer: LuskoPixelBuffer, to window: LuskoPixelRect) -> LuskoPixelBuffer? {
        guard window.width > 0, window.height > 0, window.x >= 0, window.y >= 0,
              window.x + window.width <= buffer.width, window.y + window.height <= buffer.height else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(window.width * window.height * 4)
        for row in window.y..<(window.y + window.height) {
            let start = (row * buffer.width + window.x) * 4
            bytes.append(contentsOf: buffer.rgba[start..<(start + window.width * 4)])
        }
        return LuskoPixelBuffer(width: window.width, height: window.height, rgba: bytes)
    }

    /// Arrow keys: the pixel `step` pixels along (dx, dy) (each -1, 0 or 1),
    /// clamped to the image. The step is 1, or 10 with Shift.
    static func nudged(_ p: (x: Int, y: Int), dx: Int, dy: Int, step: Int,
                       imageWidth: Int, imageHeight: Int) -> (x: Int, y: Int) {
        (min(max(p.x + dx * step, 0), max(imageWidth - 1, 0)),
         min(max(p.y + dy * step, 0), max(imageHeight - 1, 0)))
    }
}
