// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R6 (docs/lusko/WPR-CLIPBOARD-PANEL.md §4, §5, G26, G28). The panel's pictures: a QuickLook frame for a file, video or sound, on its own
// `LuskoOrganizerThumbnails` instance, so the panel can empty it when it lets go of its rows and a closed panel holds none. Four in flight, memory only, off the main
// thread, and each cancelled when its row leaves. It asks for a thumbnail and nothing else, which is what keeps an iCloud placeholder from being downloaded. APP-ONLY.

import AppKit

@MainActor
enum LuskoClipThumb {
    /// Enough for what one screen of lists shows, twice over. 80 pixels square, so the cost stays small.
    private static let thumbnails = LuskoOrganizerThumbnails(capacity: 400, costLimit: 8 * 1_024 * 1_024)
    /// One size for list and grid: a 32 point tile shows the 40 point picture.
    private static let side = CGFloat(LuskoClipCardMetrics.tileThumbnail)

    static func cached(_ path: String) -> NSImage? { thumbnails.cached(path, side: side) }

    static func load(_ path: String) async -> NSImage? { await thumbnails.image(for: path, side: side) }

    /// The preview card's picture (R8): asked for only when a person asks to look at a file, and let go with the rest. A few, because only one shows at a time.
    private static let pictures = LuskoOrganizerThumbnails(capacity: 8, costLimit: 24 * 1_024 * 1_024)
    private static let pictureSide = LuskoClipPreviewMetrics.maximumWidth

    static func cachedPicture(_ path: String) -> NSImage? { pictures.cached(path, side: pictureSide) }

    static func loadPicture(_ path: String) async -> NSImage? { await pictures.image(for: path, side: pictureSide) }

    static func empty() {
        thumbnails.empty()
        pictures.empty()
    }
}
