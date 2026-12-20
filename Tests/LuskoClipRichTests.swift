// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, QR (docs/lusko/WPQ-CLIPBOARD.md §13.2): rich text. Run with `./build.sh --test-suite=lusko-clip-rich`. The privacy cases run
// UPSTREAM'S OWN production capture (the generated `ClipboardCaptureRestoreTests.Service`, against a private pasteboard) with the real
// `LuskoClipEngine` attached to its `capturedEntry`, so "a skipped copy is never read" is proved against the shipped filters and line 5, not a copy of
// them. The paste cases run upstream's real `plannedWrite` (the generated `ClipboardPlannedWriteContract`, with line 6 in it) and write the result to a
// private pasteboard. The cases of Q48 to Q51 use a scripted board, because the real one cannot hold a count still while the types change under it.
// Every case names the mutation it kills (Q47 to Q54, Q61 to Q63, Q65); the record is `Tests/LuskoClipRichMutations.sh`. The cases with no Q number
// guard the same seam from the other side. Every zero-rows case first stores an ordinary copy through the same pipeline, so "nothing arrived" cannot be
// the result of a pipeline that never worked. Expectations are hand-worked values.

import AppKit
import Combine
import Foundation

enum LuskoClipRichTests {
    /// The number of cases `run` starts; the suite fails if it started a different number (a runner that skipped cases reports success).
    static let expectedCases = 23

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipRich.capturedFormattingIsAttached") { capturedFormattingIsAttached(suite) }
        named("ClipRich.skippedCopyNeverRead") { skippedCopyNeverRead(suite) }
        named("ClipRich.changedGenerationDropsPayload") { changedGenerationDropsPayload(suite) }
        named("ClipRich.changeDuringReadDropsPayload") { changeDuringReadDropsPayload(suite) }
        named("ClipRich.concealedAtReadDropsPayload") { concealedAtReadDropsPayload(suite) }
        named("ClipRich.textMismatchDropsPayload") { textMismatchDropsPayload(suite) }
        named("ClipRich.noAcceptedCountNoPayload") { noAcceptedCountNoPayload(suite) }
        named("ClipRich.oversizeDroppedWhole") { oversizeDroppedWhole(suite) }
        named("ClipRich.longTextSkipsRead") { longTextSkipsRead(suite) }
        named("ClipRich.keepRichTextOffReadsNothing") { keepRichTextOffReadsNothing(suite) }
        named("ClipRich.oneReadInFlightNewerReplacesQueued") { oneReadInFlightNewerReplacesQueued(suite) }
        named("ClipRich.previewRules") { previewRules(suite) }
        named("ClipRich.modelPreviewIsParsedForTheSelectedItem") { modelPreviewIsParsedForTheSelectedItem(suite) }
        named("ClipRich.noHTMLImport") { noHTMLImport(suite) }
        named("ClipPaste.pastePlainWritesNoFlavours") { pastePlainWritesNoFlavours(suite) }
        named("ClipPaste.oneShotConsumed") { oneShotConsumed(suite) }
        named("ClipPaste.importedRowPastesText") { importedRowPastesText(suite) }
        named("ClipPaste.multiSelectionStaysPlain") { multiSelectionStaysPlain(suite) }
        named("ClipPaste.formattedRoundTrip") { formattedRoundTrip(suite) }
        named("ClipPaste.flavorsFollowWriteContract") { flavorsFollowWriteContract(suite) }
        named("ClipRich.previewLegibleInBothAppearances") { previewLegibleInBothAppearances(suite) }
        named("ClipTheme.everyTextClearsContrast") { everyTextClearsContrast(suite) }
        named("ClipRich.testSuiteRanTheExpectedCases") { suite.expect(ran == expectedCases, "the suite started \(ran) cases, expected \(expectedCases)") }
    }

    // MARK: Fixtures

    private typealias Capture = ClipboardCaptureRestoreTests
    private static let base = Date(timeIntervalSince1970: 1_700_000_000)

    private static let rtfBytes = Data(#"{\rtf1\ansi {\b Hello} formatted}"#.utf8)
    private static let htmlBytes = Data("<html><body><b>Hello</b> <img src=\"http://127.0.0.1:9/never\"> formatted</body></html>".utf8)

    private static func withRoot(_ body: (URL) -> Void) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-rich-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        body(root)
    }

    private static func openStore(_ root: URL) -> LuskoClipStore? {
        try? LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer", isDirectory: true))
    }

    /// Runs the lane inline: the work, then the result, then "finished".
    private static let inlineLane = LuskoClipRichLane { work, then, didFinish in
        let value = work()
        then(value)
        didFinish()
    }

    /// A board that counts every access, and can be scripted: the count it reports on each read, a hook on every flavour read, types and text.
    private final class ScriptedBoard: LuskoClipRichBoard {
        var counts: [Int]
        var types = ["public.utf8-plain-text", "public.rtf", "public.html"]
        var string: String?
        var flavours: [String: Data] = [:]
        var onFlavour: ((String) -> Void)?
        private(set) var accesses = 0
        private(set) var flavourReads = 0
        private var countReads = 0

        init(count: Int = 7, text: String? = "hello", rtf: Data? = LuskoClipRichTests.rtfBytes, html: Data? = LuskoClipRichTests.htmlBytes) {
            counts = [count]
            string = text
            if let rtf { flavours["public.rtf"] = rtf }
            if let html { flavours["public.html"] = html }
        }

        var changeCount: Int {
            accesses += 1
            defer { countReads += 1 }
            return counts[min(countReads, counts.count - 1)]
        }
        var typeNames: [String] { accesses += 1; return types }
        var plainString: String? { accesses += 1; return string }
        func flavour(_ type: String) -> Data? {
            accesses += 1
            flavourReads += 1
            onFlavour?(type)
            return flavours[type]
        }
    }

    /// The real pasteboard type, counted: wraps a private `NSPasteboard` and counts every look the rich read takes at it.
    private final class CountingBoard: LuskoClipRichBoard {
        let board: NSPasteboard
        private(set) var accesses = 0
        init(_ board: NSPasteboard) { self.board = board }
        func reset() { accesses = 0 }
        var changeCount: Int { accesses += 1; return board.changeCount }
        var typeNames: [String] { accesses += 1; return board.typeNames }
        var plainString: String? { accesses += 1; return board.plainString }
        func flavour(_ type: String) -> Data? { accesses += 1; return board.flavour(type) }
    }

    /// A store and a capture object on a scripted board, attached inline. No upstream code: this is the reader and its guards on their own.
    private final class ReaderRig {
        let store: LuskoClipStore
        let board: ScriptedBoard
        let capture: LuskoClipRichCapture

        init?(root: URL, board: ScriptedBoard, keep: Bool = true, lane: LuskoClipRichLane = LuskoClipRichTests.inlineLane) {
            guard let store = LuskoClipRichTests.openStore(root.appendingPathComponent(UUID().uuidString, isDirectory: true)) else { return nil }
            self.store = store
            self.board = board
            capture = LuskoClipRichCapture(source: LuskoClipRichSource(board: board, lane: lane, keepFormatting: { keep }), attach: { job, payload in
                guard let id = store.itemID(upstreamID: job.entryID.uuidString) else { return }
                _ = try? store.attachRich(itemID: id, rtf: payload.rtf, html: payload.html, contentHash: LuskoClipStore.contentHash(text: job.text))
            })
        }

        deinit { store.close() }

        /// The captured row for `text`, stored the way `capturedEntry` would have stored it.
        func capturedEntry(_ text: String) -> ClipboardHistoryEntry? {
            let entry = ClipboardHistoryEntry(text: text, copiedAt: LuskoClipRichTests.base)
            guard let item = LuskoClipIngest.newItem(entry, origin: .capture, store: store, upstreamImages: nil), (try? store.upsert(item)) != nil else { return nil }
            return entry
        }

        func rich(_ entry: ClipboardHistoryEntry) -> (rtf: Data?, html: Data?)? {
            store.itemID(upstreamID: entry.id.uuidString).flatMap { store.rich(forItem: $0) }
        }
    }

    /// Upstream's production capture, with the real engine attached to its two subjects, reading the formatting through a counting board.
    private final class CaptureRig {
        let service: Capture.Service
        let engine: LuskoClipEngine
        let counting = CountingBoard(Capture.Fixture.NSPasteboard.general)
        var store: LuskoClipStore? { engine.store }

        init(root: URL, keep: Bool = true) {
            let board = Capture.Fixture.NSPasteboard.general
            board.clearContents()
            Capture.Fixture.Sources.shared.excluded = false
            Capture.Fixture.Sources.shared.bundleID = "com.example.editor"
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
            service = Capture.Service()
            service.captureIfChanged()
            let source = LuskoClipRichSource(board: counting, lane: LuskoClipRichTests.inlineLane, keepFormatting: { keep })
            engine = LuskoClipEngine(paths: LuskoClipPaths(container: root), rich: source)
            engine.start(entries: service.$entries, captured: service.capturedEntry, snapshot: { [service] in service.entries }, routes: LuskoClipRoutes(), openInline: true)
        }

        deinit { tearDown() }

        func tearDown() {
            engine.stop()
            Capture.Fixture.Sources.shared.excluded = false
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
        }

        /// A copy carrying plain text, RTF and HTML (and a mark), then upstream's poll.
        func copyFormatted(_ text: String, mark: String? = nil) {
            let board = Capture.Fixture.NSPasteboard.general
            board.clearContents()
            board.setString(text, forType: .string)
            board.setData(LuskoClipRichTests.rtfBytes, forType: .rtf)
            board.setData(LuskoClipRichTests.htmlBytes, forType: .html)
            if let mark { board.setString("1", forType: NSPasteboard.PasteboardType(mark)) }
            service.captureIfChanged()
        }

        func settle() { engine.settle() }
        var rows: Int { store?.count() ?? -1 }
        var richRows: Int { store?.richCount() ?? -1 }
    }

    // MARK: Capture end to end

    /// The control for everything below: an ordinary formatted copy goes through upstream's real capture and its RTF and HTML land in `item_rich`.
    private static func capturedFormattingIsAttached(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copyFormatted("bold hello")
            rig.settle()
            suite.expect(rig.rows == 1 && rig.richRows == 1, "one formatted copy makes one row and one payload, got \(rig.rows) rows and \(rig.richRows) payloads")
            let id = rig.service.entries.first.flatMap { rig.store?.itemID(upstreamID: $0.id.uuidString) }
            let kept = id.flatMap { rig.store?.rich(forItem: $0) }
            suite.expect(kept?.rtf == rtfBytes && kept?.html == htmlBytes, "the payload is the RTF and HTML bytes exactly as the source wrote them")
            suite.expect(id.flatMap { rig.store?.item(id: $0) }?.row.hasRich == true, "and the row says it is formatted")
            suite.expect(rig.counting.accesses > 0, "the read went through the board that was handed in")
        }
    }

    // MARK: Q47: a skipped copy is never read

    private static func skippedCopyNeverRead(_ suite: TestSuite) {
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copyFormatted("an ordinary formatted copy")
            rig.settle()
            suite.expect(rig.rows == 1 && rig.richRows == 1 && rig.counting.accesses > 0, "the pipeline reads and keeps an ordinary formatted copy first")
            rig.counting.reset()

            rig.copyFormatted("concealed-needle", mark: "org.nspasteboard.ConcealedType")
            rig.settle()
            suite.expect(rig.counting.accesses == 0 && rig.rows == 1 && rig.richRows == 1, "a concealed copy starts no read and leaves no payload, got \(rig.counting.accesses) looks at the board, \(rig.richRows) payloads")

            Capture.Fixture.Sources.shared.bundleID = "com.example.dictation"
            rig.copyFormatted("transient-needle", mark: "org.nspasteboard.TransientType")
            rig.settle()
            suite.expect(rig.counting.accesses == 0 && rig.rows == 1 && rig.richRows == 1, "a transient copy starts no read and leaves no payload, got \(rig.counting.accesses) looks, \(rig.richRows) payloads")
            Capture.Fixture.Sources.shared.bundleID = "com.example.editor"

            Capture.Fixture.Sources.shared.excluded = true
            rig.copyFormatted("ignored-app-needle")
            Capture.Fixture.Sources.shared.excluded = false
            rig.settle()
            suite.expect(rig.counting.accesses == 0 && rig.rows == 1 && rig.richRows == 1, "a copy from an ignored app starts no read and leaves no payload, got \(rig.counting.accesses) looks, \(rig.richRows) payloads")

            Capture.Fixture.UserDefaults.standard.skipSensitive = true
            rig.copyFormatted("export GITHUB_TOKEN=exampleCredential")
            rig.settle()
            suite.expect(rig.counting.accesses == 0 && rig.rows == 1 && rig.richRows == 1, "a filtered copy starts no read and leaves no payload, got \(rig.counting.accesses) looks, \(rig.richRows) payloads")
            Capture.Fixture.UserDefaults.standard.skipSensitive = false
            rig.copyFormatted("export GITHUB_TOKEN=exampleCredential")
            rig.settle()
            suite.expect(rig.rows == 2 && rig.richRows == 2 && rig.counting.accesses > 0, "the same text is read and kept once the filter is off, so the zeros above were the filter's doing")
        }
    }

    // MARK: Q48 to Q51: each guard on the read, alone

    /// An excluded copy of identical text landed after acceptance: the board's count is no longer the one the poll accepted.
    private static func changedGenerationDropsPayload(_ suite: TestSuite) {
        withRoot { root in
            // Realistic: the count is 9 throughout, accepted was 8.
            let moved = ScriptedBoard(count: 9)
            guard let rig = ReaderRig(root: root, board: moved), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && moved.flavourReads == 0, "a board whose count moved on is not read, got \(moved.flavourReads) flavour reads")
            // Isolated: only the FIRST look at the count is wrong, so the final check cannot be what catches it.
            let first = ScriptedBoard(count: 9)
            first.counts = [9, 8]
            guard let rig2 = ReaderRig(root: root, board: first), let entry2 = rig2.capturedEntry("hello") else { suite.expect(false, "rig2"); return }
            rig2.capture.noteAccepted(8)
            rig2.capture.captured(entry2)
            suite.expect(rig2.rich(entry2) == nil, "a wrong count at the start drops the payload even when the count looks right again afterwards")
            // Control: the same boards at the accepted count are read.
            let still = ScriptedBoard(count: 8)
            guard let rig3 = ReaderRig(root: root, board: still), let entry3 = rig3.capturedEntry("hello") else { suite.expect(false, "rig3"); return }
            rig3.capture.noteAccepted(8)
            rig3.capture.captured(entry3)
            suite.expect(rig3.rich(entry3)?.rtf == rtfBytes, "at the accepted count the same copy is read and kept")
        }
    }

    /// The board moves while the flavours are being read: the final check is what notices.
    private static func changeDuringReadDropsPayload(_ suite: TestSuite) {
        withRoot { root in
            let board = ScriptedBoard(count: 8)
            board.counts = [8, 9]
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(board.flavourReads == 2, "both flavours were read, so only the final count can have stopped it, got \(board.flavourReads) reads")
            suite.expect(rig.rich(entry) == nil, "a count that moved during the read drops everything that was read")
        }
    }

    /// With the count held still, the types turn concealed between the poll and the read: only the recheck of the types can notice.
    private static func concealedAtReadDropsPayload(_ suite: TestSuite) {
        withRoot { root in
            let board = ScriptedBoard(count: 8)
            board.types.append("org.nspasteboard.ConcealedType")
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && board.flavourReads == 0, "a concealed board is not read even though its count is the accepted one, got \(board.flavourReads) flavour reads")
            let transient = ScriptedBoard(count: 8)
            transient.types.append("org.nspasteboard.AutoGeneratedType")
            guard let rig2 = ReaderRig(root: root, board: transient), let entry2 = rig2.capturedEntry("hello") else { suite.expect(false, "rig2"); return }
            rig2.capture.noteAccepted(8)
            rig2.capture.captured(entry2)
            suite.expect(rig2.rich(entry2) == nil && transient.flavourReads == 0, "and neither is a transient one")
            let ordinary = ScriptedBoard(count: 8)
            guard let rig3 = ReaderRig(root: root, board: ordinary), let entry3 = rig3.capturedEntry("hello") else { suite.expect(false, "rig3"); return }
            rig3.capture.noteAccepted(8)
            rig3.capture.captured(entry3)
            suite.expect(rig3.rich(entry3)?.html == htmlBytes, "control: the same board without the mark is read")
        }
    }

    /// The count and the types are right, but the board's text is not the entry's: the formatting belongs to other words.
    private static func textMismatchDropsPayload(_ suite: TestSuite) {
        withRoot { root in
            let board = ScriptedBoard(count: 8, text: "some other words")
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && board.flavourReads == 0, "formatting that sits beside different text is not read, got \(board.flavourReads) flavour reads")
            let padded = ScriptedBoard(count: 8, text: "\n  hello \n")
            guard let rig2 = ReaderRig(root: root, board: padded), let entry2 = rig2.capturedEntry("hello") else { suite.expect(false, "rig2"); return }
            rig2.capture.noteAccepted(8)
            rig2.capture.captured(entry2)
            suite.expect(rig2.rich(entry2)?.rtf == rtfBytes, "control: the same text with surrounding whitespace is the entry's text, as upstream trims it, and is read")
        }
    }

    // MARK: Q52: no accepted count, no payload

    private static func noAcceptedCountNoPayload(_ suite: TestSuite) {
        withRoot { root in
            // Without line 5 the capture object never hears a count.
            let board = ScriptedBoard(count: 8)
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && board.accesses == 0, "with no accepted count nothing is read, got \(board.accesses) looks at the board")
            // One count serves one capture: it is used up.
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            let after = board.accesses
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry)?.rtf == rtfBytes && board.accesses == after, "a count is used up by the capture that follows it, so a second capture with none reads nothing")
        }
        // Through upstream's real capture: this only passes while line 5 is in `captureIfChanged`.
        withRoot { root in
            let rig = CaptureRig(root: root)
            defer { rig.tearDown() }
            rig.copyFormatted("formatted through the real poll")
            rig.settle()
            suite.expect(rig.rows == 1 && rig.richRows == 1, "upstream's poll reports the accepted count, so its formatted copy is kept, got \(rig.richRows) payloads")
        }
    }

    // MARK: Q53, Q54: bounds

    private static func oversizeDroppedWhole(_ suite: TestSuite) {
        withRoot { root in
            let limit = 8 * 1_024 * 1_024  // hardcoded: the rule, not the constant under test
            let board = ScriptedBoard(count: 8, rtf: Data(count: limit + 1), html: htmlBytes)
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            let kept = rig.rich(entry)
            suite.expect(kept?.rtf == nil && kept?.html == htmlBytes, "an RTF flavour one byte over 8 MB is dropped whole, not cut, and the HTML beside it is kept, got rtf \(kept?.rtf?.count ?? -1) bytes")
            let exact = ScriptedBoard(count: 8, rtf: Data(count: limit), html: nil)
            guard let rig2 = ReaderRig(root: root, board: exact), let entry2 = rig2.capturedEntry("hello") else { suite.expect(false, "rig2"); return }
            rig2.capture.noteAccepted(8)
            rig2.capture.captured(entry2)
            suite.expect(rig2.rich(entry2)?.rtf?.count == limit, "a flavour of exactly 8 MB is kept whole")
            let both = ScriptedBoard(count: 8, rtf: Data(count: limit + 1), html: Data(count: limit + 1))
            guard let rig3 = ReaderRig(root: root, board: both), let entry3 = rig3.capturedEntry("hello") else { suite.expect(false, "rig3"); return }
            rig3.capture.noteAccepted(8)
            rig3.capture.captured(entry3)
            suite.expect(rig3.rich(entry3) == nil && rig3.store.richCount() == 0, "with both over the limit nothing is kept")
        }
    }

    private static func longTextSkipsRead(_ suite: TestSuite) {
        withRoot { root in
            let limit = 256_000  // hardcoded: the rule, not the constant under test
            let long = String(repeating: "a", count: limit + 1)
            let board = ScriptedBoard(count: 8, text: long)
            guard let rig = ReaderRig(root: root, board: board), let entry = rig.capturedEntry(long) else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && board.accesses == 0, "text over 256,000 characters is never read, so a source app is not asked to render it, got \(board.accesses) looks")
            let exact = String(repeating: "a", count: limit)
            let board2 = ScriptedBoard(count: 8, text: exact)
            guard let rig2 = ReaderRig(root: root, board: board2), let entry2 = rig2.capturedEntry(exact) else { suite.expect(false, "rig2"); return }
            rig2.capture.noteAccepted(8)
            rig2.capture.captured(entry2)
            suite.expect(rig2.rich(entry2)?.rtf == rtfBytes, "text of exactly 256,000 characters is read")
        }
    }

    // MARK: The setting, and one read at a time

    private static func keepRichTextOffReadsNothing(_ suite: TestSuite) {
        withRoot { root in
            let board = ScriptedBoard(count: 8)
            guard let rig = ReaderRig(root: root, board: board, keep: false), let entry = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            rig.capture.noteAccepted(8)
            rig.capture.captured(entry)
            suite.expect(rig.rich(entry) == nil && board.accesses == 0, "with Keep formatting off nothing is read, got \(board.accesses) looks")
        }
        let defaults = UserDefaults(suiteName: "com.vorssaint.tests.mixer-clip-rich-\(UUID().uuidString)")!
        suite.expect(LuskoClipDefaults.keepRichText(defaults), "Keep formatting is on until it is turned off")
        defaults.set(false, forKey: LuskoClipDefaults.keepRichTextKey)
        suite.expect(!LuskoClipDefaults.keepRichText(defaults) && LuskoClipDefaults.registered[LuskoClipDefaults.keepRichTextKey] as? Bool == true && LuskoClipDefaults.allKeys.contains(LuskoClipDefaults.keepRichTextKey),
                     "the setting reads what was saved, registers as on, and is one of the feature's keys")
    }

    private static func oneReadInFlightNewerReplacesQueued(_ suite: TestSuite) {
        withRoot { root in
            var pending: [(work: () -> LuskoClipRichPayload?, then: (LuskoClipRichPayload?) -> Void, finish: () -> Void)] = []
            let deferred = LuskoClipRichLane { work, then, finish in pending.append((work, then, finish)) }
            let board = ScriptedBoard(count: 8)
            guard let rig = ReaderRig(root: root, board: board, lane: deferred), let first = rig.capturedEntry("hello") else { suite.expect(false, "rig"); return }
            let second = rig.capturedEntry("second"), third = rig.capturedEntry("third")
            rig.capture.noteAccepted(8); rig.capture.captured(first)
            rig.capture.noteAccepted(8); rig.capture.captured(second ?? first)
            rig.capture.noteAccepted(8); rig.capture.captured(third ?? first)
            suite.expect(pending.count == 1, "while one read is in flight no second one starts, got \(pending.count)")
            let firstWork = pending.removeFirst()
            firstWork.then(firstWork.work())
            firstWork.finish()
            suite.expect(pending.count == 1, "when it ends the waiting one starts, and only one waited (the newer capture replaced the older), got \(pending.count)")
            suite.expect(rig.rich(first)?.rtf == rtfBytes, "the first capture's payload was attached")
            // The one that waited is the THIRD: its text is "third", the board still says "hello", so the text guard drops it. The second never ran.
            let next = pending.removeFirst()
            let result = next.work()
            next.then(result)
            next.finish()
            suite.expect(result == nil && rig.rich(second ?? first) == nil && pending.isEmpty, "the replaced capture never read, and nothing else is pending")
            suite.expect(board.accesses > 0, "the board was looked at")
        }
    }

    // MARK: Preview (§3.5)

    private static func rtf(padTo size: Int) -> Data {
        let head = #"{\rtf1\ansi Hello preview"#, tail = "}"
        return Data((head + String(repeating: " ", count: max(0, size - head.utf8.count - tail.utf8.count)) + tail).utf8)
    }

    private static func previewRules(_ suite: TestSuite) {
        let limit = 1_048_576  // 1 MB, hardcoded: the rule, not the constant under test
        if case .formatted(let text)? = LuskoClipRichPreview.make(LuskoClipRichPayload(rtf: rtf(padTo: limit), html: nil)) {
            suite.expect(text.string.trimmingCharacters(in: .whitespacesAndNewlines) == "Hello preview", "an RTF payload of exactly 1 MB is parsed, got \(text.string.prefix(40))")
        } else {
            suite.expect(false, "an RTF payload of exactly 1 MB is parsed")
        }
        if case .plainMarked? = LuskoClipRichPreview.make(LuskoClipRichPayload(rtf: rtf(padTo: limit + 1), html: nil)) {} else {
            suite.expect(false, "an RTF payload one byte over 1 MB is shown as marked plain text, never parsed")
        }
        if case .plainMarked? = LuskoClipRichPreview.make(LuskoClipRichPayload(rtf: nil, html: htmlBytes)) {} else {
            suite.expect(false, "an HTML-only payload is shown as marked plain text: HTML is never rendered")
        }
        if case .plainMarked? = LuskoClipRichPreview.make(LuskoClipRichPayload(rtf: Data("not rtf at all".utf8), html: nil)) {} else {
            suite.expect(false, "an RTF payload the reader refuses is shown as marked plain text")
        }
        suite.expect(LuskoClipRichPreview.make(nil) == nil && LuskoClipRichPreview.make(LuskoClipRichPayload()) == nil, "an item with nothing kept has no formatting to preview")
        // A payload that carries both: the RTF is what is shown, the HTML is not looked at.
        if case .formatted? = LuskoClipRichPreview.make(LuskoClipRichPayload(rtf: rtfBytes, html: htmlBytes)) {} else {
            suite.expect(false, "RTF beside HTML is previewed from the RTF")
        }
    }

    private final class IdleHost: LuskoClipBrowserHost {
        func paste(rows ids: [String], plain: Bool) {}
        func copyOnly(rows ids: [String]) {}
        func togglePinUpstream(_ upstreamID: String) -> Bool { false }
        func removeUpstream(_ upstreamID: String) -> Bool { false }
        func close() {}
        func clearSnapshot() -> [UUID: Date] { [:] }
        func clearHistory(_ snapshot: [UUID: Date]) {}
        func chooseFiles(_ completion: @escaping ([URL]) -> Void) { completion([]) }
    }

    private static func modelPreviewIsParsedForTheSelectedItem(_ suite: TestSuite) {
        withRoot { root in
            guard let store = openStore(root) else { suite.expect(false, "store"); return }
            defer { store.close() }
            func add(_ text: String, at offset: Double) -> String? {
                try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: text), body: text, preview: text,
                                                   copiedAt: base.addingTimeInterval(offset))).id
            }
            guard let plainID = add("plain row", at: 1), let richID = add("rich row", at: 2) else { suite.expect(false, "rows"); return }
            _ = try? store.attachRich(itemID: richID, rtf: rtfBytes, html: htmlBytes, contentHash: LuskoClipStore.contentHash(text: "rich row"))
            let model = LuskoClipBrowserModel(store: store, queue: DispatchQueue(label: "lusko-clip-rich-model"), host: IdleHost())
            model.searchDebounce = 0
            model.opened()
            model.settle()
            suite.expect(model.richPreview == nil, "nothing is parsed until an item is selected for a preview")
            model.perform(.move(1)); model.perform(.move(-1))
            model.perform(.preview)
            model.settle()
            suite.expect(model.current == richID, "the newest row, the formatted one, is selected")
            if case .formatted(let text)? = model.richPreview { suite.expect(text.string.contains("Hello"), "the selected formatted item previews its parsed RTF") } else { suite.expect(false, "the selected formatted item previews its parsed RTF") }
            model.perform(.move(1))
            model.settle()
            suite.expect(model.current == plainID && model.richPreview == nil, "moving to an item with no formatting clears it")
            model.releaseRows()
            suite.expect(model.richPreview == nil, "and letting go of the rows lets go of the parsed preview too")
        }
    }

    // MARK: Q65: HTML is never parsed

    /// Proves the text of the sources only; the behaviour (a preview of an HTML payload fetching nothing) is proved by the live check's fetch count.
    // MARK: Q6: an RTF preview stays legible (§10.5 item 10)

    private static func previewLegibleInBothAppearances(_ suite: TestSuite) {
        typealias RGB = LuskoClipPalette.RGB
        func styled(_ foreground: NSColor?, background: NSColor? = nil, font: NSFont? = nil) -> NSAttributedString {
            var attributes: [NSAttributedString.Key: Any] = [:]
            attributes[.foregroundColor] = foreground
            attributes[.backgroundColor] = background
            attributes[.font] = font
            return NSAttributedString(string: "sample", attributes: attributes)
        }
        func rgb(_ value: Any?) -> RGB? {
            guard let colour = (value as? NSColor)?.usingColorSpace(.sRGB) else { return nil }
            return RGB(red: Double(colour.redComponent), green: Double(colour.greenComponent), blue: Double(colour.blueComponent))
        }
        func attributes(_ text: NSAttributedString) -> [NSAttributedString.Key: Any] { text.attributes(at: 0, effectiveRange: nil) }
        let (dark, light) = (LuskoClipPalette.dark, LuskoClipPalette.light)
        func same(_ a: RGB?, _ b: RGB) -> Bool {
            guard let a else { return false }
            return abs(a.red - b.red) < 0.01 && abs(a.green - b.green) < 0.01 && abs(a.blue - b.blue) < 0.01
        }

        let page = attributes(LuskoClipRichLegibility.adapted(styled(.black, background: .white), dark: true))
        suite.expect(same(rgb(page[.foregroundColor]), dark.ink), "black text from a white page takes the ink on a dark preview")
        suite.expect(page[.backgroundColor] == nil, "and the white page does not paint a band behind it")
        let inverse = attributes(LuskoClipRichLegibility.adapted(styled(.white, background: .black), dark: false))
        suite.expect(same(rgb(inverse[.foregroundColor]), light.ink) && inverse[.backgroundColor] == nil, "and the other way round on a light preview")
        let bare = attributes(LuskoClipRichLegibility.adapted(styled(nil), dark: true))
        suite.expect(same(rgb(bare[.foregroundColor]), dark.ink), "an RTF with no colour of its own is not left to AppKit's black")

        let redInput = NSColor(srgbRed: 0.72, green: 0.05, blue: 0.05, alpha: 1)
        let red = rgb(attributes(LuskoClipRichLegibility.adapted(styled(redInput), dark: true))[.foregroundColor])
        suite.expect((red?.contrast(with: dark.ground) ?? 0) >= 4.5, "a dark red clears 4.5:1 on the dark ground, got \(red?.contrast(with: dark.ground) ?? 0)")
        suite.expect((red?.red ?? 0) > (red?.green ?? 1) * 1.4, "and is still red, got \(String(describing: red))")
        let keptColour = NSColor(srgbRed: 0.72, green: 0.05, blue: 0.05, alpha: 1)
        suite.expect(same(rgb(attributes(LuskoClipRichLegibility.adapted(styled(keptColour), dark: false))[.foregroundColor]), RGB(red: 0.72, green: 0.05, blue: 0.05)),
                     "a colour that already reads is left exactly as the source set it")

        let yellow = NSColor(srgbRed: 1, green: 0.9, blue: 0.47, alpha: 1)
        let highlight = attributes(LuskoClipRichLegibility.adapted(styled(.black, background: yellow), dark: true))
        suite.expect(highlight[.backgroundColor] != nil, "a highlight the author chose stays")
        suite.expect((rgb(highlight[.foregroundColor])?.contrast(with: RGB(red: 1, green: 0.9, blue: 0.47)) ?? 0) >= 4.5, "and the text on it is judged against the highlight, not the ground")

        let huge = attributes(LuskoClipRichLegibility.adapted(styled(nil, font: .systemFont(ofSize: 72)), dark: true))[.font] as? NSFont
        let small = attributes(LuskoClipRichLegibility.adapted(styled(nil, font: .systemFont(ofSize: 12)), dark: true))[.font] as? NSFont
        suite.expect(huge?.pointSize == 24 && small?.pointSize == 12, "a 72 point heading is cut to the pane and body text is not, got \(String(describing: huge?.pointSize)), \(String(describing: small?.pointSize))")

        let source = styled(.black, background: .white)
        _ = LuskoClipRichLegibility.adapted(source, dark: true)
        suite.expect(attributes(source)[.backgroundColor] != nil, "what was parsed is not changed: only the drawing is")
    }

    private static func everyTextClearsContrast(_ suite: TestSuite) {
        typealias RGB = LuskoClipPalette.RGB
        suite.expect(abs(RGB(0xFFFFFF).contrast(with: RGB(0x000000)) - 21) < 0.01, "the measure itself: white on black is 21:1")
        suite.expect(abs(RGB(0x777777).contrast(with: RGB(0xFFFFFF)) - 4.48) < 0.02, "and #777 on white is the well-known 4.48:1")
        suite.expect(LuskoClipPalette.light.ground == RGB(0xFDFCF9) && LuskoClipPalette.light.ink == RGB(0x1B1A16), "the default ground and ink are the warm cream and ink")
        for (name, scheme) in [("light", LuskoClipPalette.light), ("dark", LuskoClipPalette.dark)] {
            suite.expect(scheme.surfaces.count == 3 && scheme.texts.count == 6, "the \(name) table has its surfaces and texts")
            for surface in scheme.surfaces {
                for text in scheme.texts {
                    suite.expect(text.contrast(with: surface) >= 4.5, "\(name): \(text) on \(surface) is \(text.contrast(with: surface)):1")
                }
            }
        }
        suite.expect(RGB(0xFFFFFF).contrast(with: LuskoClipPalette.dangerFill) >= 4.5, "white on the delete button clears 4.5:1")
    }

    private static func noHTMLImport(_ suite: TestSuite) {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Vorssaint/Lusko/Features/ClipOrganizer", isDirectory: true)
        var files: [URL] = []
        if let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) {
            for case let url as URL in walker where url.pathExtension == "swift" { files.append(url) }
        }
        let names = Set(files.map(\.lastPathComponent))
        suite.expect(files.count >= 20 && names.isSuperset(of: ["LuskoClipRich.swift", "LuskoClipBridgeRich.swift", "LuskoClipRichPaste.swift", "LuskoClipPreviewContent.swift"]),
                     "the scan sees the Clipboard Organizer's sources, including the rich ones, got \(files.count) files")
        let banned = ["DocumentType.html", "documentType: .html", "NSHTMLTextDocumentType", "WKWebView", "import WebKit", "loadHTMLString", "NSAttributedString(html"]
        for file in files {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            for token in banned where text.contains(token) {
                suite.expect(false, "\(file.lastPathComponent) contains \(token): HTML must never be parsed or rendered")
            }
        }
        suite.expect(true, "no source of the Clipboard Organizer imports, parses or renders HTML")
    }

    // MARK: Paste

    private static func addRichRow(_ store: LuskoClipStore, text: String, rtf: Data?, html: Data?, at offset: Double = 0) -> LuskoClipItem? {
        guard let id = try? store.upsert(LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1, contentHash: LuskoClipStore.contentHash(text: text), body: text, preview: text,
                                                          copiedAt: base.addingTimeInterval(offset))).id else { return nil }
        if rtf != nil || html != nil { _ = try? store.attachRich(itemID: id, rtf: rtf, html: html, contentHash: LuskoClipStore.contentHash(text: text)) }
        return store.item(id: id)
    }

    private static func privateBoard() -> NSPasteboard { NSPasteboard.withUniqueName() }

    /// What the paste path does for these rows, with a real private pasteboard at the end: payload (store queue), arm (main), upstream's plannedWrite, write.
    private static func formattedWrite(_ store: LuskoClipStore, items: [LuskoClipItem], plain: Bool) -> (write: ClipboardHistoryWrite?, armed: Bool, board: NSPasteboard)? {
        let entries = items.compactMap { LuskoClipReseat.entry(for: $0, store: store, upstreamEntries: [], upstreamImages: nil) }
        guard entries.count == items.count else { return nil }
        let payload = LuskoClipRichPlan.payload(plain: plain, items: items) { store.rich(forItem: $0).map { LuskoClipRichPayload(rtf: $0.rtf, html: $0.html) } }
        let armed = LuskoClipRichPlan.arm(payload: payload, entries: entries)
        defer { LuskoClipBridge.disarm() }
        let write = ClipboardPlannedWriteContract.Service.plannedWrite(for: entries)
        let board = privateBoard()
        _ = write?.write(to: board, isExpired: { false })
        return (write, armed, board)
    }

    private static func isFlavors(_ write: ClipboardHistoryWrite?) -> Bool { if case .flavors? = write { return true }; return false }
    private static func isText(_ write: ClipboardHistoryWrite?, _ expected: String) -> Bool { if case .text(let text)? = write { return text == expected }; return false }

    private static func pastePlainWritesNoFlavours(_ suite: TestSuite) {
        withRoot { root in
            guard let store = openStore(root), let item = addRichRow(store, text: "hello rich", rtf: rtfBytes, html: htmlBytes) else { suite.expect(false, "rich row"); return }
            defer { store.close() }
            suite.expect(item.row.hasRich, "the row is formatted")
            guard let plain = formattedWrite(store, items: [item], plain: true) else { suite.expect(false, "plain paste"); return }
            defer { plain.board.releaseGlobally() }
            suite.expect(!plain.armed && isText(plain.write, "hello rich"), "Option-Return arms nothing and upstream plans plain text")
            let types = plain.board.typeNames
            suite.expect(plain.board.plainString == "hello rich" && !types.contains("public.rtf") && !types.contains("public.html"), "and the pasteboard holds only the text, got \(types)")
            // Control: the same row, Return.
            guard let formatted = formattedWrite(store, items: [item], plain: false) else { suite.expect(false, "formatted paste"); return }
            defer { formatted.board.releaseGlobally() }
            suite.expect(formatted.armed && isFlavors(formatted.write), "Return on the same row is armed and plans the flavours")
            let ftypes = formatted.board.typeNames
            suite.expect(ftypes.contains("public.rtf") && ftypes.contains("public.html") && formatted.board.plainString == "hello rich", "and the pasteboard holds RTF, HTML and the text, got \(ftypes)")
        }
    }

    private static func oneShotConsumed(_ suite: TestSuite) {
        let first = ClipboardHistoryEntry(text: "one", copiedAt: base), other = ClipboardHistoryEntry(text: "other", copiedAt: base)
        guard let item = LuskoClipRichPlan.pasteboardItem(text: "one", payload: LuskoClipRichPayload(rtf: rtfBytes, html: nil)) else { suite.expect(false, "item"); return }
        LuskoClipBridge.disarm()
        suite.expect(!isFlavors(LuskoClipBridge.plannedWrite(for: [first])), "nothing is armed to begin with")
        LuskoClipBridge.arm(entryID: first.id, objects: [item])
        suite.expect(LuskoClipBridge.isArmed && LuskoClipBridge.plannedWrite(for: [other]) == nil && LuskoClipBridge.isArmed, "an arm for one entry is not taken by a call about another, nor is it used up by it")
        suite.expect(LuskoClipBridge.plannedWrite(for: [first, other]) == nil && LuskoClipBridge.isArmed, "nor by a batch")
        suite.expect(isFlavors(LuskoClipBridge.plannedWrite(for: [first])), "the call about the armed entry gets the flavours")
        suite.expect(!LuskoClipBridge.isArmed && LuskoClipBridge.plannedWrite(for: [first]) == nil, "and the arm is used up: the next call about the same entry gets nothing")
        LuskoClipBridge.arm(entryID: first.id, objects: [item])
        LuskoClipBridge.disarm()
        suite.expect(LuskoClipBridge.plannedWrite(for: [first]) == nil, "an arm removed after the call that did not need it cannot reach a later paste")
        LuskoClipBridge.arm(entryID: first.id, objects: [item])
        LuskoClipBridge.disengage()
        suite.expect(!LuskoClipBridge.isArmed && LuskoClipBridge.plannedWrite(for: [first]) == nil, "uninstalling the feature drops an arm")
    }

    private static func importedRowPastesText(_ suite: TestSuite) {
        withRoot { root in
            guard let store = openStore(root) else { suite.expect(false, "store"); return }
            defer { store.close() }
            // Imported from JSON, or captured with the setting off: no payload at all.
            guard let bare = addRichRow(store, text: "imported words", rtf: nil, html: nil, at: 1) else { suite.expect(false, "bare row"); return }
            suite.expect(!bare.row.hasRich, "a row with nothing kept does not say it is formatted")
            guard let result = formattedWrite(store, items: [bare], plain: false) else { suite.expect(false, "paste"); return }
            defer { result.board.releaseGlobally() }
            suite.expect(!result.armed && isText(result.write, "imported words"), "it pastes exactly what upstream would: plain text")
            suite.expect(result.board.typeNames.contains("public.utf8-plain-text") && !result.board.typeNames.contains("public.rtf"), "with no formatting on the pasteboard, got \(result.board.typeNames)")
            // A row that says it is formatted but whose payload is gone (dropped by the rich budget): an empty payload arms nothing.
            guard let gone = addRichRow(store, text: "budget dropped", rtf: rtfBytes, html: nil, at: 2) else { suite.expect(false, "gone row"); return }
            _ = try? store.run("DELETE FROM item_rich WHERE item_id = ?", [.text(gone.row.id)])
            guard let afterDrop = formattedWrite(store, items: [gone], plain: false) else { suite.expect(false, "paste"); return }
            defer { afterDrop.board.releaseGlobally() }
            suite.expect(gone.row.hasRich && !afterDrop.armed && isText(afterDrop.write, "budget dropped"), "a payload that is gone arms nothing, so the row pastes as text")
        }
    }

    private static func multiSelectionStaysPlain(_ suite: TestSuite) {
        withRoot { root in
            guard let store = openStore(root), let one = addRichRow(store, text: "first", rtf: rtfBytes, html: htmlBytes, at: 1),
                  let two = addRichRow(store, text: "second", rtf: rtfBytes, html: htmlBytes, at: 2) else { suite.expect(false, "rows"); return }
            defer { store.close() }
            guard let batch = formattedWrite(store, items: [one, two], plain: false) else { suite.expect(false, "batch"); return }
            defer { batch.board.releaseGlobally() }
            var joined = ""
            if case .text(let text)? = batch.write { joined = text }
            suite.expect(!batch.armed && joined.contains("first") && joined.contains("second"), "a multi-selection pastes as upstream's joined text, got \(String(describing: batch.write))")
            suite.expect(!batch.board.typeNames.contains("public.rtf") && !batch.board.typeNames.contains("public.html"), "with no formatting (S5)")
            // Upstream's own surfaces never arm anything, so the same row asked for by them is plain.
            let entry = LuskoClipReseat.entry(for: one, store: store, upstreamEntries: [], upstreamImages: nil)
            suite.expect(entry.map { isText(ClipboardPlannedWriteContract.Service.plannedWrite(for: [$0]), "first") } == true, "and a row asked for without the organizer arming it is plain text")
        }
    }

    private static func formattedRoundTrip(_ suite: TestSuite) {
        withRoot { root in
            guard let store = openStore(root), let both = addRichRow(store, text: "bold hello", rtf: rtfBytes, html: htmlBytes, at: 1),
                  let htmlOnly = addRichRow(store, text: "html only", rtf: nil, html: htmlBytes, at: 2) else { suite.expect(false, "rows"); return }
            defer { store.close() }
            guard let a = formattedWrite(store, items: [both], plain: false) else { suite.expect(false, "paste"); return }
            defer { a.board.releaseGlobally() }
            suite.expect(a.board.data(forType: .rtf) == rtfBytes && a.board.data(forType: .html) == htmlBytes && a.board.string(forType: .string) == "bold hello",
                         "Return restores the RTF, the HTML and the text byte for byte")
            guard let b = formattedWrite(store, items: [htmlOnly], plain: false) else { suite.expect(false, "paste"); return }
            defer { b.board.releaseGlobally() }
            suite.expect(b.board.data(forType: .html) == htmlBytes && b.board.data(forType: .rtf) == nil && b.board.string(forType: .string) == "html only",
                         "an HTML-only source pastes HTML byte-identical to what was captured, and invents no RTF")
            // The write is upstream's: it succeeds, and reports the final change count.
            let board = privateBoard()
            defer { board.releaseGlobally() }
            if let object = LuskoClipRichPlan.pasteboardItem(text: "x", payload: LuskoClipRichPayload(rtf: rtfBytes, html: nil)) {
                let result = ClipboardHistoryWrite.flavors([object]).write(to: board, isExpired: { false })
                suite.expect(result?.succeeded == true && result?.changeCount == board.changeCount, "upstream's write reports success and the count after it")
            } else {
                suite.expect(false, "an item")
            }
        }
    }

    // MARK: Q63: the new write case follows the contract

    private final class FakePasteboard: ClipboardHistoryPasteboard {
        var operations: [String] = []
        var rejected: Set<String> = []
        private var count = 10

        var changeCount: Int { operations.append("count"); return count }
        func clearContents() -> Int { mutate("clear"); return count }
        func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool { mutate("string") }
        func setData(_ data: Data?, forType type: NSPasteboard.PasteboardType) -> Bool { mutate("data") }
        func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool { mutate("objects") }

        @discardableResult
        private func mutate(_ operation: String) -> Bool {
            operations.append(operation)
            count += 1
            return !rejected.contains(operation)
        }
    }

    private static func flavorsFollowWriteContract(_ suite: TestSuite) {
        let write = ClipboardHistoryWrite.flavors([NSURL(fileURLWithPath: "/tmp/lusko-clip-rich-fixture")])
        let rejecting = FakePasteboard()
        rejecting.rejected = ["objects"]
        let failed = write.write(to: rejecting, isExpired: { false })
        suite.expect(failed?.succeeded == false, "a rejected flavours write reports failure")
        suite.expect(failed?.changeCount == 12 && rejecting.operations == ["clear", "objects", "count"], "and still reports the final change count, got \(rejecting.operations)")
        let ok = FakePasteboard()
        let good = write.write(to: ok, isExpired: { false })
        suite.expect(good?.succeeded == true && good?.changeCount == 12, "an accepted write reports success and the count after it")
        // Expire before the clear, then after each mutation, as `ClipboardHistoryWriteTests` does for the other cases.
        for allowed in 0...3 {
            let board = FakePasteboard()
            let result = write.write(to: board) { board.operations.count >= allowed }
            if allowed == 0 {
                suite.expect(result == nil && board.operations.isEmpty, "expired before the clear it leaves the clipboard untouched")
            } else if allowed == 1 {
                suite.expect(result?.succeeded == false && board.operations == ["clear", "count"], "expired after the clear it writes nothing and fails, got \(board.operations)")
            } else {
                suite.expect(result?.succeeded == false && board.operations == ["clear", "objects", "count"] && result?.changeCount == 12, "expired after the write it reports failure but keeps the count, got \(board.operations) at boundary \(allowed)")
            }
        }
    }
}
