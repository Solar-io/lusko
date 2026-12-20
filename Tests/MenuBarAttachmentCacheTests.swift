// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The production attachment cache and title gate with plain images; no status item is opened.
enum MenuBarAttachmentCacheTests {
    private static func image(_ side: CGFloat) -> NSImage { NSImage(size: NSSize(width: side, height: side)) }

    /// A title shaped like the real one: text, an attachment, text.
    private static func title(_ cache: MenuBarAttachmentCache, image: NSImage, y: CGFloat = -5.7) -> NSAttributedString {
        let result = NSMutableAttributedString(string: " ")
        result.append(cache.attachment(image: image, bounds: NSRect(x: 0, y: y, width: 20, height: 12)))
        result.append(NSAttributedString(string: "  "))
        return result
    }

    static func run(_ suite: TestSuite) {
        let cache = MenuBarAttachmentCache(limit: 3)
        let a = image(20)

        // Without the cache, two renders of identical content never compare equal: the bug.
        func fresh(_ image: NSImage) -> NSAttributedString {
            let attachment = NSTextAttachment()
            attachment.image = image
            return NSAttributedString(attachment: attachment)
        }
        suite.expect(!fresh(a).isEqual(to: fresh(a)),
                     "fresh attachments for the same image compare unequal, which defeated the skip")

        suite.expect(title(cache, image: a).isEqual(to: title(cache, image: a)),
                     "the same image and bounds render an equal title")
        suite.expect(cache.count == 1, "one image and bounds is one cache entry")
        suite.expect(!title(cache, image: a).isEqual(to: title(cache, image: image(20))),
                     "a different image renders a different title")
        suite.expect(!title(cache, image: a, y: -5.9).isEqual(to: title(cache, image: a)),
                     "different bounds render a different title")

        // Growth is bounded; an evicted entry is rebuilt and still self-consistent.
        for side in 1...10 { _ = cache.attachment(image: image(CGFloat(side)), bounds: .zero) }
        suite.expect(cache.count <= 3, "the cache never exceeds its limit")
        suite.expect(title(cache, image: a).isEqual(to: title(cache, image: a)),
                     "after eviction the same render is equal again")

        var symbolMakes = 0
        let make: () -> NSImage? = { symbolMakes += 1; return image(11) }
        let first = cache.symbolImage(key: "cpu|false|false", make: make)
        let second = cache.symbolImage(key: "cpu|false|false", make: make)
        suite.expect(first === second && symbolMakes == 1, "a symbol image is built once per key")
        suite.expect(cache.symbolImage(key: "none", make: { nil }) == nil, "a missing symbol is not cached")

        // The gate: skip identical content, write on change, on external reset, and after forget.
        var gate = StatusTitleGate()
        let one = title(cache, image: a)
        suite.expect(gate.needsWrite(one, key: "main", currentLength: 0), "the first title is written")
        suite.expect(!gate.needsWrite(title(cache, image: a), key: "main", currentLength: one.length),
                     "an identical title is not written again")
        suite.expect(gate.needsWrite(title(cache, image: a, y: -6), key: "main", currentLength: one.length),
                     "a changed title is written")
        suite.expect(!gate.needsWrite(title(cache, image: a, y: -6), key: "main", currentLength: one.length),
                     "the changed title is then remembered")
        suite.expect(gate.needsWrite(title(cache, image: a, y: -6), key: "main", currentLength: 0),
                     "a button whose title was cleared elsewhere is written again")
        suite.expect(gate.needsWrite(title(cache, image: a, y: -6), key: "metric:cpu", currentLength: one.length),
                     "each status item keeps its own remembered title")
        gate.forget(key: "main")
        suite.expect(gate.needsWrite(title(cache, image: a, y: -6), key: "main", currentLength: one.length),
                     "a forgotten title is written again")
        let text = NSAttributedString(string: " 12%")
        _ = gate.needsWrite(text, key: "text", currentLength: text.length)
        suite.expect(!gate.needsWrite(NSAttributedString(string: " 12%"), key: "text", currentLength: text.length),
                     "plain text titles skip too")
        suite.expect(gate.needsWrite(NSAttributedString(string: " 13%"), key: "text", currentLength: text.length),
                     "changed text is written")
    }
}
