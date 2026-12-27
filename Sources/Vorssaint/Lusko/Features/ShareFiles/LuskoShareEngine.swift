// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share, stop sharing, expire, clean up. Every call BLOCKS its thread; the app calls it from a queue of its own
// (`Live/LuskoShareService.swift`), and the integration check drives it directly. TEST-LINKED.
//
// ORDER. A record is on disk before the first byte goes up. Whatever goes wrong after that - cancel, error,
// quit, crash - the record still names what to remove, and `processDue` removes it.

import Foundation

struct LuskoShareRequest: Sendable {
    var urls: [URL]
    /// For a share another app asked for: which files the person said yes to (`LuskoShareSource.make`).
    var identities: [LuskoShareIdentity]?
    var accountID: String
    var expiry: LuskoShareExpiry
    var zip: Bool
    var bucket: String?
    var strings = LuskoShareStrings.english
    /// A new share's id, when the caller wants to cancel it before it reports anything.
    var id: String?
}

struct LuskoShareOutcome: Equatable, Sendable {
    var record: LuskoShareRecord
    /// A short link was wanted and could not be made; `record.bestLink` is the full one.
    var shortLinkFailed: Bool
    /// Links and special files in what was dropped that are not in the shared copy.
    var leftOut = 0
}

enum LuskoShareStopResult: Equatable, Sendable {
    /// Link and copy are gone.
    case stopped
    /// Something is left; the record says what. `copyRemains` and `shortLinkRemains` are retried.
    case incomplete(shortLinkRemains: Bool, copyRemains: Bool, note: LuskoShareNote?)
    case notFound
}

final class LuskoShareEngine: @unchecked Sendable {   // mutable state is behind `lock`
    struct Environment {
        /// A ready rc transport, starting the helper if needed.
        var transport: () throws -> LuskoRcTransport
        var accounts: () -> [LuskoCloudAccount]
        var ledger: LuskoShareLedger
        /// Lusko's own folder for zips.
        var stagingDirectory: String
        var configuredLinkServer: () -> String? = { nil }
        /// The person's own switch. Off: no link is sent to a short-link service. Ones made before are still removed.
        var wantsShortLinks: () -> Bool = { true }
        var links = LuskoShareLinkClient()
        var now: () -> Date = Date.init
        var pollInterval: TimeInterval = 0.2
        /// How long a file may go without one byte moving before the server counts as not answering. rclone may
        /// read the whole file for its checksum first, so size adds to it.
        var startLimit: TimeInterval = 120
        /// The same once bytes have moved. Longer: they are counted as they are read into a chunk, so a slow
        /// line shows nothing while the chunk goes out.
        var stallLimit: TimeInterval = 600
    }

    static let retryInterval: TimeInterval = 600

    private let env: Environment
    private let lock = NSLock()
    private var busy: Set<String> = []
    private var cancelled: Set<String> = []
    private var shutDown = false

    init(_ environment: Environment) { env = environment }

    var ledger: LuskoShareLedger { env.ledger }

    // MARK: Share

