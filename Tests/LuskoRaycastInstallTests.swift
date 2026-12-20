// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Raycast extension install from Float settings: the pure half (tool search
// order, plan, status, output parsing). Run with `./build.sh --test-suite=lusko-float`.
// Every expectation is a hardcoded value, never derived from the code it pins.

import Foundation

enum LuskoRaycastInstallTests {
    static func run(_ suite: TestSuite) {
        suite.run("RaycastInstallTests.testSearchOrder") { testSearchOrder(suite) }
        suite.run("RaycastInstallTests.testNvmNewestFirstNumeric") { testNvmOrder(suite) }
        suite.run("RaycastInstallTests.testFindTakesFirstExecutable") { testFind(suite) }
        suite.run("RaycastInstallTests.testChildPath") { testChildPath(suite) }
        suite.run("RaycastInstallTests.testStepsOrderAndLimits") { testSteps(suite) }
        suite.run("RaycastInstallTests.testCopyExclusions") { testExclusions(suite) }
        suite.run("RaycastInstallTests.testInitialStatus") { testInitialStatus(suite) }
        suite.run("RaycastInstallTests.testCanStartInstall") { testCanStart(suite) }
        suite.run("RaycastInstallTests.testReadyLine") { testReady(suite) }
        suite.run("RaycastInstallTests.testFailureMessage") { testFailure(suite) }
        suite.run("RaycastInstallTests.testFreshnessDecisions") { testFreshness(suite) }
        suite.run("RaycastInstallTests.testRunnerStaleRefreshIdenticalNoop") { testRunnerFreshness(suite) }
        suite.run("RaycastInstallTests.testStatusText") { testStatusText(suite) }
    }

    private static func testSearchOrder(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testSearchOrder"
        let dirs = LuskoRaycastTools.searchDirs(home: "/Users/u", nvmVersions: ["v18.0.0"])
        let expected = ["/opt/homebrew/bin", "/usr/local/bin", "/Users/u/.nvm/versions/node/v18.0.0/bin",
                        "/Users/u/.volta/bin", "/usr/bin"]
        suite.expect(dirs == expected, "\(name): got \(dirs)")
    }

    private static func testNvmOrder(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testNvmNewestFirstNumeric"
        let dirs = LuskoRaycastTools.searchDirs(home: "/h", nvmVersions: ["v9.11.2", "v20.11.0", "v18.19.1"])
        let nvm = dirs.filter { $0.contains(".nvm") }
        let expected = ["/h/.nvm/versions/node/v20.11.0/bin", "/h/.nvm/versions/node/v18.19.1/bin",
                        "/h/.nvm/versions/node/v9.11.2/bin"]
        suite.expect(nvm == expected, "\(name): 20 before 18 before 9: got \(nvm)")
    }

    private static func testFind(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testFindTakesFirstExecutable"
        let have: Set<String> = ["/usr/local/bin/node", "/usr/bin/node"]
        let hit = LuskoRaycastTools.find("node", in: ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"],
                                         isExecutable: { have.contains($0) })
        suite.expect(hit == "/usr/local/bin/node", "\(name): first directory that has it wins: got \(String(describing: hit))")
        let none = LuskoRaycastTools.find("node", in: ["/opt/homebrew/bin"], isExecutable: { _ in false })
        suite.expect(none == nil, "\(name): nothing executable is nil")
    }

    private static func testChildPath(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testChildPath"
        let path = LuskoRaycastTools.childPath(nodePath: "/opt/homebrew/bin/node",
                                               dirs: ["/opt/homebrew/bin", "/usr/bin"])
        suite.expect(path == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                     "\(name): node's dir first, no duplicates: got \(path)")
        let nvm = LuskoRaycastTools.childPath(nodePath: "/h/.nvm/versions/node/v20/bin/node", dirs: ["/usr/bin"])
        suite.expect(nvm.hasPrefix("/h/.nvm/versions/node/v20/bin:/usr/bin"), "\(name): nvm node dir leads: got \(nvm)")
    }

