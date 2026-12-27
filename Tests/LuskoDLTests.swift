// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slices D1 + D2: the Downloader's pure core, its process runner and its queue
// (docs/lusko/WPI-DOWNLOADER.md §5). Run with `./build.sh --test-suite=lusko-downloader`.
//
// Three kinds of test, and which is which matters:
//   * pure (input validation, argv planner, progress parser, failure classifier, probe parser),
//   * a state machine driven through a FAKE engine (queue), and
//   * REAL child processes (a bash script standing in for yt-dlp), because "cancel stops the whole
//     process tree" and "a killed Lusko's child is cleaned up" can only be shown with real pids.
// The real yt-dlp and ffmpeg are exercised by Tests/LuskoDownloaderLiveTests.sh.
//
// Every expectation is a hardcoded value, never derived from the constant it pins. The mutation
// that turns each test red is recorded in docs/lusko/WPI-DOWNLOADER.md ("D1/D2 built").

import Foundation

enum LuskoDLTests {
    static func run(_ suite: TestSuite) {
        suite.run("InputTests.testOnlyHTTPAndHTTPSAreAccepted") { testInputSchemes(suite) }
        suite.run("InputTests.testHostileStringsAreRefused") { testInputHostile(suite) }
        suite.run("InputTests.testDestinationMustBeAbsolute") { testDestination(suite) }
        suite.run("ScriptRequestTests.testFormatMapping") { testScriptFormat(suite) }
        suite.run("ScriptRequestTests.testURLGoesThroughInputValidation") { testScriptURL(suite) }
        suite.run("ScriptRequestTests.testOverrideChangesOnlyTheFormat") { testScriptOverride(suite) }
        suite.run("PlannerTests.testURLIsLastAndAfterDoubleDash") { testURLAfterDoubleDash(suite) }
        suite.run("PlannerTests.testShellMetacharactersStayOneArgvElement") { testNoShellString(suite) }
        suite.run("PlannerTests.testPlannerRefusesNonHTTPURLObjects") { testPlannerRefusesURLs(suite) }
        suite.run("PlannerTests.testDestinationGoesThroughPathFlagWithRestrictedNames") { testDestinationFlags(suite) }
        suite.run("PlannerTests.testDefaultsContinueNoPlaylistAndFfmpegLocation") { testDefaults(suite) }
        suite.run("PlannerTests.testModes") { testModes(suite) }
        suite.run("EngineTests.testEveryYouTubeCallGetsTheBundledJavaScriptRuntime") { testBundledJSRuntime(suite) }
        suite.run("PlannerTests.testFormatIDsCannotInjectSelectorsOrFlags") { testFormatInjection(suite) }
        suite.run("PlannerTests.testProbeArguments") { testProbeArguments(suite) }
        suite.run("PlannerTests.testDefaultArgvMatchesTheGoldenFileTheLiveTestRuns") { testGoldenArgv(suite) }
        suite.run("ProgressTests.testParsesDownloadLines") { testProgressParse(suite) }
        suite.run("ProgressTests.testParsesPostprocessLines") { testPostprocessParse(suite) }
        suite.run("ProgressTests.testGarbageAndHumanTextAreIgnored") { testProgressIgnored(suite) }
        suite.run("FailureTests.testClassification") { testClassification(suite) }
        suite.run("FailureTests.testSpecificReasonsBeatNetwork") { testClassificationPrecedence(suite) }
        suite.run("FailureTests.testOnlyErrorLinesAreRead") { testClassificationErrorLines(suite) }
        suite.run("FailureTests.testReasonsAreHumanAndLeakNothing") { testReasons(suite) }
        suite.run("ProbeTests.testTypedMedia") { testProbeParse(suite) }
        suite.run("ProbeTests.testMalformedProbeOutputIsRefused") { testProbeMalformed(suite) }
        suite.run("HelperTests.testMissingToolsMeanUnavailable") { testHelperLocation(suite) }
        suite.run("QuitGateTests.testOnlyRunningJobsBlockQuit") { testQuitGate(suite) }
        suite.run("StoreTests.testRoundTripIsAtomicAndCorruptFilesAreKept") { testStore(suite) }
        suite.run("QueueTests.testJobRunsToDone") { testQueueRuns(suite) }
        suite.run("QueueTests.testConcurrencyLimit") { testQueueConcurrency(suite) }
        suite.run("QueueTests.testPauseStopsTheChildAndResumeContinues") { testQueuePauseResume(suite) }
        suite.run("QueueTests.testCancelEndsCancelledNotFailed") { testQueueCancel(suite) }
        suite.run("QueueTests.testFailureIsClassifiedAndRetryable") { testQueueFailure(suite) }
        suite.run("QueueTests.testRejectedURLsNeverEnterTheQueue") { testQueueRejects(suite) }
        suite.run("QueueTests.testRestoreAfterCrashResumesInFlightJobs") { testQueueRestore(suite) }
        suite.run("QueueTests.testShutdownKeepsStatesForTheNextLaunch") { testQueueShutdown(suite) }
        suite.run("ProcessTests.testOutputExitCodeAndMinimalEnvironment") { testProcessBasics(suite) }
        suite.run("ProcessTests.testCancelKillsTheWholeProcessTree") { testProcessTreeCancel(suite) }
        suite.run("ProcessTests.testTimeoutStopsTheChild") { testProcessTimeout(suite) }
        suite.run("ProcessTests.testOrphanReapChecksTheExecutable") { testOrphanReap(suite) }
        suite.run("EngineTests.testDownloadRunsThePlannedArgvAndReportsTheFinalFile") { testEngineDownload(suite) }
        suite.run("EngineTests.testProbeAndFailureClassification") { testEngineProbeAndFailure(suite) }
        suite.run("RecoveryTests.testKilledLuskosChildIsReapedAndTheJobResumes") { testCrashRecoveryWithRealChild(suite) }
        // D3: the panel's pure model and the config.json section.
        suite.run("SettingsTests.testDefaultsAndRoundTrip") { testSettingsRoundTrip(suite) }
        suite.run("SettingsTests.testGarbageFallsBackAndUnknownKeysSurvive") { testSettingsGarbage(suite) }
        suite.run("SettingsTests.testNewerVersionIsNeverRewritten") { testSettingsNewerVersion(suite) }
        suite.run("SettingsTests.testHomeRelativePaths") { testSettingsPaths(suite) }
        suite.run("SettingsTests.testFormatChoicesMapToPlannerModes") { testFormatChoices(suite) }
        suite.run("SurfaceTests.testTagsActionsAndDetailPerState") { testSurfaceRows(suite) }
        suite.run("EngineTests.testWebPageIsNotAVideo") { testWebPageCheck(suite) }
        suite.run("EngineTests.testPluginDirsOnlyWhenBundled") { testPluginArguments(suite) }
        suite.run("SurfaceTests.testFailureReasonAndRetryOnlyWhenItCanHelp") { testSurfaceFailure(suite) }
        suite.run("SurfaceTests.testTitleFallsBackToTheLinkAndSourceLine") { testSurfaceTitle(suite) }
        suite.run("SurfaceTests.testRemoteThumbnailsAreNeverFetched") { testSurfaceThumbnail(suite) }
        suite.run("SurfaceTests.testHeadlineEmptyAndEngineMissing") { testSurfacePage(suite) }
        suite.run("SurfaceTests.testNewestFirstWithRunningJobsPinned") { testSurfaceOrder(suite) }
        suite.run("QueueTests.testClearFinishedRemovesFinalJobsOnly") { testQueueClearFinished(suite) }
        suite.run("QueueTests.testRemoveNotifiesTheObserver") { testQueueRemoveNotifies(suite) }
        suite.run("SurfaceTests.testAddMessageShowsRejectionReasons") { testSurfaceAddMessage(suite) }
        suite.run("SurfaceTests.testWindowGroupsFollowTheState") { testWindowGroups(suite) }
        suite.run("SurfaceTests.testWindowSplitsTheFiguresAroundTheBar") { testWindowFigures(suite) }
        suite.run("SurfaceTests.testWindowOffersAJustCopiedLinkOnce") { testWindowClipboardOffer(suite) }
        LuskoDLProfileTests.run(suite)   // D4: Tests/LuskoDLProfileTests.swift
        LuskoDLUpdaterTests.run(suite)   // D5: Tests/LuskoDLUpdaterTests.swift
        LuskoDLOptionsTests.run(suite)   // D5: Tests/LuskoDLOptionsTests.swift
        LuskoDLIntakeTests.run(suite)    // D6: Tests/LuskoDLIntakeTests.swift
        LuskoDLIntegrationsTests.run(suite)  // D6 hookup: Tests/LuskoDLIntegrationsTests.swift
        LuskoDLLoginTests.run(suite)     // F14: Tests/LuskoDLLoginTests.swift
        LuskoDLPageResolverTests.run(suite)  // page resolver: Tests/LuskoDLPageResolverTests.swift
        LuskoDLDiagnosticsTests.run(suite)   // failure detail + cookie fallback: Tests/LuskoDLDiagnosticsTests.swift
    }

    // MARK: - Helpers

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

