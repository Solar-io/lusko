// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §4.1 layer 3, §9 "Writer never uses the clipboard except in Manual paste, which
// restores it"). PURE and TEST-LINKED: it takes the pasteboard as an argument, so the tests run it against a private
// named pasteboard (the real NSPasteboard code, no Accessibility grant, nobody's clipboard touched) and the app runs it
// against the general one on upstream's pasteboard lane.
//
// A snapshot is every item with every flavor's bytes. If any advertised flavor cannot be read whole, there is no
// snapshot and the caller does nothing: an incomplete copy of the user's clipboard is worse than no fix. The hash is
// what the acceptance test compares before and after.

import AppKit

struct LuskoWriterClipboardSnapshot: Equatable {
    /// One dictionary per pasteboard item: flavor identifier to its bytes.
    var items: [[String: Data]]

    var isEmpty: Bool { items.isEmpty }
}

enum LuskoWriterClipboard {
    static func snapshot(of pasteboard: NSPasteboard) -> LuskoWriterClipboardSnapshot? {
        guard let items = pasteboard.pasteboardItems else {
            return pasteboard.types?.isEmpty == false ? nil : LuskoWriterClipboardSnapshot(items: [])
        }
        var copy = [[String: Data]]()
        for item in items {
            var flavors = [String: Data]()
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil }
                flavors[type.rawValue] = data
            }
            copy.append(flavors)
        }
        return LuskoWriterClipboardSnapshot(items: copy)
    }

    /// Replaces whatever is on the pasteboard with the snapshot. An empty snapshot empties the pasteboard.
    @discardableResult
    static func restore(_ snapshot: LuskoWriterClipboardSnapshot, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return true }
        let items: [NSPasteboardItem] = snapshot.items.map { flavors in
            let item = NSPasteboardItem()
            for (type, data) in flavors.sorted(by: { $0.key < $1.key }) {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }
        return pasteboard.writeObjects(items)
    }

    /// FNV-1a 64 over item count, flavor names (sorted) and bytes, with separators so moving a byte between two
    /// flavors changes the hash. Stable across runs, which `Hasher` is not.
    static func hash(_ snapshot: LuskoWriterClipboardSnapshot) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        func feed(_ byte: UInt8) { h ^= UInt64(byte); h = h &* 0x0000_0100_0000_01b3 }
        func feed(_ data: Data) { for b in data { feed(b) } }
        func feed(number n: Int) {
            for shift in stride(from: 0, to: 64, by: 8) { feed(UInt8((UInt64(n) >> UInt64(shift)) & 0xff)) }
        }
        feed(number: snapshot.items.count)
        for flavors in snapshot.items {
            feed(number: flavors.count)
            for (type, data) in flavors.sorted(by: { $0.key < $1.key }) {
                feed(Data(type.utf8)); feed(0xff)
                feed(number: data.count); feed(data); feed(0xfe)
            }
        }
        return h
    }
}
