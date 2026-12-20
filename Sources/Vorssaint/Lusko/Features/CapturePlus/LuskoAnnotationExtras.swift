// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 extras (docs/lusko/WPG-SHOTTR.md section 25.6): the pure logic behind
// the six things G8 first left to the owner: snapping while drawing, dragging the
// bend of a curved arrow, digit keys for a spotlight's darkness, Command-click to
// reverse an arrow, hand-drawn text, and eight grips for the rectangle kinds. Each
// upstream edit is one line that calls into the app-only half
// (`Live/LuskoAnnotationExtrasLive.swift`), which calls the functions here.
//
// TEST-LINKED: CoreGraphics and AppKit text only. A point, size or seed that is not
// usable gives "no change" (nil, false, empty), never a trap.

import AppKit
import CoreGraphics
import Foundation

// MARK: - The kinds that keep a rectangle

extension LuskoAnnotationKind {
    /// Spotlight, shape and image overlay are boxes: they keep `Annotation.rect`, so
    /// upstream's own eight resize grips, move and crop-shift work on them. The other
    /// three are two-point marks (a tip and a tail, a spot and a lens, a start and
    /// an end) and keep `points`.
    var keepsRect: Bool {
        switch self {
        case .spotlight, .shape, .overlay: return true
        case .magnifier, .callout, .curve: return false
        }
    }
}

enum LuskoBox {
    /// The two opposite corners of an annotation of ours, wherever it keeps them: its
    /// two points, or (for the box kinds) its rectangle. Nil when it has neither.
    static func corners(_ annotation: ScreenshotSupport.Annotation) -> (CGPoint, CGPoint)? {
        if annotation.points.count >= 2 { return (annotation.points[0], annotation.points[1]) }
        guard annotation.tool.luskoKind?.keepsRect == true, LuskoGeo.sane(annotation.rect) else { return nil }
        return (CGPoint(x: annotation.rect.minX, y: annotation.rect.minY),
                CGPoint(x: annotation.rect.maxX, y: annotation.rect.maxY))
    }
}

// MARK: - Snapping while drawing

enum LuskoSnapPolicy {
    /// Tools whose pointer position is snapped: everything that draws a line or a
    /// box. Not select, crop, text, stickers or counters, which place or pick.
    static func snaps(_ tool: ScreenshotSupport.Tool) -> Bool {
        switch tool {
        case .arrow, .line, .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight,
             .luskoSpotlight, .luskoMagnifier, .luskoCallout, .luskoCurve, .luskoShape, .luskoOverlay:
            return true
        case .select, .crop, .text, .sticker, .counter, .freehand, .expandCanvas, .image:
            return false
        }
    }

    /// The point to use for a pointer at `point` when drawing with `tool`, and the
    /// guide lines it landed on. `holdingOption` turns snapping off for a moment.
    static func snapped(_ point: CGPoint, tool: ScreenshotSupport.Tool, imageSize: CGSize,
                        annotations: [ScreenshotSupport.Annotation], excluding: UUID?,
                        zoom: CGFloat, holdingOption: Bool) -> LuskoSnap.Result {
        let unchanged = LuskoSnap.Result(point: point, guideX: nil, guideY: nil)
        guard !holdingOption, snaps(tool), let threshold = LuskoSnap.threshold(zoom: zoom) else { return unchanged }
        let lines = LuskoSnap.lines(imageSize: imageSize, annotations: annotations, excluding: excluding)
        return LuskoSnap.snap(point, to: lines, threshold: threshold) ?? unchanged
    }
}

// MARK: - The bend grip of a curved arrow

enum LuskoBendGrip {
    /// Where the grip sits: the middle of the arc, which is also the point the
    /// drawn curve passes through, so the grip is always on the line.
    static func handle(start: CGPoint, end: CGPoint, bend: Double) -> CGPoint? {
        guard let control = LuskoCurve.control(start: start, end: end, bend: bend) else { return nil }
        return LuskoCurve.point(at: 0.5, start: start, control: control, end: end)
    }

