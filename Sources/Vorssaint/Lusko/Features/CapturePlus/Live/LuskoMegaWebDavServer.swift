// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2 (docs/lusko/WPH-MEGA-MOUNT.md §3.3, §4). The live `LuskoMegaWebDavServing`: the SDK's
// own httpServer, started on loopback, with the root link read through
// `Tools/mega-webdav/MEGASdk+LuskoWebDav.mm`.
//
// APP-ONLY and compiled ONLY when the SDK is linked (`-D LUSKO_MEGA_SDK`).
//
// Facts this file relies on (SDK v10.20.0, commit 1e3d0604; read from the source, see §11.2):
//   * `httpServerAddListener` is an empty function. The server's own transfer delegate never fires,
//     so transfer events come from the account client's global transfer delegate instead.
//   * The server's PUT uses the transfer's own listener and no appData, so untagged transfers are
//     the server's work. `LuskoMegaSDKClient` forwards them here.
//   * The server binds `[::1]` even with `localOnly`. The link it returns names `[::1]`, which
//     `LuskoMegaWebDavURL.rcloneURL` rewrites to `localhost` for rclone.
//
// Nothing here logs the link or the port. The M3 mount registers the URL with `LuskoRedaction`.

#if LUSKO_MEGA_SDK
import Foundation
import MEGASdk

final class LuskoMegaSDKWebDavServer: LuskoMegaWebDavServing, @unchecked Sendable {
    private let sdk: MEGASdk
    private let lock = NSLock()
    private var tally = LuskoMegaWebDavTally()
    private var boundPort: UInt16?
    private let errorStream: AsyncStream<LuskoMegaWebDavTransferError>
    private let errorContinuation: AsyncStream<LuskoMegaWebDavTransferError>.Continuation

    init(sdk: MEGASdk) {
        self.sdk = sdk
        (errorStream, errorContinuation) = AsyncStream.makeStream(of: LuskoMegaWebDavTransferError.self)
    }

    var transferErrors: AsyncStream<LuskoMegaWebDavTransferError> { errorStream }

    /// Starts the server on loopback. `port` 0 lets the OS choose. The port is read back from the
    /// root link, which carries it. A running server is returned as it is.
    func start(port requested: UInt16) async throws -> UInt16 {
        if let running = currentPort() { return running }
        // Serves only the links Lusko created (the root link, below), never an arbitrary handle.
        sdk.httpServerSetRestrictedMode(HTTPServer.allowCreatedLocalLinks.rawValue)
        sdk.httpServerEnableFileServer(true)
        sdk.httpServerEnableFolderServer(true)
        sdk.httpServerEnableSubtitlesSupport(false)
        guard sdk.httpServerStart(true, port: Int(requested)) else { throw LuskoMegaError.network }
        guard let link = sdk.luskoWebDavRootLink(),
              let bound = LuskoMegaWebDavURL.port(fromSDKLink: link) else {
            sdk.httpServerStop()
            throw LuskoMegaError.server(code: -1)
        }
        setPort(bound)
        return bound
    }

    func rootURL() async -> URL? {
        guard let port = currentPort(), let link = sdk.luskoWebDavRootLink() else { return nil }
        return LuskoMegaWebDavURL.rcloneURL(fromSDKLink: link, port: port)
    }

    func stop() async {
        sdk.httpServerStop()
        locked { boundPort = nil; tally = LuskoMegaWebDavTally() }
    }

    func inFlightPuts() async -> Int {
        locked { tally.inFlightPuts }
    }

    // Synchronous helpers: NSLock is not taken directly in the async entry points.

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func setPort(_ port: UInt16?) {
        locked { boundPort = port }
    }

    /// Called by the account client's transfer delegate for every untagged transfer.
    func receive(_ event: LuskoMegaWebDavTally.Event) {
        let surfaced: LuskoMegaWebDavTransferError? = {
            lock.lock(); defer { lock.unlock() }
            return tally.apply(event)
        }()
        if let surfaced { errorContinuation.yield(surfaced) }
    }

    private func currentPort() -> UInt16? {
        lock.lock(); defer { lock.unlock() }
        return boundPort
    }
}
#endif
