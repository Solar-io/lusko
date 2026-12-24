// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6 (F11). Clipboard watcher: the decision half. OFF by default. When the pasteboard
// gains an http(s) URL the user may want ("copied a video link, download?"), the app shows a
// non-modal prompt. This file decides whether to prompt; the polling is in
// `Live/LuskoDLClipboardController.swift`.
//
// Two modes: `.listedSites` (a small editable allowlist, the default) and `.anyLink`. There is no
// big site list on purpose: yt-dlp already knows which pages it can handle.
//
// TEST-LINKED and PURE.

import Foundation

struct LuskoDLClipboardSettings: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable { case listedSites, anyLink }

    var enabled = false
    var mode = Mode.listedSites
    var sites = LuskoDLClipboardSettings.defaultSites

    static let defaultSites = ["youtube.com", "youtu.be", "vimeo.com", "twitch.tv", "dailymotion.com", "soundcloud.com"]

    /// Read from a JSON blob; anything unreadable is the default (disabled).
    static func decode(_ data: Data?) -> LuskoDLClipboardSettings {
        guard let data, let value = try? JSONDecoder().decode(LuskoDLClipboardSettings.self, from: data) else {
            return LuskoDLClipboardSettings()
        }
        return value
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
}

enum LuskoDLClipboardPolicy {
    /// Asked before the text is read: a copy marked concealed or short-lived, or one from a "never learn from" app, is not looked at.
    static func mayRead(types: [String], declaredSource: String?, frontApps: Set<String>, sourceURL: String?,
                        defaults: UserDefaults = .standard) -> Bool {
        TextSnippetSupport.savableClipboardText("", types: types) != nil
            && !LuskoNeverLearn.refusesCopy(declaredSource: declaredSource, frontApps: frontApps, sourceURL: sourceURL, in: defaults)
    }

    /// The pasteboard text is a link to offer, or nil. Never offers when disabled.
    static func candidate(text: String?, settings: LuskoDLClipboardSettings) -> URL? {
        guard settings.enabled, let text else { return nil }
        guard case .success(let url) = LuskoDLInput.validate(text) else { return nil }
        switch settings.mode {
        case .anyLink: return url
        case .listedSites:
            guard let host = url.host?.lowercased() else { return nil }
            let listed = settings.sites.contains { site in
                let s = site.lowercased().trimmingCharacters(in: .whitespaces)
                return !s.isEmpty && (host == s || host.hasSuffix("." + s))
            }
            return listed ? url : nil
        }
    }
}

/// Remembers what was last seen so one copy prompts once, and what was on the pasteboard when
/// the watcher started never prompts.
struct LuskoDLClipboardTracker: Sendable {
    private var lastChangeCount: Int
    private var lastOffered: URL?

    /// `changeCount` of the pasteboard at the moment watching begins.
    init(startingChangeCount: Int) { lastChangeCount = startingChangeCount }

    mutating func consider(changeCount: Int, text: String?, settings: LuskoDLClipboardSettings) -> URL? {
        guard changeCount != lastChangeCount else { return nil }
        lastChangeCount = changeCount
        guard let url = LuskoDLClipboardPolicy.candidate(text: text, settings: settings), url != lastOffered else { return nil }
        lastOffered = url
        return url
    }
}