    private static func testSteps(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testStepsOrderAndLimits"
        let steps = LuskoRaycastPlanner.steps(npm: "/n/npm", npx: "/n/npx", installDir: "/d")
        suite.expect(steps.map(\.kind) == [.copySource, .npmInstall, .rayDevelop], "\(name): order copy, install, develop")
        suite.expect(steps[1].executable == "/n/npm"
                     && steps[1].arguments == ["ci", "--ignore-scripts", "--omit=dev", "--no-audit", "--no-fund"],
                     "\(name): locked, script-free, production-only npm ci: got \(steps[1].arguments)")
        suite.expect(steps[1].arguments.first == "ci", "\(name): ci, never install: got \(steps[1].arguments)")
        suite.expect(steps[1].arguments.contains("--ignore-scripts"), "\(name): lifecycle scripts stay off")
        suite.expect(steps[1].arguments.contains("--omit=dev"), "\(name): devDependencies are not installed")
        suite.expect(steps[2].executable == "/n/npx" && steps[2].arguments == ["--no-install", "ray", "develop"],
                     "\(name): npx --no-install ray develop: got \(steps[2].arguments)")
        suite.expect(steps[2].arguments.first == "--no-install", "\(name): nothing is fetched at run time")
        suite.expect(steps.allSatisfy { $0.workingDirectory == "/d" }, "\(name): every step runs in the install dir")
        suite.expect(steps[1].timeout == 180 && steps[2].timeout == 30 && steps[0].timeout == 30,
                     "\(name): time limits 30 / 180 / 30: got \(steps.map(\.timeout))")
        suite.expect(LuskoRaycastPlanner.installDirectory(home: "/Users/u")
                     == "/Users/u/Library/Application Support/Lusko/raycast-extension",
                     "\(name): stable user-owned directory")
    }

    private static func testExclusions(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testCopyExclusions"
        for skipped in ["node_modules", "dist", "tests", ".DS_Store"] {
            suite.expect(!LuskoRaycastPlanner.isCopied(skipped), "\(name): \(skipped) is not copied")
        }
        for kept in ["src", "assets", "package.json", "tsconfig.json", "README.md"] {
            suite.expect(LuskoRaycastPlanner.isCopied(kept), "\(name): \(kept) is copied")
        }
    }

    private static func testInitialStatus(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testInitialStatus"
        typealias P = LuskoRaycastPlanner
        suite.expect(P.initialStatus(raycastFound: false, nodeFound: true, installedAt: nil) == .raycastNotFound,
                     "\(name): no Raycast")
        suite.expect(P.initialStatus(raycastFound: true, nodeFound: false, installedAt: nil) == .nodeNotFound,
                     "\(name): no node")
        suite.expect(P.initialStatus(raycastFound: false, nodeFound: false, installedAt: nil) == .raycastNotFound,
                     "\(name): Raycast is reported before node")
        suite.expect(P.initialStatus(raycastFound: true, nodeFound: true, installedAt: nil) == .notInstalled,
                     "\(name): ready to install")
        suite.expect(P.initialStatus(raycastFound: false, nodeFound: false, installedAt: "/p") == .installed(path: "/p"),
                     "\(name): an existing install is shown as installed")
    }

    private static func testFreshness(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testFreshnessDecisions"
        typealias F = LuskoRaycastFreshness
        suite.expect(F.evaluate(installed: true, installedHash: "old", bundledHash: "new") == .stale, "\(name): differing hash is stale")
        suite.expect(F.evaluate(installed: true, installedHash: nil, bundledHash: "new") == .stale, "\(name): pre-hash install is stale")
        suite.expect(F.evaluate(installed: true, installedHash: "h", bundledHash: "h") == .current, "\(name): identical is current")
        suite.expect(F.evaluate(installed: false, installedHash: nil, bundledHash: "new") == .notInstalled, "\(name): none installed")
        suite.expect(F.evaluate(installed: true, installedHash: "old", bundledHash: nil) == .current, "\(name): unreadable bundle is left alone")
        typealias S = LuskoRaycastSync
        suite.expect(S.decide(.stale, toolsAvailable: true, alreadyTried: false) == .autoUpdate, "\(name): stale refreshes")
        suite.expect(S.decide(.stale, toolsAvailable: false, alreadyTried: false) == .showOutdated, "\(name): no node shows button")
        suite.expect(S.decide(.stale, toolsAvailable: true, alreadyTried: true) == .showOutdated, "\(name): one try per launch")
        suite.expect(S.decide(.current, toolsAvailable: true, alreadyTried: false) == .none, "\(name): identical is a no-op")
        suite.expect(S.decide(.notInstalled, toolsAvailable: true, alreadyTried: false) == .none, "\(name): not installed is a no-op")
        let P = LuskoRaycastPlanner.self
        suite.expect(P.initialStatus(raycastFound: true, nodeFound: false, installedAt: "/p", outdated: true) == .outdated(path: "/p"),
                     "\(name): outdated install shows outdated")
        suite.expect(P.initialStatus(raycastFound: true, nodeFound: true, installedAt: nil, outdated: true) == .notInstalled,
                     "\(name): no install is never outdated")
        suite.expect(LuskoRaycastStatus.outdated(path: "/p").canStartInstall, "\(name): outdated can update")
        suite.expect(LuskoRaycastStatus.outdated(path: "/p").isOutdated, "\(name): isOutdated")
        suite.expect(LuskoRaycastRowModel(.outdated(path: "/p")).installTitle == "Update", "\(name): button says Update")
        suite.expect(LuskoFloatStrings.raycastStatus(.outdated(path: "/p")) == "Out of date: /p", "\(name): status text")
    }

