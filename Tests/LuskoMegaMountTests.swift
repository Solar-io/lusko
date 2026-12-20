// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 and M4 (docs/lusko/WPH-MEGA-MOUNT.md §3.2 to §3.4, §4, §5.1). Called from
// `LuskoCloudMountTests.run`, so `./build.sh --test-suite=lusko-cloud-mount` runs it.
//
// The MEGA side runs against `LuskoFakeMegaClient` (sign-in, 2FA) and a fake `LuskoMegaMountHosting`
// (the SDK's WebDAV server). The mount engine runs against the same four fakes as the driver tests.
// What a fake cannot show (the real SDK server, rclone's webdav backend, the kernel's NFS client) is
// what the live check on the dev account covers; docs/lusko/WPH-MEGA-MOUNT.md §12 says what it did.
//
// Every expectation is a hardcoded value, never derived from the constant it pins. The mutation that
// turns each test red is recorded in §12.

import Foundation

enum LuskoMegaMountTests {
    typealias World = LuskoCloudMountDriverTests.World

    static func run(_ suite: TestSuite) {
        suite.run("MegaMountProvider.testTheMegaProviderAndItsAccountRecord") { testProvider(suite) }
        suite.run("MegaMountProvider.testTheSheetFormIsValidatedAndNothingBecomesAnRcParameter") { testForm(suite) }
        suite.run("MegaMountSetup.testTwoFactorWalksNeedsCodeWrongCodeSignedIn") { testTwoFactor(suite) }
        suite.run("MegaMountSetup.testAnExistingSignInMakesTheMountOneClick") { testOneClick(suite) }
        suite.run("MegaMountSetup.testAStoredSessionStandsInForThePassword") { testStoredSession(suite) }
        suite.run("MegaMountSetup.testAnotherAccountIsRefusedWhileAMountHoldsTheFirst") { testAccountMismatch(suite) }
        suite.run("MegaMountSetup.testReconnectKeepsTheAccount") { testReconnect(suite) }
        suite.run("MegaMountSetup.testWrongPasswordAndNoSessionSaveNothing") { testRefusals(suite) }
        suite.run("MegaMountEngine.testTheMountSequenceOrder") { testSequence(suite) }
        suite.run("MegaMountEngine.testTheRemoteIsAWebDavRemoteWithOverridesAndNoSecret") { testRemote(suite) }
        suite.run("MegaMountEngine.testNoSpawnedProcessSeesTheUrlOrThePort") { testArgv(suite) }
        suite.run("MegaMountEngine.testTheUrlIsRedactedWhileLiveAndReleasedAfter") { testRedaction(suite) }
        suite.run("MegaMountEngine.testAFolderTooLargeIsAStatusNotAHang") { testFolderTooLarge(suite) }
        suite.run("MegaMountEngine.testStartFailuresMapToTheirStatus") { testStartFailures(suite) }
        suite.run("MegaMountEngine.testTheServerStopsLastOnUnmount") { testStopOrder(suite) }
        suite.run("MegaMountEngine.testADrainKeepsTheSdkServerUp") { testDrain(suite) }
        suite.run("MegaMountLifecycle.testTheQuitGateCountsSdkPuts") { testQuitGate(suite) }
        suite.run("MegaMountLifecycle.testAnExpiredSessionLeavesTheMountUpAndSignedOut") { testSessionExpired(suite) }
        suite.run("MegaMountLifecycle.testACrashedLuskoRestartsTheServerOnTheRecordedPort") { testPortRecovery(suite) }
        suite.run("MegaMountLifecycle.testATakenPortMovesTheRemoteAndRebindsTheServe") { testPortMoved(suite) }
        suite.run("MegaMountLifecycle.testWakeRetriesTheSdkThenLooksAgain") { testWake(suite) }
        suite.run("MegaMountLifecycle.testQuotaShowsItsOwnStatus") { testQuota(suite) }
        suite.run("MegaMountLifecycle.testAStalledListingShowsFolderTooLargeAndKeepsTheMount") { testListingStatus(suite) }
        suite.run("MegaMountLifecycle.testOfflineKeepsTheMountAndSaysSo") { testOffline(suite) }
        suite.run("MegaMountLifecycle.testTheStatusWordsAreDistinct") { testWords(suite) }
    }

    // MARK: Fakes

    /// Records every rc request, and answers like the driver tests' fake rcd.
    final class RecordingTransport: LuskoRcTransport {
        let world: World
        let inner: LuskoCloudMountDriverTests.FakeTransport
        private(set) var requests: [LuskoRcRequest] = []
        var failConfig = false
        init(_ world: World) {
            self.world = world
            inner = LuskoCloudMountDriverTests.FakeTransport(world)
        }
        func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue {
            requests.append(request)
            if request.method == .configCreate {
                if failConfig { throw LuskoRcError(code: .remoteUnavailable, status: 500, loginReason: nil) }
                world.events.append("rc:config/create:" + (request.params["name"]?.stringValue ?? "?"))
                return .object([:])
            }
            return try inner.send(request)
        }
        func configRequests() -> [LuskoRcRequest] { requests.filter { $0.method == .configCreate } }
    }

    /// The SDK's WebDAV server as the engine sees it.
    final class FakeHost: LuskoMegaMountHosting {
        let world: World
        static let osPort = 51_234
        /// The root handle in the URL. A test that checks redaction gives itself a handle of its own.
        var rootHandle = "FAKE-ROOT-HANDLE"
        var running: Int?
        var taken: Set<Int> = []
        var startFailure: LuskoMegaMountFailure?
        var probeOutcome: LuskoMegaWebDavListing.Outcome = .listed(entries: 12)
        var puts = 0
        var session = LuskoMegaSessionState.ok
        var quota = false
        var tooLarge = false
        private(set) var starts: [Int?] = []
        private(set) var stops = 0
        private(set) var retries = 0
        init(_ world: World) { self.world = world }

