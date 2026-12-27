// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The rc calls Share Files makes, for one share folder. Nothing here can purge or delete a folder with its
// contents: there is `deletefile` for one file and `rmdir`, which the provider refuses when not empty.
// TEST-LINKED.

import Foundation

enum LuskoShareError: Error, Equatable, Sendable {
    case noAccount, chooseBucket, nothingToShare, unreadable(String), tooManyFiles, changedWhileAsking, ledger, helper
    case signIn, network, storageFull, busy, denied, refused, noLink, failed, cancelled, notFound, shortLinkUnavailable

    /// The case alone, for the log: `unreadable` carries a file name.
    var logName: String {
        if case .unreadable = self { return "unreadable" }
        return String(describing: self)
    }

    static func from(_ error: Error) -> LuskoShareError {
        if let share = error as? LuskoShareError { return share }
        if error is LuskoShareLedger.Failure { return .ledger }
        guard let rc = error as? LuskoRcError else { return .failed }
        switch rc.loginReason {
        case .authExpired, .badCredentials, .loginFailed: return .signIn
        case .rateLimited: return .busy
        case .network, .certUntrusted: return .network
        case nil: break
        }
        switch rc.code {
        case .quota: return .storageFull
        case .writeDenied: return .denied
        case .notFound, .remoteUnavailable: return .failed
        }
    }
}

struct LuskoShareCloud {
    let transport: LuskoRcTransport
    let fs: String
    /// Used only to remove an empty folder (`LuskoSharePath.folderFs`).
    let folderFs: String
    /// "[bucket/]Lusko Shared/<token>"
    let folder: String

    init(transport: LuskoRcTransport, account: LuskoCloudAccount, folder: String) {
        self.transport = transport
        self.fs = LuskoSharePath.fs(account: account)
        self.folderFs = LuskoSharePath.folderFs(account: account)
        self.folder = folder
    }

    private func path(_ relative: String) -> String { relative.isEmpty ? folder : folder + "/" + relative }

    @discardableResult
    private func call(_ method: LuskoRcMethod, _ params: [String: LuskoJSONValue]) throws -> LuskoJSONValue {
        try transport.send(LuskoRcRequest(method, params))
    }

    /// Everything in the share folder. An absent folder is empty.
    func list() throws -> [LuskoShareEntry] {
        let reply: LuskoJSONValue
        do {
            reply = try call(.list, ["fs": .string(fs), "remote": .string(folder),
                                     "opt": .object(["recurse": .bool(true), "showHash": .bool(true)])])
        } catch let error as LuskoRcError where error.code == .notFound && error.loginReason == nil {
            return []
        }
        guard let items = reply.objectValue?["list"]?.arrayValue else { throw LuskoShareError.failed }
        return try items.map { item in
            guard let object = item.objectValue, let full = object["Path"]?.stringValue,
                  full.hasPrefix(folder + "/") else { throw LuskoShareError.failed }
            let size = object["Size"]?.intValue.map(Int64.init) ?? -1
            var hashes: [String: String] = [:]
            for (kind, value) in object["Hashes"]?.objectValue ?? [:] {
                if let text = value.stringValue, !text.isEmpty { hashes[kind] = text }
            }
            return LuskoShareEntry(path: String(full.dropFirst(folder.count + 1)),
                                   isDirectory: object["IsDir"]?.boolValue == true,
                                   size: size, modified: object["ModTime"]?.stringValue.flatMap(Self.seconds),
                                   id: object["ID"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
                                   hashes: hashes)
        }
    }

    /// Unix seconds of an RFC 3339 time with up to nanoseconds.
    static func seconds(_ text: String) -> Double? {
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: whole)?.timeIntervalSince1970
    }

    /// Copies one local file up as an rc job in `group`. The source is only read.
    func startUpload(_ local: URL, to relative: String, group: String) throws -> Int {
        let reply = try call(.copyFile, [
            "srcFs": .string(local.deletingLastPathComponent().path), "srcRemote": .string(local.lastPathComponent),
            "dstFs": .string(fs), "dstRemote": .string(path(relative)),
            "_async": .bool(true), "_group": .string(group),
            // rclone's defaults retry an unreachable server for many minutes without a word.
            "_config": .object(["LowLevelRetries": .int(4), "ConnectTimeout": .string("15s")])])
        guard let job = reply.objectValue?["jobid"]?.intValue else { throw LuskoShareError.failed }
        return job
    }

