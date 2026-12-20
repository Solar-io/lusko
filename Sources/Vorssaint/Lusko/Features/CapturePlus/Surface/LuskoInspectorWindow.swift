// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slices G2 and G3. The inspector window over one capture
// (docs/lusko/WPG-SHOTTR.md §4.4). APP-ONLY: it forwards events to the pure
// `LuskoInspectorState` (colour), `LuskoRulerState` (ruler, guides) and
// `LuskoViewport` (zoom, pan) and executes the effect that returns. Every
// decision (key meaning, what a copy writes, which pixel a point is, where an
// edge is) is tested there.
//
// Reached from the control beside Send in the editor, the thumbnail and the
// history rows (`LuskoSendControl`), and from the screen-ruler hotkey
// (`LuskoRulerHotkeyDriver`), so the window adds no upstream marker.

import AppKit
import SwiftUI

/// The state one inspector window shares between its canvas and its readouts.
@MainActor
final class LuskoInspectorModel: ObservableObject {
    let image: CGImage
    let buffer: LuskoPixelBuffer
    @Published var state: LuskoInspectorState
    @Published var ruler: LuskoRulerState
    /// The drag anchor while a selection is being made.
    var anchor: (x: Int, y: Int)?
    /// Asked to close the window (Esc with nothing to clear).
    var close: () -> Void = {}
    /// Set by the canvas: runs a zoom command on its viewport.
    var zoom: (LuskoZoomKey) -> Void = { _ in }
    /// Hands imprint marks to the editor this inspector was opened from; returns
    /// false when it cannot take them. nil when opened from the thumbnail,
    /// the history or the hotkey, where there is no editor.
    let imprint: (([LuskoImprintMark]) -> Bool)?

    init(image: CGImage, buffer: LuskoPixelBuffer, scale: Double, startWithRuler: Bool,
         imprint: (([LuskoImprintMark]) -> Bool)?) {
        self.image = image
        self.buffer = buffer
        self.imprint = imprint
        let defaults = UserDefaults.standard
        let upstream = ColorCopyFormat.sanitized(defaults.string(forKey: DefaultsKey.colorPickerFormat) ?? "hex")
        state = LuskoInspectorState(format: LuskoColorFormat(upstream: upstream),
                                    bareHex: defaults.bool(forKey: DefaultsKey.colorPickerBareHex))
        var ruler = LuskoRulerDefaults.state(scale: scale)
        ruler.enabled = startWithRuler
        self.ruler = ruler
    }

    func apply(_ key: LuskoInspectorKey) {
        // Esc clears the selection, then the guides, then closes.
        if key == .clearSelection, state.selection == nil, !ruler.guides.isEmpty {
            ruler.guides = []
            return
        }
        let effect = state.apply(key, in: buffer)
        switch effect {
        case .redraw:
            break
        case .copy(let text, let what):
            copy(text, what: what)
        case .nothing:
            if key == .clearSelection { close() } else { NSSound.beep() }
        }
    }

    func apply(_ key: LuskoRulerKey) {
        let effect = ruler.apply(key, buffer: buffer, pointer: state.pointer, selection: state.selection)
        LuskoRulerDefaults.save(ruler)
        switch effect {
        case .redraw:
            break
        case .copy(let text, let what):
            copy(text, what: what)
        case .imprint(let marks):
            if let imprint {
                let ok = imprint(marks)
                QuickToolHUD.show(icon: "ruler", message: ok ? LuskoRulerStrings.imprinted : LuskoRulerStrings.imprintRefused)
            } else {
                QuickToolHUD.show(icon: "ruler", message: LuskoRulerStrings.imprintNeedsEditor)
            }
        case .nothing:
            NSSound.beep()
        }
    }

