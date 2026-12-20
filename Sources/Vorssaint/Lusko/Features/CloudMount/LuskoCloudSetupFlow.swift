// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H4. The add-account / reconnect state machine (docs/lusko/WPH-CLOUD-MOUNT.md
// §7.2, §7.5, §11 H4; port of the flow in Stash `app/browser/cloud/setup.ts`).
//
// TEST-LINKED and Foundation-only. Everything that touches the outside world is
// behind a protocol, implemented in `Live/LuskoCloudSetupLive.swift`:
//   * `LuskoRcTransport` (H1) is the rc seam. H2's socket client plugs in there;
//   * `LuskoCloudOAuthEnvironment` is the 53682 probe, the redirect-disabled fetch
//     and the browser;
//   * `LuskoCloudSetupStore` is where a finished account is written;
//   * `LuskoCloudSetupClock` is time and sleeping.
//
// THE RULES THIS FILE ENFORCES
//   * A refusal by the test connection saves NOTHING (AC1): the account is committed
//     to the store only after `operations/list` of the top folder succeeds, and the
//     half-made rclone remote is deleted on every failure and cancel. A RECONNECT
//     never deletes the kept account's remote.
//   * A sign-in page is opened only after the host allow-list passed (AC2).
//   * A busy port is detected by probing it BEFORE anything is created (AC3).
//   * Secrets go to rc `config/create` once with `obscure: true`. The session keeps
//     no copy: values live in the caller's `LuskoCloudSetupInput` and are registered
//     with `LuskoRedaction` for the length of the call only. Every log line passes
//     `LuskoRedaction.redact`. Messages shown to the user are closed strings.
//
// THREADING. `start`, `reconnect` and `awaitSignIn` BLOCK (rc calls and polling).
// Call them off the main thread. `cancel()` may be called from any thread.

import Foundation

// MARK: - Seams

protocol LuskoCloudOAuthEnvironment: AnyObject {
    /// Whether the OAuth loopback port is free. A real bind probe, not rclone's error text.
    func isLoopbackPortFree() -> Bool
    /// GETs `url` with redirects REFUSED and returns the `Location` header of the
    /// 3xx answer. Nil for any other answer, a failure, or a timeout.
    func redirectLocation(of url: URL) -> String?
    /// Opens `url` in the default browser. False if it could not be opened.
    func openInBrowser(_ url: URL) -> Bool
}

protocol LuskoCloudSetupStore: AnyObject {
    var existingAccounts: [LuskoCloudAccount] { get }
    /// Writes the account to `config.json`. Called only after the test connection passed.
    func commit(_ account: LuskoCloudAccount) throws -> LuskoCloudAccount
}

protocol LuskoCloudSetupClock: AnyObject {
    func now() -> TimeInterval
    func sleep(_ seconds: TimeInterval)
    /// ISO-8601 UTC, for `createdAt`.
    func isoTimestamp() -> String
}

struct LuskoCloudSetupTimings: Equatable, Sendable {
    var pollInterval: TimeInterval = 0.25
    /// How long the top-folder listing may take.
    var checkDeadline: TimeInterval = 45
    /// How long rclone may take to start its sign-in server and give a url.
    var oauthStartDeadline: TimeInterval = 10
    /// How long the user has to finish in the browser.
    var signInDeadline: TimeInterval = 600
}

// MARK: - Failure, phase, machine

/// Why a setup ended without an account. Closed: the user-facing line is `message`.
enum LuskoCloudSetupFailure: Equatable, Sendable {
    case invalidInput([LuskoCloudFormIssue])
    case portBusy
    case badSignInPage(LuskoCloudOAuthGuard.Refusal)
    case signInTimedOut
    case signInFailed
    /// The provider or server refused the account (create or test connection).
    case refused(LuskoCloudLoginReason)
    case checkFailed
    case checkTimedOut
    case helperUnavailable
    case unexpectedStep
    // WP-H/MEGA M3. MEGA asks for a 2FA code (nothing is wrong, nothing was saved), or refused one.
    case megaCodeRequired
    case megaWrongCode
    /// Another MEGA account is signed in and a mount holds it: unmount that first.
    case megaOtherAccount
    /// The MEGA tree did not finish loading, so the account was not added.
    case megaNotReady
    /// This build has no MEGA SDK.
    case megaUnavailable

