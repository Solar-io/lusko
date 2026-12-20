// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H M2. An in-memory `LuskoMegaWebDavServing` for the tests. It answers like the live server
// does: the SDK's `[::1]` link comes back as the `localhost` form rclone dials, the port is the one
// asked for (or an OS-style pick when 0), and a port in `portInUse` cannot be bound.
//
// TEST-LINKED. The mount sequence (M3) and the recovery rules (M4) are tested against this.

import Foundation

final class LuskoFakeMegaWebDavServer: LuskoMegaWebDavServing, @unchecked Sendable {
    /// Port the fake pretends the OS picks when `start(port: 0)` is called.
    static let osAssignedPort: UInt16 = 49_152

    private let lock = NSLock()
    private let errorStream: AsyncStream<LuskoMegaWebDavTransferError>
    private let errorContinuation: AsyncStream<LuskoMegaWebDavTransferError>.Continuation

    // Configuration (set before use).
    /// When set, `start` fails with this error (for example `.sdkNotLinked`).
    var startError: LuskoMegaError?
    /// A port that is taken: asking for it fails with `.network`.
    var portInUse: UInt16?
    var inFlightPutCount = 0

    // Observations.
    private(set) var startCalls: [UInt16] = []
    private(set) var stopCalls = 0
    private(set) var boundPort: UInt16?

    init() {
        (errorStream, errorContinuation) = AsyncStream.makeStream(of: LuskoMegaWebDavTransferError.self)
    }

    var transferErrors: AsyncStream<LuskoMegaWebDavTransferError> { errorStream }

    /// Test hook: an SDK transfer failure arrives.
    func emit(_ error: LuskoMegaWebDavTransferError) {
        errorContinuation.yield(error)
    }

    func start(port requested: UInt16) async throws -> UInt16 {
        try startSynchronously(port: requested)
    }

    func rootURL() async -> URL? {
        rootSynchronously()
    }

    func stop() async {
        stopSynchronously()
    }

    func inFlightPuts() async -> Int {
        locked { inFlightPutCount }
    }

    // Synchronous bodies: NSLock is not used directly in an async context.

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    private func startSynchronously(port requested: UInt16) throws -> UInt16 {
        try locked {
            startCalls.append(requested)
            if let startError { throw startError }
            if let boundPort { return boundPort }
            if requested != 0, requested == portInUse { throw LuskoMegaError.network }
            let bound = requested == 0 ? Self.osAssignedPort : requested
            boundPort = bound
            return bound
        }
    }

    private func rootSynchronously() -> URL? {
        locked {
            guard let port = boundPort else { return nil }
            return LuskoMegaWebDavURL.rcloneURL(fromSDKLink: "http://[::1]:\(port)/FAKE-ROOT-HANDLE", port: port)
        }
    }

    private func stopSynchronously() {
        locked {
            stopCalls += 1
            boundPort = nil
        }
    }
}
