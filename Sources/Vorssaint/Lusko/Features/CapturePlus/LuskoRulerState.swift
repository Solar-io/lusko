// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. What the ruler shows and what its keys do, plus the marks an
// imprint hands the editor (docs/lusko/WPG-SHOTTR.md §4.4). TEST-LINKED: no
// AppKit. The inspector window forwards events here and executes the effect.

import CoreGraphics
import Foundation

/// One thing the ruler can report.
enum LuskoMeasure: Equatable {
    /// Edge-to-edge along both axes from the pointer pixel.
    case axes(LuskoRulerMeasurement)
    /// Shift: the outer size of the near-uniform region under the pointer.
    case region(LuskoRulerRegion)
    /// A dragged rectangle.
    case area(LuskoPixelRect)

    /// Width and height in physical pixels.
    var size: (width: Int, height: Int) {
        switch self {
        case .axes(let m): return (m.horizontalLength, m.verticalLength)
        case .region(let r): return (r.bounds.width, r.bounds.height)
        case .area(let r): return (r.width, r.height)
        }
    }
}

/// A mark an imprint asks the editor to add, in the inspected image's pixels,
/// origin top-left. Only the two kinds upstream already has: a line and text.
enum LuskoImprintMark: Equatable {
    case line(from: CGPoint, to: CGPoint)
    case text(at: CGPoint, string: String)
}

enum LuskoImprint {
    /// Dimension lines for a measurement, each with its length beside it. The
    /// ends sit on pixel EDGES (x + 1 for the far side), so a 40 px run draws 40
    /// px long.
    static func marks(for measure: LuskoMeasure, scale: Double, units: LuskoRulerUnits) -> [LuskoImprintMark] {
        func label(_ pixels: Int) -> String {
            LuskoRulerUnitMath.text(pixels: pixels, scale: scale, units: units)
        }
        switch measure {
        case .axes(let m):
            let y = Double(m.originY) + 0.5, x = Double(m.originX) + 0.5
            let x0 = Double(m.left.stop), x1 = Double(m.right.stop + 1)
            let y0 = Double(m.up.stop), y1 = Double(m.down.stop + 1)
            return [
                .line(from: CGPoint(x: x0, y: y), to: CGPoint(x: x1, y: y)),
                .text(at: CGPoint(x: (x0 + x1) / 2, y: y), string: label(m.horizontalLength)),
                .line(from: CGPoint(x: x, y: y0), to: CGPoint(x: x, y: y1)),
                .text(at: CGPoint(x: x, y: (y0 + y1) / 2), string: label(m.verticalLength)),
            ]
        case .region(let r):
            return box(r.bounds, label: label)
        case .area(let r):
            return box(r, label: label)
        }
    }

    /// Each guide as a line the whole length of the picture, on the pixel edge the
    /// guide runs along (WP-G G8, matrix E14: guides become part of the picture).
    /// A guide outside the picture, or a picture with no size, adds nothing.
    static func guideMarks(_ guides: [LuskoGuide], imageWidth: Int, imageHeight: Int) -> [LuskoImprintMark] {
        guard imageWidth > 0, imageHeight > 0 else { return [] }
        return guides.compactMap { guide in
            switch guide.axis {
            case .vertical:
                guard guide.position >= 0, guide.position < imageWidth else { return nil }
                let x = Double(guide.position)
                return .line(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: Double(imageHeight)))
            case .horizontal:
                guard guide.position >= 0, guide.position < imageHeight else { return nil }
                let y = Double(guide.position)
                return .line(from: CGPoint(x: 0, y: y), to: CGPoint(x: Double(imageWidth), y: y))
            }
        }
    }

    private static func box(_ r: LuskoPixelRect, label: (Int) -> String) -> [LuskoImprintMark] {
        let x0 = Double(r.x), x1 = Double(r.x + r.width)
        let y0 = Double(r.y), y1 = Double(r.y + r.height)
        return [
            .line(from: CGPoint(x: x0, y: y0), to: CGPoint(x: x1, y: y0)),
            .text(at: CGPoint(x: (x0 + x1) / 2, y: y0), string: label(r.width)),
            .line(from: CGPoint(x: x0, y: y0), to: CGPoint(x: x0, y: y1)),
            .text(at: CGPoint(x: x0, y: (y0 + y1) / 2), string: label(r.height)),
        ]
    }
}

/// What a key means to the ruler.
enum LuskoRulerKey: Equatable {
    /// R: ruler on/off.
    case toggle
    /// U: logical <-> physical.
    case toggleUnits
    /// `.`: more sensitive (smaller tolerance).
    case moreSensitive
    /// `,`: less sensitive.
    case lessSensitive
    /// M: copy the current measurement.
    case copyMeasurement
    /// Option-S: vertical guide at the pointer. Option-D: horizontal.
    case verticalGuide
    case horizontalGuide
    /// Option-Backspace: remove every guide.
    case clearGuides
    /// I / click: imprint the measurement into the editor.
    case imprint