    /// The sheet keeps the typed password across these two, so the code step does not ask for it again.
    var keepsSecrets: Bool {
        switch self {
        case .megaCodeRequired, .megaWrongCode: return true
        default: return false
        }
    }

    var message: String {
        switch self {
        case .invalidInput:        return LuskoCloudSetupStrings.invalidInput
        case .portBusy:            return LuskoCloudSetupStrings.portBusy
        case .badSignInPage:       return LuskoCloudSetupStrings.badSignInPage
        case .signInTimedOut:      return LuskoCloudSetupStrings.signInTimedOut
        case .signInFailed:        return LuskoCloudSetupStrings.signInFailed
        case .checkFailed:         return LuskoCloudSetupStrings.checkFailed
        case .checkTimedOut:       return LuskoCloudSetupStrings.checkTimedOut
        case .helperUnavailable:   return LuskoCloudSetupStrings.helperUnavailable
        case .unexpectedStep:      return LuskoCloudSetupStrings.unexpectedStep
        case .megaCodeRequired:    return LuskoCloudSetupStrings.megaCodeRequired
        case .megaWrongCode:       return LuskoCloudSetupStrings.megaWrongCode
        case .megaOtherAccount:    return LuskoCloudSetupStrings.megaOtherAccount
        case .megaNotReady:        return LuskoCloudSetupStrings.megaNotReady
        case .megaUnavailable:     return LuskoCloudSetupStrings.megaUnavailable
        case .refused(let reason):
            switch reason {
            case .rateLimited:     return LuskoCloudSetupStrings.rateLimited
            case .network:         return LuskoCloudSetupStrings.network
            case .certUntrusted:   return LuskoCloudSetupStrings.certUntrusted
            case .authExpired, .badCredentials, .loginFailed:
                return LuskoCloudSetupStrings.badCredentials
            }
        }
    }
}

enum LuskoCloudSetupPhase: Equatable, Sendable {
    case idle
    case checkingPort
    case creating
    case awaitingBrowser
    case waitingForSignIn
    case testing
    case done
    case failed(LuskoCloudSetupFailure)
    case cancelled

    var isTerminal: Bool {
        switch self {
        case .done, .failed, .cancelled: return true
        default: return false
        }
    }
}

enum LuskoCloudSetupEvent: Equatable, Sendable {
    case start(needsBrowser: Bool)
    case portFree
    case createdForm
    case createdOAuth
    case browserOpened
    case signedIn
    case testPassed
    case failed(LuskoCloudSetupFailure)
    case cancel
}

/// The transitions, as a value. An event that does not apply is refused (`apply`
/// returns false) and the phase does not move. A terminal phase accepts nothing.
struct LuskoCloudSetupMachine: Equatable, Sendable {
    private(set) var phase: LuskoCloudSetupPhase = .idle

    @discardableResult
    mutating func apply(_ event: LuskoCloudSetupEvent) -> Bool {
        guard !phase.isTerminal else { return false }
        switch (phase, event) {
        case (.idle, .start(let needsBrowser)):
            phase = needsBrowser ? .checkingPort : .creating
        case (.checkingPort, .portFree):
            phase = .creating
        case (.creating, .createdForm):
            phase = .testing
        case (.creating, .createdOAuth):
            phase = .awaitingBrowser
        case (.awaitingBrowser, .browserOpened):
            phase = .waitingForSignIn
        case (.waitingForSignIn, .signedIn):
            phase = .testing
        case (.testing, .testPassed):
            phase = .done
        case (_, .failed(let failure)):
            phase = .failed(failure)
        case (_, .cancel):
            phase = .cancelled
        default:
            return false
        }
        return true
    }
}

// MARK: - rc requests

/// The rc calls the setup makes, built from the H1 request types.
enum LuskoCloudSetupRC {
    static func create(name: String, type: String,
                       parameters: [String: LuskoJSONValue]) -> LuskoRcRequest {
        LuskoRcRequest(.configCreate, [
            "name": .string(name),
            "type": .string(type),
            "parameters": .object(parameters),
            "opt": .object(["obscure": .bool(true), "nonInteractive": .bool(true)]),
        ])
    }

    /// `config/update` for a kept account, or the first step of a reconnect.
    static func update(name: String, parameters: [String: LuskoJSONValue]) -> LuskoRcRequest {
        LuskoRcRequest(.configUpdate, [
            "name": .string(name),
            "parameters": .object(parameters),
            "opt": .object(["obscure": .bool(true), "nonInteractive": .bool(true)]),
        ])
    }

