// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Lusko's What's New, pure half (LuskoWhatsNewSupport): reading changelog.json,
// which releases the first launch of a build shows, clean install against
// update, and the words. Run with `./build.sh --test-suite=lusko-whats-new`.
// Expected values are HARDCODED, never derived from the code under test.

import Foundation

enum LuskoWhatsNewTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoWhatsNewTests.testParsesReleaseToolOutput") { parsesReleaseToolOutput(suite) }
        suite.run("LuskoWhatsNewTests.testMalformedFileGivesNoReleases") { malformedFile(suite) }
        suite.run("LuskoWhatsNewTests.testMalformedReleasesAreDroppedOneByOne") { malformedReleases(suite) }
        suite.run("LuskoWhatsNewTests.testOrdering") { ordering(suite) }
        suite.run("LuskoWhatsNewTests.testCleanInstallRecordsOnly") { cleanInstall(suite) }
        suite.run("LuskoWhatsNewTests.testUpdateWithoutMarkShowsCurrentRelease") { updateWithoutMark(suite) }
        suite.run("LuskoWhatsNewTests.testShowsEveryReleaseSinceLastSeen") { sinceLastSeen(suite) }
        suite.run("LuskoWhatsNewTests.testNothingNewOrDowngrade") { nothingNew(suite) }
        suite.run("LuskoWhatsNewTests.testPopupSwitchedOff") { switchedOff(suite) }
        suite.run("LuskoWhatsNewTests.testPriorUseEvidence") { priorUse(suite) }
        suite.run("LuskoWhatsNewTests.testRecordNeverLowers") { recordNeverLowers(suite) }
        suite.run("LuskoWhatsNewTests.testWords") { words(suite) }
        suite.run("LuskoWhatsNewTests.testGermanWords") { germanWords(suite) }
        suite.run("LuskoWhatsNewTests.testRepoChangelogIsReadable") { repoChangelog(suite) }
    }

    private static func germanWords(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testGermanWords"
        let one = [release(3740, features: ["a", "b"], fixes: ["c"])]
        let oneLine = LuskoWhatsNewSupport.coverage(of: one, language: .de)
        suite.expect(oneLine == "Build 3740 · 2 neue Funktionen und 1 Fehlerbehebung", "\(name): one release, got \(oneLine)")
        let many = [release(3740, features: ["a"], fixes: ["b"]), release(3712, features: [], fixes: ["c"])]
        let manyLine = LuskoWhatsNewSupport.coverage(of: many, language: .de)
        suite.expect(manyLine == "2 Builds, 3712 bis 3740 · 1 neue Funktion und 2 Fehlerbehebungen",
                     "\(name): several releases, got \(manyLine)")
        let running = LuskoWhatsNewSupport.runningLine(appName: "Lusko", marketingVersion: "3.4.1", build: 3745, language: .de)
        suite.expect(running == "Lusko 3.4.1, Build 3745", "\(name): the running line, got \(running)")
        let day = LuskoWhatsNewSupport.displayDate("2026-12-02", locale: Locale(identifier: "de_DE"))
        suite.expect(day == "02.12.2026", "\(name): the date, got \(day ?? "nil")")
    }

    private static func data(_ text: String) -> Data { Data(text.utf8) }

    private static func release(_ build: Int, features: [String] = ["f\(0)"], fixes: [String] = []) -> LuskoRelease {
        LuskoRelease(version: String(build), build: build, date: "2026-11-02", features: features, fixes: fixes)
    }

    private static func builds(_ decision: LuskoWhatsNewSupport.LaunchDecision) -> [Int]? {
        guard case let .show(releases, _) = decision else { return nil }
        return releases.compactMap(\.build)
    }

    // MARK: - Reading

    /// Exactly what ~/.claude/scripts/changelog-release.py writes (indent=2,
    /// ensure_ascii=False, newest first).
    private static func parsesReleaseToolOutput(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testParsesReleaseToolOutput"
        let text = """
        {
          "releases": [
            {
              "version": "3740",
              "date": "2026-11-02",
              "features": [
                "Scratchpad remembers its size and whether it was pinned.",
                "Raycast has commands for the Clipboard Organizer’s panel."
              ],
              "fixes": [
                "Clearing clipboard history no longer leaves files behind."
              ]
            },
            {
              "version": "3702",
              "date": "2026-10-28",
              "features": [],
              "fixes": [
                "Tab moves through the snippet form."
              ]
            }
          ]
        }

        """
        let releases = LuskoWhatsNewSupport.parse(data(text))
        suite.expect(releases.count == 2, "\(name): both releases are read, got \(releases.count)")
        guard releases.count == 2 else { return }
        let newest = releases[0]
        suite.expect(newest.version == "3740" && newest.build == 3740, "\(name): version and build of the newest")
        suite.expect(newest.date == "2026-11-02", "\(name): the date is kept")
        suite.expect(newest.features == ["Scratchpad remembers its size and whether it was pinned.",
                                         "Raycast has commands for the Clipboard Organizer’s panel."],
                     "\(name): features in file order, non-ASCII intact")
        suite.expect(newest.fixes == ["Clearing clipboard history no longer leaves files behind."],
                     "\(name): fixes are read apart from features")
        suite.expect(releases[1].build == 3702 && releases[1].features.isEmpty
                        && releases[1].fixes == ["Tab moves through the snippet form."],
                     "\(name): a release with only fixes is kept, with no features")
    }

    private static func malformedFile(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testMalformedFileGivesNoReleases"
        suite.expect(LuskoWhatsNewSupport.parse(nil).isEmpty, "\(name): a missing file gives nothing")
        for (label, text) in [
            ("empty", ""),
            ("not JSON", "{\"releases\": [ {\"version\": \"1\""),
            ("plain text", "release notes"),
            ("array root", "[{\"version\": \"3740\", \"features\": [\"x\"]}]"),
            ("releases not a list", "{\"releases\": {\"version\": \"3740\"}}"),
            ("releases a number", "{\"releases\": 3}"),
            ("no releases key", "{\"builds\": []}"),
            ("null", "null"),
        ] {
            suite.expect(LuskoWhatsNewSupport.parse(data(text)).isEmpty, "\(name): \(label) gives no releases")
        }
        let huge = Data(count: 4 * 1024 * 1024 + 1)
        suite.expect(LuskoWhatsNewSupport.parse(huge).isEmpty, "\(name): a file over 4 MB is refused")
    }

    private static func malformedReleases(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testMalformedReleasesAreDroppedOneByOne"
        let text = """
        {"releases": [
          {"version": "3750", "date": "2026-11-03", "features": ["  Kept, trimmed.  ", "", 7, null], "fixes": "not a list"},
          {"date": "2026-11-01", "features": ["no version"]},
          {"version": "", "features": ["empty version"]},
          {"version": true, "features": ["bool version"]},
          {"version": "3740", "features": [], "fixes": []},
          {"version": "3730", "date": "2026-13-40", "fixes": ["bad date"]},
          {"version": 3720, "features": ["number version"]},
          {"version": "3720", "features": ["duplicate, dropped"]},
          {"version": "nightly", "features": ["no number"]},
          {"version": "0123", "features": ["leading zero"]},
          "not an object"
        ]}
        """
        let releases = LuskoWhatsNewSupport.parse(data(text))
        let versions = releases.map(\.version)
        suite.expect(versions == ["3750", "3730", "3720", "nightly", "0123"],
                     "\(name): the usable releases survive in order, got \(versions)")
        guard releases.count == 5 else { return }
        suite.expect(releases[0].features == ["Kept, trimmed."], "\(name): items are trimmed; empty and non-string ones dropped")
        suite.expect(releases[0].fixes.isEmpty, "\(name): a fixes value that is not a list reads as none")
        suite.expect(releases[1].date == nil && releases[1].fixes == ["bad date"],
                     "\(name): a date not in YYYY-MM-DD is dropped, the release kept")
        suite.expect(releases[2].build == 3720 && releases[2].features == ["number version"],
                     "\(name): a bare-number version is read, and the later duplicate loses")
        suite.expect(releases[3].build == nil && releases[4].build == nil,
                     "\(name): \"nightly\" and \"0123\" are not build numbers")
    }

    private static func ordering(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testOrdering"
        let text = """
        {"releases": [
          {"version": "3700", "features": ["a"]},
          {"version": "beta", "features": ["b"]},
          {"version": "3745", "features": ["c"]},
          {"version": "alpha", "features": ["d"]},
          {"version": "3712", "fixes": ["e"]}
        ]}
        """
        let versions = LuskoWhatsNewSupport.parse(data(text)).map(\.version)
        suite.expect(versions == ["3745", "3712", "3700", "beta", "alpha"],
                     "\(name): numbered highest first, unnumbered after in file order, got \(versions)")
    }

    // MARK: - Launch decision

    private static let shipped: [LuskoRelease] = [
        release(3760), release(3745), release(3740), release(3720, features: [], fixes: ["x"]), release(3700),
        LuskoRelease(version: "nightly", build: nil, date: nil, features: ["n"], fixes: []),
    ]

    private static func decide(running: Int?, seen: Int?, prior: Bool, enabled: Bool = true,
                               releases: [LuskoRelease] = shipped) -> LuskoWhatsNewSupport.LaunchDecision {
        LuskoWhatsNewSupport.launchDecision(runningBuild: running, seenBuild: seen, hasPriorUse: prior,
                                            popupEnabled: enabled, releases: releases)
    }

    private static func cleanInstall(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testCleanInstallRecordsOnly"
        suite.expect(decide(running: 3745, seen: nil, prior: false) == .record(build: 3745),
                     "\(name): a clean install stores its build and shows nothing")
        suite.expect(decide(running: nil, seen: nil, prior: false) == .nothing,
                     "\(name): with no build number nothing is stored")
        suite.expect(decide(running: nil, seen: 3700, prior: true) == .nothing,
                     "\(name): with no build number nothing is shown either")
    }

    private static func updateWithoutMark(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testUpdateWithoutMarkShowsCurrentRelease"
        let decision = decide(running: 3745, seen: nil, prior: true)
        suite.expect(builds(decision) == [3745], "\(name): an earlier user sees this build's release, got \(decision)")
        if case let .show(_, record) = decision {
            suite.expect(record == 3745, "\(name): and this build is stored afterwards")
        }
        suite.expect(builds(decide(running: 3750, seen: nil, prior: true)) == [3745],
                     "\(name): a build with no release of its own shows the newest it carries")
        suite.expect(decide(running: 3699, seen: nil, prior: true) == .record(build: 3699),
                     "\(name): nothing at or below the running build: store it, show nothing")
        suite.expect(decide(running: 3745, seen: nil, prior: true, releases: []) == .record(build: 3745),
                     "\(name): an empty changelog shows nothing")
    }

    private static func sinceLastSeen(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testShowsEveryReleaseSinceLastSeen"
        let decision = decide(running: 3745, seen: 3700, prior: true)
        suite.expect(builds(decision) == [3745, 3740, 3720],
                     "\(name): every release above 3700 up to the running 3745, newest first, got \(decision)")
        if case let .show(releases, record) = decision {
            suite.expect(record == 3745, "\(name): the running build is stored once shown")
            suite.expect(!releases.contains { $0.build == nil }, "\(name): an unnumbered release is never shown")
        }
        suite.expect(builds(decide(running: 3745, seen: 3740, prior: false)) == [3745],
                     "\(name): one build on, one release; prior use does not matter once a mark exists")
        suite.expect(decide(running: 3745, seen: 3741, prior: true, releases: [release(3740), release(3700)])
                        == .record(build: 3745),
                     "\(name): an update whose builds carry no notes stores the build and shows nothing")
        // The release tool only writes entries for real releases, so a
        // changelog may name a build above the running one only in a dry run.
        suite.expect(builds(decide(running: 3745, seen: 3745 - 1, prior: true)) == [3745],
                     "\(name): a release above the running build (3760) is not shown")
    }

    private static func nothingNew(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testNothingNewOrDowngrade"
        suite.expect(decide(running: 3745, seen: 3745, prior: true) == .nothing,
                     "\(name): the same build again shows and stores nothing")
        suite.expect(decide(running: 3720, seen: 3745, prior: true) == .nothing,
                     "\(name): an older build keeps the higher mark and shows nothing")
    }

    private static func switchedOff(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testPopupSwitchedOff"
        suite.expect(decide(running: 3745, seen: 3700, prior: true, enabled: false) == .record(build: 3745),
                     "\(name): switched off, the update counts as read")
        suite.expect(decide(running: 3745, seen: nil, prior: true, enabled: false) == .record(build: 3745),
                     "\(name): switched off, an earlier user is not shown the release either")
    }

    private static func withDefaults(_ body: (UserDefaults) -> Void) {
        // A namespace build.sh sweeps after the run (PreferenceNamespaceTests).
        let suiteName = "com.vorssaint.tests.mixer-whats-new.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        body(defaults)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private static func priorUse(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testPriorUseEvidence"
        withDefaults { defaults in
            suite.expect(!LuskoWhatsNewSupport.hasPriorUse(defaults), "\(name): an empty domain is a clean install")
            defaults.register(defaults: ["hasOnboarded": false])
            suite.expect(!LuskoWhatsNewSupport.hasPriorUse(defaults), "\(name): a registered false is not evidence")
            defaults.set(true, forKey: "hasOnboarded")
            suite.expect(LuskoWhatsNewSupport.hasPriorUse(defaults), "\(name): finished onboarding is evidence")
        }
        withDefaults { defaults in
            defaults.set("3.4.1", forKey: "lastUpdateIntroVersion")
            suite.expect(LuskoWhatsNewSupport.hasPriorUse(defaults), "\(name): a stored launch version is evidence")
        }
    }

    private static func recordNeverLowers(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testRecordNeverLowers"
        suite.expect(LuskoWhatsNewSupport.seenBuildKey == "mixer.whatsNew.seenBuild", "\(name): the key")
        withDefaults { defaults in
            suite.expect(LuskoWhatsNewSupport.seenBuild(defaults) == nil, "\(name): nothing stored reads as nil")
            LuskoWhatsNewSupport.record(3745, in: defaults)
            suite.expect(defaults.integer(forKey: "mixer.whatsNew.seenBuild") == 3745, "\(name): the build is stored")
            LuskoWhatsNewSupport.record(3700, in: defaults)
            suite.expect(LuskoWhatsNewSupport.seenBuild(defaults) == 3745, "\(name): a lower build never lowers it")
            LuskoWhatsNewSupport.record(3760, in: defaults)
            suite.expect(LuskoWhatsNewSupport.seenBuild(defaults) == 3760, "\(name): a higher build raises it")
            defaults.set("3700", forKey: "mixer.whatsNew.seenBuild")
            suite.expect(LuskoWhatsNewSupport.seenBuild(defaults) == nil, "\(name): a string is not a build")
        }
    }

    // MARK: - Words

    private static func words(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testWords"
        suite.expect(LuskoWhatsNewSupport.summary(features: 5, fixes: 2) == "5 new features and 2 bug fixes",
                     "\(name): both counts")
        suite.expect(LuskoWhatsNewSupport.summary(features: 1, fixes: 0) == "1 new feature", "\(name): one feature")
        suite.expect(LuskoWhatsNewSupport.summary(features: 0, fixes: 1) == "1 bug fix", "\(name): one fix")
        suite.expect(LuskoWhatsNewSupport.summary(features: 0, fixes: 0) == "", "\(name): nothing")
        let one = [release(3740, features: ["a", "b"], fixes: ["c"])]
        suite.expect(LuskoWhatsNewSupport.coverage(of: one) == "Build 3740 · 2 new features and 1 bug fix",
                     "\(name): one release, got \(LuskoWhatsNewSupport.coverage(of: one))")
        let three = [release(3740, features: ["a"]), release(3720, features: [], fixes: ["b", "c"]), release(3712)]
        suite.expect(LuskoWhatsNewSupport.coverage(of: three) == "3 builds, 3712 to 3740 · 2 new features and 2 bug fixes",
                     "\(name): several releases, got \(LuskoWhatsNewSupport.coverage(of: three))")
        suite.expect(LuskoWhatsNewSupport.title(of: LuskoRelease(version: "nightly", build: nil, date: nil,
                                                                features: ["x"], fixes: [])) == "nightly",
                     "\(name): an unnumbered release is titled by its version")
        suite.expect(LuskoWhatsNewSupport.runningLine(appName: "Lusko", marketingVersion: "3.4.1", build: 3745)
                        == "Lusko 3.4.1, build 3745", "\(name): running line")
        suite.expect(LuskoWhatsNewSupport.runningLine(appName: "Lusko", marketingVersion: "3.4.1", build: nil)
                        == "Lusko 3.4.1", "\(name): running line with no build")
        let day = LuskoWhatsNewSupport.displayDate("2026-11-02", locale: Locale(identifier: "en_GB"))
        suite.expect(day == "2 Nov 2026", "\(name): medium date, got \(day ?? "nil")")
        suite.expect(LuskoWhatsNewSupport.displayDate("2026-11-2") == nil, "\(name): a short date is refused")
        suite.expect(LuskoWhatsNewSupport.parseDate("2026-02-30") == nil, "\(name): an impossible day is refused")
    }

    /// The file build.sh bundles must be one the app reads.
    private static func repoChangelog(_ suite: TestSuite) {
        let name = "LuskoWhatsNewTests.testRepoChangelogIsReadable"
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("changelog.json")
        guard let raw = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let list = root["releases"] as? [Any] else {
            suite.expect(false, "\(name): changelog.json at the repo root is {\"releases\": [...]}"); return
        }
        suite.expect(LuskoWhatsNewSupport.parse(raw).count == list.count,
                     "\(name): every release in the repo's changelog.json is readable by the app")
    }
}
