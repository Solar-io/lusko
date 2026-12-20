// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// How big the command bar's window is. The person sets it by dragging the
// bar's sides and bottom, or with Width and Height in Settings; the screen the
// bar opens on has the last word, so a size chosen on a large display never
// runs off a laptop's. Foundation-only so the self-test runner covers it;
// `CommandBarService` holds the window.

import Foundation

enum LuskoCommandBarSize {
    /// the maintainer, 2026-11-21: "default to 650px by 650px".
    static let defaultSize = CGSize(width: 650, height: 650)
    /// Narrower than this and the footer's key hints and the rows' captions
    /// stop fitting on one line; shorter and fewer than five rows show under
    /// the field and the category chips.
    static let minimumSize = CGSize(width: 480, height: 360)
    /// A ceiling on what is stored, not on what is shown: the screen decides
    /// that. Larger than any display macOS drives at its default scaling.
    static let maximumSide: CGFloat = 4000
    /// The bar keeps this far from every edge of the screen, the same 16 pt
    /// `CommandBarPreferences.clampedPanelOrigin` keeps.
    static let screenMargin: CGFloat = 16
    /// What one click of a Settings stepper adds or takes away.
    static let step: CGFloat = 10

    // MARK: - Stored

    /// A stored size, made safe. Nothing stored (0), or a value that is not a
    /// size at all, falls back to the default for that side alone; a value
    /// outside the allowed range is pulled into it.
    static func stored(width: Double, height: Double) -> CGSize {
        CGSize(width: side(width, fallback: defaultSize.width, minimum: minimumSize.width),
               height: side(height, fallback: defaultSize.height, minimum: minimumSize.height))
    }

    /// One side as Settings writes it: whole points, inside the allowed range.
    static func clampedSide(_ value: Double, minimum: CGFloat) -> Double {
        Double(side(value, fallback: minimum, minimum: minimum))
    }

    private static func side(_ value: Double, fallback: CGFloat, minimum: CGFloat) -> CGFloat {
        guard value.isFinite, value > 0 else { return fallback }
        return min(max(CGFloat(value).rounded(), minimum), maximumSide)
    }

    static func load(from defaults: UserDefaults) -> CGSize {
        stored(width: defaults.double(forKey: DefaultsKey.luskoCommandBarWidth),
               height: defaults.double(forKey: DefaultsKey.luskoCommandBarHeight))
    }

    static func save(_ size: CGSize, to defaults: UserDefaults) {
        let safe = stored(width: Double(size.width), height: Double(size.height))
        defaults.set(Double(safe.width), forKey: DefaultsKey.luskoCommandBarWidth)
        defaults.set(Double(safe.height), forKey: DefaultsKey.luskoCommandBarHeight)
    }

    /// Back to 650 by 650: the registered default answers once the stored
    /// values are gone.
    static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: DefaultsKey.luskoCommandBarWidth)
        defaults.removeObject(forKey: DefaultsKey.luskoCommandBarHeight)
    }

    // MARK: - On a screen

    /// The room a screen leaves the bar, with the margin kept on every side.
    static func room(in visibleFrame: CGRect) -> CGSize {
        CGSize(width: max(0, visibleFrame.width - screenMargin * 2),
               height: max(0, visibleFrame.height - screenMargin * 2))
    }

    /// What the bar opens at on this screen: the stored size, cut down to the
    /// room the screen leaves. A screen smaller than the minimum wins over the
    /// minimum, because a bar that runs off the screen cannot be used at all.
    static func fitted(_ size: CGSize, in visibleFrame: CGRect) -> CGSize {
        let safe = stored(width: Double(size.width), height: Double(size.height))
        let room = room(in: visibleFrame)
        return CGSize(width: min(safe.width, room.width), height: min(safe.height, room.height))
    }

    // MARK: - Resizing by hand

    /// Where a resize drag started. There is no top edge on purpose: the field
    /// is the top of the bar and never moves under the caret.
    enum Edge: Equatable {
        case left, right, bottom, bottomLeft, bottomRight

        var changesWidth: Bool { self != .bottom }
        var changesHeight: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
        /// -1 for the left side, +1 for the right, 0 for the bottom.
        var horizontalSign: CGFloat {
            switch self {
            case .left, .bottomLeft: return -1
            case .right, .bottomRight: return 1
            case .bottom: return 0
            }
        }
    }

    /// The frame a resize drag gives the bar, `delta` being how far the
    /// pointer has moved since the drag began (screen points, y up).
    ///
    /// The sides move together around the centre, so a bar that opens centred
    /// on the screen, or under the island, stays centred, and the side under
    /// the pointer follows it exactly. The bottom moves alone, below a field
    /// that stays put. A compact bar is only ever as tall as its field, so its
    /// height is locked and only the sides resize it.
    static func resized(_ start: CGRect, edge: Edge, by delta: CGSize,
                        heightLocked: Bool, in visibleFrame: CGRect) -> CGRect {
        let room = room(in: visibleFrame)
        var frame = start

        if edge.changesWidth {
            let wanted = start.width + 2 * edge.horizontalSign * delta.width
            let width = bounded(wanted, minimum: minimumSize.width, maximum: room.width,
                                current: start.width)
            frame.size.width = width
            frame.origin.x = start.midX - width / 2
            // Wider than the space between the centre and the nearer screen
            // edge: the bar slides inward instead of running off.
            let minX = visibleFrame.minX + screenMargin
            let maxX = max(minX, visibleFrame.maxX - screenMargin - width)
            frame.origin.x = min(max(frame.origin.x, minX), maxX).rounded()
        }

        if edge.changesHeight, !heightLocked {
            // Down is negative y, and dragging down makes the bar taller.
            let wanted = start.height - delta.height
            let below = start.maxY - (visibleFrame.minY + screenMargin)
            let height = bounded(wanted, minimum: minimumSize.height, maximum: below,
                                 current: start.height)
            frame.size.height = height
            frame.origin.y = start.maxY - height
        }
        return frame
    }

    /// Inside [minimum, maximum], except that a bar already smaller than the
    /// minimum (a small screen fitted it) may not be shrunk further, nor grown
    /// past what the screen has room for.
    private static func bounded(_ value: CGFloat, minimum: CGFloat, maximum: CGFloat,
                                current: CGFloat) -> CGFloat {
        let floor = min(minimum, current)
        let ceiling = max(floor, maximum)
        return min(max(value.rounded(), floor), ceiling)
    }

    /// What to store once a resize ends: only the sides the drag moved. A
    /// width chosen on a large display survives a drag of the bottom edge on a
    /// small one, where the bar showed narrower than the stored width.
    static func storing(_ shown: CGSize, edge: Edge, heightLocked: Bool, over saved: CGSize) -> CGSize {
        CGSize(width: edge.changesWidth ? shown.width : saved.width,
               height: edge.changesHeight && !heightLocked ? shown.height : saved.height)
    }
}
