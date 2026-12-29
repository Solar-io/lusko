// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Adding a site from its address (WEB-PORTAL-REDESIGN §6.3). PURE and TEST-LINKED: Foundation only. The fetch itself
// is `Live/LuskoWebSiteCheck.swift`, which is app-only; everything it decides is here.
//
//   * The name: the web app manifest's `short_name`, then its `name`, then `og:site_name`, then `application-name`,
//     then the host ("abc.com" is "ABC").
//   * The icon: apple-touch-icon, then the manifest's icons, then the page's own icon links, then /favicon.ico.
//   * The record id: `web.<host>`, made unique.
//   * Which of a record's options live only in the config file, for the one-line note on its row.

import Foundation

/// What checking an address found. `nil` from a checker means the address did not answer.
struct LuskoWebSiteCheckResult: Equatable, Sendable {
    /// The name the site gives itself, or nil when it gives none (the host is used then).
    var name: String?
    /// The logo, already scaled for the menu bar and the settings row.
    var iconData: Data?
}

enum LuskoWebSiteMetadata {
    // MARK: Page

    struct Page: Equatable {
        var siteName: String?
        var applicationName: String?
        var manifestURL: URL?
        var appleTouchIcons: [URL] = []
        var icons: [URL] = []
    }

    struct Manifest: Equatable {
        var shortName: String?
        var name: String?
        var icons: [URL] = []
    }

    /// Reads the `<meta>` and `<link>` tags a page names itself and its icons with. Regex over tags rather than a
    /// parser: only these few attributes matter, and a page that hides them gets the host as its name.
    static func parsePage(_ html: String, baseURL: URL) -> Page {
        var page = Page()
        var sizedIcons: [(URL, Int)] = []
        for tag in tags(in: html, named: ["meta", "link"]) {
            let attributes = self.attributes(of: tag.body)
            if tag.name == "meta" {
                let key = (attributes["property"] ?? attributes["name"])?.lowercased()
                let content = attributes["content"].map(plainName)
                if key == "og:site_name", page.siteName == nil, let content, !content.isEmpty { page.siteName = content }
                if key == "application-name", page.applicationName == nil, let content, !content.isEmpty {
                    page.applicationName = content
                }
                continue
            }
            guard let rel = attributes["rel"]?.lowercased(), let href = attributes["href"],
                  let url = URL(string: decodeEntities(href), relativeTo: baseURL)?.absoluteURL, isFetchableFromPage(url) else { continue }
            let rels = Set(rel.split(separator: " ").map(String.init))
            if rels.contains("manifest") {
                if page.manifestURL == nil { page.manifestURL = url }
            } else if rels.contains("apple-touch-icon") || rels.contains("apple-touch-icon-precomposed") {
                page.appleTouchIcons.append(url)
            } else if rels.contains("icon"), !isVector(url) {
                sizedIcons.append((url, largestSize(attributes["sizes"])))
            }
        }
        page.icons = sizedIcons.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
        return page
    }

