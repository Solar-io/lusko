// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, F14: "Use logins from browser". The browser whitelist, its persistence, the argv it adds to
// the probe and the download, the failure reasons, the retry that picks up a newly chosen browser,
// and the rule that no cookie content or cookie file path is ever kept. Part of
// `./build.sh --test-suite=lusko-downloader` (LuskoDLTests.run calls LuskoDLLoginTests.run).
//
// Every expectation is a hardcoded value, never derived from the constant it pins. The error texts
// below were produced by the bundled yt-dlp 2026.08.19 on 2026-10-18 (docs section 12), except the
// Keychain lines, which are quoted from its cookies.py.

import Foundation

enum LuskoDLLoginTests {
    static func run(_ suite: TestSuite) {
        suite.run("LoginTests.testOnlyTheFiveBrowsersExistAndMapToFixedNames") { testWhitelist(suite) }
        suite.run("LoginTests.testArgvWithAndWithoutABrowser") { testArgv(suite) }
        suite.run("LoginTests.testHostileValuesNeverReachArgv") { testHostile(suite) }
        suite.run("LoginTests.testConfigBackCompatAndRoundTrip") { testConfig(suite) }
        suite.run("LoginTests.testClassifierOnRealYtDlpTexts") { testClassifier(suite) }
        suite.run("LoginTests.testReasonsDependOnTheBrowser") { testReasons(suite) }
        suite.run("LoginTests.testJobsRecordOnlyTheBrowserName") { testJobRecord(suite) }
        suite.run("LoginTests.testProbeAndDownloadChildGetTheCookieFlag") { testChild(suite) }
        suite.run("LoginTests.testRetryUsesTheBrowserChosenNow") { testRetry(suite) }
        suite.run("LoginTests.testNothingCookieShapedIsKept") { testNoCookieTraces(suite) }
    }

    private static let video = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
    private static let home = "/Users/tester"

    private static func downloadArgv(_ options: LuskoDLOptions) -> [String] {
        (try? LuskoDLPostProcess.downloadArguments(url: video, options: options, ffmpegDirectory: "/F")) ?? []
    }

    private static func testWhitelist(_ suite: TestSuite) {
        let name = "LoginTests.testOnlyTheFiveBrowsersExistAndMapToFixedNames"
        suite.expect(LuskoDLBrowser.allCases.count == 5, "\(name): exactly five browsers: got \(LuskoDLBrowser.allCases.count)")
        let names = LuskoDLBrowser.allCases.map(\.ytdlpName)
        suite.expect(names == ["chrome", "brave", "safari", "firefox", "edge"], "\(name): names sent to yt-dlp: \(names)")
        suite.expect(LuskoDLBrowser.allCases.map(\.title) == ["Chrome", "Brave", "Safari", "Firefox", "Edge"], "\(name): titles")
        for text in ["Chrome", "opera", "chromium", "", "chrome ", "chrome:Default", "--exec=x", "safari\n"] {
            suite.expect(LuskoDLBrowser(storageValue: text) == nil, "\(name): '\(text)' is not a browser")
        }
    }

    private static func testArgv(_ suite: TestSuite) {
        let name = "LoginTests.testArgvWithAndWithoutABrowser"
        // Golden argv, no browser: identical to before F14.
        let plain = downloadArgv(LuskoDLOptions(destination: "/Users/tester/Movies"))
        suite.expect(plain == ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "--no-playlist", "--continue", "--newline",
                               "--progress-template", LuskoDLPostProcess.downloadProgressTemplate,
                               "--progress-template", LuskoDLPostProcess.postprocessProgressTemplate,
                               "--restrict-filenames", "-P", "/Users/tester/Movies", "-o", "%(title).120B [%(id)s].%(ext)s",
                               "-f", "bv*+ba/b", "-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4",
                               "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"], "\(name): golden argv without a browser: \(plain)")
        suite.expect(!plain.contains("--cookies-from-browser"), "\(name): no browser, no cookie flag")