    /// Answers rclone's current question. `async` runs the OAuth wait as a job.
    static func answer(name: String, state: String, result: String,
                       parameters: [String: LuskoJSONValue] = [:], async: Bool = false) -> LuskoRcRequest {
        var params: [String: LuskoJSONValue] = [
            "name": .string(name),
            "parameters": .object(parameters),
            "opt": .object([
                "continue": .bool(true), "state": .string(state), "result": .string(result),
                "obscure": .bool(true), "nonInteractive": .bool(true),
            ]),
        ]
        if async { params["_async"] = .bool(true) }
        return LuskoRcRequest(.configUpdate, params)
    }

    /// The top-folder listing, as a job so a slow server can be waited out and stopped.
    static func list(remote: String) -> LuskoRcRequest {
        LuskoRcRequest(.list, [
            "fs": .string(remote + ":"), "remote": .string(""),
            "opt": .object(["noMimeType": .bool(true)]), "_async": .bool(true),
        ])
    }

    static func jobStatus(_ id: Int) -> LuskoRcRequest { LuskoRcRequest(.jobStatus, ["jobid": .int(id)]) }
    static func jobStop(_ id: Int) -> LuskoRcRequest { LuskoRcRequest(.jobStop, ["jobid": .int(id)]) }
    static func delete(name: String) -> LuskoRcRequest { LuskoRcRequest(.configDelete, ["name": .string(name)]) }
}

// MARK: - Session

final class LuskoCloudSetupSession {
    private enum Mode: Equatable {
        case add
        case reconnect
    }

    private let rc: LuskoRcTransport
    private let oauth: LuskoCloudOAuthEnvironment
    private let store: LuskoCloudSetupStore
    private let clock: LuskoCloudSetupClock
    private let build: LuskoCloudBuildClients?
    private let mega: LuskoCloudMegaConnecting?
    private let timings: LuskoCloudSetupTimings
    private let sink: ((String) -> Void)?

    private let lock = NSLock()
    private var machine = LuskoCloudSetupMachine()
    private var cancelRequested = false
    private var busy = false

    // Working state. Never a secret.
    private var mode: Mode = .add
    private var pending: LuskoCloudAccount?
    private var remoteMayExist = false
    private var oauthJob: Int?
    private var oauthExpectedState: String?
    private var finished: LuskoCloudAccount?

    init(rc: LuskoRcTransport, oauth: LuskoCloudOAuthEnvironment, store: LuskoCloudSetupStore,
         clock: LuskoCloudSetupClock, build: LuskoCloudBuildClients? = nil,
         mega: LuskoCloudMegaConnecting? = nil,
         timings: LuskoCloudSetupTimings = LuskoCloudSetupTimings(),
         log: ((String) -> Void)? = nil) {
        self.rc = rc
        self.mega = mega
        self.oauth = oauth
        self.store = store
        self.clock = clock
        self.build = build
        self.timings = timings
        self.sink = log
    }

    var phase: LuskoCloudSetupPhase {
        lock.lock(); defer { lock.unlock() }
        return machine.phase
    }