    private static func tempDirectory() -> String {
        let path = NSTemporaryDirectory() + "luskodl-test-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private static func writeScript(_ body: String, in dir: String, name: String = "fake-ytdlp") -> String {
        let path = dir + "/" + name
        try? ("#!/bin/bash\n" + body).write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o755)
        return path
    }

    private static func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    private static func url(_ text: String) -> URL { URL(string: text)! }

    private static let ffmpegDir = "/Applications/Lusko.app/Contents/Helpers"
    private static let dest = "/Users/tester/Movies/Lusko"

    // MARK: - Input

    private static func testInputSchemes(_ suite: TestSuite) {
        let name = "InputTests.testOnlyHTTPAndHTTPSAreAccepted"
        for good in ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "http://example.org/a.mp4", "HTTPS://Example.com/x", "  https://vimeo.com/1  "] {
            if case .success = LuskoDLInput.validate(good) { suite.expect(true, "") }
            else { suite.expect(false, "\(name): \(good) should be accepted") }
        }
        suite.expect(LuskoDLInput.validate("https://vimeo.com/1 ") == .success(url("https://vimeo.com/1")),
                     "\(name): surrounding whitespace is trimmed to the bare URL")
        suite.expect(LuskoDLInput.validate("file:///etc/passwd") == .failure(.notHTTP), "\(name): file:// is refused")
        suite.expect(LuskoDLInput.validate("javascript:alert(1)") == .failure(.notHTTP), "\(name): javascript: is refused")
        suite.expect(LuskoDLInput.validate("ftp://example.com/a") == .failure(.notHTTP), "\(name): ftp:// is refused")
        suite.expect(LuskoDLInput.validate("data:text/html,hi") == .failure(.notHTTP), "\(name): data: is refused")
        suite.expect(LuskoDLInput.validate("mixer://download?url=https://a.b") == .failure(.notHTTP), "\(name): mixer:// is not itself a media URL")
    }

    private static func testInputHostile(_ suite: TestSuite) {
        let name = "InputTests.testHostileStringsAreRefused"
        for hostile in ["--exec=touch /tmp/pwn", "-o /etc/cron.d/x", "--exec=touch${IFS}/tmp/pwn", "--config-locations=/tmp/x"] {
            if case .success = LuskoDLInput.validate(hostile) { suite.expect(false, "\(name): \(hostile) must be refused") }
            else { suite.expect(true, "") }
        }
        suite.expect(LuskoDLInput.validate("") == .failure(.empty), "\(name): empty")
        suite.expect(LuskoDLInput.validate("   \n") == .failure(.empty), "\(name): blank")
        suite.expect(LuskoDLInput.validate("https://") == .failure(.malformed), "\(name): no host")
        suite.expect(LuskoDLInput.validate("https://example.com/a b") == .failure(.malformed), "\(name): inner space is two things, not one link")
        suite.expect(LuskoDLInput.validate("https://example.com/a\u{0}b") == .failure(.malformed), "\(name): NUL")
        suite.expect(LuskoDLInput.validate("https://user:secret@example.com/x") == .failure(.malformed),
                     "\(name): credentials in a link would reach the process list and the queue file")
        suite.expect(LuskoDLInput.validate("https://example.com/" + String(repeating: "a", count: 5000)) == .failure(.malformed),
                     "\(name): absurdly long")
    }

    private static func testScriptFormat(_ suite: TestSuite) {
        let name = "ScriptRequestTests.testFormatMapping"
        typealias R = LuskoDLScriptRequest
        suite.expect(R.format(nil) == .success(nil), "\(name): nil = the saved format")
        suite.expect(R.format("") == .success(nil), "\(name): empty = the saved format")
        suite.expect(R.format("Default") == .success(nil), "\(name): Default = the saved format")
        suite.expect(R.format("mp3") == .success(.audioMP3), "\(name): mp3")
        suite.expect(R.format(" M4A ") == .success(.audioM4A), "\(name): m4a, trimmed and case-folded")
        suite.expect(R.format("opus") == .success(.audioOpus), "\(name): opus")
        suite.expect(R.format("1080") == .failure(.unknownFormat("1080")), "\(name): video heights are not offered to scripts")
        suite.expect(R.format("--exec=x") == .failure(.unknownFormat("--exec=x")), "\(name): arbitrary text refused")
    }

    private static func testScriptURL(_ suite: TestSuite) {
        let name = "ScriptRequestTests.testURLGoesThroughInputValidation"
        typealias R = LuskoDLScriptRequest
        if case .success(let ok) = R.resolve(url: " https://vimeo.com/1 ", format: "mp3") {
            suite.expect(ok.url == url("https://vimeo.com/1") && ok.format == .audioMP3, "\(name): valid link and format")
        } else { suite.expect(false, "\(name): a valid link was refused") }
        if case .failure(let f) = R.resolve(url: "file:///etc/passwd", format: nil) {
            suite.expect(f == .badURL(.notHTTP), "\(name): file:// refused")
        } else { suite.expect(false, "\(name): file:// accepted") }
        if case .failure(let f) = R.resolve(url: "--exec=touch /tmp/pwn", format: nil) {
            suite.expect(f == .badURL(.notHTTP) || f == .badURL(.malformed), "\(name): option-shaped text refused")
        } else { suite.expect(false, "\(name): option-shaped text accepted") }
        if case .failure(let f) = R.resolve(url: "https://vimeo.com/1", format: "flac") {
            suite.expect(f == .unknownFormat("flac"), "\(name): bad format refused")
        } else { suite.expect(false, "\(name): bad format accepted") }
    }

    private static func testScriptOverride(_ suite: TestSuite) {
        let name = "ScriptRequestTests.testOverrideChangesOnlyTheFormat"
        var saved = LuskoDLSettings()
        saved.format = .height720
        suite.expect(saved.overriding(format: nil).format == .height720, "\(name): nil keeps the saved format")
        suite.expect(saved.overriding(format: .audioMP3).format == .audioMP3, "\(name): override wins")
        suite.expect(saved.overriding(format: .audioMP3).embedMetadata == saved.embedMetadata, "\(name): other settings untouched")
        let options = saved.overriding(format: .audioMP3).options(home: "/Users/tester")
        suite.expect(options.mode == .audioOnly(.mp3), "\(name): options plan audio mp3")
    }

    private static func testDestination(_ suite: TestSuite) {
        let name = "InputTests.testDestinationMustBeAbsolute"
        suite.expect(LuskoDLInput.validateDestination("/Users/tester/Movies"), "\(name): absolute is fine")
        suite.expect(!LuskoDLInput.validateDestination("Movies"), "\(name): relative refused")
        suite.expect(!LuskoDLInput.validateDestination("../x"), "\(name): relative parent refused")
        suite.expect(!LuskoDLInput.validateDestination(""), "\(name): empty refused")
        suite.expect(!LuskoDLInput.validateDestination("/tmp/a\0b"), "\(name): NUL refused")
    }

    // MARK: - Planner

    private static func plan(_ target: String = "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                             _ options: LuskoDLOptions? = nil) throws -> [String] {
        try LuskoDLPostProcess.downloadArguments(url: url(target), options: options ?? LuskoDLOptions(destination: dest),
                                                 ffmpegDirectory: ffmpegDir)
    }

    private static func testURLAfterDoubleDash(_ suite: TestSuite) {
        let name = "PlannerTests.testURLIsLastAndAfterDoubleDash"
        for target in ["https://www.youtube.com/watch?v=jNQXAC9IVRw",
                       "https://example.com/?x=--exec=touch&y=-o",
                       "https://example.com/--exec=touch%20x",
                       "http://-evil.example/a"] {
            guard let args = try? plan(target) else { suite.expect(false, "\(name): \(target) should plan"); continue }
            suite.expect(args.last == url(target).absoluteString, "\(name): the URL is the last element for \(target)")
            suite.expect(args.count >= 2 && args[args.count - 2] == "--", "\(name): `--` sits right before the URL for \(target)")
            suite.expect(!args.dropLast().contains(url(target).absoluteString), "\(name): the URL appears nowhere before the end for \(target)")
            suite.expect(args.firstIndex(of: "--") == args.count - 2, "\(name): `--` appears once, immediately before the URL")
        }
        let probe = try? LuskoDLPostProcess.probeArguments(url: url("https://example.com/v"), ffmpegDirectory: ffmpegDir)
        suite.expect(probe?.suffix(2) == ["--", "https://example.com/v"], "\(name): the probe also ends with -- URL: got \(String(describing: probe))")
    }

    private static func testNoShellString(_ suite: TestSuite) {
        let name = "PlannerTests.testShellMetacharactersStayOneArgvElement"
        let nasty = "https://example.com/a;rm%20-rf%20$(whoami)&b=`id`|c>d"
        let args = try? plan(nasty)
        suite.expect(args?.last == url(nasty).absoluteString, "\(name): the metacharacters are one untouched element")
        suite.expect(args?.contains(where: { $0.contains(" ") && $0 != "%(title).120B [%(id)s].%(ext)s"
                                                 && !$0.hasPrefix("download:") && !$0.hasPrefix("postprocess:") }) == false,
                     "\(name): no element is a joined command line: got \(String(describing: args))")
    }

    private static func testPlannerRefusesURLs(_ suite: TestSuite) {
        let name = "PlannerTests.testPlannerRefusesNonHTTPURLObjects"
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "ftp://example.com/x", "mixer://x"] {
            do {
                _ = try plan(bad)
                suite.expect(false, "\(name): \(bad) must not plan")
            } catch {
                suite.expect((error as? LuskoDLPlanError) == .badURL, "\(name): \(bad) is refused as badURL, got \(error)")
            }
        }
        do { _ = try LuskoDLPostProcess.probeArguments(url: url("file:///etc/passwd"), ffmpegDirectory: ffmpegDir)
            suite.expect(false, "\(name): the probe refuses file:// too")
        } catch { suite.expect((error as? LuskoDLPlanError) == .badURL, "\(name): probe refuses file://") }
    }

    private static func testDestinationFlags(_ suite: TestSuite) {
        let name = "PlannerTests.testDestinationGoesThroughPathFlagWithRestrictedNames"
        guard let args = try? plan("https://example.com/v", LuskoDLOptions(destination: "/Users/tester/100%(title)s")) else {
            suite.expect(false, "\(name): should plan"); return
        }
        let p = args.firstIndex(of: "-P")
        suite.expect(p != nil && args[p! + 1] == "/Users/tester/100%(title)s", "\(name): -P carries the destination verbatim")
        let o = args.firstIndex(of: "-o")
        suite.expect(o != nil && args[o! + 1] == "%(title).120B [%(id)s].%(ext)s",
                     "\(name): the -o template is the fixed relative one, the folder never enters it: got \(String(describing: o.map { args[$0 + 1] }))")
        suite.expect(args.contains("--restrict-filenames"), "\(name): filenames are restricted so a title cannot carry a path out")
        suite.expect(!(args[(o ?? 0) + 1]).hasPrefix("/"), "\(name): the template is not absolute")
        for relative in ["Movies", "../x", ""] {
            do { _ = try plan("https://example.com/v", LuskoDLOptions(destination: relative)); suite.expect(false, "\(name): \(relative) must be refused") }
            catch { suite.expect((error as? LuskoDLPlanError) == .badDestination, "\(name): '\(relative)' is badDestination") }
        }
    }

    private static func testDefaults(_ suite: TestSuite) {
        let name = "PlannerTests.testDefaultsContinueNoPlaylistAndFfmpegLocation"
        guard let args = try? plan() else { suite.expect(false, "\(name): should plan"); return }
        suite.expect(args.contains("--continue"), "\(name): --continue, so a paused or relaunched job resumes its .part file")
        suite.expect(args.contains("--no-playlist") && !args.contains("--yes-playlist"), "\(name): no playlist by default")
        suite.expect(args.contains("--newline"), "\(name): one progress line per update")
        suite.expect(args.contains("--ignore-config"), "\(name): the user's own yt-dlp config cannot add --exec")
        let f = args.firstIndex(of: "--ffmpeg-location")
        suite.expect(f != nil && args[f! + 1] == "/Applications/Lusko.app/Contents/Helpers", "\(name): ffmpeg is the bundled one")
        suite.expect(args.contains("download:LUSKODL %(progress)j"), "\(name): the machine-readable download progress template")
        suite.expect(args.contains(where: { $0.hasPrefix("postprocess:LUSKOPP ") }), "\(name): and the post-processor template")
        let playlist = try? plan("https://example.com/p", LuskoDLOptions(destination: dest, playlist: true))
        suite.expect(playlist?.contains("--yes-playlist") == true && playlist?.contains("--no-playlist") == false, "\(name): playlist opt-in")
        let limited = try? plan("https://example.com/p", LuskoDLOptions(destination: dest, rateLimit: 500_000))
        let l = limited?.firstIndex(of: "--limit-rate")
        suite.expect(l != nil && limited?[l! + 1] == "500000", "\(name): rate limit in bytes per second")
    }

    private static func testModes(_ suite: TestSuite) {
        let name = "PlannerTests.testModes"
        let best = try? plan()
        suite.expect(zip(best ?? [], (best ?? []).dropFirst()).contains { $0 == "-f" && $1 == "bv*+ba/b" }, "\(name): best = bv*+ba/b")
        suite.expect(zip(best ?? [], (best ?? []).dropFirst()).contains { $0 == "-S" && $1 == "vcodec:h264,res,acodec:aac" },
                     "\(name): compatible sort prefers H.264/AAC (spec §7 finding 5)")
        suite.expect(zip(best ?? [], (best ?? []).dropFirst()).contains { $0 == "--merge-output-format" && $1 == "mp4" }, "\(name): merges to mp4")
        let any = try? plan("https://example.com/v", LuskoDLOptions(destination: dest, preferCompatible: false))
        suite.expect(any?.contains("-S") == false, "\(name): no sort when compatibility is off")
        let h = try? plan("https://example.com/v", LuskoDLOptions(destination: dest, mode: .maxHeight(720)))
        suite.expect(zip(h ?? [], (h ?? []).dropFirst()).contains { $0 == "-f" && $1 == "bv*[height<=720]+ba/b[height<=720]" }, "\(name): max height 720")
        let f = try? plan("https://example.com/v", LuskoDLOptions(destination: dest, mode: .format("137")))
        suite.expect(zip(f ?? [], (f ?? []).dropFirst()).contains { $0 == "-f" && $1 == "137+ba/137" }, "\(name): explicit format id gets audio added")
        let a = try? plan("https://example.com/v", LuskoDLOptions(destination: dest, mode: .audioOnly(.mp3)))
        suite.expect(a?.contains("-x") == true && zip(a ?? [], (a ?? []).dropFirst()).contains { $0 == "--audio-format" && $1 == "mp3" },
                     "\(name): audio only extracts to mp3")
        suite.expect(a?.contains("--merge-output-format") == false, "\(name): and does not ask for an mp4 merge")
    }

    private static func testFormatInjection(_ suite: TestSuite) {
        let name = "PlannerTests.testFormatIDsCannotInjectSelectorsOrFlags"
        for bad in ["", "137 --exec x", "137;ls", "-f", "a/b", "137+140", "a b", "x\n"] {
            do { _ = try plan("https://example.com/v", LuskoDLOptions(destination: dest, mode: .format(bad))); suite.expect(false, "\(name): '\(bad)' must be refused") }
            catch { suite.expect((error as? LuskoDLPlanError) == .badFormat, "\(name): '\(bad)' is badFormat") }
        }
        for good in ["137", "hls-1080p", "dash_video-1", "http-720p.1"] {
            suite.expect(LuskoDLPostProcess.isSafeFormatID(good), "\(name): '\(good)' is a real yt-dlp id shape")
        }
        do { _ = try plan("https://example.com/v", LuskoDLOptions(destination: dest, mode: .maxHeight(0))); suite.expect(false, "\(name): height 0") }
        catch { suite.expect((error as? LuskoDLPlanError) == .badFormat, "\(name): height 0 refused") }
    }

    private static func testProbeArguments(_ suite: TestSuite) {
        let name = "PlannerTests.testProbeArguments"
        let args = try? LuskoDLPostProcess.probeArguments(url: url("https://example.com/v"), ffmpegDirectory: ffmpegDir)
        suite.expect(args == ["--ignore-config", "--no-colors", "--ffmpeg-location", ffmpegDir, "-J", "--no-playlist",
                              "--no-warnings", "--", "https://example.com/v"], "\(name): exact probe argv: got \(String(describing: args))")
    }

    /// Tests/LuskoDownloaderLiveTests.sh runs exactly the argv in this file against the real
    /// binaries, so the live test cannot drift from what the planner emits.
    private static func testGoldenArgv(_ suite: TestSuite) {
        let name = "PlannerTests.testDefaultArgvMatchesTheGoldenFileTheLiveTestRuns"
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/downloader-default-argv.txt")
        guard let text = try? String(contentsOf: golden, encoding: .utf8) else { suite.expect(false, "\(name): cannot read \(golden.path)"); return }
        let expected = text.split(separator: "\n", omittingEmptySubsequences: true).map { line -> String in
            switch line {
            case "__FFMPEG__": return "/F"
            case "__DEST__":   return "/D"
            case "__URL__":    return "https://www.youtube.com/watch?v=jNQXAC9IVRw"
            default:           return String(line)
            }
        }
        let actual = try? LuskoDLPostProcess.downloadArguments(url: url("https://www.youtube.com/watch?v=jNQXAC9IVRw"),
                                                               options: LuskoDLOptions(destination: "/D"), ffmpegDirectory: "/F")
        suite.expect(expected.count > 10, "\(name): the golden file loaded (\(expected.count) lines)")
        suite.expect(actual == expected, "\(name): planner output differs from the golden file the live test runs.\n actual:   \(String(describing: actual))\n expected: \(expected)")
    }

    // MARK: - Progress

    private static func testProgressParse(_ suite: TestSuite) {
        let name = "ProgressTests.testParsesDownloadLines"
        // Shape captured from yt-dlp 2026.08.19 on 2026-10-17 (trimmed of the _*_str fields).
        let line = "LUSKODL {\"status\": \"downloading\", \"downloaded_bytes\": 3072, \"total_bytes\": 433081, "
            + "\"filename\": \"/tmp/x/Me_at_the_zoo [jNQXAC9IVRw].f133.mp4\", \"eta\": 90, \"speed\": 708350.8459593183, \"ctx_id\": null}"
        guard case .progress(let p) = LuskoDLProgressParser.parse(line: line) else { suite.expect(false, "\(name): should parse"); return }
        suite.expect(p.downloadedBytes == 3072 && p.totalBytes == 433081, "\(name): bytes: \(p)")
        suite.expect(p.etaSeconds == 90 && p.finished == false, "\(name): eta and not finished: \(p)")
        suite.expectClose(p.bytesPerSecond ?? 0, 708350.8459593183, "\(name): speed", tol: 0.001)
        suite.expectClose(p.fraction ?? -1, 0.0070934, "\(name): fraction", tol: 0.000001)
        suite.expect(p.filename == "/tmp/x/Me_at_the_zoo [jNQXAC9IVRw].f133.mp4", "\(name): filename")
        suite.expect(LuskoDLProgressParser.describe(p).hasSuffix("1:30 left"), "\(name): row text carries the eta: got \(LuskoDLProgressParser.describe(p))")

        let estimate = "LUSKODL {\"status\": \"downloading\", \"downloaded_bytes\": 50, \"total_bytes_estimate\": 200.0, \"speed\": null, \"eta\": null}"
        guard case .progress(let e) = LuskoDLProgressParser.parse(line: estimate) else { suite.expect(false, "\(name): estimate should parse"); return }
        suite.expect(e.totalBytes == 200 && e.bytesPerSecond == nil && e.etaSeconds == nil, "\(name): estimate used, nulls become nil: \(e)")
        suite.expectClose(e.fraction ?? -1, 0.25, "\(name): fraction from the estimate")

        let unknown = "LUSKODL {\"status\": \"downloading\", \"downloaded_bytes\": 50}"
        if case .progress(let u) = LuskoDLProgressParser.parse(line: unknown) {
            suite.expect(u.fraction == nil, "\(name): unknown total has no fraction")
        } else { suite.expect(false, "\(name): unknown total still parses") }

        let done = "LUSKODL {\"downloaded_bytes\": 309288, \"total_bytes\": 309288, \"status\": \"finished\"}"
        if case .progress(let d) = LuskoDLProgressParser.parse(line: done) {
            suite.expect(d.finished && d.fraction == 1, "\(name): finished line")
        } else { suite.expect(false, "\(name): finished parses") }
    }

    private static func testPostprocessParse(_ suite: TestSuite) {
        let name = "ProgressTests.testParsesPostprocessLines"
        let started = "LUSKOPP {\"p\":\"Merger\",\"s\":\"started\",\"f\":\"/tmp/x/Me_at_the_zoo [jNQXAC9IVRw].mp4\"}"
        suite.expect(LuskoDLProgressParser.parse(line: started) == .postprocess(name: "Merger", finished: false, path: "/tmp/x/Me_at_the_zoo [jNQXAC9IVRw].mp4"),
                     "\(name): started")
        let finished = "LUSKOPP {\"p\":\"MoveFiles\",\"s\":\"finished\",\"f\":\"/tmp/x/a.mp4\"}"
        suite.expect(LuskoDLProgressParser.parse(line: finished) == .postprocess(name: "MoveFiles", finished: true, path: "/tmp/x/a.mp4"),
                     "\(name): finished")
        let none = "LUSKOPP {\"p\":\"Merger\",\"s\":\"started\",\"f\":null}"
        suite.expect(LuskoDLProgressParser.parse(line: none) == .postprocess(name: "Merger", finished: false, path: nil), "\(name): null path")
    }

    private static func testProgressIgnored(_ suite: TestSuite) {
        let name = "ProgressTests.testGarbageAndHumanTextAreIgnored"
        for line in ["[download] Destination: /tmp/x.mp4", "", "LUSKODL not json", "LUSKODL {\"status\":\"downloading\"}", "LUSKOPP []",
                     "LUSKODL ", "luskodl {\"downloaded_bytes\": 1}", "[Merger] Merging formats into \"/tmp/x.mp4\"",
                     "LUSKODL {\"downloaded_bytes\": true}"] {
            suite.expect(LuskoDLProgressParser.parse(line: line) == .ignored, "\(name): '\(line)' is ignored")
        }
    }

    // MARK: - Failure classification

    private static func testClassification(_ suite: TestSuite) {
        let name = "FailureTests.testClassification"
        let cases: [(String, LuskoDLFailure)] = [
            ("ERROR: Unsupported URL: https://example.com/page", .unsupportedURL),
            ("ERROR: [youtube] jNQXAC9IVRw: Sign in to confirm you're not a bot. Use --cookies-from-browser", .loginRequired),
            ("ERROR: [vimeo] 1: This video is private", .loginRequired),
            ("ERROR: [youtube] abc: The uploader has not made this video available in your country", .geoBlocked),
            ("ERROR: [generic] x: This video is not available in your country", .geoBlocked),
            ("ERROR: Postprocessing: ffprobe and ffmpeg not found. Please install or provide the path using --ffmpeg-location", .ffmpegMissing),
            ("ERROR: [youtube] x: Video unavailable", .unavailable),
            ("ERROR: [generic] Unable to download webpage: <urlopen error [Errno 8] nodename nor servname provided, or not known>", .network),
            ("ERROR: unable to download video data: HTTP Error 503: Service Unavailable", .network),
            ("ERROR: [youtube] x: Unable to download API page: The read operation timed out", .network),
            ("ERROR: something nobody has seen before", .other),
            ("", .other),
            // A 403 means the site was reached and refused; it is not a connection problem.
            ("ERROR: unable to download video data: HTTP Error 403: Forbidden", .siteRefused),
            ("ERROR: [soundcloud] 2336757725: This video is DRM protected", .drmProtected),
            ("WARNING: [youtube] x: Some tv client https formats have been skipped as they are DRM protected.\nERROR: [youtube] x: Requested format is not available", .other),
            ("WARNING: [youtube] No supported JavaScript runtime could be found. Only deno is enabled by default\nERROR: unable to download video data: HTTP Error 403: Forbidden", .jsRuntimeMissing),
            ("WARNING: [youtube] x: n challenge solving failed: Some formats may be missing\nERROR: [youtube] x: Requested format is not available", .jsRuntimeMissing),
            ("WARNING: [youtube] No supported JavaScript runtime could be found\nERROR: [youtube] x: Video unavailable", .unavailable),
        ]
        for (text, want) in cases {
            suite.expect(LuskoDLFailure.classify(stderr: text) == want, "\(name): '\(text)' -> \(want), got \(LuskoDLFailure.classify(stderr: text))")
        }
        suite.expect(LuskoDLFailure.network.isRetryable && LuskoDLFailure.loginRequired.isRetryable && !LuskoDLFailure.unsupportedURL.isRetryable
                        && !LuskoDLFailure.geoBlocked.isRetryable && !LuskoDLFailure.unavailable.isRetryable,
                     "\(name): network, unknown and (F14) login failures are worth retrying; unsupported, geo and removed are not")
        let refused = LuskoDLFailure.siteRefused.reason(browser: nil)
        suite.expect(refused == "The site refused to send the video (HTTP 403). This is not your connection. Try again later.",
                     "\(name): a 403 is worded as a refusal: \(refused)")
        suite.expect(LuskoDLFailure.jsRuntimeMissing.reason(browser: nil) == "Lusko could not run the check this site requires before it sends the video.",
                     "\(name): and a missing runtime says what could not run")
        suite.expect(LuskoDLFailure.siteRefused.isRetryable && LuskoDLFailure.jsRuntimeMissing.isRetryable, "\(name): both can be retried")
    }

    private static func testClassificationPrecedence(_ suite: TestSuite) {
        let name = "FailureTests.testSpecificReasonsBeatNetwork"
        // Real shapes: an unsupported site and a geo block both also say "Unable to download".
        let unsupported = "ERROR: Unsupported URL: https://x.example/y\nERROR: [generic] Unable to download webpage: HTTP Error 404"
        suite.expect(LuskoDLFailure.classify(stderr: unsupported) == .unsupportedURL, "\(name): unsupported beats network")
        let geo = "ERROR: [youtube] x: Unable to download webpage: This video is not available in your country"
        suite.expect(LuskoDLFailure.classify(stderr: geo) == .geoBlocked, "\(name): geo beats network")
        let login = "ERROR: [youtube] x: Unable to download API page: HTTP Error 403: Sign in to confirm your age"
        suite.expect(LuskoDLFailure.classify(stderr: login) == .loginRequired, "\(name): login beats network")
        let ffmpeg = "ERROR: Postprocessing: ffprobe and ffmpeg not found. Unable to download nothing"
        suite.expect(LuskoDLFailure.classify(stderr: ffmpeg) == .ffmpegMissing, "\(name): ffmpeg beats network")
    }

    private static func testClassificationErrorLines(_ suite: TestSuite) {
        let name = "FailureTests.testOnlyErrorLinesAreRead"
        let mixed = "WARNING: [youtube] Unable to download webpage: timed out\nERROR: [youtube] x: Video unavailable"
        suite.expect(LuskoDLFailure.classify(stderr: mixed) == .unavailable, "\(name): a network WARNING does not outrank the ERROR line")
        suite.expect(LuskoDLFailure.classify(stderr: "WARNING: ffmpeg not found\n") == .ffmpegMissing,
                     "\(name): with no ERROR line, the whole text is read")
    }

    private static func testReasons(_ suite: TestSuite) {
        let name = "FailureTests.testReasonsAreHumanAndLeakNothing"
        for failure in LuskoDLFailure.allCases {
            let reason = failure.reason
            suite.expect(!reason.isEmpty && reason.hasSuffix("."), "\(name): \(failure) has a sentence")
            suite.expect(!reason.contains("ERROR") && !reason.contains("http") && !reason.contains("yt-dlp") && !reason.contains("Traceback"),
                         "\(name): \(failure) does not quote raw tool output: \(reason)")
        }
        suite.expect(Set(LuskoDLFailure.allCases.map(\.reason)).count == LuskoDLFailure.allCases.count, "\(name): every reason is distinct")
        suite.expect(LuskoDLFailure.geoBlocked.reason == "This video is not available in your region.", "\(name): pinned wording")
        suite.expect(LuskoDLFailure.drmProtected.reason == "This is protected (DRM), so Lusko cannot download it."
                        && !LuskoDLFailure.drmProtected.isRetryable, "\(name): DRM is named, and no retry is offered")
    }

    // MARK: - Probe

    private static func testProbeParse(_ suite: TestSuite) {
        let name = "ProbeTests.testTypedMedia"
        let json = """
        {"id":"jNQXAC9IVRw","title":"Me at the zoo","duration":19,"thumbnail":"https://i.ytimg.com/vi/jNQXAC9IVRw/maxresdefault.jpg",
         "webpage_url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","uploader":"jawed",
         "formats":[
          {"format_id":"139","ext":"m4a","vcodec":"none","acodec":"mp4a.40.5","filesize":83114},
          {"format_id":"133","ext":"mp4","height":240,"width":426,"vcodec":"avc1.4d4015","acodec":"none","filesize":433081,"fps":30,"format_note":"240p"},
          {"format_id":"18","ext":"mp4","height":360,"width":640,"vcodec":"avc1.42001E","acodec":"mp4a.40.2","filesize_approx":1200000.5},
          {"format_id":"160","ext":"mp4","height":144,"vcodec":"avc1.4d400c","acodec":"none"},
          {"ext":"mp4","height":999}
         ]}
        """
        guard let media = try? LuskoDLProbeParser.parse(Data(json.utf8)) else { suite.expect(false, "\(name): should parse"); return }
        suite.expect(media.title == "Me at the zoo" && media.id == "jNQXAC9IVRw" && media.duration == 19, "\(name): header fields")
        suite.expect(media.thumbnail == "https://i.ytimg.com/vi/jNQXAC9IVRw/maxresdefault.jpg" && media.uploader == "jawed", "\(name): thumbnail and uploader")
        suite.expect(media.formats.map(\.id) == ["139", "133", "18", "160"], "\(name): the format with no id is dropped, order kept: got \(media.formats.map(\.id))")
        suite.expect(media.formats[0].isAudioOnly && media.formats[0].videoCodec == nil, "\(name): vcodec none means audio only")
        suite.expect(media.formats[1].hasVideo && !media.formats[1].hasAudio && media.formats[1].height == 240 && media.formats[1].fps == 30,
                     "\(name): video-only format")
        suite.expect(media.formats[2].fileSize == 1_200_000, "\(name): filesize_approx is the fallback size")
        suite.expect(media.formats[3].fileSize == nil, "\(name): a missing size is nil, not zero")
        suite.expect(media.availableHeights == [360, 240, 144], "\(name): heights tallest first, audio-only excluded: got \(media.availableHeights)")
        let playlist = #"{"entries":[{"title":"First","formats":[]},{"title":"Second","formats":[]}]}"#
        suite.expect((try? LuskoDLProbeParser.parse(Data(playlist.utf8)))?.title == "First", "\(name): a playlist answers with its first entry")
    }

    private static func testProbeMalformed(_ suite: TestSuite) {
        let name = "ProbeTests.testMalformedProbeOutputIsRefused"
        suite.expect((try? LuskoDLProbeParser.parse(Data("not json".utf8))) == nil, "\(name): not json")
        suite.expect((try? LuskoDLProbeParser.parse(Data("[1,2]".utf8))) == nil, "\(name): array")
        suite.expect((try? LuskoDLProbeParser.parse(Data("{\"formats\":[]}".utf8))) == nil, "\(name): no title")
        suite.expect((try? LuskoDLProbeParser.parse(Data("{\"title\":\"\"}".utf8))) == nil, "\(name): empty title")
        suite.expect((try? LuskoDLProbeParser.parse(Data("{\"title\":\"x\",\"formats\":[{\"format_id\":\"1\",\"height\":true,\"filesize\":\"big\"}]}".utf8)))?.formats.first?.height == nil,
                     "\(name): a boolean height is not a number")
    }

    // MARK: - Helper location, quit gate

    private static func testHelperLocation(_ suite: TestSuite) {
        let name = "HelperTests.testMissingToolsMeanUnavailable"
        let app = "/Applications/Lusko.app"
        let all: Set<String> = [app + "/Contents/Resources/Downloader/yt-dlp/yt-dlp_macos", app + "/Contents/Helpers/ffmpeg", app + "/Contents/Helpers/ffprobe"]
        suite.expect(LuskoDLHelperLocation.locate(bundlePath: app, isExecutable: { all.contains($0) })
                        == .available(LuskoDLHelpers(ytdlp: app + "/Contents/Resources/Downloader/yt-dlp/yt-dlp_macos", ffmpegDirectory: app + "/Contents/Helpers")),
                     "\(name): all three present")
        suite.expect(LuskoDLHelperLocation.locate(bundlePath: app, isExecutable: { _ in false })
                        == .missing(expected: app + "/Contents/Resources/Downloader/yt-dlp/yt-dlp_macos"), "\(name): nothing present names yt-dlp")
        let noFF = all.subtracting([app + "/Contents/Helpers/ffmpeg"])
        suite.expect(LuskoDLHelperLocation.locate(bundlePath: app, isExecutable: { noFF.contains($0) }) == .missing(expected: app + "/Contents/Helpers/ffmpeg"),
                     "\(name): yt-dlp without ffmpeg is still unavailable")
        let noProbe = all.subtracting([app + "/Contents/Helpers/ffprobe"])
        suite.expect(LuskoDLHelperLocation.locate(bundlePath: app, isExecutable: { noProbe.contains($0) }) == .missing(expected: app + "/Contents/Helpers/ffprobe"),
                     "\(name): and without ffprobe")
    }

    private static func job(_ state: LuskoDLJob.State, pid: Int32? = nil) -> LuskoDLJob {
        LuskoDLJob(id: UUID(), url: "https://example.com/v", options: LuskoDLOptions(destination: dest), state: state, title: nil,
                   thumbnail: nil, duration: nil, progress: nil, failure: nil, outputPath: nil,
                   addedAt: Date(timeIntervalSince1970: 1_700_000_000), childPID: pid)
    }

    private static func testQuitGate(_ suite: TestSuite) {
        let name = "QuitGateTests.testOnlyRunningJobsBlockQuit"
        suite.expect(LuskoDLQuitGate.running(in: [job(.queued), job(.paused), job(.done), job(.failed), job(.cancelled)]) == 0,
                     "\(name): queued, paused and finished jobs lose nothing on quit")
        suite.expect(LuskoDLQuitGate.running(in: [job(.probing), job(.downloading), job(.processing), job(.queued)]) == 3,
                     "\(name): probing, downloading and processing count")
        suite.expect(LuskoDLQuitGate.decide(running: 0) == .quitNow, "\(name): none -> quit now")
        suite.expect(LuskoDLQuitGate.decide(running: 2) == .confirm(running: 2), "\(name): some -> confirm")
        suite.expect(LuskoDLQuitGate.message(running: 1) == "1 download is still running. Quit anyway? It will continue the next time Lusko runs.",
                     "\(name): singular wording")
        suite.expect(LuskoDLQuitGate.message(running: 3) == "3 downloads are still running. Quit anyway? They will continue the next time Lusko runs.",
                     "\(name): plural wording")
    }

    // MARK: - Store

    private static func testStore(_ suite: TestSuite) {
        let name = "StoreTests.testRoundTripIsAtomicAndCorruptFilesAreKept"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/sub/queue.json"
        let store = LuskoDLFileStore(path: path)
        suite.expect(store.load().isEmpty, "\(name): a missing file is an empty queue")
        var a = job(.paused); a.title = "A"; a.progress = LuskoDLProgress(downloadedBytes: 5, totalBytes: 10, bytesPerSecond: 2, etaSeconds: 3, finished: false, filename: "x")
        var b = job(.failed); b.failure = .geoBlocked
        var c = job(.downloading, pid: 4242); c.options = LuskoDLOptions(destination: dest, mode: .maxHeight(720), rateLimit: 100)
        var d = job(.queued); d.options.mode = .audioOnly(.mp3); d.outputPath = "/x/y.mp3"
        store.save([a, b, c, d])
        suite.expect(store.load() == [a, b, c, d], "\(name): every field and every Mode case round-trips")
        let siblings = (try? FileManager.default.contentsOfDirectory(atPath: dir + "/sub")) ?? []
        suite.expect(siblings == ["queue.json"], "\(name): no temp file is left behind (atomic write): got \(siblings)")
        // Corrupt file: never overwritten, never crashes.
        try? "{ this is not json".write(toFile: path, atomically: true, encoding: .utf8)
        suite.expect(store.load().isEmpty, "\(name): corrupt file -> empty queue")
        let after = (try? FileManager.default.contentsOfDirectory(atPath: dir + "/sub")) ?? []
        suite.expect(after.count == 1 && after[0].hasPrefix("queue.json.corrupt-"), "\(name): the corrupt file is moved aside, kept for inspection: got \(after)")
        // A future version is also set aside rather than misread.
        try? #"{"version":99,"jobs":[]}"#.write(toFile: path, atomically: true, encoding: .utf8)
        suite.expect(store.load().isEmpty, "\(name): unknown version -> empty queue, file kept aside")
        suite.expect(LuskoDLPaths.queueFile(variant: .developer, home: "/Users/t") == "/Users/t/Library/Application Support/cloud.noet.lusko.dev/downloader/queue.json",
                     "\(name): developer build path")
        suite.expect(LuskoDLPaths.queueFile(variant: .release, home: "/Users/t") == "/Users/t/Library/Application Support/cloud.noet.lusko/downloader/queue.json",
                     "\(name): release build path")
    }

    // MARK: - Fake engine

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<LuskoDLDownloadOutcome, Never>?
        private var result: LuskoDLDownloadOutcome?
        func resolve(_ outcome: LuskoDLDownloadOutcome) {
            let waiting: CheckedContinuation<LuskoDLDownloadOutcome, Never>? = lock.withLock {
                if let c = continuation { continuation = nil; return c }
                if result == nil { result = outcome }
                return nil
            }
            waiting?.resume(returning: outcome)
        }
        func wait() async -> LuskoDLDownloadOutcome {
            await withCheckedContinuation { c in
                let ready: LuskoDLDownloadOutcome? = lock.withLock {
                    if let r = result { return r }
                    continuation = c
                    return nil
                }
                if let ready { c.resume(returning: ready) }
            }
        }
    }

    private final class FakeEngine: LuskoDLDownloading, @unchecked Sendable {
        struct Call { let url: String; let options: LuskoDLOptions; let gate: Gate; let onEvent: @Sendable (LuskoDLLine) -> Void }
        private let lock = NSLock()
        private var calls: [Call] = []
        private var activeNow = 0
        private(set) var peakActive = 0
        private(set) var cancelledCalls = 0
        /// Seconds a cancelled download takes to actually end (0 = immediately).
        var cancelDelay: TimeInterval = 0
        var probeOutcome: @Sendable (URL) -> LuskoDLProbeOutcome = { u in
            .media(LuskoDLMedia(id: "id", title: "Title of " + (u.host ?? ""), duration: 10, thumbnail: nil, pageURL: nil, uploader: nil, formats: []))
        }

        var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls.count }
        var active: Int { lock.lock(); defer { lock.unlock() }; return activeNow }
        func call(_ index: Int) -> Call? { lock.lock(); defer { lock.unlock() }; return index < calls.count ? calls[index] : nil }
        func urls() -> [String] { lock.lock(); defer { lock.unlock() }; return calls.map(\.url) }

        func probe(url: URL) async -> LuskoDLProbeOutcome { probeOutcome(url) }

        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            let gate = Gate()
            let n: Int = lock.withLock {
                calls.append(Call(url: url.absoluteString, options: options, gate: gate, onEvent: onEvent))
                activeNow += 1
                peakActive = max(peakActive, activeNow)
                return calls.count
            }
            onSpawn(Int32(9000 + n))
            let delay = cancelDelay
            let outcome = await withTaskCancellationHandler { await gate.wait() } onCancel: {
                // A real child takes a moment to die after SIGTERM. `cancelDelay` models that.
                if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay) { gate.resolve(.cancelled) } }
                else { gate.resolve(.cancelled) }
            }
            lock.withLock {
                activeNow -= 1
                if outcome == .cancelled { cancelledCalls += 1 }
            }
            return outcome
        }
    }

    private final class MemoryStore: LuskoDLStore, @unchecked Sendable {
        private let lock = NSLock()
        private var jobs: [LuskoDLJob]
        private(set) var saves = 0
        init(_ jobs: [LuskoDLJob] = []) { self.jobs = jobs }
        func load() -> [LuskoDLJob] { lock.lock(); defer { lock.unlock() }; return jobs }
        func save(_ jobs: [LuskoDLJob]) { lock.lock(); self.jobs = jobs; saves += 1; lock.unlock() }
        var current: [LuskoDLJob] { load() }
    }

    private static func states(_ queue: LuskoDLQueue) -> [LuskoDLJob.State] { blocking { await queue.snapshot().map(\.state) } }

    // MARK: - Queue

    private static func testQueueRuns(_ suite: TestSuite) {
        let name = "QueueTests.testJobRunsToDone"
        let engine = FakeEngine(), store = MemoryStore()
        let queue = LuskoDLQueue(engine: engine, store: store)
        let id = blocking { await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dest)) }
        guard case .success(let jobID) = id else { suite.expect(false, "\(name): add should succeed"); return }
        suite.expect(waitUntil { engine.callCount == 1 }, "\(name): the engine was asked to download")
        suite.expect(waitUntil { await queue.job(jobID)?.state == .downloading }, "\(name): probed, now downloading")
        suite.expect(blocking { await queue.job(jobID)?.title } == "Title of example.com", "\(name): the title from the probe is kept")
        engine.call(0)?.onEvent(.progress(LuskoDLProgress(downloadedBytes: 50, totalBytes: 100, bytesPerSecond: 10, etaSeconds: 5, finished: false, filename: nil)))
        suite.expect(waitUntil { await queue.job(jobID)?.progress?.downloadedBytes == 50 }, "\(name): progress reaches the job")
        engine.call(0)?.onEvent(.postprocess(name: "Merger", finished: false, path: nil))
        suite.expect(waitUntil { await queue.job(jobID)?.state == .processing }, "\(name): a started post-processor means processing")
        engine.call(0)?.gate.resolve(.finished(path: "/Users/tester/Movies/Lusko/x.mp4"))
        suite.expect(waitUntil { await queue.job(jobID)?.state == .done }, "\(name): finished -> done")
        let done = blocking { await queue.job(jobID) }
        suite.expect(done?.outputPath == "/Users/tester/Movies/Lusko/x.mp4" && done?.childPID == nil, "\(name): output kept, pid cleared: \(String(describing: done))")
        suite.expect(store.current.first?.state == .done, "\(name): the saved file says done too")
        suite.expect(engine.call(0)?.url == "https://example.com/v" && engine.call(0)?.options.destination == dest, "\(name): the engine got the validated URL and the options")
    }

    private static func testQueueConcurrency(_ suite: TestSuite) {
        let name = "QueueTests.testConcurrencyLimit"
        let engine = FakeEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore())
        for i in 1...4 { _ = blocking { await queue.add(urlText: "https://example.com/\(i)", options: LuskoDLOptions(destination: dest)) } }
        suite.expect(waitUntil { engine.callCount == 2 }, "\(name): two downloads start (the default limit)")
        Thread.sleep(forTimeInterval: 0.3)
        suite.expect(engine.callCount == 2 && engine.active == 2, "\(name): and a third does not: calls \(engine.callCount), active \(engine.active)")
        suite.expect(states(queue) == [.downloading, .downloading, .queued, .queued], "\(name): the rest wait in order: got \(states(queue))")
        engine.call(0)?.gate.resolve(.finished(path: nil))
        suite.expect(waitUntil { engine.callCount == 3 }, "\(name): when one ends the next in line starts")
        suite.expect(engine.urls() == ["https://example.com/1", "https://example.com/2", "https://example.com/3"], "\(name): first in, first out: \(engine.urls())")
        blocking { await queue.setMaxConcurrent(3) }
        suite.expect(waitUntil { engine.callCount == 4 }, "\(name): raising the limit starts the waiting job")
        suite.expect(engine.peakActive == 3, "\(name): never more than the limit at once: peak \(engine.peakActive)")
        blocking { await queue.shutdown() }
    }

    private static func testQueuePauseResume(_ suite: TestSuite) {
        let name = "QueueTests.testPauseStopsTheChildAndResumeContinues"
        let engine = FakeEngine(), store = MemoryStore()
        let queue = LuskoDLQueue(engine: engine, store: store)
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dest)) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { engine.callCount == 1 }, "\(name): started")
        blocking { await queue.pause(id) }
        suite.expect(blocking { await queue.job(id)?.state } == .paused, "\(name): paused immediately")
        suite.expect(waitUntil { engine.cancelledCalls == 1 && engine.active == 0 }, "\(name): the child was told to stop")
        suite.expect(waitUntil { states(queue) == [.paused] }, "\(name): and the job stays paused when the child's cancellation lands")
        blocking { await queue.resume(id) }
        suite.expect(waitUntil { engine.callCount == 2 }, "\(name): resume runs the engine again (yt-dlp --continue picks the .part up)")
        suite.expect(engine.call(1)?.options == engine.call(0)?.options && engine.call(1)?.url == engine.call(0)?.url, "\(name): same job, same options")
        suite.expect(engine.peakActive == 1, "\(name): never two children for one job: peak \(engine.peakActive)")
        engine.call(1)?.gate.resolve(.finished(path: "/x.mp4"))
        suite.expect(waitUntil { states(queue) == [.done] }, "\(name): finishes after the resume")
        // Pausing and resuming back to back must not start a second child while the first is dying.
        engine.cancelDelay = 0.4      // from here on, a stopped child needs 0.4 s to die
        let id2 = blocking { await queue.add(urlText: "https://example.com/w", options: LuskoDLOptions(destination: dest)) }
        guard case .success(let second) = id2 else { suite.expect(false, "\(name): add 2"); return }
        suite.expect(waitUntil { engine.callCount == 3 }, "\(name): second job started")
        blocking { await queue.pause(second); await queue.resume(second) }
        Thread.sleep(forTimeInterval: 0.15)
        suite.expect(engine.callCount == 3, "\(name): while the old child is still dying, no second one is started: calls \(engine.callCount)")
        suite.expect(waitUntil { engine.callCount == 4 }, "\(name): after the first child is gone, the resumed one starts")
        suite.expect(engine.peakActive == 1, "\(name): even a pause+resume race never overlaps children: peak \(engine.peakActive)")
        blocking { await queue.shutdown() }
    }

    private static func testQueueCancel(_ suite: TestSuite) {
        let name = "QueueTests.testCancelEndsCancelledNotFailed"
        let engine = FakeEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore())
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dest)) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { engine.callCount == 1 }, "\(name): started")
        blocking { await queue.cancel(id) }
        suite.expect(waitUntil { engine.cancelledCalls == 1 }, "\(name): child stopped")
        Thread.sleep(forTimeInterval: 0.2)
        let job = blocking { await queue.job(id) }
        suite.expect(job?.state == .cancelled && job?.failure == nil && job?.childPID == nil, "\(name): cancelled, no failure recorded, pid cleared: \(String(describing: job))")
        blocking { await queue.retry(id) }
        suite.expect(waitUntil { engine.callCount == 2 }, "\(name): a cancelled job can be retried")
        blocking { await queue.shutdown() }
    }

    private static func testQueueFailure(_ suite: TestSuite) {
        let name = "QueueTests.testFailureIsClassifiedAndRetryable"
        let engine = FakeEngine()
        let queue = LuskoDLQueue(engine: engine, store: MemoryStore())
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dest)) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { engine.callCount == 1 }, "\(name): started")
        engine.call(0)?.gate.resolve(.failed(.loginRequired))
        suite.expect(waitUntil { await queue.job(id)?.state == .failed }, "\(name): failed")
        suite.expect(blocking { await queue.job(id)?.failure } == .loginRequired, "\(name): with the classified reason")
        blocking { await queue.retry(id) }
        suite.expect(waitUntil { engine.callCount == 2 }, "\(name): retry runs again")
        suite.expect(blocking { await queue.job(id)?.failure } == nil, "\(name): and clears the old reason")
        engine.call(1)?.gate.resolve(.finished(path: nil))
        suite.expect(waitUntil { await queue.job(id)?.state == .done }, "\(name): second attempt succeeds")

        // A probe failure fails the job without ever starting a download.
        let probeFail = FakeEngine()
        probeFail.probeOutcome = { _ in .failed(.unsupportedURL) }
        let q2 = LuskoDLQueue(engine: probeFail, store: MemoryStore())
        guard case .success(let id2) = blocking({ await q2.add(urlText: "https://example.com/x", options: LuskoDLOptions(destination: dest)) }) else {
            suite.expect(false, "\(name): add 2"); return
        }
        suite.expect(waitUntil { await q2.job(id2)?.state == .failed }, "\(name): probe failure -> failed")
        suite.expect(blocking { await q2.job(id2)?.failure } == .unsupportedURL && probeFail.callCount == 0, "\(name): reason kept and nothing was downloaded")
    }

    private static func testQueueRejects(_ suite: TestSuite) {
        let name = "QueueTests.testRejectedURLsNeverEnterTheQueue"
        let engine = FakeEngine(), store = MemoryStore()
        let queue = LuskoDLQueue(engine: engine, store: store)
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "--exec=touch /tmp/pwn", "", "mixer://download?url=x"] {
            let result = blocking { await queue.add(urlText: bad, options: LuskoDLOptions(destination: dest)) }
            if case .success = result { suite.expect(false, "\(name): '\(bad)' must be refused") } else { suite.expect(true, "") }
        }
        Thread.sleep(forTimeInterval: 0.2)
        suite.expect(blocking { await queue.snapshot() }.isEmpty && engine.callCount == 0 && store.saves == 0,
                     "\(name): nothing queued, nothing run, nothing saved")
    }

    private static func testQueueRestore(_ suite: TestSuite) {
        let name = "QueueTests.testRestoreAfterCrashResumesInFlightJobs"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let live = dir + "/queue.json", crash = dir + "/after-kill9.json"
        let engine1 = FakeEngine()
        let queue1 = LuskoDLQueue(engine: engine1, store: LuskoDLFileStore(path: live))
        let options = LuskoDLOptions(destination: dest, mode: .maxHeight(720))
        var collected: [UUID] = []
        for i in 1...3 {
            if case .success(let id) = blocking({ await queue1.add(urlText: "https://example.com/\(i)", options: options) }) { collected.append(id) }
        }
        let ids = collected
        suite.expect(ids.count == 3, "\(name): three jobs added")
        suite.expect(waitUntil { engine1.callCount == 2 }, "\(name): two are downloading, one is queued")
        // The two concurrent jobs reach the engine in either order under load, so find job 1 and job 2 by URL.
        let firstCalls = engine1.urls()
        guard let call1 = firstCalls.firstIndex(of: "https://example.com/1"),
              let call2 = firstCalls.firstIndex(of: "https://example.com/2") else {
            suite.expect(false, "\(name): jobs 1 and 2 are the two running: \(firstCalls)"); return
        }
        let pid2 = Int32(9000 + call2 + 1)                                // FakeEngine reports 9000 + its call number
        engine1.call(call1)?.gate.resolve(.finished(path: "/done.mp4"))   // job 1 completes, job 3 starts
        suite.expect(waitUntil { engine1.callCount == 3 }, "\(name): job 3 started once job 1 finished")
        blocking { await queue1.pause(ids[2]) }                           // job 3 paused
        suite.expect(waitUntil { states(queue1) == [.done, .downloading, .paused] }, "\(name): the pre-crash picture is done / downloading / paused: \(states(queue1))")
        // pause() saves "paused" first and only later, when the cancelled task unwinds, clears the paused job's
        // pid. Copying in between captures a stale pid (9003) that the restore rightly reaps. Wait for the
        // settled file: the downloading job keeps its pid, the paused one has none.
        suite.expect(waitUntil { let disk = LuskoDLFileStore(path: live).load()
                                 return disk.map(\.state) == [.done, .downloading, .paused] && disk[1].childPID == pid2 && disk[2].childPID == nil },
                     "\(name): and it is on disk, with the paused job's pid cleared")
        // kill -9: nothing runs after this point in the dead process. Its file is all that survives.
        try? FileManager.default.copyItem(atPath: live, toPath: crash)
        blocking { await queue1.shutdown() }

        let reaped = ReapLog()
        let engine2 = FakeEngine()
        let queue2 = LuskoDLQueue(engine: engine2, store: LuskoDLFileStore(path: crash), reapOrphan: { reaped.add($0) })
        blocking { await queue2.restore() }
        suite.expect(waitUntil { engine2.callCount == 1 }, "\(name): the job that was downloading is run again")
        suite.expect(engine2.urls() == ["https://example.com/2"], "\(name): exactly that one - not the finished one, not the paused one: \(engine2.urls())")
        suite.expect(engine2.call(0)?.options == options, "\(name): with its original options (so --continue resumes the same file)")
        let restored = blocking { await queue2.snapshot() }
        suite.expect(restored.map(\.id) == ids, "\(name): all three jobs survived, in order")
        suite.expect(restored[0].state == .done && restored[0].outputPath == "/done.mp4", "\(name): done stays done with its file")
        suite.expect(restored[2].state == .paused, "\(name): paused stays paused: \(restored[2].state)")
        suite.expect(restored[1].title == "Title of example.com", "\(name): the probed title survived")
        suite.expect(reaped.pids == [pid2], "\(name): the dead Lusko's recorded child pid (\(pid2)) was handed to the reaper, once: \(reaped.pids)")
        suite.expect(LuskoDLFileStore(path: crash).load().allSatisfy { $0.state != .downloading || $0.childPID != pid2 } , "\(name): and the stale pid is not kept")
        engine2.call(0)?.gate.resolve(.finished(path: "/two.mp4"))
        suite.expect(waitUntil { await queue2.job(ids[1])?.state == .done }, "\(name): the resumed job completes")
        blocking { await queue2.resume(ids[2]) }
        suite.expect(waitUntil { engine2.callCount == 2 }, "\(name): and the paused one can still be resumed")
        blocking { await queue2.shutdown() }
    }

    private final class ReapLog: @unchecked Sendable {
        private let lock = NSLock(); private var list: [Int32] = []
        func add(_ pid: Int32) { lock.lock(); list.append(pid); lock.unlock() }
        var pids: [Int32] { lock.lock(); defer { lock.unlock() }; return list }
    }

    private static func testQueueShutdown(_ suite: TestSuite) {
        let name = "QueueTests.testShutdownKeepsStatesForTheNextLaunch"
        let engine = FakeEngine(), store = MemoryStore()
        let queue = LuskoDLQueue(engine: engine, store: store)
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dest)) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { engine.callCount == 1 }, "\(name): started")
        suite.expect(blocking { await queue.runningCount } == 1, "\(name): one running (what the quit gate counts)")
        blocking { await queue.shutdown() }
        suite.expect(waitUntil { engine.cancelledCalls == 1 }, "\(name): the child is stopped")
        Thread.sleep(forTimeInterval: 0.2)
        suite.expect(blocking { await queue.job(id)?.state } == .downloading, "\(name): but the job is NOT marked cancelled or failed")
        suite.expect(store.current.first?.state == .downloading, "\(name): the saved state still says in flight, so restore() resumes it")
        let next = FakeEngine()
        let queue2 = LuskoDLQueue(engine: next, store: store)
        blocking { await queue2.restore() }
        suite.expect(waitUntil { next.callCount == 1 }, "\(name): the next launch runs it again")
        blocking { await queue2.shutdown() }
    }

    // MARK: - Real processes

    private static func testProcessBasics(_ suite: TestSuite) {
        let name = "ProcessTests.testOutputExitCodeAndMinimalEnvironment"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let script = writeScript("""
        echo "line one"
        echo "secret=${LUSKO_DL_TEST_SECRET:-absent}"
        echo "path=$PATH"
        echo "to stderr" >&2
        echo "args=$#:$1:$2"
        read -t 1 input; echo "stdin=${input:-empty}"
        printf 'no newline at end'
        exit 3
        """, in: dir)
        setenv("LUSKO_DL_TEST_SECRET", "hunter2", 1)
        defer { unsetenv("LUSKO_DL_TEST_SECRET") }
        let lines = LineLog()
        let result = blocking {
            await LuskoDLProcessRunner.run(executable: script, arguments: ["a b", "--flag"], onStdoutLine: { lines.add($0) })
        }
        suite.expect(result.termination == .exited(3), "\(name): exit code 3 is reported: \(result.termination)")
        suite.expect(!result.succeeded && !result.cancelled, "\(name): not a success, not a cancel")
        suite.expect(lines.all.first == "line one" && lines.all.contains("no newline at end"),
                     "\(name): lines arrive in order, and a last line with no newline is not lost: \(lines.all)")
        suite.expect(lines.all.contains("secret=absent"), "\(name): the parent's environment is NOT inherited: \(lines.all)")
        suite.expect(lines.all.contains("path=/usr/bin:/bin"), "\(name): PATH is the system's")
        suite.expect(lines.all.contains("args=2:a b:--flag"),
                     "\(name): arguments are passed as an array, the space in 'a b' is not a split: \(lines.all)")
        suite.expect(lines.all.contains("stdin=empty"), "\(name): stdin is /dev/null")
        suite.expect(result.stderrTail == "to stderr\n", "\(name): stderr is captured separately: '\(result.stderrTail)'")
        let missing = blocking { await LuskoDLProcessRunner.run(executable: dir + "/nope", arguments: []) }
        if case .launchFailed = missing.termination { suite.expect(true, "") } else { suite.expect(false, "\(name): a missing executable is launchFailed: \(missing.termination)") }
        let captured = blocking { await LuskoDLProcessRunner.run(executable: "/bin/echo", arguments: ["{\"a\":1}"], captureStdout: true) }
        suite.expect(String(decoding: captured.stdout, as: UTF8.self) == "{\"a\":1}\n" && captured.succeeded, "\(name): captureStdout keeps the whole output")
    }

    private final class LineLog: @unchecked Sendable {
        private let lock = NSLock(); private var list: [String] = []
        func add(_ line: String) { lock.lock(); list.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
    }

    private static func readPID(_ path: String) -> Int32? {
        (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func testProcessTreeCancel(_ suite: TestSuite) {
        let name = "ProcessTests.testCancelKillsTheWholeProcessTree"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let leaderFile = dir + "/leader.pid", childFile = dir + "/child.pid"
        // The leader starts a grandchild (like yt-dlp starting ffmpeg) and waits for it.
        let script = writeScript("""
        echo "LUSKODL {\\"downloaded_bytes\\": 1}"
        sleep 300 &
        echo $! > "\(childFile)"
        echo $$ > "\(leaderFile)"
        wait
        """, in: dir)
        let handle = LuskoDLProcessHandle(grace: 1)
        let finished = Box<LuskoDLProcessResult>()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            finished.value = await LuskoDLProcessRunner.run(executable: script, arguments: [], handle: handle)
            done.signal()
        }
        suite.expect(waitUntil { readPID(childFile) != nil && readPID(leaderFile) != nil }, "\(name): leader and grandchild are running")
        guard let leader = readPID(leaderFile), let child = readPID(childFile) else { handle.cancel(); done.wait(); return }
        suite.expect(alive(leader) && alive(child), "\(name): both alive before cancel")
        handle.cancel()
        suite.expect(done.wait(timeout: .now() + 8) == .success, "\(name): the run returns after cancel")
        suite.expect(finished.value?.cancelled == true, "\(name): reported as cancelled")
        suite.expect(waitUntil(5) { !alive(leader) }, "\(name): the leader is dead")
        suite.expect(waitUntil(5) { !alive(child) }, "\(name): the GRANDCHILD is dead too - the whole tree, not just the process we started")
        if alive(child) { kill(child, SIGKILL) }

        // Cancelling the Swift Task is the same switch.
        let leaderFile2 = dir + "/leader2.pid", childFile2 = dir + "/child2.pid"
        let script2 = writeScript("""
        sleep 300 &
        echo $! > "\(childFile2)"
        echo $$ > "\(leaderFile2)"
        wait
        """, in: dir, name: "fake2")
        let task = Task.detached { await LuskoDLProcessRunner.run(executable: script2, arguments: []) }
        suite.expect(waitUntil { readPID(childFile2) != nil }, "\(name): second tree running")
        task.cancel()
        let second = blocking { await task.value }
        suite.expect(second.cancelled, "\(name): Task cancellation cancels the run")
        if let c = readPID(childFile2) {
            suite.expect(waitUntil(5) { !alive(c) }, "\(name): and kills its grandchild")
            if alive(c) { kill(c, SIGKILL) }
        }
    }

    private static func testProcessTimeout(_ suite: TestSuite) {
        let name = "ProcessTests.testTimeoutStopsTheChild"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let script = writeScript("sleep 300\n", in: dir)
        let started = Date()
        let result = blocking { await LuskoDLProcessRunner.run(executable: script, arguments: [], timeout: 0.5) }
        suite.expect(result.timedOut && !result.cancelled && !result.succeeded, "\(name): timed out, and is not reported as a user cancel")
        suite.expect(Date().timeIntervalSince(started) < 8, "\(name): it returned promptly")
    }

    private static func testOrphanReap(_ suite: TestSuite) {
        let name = "ProcessTests.testOrphanReapChecksTheExecutable"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let copy = dir + "/fake-yt-dlp"
        try? FileManager.default.copyItem(atPath: "/bin/sleep", toPath: copy)
        chmod(copy, 0o755)
        // A copy of an Apple platform binary run from a temp folder is SIGKILLed by macOS a moment after exec
        // (exit 137; this flaked 12-12 and 12-18 as "ended: signaled(9)"). Re-signing it ad hoc makes it ours.
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["-f", "-s", "-", copy]
        sign.standardError = FileHandle.nullDevice
        try? sign.run(); sign.waitUntilExit()
        suite.expect(sign.terminationStatus == 0, "\(name): the fake child is re-signed ad hoc")
        let pids = Box<Int32>()
        let ended = Box<String>()
        let handle = LuskoDLProcessHandle(grace: 1)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let result = await LuskoDLProcessRunner.run(executable: copy, arguments: ["300"], handle: handle, onSpawn: { pids.value = $0 })
            ended.value = "\(result.termination) stderr=\(result.stderrTail.prefix(200))"
            done.signal()
        }
        suite.expect(waitUntil { pids.value != nil }, "\(name): fake child started")
        guard let pid = pids.value else { handle.cancel(); return }
        suite.expect(!LuskoDLOrphan.reap(pid: pid, expectedExecutable: "/usr/bin/some-other-program"), "\(name): a pid whose executable is not ours is NOT signalled")
        // Half a second on, so a child macOS kills after exec fails here every time, not by timing luck.
        suite.expect(done.wait(timeout: .now() + 0.5) == .timedOut, "\(name): and it is still running (ended: \(ended.value ?? "not yet"))")
        suite.expect(!LuskoDLOrphan.reap(pid: 1, expectedExecutable: copy) && !LuskoDLOrphan.reap(pid: 0, expectedExecutable: copy)
                        && !LuskoDLOrphan.reap(pid: -5, expectedExecutable: copy), "\(name): pids 1, 0 and negatives are never signalled")
        suite.expect(LuskoDLOrphan.reap(pid: pid, expectedExecutable: copy), "\(name): our own executable at that pid is reaped")
        suite.expect(done.wait(timeout: .now() + 8) == .success, "\(name): the process ended")
        suite.expect(!LuskoDLOrphan.reap(pid: pid, expectedExecutable: copy), "\(name): a pid that no longer exists is a no-op")
    }

    // MARK: - Engine over a fake yt-dlp script

    private static func testEngineDownload(_ suite: TestSuite) {
        let name = "EngineTests.testDownloadRunsThePlannedArgvAndReportsTheFinalFile"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let argsFile = dir + "/args.txt"
        let script = writeScript("""
        printf '%s\\n' "$@" > "\(argsFile)"
        echo "[youtube] Extracting URL"
        echo 'LUSKODL {"status": "downloading", "downloaded_bytes": 10, "total_bytes": 100, "speed": 5.0, "eta": 18}'
        echo 'LUSKOPP {"p":"Merger","s":"started","f":"\(dir)/out/clip.mp4"}'
        echo 'LUSKOPP {"p":"MoveFiles","s":"finished","f":"\(dir)/out/clip.mp4"}'
        exit 0
        """, in: dir)
        let engine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: script, ffmpegDirectory: dir))
        let events = EventLog()
        let pidBox = Box<Int32>()
        let outcome = blocking {
            await engine.download(url: URL(string: "https://example.com/watch?v=--exec=x")!,
                                  options: LuskoDLOptions(destination: dir + "/out"),
                                  onSpawn: { pidBox.value = $0 }, onEvent: { events.add($0) })
        }
        suite.expect(outcome == .finished(path: dir + "/out/clip.mp4"), "\(name): finished with the file MoveFiles reported: \(outcome)")
        suite.expect(pidBox.value != nil && pidBox.value! > 1, "\(name): the pid is reported for crash recovery")
        suite.expect(events.all.count == 3, "\(name): three machine lines became events, the human line did not: \(events.all.count)")
        let args = ((try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
        suite.expect(args.suffix(2) == ["--", "https://example.com/watch?v=--exec=x"], "\(name): the process really received `-- URL` last: \(args.suffix(3))")
        suite.expect(args.contains("--continue") && args.contains("--restrict-filenames") && args.contains(dir), "\(name): and the planned flags")
        suite.expect(FileManager.default.fileExists(atPath: dir + "/out"), "\(name): the destination folder was created")
    }

    /// Probe, download, the Player and the updater's self-test each run a stub that records its argv.
    private static func testBundledJSRuntime(_ suite: TestSuite) {
        let name = "EngineTests.testEveryYouTubeCallGetsTheBundledJavaScriptRuntime"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = dir + "/My Lusko.app"
        try? FileManager.default.createDirectory(atPath: app + "/Contents/Helpers", withIntermediateDirectories: true)
        _ = writeScript("exit 0", in: app + "/Contents/Helpers", name: "qjs")
        _ = writeScript("exit 0", in: app + "/Contents/Helpers", name: "lusko-js")
        let argsFile = dir + "/args.txt"
        let script = writeScript("""
        if [ "$1" = "--version" ]; then echo 2026.12.12; exit 0; fi
        printf '%s\\n' "$@" > "\(argsFile)"
        echo '{"id":"a","title":"Clip","duration":3,"formats":[]}'
        """, in: dir, name: "engine")
        let want = ["--no-js-runtimes", "--js-runtimes", "quickjs:" + app + "/Contents/Helpers/lusko-js"]
        func recorded() -> [String] {
            let text = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(atPath: argsFile)
            return text.split(separator: "\n").map(String.init)
        }
        let url = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
        let helpers = LuskoDLHelpers(ytdlp: script, ffmpegDirectory: dir)
        let engine = LuskoDLEngine(helpers: helpers, bundlePath: app)

        _ = blocking { await engine.probe(url: url) }
        let probe = recorded()
        suite.expect(Array(probe.prefix(3)) == want, "\(name): probe: \(probe)")

        _ = blocking { await engine.download(url: url, options: LuskoDLOptions(destination: dir + "/out"),
                                             onSpawn: { _ in }, onEvent: { _ in }) }
        let download = recorded()
        suite.expect(Array(download.prefix(3)) == want && download.last == url.absoluteString, "\(name): download: \(download)")

        let player = LuskoPlayerYTDLPClient(executable: script, bundlePath: app)
        _ = blocking { try? await player.metadata(sourceURL: url.absoluteString) }
        let watched = recorded()
        suite.expect(Array(watched.prefix(3)) == want && watched.last == url.absoluteString, "\(name): player: \(watched)")

        var installer = LuskoDLEngineInstallerLive()
        installer.bundlePath = app
        _ = blocking { [installer] in
            await installer.selfTest(executable: URL(fileURLWithPath: script), expectedVersion: LuskoDLEngineVersion("2026.12.12")!)
        }
        let selfTest = recorded()
        suite.expect(Array(selfTest.prefix(3)) == want && selfTest.contains("-J"), "\(name): updater self-test: \(selfTest)")

        // Without the sandbox (or without qjs) no runtime is offered at all: qjs is never run bare.
        for present in ["/Contents/Helpers/qjs", "/Contents/Helpers/lusko-js", ""] {
            let got = LuskoDLHelpers.jsRuntimeArguments(bundlePath: app, isExecutable: { $0 == app + present })
            suite.expect(got == ["--no-js-runtimes"], "\(name): only '\(present)' present: \(got)")
        }
    }

    private final class EventLog: @unchecked Sendable {
        private let lock = NSLock(); private var list: [LuskoDLLine] = []
        func add(_ e: LuskoDLLine) { lock.lock(); list.append(e); lock.unlock() }
        var all: [LuskoDLLine] { lock.lock(); defer { lock.unlock() }; return list }
    }

    private static func testEngineProbeAndFailure(_ suite: TestSuite) {
        let name = "EngineTests.testProbeAndFailureClassification"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let argsFile = dir + "/args.txt"
        let ok = writeScript("""
        printf '%s\\n' "$@" > "\(argsFile)"
        echo '{"id":"a","title":"Clip","duration":3,"formats":[{"format_id":"18","ext":"mp4","height":360,"vcodec":"avc1","acodec":"mp4a"}]}'
        """, in: dir, name: "ok")
        let media = blocking { await LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: ok, ffmpegDirectory: dir)).probe(url: URL(string: "https://example.com/v")!) }
        if case .media(let m) = media { suite.expect(m.title == "Clip" && m.availableHeights == [360], "\(name): probe returns typed media") }
        else { suite.expect(false, "\(name): probe should succeed: \(media)") }
        let args = (try? String(contentsOfFile: argsFile, encoding: .utf8)) ?? ""
        suite.expect(args.contains("-J\n") && args.contains("--no-playlist\n") && args.hasSuffix("--\nhttps://example.com/v\n"), "\(name): the probe asked for -J --no-playlist: \(args)")

        let fail = writeScript("""
        echo "ERROR: Unsupported URL: https://example.com/page" >&2
        exit 1
        """, in: dir, name: "fail")
        let failEngine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: fail, ffmpegDirectory: dir))
        let probed = blocking { await failEngine.probe(url: URL(string: "https://example.com/page")!) }
        suite.expect(probed.failure == .unsupportedURL, "\(name): a failing probe is classified from stderr: \(probed)")
        let downloaded = blocking { await failEngine.download(url: URL(string: "https://example.com/page")!, options: LuskoDLOptions(destination: dir + "/o"), onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(downloaded.failure == .unsupportedURL, "\(name): and so is a failing download: \(downloaded)")

        let garbage = writeScript("echo 'this is not json'\n", in: dir, name: "garbage")
        let bad = blocking { await LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: garbage, ffmpegDirectory: dir)).probe(url: URL(string: "https://example.com/v")!) }
        suite.expect(bad.failure == .other, "\(name): unparseable probe output is a failure, not a crash")

        let hang = writeScript("sleep 300\n", in: dir, name: "hang")
        var slow = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: hang, ffmpegDirectory: dir)); slow.probeTimeout = 0.5
        let timedOut = blocking { [slow] in await slow.probe(url: URL(string: "https://example.com/v")!) }
        suite.expect(timedOut.failure == .network, "\(name): a probe that never answers fails as a network problem")

        let missing = blocking { await LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: dir + "/absent", ffmpegDirectory: dir)).probe(url: URL(string: "https://example.com/v")!) }
        suite.expect(missing.failure == .engineMissing, "\(name): a helper that cannot launch is engineMissing")
        suite.expect(blocking { await LuskoDLUnavailableEngine().probe(url: URL(string: "https://example.com/v")!) } == .failed(.engineMissing),
                     "\(name): the unavailable engine says so")
    }

    // MARK: - Crash recovery with a real child

    private static func testCrashRecoveryWithRealChild(_ suite: TestSuite) {
        let name = "RecoveryTests.testKilledLuskosChildIsReapedAndTheJobResumes"
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let runsFile = dir + "/runs.log"
        // Answers the probe, then "downloads" forever, leaving a grandchild behind like ffmpeg would.
        let script = writeScript("""
        case " $* " in *" -J "*) echo '{"title":"Zoo","formats":[]}'; exit 0;; esac
        echo "$$" >> "\(runsFile)"
        echo 'LUSKODL {"status": "downloading", "downloaded_bytes": 10, "total_bytes": 100}'
        sleep 300 &
        wait
        """, in: dir)
        let helpers = LuskoDLHelpers(ytdlp: script, ffmpegDirectory: dir)
        let live = dir + "/live.json", crash = dir + "/crash.json"
        let queue1 = LuskoDLQueue(engine: LuskoDLEngine(helpers: helpers, killGrace: 1), store: LuskoDLFileStore(path: live))
        guard case .success(let id) = blocking({ await queue1.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: dir + "/out")) }) else {
            suite.expect(false, "\(name): add"); return
        }
        suite.expect(waitUntil { let j = await queue1.job(id); return j?.childPID != nil && j?.progress != nil }, "\(name): the real child runs and its pid is recorded")
        guard let oldPID = blocking({ await queue1.job(id)?.childPID }) else { blocking { await queue1.shutdown() }; return }
        suite.expect(alive(oldPID), "\(name): the pre-crash child is alive")
        suite.expect(waitUntil { LuskoDLFileStore(path: live).load().first?.childPID == oldPID }, "\(name): and the pid is on disk")
        // kill -9 of Lusko: the file survives, the child is orphaned and keeps running.
        try? FileManager.default.copyItem(atPath: live, toPath: crash)
        suite.expect(alive(oldPID), "\(name): still running after the 'crash' (an orphan)")

        let queue2 = LuskoDLQueue(engine: LuskoDLEngine(helpers: helpers, killGrace: 1), store: LuskoDLFileStore(path: crash),
                                  reapOrphan: { _ = LuskoDLOrphan.reap(pid: $0, expectedExecutable: "/bin/bash") })
        blocking { await queue2.restore() }
        suite.expect(waitUntil(5) { !alive(oldPID) }, "\(name): relaunch killed the orphan before anything else ran")
        suite.expect(waitUntil { (await queue2.job(id)?.childPID).map { $0 != oldPID } ?? false }, "\(name): and the job resumed with a NEW child")
        // The new child appends its line a moment after its pid is recorded, so wait for it (a loaded host read 1, 12-12).
        _ = waitUntil(5) { ((try? String(contentsOfFile: runsFile, encoding: .utf8)) ?? "").split(separator: "\n").count >= 2 }
        let runs = ((try? String(contentsOfFile: runsFile, encoding: .utf8)) ?? "").split(separator: "\n")
        suite.expect(runs.count == 2, "\(name): the download script started twice in total (once before the crash, once after): \(runs.count)")
        blocking { await queue2.shutdown() }
        blocking { await queue1.shutdown() }
    }
}