    /// `characters` is `charactersIgnoringModifiers`. Command and Control chords
    /// are not ruler keys (those are zoom and the menus).
    init?(characters: String, option: Bool, command: Bool, control: Bool) {
        guard !command, !control else { return nil }
        if option {
            switch characters {
            case "s", "S": self = .verticalGuide
            case "d", "D": self = .horizontalGuide
            case "\u{7F}", "\u{8}": self = .clearGuides
            default: return nil
            }
            return
        }
        switch characters {
        case "r", "R": self = .toggle
        case "u", "U": self = .toggleUnits
        case ".": self = .moreSensitive
        case ",": self = .lessSensitive
        case "m", "M": self = .copyMeasurement
        case "i", "I": self = .imprint
        default: return nil
        }
    }
}

/// A zoom command (Cmd chords, +/-, Z-click).
enum LuskoZoomKey: Equatable {
    case fit
    case actualSize
    case fitSelection
    case zoomIn
    case zoomOut

    /// Command-1 fit, Command-0 100 %, Command-2 the selection, Command-plus /
    /// Command-minus. `characters` is `charactersIgnoringModifiers`.
    init?(characters: String, command: Bool) {
        guard command else { return nil }
        switch characters {
        case "1": self = .fit
        case "0": self = .actualSize
        case "2": self = .fitSelection
        case "+", "=": self = .zoomIn
        case "-": self = .zoomOut
        default: return nil
        }
    }

    /// Scale factor of one zoom step.
    static let step = 1.25
}

enum LuskoRulerEffect: Equatable {
    case redraw
    case copy(text: String, what: String)
    case imprint([LuskoImprintMark])
    case nothing
}

struct LuskoRulerState: Equatable {
    var enabled = false
    var units: LuskoRulerUnits = .logical
    /// Pixels per point of the capture (2 on a Retina display).
    var scale: Double = 1
    var sensitivity = LuskoRulerSensitivity.default
    /// Shift is held: report the outer size of the region instead of the axes.
    var outerSize = false
    var guides: [LuskoGuide] = []

    init(scale: Double = 1, units: LuskoRulerUnits = .logical, sensitivity: Int = LuskoRulerSensitivity.default) {
        self.scale = scale > 0 ? scale : 1
        self.units = units
        self.sensitivity = LuskoRulerSensitivity.clamped(sensitivity)
    }

    /// What the ruler reports for the pointer and selection. A dragged
    /// rectangle wins; otherwise the outer size when Shift is held; otherwise
    /// the four edge distances. nil when the ruler is off or the pointer is
    /// outside the image.
    func current(buffer: LuskoPixelBuffer, pointer: (x: Int, y: Int)?, selection: LuskoPixelRect?) -> LuskoMeasure? {
        guard enabled else { return nil }
        if let selection { return .area(selection) }
        guard let p = pointer else { return nil }
        if outerSize {
            return LuskoRuler.region(buffer, x: p.x, y: p.y, sensitivity: sensitivity).map(LuskoMeasure.region)
        }
        return LuskoRuler.measure(buffer, x: p.x, y: p.y, sensitivity: sensitivity).map(LuskoMeasure.axes)
    }

    /// `42 x 18 pt`.
    func sizeText(_ measure: LuskoMeasure) -> String {
        let s = measure.size
        return LuskoRulerUnitMath.sizeText(width: s.width, height: s.height, scale: scale, units: units)
    }

    mutating func apply(_ key: LuskoRulerKey, buffer: LuskoPixelBuffer,
                        pointer: (x: Int, y: Int)?, selection: LuskoPixelRect?) -> LuskoRulerEffect {
        switch key {
        case .toggle:
            enabled.toggle()
            return .redraw
        case .toggleUnits:
            units = units.toggled
            return .redraw
        case .moreSensitive:
            sensitivity = LuskoRulerSensitivity.clamped(sensitivity + LuskoRulerSensitivity.step)
            return .redraw
        case .lessSensitive:
            sensitivity = LuskoRulerSensitivity.clamped(sensitivity - LuskoRulerSensitivity.step)
            return .redraw
        case .verticalGuide, .horizontalGuide:
            guard let p = pointer else { return .nothing }
            let vertical = key == .verticalGuide
            guides = LuskoGuides.toggled(guides, axis: vertical ? .vertical : .horizontal,
                                         at: vertical ? p.x : p.y,
                                         imageWidth: buffer.width, imageHeight: buffer.height)
            return .redraw
        case .clearGuides:
            guard !guides.isEmpty else { return .nothing }
            guides = []
            return .redraw
        case .copyMeasurement:
            guard let m = current(buffer: buffer, pointer: pointer, selection: selection) else { return .nothing }
            return .copy(text: sizeText(m), what: "Measurement")
        case .imprint:
            guard let m = current(buffer: buffer, pointer: pointer, selection: selection) else { return .nothing }
            return .imprint(LuskoImprint.marks(for: m, scale: scale, units: units))
        }
    }
}
