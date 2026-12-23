// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share Files: drop files, get a link. A copy goes to "Lusko Shared" in the person's own cloud (a Cloud Mount
// account, through the same rclone helper), and the link goes to the clipboard. Lusko hosts no files.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`). The engine is here and blocks its calling thread. `Live/` has the
// observable service, the menu bar icon and its popover's window; `Surface/` has the views. Ships UNINSTALLED; the
// first install gives it its own menu bar icon, once. `LuskoShareService.start()` runs at every launch, installed or
// not, because what was shared still has to end.

import Foundation

enum LuskoShareFilesFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "shareFiles",
        group: .tools,
        symbolName: "arrow.up.doc",
        title: LuskoShareStrings.english.title,
        summary: LuskoShareStrings.english.summary,
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "shareFiles",
        panelSectionID: "shareFiles",
        isInstanced: false)
}

/// The short-link service (lusko.io/s).
enum LuskoShareLinkService {
    /// THE switch. While false, Lusko never contacts lusko.io: links are the provider's own full links.
    /// On since 2026-12-23, when lusko.io/s went live.
    static let luskoIsLive = true
    static let luskoServer = "https://lusko.io/s"

    /// The server to ask for a short link, or nil for none. `configured` is a self-hoster's or a test's server.
    /// S3 links are signed and only go to a server someone configured themselves.
    static func server(provider: LuskoCloudProviderKind, configured: String?, luskoIsLive: Bool = luskoIsLive) -> URL? {
        if let configured = configured?.trimmingCharacters(in: .whitespaces), !configured.isEmpty {
            // Someone who named their own server never has a link sent anywhere else instead.
            guard let url = URL(string: configured), isUsableServer(url) else { return nil }
            if url.host?.lowercased().hasSuffix("lusko.io") == true {
                return luskoIsLive && provider != .s3 ? url : nil
            }
            return url
        }
        guard luskoIsLive, provider != .s3 else { return nil }
        return URL(string: luskoServer)
    }

    /// https, or plain http to this Mac only.
    static func isUsableServer(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.query == nil else { return false }
        if url.scheme == "https" { return true }
        return url.scheme == "http" && (host == "127.0.0.1" || host == "localhost")
    }
}

/// How long a share lives. Counted from the share, or from the moment it is changed.
enum LuskoShareExpiry: String, CaseIterable, Sendable {
    case day, week, month, never

    var seconds: TimeInterval? {
        switch self {
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .never: return nil
        }
    }

    func date(from now: Date) -> Date? { seconds.map { now.addingTimeInterval($0) } }

    /// What an account can keep. S3 links are signed and stop working after 7 days, so nothing longer is offered.
    static func choices(for provider: LuskoCloudProviderKind) -> [LuskoShareExpiry] {
        provider == .s3 ? [.day, .week] : allCases
    }

    /// This choice, or the longest one the account can keep.
    func allowed(for provider: LuskoCloudProviderKind) -> LuskoShareExpiry {
        Self.choices(for: provider).contains(self) ? self : .week
    }
}

enum LuskoShareDefaults {
    static let expiryKey = "mixer.shareFiles.expiry"
    static let zipKey = "mixer.shareFiles.zip"
    static let accountKey = "mixer.shareFiles.account"
    /// Account id -> S3 bucket.
    static let bucketsKey = "mixer.shareFiles.buckets"
    /// A self-hosted or test link server. Deliberately NOT registered, so a settings backup cannot carry one in.
    static let linkServerKey = "mixer.shareFiles.linkServer"
    static let shortLinksKey = "mixer.shareFiles.shortLinks"
    /// Set once the first install has placed the icon, so turning the icon off lasts.
    static let ownIconPlacedKey = "mixer.shareFiles.ownIconPlaced"

    static var registered: [String: Any] {
        [expiryKey: LuskoShareExpiry.never.rawValue, zipKey: false, accountKey: "", bucketsKey: [String: String](),
         shortLinksKey: true, ownIconPlacedKey: false]
    }

    static func expiry(_ defaults: UserDefaults = .standard) -> LuskoShareExpiry {
        defaults.string(forKey: expiryKey).flatMap(LuskoShareExpiry.init(rawValue:)) ?? .never
    }
}

enum LuskoShareFilesPlacement {
    /// The first install puts the icon in the menu bar: dropping files on it is what the tool is for.
    @discardableResult
    static func placeOnFirstInstall(isInstalled: Bool, in defaults: UserDefaults = .standard,
                                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard isInstalled, !defaults.bool(forKey: LuskoShareDefaults.ownIconPlacedKey) else { return false }
        defer { defaults.set(true, forKey: LuskoShareDefaults.ownIconPlacedKey) }
        guard LuskoMenuPlacement.mode(for: LuskoShareFilesFeature.id, in: defaults) == .off else { return false }
        return LuskoMenuPlacement.set(.ownIcon, for: LuskoShareFilesFeature.id, in: defaults,
                                      persistentDomain: persistentDomain)
    }
}
