// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.4: the Flash log. A 5,000-line ring buffer (app steps, helper events, decoder stderr)
// behind the "Show Log" sheet, mirrored to ~/Library/Logs/Lusko/Flash.log (1 MiB x 2). Every line
// passes `FlashLog.redact` BEFORE it is stored, shown, copied, saved or written to disk, so a URL's
// userinfo, a query value or a password can never reach any of those places. Foundation only.

import Foundation

enum FlashLog {
    static let replacement = "***"

    // MARK: redaction

    /// Removes secrets from free text. Layers, in order: (1) the secrets the caller registered for this run
    /// (an exact-text backstop for the one password that must never appear, in plain, percent-encoded and
    /// Basic-header form); (2) `scheme://user:pass@` userinfo, query values and fragments inside any URL;
    /// (3) Authorization/Cookie style header values; (4) `password=...` style pairs.
    static func redact(_ text: String, secrets: [String] = []) -> String {
        var out = text
        for secret in secretForms(secrets) { out = out.replacingOccurrences(of: secret, with: replacement) }
        out = redactURLs(in: out)
        out = redactHeaders(in: out)
        out = redactPairs(in: out)
        return out
    }

    /// A URL as it may be logged: no userinfo, no query values, no fragment.
    static func redact(url: URL) -> String { redactURL(url.absoluteString) }

    /// The exact strings a registered secret can take once it is encoded for a wire or a URL.
    static func secretForms(_ secrets: [String]) -> [String] {
        var forms: [String] = []
        for secret in secrets where !secret.isEmpty {
            forms.append(secret)
            for allowed in [CharacterSet.alphanumerics, .urlUserAllowed, .urlPasswordAllowed, .urlQueryAllowed] {
                if let encoded = secret.addingPercentEncoding(withAllowedCharacters: allowed), encoded != secret {
                    forms.append(encoded)
                }
            }
            forms.append(Data(secret.utf8).base64EncodedString())
        }
        // Longest first, so "hunter2" is replaced before its own prefix "hunter".
        return Array(Set(forms)).sorted { $0.count > $1.count }
    }

    private static let urlPattern = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>]+"#)
    private static let headerPattern = try! NSRegularExpression(
        pattern: #"(?i)\b((?:proxy-)?authorization|cookie|set-cookie|x-api-key)(\s*[:=]\s*)(?:(?:basic|bearer|digest)\s+)?[^\s,;]+"#)
    private static let pairPattern = try! NSRegularExpression(
        pattern: #"(?i)\b(pass(?:word|wd)?|pwd|secret|token|api[_-]?key|credentials?)(\s*[=:]\s*)[^\s&,;"']+"#)

    private static func redactURLs(in text: String) -> String {
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for match in urlPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            out += redactURL(ns.substring(with: match.range))
            cursor = match.range.location + match.range.length
        }
        return out + ns.substring(from: cursor)
    }

    /// Works on the text, not on `URLComponents`, because the URLs worth redacting are exactly the
    /// malformed ones (a password containing "/" or "@" is not a valid URL and would not parse).
    static func redactURL(_ raw: String) -> String {
        guard let schemeEnd = raw.range(of: "://") else { return raw }
        let scheme = raw[raw.startIndex..<schemeEnd.upperBound]
        var rest = String(raw[schemeEnd.upperBound...])

        if let hash = rest.firstIndex(of: "#") { rest = String(rest[rest.startIndex..<hash]) }  // fragment

        var query = ""
        if let q = rest.firstIndex(of: "?") {
            query = String(rest[q...].dropFirst())
            rest = String(rest[rest.startIndex..<q])
        }

        // userinfo: everything up to the LAST "@" of the part before "?" when the authority looks like
        // user:password (a "host:8080/@name" path keeps its text).
        if rest.contains("@") {
            let firstSlash = rest.firstIndex(of: "/") ?? rest.endIndex
            let beforeFirstSlash = rest[rest.startIndex..<firstSlash]
            let firstAt = rest.firstIndex(of: "@")!
            let atInAuthority = firstAt < firstSlash
            let looksLikeCredentials: Bool = {
                guard let colon = beforeFirstSlash.firstIndex(of: ":") else { return false }
                let after = beforeFirstSlash[beforeFirstSlash.index(after: colon)...]
                return !after.allSatisfy { $0.isNumber }  // "host:8080" is a port, not a password
            }()
            if atInAuthority || looksLikeCredentials, let lastAt = rest.lastIndex(of: "@") {
                rest = String(rest[rest.index(after: lastAt)...])
            }
        }

        var result = String(scheme) + rest
        if !query.isEmpty {
            let keys = query.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
                let key = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                return "\(key)=\(replacement)"
            }
            result += "?" + keys.joined(separator: "&")
        }
        return result
    }

    private static func redactHeaders(in text: String) -> String {
        headerPattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                               withTemplate: "$1$2\(replacement)")
    }

    private static func redactPairs(in text: String) -> String {
        pairPattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                             withTemplate: "$1$2\(replacement)")
    }
}