// MARK: - D3: settings and surface model

extension LuskoDLTests {
    private static let home = "/Users/tester"

    private static func surfaceJob(_ state: LuskoDLJob.State, mode: LuskoDLOptions.Mode = .best, title: String? = "Me at the zoo",
                            url: String = "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                            progress: LuskoDLProgress? = nil, failure: LuskoDLFailure? = nil,
                            output: String? = nil, thumbnail: String? = nil) -> LuskoDLJob {
        LuskoDLJob(id: UUID(), url: url, options: LuskoDLOptions(destination: "/Users/tester/Movies", mode: mode),
                   state: state, title: title, thumbnail: thumbnail, duration: 19, progress: progress,
                   failure: failure, outputPath: output, addedAt: Date(timeIntervalSince1970: 0), childPID: nil)
    }

    private static func testSettingsRoundTrip(_ suite: TestSuite) {
        let name = "SettingsTests.testDefaultsAndRoundTrip"
        let empty = LuskoDLSettings(document: LuskoConfigDocument())
        suite.expect(empty.destination == "~/Downloads", "\(name): default folder is ~/Downloads: got \(empty.destination)")
        suite.expect(empty.format == .best, "\(name): default format is best")
        suite.expect(empty.options(home: home) == LuskoDLOptions(destination: "/Users/tester/Downloads", mode: .best),
                     "\(name): options resolve the folder against home")

        var settings = empty
        settings.destination = "/Volumes/Media/Videos"
        settings.format = .height720
        var document = LuskoConfigDocument(extras: ["cloudMount": .object(["version": .int(1)])])
        settings.store(into: &document)
        suite.expect(document.extras["downloader"] == .object(["version": .int(1), "destination": .string("/Volumes/Media/Videos"),
                                                               "format": .string("720")]),
                     "\(name): the section is written in this exact shape: got \(String(describing: document.extras["downloader"]))")
        suite.expect(document.extras["cloudMount"] == .object(["version": .int(1)]), "\(name): other sections are untouched")
        let back = LuskoDLSettings(document: document)
        suite.expect(back.destination == "/Volumes/Media/Videos" && back.format == .height720, "\(name): and reads back")
        suite.expect(back.options(home: home).mode == .maxHeight(720), "\(name): 720 plans as a 720p height cap")
    }

