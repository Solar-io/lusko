// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the audio player's pure core and its resolver. Part of `./build.sh --test-suite=lusko-player`
// (docs/lusko/WPP-PLAYER.md, "Tests"). The resolver runs the real process runner against a STUB
// yt-dlp shell script written into a temp directory, so no network is touched.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoPlayerTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerURLTests.testVideoForms") { testVideoForms(suite) }
        suite.run("PlayerURLTests.testPlaylistForms") { testPlaylistForms(suite) }
        suite.run("PlayerURLTests.testStreamsAndRejects") { testStreamsAndRejects(suite) }
        suite.run("PlayerQueueTests.testAppendToIdleLaneStartsPlayback") { testAppendStarts(suite) }
        suite.run("PlayerQueueTests.testEndedAdvancesAndStopsAtTheEnd") { testEndedAdvances(suite) }
        suite.run("PlayerQueueTests.testFailureRetriesOnceThenSkips") { testRetryThenSkip(suite) }
        suite.run("PlayerQueueTests.testReadyRearmsTheRetry") { testReadyRearms(suite) }
        suite.run("PlayerQueueTests.testRemovingTheCurrentTrackMovesOn") { testRemoveCurrent(suite) }
        suite.run("PlayerQueueTests.testRemovingASourceDropsItsEntries") { testRemoveOrigin(suite) }
        suite.run("PlayerQueueTests.testMoveJumpAndPrevious") { testMoveJumpPrevious(suite) }
        suite.run("PlayerQueueTests.testPlayPauseEffects") { testPlayPause(suite) }
        suite.run("PlayerQueueTests.testLiveIsAStreamWithoutDuration") { testLive(suite) }
        suite.run("PlayerYTDLPTests.testMetadataForVideoAndLive") { testMetadata(suite) }
        suite.run("PlayerYTDLPTests.testFlatPlaylistSkipsUnusableEntries") { testPlaylistParse(suite) }
        suite.run("PlayerYTDLPTests.testStreamURLAndExpiry") { testStreamURL(suite) }
        suite.run("PlayerResolverTests.testStubEngineResolvesAndCachesUntilExpiry") { testResolverCache(suite) }
        suite.run("PlayerResolverTests.testForceRefreshAsksYTDLPAgain") { testForceRefresh(suite) }
        suite.run("PlayerResolverTests.testMissingEngineIsNamed") { testMissingEngine(suite) }
        suite.run("PlayerResolverTests.testRefusalCarriesYTDLPsWords") { testRefusal(suite) }
        suite.run("PlayerResolverTests.testPlaylistExpandsThroughStub") { testPlaylistStub(suite) }
        suite.run("PlayerResolverTests.testLiveAndVideoMetadataRouteThroughStub") { testRoutingStub(suite) }
        suite.run("PlayerSnapshotTests.testRestoredLanesComeBackPaused") { testRestoredPaused(suite) }
        suite.run("PlayerSnapshotTests.testSnapshotRoundTripsThroughDisk") { testRoundTrip(suite) }
        suite.run("PlayerSnapshotTests.testUnreadableFileIsMovedAside") { testCorruptFile(suite) }
        suite.run("PlayerSnapshotTests.testTasteLogIsBounded") { testTasteBound(suite) }
        LuskoPlayerTintTests.run(suite)  // the Player window: artwork tint and the mini player
        suite.run("PlayerSourcesTests.testEntriesAndSavedSources") { testSources(suite) }
        suite.run("PlayerArtworkTests.testAcceptsOnlyAllowlistedHTTPSImageHosts") { testArtworkAllowlist(suite) }
        suite.run("PlayerArtworkTests.testRejectsSchemesHostsAndCredentials") { testArtworkRejects(suite) }
        suite.run("PlayerArtworkTests.testMetadataAndPlaylistDropUnsafeThumbnails") { testArtworkFromMetadata(suite) }
        suite.run("PlayerArtworkTests.testContentLengthOverLimitIsRefused") { testArtworkContentLength(suite) }
        suite.run("PlayerArtworkTests.testBodyStopsAtTheExactByteLimit") { testArtworkBoundedBody(suite) }
        suite.run("PlayerArtworkTests.testCacheCostLimitIsBounded") { testArtworkCacheLimits(suite) }
        suite.run("PlayerArtworkTests.testPixelBudgetAndDecodedCost") { testArtworkPixels(suite) }
        suite.run("PlayerArtworkTests.testForbiddenRawCharactersAreRefused") { testArtworkRawCharacters(suite) }
        suite.run("PlayerArtworkTests.testStrictHostGrammar") { testArtworkHostGrammar(suite) }
        suite.run("PlayerArtworkTests.testFrameCountAndThumbnailBudget") { testArtworkFramesAndThumbnail(suite) }
        LuskoPlayerRegistrationTests.run(suite)
        LuskoPlayerAudioTests.run(suite)
        LuskoPlayerDiagnosticsTests.run(suite)
        LuskoPlayerPillTests.run(suite)
        LuskoPlayerPillModelTests.run(suite)
        LuskoPlayerLoadTests.run(suite)
        LuskoPlayerLayoutTests.run(suite)
        LuskoPlayerLibraryTests.run(suite)
        LuskoPlayerFeedTests.run(suite)
    }

    // MARK: - Fixtures

    private static let rick = "dQw4w9WgXcQ"

    static func entry(_ uid: String, kind: LuskoPlayerEntry.Kind = .video,
                              duration: Double? = 200, origin: String? = nil) -> LuskoPlayerEntry {
        LuskoPlayerEntry(uid: uid, kind: kind, sourceURL: "https://example.test/\(uid)", title: uid,
                         artist: nil, thumbnailURL: nil, duration: duration, originID: origin)
    }

    private static let metadataJSON = """
    {"title":"Never Gonna Give You Up","artist":"Rick Astley","duration":213,\
    "thumbnail":"https://i.ytimg.com/vi/x/hq.jpg","is_live":false}
    """

    private static let playlistJSON = """
    {"_type":"playlist","id":"PLx","title":"Night Mix","entries":[
    {"_type":"url","id":"dQw4w9WgXcQ","title":"Never Gonna","duration":213,"uploader":"Rick"},
    {"_type":"url","id":"short","title":"Bad id"},
    {"_type":"url","title":"[Private video]"},
    {"_type":"url","id":"aaaaaaaaaaa","title":"","duration":0}
    ]}
    """

    /// What yt-dlp says about a live stream: no duration, live_status is_live.
    private static let liveMetadataJSON = #"{"title":"Live Radio","uploader":"Radio","live_status":"is_live","duration":null,"thumbnail":"https://i.ytimg.com/live.jpg"}"#

    /// A far-future expiry, so the cache never expires by accident during a test.
    private static let farExpiry = 4102444800.0

    // MARK: - URL

    private static func testVideoForms(_ suite: TestSuite) {
        let name = "PlayerURLTests.testVideoForms"
        let cases: [(String, String)] = [
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ"),
            ("youtu.be/dQw4w9WgXcQ?si=abc", "dQw4w9WgXcQ"),
            ("  https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=10  ", "dQw4w9WgXcQ"),
            ("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=PLabc", "dQw4w9WgXcQ"),
            ("https://www.youtube.com/shorts/dQw4w9WgXcQ", "dQw4w9WgXcQ"),
            ("https://youtube.com/live/abcdefghijk", "abcdefghijk"),
            ("https://www.youtube.com/embed/dQw4w9WgXcQ", "dQw4w9WgXcQ"),
        ]
        for (text, id) in cases {
            suite.expect(LuskoPlayerURL.classify(text) == .video(id: id), "\(name): \(text) is video \(id)")
        }
    }

    private static func testPlaylistForms(_ suite: TestSuite) {
        let name = "PlayerURLTests.testPlaylistForms"
        suite.expect(LuskoPlayerURL.classify("https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")
                     == .playlist(id: "PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf"), "\(name): playlist page")
        suite.expect(LuskoPlayerURL.classify("https://www.youtube.com/watch?list=PL123&feature=x") == .playlist(id: "PL123"),
                     "\(name): watch URL with only a list is the playlist")
        suite.expect(LuskoPlayerURL.classify("youtube.com/playlist?list=OLAK5uy_x") == .playlist(id: "OLAK5uy_x"),
                     "\(name): bare host, underscore id")
    }

    private static func testStreamsAndRejects(_ suite: TestSuite) {
        let name = "PlayerURLTests.testStreamsAndRejects"
        suite.expect(LuskoPlayerURL.classify("https://stream.example.com/live.mp3")
                     == .stream(url: URL(string: "https://stream.example.com/live.mp3")!), "\(name): direct stream")
        suite.expect(LuskoPlayerURL.classify("http://radio.example.org:8000/stream")
                     == .stream(url: URL(string: "http://radio.example.org:8000/stream")!), "\(name): http with port")
        let rejected = ["", "not a url", "ftp://example.com/a.mp3", "https://www.youtube.com/watch?v=short",
                        "https://www.youtube.com/@channel", "https://youtu.be/", "https://www.youtube.com/watch?v=dQw4w9WgXc!",
                        "https://www.youtube.com/watch?v=dQw4w9WgXcQ extra"]
        for text in rejected {
            suite.expect(LuskoPlayerURL.classify(text) == nil, "\(name): rejects \"\(text)\"")
        }
    }

    // MARK: - Queue reducer

    private static func testAppendStarts(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testAppendToIdleLaneStartsPlayback"
        let (state, effects) = LuskoPlayerQueue.reduce(LuskoPlayerQueue.State(), .append([entry("a"), entry("b")]))
        suite.expect(state.currentUID == "a" && state.isPlaying && state.items.count == 2,
                     "\(name): first pasted item becomes current and plays")
        suite.expect(effects == [.load(entry("a"))], "\(name): one load effect for the first item: \(effects)")

        let (second, more) = LuskoPlayerQueue.reduce(state, .append([entry("c"), entry("a")]))
        suite.expect(second.items.map(\.uid) == ["a", "b", "c"], "\(name): duplicate uid is ignored, c is appended")
        suite.expect(second.currentUID == "a" && more.isEmpty, "\(name): appending to a busy lane changes nothing else")
    }

    private static func testEndedAdvances(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testEndedAdvancesAndStopsAtTheEnd"
        var state = LuskoPlayerQueue.State(items: [entry("a"), entry("b")], currentUID: "a", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        (state, effects) = LuskoPlayerQueue.reduce(state, .ended(uid: "a"))
        suite.expect(state.currentUID == "b" && effects == [.load(entry("b"))], "\(name): a ends, b loads")
        (state, effects) = LuskoPlayerQueue.reduce(state, .ended(uid: "a"))
        suite.expect(state.currentUID == "b" && effects.isEmpty, "\(name): a late end event for a is ignored")
        (state, effects) = LuskoPlayerQueue.reduce(state, .ended(uid: "b"))
        suite.expect(state.currentUID == nil && !state.isPlaying && effects == [.stop], "\(name): end of queue stops")
    }

    private static func testRetryThenSkip(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testFailureRetriesOnceThenSkips"
        var state = LuskoPlayerQueue.State(items: [entry("a"), entry("b"), entry("c")], currentUID: "a", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        // The ladder: HLS fails, the progressive fallback (fresh URL) is tried, that fails, one more
        // progressive retry, and only then is the track skipped.
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.reresolve(entry("a"), .progressive)] && state.currentUID == "a",
                     "\(name): first failure falls back to progressive for the same track: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.reresolve(entry("a"), .progressive)] && state.currentUID == "a",
                     "\(name): a failed fallback gets the one retry, same track: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.skipped(uid: "a"), .load(entry("b"))] && state.currentUID == "b",
                     "\(name): the failed retry skips to b: \(effects)")
        suite.expect(state.isPlaying && !state.retried.contains("a") && !state.fellBack.contains("a"),
                     "\(name): still playing, ladder flags released")
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects.isEmpty && state.currentUID == "b", "\(name): a failure for a non-current entry is ignored")
    }

    private static func testReadyRearms(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testReadyRearmsTheRetry"
        var state = LuskoPlayerQueue.State(items: [entry("a")], currentUID: "a", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        (state, _) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        (state, _) = LuskoPlayerQueue.reduce(state, .ready(uid: "a"))
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.reresolve(entry("a"), .progressive)],
                     "\(name): after a good start the next failure gets the whole ladder again: \(effects)")
    }

    private static func testRemoveCurrent(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testRemovingTheCurrentTrackMovesOn"
        var state = LuskoPlayerQueue.State(items: [entry("a"), entry("b"), entry("c")], currentUID: "b", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        (state, effects) = LuskoPlayerQueue.reduce(state, .remove(uid: "b"))
        suite.expect(state.currentUID == "c" && effects == [.load(entry("c"))], "\(name): removing b plays c: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .remove(uid: "a"))
        suite.expect(state.currentUID == "c" && effects.isEmpty, "\(name): removing a non-current row is silent")
        (state, effects) = LuskoPlayerQueue.reduce(state, .remove(uid: "c"))
        suite.expect(state.currentUID == nil && !state.isPlaying && effects == [.stop], "\(name): removing the last current stops")
    }

    private static func testRemoveOrigin(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testRemovingASourceDropsItsEntries"
        let items = [entry("a", origin: "src"), entry("b"), entry("c", origin: "src")]
        let state = LuskoPlayerQueue.State(items: items, currentUID: "c", isPlaying: true)
        let (next, effects) = LuskoPlayerQueue.reduce(state, .removeOrigin("src"))
        suite.expect(next.items.map(\.uid) == ["b"], "\(name): both entries from the source go")
        suite.expect(next.currentUID == nil && effects == [.stop], "\(name): the playing one was among them, so it stops: \(effects)")
    }

    private static func testMoveJumpPrevious(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testMoveJumpAndPrevious"
        var state = LuskoPlayerQueue.State(items: [entry("a"), entry("b"), entry("c")], currentUID: "b", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        (state, effects) = LuskoPlayerQueue.reduce(state, .move(uid: "c", toIndex: 0))
        suite.expect(state.items.map(\.uid) == ["c", "a", "b"] && effects.isEmpty, "\(name): c moves to the front")
        (state, _) = LuskoPlayerQueue.reduce(state, .move(uid: "c", toIndex: 99))
        suite.expect(state.items.map(\.uid) == ["a", "b", "c"], "\(name): an out-of-range target clamps to the end")
        (state, effects) = LuskoPlayerQueue.reduce(state, .jump(uid: "c"))
        suite.expect(state.currentUID == "c" && state.isPlaying && effects == [.load(entry("c"))], "\(name): jump loads c")
        (state, effects) = LuskoPlayerQueue.reduce(state, .previous)
        suite.expect(state.currentUID == "b" && effects == [.load(entry("b"))], "\(name): previous goes back to b")
        (state, effects) = LuskoPlayerQueue.reduce(state, .previous)
        (state, effects) = LuskoPlayerQueue.reduce(state, .previous)
        suite.expect(state.currentUID == "a" && effects == [.restart], "\(name): previous at the first item restarts it")
    }

    private static func testPlayPause(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testPlayPauseEffects"
        var state = LuskoPlayerQueue.State(items: [entry("a")], currentUID: "a", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]
        (state, effects) = LuskoPlayerQueue.reduce(state, .setPlaying(false))
        suite.expect(effects == [.pause] && !state.isPlaying, "\(name): pause")
        (state, effects) = LuskoPlayerQueue.reduce(state, .setPlaying(false))
        suite.expect(effects.isEmpty, "\(name): pausing while paused does nothing")
        (state, effects) = LuskoPlayerQueue.reduce(state, .setPlaying(true))
        suite.expect(effects == [.play] && state.isPlaying, "\(name): play resumes the current item")
        let empty = LuskoPlayerQueue.reduce(LuskoPlayerQueue.State(), .setPlaying(true))
        suite.expect(empty.0.currentUID == nil && empty.1.isEmpty, "\(name): play on an empty lane does nothing")
    }

    private static func testLive(_ suite: TestSuite) {
        let name = "PlayerQueueTests.testLiveIsAStreamWithoutDuration"
        suite.expect(entry("s", kind: .stream, duration: nil).isLive, "\(name): a stream with no duration is live")
        suite.expect(!entry("v", kind: .video, duration: 200).isLive, "\(name): a video with a duration is not live")
        suite.expect(!entry("s2", kind: .stream, duration: 60).isLive, "\(name): a stream that reports a duration is not live")
    }

    // MARK: - yt-dlp output

    private static func testMetadata(_ suite: TestSuite) {
        let name = "PlayerYTDLPTests.testMetadataForVideoAndLive"
        let vod = try? LuskoPlayerMetadata.parse(Data(metadataJSON.utf8))
        suite.expect(vod == LuskoPlayerMetadata(title: "Never Gonna Give You Up", artist: "Rick Astley", duration: 213,
                                                thumbnailURL: "https://i.ytimg.com/vi/x/hq.jpg", isLive: false),
                     "\(name): a video keeps its duration: \(String(describing: vod))")
        let live = """
        {"title":"Radio FM","uploader":"Radio","live_status":"is_live","duration":null,\
        "thumbnails":[{"url":"https://i.ytimg.com/small.jpg","width":100},{"url":"https://i.ytimg.com/big.jpg","width":500}]}
        """
        let stream = try? LuskoPlayerMetadata.parse(Data(live.utf8))
        suite.expect(stream?.isLive == true && stream?.duration == nil, "\(name): live_status is_live means no duration")
        suite.expect(stream?.thumbnailURL == "https://i.ytimg.com/big.jpg" && stream?.artist == "Radio",
                     "\(name): no direct thumbnail falls back to the widest, uploader is the artist")
        suite.expect((try? LuskoPlayerMetadata.parse(Data("{}".utf8))) == nil, "\(name): a title is required")
        do {
            _ = try LuskoPlayerMetadata.parse(Data("<html>".utf8))
            suite.expect(false, "\(name): HTML is not JSON")
        } catch {
            suite.expect((error as? LuskoPlayerYTDLPParseError) == .notJSON, "\(name): HTML is reported as not JSON")
        }
    }

    private static func testPlaylistParse(_ suite: TestSuite) {
        let name = "PlayerYTDLPTests.testFlatPlaylistSkipsUnusableEntries"
        let playlist = try? LuskoPlayerPlaylist.parse(Data(playlistJSON.utf8))
        suite.expect(playlist?.title == "Night Mix", "\(name): the playlist title is read")
        suite.expect(playlist?.entries.map(\.videoID) == [rick, "aaaaaaaaaaa"],
                     "\(name): entries with an unusable or missing id are dropped: \(String(describing: playlist?.entries.map(\.videoID)))")
        let first = playlist?.entries.first
        suite.expect(first?.title == "Never Gonna" && first?.artist == "Rick" && first?.duration == 213,
                     "\(name): the first entry keeps title, uploader and duration")
        suite.expect(playlist?.entries.last?.title == "aaaaaaaaaaa" && playlist?.entries.last?.duration == nil,
                     "\(name): an empty title falls back to the id and a zero duration is unknown")
    }

    private static func testStreamURL(_ suite: TestSuite) {
        let name = "PlayerYTDLPTests.testStreamURLAndExpiry"
        let url = try? LuskoPlayerStreamURL.parse(stdout: "https://rr1.googlevideo.com/a?expire=4102444800&x=1\n")
        suite.expect(url?.host == "rr1.googlevideo.com", "\(name): the URL line is read")
        suite.expect(url.flatMap(LuskoPlayerStreamURL.expiry(of:)) == Date(timeIntervalSince1970: 4102444800),
                     "\(name): expire= is the expiry")
        let second = try? LuskoPlayerStreamURL.parse(stdout: "WARNING: junk\nhttps://a.example/1\nhttps://a.example/2\n")
        suite.expect(second?.absoluteString == "https://a.example/1", "\(name): the first http line wins, warnings skipped")
        suite.expect((try? LuskoPlayerStreamURL.parse(stdout: "WARNING: nothing\n")) == nil, "\(name): no URL is an error")
        suite.expect(LuskoPlayerStreamURL.expiry(of: URL(string: "https://a.example/1")!) == nil,
                     "\(name): a URL without expire= has no expiry")
    }

    // MARK: - Resolver against a stub yt-dlp

    final class StubEngine {
        let directory: String
        let executable: String
        let log: String

        init() throws {
            directory = NSTemporaryDirectory() + "lusko-player-tests-" + UUID().uuidString
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            executable = directory + "/yt-dlp"
            log = directory + "/calls.log"
            // Matches on space-delimited argv words, so a URL cannot be mistaken for a flag.
            let script = """
            #!/bin/sh
            echo "$*" >> '\(log)'
            case " $* " in
              *" refuse "*) echo "ERROR: [youtube] Video unavailable" >&2; exit 1 ;;
              *" --flat-playlist "*) printf '%s\\n' '\(playlistJSON.replacingOccurrences(of: "\n", with: " "))'; exit 0 ;;
              *"/live/"*) printf '%s\\n' '\(liveMetadataJSON)'; exit 0 ;;
              *" -J "*) printf '%s\\n' '\(metadataJSON)'; exit 0 ;;
              *" 234/233/"*) echo 'https://manifest.googlevideo.com/api/manifest/hls_playlist/expire/\(Int(farExpiry))/itag/234/source/youtube/'; exit 0 ;;
              *" -g "*) echo 'https://rr1.googlevideo.com/videoplayback?expire=\(Int(farExpiry))&id=x'; exit 0 ;;
            esac
            echo "unexpected arguments: $*" >&2
            exit 2
            """
            try script.write(toFile: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable)
        }

        /// How many `-g` (stream URL) calls the stub has answered.
        var streamCalls: Int {
            let text = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
            return text.split(whereSeparator: \.isNewline).filter { $0.contains(" -g ") }.count
        }

        func remove() { try? FileManager.default.removeItem(atPath: directory) }
    }

    private static func testResolverCache(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testStubEngineResolvesAndCachesUntilExpiry"
        guard let stub = try? StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let source = LuskoPlayerURL.watchURL(videoID: rick)
        let clock = Box(Date(timeIntervalSince1970: 1_000))
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable),
                                           now: { clock.value })

        let first = attempt { try await resolver.resolve(sourceURL: source, withMetadata: true) }
        suite.expect(first?.url.host == "manifest.googlevideo.com", "\(name): the stub's HLS manifest is the playable URL (default format)")
        suite.expect(first?.metadata?.duration == 213 && first?.metadata?.title == "Never Gonna Give You Up",
                     "\(name): metadata comes back with the URL")
        _ = attempt { try await resolver.resolve(sourceURL: source, withMetadata: true) }
        suite.expect(stub.streamCalls == 1, "\(name): the second resolve is served from cache (stub calls: \(stub.streamCalls))")

        clock.value = Date(timeIntervalSince1970: farExpiry - 30)
        _ = attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        suite.expect(stub.streamCalls == 2, "\(name): inside the refresh margin of expiry the URL is fetched again (stub calls: \(stub.streamCalls))")
    }

    private static func testForceRefresh(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testForceRefreshAsksYTDLPAgain"
        guard let stub = try? StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let source = LuskoPlayerURL.watchURL(videoID: rick)
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable),
                                           now: { Date(timeIntervalSince1970: 1_000) })
        _ = attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        _ = attempt { try await resolver.resolve(sourceURL: source, withMetadata: false, forceRefresh: true) }
        suite.expect(stub.streamCalls == 2, "\(name): forceRefresh bypasses the cache (stub calls: \(stub.streamCalls))")
        blocking { await resolver.invalidate(sourceURL: source) }
        _ = attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        suite.expect(stub.streamCalls == 3, "\(name): invalidate drops the cached URL (stub calls: \(stub.streamCalls))")
    }

    private static func testMissingEngine(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testMissingEngineIsNamed"
        let client = LuskoPlayerYTDLPClient(executable: "/nonexistent/lusko-player/yt-dlp")
        let outcome = blocking { () async -> LuskoPlayerFailure? in
            do { _ = try await client.streamURL(sourceURL: "https://www.youtube.com/watch?v=\(rick)", format: .hls); return nil }
            catch { return error as? LuskoPlayerFailure }
        }
        suite.expect(outcome == .engineMissing, "\(name): a missing yt-dlp is engineMissing, not a crash: \(String(describing: outcome))")
    }

    private static func testRefusal(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testRefusalCarriesYTDLPsWords"
        guard let stub = try? StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let client = LuskoPlayerYTDLPClient(executable: stub.executable)
        let outcome = blocking { () async -> LuskoPlayerFailure? in
            do { _ = try await client.metadata(sourceURL: "refuse"); return nil }
            catch { return error as? LuskoPlayerFailure }
        }
        if case .unavailable(let detail) = outcome {
            suite.expect(detail.contains("Video unavailable"), "\(name): yt-dlp's reason is carried: \(detail)")
        } else {
            suite.expect(false, "\(name): a refusal is .unavailable: \(String(describing: outcome))")
        }
    }

    private static func testPlaylistStub(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testPlaylistExpandsThroughStub"
        guard let stub = try? StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable))
        let playlist = blocking { try? await resolver.playlist(sourceURL: "https://www.youtube.com/playlist?list=PLx") }
        suite.expect(playlist?.entries.count == 2, "\(name): the stub listing expands to two playable entries")
        let entries = LuskoPlayerSources.playlistEntries(playlist ?? LuskoPlayerPlaylist(title: nil, entries: []),
                                                         originID: "src-1", makeUID: { "uid-\(UUID().uuidString)" })
        suite.expect(entries.allSatisfy { $0.originID == "src-1" && $0.kind == .video },
                     "\(name): every expanded entry carries its source")
        suite.expect(entries.first?.sourceURL == "https://www.youtube.com/watch?v=\(rick)",
                     "\(name): entries resolve lazily through their watch URL")
    }

    /// A live watch URL and a plain one, through the real process runner against the stub: the live one
    /// routes to the Live lane as a stream with no duration, the plain one stays a queued video.
    private static func testRoutingStub(_ suite: TestSuite) {
        let name = "PlayerResolverTests.testLiveAndVideoMetadataRouteThroughStub"
        guard let stub = try? StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable))
        let liveURL = "https://www.youtube.com/live/abcdefghijk"
        let live = blocking { try? await resolver.metadata(sourceURL: liveURL) }
        suite.expect(live?.isLive == true && live?.duration == nil, "\(name): live_status is_live reads as live: \(String(describing: live))")
        suite.expect(LuskoPlayerRouting.lane(for: live) == .live, "\(name): a live video routes to the Live lane")
        let liveEntry = live.map { LuskoPlayerRouting.entry(for: $0, sourceURL: liveURL, uid: "u-live") }
        suite.expect(liveEntry?.kind == .stream && liveEntry?.isLive == true && liveEntry?.title == "Live Radio",
                     "\(name): a live entry is a stream with no duration, titled by yt-dlp")

        let vod = blocking { try? await resolver.metadata(sourceURL: LuskoPlayerURL.watchURL(videoID: rick)) }
        suite.expect(LuskoPlayerRouting.lane(for: vod) == .queue, "\(name): a finished video stays in the Queue")
        suite.expect(vod.flatMap { LuskoPlayerRouting.entry(for: $0, sourceURL: "x", uid: "u") }?.duration == 213,
                     "\(name): a finished video keeps its duration")
    }

    // MARK: - Snapshot

    private static func testRestoredPaused(_ suite: TestSuite) {
        let name = "PlayerSnapshotTests.testRestoredLanesComeBackPaused"
        var snapshot = LuskoPlayerSnapshot()
        snapshot.queue = LuskoPlayerQueue.State(items: [entry("a")], currentUID: "a", isPlaying: true, retried: ["a"])
        let restored = snapshot.restoredPaused
        suite.expect(!restored.queue.isPlaying && restored.queue.currentUID == "a" && restored.queue.retried.isEmpty,
                     "\(name): the place is kept, playback is not restarted by itself")
    }

    private static func testRoundTrip(_ suite: TestSuite) {
        let name = "PlayerSnapshotTests.testSnapshotRoundTripsThroughDisk"
        let directory = NSTemporaryDirectory() + "lusko-player-store-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let store = LuskoPlayerStore(path: directory + "/state.json")
        var snapshot = LuskoPlayerSnapshot()
        snapshot.queue = LuskoPlayerQueue.State(items: [entry("a"), entry("b", origin: "src")], currentUID: "b")
        snapshot.lane = .live
        snapshot.sources = [LuskoPlayerSavedSource(id: "src", kind: .stream, sourceURL: "https://s.example/x", title: "x")]
        snapshot.record(.love, sourceURL: "https://www.youtube.com/watch?v=\(rick)", title: "Never", at: Date(timeIntervalSince1970: 5))
        store.save(snapshot)
        let loaded = store.load()
        suite.expect(loaded.queue.items.map(\.uid) == ["a", "b"] && loaded.queue.currentUID == "b", "\(name): queue survives")
        suite.expect(loaded.lane == .live && loaded.sources == snapshot.sources, "\(name): lane and sources survive")
        suite.expect(loaded.taste.first?.verdict == .love && loaded.taste.first?.at == Date(timeIntervalSince1970: 5),
                     "\(name): the taste log survives")
    }

    private static func testCorruptFile(_ suite: TestSuite) {
        let name = "PlayerSnapshotTests.testUnreadableFileIsMovedAside"
        let directory = NSTemporaryDirectory() + "lusko-player-corrupt-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: directory) }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/state.json"
        try? Data("not json at all".utf8).write(to: URL(fileURLWithPath: path))
        let loaded = LuskoPlayerStore(path: path).load()
        suite.expect(loaded == LuskoPlayerSnapshot(), "\(name): an unreadable file loads as an empty player")
        suite.expect(!FileManager.default.fileExists(atPath: path), "\(name): the bad file is no longer in place")
        let asides = (try? FileManager.default.contentsOfDirectory(atPath: directory))?.filter { $0.hasPrefix("state.json.corrupt-") } ?? []
        suite.expect(asides.count == 1, "\(name): and it was kept aside, not deleted (\(asides.count))")
    }

    private static func testTasteBound(_ suite: TestSuite) {
        let name = "PlayerSnapshotTests.testTasteLogIsBounded"
        var snapshot = LuskoPlayerSnapshot()
        for index in 0..<1005 {
            snapshot.record(index % 2 == 0 ? .love : .notForMe, sourceURL: "https://s/\(index)", title: "t\(index)",
                            at: Date(timeIntervalSince1970: Double(index)))
        }
        suite.expect(snapshot.taste.count == 1000, "\(name): the log keeps 1000 records (\(snapshot.taste.count))")
        suite.expect(snapshot.taste.first?.title == "t5" && snapshot.taste.last?.title == "t1004",
                     "\(name): the oldest records are the ones dropped")
    }

    // MARK: - Sources

    private static func testSources(_ suite: TestSuite) {
        let name = "PlayerSourcesTests.testEntriesAndSavedSources"
        let video = LuskoPlayerSources.videoEntry(videoID: rick, uid: "u1")
        suite.expect(video.sourceURL == "https://www.youtube.com/watch?v=\(rick)" && video.kind == .video,
                     "\(name): a video entry is its watch URL")
        let stream = LuskoPlayerSources.streamEntry(url: URL(string: "https://radio.example.org/live")!, uid: "u2")
        suite.expect(stream.kind == .stream && stream.title == "radio.example.org" && stream.isLive,
                     "\(name): a stream entry is titled by its host and is live")
        suite.expect(LuskoPlayerSources.savedSource(for: .video(id: rick), id: "s", title: "t") == nil,
                     "\(name): a single video is not a saved source")
        let playlistSource = LuskoPlayerSources.savedSource(for: .playlist(id: "PLx"), id: "s", title: "Mix")
        suite.expect(playlistSource == LuskoPlayerSavedSource(id: "s", kind: .playlist,
                                                              sourceURL: "https://www.youtube.com/playlist?list=PLx", title: "Mix"),
                     "\(name): a playlist is saved under its playlist URL")
        suite.expect((LuskoPlayerDefaults.registered[LuskoPlayerDefaults.pillEnabledKey] as? Bool) == true,
                     "\(name): the menu bar pill is on once installed")
    }

    // MARK: - Artwork policy

    private static func testArtworkAllowlist(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testAcceptsOnlyAllowlistedHTTPSImageHosts"
        let accepted = ["https://i.ytimg.com/vi/x/hq.jpg", "https://ytimg.com/a.jpg", "https://i9.ytimg.com/b.webp",
                        "https://yt3.ggpht.com/c.jpg", "https://lh3.googleusercontent.com/d=s240",
                        "https://googleusercontent.com/e"]
        for text in accepted {
            suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(text) == text, "\(name): \(text) is allowed")
        }
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://I.YTIMG.com/Mixed.jpg") == "https://I.YTIMG.com/Mixed.jpg",
                     "\(name): host matching ignores case")
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://i.ytimg.com:443/a.jpg") == "https://i.ytimg.com:443/a.jpg",
                     "\(name): the default HTTPS port is fine")
    }

    private static func testArtworkRejects(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testRejectsSchemesHostsAndCredentials"
        let rejected = [
            "file:///etc/passwd", "file://i.ytimg.com/a.jpg", "http://i.ytimg.com/a.jpg", "ftp://i.ytimg.com/a.jpg",
            "https://127.0.0.1/a.jpg", "https://localhost/a.jpg",
            "https://10.0.0.5/a.jpg", "https://192.168.1.1/a.jpg", "https://169.254.169.254/latest/meta-data",
            "https://[::1]/a.jpg", "https://[fe80::1]/a.jpg",
            "https://evil.com/a.jpg", "https://ytimg.com.evil.com/a.jpg", "https://notytimg.com/a.jpg",
            "https://evilggpht.com/a.jpg", "https://i.ytimg.com.attacker.test/a.jpg",
            "https://user:pass@i.ytimg.com/a.jpg", "https://user@i.ytimg.com/a.jpg",
            "https://i.ytimg.com:8443/a.jpg", "https://i.ytimg.com:80/a.jpg",
            "", "not a url", "https:///a.jpg",
        ]
        for text in rejected {
            suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(text) == nil, "\(name): rejects \"\(text)\"")
        }
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(nil) == nil, "\(name): a missing thumbnail is nil")
        let long = "https://i.ytimg.com/" + String(repeating: "a", count: 2100)
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(long) == nil, "\(name): an overlong URL is rejected")
    }

    private static func testArtworkFromMetadata(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testMetadataAndPlaylistDropUnsafeThumbnails"
        let fileDirect = #"{"title":"T","thumbnail":"file:///etc/passwd"}"#
        let meta = try? LuskoPlayerMetadata.parse(Data(fileDirect.utf8))
        suite.expect(meta?.thumbnailURL == nil, "\(name): a file:// thumbnail is dropped at parse time")

        let internalListed = #"{"title":"T","thumbnails":[{"url":"http://169.254.169.254/x","width":900},{"url":"https://i.ytimg.com/ok.jpg","width":300}]}"#
        let listed = try? LuskoPlayerMetadata.parse(Data(internalListed.utf8))
        suite.expect(listed?.thumbnailURL == "https://i.ytimg.com/ok.jpg",
                     "\(name): an unsafe widest thumbnail is skipped for the next safe one: \(String(describing: listed?.thumbnailURL))")

        let privateOnly = #"{"title":"T","thumbnail":"https://10.1.2.3/a.jpg"}"#
        let none = try? LuskoPlayerMetadata.parse(Data(privateOnly.utf8))
        suite.expect(none?.thumbnailURL == nil, "\(name): a private-address thumbnail leaves no thumbnail")

        let playlist = #"{"title":"P","entries":[{"id":"dQw4w9WgXcQ","title":"A","thumbnail":"file:///x.jpg"},{"id":"aaaaaaaaaaa","title":"B","thumbnail":"https://i.ytimg.com/b.jpg"}]}"#
        let parsed = try? LuskoPlayerPlaylist.parse(Data(playlist.utf8))
        suite.expect(parsed?.entries.first?.thumbnailURL == nil && parsed?.entries.last?.thumbnailURL == "https://i.ytimg.com/b.jpg",
                     "\(name): playlist entries keep only safe thumbnails")
    }

    private static func testArtworkContentLength(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testContentLengthOverLimitIsRefused"
        suite.expect(LuskoPlayerArtworkPolicy.accepts(contentLength: 5_000_000), "\(name): exactly 5 MB is accepted")
        suite.expect(!LuskoPlayerArtworkPolicy.accepts(contentLength: 5_000_001), "\(name): one byte over 5 MB is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.accepts(contentLength: 100_000_000), "\(name): a 100 MB declaration is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.accepts(contentLength: -5), "\(name): a negative length is refused")
        suite.expect(LuskoPlayerArtworkPolicy.accepts(contentLength: nil), "\(name): an unknown length is read under the limit instead")
        suite.expect(LuskoPlayerArtworkPolicy.maxBytes == 5_000_000, "\(name): the limit is 5,000,000 bytes")
    }

    private static func testArtworkBoundedBody(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testBodyStopsAtTheExactByteLimit"
        var body = LuskoPlayerBoundedBody(limit: 3)
        suite.expect(body.append(1) && body.append(2) && body.append(3), "\(name): three bytes fit a limit of three")
        suite.expect(!body.append(4), "\(name): the fourth byte is refused")
        suite.expect(body.data == Data([1, 2, 3]), "\(name): the refused byte is not kept: \(Array(body.data))")
        var full = LuskoPlayerBoundedBody()
        var accepted = 0
        for _ in 0..<(LuskoPlayerArtworkPolicy.maxBytes + 10) where full.append(0) { accepted += 1 }
        suite.expect(accepted == 5_000_000 && full.data.count == 5_000_000,
                     "\(name): the default body keeps exactly 5,000,000 bytes (kept \(accepted))")
    }

    private static func testArtworkCacheLimits(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testCacheCostLimitIsBounded"
        suite.expect(LuskoPlayerArtworkPolicy.cacheCostLimit == 32_000_000,
                     "\(name): the cache holds 32,000,000 bytes: \(LuskoPlayerArtworkPolicy.cacheCostLimit)")
        suite.expect(LuskoPlayerArtworkPolicy.cacheCostLimit >= 4 * LuskoPlayerArtworkPolicy.maxBytes,
                     "\(name): room for at least four maximum-size images")
        suite.expect(LuskoPlayerArtworkPolicy.cacheCountLimit == 200, "\(name): the cache count is capped at 200")
    }

    private static func testArtworkPixels(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testPixelBudgetAndDecodedCost"
        suite.expect(LuskoPlayerArtworkPolicy.acceptsPixels(width: 1280, height: 720), "\(name): 1280x720 is drawn")
        suite.expect(LuskoPlayerArtworkPolicy.acceptsPixels(width: 2048, height: 2048), "\(name): 2048x2048 is the largest square")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsPixels(width: 2049, height: 2048), "\(name): one column more is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsPixels(width: 5000, height: 5000), "\(name): a 5000x5000 header is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsPixels(width: 4097, height: 1), "\(name): a side over 4096 is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsPixels(width: 0, height: 720), "\(name): a zero side is refused")
        suite.expect(LuskoPlayerArtworkPolicy.decodedCost(width: 1280, height: 720) == 3_686_400,
                     "\(name): a 1280x720 image costs its RGBA size, 3,686,400")
        suite.expect(LuskoPlayerArtworkPolicy.decodedCost(width: 2048, height: 2048) == 16_777_216,
                     "\(name): a 2048x2048 image costs 16,777,216, not its compressed size")
    }

    private static func testArtworkRawCharacters(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testForbiddenRawCharactersAreRefused"
        // Regression: a backslash before the dot makes parsers disagree about the host.
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://evil.example\\.ytimg.com/a.jpg") == nil,
                     "\(name): \"https://evil.example\\\\.ytimg.com/a.jpg\" is refused")
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://evil.example\\\\.ytimg.com/a.jpg") == nil,
                     "\(name): a doubled backslash is refused")
        // Regression: percent-encoded host bytes are refused, not decoded.
        let percent = ["https://i%2Eytimg.com/a.jpg", "https://%69.ytimg.com/a.jpg", "https://i.ytimg%2Ecom/a.jpg",
                       "https://i.ytimg.com%2F.evil.com/a.jpg", "https://i.ytimg.com%00.evil.com/a.jpg",
                       "https://evil.com%2F.ytimg.com/a.jpg"]
        for text in percent {
            suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(text) == nil, "\(name): percent-encoded host \"\(text)\" is refused")
        }
        let whitespace = ["https://i.ytimg.com /a.jpg", "https://i.ytimg.com\t/a.jpg", "https://i.ytimg.com\n/a.jpg",
                          " https://i.ytimg.com/a.jpg", "https://i.ytimg.com/a b.jpg"]
        for text in whitespace {
            suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(text) == nil, "\(name): whitespace in \"\(text)\" is refused")
        }
        let control = ["https://i.ytimg.com\u{0}.evil.com/a.jpg", "https://i.ytimg.com\u{7F}/a.jpg",
                       "https://i.ytimg.com/a\u{1}.jpg"]
        for text in control {
            suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail(text) == nil, "\(name): a control character is refused")
        }
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://i.ytimg.com/a@b.jpg") == nil,
                     "\(name): an '@' anywhere is refused")
        // The raw-string gate itself, so a parser that happens to refuse the input cannot hide its removal.
        suite.expect(LuskoPlayerArtworkPolicy.hasForbiddenCharacters("https://evil.example\\.ytimg.com/a.jpg"),
                     "\(name): the raw gate flags a backslash")
        suite.expect(LuskoPlayerArtworkPolicy.hasForbiddenCharacters("https://i%2Eytimg.com/a.jpg"),
                     "\(name): the raw gate flags a percent sign")
        suite.expect(LuskoPlayerArtworkPolicy.hasForbiddenCharacters("https://i.ytimg.com/a b.jpg"),
                     "\(name): the raw gate flags a space")
        suite.expect(LuskoPlayerArtworkPolicy.hasForbiddenCharacters("https://i.ytimg.com\u{0}/a.jpg"),
                     "\(name): the raw gate flags a control character")
        suite.expect(!LuskoPlayerArtworkPolicy.hasForbiddenCharacters("https://i.ytimg.com/a-b_c.jpg?x=1&y=2"),
                     "\(name): the raw gate lets ordinary URL punctuation through")
    }

    private static func testArtworkHostGrammar(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testStrictHostGrammar"
        let accepted = ["i.ytimg.com", "I9.YTIMG.COM", "lh3.googleusercontent.com", "yt3.ggpht.com", "a-b.ytimg.com"]
        for host in accepted {
            suite.expect(LuskoPlayerArtworkPolicy.hasStrictHostGrammar(host), "\(name): \(host) has a strict host")
        }
        let refused = ["i_x.ytimg.com", "ex-.ytimg.com", "-ex.ytimg.com", "i..ytimg.com", ".ytimg.com",
                       "i.ytimg.com.", "i ytimg.com", "ïytimg.com", "i.ytimg.com:443", "i+x.ytimg.com", "[::1]"]
        for host in refused {
            suite.expect(!LuskoPlayerArtworkPolicy.hasStrictHostGrammar(host), "\(name): \(host) is not a strict host")
        }
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://i_x.ytimg.com/a.jpg") == nil,
                     "\(name): an underscore label is refused end to end")
        suite.expect(LuskoPlayerArtworkPolicy.safeThumbnail("https://lh3.googleusercontent.com/x=s240") != nil,
                     "\(name): lh3.googleusercontent.com (YouTube Music art) stays allowed")
    }

    private static func testArtworkFramesAndThumbnail(_ suite: TestSuite) {
        let name = "PlayerArtworkTests.testFrameCountAndThumbnailBudget"
        suite.expect(LuskoPlayerArtworkPolicy.acceptsFrameCount(1), "\(name): a single-frame image is drawn")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsFrameCount(0), "\(name): zero frames is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsFrameCount(2), "\(name): a two-frame container is refused")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsFrameCount(37), "\(name): an animated container is refused")
        suite.expect(LuskoPlayerArtworkPolicy.thumbnailMaxSide == 2048, "\(name): the thumbnail side is 2048")
        suite.expect(LuskoPlayerArtworkPolicy.acceptsPixels(width: LuskoPlayerArtworkPolicy.thumbnailMaxSide,
                                                            height: LuskoPlayerArtworkPolicy.thumbnailMaxSide),
                     "\(name): the largest thumbnail the decoder can produce is inside the pixel budget")
        suite.expect(!LuskoPlayerArtworkPolicy.acceptsPixels(width: 4096, height: 4096),
                     "\(name): a 4096 square would blow the budget, so the thumbnail side must stay below it")
    }

    // MARK: - Helpers

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Runs an async body to completion on the test thread. Nil only if the body threw.
    static func attempt<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) -> T? {
        let box = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = try? await body()
            done.signal()
        }
        done.wait()
        return box.value
    }

    /// Non-throwing overload for bodies that already catch.
    static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await body()
            done.signal()
        }
        done.wait()
        return box.value!
    }
}