    /// Real files in scratch directories: a changed bundle file flips an
    /// installed copy to stale; the same bundle is current; no install is not
    /// touched (and nothing is created).
    private static func testRunnerFreshness(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testRunnerStaleRefreshIdenticalNoop"
        let fm = FileManager.default
        let root = NSTemporaryDirectory() + "lusko-ray-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        let bundle = root + "/bundle", install = root + "/installed"
        try? fm.createDirectory(atPath: bundle + "/src", withIntermediateDirectories: true)
        try? "{}".write(toFile: bundle + "/package.json", atomically: true, encoding: .utf8)
        try? "a".write(toFile: bundle + "/src/one.ts", atomically: true, encoding: .utf8)
        try? "x".write(toFile: bundle + "/.DS_Store", atomically: true, encoding: .utf8)
        let runner = LuskoRaycastRunner(home: root, installDir: install)

        suite.expect(runner.freshness(source: bundle) == .notInstalled, "\(name): not installed")
        suite.expect(!fm.fileExists(atPath: install), "\(name): nothing created for a missing install")

        guard let h1 = runner.fingerprint(of: bundle) else { suite.expect(false, "\(name): fingerprint"); return }
        try? fm.createDirectory(atPath: install, withIntermediateDirectories: true)
        try? "t".write(toFile: install + "/" + LuskoRaycastRunner.marker, atomically: true, encoding: .utf8)
        suite.expect(runner.freshness(source: bundle) == .stale, "\(name): installed copy with no recorded hash is stale")
        try? h1.write(toFile: install + "/" + LuskoRaycastRunner.hashFile, atomically: true, encoding: .utf8)
        suite.expect(runner.freshness(source: bundle) == .current, "\(name): identical is current")

        try? "x2".write(toFile: bundle + "/.DS_Store", atomically: true, encoding: .utf8)
        try? fm.createDirectory(atPath: bundle + "/node_modules", withIntermediateDirectories: true)
        try? "n".write(toFile: bundle + "/node_modules/n.js", atomically: true, encoding: .utf8)
        suite.expect(runner.freshness(source: bundle) == .current, "\(name): excluded names do not count")

        try? "b".write(toFile: bundle + "/src/one.ts", atomically: true, encoding: .utf8)
        suite.expect(runner.freshness(source: bundle) == .stale, "\(name): a changed bundled file is stale")
        suite.expect(runner.fingerprint(of: bundle) != h1, "\(name): fingerprint changed")
        try? "{}".write(toFile: bundle + "/src/new-command.ts", atomically: true, encoding: .utf8)
        let (status, action) = runner.syncPlan(source: bundle, alreadyTried: false)
        suite.expect(status.isOutdated, "\(name): status reports outdated:\(status)")
        suite.expect(action == .autoUpdate || action == .showOutdated, "\(name): stale never yields none: \(action)")
        suite.expect(runner.freshness(source: "/nonexistent-\(UUID().uuidString)") == .current, "\(name): unreadable bundle left alone")
    }

    private static func testCanStart(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testCanStartInstall"
        suite.expect(!LuskoRaycastStatus.installing("x").canStartInstall, "\(name): not while installing")
        suite.expect(!LuskoRaycastStatus.raycastNotFound.canStartInstall, "\(name): not without Raycast")
        suite.expect(!LuskoRaycastStatus.nodeNotFound.canStartInstall, "\(name): not without node")
        suite.expect(LuskoRaycastStatus.notInstalled.canStartInstall, "\(name): fresh")
        suite.expect(LuskoRaycastStatus.installed(path: "/p").canStartInstall, "\(name): reinstall")
        suite.expect(LuskoRaycastStatus.failed("e").canStartInstall, "\(name): retry after failure")
    }

