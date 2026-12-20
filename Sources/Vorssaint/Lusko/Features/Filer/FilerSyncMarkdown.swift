// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Markdown to the sync server's HTML and back (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.2). TEST-LINKED, Foundation only. A port of the sync server's own `md2html` and `html2text`
// with the same rules, so a note Filer makes reads the same as one made through the sync server's connector: h1 is clamped to h2/h3 (h1 renders enormous in the sync server),
// everything is escaped, only http(s) links are links, and `![](url)` is NOT converted to a picture (the app attaches pictures itself).

import Foundation

enum FilerSyncMarkdown {
    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    private static let code = regex("`([^`]+)`")
    private static let strong = regex("\\*\\*([^*]+)\\*\\*")
    private static let emphasis = regex("(^|[^*])\\*([^*]+)\\*")
    private static let link = regex("\\[([^\\]]+)\\]\\((https?:[^)\\s\"'<>]+)\\)")
    private static let heading = regex("^(#{1,6})\\s+(.*)$")
    private static let bullet = regex("^[-*]\\s+(.*)$")
    private static let numbered = regex("^\\d+\\.\\s+(.*)$")
    private static let quote = regex("^>\\s?(.*)$")

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Attribute-safe escaping: the same set as the sync server's own `escHtml`.
    static func attributeEscape(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func replace(_ re: NSRegularExpression, in text: String, with template: String) -> String {
        re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    private static func groups(_ re: NSRegularExpression, in text: String) -> [String]? {
        guard let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static func inline(_ text: String) -> String {
        var out = escape(text)
        out = replace(code, in: out, with: "<code>$1</code>")
        out = replace(strong, in: out, with: "<strong>$1</strong>")
        out = replace(emphasis, in: out, with: "$1<em>$2</em>")
        out = replace(link, in: out, with: "<a href=\"$2\">$1</a>")
        return out
    }

    static func html(from markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        var out: [String] = []
        var list: String?
        var fence = false
        var buffer: [String] = []
        func closeList() { if let open = list { out.append("</\(open)>"); list = nil } }
        for raw in lines {
            var l = raw
            while l.last?.isWhitespace == true { l.removeLast() }
            if l.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if fence { out.append("<pre><code>" + escape(buffer.joined(separator: "\n")) + "</code></pre>"); buffer = []; fence = false } else { closeList(); fence = true }
                continue
            }
            if fence { buffer.append(l); continue }
            if let m = groups(heading, in: l) {
                closeList()
                let level = min(3, max(2, m[0].count))
                out.append("<h\(level)>" + inline(m[1]) + "</h\(level)>")
            } else if let m = groups(bullet, in: l) {
                if list != "ul" { closeList(); out.append("<ul>"); list = "ul" }
                out.append("<li>" + inline(m[0]) + "</li>")
            } else if let m = groups(numbered, in: l) {
                if list != "ol" { closeList(); out.append("<ol>"); list = "ol" }
                out.append("<li>" + inline(m[0]) + "</li>")
            } else if let m = groups(quote, in: l) {
                closeList()
                out.append("<blockquote>" + inline(m[0]) + "</blockquote>")
            } else if l.trimmingCharacters(in: .whitespaces).isEmpty {
                closeList()
                out.append("<div><br></div>")
            } else {
                closeList()
                out.append("<div>" + inline(l) + "</div>")
            }
        }
        closeList()
        if fence && !buffer.isEmpty { out.append("<pre><code>" + escape(buffer.joined(separator: "\n")) + "</code></pre>") }
        return out.joined(separator: "\n")
    }

    static func text(from html: String) -> String {
        var out = html
        out = out.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        out = out.replacingOccurrences(of: "(?i)</(div|p|h[1-6]|li|tr)>", with: "\n", options: .regularExpression)
        out = out.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, plain) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] { out = out.replacingOccurrences(of: entity, with: plain) }
        out = out.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
