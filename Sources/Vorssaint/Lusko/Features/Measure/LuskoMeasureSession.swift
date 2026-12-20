// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: the pure session state machine (docs/lusko/MEASURE.md §4.5,
// §5.3). TEST-LINKED: no AppKit. `Live/LuskoMeasureController` turns every
// event into an `Input`, calls `handle`, and executes the returned effect; it
// decides nothing itself.
//
// Points arrive GLOBAL (Cocoa screen coordinates) and are resolved here, so the
// rule "a drag never leaves the display it started on" is a tested property of
// this file and not of the window code.

import CoreGraphics
import Foundation

/// A pixel on one display's capture, origin top-left.
struct LuskoMeasurePixel: Equatable {
    let displayID: UInt32
    let x: Int
    let y: Int
}

/// What the overlay is showing as "the" measurement.
struct LuskoMeasureMark: Equatable {
    enum Kind: Equatable {
        /// Hover: edge-to-edge along both axes from the pointer pixel.
        case run(LuskoRulerMeasurement)
        /// A dragged (and maybe snapped) rectangle, inclusive pixels.
        case area(LuskoPixelRect)
        /// M2, Shift: the outer box of the object under the pointer.
        case object(LuskoPixelRect)
        /// M3: a guide line across the whole display, held like any other mark.
        case guide(LuskoGuide)
    }

    let displayID: UInt32
    let kind: Kind

    /// Width and height in the display's capture pixels.
    var size: (width: Int, height: Int) {
        switch kind {
        case .run(let m): return (m.horizontalLength, m.verticalLength)
        case .area(let r), .object(let r): return (r.width, r.height)
        case .guide: return (0, 0)
        }
    }

    /// True when a hover scan ran into the edge of the display.
    var reachedScreenEdge: Bool {
        guard case .run(let m) = kind else { return false }
        return m.left.hitImageEdge || m.right.hitImageEdge || m.up.hitImageEdge || m.down.hitImageEdge
    }
}

/// The width and height texts drawn around a dragged area.
struct LuskoMeasureDimensions: Equatable {
    let width: String
    let height: String
}

enum LuskoMeasureInput {
    case pointerMoved(CGPoint)
    case pointerLeft
    /// `secondary` is the right button or Control-left.
    case mouseDown(CGPoint, secondary: Bool, command: Bool)
    case mouseDragged(CGPoint)
    case mouseUp(CGPoint)
    case flagsChanged(command: Bool, shift: Bool = false)
    /// M3: Space went down or up. Only a drag in progress listens.
    case space(down: Bool)
    /// `characters` is `charactersIgnoringModifiers`.
    case key(characters: String, command: Bool, option: Bool, control: Bool)
    case escape
    /// The off-main snap trim for `raw` finished.
    case snapResolved(displayID: UInt32, raw: LuskoPixelRect, snapped: LuskoPixelRect)
    /// M2: Delete removes the held mark under the pointer; Option-Delete clears all.
    case delete(option: Bool)
    /// M2: an arrow key. `dx`/`dy` are -1, 0 or 1 (y grows downward, as in pixels).
    case arrow(dx: Int, dy: Int, shift: Bool)
    /// M2: the count pill was clicked.
    case clearHeld
    /// M2: the off-main object flood for the pixel (`x`, `y`) finished.
    case objectResolved(displayID: UInt32, x: Int, y: Int, sensitivity: Int, bounds: LuskoPixelRect?)
    /// M4, live mode: a display was photographed again, so what was learned from the old
    /// picture (the Shift object) is stale.
    case contentRefreshed
}

enum LuskoMeasureEffect: Equatable {
    case nothing
    case redraw
    /// Redraw, and write units and sensitivity back to the preferences.
    case persist
    case close
    case copy(String)
    /// Redraw, and trim `rect` on the display's buffer off the main thread; the
    /// answer comes back as `.snapResolved`. Latest request wins.
    case snapRequest(displayID: UInt32, rect: LuskoPixelRect)
    /// Redraw, and flood the object at this pixel off the main thread; the answer
    /// comes back as `.objectResolved`. Latest request wins.
    case objectRequest(displayID: UInt32, x: Int, y: Int)
    /// M4: draw these marks over the display's picture and send the result to `action`.
    case export(LuskoMeasureSaveAction, displayID: UInt32, marks: [LuskoMeasureMark])
    /// M4: a short message on the overlay (there was nothing to export).
    case flash(String)
    /// M5: the held marks stay on screen as a click-through overlay and this session ends.
    case background
}