    /// The account the setup produced, once the phase is `.done`.
    var account: LuskoCloudAccount? {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    /// The state rclone's callback must carry, while the browser is open.
    var expectedCallbackState: String? {
        lock.lock(); defer { lock.unlock() }
        return oauthExpectedState
    }

    // MARK: Start (add)

    /// Adds an account. A form provider runs to its end (create, test, commit). An
    /// OAuth provider returns `.waitingForSignIn` with the browser open, then
    /// `awaitSignIn()` finishes it.
    @discardableResult
    func start(_ input: LuskoCloudSetupInput) -> LuskoCloudSetupPhase {
        guard beginCall() else { return phase }
        defer { endCall() }
        mode = .add

        let existing = store.existingAccounts
        let issues = LuskoCloudSetupForm.validate(input, existingCount: existing.count)
        guard issues.isEmpty,
              let id = LuskoCloudSetupForm.accountID(label: input.label, kind: input.kind,
                                                      existing: Set(existing.map(\.id))) else {
            return fail(.invalidInput(issues.isEmpty ? [.tooManyAccounts] : issues))
        }

        let secrets = LuskoCloudSetupForm.secretValues(of: input)
        secrets.forEach(LuskoRedaction.register)
        defer { secrets.forEach(LuskoRedaction.unregister) }

        let provider = LuskoCloudProviders.provider(for: input.kind)
        let isOAuth: Bool
        if case .oauth = provider.auth { isOAuth = true } else { isOAuth = false }
        let isMega: Bool
        if case .megaSDK = provider.auth { isMega = true } else { isMega = false }
        let client = LuskoCloudClientResolver.resolve(kind: input.kind, userSupplied: input.userClient,
                                                      build: build)

        var account = LuskoCloudAccount(
            id: id, label: input.label.trimmingCharacters(in: .whitespacesAndNewlines),
            type: input.kind, mountName: LuskoCloudMountName.sanitise(input.label))
        account.createdAt = clock.isoTimestamp()
        if isOAuth {
            account.clientSource = client.source
            if client.source == .userSupplied { account.oauthClientID = client.clientID }
        }
        pending = account

        log("setup start type=\(input.kind.rawValue) id=\(id)")
        machine.apply(.start(needsBrowser: isOAuth))
        if isMega { return connectMega(input) }
        if isOAuth {
            // Probe first: with the port taken, nothing is created and nothing to clean up.
            guard oauth.isLoopbackPortFree() else { return fail(.portBusy) }
            machine.apply(.portFree)
        }
        if cancelCheck() { return phase }

        remoteMayExist = true
        let parameters = LuskoCloudSetupForm.createParameters(for: input, client: client)
        let output: LuskoJSONValue
        do {
            output = try rc.send(LuskoCloudSetupRC.create(name: account.remote, type: provider.rcloneType,
                                                          parameters: parameters))
        } catch {
            return fail(createFailure(error))
        }
        if isOAuth { return beginBrowserSignIn(first: output) }
        machine.apply(.createdForm)
        return finishWithTest()
    }

    // MARK: Reconnect

    /// "Sign in again" on a KEPT account. The account and its remote are never
    /// deleted, whatever happens. OAuth accounts re-run the browser sign-in; form
    /// accounts replace their stored details first (rc has no dry run, so a refused
    /// reconnect leaves the new, refused details in the encrypted config).
    @discardableResult
    func reconnect(_ account: LuskoCloudAccount, fields: [String: String] = [:],
                   userClient: LuskoCloudClientCredentials? = nil) -> LuskoCloudSetupPhase {
        guard beginCall() else { return phase }
        defer { endCall() }
        mode = .reconnect
        pending = account

        let input = LuskoCloudSetupInput(kind: account.type, label: account.label, fields: fields,
                                         userClient: userClient)
        let provider = LuskoCloudProviders.provider(for: account.type)
        let isOAuth: Bool
        if case .oauth = provider.auth { isOAuth = true } else { isOAuth = false }
        // A kept form account must supply its required fields again, so the sheet
        // cannot "reconnect" with nothing. The account cap does not apply.
        let issues = LuskoCloudSetupForm.validate(input, existingCount: 0)
        guard issues.isEmpty else { return fail(.invalidInput(issues)) }

        let secrets = LuskoCloudSetupForm.secretValues(of: input)
        secrets.forEach(LuskoRedaction.register)
        defer { secrets.forEach(LuskoRedaction.unregister) }

        log("setup reconnect type=\(account.type.rawValue) id=\(account.id)")
        machine.apply(.start(needsBrowser: isOAuth))
        if case .megaSDK = provider.auth { return connectMega(input) }
        if isOAuth {
            guard oauth.isLoopbackPortFree() else { return fail(.portBusy) }
            machine.apply(.portFree)
        }
        if cancelCheck() { return phase }

        // Only an explicit user client changes the stored client (`build: nil` and no
        // user entry resolves to rclone's built-in, which sends none). Otherwise
        // rclone's config keeps what the account already has.
        let client = LuskoCloudClientResolver.resolve(kind: account.type, userSupplied: userClient, build: nil)
        let parameters = LuskoCloudSetupForm.createParameters(for: input, client: client)
        let output: LuskoJSONValue
        do {
            output = try rc.send(LuskoCloudSetupRC.update(name: account.remote, parameters: parameters))
        } catch {
            return fail(createFailure(error))
        }
        if isOAuth { return beginBrowserSignIn(first: output) }
        machine.apply(.createdForm)
        return finishWithTest()
    }

    // MARK: Continue (OAuth)

    /// Waits for the browser sign-in to finish, then runs the test connection.
    @discardableResult
    func awaitSignIn() -> LuskoCloudSetupPhase {
        lock.lock()
        guard machine.phase == .waitingForSignIn, !busy, let job = oauthJob else {
            let current = machine.phase
            lock.unlock()
            return current
        }
        busy = true
        lock.unlock()
        defer { endCall() }

        let deadline = clock.now() + timings.signInDeadline
        while true {
            if cancelCheck() { return phase }
            let status: LuskoJSONValue
            do { status = try rc.send(LuskoCloudSetupRC.jobStatus(job)) }
            catch { return fail(createFailure(error)) }
            let object = status.objectValue ?? [:]
            if object["finished"]?.boolValue == true {
                if object["success"]?.boolValue != true {
                    let text = object["error"]?.stringValue ?? ""
                    if let reason = LuskoRcError.loginReason(for: text) { return fail(.refused(reason)) }
                    return fail(.signInFailed)
                }
                oauthJob = nil
                oauthExpectedState = nil
                // After the token, rclone may ask follow-up questions (Drive: team drive,
                // OneDrive: which drive). Answer them with their defaults.
                if let next = settle(output: object["output"]) { return next }
                machine.apply(.signedIn)
                return finishWithTest()
            }
            if clock.now() >= deadline { return fail(.signInTimedOut) }
            clock.sleep(timings.pollInterval)
        }
    }

    // MARK: Cancel

    /// Ends the setup. Stops the sign-in server and job, deletes a new account's
    /// half-made remote (never a reconnect's), and saves nothing. Safe from any thread.
    func cancel() {
        lock.lock()
        if machine.phase.isTerminal { lock.unlock(); return }
        cancelRequested = true
        let running = busy
        lock.unlock()
        // A running call notices the flag at its next step and cleans up itself.
        if !running { performCancel() }
    }

    // MARK: Internals

    private func beginCall() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !busy, machine.phase == .idle else { return false }
        busy = true
        return true
    }

