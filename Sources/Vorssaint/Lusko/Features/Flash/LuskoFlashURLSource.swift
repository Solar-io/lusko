// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.4: the URL image source (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md section 4). The image is
// DOWNLOADED to a 0600 temp file first so the pre-prompt pass can prove its size and SHA-256 before any
// drive is erased; the download is never streamed to the drive. https only (http only with an explicit
// override, and never with credentials); basic auth is answered only for the ORIGINAL host and never
// stored (no header, no keychain, no disk); every message and log line is redacted.

import CryptoKit
import Foundation
import Security

// MARK: strings

enum FlashURLStrings {
    static var enterValidURL: String { LuskoToolWords.text("Enter a valid URL.") }
    static func unsupportedProtocol(_ scheme: String) -> String {
        String(format: LuskoToolWords.text("Unsupported protocol %@:// \u{2014} use an https:// address."), scheme)
    }
    static var httpNotAllowed: String {
        LuskoToolWords.text("Unencrypted http:// downloads are off. Use an https:// address, or turn on \"Allow unencrypted downloads\".")
    }
    static var credentialsOverHTTP: String { LuskoToolWords.text("A username and password are never sent over unencrypted http://. Use an https:// address.") }
    static var fragmentNote: String { LuskoToolWords.text("Everything after # in an address is never sent to the server, so it was removed.") }
    static var credentialsMovedNote: String { LuskoToolWords.text("The username and password in the address were moved to the sign-in fields.") }
    static var authRequired: String { LuskoToolWords.text("This address needs a username and password.") }
    static var authRejected: String { LuskoToolWords.text("The server rejected the username or password.") }
    static var tooManyRedirects: String { LuskoToolWords.text("The server redirected too many times.") }
    static func redirectRefused(_ why: String) -> String { String(format: LuskoToolWords.text("The server redirect was refused: %@."), "\(why)") }
    static func httpStatus(_ code: Int) -> String {
        String(format: LuskoToolWords.text("The server answered HTTP %@ %@."), "\(code)", "\(HTTPURLResponse.localizedString(forStatusCode: code))")
    }
    static func truncated(received: UInt64, expected: UInt64) -> String {
        String(format: LuskoToolWords.text("The download ended early: %@ of %@ bytes arrived."), "\(received)", "\(expected)")
    }
    static func notEnoughSpace(needed: UInt64, available: UInt64) -> String {
        let f = ByteCountFormatter()
        return String(format: LuskoToolWords.text("Not enough free space for the download: %@ needed, %@ free."), f.string(fromByteCount: Int64(needed)), f.string(fromByteCount: Int64(available)))
    }
    static var cancelled: String { LuskoToolWords.text("The download was cancelled.") }
}

// MARK: errors

enum FlashURLError: Error, Equatable {
    case enterValidURL
    case unsupportedProtocol(String)
    case httpNotAllowed
    case credentialsOverHTTP
    case authRequired
    case authRejected
    case tooManyRedirects
    case redirectRefused(String)
    case httpStatus(Int)
    case truncated(received: UInt64, expected: UInt64)
    case notEnoughSpace(needed: UInt64, available: UInt64)
    case network(String)
    case cancelled

    var message: String {
        switch self {
        case .enterValidURL: return FlashURLStrings.enterValidURL
        case .unsupportedProtocol(let s): return FlashURLStrings.unsupportedProtocol(s)
        case .httpNotAllowed: return FlashURLStrings.httpNotAllowed
        case .credentialsOverHTTP: return FlashURLStrings.credentialsOverHTTP
        case .authRequired: return FlashURLStrings.authRequired
        case .authRejected: return FlashURLStrings.authRejected
        case .tooManyRedirects: return FlashURLStrings.tooManyRedirects
        case .redirectRefused(let w): return FlashURLStrings.redirectRefused(w)
        case .httpStatus(let c): return FlashURLStrings.httpStatus(c)
        case .truncated(let r, let e): return FlashURLStrings.truncated(received: r, expected: e)
        case .notEnoughSpace(let n, let a): return FlashURLStrings.notEnoughSpace(needed: n, available: a)
        case .network(let m): return m
        case .cancelled: return FlashURLStrings.cancelled
        }
    }

    /// A later `run()` on the same job may continue with a Range request.
    var isResumable: Bool {
        switch self {
        case .truncated, .network: return true
        default: return false
        }
    }
}

