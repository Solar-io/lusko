// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's own the sync server sign-in (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.1). TEST-LINKED: Foundation and CryptoKit; the Keychain is `LuskoAIKeyStoring`, so the tests use the in-memory one.
//
// The same Supabase GitHub OAuth the sync server iOS app uses, with PKCE, done by hand (three HTTP calls). Filer gets a session lineage of its own, only from its own sign-in: Supabase refresh
// tokens are single use, so two holders of one lineage sign each other out. Filer never copies another device's token.json, phone session or browser session.
//
// The session is one Keychain item (the AI keys' service, account `filer-sync-session`, not synchronizable). Tokens are never put in config.json, a log, a failure's words or the call
// recorder: every failure here is worded by this file and carries no part of a response body.

import CryptoKit
import Foundation
import Security

struct FilerSyncSession: Codable, Equatable, Sendable {
    var refreshToken: String
    var accessToken: String
    /// Seconds since 1970 when the access token stops working.
    var expiresAt: Double
    var userID: String
    var userName: String

    private enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token", accessToken = "access_token", expiresAt = "expires_at", userID = "user_id", userName = "user_name"
    }

    var account: FilerSyncAccount { FilerSyncAccount(id: userID, name: userName) }
}

final class FilerSyncAuth: @unchecked Sendable {
    static let sessionAccount = "filer-sync-session"
    /// Fewer seconds than this left on the access token means it is refreshed before use.
    static let refreshMargin: Double = 60
    /// Supabase's answers that mean the refresh token will never work again. Anything else (a network error, a 5xx) keeps the session.
    static let deadGrants: Set<String> = ["invalid_grant", "refresh_token_not_found", "refresh_token_already_used", "session_not_found"]

    private let signInURL: String
    private let signInKey: String
    private let redirect: String
    private let store: LuskoAIKeyStoring
    private let transport: LuskoAIHTTPSending
    private let now: @Sendable () -> Date
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var loaded = false
    private var cached: FilerSyncSession?
    private var refreshing: Task<FilerSyncSession, Error>?

    init(signInURL: String = FilerSyncSettings.defaultSignInURL, signInKey: String = FilerSyncSettings.defaultSignInKey, redirect: String = FilerSyncSettings.defaultSignInRedirect, store: LuskoAIKeyStoring,
         transport: LuskoAIHTTPSending = LuskoAIURLSessionTransport(), timeout: TimeInterval = 30, now: @escaping @Sendable () -> Date = { Date() }) {
        self.signInURL = signInURL
        self.signInKey = signInKey
        self.redirect = redirect.trimmingCharacters(in: .whitespacesAndNewlines)
        self.store = store
        self.transport = transport
        self.timeout = timeout
        self.now = now
    }

    // MARK: the stored session

    private func current() -> FilerSyncSession? {
        lock.lock(); defer { lock.unlock() }
        if !loaded {
            loaded = true
            if let text = (try? store.read(providerID: Self.sessionAccount)) ?? nil, let session = try? JSONDecoder().decode(FilerSyncSession.self, from: Data(text.utf8)) { cached = session }
        }
        return cached
    }

    /// Memory first, then the Keychain: a session that could not be written down is still the one in use until the app quits, and the failure is reported.
    private func keep(_ session: FilerSyncSession) throws {
        lock.lock(); loaded = true; cached = session; lock.unlock()
        guard let data = try? JSONEncoder().encode(session) else { throw FilerSyncFailure.refused("the sign-in could not be saved") }
        do { try store.write(String(decoding: data, as: UTF8.self), providerID: Self.sessionAccount) } catch {
            throw FilerSyncFailure.refused("the sign-in could not be saved in the Keychain")
        }
    }

    private func clear() {
        lock.lock(); loaded = true; cached = nil; lock.unlock()
        try? store.delete(providerID: Self.sessionAccount)
    }

    /// Who Filer is signed in as, or nil. Reads memory or the Keychain, never the network.
    func signedIn() -> FilerSyncAccount? { current()?.account }

    // MARK: PKCE