    private func endCall() {
        lock.lock()
        busy = false
        let late = cancelRequested && !machine.phase.isTerminal
        lock.unlock()
        if late { performCancel() }
    }

    private func cancelCheck() -> Bool {
        lock.lock(); let requested = cancelRequested; lock.unlock()
        if requested { performCancel() }
        return requested
    }

    private func performCancel() {
        lock.lock()
        let moved = machine.apply(.cancel)
        lock.unlock()
        if moved { cleanup(); log("setup cancelled") }
    }

    @discardableResult
    private func fail(_ failure: LuskoCloudSetupFailure) -> LuskoCloudSetupPhase {
        lock.lock()
        let moved = machine.apply(.failed(failure))
        let current = machine.phase
        lock.unlock()
        if moved {
            cleanup()
            log("setup failed: \(failure)")
        }
        return current
    }

    /// Stops the sign-in and removes what a refused or cancelled setup made. A
    /// reconnect's remote is the KEPT account and is never deleted.
    private func cleanup() {
        if let job = oauthJob {
            _ = try? rc.send(LuskoRcRequest(.oauthStop))
            _ = try? rc.send(LuskoCloudSetupRC.jobStop(job))
            oauthJob = nil
        }
        oauthExpectedState = nil
        if remoteMayExist, mode == .add, let pending {
            _ = try? rc.send(LuskoCloudSetupRC.delete(name: pending.remote))
        }
        remoteMayExist = false
        pending = nil
    }

    private func createFailure(_ error: Error) -> LuskoCloudSetupFailure {
        if let rcError = error as? LuskoRcError, let reason = rcError.loginReason {
            return .refused(reason)
        }
        return .helperUnavailable
    }

    // MARK: OAuth start

    private func beginBrowserSignIn(first: LuskoJSONValue) -> LuskoCloudSetupPhase {
        guard let account = pending else { return fail(.unexpectedStep) }
        var output = first
        for _ in 0..<6 {
            let object = output.objectValue ?? [:]
            guard let state = object["State"]?.stringValue, !state.isEmpty else {
                // rclone finished without asking for a sign-in: not a flow we understand.
                return fail(.unexpectedStep)
            }
            let name = object["Option"]?.objectValue?["Name"]?.stringValue
            switch name {
            case "config_is_local":
                let started: LuskoJSONValue
                do {
                    started = try rc.send(LuskoCloudSetupRC.answer(
                        name: account.remote, state: state, result: "true",
                        parameters: ["config_auth_no_browser": .string("true")], async: true))
                } catch { return fail(createFailure(error)) }
                guard let job = started.objectValue?["jobid"]?.intValue else { return fail(.unexpectedStep) }
                oauthJob = job
                return openBrowser(for: account)
            case "config_refresh_token" where mode == .reconnect:
                // "Token already configured - replace it?" Signing in again IS replacing it.
                do {
                    output = try rc.send(LuskoCloudSetupRC.answer(name: account.remote, state: state, result: "true"))
                } catch { return fail(createFailure(error)) }
            default:
                return fail(.unexpectedStep)
            }
        }
        return fail(.unexpectedStep)
    }

