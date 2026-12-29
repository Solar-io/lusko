// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Lusko's update check, pure half (LuskoUpdateSupport). Run with
// `./build.sh --test-suite=lusko-update`. Expected values are HARDCODED, never
// derived from the constants under test. Tests/LuskoUpdateMutations.sh breaks
// each rule and names the test that must fail.

import CryptoKit
import Foundation

enum LuskoUpdateTests {
    static func run(_ suite: TestSuite) {
        let downloads = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: downloads) }
        let real = downloads.appendingPathComponent("Lusko-3.4.2-build-7")
        let nested = real.appendingPathComponent("Lusko-3.4.2-build-8")
        let link = downloads.appendingPathComponent("Lusko-3.4.2-build-9")
        try? FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        suite.expect(LuskoUpdateSupport.isRemovableDownload(real, downloads: downloads), "update: its own download is removed")
        suite.expect(!LuskoUpdateSupport.isRemovableDownload(nested, downloads: downloads), "update: only a direct child of Downloads")
        suite.expect(!LuskoUpdateSupport.isRemovableDownload(link, downloads: downloads), "update: a link is not followed")
        suite.expect(!LuskoUpdateSupport.isDownloadFolderName("Lusko-../../x-build-1"), "update: no path in a version")
        suite.run("LuskoUpdateTests.testOldDownloadsCleared") { oldDownloadsCleared(suite) }
        suite.run("LuskoUpdateTests.testFeedAccepted") { feedAccepted(suite) }
        suite.run("LuskoUpdateTests.testFeedRejectsBadShapes") { feedRejectsBadShapes(suite) }
        suite.run("LuskoUpdateTests.testFeedRejectsBadURLs") { feedRejectsBadURLs(suite) }
        suite.run("LuskoUpdateTests.testFeedRejectsBadHashAndSize") { feedRejectsBadHashAndSize(suite) }
        suite.run("LuskoUpdateTests.testBuildOrdering") { buildOrdering(suite) }
        suite.run("LuskoUpdateTests.testClickAction") { clickAction(suite) }
        suite.run("LuskoUpdateTests.testNotice") { notice(suite) }
        suite.run("LuskoUpdateTests.testRunningBuildParsing") { runningBuildParsing(suite) }
        suite.run("LuskoUpdateTests.testCadence") { cadence(suite) }
        suite.run("LuskoUpdateTests.testDownloadVerification") { downloadVerification(suite) }
        suite.run("LuskoUpdateTests.testTeamIDAndBundleChecks") { teamAndBundle(suite) }
        suite.run("LuskoUpdateTests.testDefaultsAndBackup") { defaultsAndBackup(suite) }
        suite.run("LuskoUpdateTests.testFeedConstants") { feedConstants(suite) }
        suite.run("LuskoUpdateTests.testConfigOverrides") { configOverrides(suite) }
        suite.run("LuskoUpdateTests.testDownloadProgress") { downloadProgress(suite) }
        suite.run("LuskoUpdateTests.testReleaseChannelSelection") { releaseChannelSelection(suite) }
        suite.run("LuskoUpdateTests.testReleaseListRejectsMalformedReleases") { releaseListRejectsMalformed(suite) }
        suite.run("LuskoUpdateTests.testManifestMustAgreeWithReleaseList") { manifestMustAgree(suite) }
        suite.run("LuskoUpdateTests.testTamperedAssetIsRejected") { tamperedAssetIsRejected(suite) }
        suite.run("LuskoUpdateTests.testPrereleaseSetting") { prereleaseSetting(suite) }
    }

    private static func oldDownloadsCleared(_ suite: TestSuite) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lusko-old-\(UUID().uuidString)")
        let downloads = root.appendingPathComponent("Downloads")
        let trash = root.appendingPathComponent("Trash")
        let suiteName = "vorss.tests.old-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            try? fm.removeItem(at: root)
            defaults.removePersistentDomain(forName: suiteName)
        }
        func app(_ folder: String, version: String = "3.4.1", build: String, id: String = "cloud.noet.lusko",
                 name: String = "Lusko.app") {
            let contents = downloads.appendingPathComponent("\(folder)/\(name)/Contents")
            try! fm.createDirectory(at: contents, withIntermediateDirectories: true)
            (["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleVersion": build] as NSDictionary)
                .write(to: contents.appendingPathComponent("Info.plist"), atomically: true)
        }
        func file(_ path: String) {
            fm.createFile(atPath: downloads.appendingPathComponent(path).path, contents: Data("x".utf8))
        }
        try! fm.createDirectory(at: trash, withIntermediateDirectories: true)
        app("Lusko-3.4.1-build-4800", build: "4800")                  // old: goes
        app("Lusko-3.4.1-build-4845", build: "4845")                  // old, opened in Finder: goes
        file("Lusko-3.4.1-build-4845/.DS_Store")
        app("Lusko-3.4.1-build-5000", build: "5000")                  // the running build: goes
        app("Lusko-3.4.1-build-5001", build: "5001")                  // downloaded, not installed yet
        app("Lusko-3.4.1-build-4700", build: "4700")                  // a file of the person's inside
        file("Lusko-3.4.1-build-4700/notes.txt")
        app("Lusko-3.4.1-build-4701", build: "4701", id: "com.example.other")
        app("Lusko-3.4.1-build-4702", build: "4600")                  // name and app disagree
        app("Lusko-9.9-build-4703", build: "4703")                    // version disagrees
        app("Lusko-3.4.1-build-4704 copy", build: "4704")
        app("Lusko-3.4.1-build-4705-backup", build: "4705")
        app("lusko-3.4.1-build-4706", build: "4706")
        app("Mixer-3.4.1-build-4707", build: "4707")
        app("Lusko-3.4.1-abc1234", build: "4708")                     // the public zip's own name
        app("Lusko-3.4.1-build-4709", build: "4709", name: "Other.app")
        app("Projects/Lusko-3.4.1-build-4710", build: "4710")         // not directly in Downloads
        app("Lusko-3.4.1-build-4711", build: "4711")                  // the app now running
        app("elsewhere", build: "4712")
        try! fm.createDirectory(at: downloads.appendingPathComponent("Lusko-3.4.1-build-4712"),
                                withIntermediateDirectories: true)    // its app is only a link
        try! fm.createSymbolicLink(at: downloads.appendingPathComponent("Lusko-3.4.1-build-4712/Lusko.app"),
                                   withDestinationURL: downloads.appendingPathComponent("elsewhere/Lusko.app"))
        try! fm.createSymbolicLink(at: downloads.appendingPathComponent("Lusko-3.4.1-build-4713"),
                                   withDestinationURL: downloads.appendingPathComponent("elsewhere"))
        file("Lusko-3.4.1-build-4714")
        file("holiday.jpg")
        let before = Set(try! fm.contentsOfDirectory(atPath: downloads.path))
        let running = downloads.appendingPathComponent("Lusko-3.4.1-build-4711/Lusko.app")

        var moved: [String] = []
        func clear(lastCheck: Date?) {
            LuskoUpdateSupport.clearOldDownloads(in: downloads, runningBuild: 5000, runningApp: running,
                                                 lastCheck: lastCheck, defaults: defaults) {
                moved.append($0.lastPathComponent)
                try fm.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent))
            }
        }
        clear(lastCheck: nil)
        suite.expect(moved.isEmpty, "old downloads: a Mac that never checked for updates is left alone (\(moved))")
        defaults.removeObject(forKey: "mixer.update.clearedOldDownloads")
        clear(lastCheck: Date())
        let expected = ["Lusko-3.4.1-build-4800", "Lusko-3.4.1-build-4845", "Lusko-3.4.1-build-5000"]
        suite.expect(moved == expected, "old downloads: exactly the updater's old folders (got \(moved))")
        let after = Set(try! fm.contentsOfDirectory(atPath: downloads.path))
        suite.expect(after == before.subtracting(expected), "old downloads: everything else stays (\(after.sorted()))")
        app("Lusko-3.4.1-build-4800", build: "4800")
        moved = []
        clear(lastCheck: Date())
        suite.expect(moved.isEmpty, "old downloads: only on the first start")

        // Access denied, at any step, leaves the work for a later launch.
        let key = "mixer.update.clearedOldDownloads"
        let old = downloads.appendingPathComponent("Lusko-3.4.1-build-4800")
        for locked in [downloads, old] {
            defaults.removeObject(forKey: key)
            try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            clear(lastCheck: Date())
            try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            suite.expect(moved.isEmpty && !defaults.bool(forKey: key),
                         "old downloads: unreadable \(locked.lastPathComponent) is not done")
        }
        LuskoUpdateSupport.clearOldDownloads(in: downloads, runningBuild: 5000, runningApp: running,
                                             lastCheck: Date(), defaults: defaults) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        suite.expect(!defaults.bool(forKey: key), "old downloads: a folder that would not move is not done")
        try! fm.removeItem(at: trash.appendingPathComponent("Lusko-3.4.1-build-4800"))
        clear(lastCheck: Date())
        suite.expect(moved == ["Lusko-3.4.1-build-4800"] && defaults.bool(forKey: key),
                     "old downloads: cleared once access is back (got \(moved))")
    }

    static let goodSHA = String(repeating: "ab12", count: 16)

    private static func feedJSON(_ overrides: [String: Any?] = [:]) -> Data {
        var object: [String: Any] = [
            "version": "3.4.1", "build": "ed61f57", "build_number": 1234,
            "sha256": goodSHA, "size": 52_428_800,
            "url": "https://github.com/Solar-io/lusko/releases/download/build-1234/Lusko-3.4.1-ed61f57.zip",
            "released": "2026-10-19T12:00:00Z",
        ]
        for (key, value) in overrides {
            if let value { object[key] = value } else { object.removeValue(forKey: key) }
        }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private static func parse(_ overrides: [String: Any?]) -> Result<LuskoUpdateSupport.Feed, LuskoUpdateSupport.FeedError> {
        LuskoUpdateSupport.parseFeed(feedJSON(overrides))
    }

    private static func isFailure(_ result: Result<LuskoUpdateSupport.Feed, LuskoUpdateSupport.FeedError>) -> Bool {
        if case .failure = result { return true }
        return false
    }

    // MARK: -

    private static func feedAccepted(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testFeedAccepted"
        guard case let .success(feed) = parse([:]) else {
            suite.expect(false, "\(name): a well-formed feed parses"); return
        }
        suite.expect(feed.version == "3.4.1" && feed.build == "ed61f57" && feed.buildNumber == 1234,
                     "\(name): version, build and build_number are read")
        suite.expect(feed.sha256 == goodSHA && feed.size == 52_428_800,
                     "\(name): sha256 and size are read")
        suite.expect(feed.url.absoluteString == "https://github.com/Solar-io/lusko/releases/download/build-1234/Lusko-3.4.1-ed61f57.zip",
                     "\(name): url is read")
        suite.expect(feed.released == "2026-10-19T12:00:00Z", "\(name): released is read")
        if case let .success(upper) = parse(["sha256": goodSHA.uppercased()]) {
            suite.expect(upper.sha256 == goodSHA, "\(name): an upper-case digest is normalised to lower case")
        } else {
            suite.expect(false, "\(name): an upper-case digest is accepted")
        }
        if case let .success(noDate) = parse(["released": nil]) {
            suite.expect(noDate.released == nil, "\(name): released is optional")
        } else {
            suite.expect(false, "\(name): a feed without released still parses")
        }
        // Extra fields a future publisher adds are ignored, not fatal.
        if case .success = parse(["future_field": "x"]) {} else {
            suite.expect(false, "\(name): unknown fields are ignored")
        }
        suite.expect(LuskoUpdateSupport.availableText(feed) == "Update available: 3.4.1 (build 1234)",
                     "\(name): the banner reads 'Update available: <ver> (build N)'")
    }

    private static func feedRejectsBadShapes(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testFeedRejectsBadShapes"
        suite.expect(LuskoUpdateSupport.parseFeed(Data("not json".utf8)) == .failure(.notJSONObject),
                     "\(name): garbage is rejected")
        suite.expect(LuskoUpdateSupport.parseFeed(Data("[1,2]".utf8)) == .failure(.notJSONObject),
                     "\(name): an array is rejected")
        suite.expect(LuskoUpdateSupport.parseFeed(Data()) == .failure(.notJSONObject),
                     "\(name): empty data is rejected")
        suite.expect(LuskoUpdateSupport.parseFeed(Data(repeating: 0x20, count: 70_000)) == .failure(.tooLarge),
                     "\(name): an oversized body is rejected before parsing")
        for key in ["version", "build", "build_number", "sha256", "size", "url"] {
            suite.expect(parse([key: nil]) == .failure(.missing(key)), "\(name): missing \(key) is rejected")
        }
        // build_number is the ordering key: every non-integer shape must fail.
        for (label, value) in [("a string", "1234" as Any), ("a float", 1234.5 as Any),
                               ("a bool", true as Any), ("zero", 0 as Any), ("negative", -5 as Any),
                               ("an array", [1] as Any)] {
            suite.expect(parse(["build_number": value]) == .failure(.invalid("build_number")),
                         "\(name): build_number as \(label) is rejected")
        }
        suite.expect(parse(["version": "3.4 <b>"]) == .failure(.invalid("version")),
                     "\(name): markup in version is rejected")
        suite.expect(parse(["version": ""]) == .failure(.invalid("version")),
                     "\(name): empty version is rejected")
        suite.expect(parse(["build": "a b"]) == .failure(.invalid("build")),
                     "\(name): a space in build is rejected")
        suite.expect(parse(["released": 5]) == .failure(.invalid("released")),
                     "\(name): a non-string released is rejected")
    }

    private static func feedRejectsBadURLs(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testFeedRejectsBadURLs"
        let R = "https://github.com/Solar-io/lusko/releases/download/build-1234/"
        let bad = [
            "http://github.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip",     // not https
            "https://evil.example/Solar-io/lusko/releases/download/build-1234/Lusko.zip",    // other host
            "https://github.com.evil.example/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // suffix trick
            "https://evilgithub.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip",  // prefix trick
            "https://gist.github.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // subdomain
            "https://raw.githubusercontent.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // CDN is a redirect target, not a source
            "https://github.com@evil.example/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // userinfo trick
            "https://user:pw@github.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // credentials
            "https://github.com:8443/Solar-io/lusko/releases/download/build-1234/Lusko.zip", // port
            "https://github.com/evil/lusko/releases/download/build-1234/Lusko.zip",          // another owner
            "https://github.com/Solar-io/other/releases/download/build-1234/Lusko.zip",      // another repo
            "https://github.com/Solar-io/lusko/archive/refs/heads/main.zip",                 // not a release asset
            "https://github.com/Solar-io/lusko/releases/download/../x/Lusko.zip",            // dot-segments
            R + "Lusko.dmg",                                                                  // not a zip
            R + "Lusko.zip?x=1",                                                              // query
            R + "Lusko.zip#frag",                                                             // fragment
            "https://github.com/Solar-io/lusko/releases/download/%2e%2e/Lusko.zip",          // encoded dot-segments
            "https://github.com/Solar-io/lusko/releases/download/.zip",                      // no file name
            "file:///tmp/Lusko.zip", "ftp://github.com/Solar-io/lusko/releases/download/x/Lusko.zip", "",
        ]
        for url in bad {
            suite.expect(parse(["url": url]) == .failure(.invalid("url")), "\(name): rejects \(url)")
        }
        suite.expect(LuskoUpdateSupport.validatedDownloadURL(R + "Lusko.zip") != nil,
                     "\(name): the stable Lusko.zip name is accepted")
        suite.expect(LuskoUpdateSupport.validatedDownloadURL(R + "lusko-feed.json", suffix: ".json") != nil,
                     "\(name): the manifest name is accepted as .json")
        suite.expect(LuskoUpdateSupport.validatedDownloadURL(R + "lusko-feed.json") == nil,
                     "\(name): a .json is not a zip")
        // A zip is downloaded from github.com but GitHub serves it from its CDN: only those hosts may be redirected to.
        suite.expect(LuskoUpdateSupport.isAllowedRedirect(URL(string: R + "x.zip")),
                     "\(name): a redirect inside github.com is allowed")
        suite.expect(LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/1?x=y")),
                     "\(name): GitHub's release-asset CDN is an allowed redirect target")
        suite.expect(LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://objects.githubusercontent.com/x")),
                     "\(name): GitHub's objects CDN is an allowed redirect target")
        suite.expect(LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://api.github.com/repositories/1/releases")),
                     "\(name): the API host is an allowed redirect target")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://evil.githubusercontent.com/x")),
                     "\(name): another githubusercontent.com subdomain is refused")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://github.com.evil.com/x.zip")),
                     "\(name): a look-alike redirect is refused")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "http://github.com/x.zip")),
                     "\(name): a redirect downgrading to http is refused")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://github.com:8443/x.zip")),
                     "\(name): a redirect to a port is refused")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://evil.example/x.zip")),
                     "\(name): a redirect to another host is refused")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(URL(string: "https://lusko.io/lusko/x.zip")),
                     "\(name): the retired lusko.io feed host is no longer trusted")
        suite.expect(!LuskoUpdateSupport.isAllowedRedirect(nil), "\(name): a nil redirect is refused")
    }

    private static func feedRejectsBadHashAndSize(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testFeedRejectsBadHashAndSize"
        for (label, value) in [("short", String(goodSHA.dropLast()) as Any),
                               ("long", goodSHA + "0" as Any),
                               ("non-hex", String(repeating: "zz", count: 32) as Any),
                               ("empty", "" as Any), ("a number", 12 as Any)] {
            suite.expect(parse(["sha256": value]) == .failure(.invalid("sha256")),
                         "\(name): a \(label) sha256 is rejected")
        }
        for (label, value) in [("zero", 0 as Any), ("negative", -1 as Any), ("a string", "100" as Any),
                               ("a float", 1.5 as Any),
                               ("above the 2 GiB cap", 2 * 1024 * 1024 * 1024 + 1 as Any)] {
            suite.expect(parse(["size": value]) == .failure(.invalid("size")),
                         "\(name): a size of \(label) is rejected")
        }
        if case .success = parse(["size": 2 * 1024 * 1024 * 1024]) {} else {
            suite.expect(false, "\(name): a size exactly at the cap is accepted")
        }
    }

    private static func clickAction(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testClickAction"
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 3200, runningBuild: 3186) == .installNewer,
                     "\(name): a newer feed installs")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 3186, runningBuild: 3186) == .upToDate,
                     "\(name): the same build is up to date")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 3100, runningBuild: 3186) == .upToDate,
                     "\(name): an older feed never downgrades")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: nil, runningBuild: 3186) == .checkFailed,
                     "\(name): a failed check is reported, not treated as up to date")
        suite.expect(LuskoUpdateSupport.clickAction(feedBuild: 3200, runningBuild: nil) == .upToDate,
                     "\(name): a bare binary never installs")
        suite.expect(LuskoUpdateSupport.upToDateMessage(version: "3.4.1", build: 3186) == "Version 3.4.1 (build 3186)",
                     "\(name): message carries version and build")
        suite.expect(LuskoUpdateSupport.upToDateMessage(version: "3.4.1", build: nil) == "Version 3.4.1",
                     "\(name): message without a build")
    }

    private static func buildOrdering(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testBuildOrdering"
        suite.expect(LuskoUpdateSupport.isUpdateAvailable(feedBuild: 1235, runningBuild: 1234),
                     "\(name): a higher feed build is an update")
        suite.expect(!LuskoUpdateSupport.isUpdateAvailable(feedBuild: 1234, runningBuild: 1234),
                     "\(name): the same build is not an update")
        suite.expect(!LuskoUpdateSupport.isUpdateAvailable(feedBuild: 1233, runningBuild: 1234),
                     "\(name): an older feed build is never offered (no downgrade)")
        suite.expect(LuskoUpdateSupport.isUpdateAvailable(feedBuild: 1000, runningBuild: 999),
                     "\(name): ordering is numeric, 1000 > 999 (not string order)")
        suite.expect(!LuskoUpdateSupport.isUpdateAvailable(feedBuild: 99, runningBuild: 100),
                     "\(name): 99 < 100 numerically")
        suite.expect(!LuskoUpdateSupport.isUpdateAvailable(feedBuild: 5000, runningBuild: nil),
                     "\(name): an unknown running build never offers")
        suite.expect(!LuskoUpdateSupport.isUpdateAvailable(feedBuild: 5000, runningBuild: 0),
                     "\(name): a zero running build never offers")
    }

    private static func runningBuildParsing(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testRunningBuildParsing"
        suite.expect(LuskoUpdateSupport.runningBuildNumber(infoDictionary: ["CFBundleVersion": "1234"]) == 1234,
                     "\(name): a plain integer string parses")
        for bad in ["", "12x", "1.2", "-4", " 7", "0", "٣"] {
            suite.expect(LuskoUpdateSupport.runningBuildNumber(infoDictionary: ["CFBundleVersion": bad]) == nil,
                         "\(name): '\(bad)' is not a build number")
        }
        suite.expect(LuskoUpdateSupport.runningBuildNumber(infoDictionary: nil) == nil,
                     "\(name): no Info.plist gives nil")
        suite.expect(LuskoUpdateSupport.runningBuildNumber(infoDictionary: ["CFBundleVersion": 12]) == nil,
                     "\(name): a non-string CFBundleVersion gives nil")
    }

    private static func notice(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testNotice"
        let domain = "vorss.tests.lusko-notice.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: domain)!
        defer { d.removePersistentDomain(forName: domain) }
        func claim(_ build: Int, running: Int? = 100, manual: Bool = false) -> Bool {
            LuskoUpdateSupport.claimNotice(feedBuild: build, runningBuild: running, manual: manual, defaults: d)
        }
        suite.expect(!claim(101, manual: true), "\(name): a manual check never notifies")
        suite.expect(!claim(100) && !claim(99) && !claim(101, running: nil), "\(name): only a newer build notifies")
        d.set(false, forKey: "mixer.update.autoCheck")
        suite.expect(!claim(101), "\(name): nothing with automatic checks off")
        d.removeObject(forKey: "mixer.update.autoCheck")
        suite.expect(claim(101), "\(name): a new build notifies")
        suite.expect(!claim(101), "\(name): once per build")
        suite.expect(d.array(forKey: "lusko.update.notifiedBuilds") as? [Int] == [101],
                     "\(name): the build is saved, so a relaunch does not repeat it")
        suite.expect(claim(102), "\(name): the next build notifies")
        suite.expect(!claim(101), "\(name): an earlier announced build stays announced")
        d.set(104, forKey: "lusko.update.leftBuild")
        suite.expect(!claim(104), "\(name): the build gone back from is not announced")
        suite.expect(claim(105), "\(name): a build above it is")
        suite.expect(!SettingsBackupSupport.exportKeys().contains("lusko.update.notifiedBuilds"),
                     "\(name): machine state, not backed up")

        func text(prerelease: Bool, _ language: AppLanguage) -> String {
            var feed = LuskoUpdateSupport.Feed(version: "3.5.0", build: "abc", buildNumber: 101, sha256: "", size: 1,
                                               url: URL(string: "https://github.com/a.zip")!, released: nil)
            feed.isPrerelease = prerelease
            let words = LuskoUpdateSupport.noticeText(feed, language: language)
            return words.title + " | " + words.body
        }
        suite.expect(text(prerelease: false, .enUS) == "Lusko 3.5.0 (build 101) is available | Click to update.",
                     "\(name): names the version and build")
        suite.expect(text(prerelease: false, .de) == "Lusko 3.5.0 (build 101) ist verfügbar | Zum Aktualisieren klicken.",
                     "\(name): German")
        suite.expect(text(prerelease: true, .enUS).hasSuffix("| Pre-release build. Click to update.")
                     && text(prerelease: true, .de).hasSuffix("| Vorabversion. Zum Aktualisieren klicken."),
                     "\(name): a pre-release says so")
    }

    private static func cadence(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testCadence"
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let hours = { (h: Double) in now.addingTimeInterval(-h * 3600) }
        suite.expect(LuskoUpdateSupport.shouldAutoCheck(enabled: true, lastCheck: nil, now: now),
                     "\(name): never checked means check at launch")
        suite.expect(!LuskoUpdateSupport.shouldAutoCheck(enabled: false, lastCheck: nil, now: now),
                     "\(name): switched off never checks")
        suite.expect(!LuskoUpdateSupport.shouldAutoCheck(enabled: false, lastCheck: hours(100), now: now),
                     "\(name): switched off never checks even when stale")
        suite.expect(!LuskoUpdateSupport.shouldAutoCheck(enabled: true, lastCheck: hours(5), now: now),
                     "\(name): 5 hours ago is not yet due")
        suite.expect(LuskoUpdateSupport.shouldAutoCheck(enabled: true, lastCheck: hours(6), now: now),
                     "\(name): exactly 6 hours is due")
        suite.expect(LuskoUpdateSupport.shouldAutoCheck(enabled: true, lastCheck: hours(30), now: now),
                     "\(name): 30 hours is due")
        suite.expect(LuskoUpdateSupport.shouldAutoCheck(enabled: true, lastCheck: hours(-5), now: now),
                     "\(name): a last-check in the future (clock moved) is due")
    }

    private static func downloadVerification(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testDownloadVerification"
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-update-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = Data((0..<3000).map { UInt8($0 % 251) })
        let file = dir.appendingPathComponent("Lusko.zip")
        try? payload.write(to: file)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        func feed(sha: String, size: Int64) -> LuskoUpdateSupport.Feed {
            LuskoUpdateSupport.Feed(version: "3.4.1", build: "a", buildNumber: 5, sha256: sha, size: size,
                                    url: URL(string: "https://github.com/Solar-io/lusko/releases/download/build-1234/Lusko.zip")!, released: nil)
        }
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed(sha: digest, size: 3000)) == nil,
                     "\(name): matching size and digest verify")
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed(sha: digest, size: 3001))
                        == .sizeMismatch(expected: 3001, actual: 3000),
                     "\(name): a size mismatch is refused even when the digest matches")
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed(sha: goodSHA, size: 3000))
                        == .hashMismatch,
                     "\(name): a digest mismatch is refused even when the size matches")
        try? Data(payload.dropLast() + [payload.last! &+ 1]).write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed(sha: digest, size: 3000))
                        == .hashMismatch,
                     "\(name): one flipped byte of the same length is refused")
        suite.expect(LuskoUpdateSupport.verifyDownload(at: dir.appendingPathComponent("missing.zip"),
                                                       against: feed(sha: digest, size: 3000)) == .unreadable,
                     "\(name): a missing file is refused")
    }

    private static func teamAndBundle(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testTeamIDAndBundleChecks"
        let good = "Executable=/x/Lusko\nIdentifier=cloud.noet.lusko\nTeamIdentifier=ZRXRQEURGW\nSealed Resources version=2\n"
        suite.expect(LuskoUpdateSupport.teamIDMatches(codesignOutput: good), "\(name): our team id passes")
        suite.expect(!LuskoUpdateSupport.teamIDMatches(codesignOutput: good.replacingOccurrences(of: "ZRXRQEURGW", with: "ABCDE12345")),
                     "\(name): another team id fails")
        suite.expect(!LuskoUpdateSupport.teamIDMatches(codesignOutput: "TeamIdentifier=ZRXRQEURGWX\n"),
                     "\(name): a longer id with our id as prefix fails")
        suite.expect(!LuskoUpdateSupport.teamIDMatches(codesignOutput: "TeamIdentifier=not set\n"),
                     "\(name): an ad-hoc signature ('not set') fails")
        suite.expect(!LuskoUpdateSupport.teamIDMatches(codesignOutput: "Identifier=cloud.noet.lusko\n"),
                     "\(name): no TeamIdentifier line fails")
        suite.expect(!LuskoUpdateSupport.teamIDMatches(codesignOutput: good + "TeamIdentifier=ABCDE12345\n"),
                     "\(name): two conflicting TeamIdentifier lines fail")
        suite.expect(LuskoUpdateSupport.notarizationTool == "/usr/bin/codesign",
                     "\(name): the notarization check uses a tool every Mac has, not xcrun")
        suite.expect(LuskoUpdateSupport.notarizationArguments(appPath: "/x/Lusko.app")
                        == ["--verify", "--check-notarization", "-R=notarized", "/x/Lusko.app"],
                     "\(name): codesign is asked to require notarization")
        guard case let .success(feed) = parse([:]) else { suite.expect(false, "\(name): fixture feed"); return }
        let info: [String: Any] = ["CFBundleIdentifier": "cloud.noet.lusko", "CFBundleVersion": "1234"]
        suite.expect(LuskoUpdateSupport.bundleMatches(infoDictionary: info, feed: feed),
                     "\(name): the right bundle id and build pass")
        suite.expect(!LuskoUpdateSupport.bundleMatches(
            infoDictionary: ["CFBundleIdentifier": "com.vorssaint.utils", "CFBundleVersion": "1234"], feed: feed),
                     "\(name): upstream's bundle id fails")
        suite.expect(!LuskoUpdateSupport.bundleMatches(
            infoDictionary: ["CFBundleIdentifier": "cloud.noet.lusko.dev", "CFBundleVersion": "1234"], feed: feed),
                     "\(name): the Developer variant's id fails")
        suite.expect(!LuskoUpdateSupport.bundleMatches(
            infoDictionary: ["CFBundleIdentifier": "cloud.noet.lusko", "CFBundleVersion": "1233"], feed: feed),
                     "\(name): a build that is not the one the feed promised fails")
        suite.expect(!LuskoUpdateSupport.bundleMatches(infoDictionary: nil, feed: feed),
                     "\(name): no Info.plist fails")
    }

    private static func defaultsAndBackup(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testDefaultsAndBackup"
        suite.expect(LuskoUpdateSupport.registered["mixer.update.autoCheck"] as? Bool == true,
                     "\(name): the automatic check is registered, default on")
        suite.expect(SettingsBackupSupport.exportKeys().contains("mixer.update.autoCheck"),
                     "\(name): the switch is in the settings backup")
        suite.expect(Defaults.registeredDefaults["mixer.update.autoCheck"] as? Bool == true,
                     "\(name): it is in upstream's registered defaults too")
        let domain = "vorss.tests.lusko-update.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: domain)!
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoUpdateSupport.autoCheckEnabled(defaults: d), "\(name): nothing saved means on")
        d.set(false, forKey: "mixer.update.autoCheck")
        suite.expect(!LuskoUpdateSupport.autoCheckEnabled(defaults: d), "\(name): a saved false turns it off")
        d.set("garbage", forKey: "mixer.update.autoCheck")
        suite.expect(LuskoUpdateSupport.autoCheckEnabled(defaults: d), "\(name): garbage falls back to on")
        suite.expect(LuskoUpdateSupport.lastCheck(defaults: d) == nil, "\(name): no last check means nil")
        d.set(1_800_000_000.0, forKey: "mixer.update.lastCheck")
        suite.expect(LuskoUpdateSupport.lastCheck(defaults: d) == Date(timeIntervalSince1970: 1_800_000_000),
                     "\(name): a saved last check reads back")
        d.set(Double.nan, forKey: "mixer.update.lastCheck")
        suite.expect(LuskoUpdateSupport.lastCheck(defaults: d) == nil, "\(name): a NaN last check is ignored")
        suite.expect(!SettingsBackupSupport.exportKeys().contains("mixer.update.lastCheck"),
                     "\(name): the last-check timestamp is machine state, not backed up")
    }

    private static func downloadProgress(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testDownloadProgress"
        let total: Int64 = 160_000_000
        suite.expect(LuskoUpdateSupport.progressPercent(received: 0, total: total) == 0, "\(name): start is 0")
        suite.expect(LuskoUpdateSupport.progressPercent(received: 67_200_000, total: total) == 42, "\(name): 42 percent")
        suite.expect(LuskoUpdateSupport.progressPercent(received: 159_999_999, total: total) == 99,
                     "\(name): one byte short is held at 99")
        suite.expect(LuskoUpdateSupport.progressPercent(received: total, total: total) == 100, "\(name): complete is 100")
        suite.expect(LuskoUpdateSupport.progressPercent(received: total + 5, total: total) == 100, "\(name): overshoot clamps to 100")
        suite.expect(LuskoUpdateSupport.progressPercent(received: 10, total: 0) == nil, "\(name): unknown total is nil")
        suite.expect(LuskoUpdateSupport.progressPercent(received: -1, total: total) == nil, "\(name): negative is nil")
        suite.expect(LuskoUpdateSupport.updatingLabel(percent: nil) == "Updating…", "\(name): label before first byte")
        suite.expect(LuskoUpdateSupport.updatingLabel(percent: 42) == "Updating… 42%", "\(name): label with percent")
        suite.expect(LuskoUpdateSupport.updatingLabel(percent: 250) == "Updating… 100%", "\(name): label clamps high")
        suite.expect(LuskoUpdateSupport.downloadingRowText(percent: nil) == "Downloading and verifying…", "\(name): row before first byte")
        suite.expect(LuskoUpdateSupport.downloadingRowText(percent: 7) == "Downloading… 7%", "\(name): row with percent")
    }

    private static func feedConstants(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testFeedConstants"
        suite.expect(LuskoUpdateSupport.releasesURL.absoluteString == "https://api.github.com/repos/Solar-io/lusko/releases?per_page=30",
                     "\(name): the only source is the Lusko repo's GitHub releases")
        suite.expect(LuskoUpdateSupport.Config.defaultRepo == "Solar-io/lusko",
                     "\(name): the repo slug constant")
        suite.expect(LuskoUpdateSupport.isAllowedRedirect(LuskoUpdateSupport.releasesURL),
                     "\(name): the release list URL passes its own host rule")
        suite.expect(LuskoUpdateSupport.expectedTeamID == "ZRXRQEURGW"
                        && LuskoUpdateSupport.expectedBundleID == "cloud.noet.lusko",
                     "\(name): the pinned identity is solar.io's team and Lusko's bundle id")
    }

    private static func configOverrides(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testConfigOverrides"
        typealias C = LuskoUpdateSupport.Config
        let def = C.resolve(info: nil)
        suite.expect(def.repo == "Solar-io/lusko"
                        && def.allowedDownloadHosts == ["github.com"]
                        && def.allowedPathPrefix == "/Solar-io/lusko/releases/download/" && def.teamID == "ZRXRQEURGW",
                     "\(name): no keys means Lusko's own repo, host, prefix and team")
        suite.expect(C.resolve(info: [:]) == def, "\(name): an empty dictionary is the default")

        let fork = C.resolve(info: ["LuskoUpdateRepo": "  someone/their-fork.app ", "LuskoUpdateTeamID": "ABCDE12345"])
        suite.expect(fork.releasesURL.absoluteString == "https://api.github.com/repos/someone/their-fork.app/releases?per_page=30"
                        && fork.allowedDownloadHosts == ["github.com"]
                        && fork.allowedPathPrefix == "/someone/their-fork.app/releases/download/" && fork.teamID == "ABCDE12345",
                     "\(name): a valid override sets repo, derived prefix and team")
        let forkAsset = "https://github.com/someone/their-fork.app/releases/download/build-5/App.zip"
        suite.expect(LuskoUpdateSupport.validatedDownloadURL(forkAsset, config: fork) != nil,
                     "\(name): the fork's repo passes")
        suite.expect(LuskoUpdateSupport.validatedDownloadURL("https://github.com/Solar-io/lusko/releases/download/build-5/App.zip", config: fork) == nil,
                     "\(name): Lusko's repo is no longer trusted under a fork config")
        suite.expect(LuskoUpdateSupport.validatedDownloadURL(forkAsset, config: def) == nil,
                     "\(name): the fork repo is not trusted under the default config")
        suite.expect(LuskoUpdateSupport.teamIDMatches(codesignOutput: "TeamIdentifier=ABCDE12345\n", config: fork)
                        && !LuskoUpdateSupport.teamIDMatches(codesignOutput: "TeamIdentifier=ZRXRQEURGW\n", config: fork),
                     "\(name): the fork's team id is the one pinned")

        for bad in ["", "   ", "owner", "owner/", "/name", "a/b/c", "https://github.com/a/b", "a/../b", "../b",
                    "a b/c", "a/b c", "-a/b", "a/b?x=1", "a/b#f", "a%2fb/c", "own er/name", ".//name"] {
            suite.expect(C.resolve(info: ["LuskoUpdateRepo": bad]) == def, "\(name): repo '\(bad)' falls back")
        }
        suite.expect(C.resolve(info: ["LuskoUpdateRepo": 5]) == def, "\(name): a non-string repo falls back")
        for bad in ["abcde12345", "ABCDE1234", "ABCDE123456", "ABCDE-2345", ""] {
            suite.expect(C.resolve(info: ["LuskoUpdateTeamID": bad]).teamID == "ZRXRQEURGW",
                         "\(name): team '\(bad)' falls back")
        }
    }

    // MARK: - GitHub release list (fixture JSON in the shape of GET /repos/<repo>/releases)

    private static let repoBase = "https://github.com/Solar-io/lusko/releases/download/"

    private static func asset(_ tag: String, _ name: String, size: Int = 52_428_800, state: String = "uploaded",
                              url: String? = nil) -> [String: Any] {
        ["name": name, "state": state, "size": size, "content_type": "application/zip",
         "browser_download_url": url ?? "\(repoBase)\(tag)/\(name)"]
    }

    private static func release(build: Int, prerelease: Bool = false, draft: Bool = false, tag: String? = nil,
                                assets: [[String: Any]]? = nil) -> [String: Any] {
        let tag = tag ?? "build-\(build)"
        return ["tag_name": tag, "name": "Lusko 3.4.1 (build \(build))", "draft": draft, "prerelease": prerelease,
                "body": "notes", "published_at": "2026-12-19T12:00:00Z",
                "assets": assets ?? [asset(tag, "Lusko-3.4.1-abc1234.zip"), asset(tag, "lusko-feed.json", size: 300)]]
    }

    private static func list(_ releases: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: releases)
    }

    private static func chosen(_ releases: [[String: Any]], pre: Bool) -> LuskoUpdateSupport.ReleaseChoice? {
        if case .success(let choice) = LuskoUpdateSupport.chooseRelease(list(releases), includePrereleases: pre) { return choice }
        return nil
    }

    private static func releaseChannelSelection(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testReleaseChannelSelection"
        // GitHub lists newest first; the pre-release is the newest build here.
        let mixed = [release(build: 4400, prerelease: true), release(build: 4300), release(build: 4200)]
        suite.expect(chosen(mixed, pre: false)?.buildNumber == 4300,
                     "\(name): the production setting ignores a newer pre-release and takes build 4300")
        suite.expect(chosen(mixed, pre: false)?.isPrerelease == false,
                     "\(name): the production pick is not flagged pre-release")
        suite.expect(chosen(mixed, pre: true)?.buildNumber == 4400 && chosen(mixed, pre: true)?.isPrerelease == true,
                     "\(name): the pre-release setting takes the newer pre-release, flagged")
        // A production build newer than the pre-release wins even with pre-releases on.
        let prodNewer = [release(build: 4500), release(build: 4400, prerelease: true), release(build: 4300)]
        suite.expect(chosen(prodNewer, pre: true)?.buildNumber == 4500,
                     "\(name): with pre-releases on, a newer production build still wins")
        // List order is not trusted: the highest build tag wins.
        let shuffled = [release(build: 4300), release(build: 4400, prerelease: true), release(build: 4100)]
        suite.expect(chosen(shuffled, pre: true)?.buildNumber == 4400,
                     "\(name): the highest build wins whatever the list order")
        suite.expect(chosen(shuffled, pre: false)?.buildNumber == 4300,
                     "\(name): the highest production build wins whatever the list order")
        // Drafts are never offered, on either setting.
        let draft = [release(build: 4600, draft: true), release(build: 4300)]
        suite.expect(chosen(draft, pre: true)?.buildNumber == 4300 && chosen(draft, pre: false)?.buildNumber == 4300,
                     "\(name): a draft is never offered")
        let draftPre = [release(build: 4600, prerelease: true, draft: true)]
        suite.expect(chosen(draftPre, pre: true) == nil, "\(name): a draft pre-release is never offered")
        // Only pre-releases exist: a production install sees nothing.
        let onlyPre = [release(build: 4400, prerelease: true)]
        suite.expect(LuskoUpdateSupport.chooseRelease(list(onlyPre), includePrereleases: false) == .failure(.noEligibleRelease),
                     "\(name): only pre-releases means no update on the production setting")
        suite.expect(LuskoUpdateSupport.chooseRelease(list([]), includePrereleases: true) == .failure(.noEligibleRelease),
                     "\(name): an empty release list means no update")
        // The choice carries the exact asset URLs and size.
        let pick = chosen(mixed, pre: false)
        suite.expect(pick?.tag == "build-4300"
                        && pick?.zipURL.absoluteString == "https://github.com/Solar-io/lusko/releases/download/build-4300/Lusko-3.4.1-abc1234.zip"
                        && pick?.manifestURL.absoluteString == "https://github.com/Solar-io/lusko/releases/download/build-4300/lusko-feed.json"
                        && pick?.zipSize == 52_428_800,
                     "\(name): the choice names the tag's own zip and manifest and the API's size")
        // Ordering still comes from build numbers: a chosen build is offered only when strictly newer.
        suite.expect(LuskoUpdateSupport.isUpdateAvailable(feedBuild: 4300, runningBuild: 4200)
                        && !LuskoUpdateSupport.isUpdateAvailable(feedBuild: 4300, runningBuild: 4300)
                        && !LuskoUpdateSupport.isUpdateAvailable(feedBuild: 4300, runningBuild: 4400),
                     "\(name): a production pick older than the running pre-release is not an update")
    }

    private static func releaseListRejectsMalformed(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testReleaseListRejectsMalformedReleases"
        func alone(_ r: [String: Any]) -> Bool { chosen([r], pre: true) == nil }
        let t = "build-4300"
        suite.expect(chosen([release(build: 4300)], pre: false)?.buildNumber == 4300, "\(name): the fixture itself is accepted")
        for badTag in ["v3.4.1", "build-", "build-0", "build-04300", "build-4300x", "build--1", "BUILD-4300", "build-1234567890"] {
            suite.expect(alone(release(build: 4300, tag: badTag)), "\(name): tag \(badTag) is skipped")
        }
        suite.expect(alone(release(build: 4300, assets: [asset(t, "Lusko-3.4.1-abc1234.zip")])),
                     "\(name): a release with no manifest is skipped")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a release with no zip is skipped")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip"), asset(t, "B.zip"), asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a release with two zips is skipped (no guessing which)")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip"), asset(t, "lusko-feed.json", size: 300),
                                                         asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a release with two manifests is skipped")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip", state: "starter"), asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a zip still uploading is skipped")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip", size: 0), asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a zero-size zip is skipped")
        suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip", size: 3_000_000_000), asset(t, "lusko-feed.json", size: 300)])),
                     "\(name): a zip over the 2 GiB cap is skipped")
        let elsewhere = [
            "https://evil.example/Solar-io/lusko/releases/download/build-4300/A.zip",
            "https://github.com/evil/lusko/releases/download/build-4300/A.zip",
            "https://github.com/Solar-io/lusko/releases/download/build-4301/A.zip",   // another tag's asset
            "https://github.com/Solar-io/lusko/releases/download/build-4300/sub/A.zip",
            "https://github.com/Solar-io/lusko/releases/download/build-4300/B.zip",   // name differs from the asset's name
        ]
        for url in elsewhere {
            suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip", url: url), asset(t, "lusko-feed.json", size: 300)])),
                         "\(name): a zip asset at \(url) is skipped")
            let manifestURL = url.replacingOccurrences(of: "A.zip", with: "lusko-feed.json")
                .replacingOccurrences(of: "B.zip", with: "lusko-feed.json")
            if manifestURL == "https://github.com/Solar-io/lusko/releases/download/build-4300/lusko-feed.json" { continue }  // that one IS the right address
            suite.expect(alone(release(build: 4300, assets: [asset(t, "A.zip"), asset(t, "lusko-feed.json", size: 300, url: manifestURL)])),
                         "\(name): a manifest asset at \(manifestURL) is skipped")
        }
        // A broken newest release must not hide a good older one, and must never be chosen itself.
        let withBroken = [release(build: 4400, assets: []), release(build: 4300)]
        suite.expect(chosen(withBroken, pre: true)?.buildNumber == 4300,
                     "\(name): a malformed newer release is skipped, the good older one is used")
        suite.expect(LuskoUpdateSupport.chooseRelease(Data("{}".utf8), includePrereleases: true) == .failure(.notJSONArray),
                     "\(name): an object (a GitHub error body) is rejected")
        suite.expect(LuskoUpdateSupport.chooseRelease(Data("nope".utf8), includePrereleases: true) == .failure(.notJSONArray),
                     "\(name): garbage is rejected")
        suite.expect(LuskoUpdateSupport.chooseRelease(Data(repeating: 0x20, count: 5 * 1024 * 1024), includePrereleases: true) == .failure(.tooLarge),
                     "\(name): an oversized list is rejected before parsing")
    }

    private static func manifest(_ overrides: [String: Any?] = [:], build: Int = 4300) -> Data {
        var object: [String: Any] = [
            "version": "3.4.1", "build": "abc1234", "build_number": build, "sha256": goodSHA, "size": 52_428_800,
            "url": "\(repoBase)build-\(build)/Lusko-3.4.1-abc1234.zip", "released": "2026-12-19T12:00:00Z",
        ]
        for (key, value) in overrides { if let value { object[key] = value } else { object.removeValue(forKey: key) } }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private static func manifestMustAgree(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testManifestMustAgreeWithReleaseList"
        guard let prod = chosen([release(build: 4300)], pre: false),
              let pre = chosen([release(build: 4400, prerelease: true)], pre: true) else {
            suite.expect(false, "\(name): fixtures choose"); return
        }
        if case let .success(feed) = LuskoUpdateSupport.feed(fromManifest: manifest(), choice: prod) {
            suite.expect(feed.buildNumber == 4300 && feed.sha256 == goodSHA && feed.size == 52_428_800 && !feed.isPrerelease,
                         "\(name): an agreeing manifest becomes a feed carrying its sha256 and size")
        } else { suite.expect(false, "\(name): an agreeing manifest is accepted") }
        if case let .success(feed) = LuskoUpdateSupport.feed(fromManifest: manifest(build: 4400), choice: pre) {
            suite.expect(feed.isPrerelease && LuskoUpdateSupport.availableText(feed) == "Update available: 3.4.1 (build 4400) pre-release",
                         "\(name): a pre-release feed says so in its banner")
        } else { suite.expect(false, "\(name): an agreeing pre-release manifest is accepted") }
        func result(_ overrides: [String: Any?]) -> Result<LuskoUpdateSupport.Feed, LuskoUpdateSupport.FeedError> {
            LuskoUpdateSupport.feed(fromManifest: manifest(overrides), choice: prod)
        }
        suite.expect(result(["build_number": 4400]) == .failure(.invalid("build_number")),
                     "\(name): a manifest for another build than the tag is rejected")
        suite.expect(result(["url": "\(repoBase)build-4300/Other.zip"]) == .failure(.invalid("url")),
                     "\(name): a manifest naming a different zip than the release carries is rejected")
        suite.expect(result(["url": "\(repoBase)build-4400/Lusko-3.4.1-abc1234.zip"]) == .failure(.invalid("url")),
                     "\(name): a manifest naming another release's zip is rejected")
        suite.expect(result(["size": 52_428_801]) == .failure(.invalid("size")),
                     "\(name): a manifest size that differs from the asset's is rejected")
        suite.expect(result(["sha256": "xyz"]) == .failure(.invalid("sha256")),
                     "\(name): a manifest without a valid sha256 is rejected")
        suite.expect(result(["sha256": nil]) == .failure(.missing("sha256")),
                     "\(name): a manifest with no sha256 is rejected, never trusted unhashed")
        suite.expect(result(["url": "https://evil.example/Lusko.zip"]) == .failure(.invalid("url")),
                     "\(name): a manifest naming an off-GitHub zip is rejected")
        // A manifest from release A replayed against release B's list entry is refused.
        suite.expect(LuskoUpdateSupport.feed(fromManifest: manifest(build: 4300), choice: pre) == .failure(.invalid("build_number")),
                     "\(name): an older release's manifest cannot be replayed under a newer release")
    }

    /// The whole pure pipeline on bytes: list, manifest, then the downloaded file.
    private static func tamperedAssetIsRejected(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testTamperedAssetIsRejected"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-update-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = Data((0..<4096).map { UInt8($0 % 241) })
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let releases = [release(build: 4300, assets: [asset("build-4300", "Lusko-3.4.1-abc1234.zip", size: 4096),
                                                      asset("build-4300", "lusko-feed.json", size: 300)])]
        guard let choice = chosen(releases, pre: false),
              case let .success(feed) = LuskoUpdateSupport.feed(
                fromManifest: manifest(["sha256": digest, "size": 4096]), choice: choice) else {
            suite.expect(false, "\(name): the fixture pipeline produces a feed"); return
        }
        let file = dir.appendingPathComponent("Lusko.zip")
        try? payload.write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed) == nil,
                     "\(name): the untouched asset verifies")
        var flipped = payload; flipped[2048] ^= 0x01
        try? flipped.write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed) == .hashMismatch,
                     "\(name): one flipped bit in the asset is rejected")
        try? Data(payload.dropLast(10)).write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed) == .sizeMismatch(expected: 4096, actual: 4086),
                     "\(name): a truncated asset is rejected")
        try? (payload + [0]).write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed) == .sizeMismatch(expected: 4096, actual: 4097),
                     "\(name): an asset with appended bytes is rejected")
        // A mirror swap: another file entirely with the promised size.
        try? Data(repeating: 0x41, count: 4096).write(to: file)
        suite.expect(LuskoUpdateSupport.verifyDownload(at: file, against: feed) == .hashMismatch,
                     "\(name): a different file of the promised size is rejected")
        // A bundle that is not the build the manifest promised is rejected after unzip.
        suite.expect(!LuskoUpdateSupport.bundleMatches(
                        infoDictionary: ["CFBundleIdentifier": "cloud.noet.lusko", "CFBundleVersion": "4299"], feed: feed)
                        && LuskoUpdateSupport.bundleMatches(
                        infoDictionary: ["CFBundleIdentifier": "cloud.noet.lusko", "CFBundleVersion": "4300"], feed: feed),
                     "\(name): the unzipped bundle must be the manifest's build")
    }

    private static func prereleaseSetting(_ suite: TestSuite) {
        let name = "LuskoUpdateTests.testPrereleaseSetting"
        let domain = "vorss.tests.lusko-update-pre.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: domain)!
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoUpdateSupport.includePrereleasesKey == "mixer.update.includePrereleases",
                     "\(name): the key")
        suite.expect(!LuskoUpdateSupport.includePrereleases(defaults: d), "\(name): nothing saved means off")
        d.set(true, forKey: "mixer.update.includePrereleases")
        suite.expect(LuskoUpdateSupport.includePrereleases(defaults: d), "\(name): a saved true turns it on")
        d.set(false, forKey: "mixer.update.includePrereleases")
        suite.expect(!LuskoUpdateSupport.includePrereleases(defaults: d), "\(name): a saved false is off")
        for junk: Any in ["true", "yes", 2, "garbage"] {
            d.set(junk, forKey: "mixer.update.includePrereleases")
            suite.expect(!LuskoUpdateSupport.includePrereleases(defaults: d), "\(name): \(junk) is off, not on")
        }
        // The setting drives selection end to end: a fresh install (nothing saved) never sees the pre-release.
        d.removeObject(forKey: "mixer.update.includePrereleases")
        let releases = [release(build: 4400, prerelease: true), release(build: 4300)]
        let fresh = LuskoUpdateSupport.chooseRelease(list(releases), includePrereleases: LuskoUpdateSupport.includePrereleases(defaults: d))
        suite.expect({ if case .success(let c) = fresh { return c.buildNumber == 4300 }; return false }(),
                     "\(name): a fresh install is offered production build 4300 only")
        d.set(true, forKey: "mixer.update.includePrereleases")
        let opted = LuskoUpdateSupport.chooseRelease(list(releases), includePrereleases: LuskoUpdateSupport.includePrereleases(defaults: d))
        suite.expect({ if case .success(let c) = opted { return c.buildNumber == 4400 }; return false }(),
                     "\(name): after opting in the pre-release is offered")
    }
}