    /// The parts of a web app manifest that name the site and draw it. Icons come largest first, but none bigger
    /// than 512 px is preferred over a smaller one: it would only be scaled down.
    static func parseManifest(_ data: Data, baseURL: URL) -> Manifest? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var manifest = Manifest()
        manifest.shortName = (object["short_name"] as? String).map(plainName).flatMap { $0.isEmpty ? nil : $0 }
        manifest.name = (object["name"] as? String).map(plainName).flatMap { $0.isEmpty ? nil : $0 }
        let icons = (object["icons"] as? [[String: Any]]) ?? []
        let sized: [(URL, Int)] = icons.compactMap { icon in
            guard let src = icon["src"] as? String,
                  let url = URL(string: src, relativeTo: baseURL)?.absoluteURL, isFetchableFromPage(url), !isVector(url) else { return nil }
            if let purpose = icon["purpose"] as? String, purpose.contains("monochrome") { return nil }
            return (url, largestSize(icon["sizes"] as? String))
        }
        manifest.icons = sized.sorted { lhs, rhs in
            let l = lhs.1 > 512 ? -lhs.1 : lhs.1
            let r = rhs.1 > 512 ? -rhs.1 : rhs.1
            return l > r
        }.map(\.0)
        return manifest
    }

    // MARK: Name

    /// The derivation order of §6.3, then the host.
    static func name(manifest: Manifest?, page: Page?, host: String) -> String {
        for candidate in [manifest?.shortName, manifest?.name, page?.siteName, page?.applicationName] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return hostName(host)
    }

    /// "abc.com" is "ABC", "www.wikipedia.org" is "Wikipedia", "grafana.corp.example" is "Grafana". Three letters or
    /// fewer read as an acronym.
    static func hostName(_ host: String) -> String {
        let label = siteLabel(host)
        guard !label.isEmpty else { return host }
        if label.count <= 3, label.allSatisfy(\.isLetter) { return label.uppercased() }
        return label.prefix(1).uppercased() + label.dropFirst()
    }

    /// The label that names a host: the first one of its registrable domain ("abc" for www.abc.com), the first
    /// label of an intranet name, or the whole host for an IP address.
    static func siteLabel(_ host: String) -> String {
        let lower = host.lowercased()
        if let domain = LuskoWebURLInput.registrableDomain(lower) {
            let bare = lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
            // A subdomain other than www names the site better than its parent ("grafana.corp.example").
            if bare != domain, let first = bare.split(separator: ".").first { return String(first) }
            return String(domain.split(separator: ".").first ?? Substring(domain))
        }
        if lower == "localhost" || lower.first?.isNumber == true || lower.hasPrefix("[") { return lower }
        return String(lower.split(separator: ".").first ?? Substring(lower))
    }

    // MARK: Icon

    /// The icons worth trying, best first, without repeats.
    static func iconCandidates(page: Page?, manifest: Manifest?, siteURL: URL) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        let fallback = URL(string: "/favicon.ico", relativeTo: siteURL)?.absoluteURL
        for url in (page?.appleTouchIcons ?? []) + (manifest?.icons ?? []) + (page?.icons ?? []) + [fallback].compactMap({ $0 })
        where isFetchable(url) && seen.insert(url.absoluteString).inserted {
            result.append(url)
        }
        return result
    }

    // MARK: Record id

    /// `web.<host label>`, with `-2`, `-3` … when that id is taken.
    static func recordID(forHost host: String, taken: Set<String>) -> String {
        let label = siteLabel(host)
        let slug = String(label.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = "web." + (slug.isEmpty ? "site" : slug)
        guard taken.contains(base) else { return base }
        var suffix = 2
        while taken.contains("\(base)-\(suffix)") { suffix += 1 }
        return "\(base)-\(suffix)"
    }

    // MARK: Config-only options

    /// What a record sets that the settings page does not show, in plain words, for "Also set in the config file:".
    static func configOnlyOptions(_ record: LuskoWebAppRecord) -> [String] {
        var options: [String] = []
        if record.environments.count > 1 {
            options.append(String(format: LuskoToolWords.text("%@ addresses (%@)"), "\(record.environments.count)", record.environments.map(\.name).joined(separator: ", ")))
        }
        if record.environments.contains(where: \.allowsInsecureTLS) { options.append(LuskoToolWords.text("certificate checks off")) }
        if record.userAgent != .default { options.append(LuskoToolWords.text("browser identity")) }
        if record.environments.contains(where: {
            !LuskoWebURLInput.isDefaultAllowedHosts($0.allowedHosts, for: $0.url)
        }) {
            options.append(LuskoToolWords.text("sites allowed in the panel"))
        }
        if record.externalLinkPolicy == .ask { options.append(LuskoToolWords.text("ask before opening other sites")) }
        let symbol = record.symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !symbol.isEmpty, symbol != LuskoWebAppRecord.defaultSymbolName { options.append(LuskoToolWords.text("menu bar symbol")) }
        return options
    }

    // MARK: Pieces

    private struct Tag { let name: String; let body: String }

    private static func tags(in html: String, named names: Set<String>) -> [Tag] {
        // The head is where these live; stop well before a long body.
        let head = String(html.prefix(400_000))
        guard let regex = try? NSRegularExpression(pattern: #"<(meta|link)\b([^>]*)>"#, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(head.startIndex..., in: head)
        return regex.matches(in: head, range: range).compactMap { match in
            guard let nameRange = Range(match.range(at: 1), in: head),
                  let bodyRange = Range(match.range(at: 2), in: head) else { return nil }
            let name = head[nameRange].lowercased()
            return names.contains(name) ? Tag(name: name, body: String(head[bodyRange])) : nil
        }
    }

    private static func attributes(of body: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"([A-Za-z_:][A-Za-z0-9_:.\-]*)\s*=\s*("([^"]*)"|'([^']*)'|([^\s"'>]+))"#) else { return [:] }
        var result: [String: String] = [:]
        let range = NSRange(body.startIndex..., in: body)
        for match in regex.matches(in: body, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: body) else { continue }
            let value = [3, 4, 5].lazy.compactMap { Range(match.range(at: $0), in: body) }.first.map { String(body[$0]) } ?? ""
            let key = body[keyRange].lowercased()
            if result[key] == nil { result[key] = value }
        }
        return result
    }

    /// Longest name a site may give itself; a page's say stops here.
    static let maxNameLength = 60

    /// A name as the site gave it, made safe to show and store: entities decoded, control characters and line
    /// breaks turned into spaces, runs of space collapsed, cut to `maxNameLength`.
    static func plainName(_ text: String) -> String {
        let decoded = decodeEntities(text)
        let flattened = String(decoded.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : Character($0)
        })
        let collapsed = flattened.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > maxNameLength else { return collapsed }
        return String(collapsed.prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Only http and https are ever fetched: a page cannot point the check at `file:`, `data:` or an app scheme.
    /// Other hosts are fine (logos often live on a CDN).
    static func isFetchable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host() ?? "").isEmpty
    }

    /// The URL the page is read against after redirects. A public address that redirected onto this Mac or its local
    /// network keeps the typed address, so the page's links and the /favicon.ico fallback are not aimed at local hosts.
    static func checkBase(typed: URL, final: URL?) -> URL {
        guard let final, isFetchable(final) else { return typed }
        if isLocalNetworkHost(final.host() ?? ""), !isLocalNetworkHost(typed.host() ?? "") { return typed }
        return final
    }

    /// Whether one redirect hop is followed: http(s) only, and never from a public host onto this Mac or its local network.
    /// A host is local when it, or any address it resolves to, is; from a public host, a name that resolves to nothing is
    /// refused too. No DNS-rebinding protection: the fetch resolves the name again, so one that answers differently the
    /// second time gets through.
    static func mayRedirect(from: URL?, to: URL?, resolve: (String) -> [String] = resolvedAddresses) -> Bool {
        guard let from, let to, isFetchable(to) else { return false }
        func isLocal(_ url: URL) -> Bool {
            let host = url.host() ?? ""
            return isLocalNetworkHost(host) || resolve(host).contains(where: isLocalNetworkHost)
        }
        if isLocal(from) { return true }
        let host = to.host() ?? ""
        let addresses = resolve(host)
        return !isLocalNetworkHost(host) && !addresses.isEmpty && !addresses.contains(where: isLocalNetworkHost)
    }

    /// Every address the system resolver gives for `host`, as numbers. Empty when it gives none. Blocks while it asks.
    static func resolvedAddresses(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        return sequence(first: list, next: { $0?.pointee.ai_next }).compactMap { entry in
            guard let info = entry?.pointee else { return nil }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(info.ai_addr, info.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            return String(cString: name)
        }
    }

    /// For a URL the PAGE supplied (manifest and icon links), not the address the user typed: http(s), and not a
    /// literal host on this Mac or its local network, so a page cannot aim the check at the router or a local service.
    /// No lookup here, a page may hold any number of links: names are resolved only for what is fetched (`mayRedirect`).
    static func isFetchableFromPage(_ url: URL) -> Bool {
        isFetchable(url) && !isLocalNetworkHost(url.host() ?? "")
    }

    /// Most icon candidates one check tries.
    static let maxIconFetches = 5

    /// The icons to try, in order: the first few candidates, less any a public page may not reach (`mayRedirect`).
    static func iconsToFetch(page: Page?, manifest: Manifest?, siteURL: URL, resolve: (String) -> [String] = resolvedAddresses) -> [URL] {
        iconCandidates(page: page, manifest: manifest, siteURL: siteURL).prefix(maxIconFetches)
            .filter { mayRedirect(from: siteURL, to: $0, resolve: resolve) }
    }

    /// `localhost`, `*.localhost`, `*.local`, and IP literals in loopback, link-local, private, CGNAT/tailnet
    /// (100.64/10) and the IPv6 equivalents (::1, fc00::/7, fe80::/10, and IPv4-mapped forms of the above).
    static func isLocalNetworkHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        while host.hasSuffix(".") { host.removeLast() }
        if host.isEmpty || host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        if let v4 = ipv4(host) { return isLocalIPv4(v4) }
        var v6 = in6_addr()
        let zoneless = String(host.split(separator: "%", maxSplits: 1).first ?? Substring(host))
        guard inet_pton(AF_INET6, zoneless, &v6) == 1 else { return false }
        let b = withUnsafeBytes(of: &v6) { Array($0) }
        if b[0..<15].allSatisfy({ $0 == 0 }) && (b[15] == 1 || b[15] == 0) { return true }   // ::1 and ::
        if b[0] & 0xFE == 0xFC { return true }                                                // fc00::/7
        if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return true }                                // fe80::/10
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {             // ::ffff:a.b.c.d
            return isLocalIPv4((b[12], b[13], b[14], b[15]))
        }
        return false
    }

    /// Every IPv4 spelling the resolver accepts, not just the dotted quad: "2130706433", "127.1" and "0x7f000001"
    /// are all 127.0.0.1 (inet_aton's legacy forms).
    private static func ipv4(_ host: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        guard !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == "." || $0 == "x") }) else {
            return nil
        }
        var v4 = in_addr()
        guard inet_aton(host, &v4) == 1 else { return nil }
        let b = withUnsafeBytes(of: &v4) { Array($0) }
        return (b[0], b[1], b[2], b[3])
    }

    private static func isLocalIPv4(_ a: (UInt8, UInt8, UInt8, UInt8)) -> Bool {
        switch a.0 {
        case 0, 10, 127: return true                       // this network, private, loopback
        case 169: return a.1 == 254                        // link-local
        case 172: return (16...31).contains(a.1)           // private
        case 192: return a.1 == 168                        // private
        case 100: return (64...127).contains(a.1)          // CGNAT, tailnets
        default: return false
        }
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    /// The largest edge in a `sizes` value ("16x16 32x32", "any"); 0 when unknown.
    private static func largestSize(_ sizes: String?) -> Int {
        guard let sizes else { return 0 }
        return sizes.lowercased().split(separator: " ").compactMap { size in
            size.split(separator: "x").first.flatMap { Int($0) }
        }.max() ?? 0
    }

    /// The menu bar and the row draw bitmaps; an SVG or a mask icon is skipped.
    private static func isVector(_ url: URL) -> Bool {
        url.path.lowercased().hasSuffix(".svg")
    }
}

/// Refuses a redirect before it is requested, so the check never reaches a local host a public site pointed it at.
/// The refused 3xx is then the answer.
final class LuskoWebRedirectGuard: NSObject, URLSessionTaskDelegate {
    private let resolve: @Sendable (String) -> [String]

    init(resolve: @escaping @Sendable (String) -> [String] = { LuskoWebSiteMetadata.resolvedAddresses($0) }) {
        self.resolve = resolve
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(LuskoWebSiteMetadata.mayRedirect(from: response.url, to: request.url, resolve: resolve) ? request : nil)
    }
}
