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

    /// Hosts to allow by default for `url`: its registrable domain and every
    /// subdomain (`*.abc.com` for `www.abc.com`), so a clicked link to
    /// `news.abc.com` stays in the site (WEB-PORTAL-REDESIGN §7.2). `localhost`,
    /// IP literals and single-label intranet hosts keep their exact host.
    static func defaultAllowedHosts(for url: URL) -> [String] {
        guard let host = url.host(), !host.isEmpty else { return [] }
        guard let domain = registrableDomain(host) else { return [host] }
        return ["*." + domain]
    }

    /// Whether `hosts` is still what Lusko would have chosen for `url`: today's
    /// default, or the exact host that builds before the redesign wrote.
    static func isDefaultAllowedHosts(_ hosts: [String], for url: URL) -> Bool {
        let host = url.host() ?? ""
        return hosts == defaultAllowedHosts(for: url) || (!host.isEmpty && hosts == [host])
    }

    /// `abc.com` for `www.abc.com`, `bbc.co.uk` for `news.bbc.co.uk`. Nil for
    /// hosts that have no domain to widen to (localhost, IPs, `intranet`).
    /// A short list of common two-part suffixes covers the cases a person
    /// types; anything it misses only narrows the default to one more label.
    static func registrableDomain(_ host: String) -> String? {
        let lower = host.lowercased()
        guard !isLocalOrIP(lower) else { return nil }
        let labels = lower.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        let secondLevel = ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"]
        let guess: String
        if labels.count >= 3, labels[labels.count - 1].count == 2,
           secondLevel.contains(labels[labels.count - 2]) {
            guess = labels.suffix(3).joined(separator: ".")
        } else {
            guess = labels.suffix(2).joined(separator: ".")
        }
        // On a shared hosting domain the guess would be the host's suffix, which other people's sites share
        // (`*.github.io`, `*.amazonaws.com`): no wildcard at all, the exact host only.
        if isSharedSuffix(guess) || isSharedSuffix(lower) { return nil }
        return guess
    }

    /// Whether `domain` is, or ends in, a hosting domain whose subdomains belong to different people.
    static func isSharedSuffix(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        return sharedSuffixes.contains { lower == $0 || lower.hasSuffix("." + $0) }
    }

    /// Hosting domains where every subdomain belongs to someone else: a site on `you.github.io` must not allow all of
    /// `*.github.io`, and a tailnet host must not allow every tailnet. Not the Public Suffix List, only the common
    /// cases; a host this misses still gets its own guessed domain, never a bare TLD.
    private static let sharedSuffixes: Set<String> = [
        "ts.net", "github.io", "gitlab.io", "pages.dev", "workers.dev", "vercel.app", "netlify.app",
        "herokuapp.com", "amazonaws.com", "cloudfront.net", "azurewebsites.net", "duckdns.org", "ngrok-free.app",
        "ngrok.app", "ngrok.io", "trycloudflare.com", "r2.dev", "wixsite.com", "square.site", "firebaseapp.com",
        "web.app", "blogspot.com", "onrender.com", "fly.dev", "appspot.com", "glitch.me", "notion.site",
        "myshopify.com",
    ]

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