enum FlashURLNote: Equatable {
    case fragmentRemoved
    case credentialsMovedFromURL
    var message: String {
        switch self {
        case .fragmentRemoved: return FlashURLStrings.fragmentNote
        case .credentialsMovedFromURL: return FlashURLStrings.credentialsMovedNote
        }
    }
}

// MARK: parse

/// A parsed, credential-free URL plus the credentials kept apart from it.
struct FlashURLTarget: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    var url: URL
    var username: String?
    var password: String?
    var notes: [FlashURLNote]

    var hasCredentials: Bool { username != nil }
    var description: String { "FlashURLTarget(\(FlashLog.redact(url: url)), credentials: \(hasCredentials ? "yes" : "no"))" }
    var debugDescription: String { description }
}

enum FlashURLSource {
    static func parse(_ text: String, username: String? = nil, password: String? = nil,
                      allowHTTP: Bool = false) -> Result<FlashURLTarget, FlashURLError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("://"), var parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(), !scheme.isEmpty,
              let host = parts.host, !host.isEmpty else { return .failure(.enterValidURL) }
        guard scheme == "https" || scheme == "http" else { return .failure(.unsupportedProtocol(scheme)) }

        var notes: [FlashURLNote] = []
        var user = (username?.isEmpty == false) ? username : nil
        var pass = password
        if let embedded = parts.user, !embedded.isEmpty {
            if user == nil { user = embedded; pass = parts.password ?? pass }
            notes.append(.credentialsMovedFromURL)
        } else if parts.password != nil {
            notes.append(.credentialsMovedFromURL)
        }
        parts.user = nil
        parts.password = nil
        if parts.fragment != nil { parts.fragment = nil; notes.append(.fragmentRemoved) }
        if user == nil { pass = nil } else if pass == nil { pass = "" }

        if scheme == "http" {
            if user != nil { return .failure(.credentialsOverHTTP) }
            if !allowHTTP { return .failure(.httpNotAllowed) }
        }
        parts.scheme = scheme
        guard let url = parts.url else { return .failure(.enterValidURL) }
        return .success(FlashURLTarget(url: url, username: user, password: pass, notes: notes))
    }

    /// `download.<ext>` when one of the candidate URLs (or a Content-Disposition name) carries an extension
    /// the source reader understands, so `FlashSourceReader.plan(path:)` can pick the decoder; else `download`.
    static func localName(candidates: [String], contentDisposition: String?) -> String {
        var names = candidates
        if let cd = contentDisposition, let r = cd.range(of: "filename=") {
            let raw = cd[r.upperBound...].split(separator: ";").first.map(String.init) ?? ""
            names.append(raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")))
        }
        for name in names {
            if FlashSources.kind(forPath: name) != nil {
                return "download." + (name as NSString).pathExtension.lowercased()
            }
        }
        return "download"
    }
}

// MARK: download

struct FlashURLOptions {
    var allowHTTP = false
    var maxRedirects = 5
    var headroomBytes: UInt64 = 1 << 30
    var freeSpace: (URL) -> UInt64? = FlashURLJob.availableCapacity
    var tempRoot: URL = FileManager.default.temporaryDirectory
    var idleTimeout: TimeInterval = 30
    /// TESTS ONLY: decides server trust for a loopback self-signed certificate. Production leaves it nil
    /// (system trust only).
    var trustOverride: ((SecTrust) -> Bool)?
    var log: FlashLogStore?
}

struct FlashURLResult: Equatable {
    var path: String
    var bytes: UInt64
    var sha256: String
    var fileName: String
    /// Redacted, safe to display.
    var displayURL: String
}

final class FlashURLJob {
    let target: FlashURLTarget
    let options: FlashURLOptions
    private(set) var directory: URL?
    private var etag: String?
    private var lastModified: String?
    private let secrets: [String]

    private static let registryLock = NSLock()
    private static var liveDirectories: Set<String> = []

    init(target: FlashURLTarget, options: FlashURLOptions = FlashURLOptions()) {
        self.target = target
        self.options = options
        var s: [String] = []
        if let u = target.username { s.append(u) }
        if let p = target.password, !p.isEmpty { s.append(p) }
        if let u = target.username { s.append(Data("\(u):\(target.password ?? "")".utf8).base64EncodedString()) }
        secrets = s
        for secret in s { options.log?.register(secret: secret) }
    }

