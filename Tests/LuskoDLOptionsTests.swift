// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice D5, profile UI: the output-profile settings that the panel's options menu and the
// Settings page bind to, their persistence in `config.json` -> `extras["downloader"]`, how they
// become job options and yt-dlp argv, and the pure models behind the controls and the engine
// section (docs/lusko/WPI-DOWNLOADER.md section 10). Part of `./build.sh --test-suite=lusko-downloader`
// (LuskoDLTests.run calls LuskoDLOptionsTests.run).
//
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoDLOptionsTests {
    static func run(_ suite: TestSuite) {
        suite.run("OptionsTests.testConfigsFromBeforeD5LoadAsTheOldBehaviour") { testBackCompat(suite) }
        suite.run("OptionsTests.testEveryChoiceIsPersistedAndReadBack") { testPersistence(suite) }
        suite.run("OptionsTests.testDefaultsKeepTheOldSectionShape") { testDefaultShape(suite) }
        suite.run("OptionsTests.testChoicesBecomeJobOptions") { testOptionsMapping(suite) }
        suite.run("OptionsTests.testChoicesBecomeTheRightArgv") { testArgv(suite) }
        suite.run("OptionsTests.testHostileAndWrongTypedValuesFallBack") { testGarbage(suite) }
        suite.run("OptionsTests.testLanguageTextParsing") { testLanguages(suite) }
        suite.run("OptionsTests.testFormChoosesWhichControlsShow") { testForm(suite) }
        suite.run("OptionsTests.testEngineSectionModel") { testEngineSection(suite) }
        suite.run("OptionsTests.testOpusIsAFormatChoice") { testOpus(suite) }
        suite.run("OptionsTests.testNewerSectionIsNotRewrittenByAnEdit") { testNewerVersion(suite) }
    }

    private static let home = "/Users/tester"
    private static let video = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!

    private static func apply(_ changes: [LuskoDLSettingChange], to settings: LuskoDLSettings = LuskoDLSettings()) -> LuskoDLSettings {
        var settings = settings
        for change in changes { change.apply(to: &settings) }
        return settings
    }

    private static func argv(_ settings: LuskoDLSettings) -> [String] {
        (try? LuskoDLPostProcess.downloadArguments(url: video, options: settings.options(home: home), ffmpegDirectory: "/F")) ?? []
    }

    private static func testBackCompat(_ suite: TestSuite) {
        let name = "OptionsTests.testConfigsFromBeforeD5LoadAsTheOldBehaviour"
        let old: LuskoJSONValue = .object(["version": .int(1), "destination": .string("~/Movies"), "format": .string("720")])
        let settings = LuskoDLSettings(json: old)
        suite.expect(settings.destination == "~/Movies" && settings.format == .height720, "\(name): old keys still read")
        suite.expect(!settings.compatibleMP4 && !settings.subtitlesEnabled && !settings.embedThumbnail && !settings.embedMetadata,
                     "\(name): every new switch starts off")
        suite.expect(settings.audioQuality == .best && settings.subtitleLanguages == ["en"] && settings.autoUpdateEngine,
                     "\(name): quality best, languages en, engine updates on")
        suite.expect(settings.options(home: home) == LuskoDLOptions(destination: "/Users/tester/Movies", mode: .maxHeight(720)),
                     "\(name): the options are exactly what D3 produced, so queued behaviour is unchanged")
        suite.expect(settings.json() == old, "\(name): and an untouched section is written back identically: \(settings.json())")

        let empty = LuskoDLSettings(document: LuskoConfigDocument())
        suite.expect(empty.autoUpdateEngine, "\(name): no section at all still means auto-update on")
    }

    private static func testPersistence(_ suite: TestSuite) {
        let name = "OptionsTests.testEveryChoiceIsPersistedAndReadBack"
        let changed = apply([.format(.audioOpus), .compatibleMP4(true), .audioQuality(.standard), .subtitles(true),
                             .subtitleLanguages("fr, pt-BR"), .embedThumbnail(true), .embedMetadata(true), .autoUpdateEngine(false)])
        var document = LuskoConfigDocument(extras: ["other": .object(["keep": .bool(true)])])
        changed.store(into: &document)
        let written = document.extras["downloader"]
        suite.expect(written == .object([
            "version": .int(1), "destination": .string("~/Downloads"), "format": .string("opus"),
            "mp4Compatible": .bool(true), "audioQuality": .string("standard"), "subtitles": .bool(true),
            "subtitleLanguages": .array([.string("fr"), .string("pt-BR")]),
            "embedThumbnail": .bool(true), "embedMetadata": .bool(true), "engineAutoUpdate": .bool(false),
        ]), "\(name): the exact stored shape: \(String(describing: written))")
        suite.expect(document.extras["other"] == .object(["keep": .bool(true)]), "\(name): other sections untouched")

        let back = LuskoDLSettings(document: document)
        suite.expect(back.format == .audioOpus, "\(name): format")
        suite.expect(back.compatibleMP4, "\(name): compatibleMP4")
        suite.expect(back.audioQuality == .standard, "\(name): audioQuality")
        suite.expect(back.subtitlesEnabled && back.subtitleLanguages == ["fr", "pt-BR"], "\(name): subtitles and languages")
        suite.expect(back.embedThumbnail && back.embedMetadata, "\(name): embeds")
        suite.expect(!back.autoUpdateEngine, "\(name): auto-update off")
        suite.expect(back == changed, "\(name): the whole value round-trips")

        // Turning a switch back off removes its key rather than leaving a stale one.
        var off = back
        LuskoDLSettingChange.compatibleMP4(false).apply(to: &off)
        LuskoDLSettingChange.autoUpdateEngine(true).apply(to: &off)
        off.store(into: &document)
        if case .object(let object)? = document.extras["downloader"] {
            suite.expect(object["mp4Compatible"] == nil && object["engineAutoUpdate"] == nil, "\(name): defaults are not stored")
        } else { suite.expect(false, "\(name): section is an object") }
    }

    private static func testDefaultShape(_ suite: TestSuite) {
        let name = "OptionsTests.testDefaultsKeepTheOldSectionShape"
        var document = LuskoConfigDocument()
        LuskoDLSettings().store(into: &document)
        suite.expect(document.extras["downloader"] == .object(["version": .int(1), "destination": .string("~/Downloads"), "format": .string("best")]),
                     "\(name): nobody has touched the new controls, so the section has only the three D3 keys: \(String(describing: document.extras["downloader"]))")
        // Languages remembered while subtitles are off are kept once changed from the default.
        let remembered = apply([.subtitleLanguages("de")])
        suite.expect(!remembered.subtitlesEnabled && remembered.subtitleLanguages == ["de"], "\(name): languages can be set while subtitles are off")
        suite.expect(remembered.effectiveSubtitleLanguages.isEmpty, "\(name): but none are sent while subtitles are off")
    }

    private static func testOptionsMapping(_ suite: TestSuite) {
        let name = "OptionsTests.testChoicesBecomeJobOptions"
        let defaults = LuskoDLSettings().options(home: home)
        suite.expect(defaults.profile == .best && defaults.extras == LuskoDLExtras(), "\(name): defaults are the .best profile with no extras")

        let compat = apply([.compatibleMP4(true), .format(.height1080)]).options(home: home)
        suite.expect(compat.profile == .mp4Compatible && compat.mode == .maxHeight(1080), "\(name): compatibility selects mp4Compatible and keeps the height cap")

        let mp3 = apply([.format(.audioMP3), .audioQuality(.small)]).options(home: home)
        suite.expect(mp3.profile == .audioOnly(format: .mp3, quality: 8), "\(name): mp3 with the small-file quality is audioOnly(mp3, 8): \(mp3.profile)")
        let m4a = apply([.format(.audioM4A)]).options(home: home)
        suite.expect(m4a.profile == .audioOnly(format: .m4a, quality: 0), "\(name): m4a at best quality is audioOnly(m4a, 0)")
        let opus = apply([.format(.audioOpus), .audioQuality(.high)]).options(home: home)
        suite.expect(opus.profile == .audioOnly(format: .opus, quality: 2), "\(name): opus at high quality is audioOnly(opus, 2)")
        let audioWithCompat = apply([.format(.audioM4A), .compatibleMP4(true)]).options(home: home)
        suite.expect(audioWithCompat.profile == .audioOnly(format: .m4a, quality: 0), "\(name): the MP4 switch does not turn an audio download into video")

        let subs = apply([.subtitles(true), .subtitleLanguages("en, fr")]).options(home: home)
        suite.expect(subs.extras.subtitleLanguages == ["en", "fr"], "\(name): subtitles on sends the languages")
        let noSubs = apply([.subtitles(false), .subtitleLanguages("en, fr")]).options(home: home)
        suite.expect(noSubs.extras.subtitleLanguages.isEmpty, "\(name): subtitles off sends none")
        let audioSubs = apply([.format(.audioMP3), .subtitles(true)]).options(home: home)
        suite.expect(audioSubs.extras.subtitleLanguages.isEmpty, "\(name): audio downloads carry no subtitles")
        let embeds = apply([.embedThumbnail(true), .embedMetadata(true)]).options(home: home)
        suite.expect(embeds.extras.embedThumbnail && embeds.extras.embedMetadata && embeds.extras.maxHeight == nil, "\(name): embeds pass through; the height cap stays the format picker's")
    }

    private static func testArgv(_ suite: TestSuite) {
        let name = "OptionsTests.testChoicesBecomeTheRightArgv"
        let all = argv(apply([.compatibleMP4(true), .format(.height720), .subtitles(true), .subtitleLanguages("en, fr"),
                              .embedThumbnail(true), .embedMetadata(true)]))
        suite.expect(all.count > 20, "\(name): the plan was produced (\(all.count) args)")
        suite.expect(all.contains("bv*[height<=720]+ba/b[height<=720]"), "\(name): the height cap reaches the format selector: \(all)")
        suite.expect(all.firstIndex(of: "-S").map { all[$0 + 1] } == "vcodec:h264,acodec:aac,res,ext:mp4:m4a", "\(name): compatibility sorts H.264 and AAC first")
        suite.expect(all.firstIndex(of: "--sub-langs").map { all[$0 + 1] } == "en,fr", "\(name): languages")
        suite.expect(all.contains("--write-subs") && all.contains("--embed-subs"), "\(name): subtitles are written and embedded")
        suite.expect(all.contains("--embed-thumbnail") && all.contains("--embed-metadata"), "\(name): thumbnail and metadata are embedded")
        suite.expect(all.last == video.absoluteString && all[all.count - 2] == "--", "\(name): the URL is still last, after --")

        let audio = argv(apply([.format(.audioOpus), .audioQuality(.standard), .subtitles(true)]))
        suite.expect(audio.firstIndex(of: "--audio-format").map { audio[$0 + 1] } == "opus", "\(name): opus container")
        suite.expect(audio.firstIndex(of: "--audio-quality").map { audio[$0 + 1] } == "5", "\(name): standard quality is 5")
        suite.expect(audio.contains("-x") && !audio.contains("--write-subs"), "\(name): extraction on, subtitles off for audio")

        let plain = argv(LuskoDLSettings())
        suite.expect(!plain.contains("--embed-metadata") && !plain.contains("--embed-thumbnail") && !plain.contains("--write-subs"), "\(name): defaults emit no extras flags: \(plain)")
    }

    private static func testGarbage(_ suite: TestSuite) {
        let name = "OptionsTests.testHostileAndWrongTypedValuesFallBack"
        let bad = LuskoDLSettings(json: .object([
            "mp4Compatible": .string("yes"), "audioQuality": .string("ultra"), "subtitles": .int(1),
            "subtitleLanguages": .array([.string("en,--exec"), .string("../x"), .int(3), .string("")]),
            "embedThumbnail": .string("true"), "embedMetadata": .null, "engineAutoUpdate": .string("no"),
        ]))
        suite.expect(!bad.compatibleMP4 && !bad.subtitlesEnabled && !bad.embedThumbnail && !bad.embedMetadata, "\(name): wrong-typed switches stay off")
        suite.expect(bad.audioQuality == .best, "\(name): an unknown quality is best")
        suite.expect(bad.subtitleLanguages == ["en"], "\(name): a list with no usable code keeps the default: \(bad.subtitleLanguages)")
        suite.expect(bad.autoUpdateEngine, "\(name): a wrong-typed auto-update flag keeps the default (on)")

        let mixed = LuskoDLSettings(json: .object(["subtitleLanguages": .array([.string("fr"), .string("fr"), .string("--exec"), .string("de")])]))
        suite.expect(mixed.subtitleLanguages == ["fr", "de"], "\(name): bad codes and duplicates are dropped, good ones kept: \(mixed.subtitleLanguages)")
        let many = LuskoDLSettings(json: .object(["subtitleLanguages": .array((0..<12).map { .string("a" + String(UnicodeScalar(UInt8(97 + $0)))) })]))
        suite.expect(many.subtitleLanguages.count == 8, "\(name): at most 8 languages: \(many.subtitleLanguages.count)")
        // Whatever is on disk, the argv never carries a hostile code.
        let hostile = LuskoDLSettings(json: .object(["subtitles": .bool(true), "subtitleLanguages": .array([.string("en,all"), .string("-all")])]))
        suite.expect(hostile.subtitleLanguages == ["en"] && !argv(hostile).contains("en,all"), "\(name): hostile codes never reach the command line")
    }

    private static func testLanguages(_ suite: TestSuite) {
        let name = "OptionsTests.testLanguageTextParsing"
        suite.expect(LuskoDLSettings.parseLanguages("en, fr").codes == ["en", "fr"], "\(name): commas and spaces")
        suite.expect(LuskoDLSettings.parseLanguages("en;fr  pt-BR").codes == ["en", "fr", "pt-BR"], "\(name): semicolons, runs of spaces, regional codes")
        suite.expect(LuskoDLSettings.parseLanguages("en en EN").codes == ["en", "EN"], "\(name): exact duplicates collapse")
        let mixed = LuskoDLSettings.parseLanguages("en, .*, --exec, fr")
        suite.expect(mixed.codes == ["en", "fr"] && mixed.rejected == [".*", "--exec"], "\(name): unusable pieces are reported: \(mixed)")
        suite.expect(LuskoDLSettings.parseLanguages("").codes.isEmpty, "\(name): empty text has no codes")

        var settings = apply([.subtitleLanguages("fr")])
        LuskoDLSettingChange.subtitleLanguages("").apply(to: &settings)
        suite.expect(settings.subtitleLanguages == ["fr"], "\(name): clearing the field keeps the last good list")
        LuskoDLSettingChange.subtitleLanguages("!!, ??").apply(to: &settings)
        suite.expect(settings.subtitleLanguages == ["fr"], "\(name): text with no usable code is ignored")
        suite.expect(LuskoDLProfileForm.languageMessage(for: "en, fr") == nil, "\(name): good text has no message")
        suite.expect(LuskoDLProfileForm.languageMessage(for: "en, --exec") == "Not a language code: --exec", "\(name): bad pieces are named")
    }

    private static func testForm(_ suite: TestSuite) {
        let name = "OptionsTests.testFormChoosesWhichControlsShow"
        let video = LuskoDLProfileForm.make(settings: LuskoDLSettings())
        suite.expect(video.showsCompatible && video.showsSubtitles && !video.showsAudioQuality && !video.isAudio, "\(name): video shows MP4 and subtitles, not audio quality")
        suite.expect(!video.showsLanguages, "\(name): the languages field waits for subtitles to be turned on")
        suite.expect(video.summary == "", "\(name): defaults have an empty summary")

        let audio = LuskoDLProfileForm.make(settings: apply([.format(.audioMP3), .audioQuality(.high), .embedThumbnail(true)]))
        suite.expect(!audio.showsCompatible && !audio.showsSubtitles && !audio.showsLanguages && audio.showsAudioQuality && audio.isAudio,
                     "\(name): audio shows quality only")
        suite.expect(audio.summary == "MP3 audio · High · thumbnail", "\(name): audio summary: \(audio.summary)")

        let rich = LuskoDLProfileForm.make(settings: apply([.compatibleMP4(true), .subtitles(true), .subtitleLanguages("en, fr"),
                                                            .embedThumbnail(true), .embedMetadata(true)]))
        suite.expect(rich.showsLanguages && rich.languagesText == "en, fr", "\(name): languages field appears with the list")
        suite.expect(rich.summary == "iPhone-ready MP4 · subtitles en, fr · thumbnail · details", "\(name): video summary: \(rich.summary)")
        suite.expect(LuskoDLAudioQuality.allCases.map { LuskoDLOptionStrings.audioQualityTitle($0) } == ["Best", "High", "Standard", "Small file"], "\(name): quality titles")
        suite.expect(LuskoDLAudioQuality.allCases.map(\.value) == [0, 2, 5, 8], "\(name): quality values")
    }

    private static func testEngineSection(_ suite: TestSuite) {
        let name = "OptionsTests.testEngineSectionModel"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = LuskoDLEngineSection.make(info: LuskoDLEngineInfo(version: "2026.08.19", updated: false, status: nil, isChecking: false),
                                              autoCheck: true, engineAvailable: true, now: now)
        suite.expect(fresh.versionLine == "2026.08.19 (built in)" && fresh.lastCheckLine == "Not checked yet" && fresh.resultLine == nil,
                     "\(name): before any check: \(fresh)")
        suite.expect(fresh.canCheck && fresh.checkTitle == "Check now" && fresh.autoCheck, "\(name): the button is live")

        let ok = LuskoDLUpdateStatus(lastCheck: now.addingTimeInterval(-7200), outcome: .installed, version: "2026.09.01")
        let updated = LuskoDLEngineSection.make(info: LuskoDLEngineInfo(version: "2026.09.01", updated: true, status: ok, isChecking: false),
                                                autoCheck: false, engineAvailable: true, now: now)
        suite.expect(updated.versionLine == "2026.09.01 (updated)" && updated.resultLine == "Updated to 2026.09.01"
                        && updated.lastCheckLine == "2 h ago" && !updated.resultIsFailure && !updated.autoCheck, "\(name): after an update: \(updated)")

        let upToDate = LuskoDLUpdateStatus(lastCheck: now.addingTimeInterval(-30), outcome: .upToDate, version: "2026.08.19")
        let current = LuskoDLEngineSection.make(info: LuskoDLEngineInfo(version: "2026.08.19", updated: false, status: upToDate, isChecking: false),
                                                autoCheck: true, engineAvailable: true, now: now)
        suite.expect(current.resultLine == "Up to date (2026.08.19)" && current.lastCheckLine == "Just now", "\(name): up to date: \(current)")

        let failed = LuskoDLUpdateStatus(lastCheck: now.addingTimeInterval(-90_000), outcome: .failed(.selfTestFailed), version: "2026.09.01")
        let bad = LuskoDLEngineSection.make(info: LuskoDLEngineInfo(version: "2026.08.19", updated: false, status: failed, isChecking: false),
                                            autoCheck: true, engineAvailable: true, now: now)
        suite.expect(bad.resultIsFailure && bad.resultLine == LuskoDLUpdateFailure.selfTestFailed.message && bad.lastCheckLine == "Yesterday",
                     "\(name): a failed update says so, in words: \(bad)")

        let busy = LuskoDLEngineSection.make(info: LuskoDLEngineInfo(version: "2026.08.19", updated: false, status: nil, isChecking: true),
                                             autoCheck: true, engineAvailable: true, now: now)
        suite.expect(!busy.canCheck && busy.checkTitle == "Checking…", "\(name): while checking the button is disabled")
        let none = LuskoDLEngineSection.make(info: .unknown, autoCheck: true, engineAvailable: false, now: now)
        suite.expect(!none.canCheck && none.versionLine == "Unknown", "\(name): a build without the engine cannot check")
    }

    private static func testOpus(_ suite: TestSuite) {
        let name = "OptionsTests.testOpusIsAFormatChoice"
        suite.expect(LuskoDLFormatChoice(storageValue: "opus") == .audioOpus, "\(name): stored as 'opus'")
        suite.expect(LuskoDLFormatChoice.audioOpus.mode == .audioOnly(.opus) && LuskoDLFormatChoice.audioOpus.isAudioOnly, "\(name): plans as audio-only opus")
        suite.expect(LuskoDLFormatChoice(mode: .audioOnly(.opus)) == .audioOpus, "\(name): a job row can name it")
        suite.expect(LuskoDLFormatChoice.audioOpus.title == "Audio only, Opus" && LuskoDLFormatChoice.audioOpus.shortTitle == "Opus audio", "\(name): titles")
    }

    private static func testNewerVersion(_ suite: TestSuite) {
        let name = "OptionsTests.testNewerSectionIsNotRewrittenByAnEdit"
        let original: LuskoJSONValue = .object(["version": .int(2), "destination": .string("~/Movies"), "format": .string("mp3"), "mp4Compatible": .bool(true)])
        var document = LuskoConfigDocument(extras: ["downloader": original])
        var settings = LuskoDLSettings(document: document)
        LuskoDLSettingChange.embedMetadata(true).apply(to: &settings)
        settings.store(into: &document)
        suite.expect(document.extras["downloader"] == original, "\(name): an edit made by an older Lusko leaves a newer section byte-for-byte alone")
    }
}