    private static func testSettingsGarbage(_ suite: TestSuite) {
        let name = "SettingsTests.testGarbageFallsBackAndUnknownKeysSurvive"
        let bad = LuskoDLSettings(json: .object(["destination": .string("relative/dir"), "format": .string("8k-hdr"),
                                                 "concurrency": .int(3)]))
        suite.expect(bad.destination == "~/Downloads", "\(name): a relative folder falls back: got \(bad.destination)")
        suite.expect(bad.format == .best, "\(name): an unknown format falls back to best")
        suite.expect(LuskoDLSettings(json: .object(["destination": .string("/")])).destination == "~/Downloads",
                     "\(name): the root folder is refused")
        suite.expect(LuskoDLSettings(json: .object(["destination": .int(4)])).destination == "~/Downloads",
                     "\(name): a number is not a folder")
        suite.expect(LuskoDLSettings(json: .string("nope")) == LuskoDLSettings(), "\(name): a non-object section reads as defaults")
        if case .object(let written) = bad.json() {
            suite.expect(written["concurrency"] == .int(3), "\(name): an unknown key is written back")
        } else {
            suite.expect(false, "\(name): json() is an object")
        }
    }

    private static func testSettingsNewerVersion(_ suite: TestSuite) {
        let name = "SettingsTests.testNewerVersionIsNeverRewritten"
        let original: LuskoJSONValue = .object(["version": .int(2), "destination": .string("~/Movies"), "format": .string("mp3")])
        var document = LuskoConfigDocument(extras: ["downloader": original])
        var settings = LuskoDLSettings(document: document)
        suite.expect(settings.isNewerVersion, "\(name): version 2 is newer")
        suite.expect(settings.destination == "~/Movies" && settings.format == .audioMP3, "\(name): but what it understands is used")
        settings.format = .best
        settings.store(into: &document)
        suite.expect(document.extras["downloader"] == original, "\(name): storing leaves a newer section byte-for-byte alone")
    }

