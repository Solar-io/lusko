// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Uploads that keep failing. rclone retries a mounted file's upload for ever, doubling the wait each time, and
// `vfs/stats` goes on counting it as queued, so "Uploading 1" would stay up for good. The tries are in `vfs/queue`
// and the reason is only in the helper's log. TEST-LINKED; only `LuskoServerProbe` touches the network.
//
// NAMES. The queue and the log name files. They are matched here and go no further: what leaves this file is a
// count and a closed reason.

import Foundation
import Network

/// Why an upload fails, as far as Lusko can tell.
enum LuskoUploadFailureReason: String, Equatable, Sendable, CaseIterable {
    case network, certificate, signIn, permission, storageFull, busy, rejected

    static func classify(_ errorText: String) -> LuskoUploadFailureReason {
        // S3's refused key. Setup reads these as a failed check, so they are not in `loginReason`.
        if errorText.range(of: "InvalidAccessKeyId|SignatureDoesNotMatch", options: .regularExpression) != nil {
            return .signIn
        }
        let body = (try? JSONSerialization.data(withJSONObject: ["error": errorText])) ?? Data()
        let error = LuskoRcError.classify(status: 500, body: String(decoding: body, as: UTF8.self))
        switch error.loginReason {
        case .authExpired?, .badCredentials?, .loginFailed?: return .signIn
        case .certUntrusted?: return .certificate
        case .rateLimited?: return .busy
        case .network?: return .network
        case nil: break
        }
        switch error.code {
        case .quota: return .storageFull
        case .writeDenied: return .permission
        case .notFound, .remoteUnavailable: return .rejected
        }
    }

    var sentence: String {
        switch self {
        case .network:     return "The server cannot be reached."
        case .certificate: return "The server's certificate is not trusted."
        case .signIn:      return "The server refused the sign-in."
        case .permission:  return "The server does not allow writing there."
        case .storageFull: return "There is no room left."
        case .busy:        return "The server is limiting requests."
        case .rejected:    return "The server did not accept the upload."
        }
    }
}

struct LuskoCloudUploadFailure: Equatable, Sendable {
    var files: Int
    var reason: LuskoUploadFailureReason
}

/// Whether an account's server has been answering while its uploads run.
struct LuskoServerReach: Equatable {
    static let interval: TimeInterval = 5
    /// How long it must have gone unanswered before that is said, so a blip is not.
    static let downAfter: TimeInterval = 20

    var askedAt = Date.distantPast
    var isAsking = false
    var downSince: Date?
    var isDown = false

    mutating func record(answered: Bool, began: Date, now: Date) {
        isAsking = false
        downSince = answered ? nil : (downSince ?? began)
        isDown = downSince.map { now.timeIntervalSince($0) >= Self.downAfter } ?? false
    }
}

enum LuskoServerProbe {
    /// Connects and waits for the server to speak first, as an SSH server does: a refused port, a host that
    /// is not there and a server that has hung are all silent. Sends nothing. Blocks up to `timeout`.
    static func answers(host: String, port: Int, timeout: TimeInterval = 10) -> Bool {
        guard let port = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)) else { return false }
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let connection = NWConnection(host: NWEndpoint.Host(name), port: port, using: .tcp)
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var answered = false
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { data, _, _, _ in
                    lock.lock(); answered = !(data ?? Data()).isEmpty; lock.unlock()
                    done.signal()
                }
            // `.waiting` is where a refused connection lands.
            case .waiting, .failed: done.signal()
            default: break
            }
        }
        connection.start(queue: DispatchQueue.global(qos: .utility))
        _ = done.wait(timeout: .now() + timeout)
        connection.cancel()
        lock.lock(); defer { lock.unlock() }
        return answered
    }
}

/// One entry of rc `vfs/queue`.
struct LuskoUploadQueueItem: Equatable, Sendable {
    var id: Int
    var name: String
    /// Attempts started, the running one included.
    var tries: Int
    var uploading: Bool

    var failedAttempts: Int { max(0, tries - (uploading ? 1 : 0)) }
}

enum LuskoUploadQueue {
    /// One failed try can be a blip; the second is said out loud.
    static let failureThreshold = 2

    static func items(from reply: LuskoJSONValue) -> [LuskoUploadQueueItem] {
        (reply["queue"]?.arrayValue ?? []).compactMap { entry in
            guard let id = entry["id"]?.intValue else { return nil }
            return LuskoUploadQueueItem(id: id, name: entry["name"]?.stringValue ?? "",
                                        tries: entry["tries"]?.intValue ?? 0,
                                        uploading: entry["uploading"]?.boolValue ?? false)
        }
    }

    /// `retried` holds the tries an item had when the owner asked for another: it is quiet until that one fails too.
    static func failing(_ items: [LuskoUploadQueueItem], retried: [Int: Int]) -> [LuskoUploadQueueItem] {
        items.filter { $0.failedAttempts >= failureThreshold && $0.failedAttempts > (retried[$0.id] ?? 0) }
    }

    /// The error of the newest "failed to upload" line for `name` in the helper's log.
    static func lastError(for name: String, in log: String) -> String {
        let marker = "ERROR : \(name): vfs cache: failed to upload"
        guard let line = log.split(whereSeparator: \.isNewline).last(where: { $0.contains(marker) }),
              let start = line.range(of: marker) else { return "" }
        // "try #2, will retry in 4s: <error>"
        let rest = line[start.upperBound...]
        return rest.range(of: ": ").map { String(rest[$0.upperBound...]) } ?? ""
    }

    /// The end of the helper's log.
    static func tail(of path: String, bytes: UInt64 = 65_536) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > bytes ? end - bytes : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
