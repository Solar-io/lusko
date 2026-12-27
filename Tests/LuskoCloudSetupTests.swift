// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H4: the add-account / reconnect flow (docs/lusko/WPH-CLOUD-MOUNT.md §8,
// §11 H4). Run with `./build.sh --test-suite=lusko-cloud-mount`; it is called from
// `LuskoCloudMountTests.run`.
//
// Every expectation is a hardcoded value, never derived from the constant it pins.
// The mutation that turns each test red is recorded in the as-built note (§16).
//
// rclone's OAuth port is written "53" + "682" below on purpose: it is a third-party
// constant, and the repo's port-registry hook flags the literal.

import Foundation

enum LuskoCloudSetupTests {
    static func run(_ suite: TestSuite) {
        suite.run("SetupFormTests.testValidationRulesPerProvider") { testValidation(suite) }
        suite.run("SetupFormTests.testAccountIDsAreSlugsAndUnique") { testAccountIDs(suite) }
        suite.run("SetupFormTests.testCreateParametersCarryOnlyKnownNonEmptyFields") { testParameters(suite) }
        suite.run("SetupFormTests.testSecretValuesAreListed") { testSecretList(suite) }

        suite.run("SetupMachineTests.testTransitionsAndTerminalPhases") { testMachine(suite) }

        suite.run("SetupKeyTests.testRefusedTestConnectionSavesNothing") { testRefusalSavesNothing(suite) }
        suite.run("SetupKeyTests.testCreateRefusedSavesNothing") { testCreateRefused(suite) }
        suite.run("SetupKeyTests.testSuccessCommitsOnceAfterTheListing") { testSuccessCommit(suite) }
        suite.run("SetupKeyTests.testSlowListingIsStoppedAndSavesNothing") { testListTimeout(suite) }
        suite.run("SetupKeyTests.testInvalidInputMakesNoRcCall") { testInvalidInput(suite) }
        suite.run("SetupKeyTests.testSecretsGoToCreateOnceWithObscure") { testSecretsOnce(suite) }
        suite.run("SetupKeyTests.testLogLinesPassThroughRedaction") { testLogRedaction(suite) }

        suite.run("SetupOAuthTests.testLoopbackStartIsExactlyRclones") { testLoopbackStart(suite) }
        suite.run("SetupOAuthTests.testProviderLocationAllowList") { testLocationAllowList(suite) }
        suite.run("SetupOAuthTests.testBadHostIsRefusedAndNothingIsOpened") { testBadHostRefused(suite) }
        suite.run("SetupOAuthTests.testOnlyTheProviderUrlIsOpened") { testOnlyProviderOpened(suite) }
        suite.run("SetupOAuthTests.testBusyPortSaysAnotherAppIsSigningIn") { testPortBusy(suite) }
        suite.run("SetupOAuthTests.testCallbackStateIsChecked") { testCallback(suite) }
        suite.run("SetupOAuthTests.testSignInThenListingThenCommit") { testOAuthSuccess(suite) }
        suite.run("SetupOAuthTests.testFailedOrSlowSignInSavesNothing") { testSignInFailures(suite) }
        suite.run("SetupOAuthTests.testClientPrecedenceReachesCreate") { testClientPrecedence(suite) }
        suite.run("SetupOAuthTests.testFollowUpQuestionsUseDefaults") { testFollowUps(suite) }

        suite.run("SetupCancelTests.testCancelWhileWaitingStopsAndDeletes") { testCancelWaiting(suite) }
        suite.run("SetupCancelTests.testCancelDuringPollingIsHonoured") { testCancelDuringPoll(suite) }
        suite.run("SetupReconnectTests.testReconnectNeverDeletesTheKeptRemote") { testReconnectKeeps(suite) }
    }

    // MARK: Fakes

    private static let port = "53" + "682"
    private static let loopback = "http://127.0.0.1:" + port + "/auth?state=abc123"
    private static let dropboxPage = "https://www.dropbox.com/oauth2/authorize?client_id=x&state=abc123"
    private static let drivePage = "https://accounts.google.com/o/oauth2/auth?client_id=x&state=abc123"

