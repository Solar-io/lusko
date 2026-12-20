// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6. Intake from `mixer://download?url=<percent-encoded http(s) URL>[&title=..][&token=..]`
// (docs/lusko/WPI-DOWNLOADER.md §4.3, §4.5 and "D6 built"). ANY web page can fire a custom URL
// scheme, so nothing here trusts the link: it is parsed strictly, the inner URL goes through
// `LuskoDLInput.validate` (http/https only, no userinfo, length cap, no control characters), and
// the gate below decides whether the owner must confirm before anything is queued.
//
// There is deliberately NO `mixer://pair` action. A pairing link a page could fire would let the
// page choose the token. The token is made by Lusko, stored in Application Support, and the
// owner copies it into the extension's options page by hand.
//
// TEST-LINKED and PURE (the token store touches only the path it is given).

import Foundation

struct LuskoDLIntakeRequest: Equatable, Sendable {
    let url: URL
    /// Display only, for the confirmation. Never reaches an argv or a filename.
    let title: String?
    /// What the caller claimed. Compared with the stored token by `LuskoDLIntakeToken.matches`.
    let token: String?
}

enum LuskoDLIntakeRejection: Error, Equatable, Sendable {
    case notLuskoLink
    case unknownAction
    case tooLong
    case missingURL
    case duplicateParameter(String)
    case invalidURL(LuskoDLRejection)
}

enum LuskoDLIntake {
    /// The whole `mixer://` string. A download link is a few hundred bytes; the inner URL cap is
    /// 4096 and percent-encoding can triple it, so 16 KiB is generous and still bounded.
    static let maxLinkLength = 16 * 1024
    static let maxTitleLength = 200
    static let maxTokenLength = 128

    static func parse(_ text: String) -> Result<LuskoDLIntakeRequest, LuskoDLIntakeRejection> {
        guard text.utf8.count <= maxLinkLength else { return .failure(.tooLong) }
        guard let components = URLComponents(string: text),
              LuskoURLScheme.accepts(components.scheme) else { return .failure(.notLuskoLink) }
        guard components.host?.lowercased() == "download",
              components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty || components.path == "/" else { return .failure(.unknownAction) }

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            let name = item.name.lowercased()
            guard ["url", "title", "token"].contains(name) else { continue }
            // A second `url=` is how a page would try to smuggle a different target past a
            // parser that reads the first and a queue that reads the last. Refuse both.
            if values[name] != nil { return .failure(.duplicateParameter(name)) }
            values[name] = item.value ?? ""
        }
        guard let raw = values["url"], !raw.isEmpty else { return .failure(.missingURL) }
        // `queryItems` has already percent-decoded once. A second layer (`https%253A…`) is left
        // as `https%3A…`, which has no scheme and is refused as not http(s).
        switch LuskoDLInput.validate(raw) {
        case .failure(let reason): return .failure(.invalidURL(reason))
        case .success(let url):
            return .success(LuskoDLIntakeRequest(url: url, title: cleanTitle(values["title"]),
                                                 token: cleanToken(values["token"])))
        }
    }

    static func cleanTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let drop = CharacterSet.controlCharacters.union(.newlines)
        // Format characters (RLO and friends) can make a title read as something else.
        let kept = raw.unicodeScalars.filter { !drop.contains($0) && $0.properties.generalCategory != .format }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: kept)
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(maxTitleLength))
    }

    static func cleanToken(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.utf8.count <= maxTokenLength else { return nil }
        return raw
    }
}

// MARK: - Pairing token

enum LuskoDLIntakeToken {
    static let length = 64

    /// 32 random bytes as lowercase hex.
    static func generate() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    static func isWellFormed(_ token: String) -> Bool {
        token.utf8.count == length && token.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// True only when `stored` is a well-formed token and `supplied` equals it. Constant-time in
    /// the length of the stored token, so a page cannot learn a prefix from timing. A missing,
    /// short, long or malformed claim is simply false.
    static func matches(supplied: String?, stored: String?) -> Bool {
        guard let supplied, let stored, isWellFormed(stored) else { return false }
        let a = Array(supplied.utf8), b = Array(stored.utf8)
        var diff = UInt8(truncatingIfNeeded: a.count ^ b.count)
        for i in 0..<b.count { diff |= (i < a.count ? a[i] : 0) ^ b[i] }
        return diff == 0
    }
}

/// `…/downloader/intake-token`, mode 0600, created on first use. A malformed file (hand-edited,
/// truncated) is replaced rather than trusted.
struct LuskoDLIntakeTokenStore: Sendable {
    let path: String

    static func path(variant: LuskoCloudVariant, home: String) -> String {
        LuskoDLPaths.supportDirectory(variant: variant, home: home) + "/intake-token"
    }

    func load() -> String {
        if let data = FileManager.default.contents(atPath: path),
           let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           LuskoDLIntakeToken.isWellFormed(text) { return text }
        return regenerate()
    }

    /// Writing a new token ends every pairing made with the old one.
    @discardableResult
    func regenerate() -> String {
        let token = LuskoDLIntakeToken.generate()
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data((token + "\n").utf8),
                                       attributes: [.posixPermissions: 0o600])
        return token
    }
}

// MARK: - The gate

enum LuskoDLIntakeDecision: Equatable, Sendable {
    case accept
    case confirm(LuskoDLIntakeReason)
}

enum LuskoDLIntakeReason: Equatable, Sendable {
    case unpaired   // no token, or a wrong one: could be any web page
    case burst      // paired, but more than `limit` requests inside `window`
}

/// Decides per request. Requests with a valid token go straight through unless they arrive in a
/// burst; anything else is always confirmed. State is the timestamps of recent paired requests.
struct LuskoDLIntakeGate: Sendable {
    let limit: Int
    let window: TimeInterval
    private var recent: [Date] = []

    init(limit: Int = 5, window: TimeInterval = 10) {
        self.limit = limit
        self.window = window
    }

    mutating func evaluate(tokenValid: Bool, at now: Date) -> LuskoDLIntakeDecision {
        guard tokenValid else { return .confirm(.unpaired) }
        recent = recent.filter { now.timeIntervalSince($0) < window }
        recent.append(now)
        return recent.count > limit ? .confirm(.burst) : .accept
    }
}

/// What the confirmation shows. Host first: it is the part a person can judge.
enum LuskoDLIntakeSummary {
    static func line(for request: LuskoDLIntakeRequest) -> String {
        let host = request.url.host ?? request.url.absoluteString
        guard let title = request.title else { return host }
        return "\(title) (\(host))"
    }

    static func lines(for requests: [LuskoDLIntakeRequest], maxLines: Int = 8) -> String {
        let shown = requests.prefix(maxLines).map { "• " + line(for: $0) }
        let more = requests.count > maxLines ? ["…and \(requests.count - maxLines) more"] : []
        return (shown + more).joined(separator: "\n")
    }
}
