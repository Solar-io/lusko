// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, QR (docs/lusko/WPQ-CLIPBOARD.md §2.6, §3.5, §11). Rich text: how the formatting of a copy reaches the store, how a formatted
// paste is built, and how the preview shows it. TEST-LINKED. Nothing here reads the general pasteboard by name: the board is handed in, so a test
// reads a private one and the app hands over `NSPasteboard.general` on upstream's own lane.
//
//   * A READ STARTS ONLY FROM `capturedEntry`, which upstream sends after every privacy filter has passed, so a concealed, transient, ignored or filtered
//     copy never starts one. The read is a SECOND read of the pasteboard, so it is made safe by proving nothing changed: the change count must equal the
//     one the poll accepted (line 5) before and after, the types must still be neither concealed nor transient, and the plain text must still be the
//     entry's text. Any failed step discards everything; the row is already stored as plain text, so a capture never fails or waits for rich text.
//   * RTF AND HTML ARE KEPT AS BYTES, WHOLE OR NOT AT ALL. HTML is never parsed or rendered by Lusko: no HTML import, no web view (Q65).
//   * A FORMATTED PASTE IS ONE NSPasteboardItem (RTF, HTML and plain text) armed for upstream's own write path (lines 6 to 8) for exactly one call.

import AppKit
import Foundation

/// The two flavours a copy carried, as the source app wrote them.
struct LuskoClipRichPayload: Equatable, Sendable {
    var rtf: Data?
    var html: Data?

    var hasFlavours: Bool { rtf != nil || html != nil }
}

/// What a rich read looks at. `NSPasteboard` is one; a test's board is another.
protocol LuskoClipRichBoard: AnyObject {
    var changeCount: Int { get }
    var typeNames: [String] { get }
    var plainString: String? { get }
    func flavour(_ type: String) -> Data?
}

extension NSPasteboard: LuskoClipRichBoard {
    var typeNames: [String] { (types ?? []).map(\.rawValue) }
    var plainString: String? { string(forType: .string) }
    func flavour(_ type: String) -> Data? { data(forType: NSPasteboard.PasteboardType(type)) }
}

enum LuskoClipRich {
    static let rtfType = "public.rtf"
    static let htmlType = "public.html"
    /// Past this many plain characters nothing is read: a source app renders promised flavours on demand (§3.5).
    static let maxPlainCharacters = 256_000
    /// Each flavour at most this, dropped whole above it.
    static let maxFlavourBytes = LuskoClipStore.maxFlavourBytes
    /// The read gives up delivering after this long; it cannot interrupt a call already blocked (§14 risks).
    static let readDeadline: TimeInterval = 2
    /// An RTF payload is parsed for the preview only up to this size (§3.5).
    static let previewLimit = 1_048_576

    /// The whole check-read-check sequence, on the pasteboard lane. nil when any step fails or there is nothing to keep.
    static func read(board: LuskoClipRichBoard, accepted: Int, text: String) -> LuskoClipRichPayload? {
        guard board.changeCount == accepted else { return nil }
        let types = board.typeNames
        guard !ClipboardHistorySensitiveText.isConcealed(types), !ClipboardHistorySensitiveText.isTransient(types) else { return nil }
        guard board.plainString?.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return nil }
        // A one-time code setup link is never kept, formatted or not (WPO-OTP §6.2).
        guard !ClipboardHistorySensitiveText.isOTPProvisioning(text) else { return nil }
        let payload = LuskoClipRichPayload(rtf: whole(board.flavour(rtfType)), html: whole(board.flavour(htmlType)))
        guard board.changeCount == accepted else { return nil }
        return payload.hasFlavours ? payload : nil
    }

    /// A flavour over the limit is dropped, never cut: a truncated RTF or HTML document is corrupt.
    static func whole(_ data: Data?) -> Data? {
        guard let data, !data.isEmpty, data.count <= maxFlavourBytes else { return nil }
        return data
    }
}

// MARK: - Capture

/// Where the reads happen. The app's lane is upstream's `GeneralPasteboardAccess` (`Live/LuskoClipRichPaste.swift`); a test's runs inline.
struct LuskoClipRichLane {
    /// `work` runs off the main thread. `then` gets its result on main, or nil when the deadline passed first. `didFinish` runs on main when the
    /// work actually ended, which is when the next read may start.
    var run: (_ work: @escaping () -> LuskoClipRichPayload?, _ then: @escaping (LuskoClipRichPayload?) -> Void, _ didFinish: @escaping () -> Void) -> Void
}

/// What the engine hands over so the capture sink can read: the board, the lane and the setting.
struct LuskoClipRichSource {
    var board: LuskoClipRichBoard
    var lane: LuskoClipRichLane
    /// `mixer.clip.keepRichText`.
    var keepFormatting: () -> Bool
}

