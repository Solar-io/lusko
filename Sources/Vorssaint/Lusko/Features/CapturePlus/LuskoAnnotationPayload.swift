// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 (docs/lusko/WPG-SHOTTR.md section 25): the data of Lusko's own
// annotation kinds. Upstream's `Annotation` carries one optional field of the type
// below (`mixer`); a nil field means "the factory settings of this tool's kind".
// Everything an annotation of ours needs beyond upstream's fields (a spotlight's
// darkness, a magnifier's zoom, a callout's fill, a custom colour) is here, in a
// value type, so undo, redo, copy, paste and the dirty check treat it exactly like
// upstream's own fields.
//
// TEST-LINKED (compiled into the unit-test binary with ScreenshotSupport): no
// AppKit, no SwiftUI. Every number that comes from a person or a file is clamped
// here, and a NaN becomes the factory value, so no later code has to ask.

import CoreGraphics
import Foundation

/// A colour outside the editor's eight, as sRGB components in 0...1.
struct LuskoMarkColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        self.red = unit(red)
        self.green = unit(green)
        self.blue = unit(blue)
    }

    /// WCAG relative luminance, used to pick black or white text on a fill.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// The outline of a region: a spotlight's lit area, a magnifier's lens, a shape.
enum LuskoShape: String, CaseIterable, Sendable {
    case rectangle, rounded, oval

    var title: String {
        switch self {
        case .rectangle: return "Rectangle"
        case .rounded: return "Rounded"
        case .oval: return "Oval"
        }
    }
}

/// Where a curved arrow carries a head.
enum LuskoArrowHeads: String, CaseIterable, Sendable {
    case end, both, none

    var title: String {
        switch self {
        case .end: return "Arrow at the end"
        case .both: return "Arrow at both ends"
        case .none: return "Plain curve"
        }
    }
}

/// A picture placed over the capture. Equality is identity of the bitmap: two
/// overlays are the same only when they hold the very same image, which is what
/// the editor's dirty check and undo need and costs nothing to compare.
struct LuskoOverlayImage: Equatable, @unchecked Sendable {
    let image: CGImage

    static func == (lhs: LuskoOverlayImage, rhs: LuskoOverlayImage) -> Bool {
        lhs.image === rhs.image
    }
}

/// The six kinds. Each has its own tool in the rail (`ScreenshotSupport.Tool`), so
/// the kind is never stored: it is read from the annotation's tool.
enum LuskoAnnotationKind: CaseIterable, Sendable {
    case spotlight, magnifier, callout, curve, shape, overlay

    init?(tool: ScreenshotSupport.Tool) {
        switch tool {
        case .luskoSpotlight: self = .spotlight
        case .luskoMagnifier: self = .magnifier
        case .luskoCallout: self = .callout
        case .luskoCurve: self = .curve
        case .luskoShape: self = .shape
        case .luskoOverlay: self = .overlay
        default: return nil
        }
    }

    var tool: ScreenshotSupport.Tool {
        switch self {
        case .spotlight: return .luskoSpotlight
        case .magnifier: return .luskoMagnifier
        case .callout: return .luskoCallout
        case .curve: return .luskoCurve
        case .shape: return .luskoShape
        case .overlay: return .luskoOverlay
        }
    }

    var title: String {
        switch self {
        case .spotlight: return "Spotlight"
        case .magnifier: return "Magnifier"
        case .callout: return "Callout"
        case .curve: return "Curved arrow"
        case .shape: return "Shape"
        case .overlay: return "Image"
        }
    }

    var symbolName: String {
        switch self {
        case .spotlight: return "circle.dashed.inset.filled"
        case .magnifier: return "plus.magnifyingglass"
        case .callout: return "bubble.left"
        case .curve: return "arrow.turn.up.right"
        case .shape: return "square.on.circle"
        case .overlay: return "photo.on.rectangle"
        }
    }

    /// Whether the line-weight buttons mean something for this kind.
    var usesStroke: Bool {
        switch self {
        case .magnifier, .curve, .shape: return true
        case .spotlight, .callout, .overlay: return false
        }
    }