    private static func testSettingsPaths(_ suite: TestSuite) {
        let name = "SettingsTests.testHomeRelativePaths"
        suite.expect(LuskoDLSettings.resolve("~/Downloads", home: home) == "/Users/tester/Downloads", "\(name): ~/ resolves")
        suite.expect(LuskoDLSettings.resolve("~", home: home) == "/Users/tester", "\(name): ~ is home")
        suite.expect(LuskoDLSettings.resolve("/Volumes/X", home: home) == "/Volumes/X", "\(name): absolute stays")
        suite.expect(LuskoDLSettings.storedForm(of: "/Users/tester/Movies/Lusko", home: home) == "~/Movies/Lusko",
                     "\(name): a folder in home is stored as ~/")
        suite.expect(LuskoDLSettings.storedForm(of: "/Users/testerb/Movies", home: home) == "/Users/testerb/Movies",
                     "\(name): a sibling whose name starts like home is NOT shortened")
        suite.expect(LuskoDLSettings.storedForm(of: "/Volumes/Media", home: home) == "/Volumes/Media", "\(name): outside home stays absolute")
        suite.expect(LuskoDLSettings.folderName("~/Movies/Lusko") == "Lusko", "\(name): folder name is the last component")
        suite.expect(LuskoDLSettings.folderName("~") == "Home", "\(name): home reads as Home")
        suite.expect(LuskoDLSettings.folderName("/Volumes/Media/") == "Media", "\(name): a trailing slash is ignored")
    }

