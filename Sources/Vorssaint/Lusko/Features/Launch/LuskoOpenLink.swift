// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L. The strict parser, the rate gate and the host router for `mixer://`.
//
// THREAT. Any web page, in any browser or in Lusko's own portal, can fire a `mixer://` link. So an
// open link may only BRING SOMETHING TO THE FRONT. It has no parameters, nothing it names can be
// installed or enabled on demand, and the gate drops a page that loops it. There is no
// `mixer://pair`, `mixer://toggle` or anything else that changes state (same rule as
// LuskoDLIntake, which confirms or refuses everything unpaired).

import Foundation

enum LuskoOpenLinkRejection: Error, Equatable, Sendable {
    case tooLong, notLuskoLink, unknownHost
    case userinfo, port, query, fragment
    case encodedPath, badPath, unknownKind, badID
    /// The address starts a recording (the microphone), which only the person may do: hotkey,
    /// command bar or settings. A link from a page or another app never can.
    case userOnly
}

/// The URL schemes the app answers to. Links the app and the browser extension generate use
/// `lusko://`; `mixer://` stays accepted so links written before the rename keep working.
enum LuskoURLScheme {
    static let primary = "lusko"
    static let accepted: Set<String> = ["lusko", "mixer"]

    static func accepts(_ scheme: String?) -> Bool {
        guard let scheme else { return false }
        return accepted.contains(scheme.lowercased())
    }
}

enum LuskoOpenLink {
    static let maxLength = 256
    /// Items a link must never start. Their settings page stays linkable.
    static let userOnlyIDs: Set<String> = ["dictation", "otp", "meetingNotes"]

    static func parse(_ text: String) -> Result<LuskoModuleAddress, LuskoOpenLinkRejection> {
        guard text.utf8.count <= maxLength else { return .failure(.tooLong) }
        guard let c = URLComponents(string: text), LuskoURLScheme.accepts(c.scheme) else {
            return .failure(.notLuskoLink)
        }
        guard c.host?.lowercased() == "open" else { return .failure(.unknownHost) }
        if c.user != nil || c.password != nil { return .failure(.userinfo) }
        if c.port != nil { return .failure(.port) }
        if c.query != nil { return .failure(.query) }
        if c.fragment != nil { return .failure(.fragment) }
        // Decoding is never applied to the path: an encoded `..` or `/` is refused, not interpreted.
        if c.percentEncodedPath.contains("%") { return .failure(.encodedPath) }
        let parts = c.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        // "/web/web.solve" splits as ["", "web", "web.solve"]
        guard parts.count == 3, parts[0].isEmpty else { return .failure(.badPath) }
        guard let kind = LuskoModuleKind(rawValue: String(parts[1])) else { return .failure(.unknownKind) }
        guard let address = LuskoModuleAddress(kind: kind, id: String(parts[2])) else {
            return .failure(.badID)
        }
        if kind != .settings, userOnlyIDs.contains(address.id) { return .failure(.userOnly) }
        return .success(address)
    }
}

/// At most one open per module per second, and ten per rolling minute overall. Past that the open is
/// DROPPED (and logged by the caller), never queued, so a page cannot build a backlog of windows.
struct LuskoOpenGate: Sendable {
    enum Decision: Equatable, Sendable {
        case allow
        case dropped(Reason)
    }
    enum Reason: Equatable, Sendable { case moduleTooSoon, tooManyOverall }

    let perModuleInterval: TimeInterval
    let overallLimit: Int
    let overallWindow: TimeInterval
    private var lastByModule: [LuskoModuleAddress: Date] = [:]
    private var recent: [Date] = []

    init(perModuleInterval: TimeInterval = 1, overallLimit: Int = 10, overallWindow: TimeInterval = 60) {
        self.perModuleInterval = perModuleInterval
        self.overallLimit = overallLimit
        self.overallWindow = overallWindow
    }

    mutating func evaluate(_ address: LuskoModuleAddress, at now: Date) -> Decision {
        if let last = lastByModule[address], now.timeIntervalSince(last) < perModuleInterval {
            return .dropped(.moduleTooSoon)
        }
        recent = recent.filter { now.timeIntervalSince($0) < overallWindow }
        if recent.count >= overallLimit { return .dropped(.tooManyOverall) }
        recent.append(now)
        lastByModule[address] = now
        return .allow
    }
}

/// Which handler a `mixer://` link goes to. Pure so the dispatch table is tested, not just the
/// parsers behind it.
enum LuskoURLRoute: Equatable, Sendable {
    case download, open, unknown

    static func classify(_ url: URL) -> LuskoURLRoute {
        guard LuskoURLScheme.accepts(url.scheme) else { return .unknown }
        switch url.host?.lowercased() {
        case "download": return .download
        case "open": return .open
        default: return .unknown
        }
    }
}