    static func availableCapacity(_ url: URL) -> UInt64? {
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let n = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return UInt64(max(0, n))
    }

    private func log(_ message: String) { options.log?.append(message) }

    /// Deletes this job's temp directory (finish, cancel, quit).
    func cleanup() {
        guard let dir = directory else { return }
        try? FileManager.default.removeItem(at: dir)
        Self.registryLock.withLock { _ = Self.liveDirectories.remove(dir.path) }
        directory = nil
        etag = nil
        lastModified = nil
    }

    /// Quit hook: removes every temp directory still owned by a job in this process.
    static func cleanupAll() {
        let dirs = registryLock.withLock { () -> [String] in let d = Array(liveDirectories); liveDirectories.removeAll(); return d }
        for d in dirs { try? FileManager.default.removeItem(atPath: d) }
    }

    private func makeDirectory() throws -> URL {
        if let d = directory { return d }
        let dir = options.tempRoot.appendingPathComponent("LuskoFlashURL-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        directory = dir
        Self.registryLock.withLock { _ = Self.liveDirectories.insert(dir.path) }
        return dir
    }

    /// Downloads (or resumes). On a non-resumable failure or cancel the temp directory is deleted; on a
    /// resumable one the partial file is kept and calling `run` again continues with a Range request.
    func run(cancel: @escaping () -> Bool = { false },
             progress: @escaping (UInt64, UInt64?) -> Void = { _, _ in }) throws -> FlashURLResult {
        let dir = try makeDirectory()
        let partial = dir.appendingPathComponent("download.part")
        do {
            for attempt in 0..<2 {
                let existing = ((try? FileManager.default.attributesOfItem(atPath: partial.path))?[.size] as? UInt64) ?? 0
                let resumeFrom = (existing > 0 && (etag != nil || lastModified != nil)) ? existing : 0
                log("URL source: GET \(FlashLog.redact(url: target.url))" + (resumeFrom > 0 ? " (resuming at \(resumeFrom))" : ""))
                let transfer = FlashURLTransfer(job: self, partial: partial, resumeFrom: resumeFrom, cancel: cancel, progress: progress)
                let outcome = transfer.execute()
                switch outcome {
                case .restart where attempt == 0:
                    try? FileManager.default.removeItem(at: partial)
                    continue
                case .restart:
                    throw FlashURLError.network(LuskoToolWords.text("The server could not resume the download."))
                case .failed(let error):
                    throw error
                case .finished(let bytes, let sha, let finalURL, let disposition, let decoded):
                    // The transport decoded Content-Encoding itself: the bytes on disk are no longer .gz.
                    func undecoded(_ p: String) -> String {
                        guard decoded != nil, p.lowercased().hasSuffix(".gz") else { return p }
                        return String(p.dropLast(3))
                    }
                    let name = FlashURLSource.localName(candidates: [undecoded(target.url.path), undecoded(finalURL?.path ?? "")],
                                                        contentDisposition: disposition)
                    let final = dir.appendingPathComponent(name)
                    try? FileManager.default.removeItem(at: final)
                    try FileManager.default.moveItem(at: partial, to: final)
                    log("URL source: downloaded \(bytes) bytes, sha256 \(sha)")
                    return FlashURLResult(path: final.path, bytes: bytes, sha256: sha, fileName: name,
                                          displayURL: FlashLog.redact(url: target.url))
                }
            }
            throw FlashURLError.network(LuskoToolWords.text("The download could not start."))
        } catch let error as FlashURLError {
            log("URL source: \(sanitize(error.message))")
            if !error.isResumable { cleanup() }
            throw error
        } catch {
            cleanup()
            throw FlashURLError.network(sanitize(error.localizedDescription))
        }
    }

    func sanitize(_ text: String) -> String { FlashLog.redact(text, secrets: secrets) }

    func remember(etag: String?, lastModified: String?) {
        if let etag { self.etag = etag }
        if let lastModified { self.lastModified = lastModified }
    }
    var validator: String? { etag ?? lastModified }
}

enum FlashURLOutcome {
    case finished(bytes: UInt64, sha256: String, finalURL: URL?, disposition: String?, decodedEncoding: String?)
    case failed(FlashURLError)
    case restart
}

/// One HTTP exchange. All delegate callbacks arrive on one serial queue; `execute` blocks the caller.
final class FlashURLTransfer: NSObject, URLSessionDataDelegate {
    private unowned let job: FlashURLJob
    private let partialPath: String
    private let resumeFrom: UInt64
    private let cancelRequested: () -> Bool
    private let progress: (UInt64, UInt64?) -> Void
    private let originHost: String

