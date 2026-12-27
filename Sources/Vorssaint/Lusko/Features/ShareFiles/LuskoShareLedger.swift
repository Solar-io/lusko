// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The record of everything Share Files uploaded. It is written BEFORE an upload starts, and it is the only thing
// that lets Lusko delete from a cloud. TEST-LINKED.
//
// IT HOLDS NO CLOUD PATH. A record names a random folder token, a bucket and file names; the path is built by
// `LuskoSharePath`, always inside "Lusko Shared/<token>". A record that fails validation is kept verbatim in the
// file and is never acted on, so a damaged or edited file cannot point a delete anywhere else.

import Foundation

enum LuskoSharePhase: String, Codable, Sendable {
    /// The upload is running, or was interrupted.
    case uploading
    case ready
    /// Being removed; retried until done.
    case removing
    /// Removal ended with something left in the cloud (`note`). Not retried by itself.
    case attention
}

enum LuskoShareNote: String, Codable, Sendable {
    case changed, missing, otherFiles, accountGone
}

/// One file Lusko uploaded: what it was locally, and what the cloud said after the upload.
struct LuskoShareFile: Codable, Equatable, Sendable {
    /// Relative to the share folder.
    var path: String
    var size: Int64
    /// Unix seconds; rclone carries it to the cloud.
    var modified: Double
    var remoteID: String?
    var remoteSize: Int64?
    var hashes: [String: String]?
    /// Lusko has asked the cloud to delete it, so not finding it later is expected.
    var deleted: Bool?
}

struct LuskoShortLink: Codable, Equatable, Sendable {
    var url: String
    var code: String
    var deleteKey: String
    var server: String
    /// When the service drops it; nil for never.
    var expiresAt: Double?
}

struct LuskoShareRecord: Codable, Equatable, Sendable, Identifiable {
    /// 32 hex characters; also the name of the share's folder.
    var id: String
    var accountID: String
    /// The account's creation time, so a later account reusing the id is not mistaken for it.
    var accountCreated: String
    var provider: String
    var bucket: String?
    var name: String
    var isFolderLink: Bool
    /// What the link points at, relative to the share folder; "" is the folder itself.
    var linkTarget: String
    var files: [LuskoShareFile]
    var phase: LuskoSharePhase
    var createdAt: Double
    var expiresAt: Double?
    /// The upload finished and every file was seen in the cloud.
    var uploaded = false
    var link: String?
    /// S3 only: when the signed link stops working.
    var linkExpiresAt: Double?
    /// Newest last. Older ones are kept so Stop sharing can remove them too.
    var shortLinks: [LuskoShortLink] = []
    var copyGone = false
    var note: LuskoShareNote?
    /// An interrupted upload is looked at once more at this time before it is forgotten.
    var recheckAt: Double?

    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    /// The short link to hand out: the newest, unless it ends before the share does.
    var shortLink: LuskoShortLink? {
        guard let last = shortLinks.last else { return nil }
        guard let ends = last.expiresAt else { return last }
        guard let needed = expiresAt ?? linkExpiresAt, ends >= needed.rounded(.down) else { return nil }
        return last
    }
    /// What "Copy link" copies.
    var bestLink: String? { shortLink?.url ?? link }

    var isValid: Bool {
        guard LuskoSharePath.isToken(id), LuskoCloudAccount.isValidID(accountID),
              let kind = LuskoCloudProviderKind(rawValue: provider), LuskoSharePath.providers.contains(kind),
              kind == .s3 ? bucket.map(LuskoSharePath.isBucket) == true : bucket == nil,
              !files.isEmpty, files.allSatisfy({ LuskoSharePath.isRelative($0.path) }),
              Set(files.map(\.path)).count == files.count,
              linkTarget.isEmpty || LuskoSharePath.isRelative(linkTarget),
              shortLinks.allSatisfy({ LuskoSharePath.isCode($0.code)
                  && URL(string: $0.server).map(LuskoShareLinkService.isUsableServer) == true })
        else { return false }
        return true
    }
}

/// `share-ledger.json`, mode 0600, rewritten atomically. Thread-safe.
final class LuskoShareLedger {
    enum Failure: Error { case newerVersion, unwritable }
    static let version = 1

    let path: String
    private let lock = NSLock()

    /// Tells the person when the file could not be read; the app shows and logs the sentence.
    private let notice: @Sendable (String) -> Void
    private var toldUnreadable = false

    init(path: String, notice: @escaping @Sendable (String) -> Void = { _ in }) {
        self.path = path
        self.notice = notice
    }

    var exists: Bool { FileManager.default.fileExists(atPath: path) }

    /// The records Lusko may act on. Reading creates and changes nothing.
    func records() -> [LuskoShareRecord] {
        lock.lock(); defer { lock.unlock() }
        return load()?.records ?? []
    }

    func record(_ id: String) -> LuskoShareRecord? { records().first { $0.id == id } }

    /// Adds or replaces one record. Throws rather than pretend it was written.
    func save(_ record: LuskoShareRecord) throws {
        try change { records, _ in
            if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record }
            else { records.append(record) }
        }
    }

    func remove(_ id: String) throws {
        try change { records, _ in records.removeAll { $0.id == id } }
    }

    private struct Contents {
        var records: [LuskoShareRecord] = []
        /// Entries this build cannot use, kept as they were.
        var raw: [Any] = []
    }

    /// nil when the file must not be rewritten: from a newer Lusko, or there and unreadable.
    private func load() -> Contents? {
        guard let data = FileManager.default.contents(atPath: path) else {
            return FileManager.default.fileExists(atPath: path) ? nil : Contents()
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["version"] as? Int, let shares = object["shares"] as? [Any] else {
            // Unreadable as a whole: set it aside, never overwrite it.
            let aside = path + ".damaged-" + String(Int(Date().timeIntervalSince1970))
            if (try? FileManager.default.moveItem(atPath: path, toPath: aside)) != nil {
                notice("The list of shared links could not be read. It was set aside as \((aside as NSString).lastPathComponent).")
                return Contents()
            }
            if !toldUnreadable { notice("The list of shared links could not be read. New links cannot be saved.") }
            toldUnreadable = true
            return nil
        }
        guard version <= Self.version else { return nil }
        var contents = Contents()
        var seen: Set<String> = []
        for entry in shares {
            guard JSONSerialization.isValidJSONObject(entry),
                  let bytes = try? JSONSerialization.data(withJSONObject: entry),
                  let record = try? JSONDecoder().decode(LuskoShareRecord.self, from: bytes),
                  record.isValid, seen.insert(record.id).inserted else {
                contents.raw.append(entry)
                continue
            }
            contents.records.append(record)
        }
        return contents
    }

    private func change(_ body: (inout [LuskoShareRecord], Int) -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard var contents = load() else { throw Failure.newerVersion }
        body(&contents.records, Self.version)
        do {
            let encoded = try contents.records.map {
                try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
            }
            let data = try JSONSerialization.data(
                withJSONObject: ["version": Self.version, "shares": encoded + contents.raw],
                options: [.prettyPrinted, .sortedKeys])
            let directory = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let temporary = path + ".new"
            guard FileManager.default.createFile(atPath: temporary, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else { throw Failure.unwritable }
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: temporary))
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard rename(temporary, path) == 0 else { throw Failure.unwritable }
        } catch {
            throw Failure.unwritable
        }
    }
}
