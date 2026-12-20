// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. Adapted from Dash (projects/dash/Dash/Core/Mega/MegaSDKSupport.swift
// @ 17e5ec3), same owner. Dash's `Synchronization.Mutex`/`Atomic` need macOS 15;
// Lusko targets 14, so this uses NSLock.
//
// TEST-LINKED and PURE: nothing here imports the MEGA SDK. It holds the pieces
// of the MEGA path that are worth unit-testing: the error vocabulary and its
// mapping from SDK codes (docs/lusko/WPG-SHOTTR.md §5.3.7), the exactly-once
// continuation wrapper, link validation, the transfer tag, and the gate that
// keeps an upload from starting before the SDK has re-queued its own
// persisted transfers.

import Foundation

// MARK: - Errors

/// Every way the MEGA path fails, as a named reason. There is no generic
/// "failed" for a known cause; `.server` is the honest remainder.
enum LuskoMegaError: Error, Equatable, Sendable {
    case sdkNotLinked
    case network
    case notSignedIn
    case sessionExpired
    case twoFactorRequired
    case wrongCode
    case wrongPassword
    case overQuota
    case accountBlocked
    case rateLimited
    case transient
    case folderGone
    case folderNotWritable
    case otherAccount
    case localFileMissing
    case cancelled
    case linkInvalid
    case server(code: Int)
}

/// What the failing call was doing: the same SDK code means different things in
/// different places (ENOENT on login is a wrong password, on upload a gone folder).
enum LuskoMegaCallContext: Sendable {
    case login          // loginWithEmail:password:
    case loginWithPIN   // multiFactorAuthLogin
    case resume         // fastLogin / fetchNodes
    case folder         // browse / create
    case upload         // transfers, attributes, export
    case transfer       // a transfer the SDK runs for the WebDAV server (download or upload)
}

enum LuskoMegaErrorMapper {
    /// Raw `MEGAErrorType` values (MEGAError.h), kept as literals so the table
    /// is testable without the SDK.
    static func map(code: Int, context: LuskoMegaCallContext) -> LuskoMegaError {
        switch code {
        case -26: return .twoFactorRequired                      // EMFAREQUIRED
        case -15: return .sessionExpired                         // ESID
        case -17, -29: return .overQuota                         // EOVERQUOTA, EPAYWALL
        case -16: return .accountBlocked                         // EBLOCKED
        case -3, -18: return .transient                          // EAGAIN, ETEMPUNAVAIL
        case -4, -6, -19: return .rateLimited                    // ERATELIMIT, ETOOMANY, ETOOMANYCONNECTIONS
        case -21: return .localFileMissing                       // EREAD
        case -9:                                                 // ENOENT
            switch context {
            case .login, .loginWithPIN: return .wrongPassword
            case .resume: return .sessionExpired
            case .folder, .upload, .transfer: return .folderGone
            }
        case -11:                                                // EACCESS
            switch context {
            case .login, .loginWithPIN: return .wrongPassword
            case .resume: return .sessionExpired
            case .folder, .upload, .transfer: return .folderNotWritable
            }
        case -2 where context == .login || context == .loginWithPIN:
            return .wrongPassword                                // EARGS: malformed email
        case -5 where context == .loginWithPIN:                  // EFAILED after a code: the code was wrong
            return .wrongCode
        case -5 where context == .login:                         // EFAILED without a code
            return .wrongPassword
        default:
            return .server(code: code)
        }
    }
}

// MARK: - Exactly-once resumption

/// Wraps a `CheckedContinuation` so it is resumed at most once, whatever the
/// SDK does (a listener firing twice, a finish racing a cancellation). Later
/// resumes are dropped and counted so a test can see them.
final class LuskoOneShot<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var dropped = 0

    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    var duplicateCount: Int {
        lock.lock(); defer { lock.unlock() }
        return dropped
    }

    /// True if this call resumed the continuation.
    @discardableResult
    func resume(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        let taken = continuation
        continuation = nil
        if taken == nil { dropped += 1 }
        lock.unlock()
        guard let taken else { return false }
        taken.resume(with: result)
        return true
    }
}

