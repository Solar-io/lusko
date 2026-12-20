// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.3). PURE: which clips may be shown to an AI at all, and what of a link may leave. Foundation
// plus upstream's `ClipboardHistorySensitiveText`, TEST-LINKED.
//
// Every check runs at SEND time, never at capture, because the lists change. An item is excluded when ANY of the rules below matches, and the first
// that does is the reason stored. Two rules are deliberately independent of every capture setting:
//   * the sensitive-text check runs whether or not "skip sensitive text" is on for capture. That filter is off by default, so an unmarked password can
//     already be in history, and the AI path must not depend on the capture filter having caught it;
//   * the secret scan is our own and local: PEM headers, known key prefixes, JWT shape, Luhn-valid card numbers, US SSN shape.
// Only text, code and links are eligible. Images, files and colours never are, and rich payloads are not looked at here at all: this file is given an
// item's plain `body` and nothing else.

import Foundation

enum LuskoClipPrivacy {
    /// Why an item was kept out. The raw value is what is stored with the proposal row (a code, never content).
    enum Exclusion: String, CaseIterable, Equatable, Sendable {
        case notEligible, tooShort, sensitiveText, secret, passwordManager, excludedApp, aiNever, excludedCollection
    }

    /// What the check needs to know about one clip. Never a rich payload, a path or the picture itself (a picture is only flagged here).
    struct Candidate: Equatable, Sendable {
        var id: String
        var column: String
        var kindIsText: Bool
        /// A copied picture. It goes only to a provider that looks at pictures on this Mac (the batch asks); its text rules do not apply, the rest do.
        var isPicture = false
        var body: String?
        var cleanURL: String?
        var sourceBundleID: String?
        var aiNever: Bool
        var inExcludedCollection: Bool
    }

    static let minimumCharacters = 8
    static let eligibleColumns: Set<String> = ["text", "code", "link"]

    /// Password managers whose copies must never be sent. Compiled in, and checked against the bundle id written with the row, so a row captured
    /// from one of them is kept out even if the concealed mark was missing. Ids are lower-cased for comparison.
    static let passwordManagerBundleIDs: Set<String> = [
        "com.1password.1password", "com.1password.1password7", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.agilebits.onepassword4", "com.agilebits.onepassword-osx-helper", "com.bitwarden.desktop", "com.lastpass.lastpass",
        "com.lastpass.lastpassmacdesktop", "org.keepassxc.keepassxc", "com.keepassium.keepassium", "com.dashlane.dashlanephonefinal",
        "com.dashlane.dashlane", "in.sinew.enpass-desktop", "com.apple.passwords", "com.nordsec.nordpass", "com.proton.pass.desktop",
        "com.roboform.roboform", "com.stickypassword.stickypassword", "com.devolutions.remotedesktopmanager", "com.mseven.msecuremac",
        "com.kaspersky.password-manager", "com.zoho.vault",
    ]

    /// The first rule that keeps `item` out of a request, or nil when it may be sent. Order is the order of §8.3.
    static func exclusion(for item: Candidate, excludedApps: [String]) -> Exclusion? {
        if item.isPicture {
            // A picture has no text to scan; where it came from and the person's own marks still keep it out.
            if item.kindIsText { return .notEligible }
        } else {
            guard item.kindIsText, eligibleColumns.contains(item.column) else { return .notEligible }
            let text = sendableText(of: item) ?? ""
            if text.count < minimumCharacters { return .tooShort }
            // Whether or not capture's own filter is on: this must not depend on it.
            if let body = item.body, ClipboardHistorySensitiveText.looksSensitive(body.trimmingCharacters(in: .whitespacesAndNewlines)) { return .sensitiveText }
            if let body = item.body, looksLikeSecret(body) { return .secret }
        }
        if let source = item.sourceBundleID?.lowercased(), passwordManagerBundleIDs.contains(source) { return .passwordManager }
        if let source = item.sourceBundleID?.lowercased(), excludedApps.contains(where: { $0.lowercased() == source }) { return .excludedApp }
        if item.aiNever { return .aiNever }
        if item.inExcludedCollection { return .excludedCollection }
        return nil
    }

    /// What of an item may leave before the character budget: a link is host and path only, everything else is its text.
    static func sendableText(of item: Candidate) -> String? {
        if item.column == "link" { return item.cleanURL.flatMap(hostAndPath) }
        return item.body?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `host/path` of a link: no scheme, no login, no port, and nothing after `?` or `#`, since a query string carries tokens.
    static func hostAndPath(_ link: String) -> String? {
        guard let components = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        var path = components.percentEncodedPath
        if path == "/" { path = "" }
        return host + path
    }

    // MARK: The local secret scan

    private static let keyPrefixes = [
        "AKIA", "ASIA", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_", "glpat-", "xoxb-", "xoxp-", "xoxa-", "xoxs-", "sk-ant-", "sk-proj-", "sk_live_",
        "sk_test_", "rk_live_", "pk_live_", "AIza", "ya29.", "SG.", "shpat_", "npm_", "dop_v1_", "hf_",
    ]
    private static let pemHeader = try? NSRegularExpression(pattern: #"-----BEGIN [A-Z0-9 ]*(?:PRIVATE KEY|CERTIFICATE|PGP PRIVATE KEY BLOCK)-----"#)
    private static let jwtShape = try? NSRegularExpression(pattern: #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}"#)
    private static let ssnShape = try? NSRegularExpression(pattern: #"(?<![\d-])(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}(?![\d-])"#)
    private static let cardShape = try? NSRegularExpression(pattern: #"(?<![\d])(?:\d[ -]?){12,18}\d(?![\d])"#)
    private static let prefixToken = try? NSRegularExpression(pattern: #"[A-Za-z0-9_.\-]{12,}"#)

    static func looksLikeSecret(_ text: String) -> Bool {
        let whole = NSRange(text.startIndex..., in: text)
        if pemHeader?.firstMatch(in: text, range: whole) != nil { return true }
        if jwtShape?.firstMatch(in: text, range: whole) != nil { return true }
        if ssnShape?.firstMatch(in: text, range: whole) != nil { return true }
        for match in cardShape?.matches(in: text, range: whole) ?? [] {
            guard let range = Range(match.range, in: text) else { continue }
            let digits = text[range].filter(\.isNumber)
            if (13...19).contains(digits.count), luhnValid(String(digits)) { return true }
        }
        for match in prefixToken?.matches(in: text, range: whole) ?? [] {
            guard let range = Range(match.range, in: text) else { continue }
            let token = text[range]
            if keyPrefixes.contains(where: { token.hasPrefix($0) }) { return true }
        }
        return false
    }

    static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        for (index, character) in digits.reversed().enumerated() {
            guard let value = character.wholeNumberValue else { return false }
            if index % 2 == 1 {
                let doubled = value * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += value
            }
        }
        return sum % 10 == 0 && !digits.isEmpty
    }
}