    /// Adds the guides to the editor's picture as lines (matrix E14).
    func imprintGuides() {
        guard !ruler.guides.isEmpty else {
            NSSound.beep()
            return
        }
        guard let imprint else {
            QuickToolHUD.show(icon: "ruler", message: LuskoRulerStrings.imprintNeedsEditor)
            return
        }
        let marks = LuskoImprint.guideMarks(ruler.guides, imageWidth: buffer.width, imageHeight: buffer.height)
        let ok = !marks.isEmpty && imprint(marks)
        QuickToolHUD.show(icon: "ruler", message: ok ? LuskoRulerStrings.imprinted : LuskoRulerStrings.imprintRefused)
    }

    /// Copies a readout the user clicked.
    func copy(_ text: String, what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        QuickToolHUD.show(icon: "eyedropper", message: LuskoCapturePlusStrings.copied(what, text))
    }

    private struct MeasureKey: Equatable {
        let x: Int?
        let y: Int?
        let selection: LuskoPixelRect?
        let sensitivity: Int
        let outerSize: Bool
        let enabled: Bool
    }
    private var cachedKey: MeasureKey?
    private var cachedMeasure: LuskoMeasure?

    /// What the ruler reports right now. The canvas and the sidebar both ask on
    /// every redraw, and a Shift flood can touch a whole 5K capture, so the
    /// answer is kept until the pointer, the selection or a setting changes.
    var measure: LuskoMeasure? {
        let key = MeasureKey(x: state.pointer?.x, y: state.pointer?.y, selection: state.selection,
                             sensitivity: ruler.sensitivity, outerSize: ruler.outerSize, enabled: ruler.enabled)
        if key == cachedKey { return cachedMeasure }
        let value = ruler.current(buffer: buffer, pointer: state.pointer, selection: state.selection)
        cachedKey = key
        cachedMeasure = value
        return value
    }
}

// MARK: Window

@MainActor
final class LuskoInspectorWindowController: NSObject, NSWindowDelegate {
    private static var open: [ObjectIdentifier: LuskoInspectorWindowController] = [:]

    private let window: NSWindow
    private let model: LuskoInspectorModel

    /// Copies the capture into an sRGB buffer off the main thread, then opens a
    /// window. Beeps when the image cannot be read. `scale` is the capture's
    /// pixels per point; `imprint` is the editor's way to take measurement
    /// marks, when there is one.
    static func open(image: CGImage, scale: CGFloat = 1, startWithRuler: Bool = false,
                     imprint: (([LuskoImprintMark]) -> Bool)? = nil) {
        Task.detached(priority: .userInitiated) {
            let buffer = LuskoPixelBuffer(image: image)
            await MainActor.run {
                guard let buffer else {
                    NSSound.beep()
                    return
                }
                let controller = LuskoInspectorWindowController(
                    image: image, buffer: buffer, scale: Double(scale),
                    startWithRuler: startWithRuler, imprint: imprint)
                open[ObjectIdentifier(controller.window)] = controller
                controller.show()
            }
        }
    }

    private init(image: CGImage, buffer: LuskoPixelBuffer, scale: Double, startWithRuler: Bool,
                 imprint: (([LuskoImprintMark]) -> Bool)?) {
        model = LuskoInspectorModel(image: image, buffer: buffer, scale: scale,
                                    startWithRuler: startWithRuler, imprint: imprint)
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let canvasWidth = min(max(720, 520 * aspect), 1100)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: canvasWidth + 300, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = LuskoCapturePlusStrings.inspectorTitle
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 640, height: 380)
        window.contentView = NSHostingView(rootView: LuskoInspectorView(model: model))
        window.center()
        model.close = { [weak window] in window?.close() }
    }

    private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        LuskoInspectorWindowController.open[ObjectIdentifier(window)] = nil
    }
}

// MARK: Canvas (AppKit: events and pixels)

final class LuskoInspectorCanvas: NSView {
    var model: LuskoInspectorModel? {
        didSet {
            guard let model, oldValue == nil else { return }
            model.zoom = { [weak self] key in self?.zoom(key) }
        }
    }

