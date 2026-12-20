// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2 (docs/lusko/WPH-MEGA-MOUNT.md §3.3, §4, §10.7). The seam between Lusko and the MEGA
// SDK's built-in WebDAV server, plus the pure logic around it:
//
//   * `LuskoMegaWebDavServing`: start(port) -> port, rootURL, stop, inFlightPuts, transfer errors.
//     The live conformance (`Live/LuskoMegaWebDavServer.swift`) sits on the SDK's httpServer
//     through `Tools/mega-webdav/MEGASdk+LuskoWebDav.mm`. `LuskoFakeMegaWebDavServer` is the test one.
//   * `LuskoMegaWebDavURL`: the SDK names the IPv6 loopback `[::1]`, which rclone cannot dial (§10.3
//     item 2). This rewrites the host to `localhost` (Go resolves it to ::1 and 127.0.0.1) and refuses
//     anything that is not a loopback http URL on the expected port.
//   * `LuskoMegaWebDavTally`: which SDK transfers are the server's own PUT/GET work, how many PUTs
//     are in flight, and which failures are worth surfacing.
//   * `LuskoMegaWebDavListing`: the bounded listing. The SDK stops answering a folder listing once
//     the body passes its 2 MiB streaming cap (§10.7), so a listing gets a deadline and a stalled
//     large body becomes `.folderTooLarge`, never an indefinite wait.
//
// PURE: nothing here imports the SDK, so the test binary compiles it.

import Foundation

/// A transfer the SDK ran for the WebDAV server that failed in a way the user should hear about.
struct LuskoMegaWebDavTransferError: Equatable, Sendable {
    enum Direction: Equatable, Sendable { case upload, download }
    let error: LuskoMegaError
    let direction: Direction
}

/// The WebDAV server Lusko runs inside its own process, on loopback only.
protocol LuskoMegaWebDavServing: AnyObject, Sendable {
    /// Starts the server on loopback. `port` 0 asks for an OS-assigned port. Returns the bound port.
    /// Throws `.sdkNotLinked` in a build without the SDK, `.network` when the port cannot be bound.
    func start(port: UInt16) async throws -> UInt16
    /// The cloud root's WebDAV URL in the form rclone dials (host `localhost`). nil while stopped.
    /// The URL carries the root handle: callers register it with `LuskoRedaction` and never log it.
    func rootURL() async -> URL?
    /// Stops the server. The SDK session stays signed in.
    func stop() async
    /// PUTs the SDK is still uploading for the server (a PUT answers 201 only when its upload finishes).
    func inFlightPuts() async -> Int
    /// Failures of SDK transfers the server runs (quota, blocked account, expired session).
    var transferErrors: AsyncStream<LuskoMegaWebDavTransferError> { get }
}

// MARK: - Loopback URL

enum LuskoMegaWebDavURL {
    /// The loopback host names the SDK's listener can show up under.
    static func isLoopbackHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    /// The port of an SDK link, or nil when there is none.
    static func port(fromSDKLink link: String) -> UInt16? {
        guard let value = URLComponents(string: link)?.port, value > 0 else { return nil }
        return UInt16(exactly: value)
    }

    /// The SDK's link rewritten for rclone: `http://[::1]:P/x` becomes `http://localhost:P/x`.
    /// nil unless the link is http, has no credentials, is a loopback host, and names `port`.
    /// Refusing a non-loopback host keeps the server's address from ever leaving the machine.
    static func rcloneURL(fromSDKLink link: String, port: UInt16) -> URL? {
        guard var components = URLComponents(string: link),
              components.scheme == "http",
              components.user == nil, components.password == nil,
              components.port == Int(port),
              isLoopbackHost(components.host) else { return nil }
        components.host = "localhost"
        return components.url
    }

    /// The URL rclone dials when the listing guard sits in front of the SDK server: the SDK link's path
    /// (it holds the root handle) on the guard's own IPv4 loopback port. Same refusals as `rcloneURL`.
    /// `127.0.0.1` also spares rclone the `[::1]` brackets it cannot dial (§10.3).
    static func guardedURL(fromSDKLink link: String, sdkPort: UInt16, guardPort: UInt16) -> URL? {
        guard var components = URLComponents(string: link),
              components.scheme == "http",
              components.user == nil, components.password == nil,
              components.port == Int(sdkPort),
              isLoopbackHost(components.host) else { return nil }
        components.host = "127.0.0.1"
        components.port = Int(guardPort)
        return components.url
    }
}

// MARK: - Transfer bookkeeping

