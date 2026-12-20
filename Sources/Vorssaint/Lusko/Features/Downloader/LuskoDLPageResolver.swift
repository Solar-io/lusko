// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I. The page resolver: for single-page apps whose STATIC html names a decoy video and whose
// real video is only known after the page's own scripts run (docs/lusko/WPI-DOWNLOADER.md "Page
// resolver"). The pure half: which media ids a rendered page mentions, which one is the right one,
// what to call it, and which hosts opt in.
//
// Rules (each has a test that fails when it is broken):
//   * Candidates are Wistia ids seen in the RENDERED page's resource urls and html
//     (`/embed/medias/<id>`, `/embed/iframe/<id>`, `wistia_async_<id>`). A manifest url such as
//     `deliveries/…m3u8` is not an id source.
//   * Ids that also appear in the RAW static html are the decoy and are dropped, unless nothing
//     else was found.
//   * Of what is left, the LONGEST duration wins (this drops a seconds-long teaser). A candidate
//     whose duration is unknown ranks below any known one; ties go to the one seen last.
//   * No candidate means nil, and the queue falls back to the pasted url exactly as before.
//   * Only hosts in `LuskoDLRenderedHosts` are ever rendered.
//
// TEST-LINKED and PURE.

import Foundation

// MARK: - Opt-in hosts

enum LuskoDLRenderedHosts {
    /// Opt-in: a host here is loaded in a web view before the probe.
    static let hosts: [String] = ["bitcoin.live"]

    /// The host itself or a subdomain of it; `evilbitcoin.live` is not a match.
    static func matches(_ url: URL) -> Bool {
        baseHost(of: url) != nil
    }

    /// The listed host a url belongs to (`www.bitcoin.live` -> `bitcoin.live`).
    static func baseHost(of url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        return hosts.first { host == $0 || host.hasSuffix("." + $0) }
    }
}

// MARK: - Snapshot and outcome

/// What the live web view saw. Plain strings so the model is testable without AppKit.
struct LuskoDLPageSnapshot: Equatable, Sendable {
    /// The page as the server sent it (no scripts run).
    var staticHTML: String
    /// `document.documentElement.outerHTML` after the page settled.
    var renderedHTML: String
    /// `performance.getEntriesByType('resource')` names.
    var resourceURLs: [String]
    /// Candidate page titles (document.title, og:title, h1), best first.
    var titles: [String]
}

struct LuskoDLCandidate: Equatable, Sendable {
    let id: String
    let duration: Double?
}

enum LuskoDLResolution: Equatable, Sendable {
    /// `id` is the media to download; `title` a clean page title when the page had one.
    case resolved(id: String, title: String?)
    /// The rendered page named nothing usable.
    case noCandidates
    /// The only media found is the one the static html names: the page did not reveal its real
    /// video, which is what a signed-out visitor sees.
    case onlyDecoy
    /// The best media found is a seconds-long teaser (shorter than `LuskoDLPageResolver.minimumRealDuration`):
    /// the page showed what a signed-out visitor gets.
    case onlyTeaser
}

// MARK: - Model

enum LuskoDLPageResolver {
    /// Real ids are 10 lowercase letters and digits; a looser bound keeps a future format working
    /// while still refusing anything that could carry a path or a flag.
    static func isSafeID(_ id: String) -> Bool {
        guard (6...32).contains(id.count) else { return false }
        return id.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
        }
    }

    private static let patterns = [
        "/embed/medias/([A-Za-z0-9]+)",
        "/embed/iframe/([A-Za-z0-9]+)",
        "wistia_async_([A-Za-z0-9]+)",
    ]

    /// Wistia ids in `text`, in order of first appearance, without repeats.
    static func wistiaIDs(in text: String) -> [String] {
        var found: [(Int, String)] = []
        let whole = NSRange(text.startIndex..., in: text)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: whole) {
                guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { continue }
                let id = String(text[range])
                if isSafeID(id) { found.append((match.range.location, id)) }
            }
        }
        var seen = Set<String>(), ordered: [String] = []
        for (_, id) in found.sorted(by: { $0.0 < $1.0 }) where seen.insert(id).inserted { ordered.append(id) }
        return ordered
    }

    /// Candidate ids of a rendered page: resource urls first (in load order, so a later real video
    /// comes after an earlier teaser), then ids that only the html mentions.
    static func candidateIDs(of snapshot: LuskoDLPageSnapshot) -> [String] {
        var seen = Set<String>(), ordered: [String] = []
        let fromResources = snapshot.resourceURLs.flatMap { wistiaIDs(in: $0) }
        for id in fromResources + wistiaIDs(in: snapshot.renderedHTML) where seen.insert(id).inserted {
            ordered.append(id)
        }
        return ordered
    }

    /// The decoy ids: everything the raw html names.
    static func staticIDs(of snapshot: LuskoDLPageSnapshot) -> [String] { wistiaIDs(in: snapshot.staticHTML) }

    /// Seconds. The signed-out teaser on bitcoin.live is 5.07 s; a pick shorter than this is not a post's video.
    static let minimumRealDuration: Double = 10

    /// Rules (b) and (c). `candidates` are in the order they were seen.
    static func choose(staticIDs: [String], candidates: [LuskoDLCandidate]) -> String? {
        guard !candidates.isEmpty else { return nil }
        let decoys = Set(staticIDs)
        let real = candidates.filter { !decoys.contains($0.id) }
        let pool = real.isEmpty ? candidates : real
        var best: LuskoDLCandidate?
        for candidate in pool {
            guard let current = best else { best = candidate; continue }
            if (candidate.duration ?? -1) >= (current.duration ?? -1) { best = candidate }
        }
        return best?.id
    }

    /// Everything but the duration probe, as one decision for the queue and the tests.
    static func resolution(snapshot: LuskoDLPageSnapshot, candidates: [LuskoDLCandidate], pageURL: URL) -> LuskoDLResolution {
        guard !candidates.isEmpty, let id = choose(staticIDs: staticIDs(of: snapshot), candidates: candidates) else {
            return .noCandidates
        }
        if Set(staticIDs(of: snapshot)).contains(id) { return .onlyDecoy }
        // A known duration under the floor is the teaser. An unknown one is given the benefit of the doubt.
        if let duration = candidates.first(where: { $0.id == id })?.duration, duration < minimumRealDuration {
            return .onlyTeaser
        }
        return .resolved(id: id, title: cleanTitle(snapshot.titles, host: pageURL.host))
    }

    // MARK: Media url and title

    /// The url yt-dlp is given for a resolved id. The page url is the referer, not the target.
    static func mediaURL(id: String) -> URL? {
        guard isSafeID(id) else { return nil }
        return URL(string: "https://fast.wistia.com/embed/medias/" + id)
    }

    /// The first title that is clean: not empty, not just the site name, with a trailing
    /// "| <site>" tag removed. Anything else is left for yt-dlp to name.
    static func cleanTitle(_ candidates: [String], host: String?) -> String? {
        let site = (host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
        let siteWord = site.split(separator: ".").first.map(String.init) ?? site
        for raw in candidates {
            var title = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if let range = title.range(of: #"\s+[|\x{2013}\x{2014}-]\s+[^|\x{2013}\x{2014}-]*$"#, options: .regularExpression) {
                let tail = title[range].lowercased()
                if !siteWord.isEmpty, tail.contains(siteWord) { title = String(title[..<range.lowerBound]) }
            }
            title = title.trimmingCharacters(in: .whitespaces)
            let lowered = title.lowercased()
            if title.isEmpty || lowered == site || lowered == siteWord { continue }
            return String(title.prefix(200))
        }
        return nil
    }

    /// A file-name stem made of plain characters only. `%` is refused (it would be expanded in the
    /// output template) and a path separator can never survive. nil when nothing usable is left.
    static func filenameStem(_ title: String) -> String? {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ._-,'")
        let cleaned = String(title.filter { allowed.contains($0) })
            .split(whereSeparator: { $0 == " " }).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ._-"))
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(100))
    }
}

