// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G2. The inspector's decisions: which key does what, what text a
// copy produces, which colours feed the contrast readout
// (docs/lusko/WPG-SHOTTR.md §4.4). TEST-LINKED: no AppKit. The window in
// `Surface/` only forwards events here and executes the effect it returns.

import Foundation

/// How a colour is written. The first four are upstream's `ColorCopyFormat`
/// (same strings, via `ColorValue`); OKLCH is ours, so upstream's enum is not
/// touched.
enum LuskoColorFormat: String, CaseIterable, Identifiable {
    case hex, rgb, hsl, swiftui, oklch

    var id: String { rawValue }

    init(upstream: ColorCopyFormat) {
        switch upstream {
        case .hex: self = .hex
        case .rgb: self = .rgb
        case .hsl: self = .hsl
        case .swiftui: self = .swiftui
        }
    }

    var label: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        case .swiftui: return "SwiftUI"
        case .oklch: return "OKLCH"
        }
    }

    /// `bareHex` drops the `#` (only affects `.hex`).
    func string(_ c: LuskoRGB, bareHex: Bool = false) -> String {
        let upstream: ColorCopyFormat
        switch self {
        case .oklch: return LuskoColorMath.oklchString(c)
        case .hex: upstream = .hex
        case .rgb: upstream = .rgb
        case .hsl: upstream = .hsl
        case .swiftui: upstream = .swiftui
        }
        return ColorValue.string(red: c.r, green: c.g, blue: c.b, format: upstream, bareHex: bareHex)
    }
}

/// What a key press means inside the inspector.
enum LuskoInspectorKey: Equatable {
    /// TAB: copy the colour under the pointer.
    case copyPixel
    /// Shift-TAB: copy the text colour (darkest pixel near the pointer).
    case copyText
    /// C: copy the average colour of the selection.
    case copyAverage
    /// F: the pixel under the pointer becomes the contrast foreground.
    case setForeground
    /// B: the selection's average (or, with no selection, the pixel under the
    /// pointer) becomes the contrast background.
    case setBackground
    /// X: swap foreground and background.
    case swap
    /// L: toggle linear-light averaging.
    case toggleLinearAverage
    /// ]: next copy format.
    case nextFormat
    /// Esc: clear the selection.
    case clearSelection
    /// Return/K: copy the contrast result as text.
    case copyContrast

    /// `characters` is `NSEvent.charactersIgnoringModifiers`. Shift-Tab arrives
    /// as U+0019 (back-tab) on macOS, or as a tab with the shift flag.
    init?(characters: String, shift: Bool) {
        switch characters {
        case "\t": self = shift ? .copyText : .copyPixel
        case "\u{19}": self = .copyText
        case "c", "C": self = .copyAverage
        case "f", "F": self = .setForeground
        case "b", "B": self = .setBackground
        case "x", "X": self = .swap
        case "l", "L": self = .toggleLinearAverage
        case "]": self = .nextFormat
        case "\u{1B}": self = .clearSelection
        case "k", "K", "\r": self = .copyContrast
        default: return nil
        }
    }
}

/// What the window must do after a key.
enum LuskoInspectorEffect: Equatable {
    /// Put `text` on the pasteboard and say `what` was copied.
    case copy(text: String, what: String)
    /// A copy was asked for and there is nothing to copy (no pointer, no
    /// selection, no contrast pair): beep.
    case nothing
    /// State changed; redraw.
    case redraw
}

struct LuskoInspectorState {
    var pointer: (x: Int, y: Int)?
    var selection: LuskoPixelRect?
    var foreground: LuskoRGB?
    var background: LuskoRGB?
    var format: LuskoColorFormat
    var bareHex: Bool
    var averageSpace: LuskoAverageSpace

    init(format: LuskoColorFormat = .hex, bareHex: Bool = false, averageSpace: LuskoAverageSpace = .srgb) {
        self.format = format
        self.bareHex = bareHex
        self.averageSpace = averageSpace
    }

    func pixelColor(_ buffer: LuskoPixelBuffer) -> LuskoRGB? {
        guard let p = pointer else { return nil }
        return buffer.pixel(x: p.x, y: p.y)
    }

    func textColor(_ buffer: LuskoPixelBuffer) -> LuskoRGB? {
        guard let p = pointer else { return nil }
        return buffer.darkestPixel(aroundX: p.x, y: p.y)
    }

    func averageColor(_ buffer: LuskoPixelBuffer) -> LuskoRGB? {
        guard let area = selection else { return nil }
        return buffer.average(of: area, space: averageSpace)
    }

