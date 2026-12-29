// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's direct upload to the sync server (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.5). Called from LuskoFilerTests.run. Expected values are HARDCODED.
//
// Two kinds of the sync server are used, and neither is the person's own:
//   - the sync server's REAL, unmodified sync service (cloud/noet-notes-service.mjs; the sync server was renamed noet on 2026-11-15), started here in test mode (NODE_ENV=test, static test tokens, a temp data folder, a registered test port),
//     so the shapes Filer sends and reads are the service's own and not ones the tests made up.
//   - A fake Supabase and scripted services, for the sign-in rules (refresh, rotation, 401, dead grants) that a real sign-in cannot be made to show on demand.
// The tokens in these tests are made-up strings. No test reaches the production sync service or the real sign-in service.

import CryptoKit
import Foundation

// MARK: support

/// Sends requests to a closure and remembers every one. `nil` from the handler is a network that is down.
final class DirectScriptedHTTP: LuskoAIHTTPSending, @unchecked Sendable {
    struct Seen: Sendable {
        var method: String
        var url: URL
        var headers: [String: String]
        var body: Data
        var path: String { url.path }
        var query: [String: String] {
            Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
    }

    private let lock = NSLock()
    private var log: [Seen] = []
    var delayNanoseconds: UInt64 = 0
    /// Called before the request is answered, with the request: a test uses it to change the world between a read and a write.
    var before: (@Sendable (Seen) -> Void)?
    var handler: @Sendable (Seen) -> (Int, Data)?
    /// When set, requests go here instead of the handler (the real service).
    var forward: LuskoAIHTTPSending?

    init(handler: @escaping @Sendable (Seen) -> (Int, Data)? = { _ in (200, Data("{}".utf8)) }) { self.handler = handler }

    var seen: [Seen] { lock.withLock { log } }
    func count(_ method: String, _ path: String) -> Int { seen.filter { $0.method == method && $0.path == path }.count }

    func send(_ request: URLRequest, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        let entry = Seen(method: request.httpMethod ?? "GET", url: request.url ?? URL(fileURLWithPath: "/"), headers: request.allHTTPHeaderFields ?? [:], body: request.httpBody ?? Data())
        lock.withLock { log.append(entry) }
        before?(entry)
        if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
        if let forward { return try await forward.send(request, timeout: timeout) }
        guard let (status, body) = handler(entry) else { throw URLError(.cannotConnectToHost) }
        let response = HTTPURLResponse(url: entry.url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }
}

/// A made-up Supabase: it hands out rotating tokens and refuses a refresh token that was already spent, as the real one does.
final class DirectFakeSupabase: @unchecked Sendable {
    enum Mode { case ok, dead(String), status(Int), down }
    private let lock = NSLock()
    private var refreshToken = "refresh-1"
    private var generation = 1
    private var _refreshPresented: [String] = []
    private var _pkce: [[String: LuskoJSONValue]] = []
    private var _logouts = 0
    var mode: Mode = .ok

    var refreshPresented: [String] { lock.withLock { _refreshPresented } }
    var pkceBodies: [[String: LuskoJSONValue]] { lock.withLock { _pkce } }
    var logouts: Int { lock.withLock { _logouts } }

    private func session(access: String, refresh: String) -> Data {
        let body: LuskoJSONValue = .object(["access_token": .string(access), "refresh_token": .string(refresh), "expires_at": .int(Int(Date().timeIntervalSince1970) + 3_600), "expires_in": .int(3_600),
                                            "user": .object(["id": "user-1", "user_metadata": .object(["user_name": "sam"])])])
        return (try? JSONEncoder().encode(body)) ?? Data()
    }

