// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2: the supervisor's pure decisions and the rc HTTP framing
// (docs/lusko/WPH-CLOUD-MOUNT.md §8, §11 H2). Run with
// `./build.sh --test-suite=lusko-cloud-mount` (called from `LuskoCloudMountTests.run`,
// so the suite group is unchanged).
//
// The process behaviour (start in under 2 s, 0600 config, orphan adoption, park) is
// NOT here: it is asserted against the real helper by
// `Tools/lusko-wph-live-check.sh --supervisor`.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.
// The mutation that turns each test red is recorded in docs/lusko/WPH-CLOUD-MOUNT.md §15.

import Foundation

enum LuskoCloudSupervisorTests {
    static func run(_ suite: TestSuite) {
        suite.run("HelperTests.testMissingHelperIsUnavailableNotACrash") { testMissingHelper(suite) }
        suite.run("LaunchTests.testRcdArgumentsPointOnlyAtOurOwnFiles") { testRcdArguments(suite) }
        suite.run("LaunchTests.testEnvironmentIsMinimalAndHasNoPassphrase") { testEnvironment(suite) }
        suite.run("LaunchTests.testPassphraseGoesToStdinAsLines") { testStdin(suite) }
        suite.run("LaunchTests.testOrphanExpectationMatchesTheArgvWeLaunch") { testOrphanMatchesLaunch(suite) }
        suite.run("LaunchTests.testBundleIdentifierPicksVariant") { testVariant(suite) }
        suite.run("ConfigFileTests.testOnlyEncryptedConfigIsAccepted") { testConfigClassify(suite) }
        suite.run("HTTPTests.testRequestFraming") { testRequestFraming(suite) }
        suite.run("HTTPTests.testResponseParsing") { testResponseParsing(suite) }
        suite.run("HTTPTests.testDecodeMapsStatusAndErrorField") { testDecode(suite) }
        suite.run("StateTests.testMessagesAreFixedAndSecretFree") { testMessages(suite) }
        suite.run("SyncTests.testIdleLuskoStartsNothing") { testSyncPlan(suite) }
        suite.run("ShutdownTests.testStopRefusedWhileRecordedMountIsInTable") { testShutdown(suite) }
    }

    private static let home = "/Users/tester"

    private static func devPaths() -> LuskoCloudPaths? {
        LuskoCloudPaths.make(variant: .developer, home: home)
    }

    private static let support = "/Users/tester/Library/Application Support/cloud.noet.lusko.dev/cloud"

    // MARK: helper location

    private static func testMissingHelper(_ suite: TestSuite) {
        let name = "HelperTests.testMissingHelperIsUnavailableNotACrash"
        let missing = LuskoRcloneHelperLocation.locate(bundlePath: "/Applications/Lusko.app", isExecutable: { _ in false })
        suite.expect(missing == .missing(expected: "/Applications/Lusko.app/Contents/Helpers/lusko-rclone"),
                     "\(name): no helper file is `missing`, with the path we looked at")
        var asked: [String] = []
        let present = LuskoRcloneHelperLocation.locate(bundlePath: "/Applications/Lusko.app",
                                                       isExecutable: { asked.append($0); return true })
        suite.expect(present == .available(path: "/Applications/Lusko.app/Contents/Helpers/lusko-rclone"),
                     "\(name): an executable helper is `available`")
        suite.expect(asked == ["/Applications/Lusko.app/Contents/Helpers/lusko-rclone"],
                     "\(name): only the bundled helper path is asked about, never PATH or Homebrew: \(asked)")
        suite.expect(LuskoRcloneState.unavailable(.helperMissing).message == "Cloud Mount unavailable: helper missing",
                     "\(name): the state says so plainly")
    }

    // MARK: launch plan

