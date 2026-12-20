// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slices M1-M2. The overlay window and its drawing (docs/lusko/MEASURE.md
// §5.1, §5.2). APP-ONLY (`Surface/` is outside the test glob). It draws what the
// pure session decided and forwards mouse events as `LuskoMeasureInput`; the
// numbers and labels come from `LuskoMeasureSession`, the geometry from
// `LuskoMeasureGeometry`, which mark the pointer is on from `LuskoMeasureHeldSet`.

import AppKit

/// One mark and the text it carries.
struct LuskoMeasureShapeRender: Equatable {
    var mark: LuskoMeasureMark
    var labels: LuskoMeasureLabels
}

/// A held mark, with what the pointer is doing to it.
struct LuskoMeasureHeldRender: Equatable {
    var id: Int
    var shape: LuskoMeasureShapeRender
    /// The pointer is on this mark (its body or its badge).
    var hovered: Bool
    /// The pointer is on this mark's delete badge: a click removes it.
    var badgeHot: Bool
}

/// What one panel should show. Built by the controller from the session.
struct LuskoMeasureRender: Equatable {
    /// The live measurement; only set for the panel of the display it is on.
    var current: LuskoMeasureShapeRender?
    /// The held marks that live on this panel's display.
    var held: [LuskoMeasureHeldRender] = []
    /// The "N held / Clear all" pill; only set on one panel.
    var pill: String?
    /// A short confirmation ("Size copied: ...").
    var banner: String?
    /// M3: guide-to-guide distances and gaps between objects on this display.
    var dimensions: [LuskoMeasureDimension] = []
    /// M3: crosshair mode, set only on the display the pointer is on.
    var crosshair: LuskoMeasurePixel?
    var appearance = LuskoMeasureAppearance.standard
    /// M4: false for an exported picture, which carries no delete badges.
    var showBadges = true
}

/// Full-screen borderless panel for one display. Never activates the app;
/// becomes key only so keys arrive.
final class LuskoMeasurePanel: OverlayPanel {
    let measureDisplay: LuskoMeasureDisplay
    let measureView: LuskoMeasureView

    init(screen: NSScreen, display: LuskoMeasureDisplay, image: CGImage, live: Bool = false) {
        self.measureDisplay = display
        let size = screen.frame.size
        measureView = LuskoMeasureView(frame: CGRect(origin: .zero, size: size), display: display)
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isReleasedWhenClosed = false
        // Live mode (M4): transparent, the real screen shows through and the view catches the mouse.
        isOpaque = !live
        backgroundColor = live ? .clear : .black
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true

        // The frozen still sits in its own view UNDER the drawing: a backing layer
        // configured before the view joins a window can lose its contents.
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        if !live {
            let imageView = NSImageView(frame: container.bounds)
            imageView.image = NSImage(cgImage: image, size: size)
            imageView.imageScaling = .scaleAxesIndependently
            imageView.autoresizingMask = [.width, .height]
            container.addSubview(imageView)
        }
        measureView.catchesMouse = live
        measureView.needsDisplay = true
        measureView.autoresizingMask = [.width, .height]
        container.addSubview(measureView)
        contentView = container
        // Painted before it is ordered front, so an opaque panel never flashes black.
        contentView?.layoutSubtreeIfNeeded()
        self.display()
    }

    override var canBecomeKey: Bool { true }

}

/// Flipped (origin top-left, points) so the maths in `LuskoMeasureGeometry.viewRect`
/// applies directly.
final class LuskoMeasureView: NSView {
    private let measureDisplay: LuskoMeasureDisplay
    var onInput: ((LuskoMeasureInput) -> Void)?
    /// Live mode: the panel is transparent, and a window pixel with no alpha at all lets the
    /// mouse through, so every pixel carries a nearly invisible veil that catches it.
    var catchesMouse = false
    /// An exported picture: lines stay one device pixel wide at the file's scale, not the display's.
    var exportScale: CGFloat?

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    private var layout = Layout()
    var render = LuskoMeasureRender() {
        didSet {
            guard render != oldValue else { return }
            let old = layout.dirty
            layout = makeLayout()
            // Only the old and new marks are redrawn, not a whole 5K view. Each piece is its
            // own rectangle: a guide or the crosshair is a thin line across the display, and
            // the union of two of those would be the whole screen.
            for rect in old + layout.dirty { setNeedsDisplay(rect.insetBy(dx: -4, dy: -4)) }
        }
    }

