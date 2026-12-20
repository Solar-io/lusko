// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One upload attempt, handled per the CONTRACT.md response table, and the offline outbox.
// The request is signed here, at send time, so a report that waited in the queue still passes.

import Foundation

struct ReportUploadConfig {
    var endpoint: URL
    var app: String
    /// 64 hex characters. A scanner filter, not a secret (it ships in every build); injected at build time to keep it out of the source tree.
    var signingKeyHex: String
}

enum ReportSendResult: Equatable {
    /// 201 (new number) or 200 (identical body already stored): show the ID, drop it from the queue.
    case sent(id: String, duplicate: Bool)
    /// 400/413 (cannot succeed) or a second 401 (final).
    case rejected(status: Int, reason: Reason, message: String)
    /// 429, 5xx, no answer: keep it queued and try later.
    case retry(status: Int?, retryAfter: TimeInterval?, message: String)

    enum Reason: String, Equatable { case malformed, tooLarge, unauthorized }
}

/// The network, injectable. The request carries no body; the body is passed separately (URLSession.upload).
typealias ReportTransport = (URLRequest, Data) async throws -> (Data, HTTPURLResponse)

enum ReportUploader {
    static let urlSessionTransport: ReportTransport = { request, body in
        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private static let unauthorized = ReportSendResult.rejected(
        status: 401, reason: .unauthorized,
        message: "The report server did not accept this build's credentials. The report is kept so you can try again after updating.")

    static func send(_ cfg: ReportUploadConfig, envelope: Data,
                     transport: ReportTransport = urlSessionTransport,
                     now: () -> Date = Date.init) async -> ReportSendResult {
        var timestamp = Int(now().timeIntervalSince1970)
        for attempt in 0..<2 {
            guard let signature = ReportSignature.sign(signingKeyHex: cfg.signingKeyHex, app: cfg.app, timestamp: timestamp, body: envelope) else {
                return .rejected(status: 0, reason: .unauthorized, message: "This build's report signing key is not valid.")
            }
            var request = URLRequest(url: cfg.endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.setValue(cfg.app, forHTTPHeaderField: "X-Report-App")
            request.setValue(String(timestamp), forHTTPHeaderField: "X-Report-Timestamp")
            request.setValue(signature, forHTTPHeaderField: "X-Report-Signature")
            let data: Data, http: HTTPURLResponse
            do {
                (data, http) = try await transport(request, envelope)
            } catch {
                return .retry(status: nil, retryAfter: nil, message: error.localizedDescription)
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            switch http.statusCode {
            case 200, 201:
                if let id = body["id"] as? String, !id.isEmpty { return .sent(id: id, duplicate: http.statusCode == 200) }
                return .retry(status: http.statusCode, retryAfter: nil, message: "The server accepted the report but sent no ID.")
            case 401:
                // Retry once with the server's clock; a second 401 (or no serverTime) is final.
                if attempt == 0, let t = body["serverTime"] as? NSNumber, t.doubleValue.isFinite {
                    timestamp = Int(t.doubleValue)
                    continue
                }
                return unauthorized
            case 400:
                return .rejected(status: 400, reason: .malformed, message: "The report server could not read this report.")
            case 413:
                return .rejected(status: 413, reason: .tooLarge, message: "This report is too large to send. Try without the screenshot.")
            default:
                let after = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "")
                return .retry(status: http.statusCode, retryAfter: after.flatMap { $0 > 0 ? $0 : nil },
                              message: http.statusCode == 429 ? "Too many reports right now." : "The report server is not available (\(http.statusCode)).")
            }
        }
        return unauthorized
    }
}

struct ReportQueuedMeta: Codable, Equatable {
    enum State: String, Codable { case queued, rejected }
    var id: String
    var createdAt: Double // ms since 1970
    var bytes: Int
    var state: State
    var attempts: Int
    /// ms since 1970; do not auto-send before this.
    var notBefore: Double
    var lastError: String?
}

struct ReportFlushOutcome: Equatable {
    var sent: [String] = []
    var dropped: [String] = []
    var waiting = 0
}

enum ReportOutboxError: Error, Equatable { case full }

/// Sealed envelopes waiting for the network, one `<id>.bin` + `<id>.json` pair per report. Ciphertext only.
final class ReportOutbox {
    static let maxQueued = 10

    private let directory: URL
    private let now: () -> Date
    private let fm = FileManager.default
    private let lock = NSLock()

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
    }

    static func backoff(attempts: Int) -> TimeInterval { min(3600, 30 * pow(2, Double(min(attempts, 7)))) }

    private var nowMs: Double { (now().timeIntervalSince1970 * 1000).rounded() }

    private func metaURL(_ id: String) -> URL { directory.appendingPathComponent("\(id).json") }
    private func binURL(_ id: String) -> URL { directory.appendingPathComponent("\(id).bin") }

    private func ensureDirectory() throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func write(_ meta: ReportQueuedMeta, bytes: Data?) throws {
        try ensureDirectory()
        if let bytes { try bytes.write(to: binURL(meta.id), options: .atomic) }
        try JSONEncoder().encode(meta).write(to: metaURL(meta.id), options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: binURL(meta.id).path)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metaURL(meta.id).path)
    }