    private var fd: Int32 = -1
    private var hasher = SHA256()
    private var received: UInt64 = 0
    private var total: UInt64?
    private var redirects = 0
    private var failure: FlashURLError?
    private var restartRequested = false
    private var alreadyComplete = false
    private var status = 0
    private var sentCredentials = false
    private var finalURL: URL?
    private var disposition: String?
    private var decodedEncoding: String?
    private let done = DispatchSemaphore(value: 0)
    private var task: URLSessionTask?

    init(job: FlashURLJob, partial: URL, resumeFrom: UInt64, cancel: @escaping () -> Bool,
         progress: @escaping (UInt64, UInt64?) -> Void) {
        self.job = job
        self.partialPath = partial.path
        self.resumeFrom = resumeFrom
        self.cancelRequested = cancel
        self.progress = progress
        self.originHost = (job.target.url.host ?? "").lowercased()
    }

    func execute() -> FlashURLOutcome {
        fd = open(partialPath, O_WRONLY | O_CREAT, 0o600)
        guard fd >= 0 else { return .failed(.network(job.sanitize(String(format: LuskoToolWords.text("Could not create the download file: %@."), "\(String(cString: strerror(errno)))")))) }
        defer { if fd >= 0 { close(fd); fd = -1 } }

        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = job.options.idleTimeout
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.httpMaximumConnectionsPerHost = 1
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)

        var request = URLRequest(url: job.target.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")  // raw bytes: no transparent decoding
        request.setValue("Lusko-Flash", forHTTPHeaderField: "User-Agent")
        if resumeFrom > 0, let validator = job.validator {
            request.setValue("bytes=\(resumeFrom)-", forHTTPHeaderField: "Range")
            request.setValue(validator, forHTTPHeaderField: "If-Range")
        }
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
        while done.wait(timeout: .now() + 0.1) == .timedOut {
            if cancelRequested() { fail(.cancelled) }
        }
        session.finishTasksAndInvalidate()

        if let failure { return .failed(failure) }
        if restartRequested { return .restart }
        if cancelRequested() { return .failed(.cancelled) }
        if let total, received != total { return .failed(.truncated(received: received, expected: total)) }
        fsync(fd)
        let digest = FlashEngine.hex(hasher.finalize())
        return .finished(bytes: received, sha256: digest, finalURL: finalURL, disposition: disposition, decodedEncoding: decodedEncoding)
    }

    private func fail(_ error: FlashURLError) {
        if failure == nil { failure = error }
        task?.cancel()
    }