    init(frame: CGRect, display: LuskoMeasureDisplay) {
        self.measureDisplay = display
        super.init(frame: frame)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Input

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseMoved(with event: NSEvent) { onInput?(.pointerMoved(NSEvent.mouseLocation)) }
    override func mouseExited(with event: NSEvent) {
        // Leaving this display for another one is a move there, not a loss.
        if !NSScreen.screens.contains(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) {
            onInput?(.pointerLeft)
        }
    }

    /// The count pill is a button: a click on it clears every held mark and
    /// starts no measurement.
    private func clickedPill(_ event: NSEvent) -> Bool {
        guard let rect = layout.pill?.rect else { return false }
        guard rect.contains(convert(event.locationInWindow, from: nil)) else { return false }
        onInput?(.clearHeld)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        if clickedPill(event) { return }
        // Control-click is a secondary click.
        onInput?(.mouseDown(NSEvent.mouseLocation,
                            secondary: event.modifierFlags.contains(.control),
                            command: event.modifierFlags.contains(.command)))
    }
    override func mouseDragged(with event: NSEvent) { onInput?(.mouseDragged(NSEvent.mouseLocation)) }
    override func mouseUp(with event: NSEvent) { onInput?(.mouseUp(NSEvent.mouseLocation)) }

    override func rightMouseDown(with event: NSEvent) {
        if clickedPill(event) { return }
        onInput?(.mouseDown(NSEvent.mouseLocation, secondary: true,
                            command: event.modifierFlags.contains(.command)))
    }
    override func rightMouseDragged(with event: NSEvent) { onInput?(.mouseDragged(NSEvent.mouseLocation)) }
    override func rightMouseUp(with event: NSEvent) { onInput?(.mouseUp(NSEvent.mouseLocation)) }

    // MARK: Layout

    /// One mark's geometry, in view points.
    private struct Shape {
        var segments: [(CGPoint, CGPoint)] = []
        var box: CGRect?
        var labels: [(text: String, rect: CGRect)] = []
        var badge: CGPoint?
        var hovered = false
        var badgeHot = false
        var held = false
        var bounds: CGRect = .null
        /// M3: thin rectangles along a line that spans the display (a guide, the
        /// crosshair). Invalidated one by one, never as a union.
        var lines: [CGRect] = []
        /// M3: the crosshair draws lighter than a measurement.
        var faint = false
    }

    /// Everything one frame draws, in view points. `dirty` lists the rectangles the
    /// view must invalidate when this frame replaces another.
    private struct Layout {
        var shapes: [Shape] = []
        var banner: (text: String, rect: CGRect)?
        var pill: (text: String, rect: CGRect)?
        var dirty: [CGRect] = []
    }

    private func makeLayout() -> Layout {
        var l = Layout()
        // Held marks first, so the live measurement draws on top of them.
        for h in render.held {
            var s = makeShape(h.shape)
            s.held = true
            s.hovered = h.hovered
            s.badgeHot = h.badgeHot
            if let c = s.badge {
                let r = CGFloat(LuskoMeasureHeldSet.badgeRadiusPoints)
                s.bounds = s.bounds.union(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
            l.shapes.append(s)
        }
        // Distances and gaps (M3), then the live measurement over them.
        for d in render.dimensions { l.shapes.append(makeDimensionShape(d)) }
        if let current = render.current { l.shapes.append(makeShape(current)) }
        if let p = render.crosshair {
            let scale = measureDisplay.scale > 0 ? measureDisplay.scale : 1
            let x = (Double(p.x) + 0.5) / scale, y = (Double(p.y) + 0.5) / scale
            var s = Shape()
            s.segments = [(CGPoint(x: 0, y: y), CGPoint(x: bounds.maxX, y: y)),
                          (CGPoint(x: x, y: 0), CGPoint(x: x, y: bounds.maxY))]
            s.lines = [CGRect(x: 0, y: y - 1, width: bounds.maxX, height: 2),
                       CGRect(x: x - 1, y: 0, width: 2, height: bounds.maxY)]
            s.faint = true
            l.shapes.append(s)
        }
        for s in l.shapes {
            if !s.bounds.isNull { l.dirty.append(s.bounds) }
            l.dirty += s.lines
        }
        if let text = render.pill {
            let size = labelSize(text)
            let rect = CGRect(x: bounds.midX - size.width / 2, y: 28, width: size.width, height: size.height)
            l.pill = (text, rect)
            l.dirty.append(rect)
        }
        if let text = render.banner {
            let size = labelSize(text)
            let rect = CGRect(x: bounds.midX - size.width / 2, y: 64, width: size.width, height: size.height)
            l.banner = (text, rect)
            l.dirty.append(rect)
        }
        return l
    }

    /// A distance: a line along its direction with a cap at each end and its length
    /// on a pill beside the middle. On pixel centres, like the hover run.
    private func makeDimensionShape(_ d: LuskoMeasureDimension) -> Shape {
        var l = Shape()
        let scale = measureDisplay.scale > 0 ? measureDisplay.scale : 1
        let cap: CGFloat = 4
        let a = Double(d.from) / scale, b = Double(d.to) / scale
        let c = (Double(d.cross) + 0.5) / scale
        let size = labelSize(d.text)
        switch d.direction {
        case .horizontal:
            l.segments = [(CGPoint(x: a, y: c), CGPoint(x: b, y: c)),
                          (CGPoint(x: a, y: c - cap), CGPoint(x: a, y: c + cap)),
                          (CGPoint(x: b, y: c - cap), CGPoint(x: b, y: c + cap))]
            var y = c - size.height - 6
            if y < 4 { y = c + 6 }
            l.labels = [(d.text, CGRect(x: (a + b) / 2 - size.width / 2, y: y, width: size.width, height: size.height))]
            l.bounds = CGRect(x: a, y: c - cap, width: b - a, height: cap * 2).insetBy(dx: -cap, dy: 0)
        case .vertical:
            l.segments = [(CGPoint(x: c, y: a), CGPoint(x: c, y: b)),
                          (CGPoint(x: c - cap, y: a), CGPoint(x: c + cap, y: a)),
                          (CGPoint(x: c - cap, y: b), CGPoint(x: c + cap, y: b))]
            var x = c + 6
            if x + size.width > bounds.maxX - 4 { x = c - 6 - size.width }
            l.labels = [(d.text, CGRect(x: x, y: (a + b) / 2 - size.height / 2, width: size.width, height: size.height))]
            l.bounds = CGRect(x: c - cap, y: a, width: cap * 2, height: b - a).insetBy(dx: 0, dy: -cap)
        }
        for label in l.labels { l.bounds = l.bounds.union(label.rect) }
        return l
    }

    private func makeShape(_ item: LuskoMeasureShapeRender) -> Shape {
        var l = Shape()
        let scale = measureDisplay.scale > 0 ? measureDisplay.scale : 1
        let cap: CGFloat = 4
        let mark = item.mark
        let anchor = LuskoMeasureHeldSet.badgeCenter(of: mark, scale: scale)
        l.badge = CGPoint(x: anchor.x / scale, y: anchor.y / scale)

        switch mark.kind {
        case .guide(let g):
            // A line across the whole display on the guide's pixel column or row.
            let p = (Double(g.position) + 0.5) / scale
            switch g.axis {
            case .vertical:
                l.segments = [(CGPoint(x: p, y: 0), CGPoint(x: p, y: bounds.maxY))]
                l.lines = [CGRect(x: p - 1, y: 0, width: 2, height: bounds.maxY)]
            case .horizontal:
                l.segments = [(CGPoint(x: 0, y: p), CGPoint(x: bounds.maxX, y: p))]
                l.lines = [CGRect(x: 0, y: p - 1, width: bounds.maxX, height: 2)]
            }
        case .run(let m):
            let span = LuskoPixelRect(x: m.left.stop, y: m.up.stop,
                                      width: m.horizontalLength, height: m.verticalLength)
            let r = LuskoMeasureGeometry.viewRect(of: span, on: measureDisplay)
            // On pixel centres, so a 1-pixel line does not blur on a 2x display.
            let px = (Double(m.originX) + 0.5) / scale, py = (Double(m.originY) + 0.5) / scale
            l.segments = [
                (CGPoint(x: r.minX, y: py), CGPoint(x: r.maxX, y: py)),
                (CGPoint(x: r.minX, y: py - cap), CGPoint(x: r.minX, y: py + cap)),
                (CGPoint(x: r.maxX, y: py - cap), CGPoint(x: r.maxX, y: py + cap)),
                (CGPoint(x: px, y: r.minY), CGPoint(x: px, y: r.maxY)),
                (CGPoint(x: px - cap, y: r.minY), CGPoint(x: px + cap, y: r.minY)),
                (CGPoint(x: px - cap, y: r.maxY), CGPoint(x: px + cap, y: r.maxY)),
            ]
            l.bounds = r.insetBy(dx: -cap, dy: -cap)
            if let text = item.labels.pill {
                let size = labelSize(text)
                var origin = CGPoint(x: px + 14, y: py + 14)
                if origin.x + size.width > bounds.maxX - 4 { origin.x = px - 14 - size.width }
                if origin.y + size.height > bounds.maxY - 4 { origin.y = py - 14 - size.height }
                l.labels.append((text, CGRect(origin: origin, size: size)))
            }
        case .area(let rect), .object(let rect):
            let r = LuskoMeasureGeometry.viewRect(of: rect, on: measureDisplay)
            l.box = r
            l.bounds = r.insetBy(dx: -2, dy: -2)
            if let dims = item.labels.dimensions {
                let w = labelSize(dims.width), h = labelSize(dims.height)
                // Width above the top edge (below it when there is no room), height beside the right edge.
                var wy = r.minY - w.height - 6
                if wy < 4 { wy = r.minY + 6 }
                var hx = r.maxX + 6
                if hx + h.width > bounds.maxX - 4 { hx = r.maxX - h.width - 6 }
                l.labels.append((dims.width, CGRect(x: r.midX - w.width / 2, y: wy, width: w.width, height: w.height)))
                l.labels.append((dims.height, CGRect(x: hx, y: r.midY - h.height / 2, width: h.width, height: h.height)))
            }
        }
        for label in l.labels { l.bounds = l.bounds.union(label.rect) }
        return l
    }

    private func labelSize(_ text: String) -> CGSize {
        let s = (text as NSString).size(withAttributes: [.font: Self.labelFont])
        return CGSize(width: ceil(s.width) + 16, height: ceil(s.height) + 8)
    }

    // MARK: Drawing

    private static func nsColor(_ c: LuskoMeasureColor, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if catchesMouse {
            // Replaces what was there, so a mark that moved leaves nothing behind.
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.black.withAlphaComponent(0.02).cgColor)
            context.fill(dirtyRect)
            context.setBlendMode(.normal)
        }
        let appearance = render.appearance
        let line = Self.nsColor(appearance.line)
        let pillColor = Self.nsColor(appearance.label, alpha: 0.9)
        let textColor: NSColor = LuskoMeasureAppearance.labelTextIsLight(on: appearance.label) ? .white : .black
        let baseWidth = 1 / (exportScale ?? (measureDisplay.scale > 0 ? measureDisplay.scale : 1))
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.labelFont, .foregroundColor: textColor]

        for shape in layout.shapes {
            // A hovered held mark is drawn heavier so it is clear which one a click removes.
            let width = shape.hovered ? baseWidth * 2 : baseWidth
            context.setLineWidth(width)
            context.setStrokeColor((shape.faint ? line.withAlphaComponent(0.55) : line).cgColor)
            if let box = shape.box {
                context.setFillColor(line.withAlphaComponent(shape.hovered ? 0.18 : 0.08).cgColor)
                context.fill(box)
                context.stroke(box.insetBy(dx: width / 2, dy: width / 2))
            }
            for (a, b) in shape.segments {
                context.move(to: a)
                context.addLine(to: b)
            }
            context.strokePath()

            for label in shape.labels where label.rect.intersects(dirtyRect) {
                pillColor.setFill()
                NSBezierPath(roundedRect: label.rect, xRadius: 6, yRadius: 6).fill()
                (label.text as NSString).draw(at: CGPoint(x: label.rect.minX + 8, y: label.rect.minY + 4),
                                              withAttributes: attributes)
            }

            // The delete badge: a round x, red and larger under the pointer.
            if shape.held, render.showBadges, let c = shape.badge {
                let r = CGFloat(LuskoMeasureHeldSet.badgeRadiusPoints) * (shape.badgeHot ? 1.0 : 0.78)
                let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                (shape.badgeHot ? NSColor.systemRed : NSColor.black.withAlphaComponent(0.78)).setFill()
                NSBezierPath(ovalIn: circle).fill()
                NSColor.white.setStroke()
                let cross = NSBezierPath()
                let k = r * 0.38
                cross.move(to: CGPoint(x: c.x - k, y: c.y - k)); cross.line(to: CGPoint(x: c.x + k, y: c.y + k))
                cross.move(to: CGPoint(x: c.x - k, y: c.y + k)); cross.line(to: CGPoint(x: c.x + k, y: c.y - k))
                cross.lineWidth = 1.5
                cross.stroke()
            }
        }

        for item in [layout.pill, layout.banner] {
            guard let item, item.rect.intersects(dirtyRect) else { continue }
            pillColor.setFill()
            NSBezierPath(roundedRect: item.rect, xRadius: 6, yRadius: 6).fill()
            (item.text as NSString).draw(at: CGPoint(x: item.rect.minX + 8, y: item.rect.minY + 4),
                                         withAttributes: attributes)
        }
    }
}

/// M5: the panel that keeps held marks on screen after the interactive overlay is gone.
/// Transparent, above ordinary windows, and click-through: it takes no mouse and no keys,
/// so the apps underneath behave as if it were not there.
final class LuskoMeasureBackgroundPanel: OverlayPanel {
    let measureDisplay: LuskoMeasureDisplay
    let measureView: LuskoMeasureView

    init(screen: NSScreen, display: LuskoMeasureDisplay) {
        measureDisplay = display
        let size = screen.frame.size
        measureView = LuskoMeasureView(frame: CGRect(origin: .zero, size: size), display: display)
        super.init(contentRect: screen.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        measureView.autoresizingMask = [.width, .height]
        contentView = measureView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