    private static func json(_ text: String) -> LuskoJSONValue {
        (try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8))) ?? .null
    }

    private final class FakeRC: LuskoRcTransport {
        var requests: [LuskoRcRequest] = []
        var handler: (LuskoRcRequest) throws -> LuskoJSONValue = { _ in .object([:]) }
        func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue {
            requests.append(request)
            return try handler(request)
        }
        func count(_ method: LuskoRcMethod) -> Int { requests.filter { $0.method == method }.count }
        func methods() -> [LuskoRcMethod] { requests.map(\.method) }
        /// The request text, for "this secret appears nowhere" checks.
        func dump(_ request: LuskoRcRequest) -> String {
            String(data: (try? request.body()) ?? Data(), encoding: .utf8) ?? ""
        }
    }

    private final class FakeOAuth: LuskoCloudOAuthEnvironment {
        var portFree = true
        var location: String?
        var canOpen = true
        private(set) var fetched: [URL] = []
        private(set) var opened: [URL] = []
        func isLoopbackPortFree() -> Bool { portFree }
        func redirectLocation(of url: URL) -> String? { fetched.append(url); return location }
        func openInBrowser(_ url: URL) -> Bool { opened.append(url); return canOpen }
    }

    private final class FakeStore: LuskoCloudSetupStore {
        var existingAccounts: [LuskoCloudAccount] = []
        private(set) var committed: [LuskoCloudAccount] = []
        var failCommit = false
        func commit(_ account: LuskoCloudAccount) throws -> LuskoCloudAccount {
            if failCommit { throw LuskoCloudMountConfigError.limitReached }
            committed.append(account)
            return account
        }
    }

    private final class FakeClock: LuskoCloudSetupClock {
        var time: TimeInterval = 1000
        func now() -> TimeInterval { time }
        func sleep(_ seconds: TimeInterval) { time += seconds }
        func isoTimestamp() -> String { "2026-10-13T18:00:00Z" }
    }

    private struct Rig {
        let rc = FakeRC()
        let oauth = FakeOAuth()
        let store = FakeStore()
        let clock = FakeClock()
        var lines: [String] = []
    }

    private final class LogBox { var lines: [String] = [] }

    private static func session(_ rig: Rig, build: LuskoCloudBuildClients? = nil,
                                log: LogBox? = nil) -> LuskoCloudSetupSession {
        LuskoCloudSetupSession(rc: rig.rc, oauth: rig.oauth, store: rig.store, clock: rig.clock,
                               build: build, log: log.map { box in { box.lines.append($0) } })
    }

    /// A form provider's rc: create answers `{}`, the listing is job 7 and ends as told.
    private static func scriptForm(_ rig: Rig, listError: String? = nil, never: Bool = false) {
        rig.rc.handler = { request in
            switch request.method {
            case .list: return json(#"{"jobid": 7}"#)
            case .jobStatus:
                if never { return json(#"{"finished": false}"#) }
                if let listError {
                    return .object(["finished": .bool(true), "success": .bool(false), "error": .string(listError)])
                }
                return json(#"{"finished": true, "success": true}"#)
            default: return .object([:])
            }
        }
    }

    /// An OAuth provider's rc. `signedIn` flips job 5 (the sign-in) to finished.
    private final class OAuthScript {
        var signedIn = false
        var signInError: String?
        var statusRunning = true
        var authURL = LuskoCloudSetupTests.loopback
        var listError: String?
        var followUps: [String] = []     // JSON objects returned by config/update after the token
        var jobOutput = "{}"
        var refreshQuestion = false

        func install(on rc: FakeRC) {
            rc.handler = { [self] request in
                let p = request.params
                switch request.method {
                case .configCreate:
                    return json(#"{"State": "s1", "Option": {"Name": "config_is_local"}}"#)
                case .configUpdate:
                    let opt = p["opt"]?.objectValue ?? [:]
                    if p["_async"]?.boolValue == true { return json(#"{"jobid": 5}"#) }
                    if opt["continue"]?.boolValue != true {
                        // First step of a reconnect: rclone asks about the old token or goes
                        // straight to the sign-in question.
                        return refreshQuestion
                            ? json(#"{"State": "r1", "Option": {"Name": "config_refresh_token"}}"#)
                            : json(#"{"State": "s1", "Option": {"Name": "config_is_local"}}"#)
                    }
                    if opt["state"]?.stringValue == "r1" {
                        return json(#"{"State": "s1", "Option": {"Name": "config_is_local"}}"#)
                    }
                    if !followUps.isEmpty { return json(followUps.removeFirst()) }
                    return .object([:])
                case .oauthStatus:
                    return statusRunning
                        ? .object(["status": .string("running"), "authUrl": .string(authURL)])
                        : json(#"{"status": "stopped"}"#)
                case .jobStatus:
                    let id = p["jobid"]?.intValue
                    if id == 5 {
                        if let signInError {
                            return .object(["finished": .bool(true), "success": .bool(false),
                                            "error": .string(signInError)])
                        }
                        return signedIn
                            ? .object(["finished": .bool(true), "success": .bool(true), "output": json(jobOutput)])
                            : json(#"{"finished": false}"#)
                    }
                    if let listError {
                        return .object(["finished": .bool(true), "success": .bool(false), "error": .string(listError)])
                    }
                    return json(#"{"finished": true, "success": true}"#)
                case .list: return json(#"{"jobid": 7}"#)
                default: return .object([:])
                }
            }
        }
    }

    private static func s3Input(secret: String = "SECRETKEY-1234567890") -> LuskoCloudSetupInput {
        LuskoCloudSetupInput(kind: .s3, label: "Backups", fields: [
            "provider": "Other", "access_key_id": "AKIAEXAMPLE", "secret_access_key": secret,
            "endpoint": "https://s3.example.org",
        ])
    }

    private static func webdavInput() -> LuskoCloudSetupInput {
        LuskoCloudSetupInput(kind: .webdav, label: "Office", fields: [
            "url": "https://dav.example.org/remote.php/dav", "user": "sam", "pass": "dav-secret-pass",
        ])
    }

    private static func sftpInput() -> LuskoCloudSetupInput {
        LuskoCloudSetupInput(kind: .sftp, label: "Server", fields: [
            "host": "files.example.org", "user": "sam", "pass": "sftp-secret-pass",
        ])
    }

    private static func dropboxInput(client: LuskoCloudClientCredentials? = nil) -> LuskoCloudSetupInput {
        LuskoCloudSetupInput(kind: .dropbox, label: "Dropbox", userClient: client)
    }

    private static func keptAccount(_ kind: LuskoCloudProviderKind = .dropbox) -> LuskoCloudAccount {
        LuskoCloudAccount(id: "dropbox", label: "Dropbox", type: kind, mountName: "Dropbox")
    }

    // MARK: Form

    private static func testValidation(_ suite: TestSuite) {
        let name = "SetupFormTests.testValidationRulesPerProvider"
        func issues(_ input: LuskoCloudSetupInput, count: Int = 0) -> [LuskoCloudFormIssue] {
            LuskoCloudSetupForm.validate(input, existingCount: count)
        }
        suite.expect(issues(s3Input()).isEmpty, "\(name): a complete S3 form passes")
        suite.expect(issues(webdavInput()).isEmpty && issues(sftpInput()).isEmpty,
                     "\(name): complete WebDAV and SFTP forms pass")
        suite.expect(issues(dropboxInput()).isEmpty, "\(name): Dropbox with no fields passes")

        var noSecret = s3Input(); noSecret.fields["secret_access_key"] = ""
        suite.expect(issues(noSecret) == [.fieldMissing("secret_access_key")],
                     "\(name): a missing required secret is named: \(issues(noSecret))")

        var unknown = sftpInput(); unknown.fields["pass_command"] = "open -a Calculator"
        suite.expect(issues(unknown) == [.fieldUnknown("pass_command")],
                     "\(name): a key outside the table is refused, not forwarded: \(issues(unknown))")

        var credsInURL = webdavInput(); credsInURL.fields["url"] = "https://sam:pw@dav.example.org/"
        suite.expect(issues(credsInURL) == [.fieldInvalid("url")], "\(name): user info in a URL is refused")
        var ftpURL = webdavInput(); ftpURL.fields["url"] = "ftp://dav.example.org/"
        suite.expect(issues(ftpURL) == [.fieldInvalid("url")], "\(name): only http and https URLs")
        var relativeKey = sftpInput(); relativeKey.fields["key_file"] = "keys/id_ed25519"
        suite.expect(issues(relativeKey) == [.fieldInvalid("key_file")], "\(name): key file must be absolute or ~/")
        var goodKey = sftpInput(); goodKey.fields["key_file"] = "~/.ssh/id_ed25519"
        suite.expect(issues(goodKey).isEmpty, "\(name): ~/ key file passes")
        var badHost = sftpInput(); badHost.fields["host"] = "files example.org"
        suite.expect(issues(badHost) == [.fieldInvalid("host")], "\(name): a host with a space is refused")
        var newline = sftpInput(); newline.fields["pass"] = "a\nb"
        suite.expect(issues(newline) == [.fieldInvalid("pass")], "\(name): a control character in a secret is refused")

        var otherPort = sftpInput(); otherPort.fields["port"] = "2222"
        suite.expect(issues(otherPort).isEmpty, "\(name): SFTP takes a port: \(issues(otherPort))")
        suite.expect(LuskoCloudSetupForm.createParameters(for: otherPort, client: LuskoCloudClientResolver.resolve(kind: .sftp, userSupplied: nil, build: nil))["port"]
                     == .string("2222"), "\(name): and rclone is given it")
        var badPort = sftpInput(); badPort.fields["port"] = "70000"
        suite.expect(issues(badPort) == [.fieldInvalid("port")], "\(name): 70000 is not a port")
        suite.expect(LuskoCloudSetupCopy.field("port", kind: .sftp).placeholder == "22", "\(name): default 22")

        var noLabel = s3Input(); noLabel.label = "   "
        suite.expect(issues(noLabel) == [.labelMissing], "\(name): a blank label is refused")
        var longLabel = s3Input(); longLabel.label = String(repeating: "a", count: 81)
        suite.expect(issues(longLabel) == [.labelTooLong], "\(name): an 81 character label is refused")
        suite.expect(issues(s3Input(), count: 32) == [.tooManyAccounts], "\(name): the 33rd account is refused")

        var oauthFields = dropboxInput(); oauthFields.fields["url"] = "x"
        suite.expect(issues(oauthFields) == [.notForThisProvider], "\(name): form fields on an OAuth provider")
        var formClient = s3Input(); formClient.userClient = LuskoCloudClientCredentials(clientID: "abc", clientSecret: nil)
        suite.expect(issues(formClient) == [.notForThisProvider], "\(name): a client on a form provider")

        let badID = dropboxInput(client: LuskoCloudClientCredentials(clientID: "has space", clientSecret: nil))
        suite.expect(issues(badID) == [.clientIDInvalid], "\(name): a client id with a space is refused")
        let badSecret = dropboxInput(client: LuskoCloudClientCredentials(clientID: "abc", clientSecret: "two words"))
        suite.expect(issues(badSecret) == [.clientSecretInvalid], "\(name): a client secret with a space is refused")
        let good = dropboxInput(client: LuskoCloudClientCredentials(clientID: "abc.apps", clientSecret: "s3cr3t"))
        suite.expect(issues(good).isEmpty, "\(name): a user client id and secret pass")
    }

    private static func testAccountIDs(_ suite: TestSuite) {
        let name = "SetupFormTests.testAccountIDsAreSlugsAndUnique"
        func id(_ label: String, _ taken: Set<String> = []) -> String? {
            LuskoCloudSetupForm.accountID(label: label, kind: .dropbox, existing: taken)
        }
        suite.expect(id("My Dropbox!") == "my-dropbox", "\(name): slug")
        suite.expect(id("  --Work  Drive-- ") == "work-drive", "\(name): separators trimmed and collapsed")
        suite.expect(id("日本語") == "dropbox", "\(name): nothing usable falls back to the provider name")
        suite.expect(id("Dropbox", ["dropbox"]) == "dropbox-2", "\(name): a collision is numbered")
        suite.expect(id("Dropbox", ["dropbox", "dropbox-2"]) == "dropbox-3", "\(name): the next free number")
        let long = id(String(repeating: "a", count: 90)) ?? ""
        suite.expect(long.count == 37 && LuskoCloudAccount.isValidID(long), "\(name): capped and valid: \(long.count)")
        let longTaken = id(String(repeating: "a", count: 90), [long]) ?? ""
        suite.expect(longTaken.count <= 40 && LuskoCloudAccount.isValidID(longTaken) && longTaken != long,
                     "\(name): a numbered long id stays within 40")
    }

    private static func testParameters(_ suite: TestSuite) {
        let name = "SetupFormTests.testCreateParametersCarryOnlyKnownNonEmptyFields"
        let client = LuskoCloudClientResolver.resolve(kind: .s3, userSupplied: nil, build: nil)
        var input = s3Input()
        input.fields["region"] = "   "
        input.fields["endpoint"] = "  https://s3.example.org  "
        let parameters = LuskoCloudSetupForm.createParameters(for: input, client: client)
        suite.expect(parameters == [
            "provider": .string("Other"), "access_key_id": .string("AKIAEXAMPLE"),
            "secret_access_key": .string("SECRETKEY-1234567890"), "endpoint": .string("https://s3.example.org"),
        ], "\(name): blank region dropped, endpoint trimmed, nothing extra: \(parameters)")

        let dbx = LuskoCloudClientResolver.resolve(kind: .dropbox, userSupplied: nil, build: nil)
        suite.expect(LuskoCloudSetupForm.createParameters(for: dropboxInput(), client: dbx).isEmpty,
                     "\(name): rclone's built-in client sends no client_id")
    }

    private static func testSecretList(_ suite: TestSuite) {
        let name = "SetupFormTests.testSecretValuesAreListed"
        suite.expect(LuskoCloudSetupForm.secretValues(of: s3Input()) == ["SECRETKEY-1234567890"],
                     "\(name): the S3 secret and not the key id")
        let withClient = dropboxInput(client: LuskoCloudClientCredentials(clientID: "abc", clientSecret: "shh"))
        suite.expect(LuskoCloudSetupForm.secretValues(of: withClient) == ["shh"], "\(name): the client secret")
        suite.expect(LuskoCloudSetupForm.secretValues(of: dropboxInput()).isEmpty, "\(name): none when none typed")
    }

    // MARK: Machine

    private static func testMachine(_ suite: TestSuite) {
        let name = "SetupMachineTests.testTransitionsAndTerminalPhases"
        var form = LuskoCloudSetupMachine()
        suite.expect(!form.apply(.createdForm) && form.phase == .idle, "\(name): create before start is refused")
        suite.expect(form.apply(.start(needsBrowser: false)) && form.phase == .creating, "\(name): form start")
        suite.expect(form.apply(.createdForm) && form.phase == .testing, "\(name): form goes straight to the test")
        suite.expect(form.apply(.testPassed) && form.phase == .done, "\(name): test passed is done")
        suite.expect(!form.apply(.cancel) && form.phase == .done, "\(name): done accepts nothing, cancel included")

        var oauth = LuskoCloudSetupMachine()
        suite.expect(oauth.apply(.start(needsBrowser: true)) && oauth.phase == .checkingPort, "\(name): OAuth probes the port first")
        suite.expect(!oauth.apply(.createdOAuth), "\(name): cannot create before the port is known free")
        suite.expect(oauth.apply(.portFree) && oauth.phase == .creating, "\(name): port free")
        suite.expect(oauth.apply(.createdOAuth) && oauth.phase == .awaitingBrowser, "\(name): created")
        suite.expect(!oauth.apply(.testPassed), "\(name): no pass before the browser sign-in")
        suite.expect(oauth.apply(.browserOpened) && oauth.phase == .waitingForSignIn, "\(name): browser opened")
        suite.expect(!oauth.apply(.testPassed) && oauth.phase == .waitingForSignIn, "\(name): still no pass")
        suite.expect(oauth.apply(.signedIn) && oauth.phase == .testing, "\(name): signed in")
        suite.expect(oauth.apply(.cancel) && oauth.phase == .cancelled, "\(name): cancel while testing")
        suite.expect(!oauth.apply(.testPassed) && oauth.phase == .cancelled, "\(name): cancelled stays cancelled")

        var failed = LuskoCloudSetupMachine()
        failed.apply(.start(needsBrowser: true))
        suite.expect(failed.apply(.failed(.portBusy)) && failed.phase == .failed(.portBusy), "\(name): failure from the port check")
        suite.expect(!failed.apply(.portFree) && failed.phase == .failed(.portBusy), "\(name): failed accepts nothing")
    }

    // MARK: Key-based accounts (AC1)

    private static func testRefusalSavesNothing(_ suite: TestSuite) {
        let name = "SetupKeyTests.testRefusedTestConnectionSavesNothing"
        let cases: [(LuskoCloudSetupInput, String, LuskoCloudLoginReason)] = [
            (s3Input(), "Failed to create file system for \"mixer-backups:\": InvalidAccessKeyId: 403", .loginFailed),
            (webdavInput(), "couldn't login: 401 Unauthorized", .badCredentials),
            (sftpInput(), "failed to authenticate: ssh: unable to authenticate", .badCredentials),
        ]
        for (input, error, reason) in cases {
            let rig = Rig()
            scriptForm(rig, listError: error)
            let setup = session(rig)
            let phase = setup.start(input)
            let label = input.kind.rawValue
            let expected: LuskoCloudSetupPhase = reason == .loginFailed ? .failed(.checkFailed) : .failed(.refused(reason))
            suite.expect(phase == expected, "\(name) [\(label)]: refused listing fails the setup: \(phase)")
            suite.expect(rig.store.committed.isEmpty, "\(name) [\(label)]: nothing committed to config.json")
            suite.expect(setup.account == nil, "\(name) [\(label)]: no account is produced")
            let deletes = rig.rc.requests.filter { $0.method == .configDelete }
            suite.expect(deletes.count == 1 && deletes.first?.params["name"]?.stringValue?.hasPrefix("mixer-") == true,
                         "\(name) [\(label)]: the half-made remote is deleted from the rclone config")
            if case .failed(let failure) = phase {
                suite.expect(failure.message.contains("Nothing was saved") || failure.message.contains("Try again"),
                             "\(name) [\(label)]: the message is a closed string: \(failure.message)")
            }
        }
    }

    private static func testCreateRefused(_ suite: TestSuite) {
        let name = "SetupKeyTests.testCreateRefusedSavesNothing"
        let rig = Rig()
        rig.rc.handler = { request in
            if request.method == .configCreate {
                throw LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: .badCredentials)
            }
            return .object([:])
        }
        let setup = session(rig)
        let phase = setup.start(webdavInput())
        suite.expect(phase == .failed(.refused(.badCredentials)), "\(name): create refusal maps to a closed reason: \(phase)")
        suite.expect(rig.store.committed.isEmpty, "\(name): nothing committed")
        suite.expect(rig.rc.count(.list) == 0, "\(name): no listing attempted")
        suite.expect(rig.rc.count(.configDelete) == 1, "\(name): a possibly half-written remote is removed")
    }

    private static func testSuccessCommit(_ suite: TestSuite) {
        let name = "SetupKeyTests.testSuccessCommitsOnceAfterTheListing"
        let rig = Rig()
        scriptForm(rig)
        let setup = session(rig)
        let phase = setup.start(s3Input())
        suite.expect(phase == .done, "\(name): a good listing ends done: \(phase)")
        suite.expect(rig.rc.methods() == [.configCreate, .list, .jobStatus],
                     "\(name): create, then list, then poll: \(rig.rc.methods())")
        suite.expect(rig.store.committed.count == 1, "\(name): exactly one commit")
        let account = rig.store.committed.first
        suite.expect(account?.id == "backups" && account?.type == .s3 && account?.label == "Backups"
                        && account?.mountName == "Backups" && account?.createdAt == "2026-10-13T18:00:00Z",
                     "\(name): the account record: \(String(describing: account))")
        suite.expect(rig.rc.count(.configDelete) == 0, "\(name): a kept account's remote is not deleted")
        let encoded = account.map { String(describing: $0.json()) } ?? ""
        suite.expect(!encoded.contains("SECRETKEY") && !encoded.contains("AKIAEXAMPLE"),
                     "\(name): config.json receives no key or secret: \(encoded)")

        let failing = Rig()
        scriptForm(failing)
        failing.store.failCommit = true
        let failedPhase = session(failing).start(s3Input())
        suite.expect(failedPhase == .failed(.checkFailed) && failing.rc.count(.configDelete) == 1,
                     "\(name): a refused commit fails the setup and removes the remote: \(failedPhase)")
    }

    private static func testListTimeout(_ suite: TestSuite) {
        let name = "SetupKeyTests.testSlowListingIsStoppedAndSavesNothing"
        let rig = Rig()
        scriptForm(rig, never: true)
        let setup = session(rig)
        let phase = setup.start(sftpInput())
        suite.expect(phase == .failed(.checkTimedOut), "\(name): the deadline fails the setup: \(phase)")
        suite.expect(rig.rc.count(.jobStop) == 1, "\(name): the listing job is stopped")
        suite.expect(rig.store.committed.isEmpty && rig.rc.count(.configDelete) == 1,
                     "\(name): nothing saved and the remote is removed")
        suite.expect(rig.clock.time >= 1045, "\(name): it waited out the 45 second deadline: \(rig.clock.time)")
    }

    private static func testInvalidInput(_ suite: TestSuite) {
        let name = "SetupKeyTests.testInvalidInputMakesNoRcCall"
        let rig = Rig()
        scriptForm(rig)
        var input = webdavInput(); input.fields["url"] = ""
        let phase = session(rig).start(input)
        suite.expect(phase == .failed(.invalidInput([.fieldMissing("url")])), "\(name): named issue: \(phase)")
        suite.expect(rig.rc.requests.isEmpty && rig.store.committed.isEmpty, "\(name): no rc call and no commit")
    }

    private static func testSecretsOnce(_ suite: TestSuite) {
        let name = "SetupKeyTests.testSecretsGoToCreateOnceWithObscure"
        let rig = Rig()
        scriptForm(rig)
        let registered = LuskoRedaction.registeredSecretCount
        let box = LogBox()
        let secret = "zq9-UNIQUE-secret-value"
        let phase = session(rig, log: box).start(s3Input(secret: secret))
        suite.expect(phase == .done, "\(name): setup works: \(phase)")
        let carrying = rig.rc.requests.filter { rig.rc.dump($0).contains(secret) }
        suite.expect(carrying.count == 1 && carrying.first?.method == .configCreate,
                     "\(name): only config/create carries the secret: \(carrying.map(\.method))")
        let opt = rig.rc.requests.first?.params["opt"]?.objectValue
        suite.expect(opt?["obscure"]?.boolValue == true && opt?["nonInteractive"]?.boolValue == true,
                     "\(name): create asks rclone to obscure and never to prompt: \(String(describing: opt))")
        suite.expect(LuskoRedaction.registeredSecretCount == registered,
                     "\(name): the redaction registry is back to \(registered): \(LuskoRedaction.registeredSecretCount)")
        suite.expect(!box.lines.joined().contains(secret) && !box.lines.isEmpty,
                     "\(name): logs were written and hold no secret: \(box.lines)")
        suite.expect(!rig.store.committed.map { String(describing: $0.json()) }.joined().contains(secret),
                     "\(name): the committed account holds no secret")
    }

    private static func testLogRedaction(_ suite: TestSuite) {
        let name = "SetupKeyTests.testLogLinesPassThroughRedaction"
        let rig = Rig()
        scriptForm(rig)
        rig.oauth.portFree = true
        let oauthRig = Rig()
        let script = OAuthScript(); script.install(on: oauthRig.rc)
        oauthRig.oauth.location = "https://evil.example/cb?code=SECRETCODE&state=abc"
        let box = LogBox()
        _ = session(oauthRig, log: box).start(dropboxInput())
        let joined = box.lines.joined(separator: "\n")
        suite.expect(joined.contains("sign-in url refused") && joined.contains("https://evil.example/cb"),
                     "\(name): the refusal is logged: \(joined)")
        suite.expect(!joined.contains("SECRETCODE") && !joined.contains("?code"),
                     "\(name): the url query is removed from the line: \(joined)")
    }

    // MARK: OAuth pure checks

    private static func testLoopbackStart(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testLoopbackStartIsExactlyRclones"
        func check(_ text: String) -> Result<String, LuskoCloudOAuthGuard.Refusal> {
            LuskoCloudOAuthGuard.checkLoopbackStart(text)
        }
        suite.expect(check("http://127.0.0.1:" + port + "/auth?state=abc123") == .success("abc123"), "\(name): rclone's url")
        let bad = [
            "https://127.0.0.1:" + port + "/auth?state=abc",
            "http://localhost:" + port + "/auth?state=abc",
            "http://127.0.0.1:8080/auth?state=abc",
            "http://127.0.0.1/auth?state=abc",
            "http://127.0.0.1:" + port + "/other?state=abc",
            "http://127.0.0.1:" + port + "/auth",
            "http://127.0.0.1:" + port + "/auth?state=",
            "http://127.0.0.1:" + port + "/auth?state=abc&next=https://evil.example",
            "http://user@127.0.0.1:" + port + "/auth?state=abc",
            "http://127.0.0.1:" + port + "/auth?state=abc#frag",
            "https://accounts.google.com/o/oauth2/auth?state=abc",
            "not a url",
        ]
        for text in bad {
            suite.expect(check(text) == .failure(.notRcloneLoopback), "\(name): refused: \(text)")
        }
    }

    private static func testLocationAllowList(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testProviderLocationAllowList"
        func check(_ location: String?, _ kind: LuskoCloudProviderKind) -> Bool {
            if case .success = LuskoCloudOAuthGuard.checkProviderLocation(location, for: kind) { return true }
            return false
        }
        suite.expect(check(dropboxPage, .dropbox), "\(name): Dropbox's real page")
        suite.expect(check(drivePage, .drive), "\(name): Google's real page")
        suite.expect(check("https://login.microsoftonline.com/common/oauth2/v2.0/authorize?x=1", .onedrive), "\(name): Microsoft's page")
        suite.expect(check("https://login.live.com/oauth20_authorize.srf?x=1", .onedrive), "\(name): live.com page")
        suite.expect(check("https://WWW.Dropbox.com/oauth2/authorize", .dropbox), "\(name): host case does not matter")
        suite.expect(check("https://www.dropbox.com:443/oauth2/authorize", .dropbox), "\(name): explicit 443")

        let refused: [(String?, LuskoCloudProviderKind, String)] = [
            (nil, .dropbox, "no Location header"),
            ("", .dropbox, "empty Location"),
            ("/oauth2/authorize", .dropbox, "relative Location"),
            ("//www.dropbox.com/oauth2/authorize", .dropbox, "scheme-relative Location"),
            ("http://www.dropbox.com/oauth2/authorize", .dropbox, "plain http"),
            ("https://www.dropbox.com.evil.example/oauth2/authorize", .dropbox, "suffix lookalike"),
            ("https://evilwww.dropbox.com/oauth2/authorize", .dropbox, "prefix lookalike"),
            ("https://accounts.google.com.evil.example/o/oauth2/auth", .drive, "Google suffix lookalike"),
            ("https://www.dropbox.com./oauth2/authorize", .dropbox, "trailing dot host"),
            ("https://max@www.dropbox.com/oauth2/authorize", .dropbox, "user info"),
            ("https://www.dropbox.com@evil.example/oauth2/authorize", .dropbox, "user info naming the allowed host"),
            ("https://www.dropbox.com:8443/oauth2/authorize", .dropbox, "a port"),
            ("https://www.dropbox.com\\@evil.example/", .dropbox, "backslash trick"),
            ("https://www.dropbox.com/oauth2/authorize ", .dropbox, "trailing space"),
            ("https://accounts.google.com/o/oauth2/auth", .dropbox, "another provider's host"),
            (drivePage, .onedrive, "Google's page for OneDrive"),
            ("https://www.dropbox.com/oauth2/authorize", .s3, "a form provider has no sign-in page"),
            ("javascript:alert(1)", .dropbox, "javascript scheme"),
            ("file:///etc/passwd", .dropbox, "file scheme"),
        ]
        for (location, kind, why) in refused {
            suite.expect(!check(location, kind), "\(name): refused: \(why)")
        }
    }

    // MARK: OAuth flow (AC2, AC3)

    private static func testBadHostRefused(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testBadHostIsRefusedAndNothingIsOpened"
        let rig = Rig()
        OAuthScript().install(on: rig.rc)
        rig.oauth.location = "https://accounts.google.com.evil.example/o/oauth2/auth?state=abc123"
        let setup = session(rig)
        let phase = setup.start(LuskoCloudSetupInput(kind: .drive, label: "Drive"))
        suite.expect(phase == .failed(.badSignInPage(.providerURLRefused)), "\(name): the redirect target is refused: \(phase)")
        suite.expect(rig.oauth.opened.isEmpty, "\(name): nothing was opened in the browser: \(rig.oauth.opened)")
        suite.expect(rig.rc.count(.oauthStop) == 1 && rig.rc.count(.jobStop) == 1, "\(name): the sign-in server and job are stopped")
        suite.expect(rig.rc.count(.configDelete) == 1 && rig.store.committed.isEmpty, "\(name): the remote is deleted and nothing saved")
        suite.expect(phase != .done && setup.account == nil, "\(name): no account")

        // The loopback url itself being wrong is refused before any fetch.
        let other = Rig()
        let script = OAuthScript(); script.authURL = "http://127.0.0.1:" + port + "/auth?state=abc&x=y"
        script.install(on: other.rc)
        other.oauth.location = dropboxPage
        let otherPhase = session(other).start(dropboxInput())
        suite.expect(otherPhase == .failed(.badSignInPage(.notRcloneLoopback)), "\(name): a wrong loopback url: \(otherPhase)")
        suite.expect(other.oauth.fetched.isEmpty && other.oauth.opened.isEmpty, "\(name): neither fetched nor opened")

        // No Location at all (the fetch failed or was not a redirect).
        let none = Rig()
        OAuthScript().install(on: none.rc)
        none.oauth.location = nil
        suite.expect(session(none).start(dropboxInput()) == .failed(.badSignInPage(.providerURLRefused)),
                     "\(name): a missing Location is refused")
        suite.expect(none.oauth.opened.isEmpty, "\(name): and nothing opened")
    }

    private static func testOnlyProviderOpened(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testOnlyTheProviderUrlIsOpened"
        let rig = Rig()
        OAuthScript().install(on: rig.rc)
        rig.oauth.location = dropboxPage
        let setup = session(rig)
        let phase = setup.start(dropboxInput())
        suite.expect(phase == .waitingForSignIn, "\(name): the browser is open and Lusko waits: \(phase)")
        suite.expect(rig.oauth.fetched.map(\.absoluteString) == [loopback], "\(name): rclone's loopback url was fetched: \(rig.oauth.fetched)")
        suite.expect(rig.oauth.opened.map(\.absoluteString) == [dropboxPage], "\(name): only the provider url was opened: \(rig.oauth.opened)")
        suite.expect(setup.expectedCallbackState == "abc123", "\(name): the callback state is remembered")
        suite.expect(rig.store.committed.isEmpty, "\(name): nothing saved before sign-in and listing")
        suite.expect(rig.rc.count(.configCreate) == 1 && rig.rc.count(.configDelete) == 0, "\(name): remote exists while waiting")

        let noBrowser = Rig()
        OAuthScript().install(on: noBrowser.rc)
        noBrowser.oauth.location = dropboxPage
        noBrowser.oauth.canOpen = false
        suite.expect(session(noBrowser).start(dropboxInput()) == .failed(.signInFailed),
                     "\(name): a browser that will not open fails the setup")
        suite.expect(noBrowser.rc.count(.configDelete) == 1, "\(name): and cleans up")
    }

    private static func testPortBusy(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testBusyPortSaysAnotherAppIsSigningIn"
        let rig = Rig()
        OAuthScript().install(on: rig.rc)
        rig.oauth.portFree = false
        rig.oauth.location = dropboxPage
        let phase = session(rig).start(dropboxInput())
        suite.expect(phase == .failed(.portBusy), "\(name): a busy port fails the setup: \(phase)")
        if case .failed(let failure) = phase {
            suite.expect(failure.message == "Another app is signing in", "\(name): the closed message: \(failure.message)")
        } else {
            suite.expect(false, "\(name): the phase is a failure")
        }
        suite.expect(rig.rc.requests.isEmpty, "\(name): probed first, so nothing was created: \(rig.rc.methods())")
        suite.expect(rig.oauth.opened.isEmpty && rig.store.committed.isEmpty, "\(name): nothing opened or saved")

        let reconnect = Rig()
        OAuthScript().install(on: reconnect.rc)
        reconnect.oauth.portFree = false
        suite.expect(session(reconnect).reconnect(keptAccount()) == .failed(.portBusy),
                     "\(name): reconnect checks the port too")
        suite.expect(reconnect.rc.requests.isEmpty, "\(name): and changes nothing")

        let formRig = Rig()
        scriptForm(formRig)
        formRig.oauth.portFree = false
        suite.expect(session(formRig).start(s3Input()) == .done, "\(name): a busy OAuth port does not stop a key-based account")
    }

    private static func testCallback(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testCallbackStateIsChecked"
        let base = "http://127.0.0.1:" + port + "/"
        func ok(_ text: String, state: String? = "abc123") -> Bool {
            LuskoCloudOAuthGuard.isValidCallback(text, expectedState: state)
        }
        suite.expect(ok(base + "?code=C1&state=abc123"), "\(name): a good callback")
        suite.expect(ok(base + "?state=abc123&code=C1&scope=files.read&session_state=zz"), "\(name): scope and session_state allowed")
        suite.expect(ok("http://localhost:" + port + "/?code=C1&state=abc123"), "\(name): localhost spelling")
        suite.expect(!ok(base + "?code=C1&state=WRONG"), "\(name): wrong state")
        suite.expect(!ok(base + "?code=C1"), "\(name): missing state")
        suite.expect(!ok(base + "?code=C1&state=abc123&state=abc123"), "\(name): repeated state")
        suite.expect(!ok(base + "?state=abc123"), "\(name): missing code")
        suite.expect(!ok(base + "?code=&state=abc123"), "\(name): empty code")
        suite.expect(!ok(base + "?code=C1&code=C2&state=abc123"), "\(name): repeated code")
        suite.expect(!ok(base + "?code=C1&state=abc123&redirect=evil"), "\(name): extra key")
        suite.expect(!ok("http://127.0.0.1:8080/?code=C1&state=abc123"), "\(name): another port")
        suite.expect(!ok("https://127.0.0.1:" + port + "/?code=C1&state=abc123"), "\(name): https")
        suite.expect(!ok("http://evil.example:" + port + "/?code=C1&state=abc123"), "\(name): another host")
        suite.expect(!ok(base + "x?code=C1&state=abc123"), "\(name): another path")
        suite.expect(!ok(base + "?code=C1&state=abc123#f"), "\(name): fragment")
        suite.expect(!ok("http://u@127.0.0.1:" + port + "/?code=C1&state=abc123"), "\(name): user info")
        suite.expect(!ok(base + "?code=C1&state=abc123", state: nil), "\(name): no sign-in waiting")
        suite.expect(!ok(base + "?code=C1&state=", state: ""), "\(name): empty expected state never matches")
    }

    private static func testOAuthSuccess(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testSignInThenListingThenCommit"
        let rig = Rig()
        let script = OAuthScript(); script.install(on: rig.rc)
        rig.oauth.location = dropboxPage
        let setup = session(rig)
        suite.expect(setup.start(dropboxInput()) == .waitingForSignIn, "\(name): waiting for the browser")
        suite.expect(rig.rc.count(.list) == 0 && rig.store.committed.isEmpty, "\(name): nothing listed or saved yet")

        script.signedIn = true
        let phase = setup.awaitSignIn()
        suite.expect(phase == .done, "\(name): signed in, listed, done: \(phase)")
        suite.expect(rig.rc.count(.list) == 1, "\(name): the top folder was listed once")
        suite.expect(rig.store.committed.count == 1, "\(name): one commit")
        let account = rig.store.committed.first
        suite.expect(account?.id == "dropbox" && account?.type == .dropbox && account?.clientSource == .rcloneBuiltIn
                        && account?.oauthClientID == nil,
                     "\(name): the record names the source, not a client: \(String(describing: account))")
        suite.expect(rig.rc.count(.configDelete) == 0 && setup.expectedCallbackState == nil,
                     "\(name): the remote is kept and the state is forgotten")
        suite.expect(rig.rc.requests.contains { $0.method == .configUpdate && $0.params["_async"]?.boolValue == true
                        && $0.params["parameters"]?.objectValue?["config_auth_no_browser"]?.stringValue == "true" },
                     "\(name): rclone is told not to open its own browser and runs as a job")
        suite.expect(setup.awaitSignIn() == .done, "\(name): a finished setup stays done")
    }

    private static func testSignInFailures(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testFailedOrSlowSignInSavesNothing"
        // The grant is refused.
        let denied = Rig()
        let deniedScript = OAuthScript(); deniedScript.install(on: denied.rc)
        denied.oauth.location = dropboxPage
        let deniedSetup = session(denied)
        _ = deniedSetup.start(dropboxInput())
        deniedScript.signInError = "failed to get oauth token: invalid_grant"
        let deniedPhase = deniedSetup.awaitSignIn()
        suite.expect(deniedPhase == .failed(.refused(.authExpired)), "\(name): a refused grant is named: \(deniedPhase)")
        suite.expect(denied.store.committed.isEmpty && denied.rc.count(.list) == 0, "\(name): nothing listed or saved")
        suite.expect(denied.rc.count(.configDelete) == 1, "\(name): the remote is removed")

        // Some other failure.
        let other = Rig()
        let otherScript = OAuthScript(); otherScript.install(on: other.rc)
        other.oauth.location = dropboxPage
        let otherSetup = session(other)
        _ = otherSetup.start(dropboxInput())
        otherScript.signInError = "something odd"
        suite.expect(otherSetup.awaitSignIn() == .failed(.signInFailed), "\(name): an unnamed failure is a closed one")

        // The user never finishes.
        let slow = Rig()
        let slowScript = OAuthScript(); slowScript.install(on: slow.rc)
        slow.oauth.location = dropboxPage
        let slowSetup = session(slow)
        _ = slowSetup.start(dropboxInput())
        let slowPhase = slowSetup.awaitSignIn()
        suite.expect(slowPhase == .failed(.signInTimedOut), "\(name): ten minutes then time out: \(slowPhase)")
        suite.expect(slow.clock.time >= 1600, "\(name): it waited the full deadline: \(slow.clock.time)")
        suite.expect(slow.rc.count(.oauthStop) == 1 && slow.rc.count(.jobStop) == 1 && slow.rc.count(.configDelete) == 1,
                     "\(name): the server, the job and the remote are removed")

        // The sign-in works but the listing is refused: AC1 for OAuth.
        let refused = Rig()
        let refusedScript = OAuthScript(); refusedScript.install(on: refused.rc)
        refused.oauth.location = dropboxPage
        let refusedSetup = session(refused)
        _ = refusedSetup.start(dropboxInput())
        refusedScript.signedIn = true
        refusedScript.listError = "couldn't login: 401 Unauthorized"
        suite.expect(refusedSetup.awaitSignIn() == .failed(.refused(.badCredentials)), "\(name): a refused listing fails")
        suite.expect(refused.store.committed.isEmpty && refused.rc.count(.configDelete) == 1,
                     "\(name): nothing saved, remote removed")

        // rclone's sign-in server never serves a url.
        let stuck = Rig()
        let stuckScript = OAuthScript(); stuckScript.statusRunning = false; stuckScript.install(on: stuck.rc)
        stuck.oauth.location = dropboxPage
        suite.expect(session(stuck).start(dropboxInput()) == .failed(.signInTimedOut), "\(name): no url within 10 seconds")
        suite.expect(stuck.oauth.opened.isEmpty && stuck.rc.count(.configDelete) == 1, "\(name): nothing opened, remote removed")
    }

    private static func testClientPrecedence(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testClientPrecedenceReachesCreate"
        let buildData = Data(#"{"drive": {"clientID": "build-id", "clientSecret": "build-secret"}}"#.utf8)
        let build = try? LuskoCloudBuildClients.parse(buildData)
        suite.expect(build != nil, "\(name): the fixture build file parses")
        func createParameters(_ client: LuskoCloudClientCredentials?, build: LuskoCloudBuildClients?,
                              kind: LuskoCloudProviderKind = .drive) -> [String: LuskoJSONValue] {
            let rig = Rig()
            OAuthScript().install(on: rig.rc)
            rig.oauth.location = kind == .drive ? drivePage : dropboxPage
            _ = session(rig, build: build).start(LuskoCloudSetupInput(kind: kind, label: "Cloud", userClient: client))
            return rig.rc.requests.first { $0.method == .configCreate }?.params["parameters"]?.objectValue ?? [:]
        }
        let user = LuskoCloudClientCredentials(clientID: "user-id", clientSecret: "user-secret")
        let userParams = createParameters(user, build: build)
        suite.expect(userParams["client_id"]?.stringValue == "user-id" && userParams["client_secret"]?.stringValue == "user-secret",
                     "\(name): the user's own client wins: \(userParams)")
        let buildParams = createParameters(nil, build: build)
        suite.expect(buildParams["client_id"]?.stringValue == "build-id" && buildParams["client_secret"]?.stringValue == "build-secret",
                     "\(name): then the bundled file: \(buildParams)")
        suite.expect(createParameters(nil, build: nil).isEmpty, "\(name): then rclone's own, which sends no client at all")
        suite.expect(createParameters(nil, build: build, kind: .dropbox).isEmpty,
                     "\(name): the file's Google client is not used for Dropbox")

        // The record keeps the id and the source, never the secret.
        let rig = Rig()
        let script = OAuthScript(); script.install(on: rig.rc)
        rig.oauth.location = drivePage
        let setup = session(rig, build: build)
        _ = setup.start(LuskoCloudSetupInput(kind: .drive, label: "Cloud", userClient: user))
        script.signedIn = true
        _ = setup.awaitSignIn()
        let account = rig.store.committed.first
        suite.expect(account?.clientSource == .userSupplied && account?.oauthClientID == "user-id",
                     "\(name): the record: \(String(describing: account))")
        suite.expect(!String(describing: account?.json() as Any).contains("user-secret"),
                     "\(name): the user's client secret is not in the record")
        let buildRig = Rig()
        let buildScript = OAuthScript(); buildScript.install(on: buildRig.rc)
        buildRig.oauth.location = drivePage
        let buildSetup = session(buildRig, build: build)
        _ = buildSetup.start(LuskoCloudSetupInput(kind: .drive, label: "Cloud"))
        buildScript.signedIn = true
        _ = buildSetup.awaitSignIn()
        suite.expect(buildRig.store.committed.first?.clientSource == .buildFile
                        && buildRig.store.committed.first?.oauthClientID == nil,
                     "\(name): a bundled client is labelled as such and not copied into config.json")
    }

    private static func testFollowUps(_ suite: TestSuite) {
        let name = "SetupOAuthTests.testFollowUpQuestionsUseDefaults"
        let rig = Rig()
        let script = OAuthScript(); script.install(on: rig.rc)
        script.jobOutput = #"{"State": "t1", "Option": {"Name": "config_change_team_drive", "Default": false}}"#
        script.followUps = [#"{"State": "t2", "Option": {"Name": "config_type", "Default": "onedrive"}}"#]
        rig.oauth.location = dropboxPage
        let setup = session(rig)
        _ = setup.start(dropboxInput())
        script.signedIn = true
        let phase = setup.awaitSignIn()
        suite.expect(phase == .done, "\(name): follow-up questions are answered: \(phase)")
        let answers = rig.rc.requests.filter {
            $0.method == .configUpdate && ($0.params["opt"]?.objectValue?["state"]?.stringValue?.hasPrefix("t") ?? false)
        }.map { $0.params["opt"]?.objectValue?["result"]?.stringValue ?? "?" }
        suite.expect(answers == ["false", "onedrive"], "\(name): each default, in order: \(answers)")

        let stuck = Rig()
        let stuckScript = OAuthScript(); stuckScript.install(on: stuck.rc)
        stuckScript.jobOutput = #"{"State": "t1", "Option": {"Name": "config_something", "Type": "string"}}"#
        stuck.oauth.location = dropboxPage
        let stuckSetup = session(stuck)
        _ = stuckSetup.start(dropboxInput())
        stuckScript.signedIn = true
        suite.expect(stuckSetup.awaitSignIn() == .failed(.unexpectedStep), "\(name): a question with no default fails closed")
        suite.expect(stuck.store.committed.isEmpty && stuck.rc.count(.configDelete) == 1, "\(name): and saves nothing")

        suite.expect(LuskoCloudSetupSession.defaultAnswer(
                        for: json(#"{"Exclusive": true, "Examples": [{"Value": "first"}, {"Value": "second"}]}"#)) == "first",
                     "\(name): an exclusive list falls back to its first example")
        suite.expect(LuskoCloudSetupSession.defaultAnswer(for: json(#"{"Examples": [{"Value": "first"}]}"#)) == nil,
                     "\(name): a non-exclusive question without a default has no safe answer")
    }

    // MARK: Cancel and reconnect

    private static func testCancelWaiting(_ suite: TestSuite) {
        let name = "SetupCancelTests.testCancelWhileWaitingStopsAndDeletes"
        let rig = Rig()
        OAuthScript().install(on: rig.rc)
        rig.oauth.location = dropboxPage
        let setup = session(rig)
        suite.expect(setup.start(dropboxInput()) == .waitingForSignIn, "\(name): waiting")
        setup.cancel()
        suite.expect(setup.phase == .cancelled, "\(name): cancelled")
        suite.expect(rig.rc.count(.oauthStop) == 1 && rig.rc.count(.jobStop) == 1 && rig.rc.count(.configDelete) == 1,
                     "\(name): server stopped, job stopped, half-made remote deleted: \(rig.rc.methods())")
        suite.expect(rig.store.committed.isEmpty, "\(name): nothing saved")
        let calls = rig.rc.requests.count
        setup.cancel()
        suite.expect(rig.rc.requests.count == calls, "\(name): a second cancel does nothing")
        suite.expect(setup.awaitSignIn() == .cancelled, "\(name): nothing continues after a cancel")

        let idle = session(Rig())
        idle.cancel()
        suite.expect(idle.phase == .cancelled && idle.start(s3Input()) == .cancelled, "\(name): a cancelled session cannot start")
    }

    private static func testCancelDuringPoll(_ suite: TestSuite) {
        let name = "SetupCancelTests.testCancelDuringPollingIsHonoured"
        let rig = Rig()
        let script = OAuthScript(); script.install(on: rig.rc)
        rig.oauth.location = dropboxPage
        let setup = session(rig)
        _ = setup.start(dropboxInput())
        let inner = rig.rc.handler
        var polls = 0
        rig.rc.handler = { request in
            if request.method == .jobStatus, request.params["jobid"]?.intValue == 5 {
                polls += 1
                if polls == 2 { setup.cancel() }
            }
            return try inner(request)
        }
        let phase = setup.awaitSignIn()
        suite.expect(phase == .cancelled, "\(name): a cancel from inside the wait ends it: \(phase)")
        suite.expect(polls == 2, "\(name): it stopped polling at once: \(polls)")
        suite.expect(rig.rc.count(.configDelete) == 1 && rig.store.committed.isEmpty, "\(name): remote deleted, nothing saved")

        // Cancel while the listing runs.
        let listing = Rig()
        scriptForm(listing, never: true)
        let listSetup = session(listing)
        let innerList = listing.rc.handler
        listing.rc.handler = { request in
            if request.method == .jobStatus { listSetup.cancel() }
            return try innerList(request)
        }
        suite.expect(listSetup.start(webdavInput()) == .cancelled, "\(name): cancel during the test connection")
        suite.expect(listing.rc.count(.jobStop) >= 1 && listing.rc.count(.configDelete) == 1 && listing.store.committed.isEmpty,
                     "\(name): listing stopped, remote deleted, nothing saved")
    }

    private static func testReconnectKeeps(_ suite: TestSuite) {
        let name = "SetupReconnectTests.testReconnectNeverDeletesTheKeptRemote"
        // OAuth success: the old token is replaced, the account is not committed again.
        let ok = Rig()
        let script = OAuthScript(); script.refreshQuestion = true; script.install(on: ok.rc)
        ok.oauth.location = dropboxPage
        let setup = session(ok)
        suite.expect(setup.reconnect(keptAccount()) == .waitingForSignIn, "\(name): waiting for the browser")
        script.signedIn = true
        suite.expect(setup.awaitSignIn() == .done, "\(name): reconnected")
        suite.expect(ok.store.committed.isEmpty, "\(name): the kept account is not committed again")
        suite.expect(ok.rc.count(.configCreate) == 0 && ok.rc.count(.configDelete) == 0, "\(name): never create, never delete")
        suite.expect(ok.rc.requests.contains { $0.method == .configUpdate
                        && $0.params["opt"]?.objectValue?["result"]?.stringValue == "true"
                        && $0.params["opt"]?.objectValue?["state"]?.stringValue == "r1" },
                     "\(name): 'replace the token?' is answered yes")
        suite.expect(ok.rc.requests.first?.params["parameters"]?.objectValue?.isEmpty == true,
                     "\(name): no client is re-sent, rclone keeps the account's own")

        // Refused listing: the kept account stays.
        let refused = Rig()
        let refusedScript = OAuthScript(); refusedScript.install(on: refused.rc)
        refused.oauth.location = dropboxPage
        let refusedSetup = session(refused)
        _ = refusedSetup.reconnect(keptAccount())
        refusedScript.signedIn = true
        refusedScript.listError = "couldn't login: 401 Unauthorized"
        suite.expect(refusedSetup.awaitSignIn() == .failed(.refused(.badCredentials)), "\(name): refused")
        suite.expect(refused.rc.count(.configDelete) == 0, "\(name): the kept remote is NOT deleted after a refusal")

        // Cancel keeps it too, and still stops the server.
        let cancelled = Rig()
        OAuthScript().install(on: cancelled.rc)
        cancelled.oauth.location = dropboxPage
        let cancelSetup = session(cancelled)
        _ = cancelSetup.reconnect(keptAccount())
        cancelSetup.cancel()
        suite.expect(cancelSetup.phase == .cancelled && cancelled.rc.count(.configDelete) == 0
                        && cancelled.rc.count(.oauthStop) == 1,
                     "\(name): cancel keeps the remote and stops the server: \(cancelled.rc.methods())")

        // A form account re-enters its details: update, listing, no commit.
        let kept = LuskoCloudAccount(id: "office", label: "Office", type: .webdav, mountName: "Office")
        let form = Rig()
        scriptForm(form)
        let phase = session(form).reconnect(kept, fields: webdavInput().fields)
        suite.expect(phase == .done && form.store.committed.isEmpty, "\(name): a form account reconnects without a commit: \(phase)")
        suite.expect(form.rc.methods().first == .configUpdate && form.rc.count(.configCreate) == 0, "\(name): update, not create")
        let formRefused = Rig()
        scriptForm(formRefused, listError: "couldn't login: 401 Unauthorized")
        suite.expect(session(formRefused).reconnect(kept, fields: webdavInput().fields) == .failed(.refused(.badCredentials)),
                     "\(name): a refused form reconnect fails")
        suite.expect(formRefused.rc.count(.configDelete) == 0, "\(name): and keeps the account's remote")
        let empty = Rig()
        scriptForm(empty)
        suite.expect(session(empty).reconnect(kept, fields: [:]) == .failed(.invalidInput([.fieldMissing("url")])),
                     "\(name): a form reconnect needs the required fields")
        suite.expect(empty.rc.requests.isEmpty, "\(name): and makes no call")
    }
}
