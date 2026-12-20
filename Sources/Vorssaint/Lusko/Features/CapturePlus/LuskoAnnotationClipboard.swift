// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25, matrix E15): copy and paste
// of annotations, within a capture and from one capture to another. The copy lives
// in memory only (an annotation is a value, so there is nothing to serialise and
// nothing that could leave the app); the pure half below decides where a pasted
// copy lands.
//
// TEST-LINKED: no AppKit.

import CoreGraphics
import Foundation

enum LuskoAnnotationBox {
    /// The rectangle an annotation occupies: every point it has, or its rect when
    /// it has none (text, stickers, boxes). A counter is the point it sits on.
    /// Nil when nothing is finite.
    static func bounds(of annotation: ScreenshotSupport.Annotation) -> CGRect? {
        var corners: [CGPoint] = annotation.points
        if annotation.points.isEmpty {
            corners.append(CGPoint(x: annotation.rect.minX, y: annotation.rect.minY))
            corners.append(CGPoint(x: annotation.rect.maxX, y: annotation.rect.maxY))
        }
        guard !corners.isEmpty, corners.allSatisfy({ LuskoGeo.sane($0) }) else { return nil }
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

enum LuskoAnnotationClipboard {
    /// What can be copied. A blur area reads samples the editor keeps per level,
    /// which only the editor can make, so it is left out (the editor's own
    /// duplicate handles it); a crop or select marker is not an annotation.
    static func canCopy(_ annotation: ScreenshotSupport.Annotation) -> Bool {
        switch annotation.tool {
        case .pixelate, .select, .crop: return false
        default: return true
        }
    }

    /// How far each further paste of the same copy steps, in points at 1x.
    static let stepPoints: CGFloat = 16

    /// A copy of `annotation` ready to add to a capture of `imageSize`, copied from
    /// a capture whose scale was `sourceScale`. Geometry is scaled by the ratio of
    /// the two scales (a copy from a Retina capture into a 1x one keeps its look),
    /// moved by `step` cascade steps so a paste never hides its original, and slid
    /// back inside the picture without changing its size. It has a new identity.
    /// Nil for something that cannot be copied or whose numbers are not finite.
    static func pasted(_ annotation: ScreenshotSupport.Annotation, sourceScale: CGFloat,
                       targetScale: CGFloat, step: Int, imageSize: CGSize) -> ScreenshotSupport.Annotation? {
        guard canCopy(annotation), LuskoGeo.sane(imageSize), imageSize.width >= 1, imageSize.height >= 1,
              let box = LuskoAnnotationBox.bounds(of: annotation) else { return nil }
        var factor: CGFloat = 1
        if sourceScale.isFinite, targetScale.isFinite, sourceScale > 0, targetScale > 0 {
            factor = targetScale / sourceScale
        }
        let cascade = stepPoints * max(targetScale.isFinite ? targetScale : 1, 1) * CGFloat(max(0, min(step, 50)))
        let scaledBox = CGRect(x: box.minX * factor, y: box.minY * factor,
                               width: box.width * factor, height: box.height * factor)
        // Where the scaled box would land, then the slide that brings it inside.
        var dx = cascade
        var dy = cascade
        let slideX = slide(low: scaledBox.minX + dx, high: scaledBox.maxX + dx, limit: imageSize.width)
        let slideY = slide(low: scaledBox.minY + dy, high: scaledBox.maxY + dy, limit: imageSize.height)
        dx += slideX
        dy += slideY
        var copy = ScreenshotSupport.Annotation(
            id: UUID(), tool: annotation.tool,
            rect: moved(annotation.rect, factor: factor, dx: dx, dy: dy),
            points: annotation.points.map { CGPoint(x: $0.x * factor + dx, y: $0.y * factor + dy) },
            text: annotation.text, color: annotation.color, stroke: annotation.stroke,
            textSize: annotation.textSize, blurLevel: annotation.blurLevel,
            blurStyle: annotation.blurStyle, blurTextOnly: annotation.blurTextOnly,
            arrowStyle: annotation.arrowStyle, scribbleSeed: annotation.scribbleSeed,
            number: annotation.number,
            fillColor: annotation.fillColor, fillOpacity: annotation.fillOpacity)
        copy.mixer = annotation.mixer
        return copy
    }

    private static func moved(_ rect: CGRect, factor: CGFloat, dx: CGFloat, dy: CGFloat) -> CGRect {
        CGRect(x: rect.minX * factor + dx, y: rect.minY * factor + dy,
               width: rect.width * factor, height: rect.height * factor)
    }

    /// The shift that brings the span `low...high` inside `0...limit`; a span longer
    /// than the limit is lined up with the start.
    static func slide(low: CGFloat, high: CGFloat, limit: CGFloat) -> CGFloat {
        if high - low >= limit { return -low }
        if low < 0 { return -low }
        if high > limit { return limit - high }
        return 0
    }

    // MARK: The copy itself (one per process, main thread only)

    private(set) static var copied: (annotation: ScreenshotSupport.Annotation, scale: CGFloat)?
    private(set) static var pastes = 0

    static var hasCopy: Bool { copied != nil }

    /// Remembers `annotation`; false for something that cannot be copied.
    @discardableResult
    static func copy(_ annotation: ScreenshotSupport.Annotation, scale: CGFloat) -> Bool {
        guard canCopy(annotation) else { return false }
        copied = (annotation, scale)
        pastes = 0
        return true
    }

    /// The next paste of the remembered copy, or nil when there is none or it does
    /// not fit. Each call steps the cascade.
    static func nextPaste(targetScale: CGFloat, imageSize: CGSize) -> ScreenshotSupport.Annotation? {
        guard let copied else { return nil }
        pastes += 1
        return pasted(copied.annotation, sourceScale: copied.scale, targetScale: targetScale,
                      step: pastes, imageSize: imageSize)
    }

    static func clear() {
        copied = nil
        pastes = 0
    }
}
