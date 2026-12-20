// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, page resolver (docs/lusko/WPI-DOWNLOADER.md "Page resolver"). bitcoin.live is a React page
// whose STATIC html names a decoy Wistia promo (j38ihh83m5); the post's real video (u0a1d0jwt8,
// 928.9 s) is only fetched once the page's own scripts run, after a 5 s teaser (7twlrlom1r).
// Part of `./build.sh --test-suite=lusko-downloader` (LuskoDLTests.run calls LuskoDLPageResolverTests.run).
//
// The ids and the teaser/real durations below were observed on the live page on 2026-10-18; the
// decoy's duration (51.0) is a stand-in, only known to be longer than the 5 s teaser. Every expectation is a
// hardcoded value, never derived from the constant it pins. Mutations that turn these red are
// recorded in docs/lusko/WPI-DOWNLOADER.md.

import Foundation

enum LuskoDLPageResolverTests {
    static func run(_ suite: TestSuite) {
        suite.run("PageResolverTests.testRealBitcoinLiveValuesPickTheRealVideo") { testRealValues(suite) }
        suite.run("PageResolverTests.testTheDecoyIsExcludedEvenWhenItIsLonger") { testDecoyExcluded(suite) }
        suite.run("PageResolverTests.testTheLongestRemainingWinsAndTheTeaserLoses") { testLongestWins(suite) }
        suite.run("PageResolverTests.testNothingElseFoundFallsBackToTheDecoyOrNil") { testFallbacks(suite) }
        suite.run("PageResolverTests.testCandidateIDsComeFromResourcesAndHTMLOnly") { testExtraction(suite) }
        suite.run("PageResolverTests.testOnlyOptedInHostsAreRendered") { testHosts(suite) }
        suite.run("PageResolverTests.testTitleAndFilenameStem") { testTitles(suite) }
        suite.run("PageResolverTests.testRefererIsWhitelistedAndPlanned") { testReferer(suite) }
        suite.run("PageResolverTests.testEngineChildGetsTheReferer") { testChild(suite) }
        suite.run("PageResolverTests.testResolutionRunsThroughTheSnifferAndProbe") { testResolution(suite) }
        suite.run("PageResolverTests.testQueueDownloadsTheResolvedMediaAndFallsBack") { testQueue(suite) }
        suite.run("PageResolverTests.testUnresolvedOptedInPageFailsInsteadOfDownloadingTheDecoy") { testUnresolvedFailsInsteadOfFallingBack(suite) }
        suite.run("PageResolverTests.testATeaserOnlyPageIsUnresolved") { testTeaserOnly(suite) }
    }

    // MARK: Real values

    static let page = URL(string: "https://bitcoin.live/video/weekly-cycles-report---oct-12th")!
    static let decoy = "j38ihh83m5", teaser = "7twlrlom1r", real = "u0a1d0jwt8"

    static let snapshot = LuskoDLPageSnapshot(
        staticHTML: "<html><head><script src=\"//fast.wistia.com/embed/medias/j38ihh83m5.jsonp\" async></script></head><body><div id=\"root\"></div></body></html>",
        renderedHTML: "<html><body><div class=\"wistia_embed wistia_async_u0a1d0jwt8\"></div></body></html>",
        resourceURLs: [
            "https://bitcoin.live/static/js/main.4f1c.js",
            "https://fast.wistia.com/embed/medias/j38ihh83m5.json",
            "https://api.bitcoin.live/api/post/by-slug/weekly-cycles-report---oct-12th",
            "https://fast.wistia.com/embed/medias/7twlrlom1r.json",
            "https://embed-ssl.wistia.com/deliveries/0123456789abcdef0123456789abcdef01234567.m3u8",
            "https://fast.wistia.com/embed/medias/u0a1d0jwt8.json",
        ],
        titles: ["", "Weekly Cycles Report - Oct 12th", "bitcoin.live"])

    static let durations: [String: Double] = [decoy: 51.0, teaser: 5.072, real: 928.9]

    private static func candidates(_ order: [String]) -> [LuskoDLCandidate] {
        order.map { LuskoDLCandidate(id: $0, duration: durations[$0]) }
    }

