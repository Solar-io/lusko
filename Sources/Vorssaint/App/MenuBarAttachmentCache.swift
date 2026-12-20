// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Remembers the last title written to each status button.
///
/// Comparing a new title with `button.attributedTitle` never matches: the
/// button's cell stores its own copy with extra attributes, so even identical
/// content reads as different and every tick re-laid-out the status item
/// (`-[NSStatusItem _updateReplicants]` was the top main-thread cost). The
/// gate compares against what was last written instead.
struct StatusTitleGate {
    private var applied: [String: NSAttributedString] = [:]

    /// True when `title` must be written to the button under `key`.
    /// `currentLength` is the button's live title length: a mismatch means
    /// something else changed the button, so the title is written again.
    mutating func needsWrite(_ title: NSAttributedString, key: String, currentLength: Int) -> Bool {
        if let last = applied[key], currentLength == last.length, last.isEqual(to: title) {
            return false
        }
        applied[key] = title.copy() as? NSAttributedString ?? title
        return true
    }

    mutating func forget(key: String) { applied.removeValue(forKey: key) }
}

/// Hands out one shared attachment string per (image, bounds).
///
/// `NSTextAttachment` compares by identity, so a title rebuilt every sample
/// with fresh attachments is never `isEqual` to the one already on the status
/// button, even when every rendered value is unchanged. The no-op-write guard
/// in `StatusItemController` then never fires and AppKit re-lays-out and
/// re-snapshots the status item on every tick. Reusing the attachment for the
/// same cached image makes identical content compare equal.
final class MenuBarAttachmentCache {
    static let shared = MenuBarAttachmentCache()

    private struct Key: Hashable {
        let image: ObjectIdentifier
        let x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat
    }

    private var entries: [Key: NSAttributedString] = [:]
    private var symbols: [String: NSImage] = [:]
    let limit: Int

    init(limit: Int = 300) { self.limit = limit }

    var count: Int { entries.count }

    /// Entries retain their image through the attachment, so an
    /// `ObjectIdentifier` can never be recycled while its entry exists.
    func attachment(image: NSImage, bounds: NSRect) -> NSAttributedString {
        let key = Key(image: ObjectIdentifier(image),
                      x: bounds.origin.x, y: bounds.origin.y,
                      width: bounds.size.width, height: bounds.size.height)
        if let cached = entries[key] { return cached }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = bounds
        let string = NSAttributedString(attachment: attachment)
        if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
        entries[key] = string
        return string
    }

    /// One image per symbol key, so a symbol attachment is stable too.
    func symbolImage(key: String, make: () -> NSImage?) -> NSImage? {
        if let cached = symbols[key] { return cached }
        guard let image = make() else { return nil }
        if symbols.count >= limit { symbols.removeAll(keepingCapacity: true) }
        symbols[key] = image
        return image
    }
}