    private static func testRcdArguments(_ suite: TestSuite) {
        let name = "LaunchTests.testRcdArgumentsPointOnlyAtOurOwnFiles"
        guard let paths = devPaths() else { suite.expect(false, "\(name): paths"); return }
        let expected = ["rcd",
                        "--rc-addr", "unix://\(support)/rc.sock",
                        "--config", "\(support)/rclone.conf",
                        "--rc-job-expire-duration", "10m",
                        "--cache-dir", "\(support)/cache",
                        "--temp-dir", "\(support)/tmp",
                        "--log-file", "\(support)/logs/rcd.log",
                        "--log-level", "INFO"]
        suite.expect(LuskoRcloneLaunchPlan.rcdArguments(paths: paths) == expected,
                     "\(name): got \(LuskoRcloneLaunchPlan.rcdArguments(paths: paths))")
        suite.expect(!LuskoRcloneLaunchPlan.rcdArguments(paths: paths).contains("--rc-no-auth"),
                     "\(name): the rc endpoint always authenticates")
        suite.expect(LuskoRcloneLaunchPlan.configInitArguments(paths: paths)
                        == ["config", "encryption", "set", "--config", "\(support)/rclone.conf"],
                     "\(name): config init names our config and carries no passphrase")
    }

    private static func testEnvironment(_ suite: TestSuite) {
        let name = "LaunchTests.testEnvironmentIsMinimalAndHasNoPassphrase"
        guard let paths = devPaths() else { suite.expect(false, "\(name): paths"); return }
        let env = LuskoRcloneLaunchPlan.environment(paths: paths, rcUser: "user1", rcPass: "pass1")
        suite.expect(env == ["HOME": "/Users/tester", "PATH": "/usr/bin:/bin",
                             "TMPDIR": "\(support)/tmp",
                             "RCLONE_RC_USER": "user1", "RCLONE_RC_PASS": "pass1"],
                     "\(name): exactly five variables: \(env)")
        suite.expect(!env.keys.contains("RCLONE_CONFIG_PASS") && !env.keys.contains("RCLONE_PASSWORD_COMMAND"),
                     "\(name): the config passphrase is never in the environment")
        suite.expect(LuskoRcloneLaunchPlan.configInitEnvironment(paths: paths)
                        == ["HOME": "/Users/tester", "PATH": "/usr/bin:/bin", "TMPDIR": "\(support)/tmp"],
                     "\(name): config init gets no rc credentials")
    }

    private static func testStdin(_ suite: TestSuite) {
        let name = "LaunchTests.testPassphraseGoesToStdinAsLines"
        let pass = Data("abc_DEF-123".utf8)
        suite.expect(LuskoRcloneLaunchPlan.stdinLine(pass) == Data("abc_DEF-123\n".utf8), "\(name): one line")
        suite.expect(LuskoRcloneLaunchPlan.configInitStdin(pass) == Data("abc_DEF-123\nabc_DEF-123\n".utf8),
                     "\(name): config init is passphrase and confirmation")
        suite.expect(LuskoRcloneLaunchPlan.passphraseIsUsable(pass), "\(name): a base64url passphrase is usable")
        suite.expect(!LuskoRcloneLaunchPlan.passphraseIsUsable(Data("a\nb".utf8)), "\(name): a line break would split the line")
        suite.expect(!LuskoRcloneLaunchPlan.passphraseIsUsable(Data("a\rb".utf8)), "\(name): a carriage return is refused")
        suite.expect(!LuskoRcloneLaunchPlan.passphraseIsUsable(Data([0x61, 0x00])), "\(name): a NUL is refused")
        suite.expect(!LuskoRcloneLaunchPlan.passphraseIsUsable(Data()), "\(name): empty is refused")
    }