    private static func testFormatChoices(_ suite: TestSuite) {
        let name = "SettingsTests.testFormatChoicesMapToPlannerModes"
        let expected: [(LuskoDLFormatChoice, LuskoDLOptions.Mode, String)] = [
            (.best, .best, "best"), (.height2160, .maxHeight(2160), "2160"), (.height1440, .maxHeight(1440), "1440"),
            (.height1080, .maxHeight(1080), "1080"), (.height720, .maxHeight(720), "720"), (.height480, .maxHeight(480), "480"),
            (.audioM4A, .audioOnly(.m4a), "m4a"), (.audioMP3, .audioOnly(.mp3), "mp3"), (.audioOpus, .audioOnly(.opus), "opus"),
        ]
        suite.expect(LuskoDLFormatChoice.allCases.count == 9, "\(name): nine choices (D5 added Opus): got \(LuskoDLFormatChoice.allCases.count)")
        for (choice, mode, stored) in expected {
            suite.expect(choice.mode == mode, "\(name): \(stored) plans as \(mode)")
            suite.expect(LuskoDLFormatChoice(storageValue: stored) == choice, "\(name): \(stored) reads back")
            suite.expect(LuskoDLFormatChoice(mode: mode) == choice, "\(name): a job with \(mode) shows as \(stored)")
            // Every choice must be one the planner accepts.
            let planned = try? LuskoDLPostProcess.downloadArguments(url: url("https://example.com/v"),
                                                                   options: LuskoDLOptions(destination: dest, mode: mode),
                                                                   ffmpegDirectory: ffmpegDir)
            suite.expect(planned != nil, "\(name): the planner accepts \(stored)")
        }
        suite.expect(LuskoDLFormatChoice(mode: .format("137")) == nil, "\(name): a probed format id is not a picker choice")
        suite.expect(LuskoDLFormatChoice.audioMP3.isAudioOnly && !LuskoDLFormatChoice.height720.isAudioOnly, "\(name): audio flag")
    }