    /// WCAG result for the chosen pair, nil until both are set.
    var contrast: LuskoWCAGGrade? {
        guard let f = foreground, let b = background else { return nil }
        return LuskoColorMath.wcagGrade(f, b)
    }

    /// One line, e.g. `4.54:1  AA pass, AA large pass, AAA fail, AAA large pass`.
    var contrastSummary: String? {
        guard let g = contrast else { return nil }
        func mark(_ ok: Bool) -> String { ok ? "pass" : "fail" }
        return "\(LuskoColorMath.ratioText(g.ratio))  AA \(mark(g.aa)), AA large \(mark(g.aaLarge)), "
            + "AAA \(mark(g.aaa)), AAA large \(mark(g.aaaLarge))"
    }

    mutating func apply(_ key: LuskoInspectorKey, in buffer: LuskoPixelBuffer) -> LuskoInspectorEffect {
        switch key {
        case .copyPixel:
            return copy(pixelColor(buffer), "Colour")
        case .copyText:
            return copy(textColor(buffer), "Text colour")
        case .copyAverage:
            return copy(averageColor(buffer), "Average colour")
        case .setForeground:
            guard let c = pixelColor(buffer) else { return .nothing }
            foreground = c
            return .redraw
        case .setBackground:
            guard let c = averageColor(buffer) ?? pixelColor(buffer) else { return .nothing }
            background = c
            return .redraw
        case .swap:
            guard foreground != nil || background != nil else { return .nothing }
            swap(&foreground, &background)
            return .redraw
        case .toggleLinearAverage:
            averageSpace = averageSpace == .srgb ? .linear : .srgb
            return .redraw
        case .nextFormat:
            let all = LuskoColorFormat.allCases
            format = all[((all.firstIndex(of: format) ?? 0) + 1) % all.count]
            return .redraw
        case .clearSelection:
            guard selection != nil else { return .nothing }
            selection = nil
            return .redraw
        case .copyContrast:
            guard let line = contrastSummary else { return .nothing }
            return .copy(text: line, what: "Contrast")
        }
    }

    private func copy(_ c: LuskoRGB?, _ what: String) -> LuskoInspectorEffect {
        guard let c else { return .nothing }
        return .copy(text: format.string(c, bareHex: bareHex), what: what)
    }
}

// MARK: Pointer movement and view geometry

extension LuskoInspectorState {
    /// Arrow keys: move the pointer pixel by whole pixels (`step` 1, or 10 with
    /// Shift), clamped to the image. With no pointer yet, starts at the centre.
    mutating func nudge(dx: Int, dy: Int, step: Int, in buffer: LuskoPixelBuffer) {
        let start = pointer ?? (buffer.width / 2, buffer.height / 2)
        pointer = (min(max(start.x + dx * step, 0), buffer.width - 1),
                   min(max(start.y + dy * step, 0), buffer.height - 1))
    }
}

/// How an image is laid into a view: scaled to fit, centred. Coordinates are
/// TOP-LEFT origin (flip before calling).
struct LuskoFitGeometry: Equatable {
    let viewWidth: Double
    let viewHeight: Double
    let imageWidth: Int
    let imageHeight: Int

    /// View points per image pixel.
    var scale: Double {
        guard imageWidth > 0, imageHeight > 0, viewWidth > 0, viewHeight > 0 else { return 1 }
        return min(viewWidth / Double(imageWidth), viewHeight / Double(imageHeight))
    }
    var originX: Double { (viewWidth - Double(imageWidth) * scale) / 2 }
    var originY: Double { (viewHeight - Double(imageHeight) * scale) / 2 }

    /// The pixel under a view point; nil when the point is outside the image.
    func pixel(atX x: Double, y: Double) -> (x: Int, y: Int)? {
        guard imageWidth > 0, imageHeight > 0, x >= originX, y >= originY else { return nil }
        let px = Int(((x - originX) / scale).rounded(.down))
        let py = Int(((y - originY) / scale).rounded(.down))
        guard (0..<imageWidth).contains(px), (0..<imageHeight).contains(py) else { return nil }
        return (px, py)
    }

    /// The view rectangle of a pixel rectangle.
    func viewRect(of r: LuskoPixelRect) -> (x: Double, y: Double, width: Double, height: Double) {
        (originX + Double(r.x) * scale, originY + Double(r.y) * scale,
         Double(r.width) * scale, Double(r.height) * scale)
    }
}