    func handle(_ request: DirectScriptedHTTP.Seen) -> (Int, Data)? {
        let body = (try? JSONDecoder().decode(LuskoJSONValue.self, from: request.body))?.objectValue ?? [:]
        if request.path == "/auth/v1/logout" { lock.withLock { _logouts += 1 }; return (204, Data()) }
        if request.query["grant_type"] == "pkce" {
            lock.withLock { _pkce.append(body) }
            return (200, session(access: "access-pkce", refresh: "refresh-pkce"))
        }
        guard request.path == "/auth/v1/token", request.query["grant_type"] == "refresh_token" else { return (404, Data()) }
        let presented = body["refresh_token"]?.stringValue ?? ""
        lock.withLock { _refreshPresented.append(presented) }
        switch mode {
        case .down: return nil
        case .status(let code): return (code, Data(#"{"msg":"upstream"}"#.utf8))
        case .dead(let code): return (400, Data(#"{"error":"\#(code)","error_description":"Invalid Refresh Token"}"#.utf8))
        case .ok:
            return lock.withLock {
                guard presented == refreshToken else { return (400, Data(#"{"code":400,"error_code":"refresh_token_already_used","msg":"Invalid Refresh Token: Already Used"}"#.utf8)) }
                generation += 1
                refreshToken = "refresh-\(generation)"
                return (200, session(access: "access-\(generation)", refresh: refreshToken))
            }
        }
    }
}

/// the sync server's own sync service, started from its repository in test mode on a registered test port. Stopped and deleted afterwards.
final class SyncServiceHarness: @unchecked Sendable {
    let port: Int
    let dir: URL
    private let process = Process()
    var address: String { "http://127.0.0.1:\(port)" }
    /// The two test users: a token for each.
    static let tokenA = "tok-a-0f3c9e", userA = "user-a", tokenB = "tok-b-91d2a7", userB = "user-b"

    private init(port: Int, dir: URL) { self.port = port; self.dir = dir }

    static func repository() -> String { ProcessInfo.processInfo.environment["FILER_THUNK_REPO"] ?? "" }

    /// Why the real service cannot be run on this machine at all (the sync server
    /// repository is private and needs Node), or nil when it can. A machine
    /// without them skips the real-service cases; one that has them and still
    /// cannot start the service fails.
    static func missingPrerequisite() -> String? {
        guard FileManager.default.fileExists(atPath: repository() + "/cloud/noet-notes-service.mjs") else {
            return "no the sync server repository at \(repository()) (set FILER_THUNK_REPO)"
        }
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
        guard dirs.contains(where: { FileManager.default.isExecutableFile(atPath: "\($0)/node") }) else { return "node is not installed" }
        return nil
    }

    /// How many real-service cases were skipped this run; the Filer check count only holds when none were.
    nonisolated(unsafe) static var skipped = 0

    /// Called when `start()` returned nil: a skip when a prerequisite is missing, a failure otherwise.
    static func reportUnavailable(_ suite: TestSuite, _ name: String) {
        if let why = missingPrerequisite() {
            skipped += 1
            print("  SKIP \(name): \(why)")
            suite.expect(true, "\(name): skipped, \(why)")
        } else {
            suite.expect(false, "\(name): the sync server's real sync service could not be started (\(repository()))")
        }
    }

    static func start() -> SyncServiceHarness? {
        let script = repository() + "/cloud/noet-notes-service.mjs"
        guard FileManager.default.fileExists(atPath: script) else { return nil }
        let port = Int(ProcessInfo.processInfo.environment["FILER_THUNK_TEST_PORT"] ?? "") ?? 0
        guard port != 0 else { return nil }
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-thunk-service-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let made = SyncServiceHarness(port: port, dir: dir)
        made.process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        made.process.arguments = ["node", script]
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("SUPABASE") || key.hasPrefix("THUNK_") || key.hasPrefix("NOET_") { env.removeValue(forKey: key) }
        env["NODE_ENV"] = "test"
        // The sync server refuses to start without the browser origins it may serve (its ALLOWED_ORIGINS, checked 2026-11-25).
        env["ALLOWED_ORIGINS"] = "http://127.0.0.1"
        env["SUPABASE_URL"] = "http://127.0.0.1:9"   // the discard port, as the sync server's own service tests do: a real sign-in check can never reach anything
        env["NOET_TEST_TOKENS"] = "\(tokenA):\(userA),\(tokenB):\(userB)"
        env["NOET_DATA_DIR"] = dir.appendingPathComponent("data").path
        env["PORT"] = String(port)
        made.process.environment = env
        let log = dir.appendingPathComponent("service.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) { made.process.standardOutput = handle; made.process.standardError = handle }
        guard (try? made.process.run()) != nil else { made.stop(); return nil }
        for _ in 0..<150 {
            if LuskoFilerSyncDirectTests.raw("GET", made.address + "/health", token: nil).status == 200 { return made }
            Thread.sleep(forTimeInterval: 0.1)
        }
        made.stop()
        return nil
    }

    func stop() {
        if process.isRunning { process.terminate(); process.waitUntilExit() }
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: the cases

enum LuskoFilerSyncDirectTests {
    static let caseNames = [
        "testSignInIsGitHubPKCEWithItsOwnSession", "testRefreshRulesAndDeadGrants", "testTenCallersShareOneRefresh", "testAFreshAccessTokenIsUsedAfterA401", "testMarkdownAndNamesFollowSyncsOwnRules",
        "testSettingsKeepOldKeysAndDropThemOnSave", "testAConflictIsMergedOntoTheServersRowAndRetried", "testTheRealServiceMakesAttachesReadsAndArchives", "testAnArchiveOfADeletedNoteWritesNothing",
        "testARetryOfACreateIsTheSameNote",
    ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerSyncDirectTests"
        suite.run("\(t).testSignInIsGitHubPKCEWithItsOwnSession") { signIn(suite) }
        suite.run("\(t).testRefreshRulesAndDeadGrants") { refreshRules(suite) }
        suite.run("\(t).testTenCallersShareOneRefresh") { singleFlight(suite) }
        suite.run("\(t).testAFreshAccessTokenIsUsedAfterA401") { after401(suite) }
        suite.run("\(t).testMarkdownAndNamesFollowSyncsOwnRules") { markdown(suite) }
        suite.run("\(t).testSettingsKeepOldKeysAndDropThemOnSave") { settings(suite) }
        suite.run("\(t).testAConflictIsMergedOntoTheServersRowAndRetried") { conflict(suite) }
        suite.run("\(t).testTheRealServiceMakesAttachesReadsAndArchives") { realService(suite) }
        suite.run("\(t).testAnArchiveOfADeletedNoteWritesNothing") { deletedNote(suite) }
        suite.run("\(t).testARetryOfACreateIsTheSameNote") { retry(suite) }
        return caseNames.count
    }

    // MARK: helpers

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    static func block<T>(_ body: @escaping @Sendable () async -> T) -> T {
        let box = Box<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await body(); done.signal() }
        done.wait()
        return box.value!
    }

    static func attempt<T>(_ body: @escaping @Sendable () async throws -> T) -> Result<T, FilerSyncFailure> {
        block {
            do { return .success(try await body()) } catch { return .failure((error as? FilerSyncFailure) ?? .refused("not a the sync server failure: \(error)")) }
        }
    }

    /// One plain request to a service, with a bearer token or none.
    static func raw(_ method: String, _ url: String, token: String?, body: Data? = nil, contentType: String? = nil) -> (status: Int, data: Data) {
        guard let address = URL(string: url) else { return (0, Data()) }
        return block {
            var request = URLRequest(url: address)
            request.httpMethod = method
            request.httpBody = body
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
            guard let (data, response) = try? await LuskoAIURLSessionTransport().send(request, timeout: 10) else { return (0, Data()) }
            return (response.statusCode, data)
        }
    }

    static func json(_ data: Data) -> [String: LuskoJSONValue] { (try? JSONDecoder().decode(LuskoJSONValue.self, from: data))?.objectValue ?? [:] }

    static func sessionStore(access: String = "access-1", refresh: String = "refresh-1", expiresIn: Double = 3_600, user: String = "user-1", name: String = "sam") -> LuskoInMemoryAIKeyStore {
        let store = LuskoInMemoryAIKeyStore()
        let session = FilerSyncSession(refreshToken: refresh, accessToken: access, expiresAt: Date().timeIntervalSince1970 + expiresIn, userID: user, userName: name)
        try? store.write(String(decoding: (try? JSONEncoder().encode(session)) ?? Data(), as: UTF8.self), providerID: FilerSyncAuth.sessionAccount)
        return store
    }

    static func auth(signedIn: Bool, http: LuskoAIHTTPSending) -> FilerSyncAuth {
        FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: signedIn ? sessionStore() : LuskoInMemoryAIKeyStore(), transport: http)
    }

    private static func stored(_ store: LuskoInMemoryAIKeyStore) -> FilerSyncSession? {
        store.snapshot[FilerSyncAuth.sessionAccount].flatMap { try? JSONDecoder().decode(FilerSyncSession.self, from: Data($0.utf8)) }
    }

    private static func randomBytes(_ count: Int, prefix: [UInt8] = []) -> Data { Data(prefix + (0..<count).map { _ in UInt8.random(in: 0...255) }) }
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: sign-in

    private static func signIn(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testSignInIsGitHubPKCEWithItsOwnSession"
        // RFC 7636's own example pair pins the S256 transform.
        suite.expect(FilerSyncAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "\(name): the challenge is the base64url SHA-256 of the verifier")
        let one = FilerSyncAuth.newVerifier(), two = FilerSyncAuth.newVerifier()
        suite.expect(one.count == 64 && one != two && one.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }, "\(name): each verifier is new, 64 characters of base64url")
        let fake = DirectFakeSupabase()
        let http = DirectScriptedHTTP { fake.handle($0) }
        let store = LuskoInMemoryAIKeyStore()
        let auth = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: http)
        let opened = Box<URL?>(nil)
        let result = attempt { try await auth.signIn { url in opened.value = url; return URL(string: "notes://auth-callback?code=code-777")! } }
        let query = Dictionary((URLComponents(url: opened.value ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        suite.expect(opened.value?.host == "signin.example.test" && opened.value?.path == "/auth/v1/authorize", "\(name): the sheet opens the sign-in service's authorize page")
        suite.expect(query["provider"] == "github" && query["redirect_to"] == "notes://auth-callback" && query["code_challenge_method"] == "s256", "\(name): GitHub, back to the redirect set in settings, S256")
        let exchange = fake.pkceBodies.first
        suite.expect(fake.pkceBodies.count == 1 && exchange?["auth_code"]?.stringValue == "code-777", "\(name): the code from the callback is exchanged once")
        suite.expect(FilerSyncAuth.challenge(for: exchange?["code_verifier"]?.stringValue ?? "") == query["code_challenge"] && query["code_challenge"]?.isEmpty == false, "\(name): and the verifier sent matches the challenge in the URL")
        let seen = http.seen.first
        suite.expect(seen?.url.absoluteString == "https://signin.example.test/auth/v1/token?grant_type=pkce" && seen?.headers["apikey"] == "test-public-key", "\(name): the exchange goes to /auth/v1/token?grant_type=pkce with the public client key")
        if case .success(let account) = result { suite.expect(account == FilerSyncAccount(id: "user-1", name: "sam") && auth.signedIn() == account, "\(name): signed in as the user the service names") } else { suite.expect(false, "\(name): sign-in failed") }
        suite.expect(stored(store)?.refreshToken == "refresh-pkce" && stored(store)?.accessToken == "access-pkce", "\(name): the session is in the Keychain item")
        suite.expect(store.snapshot.keys.sorted() == [FilerSyncAuth.sessionAccount], "\(name): only the session is kept")
        // Callback parsing: query, fragment, errors.
        suite.expect(FilerSyncAuth.parseCallback(URL(string: "notes://auth-callback?code=abc")!).code == "abc", "\(name): code from the query")
        suite.expect(FilerSyncAuth.parseCallback(URL(string: "notes://auth-callback#error=access_denied&error_description=User+denied")!).error == "User denied", "\(name): an error from the fragment, with its description")
        suite.expect(FilerSyncAuth.parseCallback(URL(string: "notes://auth-callback?error=server_error")!).error == "server_error" && FilerSyncAuth.parseCallback(URL(string: "notes://auth-callback")!).code == nil, "\(name): an error from the query, and no code is no code")
        // A refused or cancelled sign-in sends nothing and keeps nothing.
        let quiet = DirectFakeSupabase()
        let quietHTTP = DirectScriptedHTTP { quiet.handle($0) }
        let quietStore = LuskoInMemoryAIKeyStore()
        let denied = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: quietStore, transport: quietHTTP).signIn { _ in URL(string: "notes://auth-callback?error=access_denied&error_description=Denied")! } }
        let cancelled = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: quietStore, transport: quietHTTP).signIn { _ in throw URLError(.cancelled) } }
        suite.expect({ if case .failure(let f) = denied { return f.kind == .refused && f.words.contains("Denied") }; return false }(), "\(name): a denied sign-in says so")
        suite.expect({ if case .failure(let f) = cancelled { return f.kind == .refused }; return false }(), "\(name): a cancelled sheet is a refusal")
        suite.expect(quietHTTP.seen.isEmpty && quietStore.snapshot.isEmpty, "\(name): neither sent a request or kept anything")
        // Sign-out ends the session at the service and deletes the item.
        let out = block { await auth.signOut() }
        _ = out
        suite.expect(fake.logouts == 1 && store.snapshot.isEmpty && auth.signedIn() == nil && http.seen.last?.url.query == "scope=local", "\(name): sign-out calls logout (scope local) and deletes the Keychain item")
    }

    // MARK: refresh

    private static func refreshRules(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testRefreshRulesAndDeadGrants"
        var words: [String] = []
        // Fewer than 60 seconds left: refreshed before use. 120 left: used as it is.
        do {
            let fake = DirectFakeSupabase()
            let http = DirectScriptedHTTP { fake.handle($0) }
            let store = sessionStore(expiresIn: 30)
            let auth = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: http)
            let token = attempt { try await auth.accessToken() }
            suite.expect({ if case .success(let t) = token { return t == "access-2" }; return false }() && fake.refreshPresented == ["refresh-1"], "\(name): an access token with 30 seconds left is refreshed before it is used")
            suite.expect(stored(store)?.refreshToken == "refresh-2" && stored(store)?.accessToken == "access-2", "\(name): the rotated pair is in the Keychain item")
            _ = attempt { try await auth.accessToken() }
            suite.expect(fake.refreshPresented == ["refresh-1"], "\(name): and a fresh one is not refreshed again")
            let again = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: http)
            let second = attempt { try await again.accessToken() }
            suite.expect({ if case .success(let t) = second { return t == "access-2" }; return false }() && fake.refreshPresented == ["refresh-1"], "\(name): a new process reads the rotated session back and refreshes nothing")
            let soon = sessionStore(expiresIn: 120)
            let okHTTP = DirectFakeSupabase()
            _ = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: soon, transport: DirectScriptedHTTP { okHTTP.handle($0) }).accessToken() }
            suite.expect(okHTTP.refreshPresented.isEmpty, "\(name): 120 seconds left is used as it is")
            // Spent tokens are never sent again: expire the session and refresh twice.
            let expired = sessionStore(expiresIn: -5)
            let twice = DirectFakeSupabase()
            let a2 = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: expired, transport: DirectScriptedHTTP { twice.handle($0) })
            _ = attempt { try await a2.accessToken() }
            let session = stored(expired)
            if var s = session { s.expiresAt = Date().timeIntervalSince1970 - 1; try? expired.write(String(decoding: (try? JSONEncoder().encode(s)) ?? Data(), as: UTF8.self), providerID: FilerSyncAuth.sessionAccount) }
            _ = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: expired, transport: DirectScriptedHTTP { twice.handle($0) }).accessToken() }
            suite.expect(twice.refreshPresented == ["refresh-1", "refresh-2"], "\(name): the old refresh token is never sent again after a refresh")
        }
        // A dead grant removes the session; anything else keeps it.
        for code in ["invalid_grant", "refresh_token_not_found", "refresh_token_already_used", "session_not_found"] {
            let fake = DirectFakeSupabase()
            fake.mode = .dead(code)
            let store = sessionStore(expiresIn: -5)
            let auth = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: DirectScriptedHTTP { fake.handle($0) })
            let result = attempt { try await auth.accessToken() }
            if case .failure(let f) = result { words.append(f.words); suite.expect(f == FilerSyncFailure.signInExpired && f.words == "Sign in to the sync server again in Filer's settings.", "\(name): \(code) says to sign in again") } else { suite.expect(false, "\(name): \(code) should fail") }
            suite.expect(store.snapshot.isEmpty && auth.signedIn() == nil, "\(name): \(code) removes the Keychain item")
        }
        for (label, mode) in [("a network error", DirectFakeSupabase.Mode.down), ("a 503", .status(503)), ("a 429", .status(429)), ("another 400", .dead("weak_password"))] {
            let fake = DirectFakeSupabase()
            fake.mode = mode
            let store = sessionStore(expiresIn: -5)
            let result = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: DirectScriptedHTTP { fake.handle($0) }).accessToken() }
            if case .failure(let f) = result {
                words.append(f.words)
                suite.expect(label == "another 400" ? f.kind == .refused : f.kind == .unreachable, "\(name): \(label) is \(label == "another 400" ? "a refusal" : "unreachable")")
            } else { suite.expect(false, "\(name): \(label) should fail") }
            suite.expect(stored(store)?.refreshToken == "refresh-1", "\(name): \(label) keeps the session")
        }
        // Signed out: say so, send nothing.
        let nothing = DirectScriptedHTTP()
        let none = attempt { try await FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: LuskoInMemoryAIKeyStore(), transport: nothing).accessToken() }
        if case .failure(let f) = none { suite.expect(f == FilerSyncFailure.signInNeeded && nothing.seen.isEmpty, "\(name): with no session it says to sign in and sends nothing") } else { suite.expect(false, "\(name): no session should fail") }
        suite.expect(!words.isEmpty && words.allSatisfy { !$0.contains("refresh-") && !$0.contains("access-") && !$0.contains("Bearer") }, "\(name): no token appears in any failure's words")
    }

    private static func singleFlight(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testTenCallersShareOneRefresh"
        let fake = DirectFakeSupabase()
        let http = DirectScriptedHTTP { fake.handle($0) }
        http.delayNanoseconds = 150_000_000
        let store = sessionStore(expiresIn: -5)
        let auth = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: http)
        let tokens: [String] = block {
            await withTaskGroup(of: String.self) { group in
                for _ in 0..<10 { group.addTask { (try? await auth.accessToken()) ?? "failed" } }
                var all: [String] = []
                for await token in group { all.append(token) }
                return all
            }
        }
        suite.expect(tokens.count == 10 && tokens.allSatisfy { $0 == "access-2" }, "\(name): all ten callers get the refreshed token")
        suite.expect(http.seen.count == 1 && fake.refreshPresented == ["refresh-1"], "\(name): exactly one refresh request was made")
        suite.expect(stored(store)?.refreshToken == "refresh-2", "\(name): and the rotated token is the one kept")
    }

    private static func after401(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testAFreshAccessTokenIsUsedAfterA401"
        let fake = DirectFakeSupabase()
        let supabase = DirectScriptedHTTP { fake.handle($0) }
        let store = sessionStore()
        let auth = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: supabase)
        let service = DirectScriptedHTTP { seen in
            if seen.headers["Authorization"] == "Bearer access-2" { return (200, Data(#"{"ok":true,"rev":3,"more":false,"notes":[],"folders":[{"id":"f1","name":"Gear","parent":null,"deleted":0}]}"#.utf8)) }
            return (401, Data(#"{"ok":false,"error":"invalid token"}"#.utf8))
        }
        let sync = FilerSyncClient(address: "https://sync.example.ts.net:5552", auth: auth, transport: service)
        let folders = attempt { try await sync.listFolders() }
        suite.expect({ if case .success(let f) = folders { return f == ["Gear"] }; return false }(), "\(name): the call succeeds after the retry")
        suite.expect(service.seen.map { $0.headers["Authorization"] ?? "" } == ["Bearer access-1", "Bearer access-2"] && fake.refreshPresented == ["refresh-1"], "\(name): a 401 gets exactly one refresh and one retry, with the new token")
        // A service that keeps saying 401: one refresh, one retry, then sign in again. No loop.
        let fake2 = DirectFakeSupabase()
        let always = DirectScriptedHTTP { _ in (401, Data("{}".utf8)) }
        let sync2 = FilerSyncClient(address: "https://sync.example.ts.net:5552", auth: FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: sessionStore(), transport: DirectScriptedHTTP { fake2.handle($0) }), transport: always)
        let refused = attempt { try await sync2.listFolders() }
        if case .failure(let f) = refused { suite.expect(f == FilerSyncFailure.signInExpired, "\(name): a second 401 says to sign in again") } else { suite.expect(false, "\(name): should fail") }
        suite.expect(always.seen.count == 2 && fake2.refreshPresented.count == 1, "\(name): and stops after one refresh and two tries")
    }

    // MARK: markdown, names

    private static func markdown(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testMarkdownAndNamesFollowSyncsOwnRules"
        let md = "# Big\n## Mid\n#### Small\nText with **bold**, *em*, `code` & <b>tags</b> and [a link](https://example.test/x).\n\n- one\n- two\n1. first\n> quoted\n![](https://example.test/p.png)\n```\nraw <b> & stuff\n```\nafter"
        let expected = ["<h2>Big</h2>", "<h2>Mid</h2>", "<h3>Small</h3>",
                        "<div>Text with <strong>bold</strong>, <em>em</em>, <code>code</code> &amp; &lt;b&gt;tags&lt;/b&gt; and <a href=\"https://example.test/x\">a link</a>.</div>",
                        "<div><br></div>", "<ul>", "<li>one</li>", "<li>two</li>", "</ul>", "<ol>", "<li>first</li>", "</ol>", "<blockquote>quoted</blockquote>",
                        "<div>![](https://example.test/p.png)</div>",
                        "<pre><code>raw &lt;b&gt; &amp; stuff</code></pre>", "<div>after</div>"].joined(separator: "\n")
        suite.expect(FilerSyncMarkdown.html(from: md) == expected, "\(name): headings are clamped to h2/h3, text is escaped, lists close, a fence is code, and an image is not converted")
        let hostile = FilerSyncMarkdown.html(from: "[x](https://a\"onmouseover=\"alert(1))")
        suite.expect(!hostile.contains("<a "), "\(name): a quote in a link address cannot add an attribute: \(hostile)")
        suite.expect(FilerSyncMarkdown.html(from: "[ok](https://example.test/a?b=1)") == "<div><a href=\"https://example.test/a?b=1\">ok</a></div>", "\(name): an ordinary link still becomes a link")
        suite.expect(FilerSyncMarkdown.text(from: "<h2>Title</h2>\n<div>A &amp; B<br>next</div>\n\n\n\n<ul><li>x&nbsp;y</li></ul>") == "Title\n\nA & B\nnext\n\nx y", "\(name): html reads back as text with its entities")
        suite.expect(FilerSyncClient.cleanName("a/b\\c?d%e*f:g|h\"i<j>k.png") == "a_b_c_d_e_f_g_h_i_j_k.png" && FilerSyncClient.cleanName("   ") == "file" && FilerSyncClient.cleanName(String(repeating: "x", count: 200)).count == 120, "\(name): a name is cleaned as the service cleans it")
        suite.expect(FilerSyncClient.disambiguated("a.jpg", among: ["a.jpg", "a-2.jpg"]) == "a-3.jpg" && FilerSyncClient.disambiguated("b.jpg", among: ["a.jpg"]) == "b.jpg", "\(name): a twin gets a number")
        let tag = "<img data-thunk-att=\"x\">"
        suite.expect(FilerSyncClient.placing(tag, in: "<h2>Pictures</h2><div>after</div>") == "<h2>Pictures</h2><div><br></div><div>\(tag)</div><div>after</div>" && FilerSyncClient.placing(tag, in: "<div>a</div>") == tag + "<div>a</div>", "\(name): a picture goes under the Pictures heading, otherwise at the top")
        suite.expect(FilerSyncClient.mimeType(data: Data([0xFF, 0xD8, 0xFF, 0xE0]), name: "x.bin") == "image/jpeg" && FilerSyncClient.mimeType(data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), name: "x") == "image/png"
                     && FilerSyncClient.mimeType(data: Data([1, 2, 3]), name: "m.PDF") == "application/pdf" && FilerSyncClient.mimeType(data: Data([1, 2, 3]), name: "m.zzz") == "application/octet-stream", "\(name): the type comes from the bytes, then the name")
    }

    private static func settings(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testSettingsKeepOldKeysAndDropThemOnSave"
        let old = try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"thunk": {"url": "https://old.example.test/mcp", "keyAccount": "filer-thunk", "defaultFolder": "Gear"}}"#.utf8))
        suite.expect(old?.sync?.defaultFolder == "Gear" && old?.sync?.syncURL == "" && old?.sync?.enabled == false, "\(name): a config.json with the old connector keys still loads, with sync off and no address")
        let saved = String(decoding: (try? JSONEncoder().encode(old ?? FilerConfig())) ?? Data(), as: UTF8.self)
        suite.expect(!saved.contains("old.example.test") && !saved.contains("keyAccount") && saved.contains("syncURL"), "\(name): saving drops them")
        suite.expect((try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"sync": {"urll": "x"}}"#.utf8))) == nil, "\(name): a misspelled key is still an error")
        let fresh = FilerSyncSettings()
        suite.expect(!fresh.enabled && fresh.syncURL.isEmpty && fresh.signInURL.isEmpty && fresh.signInKey.isEmpty && fresh.signInRedirect.isEmpty, "\(name): a new install has sync off and no server or sign-in set")
        let on = try? JSONDecoder().decode(FilerConfig.self, from: Data(#"{"sync": {"enabled": true, "syncURL": "https://sync.example.test", "signInRedirect": "notes://auth-callback"}}"#.utf8))
        suite.expect(on?.sync?.enabled == true && on?.sync?.syncURL == "https://sync.example.test" && on?.sync?.signInRedirect == "notes://auth-callback", "\(name): the sync key turns it on")
        let again = String(decoding: (try? JSONEncoder().encode(on ?? FilerConfig())) ?? Data(), as: UTF8.self)
        suite.expect(again.contains("\"sync\"") && again.contains("\"enabled\":true"), "\(name): and saving writes the sync key")
        let noRedirect = FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "k", store: LuskoInMemoryAIKeyStore())
        suite.expect(noRedirect.authorizeURL(verifier: "v") == nil && noRedirect.callbackScheme == nil, "\(name): without a redirect there is no sign-in page")
    }

    // MARK: against the real service

    static func makeSync(_ svc: SyncServiceHarness, token: String = SyncServiceHarness.tokenA, user: String = SyncServiceHarness.userA, http: DirectScriptedHTTP) -> FilerSyncClient {
        http.forward = LuskoAIURLSessionTransport()
        let store = sessionStore(access: token, refresh: "unused-refresh", expiresIn: 86_400, user: user, name: user)
        return FilerSyncClient(address: svc.address, auth: FilerSyncAuth(signInURL: "https://signin.example.test", signInKey: "test-public-key", redirect: "notes://auth-callback", store: store, transport: DirectScriptedHTTP()), transport: http)
    }

    static func rows(_ svc: SyncServiceHarness, token: String = SyncServiceHarness.tokenA) -> [String: [String: LuskoJSONValue]] {
        let answer = json(raw("GET", svc.address + "/sync?since=0", token: token).data)
        var out: [String: [String: LuskoJSONValue]] = [:]
        for note in answer["notes"]?.arrayValue ?? [] { if let o = note.objectValue, let id = o["id"]?.stringValue { out[id] = o } }
        return out
    }

    private static func newNote(_ folder: String? = nil, title: String = "Two pictures", markdown: String = "## Notes\n- a & b\nPlain **bold** line") -> FilerSyncNewNote {
        FilerSyncNewNote(id: FilerSyncClient.noteIDPrefix + UUID().uuidString.lowercased(), updated: Int64(Date().timeIntervalSince1970 * 1_000), title: title, markdown: markdown, folder: folder)
    }

    private static func realService(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testTheRealServiceMakesAttachesReadsAndArchives"
        guard let svc = SyncServiceHarness.start() else { SyncServiceHarness.reportUnavailable(suite, name); return }
        defer { svc.stop() }
        let http = DirectScriptedHTTP()
        let sync = makeSync(svc, http: http)
        let note = newNote("Filer test")
        let png = randomBytes(3_000, prefix: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), jpg = randomBytes(2_000, prefix: [0xFF, 0xD8, 0xFF, 0xE0])
        let made = attempt { try await sync.createNote(note) }
        suite.expect({ if case .success = made { return true }; return false }(), "\(name): the note is created")
        let folders = attempt { try await sync.listFolders() }
        suite.expect({ if case .success(let f) = folders { return f == ["Filer test"] }; return false }(), "\(name): in a new folder, which then lists")
        let one = attempt { try await sync.addAttachment(noteID: note.id, data: png, name: "one.png", type: FilerSyncClient.mimeType(data: png, name: "one.png")) }
        let two = attempt { try await sync.addAttachment(noteID: note.id, data: jpg, name: "two.jpg", type: FilerSyncClient.mimeType(data: jpg, name: "two.jpg")) }
        suite.expect({ if case .success = one, case .success = two { return true }; return false }(), "\(name): two pictures are attached")
        let info = attempt { try await sync.getNote(id: note.id) }
        if case .success(let got) = info {
            suite.expect(got.title == "Two pictures" && got.folder == "Filer test" && got.attachmentNames == ["one.png", "two.jpg"] && !got.archived, "\(name): read back, the title, folder and both pictures are there")
            suite.expect(got.body.contains("Notes") && got.body.contains("a & b") && got.body.contains("Plain bold line"), "\(name): and the text reads back through the html2text port")
        } else { suite.expect(false, "\(name): read back failed") }
        // The service's own row.
        let row = rows(svc)[note.id]
        let html = row?["html"]?.stringValue ?? ""
        let attachments = RawRow.attachments(row)
        suite.expect(html.components(separatedBy: "data-thunk-att=\"").count - 1 == 2 && attachments.count == 2, "\(name): the row holds both data-thunk-att images and both attachment entries")
        suite.expect(attachments.allSatisfy { $0["inline"]?.boolValue == true && ($0["type"]?.stringValue ?? "").hasPrefix("image/") } && attachments.map { $0["size"]?.intValue } == [3_008, 2_004], "\(name): they are inline pictures with their sizes")
        // Zipped: a service that answered badly leaves fewer than two, which the count above has already failed.
        for (index, (attachment, bytes)) in zip(attachments, [png, jpg]).enumerated() {
            let id = attachment["id"]?.stringValue ?? "", fileName = attachment["name"]?.stringValue ?? ""
            let got = raw("GET", svc.address + "/att?id=\(FilerSyncClient.encoded(id))&name=\(FilerSyncClient.encoded(fileName))", token: SyncServiceHarness.tokenA)
            suite.expect(got.status == 200 && got.data == bytes && sha(got.data) == sha(bytes), "\(name): GET /att returns picture \(index + 1) byte for byte")
            suite.expect(html.contains("data-thunk-att=\"\(id)\""), "\(name): picture \(index + 1) is placed in the note")
        }
        // Archive, then archive again.
        let archived = attempt { try await sync.archiveNote(id: note.id) }
        let after = rows(svc)[note.id]
        suite.expect({ if case .success = archived { return true }; return false }() && (after?["archived"]?.intValue ?? 0) == 1 && (after?["deleted"]?.intValue ?? 1) == 0 && RawRow.attachments(after).count == 2, "\(name): archived = 1, not deleted, both attachments still listed")
        let puts = http.count("PUT", "/note")
        _ = attempt { try await sync.archiveNote(id: note.id) }
        suite.expect(http.count("PUT", "/note") == puts, "\(name): archiving an archived note writes nothing")
        suite.expect(http.seen.filter { $0.method == "PUT" && $0.path == "/note" }.allSatisfy { (json($0.body)["baseRev"]?.intValue ?? -1) >= 0 }, "\(name): every note write carried baseRev")
        // A second note in the same folder reuses it; another account sees nothing.
        let second = newNote("Filer test")
        _ = attempt { try await sync.createNote(second) }
        let folderRows = (json(raw("GET", svc.address + "/sync?since=0", token: SyncServiceHarness.tokenA).data)["folders"]?.arrayValue ?? []).filter { $0["name"]?.stringValue == "Filer test" }
        suite.expect(folderRows.count == 1, "\(name): a second note finds the folder instead of making another")
        suite.expect(raw("GET", svc.address + "/note?id=\(note.id)", token: SyncServiceHarness.tokenB).status == 404 && rows(svc, token: SyncServiceHarness.tokenB).isEmpty, "\(name): another account has no such note")
        // The bearer goes only to the sync address.
        suite.expect(http.seen.allSatisfy { $0.url.host == "127.0.0.1" && $0.url.port == svc.port }, "\(name): every request went to the sync address")
    }

    private enum RawRow {
        static func attachments(_ row: [String: LuskoJSONValue]?) -> [[String: LuskoJSONValue]] {
            guard let text = row?["attachments"]?.stringValue, let list = (try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8)))?.arrayValue else { return [] }
            return list.compactMap(\.objectValue)
        }
    }

    private static func deletedNote(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testAnArchiveOfADeletedNoteWritesNothing"
        guard let svc = SyncServiceHarness.start() else { SyncServiceHarness.reportUnavailable(suite, name); return }
        defer { svc.stop() }
        let http = DirectScriptedHTTP()
        let sync = makeSync(svc, http: http)
        let note = newNote()
        _ = attempt { try await sync.createNote(note) }
        let png = randomBytes(500, prefix: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        _ = attempt { try await sync.addAttachment(noteID: note.id, data: png, name: "p.png", type: "image/png") }
        // The person deletes the note in the sync server.
        let deleted = raw("DELETE", svc.address + "/note?id=\(note.id)", token: SyncServiceHarness.tokenA)
        suite.expect(deleted.status == 200 && (rows(svc)[note.id]?["deleted"]?.intValue ?? 0) == 1, "\(name): the note is deleted in the sync server")
        let writes = http.seen.filter { $0.method == "PUT" }.count
        let result = attempt { try await sync.archiveNote(id: note.id) }
        if case .failure(let f) = result { suite.expect(f.kind == .deleted, "\(name): the archive says the note is deleted") } else { suite.expect(false, "\(name): an archive of a deleted note must not succeed") }
        let more = attempt { try await sync.addAttachment(noteID: note.id, data: png, name: "q.png", type: "image/png") }
        if case .failure(let f) = more { suite.expect(f.kind == .deleted, "\(name): neither does an attachment") } else { suite.expect(false, "\(name): an attachment to a deleted note must not succeed") }
        suite.expect(http.seen.filter { $0.method == "PUT" }.count == writes, "\(name): no PUT of any kind was sent after the delete")
        let row = rows(svc)[note.id]
        suite.expect((row?["deleted"]?.intValue ?? 0) == 1 && (row?["archived"]?.intValue ?? 1) == 0, "\(name): the note is still deleted, and not archived")
    }

    private static func retry(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testARetryOfACreateIsTheSameNote"
        guard let svc = SyncServiceHarness.start() else { SyncServiceHarness.reportUnavailable(suite, name); return }
        defer { svc.stop() }
        let note = newNote("Retry folder")
        // The first try lands and its answer is lost: nothing is remembered but the id and stamp.
        _ = attempt { try await makeSync(svc, http: DirectScriptedHTTP()).createNote(note) }
        let before = rows(svc)[note.id]
        // Filer starts again with nothing cached, and sends the same note.
        let http = DirectScriptedHTTP()
        let again = attempt { try await makeSync(svc, http: http).createNote(note) }
        let after = rows(svc)
        suite.expect({ if case .success = again { return true }; return false }() && after.keys.filter { $0 == note.id }.count == 1 && after.count == 1, "\(name): there is still one note, with the same id")
        suite.expect(after[note.id]?["rev"]?.intValue == before?["rev"]?.intValue && http.count("PUT", "/note") == 0, "\(name): the retry wrote nothing: the row's revision is unchanged")
        // A retry that does send the write (the answer to its first look was lost): 'already there', same row.
        let direct = FilerSyncClient.Row(id: note.id, rev: 0, updated: note.updated, title: note.title, html: FilerSyncMarkdown.html(from: note.markdown), folder: before?["folder"]?.stringValue)
        let put = raw("PUT", svc.address + "/note", token: SyncServiceHarness.tokenA, body: try? JSONEncoder().encode(direct.body(baseRev: 0)), contentType: "application/json")
        let answer = json(put.data)
        suite.expect(put.status == 200 && answer["idempotent"]?.boolValue == true && answer["rev"]?.intValue == before?["rev"]?.intValue, "\(name): the service answers 'already there' to the same id, stamp and baseRev 0")
        // The same id with a different body is a 409 that hands back the row: the sync client adopts it.
        var changed = direct
        changed.title = "Different"
        changed.updated += 5
        let clash = raw("PUT", svc.address + "/note", token: SyncServiceHarness.tokenA, body: try? JSONEncoder().encode(changed.body(baseRev: 0)), contentType: "application/json")
        suite.expect(clash.status == 409 && json(clash.data)["conflict"]?.boolValue == true, "\(name): and a clash is a 409, never a second note")
    }

    // MARK: conflicts

    private static func conflict(_ suite: TestSuite) {
        let name = "LuskoFilerSyncDirectTests.testAConflictIsMergedOntoTheServersRowAndRetried"
        guard let svc = SyncServiceHarness.start() else { SyncServiceHarness.reportUnavailable(suite, name); return }
        defer { svc.stop() }
        let http = DirectScriptedHTTP()
        let sync = makeSync(svc, http: http)
        let note = newNote()
        _ = attempt { try await sync.createNote(note) }
        // The person edits the note on another device between Filer's read and its write.
        let held = rows(svc)[note.id]
        func phoneEdit(_ title: String, _ suffix: String) {
            let current = rows(svc)[note.id]
            let rev = current?["rev"]?.intValue ?? 0
            let body: LuskoJSONValue = .object(["id": .string(note.id), "updated": .int((current?["updated"]?.intValue ?? 0) + 10), "title": .string(title), "html": .string((current?["html"]?.stringValue ?? "") + suffix),
                                                "folder": .null, "attachments": .array([]), "baseRev": .int(rev)])
            _ = raw("PUT", svc.address + "/note", token: SyncServiceHarness.tokenA, body: try? JSONEncoder().encode(body), contentType: "application/json")
        }
        phoneEdit("Edited on the phone", "<div>phone line</div>")
        let phoneRev = rows(svc)[note.id]?["rev"]?.intValue ?? 0
        suite.expect(phoneRev > (held?["rev"]?.intValue ?? 0), "\(name): the other device's edit bumped the revision")
        let png = randomBytes(400, prefix: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let before = http.count("PUT", "/note")
        let result = attempt { try await sync.addAttachment(noteID: note.id, data: png, name: "c.png", type: "image/png") }
        suite.expect({ if case .success = result { return true }; return false }(), "\(name): the attachment still goes in")
        let writes = http.seen.filter { $0.method == "PUT" && $0.path == "/note" }.dropFirst(before)
        suite.expect(writes.count == 2 && json(writes.last?.body ?? Data())["baseRev"]?.intValue == phoneRev, "\(name): the 409 was retried once, with baseRev set to the server row's revision")
        let merged = rows(svc)[note.id]
        suite.expect(merged?["title"]?.stringValue == "Edited on the phone" && (merged?["html"]?.stringValue ?? "").contains("phone line") && (merged?["html"]?.stringValue ?? "").contains("data-thunk-att=") && RawRow.attachments(merged).count == 1,
                     "\(name): both changes survive: the phone's title and text, and Filer's picture")
        // A note that keeps changing: three retries, then it gives up and says so.
        let race = DirectScriptedHTTP()
        let racing = makeSync(svc, http: race)
        let busy = newNote(title: "Busy")
        _ = attempt { try await racing.createNote(busy) }
        let warmUp = rows(svc)[busy.id]
        _ = warmUp
        let counter = Box<Int>(0)
        race.before = { seen in
            if seen.method == "PUT", seen.path == "/note", (json(seen.body)["baseRev"]?.intValue ?? 0) > 0 {
                counter.value += 1
                let current = rows(svc)[busy.id]
                let body: LuskoJSONValue = .object(["id": .string(busy.id), "updated": .int((current?["updated"]?.intValue ?? 0) + 10), "title": .string("Busy \(counter.value)"), "html": .string(current?["html"]?.stringValue ?? ""),
                                                    "folder": .null, "attachments": .array([]), "baseRev": .int(current?["rev"]?.intValue ?? 0)])
                _ = raw("PUT", svc.address + "/note", token: SyncServiceHarness.tokenA, body: try? JSONEncoder().encode(body), contentType: "application/json")
            }
        }
        let putsBefore = race.count("PUT", "/note")
        let gaveUp = attempt { try await racing.archiveNote(id: busy.id) }
        if case .failure(let f) = gaveUp { suite.expect(f.kind == .refused && f.words.contains("kept changing"), "\(name): after three retries it says the note kept changing") } else { suite.expect(false, "\(name): a note that always conflicts must not succeed") }
        suite.expect(race.count("PUT", "/note") - putsBefore == 4, "\(name): one try and three retries, no more")
        suite.expect((rows(svc)[busy.id]?["archived"]?.intValue ?? 0) == 0, "\(name): and the note was not archived by force")
    }
}
