// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §3.6, §13.1 criteria 16 to 18, §13.2 Q66 to Q74): adding many items at once. Run with
// `./build.sh --test-suite=lusko-clip-add`. The cases run the shipped `LuskoClipAdd` and `LuskoClipAddJob` against a real store on a real queue, with
// real files and real image bytes; a fake DRAG BOARD stands in for the drop, which is exactly the thing the add path is allowed to read. Every case
// that expects "nothing" first proves the same pipeline adds something. Expectations are hand-worked counts. The mutation record is
// `Tests/LuskoClipBrowserMutations.sh`; each case is named for the mutation it kills. The cases with no Q number cover the rest of section 3.6.

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LuskoClipAddTests {
    /// The number of cases `run` starts; the suite fails if it started a different number (a runner that skipped cases reports success).
    static let expectedCases = 23

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipAdd.oneItemPerThing") { oneItemPerThing(suite) }
        named("ClipAdd.folderIsOneItem") { folderIsOneItem(suite) }
        named("ClipAdd.concealedDragAddsNothing") { concealedDragAddsNothing(suite) }
        named("ClipAdd.filePromisesGetTheirOwnMessage") { filePromisesGetTheirOwnMessage(suite) }
        named("ClipAdd.transientDragAddsNothing") { transientDragAddsNothing(suite) }
        named("ClipAdd.filtersApply") { filtersApply(suite) }
        named("ClipAdd.collectionDropSurvivesRetention") { collectionDropSurvivesRetention(suite) }
        named("ClipAdd.secondDropAddsNoRows") { secondDropAddsNoRows(suite) }
        named("ClipAdd.overLimitAddsNothing") { overLimitAddsNothing(suite) }
        named("ClipAdd.unreadableItemSkipsOne") { unreadableItemSkipsOne(suite) }
        named("ClipAdd.upstreamUntouched") { upstreamUntouched(suite) }
        named("ClipAdd.neverTouchesGeneralPasteboard") { neverTouchesGeneralPasteboard(suite) }
        named("ClipAdd.imagesAreStoredAsPNG") { imagesAreStoredAsPNG(suite) }
        named("ClipAdd.summaryText") { summaryText(suite) }
        named("ClipAdd.captureLandsBetweenBatches") { captureLandsBetweenBatches(suite) }
        named("ClipAdd.dropsReachTheWindowAndACollection") { dropsReachTheWindowAndACollection(suite) }
        named("ClipAdd.addItemsFillsTheSelectedCollection") { addItemsFillsTheSelectedCollection(suite) }
        named("ClipAdd.dragBoardMarksAreRead") { dragBoardMarksAreRead(suite) }
        named("ClipAdd.unreadableDragBoardIsRefused") { unreadableDragBoardIsRefused(suite) }
        named("ClipAdd.finderFilesAreReferences") { finderFilesAreReferences(suite) }
        named("ClipAdd.dragBoardTextImageAndLink") { dragBoardTextImageAndLink(suite) }
        named("ClipAdd.liveContainerPhaseJ") { liveContainerPhaseJ(suite) }
        named("ClipAdd.testSuiteRanTheExpectedCases") { suite.expect(ran == expectedCases, "the suite started \(ran) cases, expected \(expectedCases)") }
    }

    // MARK: Fixtures

    /// A drag board that counts what is read from it.
    private final class FakeBoard: LuskoClipDragBoard {
        var general = false
        var types: [String] = []
        var list: [LuskoClipDragItem] = []
        private(set) var reads = 0
        var isGeneralPasteboard: Bool { general }
        func typeIdentifiers() -> [String] { reads += 1; return types }
        func items() -> [LuskoClipDragItem] { reads += 1; return list }
    }

    private final class Rig {
        let root: URL
        let store: LuskoClipStore
        let queue = DispatchQueue(label: "lusko-clip-add-test")
        let defaultsName = "com.vorssaint.tests.mixer-clip-add-\(UUID().uuidString)"
        let defaults: UserDefaults
        let files: URL

        init() {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-add-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            files = root.appendingPathComponent("dropped", isDirectory: true)
            try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
            // swiftlint:disable:next force_try
            store = try! LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer", isDirectory: true))
            defaults = UserDefaults(suiteName: defaultsName)!
        }

        deinit {
            store.close()
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: root)
        }

        /// Files with distinct contents.
        func makeFiles(_ count: Int, prefix: String = "note") -> [URL] {
            (0..<count).map { index in
                let url = files.appendingPathComponent(String(format: "%@-%02d.txt", prefix, index))
                try? Data("contents of \(prefix) \(index) \(UUID().uuidString)".utf8).write(to: url)
                return url
            }
        }

        func filters(sensitive: Bool = false) -> LuskoClipImport.Filters { LuskoClipImport.Filters(skipSensitive: sensitive, ignoredApps: []) }

        /// Runs a whole add on the store queue and waits for its result.
        @discardableResult
        func add(_ board: LuskoClipDragBoard, to destination: LuskoClipAddDestination, sensitive: Bool = false) -> LuskoClipAddResult {
            switch LuskoClipAdd.inputs(from: board) {
            case .failure(let refusal): return LuskoClipAddResult(refusal: refusal)
            case .success(let inputs): return run(inputs, to: destination, sensitive: sensitive)
            }
        }

        func run(_ inputs: [LuskoClipAddInput], to destination: LuskoClipAddDestination, sensitive: Bool = false) -> LuskoClipAddResult {
            var result = LuskoClipAddResult()
            let done = DispatchSemaphore(value: 0)
            LuskoClipAddJob(inputs: inputs, destination: destination, store: store, filters: filters(sensitive: sensitive), queue: queue, progress: { _ in },
                            finished: { result = $0; done.signal() }).start()
            if done.wait(timeout: .now() + 60) == .timedOut { result.skipped = -1 }
            return result
        }

        func count(_ sql: String) -> Int { Int((try? store.scalar(sql)) ?? -1) }
        var rows: Int { store.count() }
    }

    private static func withRig(_ body: (Rig) -> Void) { body(Rig()) }

    private static func board(files: [URL] = [], images: [Data] = [], texts: [String] = [], types: [String] = []) -> FakeBoard {
        let board = FakeBoard()
        board.types = types
        board.list = files.map { LuskoClipDragItem(fileURL: $0) } + images.map { LuskoClipDragItem(imageData: $0) } + texts.map { LuskoClipDragItem(text: $0) }
        return board
    }

    /// A solid-colour image in the given container type (PNG or TIFF), made with ImageIO.
    private static func imageData(red: CGFloat, green: CGFloat, blue: CGFloat, type: UTType = .png, size: Int = 4) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    private static let concealed = "org.nspasteboard.ConcealedType"
    private static let transient = "org.nspasteboard.TransientType"


    // MARK: The drag's own pasteboard (D3, D4): the shipped reader on a private pasteboard

    /// A private pasteboard holding these items, the way a drag source fills the drag board. It is not the general pasteboard.
    private static func privateBoard(_ items: [NSPasteboardItem]) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("cloud.noet.lusko.clip-test.\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects(items)
        return board
    }

    private static func finderItem(_ url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(url.path, forType: .string)
        return item
    }

    private static func textItem(_ text: String, marks: [String] = []) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for mark in marks { item.setString("1", forType: NSPasteboard.PasteboardType(mark)) }
        return item
    }

    private static func result(_ rig: Rig, _ board: NSPasteboard) -> LuskoClipAddResult {
        switch LuskoClipAdd.inputs(fromDragPasteboard: board) {
        case .failure(let refusal): return LuskoClipAddResult(refusal: refusal)
        case .success(let inputs): return rig.run(inputs, to: .history)
        }
    }

    /// D4: a drag marked concealed or transient on ITS board adds nothing, wherever on the board the mark sits; the same drag unmarked adds a row.
    private static func dragBoardMarksAreRead(_ suite: TestSuite) {
        withRig { rig in
            let control = result(rig, privateBoard([textItem("an ordinary dragged sentence")]))
            suite.expect(control.refusal == nil && control.added == 1 && rig.rows == 1, "the same pipeline adds an unmarked drag, got \(control)")
            let concealedDrag = result(rig, privateBoard([textItem("secret dragged from a password manager", marks: [concealed])]))
            suite.expect(concealedDrag.refusal == .concealed && concealedDrag.added == 0 && rig.rows == 1, "a concealed drag is refused whole, got \(concealedDrag)")
            let transientDrag = result(rig, privateBoard([textItem("one-time code dictated into a drag", marks: [transient])]))
            suite.expect(transientDrag.refusal == .concealed && rig.rows == 1, "a transient drag is refused whole, got \(transientDrag)")
            let markOnSecondItem = result(rig, privateBoard([textItem("first harmless item"), textItem("second item", marks: [concealed])]))
            suite.expect(markOnSecondItem.refusal == .concealed && rig.rows == 1, "a mark on any item marks the drag, got \(markOnSecondItem)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE body LIKE '%secret%' OR body LIKE '%dictated%' OR body LIKE '%harmless%'") == 0, "nothing of a refused drag is stored")
        }
    }

    /// D4: when the board cannot be read with its marks the drop is refused with the message, never added.
    private static func unreadableDragBoardIsRefused(_ suite: TestSuite) {
        withRig { rig in
            let empty = NSPasteboard(name: NSPasteboard.Name("cloud.noet.lusko.clip-test.\(UUID().uuidString)"))
            empty.clearContents()
            let refused = result(rig, empty)
            suite.expect(refused.refusal == .unreadable && refused.added == 0 && rig.rows == 0, "an empty drag board is refused as unreadable, got \(refused)")
            suite.expect(refused.summary == LuskoClipStrings.addRefused(.unreadable) && refused.summary.hasPrefix("Nothing was added"), "with a message that says nothing was added, got \(refused.summary)")
            let readable = result(rig, privateBoard([textItem("readable")]))
            suite.expect(readable.added == 1, "while a readable board adds, got \(readable)")
        }
    }

    /// D3: files dragged from Finder are file references, as through Add Items: an image file is stored as an image, any other file or folder is its path.
    private static func finderFilesAreReferences(_ suite: TestSuite) {
        withRig { rig in
            let text = rig.files.appendingPathComponent("notes.txt")
            try? Data("these are the notes: contents must never become a row".utf8).write(to: text)
            let binary = rig.files.appendingPathComponent("blob.bin")
            try? Data([0, 1, 2, 3, 250, 251, 252]).write(to: binary)
            let folder = rig.files.appendingPathComponent("a folder", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("inside".utf8).write(to: folder.appendingPathComponent("inside.txt"))
            let picture = rig.files.appendingPathComponent("picture.png")
            try? imageData(red: 0.2, green: 0.4, blue: 0.9).write(to: picture)
            let dropped = result(rig, privateBoard([text, binary, folder, picture].map(finderItem)))
            suite.expect(dropped.refusal == nil && dropped.added == 4 && dropped.skipped == 0, "four dragged files make four rows, got \(dropped)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'files'") == 3, "the text file, the binary and the folder are file references")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'image'") == 1, "the image file is stored as an image")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'text'") == 0, "and nothing is a text row: a .txt file's contents or its path never become one")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE body LIKE '%contents must never%'") == 0, "the file's contents are not stored")
            let paths = ((try? rig.store.text("SELECT group_concat(file_paths) FROM items WHERE kind = 'files'")) ?? "").replacingOccurrences(of: "\\/", with: "/")
            suite.expect(paths.contains(text.path) && paths.contains(binary.path) && paths.contains(folder.path), "the rows hold the three paths, got \(paths)")
            // The same files through Add Items give the same rows (a second add is all duplicates).
            let again = rig.run(LuskoClipAdd.inputs(fileURLs: [text, binary, folder, picture]).successValue ?? [], to: .history)
            suite.expect(again.alreadyHere == 4 && again.added == 0 && rig.rows == 4, "Add Items on the same files finds all four already here, got \(again)")
        }
    }

    /// The other things a drag carries still arrive as before: text, a picture, a web address.
    private static func dragBoardTextImageAndLink(_ suite: TestSuite) {
        withRig { rig in
            let picture = NSPasteboardItem()
            picture.setData(imageData(red: 0.9, green: 0.1, blue: 0.1, type: .tiff), forType: .tiff)
            let link = NSPasteboardItem()
            link.setString("https://example.org/dragged?x=1", forType: .URL)
            let multi = textItem("line one\nline two")
            let dropped = result(rig, privateBoard([picture, link, multi]))
            suite.expect(dropped.added == 3 && dropped.skipped == 0, "a picture, a link and a text block make three rows, got \(dropped)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'image'") == 1, "the picture is an image row")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'text' AND body = 'https://example.org/dragged?x=1'") == 1, "the link is a text row holding the address")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'text' AND body = 'line one' || char(10) || 'line two'") == 1, "the block is one row")
        }
    }

    // MARK: Q66: one item per thing

    private static func oneItemPerThing(_ suite: TestSuite) {
        withRig { rig in
            let files = rig.makeFiles(10)
            let images = [imageData(red: 1, green: 0, blue: 0), imageData(red: 0, green: 1, blue: 0), imageData(red: 0, green: 0, blue: 1)]
            let text = "first line of a block\nsecond line\nthird line"
            let result = rig.add(board(files: files, images: images, texts: [text]), to: .history)
            suite.expect(result.refusal == nil && result.added == 14 && result.skipped == 0, "ten files, three images and one text block make 14 added, got \(result)")
            suite.expect(rig.rows == 14, "and 14 rows, got \(rig.rows)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'files'") == 10, "ten file rows, one per file (a ten-file COPY would be one row)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'image'") == 3, "three image rows")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'text'") == 1, "the multi-line text is ONE row")
            let body = try? rig.store.text("SELECT body FROM items WHERE kind = 'text'")
            suite.expect(body == text, "and holds the whole block")
            let pathsPerRow = try? rig.store.text("SELECT max(json_array_length(file_paths)) FROM items WHERE kind = 'files'")
            suite.expect(pathsPerRow == "1", "each file row references exactly one path, got \(pathsPerRow ?? "nil")")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE origin = 'added'") == 14 && rig.count("SELECT count(*) FROM items WHERE in_history = 1") == 14,
                         "every row is an added row in History")
        }
    }

    private static func folderIsOneItem(_ suite: TestSuite) {
        withRig { rig in
            let folder = rig.files.appendingPathComponent("a folder", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<5 { try? Data("inside \(index)".utf8).write(to: folder.appendingPathComponent("inside-\(index).txt")) }
            let result = rig.run([.file(folder)], to: .history)
            suite.expect(result.added == 1 && rig.rows == 1, "a folder is one item, got \(result) and \(rig.rows) rows")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE file_paths LIKE '%inside-%'") == 0, "and is not expanded")
            suite.expect(((try? rig.store.text("SELECT kind FROM items")) ?? nil) == "files", "it is a file reference")
        }
    }

    // MARK: Q67: the capture markers apply

    private static func concealedDragAddsNothing(_ suite: TestSuite) {
        withRig { rig in
            let ordinary = board(files: rig.makeFiles(1, prefix: "ok"), types: ["public.file-url"])
            suite.expect(rig.add(ordinary, to: .history).added == 1 && rig.rows == 1, "the pipeline adds an ordinary drag first")
            let secret = board(files: rig.makeFiles(3, prefix: "secret"), texts: ["a secret"], types: ["public.file-url", concealed])
            let result = rig.add(secret, to: .history)
            suite.expect(result.refusal == .concealed && result.added == 0, "a drag carrying the concealed mark is refused whole, got \(result)")
            suite.expect(rig.rows == 1 && rig.count("SELECT count(*) FROM items_fts") == 1, "and adds no row and no index entry, got \(rig.rows) rows")
            suite.expect(secret.reads == 1, "only its types were read, never its content, got \(secret.reads) reads")
        }
    }

    private static func transientDragAddsNothing(_ suite: TestSuite) {
        withRig { rig in
            suite.expect(rig.add(board(texts: ["an ordinary note"]), to: .history).added == 1, "the pipeline adds an ordinary drag first")
            let result = rig.add(board(texts: ["a one-time code"], types: [transient]), to: .history)
            suite.expect(result.refusal == .concealed && rig.rows == 1, "a transient mark refuses the drop the way capture skips it, got \(result)")
        }
    }

    // MARK: Q68: the sensitive-text filter applies to added text

    private static func filtersApply(_ suite: TestSuite) {
        withRig { rig in
            let secret = "api_key=abcd1234efgh5678"
            suite.expect(ClipboardHistorySensitiveText.looksSensitive(secret), "the fixture is something upstream's filter calls sensitive")
            let both = board(texts: ["a perfectly ordinary sentence", secret])
            let on = rig.add(both, to: .history, sensitive: true)
            suite.expect(on.added == 1 && on.skipped == 1 && rig.rows == 1, "with the filter on the secret is skipped and the ordinary text is kept, got \(on)")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE body LIKE '%abcd1234%'") == 0 && rig.count("SELECT count(*) FROM items_fts WHERE body LIKE '%abcd1234%'") == 0,
                         "the secret is nowhere in the database")
        }
        withRig { rig in
            let off = rig.add(board(texts: ["api_key=abcd1234efgh5678"]), to: .history, sensitive: false)
            suite.expect(off.added == 1 && rig.rows == 1, "with the filter off the same text is added, got \(off)")
        }
        // Through the model, which reads today's preference: the filter is upstream's own key.
        withRig { rig in
            rig.defaults.set(true, forKey: DefaultsKey.clipboardHistoryFilterSensitiveText)
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: rig.defaults)
            model.add(LuskoClipAdd.inputs(from: board(texts: ["api_key=abcd1234efgh5678", "plain words"])), to: .history)
            model.settle()
            suite.expect(rig.rows == 1 && model.status == "Added 1, 1 skipped", "the model reads upstream's preference and reports it, got \(rig.rows) rows and \(model.status ?? "nil")")
        }
    }

    // MARK: Q69: a collection drop is permanent

    private static func collectionDropSurvivesRetention(_ suite: TestSuite) {
        withRig { rig in
            guard let collection = try? rig.store.createCollection(name: "Keep") else { suite.expect(false, "a collection was created"); return }
            let kept = rig.add(board(texts: ["dropped on a collection"]), to: .collection(collection))
            let loose = rig.add(board(texts: ["dropped on the window"]), to: .history)
            suite.expect(kept.added == 1 && loose.added == 1 && rig.rows == 2, "both drops add a row")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE in_history = 0") == 1, "the collection drop is not in History")
            suite.expect(rig.count("SELECT count(*) FROM collection_items WHERE confirmed = 1 AND added_by = 'user' AND deleted_at IS NULL") == 1, "it is a confirmed membership added by the user")
            _ = try? rig.store.run("UPDATE items SET last_copied_at = 1000, first_copied_at = 1000")
            _ = try? rig.store.applyRetention(days: 1)
            suite.expect(rig.rows == 1 && rig.count("SELECT count(*) FROM collection_items WHERE deleted_at IS NULL") == 1,
                         "retention removed the History drop (so it does run) and kept the collection drop, got \(rig.rows) rows")
            suite.expect(((try? rig.store.text("SELECT body FROM items")) ?? nil) == "dropped on a collection", "the survivor is the collection drop")
        }
    }

    // MARK: Q70: the same drop again adds nothing

    private static func secondDropAddsNoRows(_ suite: TestSuite) {
        withRig { rig in
            let files = rig.makeFiles(4)
            let images = [imageData(red: 0.2, green: 0.4, blue: 0.6), imageData(red: 0.9, green: 0.1, blue: 0.1)]
            let make = { board(files: files, images: images, texts: ["a repeated block of text"]) }
            let first = rig.add(make(), to: .history)
            suite.expect(first.added == 7 && rig.rows == 7, "the first drop adds seven, got \(first)")
            let second = rig.add(make(), to: .history)
            suite.expect(second.added == 0 && second.alreadyHere == 7 && rig.rows == 7, "the same drop again adds none and reports seven already here, got \(second) and \(rig.rows) rows")
            guard let collection = try? rig.store.createCollection(name: "Twice") else { suite.expect(false, "a collection was created"); return }
            let joined = rig.add(make(), to: .collection(collection))
            suite.expect(joined.added == 7 && rig.rows == 7, "dropped on a collection the same things JOIN it without a second row, got \(joined) and \(rig.rows) rows")
            let again = rig.add(make(), to: .collection(collection))
            suite.expect(again.added == 0 && again.alreadyHere == 7 && rig.count("SELECT count(*) FROM collection_items WHERE deleted_at IS NULL") == 7, "and a second drop on the collection adds no membership, got \(again)")
        }
    }

    // MARK: Q71: at most 500 at a time

    private static func overLimitAddsNothing(_ suite: TestSuite) {
        withRig { rig in
            let texts = (0..<501).map { "item number \($0) \(UUID().uuidString)" }
            let over = rig.add(board(texts: texts), to: .history)
            suite.expect(over.refusal == .tooMany(501) && rig.rows == 0, "501 items add none, got \(over) and \(rig.rows) rows")
            suite.expect(over.summary.contains("501") && over.summary.contains("500"), "and the refusal says why, got “\(over.summary)”")
            let exact = rig.add(board(texts: Array(texts.prefix(500))), to: .history)
            suite.expect(exact.refusal == nil && exact.added == 500 && rig.rows == 500, "500 items are all added, got \(exact) and \(rig.rows) rows")
        }
    }

    // MARK: Q72: one bad item skips that item

    private static func unreadableItemSkipsOne(_ suite: TestSuite) {
        withRig { rig in
            var inputs = rig.makeFiles(10).map(LuskoClipAddInput.file)
            inputs.insert(.file(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/gone.txt")), at: 3)
            let unreadable = rig.files.appendingPathComponent("locked.png")
            try? imageData(red: 0.5, green: 0.5, blue: 0.5).write(to: unreadable)
            chmod(unreadable.path, 0o000)
            defer { chmod(unreadable.path, 0o600) }
            inputs.insert(.file(unreadable), at: 6)
            inputs.insert(.image(Data("this is not an image".utf8)), at: 8)
            let result = rig.run(inputs, to: .history)
            suite.expect(result.added == 10 && result.skipped == 3 && rig.rows == 10, "three bad items among thirteen skip three and add the other ten, got \(result) and \(rig.rows) rows")
        }
    }

    // MARK: Q73: nothing of upstream's is touched

    private static func upstreamUntouched(_ suite: TestSuite) {
        withRig { rig in
            let json = rig.root.appendingPathComponent("ClipboardHistory.json")
            try? Data("[{\"id\":\"00000000-0000-0000-0000-000000000001\",\"text\":\"upstream's own\"}]".utf8).write(to: json)
            func hash() -> String { (try? Data(contentsOf: json)).map(LuskoClipStore.contentHash(bytes:)) ?? "missing" }
            let before = hash()
            let files = rig.makeFiles(3)
            let added = rig.add(board(files: files, images: [imageData(red: 0.3, green: 0.3, blue: 0.9)], texts: ["added by hand"]), to: .history)
            suite.expect(added.added == 5, "five items were added, got \(added)")
            suite.expect(hash() == before, "ClipboardHistory.json is byte-identical")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE in_upstream = 1 OR upstream_id IS NOT NULL") == 0, "no added row claims to be upstream's")
            // A later reconcile against a DIFFERENT upstream list removes rows that upstream is supposed to hold and no longer does. Added rows are not
            // upstream's, so they must survive it.
            var other = ClipboardHistoryEntry(text: "upstream's only entry", copiedAt: Date(timeIntervalSince1970: 1_000))
            other.sourceBundleID = nil
            _ = try? LuskoClipImport.reconcile(store: rig.store, entries: [other], upstreamImages: nil, filters: rig.filters())
            suite.expect(rig.count("SELECT count(*) FROM items WHERE origin = 'added'") == 5, "all five survive a reconcile against upstream's list")
        }
    }

    // MARK: Q74: only the drag's own board is read

    private static func neverTouchesGeneralPasteboard(_ suite: TestSuite) {
        withRig { rig in
            let drag = board(texts: ["from a drag"])
            suite.expect(rig.add(drag, to: .history).added == 1 && drag.reads == 2, "an ordinary drag is read once for its types and once for its items, got \(drag.reads) reads")
            let general = board(files: rig.makeFiles(2), texts: ["would have been pasted"])
            general.general = true
            let result = rig.add(general, to: .history)
            suite.expect(result.refusal == .generalPasteboard && result.added == 0 && rig.rows == 1, "a board that is the general pasteboard is refused, got \(result)")
            suite.expect(general.reads == 0, "and is never read, not even for its types, got \(general.reads) reads")
            suite.expect(LuskoClipAdd.inputs(fileURLs: []).isFailure, "Add Items with nothing chosen is nothing to add")
        }
    }

    // MARK: Images and numbers

    private static func imagesAreStoredAsPNG(_ suite: TestSuite) {
        withRig { rig in
            let png = imageData(red: 0.1, green: 0.8, blue: 0.3, size: 6)
            let tiff = imageData(red: 0.7, green: 0.2, blue: 0.9, type: .tiff, size: 5)
            let imageFile = rig.files.appendingPathComponent("picture.jpg")
            try? imageData(red: 0.4, green: 0.4, blue: 0.1, type: .jpeg, size: 8).write(to: imageFile)
            let result = rig.run([.image(png), .image(tiff), .file(imageFile)], to: .history)
            suite.expect(result.added == 3 && rig.count("SELECT count(*) FROM items WHERE kind = 'image'") == 3, "an image file and two dropped pictures are three image rows, got \(result)")
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: rig.store.imagesDirectory.path)) ?? []).filter { $0.hasSuffix(".png") }
            suite.expect(names.count == 3, "three PNG files are kept, got \(names)")
            var allPNG = true
            for name in names {
                let data = try? Data(contentsOf: rig.store.imagesDirectory.appendingPathComponent(name))
                allPNG = allPNG && data.map { $0.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) } == true
                suite.expect(name == (data.map(LuskoClipStore.contentHash(bytes:)) ?? "") + ".png", "\(name) is named for the hash of its own bytes")
            }
            suite.expect(allPNG, "every kept file is PNG, including the one converted from TIFF and the one from JPEG")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'image' AND image_width IS NOT NULL AND image_height IS NOT NULL") == 3, "each row knows its size")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE kind = 'image' AND column_auto = 'media'") == 3, "and is filed under Media")
            suite.expect(LuskoClipImageData.png(from: png, maxSourceBytes: png.count - 1, maxPNGBytes: .max) == nil, "an image over the source limit is not stored as an image")
            suite.expect(LuskoClipImageData.png(from: png, maxSourceBytes: .max, maxPNGBytes: png.count - 1) == nil, "nor is one whose PNG is over the PNG limit")
        }
    }

    /// Q97: a drag of only file promises (Mail attachments, Photos) adds nothing, and says why and what to do. Q98: a drag that is empty for another reason still
    /// says "Nothing to add.", and a promise beside a real file does not stop the file.
    private static func filePromisesGetTheirOwnMessage(_ suite: TestSuite) {
        withRig { rig in
            let promise = board(types: ["com.apple.NSFilePromiseItemMetaData", "com.apple.pasteboard.promised-file-url", "com.apple.pasteboard.promised-file-content-type"])
            let refused = rig.add(promise, to: .history)
            suite.expect(refused.refusal == .filePromisesOnly && refused.added == 0 && rig.rows == 0, "a promise-only drag is refused as such, got \(refused)")
            suite.expect(refused.summary != "Nothing to add." && refused.summary.contains("Save") && refused.summary.contains("file"), "and the strip says why and what to do, got '\(refused.summary)'")
            // The same, read from a real drag board: a promised file arrives as flavours with no file URL, text or pixels.
            let item = NSPasteboardItem()
            item.setData(Data("promise".utf8), forType: NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"))
            item.setData(Data("meta".utf8), forType: NSPasteboard.PasteboardType("com.apple.NSFilePromiseItemMetaData"))
            suite.expect(result(rig, privateBoard([item])).refusal == .filePromisesOnly, "a real board holding only promises is refused as such")
            // Empty for another reason: the old message.
            let other = rig.add(board(types: ["public.data"]), to: .history)
            suite.expect(other.refusal == .nothingToAdd && other.summary == "Nothing to add.", "an empty drag with no promise keeps 'Nothing to add.', got \(other)")
            // A promise beside a real file: the file is added.
            let both = board(files: rig.makeFiles(1, prefix: "real"), types: ["public.file-url", "com.apple.pasteboard.promised-file-url"])
            suite.expect(rig.add(both, to: .history).added == 1, "a promise beside a real file does not stop the file")
        }
    }

    private static func summaryText(_ suite: TestSuite) {
        suite.expect(LuskoClipStrings.addSummary(added: 18, alreadyHere: 2, skipped: 1) == "Added 18, 2 already here, 1 skipped", "the strip says what §3.6 says")
        suite.expect(LuskoClipStrings.addSummary(added: 3, alreadyHere: 0, skipped: 0) == "Added 3", "parts that are zero are left out")
        suite.expect(LuskoClipStrings.addProgress(done: 50, total: 120) == "Adding 50 of 120…", "progress counts done of total")
    }

    private static func captureLandsBetweenBatches(_ suite: TestSuite) {
        withRig { rig in
            let texts = (0..<120).map { "batch item \($0) \(UUID().uuidString)" }
            guard case .success(let inputs) = LuskoClipAdd.inputs(from: board(texts: texts)) else { suite.expect(false, "the inputs were made"); return }
            var rowsWhenProbeRan = -1
            let probeDone = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            let job = LuskoClipAddJob(inputs: inputs, destination: .history, store: rig.store, filters: rig.filters(), queue: rig.queue, progress: { _ in }, finished: { _ in finished.signal() })
            job.start()
            // A capture is a block on the same serial queue. It queues behind the FIRST slice only, because each slice queues the next one after it.
            rig.queue.async { rowsWhenProbeRan = rig.rows; probeDone.signal() }
            suite.expect(probeDone.wait(timeout: .now() + 30) == .success && finished.wait(timeout: .now() + 30) == .success, "both the probe and the job finished")
            suite.expect(rowsWhenProbeRan == LuskoClipAdd.transactionSize, "a job queued behind a 120-item add runs after 50 rows, not after 120, got \(rowsWhenProbeRan)")
            suite.expect(rig.rows == 120, "and the whole add still lands, got \(rig.rows)")
        }
    }

    // MARK: Through the model (criterion 16): the window, a collection row, and Add Items

    private static func dropsReachTheWindowAndACollection(_ suite: TestSuite) {
        withRig { rig in
            let json = rig.root.appendingPathComponent("ClipboardHistory.json")
            try? Data("[]".utf8).write(to: json)
            let before = (try? Data(contentsOf: json)).map(LuskoClipStore.contentHash(bytes:))
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: rig.defaults)
            model.searchDebounce = 0
            model.opened()
            model.settle()
            guard let collection = try? rig.store.createCollection(name: "Dropped here") else { suite.expect(false, "a collection was created"); return }
            let things = {
                board(files: rig.makeFiles(10, prefix: "f"), images: [imageData(red: 1, green: 1, blue: 0), imageData(red: 0, green: 1, blue: 1), imageData(red: 1, green: 0, blue: 1)],
                      texts: ["a block\nof text"])
            }
            model.drop(board: things(), onCollection: collection)
            model.settle()
            suite.expect(model.status == "Added 14", "the strip ends with the count, got \(model.status ?? "nil")")
            suite.expect(((try? rig.store.memberships(in: collection)) ?? []).count == 14, "the collection holds the 14 things")
            suite.expect(rig.count("SELECT count(*) FROM items WHERE in_history = 1") == 0, "none of them is in History")
            model.drop(board: things(), onCollection: collection)
            model.settle()
            suite.expect(model.status == "Added 0, 14 already here" && rig.rows == 14, "the same drop again adds no rows, got \(model.status ?? "nil") and \(rig.rows)")
            model.drop(board: board(files: rig.makeFiles(2, prefix: "w"), texts: ["window text"]))
            model.settle()
            suite.expect(rig.count("SELECT count(*) FROM items WHERE in_history = 1") == 3, "a drop on the window lands in History")
            model.drop(board: board(texts: ["not added"], types: [concealed]))
            model.settle()
            suite.expect(rig.rows == 17 && (model.status ?? "").hasPrefix("Nothing was added"), "a marked drag adds nothing and says so, got \(rig.rows) rows and \(model.status ?? "nil")")
            let over = board(texts: (0..<501).map { "x\($0)" })
            model.drop(board: over)
            model.settle()
            suite.expect(rig.rows == 17 && (model.status ?? "").contains("501"), "a drop over 500 adds none and says why")
            suite.expect((try? Data(contentsOf: json)).map(LuskoClipStore.contentHash(bytes:)) == before, "ClipboardHistory.json is byte-identical before and after")
        }
    }

    private final class PickerHost: LuskoClipBrowserHost {
        var urls: [URL] = []
        var pickerOpened = 0
        func paste(rows ids: [String], plain: Bool) {}
        func copyOnly(rows ids: [String]) {}
        func togglePinUpstream(_ upstreamID: String) -> Bool { false }
        func removeUpstream(_ upstreamID: String) -> Bool { false }
        func close() {}
        func clearSnapshot() -> [UUID: Date] { [:] }
        func clearHistory(_ snapshot: [UUID: Date]) {}
        func chooseFiles(_ completion: @escaping ([URL]) -> Void) { pickerOpened += 1; completion(urls) }
    }

    private static func addItemsFillsTheSelectedCollection(_ suite: TestSuite) {
        withRig { rig in
            let host = PickerHost()
            host.urls = rig.makeFiles(6, prefix: "picked")
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: rig.defaults, host: host)
            model.searchDebounce = 0
            guard let collection = try? rig.store.createCollection(name: "Target") else { suite.expect(false, "a collection was created"); return }
            model.opened()
            model.settle()
            model.perform(.addItems)
            model.settle()
            suite.expect(host.pickerOpened == 1 && rig.count("SELECT count(*) FROM items WHERE in_history = 1") == 6, "with History open, Add Items puts one row per chosen file in History")
            model.select(source: .collection(collection))
            model.settle()
            host.urls = rig.makeFiles(4, prefix: "second")
            model.perform(.addItems)
            model.settle()
            suite.expect(((try? rig.store.memberships(in: collection)) ?? []).count == 4 && rig.rows == 10, "with a collection open it puts one row per file in that collection, got \(rig.rows) rows")
            suite.expect(model.status == "Added 4", "and the strip says so, got \(model.status ?? "nil")")
            host.urls = []
            model.perform(.addItems)
            model.settle()
            suite.expect(rig.rows == 10 && model.status == "Nothing to add.", "cancelling the picker adds nothing")
        }
    }

    // MARK: Phase J of the live check (§13.3)

    /// The live check's driver, not a unit case: `Tools/lusko-clip-live-check.sh` runs this suite with `LUSKO_CLIP_LIVE_CONTAINER` set to the
    /// developer app's real container while the real app is running, and with `LUSKO_CLIP_LIVE_FILES` naming real files. It then adds those files, one row
    /// each, to a collection in the app's own `clips.sqlite` through the shipped `LuskoClipAddJob`, and the script checks everything else from outside
    /// (the app's `--config-validate`, the JSON's hash, the rows after the app's own capture, trim and restart). With neither variable set it asserts only
    /// that, and the unit cases above are the evidence.
    private static func liveContainerPhaseJ(_ suite: TestSuite) {
        let environment = ProcessInfo.processInfo.environment
        guard let container = environment["LUSKO_CLIP_LIVE_CONTAINER"], let list = environment["LUSKO_CLIP_LIVE_FILES"] else {
            suite.expect(environment["LUSKO_CLIP_LIVE_CONTAINER"] == nil && environment["LUSKO_CLIP_LIVE_FILES"] == nil, "no live driver requested: both variables are unset, or both are set")
            return
        }
        let paths = LuskoClipPaths(container: URL(fileURLWithPath: container, isDirectory: true))
        guard let store = try? LuskoClipStore(directory: paths.directory) else { suite.expect(false, "the running app's store opened"); return }
        defer { store.close() }
        let files = list.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
        let name = environment["LUSKO_CLIP_LIVE_COLLECTION"] ?? "Live J"
        guard let collection = try? store.createCollection(name: name) else { suite.expect(false, "the collection was created"); return }
        let queue = DispatchQueue(label: "lusko-clip-live-j")
        var result = LuskoClipAddResult()
        let done = DispatchSemaphore(value: 0)
        guard case .success(let inputs) = LuskoClipAdd.inputs(fileURLs: files) else { suite.expect(false, "the files made inputs"); return }
        LuskoClipAddJob(inputs: inputs, destination: .collection(collection), store: store, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []), queue: queue,
                        progress: { _ in }, finished: { result = $0; done.signal() }).start()
        suite.expect(done.wait(timeout: .now() + 60) == .success, "the add finished")
        suite.expect(result.added == files.count && result.skipped == 0, "one row was added per file, got \(result) for \(files.count) files")
        suite.expect(((try? store.memberships(in: collection)) ?? []).count == files.count, "and each is a member of the collection")
        print("live-j: collection=\(collection) added=\(result.added) skipped=\(result.skipped) alreadyHere=\(result.alreadyHere)")
    }
}

private extension Result {
    var isFailure: Bool { if case .failure = self { return true } else { return false } }
}

private extension Result {
    var successValue: Success? { if case .success(let value) = self { return value }; return nil }
}
