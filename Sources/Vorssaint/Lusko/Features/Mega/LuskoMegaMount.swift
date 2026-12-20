// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H/MEGA M3 and M4 (docs/lusko/WPH-MEGA-MOUNT.md §3.3, §3.4, §4). The seam between the Cloud
// Mount engine and the MEGA side of a MEGA mount, plus the pure rules around it.
//
//   * `LuskoMegaMountHosting`: what the engine needs from the MEGA SDK while a MEGA account is
//     mounted: sign-in resumed, the loopback WebDAV server started (on the RECORDED port after a
//     crash), a bounded listing probe, the in-flight PUT count, the session state, the quota state.
//     Every call BLOCKS and is made on the engine's queue, never on the main thread.
//   * `LuskoMegaRemote`: the rclone remote a MEGA mount uses. A plain `webdav` remote whose URL is
//     the SDK server's root link, plus `override.` timeouts. The URL carries the root handle, so it
//     travels over the rc socket only and is registered with `LuskoRedaction`.
//
// TEST-LINKED and PURE: nothing here imports the SDK. The live conformance is
// `CloudMount/Live/LuskoMegaMountHost.swift`; `LuskoFakeMegaMountHost` is the test one.

import Foundation

/// Why a MEGA mount could not be brought up, or is not healthy. Closed: each case is one status line.
enum LuskoMegaMountFailure: Error, Equatable, Sendable {
    /// No usable session: none stored, or MEGA answered -15 (ESID).
    case signedOut
    /// The SDK did not reach `EventNodesCurrent`, or the tree could not be loaded.
    case notReady
    /// The loopback server could not be started (port taken, build without the SDK).
    case serverUnavailable
}

/// The SDK's WebDAV server, as the mount needs to know it.
struct LuskoMegaServerHandle: Equatable, Sendable {
    /// The loopback port the SDK bound. Recorded in `state.json` before rclone is told about it.
    let port: Int
    /// The root URL in the form rclone dials (`LuskoMegaWebDavURL.rcloneURL`). Carries the root handle.
    let url: URL
}

enum LuskoMegaSessionState: Equatable, Sendable {
    case ok
    /// MEGA refused the session (-15). The mount stays up; the status becomes "signed out".
    case expired
    /// No client session at all (signed out in Capture+, or a failed resume).
    case signedOut
}

protocol LuskoMegaMountHosting: AnyObject {
    /// Resumes the stored session, waits for the node tree, and starts the loopback server on
    /// `preferredPort` when it is free (any port otherwise). A server that is already running is
    /// returned as it is. `account` is the normalised email.
    func startServer(account: String, preferredPort: Int?) -> Result<LuskoMegaServerHandle, LuskoMegaMountFailure>
    /// Stops the server. The SDK session stays signed in.
    func stopServer()
    /// The bound port while the server runs, nil otherwise.
    func serverPort() -> Int?
    /// One bounded PROPFIND of the folder at `url` (`LuskoMegaWebDavProbe`).
    func probe(_ url: URL) -> LuskoMegaWebDavListing.Outcome
    /// PUTs the SDK is still uploading for the server.
    func inFlightPuts() -> Int
    func sessionState(account: String) -> LuskoMegaSessionState
    /// True while a folder listing recently stalled past the SDK's cap (the listing guard answered 507).
    func listingTooLarge() -> Bool
    /// True while MEGA's transfer quota (or the account's storage quota) is what stops transfers.
    func transferQuotaReached() -> Bool
    /// After wake or a network change: ask the SDK to retry its pending connections.
    func retryConnections()
}

/// What the live host asks of the account client beyond `LuskoMegaClient`: the SDK's own view of the
/// session and a connection retry. `LuskoMegaSDKClient` conforms; the fake client does not need to.
protocol LuskoMegaSessionProbing: AnyObject {
    func sessionState() -> LuskoMegaSessionState
    func retryConnections()
}

// MARK: - The rclone remote

enum LuskoMegaRemote {
    /// `override.timeout` covers the whole wait for a PUT's 201, which the SDK sends only when its
    /// upload to MEGA has finished (§2.1), and Dash's 1 to 4 minute first-upload stall.
    static let timeout = "15m"
    static let connectTimeout = "5s"
    /// The doc's `--low-level-retries 2` (§3.4): a refused transfer is not retried in a hot loop.
    static let lowLevelRetries = "2"

    /// The rc `config/create` request for `remote`. `config/create` replaces the whole section
    /// (rclone `fs/config/config.go` `CreateRemote` deletes the old one), and `UpdateRemote` clears
    /// the Fs cache for the name, so every start rewrites the URL and the next `serve/start` sees it.
    static func configRequest(remote: String, url: URL) -> LuskoRcRequest {
        LuskoCloudSetupRC.create(name: remote, type: "webdav", parameters: parameters(url: url))
    }

    static func parameters(url: URL) -> [String: LuskoJSONValue] {
        [
            "url": .string(url.absoluteString),
            "vendor": .string("other"),
            "override.timeout": .string(timeout),
            "override.contimeout": .string(connectTimeout),
            "override.low_level_retries": .string(lowLevelRetries),
        ]
    }

    /// The strings to register with `LuskoRedaction` for a live URL: the URL itself and its path
    /// (which holds the root handle).
    static func redactionTokens(for url: URL) -> [String] {
        var tokens = [url.absoluteString]
        let path = url.path
        if path.count > 3 { tokens.append(path) }
        return tokens
    }
}

// MARK: - Failure mapping

extension LuskoMegaMountFailure {
    /// The mount failure a start problem becomes.
    var mountFailure: LuskoMountFailure {
        switch self {
        case .signedOut:         return .megaSignedOut
        case .notReady:          return .megaNotReady
        case .serverUnavailable: return .megaServerUnavailable
        }
    }
}

enum LuskoMegaListingVerdict: Equatable, Sendable {
    case ok
    case failure(LuskoMountFailure)

    /// What a bounded listing of the mount root means for the mount (§11.4).
    static func of(_ outcome: LuskoMegaWebDavListing.Outcome) -> LuskoMegaListingVerdict {
        switch outcome {
        case .listed:                          return .ok
        case .folderTooLarge:                  return .failure(.megaFolderTooLarge)
        case .timedOut:                        return .failure(.megaServerUnavailable)
        case .failed, .transportError:         return .failure(.megaServerUnavailable)
        }
    }
}
