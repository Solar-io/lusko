// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R6 (gaps file §4.4, G21, G39). A row of tiles: one table row that holds the tiles of one grid line, or the glyphs of one line of the short-pin strip.
// Each is a whole `LuskoClipCardCell`, with its own hover, input and menu, so a grid needs nothing a list does not have. The tile itself is drawn in `LuskoClipCards.swift`.
// APP-ONLY.

import AppKit

final class LuskoClipTileRow: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("mixer.clip.tiles")

    private(set) var cells: [LuskoClipCardCell] = []
    private var used = 0
    private var slots = 1
    private var strip = false
    private var scale: CGFloat = 1

    override var isFlipped: Bool { true }

    /// `count` tiles in a row made for `slots`, so a short last row keeps the same tile width.
    func arrange(count: Int, slots: Int, strip: Bool, scale: CGFloat) {
        used = count
        self.slots = max(slots, 1)
        self.strip = strip
        self.scale = scale
        while cells.count < count {
            let cell = LuskoClipCardCell()
            cells.append(cell)
            addSubview(cell)
        }
        for (index, cell) in cells.enumerated() { cell.isHidden = index >= count }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let gap = strip ? 0 : CGFloat(LuskoClipCardMetrics.tileGap) * scale
        let width = strip ? CGFloat(LuskoClipCardMetrics.stripCell) * scale : (bounds.width - gap * CGFloat(slots - 1)) / CGFloat(slots)
        for (index, cell) in cells.prefix(used).enumerated() {
            cell.frame = NSRect(x: (width + gap) * CGFloat(index), y: 0, width: width, height: bounds.height)
        }
    }
}
