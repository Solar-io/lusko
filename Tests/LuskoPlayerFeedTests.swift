// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the Feed feed. The parser and its validation of untrusted input (literal JSON fixtures), the
// loader with a stub fetcher (including offline and partial failure), the cache file, the mapping to
// queue entries, the Saved tab's always-present rule and its sentences, and the setting. Part of
// `./build.sh --test-suite=lusko-player`. Every expectation is a hardcoded value.

import Foundation

enum LuskoPlayerFeedTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerFeedTests.testRealShapeIndexAndPlaylistParse") { testRealShape(suite) }
        suite.run("PlayerFeedTests.testMissingDurationNoteExtraFieldsAndOrder") { testTolerance(suite) }
        suite.run("PlayerFeedTests.testOnlyVersionOneIsAccepted") { testVersion(suite) }
        suite.run("PlayerFeedTests.testHostileInputIsRefusedOrDropped") { testHostile(suite) }
        suite.run("PlayerFeedTests.testSizeAndCountCapsAndClamps") { testCaps(suite) }
        suite.run("PlayerFeedTests.testLoaderReadsIndexThenEachPlaylistInOrder") { testLoader(suite) }
        suite.run("PlayerFeedTests.testOfflineKeepsTheLastCachedFeed") { testOffline(suite) }
        suite.run("PlayerFeedTests.testOnePlaylistFailingKeepsItsCachedCopy") { testPartial(suite) }
        suite.run("PlayerFeedTests.testGoodIndexRemovesAPlaylistItNoLongerLists") { testRemoval(suite) }
        suite.run("PlayerFeedTests.testCacheRoundTripsAndCorruptFileIsMovedAside") { testCache(suite) }
        suite.run("PlayerFeedTests.testCacheIsRevalidatedOnLoad") { testCacheRevalidated(suite) }
        suite.run("PlayerFeedTests.testFeedToQueueEntries") { testMapping(suite) }
        suite.run("PlayerFeedTests.testFeedCardsAreAlwaysThereOnlyTheSettingHidesThem") { testAlwaysPresent(suite) }
        suite.run("PlayerFeedTests.testSectionSentences") { testSentences(suite) }
        suite.run("PlayerFeedTests.testCardLinesPolicy") { testCardLines(suite) }
        suite.run("PlayerFeedTests.testFeedAddressSettingPersistsAndIsRegistered") { testSetting(suite) }
        suite.run("PlayerFeedTests.testFeedScopeComesFromTheConfiguredAddress") { testScope(suite) }
    }

    // MARK: - Fixtures

    private static let indexJSON = """
    {"version":1,"updated":"2026-10-28T09:00:00Z","playlists":[
      {"id":"mix-1","title":"Mix 1","description":"First","track_count":2,"duration_seconds":600,
       "url":"https://feed.example.test/playlists/mix-1.json","txt":"https://feed.example.test/playlists/mix-1.txt"},
      {"id":"mix","title":"Mix","description":"Original","track_count":1,"duration_seconds":0,
       "url":"https://feed.example.test/playlists/mix.json","txt":"x"}]}
    """

    private static let radio1JSON = """
    {"version":1,"id":"mix-1","title":"Mix 1","description":"First mix","updated":"2026-10-28T08:00:00Z",
     "track_count":2,"duration_seconds":600,"future_field":{"a":1},
     "tracks":[{"title":"Zeta","artist":"Z Band","youtube_id":"dQw4w9WgXcQ","url":"https://www.youtube.com/watch?v=dQw4w9WgXcQ","duration":380},
               {"title":"Alpha","artist":"A Band","youtube_id":"9bZkp7q19f0","url":"https://www.youtube.com/watch?v=9bZkp7q19f0","duration":220,"extra":true}]}
    """

    private static let originalJSON = """
    {"version":1,"id":"mix","title":"Mix","description":"Original","updated":"2026-10-01T00:00:00Z",
     "tracks":[{"title":"Only","artist":"Solo","youtube_id":"abcdefghijk","note":"Because the bass line"}]}
    """

    private static func data(_ text: String) -> Data { Data(text.utf8) }

    private static func playlist(_ id: String, tracks: [(String, Double?)]) -> LuskoPlayerFeedPlaylist {
        LuskoPlayerFeedPlaylist(id: id, title: id, description: "", updated: nil,
                                tracks: tracks.map { LuskoPlayerFeedTrack(youtubeID: $0.0, title: "t-" + $0.0, artist: "a", duration: $0.1, note: nil) })
    }

    /// Serves fixed bodies by absolute URL; any other URL, or a nil body, is an offline error.
    private struct StubFetcher: LuskoPlayerFeedFetching {
        var bodies: [String: Data?]
        func fetch(_ url: URL, maxBytes: Int) async throws -> Data {
            guard let entry = bodies[url.absoluteString], let body = entry else { throw LuskoPlayerFeedFailure.offline }
            guard body.count <= maxBytes else { throw LuskoPlayerFeedFailure.tooLarge }
            return body
        }
    }

    private static let base = "https://feed.example.test/playlists/"
    private static let scope = LuskoPlayerFeedScope(base + "index.json")!

    private static func fullStub() -> StubFetcher {
        StubFetcher(bodies: [base + "index.json": data(indexJSON),
                             base + "mix-1.json": data(radio1JSON),
                             base + "mix.json": data(originalJSON)])
    }

    // MARK: - Parser

    private static func testRealShape(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testRealShapeIndexAndPlaylistParse"
        let entries = LuskoPlayerFeedParser.parseIndex(data(indexJSON), scope: scope)
        suite.expect(entries?.map(\.id) == ["mix-1", "mix"], "\(name): index ids in file order: \(String(describing: entries))")
        suite.expect(entries?.first?.url.absoluteString == "https://feed.example.test/playlists/mix-1.json", "\(name): index url kept")
        guard let list = LuskoPlayerFeedParser.parsePlaylist(data(radio1JSON), id: "mix-1") else {
            suite.expect(false, "\(name): playlist parses"); return
        }
        suite.expect(list.title == "Mix 1" && list.description == "First mix" && list.updated == "2026-10-28T08:00:00Z", "\(name): header fields")
        suite.expect(list.tracks.map(\.youtubeID) == ["dQw4w9WgXcQ", "9bZkp7q19f0"], "\(name): ids in file order (not sorted by title)")
        suite.expect(list.tracks.map(\.title) == ["Zeta", "Alpha"] && list.tracks[0].artist == "Z Band", "\(name): titles and artists")
        suite.expect(list.tracks.map(\.duration) == [380, 220] && list.trackCount == 2 && list.totalSeconds == 600, "\(name): durations and totals")
    }

    private static func testTolerance(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testMissingDurationNoteExtraFieldsAndOrder"
        guard let list = LuskoPlayerFeedParser.parsePlaylist(data(originalJSON), id: "mix") else {
            suite.expect(false, "\(name): original parses"); return
        }
        suite.expect(list.tracks.count == 1 && list.tracks[0].duration == nil && list.tracks[0].note == "Because the bass line",
                     "\(name): no duration, a note")
        suite.expect(list.totalSeconds == 0, "\(name): no known time")
        let sparse = LuskoPlayerFeedParser.parsePlaylist(data("""
        {"version":1,"tracks":[{"youtube_id":"abcdefghijk"},{"youtube_id":"12345678901","title":7,"duration":"380"}]}
        """), id: "x")
        suite.expect(sparse?.title == "x" && sparse?.description == "" && sparse?.updated == nil, "\(name): missing header falls back to the id")
        suite.expect(sparse?.tracks.map(\.title) == ["abcdefghijk", "12345678901"] && sparse?.tracks.map(\.duration) == [nil, nil],
                     "\(name): missing or wrong-typed title and duration are tolerated: \(String(describing: sparse))")
        suite.expect(LuskoPlayerFeedParser.parsePlaylist(data("{\"version\":1}"), id: "x")?.tracks.isEmpty == true, "\(name): no tracks key is an empty playlist")
    }

    private static func testVersion(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testOnlyVersionOneIsAccepted"
        for bad in ["{\"version\":2,\"playlists\":[]}", "{\"playlists\":[]}", "{\"version\":\"1\",\"playlists\":[]}",
                    "{\"version\":true,\"playlists\":[]}", "[]", "not json", ""] {
            suite.expect(LuskoPlayerFeedParser.parseIndex(data(bad), scope: scope) == nil, "\(name): index refused: \(bad)")
        }
        suite.expect(LuskoPlayerFeedParser.parsePlaylist(data("{\"version\":2,\"tracks\":[]}"), id: "x") == nil, "\(name): playlist v2 refused")
        suite.expect(LuskoPlayerFeedParser.parsePlaylist(data("{\"tracks\":[]}"), id: "x") == nil, "\(name): playlist without a version refused")
        suite.expect(LuskoPlayerFeedParser.parseIndex(data("{\"version\":1,\"playlists\":[]}"), scope: scope)?.isEmpty == true, "\(name): version 1 with none is empty, not refused")
    }

    /// One test over every hostile case: urls, ids, control characters, oversize bodies.
    private static func testHostile(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testHostileInputIsRefusedOrDropped"
        let goodURL = "https://feed.example.test/playlists/a.json"
        let badURLs = [
            "http://feed.example.test/playlists/a.json", "https://feed.example.test.evil.com/playlists/a.json",
            "https://evil.com/playlists/a.json", "https://feed.example.test@evil.com/playlists/a.json",
            "https://user:pw@feed.example.test/playlists/a.json", "https://feed.example.test:8443/playlists/a.json",
            "https://feed.example.test:443/playlists/a.json", "https://feed.example.test/playlists/a.json?x=1",
            "https://feed.example.test/playlists/a.json#f", "https://feed.example.test/other/a.json",
            "https://feed.example.test/playlists/../secret.json", "https://feed.example.test/playlists/%2e%2e/a.json",
            "https://feed.example.test/playlists/sub/a.json", "https://feed.example.test/playlists/a.txt",
            "https://feed.example.test/playlists/.json", "https://OTHER.example.test/playlists/a.json", "https://other.example.test/playlists/a.json",
            "https://sub.feed.example.test/playlists/a.json", "file:///playlists/a.json", "ftp://feed.example.test/playlists/a.json",
            "https://feed.example.test/playlists/a b.json", "https://feed.example.test\\@evil.com/playlists/a.json",
        ]
        suite.expect(URL(string: goodURL).map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } == true, "\(name): the good url passes")
        suite.expect(LuskoPlayerFeedParser.isFeedURL(scope.indexURL, scope: scope), "\(name): the index url passes")
        for bad in badURLs {
            let accepted = URL(string: bad).map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } ?? false
            suite.expect(!accepted, "\(name): refused \(bad)")
        }
        // A hostile url in the index drops that entry only.
        let hostileIndex = """
        {"version":1,"playlists":[{"id":"ok","url":"https://feed.example.test/playlists/ok.json"},
          {"id":"evil","url":"https://evil.com/playlists/evil.json"},{"id":"../x","url":"https://feed.example.test/playlists/x.json"},
          {"id":"ok","url":"https://feed.example.test/playlists/ok.json"},{"id":"","url":"https://feed.example.test/playlists/e.json"},
          {"url":"https://feed.example.test/playlists/n.json"},{"id":"nourl"},7,"s"]}
        """
        suite.expect(LuskoPlayerFeedParser.parseIndex(data(hostileIndex), scope: scope)?.map(\.id) == ["ok"], "\(name): only the one clean, first entry survives")
        // Video ids.
        for bad in ["", "short", "dQw4w9WgXcQ1", "dQw4w9WgXc!", "dQw4w9WgXc ", "../../../a", "dQw4w9WgXc\n", "dQw4w9WgXcé", "<script>ab"] {
            suite.expect(!LuskoPlayerFeedParser.isVideoID(bad), "\(name): not a video id: \(bad.debugDescription)")
        }
        suite.expect(LuskoPlayerFeedParser.isVideoID("a_B-9xYz012"), "\(name): letters, digits, underscore and dash are allowed")
        let mixed = LuskoPlayerFeedParser.parsePlaylist(data("""
        {"version":1,"tracks":[{"youtube_id":"dQw4w9WgXcQ","title":"Good"},{"youtube_id":"bad id here","title":"Bad"},
          {"youtube_id":"http://evil/x","title":"Bad2"},{"youtube_id":12345678901,"title":"Bad3"},{"title":"NoID"},
          {"youtube_id":"9bZkp7q19f0","title":"Line\\none\\u0007\\u0000 two"}]}
        """), id: "p")
        suite.expect(mixed?.tracks.map(\.youtubeID) == ["dQw4w9WgXcQ", "9bZkp7q19f0"], "\(name): bad ids are dropped, good ones keep order: \(String(describing: mixed?.tracks.map(\.youtubeID)))")
        suite.expect(mixed?.tracks.last?.title == "Line one   two", "\(name): control characters become spaces: \(String(describing: mixed?.tracks.last?.title))")
        // Oversize bodies are refused whole.
        let bigIndex = "{\"version\":1,\"playlists\":[],\"pad\":\"" + String(repeating: "a", count: 256 * 1024) + "\"}"
        suite.expect(LuskoPlayerFeedParser.parseIndex(data(bigIndex), scope: scope) == nil, "\(name): an index over 256 KB is refused")
        let bigPlaylist = "{\"version\":1,\"tracks\":[],\"pad\":\"" + String(repeating: "a", count: 1024 * 1024) + "\"}"
        suite.expect(LuskoPlayerFeedParser.parsePlaylist(data(bigPlaylist), id: "p") == nil, "\(name): a playlist over 1 MB is refused")
        suite.expect(LuskoPlayerFeedParser.parsePlaylist(data(originalJSON), id: "../etc") == nil, "\(name): a hostile playlist id is refused")
    }

    private static func testCaps(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testSizeAndCountCapsAndClamps"
        var items: [String] = []
        for number in 0..<150 { items.append("{\"id\":\"p\(number)\",\"url\":\"https://feed.example.test/playlists/p\(number).json\"}") }
        let index = LuskoPlayerFeedParser.parseIndex(data("{\"version\":1,\"playlists\":[" + items.joined(separator: ",") + "]}"), scope: scope)
        suite.expect(index?.count == 100 && index?.last?.id == "p99", "\(name): at most 100 playlists, the first 100: \(String(describing: index?.count))")
        var tracks: [String] = []
        for number in 0..<2100 { tracks.append("{\"youtube_id\":\"abcdefg\(String(format: "%04d", number))\"}") }
        let big = LuskoPlayerFeedParser.parsePlaylist(data("{\"version\":1,\"tracks\":[" + tracks.joined(separator: ",") + "]}"), id: "p")
        suite.expect(big?.tracks.count == 2000 && big?.tracks.last?.youtubeID == "abcdefg1999", "\(name): at most 2000 tracks, the first 2000")
        let long = String(repeating: "x", count: 900)
        let clamped = LuskoPlayerFeedParser.parsePlaylist(data("""
        {"version":1,"title":"\(long)","description":"\(long)","tracks":[{"youtube_id":"abcdefghijk","title":"\(long)","artist":"\(long)","note":"\(long)"}]}
        """), id: "p")
        suite.expect(clamped?.title.count == 200 && clamped?.description.count == 500, "\(name): title 200, description 500")
        suite.expect(clamped?.tracks[0].title.count == 200 && clamped?.tracks[0].artist?.count == 200 && clamped?.tracks[0].note?.count == 300,
                     "\(name): track title 200, artist 200, note 300")
        let durations = LuskoPlayerFeedParser.parsePlaylist(data("""
        {"version":1,"tracks":[{"youtube_id":"aaaaaaaaaaa","duration":86400},{"youtube_id":"bbbbbbbbbbb","duration":86401},
          {"youtube_id":"ccccccccccc","duration":-1},{"youtube_id":"ddddddddddd","duration":0},{"youtube_id":"eeeeeeeeeee","duration":1e30},
          {"youtube_id":"fffffffffff","duration":true},{"youtube_id":"ggggggggggg","duration":212.5}]}
        """), id: "p")
        suite.expect(durations?.tracks.map(\.duration) == [86400, nil, nil, 0, nil, nil, 212.5], "\(name): durations outside 0...86400 and non-numbers are nil: \(String(describing: durations?.tracks.map(\.duration)))")
    }

    // MARK: - Loader

    private static func testLoader(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testLoaderReadsIndexThenEachPlaylistInOrder"
        let outcome = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: fullStub(), scope: scope).refresh(cache: []) }
        suite.expect(outcome.complete, "\(name): every file read")
        suite.expect(outcome.playlists.map(\.id) == ["mix-1", "mix"], "\(name): the index's order")
        suite.expect(outcome.playlists.map(\.trackCount) == [2, 1], "\(name): tracks read")
        // A playlist the index adds later appears without any code naming it.
        let grown = """
        {"version":1,"playlists":[{"id":"mix-9","url":"https://feed.example.test/playlists/mix-9.json"}]}
        """
        let stub = StubFetcher(bodies: [base + "index.json": data(grown),
                                        base + "mix-9.json": data(radio1JSON)])
        let later = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: stub, scope: scope).refresh(cache: []) }
        suite.expect(later.playlists.map(\.id) == ["mix-9"] && later.complete, "\(name): a new id in the index is picked up")
    }

    private static func testOffline(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testOfflineKeepsTheLastCachedFeed"
        let cached = [playlist("mix-1", tracks: [("dQw4w9WgXcQ", 100)])]
        let offline = StubFetcher(bodies: [:])
        let outcome = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: offline, scope: scope).refresh(cache: cached) }
        suite.expect(outcome.playlists == cached && !outcome.complete, "\(name): the cached feed stands in, flagged incomplete")
        let garbage = StubFetcher(bodies: [base + "index.json": data("<html>captive portal</html>")])
        let second = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: garbage, scope: scope).refresh(cache: cached) }
        suite.expect(second.playlists == cached && !second.complete, "\(name): an unreadable index keeps the cache too")
        let v2 = StubFetcher(bodies: [base + "index.json": data("{\"version\":2,\"playlists\":[]}")])
        let third = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: v2, scope: scope).refresh(cache: cached) }
        suite.expect(third.playlists == cached && !third.complete, "\(name): a version 2 index keeps the cache")
        let none = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: offline, scope: scope).refresh(cache: []) }
        suite.expect(none.playlists.isEmpty && !none.complete, "\(name): offline with no cache is empty and flagged")
    }

    private static func testPartial(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testOnePlaylistFailingKeepsItsCachedCopy"
        let old = playlist("mix", tracks: [("zzzzzzzzzzz", 10)])
        let stub: StubFetcher = {
            var made = fullStub()
            made.bodies[base + "mix.json"] = .some(nil)
            return made
        }()
        let outcome = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: stub, scope: scope).refresh(cache: [old]) }
        suite.expect(outcome.playlists.map(\.id) == ["mix-1", "mix"] && !outcome.complete, "\(name): both present, flagged incomplete")
        suite.expect(outcome.playlists.first { $0.id == "mix" } == old && outcome.playlists.first?.trackCount == 2, "\(name): the failed one is the cached copy, the other is fresh")
        let noCopy = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: stub, scope: scope).refresh(cache: []) }
        suite.expect(noCopy.playlists.map(\.id) == ["mix-1"] && !noCopy.complete, "\(name): with no cached copy the failed one is simply absent")
    }

    private static func testRemoval(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testGoodIndexRemovesAPlaylistItNoLongerLists"
        let gone = playlist("retired", tracks: [("zzzzzzzzzzz", 10)])
        let outcome = LuskoPlayerTests.blocking { await LuskoPlayerFeedLoader(fetcher: fullStub(), scope: scope).refresh(cache: [gone]) }
        suite.expect(!outcome.playlists.contains { $0.id == "retired" } && outcome.complete, "\(name): the feed is the truth when it was read")
    }

    // MARK: - Cache

    private static func tempDirectory(_ label: String) -> String {
        NSTemporaryDirectory() + "lusko-player-feed-\(label)-" + UUID().uuidString
    }

    private static func testCache(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testCacheRoundTripsAndCorruptFileIsMovedAside"
        let directory = tempDirectory("rt")
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let store = LuskoPlayerFeedStore(path: directory + "/player/feed.json")
        suite.expect(store.load() == LuskoPlayerFeedCache(), "\(name): no file reads as an empty feed")
        var list = playlist("mix-1", tracks: [("dQw4w9WgXcQ", 380), ("9bZkp7q19f0", nil)])
        list.title = "Mix 1"
        list.tracks[0].note = "why"
        let saved = LuskoPlayerFeedCache(feedAddress: nil, updatedAt: Date(timeIntervalSince1970: 1_800_000_000), playlists: [list])
        store.save(saved)
        suite.expect(store.load() == saved, "\(name): the feed and its time come back unchanged")
        suite.expect(LuskoPlayerFeedStore.defaultPath(variant: .release, home: "/Users/x").hasSuffix("/player/feed.json"),
                     "\(name): lives in the player directory beside state.json")
        // Corrupt: moved aside, starts empty, and a later save works.
        try? "{ not json".write(toFile: store.path, atomically: true, encoding: .utf8)
        suite.expect(store.load() == LuskoPlayerFeedCache(), "\(name): a corrupt file reads as empty")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory + "/player")) ?? []
        suite.expect(names.contains { $0.hasPrefix("feed.json.corrupt-") } && !names.contains("feed.json"), "\(name): the corrupt file was moved aside, not deleted: \(names)")
        // Another version is also moved aside.
        try? "{\"version\":9,\"playlists\":[]}".write(toFile: store.path, atomically: true, encoding: .utf8)
        suite.expect(store.load() == LuskoPlayerFeedCache(), "\(name): a newer version is not read")
        store.save(saved)
        suite.expect(store.load() == saved, "\(name): saving after a corrupt file works")
    }

    private static func testCacheRevalidated(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testCacheIsRevalidatedOnLoad"
        let directory = tempDirectory("rv")
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/feed.json"
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let hand = """
        {"version":1,"updatedAt":1800000000,"playlists":[
          {"id":"good","title":"G","description":"","tracks":[{"youtubeID":"dQw4w9WgXcQ","title":"ok","duration":99999999},{"youtubeID":"../../bad","title":"bad"}]},
          {"id":"../evil","title":"E","description":"","tracks":[]}]}
        """
        try? hand.write(toFile: path, atomically: true, encoding: .utf8)
        let loaded = LuskoPlayerFeedStore(path: path).load()
        suite.expect(loaded.playlists.map(\.id) == ["good"], "\(name): a bad playlist id is dropped: \(loaded.playlists.map(\.id))")
        suite.expect(loaded.playlists.first?.tracks.map(\.youtubeID) == ["dQw4w9WgXcQ"], "\(name): a bad video id is dropped")
        suite.expect(loaded.playlists.first?.tracks.first?.duration == nil, "\(name): an out-of-range duration is cleared")
    }

    // MARK: - Mapping and the Saved section

    private static func testMapping(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testFeedToQueueEntries"
        let list = LuskoPlayerFeedPlaylist(id: "mix-1", title: "T", description: "", updated: nil, tracks: [
            LuskoPlayerFeedTrack(youtubeID: "ccccccccccc", title: "Third in title, first in file", artist: "C", duration: 200, note: nil),
            LuskoPlayerFeedTrack(youtubeID: "bad", title: "Dropped", artist: nil, duration: 1, note: nil),
            LuskoPlayerFeedTrack(youtubeID: "aaaaaaaaaaa", title: "No length", artist: nil, duration: nil, note: "n"),
            LuskoPlayerFeedTrack(youtubeID: "bbbbbbbbbbb", title: "Last", artist: "B", duration: 30, note: nil),
        ])
        var counter = 0
        let entries = LuskoPlayerFeedMapping.entries(for: list) { counter += 1; return "uid-\(counter)" }
        suite.expect(entries.map(\.uid) == ["uid-1", "uid-2", "uid-3"], "\(name): one uid per kept entry, bad ids drop without using one: \(entries.map(\.uid))")
        suite.expect(entries.map(\.title) == ["Third in title, first in file", "No length", "Last"], "\(name): feed order preserved")
        suite.expect(entries.map(\.duration) == [200, nil, 30], "\(name): duration is optional")
        suite.expect(entries[0].sourceURL == "https://www.youtube.com/watch?v=ccccccccccc" && entries[0].kind == .video, "\(name): watch url and video kind")
        suite.expect(entries[0].thumbnailURL == "https://i.ytimg.com/vi/ccccccccccc/hqdefault.jpg", "\(name): hqdefault thumbnail")
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(entries[0].thumbnailURL) == "https://i.ytimg.com/vi/ccccccccccc/hqdefault.jpg",
                     "\(name): the artwork allowlist accepts it")
        suite.expect(entries.allSatisfy { $0.originID == "feed:mix-1" } && entries[1].artist == nil, "\(name): origin and artist")
        suite.expect(!entries[1].isLive, "\(name): a track without a length is not mistaken for a live stream")
        suite.expect(LuskoPlayerFeedMapping.entries(for: playlist("e", tracks: [])) { "u" }.isEmpty, "\(name): empty playlist, no entries")
        // Replacing the queue then appending plays the feed's first track.
        var state = LuskoPlayerQueue.State(items: [LuskoPlayerTests.entry("old")], currentUID: "old", isPlaying: true)
        state = LuskoPlayerQueue.reduce(state, .clear).0
        let (after, effects) = LuskoPlayerQueue.reduce(state, .append(entries))
        suite.expect(after.items.map(\.uid) == ["uid-1", "uid-2", "uid-3"] && after.currentUID == "uid-1" && after.isPlaying
                     && effects == [.load(entries[0])], "\(name): clear then append starts the first track and nothing from before")
    }

    private static func testAlwaysPresent(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testFeedCardsAreAlwaysThereOnlyTheSettingHidesThem"
        let feed = [playlist("mix-1", tracks: [("aaaaaaaaaaa", 1)]), playlist("mix", tracks: [("bbbbbbbbbbb", nil)])]
        // The owner's own sources are not an input to the section at all; edit them every way.
        var snapshot = LuskoPlayerSnapshot()
        snapshot.sources = [LuskoPlayerSavedSource(id: "s1", kind: .playlist, sourceURL: "https://www.youtube.com/playlist?list=PLabc", title: "Mine")]
        suite.expect(LuskoPlayerFeedSection.cards(feed: feed, enabled: true).map(\.id) == ["mix-1", "mix"], "\(name): present with a source saved")
        snapshot.sources.removeAll()
        suite.expect(LuskoPlayerFeedSection.cards(feed: feed, enabled: true).map(\.id) == ["mix-1", "mix"], "\(name): present after every source is removed")
        suite.expect(LuskoPlayerFeedSection.cards(feed: feed, enabled: false).isEmpty, "\(name): hidden only by the setting")
        suite.expect(LuskoPlayerFeedSection.cards(feed: [], enabled: true).isEmpty, "\(name): nothing loaded, nothing drawn")
        // Feed playlists never enter the snapshot, so they survive a Player reinstall via the cache file.
        let encoded = (try? JSONEncoder().encode(snapshot)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        suite.expect(!encoded.contains("feed"), "\(name): the snapshot holds no feed playlist")
        // Entries from the feed are recognisable and are not mistaken for a saved source's.
        suite.expect(LuskoPlayerFeedMapping.originID(for: feed[0]) == "feed:mix-1", "\(name): origin id")
    }

    private static func testSentences(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testSectionSentences"
        let twelve = playlist("a", tracks: (0..<12).map { (String(format: "abcdefg%04d", $0), 360.0) })
        suite.expect(LuskoPlayerFeedSection.summary(twelve) == "12 tracks · 1 h 12 min", "\(name): 12 x 6 min is 1 h 12 min: \(LuskoPlayerFeedSection.summary(twelve))")
        let five = playlist("b", tracks: [("aaaaaaaaaaa", 3900)])
        suite.expect(LuskoPlayerFeedSection.summary(five) == "1 track · 1 h 05 min", "\(name): minutes padded after hours: \(LuskoPlayerFeedSection.summary(five))")
        suite.expect(LuskoPlayerFeedSection.summary(playlist("c", tracks: [("aaaaaaaaaaa", 250), ("bbbbbbbbbbb", 120)])) == "2 tracks · 6 min", "\(name): under an hour")
        suite.expect(LuskoPlayerFeedSection.summary(playlist("d", tracks: [("aaaaaaaaaaa", nil), ("bbbbbbbbbbb", nil), ("ccccccccccc", 30)])) == "3 tracks", "\(name): no length worth showing")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        suite.expect(LuskoPlayerFeedSection.updatedCaption(nil, now: now) == nil, "\(name): no date, no caption")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(-20), now: now) == "Updated just now", "\(name): just now")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(-300), now: now) == "Updated 5 min ago", "\(name): minutes")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(-7300), now: now) == "Updated 2 h ago", "\(name): hours")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(-86_400), now: now) == "Updated 1 day ago", "\(name): one day")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(-3 * 86_400), now: now) == "Updated 3 days ago", "\(name): days")
        suite.expect(LuskoPlayerFeedSection.updatedCaption(now.addingTimeInterval(500), now: now) == "Updated just now", "\(name): a future stamp is not negative")
        let m = LuskoPlayerFeedSection.message
        suite.expect(m(true, true, false, false) == nil, "\(name): cards and no problem, no message")
        suite.expect(m(true, true, true, false) == "The feed's playlists could not be loaded. Showing the last copy.", "\(name): offline with a copy")
        suite.expect(m(true, true, true, true) == nil, "\(name): while refreshing the old warning waits")
        suite.expect(m(false, true, true, false) == "The feed's playlists could not be loaded.", "\(name): offline with no copy")
        suite.expect(m(false, false, false, false) == "Loading the feed's playlists…" && m(false, true, false, true) == "Loading the feed's playlists…", "\(name): loading")
        suite.expect(m(false, true, false, false) == "The feed has no playlists right now.", "\(name): a read, empty feed")
    }

    private static func testSetting(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testFeedAddressSettingPersistsAndIsRegistered"
        suite.expect(LuskoPlayerLayoutOptions().feedURL.isEmpty, "\(name): no feed address by default")
        suite.expect(LuskoPlayerDefaults.registered["mixerPlayerFeedURL"] as? String == "", "\(name): registered blank, so a Settings backup carries it")
        let suiteName = "vorss.tests.player-feed-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults).feedURL.isEmpty, "\(name): nothing stored reads as blank")
        var options = LuskoPlayerLayoutOptions()
        options.feedURL = base + "index.json"
        LuskoPlayerLayoutDefaults.save(options, defaults)
        suite.expect(defaults.string(forKey: "mixerPlayerFeedURL") == base + "index.json", "\(name): stored under its literal key")
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults).feedURL == base + "index.json", "\(name): reads back")
        defaults.set(["x"], forKey: "mixerPlayerFeedURL")
        suite.expect(LuskoPlayerLayoutDefaults.load(defaults).feedURL.isEmpty, "\(name): an unreadable value reads as blank")
    }

    private static func testScope(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testFeedScopeComesFromTheConfiguredAddress"
        let other = LuskoPlayerFeedScope("https://media.example.org:8443/lists/v1/index.json")
        suite.expect(other?.host == "media.example.org" && other?.port == 8443 && other?.pathPrefix == "/lists/v1/", "\(name): host, port and folder come from the address")
        suite.expect(other.flatMap { scope in URL(string: "https://media.example.org:8443/lists/v1/a.json").map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } } == true, "\(name): a file beside the index passes")
        suite.expect(other.flatMap { scope in URL(string: "https://media.example.org/lists/v1/a.json").map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } } == false, "\(name): another port is refused")
        suite.expect(other.flatMap { scope in URL(string: "https://feed.example.test/playlists/a.json").map { LuskoPlayerFeedParser.isFeedURL($0, scope: scope) } } == false, "\(name): the default test host is refused under another feed")
        for bad in ["", "   ", "http://feed.example.test/index.json", "https://user:pw@feed.example.test/index.json", "https://feed.example.test/index.json?x=1",
                    "https://feed.example.test/index", "file:///index.json", "feed.example.test/index.json", "https://feed.example.test/a%20b/index.json"] {
            suite.expect(LuskoPlayerFeedScope(bad) == nil, "\(name): not a usable address: \(bad)")
        }
    }

    private static func testCardLines(_ suite: TestSuite) {
        let name = "PlayerFeedTests.testCardLinesPolicy"
        suite.expect(LuskoPlayerFeedCardLayout.titleLines == 2, "\(name): a title wraps to two lines")
        suite.expect(LuskoPlayerFeedCardLayout.descriptionLines == 2, "\(name): a description takes two lines at most")
        suite.expect(LuskoPlayerFeedCardLayout.metadataLines == 1, "\(name): the length line is one line")
        suite.expect(!LuskoPlayerFeedCardLayout.playShowsLabel, "\(name): Play is an icon, so the text keeps the width")
    }
}