    private func openBrowser(for account: LuskoCloudAccount) -> LuskoCloudSetupPhase {
        let deadline = clock.now() + timings.oauthStartDeadline
        var authURL: String?
        while authURL == nil {
            if cancelCheck() { return phase }
            let status: LuskoJSONValue
            do { status = try rc.send(LuskoRcRequest(.oauthStatus)) }
            catch { return fail(createFailure(error)) }
            let object = status.objectValue ?? [:]
            if object["status"]?.stringValue == "running", let url = object["authUrl"]?.stringValue {
                authURL = url
                break
            }
            // The sign-in job ending before it ever served a url is a failure.
            if let job = oauthJob,
               let jobObject = (try? rc.send(LuskoCloudSetupRC.jobStatus(job)))?.objectValue,
               jobObject["finished"]?.boolValue == true {
                return fail(.signInFailed)
            }
            if clock.now() >= deadline { return fail(.signInTimedOut) }
            clock.sleep(timings.pollInterval)
        }

        guard let raw = authURL else { return fail(.signInFailed) }
        let state: String
        switch LuskoCloudOAuthGuard.checkLoopbackStart(raw) {
        case .failure(let refusal):
            log("sign-in url refused (\(refusal.rawValue))")
            return fail(.badSignInPage(refusal))
        case .success(let value): state = value
        }
        guard let loopback = URL(string: raw) else { return fail(.badSignInPage(.notRcloneLoopback)) }

        // The loopback url 307s to the provider. Read that target, vet it, open IT.
        let location = oauth.redirectLocation(of: loopback)
        switch LuskoCloudOAuthGuard.checkProviderLocation(location, for: account.type) {
        case .failure(let refusal):
            log("sign-in url refused (\(refusal.rawValue)): \(location ?? "none")")
            return fail(.badSignInPage(refusal))
        case .success(let providerURL):
            if cancelCheck() { return phase }
            guard oauth.openInBrowser(providerURL) else { return fail(.signInFailed) }
            lock.lock(); oauthExpectedState = state; lock.unlock()
            machine.apply(.createdOAuth)
            machine.apply(.browserOpened)
            log("sign-in page opened host=\(providerURL.host ?? "")")
            return phase
        }
    }

    /// Follow-up questions after the token: answer each with its default, bounded.
    /// Returns a terminal phase if one cannot be answered, nil when rclone is done.
    private func settle(output first: LuskoJSONValue?) -> LuskoCloudSetupPhase? {
        guard let account = pending else { return fail(.unexpectedStep) }
        var output = first
        for _ in 0..<8 {
            let object = output?.objectValue ?? [:]
            guard let state = object["State"]?.stringValue, !state.isEmpty else { return nil }
            guard let answer = Self.defaultAnswer(for: object["Option"]) else { return fail(.unexpectedStep) }
            if cancelCheck() { return phase }
            do {
                output = try rc.send(LuskoCloudSetupRC.answer(name: account.remote, state: state, result: answer))
            } catch { return fail(createFailure(error)) }
        }
        return fail(.unexpectedStep)
    }

    /// A question's default as rc takes it: bool and number as text, a string as is,
    /// else the first example of an exclusive list. Nil means there is no safe answer.
    static func defaultAnswer(for option: LuskoJSONValue?) -> String? {
        guard let object = option?.objectValue else { return nil }
        switch object["Default"] {
        case .bool(let flag)?:   return flag ? "true" : "false"
        case .int(let number)?:  return String(number)
        case .string(let text)?: return text
        default: break
        }
        if object["Exclusive"]?.boolValue == true,
           let first = object["Examples"]?.arrayValue?.first?.objectValue?["Value"]?.stringValue {
            return first
        }
        return nil
    }

    // MARK: Test connection and commit

