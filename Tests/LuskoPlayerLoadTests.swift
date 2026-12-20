// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the load path added after a three-hour video stayed "waiting" on progressive audio. Covers the
// HLS-first format (asserted on the exact yt-dlp `-f` argument through the stub), the expiry of HLS
// manifest URLs (a PATH segment, not the query), the load watchdog's rule, the attempt ladder, the start
// offset of a pasted link, and the Load line of the Audio status readout. Part of
// `./build.sh --test-suite=lusko-player`. Every expectation is a hardcoded value.

import Foundation

enum LuskoPlayerLoadTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerLoadTests.testFormatSelectorsAreExact") { testSelectors(suite) }
        suite.run("PlayerLoadTests.testStubReceivesTheExactFormatArgument") { testStubArgument(suite) }
        suite.run("PlayerLoadTests.testExpiryReadsQueryAndManifestPath") { testExpiry(suite) }
        suite.run("PlayerLoadTests.testResolverCachesEachFormatAndHonoursManifestExpiry") { testFormatCache(suite) }
        suite.run("PlayerLoadTests.testWatchdogStallsOnlyWhileLoading") { testWatchdog(suite) }
        suite.run("PlayerLoadTests.testLadderStartsOnHLSThenProgressiveThenSkips") { testLadder(suite) }
        suite.run("PlayerLoadTests.testLadderResetsOnJumpAdvanceAndRemove") { testLadderResets(suite) }
        suite.run("PlayerLoadTests.testLadderFlagIsNotPersisted") { testNotPersisted(suite) }
        suite.run("PlayerLoadTests.testStartOffsetFromPastedLinks") { testStartOffsetForms(suite) }
        suite.run("PlayerLoadTests.testStartTimeForms") { testTimeParsing(suite) }
        suite.run("PlayerLoadTests.testWholeSecondsNeverTraps") { testWholeSeconds(suite) }
        suite.run("PlayerLoadTests.testStartPointRules") { testStartPoint(suite) }
        suite.run("PlayerLoadTests.testStartOffsetSurvivesPersistence") { testEntryOffset(suite) }
        suite.run("PlayerLoadTests.testLoadLineInTheReadout") { testLoadLine(suite) }
    }

    private static let rick = "dQw4w9WgXcQ"
    private static let farExpiry = 4102444800.0

    // MARK: - Format selectors

    private static func testSelectors(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testFormatSelectorsAreExact"
        suite.expect(LuskoPlayerYTDLPClient.audioFormat == "234/233/bestaudio[ext=m4a]/bestaudio",
                     "\(name): the preferred selector is HLS audio first")
        suite.expect(LuskoPlayerYTDLPClient.progressiveAudioFormat == "bestaudio[ext=m4a]/bestaudio",
                     "\(name): the fallback selector is progressive m4a")
        let url = "https://www.youtube.com/watch?v=\(rick)"
        suite.expect(LuskoPlayerYTDLPClient.streamArguments(sourceURL: url) == [
            "--ignore-config", "--no-colors", "--no-warnings", "--no-playlist",
            "-f", "234/233/bestaudio[ext=m4a]/bestaudio", "-g", "--", url,
        ], "\(name): the default stream arguments are HLS first")
        suite.expect(LuskoPlayerYTDLPClient.streamArguments(sourceURL: url, format: .progressive) == [
            "--ignore-config", "--no-colors", "--no-warnings", "--no-playlist",
            "-f", "bestaudio[ext=m4a]/bestaudio", "-g", "--", url,
        ], "\(name): the progressive stream arguments force the m4a selector")
    }

    /// The real client, run against the stub: the argv the stub logged is the one yt-dlp would get.
    private static func testStubArgument(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testStubReceivesTheExactFormatArgument"
        guard let stub = try? LuskoPlayerTests.StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let source = LuskoPlayerURL.watchURL(videoID: rick)
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable),
                                           now: { Date(timeIntervalSince1970: 1_000) })
        let hls = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        let hlsLog = (try? String(contentsOfFile: stub.log, encoding: .utf8)) ?? ""
        suite.expect(hlsLog.contains("--no-playlist -f 234/233/bestaudio[ext=m4a]/bestaudio -g -- https://www.youtube.com/watch?v=\(rick)"),
                     "\(name): the HLS attempt asks yt-dlp for exactly -f 234/233/bestaudio[ext=m4a]/bestaudio: \(hlsLog)")
        suite.expect(hls?.url.host == "manifest.googlevideo.com", "\(name): the HLS attempt gets the manifest URL: \(String(describing: hls?.url))")

        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false, forceRefresh: true, format: .progressive) }
        let both = (try? String(contentsOfFile: stub.log, encoding: .utf8)) ?? ""
        suite.expect(both.contains("--no-playlist -f bestaudio[ext=m4a]/bestaudio -g -- https://www.youtube.com/watch?v=\(rick)"),
                     "\(name): the progressive attempt asks for exactly -f bestaudio[ext=m4a]/bestaudio: \(both)")
    }

    // MARK: - Expiry

    private static func testExpiry(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testExpiryReadsQueryAndManifestPath"
        let manifest = URL(string: "https://manifest.googlevideo.com/api/manifest/hls_playlist/expire/1793209874/ei/LuLhauiOAcGkir4PirKn8AU/ip/140.177.196.94/id/309a5020d894e8f0/itag/234/source/youtube/requiressl/yes/ratebypass/yes/pfa/")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: manifest) == Date(timeIntervalSince1970: 1793209874),
                     "\(name): /expire/<epoch>/ on a manifest URL is its expiry")
        let progressive = URL(string: "https://rr1---sn-pu8uigxx-2p5l.googlevideo.com/videoplayback?expire=1793210004&itag=140")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: progressive) == Date(timeIntervalSince1970: 1793210004),
                     "\(name): expire= in the query is still the expiry")
        let both = URL(string: "https://x.example/expire/100/?expire=200")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: both) == Date(timeIntervalSince1970: 200),
                     "\(name): the query form wins when both are present")
        let word = URL(string: "https://x.example/expire/soon/")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: word) == nil, "\(name): a non-numeric path value is no expiry")
        let trailing = URL(string: "https://x.example/a/expire")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: trailing) == nil, "\(name): an expire segment with no value is no expiry")
        let none = URL(string: "https://x.example/a/b")!
        suite.expect(LuskoPlayerStreamURL.expiry(of: none) == nil, "\(name): a URL with neither form has no expiry")
    }

    /// Both formats cache separately, and an HLS manifest whose path says it expires is refetched inside
    /// the refresh margin like any other URL.
    private static func testFormatCache(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testResolverCachesEachFormatAndHonoursManifestExpiry"
        guard let stub = try? LuskoPlayerTests.StubEngine() else { suite.expect(false, "\(name): stub could not be written"); return }
        defer { stub.remove() }
        let source = LuskoPlayerURL.watchURL(videoID: rick)
        let clock = LuskoPlayerTests.Box(Date(timeIntervalSince1970: 1_000))
        let resolver = LuskoPlayerResolver(client: LuskoPlayerYTDLPClient(executable: stub.executable),
                                           now: { clock.value })

        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        suite.expect(stub.streamCalls == 1, "\(name): a second HLS resolve is cached (calls: \(stub.streamCalls))")
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false, format: .progressive) }
        suite.expect(stub.streamCalls == 2, "\(name): the progressive format is its own cache entry (calls: \(stub.streamCalls))")
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false, format: .progressive) }
        suite.expect(stub.streamCalls == 2, "\(name): and it is cached too (calls: \(stub.streamCalls))")

        clock.value = Date(timeIntervalSince1970: farExpiry - 30)
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        suite.expect(stub.streamCalls == 3, "\(name): inside the margin of the manifest's path expiry, HLS is fetched again (calls: \(stub.streamCalls))")

        LuskoPlayerTests.blocking { await resolver.invalidate(sourceURL: source) }
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false) }
        _ = LuskoPlayerTests.attempt { try await resolver.resolve(sourceURL: source, withMetadata: false, format: .progressive) }
        suite.expect(stub.streamCalls == 5, "\(name): invalidate drops both formats (calls: \(stub.streamCalls))")
    }

    // MARK: - Watchdog

    private static func testWatchdog(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testWatchdogStallsOnlyWhileLoading"
        suite.expect(LuskoPlayerLoadPolicy.stallTimeout == 12, "\(name): the window is 12 seconds")
        suite.expect(LuskoPlayerLoadPolicy.isStalled(readyToPlay: false, failed: false),
                     "\(name): still loading when the window ends is stalled")
        suite.expect(!LuskoPlayerLoadPolicy.isStalled(readyToPlay: true, failed: false),
                     "\(name): ready is not stalled")
        suite.expect(!LuskoPlayerLoadPolicy.isStalled(readyToPlay: false, failed: true),
                     "\(name): failed is reported by its own observer, not counted again")
        suite.expect(!LuskoPlayerLoadPolicy.isStalled(readyToPlay: true, failed: true),
                     "\(name): the impossible both-true case is not stalled")
    }

    // MARK: - Attempt ladder

    private static func testLadder(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testLadderStartsOnHLSThenProgressiveThenSkips"
        let (started, startEffects) = LuskoPlayerQueue.reduce(LuskoPlayerQueue.State(),
                                                              .append([LuskoPlayerTests.entry("a"), LuskoPlayerTests.entry("b")]))
        suite.expect(startEffects == [.load(LuskoPlayerTests.entry("a"))] && started.currentUID == "a",
                     "\(name): a fresh track loads with the default (HLS) format: \(startEffects)")
        var state = started
        var effects: [LuskoPlayerQueue.Effect]
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.reresolve(LuskoPlayerTests.entry("a"), .progressive)],
                     "\(name): the HLS failure falls back to progressive, forced: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.reresolve(LuskoPlayerTests.entry("a"), .progressive)],
                     "\(name): the fallback's failure is the one retry, still progressive: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(effects == [.skipped(uid: "a"), .load(LuskoPlayerTests.entry("b"))] && state.currentUID == "b",
                     "\(name): after both fail the track is skipped: \(effects)")
    }

    private static func testLadderResets(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testLadderResetsOnJumpAdvanceAndRemove"
        let items = [LuskoPlayerTests.entry("a"), LuskoPlayerTests.entry("b"), LuskoPlayerTests.entry("c")]
        var state = LuskoPlayerQueue.State(items: items, currentUID: "a", isPlaying: true)
        var effects: [LuskoPlayerQueue.Effect]

        (state, _) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        suite.expect(state.fellBack == ["a"], "\(name): a failed HLS attempt marks the fallback")
        (state, effects) = LuskoPlayerQueue.reduce(state, .jump(uid: "a"))
        suite.expect(effects == [.load(items[0])] && state.fellBack.isEmpty,
                     "\(name): jumping back to the track starts on HLS again: \(effects)")

        (state, _) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        (state, effects) = LuskoPlayerQueue.reduce(state, .next)
        suite.expect(effects == [.load(items[1])] && state.fellBack.isEmpty, "\(name): advancing starts the next track on HLS: \(effects)")
        (state, effects) = LuskoPlayerQueue.reduce(state, .previous)
        suite.expect(effects == [.load(items[0])] && state.fellBack.isEmpty,
                     "\(name): previous returns to a with the ladder reset, on HLS: \(effects)")

        (state, _) = LuskoPlayerQueue.reduce(state, .failed(uid: "a"))
        (state, effects) = LuskoPlayerQueue.reduce(state, .remove(uid: "a"))
        suite.expect(effects == [.load(items[1])] && state.currentUID == "b" && state.fellBack.isEmpty,
                     "\(name): removing the failed track hands over on HLS with no residue: \(effects)")
    }

    private static func testNotPersisted(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testLadderFlagIsNotPersisted"
        let state = LuskoPlayerQueue.State(items: [LuskoPlayerTests.entry("a")], currentUID: "a", isPlaying: true,
                                           retried: ["a"], fellBack: ["a"])
        guard let data = try? JSONEncoder().encode(state),
              let decoded = try? JSONDecoder().decode(LuskoPlayerQueue.State.self, from: data) else {
            suite.expect(false, "\(name): state encodes and decodes")
            return
        }
        suite.expect(decoded.fellBack.isEmpty, "\(name): the fallback flag is not written to disk")
        suite.expect(decoded.retried == ["a"], "\(name): the retry flag is still written, as before")
    }

    // MARK: - Start offsets

    private static func testStartOffsetForms(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testStartOffsetFromPastedLinks"
        let cases: [(String, Double?)] = [
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1402s", 1402),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1402", 1402),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&start=1402", 1402),
            ("https://youtu.be/MJpQINiU6PA?t=1h2m3s", 3723),
            ("youtube.com/watch?v=MJpQINiU6PA&t=2m3s", 123),
            ("  https://m.youtube.com/watch?v=MJpQINiU6PA&t=90  ", 90),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1h", 3600),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1402s&start=5", 1402),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA", nil),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=0", nil),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=abc", nil),
            ("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1h2", nil),
        ]
        for (text, expected) in cases {
            suite.expect(LuskoPlayerURL.startOffset(in: text) == expected,
                         "\(name): \"\(text)\" starts at \(String(describing: expected)): got \(String(describing: LuskoPlayerURL.startOffset(in: text)))")
        }
        suite.expect(LuskoPlayerURL.classify("https://www.youtube.com/watch?v=MJpQINiU6PA&t=1402s") == .video(id: "MJpQINiU6PA"),
                     "\(name): a timed link still classifies as the same video")
        suite.expect(LuskoPlayerURL.startOffset(in: "https://www.youtube.com/watch?v=MJpQINiU6PA&t=1e30") == nil,
                     "\(name): an exponent start is refused, not converted")
        suite.expect(LuskoPlayerURL.startOffset(in: "https://www.youtube.com/watch?v=MJpQINiU6PA&t=99999999999999999999") == nil,
                     "\(name): an absurdly large start is refused")
        suite.expect(LuskoPlayerURL.startOffset(in: "https://www.youtube.com/watch?v=MJpQINiU6PA&t=172800") == 172800,
                     "\(name): exactly 48 hours is accepted")
    }

    /// Display conversion never traps: non-finite and out-of-range values are held, never handed to Int.
    private static func testWholeSeconds(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testWholeSecondsNeverTraps"
        suite.expect(LuskoPlayerSeek.wholeSeconds(.infinity) == 0, "\(name): infinity reads as 0")
        suite.expect(LuskoPlayerSeek.wholeSeconds(.nan) == 0, "\(name): nan reads as 0")
        suite.expect(LuskoPlayerSeek.wholeSeconds(-5) == 0, "\(name): negative reads as 0")
        suite.expect(LuskoPlayerSeek.wholeSeconds(1e30) == 1_000_000_000_000, "\(name): 1e30 is held at 1e12, no trap")
        suite.expect(LuskoPlayerSeek.wholeSeconds(1402.9) == 1402, "\(name): fractions round down")
    }

    private static func testTimeParsing(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testStartTimeForms"
        let cases: [(String, Double?)] = [
            ("1402s", 1402), ("1402", 1402), ("45s", 45), ("2m3s", 123), ("1h2m3s", 3723), ("1h", 3600), ("1H2M3S", 3723),
            ("", nil), ("0", nil), ("0s", nil), ("1.5", nil), ("1h2", nil), ("m", nil), ("10x", nil), ("-5", nil),
            // Upper bound: 48 hours is the longest start; anything above is refused, never converted.
            ("172800", 172800), ("172800s", 172800), ("48h", 172800), ("172801", nil), ("49h", nil),
            ("99999999999999999999", nil), ("1e30", nil), ("1e19s", nil), ("nan", nil), ("inf", nil),
            ("9999999999999999999999999999h", nil),
        ]
        for (text, expected) in cases {
            suite.expect(LuskoPlayerURL.parseTime(text) == expected,
                         "\(name): \"\(text)\" parses to \(String(describing: expected)): got \(String(describing: LuskoPlayerURL.parseTime(text)))")
        }
    }

    private static func testStartPoint(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testStartPointRules"
        suite.expect(LuskoPlayerSeek.startPoint(offset: 1402, duration: 12792) == 1402, "\(name): inside a known duration")
        suite.expect(LuskoPlayerSeek.startPoint(offset: 1402, duration: nil) == 1402, "\(name): unknown duration still starts there")
        suite.expect(LuskoPlayerSeek.startPoint(offset: 1402, duration: 1000) == nil, "\(name): past the end plays from the start")
        suite.expect(LuskoPlayerSeek.startPoint(offset: 1000, duration: 1000) == nil, "\(name): exactly the end is no start")
        suite.expect(LuskoPlayerSeek.startPoint(offset: 0, duration: 100) == nil, "\(name): zero is no start")
        suite.expect(LuskoPlayerSeek.startPoint(offset: nil, duration: 100) == nil, "\(name): no offset, no start")
        suite.expect(LuskoPlayerSeek.startPoint(offset: .nan, duration: 100) == nil, "\(name): a non-finite offset is no start")
    }

    private static func testEntryOffset(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testStartOffsetSurvivesPersistence"
        var timed = LuskoPlayerTests.entry("t")
        timed.startOffset = 1402
        guard let data = try? JSONEncoder().encode(timed),
              let decoded = try? JSONDecoder().decode(LuskoPlayerEntry.self, from: data) else {
            suite.expect(false, "\(name): a timed entry encodes and decodes")
            return
        }
        suite.expect(decoded.startOffset == 1402, "\(name): the start survives a relaunch")
        let legacy = #"{"uid":"u","kind":"video","sourceURL":"https://www.youtube.com/watch?v=\#(rick)","title":"t"}"#
        let old = try? JSONDecoder().decode(LuskoPlayerEntry.self, from: Data(legacy.utf8))
        suite.expect(old?.startOffset == nil && old?.uid == "u", "\(name): an entry saved before this change still loads, with no start")
    }

    // MARK: - Readout

    private static func testLoadLine(_ suite: TestSuite) {
        let name = "PlayerLoadTests.testLoadLineInTheReadout"
        suite.expect(LuskoPlayerAudioDiagnostics.loadText(LuskoPlayerLoadState(format: .hls, startOffset: 1402))
                     == "HLS audio, starts at 1402 s", "\(name): the first attempt with a start")
        suite.expect(LuskoPlayerAudioDiagnostics.loadText(LuskoPlayerLoadState(format: .progressive, startOffset: nil))
                     == "progressive audio (after HLS failed)", "\(name): the fallback without a start")
        let player = LuskoPlayerAudioPlayerState(timeControl: "waiting", rate: 0, volume: 0.8, isMuted: false,
                                                 itemStatus: "unknown", itemError: nil,
                                                 waitingReason: "AVPlayerWaitingWhileEvaluatingBufferingRateReason")
        let loaded = LuskoPlayerAudioSnapshot(player: player, device: nil, streamURL: nil,
                                              load: LuskoPlayerLoadState(format: .hls, startOffset: 1402))
        suite.expect(LuskoPlayerAudioDiagnostics.lines(loaded).contains("Load: HLS audio, starts at 1402 s"),
                     "\(name): the readout names the load")
        suite.expect(LuskoPlayerAudioDiagnostics.lines(loaded).contains("Waiting: AVPlayerWaitingWhileEvaluatingBufferingRateReason")
                     && LuskoPlayerAudioDiagnostics.lines(loaded).contains("Item: unknown"),
                     "\(name): the waiting reason and item status are in the readout")
        let idle = LuskoPlayerAudioSnapshot(player: player, device: nil, streamURL: nil)
        suite.expect(!LuskoPlayerAudioDiagnostics.lines(idle).contains { $0.hasPrefix("Load:") },
                     "\(name): with nothing loaded there is no Load line")
    }
}