// MARK: - Referer

enum LuskoDLReferer {
    /// The only value that reaches `--referer`: an http(s) url with a host and no whitespace or
    /// control characters, so it can neither become a flag nor a second argument.
    static func validated(_ text: String?) -> String? {
        guard let text, !text.isEmpty, text.count <= 2048,
              text.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value != 127 }),
              let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return text
    }
}

// MARK: - Seams

/// Loads a page and reports what it saw. The app installs the web-view implementation.
protocol LuskoDLPageSniffing: Sendable {
    func sniff(pageURL: URL) async -> LuskoDLPageSnapshot?
}

/// What the queue gets back: the media to fetch, the referer to send, and a title if the page had one.
struct LuskoDLResolvedPage: Equatable, Sendable {
    let mediaURL: URL
    let referer: URL
    let title: String?
}

enum LuskoDLPageResolution {
    /// At most this many ids are probed; a page that embeds more is not a single post.
    static let maxCandidates = 8

    /// `probeDuration` asks the engine for one id's duration (nil when it cannot say).
    /// `onOutcome` hears the decision, so the app can offer a sign-in when the page revealed nothing.
    static func resolve(pageURL: URL, sniffer: any LuskoDLPageSniffing,
                        probeDuration: @Sendable (URL) async -> Double?,
                        onOutcome: @Sendable (LuskoDLResolution) -> Void = { _ in }) async -> LuskoDLResolvedPage? {
        guard LuskoDLRenderedHosts.matches(pageURL), let snapshot = await sniffer.sniff(pageURL: pageURL) else { return nil }
        var candidates: [LuskoDLCandidate] = []
        for id in LuskoDLPageResolver.candidateIDs(of: snapshot).prefix(maxCandidates) {
            if Task.isCancelled { return nil }
            guard let url = LuskoDLPageResolver.mediaURL(id: id) else { continue }
            candidates.append(LuskoDLCandidate(id: id, duration: await probeDuration(url)))
        }
        let outcome = LuskoDLPageResolver.resolution(snapshot: snapshot, candidates: candidates, pageURL: pageURL)
        onOutcome(outcome)
        guard case .resolved(let id, let title) = outcome, let media = LuskoDLPageResolver.mediaURL(id: id) else { return nil }
        return LuskoDLResolvedPage(mediaURL: media, referer: pageURL, title: title)
    }
}

// MARK: - Words

enum LuskoDLPageStrings {
    /// The failure shown when an opted-in page did not reveal its real video.
    static func signInRequired(host: String?) -> String {
        "Sign in to \(host ?? "the site") first: Lusko Settings \u{2192} Downloader \u{2192} Sign in to sites\u{2026}, then press Retry."
    }
    static let signInSection = "Sites that hide the video until you sign in"
    static let signInButton = "Sign in to sites\u{2026}"
    static let signInNote = "Some sites only show the real video to a signed-in visitor. Lusko loads those pages in its own private browser window. Sign in there once and it stays signed in for the Downloader. Lusko never sees your password."
    /// The first site a person is offered; the window can go anywhere from there.
    static let signInStartURL = "https://bitcoin.live/"
    static func signInHint(host: String) -> String {
        "The page at \(host) did not show its video. If it needs a login, choose \u{201C}Sign in to sites\u{201D} in Settings, sign in, then retry."
    }
}