    private var viewport: LuskoViewport?
    private var spaceHeld = false
    private var zHeld = false
    private var isPanning = false
    private var didDrag = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// The viewport, created on first use and kept in step with the view size.
    private func currentViewport() -> LuskoViewport? {
        guard let model, bounds.width > 0, bounds.height > 0 else { return nil }
        var v = viewport ?? LuskoViewport(viewWidth: bounds.width, viewHeight: bounds.height,
                                          imageWidth: model.buffer.width, imageHeight: model.buffer.height)
        v.resize(viewWidth: bounds.width, viewHeight: bounds.height)
        viewport = v
        return v
    }

    private func change(_ edit: (inout LuskoViewport) -> Void) {
        guard var v = currentViewport() else { return }
        edit(&v)
        viewport = v
        needsDisplay = true
    }

    private func zoom(_ key: LuskoZoomKey) {
        let selection = model?.state.selection
        let center = (x: Double(bounds.width / 2), y: Double(bounds.height / 2))
        change { v in
            switch key {
            case .fit: v.fit()
            case .actualSize: v.actualSize(around: center)
            case .fitSelection:
                if let selection { v.zoom(toFit: selection) } else { NSSound.beep() }
            case .zoomIn: v.zoom(by: LuskoZoomKey.step, around: center)
            case .zoomOut: v.zoom(by: 1 / LuskoZoomKey.step, around: center)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let g = currentViewport(), let context = NSGraphicsContext.current?.cgContext else { return }
        LuskoTheme.windowNS.setFill()
        bounds.fill()
        let w = Double(model.buffer.width) * g.scale, h = Double(model.buffer.height) * g.scale
        context.saveGState()
        context.clip(to: bounds)
        // Flipped view: draw the image upright inside a flipped context.
        context.interpolationQuality = g.scale >= 2 ? .none : .high
        context.translateBy(x: g.originX, y: g.originY + h)
        context.scaleBy(x: 1, y: -1)
        context.draw(model.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        context.restoreGState()

        let state = model.state
        if let area = state.selection {
            let r = g.viewRect(of: area)
            let rect = NSRect(x: r.x, y: r.y, width: r.width, height: r.height)
            LuskoTheme.accentNS.withAlphaComponent(0.18).setFill()
            rect.fill()
            LuskoTheme.accentNS.setStroke()
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.stroke()
        }
        drawGuides(model.ruler.guides, g)
        if let p = state.pointer {
            drawPointer(p, g)
            if model.ruler.enabled { drawRuler(model, g) }
            if g.scale < 6 { drawLoupe(model, p, g) }
        }
        if !g.isFit { drawBadge("\(Int((g.scale * 100).rounded()))%") }
    }

    private func drawPointer(_ p: (x: Int, y: Int), _ g: LuskoViewport) {
        let r = g.viewRect(of: LuskoPixelRect(x: p.x, y: p.y, width: 1, height: 1))
        let side = max(r.width, 6)
        let rect = NSRect(x: r.x + r.width / 2 - side / 2, y: r.y + r.height / 2 - side / 2, width: side, height: side)
        NSColor.white.setStroke()
        let outer = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        outer.lineWidth = 1
        outer.stroke()
        NSColor.black.setStroke()
        let inner = NSBezierPath(rect: rect)
        inner.lineWidth = 1
        inner.stroke()
    }

    private func drawGuides(_ guides: [LuskoGuide], _ g: LuskoViewport) {
        NSColor.systemTeal.setStroke()
        for guide in guides {
            let path = NSBezierPath()
            switch guide.axis {
            case .vertical:
                let x = (g.viewX(ofPixelEdge: Double(guide.position)) + 0.5).rounded(.down) + 0.5
                path.move(to: NSPoint(x: x, y: 0))
                path.line(to: NSPoint(x: x, y: bounds.height))
            case .horizontal:
                let y = (g.viewY(ofPixelEdge: Double(guide.position)) + 0.5).rounded(.down) + 0.5
                path.move(to: NSPoint(x: 0, y: y))
                path.line(to: NSPoint(x: bounds.width, y: y))
            }
            path.lineWidth = 1
            path.stroke()
        }
    }

    private func drawRuler(_ model: LuskoInspectorModel, _ g: LuskoViewport) {
        guard let measure = model.measure else { return }
        let ruler = model.ruler
        NSColor.systemRed.setStroke()
        switch measure {
        case .axes(let m):
            let cx = g.viewX(ofPixelEdge: Double(m.originX) + 0.5), cy = g.viewY(ofPixelEdge: Double(m.originY) + 0.5)
            let x0 = g.viewX(ofPixelEdge: Double(m.left.stop)), x1 = g.viewX(ofPixelEdge: Double(m.right.stop + 1))
            let y0 = g.viewY(ofPixelEdge: Double(m.up.stop)), y1 = g.viewY(ofPixelEdge: Double(m.down.stop + 1))
            line(from: NSPoint(x: x0, y: cy), to: NSPoint(x: x1, y: cy))
            line(from: NSPoint(x: cx, y: y0), to: NSPoint(x: cx, y: y1))
            for x in [x0, x1] { line(from: NSPoint(x: x, y: cy - 5), to: NSPoint(x: x, y: cy + 5)) }
            for y in [y0, y1] { line(from: NSPoint(x: cx - 5, y: y), to: NSPoint(x: cx + 5, y: y)) }
            drawLabel(LuskoRulerUnitMath.text(pixels: m.horizontalLength, scale: ruler.scale, units: ruler.units),
                      at: NSPoint(x: (x0 + x1) / 2, y: cy - 14))
            drawLabel(LuskoRulerUnitMath.text(pixels: m.verticalLength, scale: ruler.scale, units: ruler.units),
                      at: NSPoint(x: cx + 30, y: (y0 + y1) / 2))
        case .region(let r):
            drawBox(r.bounds, g, ruler)
        case .area(let r):
            drawBox(r, g, ruler)
        }
    }

    private func drawBox(_ r: LuskoPixelRect, _ g: LuskoViewport, _ ruler: LuskoRulerState) {
        let v = g.viewRect(of: r)
        let rect = NSRect(x: v.x, y: v.y, width: v.width, height: v.height)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        path.stroke()
        drawLabel(LuskoRulerUnitMath.sizeText(width: r.width, height: r.height, scale: ruler.scale, units: ruler.units),
                  at: NSPoint(x: rect.midX, y: rect.minY - 12))
    }

    private func line(from a: NSPoint, to b: NSPoint) {
        let path = NSBezierPath()
        path.move(to: a)
        path.line(to: b)
        path.lineWidth = 1
        path.stroke()
    }

    private func drawLabel(_ text: String, at point: NSPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        origin.x = min(max(origin.x, 4), max(4, bounds.width - size.width - 4))
        origin.y = min(max(origin.y, 4), max(4, bounds.height - size.height - 4))
        let pill = NSRect(origin: origin, size: size).insetBy(dx: -5, dy: -2)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }

    private func drawBadge(_ text: String) {
        drawLabel(text, at: NSPoint(x: 28, y: bounds.height - 14))
    }

    /// A magnified copy of the pixels around the pointer, beside it.
    private func drawLoupe(_ model: LuskoInspectorModel, _ p: (x: Int, y: Int), _ g: LuskoViewport) {
        let radius = 5
        guard let src = LuskoLoupe.sourceRect(centerX: p.x, centerY: p.y, radius: radius,
                                              imageWidth: model.buffer.width, imageHeight: model.buffer.height),
              let crop = model.image.cropping(to: CGRect(x: src.x, y: src.y, width: src.width, height: src.height)),
              let context = NSGraphicsContext.current?.cgContext else { return }
        let cell = 10.0
        let side = Double(2 * radius + 1) * cell
        let anchor = g.viewRect(of: LuskoPixelRect(x: p.x, y: p.y, width: 1, height: 1))
        var x = anchor.x + anchor.width + 18, y = anchor.y + anchor.height + 18
        if x + side > bounds.width - 4 { x = anchor.x - 18 - side }
        if y + side > bounds.height - 4 { y = anchor.y - 18 - side }
        x = max(4, x)
        y = max(4, y)
        let box = CGRect(x: x, y: y, width: Double(src.width) * cell, height: Double(src.height) * cell)
        context.saveGState()
        context.interpolationQuality = .none
        context.translateBy(x: box.minX, y: box.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(crop, in: CGRect(x: 0, y: 0, width: box.width, height: box.height))
        context.restoreGState()
        NSColor.black.setStroke()
        NSBezierPath(rect: box.insetBy(dx: -0.5, dy: -0.5)).stroke()
        let centre = CGRect(x: box.minX + Double(p.x - src.x) * cell, y: box.minY + Double(p.y - src.y) * cell,
                            width: cell, height: cell)
        NSColor.white.setStroke()
        NSBezierPath(rect: centre.insetBy(dx: -1, dy: -1)).stroke()
        NSColor.black.setStroke()
        NSBezierPath(rect: centre).stroke()
    }

    // MARK: Mouse

    private func viewPoint(_ event: NSEvent) -> (x: Double, y: Double) {
        let p = convert(event.locationInWindow, from: nil)
        return (Double(p.x), Double(p.y))
    }

    private func pixel(for event: NSEvent) -> (x: Int, y: Int)? {
        let p = viewPoint(event)
        return currentViewport()?.pixel(atX: p.x, y: p.y)
    }

    private func trackShift(_ flags: NSEvent.ModifierFlags) {
        guard let model else { return }
        let shift = flags.contains(.shift)
        if model.ruler.outerSize != shift { model.ruler.outerSize = shift }
    }

    override func flagsChanged(with event: NSEvent) {
        trackShift(event.modifierFlags)
        super.flagsChanged(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        trackShift(event.modifierFlags)
        guard let model, let px = pixel(for: event) else { return }
        model.state.pointer = px
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        didDrag = false
        if zHeld {
            let p = viewPoint(event)
            change { $0.toggleZoom(around: p) }
            return
        }
        if spaceHeld {
            isPanning = true
            return
        }
        isPanning = false
        guard let model, let px = pixel(for: event) else { return }
        model.anchor = px
        model.state.pointer = px
        model.state.selection = nil
    }

    override func mouseDragged(with event: NSEvent) {
        if isPanning {
            change { $0.pan(dx: Double(event.deltaX), dy: Double(event.deltaY)) }
            return
        }
        guard let model, let anchor = model.anchor, let px = pixel(for: event) else { return }
        didDrag = true
        trackShift(event.modifierFlags)
        model.state.pointer = px
        model.state.selection = LuskoPixelRect(from: anchor, to: px)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            model?.anchor = nil
            isPanning = false
        }
        // A click (no drag) with the ruler on imprints what it shows.
        guard let model, model.anchor != nil, !didDrag, !isPanning, model.ruler.enabled else { return }
        model.apply(LuskoRulerKey.imprint)
    }

    override func rightMouseDown(with event: NSEvent) { isPanning = true }
    override func rightMouseDragged(with event: NSEvent) {
        change { $0.pan(dx: Double(event.deltaX), dy: Double(event.deltaY)) }
    }
    override func rightMouseUp(with event: NSEvent) { isPanning = false }

    override func scrollWheel(with event: NSEvent) {
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 8
        change { $0.pan(dx: Double(event.scrollingDeltaX * scale), dy: Double(event.scrollingDeltaY * scale)) }
    }

    override func magnify(with event: NSEvent) {
        let p = viewPoint(event)
        change { $0.zoom(by: 1 + Double(event.magnification), around: p) }
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        guard let model else { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        let command = event.modifierFlags.contains(.command)
        let control = event.modifierFlags.contains(.control)
        let arrows: [UInt16: (Int, Int)] = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)]
        if let d = arrows[event.keyCode] {
            model.state.nudge(dx: d.0, dy: d.1, step: shift ? 10 : 1, in: model.buffer)
            return
        }
        let characters = event.charactersIgnoringModifiers ?? ""
        if event.keyCode == 49 {  // space: hold to drag-pan
            spaceHeld = true
            return
        }
        if characters == "z" || characters == "Z", !command, !control, !option {  // hold, then click, to zoom
            zHeld = true
            return
        }
        if let key = LuskoRulerKey(characters: characters, option: option, command: command, control: control) {
            model.apply(key)
            return
        }
        guard !command, !control, !option,
              let key = LuskoInspectorKey(characters: characters, shift: shift) else {
            return super.keyDown(with: event)
        }
        model.apply(key)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceHeld = false }
        if event.charactersIgnoringModifiers?.lowercased() == "z" { zHeld = false }
        super.keyUp(with: event)
    }

    // Command-1, -0, -2 and -plus/-minus are zoom. Tab can be consumed by the
    // key-view loop before keyDown in some contexts.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let key = LuskoZoomKey(characters: event.charactersIgnoringModifiers ?? "",
                                     command: event.modifierFlags.contains(.command)) else { return false }
        zoom(key)
        return true
    }
}