/// The ring buffer and its optional on-disk mirror. One instance per log; the app holds `shared`.
final class FlashLogStore {
    static let capacity = 5_000
    static let maxLineLength = 4_096
    static let rotationBytes = 1_048_576

    /// ~/Library/Logs/Lusko/Flash.log
    static var defaultMirrorURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Lusko/Flash.log")
    }
    static let shared = FlashLogStore(mirror: defaultMirrorURL)

    private let lock = NSLock()
    private var ring: [String] = []
    private var secrets: [String] = []
    private let mirror: URL?
    private let rotationLimit: Int
    private let now: () -> Date
    private(set) var generation = 0

    init(mirror: URL? = nil, rotationBytes: Int = FlashLogStore.rotationBytes, now: @escaping () -> Date = Date.init) {
        self.mirror = mirror
        self.rotationLimit = rotationBytes
        self.now = now
    }

    /// Registers text that must never appear in any line from now on (the password of this run).
    func register(secret: String) {
        guard !secret.isEmpty else { return }
        lock.withLock { secrets.append(secret) }
    }

    /// Forgets the registered secrets (end of a run). Lines already stored stay redacted.
    func forgetSecrets() { lock.withLock { secrets.removeAll() } }

    /// Adds one message (split on newlines). Returns the redacted lines that were stored.
    @discardableResult
    func append(_ message: String) -> [String] {
        let stamp = Self.timestamp(now())
        return lock.withLock {
            var stored: [String] = []
            for raw in message.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) where !raw.isEmpty {
                var line = FlashLog.redact(String(raw), secrets: secrets)
                if line.count > Self.maxLineLength { line = String(line.prefix(Self.maxLineLength)) + "…" }
                let stamped = "\(stamp) \(line)"
                ring.append(stamped)
                stored.append(stamped)
            }
            if ring.count > Self.capacity { ring.removeFirst(ring.count - Self.capacity) }
            generation += 1
            if !stored.isEmpty { writeMirror(stored) }
            return stored
        }
    }

    var lines: [String] { lock.withLock { ring } }
    /// What "Copy" puts on the pasteboard and "Save…" writes.
    var text: String { lock.withLock { ring.joined(separator: "\n") + (ring.isEmpty ? "" : "\n") } }

    func clear() { lock.withLock { ring.removeAll(); generation += 1 } }

    /// "Save…": writes the current window to `url` (0600).
    func save(to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: mirror (called with the lock held)

    private func writeMirror(_ stored: [String]) {
        guard let mirror else { return }
        let fm = FileManager.default
        let dir = mirror.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let payload = Data((stored.joined(separator: "\n") + "\n").utf8)
        if let size = (try? fm.attributesOfItem(atPath: mirror.path))?[.size] as? Int, size + payload.count > rotationLimit {
            let older = URL(fileURLWithPath: mirror.path + ".1")
            try? fm.removeItem(at: older)
            try? fm.moveItem(at: mirror, to: older)
        }
        if !fm.fileExists(atPath: mirror.path) {
            fm.createFile(atPath: mirror.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: mirror) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: payload)
    }

    static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}
