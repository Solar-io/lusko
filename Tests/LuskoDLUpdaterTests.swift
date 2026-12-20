// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice D5: the engine updater (docs/lusko/WPI-DOWNLOADER.md section 10). Part of
// `./build.sh --test-suite=lusko-downloader` (LuskoDLTests.run calls LuskoDLUpdaterTests.run).
//
//   * pure parts on REAL captured GitHub data (Tests/Fixtures/ytdlp-release-latest.json and
//     ytdlp-SHA2-256SUMS, captured 2026-10-17): version compare, sums lookup, release parsing,
//     host pinning, pointer and resolution;
//   * the orchestration against a fake network and a fake installer, so every failure branch is
//     reachable and each one is asserted to leave the engine in use unchanged;
//   * the real installer pieces (symlink repair, Mach-O detection, ad-hoc signing with the real
//     codesign, the self-test against fake yt-dlp scripts).
//
// The real network is Tests/LuskoDownloaderUpdaterLiveTests.sh.
// Every expectation is a hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoDLUpdaterTests {
    static func run(_ suite: TestSuite) {
        suite.run("UpdaterTests.testVersionsParseStrictlyAndCompareNumerically") { testVersions(suite) }
        suite.run("UpdaterTests.testSumsFileLookupOnTheRealFile") { testSums(suite) }
        suite.run("UpdaterTests.testReleaseJSONOnTheRealResponse") { testReleaseParse(suite) }
        suite.run("UpdaterTests.testHostPinning") { testHosts(suite) }
        suite.run("UpdaterTests.testPointerAndResolution") { testStore(suite) }
        suite.run("UpdaterTests.testPruneKeepsTwoAndTheCurrentOne") { testPrune(suite) }
        suite.run("UpdaterTests.testScheduleIsDailyAndOptional") { testSchedule(suite) }
        suite.run("UpdaterTests.testInstallSwitchesTheEngineAndKeepsTheBundledOne") { testInstall(suite) }
        suite.run("UpdaterTests.testNoNewerReleaseDownloadsNothing") { testUpToDate(suite) }
        suite.run("UpdaterTests.testChecksumMismatchKeepsNothing") { testChecksumMismatch(suite) }
        suite.run("UpdaterTests.testMissingSumsLineKeepsNothing") { testMissingSums(suite) }
        suite.run("UpdaterTests.testSelfTestFailureRollsBack") { testSelfTestRollback(suite) }
        suite.run("UpdaterTests.testUnpackAndPrepareFailuresRollBack") { testUnpackPrepareFailures(suite) }
        suite.run("UpdaterTests.testRefusedHostsAndBadReleasesDownloadNothing") { testRefusals(suite) }
        suite.run("UpdaterTests.testNetworkFailuresAreRecorded") { testNetworkFailures(suite) }
        suite.run("UpdaterTests.testThirdInstallPrunesToTwoVersions") { testThirdInstall(suite) }
        suite.run("UpdaterTests.testResolvingEngineUsesTheUpdatedOneThenFallsBack") { testResolvingEngine(suite) }
        suite.run("UpdaterTests.testFrameworkSymlinkRepairAndMachODetection") { testRepairAndMachO(suite) }
        suite.run("UpdaterTests.testRealCodesignRecipeProducesAVerifiableTree") { testRealSigning(suite) }
        suite.run("UpdaterTests.testSelfTestAgainstFakeEngines") { testSelfTest(suite) }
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

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    private static func fixtureData(_ name: String) -> Data { (try? Data(contentsOf: fixtures.appendingPathComponent(name))) ?? Data() }
    private static func fixtureText(_ name: String) -> String { String(decoding: fixtureData(name), as: UTF8.self) }

    private static func tempDirectory(_ label: String = "upd") -> String {
        let path = NSTemporaryDirectory() + "luskodl-\(label)-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private static func version(_ text: String) -> LuskoDLEngineVersion { LuskoDLEngineVersion(text)! }

    /// A release JSON for `tag` in the real shape (only the fields Lusko reads).
    private static func releaseJSON(tag: String, draft: Bool = false, prerelease: Bool = false,
                                    zipURL: String? = nil, includeSums: Bool = true) -> Data {
        func asset(_ name: String, _ url: String) -> [String: Any] {
            ["name": name, "browser_download_url": url, "size": 1, "state": "uploaded"]
        }
        let base = "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)/"
        var assets = [asset("yt-dlp_macos.zip", zipURL ?? base + "yt-dlp_macos.zip"), asset("yt-dlp_macos", base + "yt-dlp_macos")]
        if includeSums { assets.append(asset("SHA2-256SUMS", base + "SHA2-256SUMS")) }
        let object: [String: Any] = ["tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": assets]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private static func sha256Hex(_ data: Data) -> String {
        let file = URL(fileURLWithPath: NSTemporaryDirectory() + "luskodl-hash-" + UUID().uuidString)
        try? data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return LuskoDLChecksums.sha256(ofFile: file) ?? ""
    }

    // MARK: - Fakes

    private final class FakeNetwork: LuskoDLUpdateNetwork, @unchecked Sendable {
        private let lock = NSLock()
        var releaseJSON: Data
        var releaseError: Error?
        /// What the zip contains, and whether the sums file lists its real hash.
        var zipBytes = Data("fake-zip-bytes".utf8)
        var sumsListsRealHash = true
        var sumsOverride: String?
        var downloadError: Error?
        private(set) var downloaded: [URL] = []
        private func note(_ url: URL) { lock.lock(); downloaded.append(url); lock.unlock() }

        init(releaseJSON: Data) { self.releaseJSON = releaseJSON }

        func latestReleaseJSON() async throws -> Data {
            if let releaseError { throw releaseError }
            return releaseJSON
        }

        func download(_ url: URL, to file: URL) async throws {
            note(url)
            if let downloadError { throw downloadError }
            if url.lastPathComponent == "SHA2-256SUMS" {
                let hash = sumsListsRealHash ? LuskoDLUpdaterTests.sha256Hex(zipBytes) : String(repeating: "0", count: 64)
                let text = sumsOverride ?? "\(String(repeating: "a", count: 64))  yt-dlp_macos\n\(hash)  yt-dlp_macos.zip\n"
                try Data(text.utf8).write(to: file)
            } else {
                try zipBytes.write(to: file)
            }
        }
    }

    private final class FakeInstaller: LuskoDLEngineInstaller, @unchecked Sendable {
        var unpackFails = false
        var prepareFails = false
        var selfTest: LuskoDLSelfTestResult = .passed
        private let lock = NSLock()
        private(set) var calls: [String] = []
        private func note(_ call: String) { lock.lock(); calls.append(call); lock.unlock() }

        func unpack(zip: URL, into directory: URL) async throws {
            note("unpack")
            if unpackFails { throw LuskoDLUpdateFailure.unpackFailed }
            let exe = directory.appendingPathComponent("yt-dlp_macos")
            try Data("#!/bin/sh\necho fake\n".utf8).write(to: exe)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        }

        func prepare(directory: URL) async throws {
            note("prepare")
            if prepareFails { throw LuskoDLUpdateFailure.prepareFailed }
        }

        func selfTest(executable: URL, expectedVersion: LuskoDLEngineVersion) async -> LuskoDLSelfTestResult {
            note("selfTest:" + expectedVersion.text)
            return selfTest
        }
    }

    private struct Rig {
        let root: String
        let store: LuskoDLEngineStore
        let network: FakeNetwork
        let installer: FakeInstaller
        let updater: LuskoDLUpdater
        let bundled = LuskoDLHelpers(ytdlp: "/B/yt-dlp_macos", ffmpegDirectory: "/B")
    }

    private static func makeRig(tag: String, json: Data? = nil) -> Rig {
        let root = tempDirectory() + "/engine"
        let store = LuskoDLEngineStore(root: root)
        let network = FakeNetwork(releaseJSON: json ?? releaseJSON(tag: tag))
        let installer = FakeInstaller()
        let scratch = URL(fileURLWithPath: tempDirectory("scratch"))
        return Rig(root: root, store: store, network: network, installer: installer,
                   updater: LuskoDLUpdater(store: store, network: network, installer: installer,
                                           scratchDirectory: scratch, now: { Date(timeIntervalSince1970: 1_800_000_000) }))
    }

    /// Installs `tag` straight into a store the way a finished update leaves it.
    private static func seedInstalled(_ store: LuskoDLEngineStore, _ tag: String, current: Bool) {
        let v = version(tag)
        try? FileManager.default.createDirectory(atPath: store.directory(for: v), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: store.executable(for: v), contents: Data("#!/bin/sh\n".utf8),
                                       attributes: [.posixPermissions: 0o755])
        try? store.markUsable(v)
        if current { try? store.setPointer(v) }
    }

    private static func run(_ rig: Rig, bundled: String? = "2026.08.19", force: Bool = false) -> LuskoDLUpdater.Report {
        let updater = rig.updater
        let bundledVersion = bundled.flatMap(LuskoDLEngineVersion.init)
        return blocking { await updater.checkAndInstall(bundledVersion: bundledVersion, force: force) }
    }

    // MARK: - Pure

    private static func testVersions(_ suite: TestSuite) {
        let name = "UpdaterTests.testVersionsParseStrictlyAndCompareNumerically"
        suite.expect(LuskoDLEngineVersion("2026.08.19")?.text == "2026.08.19", "\(name): a plain date parses")
        suite.expect(LuskoDLEngineVersion("2026.08.19.123456")?.text == "2026.08.19.123456", "\(name): a same-day revision parses")
        for bad in ["", "2026.8.19", "26.08.19", "2026.13.01", "2026.00.10", "2026.08.32", "2026.08.19-rc1", "v2026.08.19",
                    "2026.08", "2026.08.19.1.2", "../../etc", "2026.08.19/../x", "2026.08.19 ", "2026.08.19.", "2026.08.19.123456789",
                    "２０２６.08.19", String(repeating: "1", count: 40)] {
            suite.expect(LuskoDLEngineVersion(bad) == nil, "\(name): '\(bad)' is not a version")
        }
        suite.expect(version("2026.08.19") < version("2026.09.01"), "\(name): a later month is newer")
        suite.expect(version("2026.08.19") < version("2027.01.01"), "\(name): a later year is newer")
        suite.expect(!(version("2026.09.01") < version("2026.08.19")), "\(name): and not the other way round")
        suite.expect(version("2026.08.19") < version("2026.08.19.1"), "\(name): a same-day revision is newer than the plain date")
        suite.expect(version("2026.08.19.9") < version("2026.08.19.10"), "\(name): revisions compare as numbers, not text")
        suite.expect(version("2026.08.19") == version("2026.08.19.0"), "\(name): a zero revision equals no revision")
        suite.expect(!(version("2026.08.19") < version("2026.08.19")), "\(name): a version is not newer than itself")
        suite.expect(version("2026.08.19").hashValue == version("2026.08.19.0").hashValue, "\(name): equal versions hash alike")
        suite.expect(["2026.10.02", "2026.08.19", "2026.09.01"].compactMap(LuskoDLEngineVersion.init).sorted().map(\.text)
                        == ["2026.08.19", "2026.09.01", "2026.10.02"], "\(name): sorting orders by date")
    }

    private static func testSums(_ suite: TestSuite) {
        let name = "UpdaterTests.testSumsFileLookupOnTheRealFile"
        let sums = fixtureText("ytdlp-SHA2-256SUMS")
        suite.expect(sums.count > 500, "\(name): the real sums file loaded")
        suite.expect(LuskoDLChecksums.sha256(for: "yt-dlp_macos.zip", in: sums)
                        == "07e54b0865303c864006925913bce2604f8ee8cc6f18699bac9c309f9328a6d8", "\(name): the zip's line")
        suite.expect(LuskoDLChecksums.sha256(for: "yt-dlp_macos", in: sums)
                        == "0f192b7ec147ab6288885d6351d9ab67367640029b4377576ef46dd79cf7b202", "\(name): the onefile line is a different hash")
        suite.expect(LuskoDLChecksums.sha256(for: "yt-dlp_macos.zip.sig", in: sums) == nil, "\(name): a name that is not listed finds nothing")
        suite.expect(LuskoDLChecksums.sha256(for: "macos.zip", in: sums) == nil, "\(name): a name never matches as a suffix")
        let h = String(repeating: "ab", count: 32)
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(h) *f\n") == h, "\(name): binary-mode marker accepted")
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(h.uppercased())  f\n") == h, "\(name): upper-case hex is normalised")
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(String(h.dropLast()))  f\n") == nil, "\(name): a short hash is refused")
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(String(repeating: "zz", count: 32))  f\n") == nil, "\(name): non-hex is refused")
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(h)f\n") == nil, "\(name): no separator, no match")
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "") == nil, "\(name): an empty file finds nothing")
        // First matching line wins, a later line cannot replace it.
        let other = String(repeating: "cd", count: 32)
        suite.expect(LuskoDLChecksums.sha256(for: "f", in: "\(h)  f\n\(other)  f\n") == h, "\(name): the first line for a name wins")
    }

    private static func testReleaseParse(_ suite: TestSuite) {
        let name = "UpdaterTests.testReleaseJSONOnTheRealResponse"
        let real = try? LuskoDLRelease.parse(fixtureData("ytdlp-release-latest.json"))
        suite.expect(real?.version.text == "2026.08.19", "\(name): tag read from the real response")
        suite.expect(real?.zipURL.absoluteString == "https://github.com/yt-dlp/yt-dlp/releases/download/2026.08.19/yt-dlp_macos.zip", "\(name): zip URL")
        suite.expect(real?.sumsURL.absoluteString == "https://github.com/yt-dlp/yt-dlp/releases/download/2026.08.19/SHA2-256SUMS", "\(name): sums URL")

        func fails(_ data: Data, _ why: String) {
            do { _ = try LuskoDLRelease.parse(data); suite.expect(false, "\(name): \(why) must be refused") }
            catch { suite.expect((error as? LuskoDLUpdateFailure) == .badRelease, "\(name): \(why) is badRelease") }
        }
        fails(Data(), "empty data")
        fails(Data("[1,2]".utf8), "a JSON array")
        fails(releaseJSON(tag: "2026.09.01", draft: true), "a draft")
        fails(releaseJSON(tag: "2026.09.01", prerelease: true), "a prerelease")
        fails(releaseJSON(tag: "../../evil"), "a path-traversal tag")
        fails(releaseJSON(tag: "latest"), "a non-date tag")
        fails(releaseJSON(tag: "2026.09.01", includeSums: false), "a release with no sums asset")
        fails(releaseJSON(tag: "2026.09.01", zipURL: "https://evil.example/yt-dlp_macos.zip"), "an asset URL on another host")
        fails(releaseJSON(tag: "2026.09.01", zipURL: "https://github.com/evil/evil/releases/download/2026.09.01/yt-dlp_macos.zip"),
              "an asset URL in another repository")
        fails(releaseJSON(tag: "2026.09.01", zipURL: "http://github.com/yt-dlp/yt-dlp/releases/download/2026.09.01/yt-dlp_macos.zip"),
              "a plain-http asset URL")
        let ok = try? LuskoDLRelease.parse(releaseJSON(tag: "2026.09.01"))
        suite.expect(ok?.version.text == "2026.09.01", "\(name): a well-formed synthetic release parses")
    }

    private static func testHosts(_ suite: TestSuite) {
        let name = "UpdaterTests.testHostPinning"
        func request(_ s: String) -> Bool { URL(string: s).map(LuskoDLUpdateHosts.isAllowedRequest) ?? false }
        func redirect(_ s: String) -> Bool { URL(string: s).map(LuskoDLUpdateHosts.isAllowedRedirect) ?? false }
        suite.expect(request("https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"), "\(name): the API host is allowed")
        suite.expect(request("https://github.com/yt-dlp/yt-dlp/releases/download/2026.08.19/SHA2-256SUMS"), "\(name): github.com is allowed")
        suite.expect(request("https://GITHUB.COM/x"), "\(name): host case is ignored")
        suite.expect(!request("http://github.com/x"), "\(name): http is refused")
        suite.expect(!request("https://evil.example/x"), "\(name): another host is refused")
        suite.expect(!request("https://github.com.evil.example/x"), "\(name): a look-alike suffix is refused")
        suite.expect(!request("https://evilgithub.com/x"), "\(name): a look-alike prefix is refused")
        suite.expect(!request("https://github.com@evil.example/x"), "\(name): credentials before the host are refused")
        suite.expect(!request("https://user:pw@github.com/x"), "\(name): credentials are refused")
        suite.expect(!request("https://github.com:8443/x"), "\(name): a non-default port is refused")
        suite.expect(request("https://github.com:443/x"), "\(name): the default port is fine")
        suite.expect(!request("https://raw.githubusercontent.com/x"), "\(name): the CDN is not a REQUEST host")
        suite.expect(!request("file:///etc/passwd"), "\(name): a file URL is refused")
        suite.expect(redirect("https://release-assets.githubusercontent.com/github-production-release-asset/1/2"), "\(name): the asset CDN is an allowed redirect")
        suite.expect(redirect("https://objects.githubusercontent.com/x"), "\(name): objects.githubusercontent.com too")
        suite.expect(redirect("https://github.com/x"), "\(name): a redirect to github.com is fine")
        suite.expect(!redirect("https://githubusercontent.com.evil.example/x"), "\(name): a look-alike CDN is refused")
        suite.expect(!redirect("https://evilgithubusercontent.com/x"), "\(name): a look-alike without the dot is refused")
        suite.expect(!redirect("https://.githubusercontent.com/x"), "\(name): the bare suffix is not a host")
        suite.expect(!redirect("http://objects.githubusercontent.com/x"), "\(name): a redirect to plain http is refused")
        suite.expect(!redirect("https://evil.example/x"), "\(name): a redirect elsewhere is refused")
        suite.expect(LuskoDLUpdateHosts.latestReleaseURL.absoluteString == "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest",
                     "\(name): the one API URL Lusko asks")
    }

    private static func testStore(_ suite: TestSuite) {
        let name = "UpdaterTests.testPointerAndResolution"
        let store = LuskoDLEngineStore(root: tempDirectory() + "/engine")
        let bundled = LuskoDLHelpers(ytdlp: "/B/yt-dlp_macos", ffmpegDirectory: "/B")
        suite.expect(store.pointer() == nil, "\(name): no pointer to start with")
        suite.expect(store.resolve(bundled: bundled) == LuskoDLResolvedEngine(helpers: bundled, updatedVersion: nil), "\(name): nothing installed means the bundled engine")

        seedInstalled(store, "2026.09.01", current: true)
        suite.expect(store.pointer()?.text == "2026.09.01", "\(name): pointer round-trips")
        let resolved = store.resolve(bundled: bundled)
        suite.expect(resolved.updatedVersion == "2026.09.01", "\(name): a usable pointed-at engine is used")
        suite.expect(resolved.helpers.ytdlp == store.root + "/2026.09.01/yt-dlp_macos", "\(name): its executable path")
        suite.expect(resolved.helpers.ffmpegDirectory == "/B", "\(name): ffmpeg always stays the bundled one")

        // Marker gone -> unusable.
        try? FileManager.default.removeItem(atPath: store.root + "/2026.09.01/" + LuskoDLEngineStore.markerName)
        suite.expect(store.resolve(bundled: bundled).updatedVersion == nil, "\(name): without its self-test marker an engine is never used")
        // Marker naming another version -> unusable.
        try? "2026.01.01\n".write(toFile: store.root + "/2026.09.01/" + LuskoDLEngineStore.markerName, atomically: true, encoding: .utf8)
        suite.expect(store.resolve(bundled: bundled).updatedVersion == nil, "\(name): a marker for a different version does not count")
        try? store.markUsable(version("2026.09.01"))
        suite.expect(store.resolve(bundled: bundled).updatedVersion == "2026.09.01", "\(name): and the right marker restores it")
        // Executable bit gone -> unusable.
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.executable(for: version("2026.09.01")))
        suite.expect(store.resolve(bundled: bundled).updatedVersion == nil, "\(name): a non-executable engine is never used")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.executable(for: version("2026.09.01")))

        // A pointer that is not a version cannot reach outside the folder.
        try? "../../etc\n".write(toFile: store.root + "/current", atomically: true, encoding: .utf8)
        suite.expect(store.pointer() == nil, "\(name): a pointer holding a path is read as no pointer")
        suite.expect(store.resolve(bundled: bundled).updatedVersion == nil, "\(name): and resolves to the bundled engine")

        // Pointing at a version that is not installed.
        try? store.setPointer(version("2026.10.01"))
        suite.expect(store.resolve(bundled: bundled).updatedVersion == nil, "\(name): a pointer to a missing engine falls back to bundled")
        store.clearPointer()
        suite.expect(store.pointer() == nil, "\(name): clearPointer removes it")

        // Status round trip.
        let status = LuskoDLUpdateStatus(lastCheck: Date(timeIntervalSince1970: 1_800_000_000), outcome: .failed(.checksumMismatch), version: "2026.09.01")
        store.writeStatus(status)
        let back = store.readStatus()
        suite.expect(back == status && back?.outcome == .failed(.checksumMismatch), "\(name): status round-trips with its failure")
        suite.expect(LuskoDLUpdateStatus(lastCheck: Date(), outcome: .installed, version: "1").outcome == .installed, "\(name): installed outcome")
        suite.expect(LuskoDLUpdateStatus(lastCheck: Date(), outcome: .upToDate, version: "1").outcome == .upToDate, "\(name): upToDate outcome")
    }

    private static func testPrune(_ suite: TestSuite) {
        let name = "UpdaterTests.testPruneKeepsTwoAndTheCurrentOne"
        let store = LuskoDLEngineStore(root: tempDirectory() + "/engine")
        seedInstalled(store, "2026.07.01", current: false)
        seedInstalled(store, "2026.08.01", current: false)
        seedInstalled(store, "2026.09.01", current: false)
        seedInstalled(store, "2026.10.01", current: true)
        // An unfinished install (no marker) and a stray file.
        try? FileManager.default.createDirectory(atPath: store.root + "/2026.10.05", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: store.root + "/notes.txt", contents: Data("keep".utf8))
        store.prune()
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: store.root)) ?? []).sorted()
        suite.expect(left == ["2026.09.01", "2026.10.01", "current", "notes.txt"],
                     "\(name): current and the newest other stay; older versions and the unfinished directory go; files that are not versions stay: \(left)")

        // The current engine is kept even when it is not the newest.
        let store2 = LuskoDLEngineStore(root: tempDirectory() + "/engine")
        seedInstalled(store2, "2026.08.01", current: true)
        seedInstalled(store2, "2026.09.01", current: false)
        seedInstalled(store2, "2026.10.01", current: false)
        store2.prune()
        let left2 = ((try? FileManager.default.contentsOfDirectory(atPath: store2.root)) ?? []).sorted()
        suite.expect(left2 == ["2026.08.01", "2026.10.01", "current"], "\(name): an older current engine survives, with the newest other: \(left2)")
    }

    private static func testSchedule(_ suite: TestSuite) {
        let name = "UpdaterTests.testScheduleIsDailyAndOptional"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        suite.expect(LuskoDLUpdateSchedule.isDue(auto: true, lastCheck: nil, now: now), "\(name): never checked is due")
        suite.expect(!LuskoDLUpdateSchedule.isDue(auto: false, lastCheck: nil, now: now), "\(name): auto off is never due")
        suite.expect(!LuskoDLUpdateSchedule.isDue(auto: true, lastCheck: now.addingTimeInterval(-3600), now: now), "\(name): an hour ago is not due")
        suite.expect(!LuskoDLUpdateSchedule.isDue(auto: true, lastCheck: now.addingTimeInterval(-86_399), now: now), "\(name): 23h59m ago is not due")
        suite.expect(LuskoDLUpdateSchedule.isDue(auto: true, lastCheck: now.addingTimeInterval(-86_400), now: now), "\(name): 24h ago is due")
        suite.expect(LuskoDLUpdateSchedule.isDue(auto: true, lastCheck: now.addingTimeInterval(500), now: now), "\(name): a last check in the future is due, not stuck")
        suite.expect(!LuskoDLUpdateSchedule.isDue(auto: false, lastCheck: now.addingTimeInterval(-999_999), now: now), "\(name): off wins over stale")
    }

    // MARK: - Orchestration

    private static func testInstall(_ suite: TestSuite) {
        let name = "UpdaterTests.testInstallSwitchesTheEngineAndKeepsTheBundledOne"
        let rig = makeRig(tag: "2026.09.01")
        let report = run(rig)
        suite.expect(report.outcome == .installed && report.version == "2026.09.01", "\(name): installed 2026.09.01: \(report)")
        suite.expect(rig.store.pointer()?.text == "2026.09.01", "\(name): current points at it")
        suite.expect(rig.store.isUsable(version("2026.09.01")), "\(name): it carries its marker")
        suite.expect(rig.store.resolve(bundled: rig.bundled).helpers.ytdlp == rig.store.root + "/2026.09.01/yt-dlp_macos", "\(name): the app now resolves the new engine")
        suite.expect(rig.installer.calls == ["unpack", "prepare", "selfTest:2026.09.01"], "\(name): unpack, prepare, then self-test, in that order: \(rig.installer.calls)")
        suite.expect(rig.network.downloaded.map(\.lastPathComponent) == ["SHA2-256SUMS", "yt-dlp_macos.zip"], "\(name): sums then zip downloaded: \(rig.network.downloaded.map(\.lastPathComponent))")
        suite.expect(rig.bundled.ytdlp == "/B/yt-dlp_macos", "\(name): the bundled engine path is untouched")
        let status = rig.store.readStatus()
        suite.expect(status?.outcome == .installed && status?.version == "2026.09.01" && status?.lastCheck == Date(timeIntervalSince1970: 1_800_000_000),
                     "\(name): the status file records the result and the time")
        let scratch = (try? FileManager.default.contentsOfDirectory(atPath: rig.updater.scratchDirectory.path)) ?? ["?"]
        suite.expect(scratch.isEmpty, "\(name): the downloaded zip is deleted afterwards: \(scratch)")
    }

    private static func testUpToDate(_ suite: TestSuite) {
        let name = "UpdaterTests.testNoNewerReleaseDownloadsNothing"
        let same = makeRig(tag: "2026.08.19")
        let r1 = run(same, bundled: "2026.08.19")
        suite.expect(r1.outcome == .upToDate && r1.version == "2026.08.19", "\(name): the same version as bundled is up to date: \(r1)")
        suite.expect(same.network.downloaded.isEmpty && same.installer.calls.isEmpty, "\(name): nothing was downloaded or run")
        suite.expect(same.store.pointer() == nil, "\(name): and no pointer was written")
        suite.expect(same.store.readStatus()?.outcome == .upToDate, "\(name): but the check is recorded")

        let older = makeRig(tag: "2026.07.01")
        suite.expect(run(older, bundled: "2026.08.19").outcome == .upToDate && older.network.downloaded.isEmpty, "\(name): an older release is never installed")

        let installedNewer = makeRig(tag: "2026.09.01")
        seedInstalled(installedNewer.store, "2026.09.01", current: true)
        suite.expect(run(installedNewer, bundled: "2026.08.19").outcome == .upToDate && installedNewer.network.downloaded.isEmpty,
                     "\(name): the already-installed version counts, not just the bundled one")

        let unusableInstalled = makeRig(tag: "2026.09.01")
        seedInstalled(unusableInstalled.store, "2026.09.01", current: true)
        try? FileManager.default.removeItem(atPath: unusableInstalled.store.root + "/2026.09.01/" + LuskoDLEngineStore.markerName)
        suite.expect(run(unusableInstalled, bundled: "2026.08.19").outcome == .installed, "\(name): an installed-but-unusable version does not block reinstalling it")

        let forced = makeRig(tag: "2026.08.19")
        suite.expect(run(forced, bundled: "2026.08.19", force: true).outcome == .installed, "\(name): force installs the same version (the live test)")

        let unknownBundled = makeRig(tag: "2026.09.01")
        suite.expect(run(unknownBundled, bundled: nil).outcome == .installed, "\(name): an unknown bundled version counts any valid release as newer")
    }

    /// Everything a failed update must leave behind: the engine in use unchanged.
    private static func expectUnchanged(_ suite: TestSuite, _ rig: Rig, name: String, previous: String?, newVersion: String) {
        suite.expect(rig.store.pointer()?.text == previous, "\(name): current still names \(previous ?? "nothing"): \(rig.store.pointer()?.text ?? "nil")")
        suite.expect(!FileManager.default.fileExists(atPath: rig.store.directory(for: version(newVersion))), "\(name): the new version's directory was removed")
        suite.expect(rig.store.resolve(bundled: rig.bundled).updatedVersion == previous, "\(name): what the app would run is unchanged")
    }

    private static func testChecksumMismatch(_ suite: TestSuite) {
        let name = "UpdaterTests.testChecksumMismatchKeepsNothing"
        let rig = makeRig(tag: "2026.09.01")
        rig.network.sumsListsRealHash = false
        let report = run(rig)
        suite.expect(report.outcome == .failed(.checksumMismatch), "\(name): a zip that does not match the published hash is refused: \(report)")
        suite.expect(rig.installer.calls.isEmpty, "\(name): nothing was unpacked, signed or run: \(rig.installer.calls)")
        expectUnchanged(suite, rig, name: name, previous: nil, newVersion: "2026.09.01")
        suite.expect(rig.store.readStatus()?.outcome == .failed(.checksumMismatch), "\(name): the refusal is recorded for the Settings page")

        // A tampered download after a good install leaves the good install alone.
        let rig2 = makeRig(tag: "2026.09.01")
        seedInstalled(rig2.store, "2026.08.25", current: true)
        rig2.network.sumsListsRealHash = false
        _ = run(rig2)
        expectUnchanged(suite, rig2, name: name + " (existing install)", previous: "2026.08.25", newVersion: "2026.09.01")
    }

    private static func testMissingSums(_ suite: TestSuite) {
        let name = "UpdaterTests.testMissingSumsLineKeepsNothing"
        let rig = makeRig(tag: "2026.09.01")
        rig.network.sumsOverride = "\(String(repeating: "a", count: 64))  yt-dlp_macos\n"
        let report = run(rig)
        suite.expect(report.outcome == .failed(.badRelease), "\(name): a sums file with no line for the zip is refused: \(report)")
        suite.expect(rig.installer.calls.isEmpty, "\(name): nothing was run")
        expectUnchanged(suite, rig, name: name, previous: nil, newVersion: "2026.09.01")
    }

    private static func testSelfTestRollback(_ suite: TestSuite) {
        let name = "UpdaterTests.testSelfTestFailureRollsBack"
        let rig = makeRig(tag: "2026.09.01")
        seedInstalled(rig.store, "2026.08.25", current: true)
        rig.installer.selfTest = .failed("probe failed")
        let report = run(rig)
        suite.expect(report.outcome == .failed(.selfTestFailed) && report.version == "2026.09.01", "\(name): a failing self-test fails the update: \(report)")
        suite.expect(rig.installer.calls.contains("selfTest:2026.09.01"), "\(name): the self-test ran")
        expectUnchanged(suite, rig, name: name, previous: "2026.08.25", newVersion: "2026.09.01")
        suite.expect(rig.store.isUsable(version("2026.08.25")), "\(name): the previous engine is intact")
        suite.expect(rig.store.readStatus()?.outcome == .failed(.selfTestFailed), "\(name): the failure is recorded")

        let rig2 = makeRig(tag: "2026.09.01")
        rig2.installer.selfTest = .failed("x")
        _ = run(rig2)
        expectUnchanged(suite, rig2, name: name + " (first update)", previous: nil, newVersion: "2026.09.01")
        suite.expect(rig2.store.resolve(bundled: rig2.bundled).helpers == rig2.bundled, "\(name): with nothing installed the bundled engine runs")
    }

    private static func testUnpackPrepareFailures(_ suite: TestSuite) {
        let name = "UpdaterTests.testUnpackAndPrepareFailuresRollBack"
        let unpack = makeRig(tag: "2026.09.01")
        unpack.installer.unpackFails = true
        suite.expect(run(unpack).outcome == .failed(.unpackFailed), "\(name): unpack failure reported")
        expectUnchanged(suite, unpack, name: name + " (unpack)", previous: nil, newVersion: "2026.09.01")

        let prepare = makeRig(tag: "2026.09.01")
        seedInstalled(prepare.store, "2026.08.25", current: true)
        prepare.installer.prepareFails = true
        suite.expect(run(prepare).outcome == .failed(.prepareFailed), "\(name): prepare failure reported")
        suite.expect(!prepare.installer.calls.contains(where: { $0.hasPrefix("selfTest") }), "\(name): a tree that could not be prepared is never run")
        expectUnchanged(suite, prepare, name: name + " (prepare)", previous: "2026.08.25", newVersion: "2026.09.01")
    }

    private static func testRefusals(_ suite: TestSuite) {
        let name = "UpdaterTests.testRefusedHostsAndBadReleasesDownloadNothing"
        let evil = makeRig(tag: "2026.09.01", json: releaseJSON(tag: "2026.09.01", zipURL: "https://evil.example/yt-dlp_macos.zip"))
        suite.expect(run(evil).outcome == .failed(.badRelease), "\(name): a release whose asset points off GitHub is refused")
        suite.expect(evil.network.downloaded.isEmpty, "\(name): and nothing was fetched from it: \(evil.network.downloaded)")

        let draft = makeRig(tag: "2026.09.01", json: releaseJSON(tag: "2026.09.01", draft: true))
        suite.expect(run(draft).outcome == .failed(.badRelease) && draft.network.downloaded.isEmpty, "\(name): a draft is refused")

        let junk = makeRig(tag: "2026.09.01", json: Data("not json".utf8))
        suite.expect(run(junk).outcome == .failed(.badRelease) && junk.network.downloaded.isEmpty, "\(name): unparseable JSON is refused")
        expectUnchanged(suite, junk, name: name, previous: nil, newVersion: "2026.09.01")

        let refused = makeRig(tag: "2026.09.01")
        refused.network.downloadError = LuskoDLUpdateFailure.hostRefused
        suite.expect(run(refused).outcome == .failed(.hostRefused), "\(name): a transport that refuses a redirect is reported as hostRefused")
        expectUnchanged(suite, refused, name: name + " (redirect)", previous: nil, newVersion: "2026.09.01")
    }

    private static func testNetworkFailures(_ suite: TestSuite) {
        let name = "UpdaterTests.testNetworkFailuresAreRecorded"
        let down = makeRig(tag: "2026.09.01")
        down.network.releaseError = URLError(.notConnectedToInternet)
        let r1 = run(down)
        suite.expect(r1.outcome == .failed(.network) && r1.version == nil, "\(name): no network on the release call: \(r1)")
        suite.expect(down.store.readStatus()?.outcome == .failed(.network), "\(name): and it is recorded")

        let mid = makeRig(tag: "2026.09.01")
        mid.network.downloadError = URLError(.timedOut)
        suite.expect(run(mid).outcome == .failed(.network), "\(name): a download that fails is a network failure")
        expectUnchanged(suite, mid, name: name, previous: nil, newVersion: "2026.09.01")
        suite.expect(LuskoDLUpdateFailure.allCases.allSatisfy { !$0.message.isEmpty && !$0.message.contains("Error") }, "\(name): every failure has a plain message")
    }

    private static func testThirdInstall(_ suite: TestSuite) {
        let name = "UpdaterTests.testThirdInstallPrunesToTwoVersions"
        let rig = makeRig(tag: "2026.10.01")
        seedInstalled(rig.store, "2026.08.25", current: false)
        seedInstalled(rig.store, "2026.09.10", current: true)
        let report = run(rig)
        suite.expect(report.outcome == .installed, "\(name): third engine installed: \(report)")
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: rig.store.root)) ?? []).sorted()
        suite.expect(left == ["2026.09.10", "2026.10.01", "current", "status.json"], "\(name): the new one and the one before stay, the oldest goes: \(left)")
        suite.expect(rig.store.pointer()?.text == "2026.10.01", "\(name): current is the newest")
    }

    // MARK: - Resolving engine

    private final class RecordingEngine: LuskoDLDownloading, @unchecked Sendable {
        let helpers: LuskoDLHelpers
        let launchFails: Bool
        let log: Log
        init(_ helpers: LuskoDLHelpers, launchFails: Bool, log: Log) { self.helpers = helpers; self.launchFails = launchFails; self.log = log }
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
            var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
        }
        func probe(url: URL) async -> LuskoDLProbeOutcome {
            log.add("probe:" + helpers.ytdlp)
            return launchFails ? .failed(.engineMissing) : .cancelled
        }
        func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                      onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome {
            log.add("download:" + helpers.ytdlp)
            return launchFails ? .failed(.engineMissing) : .finished(path: nil)
        }
    }

    private static func testResolvingEngine(_ suite: TestSuite) {
        let name = "UpdaterTests.testResolvingEngineUsesTheUpdatedOneThenFallsBack"
        let store = LuskoDLEngineStore(root: tempDirectory() + "/engine")
        let bundled = LuskoDLHelpers(ytdlp: "/B/yt-dlp_macos", ffmpegDirectory: "/B")
        let url = URL(string: "https://example.com/v")!
        let options = LuskoDLOptions(destination: "/D")

        // Nothing installed: bundled.
        let log0 = RecordingEngine.Log()
        let engine0 = LuskoDLResolvingEngine(store: store, bundled: bundled, make: { RecordingEngine($0, launchFails: false, log: log0) })
        _ = blocking { await engine0.probe(url: url) }
        suite.expect(log0.all == ["probe:/B/yt-dlp_macos"], "\(name): bundled engine when nothing is installed: \(log0.all)")

        // Installed and selected: updated, chosen per call (no relaunch).
        seedInstalled(store, "2026.09.01", current: true)
        let newPath = store.root + "/2026.09.01/yt-dlp_macos"
        _ = blocking { await engine0.download(url: url, options: options, onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(log0.all.last == "download:" + newPath, "\(name): after an update the very next job uses the new engine: \(log0.all)")

        // The updated engine cannot launch: bundled retried, pointer dropped.
        let log1 = RecordingEngine.Log()
        let engine1 = LuskoDLResolvingEngine(store: store, bundled: bundled,
                                             make: { RecordingEngine($0, launchFails: $0.ytdlp == newPath, log: log1) })
        let outcome = blocking { await engine1.download(url: url, options: options, onSpawn: { _ in }, onEvent: { _ in }) }
        suite.expect(log1.all == ["download:" + newPath, "download:/B/yt-dlp_macos"], "\(name): the job is retried on the bundled engine: \(log1.all)")
        suite.expect(outcome == .finished(path: nil), "\(name): and the job succeeds")
        suite.expect(store.pointer() == nil, "\(name): the broken update is deselected, so the next job does not try it again")

        // A failure that is NOT 'cannot launch' (e.g. the site said no) never swaps engines.
        seedInstalled(store, "2026.09.02", current: true)
        let log2 = RecordingEngine.Log()
        let failing = LuskoDLResolvingEngine(store: store, bundled: bundled, make: { helpers in
            struct SiteError: LuskoDLDownloading {
                let log: RecordingEngine.Log; let path: String
                func probe(url: URL) async -> LuskoDLProbeOutcome { log.add("probe:" + path); return .failed(.unavailable) }
                func download(url: URL, options: LuskoDLOptions, onSpawn: @escaping @Sendable (Int32) -> Void,
                              onEvent: @escaping @Sendable (LuskoDLLine) -> Void) async -> LuskoDLDownloadOutcome { .failed(.unavailable) }
            }
            return SiteError(log: log2, path: helpers.ytdlp)
        })
        _ = blocking { await failing.probe(url: url) }
        suite.expect(log2.all.count == 1 && store.pointer()?.text == "2026.09.02", "\(name): an ordinary download failure keeps the updated engine selected: \(log2.all)")
    }

    // MARK: - Real installer pieces

    private static func testRepairAndMachO(_ suite: TestSuite) {
        let name = "UpdaterTests.testFrameworkSymlinkRepairAndMachODetection"
        let dir = URL(fileURLWithPath: tempDirectory("tree"))
        let fm = FileManager.default
        let fw = dir.appendingPathComponent("_internal/Python.framework")
        try? fm.createDirectory(at: fw.appendingPathComponent("Versions/3.14/Resources"), withIntermediateDirectories: true)
        try? Data("py".utf8).write(to: fw.appendingPathComponent("Versions/3.14/Python"))
        try? Data("py".utf8).write(to: fw.appendingPathComponent("Python"))                       // upstream's flattened copy
        try? fm.createDirectory(at: fw.appendingPathComponent("Resources"), withIntermediateDirectories: true)   // flattened copy
        try? fm.createDirectory(at: fw.appendingPathComponent("Versions/Current"), withIntermediateDirectories: true) // flattened copy

        do { try LuskoDLEngineInstallerLive.repairFrameworkSymlinks(in: dir) } catch { suite.expect(false, "\(name): repair threw \(error)") }
        func dest(_ rel: String) -> String? { try? fm.destinationOfSymbolicLink(atPath: fw.appendingPathComponent(rel).path) }
        suite.expect(dest("Versions/Current") == "3.14", "\(name): Versions/Current is a symlink to 3.14: \(dest("Versions/Current") ?? "nil")")
        suite.expect(dest("Python") == "Versions/Current/Python", "\(name): Python is a symlink: \(dest("Python") ?? "nil")")
        suite.expect(dest("Resources") == "Versions/Current/Resources", "\(name): Resources is a symlink: \(dest("Resources") ?? "nil")")
        do { try LuskoDLEngineInstallerLive.repairFrameworkSymlinks(in: dir) } catch { suite.expect(false, "\(name): second repair threw \(error)") }
        suite.expect(dest("Python") == "Versions/Current/Python", "\(name): repair is idempotent")

        let broken = URL(fileURLWithPath: tempDirectory("broken"))
        try? fm.createDirectory(at: broken.appendingPathComponent("_internal/Python.framework/Versions/3.14"), withIntermediateDirectories: true)
        var threw = false
        do { try LuskoDLEngineInstallerLive.repairFrameworkSymlinks(in: broken) } catch { threw = true }
        suite.expect(threw, "\(name): a framework without Python/Resources inside its version is refused")
        let none = URL(fileURLWithPath: tempDirectory("noframework"))
        do { try LuskoDLEngineInstallerLive.repairFrameworkSymlinks(in: none); suite.expect(true, "\(name): no framework is fine") }
        catch { suite.expect(false, "\(name): a tree with no framework must not throw") }

        suite.expect(LuskoDLEngineInstallerLive.isMachO(URL(fileURLWithPath: "/bin/ls")), "\(name): /bin/ls is Mach-O")
        suite.expect(!LuskoDLEngineInstallerLive.isMachO(URL(fileURLWithPath: "/etc/hosts")), "\(name): /etc/hosts is not")
        suite.expect(!LuskoDLEngineInstallerLive.isMachO(URL(fileURLWithPath: "/nonexistent/x")), "\(name): a missing file is not")

        // innerMachO leaves out the executable and everything under Python.framework.
        let tree = URL(fileURLWithPath: tempDirectory("inner"))
        try? fm.createDirectory(at: tree.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: tree.appendingPathComponent("_internal/Python.framework"), withIntermediateDirectories: true)
        for rel in ["yt-dlp_macos", "lib/a.so", "lib/b.dylib", "_internal/Python.framework/Python"] {
            try? fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: tree.appendingPathComponent(rel))
        }
        try? Data("text".utf8).write(to: tree.appendingPathComponent("lib/data.txt"))
        let inner = LuskoDLEngineInstallerLive.innerMachO(in: tree).map { $0.deletingLastPathComponent().lastPathComponent + "/" + $0.lastPathComponent }
        suite.expect(inner == ["lib/a.so", "lib/b.dylib"], "\(name): inner Mach-O files are the .so and .dylib only: \(inner)")
    }

    private static func shell(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static func testRealSigning(_ suite: TestSuite) {
        let name = "UpdaterTests.testRealCodesignRecipeProducesAVerifiableTree"
        let tree = URL(fileURLWithPath: tempDirectory("sign"))
        let fm = FileManager.default
        try? fm.createDirectory(at: tree.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try? fm.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: tree.appendingPathComponent("yt-dlp_macos"))
        try? fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: tree.appendingPathComponent("lib/a.so"))
        let signError: String? = blocking {
            do { try await LuskoDLEngineInstallerLive.sign(directory: tree); return nil } catch { return "\(error)" }
        }
        suite.expect(signError == nil, "\(name): sign(directory:) succeeded on a small tree: \(signError ?? "")")
        let main = tree.appendingPathComponent("yt-dlp_macos").path
        suite.expect(shell("/usr/bin/codesign", ["--verify", "--strict", main]).status == 0, "\(name): the executable verifies")
        suite.expect(shell("/usr/bin/codesign", ["--verify", "--strict", tree.appendingPathComponent("lib/a.so").path]).status == 0, "\(name): the inner library verifies")
        let ents = shell("/usr/bin/codesign", ["-d", "--entitlements", "-", main]).output
        suite.expect(ents.contains("com.apple.security.cs.disable-library-validation"), "\(name): the executable carries disable-library-validation")
        suite.expect(!ents.contains("get-task-allow"), "\(name): and not get-task-allow")
        let info = shell("/usr/bin/codesign", ["-dvv", main]).output
        suite.expect(info.contains("Signature=adhoc"), "\(name): the signature is ad-hoc")
        suite.expect(!info.contains("runtime"), "\(name): and does not request the hardened runtime")
        suite.expect(shell(main, ["ok"]).output.contains("ok"), "\(name): the signed executable still runs")
    }

    private static func testSelfTest(_ suite: TestSuite) {
        let name = "UpdaterTests.testSelfTestAgainstFakeEngines"
        func script(version: String, probeBody: String) -> URL {
            let dir = URL(fileURLWithPath: tempDirectory("selftest"))
            let exe = dir.appendingPathComponent("yt-dlp_macos")
            let text = "#!/bin/sh\ncase \"$1\" in\n  --version) echo \(version) ;;\n  *) \(probeBody) ;;\nesac\n"
            try? Data(text.utf8).write(to: exe)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
            return exe
        }
        let installer = LuskoDLEngineInstallerLive(probeURL: "https://example.invalid/v", versionTimeout: 10, probeTimeout: 10)
        func test(_ exe: URL, expect: String = "2026.09.01") -> LuskoDLSelfTestResult {
            blocking { await installer.selfTest(executable: exe, expectedVersion: LuskoDLEngineVersion(expect)!) }
        }
        suite.expect(test(script(version: "2026.09.01", probeBody: "echo '{\"id\":\"abc\",\"title\":\"t\"}'")) == .passed, "\(name): right version and a probe that returns a video passes")
        if case .failed(let why) = test(script(version: "2026.08.19", probeBody: "echo '{\"id\":\"abc\"}'")) {
            suite.expect(why.contains("2026.08.19"), "\(name): a wrong version fails and says which: \(why)")
        } else { suite.expect(false, "\(name): a wrong version must fail") }
        suite.expect(test(script(version: "2026.09.01", probeBody: "exit 1")) != .passed, "\(name): a probe that exits non-zero fails")
        suite.expect(test(script(version: "2026.09.01", probeBody: "echo 'not json'")) != .passed, "\(name): a probe that prints garbage fails")
        suite.expect(test(script(version: "2026.09.01", probeBody: "echo '{\"title\":\"no id\"}'")) != .passed, "\(name): a probe with no video id fails")
        let missing = URL(fileURLWithPath: "/nonexistent/yt-dlp_macos")
        suite.expect(test(missing) != .passed, "\(name): an engine that cannot launch fails")
    }
}
