// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. The seam between Lusko's MEGA logic and the MEGA SDK
// (docs/lusko/WPG-SHOTTR.md §5.3.2). Shape adapted from Dash's `MegaClient`
// (projects/dash/Dash/Core/Mega @ 17e5ec3), same owner, cut down to what a
// foreground screenshot send needs.
//
// TEST-LINKED and PURE. Three conformances:
//   * `LuskoMegaSDKClient`        (Live/, only when `LUSKO_MEGA_SDK` is defined)
//   * `LuskoFakeMegaClient`       (tests)
//   * `LuskoUnavailableMegaClient` (a build without the SDK: every call answers
//     `.sdkNotLinked`, and nothing pretends to upload)

import Foundation

struct LuskoMegaSession: Equatable, Sendable {
    /// `dumpSession()`. The only credential-like value Lusko ever stores.
    var token: String
    var email: String
}

struct LuskoMegaFolder: Equatable, Sendable {
    var handle: UInt64
    var name: String
    var path: String
}

struct LuskoMegaUploadRequest: Sendable {
    var id: UUID
    var localFile: URL
    var fileName: String
    var parent: UInt64
    var thumbnail: URL?
    var preview: URL?
}

struct LuskoMegaUploadResult: Equatable, Sendable {
    var node: UInt64
}

protocol LuskoMegaClient: AnyObject, Sendable {
    /// `pin` nil = the first attempt; `.twoFactorRequired` asks for a code.
    func login(email: String, password: String, pin: String?) async throws -> LuskoMegaSession
    /// `fastLogin` + `fetchNodes` with a stored session.
    func resume(sessionToken: String) async throws -> LuskoMegaSession
    /// Invalidates the session when online, else just forgets it locally. Never throws.
    func logout() async
    /// The signed-in account, nil when signed out.
    func accountEmail() async -> String?

    func rootFolder() async throws -> LuskoMegaFolder
    func childFolders(of parent: UInt64) async throws -> [LuskoMegaFolder]
    func folder(handle: UInt64) async throws -> LuskoMegaFolder?
    func folder(path: String) async throws -> LuskoMegaFolder?
    func createFolder(named name: String, in parent: UInt64) async throws -> LuskoMegaFolder
    func fileExists(named name: String, in parent: UInt64) async throws -> Bool

    /// Returns once the SDK has re-queued its own persisted transfers
    /// (`EventNodesCurrent`). Throws `.cancelled` on Task cancellation.
    /// Uploading waits for this too; the flow calls it first, under a watchdog,
    /// so the UI can say what is going on if it is slow.
    func waitUntilReady() async throws

    /// Waits for the SDK to be ready (including `EventNodesCurrent`), uploads,
    /// attaches thumbnails if given. Task cancellation fires the SDK cancel
    /// token and throws `.cancelled`. `progress` is a fraction 0...1.
    func upload(_ request: LuskoMegaUploadRequest,
                progress: @escaping @Sendable (Double) -> Void) async throws -> LuskoMegaUploadResult
    /// Public link for a node, as the SDK returns it (validated by the caller).
    func exportLink(node: UInt64) async throws -> String
}

/// A build without the SDK. Every call answers `.sdkNotLinked`.
final class LuskoUnavailableMegaClient: LuskoMegaClient {
    func login(email: String, password: String, pin: String?) async throws -> LuskoMegaSession { throw LuskoMegaError.sdkNotLinked }
    func resume(sessionToken: String) async throws -> LuskoMegaSession { throw LuskoMegaError.sdkNotLinked }
    func logout() async {}
    func accountEmail() async -> String? { nil }
    func waitUntilReady() async throws { throw LuskoMegaError.sdkNotLinked }
    func rootFolder() async throws -> LuskoMegaFolder { throw LuskoMegaError.sdkNotLinked }
    func childFolders(of parent: UInt64) async throws -> [LuskoMegaFolder] { throw LuskoMegaError.sdkNotLinked }
    func folder(handle: UInt64) async throws -> LuskoMegaFolder? { throw LuskoMegaError.sdkNotLinked }
    func folder(path: String) async throws -> LuskoMegaFolder? { throw LuskoMegaError.sdkNotLinked }
    func createFolder(named name: String, in parent: UInt64) async throws -> LuskoMegaFolder { throw LuskoMegaError.sdkNotLinked }
    func fileExists(named name: String, in parent: UInt64) async throws -> Bool { throw LuskoMegaError.sdkNotLinked }
    func upload(_ request: LuskoMegaUploadRequest,
                progress: @escaping @Sendable (Double) -> Void) async throws -> LuskoMegaUploadResult { throw LuskoMegaError.sdkNotLinked }
    func exportLink(node: UInt64) async throws -> String { throw LuskoMegaError.sdkNotLinked }
}

enum LuskoMegaClientFactory {
    /// True when this build links the MEGA SDK.
    static var sdkLinked: Bool {
        #if LUSKO_MEGA_SDK
        return true
        #else
        return false
        #endif
    }

    /// The live client when the SDK is linked, else the unavailable one.
    /// `basePath` is the SDK's node-cache directory.
    static func make(basePath: URL, userAgent: String) -> LuskoMegaClient {
        #if LUSKO_MEGA_SDK
        return LuskoMegaSDKClient(basePath: basePath, userAgent: userAgent)
        #else
        return LuskoUnavailableMegaClient()
        #endif
    }
}