    func list() -> [ReportQueuedMeta] {
        lock.lock(); defer { lock.unlock() }
        return listLocked()
    }

    private func listLocked() -> [ReportQueuedMeta] {
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            (try? Data(contentsOf: directory.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(ReportQueuedMeta.self, from: $0) }
        }.sorted { $0.createdAt < $1.createdAt }
    }

    @discardableResult
    func enqueue(_ envelope: Data, lastError: String? = nil, retryAfter: TimeInterval? = nil) throws -> ReportQueuedMeta {
        lock.lock(); defer { lock.unlock() }
        guard listLocked().count < Self.maxQueued else { throw ReportOutboxError.full }
        let t = nowMs
        let id = "q-\(Int(t))-\(UUID().uuidString.prefix(6).lowercased())"
        let meta = ReportQueuedMeta(id: id, createdAt: t, bytes: envelope.count, state: .queued, attempts: 1,
                                    notBefore: t + (retryAfter ?? Self.backoff(attempts: 0)) * 1000, lastError: lastError)
        try write(meta, bytes: envelope)
        return meta
    }

    /// Keeps a report on disk but out of automatic flushes (the credentials were refused).
    func markRejected(_ id: String, message: String) {
        lock.lock(); defer { lock.unlock() }
        guard var meta = listLocked().first(where: { $0.id == id }) else { return }
        meta.state = .rejected
        meta.lastError = message
        try? write(meta, bytes: nil)
    }

    func discard(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        try? fm.removeItem(at: binURL(id))
        try? fm.removeItem(at: metaURL(id))
    }

    private func apply(_ meta: ReportQueuedMeta, _ result: ReportSendResult) {
        var m = meta
        switch result {
        case .sent:
            discardLocked(meta.id)
        case .rejected(_, let reason, let message):
            if reason == .unauthorized {
                m.state = .rejected; m.attempts += 1; m.lastError = message
                try? write(m, bytes: nil)
            } else {
                discardLocked(meta.id)
            }
        case .retry(_, let after, let message):
            m.state = .queued; m.attempts += 1; m.lastError = message
            m.notBefore = nowMs + (after ?? Self.backoff(attempts: m.attempts)) * 1000
            try? write(m, bytes: nil)
        }
    }

    private func applyLocked(_ meta: ReportQueuedMeta, _ result: ReportSendResult) {
        lock.lock(); defer { lock.unlock() }
        apply(meta, result)
    }

    private func discardLocked(_ id: String) {
        try? fm.removeItem(at: binURL(id))
        try? fm.removeItem(at: metaURL(id))
    }

    /// Sends every queued report that is due. Stops at the first retryable failure, so a down host is not hammered.
    func flush(force: Bool = false, send: (Data) async -> ReportSendResult) async -> ReportFlushOutcome {
        var out = ReportFlushOutcome()
        for meta in list() where meta.state == .queued && (force || meta.notBefore <= nowMs) {
            guard let bytes = try? Data(contentsOf: binURL(meta.id)) else { discard(meta.id); continue }
            let result = await send(bytes)
            applyLocked(meta, result)
            switch result {
            case .sent(let id, _): out.sent.append(id)
            case .rejected(_, let reason, _) where reason != .unauthorized: out.dropped.append(meta.id)
            case .retry: out.waiting = list().count; return out
            default: break
            }
        }
        out.waiting = list().count
        return out
    }
}