    private static func testOrphanMatchesLaunch(_ suite: TestSuite) {
        let name = "LaunchTests.testOrphanExpectationMatchesTheArgvWeLaunch"
        guard let paths = devPaths() else { suite.expect(false, "\(name): paths"); return }
        let helper = "/Applications/Lusko.app/Contents/Helpers/lusko-rclone"
        let expectation = LuskoRcloneLaunchPlan.orphanExpectation(
            paths: paths, recordedPID: 777, ourUID: 501, resolvedHelperPath: helper)
        suite.expect(expectation.socketPath == "unix://\(support)/rc.sock",
                     "\(name): the socket is matched as the whole --rc-addr argument")
        // The argv our own launch produces, as the kernel reports it: helper first.
        let ours = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 777, uid: 501, argv: [helper] + LuskoRcloneLaunchPlan.rcdArguments(paths: paths), executablePath: helper)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(ours, expecting: expectation) == .adopt,
                     "\(name): the rcd we launch is recognised as ours")
        // Stash's rcd: another executable, another socket.
        let stash = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 777, uid: 501,
            argv: ["/Applications/stash.app/Contents/Resources/bin/rclone", "rcd",
                   "--rc-addr", "unix:///Users/tester/Library/Application Support/online.noet.stash/rclone/rc.sock"],
            executablePath: "/Applications/stash.app/Contents/Resources/bin/rclone")
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(stash, expecting: expectation) == .ignore,
                     "\(name): Stash's rcd is never ours")
        // The other variant's rcd shares our executable and our uid but not our socket.
        guard let release = LuskoCloudPaths.make(variant: .release, home: home) else { suite.expect(false, "\(name): release paths"); return }
        let otherVariant = LuskoRcloneSupervisorPolicy.ProcessFacts(
            pid: 777, uid: 501, argv: [helper] + LuskoRcloneLaunchPlan.rcdArguments(paths: release), executablePath: helper)
        suite.expect(LuskoRcloneSupervisorPolicy.decideOrphan(otherVariant, expecting: expectation) == .ignore,
                     "\(name): the other Lusko variant's rcd is not ours either")
    }

    private static func testVariant(_ suite: TestSuite) {
        let name = "LaunchTests.testBundleIdentifierPicksVariant"
        suite.expect(LuskoCloudVariant.forBundleIdentifier("cloud.noet.lusko.dev") == .developer, "\(name): dev bundle")
        suite.expect(LuskoCloudVariant.forBundleIdentifier("cloud.noet.lusko") == .release, "\(name): release bundle")
        suite.expect(LuskoCloudVariant.forBundleIdentifier(nil) == .release, "\(name): no bundle id is release")
        suite.expect(LuskoCloudVariant.forBundleIdentifier("online.noet.stash") == .release, "\(name): a foreign id is release")
        suite.expect(LuskoCloudVariant.forBundleIdentifier("cloud.noet.lusko.dev2") == .release,
                     "\(name): only the exact developer id selects developer paths")
    }

    // MARK: encrypted config

    private static func testConfigClassify(_ suite: TestSuite) {
        let name = "ConfigFileTests.testOnlyEncryptedConfigIsAccepted"
        typealias File = LuskoCloudConfigFile
        suite.expect(File.classify("") == .empty, "\(name): zero bytes may be initialised")
        suite.expect(File.classify("RCLONE_ENCRYPT_V0:\nabcdef\n") == .encrypted, "\(name): the header opens the file")
        suite.expect(File.classify("# Encrypted rclone configuration File\n\nRCLONE_ENCRYPT_V0:\nabc\n") == .encrypted,
                     "\(name): rclone's own comment header is skipped")
        suite.expect(File.classify("RCLONE_ENCRYPT_V0:\r\nabc\r\n") == .encrypted, "\(name): CRLF")
        suite.expect(File.classify("[dropbox]\ntype = dropbox\ntoken = {\"access_token\":\"x\"}\n") == .plaintext,
                     "\(name): a plain config is refused")
        suite.expect(File.classify("[x]\nRCLONE_ENCRYPT_V0:\n") == .plaintext,
                     "\(name): the header later in the file does not make it encrypted")
        suite.expect(File.classify("[0123456789abcdef]\ntype = s3\n") == .plaintext,
                     "\(name): a line break right after 18 characters is not the header")
        suite.expect(File.classify("RCLONE_ENCRYPT_V0:abc") == .plaintext, "\(name): the header must end its line")
        suite.expect(File.classify("  \n") == .plaintext, "\(name): whitespace only is not empty, and is not overwritten")
    }

    // MARK: rc HTTP

    private static func testRequestFraming(_ suite: TestSuite) {
        let name = "HTTPTests.testRequestFraming"
        let body = Data("{}".utf8)
        let bytes = LuskoRcHTTP.request(method: .version, body: body, user: "u", password: "p")
        let expected = "POST /core/version HTTP/1.1\r\nHost: rc.sock\r\nAuthorization: Basic dTpw\r\n"
            + "Content-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
        suite.expect(String(decoding: bytes, as: UTF8.self) == expected,
                     "\(name): got \(String(decoding: bytes, as: UTF8.self).debugDescription)")
        let quit = LuskoRcHTTP.request(method: .quit, body: Data(), user: "u", password: "p")
        suite.expect(String(decoding: quit, as: UTF8.self).hasPrefix("POST /core/quit HTTP/1.1\r\n"),
                     "\(name): the path is the rc method")
    }

    private static func testResponseParsing(_ suite: TestSuite) {
        let name = "HTTPTests.testResponseParsing"
        func parse(_ text: String) -> LuskoRcHTTP.Response? { try? LuskoRcHTTP.parse(Data(text.utf8)) }
        let withLength = parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhelloEXTRA")
        suite.expect(withLength == .init(status: 200, body: Data("hello".utf8)), "\(name): Content-Length bounds the body")
        let chunked = parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n")
        suite.expect(chunked == .init(status: 200, body: Data("hello world".utf8)), "\(name): chunked bodies are joined")
        let hexChunk = parse("HTTP/1.1 200 OK\r\ntransfer-encoding: Chunked\r\n\r\nA\r\n0123456789\r\n0\r\n\r\n")
        suite.expect(hexChunk?.body == Data("0123456789".utf8), "\(name): chunk sizes are hex, header names any case")
        let toEOF = parse("HTTP/1.1 500 Internal Server Error\r\nConnection: close\r\n\r\n{\"error\":\"x\"}")
        suite.expect(toEOF == .init(status: 500, body: Data("{\"error\":\"x\"}".utf8)), "\(name): no length reads to end of stream")
        suite.expect(parse("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nshort") == nil, "\(name): a short body is truncated, not accepted")
        suite.expect(parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhel") == nil, "\(name): a cut chunk is rejected")
        suite.expect(parse("HTTP/1.1 200 OK\r\nContent-Length: 2") == nil, "\(name): headers that never end are malformed")
        suite.expect(parse("garbage\r\n\r\nbody") == nil, "\(name): a non-HTTP status line is malformed")
    }

    private static func testDecode(_ suite: TestSuite) {
        let name = "HTTPTests.testDecodeMapsStatusAndErrorField"
        func decode(_ status: Int, _ body: String) -> Result<LuskoJSONValue, LuskoRcError> {
            do { return .success(try LuskoRcHTTP.decode(.init(status: status, body: Data(body.utf8)))) }
            catch let error as LuskoRcError { return .failure(error) }
            catch { return .failure(LuskoRcHTTP.unreachable) }
        }
        suite.expect((try? decode(200, "{\"version\":\"v1.75.1\"}").get()) == .object(["version": .string("v1.75.1")]),
                     "\(name): a 200 object is the value")
        suite.expect((try? decode(200, "").get()) == .object([:]), "\(name): an empty 200 is an empty object")
        suite.expect({ if case .failure(let e) = decode(200, "<html>") { return e.code == .remoteUnavailable }; return false }(),
                     "\(name): a 200 that is not JSON is an error")
        suite.expect({ if case .failure = decode(200, "[1,2]") { return true }; return false }(),
                     "\(name): a 200 JSON array is not an rc reply")
        if case .failure(let login) = decode(401, "{\"error\":\"couldn't login: bad password\"}") {
            suite.expect(login.loginReason == .badCredentials, "\(name): a login failure carries its reason")
        } else { suite.expect(false, "\(name): 401 must fail") }
        if case .failure(let notFound) = decode(500, "{\"error\":\"directory not found\",\"input\":{\"pass\":\"hunter2\"}}") {
            suite.expect(notFound.code == .notFound && notFound.loginReason == nil, "\(name): not found from the error field")
        } else { suite.expect(false, "\(name): 500 must fail") }
        if case .failure(let unclassified) = decode(500, "{\"error\":\"boom\"}") {
            suite.expect(unclassified.code == .remoteUnavailable, "\(name): an unknown failure is remote_unavailable")
        } else { suite.expect(false, "\(name): 500 must fail") }
        suite.expect({ if case .failure = decode(403, "{\"error\":\"nope\"}") { return true }; return false }(),
                     "\(name): a 4xx is never a success")
    }

    // MARK: state, sync, shutdown

    private static func testMessages(_ suite: TestSuite) {
        let name = "StateTests.testMessagesAreFixedAndSecretFree"
        suite.expect(LuskoRcloneState.parked.message == "Cloud Mount stopped after repeated crashes. Restart it to try again.",
                     "\(name): parked")
        suite.expect(LuskoRcloneState.unavailable(.unencryptedConfig).message
                        == "Cloud config is not encrypted; Lusko will not overwrite it", "\(name): unencrypted")
        suite.expect(LuskoRcloneState.unavailable(.passphraseUnavailable).message
                        == "Cloud Mount unavailable: passphrase unavailable", "\(name): generic reason")
        suite.expect(LuskoRcloneState.idle.message == "Cloud Mount starts when you mount an account.", "\(name): idle")
        suite.expect(LuskoRcloneUnavailableReason.helperMissing.rawValue == "helper_missing", "\(name): reason names are stable")
    }

    private static func testSyncPlan(_ suite: TestSuite) {
        let name = "SyncTests.testIdleLuskoStartsNothing"
        typealias Plan = LuskoCloudSyncPlan
        suite.expect(Plan.action(installed: false, supervisorExists: false, stateFileExists: false) == .nothing,
                     "\(name): not installed, nothing built, no record: nothing at all")
        suite.expect(Plan.action(installed: true, supervisorExists: false, stateFileExists: false) == .adoptLeftover,
                     "\(name): installed only looks for a leftover rcd; there is no start action")
        suite.expect(Plan.action(installed: false, supervisorExists: true, stateFileExists: false) == .stopDaemon,
                     "\(name): uninstalling stops a supervisor that exists")
        suite.expect(Plan.action(installed: false, supervisorExists: false, stateFileExists: true) == .stopDaemon,
                     "\(name): uninstalling ends the rcd a previous run left")
    }

    private static func testShutdown(_ suite: TestSuite) {
        let name = "ShutdownTests.testStopRefusedWhileRecordedMountIsInTable"
        let record = LuskoCloudMountRecord(accountID: "a", port: 1, serveID: "s", mountPoint: "/Users/tester/Cloud/A", mountedAt: "t")
        suite.expect(LuskoCloudShutdownPolicy.mountsBlockStop(recorded: [record], mountTable: ["/", "/Users/tester/Cloud/A"]),
                     "\(name): a recorded mount still in the table blocks the stop")
        suite.expect(!LuskoCloudShutdownPolicy.mountsBlockStop(recorded: [record], mountTable: ["/", "/System/Volumes/Data"]),
                     "\(name): a mount no longer in the table does not")
        suite.expect(!LuskoCloudShutdownPolicy.mountsBlockStop(recorded: [], mountTable: ["/Users/tester/Cloud/A"]),
                     "\(name): no recorded mount, nothing blocks")
    }
}
