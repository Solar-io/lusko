// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The floating mini player's sizes, and where it sits. It is parked by hand, remembers its place, and is always brought
// back onto a screen that exists. TEST-LINKED.

import Foundation

enum LuskoNowPlayingMiniSize: String, CaseIterable, Equatable, Sendable {
    case small, medium, large

    /// The cover is square and as wide as the player.
    var side: Double {
        switch self {
        case .small: return 168
        case .medium: return 212
        case .large: return 272
        }
    }

    /// The song, the artist and the buttons under the cover.
    static let captionHeight = 100.0

    var size: CGSize { CGSize(width: side, height: side + Self.captionHeight) }
}

enum LuskoNowPlayingMiniPlacement {
    static let margin = 20.0

    /// - Parameters:
    ///   - saved: where the person left it, or nil the first time (the main screen's bottom right corner).
    ///   - screens: each screen's usable area, the main one first.
    static func frame(size: CGSize, saved: CGPoint?, screens: [CGRect]) -> CGRect {
        guard let main = screens.first else { return CGRect(origin: saved ?? .zero, size: size) }
        guard let saved else {
            return CGRect(x: main.maxX - size.width - margin, y: main.minY + margin, width: size.width, height: size.height)
        }
        let wanted = CGRect(origin: saved, size: size)
        let best = screens.max { overlap($0, wanted) < overlap($1, wanted) } ?? main
        return fitted(wanted, into: overlap(best, wanted) > 0 ? best : main)
    }

    /// A new size keeps the corner that is nearest the screen's edge, so a player parked in a corner stays in it.
    static func resized(_ frame: CGRect, to size: CGSize, in screen: CGRect) -> CGRect {
        let nearRight = screen.maxX - frame.maxX < frame.minX - screen.minX
        let nearTop = screen.maxY - frame.maxY < frame.minY - screen.minY
        let origin = CGPoint(x: nearRight ? frame.maxX - size.width : frame.minX,
                             y: nearTop ? frame.maxY - size.height : frame.minY)
        return fitted(CGRect(origin: origin, size: size), into: screen)
    }

    private static func overlap(_ screen: CGRect, _ frame: CGRect) -> Double {
        let shared = screen.intersection(frame)
        return shared.isNull ? 0 : shared.width * shared.height
    }

    /// Whole, never squeezed: the smallest screen a Mac has is taller than the largest size.
    private static func fitted(_ frame: CGRect, into screen: CGRect) -> CGRect {
        CGRect(x: max(screen.minX, min(frame.minX, screen.maxX - frame.width)),
               y: max(screen.minY, min(frame.minY, screen.maxY - frame.height)),
               width: frame.width, height: frame.height)
    }
}
