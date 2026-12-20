// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice D4: output profiles, extras, the ffprobe check, and the re-encode fallback
// (docs/lusko/WPI-DOWNLOADER.md section 9). Part of `./build.sh --test-suite=lusko-downloader`
// (LuskoDLTests.run calls LuskoDLProfileTests.run).
//
//   * argv golden files per profile (Tests/Fixtures/downloader-{mp4,m4a,mp4-extras}-argv.txt),
//     which Tests/LuskoDownloaderLiveTests.sh also runs against the real binaries;
//   * the ffprobe parser on REAL captured output (Tests/Fixtures/ffprobe-*.json, captured from
//     the staged ffprobe 9.0.2 on files made with the staged ffmpeg);
//   * hostile inputs, queue-file back-compat, and the engine against fake child scripts.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoDLProfileTests {
    static func run(_ suite: TestSuite) {
        suite.run("ProfileTests.testBestProfileKeepsTheDefaultArgv") { testBestUnchanged(suite) }
        suite.run("ProfileTests.testMp4CompatibleArgvMatchesGolden") { testGolden(suite, file: "downloader-mp4-argv.txt", options: { LuskoDLOptions(destination: "/D", profile: .mp4Compatible) }, name: "mp4") }
        suite.run("ProfileTests.testAudioOnlyArgvMatchesGolden") { testGolden(suite, file: "downloader-m4a-argv.txt", options: { LuskoDLOptions(destination: "/D", profile: .audioOnly(format: .m4a, quality: 0)) }, name: "m4a") }
        suite.run("ProfileTests.testExtrasArgvMatchesGolden") {
            testGolden(suite, file: "downloader-mp4-extras-argv.txt", options: {
                LuskoDLOptions(destination: "/D", profile: .mp4Compatible,
                               extras: LuskoDLExtras(subtitleLanguages: ["en", "fr"], embedThumbnail: true, embedMetadata: true, maxHeight: 1080))
            }, name: "extras")
        }
        suite.run("ProfileTests.testSubtitleOnlyArgvMatchesGolden") {
            testGolden(suite, file: "downloader-mp4-nosubs-argv.txt", options: {
                LuskoDLOptions(destination: "/D", profile: .mp4Compatible, extras: LuskoDLExtras(subtitleLanguages: ["tlh"]))
            }, name: "subs")
        }
        suite.run("ProfileTests.testAudioFormatsQualityAndEmbeds") { testAudioVariants(suite) }
        suite.run("ProfileTests.testHeightCapsCombineToTheTighterOne") { testHeightCaps(suite) }
        suite.run("ProfileTests.testHostileLanguagesHeightsAndQualitiesAreRefused") { testHostile(suite) }
        suite.run("ProfileTests.testLanguageCodeShapes") { testLanguageCodes(suite) }
        suite.run("ProfileTests.testQueueFilesFromBeforeD4StillLoad") { testBackCompat(suite) }
        suite.run("ProbeReportTests.testRealFfprobeOutputParses") { testParser(suite) }
        suite.run("ProbeReportTests.testMalformedOutputIsRefused") { testParserMalformed(suite) }
        suite.run("ProbeReportTests.testProfilesAreJudgedOnTheRealFiles") { testEvaluate(suite) }
        suite.run("ProbeReportTests.testReencodeHelpers") { testReencodeHelpers(suite) }
        suite.run("EngineProfileTests.testCompliantFileIsNeverReencoded") { testEngineCompliant(suite) }
        suite.run("EngineProfileTests.testNonCompliantFileIsReencodedThenVerified") { testEngineReencodes(suite) }
        suite.run("EngineProfileTests.testUnmetProfileFailsWithTheReason") { testEngineUnmet(suite) }
        suite.run("EngineProfileTests.testAudioOnlyWithVideoIsRejectedWithoutReencode") { testEngineAudioWithVideo(suite) }
        suite.run("EngineProfileTests.testBestRecordsTheResultAndNeverFails") { testEngineBest(suite) }
        suite.run("QueueProfileTests.testUnmetOutcomeFailsTheJobAndKeepsTheFinding") { testQueueUnmet(suite) }
        suite.run("QueueProfileTests.testVerifiedResultIsStoredAndRetryClearsIt") { testQueueVerified(suite) }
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

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    private static let videoURL = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!

    private static func fixtureData(_ name: String) -> Data? { try? Data(contentsOf: fixtures.appendingPathComponent(name)) }

    private static func argv(_ options: LuskoDLOptions) throws -> [String] {
        try LuskoDLPostProcess.downloadArguments(url: videoURL, options: options, ffmpegDirectory: "/F")
    }

    private static func tempDirectory() -> String {
        let path = NSTemporaryDirectory() + "luskodl-profile-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    // MARK: - Planner

    private static func goldenLines(_ file: String) -> [String]? {
        guard let text = try? String(contentsOf: fixtures.appendingPathComponent(file), encoding: .utf8) else { return nil }
        return text.split(separator: "\n", omittingEmptySubsequences: true).map { line -> String in
            switch line {
            case "__FFMPEG__": return "/F"
            case "__DEST__":   return "/D"
            case "__URL__":    return "https://www.youtube.com/watch?v=jNQXAC9IVRw"
            default:           return String(line)
            }
        }
    }

    private static func testBestUnchanged(_ suite: TestSuite) {
        let name = "ProfileTests.testBestProfileKeepsTheDefaultArgv"
        guard let expected = goldenLines("downloader-default-argv.txt") else { suite.expect(false, "\(name): golden unreadable"); return }
        suite.expect(expected.count > 10, "\(name): golden loaded (\(expected.count))")
        let implicit = try? argv(LuskoDLOptions(destination: "/D"))
        let explicit = try? argv(LuskoDLOptions(destination: "/D", profile: .best, extras: LuskoDLExtras()))
        suite.expect(implicit == expected, "\(name): default options still emit the D1 golden argv: \(String(describing: implicit))")
        suite.expect(explicit == expected, "\(name): an explicit .best with empty extras emits it too: \(String(describing: explicit))")
        // The legacy modes keep working under .best.
        let legacy = try? argv(LuskoDLOptions(destination: "/D", mode: .maxHeight(720), preferCompatible: false))
        suite.expect(legacy.map { Array($0[16...19]) } == ["-f", "bv*[height<=720]+ba/b[height<=720]", "--merge-output-format", "mp4"],
                     "\(name): legacy maxHeight without compat sorting: \(String(describing: legacy))")
    }

    private static func testGolden(_ suite: TestSuite, file: String, options: () -> LuskoDLOptions, name label: String) {
        let name = "ProfileTests.golden(\(label))"
        guard let expected = goldenLines(file) else { suite.expect(false, "\(name): cannot read \(file)"); return }
        suite.expect(expected.count > 16, "\(name): golden loaded (\(expected.count) lines)")
        let actual = try? argv(options())
        suite.expect(actual == expected, "\(name): planner differs from \(file).\n actual:   \(String(describing: actual))\n expected: \(expected)")
        suite.expect(actual?.suffix(2).first == "--" && actual?.last == "https://www.youtube.com/watch?v=jNQXAC9IVRw", "\(name): URL last, after `--`")
    }

    private static func testAudioVariants(_ suite: TestSuite) {
        let name = "ProfileTests.testAudioFormatsQualityAndEmbeds"
        let mp3 = try? argv(LuskoDLOptions(destination: "/D", profile: .audioOnly(format: .mp3, quality: 5)))
        suite.expect(mp3.map { Array($0[16...22]) } == ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "5"], "\(name): mp3 q5: \(String(describing: mp3))")
        let opus = try? argv(LuskoDLOptions(destination: "/D", profile: .audioOnly(format: .opus, quality: 10)))
        suite.expect(opus.map { Array($0[20...22]) } == ["opus", "--audio-quality", "10"], "\(name): opus q10: \(String(describing: opus))")
        let embeds = try? argv(LuskoDLOptions(destination: "/D", profile: .audioOnly(format: .m4a, quality: 0),
                                              extras: LuskoDLExtras(subtitleLanguages: ["en"], embedThumbnail: true, embedMetadata: true, maxHeight: 480)))
        suite.expect(embeds.map { Array($0[16...]) } == ["-f", "ba/b", "-x", "--audio-format", "m4a", "--audio-quality", "0",
                                                          "--convert-thumbnails", "jpg", "--embed-thumbnail", "--embed-metadata", "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"],
                     "\(name): audio embeds thumbnail+metadata, never subtitles or a height cap: \(String(describing: embeds))")
        // The legacy audio mode still works and now also takes the extras.
        let legacy = try? argv(LuskoDLOptions(destination: "/D", mode: .audioOnly(.mp3), extras: LuskoDLExtras(embedMetadata: true)))
        suite.expect(legacy.map { Array($0[16...]) } == ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "0", "--embed-metadata", "--", "https://www.youtube.com/watch?v=jNQXAC9IVRw"],
                     "\(name): legacy audio mode: \(String(describing: legacy))")
        // Subtitles off by default for video: nothing about subs in argv.
        let plain = (try? argv(LuskoDLOptions(destination: "/D", profile: .mp4Compatible))) ?? []
        suite.expect(!plain.contains("--write-subs") && !plain.contains("--embed-subs") && !plain.contains("--embed-thumbnail") && !plain.contains("--embed-metadata"),
                     "\(name): extras are off unless asked for")
    }

    private static func testHeightCaps(_ suite: TestSuite) {
        let name = "ProfileTests.testHeightCapsCombineToTheTighterOne"
        let a = try? argv(LuskoDLOptions(destination: "/D", mode: .maxHeight(1080), profile: .mp4Compatible, extras: LuskoDLExtras(maxHeight: 720)))
        suite.expect(a?.contains("bv*[height<=720]+ba/b[height<=720]") == true, "\(name): extras 720 beats mode 1080: \(String(describing: a))")
        let b = try? argv(LuskoDLOptions(destination: "/D", mode: .maxHeight(480), extras: LuskoDLExtras(maxHeight: 1080)))
        suite.expect(b?.contains("bv*[height<=480]+ba/b[height<=480]") == true, "\(name): mode 480 beats extras 1080: \(String(describing: b))")
        let c = try? argv(LuskoDLOptions(destination: "/D", mode: .format("137"), profile: .mp4Compatible))
        suite.expect(c.map { Array($0[16...22]) } == ["-f", "137+ba/137", "-S", "vcodec:h264,acodec:aac,res,ext:mp4:m4a", "--merge-output-format", "mp4", "--"],
                     "\(name): a chosen format id still gets the compat sort: \(String(describing: c))")
    }

    private static func testHostile(_ suite: TestSuite) {
        let name = "ProfileTests.testHostileLanguagesHeightsAndQualitiesAreRefused"
        let hostileLanguages = ["en,--exec=x", "--exec=x", "-x", "en;rm -rf /", "en --exec", "", "e", "english", "en.*", "en\n--exec=x", "en,fr", "-en", "en-", "en--US", "pt-BR-x-y-z", "$(id)", "../x", "en/../.."]
        for bad in hostileLanguages {
            do {
                let args = try argv(LuskoDLOptions(destination: "/D", profile: .mp4Compatible, extras: LuskoDLExtras(subtitleLanguages: ["en", bad])))
                suite.expect(false, "\(name): language `\(bad)` must be refused, got \(args)")
            } catch { suite.expect((error as? LuskoDLPlanError) == .badLanguage, "\(name): language `\(bad)` refused as badLanguage, got \(error)") }
        }
        do {
            _ = try argv(LuskoDLOptions(destination: "/D", extras: LuskoDLExtras(subtitleLanguages: Array(repeating: "en", count: 9))))
            suite.expect(false, "\(name): nine languages must be refused")
        } catch { suite.expect((error as? LuskoDLPlanError) == .badLanguage, "\(name): nine languages refused") }
        for height in [-1, 0, 8641, 99999, Int.max, Int.min] {
            for options in [LuskoDLOptions(destination: "/D", extras: LuskoDLExtras(maxHeight: height)),
                            LuskoDLOptions(destination: "/D", profile: .mp4Compatible, extras: LuskoDLExtras(maxHeight: height)),
                            LuskoDLOptions(destination: "/D", mode: .maxHeight(height), profile: .mp4Compatible)] {
                do { _ = try argv(options); suite.expect(false, "\(name): height \(height) must be refused") }
                catch { suite.expect((error as? LuskoDLPlanError) == .badFormat, "\(name): height \(height) refused as badFormat, got \(error)") }
            }
        }
        for quality in [-1, 11, 99, Int.max, Int.min] {
            do { _ = try argv(LuskoDLOptions(destination: "/D", profile: .audioOnly(format: .m4a, quality: quality))); suite.expect(false, "\(name): quality \(quality) must be refused") }
            catch { suite.expect((error as? LuskoDLPlanError) == .badFormat, "\(name): quality \(quality) refused as badFormat, got \(error)") }
        }
        // Accepted extremes still produce exactly one value each, and a good language list is the only free text in argv.
        let ok = try? argv(LuskoDLOptions(destination: "/D", extras: LuskoDLExtras(subtitleLanguages: ["en", "pt-BR", "zh-Hans", "es-419"], maxHeight: 8640)))
        suite.expect(ok?.contains("en,pt-BR,zh-Hans,es-419") == true && ok?.contains("bv*[height<=8640]+ba/b[height<=8640]") == true, "\(name): boundary values are accepted: \(String(describing: ok))")
        let args = (try? argv(LuskoDLOptions(destination: "/D", extras: LuskoDLExtras(subtitleLanguages: ["en"])))) ?? []
        suite.expect(args.contains("en"), "\(name): the good path is reachable (guards the refusals above from vacuity)")
    }

    private static func testLanguageCodes(_ suite: TestSuite) {
        let name = "ProfileTests.testLanguageCodeShapes"
        for good in ["en", "fr", "pt-BR", "zh-Hans", "es-419", "fil", "sr-Latn-RS", "EN"] {
            suite.expect(LuskoDLExtras.isSafeLanguageCode(good), "\(name): `\(good)` is a valid language code")
        }
        for bad in ["", "e", "english", "en,fr", "en-", "-en", "en.*", "en us", "en_US", "e1", "123", "en-US-x-yy", "en-toolongsubtag"] {
            suite.expect(!LuskoDLExtras.isSafeLanguageCode(bad), "\(name): `\(bad)` is refused")
        }
    }

    private static func testBackCompat(_ suite: TestSuite) {
        let name = "ProfileTests.testQueueFilesFromBeforeD4StillLoad"
        // A queue.json exactly as D2 wrote it: options without profile/extras, job without verified.
        let id = "11111111-2222-3333-4444-555555555555"
        let old = """
        {"version":1,"jobs":[{"id":"\(id)","url":"https://example.com/v","state":"done","title":"T","outputPath":"/x/y.mp4","addedAt":1760000000,
        "options":{"destination":"/Users/t/Movies","mode":{"maxHeight":{"_0":720}},"preferCompatible":true,"playlist":false,"rateLimit":500}}]}
        """
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/queue.json"
        try? old.write(toFile: path, atomically: true, encoding: .utf8)
        let loaded = LuskoDLFileStore(path: path).load()
        suite.expect(loaded.count == 1, "\(name): the old file decodes (\(loaded.count) jobs) and is not set aside")
        suite.expect(((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []) == ["queue.json"], "\(name): nothing was moved aside")
        if let job = loaded.first {
            suite.expect(job.options.profile == .best && job.options.extras == LuskoDLExtras(), "\(name): old options decode as .best with no extras")
            suite.expect(job.options.mode == .maxHeight(720) && job.options.rateLimit == 500, "\(name): old fields survive")
            suite.expect(job.verified == nil && job.state == .done && job.outputPath == "/x/y.mp4", "\(name): no verification yet, rest intact")
        }
        // New data round-trips, every case.
        guard var a = loaded.first else { return }
        a.options.profile = .audioOnly(format: .opus, quality: 3)
        a.options.extras = LuskoDLExtras(subtitleLanguages: ["en", "pt-BR"], embedThumbnail: true, embedMetadata: true, maxHeight: 1080)
        a.verified = LuskoDLVerifiedResult(container: "mov,mp4,m4a,3gp,3g2,mj2", videoCodec: "h264", audioCodec: "aac", width: 64, height: 64,
                                           duration: 1.5, sizeBytes: 12345, reencoded: true, unmet: [.audioNotAAC, .wrongContainer])
        var b = a; b.options.profile = .mp4Compatible; b.verified = nil
        var c = a; c.options.profile = .best
        let store = LuskoDLFileStore(path: dir + "/new.json")
        store.save([a, b, c])
        suite.expect(store.load() == [a, b, c], "\(name): profile, extras and verified round-trip")
        // And a partial extras object (a future writer that omits keys) decodes with defaults.
        let partial = try? JSONDecoder().decode(LuskoDLExtras.self, from: Data(#"{"embedMetadata":true}"#.utf8))
        suite.expect(partial == LuskoDLExtras(embedMetadata: true), "\(name): missing extras keys take their defaults")
    }

    // MARK: - ffprobe parser and evaluation

    private static func report(_ file: String) -> LuskoDLProbeReport? {
        fixtureData("ffprobe-\(file).json").flatMap { try? LuskoDLProbeReport.parse($0) }
    }

    private static func testParser(_ suite: TestSuite) {
        let name = "ProbeReportTests.testRealFfprobeOutputParses"
        guard let h264 = report("h264aac.mp4") else { suite.expect(false, "\(name): h264aac.mp4 fixture did not parse"); return }
        suite.expect(h264.containers == ["mov", "mp4", "m4a", "3gp", "3g2", "mj2"], "\(name): container names: \(h264.containers)")
        suite.expect(h264.videoStreams.map(\.codec) == ["h264"] && h264.audioStreams.map(\.codec) == ["aac"], "\(name): h264 + aac")
        suite.expect(h264.videoStreams.first?.width == 64 && h264.videoStreams.first?.height == 64, "\(name): dimensions")
        suite.expect(h264.duration == 1.0 && h264.sizeBytes == 12557, "\(name): duration and size parsed from ffprobe's strings: \(String(describing: h264.duration)) \(String(describing: h264.sizeBytes))")
        guard let web = report("vp9opus.webm") else { suite.expect(false, "\(name): webm fixture did not parse"); return }
        suite.expect(web.containers == ["matroska", "webm"] && web.videoStreams.first?.codec == "vp9" && web.audioStreams.first?.codec == "opus", "\(name): vp9 + opus in matroska/webm")
        suite.expect(web.duration == 1.008 && web.sizeBytes == 12849, "\(name): webm duration/size")
        guard let cover = report("cover.m4a") else { suite.expect(false, "\(name): cover.m4a fixture did not parse"); return }
        suite.expect(cover.streams.count == 2 && cover.streams[1].type == "video" && cover.streams[1].codec == "png" && cover.streams[1].attachedPicture, "\(name): cover art is a png video stream flagged attached_pic")
        suite.expect(cover.videoStreams.isEmpty && cover.audioStreams.count == 1, "\(name): cover art is NOT counted as video")
        suite.expect(report("a.mp3")?.containers == ["mp3"] && report("a.opus")?.containers == ["ogg"], "\(name): mp3 and opus container names")
        suite.expect(report("a.opus")?.duration == 1.0065 && report("a.mp3")?.sizeBytes == 8585, "\(name): audio durations/sizes")
    }

    private static func testParserMalformed(_ suite: TestSuite) {
        let name = "ProbeReportTests.testMalformedOutputIsRefused"
        func parseError(_ text: String) -> LuskoDLProbeReport.ParseError? {
            do { _ = try LuskoDLProbeReport.parse(Data(text.utf8)); return nil } catch { return error as? LuskoDLProbeReport.ParseError }
        }
        suite.expect(parseError("not json") == .notJSON, "\(name): garbage")
        suite.expect(parseError("[1,2]") == .notAnObject, "\(name): array")
        suite.expect(parseError("{}") == .noStreams, "\(name): no streams key")
        suite.expect(parseError(#"{"streams":[]}"#) == .noStreams, "\(name): empty streams")
        suite.expect(parseError(#"{"streams":[{"codec_type":"audio","codec_name":"AAC"}]}"#) == nil, "\(name): a minimal stream parses (and this case is reachable)")
        let minimal = try? LuskoDLProbeReport.parse(Data(#"{"streams":[{"codec_type":"audio","codec_name":"AAC"}]}"#.utf8))
        suite.expect(minimal?.audioStreams.first?.codec == "aac" && minimal?.duration == nil && minimal?.sizeBytes == nil, "\(name): codec names are lowercased, missing format is nil")
    }

    private static func testEvaluate(_ suite: TestSuite) {
        let name = "ProbeReportTests.testProfilesAreJudgedOnTheRealFiles"
        typealias U = LuskoDLVerifiedResult.Unmet
        func judge(_ file: String, _ profile: LuskoDLOutputProfile, ext: String) -> [U]? {
            report(file).map { LuskoDLVerifiedResult.evaluate(profile: profile, report: $0, fileExtension: ext).unmet }
        }
        suite.expect(judge("h264aac.mp4", .mp4Compatible, ext: "mp4") == [], "\(name): h264+aac mp4 is compatible")
        suite.expect(judge("vp9opus.webm", .mp4Compatible, ext: "webm") == [.wrongContainer, .videoNotH264, .audioNotAAC], "\(name): vp9+opus webm is not: \(String(describing: judge("vp9opus.webm", .mp4Compatible, ext: "webm")))")
        suite.expect(judge("vp9opus.webm", .mp4Compatible, ext: "mp4") == [.wrongContainer, .videoNotH264, .audioNotAAC], "\(name): and renaming it to .mp4 does not fool the container check")
        suite.expect(judge("x.mp4", .mp4Compatible, ext: "mp4") == [.audioNotAAC], "\(name): h264 + mp3 in mp4 fails on audio only")
        suite.expect(judge("v.mp4", .mp4Compatible, ext: "mp4") == [.noAudio], "\(name): silent h264 mp4 fails on audio")
        suite.expect(judge("a.m4a", .mp4Compatible, ext: "mp4") == [.noVideo], "\(name): audio-only is not a compatible video")
        suite.expect(judge("h264aac.mp4", .mp4Compatible, ext: "mov") == [.wrongContainer], "\(name): wrong extension alone is caught")

        suite.expect(judge("a.m4a", .audioOnly(format: .m4a, quality: 0), ext: "m4a") == [], "\(name): aac m4a satisfies audioOnly m4a")
        suite.expect(judge("cover.m4a", .audioOnly(format: .m4a, quality: 0), ext: "m4a") == [], "\(name): m4a with cover art still satisfies audioOnly (attached picture is not video)")
        suite.expect(judge("a.mp3", .audioOnly(format: .mp3, quality: 0), ext: "mp3") == [], "\(name): mp3")
        suite.expect(judge("a.opus", .audioOnly(format: .opus, quality: 0), ext: "opus") == [], "\(name): opus")
        suite.expect(judge("h264aac.mp4", .audioOnly(format: .m4a, quality: 0), ext: "m4a") == [.hasVideoStream], "\(name): a video file under audioOnly is rejected for its video stream")
        suite.expect(judge("a.mp3", .audioOnly(format: .m4a, quality: 0), ext: "m4a") == [.wrongContainer, .wrongAudioCodec], "\(name): mp3 data named .m4a")
        suite.expect(judge("a.opus", .audioOnly(format: .mp3, quality: 0), ext: "mp3") == [.wrongContainer, .wrongAudioCodec], "\(name): opus data named .mp3")
        for file in ["h264aac.mp4", "vp9opus.webm", "a.m4a", "x.mp4"] {
            suite.expect(judge(file, .best, ext: "mp4") == [], "\(name): .best asks nothing of \(file)")
        }

        let ok = LuskoDLVerifiedResult.evaluate(profile: .mp4Compatible, report: report("h264aac.mp4")!, fileExtension: "mp4")
        suite.expect(ok.isSatisfied && ok.videoCodec == "h264" && ok.audioCodec == "aac" && ok.sizeBytes == 12557 && ok.width == 64, "\(name): the summary carries codecs, size, dimensions")
        suite.expect(ok.summary == "h264 + aac, 13 KB", "\(name): summary text: `\(ok.summary)`")
        let bad = LuskoDLVerifiedResult.evaluate(profile: .mp4Compatible, report: report("vp9opus.webm")!, fileExtension: "webm")
        suite.expect(!bad.isSatisfied && bad.fixableByReencode && bad.unmetDetail == "The file is not in the container you chose (MP4, or the chosen audio format).", "\(name): codec problems are fixable by re-encoding: \(String(describing: bad.unmetDetail))")
        let video = LuskoDLVerifiedResult.evaluate(profile: .audioOnly(format: .m4a, quality: 0), report: report("h264aac.mp4")!, fileExtension: "m4a")
        suite.expect(!video.fixableByReencode, "\(name): a video file under audioOnly is not 'fixed' by a re-encode")
        let unreadable = LuskoDLVerifiedResult.unreadable
        suite.expect(!unreadable.isSatisfied && !unreadable.fixableByReencode, "\(name): an unreadable file is neither satisfied nor fixable")

        // Planning-time hint from the probe.
        func fmt(_ id: String, v: String?, a: String?, h: Int? = nil) -> LuskoDLFormat {
            LuskoDLFormat(id: id, ext: "mp4", height: h, width: nil, videoCodec: v, audioCodec: a, fileSize: nil, fps: nil, note: nil)
        }
        let av1only = LuskoDLMedia(id: nil, title: "t", duration: nil, thumbnail: nil, pageURL: nil, uploader: nil,
                                   formats: [fmt("1", v: "av01.0.08M.08", a: nil, h: 1080), fmt("2", v: nil, a: "opus")])
        let compatible = LuskoDLMedia(id: nil, title: "t", duration: nil, thumbnail: nil, pageURL: nil, uploader: nil,
                                      formats: [fmt("1", v: "av01.0.08M.08", a: nil, h: 2160), fmt("3", v: "avc1.64001F", a: nil, h: 720), fmt("4", v: nil, a: "mp4a.40.2")])
        suite.expect(LuskoDLOutputProfile.needsReencode(media: av1only, cap: nil), "\(name): AV1 + Opus only means a re-encode")
        suite.expect(!LuskoDLOutputProfile.needsReencode(media: compatible, cap: nil), "\(name): avc1 + mp4a available means none")
        suite.expect(LuskoDLOutputProfile.needsReencode(media: compatible, cap: 480), "\(name): the only avc1 is 720p, so a 480p cap needs one")
        let silent = LuskoDLMedia(id: nil, title: "t", duration: nil, thumbnail: nil, pageURL: nil, uploader: nil,
                                  formats: [fmt("3", v: "avc1.64001F", a: nil, h: 720)])
        suite.expect(LuskoDLOutputProfile.needsReencode(media: silent, cap: nil), "\(name): avc1 with no AAC anywhere means one")
    }

    private static func testReencodeHelpers(_ suite: TestSuite) {
        let name = "ProbeReportTests.testReencodeHelpers"
        suite.expect(LuskoDLProbeReport.ffprobeArguments(path: "/a/b.mp4") == ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", "-i", "/a/b.mp4"], "\(name): ffprobe argv")
        suite.expect(LuskoDLProbeReport.ffprobeArguments(path: "-evil.mp4") == nil && LuskoDLProbeReport.ffprobeArguments(path: "rel/x.mp4") == nil, "\(name): relative and dash-leading paths are refused")
        suite.expect(LuskoDLPostProcess.recodeTemporaryPath(for: "/a/b c.webm") == "/a/b c.recode.mp4", "\(name): temp path")
        suite.expect(LuskoDLPostProcess.recodeFinalPath(for: "/a/b c.webm") == "/a/b c.mp4" && LuskoDLPostProcess.recodeFinalPath(for: "/a/b.mp4") == "/a/b.mp4", "\(name): final path")
        suite.expect(LuskoDLPostProcess.recodeTemporaryPath(for: "rel.webm") == nil && LuskoDLPostProcess.recodeFinalPath(for: "/a/noext") == nil, "\(name): relative or extension-less paths are refused")
        let args = LuskoDLPostProcess.recodeArguments(input: "/a/in.webm", output: "/a/in.recode.mp4")
        suite.expect(args == ["-nostdin", "-y", "-v", "error", "-i", "/a/in.webm", "-map", "0:V:0", "-map", "0:a:0?", "-map", "0:s?",
                              "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
                              "-c:a", "aac", "-b:a", "192k", "-c:s", "mov_text", "-map_metadata", "0", "-movflags", "+faststart",
                              "-f", "mp4", "/a/in.recode.mp4"], "\(name): ffmpeg argv: \(String(describing: args))")
        suite.expect(LuskoDLPostProcess.recodeArguments(input: "-i", output: "/a/o.mp4") == nil, "\(name): a dash-leading input is refused")
    }

    // MARK: - Engine against fake children

    /// `fakeFFprobe` prints fixtures in order, one per call, and repeats the last one.
    private struct EngineRig {
        let dir: String
        let engine: LuskoDLEngine
        let output: String
        var ffmpegMarker: String { dir + "/ffmpeg-ran.txt" }
        var ffmpegWasRun: Bool { FileManager.default.fileExists(atPath: ffmpegMarker) }
    }

    private static func makeRig(ytdlpWrites file: String, probeSequence: [String], ffmpegSucceeds: Bool = true) -> EngineRig {
        let dir = tempDirectory()
        let out = dir + "/out"
        let fx = fixtures.path
        func script(_ name: String, _ body: String) {
            try? ("#!/bin/bash\n" + body).write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
            chmod(dir + "/" + name, 0o755)
        }
        script("fake-ytdlp", """
        mkdir -p "\(out)"
        echo "downloaded" > "\(out)/\(file)"
        echo 'LUSKOPP {"p":"MoveFiles","s":"finished","f":"\(out)/\(file)"}'
        exit 0
        """)
        let cases = probeSequence.enumerated().map { "\($0.offset + 1)) cat \"\(fx)/ffprobe-\($0.element).json\" ;;" }.joined(separator: "\n")
        script("ffprobe", """
        n=$(cat "\(dir)/probe-count" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "\(dir)/probe-count"
        [ $n -gt \(probeSequence.count) ] && n=\(probeSequence.count)
        printf '%s\\n' "$@" > "\(dir)/ffprobe-args-$n.txt"
        case $n in
        \(cases)
        esac
        """)
        script("ffmpeg", """
        printf '%s\\n' "$@" > "\(dir)/ffmpeg-ran.txt"
        \(ffmpegSucceeds ? "for last; do :; done; echo reencoded > \"$last\"; exit 0" : "echo boom >&2; exit 1")
        """)
        let engine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: dir + "/fake-ytdlp", ffmpegDirectory: dir))
        return EngineRig(dir: dir, engine: engine, output: out)
    }

    private static func runEngine(_ rig: EngineRig, _ options: LuskoDLOptions) -> LuskoDLDownloadOutcome {
        let engine = rig.engine
        return blocking { await engine.download(url: videoURL, options: options, onSpawn: { _ in }, onEvent: { _ in }) }
    }

    private static func testEngineCompliant(_ suite: TestSuite) {
        let name = "EngineProfileTests.testCompliantFileIsNeverReencoded"
        let rig = makeRig(ytdlpWrites: "clip.mp4", probeSequence: ["h264aac.mp4"])
        defer { try? FileManager.default.removeItem(atPath: rig.dir) }
        let outcome = runEngine(rig, LuskoDLOptions(destination: rig.output, profile: .mp4Compatible))
        guard case .finished(let path, let result) = outcome else { suite.expect(false, "\(name): expected finished, got \(outcome)"); return }
        suite.expect(path == rig.output + "/clip.mp4", "\(name): path kept: \(String(describing: path))")
        suite.expect(result?.isSatisfied == true && result?.videoCodec == "h264" && result?.audioCodec == "aac" && result?.reencoded == false && result?.sizeBytes == 12557,
                     "\(name): the verified summary is attached: \(String(describing: result))")
        suite.expect(!rig.ffmpegWasRun, "\(name): ffmpeg was NOT run on a file that already complies")
        let args = (try? String(contentsOfFile: rig.dir + "/ffprobe-args-1.txt", encoding: .utf8)) ?? ""
        suite.expect(args == "-v\nerror\n-print_format\njson\n-show_format\n-show_streams\n-i\n\(rig.output)/clip.mp4\n", "\(name): ffprobe was asked about the downloaded file: \(args)")
    }

    private static func testEngineReencodes(_ suite: TestSuite) {
        let name = "EngineProfileTests.testNonCompliantFileIsReencodedThenVerified"
        // First look: AV1/VP9-style content in an .mp4 name; after the (fake) ffmpeg, the file is h264+aac.
        let rig = makeRig(ytdlpWrites: "clip.mp4", probeSequence: ["vp9opus.webm", "h264aac.mp4"])
        defer { try? FileManager.default.removeItem(atPath: rig.dir) }
        let events = Box<[LuskoDLLine]>(); events.value = []
        let lock = NSLock()
        let engine = rig.engine
        let output = rig.output
        let outcome = blocking {
            await engine.download(url: videoURL, options: LuskoDLOptions(destination: output, profile: .mp4Compatible),
                                  onSpawn: { _ in }, onEvent: { line in lock.lock(); events.value?.append(line); lock.unlock() })
        }
        guard case .finished(let path, let result) = outcome else { suite.expect(false, "\(name): expected finished, got \(outcome)"); return }
        suite.expect(path == rig.output + "/clip.mp4" && result?.reencoded == true && result?.isSatisfied == true, "\(name): re-encoded and now satisfied: \(String(describing: result))")
        let ffmpegArgs = (try? String(contentsOfFile: rig.ffmpegMarker, encoding: .utf8)) ?? ""
        for needle in ["libx264", "yuv420p", "aac", "+faststart", "0:V:0", "\(rig.output)/clip.mp4\n", "\(rig.output)/clip.recode.mp4\n"] {
            suite.expect(ffmpegArgs.contains(needle), "\(name): ffmpeg argv contains `\(needle)`: \(ffmpegArgs)")
        }
        suite.expect((try? String(contentsOfFile: rig.output + "/clip.mp4", encoding: .utf8)) == "reencoded\n", "\(name): the re-encoded file replaced the original")
        suite.expect(!FileManager.default.fileExists(atPath: rig.output + "/clip.recode.mp4"), "\(name): no temp file is left behind")
        let seen = events.value ?? []
        suite.expect(seen.contains(.postprocess(name: "LuskoRecode", finished: false, path: nil)) && seen.contains(.postprocess(name: "LuskoRecode", finished: true, path: rig.output + "/clip.mp4")),
                     "\(name): the queue is told a post-processing step ran: \(seen)")
    }

    private static func testEngineUnmet(_ suite: TestSuite) {
        let name = "EngineProfileTests.testUnmetProfileFailsWithTheReason"
        // ffmpeg fails, so the file stays vp9+opus: the job must fail, naming what is wrong.
        let rig = makeRig(ytdlpWrites: "clip.mp4", probeSequence: ["vp9opus.webm"], ffmpegSucceeds: false)
        defer { try? FileManager.default.removeItem(atPath: rig.dir) }
        let outcome = runEngine(rig, LuskoDLOptions(destination: rig.output, profile: .mp4Compatible))
        guard case .unmet(let path, let result) = outcome else { suite.expect(false, "\(name): expected unmet, got \(outcome)"); return }
        suite.expect(path == rig.output + "/clip.mp4", "\(name): path reported")
        suite.expect(result.unmet.contains(.videoNotH264) && result.unmet.contains(.audioNotAAC) && result.videoCodec == "vp9" && result.audioCodec == "opus",
                     "\(name): the finding names the codecs: \(result)")
        suite.expect(rig.ffmpegWasRun, "\(name): a re-encode was attempted")
        suite.expect((try? String(contentsOfFile: rig.output + "/clip.mp4", encoding: .utf8)) == "downloaded\n", "\(name): the original is untouched after a failed re-encode")
        suite.expect(!FileManager.default.fileExists(atPath: rig.output + "/clip.recode.mp4"), "\(name): the partial temp file is removed")

        // ffprobe that cannot read the file at all (here: no ffprobe at all) under a strict profile.
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try? "#!/bin/bash\nmkdir -p \"\(dir)/out\"; echo x > \"\(dir)/out/a.mp4\"; echo 'LUSKOPP {\"p\":\"MoveFiles\",\"s\":\"finished\",\"f\":\"\(dir)/out/a.mp4\"}'\n".write(toFile: dir + "/y", atomically: true, encoding: .utf8)
        chmod(dir + "/y", 0o755)
        let engine = LuskoDLEngine(helpers: LuskoDLHelpers(ytdlp: dir + "/y", ffmpegDirectory: dir + "/nowhere"))
        let out2 = dir + "/out"
        let strict = blocking { await engine.download(url: videoURL, options: LuskoDLOptions(destination: out2, profile: .mp4Compatible), onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(strict == .unmet(path: dir + "/out/a.mp4", result: .unreadable), "\(name): strict profile + unreadable file fails: \(strict)")
        let lenient = blocking { await engine.download(url: videoURL, options: LuskoDLOptions(destination: out2), onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(lenient == .finished(path: dir + "/out/a.mp4", result: nil), "\(name): .best + unreadable file still finishes, unverified: \(lenient)")
    }

    private static func testEngineAudioWithVideo(_ suite: TestSuite) {
        let name = "EngineProfileTests.testAudioOnlyWithVideoIsRejectedWithoutReencode"
        let rig = makeRig(ytdlpWrites: "song.m4a", probeSequence: ["h264aac.mp4"])
        defer { try? FileManager.default.removeItem(atPath: rig.dir) }
        let outcome = runEngine(rig, LuskoDLOptions(destination: rig.output, profile: .audioOnly(format: .m4a, quality: 0)))
        guard case .unmet(_, let result) = outcome else { suite.expect(false, "\(name): expected unmet, got \(outcome)"); return }
        suite.expect(result.unmet == [.hasVideoStream], "\(name): rejected for the video stream: \(result.unmet)")
        suite.expect(!rig.ffmpegWasRun, "\(name): audio profiles are never re-encoded by the video fallback")
        // And the good case: cover art on an m4a is fine.
        let good = makeRig(ytdlpWrites: "song.m4a", probeSequence: ["cover.m4a"])
        defer { try? FileManager.default.removeItem(atPath: good.dir) }
        let ok = runEngine(good, LuskoDLOptions(destination: good.output, profile: .audioOnly(format: .m4a, quality: 0), extras: LuskoDLExtras(embedThumbnail: true)))
        if case .finished(_, let result) = ok { suite.expect(result?.audioCodec == "aac" && result?.videoCodec == nil, "\(name): m4a with cover art passes, no video codec recorded: \(String(describing: result))") }
        else { suite.expect(false, "\(name): m4a with cover art should pass, got \(ok)") }
    }

    private static func testEngineBest(_ suite: TestSuite) {
        let name = "EngineProfileTests.testBestRecordsTheResultAndNeverFails"
        // Even a vp9/opus .webm is fine under .best; it is just recorded.
        let rig = makeRig(ytdlpWrites: "clip.webm", probeSequence: ["vp9opus.webm"])
        defer { try? FileManager.default.removeItem(atPath: rig.dir) }
        let outcome = runEngine(rig, LuskoDLOptions(destination: rig.output))
        guard case .finished(let path, let result) = outcome else { suite.expect(false, "\(name): expected finished, got \(outcome)"); return }
        suite.expect(path == rig.output + "/clip.webm" && result?.videoCodec == "vp9" && result?.audioCodec == "opus" && result?.isSatisfied == true, "\(name): recorded, not judged: \(String(describing: result))")
        suite.expect(!rig.ffmpegWasRun, "\(name): .best never re-encodes")
    }

    // MARK: - Queue

    private final class OutcomeEngine: LuskoDLDownloading, @unchecked Sendable {
        let outcome: LuskoDLDownloadOutcome
        init(_ outcome: LuskoDLDownloadOutcome) { self.outcome = outcome }
        func probe(url: URL) async -> LuskoDLProbeOutcome {
            .media(LuskoDLMedia(id: "i", title: "T", duration: 1, thumbnail: nil, pageURL: nil, uploader: nil, formats: []))
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome { outcome }
    }

    private final class MemoryStore: LuskoDLStore, @unchecked Sendable {
        private let lock = NSLock()
        private var jobs: [LuskoDLJob] = []
        func load() -> [LuskoDLJob] { lock.withLock { jobs } }
        func save(_ jobs: [LuskoDLJob]) { lock.withLock { self.jobs = jobs } }
    }

    private static func testQueueUnmet(_ suite: TestSuite) {
        let name = "QueueProfileTests.testUnmetOutcomeFailsTheJobAndKeepsTheFinding"
        let finding = LuskoDLVerifiedResult(container: "matroska,webm", videoCodec: "vp9", audioCodec: "opus", sizeBytes: 99, unmet: [.videoNotH264])
        let store = MemoryStore()
        let queue = LuskoDLQueue(engine: OutcomeEngine(.unmet(path: "/x/a.mp4", result: finding)), store: store)
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: "/Users/tester/Movies/Lusko", profile: .mp4Compatible)) }) else {
            suite.expect(false, "\(name): add should succeed"); return
        }
        suite.expect(waitUntil { await queue.job(id)?.state == .failed }, "\(name): an unmet profile ends failed, not done")
        let job = blocking { await queue.job(id) }
        suite.expect(job?.failure == .profileUnmet, "\(name): failure is profileUnmet: \(String(describing: job?.failure))")
        suite.expect(job?.verified == finding && job?.outputPath == "/x/a.mp4", "\(name): the finding and the file path are kept: \(String(describing: job))")
        suite.expect(LuskoDLFailure.profileUnmet.reason == "The download finished, but the file is not in the format you chose." && !LuskoDLFailure.profileUnmet.isRetryable, "\(name): reason text, not retryable")
        suite.expect(store.load().first?.verified == finding && store.load().first?.state == .failed, "\(name): persisted")
    }

    private static func testQueueVerified(_ suite: TestSuite) {
        let name = "QueueProfileTests.testVerifiedResultIsStoredAndRetryClearsIt"
        let ok = LuskoDLVerifiedResult(container: "mov,mp4,m4a,3gp,3g2,mj2", videoCodec: "h264", audioCodec: "aac", sizeBytes: 1_400_000, unmet: [])
        let store = MemoryStore()
        let queue = LuskoDLQueue(engine: OutcomeEngine(.finished(path: "/x/a.mp4", result: ok)), store: store)
        guard case .success(let id) = blocking({ await queue.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: "/Users/tester/Movies/Lusko", profile: .mp4Compatible)) }) else {
            suite.expect(false, "\(name): add should succeed"); return
        }
        suite.expect(waitUntil { await queue.job(id)?.state == .done }, "\(name): done")
        suite.expect(blocking { await queue.job(id)?.verified } == ok, "\(name): the summary is on the job record")
        suite.expect(store.load().first?.verified == ok, "\(name): and in the saved file")

        // First run is unmet, the retry finishes with NO verification (ffprobe unavailable): the old
        // finding must not survive onto a job that is now done.
        let first = LuskoDLVerifiedResult(videoCodec: "vp9", unmet: [.videoNotH264])
        let sequence = SequenceEngine([.unmet(path: "/x/a.mp4", result: first), .finished(path: "/x/b.mp4", result: nil)])
        let failing = LuskoDLQueue(engine: sequence, store: MemoryStore())
        guard case .success(let fid) = blocking({ await failing.add(urlText: "https://example.com/v", options: LuskoDLOptions(destination: "/Users/tester/Movies/Lusko", profile: .mp4Compatible)) }) else {
            suite.expect(false, "\(name): add should succeed"); return
        }
        suite.expect(waitUntil { await failing.job(fid)?.state == .failed }, "\(name): failed first")
        suite.expect(blocking { await failing.job(fid)?.verified } == first, "\(name): with the finding")
        sequence.holdSecondRun = true
        blocking { await failing.retry(fid) }
        suite.expect(waitUntil { await failing.job(fid)?.state == .downloading }, "\(name): the retry is running")
        suite.expect(blocking { await failing.job(fid)?.verified } == nil, "\(name): the old finding is gone while the retry runs")
        sequence.holdSecondRun = false
        suite.expect(waitUntil { await failing.job(fid)?.state == .done }, "\(name): the retry finishes")
        let after = blocking { await failing.job(fid) }
        suite.expect(after?.verified == nil && after?.outputPath == "/x/b.mp4", "\(name): the stale finding is gone after a retry: \(String(describing: after?.verified))")
    }

    private final class SequenceEngine: LuskoDLDownloading, @unchecked Sendable {
        private let lock = NSLock()
        private var outcomes: [LuskoDLDownloadOutcome]
        private var hold = false
        /// While true, the run AFTER the first one stays in flight.
        var holdSecondRun: Bool { get { lock.withLock { hold } } set { lock.withLock { hold = newValue } } }
        init(_ outcomes: [LuskoDLDownloadOutcome]) { self.outcomes = outcomes }
        func probe(url: URL) async -> LuskoDLProbeOutcome {
            .media(LuskoDLMedia(id: "i", title: "T", duration: 1, thumbnail: nil, pageURL: nil, uploader: nil, formats: []))
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            let isRetry = lock.withLock { outcomes.count == 1 }
            while isRetry && holdSecondRun && !Task.isCancelled { try? await Task.sleep(nanoseconds: 20_000_000) }
            return lock.withLock { outcomes.count > 1 ? outcomes.removeFirst() : outcomes[0] }
        }
    }
}
