// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice D5: the engine updater against the REAL GitHub (docs/lusko/WPI-DOWNLOADER.md
// section 10). Run by Tests/LuskoDownloaderUpdaterLiveTests.sh, which sets LUSKO_DL_LIVE_UPDATE=1
// and skips (exit 0, says so) when GitHub is unreachable. Without that variable this suite records
// one SKIP and does nothing, so `./build.sh --test` never touches the network.
//
// What it proves, with nothing faked: the latest-release call, the SHA2-256SUMS and zip downloads
// through the redirect to GitHub's asset CDN, the checksum check, ditto, the signing recipe, the
// self-test (`--version` plus a probe of a public video), the pointer switch, and that the engine
// that is then resolved actually prints the version we installed.

import Foundation

enum LuskoDLUpdaterLiveTests {
    static func run(_ suite: TestSuite) {
        suite.run("UpdaterLiveTests.testRealLatestReleaseInstallsAndRuns") { testLive(suite) }
    }

    private final class Box<T>: @unchecked Sendable { var value: T?; init() {} }

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    private static func testLive(_ suite: TestSuite) {
        let name = "UpdaterLiveTests.testRealLatestReleaseInstallsAndRuns"
        let env = ProcessInfo.processInfo.environment
        guard env["LUSKO_DL_LIVE_UPDATE"] == "1" else {
            print("  SKIP \(name): set LUSKO_DL_LIVE_UPDATE=1 (Tests/LuskoDownloaderUpdaterLiveTests.sh does)")
            suite.expect(true, "\(name): skipped, no network use")
            return
        }
        let root = (env["LUSKO_DL_LIVE_ROOT"] ?? NSTemporaryDirectory() + "luskodl-live-" + UUID().uuidString) + "/engine"
        let store = LuskoDLEngineStore(root: root)
        let updater = LuskoDLUpdater(store: store, network: LuskoDLGitHubNetwork(), installer: LuskoDLEngineInstallerLive())
        // bundledVersion nil + force: install the latest even if it equals the pinned one.
        let report = blocking { await updater.checkAndInstall(bundledVersion: nil, force: true) }
        suite.expect(report.outcome == .installed, "\(name): the latest release installed: \(report)")
        guard report.outcome == .installed, let tag = report.version, let version = LuskoDLEngineVersion(tag) else { return }
        suite.expect(store.pointer() == version, "\(name): current names \(tag)")
        suite.expect(store.isUsable(version), "\(name): the engine carries its self-test marker")

        let bundled = LuskoDLHelpers(ytdlp: "/nonexistent/bundled", ffmpegDirectory: "/nonexistent")
        let resolved = store.resolve(bundled: bundled)
        suite.expect(resolved.updatedVersion == tag, "\(name): the app would run the updated engine")
        let run = blocking {
            await LuskoDLProcessRunner.run(executable: resolved.helpers.ytdlp, arguments: ["--version"],
                                           captureStdout: true, timeout: 30)
        }
        let printed = String(decoding: run.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        suite.expect(run.succeeded && printed == tag, "\(name): the resolved engine prints its version: '\(printed)'")
        suite.expect(store.readStatus()?.outcome == .installed, "\(name): the status file says installed")
        print("  LIVE: installed yt-dlp \(tag) at \(store.directory(for: version))")
        if env["LUSKO_DL_LIVE_ROOT"] == nil { try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent) }
    }
}
