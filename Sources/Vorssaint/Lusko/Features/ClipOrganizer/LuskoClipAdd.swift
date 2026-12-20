// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §3.6, §1.2). The store's THIRD insert path: things a person brings in on purpose, by dropping
// them on the window or on a collection, or by choosing them with Add Items. Foundation, ImageIO and UniformTypeIdentifiers only, no AppKit,
// TEST-LINKED.
//
//   * ONE ITEM PER THING. Ten files make ten rows (a ten-file COPY is one row, as upstream keeps it); a block of text is one row however many lines;
//     a folder is one row and is not expanded. An image is stored as `images/<sha256>.png` like a captured one (64 MB source, 16 MB PNG; larger
//     stays a file reference); any other file is a reference to its path and is never copied or read.
//   * IT NEVER READS THE GENERAL PASTEBOARD. A drag has its own board, and only the person's own drop reaches it. A board that says it is the general
//     one is refused before anything is read, so a paste into the window can never become a way past upstream's filters (§1.2).
//   * THE CAPTURE MARKERS APPLY. A drag marked concealed or transient is refused whole, using the same check as capture. The sensitive-text filter
//     that applies to imported text applies to added text.
//   * IT TOUCHES NOTHING OF UPSTREAM'S. An added row is `in_upstream = 0` and never enters `ClipboardHistory.json`. Dropped on a collection it is
//     `in_history = 0` and `confirmed = 1`: permanent, like anything filed by hand. Dropped on the window it is an ordinary unprotected History row.
//   * AT MOST 500 PER ACTION. More adds none and says why. The work is done in transactions of 50, each its own job on the store queue, so captures
//     keep landing between them; one unreadable item skips that item and not the batch.

import CryptoKit
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers

/// One thing a drag carries, as the drag's own board reports it.
struct LuskoClipDragItem: Equatable, Sendable {
    var fileURL: URL?
    var imageData: Data?
    var webURL: URL?
    var text: String?

    init(fileURL: URL? = nil, imageData: Data? = nil, webURL: URL? = nil, text: String? = nil) {
        self.fileURL = fileURL
        self.imageData = imageData
        self.webURL = webURL
        self.text = text
    }
}

/// What the add path may read: a drag's board. The window gives it a snapshot of the drop; nothing here names the pasteboard.
protocol LuskoClipDragBoard {
    /// True for a board that is the general pasteboard. Such a board is never read.
    var isGeneralPasteboard: Bool { get }
    /// Every type identifier on the drag, across its items. Metadata only.
    func typeIdentifiers() -> [String]
    func items() -> [LuskoClipDragItem]
}

enum LuskoClipAddDestination: Equatable, Sendable {
    case history
    case collection(String)
}

enum LuskoClipAddRefusal: Error, Equatable, Sendable {
    case concealed
    case tooMany(Int)
    case generalPasteboard
    case nothingToAdd
    /// The drag held only file promises (Mail attachments, Photos): files that do not exist yet. Adding them is not done on purpose (§3.6), so the person is told to save them first.
    case filePromisesOnly
    /// The drag board could not be read with its marks, so nothing of it was.
    case unreadable
}

/// What one thing to add is, before any of it is read.
enum LuskoClipAddInput: Equatable, Sendable {
    case file(URL)
    case image(Data)
    case text(String)
}

struct LuskoClipAddResult: Equatable, Sendable {
    var added = 0
    var alreadyHere = 0
    var skipped = 0
    var refusal: LuskoClipAddRefusal?

    var summary: String {
        if let refusal { return LuskoClipStrings.addRefused(refusal) }
        return LuskoClipStrings.addSummary(added: added, alreadyHere: alreadyHere, skipped: skipped)
    }
}

enum LuskoClipAdd {
    static let maxItems = 500
    static let transactionSize = 50
    /// Upstream's bounds for a stored image (`ClipboardHistoryService.swift:855-856`).
    static let maxImageSourceBytes = 64 * 1_024 * 1_024
    static let maxPNGBytes = 16 * 1_024 * 1_024

    // MARK: Reading a drag