    /// The bend that puts the middle of the arc under `point`: twice the sideways
    /// distance from the chord's middle (the control point is twice as far out as
    /// the arc's middle), as a share of the chord, clamped to -1...1. Nil for an
    /// arrow with no length or a point that is not usable.
    static func bend(dragging point: CGPoint, start: CGPoint, end: CGPoint) -> Double? {
        guard LuskoGeo.sane(point), LuskoGeo.sane(start), LuskoGeo.sane(end) else { return nil }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1e-6 else { return nil }
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        // (dy, -dx) / length is the unit normal to the left of travel, as in
        // `LuskoCurve.control`.
        let sideways = ((point.x - mid.x) * dy - (point.y - mid.y) * dx) / length
        let raw = Double(2 * sideways / length)
        guard raw.isFinite else { return nil }
        return min(max(raw, -1), 1)
    }

    /// Whether a press at `point` picks up the grip of `annotation`: it is a curved
    /// arrow, the press is within `tolerance` of the grip, and it is NOT within
    /// `tolerance` of either end (the ends win, so a nearly straight short arrow
    /// can still be stretched).
    static func grabs(_ point: CGPoint, annotation: ScreenshotSupport.Annotation, tolerance: CGFloat) -> Bool {
        guard annotation.tool == .luskoCurve, annotation.points.count >= 2,
              LuskoGeo.sane(point), LuskoGeo.sane(tolerance), tolerance > 0 else { return false }
        let start = annotation.points[0]
        let end = annotation.points[1]
        guard let grip = handle(start: start, end: end, bend: LuskoAnnotations.payload(of: annotation).bend)
        else { return false }
        if LuskoGeo.distance(point, start) < tolerance || LuskoGeo.distance(point, end) < tolerance { return false }
        return LuskoGeo.distance(point, grip) < tolerance
    }
}

// MARK: - Command-click reverses an arrow

enum LuskoArrowReverse {
    /// The annotation with its two ends swapped, so the head is at the other end.
    /// A curved arrow also flips its bend, because swapping the ends turns "the left
    /// of travel" round and the arc would otherwise jump to the other side. Nil for
    /// anything that is not an upstream arrow or a curved arrow with two ends.
    static func reversed(_ annotation: ScreenshotSupport.Annotation) -> ScreenshotSupport.Annotation? {
        guard annotation.tool == .arrow || annotation.tool == .luskoCurve,
              annotation.points.count == 2 else { return nil }
        var result = annotation
        result.points = [annotation.points[1], annotation.points[0]]
        if annotation.tool == .luskoCurve {
            var payload = LuskoAnnotations.payload(of: annotation)
            payload.bend = -payload.bend
            result.mixer = payload.sanitized()
        }
        return result
    }
}

// MARK: - Digit keys set a spotlight's darkness

enum LuskoDarknessKey {
    /// The darkness a digit key stands for: 1 is 10 percent, 9 is 90 percent. Nil for
    /// 0, anything else, or no digit.
    static func dim(forDigit digit: Int?) -> Double? {
        guard let digit, (1...9).contains(digit) else { return nil }
        return Double(digit) / 10
    }
}

// MARK: - Hand-drawn text

enum LuskoHandText {
    /// How far one letter strays: sideways, up or down (in units of the font size),
    /// and its tilt in radians.
    struct Stray: Equatable {
        var dx: CGFloat
        var dy: CGFloat
        var angle: CGFloat
    }

    static let maxCharacters = 2000
    static let maxDy: CGFloat = 0.06
    static let maxDx: CGFloat = 0.02
    static let maxAngle: CGFloat = 0.07

