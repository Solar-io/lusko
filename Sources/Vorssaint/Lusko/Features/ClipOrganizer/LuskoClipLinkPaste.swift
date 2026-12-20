// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R1 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, G51). What a link row shows and what paste sends, decided in one place so the two cannot
// disagree. With `mixer.clip.cleanLinks` on (the default, S14) both are the cleaned link; with it off both are the original; Option-Return sends the other
// one. A body with several links is cleaned line by line and keeps its line structure. Text that is not a link is never touched. Pure and TEST-LINKED.
//
// A paste whose text was changed here arms no rich one-shot (`LuskoClipRichPlan.payload(textRewritten:)`): the stored HTML would put the trackers back.

import Foundation

enum LuskoClipLinkPaste {
    /// The rules of the URL Cleaner, the same ones its own surfaces use.
    static func currentRules(_ defaults: UserDefaults = .standard) -> URLCleaning.Rules {
        URLCleaning.rules(globalNames: defaults.string(forKey: DefaultsKey.urlCleanerCustomParameters),
                          siteNames: defaults.string(forKey: DefaultsKey.urlCleanerSiteParameters),
                          disabledNames: defaults.string(forKey: DefaultsKey.urlCleanerDisabledParameters))
    }

    /// The body with every line that is a web link cleaned. Line breaks, blank lines and the spaces around a link stay as they were; a line that is not a
    /// link is left alone.
    static func text(_ body: String, rules: URLCleaning.Rules) -> String {
        body.components(separatedBy: "\n").map { line -> String in
            let lead = line.prefix(while: \.isWhitespace)
            let trail = String(line.reversed().prefix(while: \.isWhitespace).reversed())
            let core = line.dropFirst(lead.count).dropLast(trail.count)
            guard !core.isEmpty, let cleaned = URLCleaning.clean(String(core), rules: rules) else { return line }
            return String(lead) + cleaned.url + trail
        }.joined(separator: "\n")
    }

    /// For each item, the text paste must send in place of its stored body, or nil when the stored body goes as it is. Only link rows are ever rewritten.
    /// `other` is Option-Return: the version the setting did not choose. A result equal to the body is nil, so "was anything rewritten" is a plain `!= nil`.
    static func texts(items: [LuskoClipItem], enabled: Bool, other: Bool, rules: URLCleaning.Rules) -> [String?] {
        let cleaning = enabled != other
        return items.map { item in
            guard cleaning, item.row.kind == .text, item.row.column == "link", let body = item.body else { return nil }
            let cleaned = text(body, rules: rules)
            return cleaned == body ? nil : cleaned
        }
    }

    /// The address a link row shows: the first link, cleaned when the setting is on and as copied when it is off. It is the first line of what `texts` sends.
    static func shown(row: LuskoClipRow, enabled: Bool, rules: URLCleaning.Rules) -> String {
        let token = row.preview.split(whereSeparator: \.isWhitespace).first.map(String.init)
        guard enabled else { return token ?? row.cleanURL ?? row.preview }
        // A preview is cut at a fixed length, so a lone address that fills it may be incomplete and cleaning it could cut a parameter in half. The stored
        // clean address is then the better source.
        let mayBeCut = row.preview.count >= LuskoClipSchema.previewCharacters && token?.count == row.preview.count
        let original = (mayBeCut ? row.cleanURL : token) ?? row.cleanURL ?? row.preview
        return URLCleaning.clean(original, rules: rules)?.url ?? original
    }
}