        func startServer(account: String, preferredPort: Int?) -> Result<LuskoMegaServerHandle, LuskoMegaMountFailure> {
            starts.append(preferredPort)
            world.events.append("mega:start:\(preferredPort.map(String.init) ?? "any")")
            if let startFailure { return .failure(startFailure) }
            if running == nil {
                if let wanted = preferredPort, !taken.contains(wanted) { running = wanted } else { running = Self.osPort }
            }
            return .success(handle())
        }
        private func handle() -> LuskoMegaServerHandle {
            let port = running ?? 0
            let link = "http://[::1]:\(port)/\(rootHandle)"
            return LuskoMegaServerHandle(port: port, url: LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link, port: UInt16(port))!)
        }
        func stopServer() { stops += 1; running = nil; world.events.append("mega:stop") }
        func serverPort() -> Int? { running }
        func probe(_ url: URL) -> LuskoMegaWebDavListing.Outcome { world.events.append("mega:probe"); return probeOutcome }
        func inFlightPuts() -> Int { puts }
        func sessionState(account: String) -> LuskoMegaSessionState { session }
        func listingTooLarge() -> Bool { tooLarge }
        func transferQuotaReached() -> Bool { quota }
        func retryConnections() { retries += 1; world.events.append("mega:retry") }
    }

    private struct Rig {
        let world = World()
        let host: FakeHost
        let transport: RecordingTransport
        let engine: LuskoMountEngine
        init() {
            let world = self.world
            host = FakeHost(world)
            let transport = RecordingTransport(world)
            self.transport = transport
            engine = LuskoMountEngine(
                paths: LuskoCloudPaths.make(variant: .developer, home: "/Users/tester")!,
                store: LuskoCloudMountDriverTests.FakeStore(world), runner: LuskoCloudMountDriverTests.FakeRunner(world),
                environment: LuskoCloudMountDriverTests.FakeEnvironment(world),
                transport: { _ in .success(transport) }, mega: host,
                options: LuskoMountEngine.Options(tickInterval: 3600))
        }
    }

    private static let point = "/Users/tester/Cloud/MEGA"
    private static let email = "tester@example.com"

    private static func request() -> LuskoMountRequest {
        var request = LuskoMountRequest(accountID: "mega", mountPoint: point)
        request.megaAccount = email
        return request
    }

    private static func index(_ prefix: String, in events: [String], after: Int = -1) -> Int? {
        events.indices.first { $0 > after && events[$0].hasPrefix(prefix) }
    }

    /// True when every prefix appears, in this order.
    private static func ordered(_ prefixes: [String], in events: [String]) -> Bool {
        var at = -1
        for prefix in prefixes {
            guard let found = index(prefix, in: events, after: at) else { return false }
            at = found
        }
        return true
    }

    private final class Box<V>: @unchecked Sendable { var value: V? }

    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    // MARK: Provider and form

    private static func testProvider(_ suite: TestSuite) {
        let name = "MegaMountProvider.testTheMegaProviderAndItsAccountRecord"
        let provider = LuskoCloudProviders.provider(for: .mega)
        suite.expect(provider.kind == .mega && provider.title == "MEGA", "\(name): the table has a MEGA row")
        suite.expect(provider.rcloneType == "webdav", "\(name): the rclone remote is a webdav remote")
        suite.expect(provider.auth == .megaSDK, "\(name): the auth is the SDK sign-in, not OAuth and not a form")
        suite.expect(LuskoCloudProviderKind(rawValue: "mega") == .mega, "\(name): config.json spells it \"mega\"")

        var account = LuskoCloudAccount(id: "mega", label: "MEGA", type: .mega, mountName: "MEGA")
        account.megaAccount = email
        let json = account.json().objectValue ?? [:]
        suite.expect(json["type"]?.stringValue == "mega" && json["megaAccount"]?.stringValue == email,
                     "\(name): the record names the provider and the account email")
        let credentialLike = json.keys.filter { key in
            ["pass", "password", "secret", "token", "session", "code", "key", "url"].contains { key.lowercased().contains($0) }
        }
        suite.expect(credentialLike.isEmpty, "\(name): no credential-like key is written: \(credentialLike)")
        let decoded = LuskoCloudAccount.decode(account.json(), scope: "t")
        suite.expect(decoded.account?.megaAccount == email && decoded.problems.isEmpty, "\(name): it reads back")
        var bad = account.json().objectValue ?? [:]
        bad["megaAccount"] = .string("not an email")
        let rejected = LuskoCloudAccount.decode(.object(bad), scope: "t")
        suite.expect(rejected.account?.megaAccount == nil && rejected.problems.count == 1,
                     "\(name): a non-email account is dropped with one warning")
        suite.expect(!LuskoCloudAccount.knownKeys.isSubset(of: ["id"]) && LuskoCloudAccount.knownKeys.contains("megaAccount"),
                     "\(name): megaAccount is a known key, so it is not kept as an extra")

        // The record in state.json: new optional fields, and an old file still decodes.
        let record = LuskoCloudMountRecord(accountID: "mega", port: 40_001, serveID: "s", mountPoint: "/m",
                                           mountedAt: "t", megaAccount: email, megaPort: 51_234)
        let data = (try? JSONEncoder().encode(record)) ?? Data()
        let back = try? JSONDecoder().decode(LuskoCloudMountRecord.self, from: data)
        suite.expect(back?.megaPort == 51_234 && back?.megaAccount == email, "\(name): the SDK port is recorded")
        let old = #"{"accountID":"a","port":1,"serveID":"s","mountPoint":"/m","mountedAt":"t"}"#
        let oldBack = try? JSONDecoder().decode(LuskoCloudMountRecord.self, from: Data(old.utf8))
        suite.expect(oldBack != nil && oldBack?.megaPort == nil, "\(name): a state.json without the MEGA fields still decodes")
    }

    private static func testForm(_ suite: TestSuite) {
        let name = "MegaMountProvider.testTheSheetFormIsValidatedAndNothingBecomesAnRcParameter"
        func issues(_ fields: [String: String]) -> [LuskoCloudFormIssue] {
            LuskoCloudSetupForm.validate(LuskoCloudSetupInput(kind: .mega, label: "MEGA", fields: fields), existingCount: 0)
        }
        suite.expect(issues(["email": email]).isEmpty, "\(name): an email alone is enough (the session may stand in)")
        suite.expect(issues([:]) == [.fieldMissing("email")], "\(name): the email is required")
        suite.expect(issues(["email": "nobody"]) == [.fieldInvalid("email")], "\(name): the email must look like one")
        suite.expect(issues(["email": email, "code": "12345"]) == [.fieldInvalid("code")], "\(name): a code is six digits")
        suite.expect(issues(["email": email, "code": "123456"]).isEmpty, "\(name): six digits pass")
        suite.expect(issues(["email": email, "host": "x"]) == [.fieldUnknown("host")], "\(name): an unknown key is refused")
        let input = LuskoCloudSetupInput(kind: .mega, label: "MEGA",
                                         fields: ["email": email, "password": "hunter2-pw", "code": "123456"])
        let parameters = LuskoCloudSetupForm.createParameters(for: input, client: LuskoCloudClient(source: .rcloneBuiltIn, clientID: nil, clientSecret: nil))
        suite.expect(parameters.isEmpty, "\(name): nothing from the sheet is sent to rclone: \(parameters.keys)")
        suite.expect(Set(LuskoCloudSetupForm.secretValues(of: input)) == ["hunter2-pw", "123456"],
                     "\(name): the password and the code are registered as secrets")
    }

    // MARK: Setup

    private final class SetupRC: LuskoRcTransport {
        private(set) var requests: [LuskoRcRequest] = []
        func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue { requests.append(request); return .object([:]) }
    }
    private final class SetupOAuth: LuskoCloudOAuthEnvironment {
        func isLoopbackPortFree() -> Bool { true }
        func redirectLocation(of url: URL) -> String? { nil }
        func openInBrowser(_ url: URL) -> Bool { false }
    }
    private final class SetupStore: LuskoCloudSetupStore {
        var existingAccounts: [LuskoCloudAccount] = []
        private(set) var committed: [LuskoCloudAccount] = []
        func commit(_ account: LuskoCloudAccount) throws -> LuskoCloudAccount { committed.append(account); return account }
    }
    private final class SetupClock: LuskoCloudSetupClock {
        var time: TimeInterval = 100
        func now() -> TimeInterval { time }
        func sleep(_ seconds: TimeInterval) { time += seconds }
        func isoTimestamp() -> String { "2026-10-13T18:00:00Z" }
    }

    private struct SetupRig {
        let fake = LuskoFakeMegaClient()
        let store = LuskoInMemorySessionStore()
        let owner: LuskoMegaAccount
        let rc = SetupRC()
        let accounts = SetupStore()
        init(pin: String? = "123456") {
            let fake = self.fake
            fake.pin = pin
            owner = LuskoMegaAccount(store: store, basePath: nil, makeClient: { fake })
        }
        /// A new session per run, as the sheet makes one.
        func session() -> LuskoCloudSetupSession {
            LuskoCloudSetupSession(
                rc: rc, oauth: SetupOAuth(), store: accounts, clock: SetupClock(),
                mega: LuskoMegaBlockingConnector(connector: LuskoMegaSetupConnector(owner: owner, readyTimeout: 5)))
        }
        func input(_ fields: [String: String]) -> LuskoCloudSetupInput {
            LuskoCloudSetupInput(kind: .mega, label: "My MEGA", fields: fields)
        }
    }

    private static func testTwoFactor(_ suite: TestSuite) {
        let name = "MegaMountSetup.testTwoFactorWalksNeedsCodeWrongCodeSignedIn"
        let rig = SetupRig()
        let password = "right-password"
        let first = rig.session().start(rig.input(["email": email, "password": password]))
        suite.expect(first == .failed(.megaCodeRequired), "\(name): a 2FA account asks for the code first: \(first)")
        suite.expect(rig.accounts.committed.isEmpty, "\(name): nothing is saved while the code is missing")
        let wrong = rig.session().start(rig.input(["email": email, "password": password, "code": "000000"]))
        suite.expect(wrong == .failed(.megaWrongCode), "\(name): a wrong code is a wrong code, not a wrong password: \(wrong)")
        suite.expect(rig.accounts.committed.isEmpty, "\(name): nothing is saved after a wrong code")
        let done = rig.session().start(rig.input(["email": email, "password": password, "code": "123456"]))
        suite.expect(done == .done, "\(name): the right code signs in: \(done)")
        suite.expect(rig.accounts.committed.count == 1 && rig.accounts.committed.first?.megaAccount == email,
                     "\(name): the account is saved with its email")
        suite.expect(rig.accounts.committed.first?.type == .mega && rig.accounts.committed.first?.id == "my-mega",
                     "\(name): it is a MEGA account named from its label")
        suite.expect(rig.rc.requests.isEmpty, "\(name): the sign-in never reaches rclone: \(rig.rc.requests.count) rc calls")
        let stored = rig.store.snapshot
        suite.expect(stored.count == 1 && stored[email] == "FAKE-SESSION-TOKEN-1",
                     "\(name): only the session is stored, under the email: \(stored.keys)")
        let json = String(data: (try? JSONEncoder().encode(rig.accounts.committed.first?.json() ?? .null)) ?? Data(), encoding: .utf8) ?? ""
        suite.expect(!json.contains(password) && !json.contains("123456") && !json.contains("FAKE-SESSION"),
                     "\(name): config.json holds no password, code or session")
        suite.expect(LuskoCloudSetupFailure.megaCodeRequired.keepsSecrets && LuskoCloudSetupFailure.megaWrongCode.keepsSecrets
                     && !LuskoCloudSetupFailure.signInFailed.keepsSecrets && !LuskoCloudSetupFailure.refused(.badCredentials).keepsSecrets,
                     "\(name): only the code steps keep the typed password")
    }

    private static func testOneClick(_ suite: TestSuite) {
        let name = "MegaMountSetup.testAnExistingSignInMakesTheMountOneClick"
        let rig = SetupRig(pin: nil)
        let owner = rig.owner
        let step = blocking { await owner.signIn(email: email, password: "right-password", code: nil) }
        suite.expect(step == .step(.signedIn(email: email)), "\(name): Capture+ signed in first: \(step)")
        let phase = rig.session().start(rig.input(["email": email]))
        suite.expect(phase == .done, "\(name): the mount needs only the email: \(phase)")
        suite.expect(rig.fake.loginCalls.count == 1, "\(name): one login serves both: \(rig.fake.loginCalls.count)")
        suite.expect(rig.accounts.committed.first?.megaAccount == email, "\(name): the account is saved")
    }

    private static func testStoredSession(_ suite: TestSuite) {
        let name = "MegaMountSetup.testAStoredSessionStandsInForThePassword"
        let rig = SetupRig(pin: nil)
        try? rig.store.write("FAKE-SESSION-TOKEN-1", account: email)
        let phase = rig.session().start(rig.input(["email": email]))
        suite.expect(phase == .done, "\(name): the Keychain session resumes: \(phase)")
        suite.expect(rig.fake.resumeTokens == ["FAKE-SESSION-TOKEN-1"] && rig.fake.loginCalls.isEmpty,
                     "\(name): resumed, not logged in again")

        let stale = SetupRig(pin: nil)
        try? stale.store.write("DEAD-TOKEN", account: email)
        let refused = stale.session().start(stale.input(["email": email]))
        suite.expect(refused == .failed(.invalidInput([.fieldMissing("password")])),
                     "\(name): a dead stored session asks for the password: \(refused)")
        suite.expect(stale.store.snapshot.isEmpty, "\(name): and the dead session is deleted")
        suite.expect(stale.accounts.committed.isEmpty, "\(name): nothing is saved")
    }

    private static func testAccountMismatch(_ suite: TestSuite) {
        let name = "MegaMountSetup.testAnotherAccountIsRefusedWhileAMountHoldsTheFirst"
        let rig = SetupRig(pin: nil)
        let owner = rig.owner
        _ = blocking { await owner.signIn(email: email, password: "right-password", code: nil) }
        owner.claim(LuskoMegaClaim(consumer: .cloudMount(id: "m"), account: email, unmount: { true }))
        let other = rig.session().start(rig.input(["email": "other@example.com", "password": "x-password"]))
        suite.expect(other == .failed(.megaOtherAccount), "\(name): the second account is refused: \(other)")
        suite.expect(rig.fake.loginCalls.count == 1 && rig.fake.logoutCalls == 0,
                     "\(name): the first session is untouched: \(rig.fake.loginCalls.count) logins, \(rig.fake.logoutCalls) logouts")
        suite.expect(rig.accounts.committed.isEmpty, "\(name): nothing is saved")
        let noPassword = rig.session().start(rig.input(["email": "other@example.com"]))
        suite.expect(noPassword == .failed(.megaOtherAccount),
                     "\(name): the one-click path refuses the same way: \(noPassword)")
        suite.expect(LuskoCloudSetupFailure.megaOtherAccount.message == "Another MEGA account is mounted. Unmount it first",
                     "\(name): the sheet says what to do")
    }

    private static func testReconnect(_ suite: TestSuite) {
        let name = "MegaMountSetup.testReconnectKeepsTheAccount"
        let rig = SetupRig(pin: nil)
        var account = LuskoCloudAccount(id: "mega", label: "MEGA", type: .mega, mountName: "MEGA")
        account.megaAccount = email
        let session = rig.session()
        let phase = session.reconnect(account, fields: ["email": email, "password": "right-password"])
        suite.expect(phase == .done, "\(name): signing in again works: \(phase)")
        suite.expect(session.account == account, "\(name): the kept account is the result, unchanged")
        suite.expect(rig.accounts.committed.isEmpty, "\(name): a reconnect adds no second account")
        suite.expect(rig.rc.requests.isEmpty, "\(name): and deletes no remote")
    }

    private static func testRefusals(_ suite: TestSuite) {
        let name = "MegaMountSetup.testWrongPasswordAndNoSessionSaveNothing"
        let rig = SetupRig(pin: nil)
        let wrong = rig.session().start(rig.input(["email": email, "password": "not-the-password"]))
        suite.expect(wrong == .failed(.refused(.badCredentials)), "\(name): a wrong password is a refusal: \(wrong)")
        let nothing = rig.session().start(rig.input(["email": email]))
        suite.expect(nothing == .failed(.invalidInput([.fieldMissing("password")])),
                     "\(name): no password and no session asks for the password: \(nothing)")
        suite.expect(rig.accounts.committed.isEmpty && rig.rc.requests.isEmpty, "\(name): nothing saved, nothing sent to rclone")
        let unlinked = SetupRig(pin: nil)
        unlinked.fake.networkUp = false
        let offline = unlinked.session().start(unlinked.input(["email": email, "password": "right-password"]))
        suite.expect(offline == .failed(.refused(.network)), "\(name): offline reads as a network failure: \(offline)")
        let bare = LuskoCloudSetupSession(rc: SetupRC(), oauth: SetupOAuth(), store: SetupStore(), clock: SetupClock())
        suite.expect(bare.start(rig.input(["email": email])) == .failed(.megaUnavailable),
                     "\(name): a build without the SDK says so instead of pretending")
    }

    // MARK: Engine

    private static func testSequence(_ suite: TestSuite) {
        let name = "MegaMountEngine.testTheMountSequenceOrder"
        let rig = Rig()
        let outcome = rig.engine.mount(request())
        suite.expect(outcome == .done, "\(name): the mount succeeds: \(outcome)")
        let events = rig.world.events
        suite.expect(ordered(["mega:start:any", "mega:probe", "record:mega:mounting", "rc:config/create:mixer-mega",
                              "rc:serve/start", "record:mega:mounting", "run:/sbin/mount_nfs", "record:mega:mounted"], in: events),
                     "\(name): start, probe, record the SDK port, point the remote, serve, record, mount: \(events)")
        let first = rig.world.state.mounts.first
        suite.expect(first?.megaPort == 51_234 && first?.megaAccount == email && first?.phase == .mounted,
                     "\(name): the record keeps the SDK port and account: \(String(describing: first))")
        suite.expect(rig.engine.snapshot(for: "mega").status == .mounted, "\(name): the account is mounted")
        // The recorded port is what a later start asks for.
        let again = Rig()
        again.host.taken = []
        _ = again.engine.mount(request())
        _ = again.engine.unmount(accountID: "mega")
        suite.expect(again.world.state.mounts.isEmpty, "\(name): an unmount with nothing queued leaves no record")
    }

    private static func testRemote(_ suite: TestSuite) {
        let name = "MegaMountEngine.testTheRemoteIsAWebDavRemoteWithOverridesAndNoSecret"
        let rig = Rig()
        _ = rig.engine.mount(request())
        let configs = rig.transport.configRequests()
        suite.expect(configs.count == 1, "\(name): one config/create per start: \(configs.count)")
        guard let config = configs.first else { return }
        suite.expect(config.params["name"]?.stringValue == "mixer-mega" && config.params["type"]?.stringValue == "webdav",
                     "\(name): the account's own remote, type webdav")
        let parameters = config.params["parameters"]?.objectValue ?? [:]
        suite.expect(parameters["url"]?.stringValue == "http://localhost:51234/FAKE-ROOT-HANDLE",
                     "\(name): the url is the SDK server's root, host localhost: \(parameters["url"]?.stringValue ?? "nil")")
        suite.expect(parameters["vendor"]?.stringValue == "other", "\(name): vendor other")
        suite.expect(parameters["override.timeout"]?.stringValue == "15m", "\(name): the PUT waits up to 15 minutes")
        suite.expect(parameters["override.contimeout"]?.stringValue == "5s", "\(name): connecting gives up after 5 seconds")
        suite.expect(parameters["override.low_level_retries"]?.stringValue == "2", "\(name): no hot retry loop")
        suite.expect(Set(parameters.keys) == ["url", "vendor", "override.timeout", "override.contimeout", "override.low_level_retries"],
                     "\(name): nothing else is in the remote: \(parameters.keys.sorted())")
        let dump = String(data: (try? config.body()) ?? Data(), encoding: .utf8) ?? ""
        for forbidden in ["password", "pass\"", "session", "tester@example.com", "123456"] {
            suite.expect(!dump.contains(forbidden), "\(name): the config request holds no \(forbidden)")
        }
    }

    private static func testArgv(_ suite: TestSuite) {
        let name = "MegaMountEngine.testNoSpawnedProcessSeesTheUrlOrThePort"
        let rig = Rig()
        _ = rig.engine.mount(request())
        _ = rig.engine.unmount(accountID: "mega")
        suite.expect(!rig.world.commands.isEmpty, "\(name): commands ran (mount_nfs and umount)")
        let argv = rig.world.commands.map { $0.joined(separator: " ") }.joined(separator: "\n")
        for secret in ["51234", "FAKE-ROOT-HANDLE", "localhost:51234", "[::1]"] {
            suite.expect(!argv.contains(secret), "\(name): no argv holds \(secret)")
        }
        suite.expect(argv.contains("port=40000"), "\(name): the NFS port is rclone's own, not the SDK's")
        // The serve parameters travel over the rc socket and name only the NFS side.
        let serve = rig.world.serveParams.map { params in
            params.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ",")
        }.joined(separator: "\n")
        suite.expect(!serve.contains("51234") && !serve.contains("FAKE-ROOT-HANDLE"), "\(name): serve/start carries no SDK URL")
        let sdkMentions = rig.transport.requests.filter { request in
            request.method != .configCreate
                && ((String(data: (try? request.body()) ?? Data(), encoding: .utf8) ?? "").contains("FAKE-ROOT-HANDLE"))
        }
        suite.expect(sdkMentions.isEmpty, "\(name): only config/create carries the URL")
    }

    private static func testRedaction(_ suite: TestSuite) {
        let name = "MegaMountEngine.testTheUrlIsRedactedWhileLiveAndReleasedAfter"
        let before = LuskoRedaction.registeredSecretCount
        let rig = Rig()
        rig.host.rootHandle = "REDACTION-TEST-HANDLE"
        _ = rig.engine.mount(request())
        let line = LuskoRedaction.redact("rclone: GET http://localhost:51234/REDACTION-TEST-HANDLE/Docs failed")
        suite.expect(!line.contains("REDACTION-TEST-HANDLE"), "\(name): a log line with the URL is scrubbed: \(line)")
        suite.expect(LuskoRedaction.registeredSecretCount > before, "\(name): the URL is registered while the server runs")
        _ = rig.engine.unmount(accountID: "mega")
        suite.expect(LuskoRedaction.registeredSecretCount == before,
                     "\(name): and released when the server stops: \(LuskoRedaction.registeredSecretCount) vs \(before)")
        let after = LuskoRedaction.redact("http://localhost:51234/REDACTION-TEST-HANDLE")
        suite.expect(after.contains("REDACTION-TEST-HANDLE"), "\(name): nothing stale stays registered")
    }

    private static func testFolderTooLarge(_ suite: TestSuite) {
        let name = "MegaMountEngine.testAFolderTooLargeIsAStatusNotAHang"
        let rig = Rig()
        rig.host.probeOutcome = .folderTooLarge
        let outcome = rig.engine.mount(request())
        suite.expect(outcome == .failed(.megaFolderTooLarge), "\(name): the mount answers at once: \(outcome)")
        suite.expect(rig.engine.snapshot(for: "mega").status == .failed(.megaFolderTooLarge), "\(name): the status says so")
        suite.expect(rig.world.state.mounts.isEmpty, "\(name): no record is left")
        suite.expect(rig.transport.configRequests().isEmpty && rig.world.servers.isEmpty,
                     "\(name): rclone was never pointed at the folder")
        suite.expect(rig.world.commands.isEmpty, "\(name): no mount was attempted")
        suite.expect(rig.host.stops == 1 && rig.host.running == nil, "\(name): the SDK server is stopped again")
        suite.expect(LuskoCloudMountStrings.megaFolderTooLarge.contains("4,500"), "\(name): the line gives the limit")

        let verdicts: [(LuskoMegaWebDavListing.Outcome, LuskoMegaListingVerdict)] = [
            (.listed(entries: 3), .ok),
            (.folderTooLarge, .failure(.megaFolderTooLarge)),
            (.timedOut, .failure(.megaServerUnavailable)),
            (.failed(status: 500), .failure(.megaServerUnavailable)),
            (.transportError, .failure(.megaServerUnavailable)),
        ]
        for (outcome, verdict) in verdicts {
            suite.expect(LuskoMegaListingVerdict.of(outcome) == verdict, "\(name): \(outcome) -> \(verdict)")
        }
        let timedOut = Rig()
        timedOut.host.probeOutcome = .timedOut
        suite.expect(timedOut.engine.mount(request()) == .failed(.megaServerUnavailable),
                     "\(name): a root that never answers fails the mount too")
    }

    private static func testStartFailures(_ suite: TestSuite) {
        let name = "MegaMountEngine.testStartFailuresMapToTheirStatus"
        let cases: [(LuskoMegaMountFailure, LuskoMountFailure)] = [
            (.signedOut, .megaSignedOut), (.notReady, .megaNotReady), (.serverUnavailable, .megaServerUnavailable),
        ]
        for (start, expected) in cases {
            let rig = Rig()
            rig.host.startFailure = start
            let outcome = rig.engine.mount(request())
            suite.expect(outcome == .failed(expected), "\(name): \(start) -> \(expected): \(outcome)")
            suite.expect(rig.world.state.mounts.isEmpty && rig.world.commands.isEmpty && rig.world.servers.isEmpty,
                         "\(name): \(start) leaves nothing behind")
        }
        let configFails = Rig()
        configFails.transport.failConfig = true
        suite.expect(configFails.engine.mount(request()) == .failed(.serveFailed), "\(name): a refused remote fails the mount")
        suite.expect(configFails.world.state.mounts.isEmpty && configFails.host.running == nil,
                     "\(name): and the early record and the server are released")
        let plain = Rig()
        var dropbox = LuskoMountRequest(accountID: "dropbox", mountPoint: "/Users/tester/Cloud/Dropbox")
        dropbox.megaAccount = nil
        suite.expect(plain.engine.mount(dropbox) == .done && plain.host.starts.isEmpty && plain.transport.configRequests().isEmpty,
                     "\(name): a non-MEGA mount never touches the MEGA side")
    }

    private static func testStopOrder(_ suite: TestSuite) {
        let name = "MegaMountEngine.testTheServerStopsLastOnUnmount"
        let rig = Rig()
        _ = rig.engine.mount(request())
        let mark = rig.world.events.count
        let outcome = rig.engine.unmount(accountID: "mega")
        suite.expect(outcome == .done, "\(name): the unmount works: \(outcome)")
        let tail = Array(rig.world.events[mark...])
        suite.expect(ordered(["run:/sbin/umount", "rc:serve/stop", "record:mega:dropped", "mega:stop"], in: tail),
                     "\(name): umount, serve/stop, drop the record, then stop the SDK server: \(tail)")
        suite.expect(rig.host.running == nil, "\(name): the SDK server is down")

        // A failed mount of some other account must not stop the server a MEGA mount is using.
        let busy = Rig()
        _ = busy.engine.mount(request())
        busy.world.mountMode = .failExit
        let other = busy.engine.mount(LuskoMountRequest(accountID: "dropbox", mountPoint: "/Users/tester/Cloud/Dropbox"))
        suite.expect(other == .failed(.mountFailed), "\(name): the other account's mount fails: \(other)")
        suite.expect(busy.host.running == 51_234 && busy.host.stops == 0,
                     "\(name): and the SDK server stays up for the MEGA mount")
    }

    private static func testDrain(_ suite: TestSuite) {
        let name = "MegaMountEngine.testADrainKeepsTheSdkServerUp"
        let rig = Rig()
        _ = rig.engine.mount(request())
        rig.world.queued = 2
        let outcome = rig.engine.unmount(accountID: "mega")
        suite.expect(outcome == .done, "\(name): the unmount itself works: \(outcome)")
        suite.expect(rig.engine.snapshot(for: "mega").status == .finishingUploads(2), "\(name): two uploads are finishing")
        suite.expect(rig.host.running == 51_234 && rig.host.stops == 0,
                     "\(name): the SDK server stays up while rclone still has files to send")
        suite.expect(rig.world.state.mounts.first?.phase == .draining, "\(name): the record is draining")
        rig.world.queued = 0
        rig.engine.tick()
        suite.expect(rig.world.state.mounts.isEmpty && rig.host.stops == 1 && rig.host.running == nil,
                     "\(name): once the cache is empty the record goes and the server stops")
    }

    // MARK: Lifecycle

    private static func testQuitGate(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testTheQuitGateCountsSdkPuts"
        var snapshot = LuskoMountSnapshot(accountID: "mega")
        snapshot.status = .mounted
        snapshot.sdkPuts = 1
        suite.expect(LuskoCloudQuitGate.pending(in: [snapshot]) == 1, "\(name): one SDK PUT, no rclone upload: 1 pending")
        suite.expect(LuskoCloudQuitGate.decide(LuskoCloudDirtyCounts(uploadsQueued: LuskoCloudQuitGate.pending(in: [snapshot]),
                                                                    uploadsInProgress: 0)) == .confirm(pending: 1),
                     "\(name): the quit asks first")
        snapshot.pendingUploads = 1
        suite.expect(LuskoCloudQuitGate.pending(in: [snapshot]) == 1,
                     "\(name): the same file counted by rclone and by the SDK is one file")
        snapshot.pendingUploads = 3
        snapshot.sdkPuts = 1
        suite.expect(LuskoCloudQuitGate.pending(in: [snapshot]) == 3, "\(name): rclone's larger queue wins")
        snapshot.pendingUploads = 0
        snapshot.sdkPuts = 0
        suite.expect(LuskoCloudQuitGate.pending(in: [snapshot]) == 0, "\(name): nothing in flight, nothing to ask")

        // The engine fills the number in from the host at each watchdog pass.
        let rig = Rig()
        _ = rig.engine.mount(request())
        rig.host.puts = 2
        rig.engine.tick()
        suite.expect(rig.engine.snapshot(for: "mega").sdkPuts == 2, "\(name): the watchdog reads the SDK's PUT count")
        suite.expect(LuskoCloudQuitGate.pending(in: Array(rig.engine.snapshots().values)) == 2,
                     "\(name): and the gate sees it")
        rig.host.puts = 0
        rig.engine.tick()
        suite.expect(rig.engine.snapshot(for: "mega").sdkPuts == 0, "\(name): it goes back down")
    }

    private static func testSessionExpired(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testAnExpiredSessionLeavesTheMountUpAndSignedOut"
        let rig = Rig()
        _ = rig.engine.mount(request())
        let commandsBefore = rig.world.commands.count
        rig.host.session = .expired
        rig.engine.tick()
        let snapshot = rig.engine.snapshot(for: "mega")
        suite.expect(snapshot.status == .mounted, "\(name): the mount stays mounted: \(snapshot.status)")
        suite.expect(snapshot.loginReason == .authExpired, "\(name): the reason is the expired sign-in")
        suite.expect(snapshot.chip() == .signedOut, "\(name): the chip says signed out: \(snapshot.chip())")
        suite.expect(rig.world.table == [point] && rig.world.commands.count == commandsBefore,
                     "\(name): nothing was unmounted, so dirty files are not lost")
        suite.expect(rig.world.state.mounts.first?.phase == .mounted && rig.world.servers.count == 1,
                     "\(name): the record and the rclone server are kept")
        // Signing in again clears it without a remount.
        rig.host.session = .ok
        rig.engine.tick()
        suite.expect(rig.engine.snapshot(for: "mega").loginReason == nil && rig.engine.snapshot(for: "mega").chip() == .mounted,
                     "\(name): after sign-in the same mount is healthy again")
        rig.host.session = .signedOut
        rig.engine.recheckSignIn()
        // `recheckSignIn` runs on the engine queue; a synchronous call behind it waits for it.
        _ = rig.engine.recordedMounts()
        suite.expect(rig.engine.snapshot(for: "mega").loginReason == .authExpired,
                     "\(name): a missing session reads the same, from the explicit re-check too")
    }

    /// A mounted MEGA account whose Lusko then "crashed": rclone's server and the mount are still
    /// there, the SDK server (a new process) is not.
    private static func crashedLusko(takenPort: Bool = false) -> Rig {
        let rig = Rig()
        rig.world.table = [point]
        rig.world.servers = [("nfs-1-40000", 40_000)]
        rig.world.state.mounts = [LuskoCloudMountRecord(
            accountID: "mega", port: 40_000, serveID: "nfs-1-40000", mountPoint: point, mountedAt: "t",
            phase: .mounted, fs: "mixer-mega:", megaAccount: email, megaPort: 51_500)]
        if takenPort { rig.host.taken = [51_500] }
        return rig
    }

    private static func testPortRecovery(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testACrashedLuskoRestartsTheServerOnTheRecordedPort"
        let rig = crashedLusko()
        rig.engine.tick()
        suite.expect(rig.host.starts == [51_500], "\(name): the SDK server is asked for the recorded port: \(rig.host.starts)")
        suite.expect(rig.host.running == 51_500, "\(name): and gets it")
        suite.expect(rig.transport.configRequests().isEmpty,
                     "\(name): the remote rclone holds still answers, so it is not rewritten")
        suite.expect(rig.world.servers.map(\.id) == ["nfs-1-40000"], "\(name): rclone's server is left alone")
        suite.expect(rig.world.table == [point] && rig.engine.snapshot(for: "mega").status == .mounted,
                     "\(name): the mount never went away")
        // Launch recovery does the same first, before it unmounts.
        let launch = crashedLusko()
        launch.engine.recover()
        let events = launch.world.events
        suite.expect(ordered(["mega:start:51500", "run:/sbin/umount"], in: events),
                     "\(name): launch recovery starts the server before it touches the mount: \(events)")
    }

    private static func testPortMoved(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testATakenPortMovesTheRemoteAndRebindsTheServe"
        let rig = crashedLusko(takenPort: true)
        rig.engine.tick()
        suite.expect(rig.host.starts == [51_500] && rig.host.running == 51_234,
                     "\(name): the recorded port was taken, so the server took another: \(rig.host.running ?? 0)")
        let configs = rig.transport.configRequests()
        let url = configs.first?.params["parameters"]?.objectValue?["url"]?.stringValue
        suite.expect(configs.count == 1 && url == "http://localhost:51234/FAKE-ROOT-HANDLE",
                     "\(name): the remote now names the new port: \(url ?? "nil")")
        suite.expect(rig.world.state.mounts.first?.megaPort == 51_234, "\(name): the record follows")
        let events = rig.world.events
        suite.expect(ordered(["mega:start:51500", "rc:config/create:mixer-mega", "rc:serve/stop", "rc:serve/start:40000"], in: events),
                     "\(name): new URL first, then the serve is restarted on its own NFS port: \(events)")
        suite.expect(rig.world.servers.map(\.port) == [40_000] && rig.world.table == [point],
                     "\(name): the same NFS port serves and the mount stays: \(rig.world.servers.map(\.port))")
    }

    private static func testWake(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testWakeRetriesTheSdkThenLooksAgain"
        let rig = Rig()
        _ = rig.engine.mount(request())
        rig.host.session = .expired
        rig.engine.systemDidWake()
        _ = rig.engine.recordedMounts()          // waits behind the wake pass on the engine queue
        suite.expect(rig.host.retries == 1, "\(name): the SDK is told to retry its connections once")
        let events = rig.world.events
        suite.expect(index("mega:retry", in: events) != nil && index("mega:retry", in: events)! > (index("record:mega:mounted", in: events) ?? 0),
                     "\(name): after the mount, on wake")
        suite.expect(rig.engine.snapshot(for: "mega").loginReason == .authExpired,
                     "\(name): wake surfaces an expired session without an rclone call")
        suite.expect(!rig.transport.requests.contains { $0.method == .about },
                     "\(name): the webdav remote is never asked for `about`")
    }

    private static func testQuota(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testQuotaShowsItsOwnStatus"
        let rig = Rig()
        _ = rig.engine.mount(request())
        rig.host.quota = true
        rig.engine.tick()
        let snapshot = rig.engine.snapshot(for: "mega")
        suite.expect(snapshot.transferQuota && snapshot.chip() == .quotaReached, "\(name): the chip is the quota chip: \(snapshot.chip())")
        suite.expect(LuskoCloudMountStrings.quotaReached == "MEGA transfer quota reached (try again later)", "\(name): the words")
        suite.expect(snapshot.status == .mounted, "\(name): the mount stays up; reads fail, nothing loops")
        var input = LuskoCloudStatusInput()
        input.mounted = true
        input.transferQuota = true
        input.offline = true
        suite.expect(LuskoCloudStatus.chip(for: input) == .quotaReached, "\(name): quota outranks offline")
        input.storageFull = true
        suite.expect(LuskoCloudStatus.chip(for: input) == .storageFull, "\(name): a full disk outranks quota")
        input.storageFull = false
        input.loginReason = .authExpired
        suite.expect(LuskoCloudStatus.chip(for: input) == .signedOut, "\(name): a lost sign-in outranks quota")
        rig.host.quota = false
        rig.engine.tick()
        suite.expect(rig.engine.snapshot(for: "mega").chip() == .mounted, "\(name): it clears when MEGA stops saying it")

        var account = LuskoCloudAccount(id: "mega", label: "MEGA", type: .mega, mountName: "MEGA")
        account.megaAccount = email
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [account]
        facts.snapshots["mega"] = snapshot
        let row = LuskoCloudSurface.row(for: account, facts: facts)
        suite.expect(row.tag.text == "Quota reached" && row.detail == "MEGA transfer quota reached. Try again later.",
                     "\(name): the row says it: \(row.tag.text) / \(row.detail ?? "nil")")
        suite.expect(row.action == nil, "\(name): and offers no action for something only time fixes")
    }

    private static func testListingStatus(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testAStalledListingShowsFolderTooLargeAndKeepsTheMount"
        let rig = Rig()
        _ = rig.engine.mount(request())
        rig.host.tooLarge = true
        rig.engine.tick()
        let snapshot = rig.engine.snapshot(for: "mega")
        suite.expect(snapshot.listingTooLarge && snapshot.chip() == .folderTooLarge, "\(name): the chip names it: \(snapshot.chip())")
        suite.expect(snapshot.status == .mounted && rig.world.table == [point], "\(name): the mount stays, every other folder works")
        var account = LuskoCloudAccount(id: "mega", label: "MEGA", type: .mega, mountName: "MEGA")
        account.megaAccount = email
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [account]
        facts.snapshots["mega"] = snapshot
        let row = LuskoCloudSurface.row(for: account, facts: facts)
        suite.expect(row.tag.text == "Folder too large" && row.tag.tone == .caution, "\(name): the tag: \(row.tag.text)")
        suite.expect(row.detail?.hasPrefix("A MEGA folder has too many items to list") == true, "\(name): the line says what to do")
        suite.expect(row.isOn && row.canShowInFinder && !row.needsAttention, "\(name): the row stays usable and asks for nothing")
        var input = LuskoCloudStatusInput()
        input.mounted = true
        input.listingTooLarge = true
        input.offline = true
        suite.expect(LuskoCloudStatus.chip(for: input) == .offline, "\(name): offline outranks it")
        input.offline = false
        input.transferQuota = true
        suite.expect(LuskoCloudStatus.chip(for: input) == .quotaReached, "\(name): quota outranks it")
        rig.host.tooLarge = false
        rig.engine.tick()
        suite.expect(rig.engine.snapshot(for: "mega").chip() == .mounted, "\(name): it fades when no listing stalls any more")
    }

    private static func testOffline(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testOfflineKeepsTheMountAndSaysSo"
        let rig = Rig()
        _ = rig.engine.mount(request())
        var account = LuskoCloudAccount(id: "mega", label: "MEGA", type: .mega, mountName: "MEGA")
        account.megaAccount = email
        var facts = LuskoCloudSurfaceFacts()
        facts.accounts = [account]
        facts.snapshots["mega"] = rig.engine.snapshot(for: "mega")
        facts.networkOffline = true
        let row = LuskoCloudSurface.row(for: account, facts: facts)
        suite.expect(row.tag.text == "Offline" && row.detail == "Offline: cached files only.",
                     "\(name): the row says offline: \(row.tag.text)")
        suite.expect(row.isOn && row.canShowInFinder, "\(name): the volume stays mounted and openable")
        suite.expect(rig.world.table == [point], "\(name): and no command touched it")
        suite.expect(row.symbolName == "m.circle" && row.providerTitle == "MEGA", "\(name): the tile is the MEGA one")
        facts.networkOffline = false
        var signedOut = rig.engine.snapshot(for: "mega")
        signedOut.loginReason = .authExpired
        facts.snapshots["mega"] = signedOut
        let expired = LuskoCloudSurface.row(for: account, facts: facts)
        suite.expect(expired.action == .signInAgain && expired.detail == "Signed out of MEGA.",
                     "\(name): signed out offers Sign in again: \(expired.detail ?? "nil")")
    }

    private static func testWords(_ suite: TestSuite) {
        let name = "MegaMountLifecycle.testTheStatusWordsAreDistinct"
        let failures: [LuskoMountFailure] = [.megaSignedOut, .megaNotReady, .megaServerUnavailable, .megaFolderTooLarge]
        let words = failures.map(\.message)
        suite.expect(Set(words).count == 4 && words.allSatisfy { !$0.isEmpty }, "\(name): four different lines")
        suite.expect(LuskoMountFailure.megaSignedOut.message == "Signed out of MEGA. Sign in again.", "\(name): signed out")
        suite.expect(LuskoMountFailure.megaFolderTooLarge.message.hasPrefix("A MEGA folder has too many items to list"),
                     "\(name): too large")
        for word in words {
            for leak in ["localhost", "http", "::1", "port"] {
                suite.expect(!word.lowercased().contains(leak), "\(name): no \(leak) in \"\(word)\"")
            }
        }
        suite.expect(LuskoMegaRemote.redactionTokens(for: URL(string: "http://localhost:51234/FAKE-ROOT-HANDLE")!)
                        == ["http://localhost:51234/FAKE-ROOT-HANDLE", "/FAKE-ROOT-HANDLE"],
                     "\(name): both the URL and its handle path are redacted")
    }
}