    /// Lists the top folder. Only a successful listing reaches the commit.
    private func finishWithTest() -> LuskoCloudSetupPhase {
        guard let account = pending else { return fail(.unexpectedStep) }
        if cancelCheck() { return phase }
        let started: LuskoJSONValue
        do { started = try rc.send(LuskoCloudSetupRC.list(remote: account.remote)) }
        catch {
            if let rcError = error as? LuskoRcError, let reason = rcError.loginReason { return fail(.refused(reason)) }
            return fail(.checkFailed)
        }
        guard let job = started.objectValue?["jobid"]?.intValue else { return fail(.checkFailed) }

        let deadline = clock.now() + timings.checkDeadline
        while true {
            if cancelCheck() {
                _ = try? rc.send(LuskoCloudSetupRC.jobStop(job))
                return phase
            }
            let status: LuskoJSONValue
            do { status = try rc.send(LuskoCloudSetupRC.jobStatus(job)) }
            catch { return fail(.checkFailed) }
            let object = status.objectValue ?? [:]
            if object["finished"]?.boolValue == true {
                guard object["success"]?.boolValue == true else {
                    let text = object["error"]?.stringValue ?? ""
                    if let reason = LuskoRcError.loginReason(for: text) { return fail(.refused(reason)) }
                    return fail(.checkFailed)
                }
                break
            }
            if clock.now() >= deadline {
                _ = try? rc.send(LuskoCloudSetupRC.jobStop(job))
                return fail(.checkTimedOut)
            }
            clock.sleep(timings.pollInterval)
        }

        // The listing worked. Only now does anything reach config.json.
        return commitAndFinish(account)
    }

    /// Writes a new account (a reconnect keeps its own) and ends the machine.
    private func commitAndFinish(_ account: LuskoCloudAccount) -> LuskoCloudSetupPhase {
        if mode == .add {
            do {
                let stored = try store.commit(account)
                lock.lock(); finished = stored; lock.unlock()
            } catch {
                return fail(.checkFailed)
            }
        } else {
            lock.lock(); finished = account; lock.unlock()
        }
        // The account is kept now; cleanup must not delete its remote.
        remoteMayExist = false
        lock.lock(); machine.apply(.testPassed); let current = machine.phase; lock.unlock()
        pending = nil
        log("setup done id=\(account.id)")
        return current
    }

    // MARK: MEGA (WP-H/MEGA M3)

    /// Signs in to MEGA through the SDK (never through rclone), waits for the node tree, and commits
    /// the account. No rclone remote exists at this point: the mount creates it at each start, because
    /// its URL is the SDK server's, which changes. A code step is a `failed` phase that keeps the
    /// typed details (`LuskoCloudSetupFailure.keepsSecrets`), so the sheet asks for the code only.
    private func connectMega(_ input: LuskoCloudSetupInput) -> LuskoCloudSetupPhase {
        guard let mega else { return fail(.megaUnavailable) }
        guard var account = pending else { return fail(.unexpectedStep) }
        if cancelCheck() { return phase }
        let email = (input.fields["email"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = input.fields["password"].flatMap { $0.isEmpty ? nil : $0 }
        let code = input.fields["code"].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        switch mega.signIn(email: email, password: password, code: code) {
        case .signedIn(let key):
            account.megaAccount = key
            pending = account
        case .needsCode:         return fail(.megaCodeRequired)
        case .wrongCode:         return fail(.megaWrongCode)
        case .wrongPassword:     return fail(.refused(.badCredentials))
        case .needsPassword:     return fail(.invalidInput([.fieldMissing("password")]))
        case .otherAccount:      return fail(.megaOtherAccount)
        case .failed(let error): return fail(Self.megaFailure(error))
        }
        if cancelCheck() { return phase }
        machine.apply(.createdForm)                        // the tree loads in the "testing" phase
        guard mega.waitUntilReady() else { return fail(.megaNotReady) }
        if cancelCheck() { return phase }
        return commitAndFinish(account)
    }

    static func megaFailure(_ error: LuskoMegaError) -> LuskoCloudSetupFailure {
        switch error {
        case .sdkNotLinked:  return .megaUnavailable
        case .network:       return .refused(.network)
        case .rateLimited:   return .refused(.rateLimited)
        case .otherAccount:  return .megaOtherAccount
        default:             return .signInFailed
        }
    }

    private func log(_ message: String) {
        sink?(LuskoRedaction.redact(message))
    }
}
