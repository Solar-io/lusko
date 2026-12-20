// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. Turns the ruler's imprint marks into the editor's own
// annotations (docs/lusko/WPG-SHOTTR.md §4.4, spike S3/A5): one `.line` and one
// `.text` per dimension, existing kinds, so the editor draws, moves, recolours
// and exports them like any other mark. APP-ONLY.

import AppKit

extension ScreenshotEditorModel {
    /// Adds the marks as annotations, one undo step. Returns false, adding
    /// nothing, when the picture the inspector measured is not the editor's
    /// own base image: with a backdrop (padding) or the 1x downscale on, the
    /// exported pixels are shifted or resampled, so a measured position would
    /// land in the wrong place.
    func luskoImprint(_ marks: [LuskoImprintMark]) -> Bool {
        guard !marks.isEmpty, !showsBackdrop,
              !UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale) else { return false }
        registerUndo()
        for mark in marks {
            switch mark {
            case .line(let from, let to):
                annotations.append(ScreenshotSupport.Annotation(
                    tool: .line, points: [from, to], color: .red, stroke: .medium))
            case .text(let point, let string):
                var annotation = ScreenshotSupport.Annotation(
                    tool: .text, text: string, color: .red, stroke: .medium,
                    textSize: ScreenshotSupport.defaultTextSize)
                var rect = ScreenshotRenderer.textBounds(
                    string, at: point, textSize: ScreenshotSupport.defaultTextSize, scale: scale)
                // Centred on the line's midpoint, sitting just above it.
                rect.origin = CGPoint(x: point.x - rect.width / 2, y: point.y - rect.height - 2 * scale)
                annotation.rect = rect
                annotations.append(annotation)
            }
        }
        return true
    }
}