// MARK: - Links

enum LuskoMegaLink {
    /// A MEGA file link is `https://mega.nz/file/<handle>#<key>`: https, the
    /// mega.nz host, a file path, and a key. Anything else is not placed on the
    /// clipboard.
    static func isValidFileLink(_ text: String) -> Bool {
        guard let components = URLComponents(string: text),
              components.scheme == "https",
              components.host == "mega.nz",
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil else { return false }
        let path = components.path
        guard path.hasPrefix("/file/"), path.count > "/file/".count else { return false }
        let handle = path.dropFirst("/file/".count)
        guard handle.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return false }
        guard let key = components.fragment, !key.isEmpty,
              key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return false }
        return true
    }
}

// MARK: - Transfer tagging and the restore gate

enum LuskoMegaAppData {
    static let prefix = "mixer:"
    static func make(_ id: UUID) -> String { prefix + id.uuidString }
    static func parse(_ appData: String?) -> UUID? {
        guard let appData, appData.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(appData.dropFirst(prefix.count)))
    }
}

/// An upload must not start before the SDK has re-queued the transfers it
/// persisted in its base path: it does that when the node tree becomes current
/// (`EventNodesCurrent`), AFTER `fetchNodes` returns, and an upload started
/// earlier can be duplicated by one the SDK is about to resume (Dash measured
/// two copies on MEGA). When the gate opens, every resumed transfer tagged
/// `mixer:` is cancelled, not completed: Lusko's sends are interactive, and one
/// that finishes after a restart is not what anyone is waiting for.
final class LuskoMegaTransferGate: @unchecked Sendable {
    struct Resumed: Equatable, Sendable {
        var tag: Int
        var appData: String?
    }

    private let lock = NSLock()
    private var open = false
    private var waiters: [LuskoOneShot<Void>] = []

    var isOpen: Bool {
        lock.lock(); defer { lock.unlock() }
        return open
    }

    /// Tags to cancel: the unfinished transfers Lusko itself tagged.
    static func staleTags(in resumed: [Resumed]) -> [Int] {
        resumed.filter { LuskoMegaAppData.parse($0.appData) != nil }.map(\.tag)
    }

    /// `EventNodesCurrent` arrived. Returns the tags the caller must cancel.
    @discardableResult
    func nodesCurrent(resumed: [Resumed]) -> [Int] {
        let stale = Self.staleTags(in: resumed)
        lock.lock()
        open = true
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume(.success(())) }
        return stale
    }

    /// A new sign-in starts the wait again.
    func reset() {
        lock.lock(); open = false; lock.unlock()
    }

    /// A sign-out fails everyone still waiting.
    func fail(_ error: Error) {
        lock.lock()
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume(.failure(error)) }
    }

    /// Returns once the gate is open, or throws `.cancelled` when the task is
    /// cancelled while it waits (Cancel stays available during the long first
    /// wait). Never times out: starting early is what would create a duplicate.
    func waitUntilOpen() async throws {
        if isOpen { return }
        let cancelBox = CancelBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let shot = LuskoOneShot(continuation)
                cancelBox.set(shot)
                lock.lock()
                if open {
                    lock.unlock()
                    shot.resume(.success(()))
                } else {
                    waiters.append(shot)
                    lock.unlock()
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    private final class CancelBox: @unchecked Sendable {
        private let lock = NSLock()
        private var shot: LuskoOneShot<Void>?
        private var cancelled = false
        func set(_ value: LuskoOneShot<Void>) {
            lock.lock()
            shot = value
            let already = cancelled
            lock.unlock()
            if already { value.resume(.failure(LuskoMegaError.cancelled)) }
        }
        func cancel() {
            lock.lock()
            cancelled = true
            let value = shot
            lock.unlock()
            value?.resume(.failure(LuskoMegaError.cancelled))
        }
    }
}
