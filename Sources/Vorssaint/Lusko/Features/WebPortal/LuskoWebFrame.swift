// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The web app window's frame (Lusko app windows, docs/design/apps, "Web apps"): a thin Lusko title bar and a rail of web app tiles,
// with the web app inside keeping its own look. PURE and TEST-LINKED: Foundation only. The frame itself is drawn by
// `Surface/LuskoWebFrameView.swift`, which needs Lusko's palette and so is app-only.
//
//   * `LuskoWebUnread`: the unread count a page puts in its title, "(3) Notes", which a tile shows as a badge.
//   * `LuskoWebWindowSwitch`: what a click on a rail tile does, so a web app is never in two windows at once.
//   * `LuskoWebTileLetters`: a tile's letters until the page offers an icon.
//   * `LuskoWebAddress`: the short address beside the lock, "example.com/notes".

import Foundation

enum LuskoWebUnread {
    /// The count a page announces in its title: "(3) Inbox", "[3] Inbox", "Inbox (3)", "(99+) Inbox". Nil for no count, zero, or a title
    /// whose brackets hold anything but a number ("Notes (draft)").
    static func count(fromTitle title: String?) -> Int? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        if let first = title.first, first == "(" || first == "[" {
            let close: Character = first == "(" ? ")" : "]"
            if let end = title.firstIndex(of: close), let value = number(title[title.index(after: title.startIndex)..<end]) { return value }
        }
        if title.last == ")", let open = title.lastIndex(of: "(") {
            return number(title[title.index(after: open)..<title.index(before: title.endIndex)])
        }
        return nil
    }

    /// What the badge says: the count, or "99+".
    static func badge(_ count: Int) -> String { count > 99 ? "99+" : String(count) }

    private static func number(_ text: Substring) -> Int? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasSuffix("+") { digits.removeLast() }
        guard !digits.isEmpty, digits.count <= 6, digits.allSatisfy(\.isASCII), let value = Int(digits), value > 0 else { return nil }
        return value
    }
}

/// A click on a rail tile. One window per web app, at most (`LuskoWebWindows`): a web app that already has a window of its own is brought
/// forward there rather than shown twice.
enum LuskoWebWindowSwitch: Equatable {
    /// This window already shows it.
    case stay
    /// It has its own window: bring that one forward.
    case focusItsWindow
    /// Show it in this window, in place of the one showing now.
    case showHere

    static func plan(showing: String, target: String, openRecordIDs: Set<String>) -> LuskoWebWindowSwitch {
        if target == showing { return .stay }
        return openRecordIDs.contains(target) ? .focusItsWindow : .showHere
    }
}

/// The tile's letters when the page has offered no icon yet: the first letter of each of the first two words, or the first letter, in
/// the case the name is written in ("notes" stays "n").
enum LuskoWebTileLetters {
    static func letters(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        guard let first = words.first?.first else { return "?" }
        if words.count > 1, let second = words[1].first { return String(first) + String(second) }
        return String(first)
    }
}

/// The address the title bar shows: the host without "www.", its port if it has one, and the path without a trailing slash. No scheme,
/// query or fragment, which is where tokens live.
enum LuskoWebAddress {
    static func short(_ url: URL?) -> String? {
        guard let url, let host = url.host(), !host.isEmpty else { return nil }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var path = url.path(percentEncoded: false)
        while path.hasSuffix("/") { path.removeLast() }
        return bare + (url.port.map { ":\($0)" } ?? "") + path
    }
}
