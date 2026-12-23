// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's moving of marks about: restyle one, copy it, nudge it, place a picture on top and resize it with its shape
// kept. TEST-LINKED and PURE. Points are image pixels from the top left.

import CoreGraphics
import Foundation

enum LuskoEditFileArrange {
    typealias Mark = ScreenshotSupport.Annotation

    static func moved(_ mark: Mark, by delta: CGPoint) -> Mark {
        var moved = mark
        moved.rect = mark.rect.offsetBy(dx: delta.x, dy: delta.y)
        moved.points = mark.points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) }
        return moved
    }

    /// The marks with a copy of `id` on top, a little down and right of it, and the copy's id. Nil for no such mark.
    static func duplicated(_ marks: [Mark], _ id: UUID, offset: CGFloat) -> (marks: [Mark], id: UUID)? {
        guard let mark = marks.first(where: { $0.id == id }) else { return nil }
        var copy = Mark(tool: mark.tool, rect: mark.rect, points: mark.points, text: mark.text, color: mark.color,
                        stroke: mark.stroke, textSize: mark.textSize, blurLevel: mark.blurLevel, blurStyle: mark.blurStyle,
                        blurTextOnly: mark.blurTextOnly, arrowStyle: mark.arrowStyle, scribbleSeed: mark.scribbleSeed,
                        number: mark.number, imageAsset: mark.imageAsset, renderReferenceSize: mark.renderReferenceSize,
                        fillColor: mark.fillColor, fillOpacity: mark.fillOpacity, look: mark.look)
        copy.mixer = mark.mixer
        copy = moved(copy, by: CGPoint(x: offset, y: offset))
        return (ScreenshotSupport.renumberingCounters(marks + [copy]), copy.id)
    }

    /// Changes the look of `mark`, keeping only what its kind can show, and measures its text again.
    static func restyled(_ mark: Mark, scale: CGFloat, _ change: (inout Mark, inout LuskoMarkLook) -> Void) -> Mark {
        var next = mark
        var look = mark.look ?? LuskoMarkLook()
        change(&next, &look)
        next.look = look.kept(for: next.tool)
        if next.tool == .text, !next.text.isEmpty {
            next.rect = ScreenshotRenderer.textBounds(next.text, at: next.rect.origin, textSize: next.textSize,
                                                      scale: scale, look: next.look)
        }
        return next
    }

    /// Where a picture of `size` goes when it is laid on one of `canvas`: at most 60 percent of it either way, never
    /// larger than itself, centred on `point` (the middle without one) and kept inside.
    static func placed(_ size: CGSize, on canvas: CGSize, at point: CGPoint? = nil, share: CGFloat = 0.6) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let factor = min(1, canvas.width * share / size.width, canvas.height * share / size.height)
        let fitted = CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
        let centre = point ?? CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        return CGRect(x: min(max(centre.x - fitted.width / 2, 0), max(canvas.width - fitted.width, 0)).rounded(),
                      y: min(max(centre.y - fitted.height / 2, 0), max(canvas.height - fitted.height, 0)).rounded(),
                      width: fitted.width, height: fitted.height)
    }

    /// A picture dragged by a grip, keeping its shape. A side grip acts as the corner next to it.
    static func resized(_ rect: CGRect, handle: ScreenshotSupport.Handle, to point: CGPoint) -> CGRect {
        switch handle {
        case .right: return ScreenshotCanvasSupport.resizedImageRect(rect, handle: .bottomRight, point: CGPoint(x: point.x, y: rect.minY))
        case .left: return ScreenshotCanvasSupport.resizedImageRect(rect, handle: .bottomLeft, point: CGPoint(x: point.x, y: rect.minY))
        case .bottom: return ScreenshotCanvasSupport.resizedImageRect(rect, handle: .bottomRight, point: CGPoint(x: rect.minX, y: point.y))
        case .top: return ScreenshotCanvasSupport.resizedImageRect(rect, handle: .topRight, point: CGPoint(x: rect.minX, y: point.y))
        default: return ScreenshotCanvasSupport.resizedImageRect(rect, handle: handle, point: point)
        }
    }
}