    private func writeAll(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n < 0 { if errno == EINTR { continue }; return false }
                offset += n
            }
            return true
        }
    }

    // MARK: delegate

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= job.options.maxRedirects else { fail(.tooManyRedirects); completionHandler(nil); return }
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased() else { fail(.redirectRefused(LuskoToolWords.text("the address is not valid"))); completionHandler(nil); return }
        guard scheme == "https" || scheme == "http" else { fail(.unsupportedProtocol(scheme)); completionHandler(nil); return }
        if scheme == "http" && (!job.options.allowHTTP || job.target.hasCredentials) {
            fail(.redirectRefused(LuskoToolWords.text("it leaves https for unencrypted http"))); completionHandler(nil); return
        }
        parts.user = nil           // a redirect must not smuggle credentials in
        parts.password = nil
        parts.fragment = nil
        guard let clean = parts.url else { fail(.redirectRefused(LuskoToolWords.text("the address is not valid"))); completionHandler(nil); return }
        job.options.log?.append("URL source: redirect \(response.statusCode) to \(FlashLog.redact(url: clean))")
        var next = request
        next.url = clean
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            if let override = job.options.trustOverride, let trust = space.serverTrust {
                if override(trust) { completionHandler(.useCredential, URLCredential(trust: trust)) }
                else { completionHandler(.cancelAuthenticationChallenge, nil) }
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        case NSURLAuthenticationMethodHTTPBasic:
            guard let user = job.target.username, space.host.lowercased() == originHost,
                  space.proxyType == nil, space.protocol == "https" else {
                completionHandler(.performDefaultHandling, nil)  // another host asked: send nothing
                return
            }
            if challenge.previousFailureCount > 0 {
                fail(.authRejected)
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            sentCredentials = true
            completionHandler(.useCredential, URLCredential(user: user, password: job.target.password ?? "", persistence: .none))
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { fail(.network(LuskoToolWords.text("The server did not answer with HTTP."))); completionHandler(.cancel); return }
        status = http.statusCode
        finalURL = http.url
        disposition = http.value(forHTTPHeaderField: "Content-Disposition")
        job.options.log?.append("URL source: HTTP \(status)")
        var length = http.expectedContentLength
        if let enc = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased(), !enc.isEmpty, enc != "identity" {
            decodedEncoding = enc   // URLSession decodes this itself, so Content-Length counts the encoded bytes
            length = -1
        }

        switch status {
        case 200:
            job.remember(etag: http.value(forHTTPHeaderField: "ETag"), lastModified: http.value(forHTTPHeaderField: "Last-Modified"))
            ftruncate(fd, 0); lseek(fd, 0, SEEK_SET)
            hasher = SHA256(); received = 0
            total = length >= 0 ? UInt64(length) : nil
        case 206:
            guard resumeFrom > 0, let range = http.value(forHTTPHeaderField: "Content-Range"),
                  let parsed = Self.parseContentRange(range), parsed.start == resumeFrom else {
                fail(.network(LuskoToolWords.text("The server answered a resume request incorrectly."))); completionHandler(.cancel); return
            }
            // Re-hash what is already on disk, then continue from its end.
            guard let reader = FileHandle(forReadingAtPath: partialPath) else { fail(.network(LuskoToolWords.text("Could not read the partial download."))); completionHandler(.cancel); return }
            var remaining = resumeFrom
            hasher = SHA256()
            while remaining > 0, let chunk = try? reader.read(upToCount: Int(min(remaining, 1 << 20))), !chunk.isEmpty {
                hasher.update(data: chunk); remaining -= UInt64(chunk.count)
            }
            try? reader.close()
            guard remaining == 0 else { restartRequested = true; completionHandler(.cancel); return }
            ftruncate(fd, off_t(resumeFrom)); lseek(fd, off_t(resumeFrom), SEEK_SET)
            received = resumeFrom
            total = decodedEncoding == nil ? parsed.total : nil
        case 416 where resumeFrom > 0:
            restartRequested = true; completionHandler(.cancel); return
        case 401:
            fail(sentCredentials || job.target.hasCredentials ? .authRejected : .authRequired); completionHandler(.cancel); return
        default:
            fail(.httpStatus(status)); completionHandler(.cancel); return
        }

        if let total {
            let remaining = total > received ? total - received : 0
            if let free = job.options.freeSpace(job.directory ?? job.options.tempRoot),
               free < remaining &+ job.options.headroomBytes {
                fail(.notEnoughSpace(needed: remaining + job.options.headroomBytes, available: free))
                completionHandler(.cancel); return
            }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if cancelRequested() { fail(.cancelled); return }
        guard writeAll(data) else {
            fail(.network(job.sanitize(String(format: LuskoToolWords.text("Writing the download failed: %@."), "\(String(cString: strerror(errno)))")))); return
        }
        hasher.update(data: data)
        received += UInt64(data.count)
        progress(received, total)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, failure == nil, !restartRequested {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled && cancelRequested() {
                failure = .cancelled
            } else if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorUserCancelledAuthentication {
                failure = job.target.hasCredentials ? .authRejected : .authRequired
            } else {
                failure = .network(job.sanitize(ns.localizedDescription))
            }
        }
        done.signal()
    }

    static func parseContentRange(_ header: String) -> (start: UInt64, total: UInt64?)? {
        // "bytes 100-199/200" or "bytes 100-199/*"
        let parts = header.split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "bytes" else { return nil }
        let spec = parts[1].split(separator: "/")
        guard spec.count == 2, let first = spec[0].split(separator: "-").first, let start = UInt64(first) else { return nil }
        return (start, UInt64(spec[1]))
    }
}