    /// The list of things to add, or why there is none. Reads only the drag's own board, and only after the markers have been checked.
    static func inputs(from board: LuskoClipDragBoard) -> Result<[LuskoClipAddInput], LuskoClipAddRefusal> {
        guard !board.isGeneralPasteboard else { return .failure(.generalPasteboard) }
        let types = board.typeIdentifiers()
        if ClipboardHistorySensitiveText.isConcealed(types) || ClipboardHistorySensitiveText.isTransient(types) { return .failure(.concealed) }
        var out: [LuskoClipAddInput] = []
        for item in board.items() {
            if let url = item.fileURL, url.isFileURL { out.append(.file(url)) }
            else if let data = item.imageData, !data.isEmpty { out.append(.image(data)) }
            else if let web = item.webURL { out.append(.text(web.absoluteString)) }
            else if let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.text(text)) }
        }
        // LUSKO: a one-time code setup link carries a secret. A drop that holds one is refused whole, like a concealed one (WPO-OTP §6.2).
        for input in out {
            if case .text(let text) = input, ClipboardHistorySensitiveText.isOTPProvisioning(text) { return .failure(.concealed) }
        }
        if out.isEmpty, types.contains(where: isFilePromiseType) { return .failure(.filePromisesOnly) }
        return limited(out)
    }

    /// The flavours a drag source puts on the board for a file it will only write when asked (`NSFilePromiseReceiver.readableDraggedTypes`, and the older promise types).
    static func isFilePromiseType(_ type: String) -> Bool {
        type.hasPrefix("com.apple.pasteboard.promised-file") || type == "com.apple.NSFilePromiseItemMetaData"
            || type == "NSPromiseContentsPboardType" || type == "Apple files promise pasteboard type"
    }

    /// Add Items: the files the person chose.
    static func inputs(fileURLs: [URL]) -> Result<[LuskoClipAddInput], LuskoClipAddRefusal> {
        limited(fileURLs.filter(\.isFileURL).map(LuskoClipAddInput.file))
    }

    private static func limited(_ inputs: [LuskoClipAddInput]) -> Result<[LuskoClipAddInput], LuskoClipAddRefusal> {
        if inputs.isEmpty { return .failure(.nothingToAdd) }
        if inputs.count > maxItems { return .failure(.tooMany(inputs.count)) }
        return .success(inputs)
    }

    // MARK: Making a row

    /// Why one item could not be read. The item is skipped; the batch goes on.
    struct Unreadable: Error {}

    /// The row for one input, built with no store access except the image file, or nil when today's filters leave it out.
    static func prepare(_ input: LuskoClipAddInput, store: LuskoClipStore, filters: LuskoClipImport.Filters, now: Date, inHistory: Bool) throws -> LuskoClipNewItem? {
        switch input {
        case .text(let text):
            let entry = ClipboardHistoryEntry(text: text, copiedAt: now)
            if filters.skips(entry) { return nil }
            guard text.count <= LuskoClipSchema.maxBodyCharacters else { throw Unreadable() }
            return finish(LuskoClipIngest.newItem(entry, origin: .added, store: store, upstreamImages: nil), now: now, inHistory: inHistory)
        case .file(let url):
            return try file(url, store: store, now: now, inHistory: inHistory)
        case .image(let data):
            guard let image = LuskoClipImageData.png(from: data, maxSourceBytes: maxImageSourceBytes, maxPNGBytes: maxPNGBytes) else { throw Unreadable() }
            return try imageItem(image, store: store, now: now, inHistory: inHistory)
        }
    }

    private static func file(_ url: URL, store: LuskoClipStore, now: Date, inHistory: Bool) throws -> LuskoClipNewItem? {
        let path = url.standardizedFileURL.path
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Unreadable() }
        // An image file is stored as an image, when it can be read and is within the limits; otherwise it stays a reference, like any other file.
        if (info.st_mode & S_IFMT) == S_IFREG, ClipboardHistoryImageSupport.isImageFileName(path), Int(info.st_size) <= maxImageSourceBytes {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { throw Unreadable() }
            if let image = LuskoClipImageData.png(from: data, maxSourceBytes: maxImageSourceBytes, maxPNGBytes: maxPNGBytes) {
                return try imageItem(image, store: store, now: now, inHistory: inHistory)
            }
        }
        let entry = ClipboardHistoryEntry(text: "", copiedAt: now, kind: .files, filePaths: [path])
        return finish(LuskoClipIngest.newItem(entry, origin: .added, store: store, upstreamImages: nil), now: now, inHistory: inHistory)
    }

    private static func imageItem(_ image: LuskoClipImageData, store: LuskoClipStore, now: Date, inHistory: Bool) throws -> LuskoClipNewItem? {
        let kept = try store.storeImage(pngData: image.png)
        let result = LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: .image))
        let item = LuskoClipNewItem(origin: .added, kind: .image, column: result.column.rawValue, classifierVersion: LuskoClipClassifier.version, contentHash: kept.hash,
                                    body: nil, preview: "Image \(image.width) x \(image.height)", imageName: kept.name, imageWidth: image.width, imageHeight: image.height,
                                    copiedAt: now)
        return finish(item, now: now, inHistory: inHistory)
    }

    /// An added row belongs to nobody's capture: no upstream id, not upstream's, and History only when it was dropped on the window.
    private static func finish(_ item: LuskoClipNewItem?, now: Date, inHistory: Bool) -> LuskoClipNewItem? {
        guard var item else { return nil }
        item.upstreamID = nil
        item.inUpstream = false
        item.sourceBundleID = nil
        item.pinnedAt = nil
        item.copiedAt = now
        item.inHistory = inHistory
        return item
    }

    // MARK: Putting it in the store

    enum Outcome: Equatable { case added, alreadyHere, skipped }

    /// One input, end to end. Never throws: an item that cannot be made or stored is `.skipped`.
    static func add(_ input: LuskoClipAddInput, to destination: LuskoClipAddDestination, store: LuskoClipStore, filters: LuskoClipImport.Filters, now: Date = Date()) -> Outcome {
        do {
            let history = destination == .history
            guard let item = try prepare(input, store: store, filters: filters, now: now, inHistory: history) else { return .skipped }
            let existing = try store.existingRow(kind: item.kind, contentHash: item.contentHash)
            let row = try store.upsert(item)
            switch destination {
            case .history:
                return existing?.inHistory == true ? .alreadyHere : .added
            case .collection(let id):
                let member = try store.isMember(itemID: row.id, collectionID: id)
                // Filed by hand: confirmed, so it is as permanent as anything the person filed themselves (§6.1).
                guard try store.addToCollection(itemID: row.id, collectionID: id, title: nil, addedBy: "user", confirmed: true, now: now) != nil else { return .skipped }
                return member ? .alreadyHere : .added
            }
        } catch {
            return .skipped
        }
    }
}