    /// Whether the colour (and a custom colour) means something for this kind.
    var usesColor: Bool {
        switch self {
        case .spotlight, .overlay: return false
        case .magnifier, .callout, .curve, .shape: return true
        }
    }
}

extension ScreenshotSupport.Tool {
    /// The Lusko kind this tool draws, or nil for every upstream tool.
    var luskoKind: LuskoAnnotationKind? { LuskoAnnotationKind(tool: self) }
}

struct LuskoAnnotationPayload: Equatable, Sendable {
    // Limits, in one place so the controls and the clamps cannot disagree.
    static let dimRange = 0.1...0.9
    static let zoomRange = 1.25...10.0
    static let lensRadiusRange = 20.0...300.0
    static let bendRange = -1.0...1.0
    static let unitRange = 0.0...1.0
    static let imageOpacityRange = 0.05...1.0

    /// How dark everything outside a spotlight goes.
    var dim = 0.6
    /// A spotlight's lit area, a magnifier's lens, or a shape's outline.
    var shape = LuskoShape.rectangle
    /// A magnifier's enlargement.
    var zoom = 2.5
    /// A magnifier's lens radius in points at 1x; export multiplies by the scale.
    var lensRadius = 60.0
    /// A curved arrow's bulge: the share of its length it bows out by, positive to
    /// the left of the direction it travels.
    var bend = 0.35
    var heads = LuskoArrowHeads.end
    /// How much of the colour fills a shape or a callout's body.
    var fillOpacity = 0.25
    /// How strong a shape's outline is; zero draws a fill only.
    var strokeOpacity = 1.0
    var handDrawn = false
    var seed: UInt64 = 1
    /// A colour of the person's own. It applies only while the annotation's own
    /// colour still equals `customBase`, so choosing one of the editor's eight
    /// after it (which changes that colour) takes the custom one off.
    var custom: LuskoMarkColor?
    var customBase = ScreenshotSupport.ColorID.red
    var image: LuskoOverlayImage?
    var imageOpacity = 1.0

    /// What a freshly drawn annotation of this kind looks like.
    static func defaults(for kind: LuskoAnnotationKind) -> LuskoAnnotationPayload {
        var payload = LuskoAnnotationPayload()
        switch kind {
        case .magnifier: payload.shape = .oval
        case .callout: payload.fillOpacity = 1
        case .spotlight, .curve, .shape, .overlay: break
        }
        return payload
    }

    /// Every number inside its range; a NaN or infinity becomes the factory value.
    func sanitized() -> LuskoAnnotationPayload {
        func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        var result = self
        result.dim = clamp(dim, Self.dimRange, 0.6)
        result.zoom = clamp(zoom, Self.zoomRange, 2.5)
        result.lensRadius = clamp(lensRadius, Self.lensRadiusRange, 60)
        result.bend = clamp(bend, Self.bendRange, 0.35)
        result.fillOpacity = clamp(fillOpacity, Self.unitRange, 0.25)
        result.strokeOpacity = clamp(strokeOpacity, Self.unitRange, 1)
        result.imageOpacity = clamp(imageOpacity, Self.imageOpacityRange, 1)
        return result
    }

    /// The colour to paint with: the custom one while it still applies.
    func effectiveRGB(for color: ScreenshotSupport.ColorID) -> LuskoMarkColor {
        if let custom, customBase == color { return custom }
        let parts = color.components
        return LuskoMarkColor(red: parts.red, green: parts.green, blue: parts.blue)
    }
}

/// Whether our tools are offered in the editor's rail: only while Capture+ is
/// installed, so an uninstalled build is upstream's editor exactly. Annotations
/// already made keep drawing either way.
enum LuskoAnnotationRail {
    static func shows(_ tool: ScreenshotSupport.Tool,
                      installed: Bool = UserDefaults.standard.bool(forKey: AppFeature.capturePlus.availabilityKey)) -> Bool {
        tool.luskoKind == nil || installed
    }
}
