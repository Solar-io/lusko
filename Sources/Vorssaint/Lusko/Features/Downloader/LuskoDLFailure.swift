// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. Turns yt-dlp's stderr into a reason a person can act on (docs/lusko/WPI-DOWNLOADER.md
// F7). The raw text never reaches the UI: it can carry URLs with tokens in them.
//
// Precedence matters and is pinned by tests: a site that is unsupported also prints "Unable to
// download webpage", and a geo block is also an HTTP 403, so the SPECIFIC reasons are checked
// before the 403 one, and that before the generic network one. Only `ERROR:` lines are read when there are any, because
// yt-dlp's `WARNING:` lines mention the same words (for instance, a missing ffmpeg warning).
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLFailure: String, Codable, Equatable, Sendable, CaseIterable {
    case unsupportedURL
    case loginRequired
    case geoBlocked
    case ffmpegMissing
    case unavailable
    /// The site says the media is DRM protected, which nothing here can or should undo.
    case drmProtected
    case network
    /// The site answered HTTP 403: it was reached and said no, which is not a connection problem.
    case siteRefused
    /// yt-dlp had no working JavaScript runtime for the site's challenge.
    case jsRuntimeMissing
    case engineMissing
    /// D4: the download finished but the file is not what the chosen profile promised.
    case profileUnmet
    /// F14: the chosen browser's cookies could not be read (Keychain refused, Safari without Full
    /// Disk Access, browser or profile not found).
    case cookiesUnreadable
    /// Page resolver: an opted-in site's page did not show its real video, which is what a
    /// signed-out visitor gets. The job is failed instead of downloading the decoy.
    case signInRequired
    case other

    /// What the person reads. F14: the two login-related reasons depend on the browser the job used.
    /// `host` names the site for `.signInRequired`.
    func reason(browser: LuskoDLBrowser?, host: String? = nil) -> String {
        switch self {
        case .signInRequired:
            return LuskoDLPageStrings.signInRequired(host: host)
        case .loginRequired:
            return browser.map(LuskoDLLoginStrings.loginWithBrowser) ?? LuskoDLLoginStrings.loginNoBrowser
        case .cookiesUnreadable:
            return LuskoDLLoginStrings.cookiesUnreadable(browser)
        default:
            return reason
        }
    }

    var reason: String {
        switch self {
        case .unsupportedURL: return LuskoDLStrings.unsupportedURL
        case .loginRequired:  return LuskoDLStrings.loginRequired
        case .geoBlocked:     return LuskoDLStrings.geoBlocked
        case .ffmpegMissing:  return LuskoDLStrings.ffmpegMissing
        case .unavailable:    return LuskoDLStrings.unavailable
        case .drmProtected:   return LuskoDLStrings.drmProtected
        case .network:        return LuskoDLStrings.network
        case .siteRefused:    return LuskoDLStrings.siteRefused
        case .jsRuntimeMissing: return LuskoDLStrings.jsRuntimeMissing
        case .engineMissing:  return LuskoDLStrings.engineMissing
        case .profileUnmet:   return LuskoDLProfileStrings.profileUnmet
        case .cookiesUnreadable: return LuskoDLLoginStrings.cookiesUnreadable(nil)
        case .signInRequired: return LuskoDLPageStrings.signInRequired(host: nil)
        case .other:          return LuskoDLStrings.other
        }
    }

    /// A retry can help only for these. A private video stays private. A login failure is retryable
    /// because the person may now have chosen a browser or granted the permission (F14).
    var isRetryable: Bool { self == .network || self == .other || self == .loginRequired || self == .cookiesUnreadable
        || self == .signInRequired || self == .siteRefused || self == .jsRuntimeMissing }

    // Ordered: first match wins. Lowercased substrings.
    private static let table: [(LuskoDLFailure, [String])] = [
        (.unsupportedURL, ["unsupported url", "is not a valid url", "no suitable extractor"]),
        // SoundCloud: "ERROR: [soundcloud] 1: This video is DRM protected".
        (.drmProtected, ["is drm protected"]),
        (.ffmpegMissing, ["ffmpeg not found", "ffmpeg is not installed", "ffprobe and ffmpeg not found",
                          "ffmpeg or avconv", "unable to find ffmpeg"]),
        (.loginRequired, ["sign in to confirm", "login required", "log in", "private video", "this video is private",
                          "members-only", "members only", "requires authentication", "age-restricted",
                          "confirm your age", "use --cookies"]),
        (.geoBlocked, ["not available in your country", "geo restriction", "geo-restricted", "geo restricted",
                       "blocked it in your country", "not made this video available in your country"]),
        (.unavailable, ["video unavailable", "has been removed", "no longer available", "this video does not exist",
                        "account associated with this video has been terminated"]),
        (.siteRefused, ["http error 403"]),
        (.network, ["unable to download", "temporary failure in name resolution", "timed out", "connection reset",
                    "connection refused", "network is unreachable", "http error 5", "getaddrinfo",
                    "nodename nor servname", "no address associated", "the internet connection appears to be offline",
                    "ssl", "remote end closed connection", "incompleteread"]),
    ]

    // Exact fragments from yt-dlp 2026.08.19 (`yt_dlp/cookies.py`), lowercased; see docs section 12.
    //   Safari without Full Disk Access:  ERROR: [Errno 1] Operation not permitted: '.../Cookies.binarycookies'
    //   Keychain refused (Chrome family): WARNING: find-generic-password failed
    //                                     WARNING: cannot decrypt v10 cookies: no key found
    //   Wrong key:                        WARNING: failed to decrypt cookie (AES-CBC) ...
    //   Browser not installed / no data:  ERROR: could not find firefox cookies database in '...'
    private static let cookieErrorNeedles = [
        "binarycookies", "cookies database in", "could not find safari cookies database",
    ]
    private static let cookieWarningNeedles = [
        "find-generic-password failed", "cannot decrypt v10 cookies", "cannot decrypt v11 cookies",
        "failed to decrypt cookie",
    ]

    // yt-dlp says these as WARNINGs; the run then dies on a 403 or with no usable format.
    private static let jsRuntimeWarningNeedles = ["no supported javascript runtime", "challenge solving failed"]

    /// Classify yt-dlp's stderr (or stdout tail) from a failed run.
    static func classify(stderr: String) -> LuskoDLFailure {
        let lines = stderr.split(whereSeparator: \.isNewline).map(String.init)
        let errors = lines.filter { $0.hasPrefix("ERROR:") }
        let haystack = (errors.isEmpty ? lines : errors).joined(separator: "\n").lowercased()
        guard !haystack.isEmpty else { return .other }
        // F14. The ERROR-line cookie failures (Safari permission, no cookie database) win outright.
        // The Keychain/decrypt messages are only WARNINGs, so they decide the reason only when the
        // run otherwise failed as "login required" or unclassified: that login error is their
        // consequence. A removed video or a dead network with the same warning keeps its own reason.
        if cookieErrorNeedles.contains(where: { haystack.contains($0) }) { return .cookiesUnreadable }
        let everything = lines.joined(separator: "\n").lowercased()
        let cookieWarning = cookieWarningNeedles.contains(where: { everything.contains($0) })
        let noRuntime = jsRuntimeWarningNeedles.contains(where: { everything.contains($0) })
        for (failure, needles) in table where needles.contains(where: { haystack.contains($0) }) {
            if noRuntime && failure == .siteRefused { return .jsRuntimeMissing }
            return cookieWarning && failure == .loginRequired ? .cookiesUnreadable : failure
        }
        if cookieWarning { return .cookiesUnreadable }
        return noRuntime ? .jsRuntimeMissing : .other
    }
}
