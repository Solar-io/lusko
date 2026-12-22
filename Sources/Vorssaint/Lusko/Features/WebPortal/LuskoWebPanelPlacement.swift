// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where a web app's menu bar panel goes, as a PURE FUNCTION.
//
// macOS 26 hosts status items out of process, so the frame of the status item
// button's window is not always trustworthy (its y can be wrong, and
// `NSPopover` anchored on the button then lands clipped above the screen). So
// the only thing taken from the icon is its HORIZONTAL centre, and only when it
// really lies on a screen; the vertical position always comes from the screen's
// `visibleFrame`, which excludes the menu bar by definition.
//
// Foundation-only and test-linked. `Live/LuskoWebMenuBarLive.swift` supplies the
// real screens and carries the frame out.

import Foundation

enum LuskoWebPanelPlacement {
    struct Screen: Equatable {
        let frame: CGRect
        let visibleFrame: CGRect
    }

    static let preferredSize = CGSize(width: 440, height: 600)
    static let minHeight: CGFloat = 300
    /// Space between the menu bar and the panel's top edge.
    static let topGap: CGFloat = 4
    /// Space kept to the screen's left/right edge.
    static let edgeMargin: CGFloat = 8

    /// - Parameters:
    ///   - icon: the status item button's window frame in screen coordinates;
    ///     `nil`, empty, non-finite or off every screen means "unknown".
    ///   - screens: every screen, MAIN SCREEN FIRST.
    ///   - size: the wanted panel size.
    static func frame(icon: CGRect?, screens: [Screen],
                      size: CGSize = preferredSize) -> CGRect {
        let usable = screens.filter { !$0.visibleFrame.isEmpty && Self.isFinite($0.visibleFrame) }
        guard let main = usable.first else {
            return CGRect(origin: .zero, size: size)
        }

        var anchorX: CGFloat?
        var screen = main
        if let icon, !icon.isEmpty, isFinite(icon),
           // On a screen by position; failing that by x alone, because the
           // out-of-process status item can report a good x with a bad y.
           let hit = usable.first(where: {
               $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY))
           }) ?? usable.first(where: {
               icon.midX >= $0.frame.minX && icon.midX < $0.frame.maxX
           }) {
            screen = hit
            anchorX = icon.midX
        }
        let visible = screen.visibleFrame

        // Height: at most the wanted height and the visible height; at least
        // `minHeight`, except where the screen itself is shorter than that.
        let room = visible.height - topGap
        let height = max(min(size.height, room), min(minHeight, room))
        let width = min(size.width, visible.width)

        let margin = min(edgeMargin, max(0, (visible.width - width) / 2))
        let minX = visible.minX + margin
        let maxX = visible.maxX - width - margin
        let wantedX = anchorX.map { $0 - width / 2 } ?? maxX   // fallback: top-right
        let x = min(max(wantedX, minX), max(minX, maxX))

        return CGRect(x: x, y: visible.maxY - topGap - height, width: width, height: height)
    }

    /// Height of the panel's top bar, the part a pinned panel is dragged by. It has to stay on a screen.
    static let barHeight: CGFloat = 38

    /// Where a PINNED panel goes: where the user left it (`savedTopLeft`) when its top bar is still wholly on a
    /// screen, otherwise where an unpinned panel would go (`frame(icon:screens:size:)`), which is always inside the
    /// visible frame. The size is the wanted size, shrunk to that screen's visible frame; the top edge stays put, so a
    /// new size grows the panel downwards.
    static func pinnedFrame(savedTopLeft: CGPoint?, icon: CGRect?, screens: [Screen],
                            size: CGSize = preferredSize) -> CGRect {
        let fallback = frame(icon: icon, screens: screens, size: size)
        guard let saved = savedTopLeft, saved.x.isFinite, saved.y.isFinite, size.width > 0 else { return fallback }
        let usable = screens.filter { !$0.visibleFrame.isEmpty && Self.isFinite($0.visibleFrame) }
        for screen in usable {
            let visible = screen.visibleFrame
            let width = min(size.width, visible.width)
            let bar = CGRect(x: saved.x, y: saved.y - barHeight, width: width, height: barHeight)
            guard visible.contains(bar) else { continue }
            let room = max(0, saved.y - visible.minY)
            let height = max(min(size.height, room), min(minHeight, room))
            return CGRect(x: saved.x, y: saved.y - height, width: width, height: height)
        }
        return fallback
    }

    private static func isFinite(_ r: CGRect) -> Bool {
        r.origin.x.isFinite && r.origin.y.isFinite && r.size.width.isFinite && r.size.height.isFinite
    }
}