    private static func testSurfaceRows(_ suite: TestSuite) {
        let name = "SurfaceTests.testTagsActionsAndDetailPerState"
        let moving = LuskoDLProgress(downloadedBytes: 42, totalBytes: 100, bytesPerSecond: 1_500_000, etaSeconds: 42,
                                     finished: false, filename: nil)
        typealias A = LuskoDLRowAction
        let cases: [(LuskoDLJob, String, LuskoCloudTone, [A], String?)] = [
            (surfaceJob(.queued), "Queued", .neutral, [.pause, .cancel], "Waiting for a free slot"),
            (surfaceJob(.probing, title: nil), "Starting", .progress, [.pause, .cancel], "Reading the page"),
            (surfaceJob(.downloading, progress: moving), "Downloading", .progress, [.pause, .cancel], "1.5 MB/s · 0:42 left"),
            (surfaceJob(.downloading), "Downloading", .progress, [.pause, .cancel], "Connecting"),
            (surfaceJob(.processing), "Finishing", .progress, [.pause, .cancel], "Merging video and audio"),
            (surfaceJob(.processing, mode: .audioOnly(.m4a)), "Finishing", .progress, [.pause, .cancel], "Extracting the audio"),
            (surfaceJob(.paused, progress: moving), "Paused", .caution, [.resume, .cancel], "Paused at 42%"),
            (surfaceJob(.paused), "Paused", .caution, [.resume, .cancel], "Paused"),
            (surfaceJob(.done, output: "/Users/tester/Movies/Me_at_the_zoo [jNQXAC9IVRw].mp4"), "Done", .positive, [.reveal, .remove], "Saved to Movies"),
            (surfaceJob(.done), "Done", .positive, [.remove], "Saved to Movies"),
            (surfaceJob(.cancelled), "Cancelled", .neutral, [.retry, .remove], nil),
        ]
        for (j, tag, tone, actions, detail) in cases {
            let row = LuskoDLSurface.row(for: j, home: home)
            suite.expect(row.tag == LuskoCloudTag(text: tag, tone: tone), "\(name): \(j.state) tag: got \(row.tag)")
            suite.expect(row.actions == actions, "\(name): \(j.state) actions: got \(row.actions)")
            suite.expect(row.detail == detail, "\(name): \(j.state) detail: got \(String(describing: row.detail))")
        }
        let downloading = LuskoDLSurface.row(for: surfaceJob(.downloading, progress: moving), home: home)
        suite.expect(downloading.showsProgress && downloading.fraction == 0.42 && downloading.percentText == "42%",
                     "\(name): downloading shows a 42% bar")
        let probing = LuskoDLSurface.row(for: surfaceJob(.probing), home: home)
        suite.expect(probing.showsProgress && probing.fraction == nil && probing.percentText == nil,
                     "\(name): probing is an indeterminate bar with no percent")
        let queued = LuskoDLSurface.row(for: surfaceJob(.queued), home: home)
        suite.expect(!queued.showsProgress, "\(name): queued draws no bar")
        let done = LuskoDLSurface.row(for: surfaceJob(.done, progress: moving, output: "/Users/tester/Movies/a.mp4"), home: home)
        suite.expect(!done.showsProgress && done.outputPath == "/Users/tester/Movies/a.mp4", "\(name): done has no bar and keeps the file for reveal")
        let nearlyDone = LuskoDLProgress(downloadedBytes: 999, totalBytes: 1000, bytesPerSecond: nil, etaSeconds: nil, finished: false, filename: nil)
        suite.expect(LuskoDLSurface.row(for: surfaceJob(.downloading, progress: nearlyDone), home: home).percentText == "99%",
                     "\(name): percent rounds down, so 99.9% never reads as 100%")
    }

    private static func testSurfaceFailure(_ suite: TestSuite) {
        let name = "SurfaceTests.testFailureReasonAndRetryOnlyWhenItCanHelp"
        let network = LuskoDLSurface.row(for: surfaceJob(.failed, failure: .network), home: home)
        suite.expect(network.tag == LuskoCloudTag(text: "Failed", tone: .critical), "\(name): failed is a red tag")
        suite.expect(network.detail == "The download could not reach the site. Check your connection and try again.",
                     "\(name): the reason is the person-facing text: got \(String(describing: network.detail))")
        suite.expect(network.detailTone == .critical, "\(name): in red")
        suite.expect(network.actions == [.retry, .remove], "\(name): a network failure can be retried")
        let login = LuskoDLSurface.row(for: surfaceJob(.failed, failure: .loginRequired), home: home)
        suite.expect(login.actions == [.retry, .remove], "\(name): F14, a login failure offers retry (after choosing a browser): got \(login.actions)")
        suite.expect(login.detail?.hasPrefix("This video needs you to be signed in. Choose a browser") == true, "\(name): login reason points at Settings: got \(String(describing: login.detail))")
        var braveJob = surfaceJob(.failed, failure: .cookiesUnreadable); braveJob.options.browser = .brave
        let brave = LuskoDLSurface.row(for: braveJob, home: home)
        suite.expect(brave.actions == [.grantAccess, .retry, .remove], "\(name): unreadable browser cookies offer Full Disk Access first: got \(brave.actions)")
        let noBrowser = LuskoDLSurface.row(for: surfaceJob(.failed, failure: .cookiesUnreadable), home: home)
        suite.expect(noBrowser.actions == [.retry, .remove], "\(name): no browser chosen, no Full Disk Access button: got \(noBrowser.actions)")
        let unknown = LuskoDLSurface.row(for: surfaceJob(.failed, failure: nil), home: home)
        suite.expect(unknown.detail == "The download failed." && unknown.actions == [.retry, .remove],
                     "\(name): a failure with no reason reads as the generic one")
    }

    private static func testPluginArguments(_ suite: TestSuite) {
        let name = "EngineTests.testPluginDirsOnlyWhenBundled"
        // The engine in use is usually the auto-updated one under Application Support; the plugins stay in the bundle.
        let dir = "/Applications/Lusko.app/Contents/Resources/Downloader/plugins"
        var asked: [String] = []
        let present = LuskoDLHelpers.pluginArguments(bundlePath: "/Applications/Lusko.app", exists: { asked.append($0); return true })
        suite.expect(present == ["--plugin-dirs", dir], "\(name): the app bundle's plugins folder: got \(present)")
        suite.expect(asked == [dir], "\(name): looks only there: got \(asked)")
        suite.expect(LuskoDLHelpers.pluginArguments(bundlePath: "/Applications/Lusko.app", exists: { _ in false }).isEmpty, "\(name): nothing when the folder is missing")
    }