    private static func testReady(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testReadyLine"
        suite.expect(LuskoRaycastOutput.isReadyLine("ready  - built extension successfully"), "\(name): the real line")
        suite.expect(LuskoRaycastOutput.isReadyLine("\u{1B}[32mready\u{1B}[0m  - built extension successfully"),
                     "\(name): colour codes ignored")
        suite.expect(!LuskoRaycastOutput.isReadyLine("info  - compiled entry points"), "\(name): info is not ready")
        suite.expect(!LuskoRaycastOutput.isReadyLine("error - build failed, ready to retry"), "\(name): error is not ready")
        suite.expect(!LuskoRaycastOutput.isReadyLine("ready  - building"), "\(name): ready without success is not ready")
        let log = "info  - entry points []\ninfo  - compiled entry points\nready  - built extension successfully\n"
        suite.expect(LuskoRaycastOutput.containsReady(log), "\(name): found among lines")
        suite.expect(!LuskoRaycastOutput.containsReady("info  - compiled entry points\n"), "\(name): absent")
    }

    private static func testFailure(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testFailureMessage"
        let timed = LuskoRaycastOutput.failureMessage(stderr: "x", stdout: "", exitCode: nil, timedOut: true, step: "npm install")
        suite.expect(timed == "npm install did not finish in time and was stopped.", "\(name): timeout text: got \(timed)")
        let err = (1...12).map { "line \($0)" }.joined(separator: "\n")
        let msg = LuskoRaycastOutput.failureMessage(stderr: err, stdout: "ignored", exitCode: 1, timedOut: false, step: "npm install")
        suite.expect(msg.hasPrefix("npm install failed (exit 1):\n"), "\(name): header: got \(msg)")
        suite.expect(msg.hasSuffix("line 12") && msg.contains("line 5") && !msg.contains("line 4\n"),
                     "\(name): last 8 lines kept, earlier dropped: got \(msg)")
        suite.expect(!msg.contains("ignored"), "\(name): stderr preferred over stdout")
        let fallback = LuskoRaycastOutput.failureMessage(stderr: "  \n", stdout: "boom", exitCode: 2, timedOut: false, step: "ray develop")
        suite.expect(fallback == "ray develop failed (exit 2):\nboom", "\(name): empty stderr falls back to stdout: got \(fallback)")
        let colour = LuskoRaycastOutput.failureMessage(stderr: "\u{1B}[31merror\u{1B}[0m nope", stdout: "", exitCode: 1, timedOut: false, step: "s")
        suite.expect(colour == "s failed (exit 1):\nerror nope", "\(name): colour stripped: got \(colour)")
        let none = LuskoRaycastOutput.failureMessage(stderr: "", stdout: "", exitCode: 7, timedOut: false, step: "s")
        suite.expect(none == "s failed (exit 7) with no output.", "\(name): silent failure: got \(none)")
        let big = LuskoRaycastOutput.failureMessage(stderr: String(repeating: "x", count: 2000), stdout: "", exitCode: 1, timedOut: false, step: "s")
        suite.expect(big.count < 700, "\(name): length capped: got \(big.count)")
    }

    private static func testStatusText(_ suite: TestSuite) {
        let name = "RaycastInstallTests.testStatusText"
        typealias S = LuskoFloatStrings
        suite.expect(S.raycastNote.contains("downloads the extension's locked npm packages from the npm registry")
                     && S.raycastNote.contains("runs the Raycast CLI"), "\(name): the note says what runs and what is downloaded")
        suite.expect(S.raycastStatus(.raycastNotFound) == "Raycast not found in /Applications.", "\(name): raycast")
        suite.expect(S.raycastStatus(.nodeNotFound) == "Node.js not found.", "\(name): node")
        suite.expect(S.raycastStatus(.notInstalled) == "Not installed.", "\(name): not installed")
        suite.expect(S.raycastStatus(.installing("Running npm install…")) == "Installing… Running npm install…", "\(name): installing")
        suite.expect(S.raycastStatus(.installed(path: "/p")) == "Installed: /p", "\(name): installed shows the path")
        suite.expect(S.raycastStatus(.failed("npm install failed (exit 1):\nE404")) == "Failed: npm install failed (exit 1):\nE404",
                     "\(name): failure shows the real text")
    }
}