    static func newVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess { bytes = (0..<48).map { _ in UInt8.random(in: 0...255) } }
        return base64URL(Data(bytes))
    }

    static func challenge(for verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The scheme of the sign-in redirect, which the system sign-in sheet catches. nil when no usable redirect is set.
    var callbackScheme: String? { URL(string: redirect)?.scheme }

    /// The page the person signs in on: GitHub through Supabase, coming back to the redirect set in settings.
    func authorizeURL(verifier: String) -> URL? {
        guard callbackScheme != nil else { return nil }
        guard var parts = URLComponents(string: signInURL + "/auth/v1/authorize") else { return nil }
        parts.queryItems = [URLQueryItem(name: "provider", value: "github"), URLQueryItem(name: "redirect_to", value: redirect),
                            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)), URLQueryItem(name: "code_challenge_method", value: "s256")]
        return parts.url
    }

    /// `code`, or the error, from the callback's query or its fragment.
    static func parseCallback(_ url: URL) -> (code: String?, error: String?) {
        var values: [String: String] = [:]
        for text in [URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery, URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment] {
            guard let text else { continue }
            var parts = URLComponents()
            parts.percentEncodedQuery = text
            for item in parts.queryItems ?? [] where values[item.name] == nil { values[item.name] = item.value ?? "" }
        }
        if let code = values["code"], !code.isEmpty { return (code, nil) }
        if let problem = values["error_description"] ?? values["error"] { return (nil, String(problem.replacingOccurrences(of: "+", with: " ").prefix(160))) }
        return (nil, "")
    }

    /// Signs in. `open` shows the page and returns the callback address; the app gives it an `ASWebAuthenticationSession`. Only a click in settings calls this.
    func signIn(open: (URL) async throws -> URL) async throws -> FilerSyncAccount {
        if let problem = LuskoAIEndpoints.baseURLProblem(signInURL) { throw FilerSyncFailure.refused(String(format: LuskoToolWords.text("the sign-in address cannot be used. %@"), problem)) }
        let verifier = Self.newVerifier()
        guard let url = authorizeURL(verifier: verifier) else { throw FilerSyncFailure.refused("the sign-in address is not valid") }
        let callback: URL
        do { callback = try await open(url) } catch let failure as FilerSyncFailure { throw failure } catch {
            // The sheet's own reason (cancelled, no window, ...), so a failed sign-in can be told apart from the sync server saying no.
            let made = error as NSError
            throw FilerSyncFailure(kind: .refused, words: String(format: LuskoToolWords.text("The sign-in did not finish: %@ (%@ %d)"), made.localizedDescription, made.domain, made.code))
        }
        let parsed = Self.parseCallback(callback)
        guard let code = parsed.code else {
            throw FilerSyncFailure.refused(parsed.error?.isEmpty == false ? String(format: LuskoToolWords.text("sign-in failed: %@"), parsed.error ?? "") : "the sign-in came back without a code")
        }
        let (data, response) = try await post("/auth/v1/token", query: "grant_type=pkce", body: .object(["auth_code": .string(code), "code_verifier": .string(verifier)]), bearer: nil)
        guard (200..<300).contains(response.statusCode) else { throw Self.statusFailure(response.statusCode, data: data) }
        guard let session = Self.session(from: data, previous: nil, now: now()) else { throw FilerSyncFailure.refused("the sign-in service gave no session") }
        try keep(session)
        return session.account
    }

    func signOut() async {
        if let session = current() { _ = try? await post("/auth/v1/logout", query: "scope=local", body: nil, bearer: session.accessToken) }
        clear()
    }

    // MARK: the access token

    /// A token with at least `refreshMargin` seconds left. Refreshes first when it has fewer; callers that arrive together share one refresh.
    func accessToken() async throws -> String {
        guard let session = current() else { throw FilerSyncFailure.signInNeeded }
        if session.expiresAt - now().timeIntervalSince1970 > Self.refreshMargin { return session.accessToken }
        return try await refresh(seen: session.accessToken).accessToken
    }

    /// The service said 401 to `token`: one refresh (or the one somebody else already made) and a token to retry with.
    func refreshed(rejecting token: String) async throws -> String {
        guard current() != nil else { throw FilerSyncFailure.signInNeeded }
        return try await refresh(seen: token).accessToken
    }

    /// One refresh at a time in the process. `seen` is the access token the caller found no good: if the session has moved on since, that refresh already happened.
    private func refresh(seen: String) async throws -> FilerSyncSession {
        let task: Task<FilerSyncSession, Error> = lock.withLock {
            if let moved = cached, moved.accessToken != seen { return Task { moved } }
            if let running = refreshing { return running }
            let made = Task { try await self.performRefresh() }
            refreshing = made
            return made
        }
        defer { lock.withLock { if refreshing == task { refreshing = nil } } }
        return try await task.value
    }

    private func performRefresh() async throws -> FilerSyncSession {
        guard let old = current() else { throw FilerSyncFailure.signInNeeded }
        let (data, response) = try await post("/auth/v1/token", query: "grant_type=refresh_token", body: .object(["refresh_token": .string(old.refreshToken)]), bearer: nil)
        guard (200..<300).contains(response.statusCode) else {
            let failure = Self.statusFailure(response.statusCode, data: data)
            if failure == FilerSyncFailure.signInExpired { clear() }
            throw failure
        }
        guard let fresh = Self.session(from: data, previous: old, now: now()) else { throw FilerSyncFailure.refused("the sign-in service gave no session") }
        // The rotated pair is kept BEFORE the new access token is used: the old refresh token is spent.
        try keep(fresh)
        return fresh
    }

    // MARK: HTTP

    private func post(_ path: String, query: String, body: LuskoJSONValue?, bearer: String?) async throws -> (Data, HTTPURLResponse) {
        if let problem = LuskoAIEndpoints.baseURLProblem(signInURL) { throw FilerSyncFailure.refused(String(format: LuskoToolWords.text("the sign-in address cannot be used. %@"), problem)) }
        guard let url = URL(string: signInURL.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path + "?" + query) else {
            throw FilerSyncFailure.refused("the sign-in address is not valid")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(signInKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try body.flatMap { try JSONEncoder().encode($0) }
        do { return try await transport.send(request, timeout: timeout) } catch { throw FilerSyncFailure.unreachable() }
    }

    /// A refusal from the sign-in service, in our own words. A dead grant is `signInExpired`; a 5xx or 429 is a service that did not answer.
    static func statusFailure(_ status: Int, data: Data) -> FilerSyncFailure {
        if status == 429 || status >= 500 { return .unreachable(String(format: LuskoToolWords.text("sign-in service, HTTP %d"), status)) }
        let object = (try? JSONDecoder().decode(LuskoJSONValue.self, from: data))?.objectValue ?? [:]
        let names = ["error", "error_code", "code", "msg"].compactMap { object[$0]?.stringValue }
        if names.contains(where: { deadGrants.contains($0) }) { return .signInExpired }
        return .refused(String(format: LuskoToolWords.text("the sign-in service said no (HTTP %d)"), status))
    }

    static func session(from data: Data, previous: FilerSyncSession?, now: Date) -> FilerSyncSession? {
        guard let object = (try? JSONDecoder().decode(LuskoJSONValue.self, from: data))?.objectValue,
              let access = object["access_token"]?.stringValue, !access.isEmpty, let refresh = object["refresh_token"]?.stringValue, !refresh.isEmpty else { return nil }
        let expires = object["expires_at"]?.doubleValue ?? (now.timeIntervalSince1970 + (object["expires_in"]?.doubleValue ?? 3_600))
        let user = object["user"]?.objectValue
        let meta = user?["user_metadata"]?.objectValue
        let id = user?["id"]?.stringValue ?? previous?.userID ?? ""
        let name = meta?["user_name"]?.stringValue ?? meta?["preferred_username"]?.stringValue ?? meta?["full_name"]?.stringValue ?? meta?["name"]?.stringValue
            ?? user?["email"]?.stringValue ?? previous?.userName ?? "The sync server"
        guard !id.isEmpty else { return nil }
        return FilerSyncSession(refreshToken: refresh, accessToken: access, expiresAt: expires, userID: id, userName: name)
    }
}
