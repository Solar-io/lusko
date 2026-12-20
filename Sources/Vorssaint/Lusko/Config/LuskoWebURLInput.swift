// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Forgiving URL entry for a web app's environment.
//
// `youtube.com` is a valid RELATIVE URL with no host, so `URL(string:)` accepts
// it and the web view then loads nothing. Someone typing a config by hand (or a
// settings field) means `https://youtube.com`. This is the one place that turns
// the former into the latter; both the config decoder and the settings UI call
// it, so a stored value and a typed one are treated the same.

import Foundation

enum LuskoWebURLInput {
    /// The URL a typed value stands for, or `nil` when it is not a URL at all.
    ///
    /// - A value that already has a scheme is NEVER rewritten, so `file:`,
    ///   `javascript:` and `data:` come back exactly as `URL(string:)` gives
    ///   them (and are still rejected by validation as before).
    /// - A scheme-less value whose first path segment looks like a host gets
    ///   `https://`, or `http://` for `localhost` and IP literals.
    /// - Anything else is passed through untouched.
    static func normalized(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return URL(string: text) }
        guard !hasScheme(trimmed), let host = leadingHost(trimmed) else {
            return URL(string: trimmed)
        }
        let scheme = isLocalOrIP(host) ? "http" : "https"
        return URL(string: scheme + "://" + trimmed)
    }

    /// Hosts to allow by default for `url`: its own host, if it has one.
    static func defaultAllowedHosts(for url: URL) -> [String] {
        [url.host() ?? ""].filter { !$0.isEmpty }
    }

    // MARK: Pieces

    /// `scheme://` or one of the opaque schemes (`file:`, `javascript:`, ...).
    /// A bare `host:port` is NOT a scheme, which is the whole difficulty.
    private static func hasScheme(_ s: String) -> Bool {
        if s.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*://"#, options: .regularExpression) != nil {
            return true
        }
        if s.hasPrefix("[") { return false }          // [::1]:8080, an IPv6 literal
        guard let colon = s.firstIndex(of: ":") else { return false }
        let rest = s[s.index(after: colon)...]
        // `localhost:3000/x`, `example.com:8080`: a colon followed by a port.
        let isPort = rest.range(of: #"^[0-9]{1,5}([/?#]|$)"#, options: .regularExpression) != nil
        return !isPort
    }

    /// The host (without port) of a scheme-less value, when it looks like one.
    private static func leadingHost(_ s: String) -> String? {
        let authority = s.prefix { !"/?#".contains($0) }
        guard !authority.isEmpty, !authority.contains("@") else { return nil }

        var host = String(authority)
        if host.hasPrefix("[") {                      // [::1]:8080
            guard let close = host.firstIndex(of: "]") else { return nil }
            let literal = String(host[host.startIndex...close])
            let tail = host[host.index(after: close)...]
            guard tail.isEmpty || tail.range(of: #"^:[0-9]{1,5}$"#, options: .regularExpression) != nil
            else { return nil }
            return literal
        }
        if let colon = host.lastIndex(of: ":") {
            let port = host[host.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber)
            else { return nil }
            host = String(host[..<colon])
        }
        if host.lowercased() == "localhost" { return host }
        // A real name needs a dot and only DNS-label characters; "notes.txt" is
        // indistinguishable from a host and is treated as one, which is fine
        // for a field that holds a web address.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ !$0.isEmpty && $0.range(
                  of: #"^[A-Za-z0-9]([A-Za-z0-9\-]*[A-Za-z0-9])?$"#,
                  options: .regularExpression) != nil })
        else { return nil }
        return host
    }

    private static func isLocalOrIP(_ host: String) -> Bool {
        if host.lowercased() == "localhost" || host.hasPrefix("[") { return true }
        return host.range(of: #"^[0-9]{1,3}(\.[0-9]{1,3}){3}$"#, options: .regularExpression) != nil
    }
}
