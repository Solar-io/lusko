// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Command Bar search inside clips, the Organizer's history and notes: what is found, the order, and dropping stale work.
// Set LUSKO_BAR_TIMING=1 to print timings for large histories.

import Foundation

enum LuskoBarInsideSearchTests {
    private typealias Search = LuskoBarInsideSearch

    static func run(_ suite: TestSuite) {
        deepClips(suite)
        clipOrder(suite)
        notes(suite)
        order(suite)
        sources(suite)
        stale(suite)
        organizer(suite)
        lateRows(suite)
        imageText(suite)
        imageKept(suite)
        imageQueue(suite)
        imageStore(suite)
        screenshotFiles(suite)
        if ProcessInfo.processInfo.environment["LUSKO_BAR_TIMING"] != nil { timing(suite) }
    }

    private static func screenshotFiles(_ suite: TestSuite) {
        typealias Files = LuskoBarScreenshotFiles
        suite.expect(Files.expression(for: "ma") == nil && Files.expression(for: "   ") == nil,
                     "screenshot files: nothing is asked below three characters")
        suite.expect(Files.expression(for: "quarterly marm*")
                        == "kMDItemContentTypeTree == \"public.image\" && kMDItemTextContent == \"quarterly*\"cdw"
                        + " && kMDItemTextContent == \"marm\\**\"cdw",
                     "screenshot files: every word must start a word in the picture, and a typed asterisk stays literal")

        let home = "/Users/x"
        let exists: (String) -> Bool = { ["/Users/x/Shots", "/Users/x/Pictures", home, "/Users"].contains($0) }
        func folders(_ lusko: String, _ system: String) -> [String] {
            Files.folders(luskoFolder: lusko, systemFolder: system, home: home, isDirectory: exists)
        }
        suite.expect(folders("", "") == ["/Users/x/Desktop"], "screenshot files: the Desktop, once, when nothing is set")
        suite.expect(folders("~/Shots", "/Users/x/Pictures/") == ["/Users/x/Shots", "/Users/x/Pictures"],
                     "screenshot files: Lusko's folder and the macOS one")
        suite.expect(folders("~/gone", "~/Shots") == ["/Users/x/Desktop", "/Users/x/Shots"],
                     "screenshot files: a folder that is gone falls back to the Desktop")
        suite.expect(folders("~", "/Users") == [], "screenshot files: the home folder and above are never searched")

        let wanted = ["/Users/x/Desktop", "/Users/x/Shots"]
        suite.expect(Files.granted(wanted, asked: "") == [] && !Files.isOn(wanted, asked: ""),
                     "screenshot files: off until asked, so typing never raises a prompt")
        suite.expect(Files.granted(wanted, asked: "/Users/x/Desktop") == ["/Users/x/Desktop"]
                        && !Files.isOn(wanted, asked: "/Users/x/Desktop"),
                     "screenshot files: a folder chosen later is not searched and the switch shows off")
        suite.expect(Files.isOn(wanted, asked: wanted.joined(separator: "\n")) && !Files.isOn([], asked: "/a"),
                     "screenshot files: on once every wanted folder was asked about")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.commandBarScreenshotFileFolders] as? String == ""
                        && !SettingsBackupSupport.exportKeys().contains(DefaultsKey.commandBarScreenshotFileFolders),
                     "screenshot files: off by default and never carried to another Mac")

        suite.expect(!Files.coversDownloads([], home: home) && !Files.coversDownloads(["~/Documents"], home: home)
                        && Files.coversDownloads(["~/Downloads"], home: home)
                        && Files.coversDownloads(["/Users/x/Downloads/"], home: home)
                        && Files.coversDownloads(["~"], home: home),
                     "add downloads: offered only while the list does not take it in")

        let shot = Date(timeIntervalSince1970: 1_000)
        suite.expect(Files.isSameShot(shot.addingTimeInterval(3), as: [shot])
                        && !Files.isSameShot(shot.addingTimeInterval(60), as: [shot])
                        && !Files.isSameShot(nil, as: [shot]) && !Files.isSameShot(shot, as: []),
                     "screenshot files: the saved copy of a listed capture is left out")

        let id = Files.rowID("/Users/x/Desktop/a.png")
        suite.expect(CommandBarPreferences.source(ofRowID: id) == .screenshots,
                     "screenshot files: the row follows the screenshot source's switch")
        let inside = [Search.Inside(row: id, id: id, kind: .screenshot, phrase: true, date: shot)]
        suite.expect(Search.arrange(names: ["app.a"], id: { $0 }, inside: inside) == ["app.a", id]
                        && Search.arrange(names: ["file./Users/x/Desktop/a.png"], id: { $0 }, inside: inside)
                            == ["file./Users/x/Desktop/a.png"],
                     "screenshot files: a file already listed by name appears once")

        for language in AppLanguage.allCases {
            let text = LuskoBarFilesStrings.current(language)
            suite.expect(![text.addDownloads, text.screenshotToggle, text.screenshotCaption, text.denied].contains(""),
                         "screenshot files: words for \(language.rawValue)")
        }
    }

    private static func clip(_ text: String, age: TimeInterval = 0) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(id: UUID(), text: text, copiedAt: Date(timeIntervalSince1970: 1_000_000 - age))
    }

    private static func search(_ query: String, _ entries: [ClipboardHistoryEntry], notes: [Search.Note] = [],
                               revision: Int = 1, corpus: Search.Corpus = Search.Corpus()) -> Search.LocalResult {
        corpus.search(query, entries: entries, revision: revision, imageLabel: "Image", notes: notes)
    }

    private static func deepClips(_ suite: TestSuite) {
        let filler = String(repeating: "lorem ipsum ", count: 420)
        let entry = clip(filler + "the Zürich invoice\nis attached")
        suite.expect(filler.count > 5_000, "bar search: the word sits more than 5,000 characters in")

        // The gap this closes: the history finds the clip, and ranking the row again on its title loses it.
        let cache = ClipboardHistorySearchCandidate(index: 0, text: entry.text, isPinned: false)
        suite.expect(ClipboardHistorySearch.rankedIndexes(candidates: [cache], matching: "zurich") == [0]
                        && CommandBarSearch.score(title: entry.preview, query: "zurich") == nil,
                     "bar search: the title alone does not answer for a word deep in a clip")

        let found = search("zurich invoice", [clip("unrelated"), entry])
        suite.expect(found.clipNames.isEmpty && found.clipInside.map(\.id) == [entry.id],
                     "bar search: a word 5,000 characters into a clip finds it as an inside row")
        suite.expect(found.clipInside.first?.phrase == true
                        && found.clipInside.first?.snippet.contains("Zürich invoice is attached") == true
                        && found.clipInside.first?.snippet.hasPrefix("…") == true,
                     "bar search: the snippet shows the match on one line, got \(found.clipInside.first?.snippet ?? "nil")")
        suite.expect(search("zurich pelican", [entry]).clipInside.isEmpty, "bar search: every typed word must appear")
        suite.expect(search("zu", [entry]) == Search.LocalResult(), "bar search: inside search starts at three characters")

        let titled = clip("Zurich itinerary")
        let named = search("zu", [titled, entry])
        suite.expect(named.clipNames.map(\.id) == [titled.id] && named.clipInside.isEmpty,
                     "bar search: a title match answers from the first letters")

        let corpus = Search.Corpus()
        suite.expect(search("zurich", [entry], corpus: corpus).clipInside.count == 1
                        && search("zurich", [], revision: 2, corpus: corpus) == Search.LocalResult(),
                     "bar search: a deleted clip is not found again")
    }

    private static func clipOrder(_ suite: TestSuite) {
        let pad = String(repeating: "x ", count: 1_100)
        let split = clip(pad + "budget for the annual review", age: 1)
        let older = clip(pad + "annual budget", age: 30)
        let newer = clip(pad + "annual budget again", age: 10)
        let newest = clip(pad + "budget, annual", age: 0)
        let found = search("annual budget", [newest, split, newer, older])
        suite.expect(found.clipInside.map(\.id) == [newer.id, older.id, newest.id],
                     "bar search: whole phrase first, then newest, three clips at most")

        let prefix = clip("budget sheet", age: 50)
        let middle = clip("the budget", age: 1)
        let exact = clip("Budget", age: 90)
        suite.expect(search("budget", [middle, prefix, exact]).clipNames.map(\.id) == [exact.id, prefix.id, middle.id],
                     "bar search: title matches lead with the exact one, then the one starting with it")
    }

    private static func notes(_ suite: TestSuite) {
        let named = Search.Note(id: UUID(), name: "Groceries", text: "milk", modifiedAt: Date(timeIntervalSince1970: 5))
        let older = Search.Note(id: UUID(), name: "Ideas", text: "- buy **groceries** on Friday",
                                modifiedAt: Date(timeIntervalSince1970: 1))
        let split = Search.Note(id: UUID(), name: "Friday", text: "call about groceries",
                                modifiedAt: Date(timeIntervalSince1970: 9))
        let found = search("groceries", [], notes: [older, named, split])
        suite.expect(found.noteNames.map(\.id) == [named.id], "bar search: a note whose name matches is a name row")
        suite.expect(found.noteInside.map(\.id) == [split.id, older.id]
                        && found.noteInside.last?.snippet.contains("groceries") == true,
                     "bar search: a word inside a note finds it, newest first")
        suite.expect(search("friday groceries", [], notes: [split]).noteInside.map(\.id) == [split.id],
                     "bar search: words may be split between a note's name and its text")

        let corpus = Search.Corpus()
        var edited = older
        _ = search("groceries", [], notes: [edited], corpus: corpus)
        edited = Search.Note(id: older.id, name: "Ideas", text: "nothing", modifiedAt: older.modifiedAt)
        suite.expect(search("groceries", [], notes: [edited], corpus: corpus).noteInside.isEmpty,
                     "bar search: an edited note is read again")
    }

    private static func inside(_ id: String, _ kind: Search.Kind = .clip, phrase: Bool = true, date: Double = 0)
        -> Search.Inside<String> {
        Search.Inside(row: id, id: id, kind: kind, phrase: phrase, date: Date(timeIntervalSince1970: date))
    }

    private static func order(_ suite: TestSuite) {
        let names = (0..<12).map { "name\($0)" }
        let many = (0..<6).map { inside("clip\($0)", date: Double($0)) }
            + (0..<4).map { inside("note\($0)", .note, date: Double($0)) }
        let full = Search.arrange(names: names, id: { $0 }, inside: many)
        suite.expect(full == Array(names.prefix(8)) + ["clip5", "clip4", "clip3", "note3"],
                     "bar search: name rows first, four places given up, twelve in all, got \(full)")
        let short = Search.arrange(names: ["app"], id: { $0 }, inside: many)
        suite.expect(short == ["app", "clip5", "clip4", "clip3", "note3", "note2"],
                     "bar search: five inside rows at most, three clips and two notes, got \(short)")
        suite.expect(Search.arrange(names: names, id: { $0 }, inside: [inside("only")]) == Array(names.prefix(11)) + ["only"],
                     "bar search: name rows give up only the places needed")
        suite.expect(Search.arrange(names: ["a", "b"], id: { $0 }, inside: [inside("a"), inside("c"), inside("c")])
                        == ["a", "b", "c"],
                     "bar search: an item appears once, and its name row wins")
        suite.expect(Search.arrange(names: [], id: { $0 }, inside: [inside("old", date: 1), inside("loose", phrase: false, date: 9),
                                                                    inside("new", date: 2)]) == ["new", "old", "loose"],
                     "bar search: whole phrase first, then newest")

        let held = Search.arrange(names: names, id: { $0 }, inside: many, keeping: "name11")
        suite.expect(held.count == 12 && held.contains("name11") && held[0] == "name0",
                     "bar search: late rows do not push off the selected name row")
        let heldInside = Search.arrange(names: ["app"], id: { $0 }, inside: many, keeping: "clip0")
        suite.expect(heldInside.contains("clip0") && heldInside.filter { $0.hasPrefix("clip") }.count == 3,
                     "bar search: a newer late row does not drop the selected inside row")

        // Typing an app's name, with many clips holding the word, through the bar's own ranking.
        let entries = (0..<50).map { clip("safari tab number \($0)", age: Double($0)) }
            + [clip(String(repeating: "x ", count: 1_100) + "safari")]
        let found = search("safari", entries)
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let titles = ["Safari"] + found.clipNames.compactMap { byID[$0.id]?.preview }
        let ranked = CommandBarSearch.rankedIndexes(candidates: titles.enumerated().map { index, title in
            CommandBarCandidate(index: index, normalizedTitle: CommandBarSearch.normalized(title), normalizedKeywords: "")
        }, matching: "safari").map { titles[$0] }
        let rows = Search.arrange(names: ranked, id: { $0 },
                                  inside: found.clipInside.map { inside($0.id.uuidString, date: 0) })
        suite.expect(rows.first == "Safari" && rows.count == 6,
                     "bar search: the app named stays first and the deep clip follows, got \(rows)")
    }

    private static func sources(_ suite: TestSuite) {
        let note = "note.\(UUID().uuidString)"
        suite.expect(CommandBarPreferences.source(ofRowID: note) == .notes
                        && !CommandBarPreferences.acceptsAlias(rowID: note) && !CommandBarPreferences.acceptsPin(rowID: note)
                        && CommandBarPreferences.source(ofRowID: "clipboard.organizer.abc") == .clipboard
                        && !CommandBarPreferences.isEnabled(.notes, disabledRaw: "notes")
                        && CommandBarPreferences.isEnabled(.notes, disabledRaw: ""),
                     "bar search: notes have their own switch, on by default, with no names or pins")
    }

    private static func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private static func stale(_ suite: TestSuite) {
        let deferred = LuskoBarDeferredSearch<String>(delay: 0.01)
        let queue = DispatchQueue(label: "bar-search-tests")
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        var published = 0
        var sawCancel = false
        deferred.onResult = { published += 1 }
        deferred.schedule("old", on: queue) { cancelled in
            started.signal()
            release.wait()
            sawCancel = cancelled()
            return "old answer"
        }
        wait(2) { started.wait(timeout: .now()) == .success }
        deferred.schedule("new", on: queue) { _ in "new answer" }
        release.signal()
        wait(2) { published > 0 }
        wait(0.05)
        suite.expect(sawCancel && published == 1 && deferred.value(for: "new") == "new answer" && deferred.value(for: "old") == nil,
                     "bar search: the old query's work is told to stop and its answer never arrives")

        deferred.schedule("closed", on: queue) { _ in "late" }
        suite.expect(deferred.isAwaiting, "bar search: a scheduled query is awaited")
        deferred.reset()
        wait(0.1)
        suite.expect(published == 1 && !deferred.isAwaiting && deferred.value(for: "closed") == nil,
                     "bar search: closing the bar cancels what was scheduled")
    }

    private static func item(_ body: String, upstreamID: String? = nil, at seconds: Double = 100) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1,
                         contentHash: LuskoClipStore.contentHash(text: body), body: body, preview: String(body.prefix(200)),
                         copiedAt: Date(timeIntervalSince1970: seconds), upstreamID: upstreamID)
    }

    private static func withStore(_ suite: TestSuite, _ body: (LuskoClipStore) throws -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-bar-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let store = try LuskoClipStore(directory: root.appendingPathComponent("organizer"))
            defer { store.close() }
            try body(store)
        } catch {
            suite.expect(false, "bar search: the store failed: \(error)")
        }
    }

    private static func organizer(_ suite: TestSuite) {
        withStore(suite) { store in
            let filler = String(repeating: "lorem ipsum ", count: 420)
            _ = try store.upsert(item(filler + "the walrus contract"))
            _ = try store.upsert(item("walrus feeding times"))
            _ = try store.upsert(item("otpauth://totp/walrus?secret=JBSWY3DPEHPK3PXP"))
            let found = Search.storeMatches(store, query: "walrus", filterSensitive: false)
            let deep = found.first { !$0.isName }
            suite.expect(found.count == 2 && deep?.snippet.contains("walrus contract") == true && deep?.phrase == true,
                         "bar search: the Organizer's history is searched, with a snippet for a deep match, got \(found.count)")
            suite.expect(found.contains { $0.isName && $0.row.preview == "walrus feeding times" && $0.snippet.isEmpty },
                         "bar search: an Organizer row matching by its preview is a name row")
            suite.expect(!found.contains { $0.body?.hasPrefix("otpauth") == true },
                         "bar search: what the history refuses to keep is not offered from the Organizer")
            suite.expect(Search.storeMatches(store, query: "wa", filterSensitive: false).isEmpty
                            && Search.storeMatches(store, query: "walrus", filterSensitive: false, cancelled: { true }).isEmpty,
                         "bar search: two characters and cancelled work search nothing")
        }
    }

    /// Rows that arrive after the person has moved down the list reorder it around the row they are on.
    private static func lateRows(_ suite: TestSuite) {
        let early = [inside("clipB", date: 2), inside("clipA", date: 1)]
        let first = Search.arrange(names: ["app"], id: { $0 }, inside: early)
        let chosen = first[2]
        let late = early + [inside("clipC", date: 9), inside("clipD", date: 8), inside("note", .note, date: 7)]
        let second = Search.arrange(names: ["app"], id: { $0 }, inside: late, keeping: chosen)
        let index = Search.selection(second, keeping: chosen, queryChanged: false)
        suite.expect(chosen == "clipA" && second.firstIndex(of: chosen) != 2 && second.indices.contains(index)
                        && second[index] == chosen,
                     "bar search: the selected row stays selected when late rows arrive, got \(second) at \(index)")
        suite.expect(Search.selection(second, keeping: chosen, queryChanged: true) == 0
                        && Search.selection(second, keeping: "gone", queryChanged: false) == 0,
                     "bar search: new text, or a row that left, selects the top")
    }

    private static func picture(_ text: String?, age: TimeInterval = 0, hash: String = "h", source: String? = nil) -> ClipboardHistoryEntry {
        var entry = ClipboardHistoryEntry(text: "", copiedAt: Date(timeIntervalSince1970: 1_000_000 - age), kind: .image,
                                          imageFile: "a.png", imageHash: hash, imageWidth: 800, imageHeight: 600, imageText: text)
        entry.sourceBundleID = source
        return entry
    }

    private static func capture(_ text: String?, age: TimeInterval = 0, source: String? = "com.example.editor", digest: UInt8 = 1) -> RecentCaptureEntry {
        let id = UUID()
        var entry = RecentCaptureEntry(id: id, kind: .screenshot, createdAt: Date(timeIntervalSince1970: 1_000_000 - age),
                                       screenshotName: "\(id.uuidString).png", recordingPath: nil, thumbnailName: nil, scale: 2,
                                       anchorX: nil, anchorY: nil, anchorWidth: nil, anchorHeight: nil)
        entry.imageText = text
        entry.sourceBundleID = source
        entry.screenshotDigest = Data([digest, 0xab])
        return entry
    }

    private static func imageText(_ suite: TestSuite) {
        let image = picture("Quarterly pelican budget\nsigned")
        let found = search("pelican", [image])
        suite.expect(found.clipNames.isEmpty && found.clipInside.map(\.id) == [image.id]
                        && found.clipInside.first?.snippet.contains("pelican budget") == true,
                     "image text: a word seen only in a picture finds it, as an inside row with a snippet")
        suite.expect(search("800×600", [image]).clipNames.map(\.id) == [image.id]
                        && image.imageTitle(imageLabel: "Image") == "Image png 800×600",
                     "image text: the title stays the picture's size, never the text read in it")
        suite.expect(search("pelican", [picture(nil)]) == Search.LocalResult(), "image text: a picture not read yet matches by title only")

        let old = Data(#"{"id":"11111111-1111-4111-8111-111111111111","text":"","kind":"image","imageHash":"h"}"#.utf8)
        let decoded = try? JSONDecoder().decode(ClipboardHistoryEntry.self, from: old)
        suite.expect(decoded != nil && decoded?.imageText == nil, "image text: a history written before it still loads")
        let round = (try? JSONEncoder().encode(image)).flatMap { try? JSONDecoder().decode(ClipboardHistoryEntry.self, from: $0) }
        suite.expect(round?.imageText == image.imageText, "image text: it is saved with the history")

        var entries = [picture(nil)]
        let id = entries[0].id
        suite.expect(LuskoImageText.apply("words", to: &entries, id: id, hash: "h") && entries[0].imageText == "words",
                     "image text: put on the item it was read from")
        var gone: [ClipboardHistoryEntry] = []
        var changed = [picture(nil, hash: "other")]
        suite.expect(!LuskoImageText.apply("words", to: &gone, id: id, hash: "h") && gone.isEmpty
                        && !LuskoImageText.apply("words", to: &changed, id: changed[0].id, hash: "h") && changed[0].imageText == nil,
                     "image text: dropped when the item was deleted, or holds another picture, by the time it was read")
        entries.removeAll { $0.id == id }
        let file = ClipboardHistoryEditing.encodedHistory(entries)?.data
        suite.expect(file.map { String(decoding: $0, as: UTF8.self).contains("words") } == false,
                     "image text: deleting the item takes its text out of the saved history")

        let shot = capture("the heron invoice")
        func matches(_ query: String, _ captures: [RecentCaptureEntry], filter: Bool = false) -> [Search.Found] {
            Search.captureMatches(query, captures: captures, filterSensitive: filter)
        }
        suite.expect(matches("heron", [shot]).map(\.id) == [shot.id] && matches("he", [shot]).isEmpty && matches("heron", []).isEmpty,
                     "image text: a recent screenshot is found by what it shows, until it is gone")

        // Read while the filter was off, searched after it was turned on.
        let secret = capture("heron notes\napi_key = sk-live-123456")
        suite.expect(matches("sk-live", [secret]).count == 1 && matches("sk-live", [secret], filter: true).isEmpty,
                     "image text: today's filter hides a screenshot's sensitive line")
        suite.expect(matches("heron", [secret], filter: true).first?.snippet.contains("sk-live") == false
                        && matches("heron", [capture("api_key = sk-heron-123456")], filter: true).isEmpty,
                     "image text: the snippet leaves the line out, and nothing left means no row")
    }

    private static func imageKept(_ suite: TestSuite) {
        let lines = ["Project notes", "api_key = sk-live-123456", "Xk9$mP2!qL7#vB4@nR8z", "  see you Friday  ", ""]
        suite.expect(LuskoImageText.kept(lines, filterSensitive: true) == "Project notes\nsee you Friday",
                     "image text: lines the history would refuse are never stored, got \(LuskoImageText.kept(lines, filterSensitive: true))")
        suite.expect(LuskoImageText.kept(lines, filterSensitive: false).contains("sk-live-123456"),
                     "image text: the person's sensitive-text setting is the one applied")
        for link in [["Scan me", "otpauth://totp/a?secret=JBSWY3DP", "EHPK3PXP"], ["Setup: otpauth-migration://offline?data=Ck"],
                     ["otpau", "th://totp/a?secret=JBSWY3DPEHPK3PXP"]] {
            suite.expect(LuskoImageText.kept(link, filterSensitive: false).isEmpty,
                         "image text: a one-time code link stores nothing from the picture, filter off")
        }
        suite.expect(LuskoImageText.kept([String(repeating: "word ", count: 2_000)], filterSensitive: true).count == 4_000,
                     "image text: at most 4,000 characters")
    }

    private static func imageQueue(_ suite: TestSuite) {
        let older = picture(nil, age: 50)
        let newer = picture(nil, age: 5)
        let read = picture("", age: 0)
        let ignored = picture(nil, age: 1, source: "com.example.vault")
        let blocked = picture(nil, age: 2, hash: "01ab")
        let secretShot = capture(nil, source: "com.example.vault", digest: 1)
        let apps: Set<String> = ["com.example.vault"]
        let hashes = LuskoImageText.blockedHashes([secretShot], ignored: apps.contains)
        func next(_ skipping: Set<UUID> = []) -> UUID? {
            LuskoImageText.nextClip([older, read, ignored, blocked, newer], ignored: apps.contains, blockedHashes: hashes, skipping: skipping)?.id
        }
        suite.expect(next() == newer.id && next([newer.id]) == older.id && next([newer.id, older.id]) == nil,
                     "image text: newest first; read, ignored-app and ignored-capture pictures are never read")

        let clear = capture(nil, age: 9, source: "com.example.editor", digest: 2)
        let legacy = capture(nil, age: 8, source: nil, digest: 3)
        suite.expect(LuskoImageText.nextCapture([secretShot, clear], ignored: apps.contains, readsUnnamed: false, skipping: [])?.id == clear.id,
                     "image text: a screenshot taken while an ignored app was in front is not read")
        suite.expect(LuskoImageText.nextCapture([legacy], ignored: apps.contains, readsUnnamed: false, skipping: []) == nil
                        && LuskoImageText.nextCapture([legacy], ignored: { _ in false }, readsUnnamed: true, skipping: [])?.id == legacy.id
                        && LuskoImageText.nextCapture([capture("")], ignored: { _ in false }, readsUnnamed: true, skipping: []) == nil,
                     "image text: an older screenshot of unknown app waits while any app is ignored")
        let unnamed = capture(nil, source: "", digest: 4)
        suite.expect(LuskoImageText.nextCapture([unnamed], ignored: apps.contains, readsUnnamed: false, skipping: []) == nil
                        && LuskoImageText.nextCapture([unnamed], ignored: { _ in false }, readsUnnamed: true, skipping: [])?.id == unnamed.id,
                     "image text: an empty app name is unknown too")
    }

    private static func imageStore(_ suite: TestSuite) {
        withStore(suite) { store in
            var new = item("unused")
            new.kind = .image
            new.body = nil
            new.preview = "Image 800 x 600"
            new.contentHash = "picture"
            new.imageWidth = 800
            new.imageHeight = 600
            new.upstreamID = "up-1"
            _ = try store.upsert(new)
            suite.expect(Search.storeMatches(store, query: "zyzzyva", filterSensitive: false).isEmpty, "image text: nothing before reading")
            try store.setImageText(upstreamID: "up-1", text: "Zyzzyva Ledger\napi_key = sk-live-123456")
            let found = Search.storeMatches(store, query: "zyzzyva", filterSensitive: true)
            suite.expect(found.count == 1 && found.first?.snippet.contains("zyzzyva ledger") == true
                            && found.first?.snippet.contains("sk-live") == false,
                         "image text: the Organizer finds it, with a snippet held to today's filter, got \(found.map(\.snippet))")
            func onDisk() -> Bool {
                (try? Data(contentsOf: store.databaseURL))?.range(of: Data("zyzzyva".utf8)) != nil
            }
            suite.expect(onDisk(), "image text: the word is in the database while the row is")
            _ = try store.deleteFromHistory(found.map(\.row.id))
            suite.expect(Search.storeMatches(store, query: "zyzzyva", filterSensitive: false).isEmpty && !onDisk(),
                         "image text: deleting the row removes the word from the database file")

            _ = try store.upsert(new)
            new.imageText = "quokka census"
            _ = try store.upsert(new)
            suite.expect(Search.storeMatches(store, query: "quokka", filterSensitive: false).count == 1,
                         "image text: a picture copied again with its text updates the row it lands on")
            _ = try store.clear(throughCopiedAt: Date.distantFuture)
            suite.expect(Search.storeMatches(store, query: "quokka", filterSensitive: false).isEmpty
                            && (try? Data(contentsOf: store.databaseURL))?.range(of: Data("quokka".utf8)) == nil,
                         "image text: Clear removes it too")
        }
    }

    // MARK: Timing

    private static func clips(_ count: Int) -> [ClipboardHistoryEntry] {
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet", "kilo",
                     "lima", "meeting", "invoice", "café", "report"]
        var seed: UInt64 = 42
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        return (0..<count).map { index in
            let length = index % 100 == 0 ? 20_000 : 500
            var text = "clip \(index)"
            var size = text.utf8.count
            while size < length {
                let word = " " + words[next(words.count)] + String(next(1_000))
                text += word
                size += word.utf8.count
            }
            if index % 997 == 0 { text += " zyzzyva" }
            return clip(text, age: Double(index))
        }
    }

    private static func milliseconds(_ body: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static func report(_ label: String, _ times: [Double]) {
        let sorted = times.sorted()
        func at(_ share: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] }
        print(String(format: "BarSearch.timing: %@: n=%d p50=%.2f ms p95=%.2f ms max=%.2f ms",
                     label, sorted.count, at(0.5), at(0.95), sorted.last ?? 0))
    }

    private static func timing(_ suite: TestSuite) {
        // Common word, rare word, two words, no match; then a longer common prefix.
        let queries = ["meeting", "zyzzyva", "invoice report", "qqqnomatch"]
        for count in [10_000, 50_000] {
            let entries = clips(count)
            let corpus = Search.Corpus()
            let cold = milliseconds { corpus.warm(entries: entries, revision: 1, imageLabel: "Image") }
            print(String(format: "BarSearch.timing: %d clips folded once in %.0f ms (background)", count, cold))
            var background: [Double] = [], main: [Double] = []
            var hits = 0
            for index in 0..<200 {
                var result = Search.LocalResult()
                background.append(milliseconds {
                    result = corpus.search(queries[index % 4], entries: entries, revision: 1, imageLabel: "Image", notes: [])
                })
                hits += result.clipNames.count + result.clipInside.count
                // What the main thread does for one keystroke over this history, short of building the rows themselves.
                main.append(milliseconds {
                    _ = Search.isSmall(entries: entries, notes: [])
                    let current = Search.current(entries, ids: Set((result.clipNames + result.clipInside).map(\.id)))
                    for found in result.clipNames { _ = current[found.id].map { CommandBarSearch.normalized($0.preview) } }
                    for found in result.clipInside { _ = current[found.id]?.preview }
                })
            }
            suite.expect(hits > 0, "bar search: the timed searches found things")
            report("\(count) clips, in memory, background", background)
            report("\(count) clips, main thread", main)

            withStore(suite) { store in
                try store.transaction {
                    for (index, entry) in entries.enumerated() {
                        _ = try store.upsert(item(entry.text, at: Double(count - index)))
                    }
                }
                var times: [Double] = []
                var found = 0
                for index in 0..<200 {
                    times.append(milliseconds {
                        found += Search.storeMatches(store, query: queries[index % 4], filterSensitive: true).count
                    })
                }
                suite.expect(found > 0, "bar search: the timed store searches found things")
                report("\(count) rows, Organizer store", times)
                for query in queries {
                    var one: [Double] = []
                    for _ in 0..<20 { one.append(milliseconds { _ = Search.storeMatches(store, query: query, filterSensitive: true) }) }
                    report("\(count) rows, store, '\(query)' (\(Search.storeMatches(store, query: query, filterSensitive: true).count) rows)", one)
                }
            }
        }
    }
}