    /// One stray per character, the same for the same seed on every machine.
    static func strays(count: Int, seed: UInt64) -> [Stray] {
        guard count > 0, count <= maxCharacters else { return [] }
        var generator = LuskoHandDrawn.Generator(seed: seed)
        return (0..<count).map { _ in
            Stray(dx: generator.signed() * maxDx, dy: generator.signed() * maxDy,
                  angle: generator.signed() * maxAngle)
        }
    }

    /// Whether this annotation is a text mark set to the hand-drawn look.
    static func applies(to annotation: ScreenshotSupport.Annotation) -> Bool {
        annotation.tool == .text && annotation.mixer?.handDrawn == true
    }

    /// Draws a text annotation letter by letter, each a little off the line and
    /// tilted. The box (`annotation.rect`) is the plain text's, so selecting and
    /// editing are unchanged; the strays are far smaller than a letter. Returns
    /// false when it does not apply (the caller then draws plain text).
    @discardableResult
    static func draw(_ annotation: ScreenshotSupport.Annotation, in context: CGContext,
                     font: NSFont, attributes: [NSAttributedString.Key: Any]) -> Bool {
        guard applies(to: annotation), !annotation.text.isEmpty,
              annotation.text.count <= maxCharacters,
              LuskoGeo.sane(annotation.rect) else { return false }
        let seed = annotation.mixer?.seed ?? 1
        let characters = Array(annotation.text)
        let strays = strays(count: characters.count, seed: seed)
        guard strays.count == characters.count else { return false }
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let origin = CGPoint(x: annotation.rect.minX + 2, y: annotation.rect.minY)
        var line = 0
        var typed = ""
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        for (index, character) in characters.enumerated() {
            if character.isNewline {
                line += 1
                typed = ""
                continue
            }
            let glyph = String(character)
            let width = glyph.size(withAttributes: attributes).width
            // The letter's place: the width of what came before it on its line.
            let advance = typed.isEmpty ? 0 : typed.size(withAttributes: attributes).width
            let stray = strays[index]
            let size = font.pointSize
            let center = CGPoint(x: origin.x + advance + width / 2 + stray.dx * size,
                                 y: origin.y + CGFloat(line) * lineHeight + lineHeight / 2 + stray.dy * size)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: stray.angle)
            glyph.draw(at: CGPoint(x: -width / 2, y: -lineHeight / 2), withAttributes: attributes)
            context.restoreGState()
            typed.append(character)
        }
        return true
    }
}

// MARK: - Chrome: the bend grip and the snap guides

enum LuskoAnnotationChrome {
    private static let blue = CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.9)
    private static let magenta = CGColor(srgbRed: 1, green: 0.1, blue: 0.75, alpha: 0.95)

    /// The round grip in the middle of a selected curved arrow's arc. Filled white
    /// inside a blue ring, a little larger than the end dots so it reads as a
    /// different control.
    static func drawBendGrip(at point: CGPoint, in context: CGContext, scale: CGFloat) {
        guard LuskoGeo.sane(point), LuskoGeo.sane(scale), scale > 0 else { return }
        let radius = 5 * scale
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [])
        context.setLineWidth(1.5 * scale)
        context.setStrokeColor(blue)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: rect)
        context.strokeEllipse(in: rect)
        context.restoreGState()
    }

    /// The thin lines a point snapped onto, across the whole picture.
    static func drawGuides(x: CGFloat?, y: CGFloat?, imageSize: CGSize, in context: CGContext, scale: CGFloat) {
        guard LuskoGeo.sane(imageSize), LuskoGeo.sane(scale), scale > 0 else { return }
        context.saveGState()
        context.setStrokeColor(magenta)
        context.setLineWidth(1 * scale)
        context.setLineDash(phase: 0, lengths: [])
        if let x, LuskoGeo.sane(x) {
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: imageSize.height))
            context.strokePath()
        }
        if let y, LuskoGeo.sane(y) {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: imageSize.width, y: y))
            context.strokePath()
        }
        context.restoreGState()
    }
}