/// Counts the server's PUTs and picks out failures. The SDK reports every transfer through its
/// global transfer delegate, and the transfers Lusko starts itself carry a `mixer:` appData tag.
/// The server's PUTs carry no tag, so the caller passes only untagged transfers here.
/// (The SDK's `httpServerAddListener` is an empty function in v10.20.0, so the server's own
/// delegate never fires; see docs/lusko/WPH-MEGA-MOUNT.md §11.2.)
struct LuskoMegaWebDavTally {
    enum Event: Equatable, Sendable {
        case started(tag: Int, isUpload: Bool)
        case finished(tag: Int, isUpload: Bool, code: Int)
        case temporaryError(tag: Int, isUpload: Bool, code: Int)
    }

    /// MEGAErrorType `API_EINCOMPLETE`: the transfer was cancelled (the client went away), not failed.
    static let eIncomplete = -13

    /// Tags of the uploads still running.
    private(set) var inFlightPutTags: Set<Int> = []

    var inFlightPuts: Int { inFlightPutTags.count }

    /// Applies one event. Returns the failure to surface, if the event is one.
    @discardableResult
    mutating func apply(_ event: Event) -> LuskoMegaWebDavTransferError? {
        switch event {
        case .started(let tag, let isUpload):
            if isUpload { inFlightPutTags.insert(tag) }
            return nil
        case .finished(let tag, let isUpload, let code):
            if isUpload { inFlightPutTags.remove(tag) }
            guard code != 0, code != Self.eIncomplete else { return nil }
            return LuskoMegaWebDavTransferError(error: LuskoMegaErrorMapper.map(code: code, context: .transfer),
                                                direction: isUpload ? .upload : .download)
        case .temporaryError(_, let isUpload, let code):
            // Mirrors `LuskoMegaSDKClient.transferTemporaryError`: only these end the attempt.
            let mapped = LuskoMegaErrorMapper.map(code: code, context: .transfer)
            switch mapped {
            case .overQuota, .accountBlocked, .sessionExpired:
                return LuskoMegaWebDavTransferError(error: mapped, direction: isUpload ? .upload : .download)
            default:
                return nil
            }
        }
    }
}

// MARK: - Bounded listing

/// The bounded PROPFIND listing (§10.7). Constants are measured, not guessed: see the comments.
enum LuskoMegaWebDavListing {
    /// The idle and overall deadline for one folder listing. Local listings of folders under the cap
    /// answer in about 0.01 s (M0b), so 20 s is generous and still short of a Finder hang.
    static let timeoutSeconds: TimeInterval = 20
    /// The SDK's streaming buffer cap (`DBG_HTTP_BUFFER_DEFAULT`, 2 MiB). Above it the SDK truncates
    /// the PROPFIND body and then sends nothing more (sdk-debug.log: "Truncating requested capacity").
    static let streamingCapBytes = 2_097_152
    /// A stalled body this long counts as the cap. It sits below the cap because the stall was measured
    /// at 2,097,035 bytes received of a 2,140,533-byte body.
    static let stalledTooLargeBytes = 2_000_000

    enum Outcome: Equatable, Sendable {
        case listed(entries: Int)
        /// The listing stalled past the cap. The folder is too large to list through the SDK server.
        case folderTooLarge
        /// The listing timed out before the cap could have been reached.
        case timedOut
        /// The server answered with a status other than 207 Multi-Status.
        case failed(status: Int)
        /// No status line arrived and the request did not time out (connection refused, reset).
        case transportError
    }

    /// What the transport saw. `status` is nil when no response line arrived.
    struct Probe: Equatable, Sendable {
        var status: Int?
        var bytesReceived: Int
        var entries: Int
        var timedOut: Bool
    }

    static func classify(_ probe: Probe) -> Outcome {
        if probe.timedOut {
            return probe.bytesReceived >= stalledTooLargeBytes ? .folderTooLarge : .timedOut
        }
        guard let status = probe.status else { return .transportError }
        // The listing guard (LuskoMegaListingGuard) answers 507 for a listing that stalled past the cap.
        if status == 507 { return .folderTooLarge }
        guard status == 207 else { return .failed(status: status) }
        return .listed(entries: probe.entries)
    }

    /// Number of `<…response>` opening tags in a Multi-Status body, one per listed child (plus the folder itself).
    static func countResponses(in body: Data) -> Int {
        guard let text = String(data: body, encoding: .utf8),
              let pattern = try? NSRegularExpression(pattern: "<(?:[A-Za-z][\\w.-]*:)?response[\\s/>]") else { return 0 }
        return pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}