    func share(_ request: LuskoShareRequest,
               progress: (_ id: String, _ sent: Int64, _ total: Int64) -> Void = { _, _, _ in })
        -> Result<LuskoShareOutcome, LuskoShareError> {
        let id = request.id ?? Self.newToken()
        guard LuskoSharePath.isToken(id), env.ledger.record(id) == nil, claim(id) else { return .failure(.failed) }
        let staging = URL(fileURLWithPath: env.stagingDirectory).appendingPathComponent(id, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: staging)   // Lusko's own copies; `id` is a checked token
            release(id)
        }
        do {
            return .success(try upload(request, id: id, staging: staging, progress: progress))
        } catch {
            let failure = isCancelled(id) ? .cancelled : LuskoShareError.from(error)
            // Quitting: the record stays as it is, and the next launch removes what went up.
            if !isShutDown, var record = env.ledger.record(id) {
                record.phase = .removing
                // A server that cannot be reached would hold the error back while the clean-up waits for it too.
                let later = failure == .network && !record.uploaded
                if later { record.recheckAt = env.now().timeIntervalSince1970 + Self.retryInterval }
                try? env.ledger.save(record)
                if !later { _ = remove(record) }
            }
            return .failure(failure)
        }
    }

    private func upload(_ request: LuskoShareRequest, id: String, staging: URL,
                        progress: (String, Int64, Int64) -> Void) throws -> LuskoShareOutcome {
        guard let account = shareable(request.accountID) else { throw LuskoShareError.noAccount }
        let bucket = account.type == .s3 ? request.bucket : nil
        if account.type == .s3, bucket.map(LuskoSharePath.isBucket) != true { throw LuskoShareError.chooseBucket }
        guard let folder = LuskoSharePath.folder(token: id, bucket: bucket) else { throw LuskoShareError.failed }
        let source = try LuskoShareSource.make(request.urls, identities: request.identities, zip: request.zip,
                                               provider: account.type, staging: staging, strings: request.strings, isCancelled: { self.isCancelled(id) })
        let files = try source.uploads.map { upload -> LuskoShareFile in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: upload.local.path),
                  let size = attributes[.size] as? Int64 ?? (attributes[.size] as? Int).map(Int64.init),
                  let modified = attributes[.modificationDate] as? Date else {
                throw LuskoShareError.unreadable(upload.local.lastPathComponent)
            }
            return LuskoShareFile(path: upload.path, size: size, modified: modified.timeIntervalSince1970)
        }
        let now = env.now()
        let expiry = request.expiry.allowed(for: account.type)
        var record = LuskoShareRecord(
            id: id, accountID: account.id, accountCreated: account.createdAt, provider: account.type.rawValue,
            bucket: bucket, name: source.name, isFolderLink: source.isFolderLink, linkTarget: source.linkTarget,
            files: files, phase: .uploading, createdAt: now.timeIntervalSince1970,
            expiresAt: expiry.date(from: now)?.timeIntervalSince1970)
        guard record.isValid else { throw LuskoShareError.failed }
        do { try env.ledger.save(record) } catch { throw LuskoShareError.ledger }

        let cloud = LuskoShareCloud(transport: try env.transport(), account: account, folder: folder)
        let group = Self.group(id)
        progress(id, 0, record.bytes)
        for upload in source.uploads {
            if isCancelled(id) { throw LuskoShareError.cancelled }
            let before = cloud.uploadedBytes(group: group)
            let grace = Double(record.bytes) / 50_000_000
            var moved = (bytes: before, at: env.now())
            let job = try cloud.startUpload(upload.local, to: upload.path, group: group)
            while true {
                if isCancelled(id) { throw LuskoShareError.cancelled }
                if let result = try cloud.jobResult(job) { try result.get(); break }
                let sent = cloud.uploadedBytes(group: group)
                if sent > moved.bytes { moved = (sent, env.now()) }
                let limit = (moved.bytes > before ? env.stallLimit : env.startLimit) + grace
                if env.now().timeIntervalSince(moved.at) > limit {
                    cloud.abandonUploads(group: group)
                    throw LuskoShareError.network
                }
                progress(id, min(sent, record.bytes), record.bytes)
                Thread.sleep(forTimeInterval: env.pollInterval)
            }
        }
        progress(id, record.bytes, record.bytes)

        // What the cloud holds now is what a later delete must still find.
        let entries = try cloud.list()
        record.files = try record.files.map { file in
            let found = entries.filter { $0.path == file.path && !$0.isDirectory }
            guard found.count == 1, let entry = found.first, entry.size == file.size else { throw LuskoShareError.failed }
            var file = file
            file.remoteID = entry.id
            file.remoteSize = entry.size
            file.hashes = entry.hashes.isEmpty ? nil : entry.hashes
            return file
        }
        record.uploaded = true
        try env.ledger.save(record)
        if isCancelled(id) { throw LuskoShareError.cancelled }

        try makeLink(&record, cloud: cloud)
        record.phase = .ready
        do { try env.ledger.save(record) } catch { throw LuskoShareError.ledger }

        var failed = false
        if let server = linkServer(record) {
            failed = !addShortLink(&record, server: server)
        }
        return LuskoShareOutcome(record: record, shortLinkFailed: failed, leftOut: source.leftOut)
    }

    private func makeLink(_ record: inout LuskoShareRecord, cloud: LuskoShareCloud) throws {
        var lifetime: TimeInterval?
        if record.provider == LuskoCloudProviderKind.s3.rawValue {
            let left = record.expiresAt.map { $0 - env.now().timeIntervalSince1970 } ?? LuskoSharePath.s3MaxLink
            lifetime = min(max(left, 1), LuskoSharePath.s3MaxLink)
        }
        do { record.link = try cloud.publicLink(record.linkTarget, expires: lifetime) }
        catch {
            let mapped = LuskoShareError.from(error)
            throw mapped == .failed || mapped == .denied ? .noLink : mapped
        }
        record.linkExpiresAt = lifetime.map { env.now().timeIntervalSince1970 + $0 }
    }

    private func linkServer(_ record: LuskoShareRecord) -> URL? {
        guard env.wantsShortLinks() else { return nil }
        return LuskoCloudProviderKind(rawValue: record.provider).flatMap {
            LuskoShareLinkService.server(provider: $0, configured: env.configuredLinkServer())
        }
    }

    private func addShortLink(_ record: inout LuskoShareRecord, server: URL) -> Bool {
        guard let link = record.link,
              let short = env.links.create(server: server, destination: link,
                                           expiresAt: record.expiresAt ?? record.linkExpiresAt) else { return false }
        record.shortLinks.append(short)
        do { try env.ledger.save(record) } catch {
            _ = env.links.delete(short)
            record.shortLinks.removeLast()
            return false
        }
        return true
    }

    // MARK: Later changes

    /// Whether "Get short link" has something to do.
    func canShorten(_ record: LuskoShareRecord) -> Bool {
        record.phase == .ready && record.shortLink == nil && linkServer(record) != nil
    }

    func makeShortLink(_ id: String) -> Result<LuskoShareRecord, LuskoShareError> {
        guard claim(id) else { return .failure(.failed) }
        defer { release(id) }
        guard var record = env.ledger.record(id), record.phase == .ready else { return .failure(.notFound) }
        if record.shortLink != nil { return .success(record) }
        guard let server = linkServer(record), addShortLink(&record, server: server) else {
            return .failure(.shortLinkUnavailable)
        }
        return .success(record)
    }

    /// Changes when a share ends. A shorter time keeps the link. A longer one needs a new link where the old one
    /// carries the old end (short links and S3 signed links); `linkChanged` says to copy it again.
    func setExpiry(_ id: String, _ expiry: LuskoShareExpiry)
        -> Result<(record: LuskoShareRecord, linkChanged: Bool), LuskoShareError> {
        guard claim(id) else { return .failure(.failed) }
        defer { release(id) }
        guard var record = env.ledger.record(id), record.phase == .ready else { return .failure(.notFound) }
        let before = record.bestLink
        let hadShortLink = record.shortLink != nil
        let kind = LuskoCloudProviderKind(rawValue: record.provider)
        record.expiresAt = (kind.map { expiry.allowed(for: $0) } ?? expiry).date(from: env.now())?.timeIntervalSince1970
        do {
            // A signed link carries its own end.
            if let ends = record.linkExpiresAt, record.expiresAt.map({ $0 > ends }) ?? true {
                guard let account = shareable(record.accountID), account.createdAt == record.accountCreated,
                      let folder = LuskoSharePath.folder(token: record.id, bucket: record.bucket) else {
                    return .failure(.noAccount)
                }
                try makeLink(&record, cloud: LuskoShareCloud(transport: try env.transport(), account: account,
                                                             folder: folder))
            }
            try env.ledger.save(record)
        } catch { return .failure(.from(error)) }
        // A short link that would end too early is left to do so, and Stop sharing still removes it. Without a new one
        // the full link is handed out.
        if hadShortLink, record.shortLink == nil, let server = linkServer(record) {
            _ = addShortLink(&record, server: server)
        }
        return .success((record, record.bestLink != before))
    }

    // MARK: Stop, expire, clean up

    /// Also cancels a share that is still uploading.
    func cancel(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        if busy.contains(id) { cancelled.insert(id) }
    }

    func stopSharing(_ id: String) -> LuskoShareStopResult {
        guard claim(id) else {
            cancel(id)
            return .incomplete(shortLinkRemains: false, copyRemains: true, note: nil)
        }
        defer { release(id) }
        guard var record = env.ledger.record(id) else { return .notFound }
        record.phase = .removing
        record.note = nil
        record.copyGone = false
        do { try env.ledger.save(record) } catch {
            return .incomplete(shortLinkRemains: !record.shortLinks.isEmpty, copyRemains: true, note: nil)
        }
        return remove(record)
    }

    /// Drops a record Lusko can do nothing more with. The cloud is not touched.
    func forget(_ id: String) {
        guard claim(id) else { return }
        defer { release(id) }
        if env.ledger.record(id)?.phase == .attention { try? env.ledger.remove(id) }
    }

    /// Expired shares, unfinished removals and interrupted uploads. Starts nothing when there are none.
    func processDue() {
        for candidate in env.ledger.records() {
            guard claim(candidate.id) else { continue }
            defer { release(candidate.id) }
            guard var record = env.ledger.record(candidate.id), isDue(record) else { continue }
            if record.phase == .attention {
                record.shortLinks.removeAll { env.links.delete($0) }
                try? env.ledger.save(record)
                continue
            }
            if record.phase != .removing {
                record.phase = .removing
                try? env.ledger.save(record)
            }
            _ = remove(record)
        }
    }

    private func isDue(_ record: LuskoShareRecord) -> Bool {
        let now = env.now().timeIntervalSince1970
        switch record.phase {
        case .uploading: return true            // not claimed by anyone here, so it was interrupted
        case .ready: return record.expiresAt.map { $0 <= now } ?? false
        case .removing: return record.recheckAt.map { $0 <= now } ?? true
        case .attention: return !record.shortLinks.isEmpty
        }
    }

    /// When to call `processDue` next; nil when nothing is waiting.
    func nextWake() -> Date? {
        let now = env.now().timeIntervalSince1970
        lock.lock(); let claimed = busy; lock.unlock()
        let times: [Double] = env.ledger.records().compactMap { record in
            if claimed.contains(record.id) { return nil }
            switch record.phase {
            case .uploading: return now + Self.retryInterval
            case .ready: return record.expiresAt.map { $0 > now ? $0 : now + Self.retryInterval }
            case .removing: return record.recheckAt.map { max($0, now + 1) } ?? now + Self.retryInterval
            case .attention: return record.shortLinks.isEmpty ? nil : now + Self.retryInterval
            }
        }
        return times.min().map { Date(timeIntervalSince1970: $0) }
    }

    /// Quitting: running uploads stop, and nothing starts the helper again. Their records stay for next launch.
    func shutdown() {
        lock.lock(); defer { lock.unlock() }
        shutDown = true
        cancelled.formUnion(busy)
    }

    private var isShutDown: Bool {
        lock.lock(); defer { lock.unlock() }
        return shutDown
    }

    /// The caller holds the claim on `record.id`, and `record.phase` is `.removing` on disk.
    private func remove(_ record: LuskoShareRecord) -> LuskoShareStopResult {
        var record = record
        record.shortLinks.removeAll { env.links.delete($0) }
        var retry = false
        if !record.copyGone {
            do {
                record.note = try removeCopy(&record)
                record.copyGone = record.note == nil
            } catch {
                retry = true
            }
        }
        let left = !record.shortLinks.isEmpty
        let done = record.copyGone && !left
        if done, !record.uploaded, record.recheckAt == nil {
            // A cancelled upload can still land at the provider a moment later: look once more.
            record.recheckAt = env.now().timeIntervalSince1970 + Self.retryInterval
            record.copyGone = false
            try? env.ledger.save(record)
        } else if done {
            try? env.ledger.remove(record.id)
        } else {
            record.phase = record.note == nil || retry ? .removing : .attention
            if record.recheckAt != nil { record.recheckAt = env.now().timeIntervalSince1970 + Self.retryInterval }
            try? env.ledger.save(record)
        }
        if done { return .stopped }
        return .incomplete(shortLinkRemains: left, copyRemains: !record.copyGone, note: record.note)
    }

    /// nil when the copy is gone. A note when something was deliberately left. Throws to be retried.
    private func removeCopy(_ record: inout LuskoShareRecord) throws -> LuskoShareNote? {
        guard let account = env.accounts().first(where: { $0.id == record.accountID }),
              account.createdAt == record.accountCreated, account.type.rawValue == record.provider else {
            return .accountGone
        }
        // The path comes from the token and bucket alone, and only for a record that still validates.
        guard record.isValid, let folder = LuskoSharePath.folder(token: record.id, bucket: record.bucket) else {
            return .changed
        }
        let cloud = LuskoShareCloud(transport: try env.transport(), account: account, folder: folder)
        try cloud.stopUploads(group: Self.group(record.id))
        let entries = try cloud.list()
        var kept = false, missing = false
        for (index, file) in record.files.enumerated() {
            switch LuskoShareGuard.verdict(file, in: entries) {
            case .delete:
                record.files[index].deleted = true
                try env.ledger.save(record)           // the intent first, so a retry knows why it is gone
                try cloud.deleteFile(file.path)
            case .keep: kept = true
            // Never seen in the cloud: not finding it is expected. Seen once: it went somewhere.
            case .missing: missing = missing || (record.uploaded && file.deleted != true)
            }
        }
        let after = try cloud.list()
        if kept { return .changed }
        if record.files.contains(where: { file in after.contains { $0.path == file.path } }) {
            throw LuskoShareError.failed
        }
        let others = after.contains { !$0.isDirectory }
        if !others {
            // A folder that will not go (someone added to it just now) is looked at again.
            let present = Set(after.filter(\.isDirectory).map(\.path))
            for folder in LuskoShareGuard.ownSubfolders(record.files) where present.contains(folder) {
                try cloud.removeEmptyFolder(folder)
            }
            try cloud.removeEmptyFolder("")
        }
        if missing { return .missing }
        if others && record.isFolderLink { return .otherFiles }
        return nil
    }

    // MARK: Bookkeeping

    private func shareable(_ accountID: String) -> LuskoCloudAccount? {
        env.accounts().first { $0.id == accountID && !$0.readOnly && LuskoSharePath.providers.contains($0.type) }
    }

    private func claim(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !shutDown && busy.insert(id).inserted
    }

    private func release(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        busy.remove(id)
        cancelled.remove(id)
    }

    private func isCancelled(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled.contains(id)
    }

    static func group(_ id: String) -> String { "lusko-share-" + id }

    static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}
