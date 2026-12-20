// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6. Three small decisions the capture extras share
// (docs/lusko/WPG-SHOTTR.md section 23): the window shadow mode (matrix C4), a
// delay typed as text (C5), and the area the Delete key erases (E2).
// TEST-LINKED and PURE (Foundation and CoreGraphics only).

import CoreGraphics
import Foundation

// MARK: - Window shadow

/// Whether a captured window carries the system's drop shadow.
enum LuskoWindowShadow: String, CaseIterable, Equatable, Sendable {
    /// Leave window capture exactly as upstream does it (the default).
    case system
    /// Capture with the shadow around the window.
    case with
    /// Capture the window alone.
    case without

    static let `default` = LuskoWindowShadow.system

    /// What ScreenCaptureKit's `ignoreShadowsSingleWindow` should be, or nil when
    /// Lusko should not take the capture over at all.
    var ignoresShadow: Bool? {
        switch self {
        case .system: return nil
        case .with: return false
        case .without: return true
        }
    }

    /// Reads a script argument or a saved value. Case and spaces are ignored;
    /// "shadow" and "no shadow" are accepted as plain-language spellings.
    static func parse(_ text: String?) -> LuskoWindowShadow? {
        guard let text else { return nil }
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "system", "default", "": return .system
        case "with", "shadow", "with shadow": return .with
        case "without", "none", "no shadow", "without shadow": return .without
        default: return nil
        }
    }

    /// The pixel size to ask ScreenCaptureKit for. `frame` is the window's size in
    /// points; `contentRect` is the rectangle the filter reports for what it will
    /// capture (larger than the frame when the shadow is included), or nil when it
    /// could not be read. Without the shadow the frame is exact; with it the
    /// content rectangle is used when it is known and at least as big as the frame.
    /// Never zero, never past `LuskoImageOps.maxSide`.
    func captureSize(frame: CGSize, contentRect: CGRect?, scale: CGFloat) -> LuskoPixelSize {
        var points = frame
        if self == .with, let contentRect,
           contentRect.width >= frame.width, contentRect.height >= frame.height {
            points = contentRect.size
        }
        let factor = scale.isFinite && scale > 0 ? scale : 1
        func pixels(_ value: CGFloat) -> Int {
            let raw = (value * factor).rounded()
            guard raw.isFinite else { return 1 }
            // Clamped in Double first: Int(1e30) traps.
            return Int(min(max(raw, 1), Double(LuskoImageOps.maxSide)))
        }
        return LuskoPixelSize(width: pixels(points.width), height: pixels(points.height))
    }
}

// MARK: - Delay typed as text

enum LuskoDelayText {
    static let range = 0...LuskoCaptureCommand.maxDelaySeconds

    /// Whole seconds from what a person typed: "5", " 5 ", "5s", "5 sec", "5 seconds".
    /// nil for anything else (a fraction, a negative, an unknown unit, text), and
    /// for a number outside 0...300, so the field shows an error instead of
    /// quietly capturing at a different time.
    static func parse(_ text: String) -> Int? {
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowered.isEmpty else { return nil }
        let digits = lowered.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 4, let value = Int(digits) else { return nil }
        let unit = lowered.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        guard ["", "s", "sec", "secs", "second", "seconds"].contains(unit) else { return nil }
        return range.contains(value) ? value : nil
    }
}

// MARK: - Delete-key erase

enum LuskoEraseSelection {
    /// A selection smaller than this on either side is a slip, not an erase.
    static let minimumSide = 4

    /// The pixel rectangle the Delete key should erase, or nil when it should do
    /// nothing. `draft` is the editor's selection rectangle in image pixels.
    ///
    /// * snapped to whole pixels, inside the image;
    /// * nil under `minimumSide` on a side;
    /// * nil when it covers the WHOLE image. The editor opens its selection as the
    ///   full picture, so a bare Delete press must not wipe everything.
    static func area(draft: CGRect?, imageSize: CGSize) -> CGRect? {
        guard let draft, draft.origin.x.isFinite, draft.origin.y.isFinite, draft.size.width.isFinite,
              draft.size.height.isFinite, imageSize.width.isFinite, imageSize.height.isFinite,
              imageSize.width >= 1, imageSize.height >= 1 else { return nil }
        let image = CGRect(origin: .zero, size: imageSize)
        let snapped = draft.standardized
        let x0 = max(snapped.minX.rounded(.down), 0), y0 = max(snapped.minY.rounded(.down), 0)
        let x1 = min(snapped.maxX.rounded(.up), image.maxX), y1 = min(snapped.maxY.rounded(.up), image.maxY)
        let area = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        guard area.width >= CGFloat(minimumSide), area.height >= CGFloat(minimumSide) else { return nil }
        if area.width >= image.width, area.height >= image.height { return nil }
        return area
    }
}
