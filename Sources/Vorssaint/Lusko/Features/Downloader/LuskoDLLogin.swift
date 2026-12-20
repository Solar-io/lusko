// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, F14. "Use logins from browser": which browser yt-dlp may read cookies from, for sites that
// need a signed-in account (docs/lusko/WPI-DOWNLOADER.md §2 F14, §4.5).
//
// SECURITY RULES this file enforces (each has a test that fails when it is broken):
//   * The value that reaches yt-dlp's `--cookies-from-browser` is ONE of five fixed names from this
//     enum. It is never free text, never `browser:profile`, never a path, so it can neither become a
//     flag (`--exec=x`) nor point yt-dlp at an arbitrary cookie database (`chrome:/etc`).
//   * A config.json value that is not one of the five falls back to "None".
//   * Lusko never reads, copies, stores or logs a cookie: yt-dlp (the child) reads the browser's own
//     store at download time. The only thing a job remembers is the browser's NAME.
//
// Not offered: a browser PROFILE name (`chrome:Profile 2`). yt-dlp's default profile is the one a
// person is signed in to in almost every case, and a free-text profile is exactly the input the rules
// above exist to keep out.
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLBrowser: Codable, Equatable, Sendable, CaseIterable {
    case chrome, brave, safari, firefox, edge

    /// The ONLY strings ever passed to `--cookies-from-browser`. Spelled out (not `rawValue`) so
    /// renaming a case can never change what is sent to the child.
    var ytdlpName: String {
        switch self {
        case .chrome:  return "chrome"
        case .brave:   return "brave"
        case .safari:  return "safari"
        case .firefox: return "firefox"
        case .edge:    return "edge"
        }
    }

    var storageValue: String { ytdlpName }

    init?(storageValue: String) {
        guard let match = Self.allCases.first(where: { $0.storageValue == storageValue }) else { return nil }
        self = match
    }

    var title: String {
        switch self {
        case .chrome:  return "Chrome"
        case .brave:   return "Brave"
        case .safari:  return "Safari"
        case .firefox: return "Firefox"
        case .edge:    return "Edge"
        }
    }

    /// Chrome-family browsers keep their cookie key in the macOS Keychain ("<Browser> Safe Storage").
    var asksForKeychain: Bool { self == .chrome || self == .brave || self == .edge }

    // Codable as the storage string; an unknown value throws, and `LuskoDLOptions.init(from:)`
    // turns that into "none" rather than a guess.
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let browser = LuskoDLBrowser(storageValue: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown browser"))
        }
        self = browser
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageValue)
    }
}

enum LuskoDLLoginStrings {
    static let sectionTitle = "Sites that need a login"
    static let label = "Use logins from browser"
    static let none = "None"
    static let note = "Reading a browser's logins needs Full Disk Access for Lusko on newer macOS. Chrome, Brave and Edge also ask for macOS Keychain access (\u{201C}Safe Storage\u{201D}) the first time. Cookies are read by the downloader while it downloads; Lusko never copies or stores them."

    // Failure reasons that depend on the setting.
    static let loginNoBrowser = "This video needs you to be signed in. Choose a browser under \u{201C}Use logins from browser\u{201D} in Settings, sign in to the site there, and try again."
    static func loginWithBrowser(_ browser: LuskoDLBrowser) -> String {
        "This video needs you to be signed in, and \(browser.title) does not seem to be signed in to this site. Sign in there and try again."
    }
    static func cookiesUnreadable(_ browser: LuskoDLBrowser?) -> String {
        guard let browser else { return "Lusko could not read the browser's saved logins." }
        switch browser {
        case .safari:
            return "Lusko could not read Safari's cookies. Give Lusko Full Disk Access in System Settings, Privacy & Security, and try again."
        case .chrome, .brave, .edge:
            return "Lusko could not read \(browser.title)'s cookies. Newer macOS blocks this without asking: open Full Disk Access below, turn on Lusko, then try again. If macOS asks about \(browser.title) Safe Storage, choose Always Allow."
        case .firefox:
            return "Lusko could not read Firefox's cookies. Check Firefox is installed and signed in. If it is, open Full Disk Access below, turn on Lusko, then try again."
        }
    }
}
