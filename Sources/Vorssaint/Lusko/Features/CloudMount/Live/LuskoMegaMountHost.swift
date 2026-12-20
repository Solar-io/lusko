// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 and M4 (docs/lusko/WPH-MEGA-MOUNT.md §3.3, §3.4). The live `LuskoMegaMountHosting`:
// the mount engine's view of the shared MEGA account (`LuskoMegaAccount`) and of the SDK's loopback
// WebDAV server. APP-ONLY.
//
// Every call BLOCKS the caller (the engine's queue, never the main thread) by running the async work
// in a `Task` and waiting on a semaphore with a deadline, so a wedged SDK call can not freeze the
// engine for ever.
//
// In a build without the SDK nothing here can start a server: `startServer` answers
// `.serverUnavailable` and a MEGA account stays unmountable.

import Foundation

final class LuskoMegaMountHost: LuskoMegaMountHosting, @unchecked Sendable {
    private let owner: LuskoMegaAccount
    private let connector: LuskoMegaSetupConnector
    private let serverProvider: @Sendable () -> LuskoMegaWebDavServing?
    private let probe = LuskoMegaWebDavProbe()
    /// Sits between rclone and the SDK server so a listing past the SDK's cap fails fast (§10.7).
    private let listingGuard = LuskoMegaListingGuard()

    private let lock = NSLock()
    private var watching: Task<Void, Never>?
    private var quotaSince: Date?

    /// How long a quota error keeps the status up. MEGA's transfer quota resets in hours; the status is
    /// a hint to wait, so it fades rather than needing a successful transfer to clear it.
    static let quotaHold: TimeInterval = 30 * 60
    /// How long "folder too large" is shown after the last stalled listing.
    static let tooLargeHold: TimeInterval = 30 * 60
    /// The most one `startServer` waits for sign-in, tree and bind.
    static let startDeadline: TimeInterval = 240

    init(owner: LuskoMegaAccount, serverProvider: @escaping @Sendable () -> LuskoMegaWebDavServing?) {
        self.owner = owner
        self.connector = LuskoMegaSetupConnector(owner: owner)
        self.serverProvider = serverProvider
    }

    // MARK: Server

    func startServer(account: String, preferredPort: Int?) -> Result<LuskoMegaServerHandle, LuskoMegaMountFailure> {
        let result: Result<LuskoMegaServerHandle, LuskoMegaMountFailure>? = Self.wait(Self.startDeadline) { [self] in
            switch await owner.ensureSignedIn(account: account) {
            case .success: break
            case .failure(let error):
                switch error {
                case .notSignedIn, .sessionExpired: return .failure(.signedOut)
                case .sdkNotLinked:                 return .failure(.serverUnavailable)
                default:                            return .failure(.notReady)
                }
            }
            guard let current = await owner.signedInAccount(),
                  LuskoMegaKeychainSpec.account(forEmail: current) == LuskoMegaKeychainSpec.account(forEmail: account) else {
                return .failure(.signedOut)
            }
            guard await connector.waitUntilReady() else { return .failure(.notReady) }
            guard let server = serverProvider() else { return .failure(.serverUnavailable) }
            // The SDK server takes any port: rclone never dials it. The port the remote's URL holds (and
            // that is recorded) is the listing guard's, so that is the one asked for again after a crash.
            guard let sdkPort = try? await server.start(port: 0), let sdkURL = await server.rootURL() else {
                return .failure(.serverUnavailable)
            }
            let wanted = preferredPort.flatMap { UInt16(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil }
            guard let guardPort = try? listingGuard.start(upstreamPort: sdkPort, preferredPort: wanted),
                  let url = LuskoMegaWebDavURL.guardedURL(fromSDKLink: sdkURL.absoluteString, sdkPort: sdkPort,
                                                          guardPort: guardPort) else {
                await server.stop()
                return .failure(.serverUnavailable)
            }
            startWatching(server)
            return .success(LuskoMegaServerHandle(port: Int(guardPort), url: url))
        }
        return result ?? .failure(.notReady)
    }

    func stopServer() {
        let server = serverProvider()
        listingGuard.stop()
        stopWatching()
        _ = Self.wait(15) { await server?.stop() }
    }

    /// The listing guard's port while both it and the SDK server run: the port the remote's URL holds.
    func serverPort() -> Int? {
        guard let server = serverProvider(), let guardPort = listingGuard.port else { return nil }
        guard Self.wait(5, { await server.rootURL() }) ?? nil != nil else { return nil }
        return Int(guardPort)
    }

    // MARK: Listing and counts

    func probe(_ url: URL) -> LuskoMegaWebDavListing.Outcome {
        // The probe has its own 20 s deadline; the extra seconds are for the session set-up around it.
        Self.wait(LuskoMegaWebDavListing.timeoutSeconds + 10) { [probe] in
            await probe.listFolder(at: url)
        } ?? .timedOut
    }

    func inFlightPuts() -> Int {
        guard let server = serverProvider() else { return 0 }
        return Self.wait(5) { await server.inFlightPuts() } ?? 0
    }

    // MARK: Health

    func sessionState(account: String) -> LuskoMegaSessionState {
        guard let probing = owner.liveClient() as? LuskoMegaSessionProbing else { return .ok }
        return probing.sessionState()
    }

    func listingTooLarge() -> Bool {
        guard let last = listingGuard.lastTooLarge else { return false }
        return Date().timeIntervalSince(last) <= Self.tooLargeHold
    }

    func transferQuotaReached() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let since = quotaSince else { return false }
        if Date().timeIntervalSince(since) > Self.quotaHold {
            quotaSince = nil
            return false
        }
        return true
    }

    func retryConnections() {
        (owner.liveClient() as? LuskoMegaSessionProbing)?.retryConnections()
    }

    // MARK: Transfer errors (quota)

    /// The SDK reports quota and session failures of the server's transfers through the account
    /// client (§11.2 item 1). Only the quota ends up here; an expired session is read from the SDK.
    private func startWatching(_ server: LuskoMegaWebDavServing) {
        lock.lock(); defer { lock.unlock() }
        guard watching == nil else { return }
        let stream = server.transferErrors
        watching = Task { [weak self] in
            for await failure in stream {
                if failure.error == .overQuota { self?.noteQuota() }
            }
        }
    }

    private func stopWatching() {
        lock.lock()
        let task = watching
        watching = nil
        quotaSince = nil
        lock.unlock()
        task?.cancel()
    }

    private func noteQuota() {
        lock.lock(); quotaSince = Date(); lock.unlock()
    }

    // MARK: Blocking bridge

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }

    /// Runs `body` and waits for it, up to `deadline` seconds. nil when it did not finish in time
    /// (the task is cancelled and its late result is dropped).
    private static func wait<T: Sendable>(_ deadline: TimeInterval, _ body: @escaping @Sendable () async -> T) -> T? {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        let task = Task {
            let value = await body()
            box.value = value
            done.signal()
        }
        if done.wait(timeout: .now() + deadline) == .timedOut {
            task.cancel()
            return nil
        }
        return box.value
    }
}