    private static func testWebPageCheck(_ suite: TestSuite) {
        let name = "EngineTests.testWebPageIsNotAVideo"
        typealias W = LuskoDLWebPageCheck
        // The first bytes of the "Episode 25.mp4" 9now sent from outside Australia (2026-12-08).
        suite.expect(W.isWebPage(head: Data("<!DOCTYPE html><html lang=\"en\"><head><meta charSet=\"utf-8\"/>".utf8)), "\(name): 9now block page is a web page")
        suite.expect(W.isWebPage(head: Data("\u{FEFF}\n  <HTML><body>blocked</body>".utf8)), "\(name): BOM, whitespace, upper case")
        suite.expect(!W.isWebPage(head: Data([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])), "\(name): an mp4 ftyp header is not")
        suite.expect(!W.isWebPage(head: Data([0x47, 0x40, 0x00, 0x10])), "\(name): an MPEG-TS packet is not")
        suite.expect(!W.isWebPage(head: Data()), "\(name): empty is not")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("luskodl-webpage-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let page = dir.appendingPathComponent("Episode_25.mp4").path
        FileManager.default.createFile(atPath: page, contents: Data("<!DOCTYPE html><html></html>".utf8))
        suite.expect(W.isWebPage(path: page), "\(name): reads it from disk")
        suite.expect(!W.isWebPage(path: dir.appendingPathComponent("missing.mp4").path), "\(name): a missing file is not")
    }

    private static func testSurfaceTitle(_ suite: TestSuite) {
        let name = "SurfaceTests.testTitleFallsBackToTheLinkAndSourceLine"
        let untitled = LuskoDLSurface.row(for: surfaceJob(.queued, title: nil), home: home)
        suite.expect(untitled.title == "youtube.com/watch?v=jNQXAC9IVRw" && untitled.titleIsURL,
                     "\(name): no title shows the link without scheme or www: got \(untitled.title)")
        let blank = LuskoDLSurface.row(for: surfaceJob(.queued, title: "   "), home: home)
        suite.expect(blank.titleIsURL, "\(name): a blank title counts as none")
        let titled = LuskoDLSurface.row(for: surfaceJob(.downloading, mode: .maxHeight(1080)), home: home)
        suite.expect(titled.title == "Me at the zoo" && !titled.titleIsURL, "\(name): the probe's title wins")
        suite.expect(titled.source == "youtube.com · 1080p", "\(name): source line: got \(titled.source)")
        let audio = LuskoDLSurface.row(for: surfaceJob(.queued, mode: .audioOnly(.mp3), url: "https://vimeo.com/76979871"), home: home)
        suite.expect(audio.source == "vimeo.com · MP3 audio" && audio.isAudio, "\(name): audio source line: got \(audio.source)")
        let probed = LuskoDLSurface.row(for: surfaceJob(.queued, mode: .format("137")), home: home)
        suite.expect(probed.source == "youtube.com", "\(name): a probed format id adds no label: got \(probed.source)")
    }

    private static func testSurfaceThumbnail(_ suite: TestSuite) {
        let name = "SurfaceTests.testRemoteThumbnailsAreNeverFetched"
        let remote = LuskoDLSurface.row(for: surfaceJob(.done, thumbnail: "https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg"), home: home)
        suite.expect(remote.thumbnailFile == nil, "\(name): an https thumbnail is not drawn (spec §4.5, no network from Lusko)")
        let local = LuskoDLSurface.row(for: surfaceJob(.done, thumbnail: "file:///Users/tester/Movies/a.jpg"), home: home)
        suite.expect(local.thumbnailFile == "/Users/tester/Movies/a.jpg", "\(name): a local file is: got \(String(describing: local.thumbnailFile))")
        suite.expect(LuskoDLSurface.row(for: surfaceJob(.done, thumbnail: "/Users/tester/a.jpg"), home: home).thumbnailFile == nil,
                     "\(name): a bare path is not a file URL")
    }

    private static func testSurfacePage(_ suite: TestSuite) {
        let name = "SurfaceTests.testHeadlineEmptyAndEngineMissing"
        let empty = LuskoDLSurface.page(jobs: [], engineAvailable: true, home: home)
        suite.expect(empty.emptyMessage == "Nothing downloading. Paste a link to start." && empty.headline.isEmpty && empty.canAdd,
                     "\(name): empty is one plain line")
        let missing = LuskoDLSurface.page(jobs: [], engineAvailable: false, home: home)
        suite.expect(missing.availability == .engineMissing && !missing.canAdd && missing.emptyMessage == nil,
                     "\(name): no engine means no add and no 'paste a link' invitation")
        let mixed = [surfaceJob(.downloading), surfaceJob(.probing), surfaceJob(.queued), surfaceJob(.paused), surfaceJob(.failed, failure: .network),
                     surfaceJob(.done), surfaceJob(.cancelled)]
        let page = LuskoDLSurface.page(jobs: mixed, engineAvailable: true, home: home)
        suite.expect(page.headline == "2 downloading, 1 queued, 1 paused, 1 failed", "\(name): headline: got \(page.headline)")
        suite.expect(page.finishedCount == 3 && page.rows.count == 7 && page.emptyMessage == nil, "\(name): counts")
        suite.expect(LuskoDLSurface.headline([surfaceJob(.done)]) == "1 download finished", "\(name): only finished, singular")
        suite.expect(LuskoDLSurface.headline([surfaceJob(.done), surfaceJob(.done)]) == "2 downloads finished", "\(name): only finished, plural")
        suite.expect(LuskoDLSurface.headline([surfaceJob(.done), surfaceJob(.queued)]) == "1 queued", "\(name): finished is folded away when anything else is open")
    }

    private static func orderedJob(_ title: String, _ state: LuskoDLJob.State, at t: TimeInterval) -> LuskoDLJob {
        var j = surfaceJob(state, title: title)
        j.addedAt = Date(timeIntervalSince1970: t)
        return j
    }

    private static func testSurfaceOrder(_ suite: TestSuite) {
        let name = "SurfaceTests.testNewestFirstWithRunningJobsPinned"
        let jobs = [orderedJob("oldDone", .done, at: 10), orderedJob("midFailed", .failed, at: 20),
                    orderedJob("oldRunning", .downloading, at: 5), orderedJob("newDone", .done, at: 30),
                    orderedJob("newQueued", .queued, at: 40)]
        let titles = LuskoDLSurface.page(jobs: jobs, engineAvailable: true, home: home).rows.map(\.title)
        suite.expect(titles == ["oldRunning", "newQueued", "newDone", "midFailed", "oldDone"],
                     "\(name): running first, then newest first: got \(titles)")
        let tied = [orderedJob("first", .done, at: 1), orderedJob("second", .done, at: 1)]
        suite.expect(LuskoDLSurface.ordered(tied).map { $0.title ?? "" } == ["second", "first"], "\(name): equal times fall back to the later entry on top")
    }

    private static func testQueueClearFinished(_ suite: TestSuite) {
        let name = "QueueTests.testClearFinishedRemovesFinalJobsOnly"
        let file = NSTemporaryDirectory() + "lusko-dl-clear-\(UUID().uuidString).mp4"
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        defer { try? FileManager.default.removeItem(atPath: file) }
        var done = job(.done); done.outputPath = file
        let paused = job(.paused)
        let store = MemoryStore([done, job(.failed), job(.cancelled), paused, job(.downloading)])
        let queue = LuskoDLQueue(engine: FakeEngine(), store: store)
        blocking { await queue.restore() }
        let removed = blocking { await queue.clearFinished() }
        suite.expect(removed == 3, "\(name): done, failed and cancelled are removed: removed \(removed)")
        let left = blocking { await queue.snapshot() }
        suite.expect(left.count == 2 && left.contains { $0.id == paused.id } && !left.contains { $0.state.isFinal },
                     "\(name): paused and the in-flight job stay: \(left.map(\.state))")
        suite.expect(store.current.count == 2, "\(name): the saved file agrees: \(store.current.count)")
        suite.expect(FileManager.default.fileExists(atPath: file), "\(name): the downloaded file is untouched")
        suite.expect(blocking { await queue.clearFinished() } == 0, "\(name): nothing finished means nothing removed")
        blocking { await queue.shutdown() }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [Int] = []
        func add(_ n: Int) { lock.withLock { counts.append(n) } }
        var last: Int? { lock.withLock { counts.last } }
    }

    private static func testQueueRemoveNotifies(_ suite: TestSuite) {
        let name = "QueueTests.testRemoveNotifiesTheObserver"
        let finished = job(.done)
        let queue = LuskoDLQueue(engine: FakeEngine(), store: MemoryStore([finished, job(.failed)]))
        blocking { await queue.restore() }
        let seen = Seen()
        blocking { await queue.observe { seen.add($0.count) } }
        suite.expect(seen.last == 2, "\(name): observer starts with both jobs")
        blocking { await queue.remove(finished.id) }
        suite.expect(seen.last == 1, "\(name): removing a row tells the observer (the dead-button cause): last \(String(describing: seen.last))")
        _ = blocking { await queue.clearFinished() }
        suite.expect(seen.last == 0, "\(name): clearing tells the observer: last \(String(describing: seen.last))")
    }

    private static func testSurfaceAddMessage(_ suite: TestSuite) {
        let name = "SurfaceTests.testAddMessageShowsRejectionReasons"
        suite.expect(LuskoDLSurface.addMessage(for: "", submitted: false) == nil, "\(name): an empty field is not an error while typing")
        suite.expect(LuskoDLSurface.addMessage(for: "  ", submitted: true) == "Paste a link to a video page first.", "\(name): but is on Download")
        suite.expect(LuskoDLSurface.addMessage(for: "ftp://example.com/a", submitted: true) == "Only http and https links can be downloaded.",
                     "\(name): notHTTP reason")
        suite.expect(LuskoDLSurface.addMessage(for: "https://", submitted: true) == "That does not look like a valid link.",
                     "\(name): malformed reason")
        suite.expect(LuskoDLSurface.addMessage(for: "https://vimeo.com/76979871", submitted: true) == nil, "\(name): a good link has none")
    }

    // MARK: The Downloader window (transfer list, docs/design/apps)

    private static func testWindowGroups(_ suite: TestSuite) {
        let name = "SurfaceTests.testWindowGroupsFollowTheState"
        let expected: [LuskoDLJob.State: LuskoDLGroupKind] = [
            .probing: .downloading, .downloading: .downloading, .processing: .downloading,
            .queued: .waiting, .paused: .waiting, .failed: .needsYou, .done: .done, .cancelled: .done]
        for state in LuskoDLJob.State.allCases {
            suite.expect(LuskoDLGroupKind.of(state) == expected[state], "\(name): \(state) goes to \(String(describing: expected[state]))")
        }
        let jobs = [surfaceJob(.done, title: "Done one"), surfaceJob(.queued, title: "Queued one"),
                    surfaceJob(.downloading, title: "Moving one"), surfaceJob(.failed, failure: .geoBlocked),
                    surfaceJob(.paused, title: "Paused one")]
        let page = LuskoDLSurface.page(jobs: jobs, engineAvailable: true, home: home)
        suite.expect(page.groups.map(\.kind) == [.downloading, .waiting, .needsYou, .done],
                     "\(name): four groups in order, got \(page.groups.map(\.kind))")
        suite.expect(page.groups.flatMap(\.rows).count == page.rows.count, "\(name): every row is in exactly one group")
        let waiting = page.groups.first { $0.kind == .waiting }?.rows.map(\.title) ?? []
        suite.expect(waiting == page.rows.filter { $0.group == .waiting }.map(\.title), "\(name): a group keeps the list's order")
        let calm = LuskoDLSurface.page(jobs: [surfaceJob(.done)], engineAvailable: true, home: home)
        suite.expect(calm.groups.map(\.kind) == [.done], "\(name): empty groups are left out")
        suite.expect(LuskoDLSurface.page(jobs: [], engineAvailable: true, home: home).groups.isEmpty, "\(name): no jobs, no groups")
    }

    private static func testWindowFigures(_ suite: TestSuite) {
        let name = "SurfaceTests.testWindowSplitsTheFiguresAroundTheBar"
        let moving = LuskoDLProgress(downloadedBytes: 1_400_000_000, totalBytes: 2_200_000_000, bytesPerSecond: 9_800_000,
                                     etaSeconds: 82, finished: false)
        let row = LuskoDLSurface.row(for: surfaceJob(.downloading, progress: moving), home: home)
        suite.expect(row.amountLine == "1.4 of 2.2 GB · 63%", "\(name): amount left of the bar, got \(String(describing: row.amountLine))")
        suite.expect(row.rateLine == "9.8 MB/s · about 1 min left", "\(name): rate right of it, got \(String(describing: row.rateLine))")
        suite.expect(row.steps.isEmpty && row.stepIndex == nil, "\(name): figures, not steps, while bytes move")
        let small = LuskoDLProgress(downloadedBytes: 96_000_000, totalBytes: 430_000_000, bytesPerSecond: nil, etaSeconds: 30, finished: false)
        suite.expect(LuskoDLSurface.amountLine(small) == "96 of 430 MB · 22%", "\(name): got \(String(describing: LuskoDLSurface.amountLine(small)))")
        suite.expect(LuskoDLSurface.rateLine(small) == "under a minute left", "\(name): no speed yet")
        let mixed = LuskoDLProgress(downloadedBytes: 900_000_000, totalBytes: 2_200_000_000, bytesPerSecond: nil, etaSeconds: 4_000, finished: false)
        suite.expect(LuskoDLSurface.amountLine(mixed) == "900 MB of 2.2 GB · 40%", "\(name): units differ, both kept")
        suite.expect(LuskoDLSurface.rateLine(mixed) == "about 1 h 6 min left", "\(name): hours, got \(String(describing: LuskoDLSurface.rateLine(mixed)))")
        let unknown = LuskoDLProgress(downloadedBytes: 5_000_000, totalBytes: nil, bytesPerSecond: nil, etaSeconds: nil, finished: false)
        suite.expect(LuskoDLSurface.amountLine(unknown) == nil && LuskoDLSurface.rateLine(unknown) == nil, "\(name): nothing known, nothing shown")
        let paused = LuskoDLSurface.row(for: surfaceJob(.paused, progress: moving), home: home)
        suite.expect(paused.amountLine == nil && paused.rateLine == nil, "\(name): a paused row has no live figures")

        let probing = LuskoDLSurface.row(for: surfaceJob(.probing), home: home)
        suite.expect(probing.steps == ["Reading the page", "Downloading", "Merging video and audio", "Done"] && probing.stepIndex == 0,
                     "\(name): reading the page is step 1, got \(probing.steps)")
        let extracting = LuskoDLSurface.row(for: surfaceJob(.processing, mode: .audioOnly(.m4a)), home: home)
        suite.expect(extracting.steps[2] == "Extracting the audio" && extracting.stepIndex == 2, "\(name): audio is extracted at step 3")

        let fast = LuskoDLProgress(downloadedBytes: 1, totalBytes: 10, bytesPerSecond: 9_800_000, etaSeconds: nil, finished: false)
        let slow = LuskoDLProgress(downloadedBytes: 1, totalBytes: 10, bytesPerSecond: 4_400_000, etaSeconds: nil, finished: false)
        let busy = [surfaceJob(.downloading, progress: fast), surfaceJob(.downloading, progress: slow), surfaceJob(.paused, progress: fast)]
        suite.expect(LuskoDLSurface.totalSpeed(busy) == "14.2 MB/s", "\(name): running speeds add up, paused ones do not, got \(String(describing: LuskoDLSurface.totalSpeed(busy)))")
        suite.expect(LuskoDLSurface.totalSpeed([surfaceJob(.queued)]) == nil, "\(name): nothing moving, no speed")
    }

    private static func testWindowClipboardOffer(_ suite: TestSuite) {
        let name = "SurfaceTests.testWindowOffersAJustCopiedLinkOnce"
        let link = "https://www.youtube.com/watch?v=Q8x1abc"
        suite.expect(LuskoDLSurface.clipboardOffer(text: link, changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: "") == link,
                     "\(name): a copied link is offered")
        suite.expect(LuskoDLSurface.clipboardOffer(text: "  \(link)\n", changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: "") == link,
                     "\(name): surrounding space is ignored")
        suite.expect(LuskoDLSurface.clipboardOffer(text: link, changeCount: 4, dismissedChangeCount: 4, links: [], fieldText: "") == nil,
                     "\(name): not again once dismissed")
        suite.expect(LuskoDLSurface.clipboardOffer(text: link, changeCount: 5, dismissedChangeCount: 4, links: [], fieldText: "") == link,
                     "\(name): a new copy is offered again")
        suite.expect(LuskoDLSurface.clipboardOffer(text: link, changeCount: 4, dismissedChangeCount: nil, links: [link], fieldText: "") == nil,
                     "\(name): not when it is already in the list")
        suite.expect(LuskoDLSurface.clipboardOffer(text: link, changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: link) == nil,
                     "\(name): not when it is already in the field")
        suite.expect(LuskoDLSurface.clipboardOffer(text: "ftp://example.com/a", changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: "") == nil,
                     "\(name): not a link Lusko would refuse")
        suite.expect(LuskoDLSurface.clipboardOffer(text: "a shopping list", changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: "") == nil,
                     "\(name): not plain text")
        suite.expect(LuskoDLSurface.clipboardOffer(text: nil, changeCount: 4, dismissedChangeCount: nil, links: [], fieldText: "") == nil,
                     "\(name): not an empty pasteboard")
    }
}