struct LuskoClipRichJob: Equatable {
    var entryID: UUID
    var text: String
    var accepted: Int
}

/// Main thread. One read in flight at a time, and a newer capture replaces one still waiting.
final class LuskoClipRichCapture {
    private let source: LuskoClipRichSource
    private let attach: (LuskoClipRichJob, LuskoClipRichPayload) -> Void
    private let lock = NSLock()
    private var acceptedCount: Int?
    private var inFlight = false
    private var waiting: LuskoClipRichJob?

    init(source: LuskoClipRichSource, attach: @escaping (LuskoClipRichJob, LuskoClipRichPayload) -> Void) {
        self.source = source
        self.attach = attach
    }

    /// Line 5, through the bridge: the change count the poll accepted, which every filter has not yet looked at. Only remembered, never read.
    func noteAccepted(_ count: Int) {
        lock.lock(); acceptedCount = count; lock.unlock()
    }

    /// `capturedEntry` fired, so every filter passed. The row job is already queued; this queues at most one read.
    func captured(_ entry: ClipboardHistoryEntry) {
        lock.lock()
        let accepted = acceptedCount
        acceptedCount = nil
        lock.unlock()
        guard let accepted, source.keepFormatting(), entry.kind == .text, entry.text.count <= LuskoClipRich.maxPlainCharacters else { return }
        enqueue(LuskoClipRichJob(entryID: entry.id, text: entry.text, accepted: accepted))
    }

    private func enqueue(_ job: LuskoClipRichJob) {
        lock.lock()
        if inFlight {
            waiting = job
            lock.unlock()
            return
        }
        inFlight = true
        lock.unlock()
        start(job)
    }

    private func start(_ job: LuskoClipRichJob) {
        let board = source.board
        source.lane.run({ LuskoClipRich.read(board: board, accepted: job.accepted, text: job.text) },
                        { [attach] payload in if let payload { attach(job, payload) } },
                        { [weak self] in self?.finished() })
    }

    private func finished() {
        lock.lock()
        let next = waiting
        waiting = nil
        inFlight = next != nil
        lock.unlock()
        if let next { start(next) }
    }
}

// MARK: - Formatted paste

enum LuskoClipRichPlan {
    /// Store queue. What a formatted paste restores, or nil when this paste is plain: ⌥Return, a multi-selection, an image or files. An item with
    /// nothing kept (imported, captured with the setting off, the rich read failed) gets an EMPTY payload, which arms nothing.
    /// `textRewritten` is a cleaned link (`LuskoClipLinkPaste`): the stored formatting would put the trackers back, so nothing is armed.
    static func payload(plain: Bool, items: [LuskoClipItem], textRewritten: Bool = false, fetch: (String) -> LuskoClipRichPayload?) -> LuskoClipRichPayload? {
        guard !plain, !textRewritten, items.count == 1, let item = items.first, item.row.kind == .text, item.row.hasRich else { return nil }
        return fetch(item.row.id) ?? LuskoClipRichPayload()
    }

    /// Main thread, immediately before upstream's copy call. True when the next `plannedWrite` for this single entry will carry the flavours.
    @discardableResult
    static func arm(payload: LuskoClipRichPayload?, entries: [ClipboardHistoryEntry]) -> Bool {
        guard let payload, payload.hasFlavours, entries.count == 1, let entry = entries.first, entry.kind == .text,
              let object = pasteboardItem(text: entry.text, payload: payload) else { return false }
        LuskoClipBridge.arm(entryID: entry.id, objects: [object])
        return true
    }

    /// One item holding RTF, HTML and plain text, checked on a private pasteboard to read back as all three (§11).
    static func pasteboardItem(text: String, payload: LuskoClipRichPayload) -> NSPasteboardItem? {
        let item = NSPasteboardItem()
        if let rtf = payload.rtf, !item.setData(rtf, forType: .rtf) { return nil }
        if let html = payload.html, !item.setData(html, forType: .html) { return nil }
        guard item.setString(text, forType: .string) else { return nil }
        return item
    }
}

// MARK: - Preview

/// What the preview shows for a formatted item (§3.5). Only an RTF payload up to 1 MB is parsed, with Apple's RTF reader, off the main thread and
/// only once the item is selected. Anything else formatted shows plain text with a mark. HTML is never parsed.
enum LuskoClipRichPreview {
    case formatted(NSAttributedString)
    case plainMarked

    /// nil for an item that has nothing kept, which previews as its text with no mark.
    static func make(_ payload: LuskoClipRichPayload?) -> LuskoClipRichPreview? {
        guard let payload, payload.hasFlavours else { return nil }
        guard let rtf = payload.rtf, rtf.count <= LuskoClipRich.previewLimit,
              let parsed = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else {
            return .plainMarked
        }
        return .formatted(parsed)
    }
}