    private static func testRealValues(_ suite: TestSuite) {
        let name = "PageResolverTests.testRealBitcoinLiveValuesPickTheRealVideo"
        suite.expect(LuskoDLPageResolver.staticIDs(of: snapshot) == ["j38ihh83m5"], "\(name): static ids")
        let ids = LuskoDLPageResolver.candidateIDs(of: snapshot)
        suite.expect(ids == ["j38ihh83m5", "7twlrlom1r", "u0a1d0jwt8"], "\(name): rendered ids in load order: \(ids)")
        let picked = LuskoDLPageResolver.choose(staticIDs: ["j38ihh83m5"], candidates: candidates(ids))
        suite.expect(picked == "u0a1d0jwt8", "\(name): picked \(picked ?? "nil")")
        let resolution = LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: candidates(ids), pageURL: page)
        suite.expect(resolution == .resolved(id: "u0a1d0jwt8", title: "Weekly Cycles Report - Oct 12th"), "\(name): \(resolution)")
    }

    private static func testDecoyExcluded(_ suite: TestSuite) {
        let name = "PageResolverTests.testTheDecoyIsExcludedEvenWhenItIsLonger"
        // The decoy is the 51 MB original and longer than the teaser; only the static html marks it.
        let longDecoy = [LuskoDLCandidate(id: decoy, duration: 51.0), LuskoDLCandidate(id: teaser, duration: 5.072)]
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: longDecoy) == teaser,
                     "\(name): the teaser beats a longer decoy")
        // Even a decoy that is longer than the real video loses.
        let longer = [LuskoDLCandidate(id: decoy, duration: 2000), LuskoDLCandidate(id: real, duration: 928.9)]
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: longer) == real, "\(name): real beats a longer decoy")
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [], candidates: longer) == decoy, "\(name): with no static ids nothing is a decoy")
    }

    private static func testLongestWins(_ suite: TestSuite) {
        let name = "PageResolverTests.testTheLongestRemainingWinsAndTheTeaserLoses"
        let order = [LuskoDLCandidate(id: teaser, duration: 5.072), LuskoDLCandidate(id: real, duration: 928.9)]
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: order) == real, "\(name): real after teaser")
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: order.reversed()) == real, "\(name): real before teaser")
        let unknown = [LuskoDLCandidate(id: "aaaaaaaaaa", duration: nil), LuskoDLCandidate(id: real, duration: 928.9)]
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [], candidates: unknown) == real, "\(name): a known duration beats an unknown one")
        let tied = [LuskoDLCandidate(id: "aaaaaaaaaa", duration: nil), LuskoDLCandidate(id: "bbbbbbbbbb", duration: nil)]
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [], candidates: tied) == "bbbbbbbbbb", "\(name): a tie goes to the one seen last")
    }

    private static func testFallbacks(_ suite: TestSuite) {
        let name = "PageResolverTests.testNothingElseFoundFallsBackToTheDecoyOrNil"
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: []) == nil, "\(name): no candidates is nil")
        suite.expect(LuskoDLPageResolver.choose(staticIDs: [decoy], candidates: [LuskoDLCandidate(id: decoy, duration: 51)]) == decoy,
                     "\(name): only the decoy found keeps it")
        let onlyDecoy = LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: [LuskoDLCandidate(id: decoy, duration: 51)], pageURL: page)
        suite.expect(onlyDecoy == .onlyDecoy, "\(name): and says the page revealed nothing: \(onlyDecoy)")
        suite.expect(LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: [], pageURL: page) == .noCandidates, "\(name): none")
    }

    private static func testTeaserOnly(_ suite: TestSuite) {
        let name = "PageResolverTests.testATeaserOnlyPageIsUnresolved"
        let teaserAndDecoy = [LuskoDLCandidate(id: decoy, duration: 51.0), LuskoDLCandidate(id: teaser, duration: 5.072)]
        let r = LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: teaserAndDecoy, pageURL: page)
        suite.expect(r == .onlyTeaser, "\(name): decoy plus a 5 s teaser: \(r)")
        let unknown = [LuskoDLCandidate(id: decoy, duration: 51.0), LuskoDLCandidate(id: teaser, duration: nil)]
        suite.expect(LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: unknown, pageURL: page) == .resolved(id: teaser, title: "Weekly Cycles Report - Oct 12th"),
                     "\(name): an unknown duration is not called a teaser")
        let real = LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: candidates(["j38ihh83m5", "7twlrlom1r", "u0a1d0jwt8"]), pageURL: page)
        suite.expect(real == .resolved(id: "u0a1d0jwt8", title: "Weekly Cycles Report - Oct 12th"), "\(name): the real video still resolves")
        let resolved = blocking {
            await LuskoDLPageResolution.resolve(pageURL: page, sniffer: FakeSniffer(LuskoDLPageSnapshot(
                staticHTML: snapshot.staticHTML, renderedHTML: "", resourceURLs: ["https://fast.wistia.com/embed/medias/7twlrlom1r.json"], titles: [])),
                                                probeDuration: { durations[$0.lastPathComponent] })
        }
        suite.expect(resolved == nil, "\(name): resolve returns nil for a teaser-only page")
    }

    private static func testExtraction(_ suite: TestSuite) {
        let name = "PageResolverTests.testCandidateIDsComeFromResourcesAndHTMLOnly"
        let ids = LuskoDLPageResolver.wistiaIDs(in: "//fast.wistia.com/embed/medias/j38ihh83m5.jsonp x https://fast.wistia.com/embed/iframe/abcdefghij?x=1 class=wistia_async_ABCDEF1234 j38ihh83m5 fast.wistia.com/embed/medias/j38ihh83m5.json")
        suite.expect(ids == ["j38ihh83m5", "abcdefghij", "ABCDEF1234"], "\(name): three forms, once each, in order: \(ids)")
        suite.expect(LuskoDLPageResolver.wistiaIDs(in: "https://embed-ssl.wistia.com/deliveries/0123456789abcdef0123456789abcdef01234567.m3u8").isEmpty,
                     "\(name): a manifest is not an id source")
        suite.expect(LuskoDLPageResolver.wistiaIDs(in: "/embed/medias/../../etc").isEmpty, "\(name): a path is not an id")
        suite.expect(LuskoDLPageResolver.wistiaIDs(in: "/embed/medias/ab").isEmpty, "\(name): too short to be an id")
        let htmlOnly = LuskoDLPageSnapshot(staticHTML: "", renderedHTML: "wistia_async_u0a1d0jwt8", resourceURLs: ["https://fast.wistia.com/embed/medias/7twlrlom1r.json"], titles: [])
        suite.expect(LuskoDLPageResolver.candidateIDs(of: htmlOnly) == ["7twlrlom1r", "u0a1d0jwt8"], "\(name): resources first, then html-only ids")
        suite.expect(LuskoDLPageResolver.mediaURL(id: "u0a1d0jwt8")?.absoluteString == "https://fast.wistia.com/embed/medias/u0a1d0jwt8", "\(name): media url")
        suite.expect(LuskoDLPageResolver.mediaURL(id: "../x") == nil && LuskoDLPageResolver.mediaURL(id: "-oexec") == nil, "\(name): unsafe ids make no url")
    }

    private static func testHosts(_ suite: TestSuite) {
        let name = "PageResolverTests.testOnlyOptedInHostsAreRendered"
        func m(_ s: String) -> Bool { LuskoDLRenderedHosts.matches(URL(string: s)!) }
        suite.expect(m("https://bitcoin.live/video/x") && m("https://www.bitcoin.live/video/x"), "\(name): the host and a subdomain")
        suite.expect(!m("https://evilbitcoin.live/") && !m("https://bitcoin.live.evil.com/") && !m("https://www.youtube.com/watch?v=a"),
                     "\(name): look-alikes and other sites are not")
    }

    private static func testTitles(_ suite: TestSuite) {
        let name = "PageResolverTests.testTitleAndFilenameStem"
        func t(_ c: [String]) -> String? { LuskoDLPageResolver.cleanTitle(c, host: "bitcoin.live") }
        suite.expect(t(["", "  Weekly   Cycles Report - Oct 12th ", "bitcoin.live"]) == "Weekly Cycles Report - Oct 12th", "\(name): clean title, inner dash kept")
        suite.expect(t(["Weekly Cycles Report - Oct 12th | bitcoin.live"]) == "Weekly Cycles Report - Oct 12th", "\(name): site tag removed")
        suite.expect(t(["bitcoin.live", ""]) == nil && t(["BITCOIN.LIVE"]) == nil, "\(name): the bare site name is not a title")
        suite.expect(LuskoDLPageResolver.filenameStem("Weekly Cycles Report - Oct 12th") == "Weekly Cycles Report - Oct 12th", "\(name): stem")
        suite.expect(LuskoDLPageResolver.filenameStem("a/b%(title)s\\..\u{0}c") == "abtitles..c", "\(name): hostile characters dropped, nothing expandable left")
        suite.expect(LuskoDLPageResolver.filenameStem("a/b%x") == "abx", "\(name): separators and % are dropped: \(LuskoDLPageResolver.filenameStem("a/b%x") ?? "nil")")
        suite.expect(LuskoDLPageResolver.filenameStem("\u{2603}\u{2603}") == nil, "\(name): nothing usable means nil")
    }

    // MARK: Argument builder

    private static func testReferer(_ suite: TestSuite) {
        let name = "PageResolverTests.testRefererIsWhitelistedAndPlanned"
        let media = URL(string: "https://fast.wistia.com/embed/medias/u0a1d0jwt8")!
        let ref = "https://bitcoin.live/video/weekly-cycles-report---oct-12th"
        let probe = (try? LuskoDLPostProcess.probeArguments(url: media, ffmpegDirectory: "/F", referer: ref)) ?? []
        suite.expect(probe == ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "--referer", ref,
                               "-J", "--no-playlist", "--no-warnings", "--", "https://fast.wistia.com/embed/medias/u0a1d0jwt8"],
                     "\(name): probe argv: \(probe)")
        var options = LuskoDLOptions(destination: "/Users/tester/Movies", referer: ref, filenameTitle: "Weekly Cycles Report - Oct 12th")
        let download = (try? LuskoDLPostProcess.downloadArguments(url: media, options: options, ffmpegDirectory: "/F")) ?? []
        suite.expect(download.starts(with: ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "--referer", ref, "--no-playlist"]),
                     "\(name): download carries the referer first: \(download.prefix(8))")
        let o = download.firstIndex(of: "-o")
        suite.expect(o != nil && download[o! + 1] == "Weekly Cycles Report - Oct 12th [%(id)s].%(ext)s", "\(name): page title is the stem")
        suite.expect(download.suffix(2) == ["--", "https://fast.wistia.com/embed/medias/u0a1d0jwt8"], "\(name): URL still last")

        // Hostile referers never reach argv.
        for bad in ["--exec=touch /tmp/x", "-oexec", "file:///etc/passwd", "https://a.com/x y", "https://a.com/\nx", "ftp://a.com/", "https://", ""] {
            options.referer = bad
            let argv = (try? LuskoDLPostProcess.downloadArguments(url: media, options: options, ffmpegDirectory: "/F")) ?? []
            suite.expect(!argv.contains("--referer"), "\(name): refused referer \(bad.debugDescription)")
            let p = (try? LuskoDLPostProcess.probeArguments(url: media, ffmpegDirectory: "/F", referer: bad)) ?? []
            suite.expect(!p.contains("--referer"), "\(name): refused on the probe too \(bad.debugDescription)")
        }
        // A hostile title cannot change the template.
        options.referer = nil
        options.filenameTitle = "x%(title)s/../../y"
        let hostile = (try? LuskoDLPostProcess.downloadArguments(url: media, options: options, ffmpegDirectory: "/F")) ?? []
        let h = hostile.firstIndex(of: "-o")
        suite.expect(h != nil && !hostile[h! + 1].dropLast(" [%(id)s].%(ext)s".count).contains("%") && !hostile[h! + 1].contains("/"),
                     "\(name): a hostile title is flattened: \(h.map { hostile[$0 + 1] } ?? "nil")")
        // Without the new options the argv is exactly what it was.
        let plain = (try? LuskoDLPostProcess.downloadArguments(url: media, options: LuskoDLOptions(destination: "/Users/tester/Movies"), ffmpegDirectory: "/F")) ?? []
        suite.expect(!plain.contains("--referer") && plain[plain.firstIndex(of: "-o")! + 1] == "%(title).120B [%(id)s].%(ext)s", "\(name): ordinary jobs unchanged")
        // Queue files from before the resolver decode, and a stored hostile referer is dropped.
        let old = #"{"destination":"/D","mode":{"best":{}},"preferCompatible":true,"playlist":false}"#
        let decoded = try? JSONDecoder().decode(LuskoDLOptions.self, from: Data(old.utf8))
        suite.expect(decoded != nil && decoded?.referer == nil && decoded?.filenameTitle == nil, "\(name): an older job decodes")
        let evil = #"{"destination":"/D","mode":{"best":{}},"preferCompatible":true,"playlist":false,"referer":"--exec=x"}"#
        suite.expect((try? JSONDecoder().decode(LuskoDLOptions.self, from: Data(evil.utf8)))?.referer == nil, "\(name): a stored hostile referer decodes to nil")
    }

    private static func testChild(_ suite: TestSuite) {
        let name = "PageResolverTests.testEngineChildGetsTheReferer"
        let dir = NSTemporaryDirectory() + "luskodl-referer-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let argsFile = dir + "/args.txt", script = dir + "/fake-ytdlp"
        try? ("#!/bin/bash\nprintf '%s\\n' \"$@\" > \"" + argsFile + "\"\necho '{\"id\":\"a\",\"title\":\"Clip\",\"duration\":928.9,\"formats\":[]}'\n")
            .write(toFile: script, atomically: true, encoding: .utf8)
        chmod(script, 0o755)
        let engine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script, ffmpegDirectory: dir))
        let outcome = blocking { await engine.probe(url: URL(string: "https://fast.wistia.com/embed/medias/u0a1d0jwt8")!, browser: nil, referer: "https://bitcoin.live/") }
        if case .media(let media) = outcome { suite.expect(media.duration == 928.9, "\(name): duration read back") }
        else { suite.expect(false, "\(name): probe should succeed: \(outcome)") }
        let args = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
        suite.expect(args.contains("--referer\nhttps://bitcoin.live/\n") && args.hasSuffix("--\nhttps://fast.wistia.com/embed/medias/u0a1d0jwt8\n"),
                     "\(name): the child got the flag, URL last: \(args)")
    }

    // MARK: Resolution and queue

    private final class FakeSniffer: LuskoDLPageSniffing, @unchecked Sendable {
        private let lock = NSLock(); private var seen: [String] = []
        let result: LuskoDLPageSnapshot?
        init(_ result: LuskoDLPageSnapshot?) { self.result = result }
        func sniff(pageURL: URL) async -> LuskoDLPageSnapshot? { lock.withLock { seen.append(pageURL.absoluteString) }; return result }
        var pages: [String] { lock.withLock { seen } }
    }

    private static func testResolution(_ suite: TestSuite) {
        let name = "PageResolverTests.testResolutionRunsThroughTheSnifferAndProbe"
        let sniffer = FakeSniffer(snapshot)
        let resolved = blocking {
            await LuskoDLPageResolution.resolve(pageURL: page, sniffer: sniffer, probeDuration: { durations[$0.lastPathComponent] })
        }
        suite.expect(resolved == LuskoDLResolvedPage(mediaURL: URL(string: "https://fast.wistia.com/embed/medias/u0a1d0jwt8")!, referer: page,
                                                     title: "Weekly Cycles Report - Oct 12th"), "\(name): \(String(describing: resolved))")
        let other = FakeSniffer(snapshot)
        let none = blocking {
            await LuskoDLPageResolution.resolve(pageURL: URL(string: "https://www.youtube.com/watch?v=a")!, sniffer: other, probeDuration: { _ in 1 })
        }
        suite.expect(none == nil && other.pages.isEmpty, "\(name): a host that did not opt in is never loaded")
        let failed = blocking { await LuskoDLPageResolution.resolve(pageURL: page, sniffer: FakeSniffer(nil), probeDuration: { _ in 1 }) }
        suite.expect(failed == nil, "\(name): a page that would not load resolves to nil")
        let box = Box<LuskoDLResolution>()
        _ = blocking {
            await LuskoDLPageResolution.resolve(pageURL: page, sniffer: FakeSniffer(LuskoDLPageSnapshot(
                staticHTML: snapshot.staticHTML, renderedHTML: "", resourceURLs: ["https://fast.wistia.com/embed/medias/j38ihh83m5.json"], titles: [])),
                                                probeDuration: { _ in 51 }, onOutcome: { box.value = $0 })
        }
        suite.expect(box.value == .onlyDecoy, "\(name): a signed-out page reports onlyDecoy")
    }

    private final class Box<T>: @unchecked Sendable { var value: T?; init() {} }

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    private static func waitUntil(_ seconds: Double = 10, _ condition: @escaping @Sendable () async -> Bool) -> Bool {
        blocking {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if await condition() { return true }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            return await condition()
        }
    }

    private final class RecordingEngine: LuskoDLDownloading, @unchecked Sendable {
        private let lock = NSLock()
        private var probes: [String] = [], downloads: [String] = [], referers: [String] = [], titles: [String] = []
        var probed: [String] { lock.withLock { probes } }
        var downloaded: [String] { lock.withLock { downloads } }
        var downloadReferers: [String] { lock.withLock { referers } }
        var downloadTitles: [String] { lock.withLock { titles } }
        func probe(url: URL) async -> LuskoDLProbeOutcome { await probe(url: url, browser: nil, referer: nil) }
        func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome { await probe(url: url, browser: browser, referer: nil) }
        func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome {
            lock.withLock { probes.append(url.absoluteString + "|" + (referer ?? "-")) }
            let duration = LuskoDLPageResolverTests.durations[url.lastPathComponent] ?? 10
            return .media(LuskoDLMedia(id: "m", title: "ScreenRecorderProject65", duration: duration, thumbnail: nil, pageURL: nil, uploader: nil, formats: []))
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            lock.withLock { downloads.append(url.absoluteString); referers.append(options.referer ?? "-"); titles.append(options.filenameTitle ?? "-") }
            return .finished(path: nil)
        }
    }

    private final class MemoryStore: LuskoDLStore, @unchecked Sendable {
        private let lock = NSLock(); private var jobs: [LuskoDLJob] = []
        func load() -> [LuskoDLJob] { lock.withLock { jobs } }
        func save(_ jobs: [LuskoDLJob]) { lock.withLock { self.jobs = jobs } }
    }

    /// An opted-in page that does not reveal its video must NEVER fall through to the pasted url
    /// (the generic extractor returns the decoy): the job fails, retryable, saying to sign in.
    private static func testUnresolvedFailsInsteadOfFallingBack(_ suite: TestSuite) {
        let name = "PageResolverTests.testUnresolvedOptedInPageFailsInsteadOfDownloadingTheDecoy"
        let options = LuskoDLOptions(destination: "/Users/tester/Movies")
        let teaserOnly = LuskoDLPageSnapshot(staticHTML: snapshot.staticHTML, renderedHTML: "",
                                             resourceURLs: ["https://fast.wistia.com/embed/medias/j38ihh83m5.json",
                                                            "https://fast.wistia.com/embed/medias/7twlrlom1r.json"], titles: [])
        let decoyOnly = LuskoDLPageSnapshot(staticHTML: snapshot.staticHTML, renderedHTML: "",
                                            resourceURLs: ["https://fast.wistia.com/embed/medias/j38ihh83m5.json"], titles: [])
        let empty = LuskoDLPageSnapshot(staticHTML: snapshot.staticHTML, renderedHTML: "", resourceURLs: [], titles: [])
        let cases: [(String, LuskoDLPageSnapshot?)] = [("no snapshot", nil), ("teaser and decoy only", teaserOnly),
                                                       ("decoy only", decoyOnly), ("nothing", empty)]
        for (label, snap) in cases {
            let engine = RecordingEngine()
            let queue = LuskoDLQueue(engine: engine, store: MemoryStore(), pageSniffer: FakeSniffer(snap))
            guard case .success(let id) = blocking({ await queue.add(urlText: page.absoluteString, options: options) }) else {
                suite.expect(false, "\(name): add \(label)"); continue
            }
            suite.expect(waitUntil { await queue.job(id)?.state == .failed }, "\(name): \(label): the job fails")
            suite.expect(blocking { await queue.job(id)?.failure } == .signInRequired, "\(name): \(label): as sign-in required")
            suite.expect(!engine.probed.contains { $0.hasPrefix(page.absoluteString) }, "\(name): \(label): the page url is never probed: \(engine.probed)")
            suite.expect(engine.downloaded.isEmpty, "\(name): \(label): nothing is downloaded: \(engine.downloaded)")
        }

        let reason = LuskoDLFailure.signInRequired.reason(browser: nil, host: "bitcoin.live")
        suite.expect(reason == "Sign in to bitcoin.live first: Lusko Settings \u{2192} Downloader \u{2192} Sign in to sites\u{2026}, then press Retry.", "\(name): wording: \(reason)")
        suite.expect(LuskoDLFailure.signInRequired.isRetryable, "\(name): retryable")
        suite.expect(LuskoDLRenderedHosts.baseHost(of: URL(string: "https://www.bitcoin.live/video/x")!) == "bitcoin.live", "\(name): base host")

        // Retry after signing in resolves and downloads the real media.
        let flaky = FlakySniffer()
        let engine = RecordingEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore(), pageSniffer: flaky)
        guard case .success(let id) = blocking({ await queue.add(urlText: page.absoluteString, options: options) }) else {
            suite.expect(false, "\(name): add retry"); return
        }
        suite.expect(waitUntil { await queue.job(id)?.state == .failed }, "\(name): signed out first")
        flaky.signedIn = true
        blocking { await queue.retry(id) }
        suite.expect(waitUntil { await queue.job(id)?.state == .done }, "\(name): retry succeeds once signed in")
        suite.expect(engine.downloaded == ["https://fast.wistia.com/embed/medias/u0a1d0jwt8"], "\(name): the real media: \(engine.downloaded)")
    }

    private final class FlakySniffer: LuskoDLPageSniffing, @unchecked Sendable {
        private let lock = NSLock(); private var flag = false
        var signedIn: Bool { get { lock.withLock { flag } } set { lock.withLock { flag = newValue } } }
        func sniff(pageURL: URL) async -> LuskoDLPageSnapshot? { signedIn ? LuskoDLPageResolverTests.snapshot : nil }
    }

    private static func testQueue(_ suite: TestSuite) {
        let name = "PageResolverTests.testQueueDownloadsTheResolvedMediaAndFallsBack"
        let options = LuskoDLOptions(destination: "/Users/tester/Movies")

        let engine = RecordingEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore(), pageSniffer: FakeSniffer(snapshot))
        guard case .success(let id) = blocking({ await queue.add(urlText: page.absoluteString, options: options) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { await queue.job(id)?.state == .done }, "\(name): the job finishes")
        suite.expect(engine.downloaded == ["https://fast.wistia.com/embed/medias/u0a1d0jwt8"], "\(name): the real media is downloaded: \(engine.downloaded)")
        suite.expect(engine.downloadReferers == [page.absoluteString], "\(name): with the page as referer: \(engine.downloadReferers)")
        suite.expect(engine.downloadTitles == ["Weekly Cycles Report - Oct 12th"], "\(name): and the page's title")
        suite.expect(engine.probed.last == "https://fast.wistia.com/embed/medias/u0a1d0jwt8|" + page.absoluteString, "\(name): the probe used the referer: \(engine.probed)")
        suite.expect(blocking { await queue.job(id)?.title } == "Weekly Cycles Report - Oct 12th", "\(name): the job shows the page title")
        suite.expect(blocking { await queue.job(id)?.url } == page.absoluteString, "\(name): the job keeps the pasted link")
        suite.expect(blocking { await queue.job(id)?.options.referer } == nil, "\(name): the saved job carries no resolved referer")

        // A host that did not opt in never touches the sniffer.
        let sniffer3 = FakeSniffer(snapshot)
        let engine3 = RecordingEngine()
        let q3 = LuskoDLQueue(engine: engine3, store: MemoryStore(), pageSniffer: sniffer3)
        guard case .success(let id3) = blocking({ await q3.add(urlText: "https://www.youtube.com/watch?v=jNQXAC9IVRw", options: options) }) else {
            suite.expect(false, "\(name): add 3"); return
        }
        suite.expect(waitUntil { await q3.job(id3)?.state == .done }, "\(name): ordinary job finishes")
        suite.expect(sniffer3.pages.isEmpty && engine3.downloaded == ["https://www.youtube.com/watch?v=jNQXAC9IVRw"], "\(name): no page load for other hosts")
    }
}
