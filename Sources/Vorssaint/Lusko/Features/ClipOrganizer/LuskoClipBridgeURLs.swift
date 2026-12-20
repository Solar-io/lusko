// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R14 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.11, S18; design gap G54). Excluded URLs. TEST-LINKED and Foundation plus AppKit
// only, like the rest of the bridge, because both lines sit in `captureIfChanged`, which `Tests/generate_sources.py` copies into the capture fixture.
//
//   line 9   captureIfChanged, on the pasteboard lane   -> `LuskoClipBridge.noteSourceURL(_:changeCount:)`  the page a copy came from, if the browser said
//   line 10  captureIfChanged, before `promote`         -> `LuskoClipBridge.isExcludedSource(changeCount:)`  true means upstream drops the copy
//
// Only some browsers write where a copy came from (Chromium based ones: Chrome, Brave, Edge, Arc, and the like, in the flavour below). A copy with
// no source URL is captured as normal. Matching is local: nothing here leaves the Mac. A copy that matches never reaches upstream's list, so it
// never reaches the store. Like the other lines, both are inert unless the feature is installed and its store opened.

import AppKit
import Foundation

extension NSPasteboard.PasteboardType {
    /// The flavour Chromium based browsers add to a copy: the address of the page it was copied from.
    static let luskoSourceURL = NSPasteboard.PasteboardType("org.chromium.source-url")
}

/// The excluded URL list and the rule that matches it. Pure.
///
/// A pattern is a host, optionally with a path: `example.com`, `bank.example.com/account`, `*.example.com`, `https://example.com/private`.
///   * the host matches itself and every subdomain of it (`example.com` covers `www.example.com`);
///   * a path matches only that folder and what is under it, at a whole-segment boundary (`/account` covers `/account/2` but not `/accounts`);
///   * the scheme, a leading `*.`, a port, a query and a fragment in a pattern are ignored; case is ignored.
enum LuskoClipURLExclusion {
    /// Copy Haste caps its list at 20 (design gap G54).
    static let maxPatterns = 20

    struct Pattern: Equatable {
        let host: String
        let path: [String]
    }

    /// One pattern, or nil for blank, spaced or hostless text.
    static func parse(_ raw: String) -> Pattern? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        if text.hasPrefix("*.") { text = String(text.dropFirst(2)) }
        if let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }) { text = String(text[..<cut]) }
        var parts = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard var host = parts.first else { return nil }
        parts.removeFirst()
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, !host.hasPrefix(".") else { return nil }
        return Pattern(host: host, path: parts)
    }

    /// The list as it is kept: parsed ones only, written back cleanly, no repeats, the first `maxPatterns`.
    static func normalised(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in raw {
            guard let pattern = parse(item) else { continue }
            let text = ([pattern.host] + pattern.path).joined(separator: "/")
            if seen.insert(text).inserted { out.append(text) }
            if out.count == maxPatterns { break }
        }
        return out
    }

    /// True when `url` falls under any pattern. An address that does not parse as a web address never matches.
    static func matches(url raw: String, patterns: [String]) -> Bool {
        guard !patterns.isEmpty else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              var host = components.host?.lowercased(), !host.isEmpty else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        let segments = components.path.lowercased().split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        for item in patterns {
            guard let pattern = parse(item) else { continue }
            guard host == pattern.host || host.hasSuffix("." + pattern.host) else { continue }
            if segments.starts(with: pattern.path) { return true }
        }
        return false
    }
}

enum LuskoClipExclusionDefaults {
    /// The excluded URL list: an array of strings in the patterns above, at most 20.
    static let excludedURLsKey = "mixer.clip.excludedURLs"

    static func list(_ defaults: UserDefaults = .standard) -> [String] {
        LuskoClipURLExclusion.normalised(defaults.stringArray(forKey: excludedURLsKey) ?? [])
    }

    static func setList(_ list: [String], _ defaults: UserDefaults = .standard) {
        defaults.set(LuskoClipURLExclusion.normalised(list), forKey: excludedURLsKey)
    }

    /// What the settings text says, verbatim.
    static let explanation = "Copies from these sites are not kept. Only some browsers say where a copy came from (Chrome, Brave, Edge, Arc and other Chromium browsers); a copy that does not say is kept as usual. Matching happens on this Mac."
}

private let sourceURLLock = NSLock()
private var lastSourceURL: (changeCount: Int, url: String?)?

extension LuskoClipBridge {
    /// Line 9. Runs on upstream's pasteboard lane, so it only stores. `url` is nil when the copy carries no source address.
    static func noteSourceURL(_ url: String?, changeCount: Int) {
        sourceURLLock.lock(); lastSourceURL = (changeCount, url); sourceURLLock.unlock()
    }

    /// Line 10. Main thread, after upstream decided the copy is not an excluded app's or a secret. True drops it. The count has to be the one the
    /// source URL was read with, so a URL left from an earlier copy can never exclude a later one.
    static func isExcludedSource(changeCount: Int) -> Bool {
        guard isEngaged else { return false }
        sourceURLLock.lock(); let noted = lastSourceURL; sourceURLLock.unlock()
        guard let noted, noted.changeCount == changeCount, let url = noted.url else { return false }
        return LuskoClipURLExclusion.matches(url: url, patterns: LuskoClipExclusionDefaults.list(defaults))
    }
}