/// What a mark says about itself: a pill for a hover run, a width and a height
/// for a box.
struct LuskoMeasureLabels: Equatable {
    var pill: String?
    var dimensions: LuskoMeasureDimensions?
}

struct LuskoMeasureSession: Equatable {
    /// A press that ends within this many points of where it began is a click,
    /// not a drag.
    static let clickSlop = 2.0

    struct Drag: Equatable {
        let displayID: UInt32
        let startGlobal: CGPoint
        /// Var since M3: Space slides the whole rectangle, start corner included.
        var start: (x: Int, y: Int)
        var current: (x: Int, y: Int)
        /// M3: where the pointer's pixel was at the last move, so Space knows how far
        /// the pointer travelled (the rectangle's own corners no longer follow it).
        var pointerPixel: (x: Int, y: Int)
        let secondary: Bool
        /// Sticky: once the pointer has left the click slop it is a drag.
        var exceeded = false
        /// The snapped rect for the CURRENT raw drag, once the trim answered.
        var snapped: LuskoPixelRect?
        /// M2: what was on screen when the button went down. A press that turns
        /// out to be a click holds exactly this.
        var clickMark: LuskoMeasureMark?
        /// M2: the area that was left on screen when this press began. It is held
        /// when the press becomes a drag that completes, and put back if Esc
        /// cancels the drag.
        var carried: Committed?

        static func == (a: Drag, b: Drag) -> Bool {
            a.displayID == b.displayID && a.startGlobal == b.startGlobal
                && a.start == b.start && a.current == b.current && a.pointerPixel == b.pointerPixel
                && a.secondary == b.secondary
                && a.exceeded == b.exceeded && a.snapped == b.snapped
                && a.clickMark == b.clickMark && a.carried == b.carried
        }
    }

    /// M2: the object flood asked for at one pixel, and its answer once it lands.
    struct ObjectProbe: Equatable {
        let pixel: LuskoMeasurePixel
        let sensitivity: Int
        var resolved = false
        var bounds: LuskoPixelRect?
    }

    /// An area left on screen after the button came up, until Esc or the next press.
    struct Committed: Equatable {
        let displayID: UInt32
        let raw: LuskoPixelRect
        var shown: LuskoPixelRect
    }

    var displays: [LuskoMeasureDisplay]
    var units: LuskoRulerUnits
    var sensitivity: Int
    private(set) var commandHeld = false
    private(set) var pointer: LuskoMeasurePixel?
    private(set) var drag: Drag?
    private(set) var committed: Committed?
    /// M2: marks held on screen (many at once, across displays).
    private(set) var held = LuskoMeasureHeldSet()
    private(set) var shiftHeld = false
    /// M3: Space is down during a drag, so the pointer slides the rectangle.
    private(set) var spaceHeld = false
    /// M3: X toggles full-width and full-height lines through the pointer.
    private(set) var crosshair = false
    private(set) var object: ObjectProbe?
    /// M2: labels read `20` instead of `20 pt` when false. Copied text keeps its unit.
    var showUnits: Bool
    /// M5: false switches the B key off (settings).
    var backgroundEnabled = true

    init(displays: [LuskoMeasureDisplay], units: LuskoRulerUnits = .logical,
         sensitivity: Int = LuskoRulerSensitivity.default, showUnits: Bool = true) {
        self.displays = displays
        self.units = units
        self.sensitivity = LuskoRulerSensitivity.clamped(sensitivity)
        self.showUnits = showUnits
    }

    // MARK: What is on screen

    func display(id: UInt32) -> LuskoMeasureDisplay? { displays.first { $0.id == id } }

