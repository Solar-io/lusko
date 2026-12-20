// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Scale, size and coordinate-space arithmetic for a float
// (docs/lusko/WPF-FLOAT.md §4.3.2).
//
// PURE and TEST-LINKED: nothing here imports AppKit. The y-axis flip between
// CoreGraphics / ScreenCaptureKit space (origin top-left of the primary
// display) and AppKit space (origin bottom-left) is the single most likely
// source of a misplaced or upside-down float, so it lives here where a test can
// pin a hardcoded value without a window server.

import CoreGraphics
import Foundation

/// How a float is sized relative to its source.
enum LuskoFloatScaleMode: String, Codable, CaseIterable, Sendable {
    /// Keep the panel's current width; the height follows the source's aspect.
    case fitWidth
    /// Half the source's size in points.
    case percent50
    /// The source's size in points.
    case percent100
    /// One captured pixel per physical pixel of the display the panel is on.
    case actualSize
}

enum LuskoFloatScale {
    /// Smallest edge a float panel may have, in points.
    static let minimumEdge: CGFloat = 60

    // MARK: Coordinate spaces

    /// A rectangle in global top-left space (CoreGraphics, ScreenCaptureKit)
    /// expressed in AppKit's global bottom-left space.
    /// `primaryHeight` is the height of the primary display, the one whose top
    /// edge is y = 0 in the CG space and whose bottom edge is y = 0 in AppKit's.
    static func appKitRect(fromCG rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// The inverse. The flip is its own inverse, but the two directions are
    /// separate functions so a call site says which space it is holding.
    static func cgRect(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY,
               width: rect.width, height: rect.height)
    }

    // MARK: Pixels, not points

    /// The `SCStreamConfiguration` width and height for a source of
    /// `pointSize` shown on a display with `backingScale`. Pixels, not points:
    /// the difference is a soft float on Retina and an enormous one on a
    /// non-Retina display.
    static func captureSize(pointSize: CGSize, backingScale: CGFloat) -> (width: Int, height: Int) {
        let scale = backingScale.isFinite && backingScale > 0 ? backingScale : 1
        let w = pointSize.width.isFinite ? pointSize.width : 1
        let h = pointSize.height.isFinite ? pointSize.height : 1
        return (max(1, Int((w * scale).rounded())), max(1, Int((h * scale).rounded())))
    }

    // MARK: Panel size

    /// The panel's content size in points for a scale mode.
    ///
    /// - `sourcePoints`: the source window's size in points.
    /// - `sourceScale`: backing scale of the display the source is on.
    /// - `panelScale`: backing scale of the display the panel is on.
    /// - `currentWidth`: the panel's present width, used by `fitWidth`.
    static func panelSize(sourcePoints: CGSize,
                          sourceScale: CGFloat,
                          panelScale: CGFloat,
                          mode: LuskoFloatScaleMode,
                          currentWidth: CGFloat) -> CGSize {
        guard sourcePoints.width > 0, sourcePoints.height > 0 else {
            return CGSize(width: minimumEdge, height: minimumEdge)
        }
        let raw: CGSize
        switch mode {
        case .fitWidth:
            let width = max(minimumEdge, currentWidth)
            raw = CGSize(width: width, height: width * sourcePoints.height / sourcePoints.width)
        case .percent50:
            raw = CGSize(width: sourcePoints.width * 0.5, height: sourcePoints.height * 0.5)
        case .percent100:
            raw = sourcePoints
        case .actualSize:
            let sScale = sourceScale > 0 ? sourceScale : 1
            let pScale = panelScale > 0 ? panelScale : 1
            raw = CGSize(width: sourcePoints.width * sScale / pScale,
                         height: sourcePoints.height * sScale / pScale)
        }
        return CGSize(width: max(minimumEdge, raw.width), height: max(minimumEdge, raw.height))
    }

    /// Aspect ratio (width / height) a panel should hold, or nil when the
    /// source has no usable size.
    static func aspect(of size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0 else { return nil }
        return size.width / size.height
    }
}
