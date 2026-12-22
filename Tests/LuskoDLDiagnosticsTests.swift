// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Downloader diagnostics and the cookie fallback (solar.io, build 3178: YouTube failed with only
// "The download failed."). The sanitizer, the failure summary, the retry-without-cookies decision,
// the queue behaviour that uses it, and the row that shows the result. Part of
// `./build.sh --test-suite=lusko-downloader` (LuskoDLTests.run calls LuskoDLDiagnosticsTests.run).
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoDLDiagnosticsTests {
    static func run(_ suite: TestSuite) {
        suite.run("DiagnosticsTests.testSanitizerStripsSecretsAndKeepsTheMessage") { testSanitizer(suite) }
        suite.run("DiagnosticsTests.testSanitizerBoundsLengthAndHome") { testSanitizerBounds(suite) }
        suite.run("DiagnosticsTests.testSummaryPicksTheMeaningfulLines") { testSummary(suite) }
        suite.run("DiagnosticsTests.testSummaryWithNoStderrNamesTheExit") { testSummaryEmpty(suite) }
        suite.run("DiagnosticsTests.testCookieFallbackDecision") { testDecision(suite) }
        suite.run("DiagnosticsTests.testDetailNamesBothAttempts") { testDetailCompose(suite) }
        suite.run("DiagnosticsTests.testQueueRetriesProbeWithoutCookiesOnce") { testQueueProbeFallback(suite) }
        suite.run("DiagnosticsTests.testQueueKeepsLoginFailuresAsTheyAre") { testQueueNoFallbackForLogin(suite) }
        suite.run("DiagnosticsTests.testQueueRetriesDownloadWithoutCookiesOnce") { testQueueDownloadFallback(suite) }
        suite.run("DiagnosticsTests.testBothAttemptsFailingReportsBoth") { testQueueBothFail(suite) }
        suite.run("DiagnosticsTests.testNoFallbackWithoutBrowser") { testQueueNoBrowser(suite) }
        suite.run("DiagnosticsTests.testEngineKeepsExitStatusAndRedactsStderr") { testEngineDetail(suite) }
        suite.run("DiagnosticsTests.testRowShowsDetailAndOldQueueFilesLoad") { testRow(suite) }
        // LIVE: real yt-dlp + ffmpeg, real queue. Off unless LUSKO_DL_LIVE=1
        // (Tests/LuskoDownloaderCookieFallbackLiveTests.sh sets it).
        suite.run("DiagnosticsTests.testLiveYouTubeMP3RetriesWithoutFailingCookies") { testLive(suite) }
    }

    // MARK: Helpers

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

    private final class MemoryStore: LuskoDLStore, @unchecked Sendable {
        private let lock = NSLock(); private var jobs: [LuskoDLJob] = []
        func load() -> [LuskoDLJob] { lock.lock(); defer { lock.unlock() }; return jobs }
        func save(_ jobs: [LuskoDLJob]) { lock.lock(); self.jobs = jobs; lock.unlock() }
        var text: String {
            let encoder = JSONEncoder()
            return String(decoding: (try? encoder.encode(load())) ?? Data(), as: UTF8.self)
        }
    }

    /// Scripted engine: the closures see which browser each call used.
    private final class Scripted: LuskoDLDownloading, @unchecked Sendable {
        private let lock = NSLock()
        private var probeBrowsers: [String] = []
        private var downloadBrowsers: [String] = []
        var onProbe: @Sendable (LuskoDLBrowser?) -> LuskoDLProbeOutcome
        var onDownload: @Sendable (LuskoDLBrowser?) -> LuskoDLDownloadOutcome

        init(onProbe: @escaping @Sendable (LuskoDLBrowser?) -> LuskoDLProbeOutcome,
             onDownload: @escaping @Sendable (LuskoDLBrowser?) -> LuskoDLDownloadOutcome) {
            self.onProbe = onProbe; self.onDownload = onDownload
        }

        var probes: [String] { lock.lock(); defer { lock.unlock() }; return probeBrowsers }
        var downloads: [String] { lock.lock(); defer { lock.unlock() }; return downloadBrowsers }

        static let media = LuskoDLProbeOutcome.media(LuskoDLMedia(id: "i", title: "Clip", duration: 3, thumbnail: nil,
                                                                  pageURL: nil, uploader: nil, formats: []))

        func probe(url: URL) async -> LuskoDLProbeOutcome { await probe(url: url, browser: nil, referer: nil) }
        func probe(url: URL, browser: LuskoDLBrowser?, referer: String?) async -> LuskoDLProbeOutcome {
            lock.withLock { probeBrowsers.append(browser?.ytdlpName ?? "none") }
            return onProbe(browser)
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            lock.withLock { downloadBrowsers.append(options.browser?.ytdlpName ?? "none") }
            return onDownload(options.browser)
        }
    }

    private static func options(browser: LuskoDLBrowser?) -> LuskoDLOptions {
        var o = LuskoDLOptions(destination: "/Users/tester/Movies/Lusko")
        o.browser = browser
        return o
    }

    private static func runJob(_ engine: Scripted, browser: LuskoDLBrowser?) -> (LuskoDLJob?, MemoryStore) {
        let store = MemoryStore()
        let queue = LuskoDLQueue(engine: engine, store: store)
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://www.youtube.com/watch?v=MJpQINiU6PA",
                                                                  options: options(browser: browser)) }) else { return (nil, store) }
        _ = waitUntil { await queue.job(id)?.state.isFinal == true }
        let job = blocking { await queue.job(id) }
        blocking { await queue.shutdown() }
        return (job, store)
    }

    // MARK: Sanitizer

    private static func testSanitizer(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testSanitizerStripsSecretsAndKeepsTheMessage"
        let url = LuskoDLDiagnostics.sanitize("ERROR: [youtube] MJpQINiU6PA: unable to download https://www.youtube.com/watch?v=MJpQINiU6PA&sig=AbCd1234&t=5#frag", home: "/Users/tester")
        suite.expect(url == "ERROR: [youtube] MJpQINiU6PA: unable to download https://www.youtube.com/watch",
                     "\(name): a URL keeps host and path, loses query and fragment: \(url)")
        let cookie = LuskoDLDiagnostics.sanitize("Cookie: SID=hunter2secretvalue; HSID=anotherSecret\nnext line", home: "/Users/tester")
        suite.expect(!cookie.contains("hunter2") && !cookie.contains("anotherSecret") && cookie.contains("<redacted>"),
                     "\(name): a Cookie header is dropped whole: \(cookie)")
        let setCookie = LuskoDLDiagnostics.sanitize("Set-Cookie: __Secure-1PSID=g.a000zzz; Path=/", home: "/Users/tester")
        suite.expect(!setCookie.contains("g.a000zzz"), "\(name): Set-Cookie value is dropped: \(setCookie)")
        let bearer = LuskoDLDiagnostics.sanitize("Authorization: Bearer ya29.A0ARrdaMsecretsecret", home: "/Users/tester") // fake test fixture, not a credential. nosemgrep
        suite.expect(!bearer.contains("ya29") && !bearer.contains("secretsecret"), "\(name): an auth header is dropped: \(bearer)")
        let kv = LuskoDLDiagnostics.sanitize("po_token=MnTnSecretPoTokenValue and access_token: abc123 and sapisid=xyz", home: "/Users/tester")
        suite.expect(!kv.contains("MnTnSecret") && !kv.contains("abc123") && !kv.contains("xyz") , "\(name): token-ish key=value pairs are dropped: \(kv)")
        let userinfo = LuskoDLDiagnostics.sanitize("fetch https://bob:pw123@example.com/a failed", home: "/Users/tester")
        suite.expect(!userinfo.contains("pw123") && !userinfo.contains("bob"), "\(name): user:pass@ is dropped: \(userinfo)")
        let opaque = LuskoDLDiagnostics.sanitize("blob QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5 end", home: "/Users/tester")
        suite.expect(opaque == "blob <redacted> end", "\(name): a long opaque run is dropped: \(opaque)")
        let plain = LuskoDLDiagnostics.sanitize("ERROR: [youtube] MJpQINiU6PA: Requested format is not available", home: "/Users/tester")
        suite.expect(plain == "ERROR: [youtube] MJpQINiU6PA: Requested format is not available",
                     "\(name): an ordinary message, with its video id, is untouched: \(plain)")
    }

    private static func testSanitizerBounds(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testSanitizerBoundsLengthAndHome"
        let long = LuskoDLDiagnostics.sanitize(String(repeating: "word ", count: 200), home: "/Users/tester")
        suite.expect(long.count == 240 && long.hasSuffix("\u{2026}"), "\(name): truncated to 240 with an ellipsis: \(long.count)")
        let home = LuskoDLDiagnostics.sanitize("No such file: /Users/tester/Library/Application Support/x and /Users/someoneelse/y", home: "/Users/tester")
        suite.expect(home == "No such file: ~/Library/Application Support/x and ~/y", "\(name): home directories are shortened: \(home)")
        let multi = LuskoDLDiagnostics.sanitize("a\n\n  b\t c", home: "/Users/tester")
        suite.expect(multi == "a b c", "\(name): whitespace is flattened: \(multi)")
    }

    // MARK: Summary

    private static func testSummary(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testSummaryPicksTheMeaningfulLines"
        let stderr = """
        WARNING: [youtube] No supported JavaScript runtime could be found. Only deno is enabled by default.
        [youtube] Extracting URL: https://www.youtube.com/watch?v=MJpQINiU6PA
        ERROR: [youtube] MJpQINiU6PA: Some formats are missing
        ERROR: [youtube] MJpQINiU6PA: No video formats found!
        """
        let s = LuskoDLDiagnostics.summary(stderr: stderr, termination: .exited(1), home: "/Users/tester")
        suite.expect(s == "WARNING: [youtube] No supported JavaScript runtime could be found. Only deno is enabled by default. | ERROR: [youtube] MJpQINiU6PA: Some formats are missing | ERROR: [youtube] MJpQINiU6PA: No video formats found!"
,
                     "\(name): the runtime warning and the errors are kept: \(s)")
        suite.expect(s.contains("No video formats found!") && !s.contains("Extracting URL"),
                     "\(name): the last error is there and routine lines are not: \(s)")
        let noErrors = LuskoDLDiagnostics.summary(stderr: "line one\nline two\nline three\n", termination: .exited(1), home: "/Users/tester")
        suite.expect(noErrors == "line two | line three", "\(name): without ERROR lines, the last two lines: \(noErrors)")
        let three = LuskoDLDiagnostics.summary(stderr: "ERROR: one\nERROR: two\nERROR: three\n", termination: .exited(1), home: "/Users/tester")
        suite.expect(three == "ERROR: two | ERROR: three", "\(name): only the last two errors: \(three)")
    }

    private static func testSummaryEmpty(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testSummaryWithNoStderrNamesTheExit"
        suite.expect(LuskoDLDiagnostics.summary(stderr: "", termination: .exited(3), home: "/Users/tester") == "yt-dlp exited with status 3 and printed no error.",
                     "\(name): exit status")
        suite.expect(LuskoDLDiagnostics.summary(stderr: "  \n\n", termination: .signaled(11), home: "/Users/tester") == "yt-dlp was stopped by signal 11 and printed no error.",
                     "\(name): signal")
        suite.expect(LuskoDLDiagnostics.summary(stderr: "", termination: .launchFailed(2), home: "/Users/tester") == "yt-dlp could not be started (error 2).",
                     "\(name): launch failure")
    }

    // MARK: Decision and composition

    private static func testDecision(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testCookieFallbackDecision"
        let retry: Set<LuskoDLFailure> = [.other, .network, .siteRefused, .jsRuntimeMissing]
        for failure in LuskoDLFailure.allCases {
            let got = LuskoDLCookieFallback.shouldRetryWithoutCookies(failure: failure, browser: .brave)
            suite.expect(got == retry.contains(failure), "\(name): \(failure) with a browser retries=\(got)")
            suite.expect(!LuskoDLCookieFallback.shouldRetryWithoutCookies(failure: failure, browser: nil),
                         "\(name): \(failure) with no browser never retries")
        }
        suite.expect(LuskoDLFailure.allCases.count == 13, "\(name): (guard) the failure list still has 13 members, so a new one is classified here")
    }

    private static func testDetailCompose(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testDetailNamesBothAttempts"
        suite.expect(LuskoDLCookieFallback.detail(firstAttempt: nil, final: "ERROR: x") == "ERROR: x", "\(name): no fallback keeps the run's text")
        suite.expect(LuskoDLCookieFallback.detail(firstAttempt: nil, final: nil) == nil, "\(name): nothing stays nothing")
        let both = LuskoDLCookieFallback.detail(firstAttempt: (.brave, "ERROR: a"), final: "ERROR: b")
        suite.expect(both == "With Brave cookies: ERROR: a Retried without cookies: ERROR: b", "\(name): both named: \(String(describing: both))")
        let none = LuskoDLCookieFallback.detail(firstAttempt: (.chrome, nil), final: "")
        suite.expect(none == "With Chrome cookies: no details Retried without cookies: no details", "\(name): empty parts say so: \(String(describing: none))")
        let leaked = LuskoDLCookieFallback.detail(firstAttempt: (.brave, "Cookie: SID=topsecret"), final: "ok")
        suite.expect(leaked?.contains("topsecret") == false, "\(name): secrets are stripped from each part: \(String(describing: leaked))")
    }

    // MARK: Queue

    private static func testQueueProbeFallback(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testQueueRetriesProbeWithoutCookiesOnce"
        let engine = Scripted(
            onProbe: { $0 == nil ? Scripted.media : .make(failure: .other, detail: "ERROR: No video formats found!") },
            onDownload: { _ in .finished(path: "/Users/tester/Movies/Lusko/a.mp3") })
        let (job, _) = runJob(engine, browser: .brave)
        suite.expect(job?.state == .done, "\(name): the anonymous probe rescued the job: \(String(describing: job?.state))")
        suite.expect(engine.probes == ["brave", "none"], "\(name): probed with cookies, then without, exactly once each: \(engine.probes)")
        suite.expect(engine.downloads == ["none"], "\(name): and the download did not bring the cookies back: \(engine.downloads)")
        suite.expect(job?.options.browser == .brave, "\(name): the job still remembers the chosen browser")
    }

    private static func testQueueNoFallbackForLogin(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testQueueKeepsLoginFailuresAsTheyAre"
        for failure in [LuskoDLFailure.loginRequired, .cookiesUnreadable, .unavailable, .geoBlocked, .unsupportedURL] {
            let engine = Scripted(onProbe: { _ in .failed(failure) }, onDownload: { _ in .finished(path: nil) })
            let (job, _) = runJob(engine, browser: .brave)
            suite.expect(job?.state == .failed && job?.failure == failure, "\(name): \(failure) stays \(failure): \(String(describing: job?.failure))")
            suite.expect(engine.probes == ["brave"], "\(name): \(failure) is not retried without cookies: \(engine.probes)")
        }
    }

    private static func testQueueDownloadFallback(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testQueueRetriesDownloadWithoutCookiesOnce"
        let engine = Scripted(
            onProbe: { _ in Scripted.media },
            onDownload: { $0 == nil ? .finished(path: "/Users/tester/Movies/Lusko/a.mp3") : .make(failure: .other, detail: "ERROR: HTTP Error 403") })
        let (job, _) = runJob(engine, browser: .chrome)
        suite.expect(job?.state == .done && job?.failureDetail == nil, "\(name): rescued, no leftover detail: \(String(describing: job))")
        suite.expect(engine.downloads == ["chrome", "none"], "\(name): once with cookies, once without: \(engine.downloads)")
        suite.expect(engine.probes == ["chrome"], "\(name): the probe was not repeated: \(engine.probes)")
    }

    private static func testQueueBothFail(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testBothAttemptsFailingReportsBoth"
        let engine = Scripted(
            onProbe: { $0 == nil ? .make(failure: .other, detail: "ERROR: anon says no") : .make(failure: .other, detail: "ERROR: cookie run says no") },
            onDownload: { _ in .cancelled })
        let (job, store) = runJob(engine, browser: .brave)
        suite.expect(job?.state == .failed && job?.failure == .other, "\(name): failed as other: \(String(describing: job?.failure))")
        suite.expect(job?.failureDetail == "With Brave cookies: ERROR: cookie run says no Retried without cookies: ERROR: anon says no",
                     "\(name): the detail names both attempts: \(String(describing: job?.failureDetail))")
        suite.expect(store.text.contains("Retried without cookies"), "\(name): and it is in the queue record")
        suite.expect(engine.probes == ["brave", "none"], "\(name): exactly two attempts: \(engine.probes)")
    }

    private static func testQueueNoBrowser(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testNoFallbackWithoutBrowser"
        let engine = Scripted(onProbe: { _ in .make(failure: .other, detail: "ERROR: boom") }, onDownload: { _ in .cancelled })
        let (job, _) = runJob(engine, browser: nil)
        suite.expect(engine.probes == ["none"], "\(name): a single attempt: \(engine.probes)")
        suite.expect(job?.failureDetail == "ERROR: boom", "\(name): the plain detail is kept: \(String(describing: job?.failureDetail))")
    }

    // MARK: Real child

    private static func testEngineDetail(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testEngineKeepsExitStatusAndRedactsStderr"
        let dir = NSTemporaryDirectory() + "luskodl-diag-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func script(_ body: String, _ file: String) -> String {
            let path = dir + "/" + file
            try? ("#!/bin/bash\n" + body).write(toFile: path, atomically: true, encoding: .utf8)
            chmod(path, 0o755)
            return path
        }
        let target = URL(string: "https://www.youtube.com/watch?v=MJpQINiU6PA")!
        let silent = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script("exit 3\n", "silent"), ffmpegDirectory: dir))
        let silentProbe = blocking { await silent.probe(url: target) }
        suite.expect(silentProbe.failure == .other && silentProbe.failureDetail == "yt-dlp exited with status 3 and printed no error.",
                     "\(name): a silent exit keeps its status: \(silentProbe)")
        let killed = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script("kill -SEGV $$\n", "killed"), ffmpegDirectory: dir))
        let killedProbe = blocking { await killed.probe(url: target) }
        suite.expect(killedProbe.failureDetail == "yt-dlp was stopped by signal 11 and printed no error.", "\(name): a signal is named: \(killedProbe)")
        let noisy = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script("""
            echo "Cookie: SID=supersecretcookie" >&2
            echo "ERROR: [youtube] MJpQINiU6PA: No video formats found! https://rr1.googlevideo.com/videoplayback?sig=SECRETSIG&key=k" >&2
            exit 1
            """, "noisy"), ffmpegDirectory: dir))
        let dl = blocking { await noisy.download(url: target, options: LuskoDLOptions(destination: dir + "/o"), onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(dl.failureDetail == "ERROR: [youtube] MJpQINiU6PA: No video formats found! https://rr1.googlevideo.com/videoplayback",
                     "\(name): the download keeps the last error with the URL query removed: \(dl)")
        let unreadable = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script("echo 'not json'\n", "garbage"), ffmpegDirectory: dir))
        let bad = blocking { await unreadable.probe(url: target) }
        suite.expect(bad.failure == .other && bad.failureDetail?.hasPrefix("yt-dlp answered but the answer could not be read") == true,
                     "\(name): an unreadable probe answer is explained, not blank: \(bad)")
    }

    // MARK: Row and persistence

    private static func testRow(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testRowShowsDetailAndOldQueueFilesLoad"
        var job = LuskoDLJob(id: UUID(), url: "https://www.youtube.com/watch?v=MJpQINiU6PA", options: options(browser: .brave),
                             state: .failed, title: nil, thumbnail: nil, duration: nil, progress: nil, failure: .other,
                             outputPath: nil, addedAt: Date(timeIntervalSince1970: 1_700_000_000), childPID: nil)
        let bare = LuskoDLSurface.row(for: job, home: "/Users/tester")
        suite.expect(bare.detail == "The download failed.", "\(name): no detail, no change: \(String(describing: bare.detail))")
        job.failureDetail = "ERROR: No video formats found!"
        let row = LuskoDLSurface.row(for: job, home: "/Users/tester")
        suite.expect(row.detail == "The download failed.\nERROR: No video formats found!", "\(name): detail sits under the reason: \(String(describing: row.detail))")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let text = String(decoding: (try? encoder.encode(job)) ?? Data(), as: UTF8.self)
        suite.expect(text.contains("\"failureDetail\":\"ERROR: No video formats found!\""), "\(name): written to the queue record: \(text)")
        let old = text.replacingOccurrences(of: "\"failureDetail\":\"ERROR: No video formats found!\",", with: "")
        suite.expect(!old.contains("failureDetail"), "\(name): (setup) key removed")
        suite.expect((try? JSONDecoder().decode(LuskoDLJob.self, from: Data(old.utf8)))?.failureDetail == nil, "\(name): a record from before this change still loads")
    }

    // MARK: Live

    /// A short public YouTube video, downloaded as MP3 by the REAL queue, engine, yt-dlp and ffmpeg.
    /// The yt-dlp the engine launches is a wrapper: it fails any run that carries
    /// `--cookies-from-browser` the way a cookie source can fail (silently, or with a message), and
    /// passes every other run through to the real binary. Skips (and says so) unless LUSKO_DL_LIVE=1.
    private static func testLive(_ suite: TestSuite) {
        let name = "DiagnosticsTests.testLiveYouTubeMP3RetriesWithoutFailingCookies"
        let env = ProcessInfo.processInfo.environment
        guard env["LUSKO_DL_LIVE"] == "1" else { print("  SKIP \(name): set LUSKO_DL_LIVE=1"); suite.expect(true, "skipped"); return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        let ytdlp: String, ffdir: String
        if let bundle = env["LUSKO_DL_BUNDLE"] {
            ytdlp = bundle + "/Contents/Resources/Downloader/yt-dlp/yt-dlp_macos"; ffdir = bundle + "/Contents/Helpers"
        } else {
            ytdlp = root + "/Vendor/ytdlp/build/yt-dlp/yt-dlp_macos"; ffdir = root + "/Vendor/ytdlp/build"
        }
        guard FileManager.default.isExecutableFile(atPath: ytdlp), FileManager.default.isExecutableFile(atPath: ffdir + "/ffmpeg") else {
            suite.expect(false, "\(name): LUSKO_DL_LIVE=1 but no engine at \(ytdlp)"); return
        }
        let video = env["LUSKO_DL_LIVE_URL"] ?? "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        let dir = NSTemporaryDirectory() + "luskodl-live-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        struct Case { let label: String; let cookieStderr: String; let expectState: LuskoDLJob.State }
        let cases = [
            Case(label: "silent", cookieStderr: "", expectState: .done),
            Case(label: "message", cookieStderr: "ERROR: [youtube] No video formats found!", expectState: .done),
            // Cookies that genuinely cannot be read stay a cookies problem and are NOT retried anonymously.
            Case(label: "unreadable", cookieStderr: "ERROR: [Errno 1] Operation not permitted: '/x/Cookies.binarycookies'", expectState: .failed),
        ]
        for c in cases {
            let work = dir + "/" + c.label
            try? FileManager.default.createDirectory(atPath: work + "/out", withIntermediateDirectories: true)
            let log = work + "/runs.log"
            let wrapper = work + "/yt-dlp-wrapper"
            let fail = c.cookieStderr.isEmpty ? ":" : "echo '\(c.cookieStderr)' >&2"
            let body = """
            #!/bin/bash
            cookies=none
            for a in "$@"; do [ "$a" = "--cookies-from-browser" ] && cookies=yes; done
            echo "cookies=$cookies" >> "\(log)"
            if [ "$cookies" = yes ]; then \(fail); exit 1; fi
            exec "\(ytdlp)" "$@"
            """
            try? body.write(toFile: wrapper, atomically: true, encoding: .utf8)
            chmod(wrapper, 0o755)
            var o = LuskoDLOptions(destination: work + "/out")
            o.profile = .audioOnly(format: .mp3, quality: 5)
            o.browser = .brave
            let queue = LuskoDLQueue(engine: LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: wrapper, ffmpegDirectory: ffdir)),
                                     store: MemoryStore())
            guard case .success(let id) = blocking({ await queue.add(urlText: video, options: o) }) else {
                suite.expect(false, "\(name): add"); continue
            }
            _ = waitUntil(240) { await queue.job(id)?.state.isFinal == true }
            let job = blocking { await queue.job(id) }
            blocking { await queue.shutdown() }
            let runs = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            suite.expect(job?.state == c.expectState, "\(name)[\(c.label)]: final state \(String(describing: job?.state)), want \(c.expectState); detail=\(String(describing: job?.failureDetail))")
            suite.expect(runs.filter { $0 == "cookies=yes" }.count == 1, "\(name)[\(c.label)]: exactly one run with cookies: \(runs)")
            if c.expectState == .done {
                suite.expect(runs.contains("cookies=none"), "\(name)[\(c.label)]: an anonymous run followed: \(runs)")
                let file = job?.outputPath
                let size = file.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? Int } ?? 0
                suite.expect(file?.hasSuffix(".mp3") == true && size > 10_000, "\(name)[\(c.label)]: a real .mp3 landed: \(String(describing: file)) \(size) bytes")
            } else {
                suite.expect(job?.failure == .cookiesUnreadable && !runs.contains("cookies=none"),
                             "\(name)[\(c.label)]: stays cookiesUnreadable with no anonymous retry: \(String(describing: job?.failure)) \(runs)")
            }
        }
    }
}