    /// The raw rectangle of the drag in progress. With Shift down (M3) it is the
    /// square the drag makes.
    func rawRect(of d: Drag) -> LuskoPixelRect? {
        guard let display = display(id: d.displayID) else { return nil }
        let end = shiftHeld
            ? LuskoMeasureSnap.squared(from: d.start, to: d.current,
                                       imageWidth: display.pixelWidth, imageHeight: display.pixelHeight)
            : d.current
        return LuskoMeasureSnap.dragRect(from: d.start, to: end,
                                         imageWidth: display.pixelWidth, imageHeight: display.pixelHeight)
    }

    func snapMode(of d: Drag) -> LuskoMeasureSnapMode {
        LuskoMeasureSnap.mode(commandHeld: commandHeld, secondaryButton: d.secondary, square: shiftHeld)
    }

    /// A dragged rectangle wins, then an area left on screen, then (with Shift
    /// down, once its flood has answered) the object under the pointer, then the
    /// hover run. nil when there is nothing to show.
    func currentMark(buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureMark? {
        if let d = drag, d.exceeded, let raw = rawRect(of: d) {
            return LuskoMeasureMark(displayID: d.displayID, kind: .area(d.snapped ?? raw))
        }
        if let c = committed {
            return LuskoMeasureMark(displayID: c.displayID, kind: .area(c.shown))
        }
        if shiftHeld, let o = object, o.resolved, o.pixel == pointer, o.sensitivity == sensitivity,
           let bounds = o.bounds {
            return LuskoMeasureMark(displayID: o.pixel.displayID, kind: .object(bounds))
        }
        guard let p = pointer, let b = buffer(p.displayID),
              let run = LuskoRuler.measure(b, x: p.x, y: p.y, sensitivity: sensitivity) else { return nil }
        return LuskoMeasureMark(displayID: p.displayID, kind: .run(run))
    }

    /// `20 × 10 pt`, in the units and at the scale of the display the mark is on.
    func copyText(for mark: LuskoMeasureMark) -> String {
        let scale = display(id: mark.displayID)?.scale ?? 1
        let s = mark.size
        return LuskoRulerUnitMath.sizeText(width: s.width, height: s.height, scale: scale, units: units)
    }

    /// The text beside the lines: the size, with a note when a hover scan ran
    /// into the edge of the display.
    func labelText(for mark: LuskoMeasureMark) -> String {
        let size = showUnits ? copyText(for: mark) : LuskoMeasureAppearance.withoutUnit(copyText(for: mark), units: units)
        return size + (mark.reachedScreenEdge ? " " + LuskoMeasureStrings.screenEdge : "")
    }

    /// The two texts an area carries: its width (drawn above it) and its height
    /// (drawn beside it), in the units and at the scale of its display.
    func dimensionLabels(for mark: LuskoMeasureMark) -> LuskoMeasureDimensions {
        let scale = display(id: mark.displayID)?.scale ?? 1
        let s = mark.size
        func text(_ pixels: Int) -> String {
            let full = LuskoRulerUnitMath.text(pixels: pixels, scale: scale, units: units)
            return showUnits ? full : LuskoMeasureAppearance.withoutUnit(full, units: units)
        }
        return LuskoMeasureDimensions(width: text(s.width), height: text(s.height))
    }

    /// Whatever text `mark` carries: a pill for a hover run, a width and a height
    /// for a box (an area or an object).
    func labels(for mark: LuskoMeasureMark) -> LuskoMeasureLabels {
        switch mark.kind {
        case .run: return LuskoMeasureLabels(pill: labelText(for: mark), dimensions: nil)
        case .area, .object: return LuskoMeasureLabels(pill: nil, dimensions: dimensionLabels(for: mark))
        case .guide: return LuskoMeasureLabels(pill: nil, dimensions: nil)
        }
    }

    // MARK: Restored and background marks (M5)

    /// Starts the session with marks that were kept in the background or saved by the
    /// previous session. They are held like any other (deletable, clearable, undoable).
    /// Returns how many were taken.
    @discardableResult
    mutating func seed(_ marks: [LuskoMeasureMark]) -> Int {
        var taken = 0
        for mark in marks where display(id: mark.displayID) != nil {
            if held.add(mark) != nil { taken += 1 }
        }
        return taken
    }

    // MARK: Guides and gaps (M3)

    /// The guides held on one display.
    func guides(on displayID: UInt32) -> [LuskoGuide] {
        held.items.compactMap { item in
            guard item.mark.displayID == displayID, case .guide(let g) = item.mark.kind else { return nil }
            return g
        }
    }

    /// The box the gaps are measured FROM: the area or object on screen, else the
    /// held box the pointer is on. nil when neither is a box.
    private func gapReference(buffer: (UInt32) -> LuskoPixelBuffer?) -> (displayID: UInt32, rect: LuskoPixelRect, heldID: Int?)? {
        if let mark = currentMark(buffer: buffer) {
            switch mark.kind {
            case .area(let r), .object(let r): return (mark.displayID, r, nil)
            case .run, .guide: break
            }
        }
        guard let target = heldTarget(),
              let item = held.items.first(where: { $0.id == target.id }) else { return nil }
        switch item.mark.kind {
        case .area(let r), .object(let r): return (item.mark.displayID, r, item.id)
        case .run, .guide: return nil
        }
    }

    /// Every distance to draw on one display: guide to guide and to the display
    /// edges, and the gaps from the reference box to the nearest box or guide it
    /// faces in each direction. Labels are in the session's units and the display's scale.
    func dimensions(on displayID: UInt32, buffer: (UInt32) -> LuskoPixelBuffer?) -> [LuskoMeasureDimension] {
        guard let display = display(id: displayID) else { return [] }
        let there = guides(on: displayID)
        var out: [LuskoMeasureDimension] = []
        if !there.isEmpty {
            // Drawn on the pointer's row and column when it is on this display, else mid-display.
            let p = pointer?.displayID == displayID ? pointer : nil
            out += LuskoMeasureGuides.spans(of: there, imageWidth: display.pixelWidth, imageHeight: display.pixelHeight,
                                            crossX: p?.x ?? display.pixelWidth / 2,
                                            crossY: p?.y ?? display.pixelHeight / 2)
        }
        if let ref = gapReference(buffer: buffer), ref.displayID == displayID {
            let others: [LuskoPixelRect] = held.items.compactMap { item in
                guard item.mark.displayID == displayID, item.id != ref.heldID else { return nil }
                switch item.mark.kind {
                case .area(let r), .object(let r): return r
                case .run, .guide: return nil
                }
            }
            out += LuskoMeasureGap.dimensions(reference: ref.rect, others: others, guides: there)
        }
        return out.map { d in
            var labelled = d
            let full = LuskoRulerUnitMath.text(pixels: d.length, scale: display.scale, units: units)
            labelled.text = showUnits ? full : LuskoMeasureAppearance.withoutUnit(full, units: units)
            return labelled
        }
    }

    // MARK: Held marks

    /// What the pointer is on among the held marks: a delete badge, a body, or nothing.
    func heldTarget() -> LuskoMeasureHeldTarget? {
        guard let p = pointer else { return nil }
        return held.target(at: p) { display(id: $0)?.scale ?? 1 }
    }

    /// The count pill: how many are held, plus the undo hint. nil when there is
    /// nothing to say.
    var heldPillText: String? {
        if !held.isEmpty { return LuskoMeasureStrings.heldCount(held.count, canUndo: held.canUndo) }
        return held.canUndo ? LuskoMeasureStrings.undoOnly : nil
    }

    // MARK: Input

    mutating func handle(_ input: LuskoMeasureInput,
                         buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureEffect {
        switch input {
        case .pointerMoved(let global):
            guard drag == nil else { return .nothing }
            if let d = LuskoMeasureGeometry.display(containing: global, in: displays),
               let px = LuskoMeasureGeometry.pixel(of: global, on: d) {
                pointer = LuskoMeasurePixel(displayID: d.id, x: px.x, y: px.y)
            } else {
                pointer = nil
            }
            return objectRequestIfNeeded() ?? .redraw

        case .pointerLeft:
            pointer = nil
            return .redraw

        case .mouseDown(let global, let secondary, let command):
            guard let d = LuskoMeasureGeometry.display(containing: global, in: displays),
                  let px = LuskoMeasureGeometry.pixel(of: global, on: d) else { return .nothing }
            commandHeld = command
            pointer = LuskoMeasurePixel(displayID: d.id, x: px.x, y: px.y)
            // A press on a held mark's delete badge removes that mark and starts nothing.
            if case .badge(let id)? = heldTarget() {
                held.remove(id: id)
                return .redraw
            }
            let clickMark = currentMark(buffer: buffer)
            let carried = committed
            committed = nil
            spaceHeld = false
            drag = Drag(displayID: d.id, startGlobal: global, start: px, current: px, pointerPixel: px,
                        secondary: secondary, clickMark: clickMark, carried: carried)
            return .redraw

        case .mouseDragged(let global):
            return move(to: global)

        case .mouseUp(let global):
            let moved = move(to: global)
            guard let d = drag else { return moved }
            drag = nil
            spaceHeld = false
            guard d.exceeded, let raw = rawRect(of: d) else {
                // A click holds what was on screen when the button went down.
                if let mark = d.clickMark { held.add(mark) }
                return .redraw
            }
            // A new area replaces the one left on screen, which is held, not lost.
            if let c = d.carried {
                held.add(LuskoMeasureMark(displayID: c.displayID, kind: .area(c.shown)))
            }
            committed = Committed(displayID: d.displayID, raw: raw, shown: d.snapped ?? raw)
            if d.snapped == nil, snapMode(of: d) == .snap {
                return .snapRequest(displayID: d.displayID, rect: raw)
            }
            return .redraw

        case .flagsChanged(let command, let shift):
            let commandChanged = command != commandHeld
            let shiftChanged = shift != shiftHeld
            guard commandChanged || shiftChanged else { return .nothing }
            commandHeld = command
            shiftHeld = shift
            if shiftChanged, !shift { object = nil }
            if shiftChanged, shift, let request = objectRequestIfNeeded() { return request }
            // Command flips snapping and Shift reshapes the rectangle into a square (or
            // back): either way a trim already asked for describes a rectangle that is gone.
            guard var d = drag, d.exceeded, let raw = rawRect(of: d) else { return .redraw }
            d.snapped = nil
            drag = d
            return snapMode(of: d) == .snap ? .snapRequest(displayID: d.displayID, rect: raw) : .redraw

        case .snapResolved(let displayID, let raw, let snapped):
            if var d = drag, d.exceeded, d.displayID == displayID, rawRect(of: d) == raw,
               snapMode(of: d) == .snap {
                d.snapped = snapped
                drag = d
                return .redraw
            }
            if var c = committed, c.displayID == displayID, c.raw == raw {
                c.shown = snapped
                committed = c
                return .redraw
            }
            return .nothing

        case .escape:
            if let d = drag {
                // The area that was on screen before this press comes back.
                committed = d.carried
                drag = nil
                spaceHeld = false
                return .redraw
            }
            if committed != nil {
                committed = nil
                return .redraw
            }
            if held.clear() { return .redraw }
            return .close

        case .delete(let option):
            if option { return held.clear() ? .redraw : .nothing }
            guard let target = heldTarget() else { return .nothing }
            return held.remove(id: target.id) ? .redraw : .nothing

        case .clearHeld:
            return held.clear() ? .redraw : .nothing

        case .space(let down):
            // Only a drag in progress listens; releasing always lets go.
            if down {
                guard drag != nil, !spaceHeld else { return .nothing }
                spaceHeld = true
            } else {
                spaceHeld = false
            }
            return .nothing

        case .arrow(let dx, let dy, let shift):
            guard drag == nil else { return .nothing }
            // With no pointer yet the point starts at the middle of the first display.
            let base: LuskoMeasurePixel
            if let p = pointer {
                base = p
            } else if let first = displays.first {
                base = LuskoMeasurePixel(displayID: first.id, x: first.pixelWidth / 2, y: first.pixelHeight / 2)
            } else {
                return .nothing
            }
            guard let display = display(id: base.displayID) else { return .nothing }
            let moved = LuskoMeasureObject.nudged((base.x, base.y), dx: dx, dy: dy, step: shift ? 10 : 1,
                                                  imageWidth: display.pixelWidth, imageHeight: display.pixelHeight)
            pointer = LuskoMeasurePixel(displayID: base.displayID, x: moved.x, y: moved.y)
            return objectRequestIfNeeded() ?? .redraw

        case .objectResolved(let displayID, let x, let y, let sens, let bounds):
            guard var o = object, !o.resolved, o.pixel == LuskoMeasurePixel(displayID: displayID, x: x, y: y),
                  o.sensitivity == sens else { return .nothing }
            o.resolved = true
            o.bounds = bounds
            object = o
            return .redraw

        case .key(let characters, let command, let option, let control):
            return handleKey(characters: characters, command: command, option: option,
                             control: control, buffer: buffer)

        case .contentRefreshed:
            // The picture changed under the pointer: the cached object belongs to the old one.
            object = nil
            return objectRequestIfNeeded() ?? .redraw
        }
    }

    /// Moves the drag's far corner. The pixel is resolved on the display the drag
    /// STARTED on, so a pointer on another display lands on this one's edge.
    private mutating func move(to global: CGPoint) -> LuskoMeasureEffect {
        guard var d = drag, let display = display(id: d.displayID),
              let px = LuskoMeasureGeometry.pixel(of: global, on: display) else { return .nothing }
        let distance = hypot(global.x - d.startGlobal.x, global.y - d.startGlobal.y)
        let wasExceeded = d.exceeded
        if distance > Self.clickSlop { d.exceeded = true }
        let before = (d.start, d.current)
        if spaceHeld, wasExceeded, let raw = rawRect(of: d) {
            // Space: the rectangle slides by however far the pointer travelled, and stays on the image.
            let t = LuskoMeasureSnap.clampedTranslation(of: raw, dx: px.x - d.pointerPixel.x, dy: px.y - d.pointerPixel.y,
                                                        imageWidth: display.pixelWidth, imageHeight: display.pixelHeight)
            d.start = (d.start.x + t.dx, d.start.y + t.dy)
            d.current = (d.current.x + t.dx, d.current.y + t.dy)
        } else {
            d.current = px
        }
        d.pointerPixel = px
        let changed = before.0 != d.start || before.1 != d.current || d.exceeded != wasExceeded
        if changed { d.snapped = nil }
        drag = d
        pointer = LuskoMeasurePixel(displayID: d.displayID, x: px.x, y: px.y)
        guard changed, d.exceeded, let raw = rawRect(of: d) else { return .nothing }
        return snapMode(of: d) == .snap ? .snapRequest(displayID: d.displayID, rect: raw) : .redraw
    }

    /// With Shift down and a pointer, asks for the object at the pointer's pixel
    /// unless that exact answer is already known or on its way.
    private mutating func objectRequestIfNeeded() -> LuskoMeasureEffect? {
        guard shiftHeld, drag == nil, let p = pointer else { return nil }
        if let o = object, o.pixel == p, o.sensitivity == sensitivity { return nil }
        object = ObjectProbe(pixel: p, sensitivity: sensitivity)
        return .objectRequest(displayID: p.displayID, x: p.x, y: p.y)
    }

    private mutating func handleKey(characters: String, command: Bool, option: Bool, control: Bool,
                                    buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureEffect {
        // Command-C and Command-Z are the Command chords Measure answers.
        if command, !control, !option, characters.lowercased() == "c" {
            return copyCurrent(buffer: buffer)
        }
        if command, !control, !option, characters.lowercased() == "z" {
            return held.undo() ? .redraw : .nothing
        }
        // Return (or the keypad's Enter) holds what is on screen, so a mark placed
        // with the arrow keys can be kept without the mouse.
        if !command, !control, !option, characters == "\r" || characters == "\u{3}" {
            guard let mark = currentMark(buffer: buffer) else { return .nothing }
            return held.add(mark) != nil ? .redraw : .nothing
        }
        // S / I / T: save, copy or send the measurement as an image (M4).
        if !command, !control, !option, let action = LuskoMeasureSaveAction(key: characters) {
            return exportEffect(action, buffer: buffer)
        }
        // B: keep the held marks on screen in the background and leave (M5).
        if !command, !control, !option, characters.lowercased() == "b" {
            return goToBackground()
        }
        // X: crosshair mode (M3). Measure's own key; Capture+'s ruler has no X.
        if !command, !control, !option, characters.lowercased() == "x" {
            crosshair.toggle()
            return .redraw
        }
        guard !command, !control,
              let key = LuskoRulerKey(characters: characters, option: option, command: false, control: false)
        else { return .nothing }
        switch key {
        case .toggleUnits:
            units = units.toggled
            return .persist
        case .moreSensitive:
            return step(LuskoRulerSensitivity.step)
        case .lessSensitive:
            return step(-LuskoRulerSensitivity.step)
        case .copyMeasurement:
            return copyCurrent(buffer: buffer)
        case .verticalGuide:
            return placeGuide(.vertical, buffer: buffer)
        case .horizontalGuide:
            return placeGuide(.horizontal, buffer: buffer)
        case .clearGuides:
            // Option-Delete: everything held, guides included, as one undoable step.
            return held.clear() ? .redraw : .nothing
        case .toggle, .imprint:
            return .nothing
        }
    }

    /// Option-S / Option-D: a guide at the pointer, snapped to the nearest edge of the
    /// run through it, held like any other mark (so it is deletable and undoable).
    private mutating func placeGuide(_ axis: LuskoGuide.Axis,
                                     buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureEffect {
        guard let p = pointer else { return .nothing }
        let position: Int
        if let b = buffer(p.displayID) {
            position = LuskoMeasureGuides.position(axis: axis, buffer: b, at: (p.x, p.y), sensitivity: sensitivity)
        } else {
            // Buffer still being built: the guide goes on the pointer's own pixel.
            position = axis == .vertical ? p.x : p.y
        }
        let mark = LuskoMeasureMark(displayID: p.displayID, kind: .guide(LuskoGuide(axis: axis, position: position)))
        return held.add(mark) != nil ? .redraw : .nothing
    }

    /// B. An area left on screen is held first (it is a measurement the user wants kept);
    /// with nothing held, or the setting off, a message says why nothing happened.
    private mutating func goToBackground() -> LuskoMeasureEffect {
        switch LuskoMeasureLifecycle.backgroundDecision(enabled: backgroundEnabled, heldCount: held.count,
                                                        areaOnScreen: committed != nil) {
        case .switchedOff:
            return .flash(LuskoMeasureStrings.backgroundOff)
        case .nothingToKeep:
            return .flash(LuskoMeasureStrings.nothingToKeep)
        case .enter:
            if let c = committed {
                held.add(LuskoMeasureMark(displayID: c.displayID, kind: .area(c.shown)))
                committed = nil
            }
            return .background
        }
    }

    private mutating func step(_ delta: Int) -> LuskoMeasureEffect {
        let next = LuskoRulerSensitivity.clamped(sensitivity + delta)
        guard next != sensitivity else { return .nothing }
        sensitivity = next
        object = nil
        return .persist
    }

    /// The marks an image of this moment would draw, or a message when there are none.
    private func exportEffect(_ action: LuskoMeasureSaveAction,
                              buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureEffect {
        guard let content = LuskoMeasureSave.marksToExport(held: held.items.map(\.mark),
                                                           current: currentMark(buffer: buffer),
                                                           pointerDisplay: pointer?.displayID) else {
            return .flash(LuskoMeasureStrings.nothingToSave)
        }
        return .export(action, displayID: content.displayID, marks: content.marks)
    }

    private func copyCurrent(buffer: (UInt32) -> LuskoPixelBuffer?) -> LuskoMeasureEffect {
        guard let mark = currentMark(buffer: buffer) else { return .nothing }
        return .copy(copyText(for: mark))
    }
}
