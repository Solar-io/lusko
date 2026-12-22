// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. What a thumbnail URL may be, and how many bytes we will take for one. yt-dlp metadata is
// untrusted input: a thumbnail string can name any URL, so it is checked where it is parsed and
// again before anything is fetched. Pure, so every rule is pinned by a test without a network.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerArtworkPolicy {
    /// Largest image we will download or decode. YouTube thumbnails are well under this.
    static let maxBytes = 5_000_000
    /// Total bytes the artwork cache may hold. NSCache evicts past this.
    static let cacheCostLimit = 32_000_000
    static let cacheCountLimit = 200
    static let maxURLLength = 2048
    /// Hosts that serve YouTube thumbnails. A host matches if it is one of these or a subdomain of one.
    static let allowedHostSuffixes = ["ytimg.com", "ggpht.com", "googleusercontent.com"]

    /// The string to keep as a thumbnail, or nil when it is not an allowed image URL.
    static func safeThumbnail(_ raw: String?) -> String? {
        guard let raw, let url = safeURL(raw) else { return nil }
        return url.absoluteString
    }

    static func safeURL(_ raw: String) -> URL? { safeURL(raw, hosts: allowedHostSuffixes) }

    /// The same checks against another allowlist (Now Playing's Spotify covers).
    static func safeURL(_ raw: String, hosts: [String]) -> URL? {
        guard raw.count <= maxURLLength, !hasForbiddenCharacters(raw),
              let url = URL(string: raw), isAllowed(url, hosts: hosts) else { return nil }
        return url
    }

    /// Checked on the raw string, before any parser sees it. A backslash, a percent sign, whitespace,
    /// an '@' or a control character can make two parsers disagree about the host
    /// ("evil.example\\.ytimg.com", "i%2Eytimg.com"), so none of them is accepted at all.
    static func hasForbiddenCharacters(_ raw: String) -> Bool {
        raw.unicodeScalars.contains { scalar in
            scalar == "\\" || scalar == "%" || scalar == "@"
                || scalar.value < 0x20 || scalar.value == 0x7F
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
    }

    /// HTTPS only, no credentials, default port only, a DNS name (never an IP literal or localhost),
    /// a strictly-formed host, and a host on the allowlist. Loopback, private and link-local
    /// addresses fail the allowlist rule.
    static func isAllowed(_ url: URL) -> Bool { isAllowed(url, hosts: allowedHostSuffixes) }

    static func isAllowed(_ url: URL, hosts: [String]) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.contains(":") || isIPv4Literal(host) { return false }
        guard hasStrictHostGrammar(host) else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// After lowercasing, a host is letters, digits, '.' and '-' only; every label is non-empty and
    /// neither starts nor ends with '-'. Anything else (underscore, '%', unicode, a trailing dot) fails.
    static func hasStrictHostGrammar(_ host: String) -> Bool {
        let lowered = host.lowercased()
        guard !lowered.isEmpty, lowered.count <= 253 else { return false }
        guard lowered.allSatisfy({ character in
            ("a"..."z").contains(character) || ("0"..."9").contains(character) || character == "." || character == "-"
        }) else { return false }
        return lowered.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
    }

    /// Largest decoded image we will draw: 2048 x 2048 pixels, and no side over 4096.
    static let maxPixelDimension = 4096
    static let maxPixels = 4_194_304

    /// Checked from the header's pixel size before the image is decoded.
    static func acceptsPixels(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maxPixelDimension && height <= maxPixelDimension
            && width * height <= maxPixels
    }

    /// Longest side of the bitmap ImageIO produces. Its area is at most `maxPixels`, so every
    /// thumbnail we build is inside the pixel budget by construction.
    static let thumbnailMaxSide = 2048

    /// Only single-frame sources are drawn. Zero frames is unreadable; more than one is an animated
    /// or multi-page container, which a thumbnail does not need.
    static func acceptsFrameCount(_ count: Int) -> Bool {
        count == 1
    }

    /// What a decoded image costs in the cache: RGBA, four bytes a pixel. Not the compressed size.
    static func decodedCost(width: Int, height: Int) -> Int {
        width * height * 4
    }

    /// A response may be read only when its declared length is known and within the limit, or when
    /// the length is unknown (then the reader enforces the limit as it goes).
    static func accepts(contentLength: Int64?) -> Bool {
        guard let contentLength else { return true }
        return contentLength >= 0 && contentLength <= Int64(maxBytes)
    }

    private static func isIPv4Literal(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }
}

/// Collects a response body one byte at a time and refuses the byte that would pass the limit.
/// The reader stops at the first refusal, so an oversized body is never held in memory.
struct LuskoPlayerBoundedBody {
    private(set) var data = Data()
    let limit: Int

    init(limit: Int = LuskoPlayerArtworkPolicy.maxBytes) {
        self.limit = limit
    }

    /// False when the body would grow past the limit. Nothing is kept for a refused byte.
    mutating func append(_ byte: UInt8) -> Bool {
        guard data.count < limit else { return false }
        data.append(byte)
        return true
    }
}
