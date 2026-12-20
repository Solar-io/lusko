// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25). The one object upstream's
// editor talks to for Lusko's annotation kinds: draw, hit-test, selection style.
// Every upstream `switch` over the editor's tools has a single arm that calls one
// function here, so all the behaviour is in files of ours and the seam in upstream
// stays one line wide.
//
// Geometry of every Lusko annotation lives in the annotation itself, so upstream's
// own select, move, grip-drag, crop-shift and undo code works on it unchanged. The
// three box kinds keep an `Annotation.rect` (and so get upstream's eight resize
// grips); the other three keep two `points`:
//
//   spotlight   rect                            shape      rect
//   image       rect                            curve      start, end
//   magnifier   the spot to enlarge, the lens centre
//   callout     the tip of the tail, the body's centre
//
// An annotation of a box kind that carries two points instead (an older one, or a
// test's) still draws and hits the same: `LuskoBox.corners` reads either.
//
// TEST-LINKED: compiled into the unit-test binary with ScreenshotRenderer, so the
// drawing here is tested on real pixels, in the same function the editor and the
// exporter call.

import AppKit
import CoreGraphics

enum LuskoAnnotations {
    // MARK: Reading an annotation

    static func payload(of annotation: ScreenshotSupport.Annotation) -> LuskoAnnotationPayload {
        guard let kind = annotation.tool.luskoKind else { return LuskoAnnotationPayload() }
        return (annotation.mixer ?? LuskoAnnotationPayload.defaults(for: kind)).sanitized()
    }

    static func rgb(of annotation: ScreenshotSupport.Annotation) -> LuskoMarkColor {
        payload(of: annotation).effectiveRGB(for: annotation.color)
    }

    static func cgColor(_ rgb: LuskoMarkColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
    }

    /// The two points every Lusko annotation is made of: its two points, or the
    /// opposite corners of its rectangle for the box kinds (`LuskoBox`).
    private static func ends(_ annotation: ScreenshotSupport.Annotation) -> (CGPoint, CGPoint)? {
        LuskoBox.corners(annotation)
    }

    // MARK: Selection style

    /// Which of the editor's shared controls mean something for this annotation.
    static func selectionStyle(_ annotation: ScreenshotSupport.Annotation) -> ScreenshotSupport.SelectionStyle {
        guard let kind = annotation.tool.luskoKind else {
            return ScreenshotSupport.SelectionStyle(color: nil, stroke: nil, arrowStyle: nil)
        }
        return ScreenshotSupport.SelectionStyle(color: kind.usesColor ? annotation.color : nil,
                                                stroke: kind.usesStroke ? annotation.stroke : nil,
                                                arrowStyle: nil,
                                                textSize: kind == .callout ? annotation.textSize : nil)
    }

    // MARK: Hit-testing