        var withBrowser = LuskoDLOptions(destination: "/Users/tester/Movies")
        withBrowser.browser = .firefox
        let argv = downloadArgv(withBrowser)
        suite.expect(argv == ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "--cookies-from-browser", "firefox",
                              "--no-playlist", "--continue", "--newline",
                              "--progress-template", LuskoDLPostProcess.downloadProgressTemplate,
                              "--progress-template", LuskoDLPostProcess.postprocessProgressTemplate,
                              "--restrict-filenames", "-P", "/Users/tester/Movies", "-o", "%(title).120B [%(id)s].%(ext)s",
                              "-f", "bv*+ba/b", "-S", "vcodec:h264,res,acodec:aac", "--merge-output-format", "mp4",
                              "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"], "\(name): golden argv with firefox: \(argv)")

        for (browser, want) in [(LuskoDLBrowser.chrome, "chrome"), (.brave, "brave"), (.safari, "safari"), (.firefox, "firefox"), (.edge, "edge")] {
            var o = LuskoDLOptions(destination: "/Users/tester/Movies"); o.browser = browser
            let a = downloadArgv(o)
            let i = a.firstIndex(of: "--cookies-from-browser")
            suite.expect(i != nil && a[i! + 1] == want, "\(name): \(want) download")
            suite.expect(i != nil && i! < a.firstIndex(of: "--")!, "\(name): \(want) flag is before the -- separator")
            let p = (try? LuskoDLPostProcess.probeArguments(url: video, ffmpegDirectory: "/F", browser: browser)) ?? []
            let j = p.firstIndex(of: "--cookies-from-browser")
            suite.expect(j != nil && p[j! + 1] == want && j! < p.firstIndex(of: "--")!, "\(name): \(want) probe has it before --")
            suite.expect(p.suffix(2) == ["--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"], "\(name): URL still last after --")
        }
        let probePlain = (try? LuskoDLPostProcess.probeArguments(url: video, ffmpegDirectory: "/F")) ?? []
        suite.expect(probePlain == ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "-J", "--no-playlist", "--no-warnings",
                                    "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"], "\(name): golden probe without a browser: \(probePlain)")
        let probeBrowser = (try? LuskoDLPostProcess.probeArguments(url: video, ffmpegDirectory: "/F", browser: .safari)) ?? []
        suite.expect(probeBrowser == ["--ignore-config", "--no-colors", "--ffmpeg-location", "/F", "--cookies-from-browser", "safari",
                                      "-J", "--no-playlist", "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"],
                     "\(name): golden probe with safari keeps warnings on so a Keychain failure can be named: \(probeBrowser)")
    }

    private static func testHostile(_ suite: TestSuite) {
        let name = "LoginTests.testHostileValuesNeverReachArgv"
        let hostile = ["--exec=touch /tmp/pwn", "chrome:/etc", "chrome:Default;rm -rf ~", "chrome+gnomekeyring", "chrome:Profile 1",
                       "../../etc/passwd", "CHROME", "opera", "", " chrome", "chrome\n--exec=x", "safari::"]
        for text in hostile {
            // config.json
            let settings = LuskoDLSettings(json: .object(["version": .int(1), "loginBrowser": .string(text)]))
            suite.expect(settings.loginBrowser == nil, "\(name): config value '\(text)' means None")
            let argv = downloadArgv(settings.options(home: home))
            suite.expect(!argv.contains("--cookies-from-browser") && !argv.contains(where: { $0.contains("--exec") }),
                         "\(name): '\(text)' adds nothing to argv")
            // queue.json
            let data = Data(("{\"destination\":\"/D\",\"mode\":{\"best\":{}},\"preferCompatible\":true,\"playlist\":false,\"browser\":\""
                             + text.replacingOccurrences(of: "\n", with: "\\n") + "\"}").utf8)
            let decoded = try? JSONDecoder().decode(LuskoDLOptions.self, from: data)
            suite.expect(decoded != nil && decoded?.browser == nil, "\(name): queue value '\(text)' decodes to no browser, job still loads")
        }
        suite.expect(LuskoDLJobWithBadTypeLoads(), "\(name): a wrong-typed browser in the queue file also means none")
        let wrongType = LuskoDLSettings(json: .object(["loginBrowser": .int(3)]))
        suite.expect(wrongType.loginBrowser == nil, "\(name): wrong-typed config value means None")
    }

    private static func LuskoDLJobWithBadTypeLoads() -> Bool {
        let data = Data("{\"destination\":\"/D\",\"mode\":{\"best\":{}},\"preferCompatible\":true,\"playlist\":false,\"browser\":7}".utf8)
        guard let o = try? JSONDecoder().decode(LuskoDLOptions.self, from: data) else { return false }
        return o.browser == nil
    }

    private static func testConfig(_ suite: TestSuite) {
        let name = "LoginTests.testConfigBackCompatAndRoundTrip"
        let old: LuskoJSONValue = .object(["version": .int(1), "destination": .string("~/Movies"), "format": .string("720")])
        let settings = LuskoDLSettings(json: old)
        suite.expect(settings.loginBrowser == nil, "\(name): an old config loads with None")
        suite.expect(settings.json() == old, "\(name): and is written back unchanged (no loginBrowser key): \(settings.json())")
        suite.expect(settings.options(home: home).browser == nil, "\(name): options carry no browser")

        for browser in LuskoDLBrowser.allCases {
            var s = LuskoDLSettings()
            LuskoDLSettingChange.loginBrowser(browser).apply(to: &s)
            let json = s.json()
            suite.expect(json.objectValue?["loginBrowser"]?.stringValue == browser.ytdlpName, "\(name): \(browser.ytdlpName) is written as its name")
            suite.expect(LuskoDLSettings(json: json).loginBrowser == browser, "\(name): and read back")
            suite.expect(s.options(home: home).browser == browser, "\(name): new jobs get it")
            LuskoDLSettingChange.loginBrowser(nil).apply(to: &s)
            suite.expect(s.json().objectValue?["loginBrowser"] == nil, "\(name): None removes the key")
        }
        // Unknown keys of the section survive an edit of this one.
        var extra = LuskoDLSettings(json: .object(["version": .int(1), "futureKey": .string("x")]))
        LuskoDLSettingChange.loginBrowser(.brave).apply(to: &extra)
        suite.expect(extra.json().objectValue?["futureKey"]?.stringValue == "x", "\(name): unknown keys are kept")

        // Through a real document, as the Settings page does.
        var doc = LuskoConfigDocument()
        var fromDoc = LuskoDLSettings(document: doc)
        LuskoDLSettingChange.loginBrowser(.safari).apply(to: &fromDoc)
        fromDoc.store(into: &doc)
        suite.expect(LuskoDLSettings(document: doc).loginBrowser == .safari, "\(name): survives the config document")
    }

    // Texts: see docs/lusko/WPI-DOWNLOADER.md section 12.
    private static func testClassifier(_ suite: TestSuite) {
        let name = "LoginTests.testClassifierOnRealYtDlpTexts"
        let cases: [(String, LuskoDLFailure)] = [
            // Real (bundled yt-dlp 2026.08.19, Instagram post, no cookies):
            ("WARNING: [Instagram] CtjoC2BNdUF: Instagram API is not granting access\nERROR: [Instagram] CtjoC2BNdUF: Instagram sent an empty media response. Check if this post is accessible in your browser without being logged-in. If it is not, then use --cookies-from-browser or --cookies for the authentication. See  https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-cookies-to-yt-dlp  for how to manually pass cookies.", .loginRequired),
            // Real (same binary, `--cookies-from-browser safari`, Lusko without Full Disk Access):
            ("ERROR: [Errno 1] Operation not permitted: '/Users/exampleuser/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies'", .cookiesUnreadable),
            // Real (`--cookies-from-browser firefox`, no Firefox profile):
            ("ERROR: could not find firefox cookies database in '/Users/exampleuser/Library/Application Support/Firefox/Profiles'", .cookiesUnreadable),
            // Real (`--cookies-from-browser opera`):
            ("ERROR: could not find opera cookies database in \"/Users/exampleuser/Library/Application Support/com.operasoftware.Opera\"", .cookiesUnreadable),
            // Quoted from yt_dlp/cookies.py (Keychain "Safe Storage" refused or Deny pressed): warnings, then the login error.
            ("WARNING: find-generic-password failed\nWARNING: cannot decrypt v10 cookies: no key found\nERROR: [youtube] x: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication.", .cookiesUnreadable),
            ("WARNING: failed to decrypt cookie (AES-CBC) because UTF-8 decoding failed. Possibly the key is wrong?\nERROR: [generic] x: Private video", .cookiesUnreadable),
            // Login errors without any cookie trouble stay login errors.
            ("ERROR: [youtube] x: Sign in to confirm you're not a bot. Use --cookies-from-browser or --cookies for the authentication.", .loginRequired),
            ("ERROR: [vimeo] x: This video is private", .loginRequired),
            // A cookie WARNING does not hide a different, unrelated reason.
            ("WARNING: find-generic-password failed\nERROR: [youtube] x: Video unavailable", .unavailable),
            ("WARNING: cannot decrypt v10 cookies: no key found\nERROR: [generic] Unable to download webpage: <urlopen error timed out>", .network),
            ("WARNING: find-generic-password failed\nERROR: Unsupported URL: https://example.com/a", .unsupportedURL),
            // The Keychain warning alone with an unrecognised error: still the cookies.
            ("WARNING: find-generic-password failed\nERROR: something nobody has seen before", .cookiesUnreadable),
            // And the old behaviour.
            ("ERROR: something nobody has seen before", .other),
        ]
        for (text, want) in cases {
            let got = LuskoDLFailure.classify(stderr: text)
            suite.expect(got == want, "\(name): '\(text.prefix(90))...' -> \(want), got \(got)")
        }
    }

    private static func testReasons(_ suite: TestSuite) {
        let name = "LoginTests.testReasonsDependOnTheBrowser"
        let none = LuskoDLFailure.loginRequired.reason(browser: nil)
        suite.expect(none == "This video needs you to be signed in. Choose a browser under \u{201C}Use logins from browser\u{201D} in Settings, sign in to the site there, and try again.",
                     "\(name): no browser -> tells the person to pick one: \(none)")
        let chrome = LuskoDLFailure.loginRequired.reason(browser: .chrome)
        suite.expect(chrome == "This video needs you to be signed in, and Chrome does not seem to be signed in to this site. Sign in there and try again.",
                     "\(name): browser set -> not signed in there: \(chrome)")
        suite.expect(LuskoDLFailure.cookiesUnreadable.reason(browser: .safari).contains("Full Disk Access"), "\(name): Safari -> Full Disk Access")
        suite.expect(LuskoDLFailure.cookiesUnreadable.reason(browser: .brave).contains("Brave Safe Storage"), "\(name): Brave -> Keychain Safe Storage")
        suite.expect(LuskoDLFailure.cookiesUnreadable.reason(browser: .brave).contains("Full Disk Access"), "\(name): Brave -> Full Disk Access (macOS 27 blocks the profile folder)")
        suite.expect(LuskoDLFailure.cookiesUnreadable.reason(browser: .firefox).contains("Firefox"), "\(name): Firefox named")
        suite.expect(LuskoDLFailure.cookiesUnreadable.reason(browser: nil) == "Lusko could not read the browser's saved logins.", "\(name): no browser")
        suite.expect(LuskoDLFailure.network.reason(browser: .chrome) == "The download could not reach the site. Check your connection and try again.",
                     "\(name): other failures read the same whatever the browser")
        // The row shows the reason for the job's own browser.
        var job = LuskoDLJob(id: UUID(), url: "https://example.com/v", options: LuskoDLOptions(destination: "/D", browser: .edge), state: .failed,
                             title: nil, thumbnail: nil, duration: nil, progress: nil, failure: .loginRequired, outputPath: nil,
                             addedAt: Date(timeIntervalSince1970: 1_700_000_000), childPID: nil)
        suite.expect(LuskoDLSurface.row(for: job, home: home).detail == "This video needs you to be signed in, and Edge does not seem to be signed in to this site. Sign in there and try again.",
                     "\(name): the row uses the job's browser")
        job.failure = .cookiesUnreadable
        suite.expect(LuskoDLSurface.row(for: job, home: home).actions == [.grantAccess, .retry, .remove], "\(name): an unreadable-cookies failure offers Full Disk Access and can be retried")
        // Every browser has a distinct, non-empty settings label.
        suite.expect(Set(LuskoDLBrowser.allCases.map(\.title)).count == 5, "\(name): titles are distinct")
        suite.expect(LuskoDLLoginStrings.note.contains("Keychain") && LuskoDLLoginStrings.note.contains("Full Disk Access") && LuskoDLLoginStrings.note.contains("never copies or stores"),
                     "\(name): the Settings note says the three honest things")
    }

    private static func testJobRecord(_ suite: TestSuite) {
        let name = "LoginTests.testJobsRecordOnlyTheBrowserName"
        var options = LuskoDLOptions(destination: "/Users/tester/Movies")
        options.browser = .chrome
        let job = LuskoDLJob(id: UUID(), url: "https://example.com/v", options: options, state: .queued, title: nil, thumbnail: nil,
                             duration: nil, progress: nil, failure: nil, outputPath: nil,
                             addedAt: Date(timeIntervalSince1970: 1_700_000_000), childPID: nil)
        let data = (try? JSONEncoder().encode(job)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        suite.expect(text.contains("\"browser\":\"chrome\""), "\(name): the job file says which browser: \(text)")
        let back = try? JSONDecoder().decode(LuskoDLJob.self, from: data)
        suite.expect(back == job && back?.options.browser == .chrome, "\(name): and reads it back")
        // A job from before F14 has no key at all and still loads.
        let old = text.replacingOccurrences(of: ",\"browser\":\"chrome\"", with: "").replacingOccurrences(of: "\"browser\":\"chrome\",", with: "")
        suite.expect(!old.contains("browser"), "\(name): (test setup) the key was removed")
        suite.expect((try? JSONDecoder().decode(LuskoDLJob.self, from: Data(old.utf8)))?.options.browser == nil, "\(name): a pre-F14 job loads with no browser")
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock(); private var values: [String] = []
        func add(_ v: String) { lock.lock(); values.append(v); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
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

    /// A real child process stands in for yt-dlp and writes its argv to a file.
    private static func testChild(_ suite: TestSuite) {
        let name = "LoginTests.testProbeAndDownloadChildGetTheCookieFlag"
        let dir = NSTemporaryDirectory() + "luskodl-login-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let argsFile = dir + "/args.txt"
        let script = dir + "/fake-ytdlp"
        try? ("#!/bin/bash\nprintf '%s\\n' \"$@\" > \"" + argsFile + "\"\necho '{\"id\":\"a\",\"title\":\"Clip\",\"duration\":3,\"formats\":[]}'\n")
            .write(toFile: script, atomically: true, encoding: .utf8)
        chmod(script, 0o755)
        let engine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script, ffmpegDirectory: dir))
        let outcome = blocking { await engine.probe(url: URL(string: "https://example.com/v")!, browser: .brave) }
        if case .media = outcome { suite.expect(true, "") } else { suite.expect(false, "\(name): probe should succeed: \(outcome)") }
        let probeArgs = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
        suite.expect(probeArgs.contains("--cookies-from-browser\nbrave\n") && probeArgs.hasSuffix("--\nhttps://example.com/v\n"),
                     "\(name): the probe child got the flag, URL still last: \(probeArgs)")

        try? FileManager.default.removeItem(atPath: argsFile)
        _ = blocking { await engine.probe(url: URL(string: "https://example.com/v")!) }
        let plainArgs = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
        suite.expect(!plainArgs.contains("cookies") && plainArgs.contains("--no-warnings\n"), "\(name): without a browser the old probe: \(plainArgs)")

        try? FileManager.default.removeItem(atPath: argsFile)
        let options = LuskoDLOptions(destination: dir + "/out", browser: .edge)
        _ = blocking { await engine.download(url: URL(string: "https://example.com/v")!, options: options, onSpawn: { _ in }, onEvent: { _ in }) }
        let downloadArgs = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
        suite.expect(downloadArgs.contains("--cookies-from-browser\nedge\n") && downloadArgs.hasSuffix("--\nhttps://example.com/v\n"),
                     "\(name): the download child got the flag: \(downloadArgs)")
    }

    private final class BrowserEngine: LuskoDLDownloading, @unchecked Sendable {
        let recorder = Recorder()
        func probe(url: URL) async -> LuskoDLProbeOutcome { recorder.add("probe:none"); return .failed(.loginRequired) }
        func probe(url: URL, browser: LuskoDLBrowser?) async -> LuskoDLProbeOutcome {
            recorder.add("probe:" + (browser?.ytdlpName ?? "none"))
            return browser == nil ? .failed(.loginRequired)
                                  : .media(LuskoDLMedia(id: "a", title: "T", duration: 1, thumbnail: nil, pageURL: nil, uploader: nil, formats: []))
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            recorder.add("download:" + (options.browser?.ytdlpName ?? "none"))
            return .finished(path: nil)
        }
    }

    private final class MemoryStore: LuskoDLStore, @unchecked Sendable {
        private let lock = NSLock(); private var jobs: [LuskoDLJob] = []
        func load() -> [LuskoDLJob] { lock.lock(); defer { lock.unlock() }; return jobs }
        func save(_ jobs: [LuskoDLJob]) { lock.lock(); self.jobs = jobs; lock.unlock() }
    }

    private static func testRetry(_ suite: TestSuite) {
        let name = "LoginTests.testRetryUsesTheBrowserChosenNow"
        let engine = BrowserEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore())
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: "/Users/tester/Movies")) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { await queue.job(id)?.state == .failed }, "\(name): with no browser the probe fails as login required")
        suite.expect(blocking { await queue.job(id)?.failure } == .loginRequired, "\(name): and says why")
        blocking { await queue.retry(id, loginBrowser: .some(.safari)) }
        suite.expect(waitUntil { await queue.job(id)?.state == .done }, "\(name): retry with Safari chosen now succeeds")
        suite.expect(engine.recorder.all == ["probe:none", "probe:safari", "download:safari"], "\(name): probe and download both used it: \(engine.recorder.all)")
        suite.expect(blocking { await queue.job(id)?.options.browser } == .safari, "\(name): the job records the browser")

        // Retry never changes the browser of a job that failed for another reason.
        let engine2 = BrowserEngine2()
        let q2 = LuskoDLQueue(engine: engine2, store: MemoryStore())
        guard case .success(let id2) = blocking({ await q2.add(urlText: "https://example.com/w", options: LuskoDLOptions(destination: "/D", browser: .chrome)) }) else {
            suite.expect(false, "\(name): add 2"); return
        }
        suite.expect(waitUntil { await q2.job(id2)?.state == .failed }, "\(name): a network failure")
        blocking { await q2.retry(id2, loginBrowser: .some(nil)) }
        suite.expect(blocking { await q2.job(id2)?.options.browser } == .chrome, "\(name): its browser is left alone")
    }

    private final class BrowserEngine2: LuskoDLDownloading, @unchecked Sendable {
        func probe(url: URL) async -> LuskoDLProbeOutcome { .failed(.network) }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome { .failed(.network) }
    }

    /// Lusko has no argv logging at all; this pins that nothing it keeps (the job file, the reason
    /// the person reads) carries a cookie file path, a Keychain item name beyond the browser's own
    /// title, or yt-dlp's raw text, even when yt-dlp's error quotes the cookie file path.
    private static func testNoCookieTraces(_ suite: TestSuite) {
        let name = "LoginTests.testNothingCookieShapedIsKept"
        let stderr = "ERROR: [Errno 1] Operation not permitted: '/Users/exampleuser/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies'"
        let failure = LuskoDLFailure.classify(stderr: stderr)
        var options = LuskoDLOptions(destination: "/Users/tester/Movies")
        options.browser = .safari
        let job = LuskoDLJob(id: UUID(), url: "https://example.com/v", options: options, state: .failed, title: nil, thumbnail: nil,
                             duration: nil, progress: nil, failure: failure, outputPath: nil,
                             addedAt: Date(timeIntervalSince1970: 1_700_000_000), childPID: nil)
        let stored = String(decoding: (try? JSONEncoder().encode(job)) ?? Data(), as: UTF8.self)
        let shown = LuskoDLSurface.row(for: job, home: home).detail ?? ""
        for text in [stored, shown, failure.reason(browser: .safari), LuskoDLFailure.cookiesUnreadable.reason] {
            for fragment in ["binarycookies", "Cookies.sqlite", "/Library/", "Containers", "/Users/exampleuser", "find-generic-password", "Errno"] {
                suite.expect(!text.contains(fragment), "\(name): '\(fragment)' must not appear in '\(text.prefix(80))'")
            }
        }
        suite.expect(stored.contains("\"cookiesUnreadable\"") && stored.contains("\"safari\""), "\(name): what is kept is the failure kind and the browser name: \(stored)")

        // The planner's argv never holds a cookie value or file either: only the fixed name follows the flag.
        for browser in LuskoDLBrowser.allCases {
            var o = LuskoDLOptions(destination: "/Users/tester/Movies"); o.browser = browser
            let argv = downloadArgv(o)
            suite.expect(!argv.contains("--cookies") && argv.filter { $0.hasPrefix("--cookies") } == ["--cookies-from-browser"],
                         "\(name): only --cookies-from-browser appears for \(browser.ytdlpName)")
            suite.expect(!argv.contains(where: { $0.lowercased().contains("cookie") && $0 != "--cookies-from-browser" }),
                         "\(name): no other argument mentions a cookie file")
        }
    }
}
