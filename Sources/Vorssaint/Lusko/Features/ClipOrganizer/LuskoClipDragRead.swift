// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer (docs/lusko/WPQ-CLIPBOARD.md §3.6, §6, §1.2). Reading a drop from the DRAG's own pasteboard. The window hands over the drag board
// (`NSPasteboard(name: .drag)`, which holds exactly what the drag source put there while the drop is delivered) and nothing else is read. TEST-LINKED, so
// the shipped path is the one a private pasteboard can drive.
//
//   * THE MARKS COME FROM THE BOARD, NOT FROM THE ITEM PROVIDERS. The providers SwiftUI hands a drop do not carry the concealed or transient mark of the
//     drag source (a drag that was marked secret still produced rows), and a file provider is not reliably a file URL (Finder files arrived as their
//     contents, or as nothing). The board itself has both.
//   * IT FAILS CLOSED. A board that is the general pasteboard, that lists no items, or that lists no types is refused with a message: when the marks
//     cannot be read the drop is not added. A drop is never read first and checked after.
//   * A FILE IS A FILE. An item that carries a file URL is that file, whatever else it also carries (Finder adds the path as text, and an image file also
//     carries pixels), so the outcome is the same as Add Items: an image file stored as an image, any other file or folder kept as a path.

import AppKit
import Foundation
import UniformTypeIdentifiers

/// What a drop carried, read from the drag's own pasteboard.
struct LuskoClipDropSnapshot: LuskoClipDragBoard {
    var types: [String]
    var dragItems: [LuskoClipDragItem]
    var isGeneralPasteboard: Bool { false }
    func typeIdentifiers() -> [String] { types }
    func items() -> [LuskoClipDragItem] { dragItems }
}

enum LuskoClipDragRead {
    /// The drop on this pasteboard, or nil when it cannot be read with its marks (the caller refuses).
    static func snapshot(from board: NSPasteboard) -> LuskoClipDropSnapshot? {
        // The general pasteboard is never a drop. Nothing of it is read.
        guard board.name != .general else { return nil }
        guard let pasteboardItems = board.pasteboardItems, !pasteboardItems.isEmpty else { return nil }
        // Every type on the board and on each item: a mark on one item of several is a mark on the drag.
        var types = (board.types ?? []).map(\.rawValue)
        for item in pasteboardItems { types += item.types.map(\.rawValue) }
        guard !types.isEmpty else { return nil }
        // The marks are checked BEFORE any content is read, so a marked drag costs no read at all.
        if ClipboardHistorySensitiveText.isConcealed(types) || ClipboardHistorySensitiveText.isTransient(types) {
            return LuskoClipDropSnapshot(types: types, dragItems: [])
        }
        let items = pasteboardItems.map(dragItem)
        // LUSKO: a one-time code setup link (WPO-OTP §6.2) is kept out like a marked secret: the items are dropped and the snapshot carries the
        // concealed mark, so the add path refuses the whole drop and never holds the text.
        if items.contains(where: { ClipboardHistorySensitiveText.isOTPProvisioning($0.text ?? "") || ClipboardHistorySensitiveText.isOTPProvisioning($0.webURL?.absoluteString ?? "") }) {
            return LuskoClipDropSnapshot(types: types + [ClipboardHistorySensitiveText.concealedPasteboardType], dragItems: [])
        }
        return LuskoClipDropSnapshot(types: types, dragItems: items)
    }

    /// One pasteboard item as the add path understands it: a file wins over pixels, pixels over an address, an address over text.
    private static func dragItem(_ item: NSPasteboardItem) -> LuskoClipDragItem {
        if let file = fileURL(item) { return LuskoClipDragItem(fileURL: file) }
        for type in imageTypes(of: item) {
            if let data = item.data(forType: type), !data.isEmpty { return LuskoClipDragItem(imageData: data) }
        }
        if let text = item.string(forType: .URL), let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), !url.isFileURL, url.scheme != nil {
            return LuskoClipDragItem(webURL: url)
        }
        if let text = item.string(forType: .string) { return LuskoClipDragItem(text: text) }
        return LuskoClipDragItem()
    }

    private static func fileURL(_ item: NSPasteboardItem) -> URL? {
        guard let text = item.string(forType: .fileURL), let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.isFileURL else { return nil }
        // A file reference ("/.file/id=...") becomes the path it names.
        return ((url as NSURL).filePathURL ?? url).standardizedFileURL
    }

    /// The item's image flavours, PNG and TIFF first.
    private static func imageTypes(of item: NSPasteboardItem) -> [NSPasteboard.PasteboardType] {
        let all = item.types.filter { UTType($0.rawValue)?.conforms(to: .image) == true }
        let preferred: [NSPasteboard.PasteboardType] = [.png, .tiff]
        return preferred.filter(all.contains) + all.filter { !preferred.contains($0) }
    }
}

extension LuskoClipAdd {
    /// A drop on the window or a collection: what to add, or why not. An unreadable board is a refusal, never an empty success.
    static func inputs(fromDragPasteboard board: NSPasteboard) -> Result<[LuskoClipAddInput], LuskoClipAddRefusal> {
        guard let snapshot = LuskoClipDragRead.snapshot(from: board) else { return .failure(.unreadable) }
        return inputs(from: snapshot)
    }
}

extension LuskoClipBrowserModel {
    /// A drop, read from the drag board. `collection` is the row it landed on, nil for the window.
    func drop(dragPasteboard board: NSPasteboard, onCollection collection: String? = nil) {
        add(LuskoClipAdd.inputs(fromDragPasteboard: board), to: collection.map(LuskoClipAddDestination.collection) ?? .history)
    }
}