    /// nil while the job runs.
    func jobResult(_ job: Int) throws -> Result<Void, LuskoShareError>? {
        let reply = try call(.jobStatus, ["jobid": .int(job)]).objectValue
        guard reply?["finished"]?.boolValue == true else { return nil }
        if reply?["success"]?.boolValue == true { return .success(()) }
        let body = try? JSONSerialization.data(withJSONObject: ["error": reply?["error"]?.stringValue ?? ""])
        let error = LuskoRcError.classify(status: 500, body: String(decoding: body ?? Data(), as: UTF8.self))
        if LuskoUploadFailureReason.classify(reply?["error"]?.stringValue ?? "") == .signIn { return .failure(.signIn) }
        let mapped = LuskoShareError.from(error)
        return .failure(mapped == .failed ? .refused : mapped)
    }

    func uploadedBytes(group: String) -> Int64 {
        let reply = try? call(.stats, ["group": .string(group), "short": .bool(true)])
        return reply?.objectValue?["bytes"]?.intValue.map(Int64.init) ?? 0
    }

    /// Asks `group` to stop without waiting: for an upload that gets no answer.
    func abandonUploads(group: String) {
        _ = try? call(.jobStopGroup, ["group": .string(group)])
    }

    /// Stops every upload of `group` and waits until none is running, so nothing lands after a cleanup.
    func stopUploads(group: String, wait: TimeInterval = 20) throws {
        try call(.jobStopGroup, ["group": .string(group)])
        let end = Date().addingTimeInterval(wait)
        while true {
            let running = try call(.jobList, [:]).objectValue?["runningIds"]?.arrayValue ?? []
            let ours = running.compactMap(\.intValue).contains { job in
                (try? call(.jobStatus, ["jobid": .int(job)]))?.objectValue?["group"]?.stringValue == group
            }
            if !ours { return }
            if Date() > end { throw LuskoShareError.failed }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// The provider's public link. `expires` is only used for S3, whose links must expire.
    func publicLink(_ relative: String, expires: TimeInterval?) throws -> String {
        var params: [String: LuskoJSONValue] = ["fs": .string(fs), "remote": .string(path(relative))]
        if let expires { params["expire"] = .string("\(max(1, Int(expires)))s") }
        guard let url = try call(.publicLink, params).objectValue?["url"]?.stringValue,
              URL(string: url)?.scheme?.hasPrefix("http") == true else { throw LuskoShareError.noLink }
        return Self.shareable(url)
    }

    /// rclone turns a personal OneDrive file link into an api.onedrive.com download address. Hand out the
    /// provider's own link instead, which is inside it.
    static func shareable(_ url: String) -> String {
        let prefix = "https://api.onedrive.com/v1.0/shares/u!", suffix = "/root/content"
        guard url.hasPrefix(prefix), url.hasSuffix(suffix) else { return url }
        var encoded = String(url.dropFirst(prefix.count).dropLast(suffix.count))
            .replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
        while encoded.count % 4 != 0 { encoded += "=" }
        guard let data = Data(base64Encoded: encoded), let original = String(data: data, encoding: .utf8),
              original.hasPrefix("https://") else { return url }
        return original
    }

    func deleteFile(_ relative: String) throws {
        guard LuskoSharePath.isRelative(relative) else { throw LuskoShareError.failed }
        try call(.deleteFile, ["fs": .string(fs), "remote": .string(path(relative))])
    }

    /// Removes an EMPTY folder of this share ("" is the share folder). The provider refuses otherwise.
    func removeEmptyFolder(_ relative: String) throws {
        guard relative.isEmpty || LuskoSharePath.isRelative(relative) else { throw LuskoShareError.failed }
        do {
            try call(.removeEmptyFolder, ["fs": .string(folderFs), "remote": .string(path(relative))])
        } catch let error as LuskoRcError where error.code == .notFound && error.loginReason == nil {}
    }

    func buckets() throws -> [String] {
        let reply = try call(.list, ["fs": .string(fs), "remote": .string("")])
        return (reply.objectValue?["list"]?.arrayValue ?? []).compactMap { $0.objectValue?["Name"]?.stringValue }
            .filter(LuskoSharePath.isBucket)
    }
}