// MARK: - The job

/// Adds a list of inputs in transactions of 50, each as its own job on the store queue so other work (a capture) runs between them.
final class LuskoClipAddJob {
    struct Progress: Equatable { var done: Int; var total: Int }

    private let inputs: [LuskoClipAddInput]
    private let destination: LuskoClipAddDestination
    private let store: LuskoClipStore
    private let filters: LuskoClipImport.Filters
    private let queue: DispatchQueue
    private let progress: (Progress) -> Void
    private let finished: (LuskoClipAddResult) -> Void
    private var next = 0
    private var result = LuskoClipAddResult()

    init(inputs: [LuskoClipAddInput], destination: LuskoClipAddDestination, store: LuskoClipStore, filters: LuskoClipImport.Filters, queue: DispatchQueue,
         progress: @escaping (Progress) -> Void, finished: @escaping (LuskoClipAddResult) -> Void) {
        self.inputs = inputs
        self.destination = destination
        self.store = store
        self.filters = filters
        self.queue = queue
        self.progress = progress
        self.finished = finished
    }

    func start() {
        queue.async { self.step() }
    }

    private func step() {
        let end = min(next + LuskoClipAdd.transactionSize, inputs.count)
        let slice = Array(inputs[next..<end])
        // One transaction per slice. The per-item work never throws, so a bad item cannot roll the slice back.
        _ = try? store.transaction {
            for input in slice {
                switch LuskoClipAdd.add(input, to: destination, store: store, filters: filters) {
                case .added: result.added += 1
                case .alreadyHere: result.alreadyHere += 1
                case .skipped: result.skipped += 1
                }
            }
        }
        next = end
        progress(Progress(done: next, total: inputs.count))
        if next < inputs.count {
            queue.async { self.step() }
        } else {
            finished(result)
        }
    }
}

// MARK: - Image bytes

struct LuskoClipImageData {
    var png: Data
    var width: Int
    var height: Int

    /// PNG bytes for image data of any kind ImageIO reads, within upstream's limits; nil when it cannot be read or is too large (the caller then keeps a
    /// file reference). A PNG that is already within bounds is kept byte for byte, so the same picture dropped twice has the same hash.
    static func png(from data: Data, maxSourceBytes: Int, maxPNGBytes: Int) -> LuskoClipImageData? {
        guard data.count <= maxSourceBytes, let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        if (CGImageSourceGetType(source) as String?) == UTType.png.identifier {
            return data.count <= maxPNGBytes ? LuskoClipImageData(png: data, width: width, height: height) : nil
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), output.length <= maxPNGBytes else { return nil }
        return LuskoClipImageData(png: output as Data, width: width, height: height)
    }
}

// MARK: - Store lookups the add path needs

extension LuskoClipStore {
    /// The row with this content, and whether it is in History now.
    func existingRow(kind: LuskoClipKind, contentHash: String) throws -> (id: String, inHistory: Bool)? {
        lock.lock(); defer { lock.unlock() }
        var found: (String, Bool)?
        try query("SELECT id, in_history FROM items WHERE kind = ? AND content_hash = ?", [.text(kind.rawValue), .text(contentHash)], deadline: nil) {
            if let id = Self.text($0, 0) { found = (id, sqlite3_column_int64($0, 1) != 0) }
            return false
        }
        return found
    }

    func isMember(itemID: String, collectionID: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        return try scalar("SELECT count(*) FROM collection_items WHERE item_id = ? AND collection_id = ? AND deleted_at IS NULL", [.text(itemID), .text(collectionID)]) == 1
    }
}