    /// Whether `point` is on the annotation. `tolerance` is in pixels. The inside of
    /// a shape answers only when `includeInterior`; a spotlight answers inside its
    /// lit area and never in the dimmed rest.
    static func hit(_ annotation: ScreenshotSupport.Annotation, at point: CGPoint, tolerance: CGFloat,
                    scale: CGFloat, includeInterior: Bool) -> Bool {
        guard let kind = annotation.tool.luskoKind, let (first, second) = ends(annotation),
              LuskoGeo.sane(scale), scale > 0 else { return false }
        let data = payload(of: annotation)
        switch kind {
        case .spotlight:
            return LuskoSpotlight.hits(point, from: first, to: second, tolerance: tolerance / 2)
        case .magnifier:
            return LuskoMagnifier.hits(point, target: first, lensCenter: second,
                                       radius: CGFloat(data.lensRadius) * scale, tolerance: tolerance)
        case .callout:
            guard let plan = calloutPlan(annotation, scale: scale) else { return false }
            return LuskoCallout.hits(point, plan: plan, tolerance: tolerance)
        case .curve:
            guard let distance = LuskoCurve.distance(from: point, start: first, end: second, bend: data.bend)
            else { return false }
            return distance <= tolerance + annotation.stroke.width * scale / 2
        case .shape:
            guard let box = LuskoGeo.rect(from: first, to: second) else { return false }
            return LuskoShapeGeometry.hits(point, shape: data.shape, rect: box, tolerance: tolerance,
                                           includeInterior: includeInterior)
        case .overlay:
            guard let box = LuskoGeo.rect(from: first, to: second), LuskoGeo.sane(tolerance) else { return false }
            return box.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point)
        }
    }

    // MARK: Callout sizing (drawing and hit-testing must agree)

    static func calloutMetrics(_ annotation: ScreenshotSupport.Annotation, scale: CGFloat)
        -> (textSize: CGSize, padding: CGFloat, fontSize: CGFloat)? {
        guard LuskoGeo.sane(scale), scale > 0 else { return nil }
        let size = ScreenshotSupport.sanitizedTextSize(annotation.textSize)
        let fontSize = ScreenshotRenderer.fontSize(for: size, scale: scale)
        let measured = ScreenshotRenderer.textBounds(annotation.text, at: .zero, textSize: size, scale: scale).size
        // An empty label still gets a body wide enough to see and to aim at.
        let text = CGSize(width: max(measured.width, fontSize * 3), height: measured.height)
        return (text, fontSize * 0.5, fontSize)
    }

    static func calloutPlan(_ annotation: ScreenshotSupport.Annotation, scale: CGFloat) -> LuskoCallout.Plan? {
        guard let (tip, center) = ends(annotation), let metrics = calloutMetrics(annotation, scale: scale)
        else { return nil }
        return LuskoCallout.plan(tip: tip, center: center, textSize: metrics.textSize,
                                 padding: metrics.padding, baseWidth: metrics.fontSize * 0.9)
    }

    // MARK: Drawing

    /// Draws one annotation. The context is the editor's: top-left origin, units of
    /// image pixels. `sources.image` is the capture, which a magnifier enlarges.
    static func draw(_ annotation: ScreenshotSupport.Annotation, in context: CGContext,
                     sources: ScreenshotRenderer.BlurSources, imageSize: CGSize, scale: CGFloat,
                     shadowsEnabled: Bool) {
        guard let kind = annotation.tool.luskoKind, let (first, second) = ends(annotation),
              LuskoGeo.sane(scale), scale > 0 else { return }
        let data = payload(of: annotation)
        let color = data.effectiveRGB(for: annotation.color)
        let width = annotation.stroke.width * scale
        context.saveGState()
        defer { context.restoreGState() }
        switch kind {
        case .spotlight:
            drawSpotlight(data, first, second, in: context, imageSize: imageSize)
        case .magnifier:
            drawMagnifier(data, color, first, second, width: width, in: context, sources: sources,
                          imageSize: imageSize, scale: scale, shadowsEnabled: shadowsEnabled)
        case .callout:
            drawCallout(annotation, data, color, in: context, scale: scale, shadowsEnabled: shadowsEnabled)
        case .curve:
            drawCurve(data, color, first, second, width: width, in: context, scale: scale,
                      shadowsEnabled: shadowsEnabled)
        case .shape:
            drawShape(data, color, first, second, width: width, in: context, scale: scale,
                      shadowsEnabled: shadowsEnabled)
        case .overlay:
            drawOverlay(data, first, second, in: context)
        }
    }

    private static func shadow(_ context: CGContext, scale: CGFloat, enabled: Bool) {
        guard enabled else { return }
        context.setShadow(offset: CGSize(width: 0, height: -1 * scale), blur: 3 * scale,
                          color: CGColor(gray: 0, alpha: 0.38))
    }

    private static func path(for shape: LuskoShape, in rect: CGRect) -> CGPath {
        switch shape {
        case .rectangle: return CGPath(rect: rect, transform: nil)
        case .rounded:
            let radius = LuskoSpotlight.corner(of: rect, shape: .rounded)
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .oval: return CGPath(ellipseIn: rect, transform: nil)
        }
    }

    private static func polylinePath(_ points: [CGPoint], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        if closed { path.closeSubpath() }
        return path
    }

    // Spotlight: everything outside the lit area goes dark.
    private static func drawSpotlight(_ data: LuskoAnnotationPayload, _ first: CGPoint, _ second: CGPoint,
                                      in context: CGContext, imageSize: CGSize) {
        guard let hole = LuskoSpotlight.hole(from: first, to: second, imageSize: imageSize) else { return }
        let outer = CGMutablePath()
        outer.addRect(CGRect(origin: .zero, size: imageSize))
        outer.addPath(path(for: data.shape, in: hole))
        context.addPath(outer)
        context.setFillColor(CGColor(gray: 0, alpha: CGFloat(data.dim)))
        context.fillPath(using: .evenOdd)
    }

    // Magnifier: the spot, enlarged in a lens, joined to it by a leader.
    private static func drawMagnifier(_ data: LuskoAnnotationPayload, _ color: LuskoMarkColor,
                                      _ target: CGPoint, _ lensCenter: CGPoint, width: CGFloat,
                                      in context: CGContext, sources: ScreenshotRenderer.BlurSources,
                                      imageSize: CGSize, scale: CGFloat, shadowsEnabled: Bool) {
        guard let plan = LuskoMagnifier.plan(target: target, lensCenter: lensCenter,
                                             radius: CGFloat(data.lensRadius) * scale, zoom: data.zoom,
                                             imageSize: imageSize) else { return }
        let lensPath = path(for: data.shape == .rectangle ? .rounded : data.shape, in: plan.lens)
        let line = cgColor(color)
        // The enlarged picture, clipped to the lens.
        if let image = sources.image,
           let pixels = LuskoMagnifier.pixelRect(of: plan.source, imageSize: imageSize),
           let crop = image.cropping(to: pixels) {
            let factor = plan.lens.width / plan.source.width
            let destination = CGRect(x: plan.lens.minX + (pixels.minX - plan.source.minX) * factor,
                                     y: plan.lens.minY + (pixels.minY - plan.source.minY) * factor,
                                     width: pixels.width * factor, height: pixels.height * factor)
            context.saveGState()
            context.addPath(lensPath)
            context.clip()
            context.interpolationQuality = .high
            // CGContext.draw expects an unflipped space, so flip around the picture.
            context.translateBy(x: 0, y: destination.minY + destination.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(crop, in: destination)
            context.restoreGState()
        }
        // The spot being enlarged, and the leader to the lens.
        context.saveGState()
        shadow(context, scale: scale, enabled: shadowsEnabled)
        context.setStrokeColor(line)
        context.setLineWidth(max(1 * scale, width / 2))
        context.addRect(plan.source)
        context.strokePath()
        if let from = plan.leaderFrom, let to = plan.leaderTo {
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        }
        // The lens rim.
        context.setLineWidth(width)
        context.addPath(lensPath)
        context.strokePath()
        context.restoreGState()
    }

    // Callout: a label with a tail that points at something.
    private static func drawCallout(_ annotation: ScreenshotSupport.Annotation, _ data: LuskoAnnotationPayload,
                                    _ color: LuskoMarkColor, in context: CGContext, scale: CGFloat,
                                    shadowsEnabled: Bool) {
        guard let plan = calloutPlan(annotation, scale: scale),
              let metrics = calloutMetrics(annotation, scale: scale) else { return }
        let fill = CGFloat(data.fillOpacity)
        if fill > 0 {
            context.saveGState()
            shadow(context, scale: scale, enabled: shadowsEnabled)
            context.setFillColor(cgColor(color, alpha: fill))
            context.addPath(CGPath(roundedRect: plan.body, cornerWidth: plan.corner,
                                   cornerHeight: plan.corner, transform: nil))
            if let tail = plan.tail {
                context.addPath(polylinePath(tail, closed: true))
            }
            context.fillPath()
            context.restoreGState()
        }
        guard !annotation.text.isEmpty else { return }
        // On a solid body the text takes black or white, whichever reads; on a
        // faint or absent one it takes the colour itself, like a plain label.
        let textColor: NSColor
        if fill >= 0.6 {
            textColor = color.luminance > 0.45
                ? NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1) : .white
        } else {
            textColor = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: metrics.fontSize, weight: .semibold),
            .foregroundColor: textColor,
        ]
        let measured = annotation.text.size(withAttributes: attributes)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        annotation.text.draw(at: CGPoint(x: plan.body.midX - measured.width / 2,
                                         y: plan.body.midY - measured.height / 2),
                             withAttributes: attributes)
        NSGraphicsContext.current = previous
    }

    // Curved arrow: a quadratic shaft and filled heads.
    private static func drawCurve(_ data: LuskoAnnotationPayload, _ color: LuskoMarkColor,
                                  _ start: CGPoint, _ end: CGPoint, width: CGFloat,
                                  in context: CGContext, scale: CGFloat, shadowsEnabled: Bool) {
        guard let plan = LuskoCurve.plan(start: start, end: end, bend: data.bend, strokeWidth: width,
                                         heads: data.heads) else { return }
        let line = cgColor(color)
        shadow(context, scale: scale, enabled: shadowsEnabled)
        context.setStrokeColor(line)
        context.setFillColor(line)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let shaft = CGMutablePath()
        if data.handDrawn {
            let steps = LuskoCurve.segments
            let curve = (0...steps).map {
                LuskoCurve.point(at: CGFloat($0) / CGFloat(steps), start: plan.shaftStart,
                                 control: plan.control, end: plan.shaftEnd)
            }
            shaft.addPath(polylinePath(LuskoHandDrawn.jittered(curve, seed: data.seed,
                                                               amplitude: max(0.6 * scale, width * 0.3)),
                                       closed: false))
        } else {
            shaft.move(to: plan.shaftStart)
            shaft.addQuadCurve(to: plan.shaftEnd, control: plan.control)
        }
        context.addPath(shaft)
        context.strokePath()
        for head in [plan.endHead, plan.startHead] where head.count == 3 {
            context.addPath(polylinePath(head, closed: true))
            context.fillPath()
        }
    }

    // Shape: an outline with an optional fill, straight or hand-drawn.
    private static func drawShape(_ data: LuskoAnnotationPayload, _ color: LuskoMarkColor,
                                  _ first: CGPoint, _ second: CGPoint, width: CGFloat,
                                  in context: CGContext, scale: CGFloat, shadowsEnabled: Bool) {
        guard let box = LuskoGeo.rect(from: first, to: second), box.width >= 1, box.height >= 1 else { return }
        let outline: CGPath
        if data.handDrawn {
            let amplitude = max(0.8 * scale, width * 0.45)
            let points = data.shape == .oval
                ? LuskoHandDrawn.ovalOutline(box, seed: data.seed, amplitude: amplitude)
                : LuskoHandDrawn.rectOutline(box, seed: data.seed, amplitude: amplitude,
                                             step: max(28 * scale, 4))
            outline = polylinePath(points, closed: false)
        } else {
            outline = path(for: data.shape, in: box)
        }
        if data.fillOpacity > 0 {
            context.saveGState()
            context.setFillColor(cgColor(color, alpha: CGFloat(data.fillOpacity)))
            // The fill follows the plain outline: a hand-drawn one only wobbles the line.
            context.addPath(data.handDrawn ? path(for: data.shape, in: box) : outline)
            context.fillPath()
            context.restoreGState()
        }
        if data.strokeOpacity > 0 {
            context.saveGState()
            shadow(context, scale: scale, enabled: shadowsEnabled)
            context.setStrokeColor(cgColor(color, alpha: CGFloat(data.strokeOpacity)))
            context.setLineWidth(width)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.addPath(outline)
            context.strokePath()
            context.restoreGState()
        }
    }

    // Overlay: a picture placed over the capture.
    private static func drawOverlay(_ data: LuskoAnnotationPayload, _ first: CGPoint, _ second: CGPoint,
                                    in context: CGContext) {
        guard let picture = data.image?.image, let box = LuskoGeo.rect(from: first, to: second),
              let target = LuskoOverlayGeometry.fit(imageSize: CGSize(width: picture.width,
                                                                       height: picture.height), in: box)
        else { return }
        context.setAlpha(CGFloat(data.imageOpacity))
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: target.minY + target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: target)
    }
}