struct LuskoInspectorCanvasView: NSViewRepresentable {
    @ObservedObject var model: LuskoInspectorModel

    func makeNSView(context: Context) -> LuskoInspectorCanvas {
        let view = LuskoInspectorCanvas()
        view.model = model
        return view
    }

    func updateNSView(_ view: LuskoInspectorCanvas, context: Context) {
        view.model = model
        // SwiftUI calls this on every published change of the model.
        view.needsDisplay = true
    }
}

// MARK: Readouts (SwiftUI)

struct LuskoInspectorView: View {
    @ObservedObject var model: LuskoInspectorModel

    var body: some View {
        HStack(spacing: 0) {
            LuskoInspectorCanvasView(model: model)
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            sidebar
                .frame(width: 290)
        }
    }

    private var sidebar: some View {
        let state = model.state
        let buffer = model.buffer
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                rulerSection
                Divider()
                Picker(LuskoCapturePlusStrings.copyFormat, selection: Binding(
                    get: { model.state.format }, set: { model.state.format = $0 })) {
                    ForEach(LuskoColorFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if let p = state.pointer {
                    Text("x \(p.x)  y \(p.y)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                section(LuskoCapturePlusStrings.underPointer, color: state.pixelColor(buffer))
                section(LuskoCapturePlusStrings.textColour, color: state.textColor(buffer))
                if state.selection != nil {
                    section(LuskoCapturePlusStrings.averageColour, color: state.averageColor(buffer))
                } else {
                    Text(LuskoCapturePlusStrings.noSelection).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(LuskoCapturePlusStrings.linearAverage, isOn: Binding(
                    get: { model.state.averageSpace == .linear },
                    set: { model.state.averageSpace = $0 ? .linear : .srgb }))
                    .font(.caption)

                Divider()
                contrast(state)
                Divider()
                Text(LuskoCapturePlusStrings.keyHelp).font(.caption2).foregroundStyle(.secondary)
                Text(LuskoRulerStrings.keyHelp).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(14)
        }
    }

    // MARK: Ruler

    private var rulerSection: some View {
        let ruler = model.ruler
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(LuskoRulerStrings.rulerToggle, isOn: Binding(
                get: { model.ruler.enabled }, set: { model.ruler.enabled = $0 }))
                .font(.headline)
            if ruler.enabled {
                Picker("", selection: Binding(
                    get: { model.ruler.units },
                    set: { model.ruler.units = $0; LuskoRulerDefaults.save(model.ruler) })) {
                    Text(LuskoRulerStrings.logicalUnits).tag(LuskoRulerUnits.logical)
                    Text(LuskoRulerStrings.physicalUnits).tag(LuskoRulerUnits.physical)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(LuskoRulerStrings.scaleNote(ruler.scale)).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(LuskoRulerStrings.sensitivity).font(.caption)
                    Slider(value: Binding(
                        get: { Double(model.ruler.sensitivity) },
                        set: {
                            model.ruler.sensitivity = LuskoRulerSensitivity.clamped(Int($0.rounded()))
                            LuskoRulerDefaults.save(model.ruler)
                        }), in: 0...100)
                    Text("\(ruler.sensitivity)").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing)
                }
                if let measure = model.measure {
                    Text(ruler.sizeText(measure)).font(.title3.monospacedDigit())
                    ForEach(LuskoRulerReadout.lines(for: measure, scale: ruler.scale, units: ruler.units), id: \.self) { line in
                        Text(line).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } else {
                    Text(LuskoRulerStrings.pointAtSomething).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(LuskoRulerStrings.copyMeasurement) { model.apply(LuskoRulerKey.copyMeasurement) }
                    Button(LuskoRulerStrings.imprintButton) { model.apply(LuskoRulerKey.imprint) }
                        .disabled(model.imprint == nil)
                }
                .controlSize(.small)
                if !ruler.guides.isEmpty {
                    Text(LuskoRulerStrings.guideCount(ruler.guides.count)).font(.caption).foregroundStyle(.secondary)
                    Button(LuskoRulerStrings.imprintGuidesButton) { model.imprintGuides() }
                        .controlSize(.small)
                        .disabled(model.imprint == nil)
                }
            }
            HStack {
                Button(LuskoRulerStrings.zoomFit) { model.zoom(.fit) }
                Button(LuskoRulerStrings.zoomActual) { model.zoom(.actualSize) }
                Button(LuskoRulerStrings.zoomSelection) { model.zoom(.fitSelection) }
                    .disabled(model.state.selection == nil)
            }
            .controlSize(.small)
        }
    }

    private func swatch(_ c: LuskoRGB?) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(c.map { Color(.sRGB, red: $0.r, green: $0.g, blue: $0.b) } ?? Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(LuskoTheme.line))
            .frame(width: 34, height: 34)
    }

    private func section(_ title: String, color: LuskoRGB?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 10) {
                swatch(color)
                if let c = color {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(LuskoColorFormat.allCases) { f in
                            Button {
                                model.state.format = f
                                model.copy(f.string(c, bareHex: model.state.bareHex), what: title)
                            } label: {
                                Text(f.string(c, bareHex: model.state.bareHex))
                                    .font(.system(.caption, design: .monospaced))
                                    .fontWeight(f == model.state.format ? .semibold : .regular)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func contrast(_ state: LuskoInspectorState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LuskoCapturePlusStrings.contrastHeader).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                VStack { swatch(state.foreground); Text(LuskoCapturePlusStrings.foreground).font(.caption2) }
                VStack { swatch(state.background); Text(LuskoCapturePlusStrings.background).font(.caption2) }
                Button("Swap") { model.apply(.swap) }.controlSize(.small)
            }
            if let grade = state.contrast {
                Text(LuskoColorMath.ratioText(grade.ratio)).font(.title3.monospacedDigit())
                HStack(spacing: 6) {
                    badge("AA", grade.aa)
                    badge("AA large", grade.aaLarge)
                    badge("AAA", grade.aaa)
                    badge("AAA large", grade.aaaLarge)
                }
                Button("Copy result") { model.apply(.copyContrast) }.controlSize(.small)
            } else {
                Text(LuskoCapturePlusStrings.notSet).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Set foreground (F)") { model.apply(.setForeground) }
                Button("Set background (B)") { model.apply(.setBackground) }
            }
            .controlSize(.small)
        }
    }

    private func badge(_ title: String, _ pass: Bool) -> some View {
        Text(title)
            .font(.caption2)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(pass ? Color.green.opacity(0.25) : Color.red.opacity(0.25)))
            .accessibilityLabel("\(title) \(pass ? "pass" : "fail")")
    }
}
