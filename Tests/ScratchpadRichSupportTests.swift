// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// The view-free rules behind the rich editor: line-start shortcuts, list
/// numbering, the format bar's pressed state and the text-format strings.
enum ScratchpadRichSupportTests {
    typealias Rich = ScratchpadRichText

    static func run(_ expect: (Bool, String) -> Void) {
        shortcuts(expect)
        numbering(expect)
        formatState(expect)
        strings(expect)
    }

    private static func shortcuts(_ expect: (Bool, String) -> Void) {
        func style(_ prefix: String) -> Rich.BlockStyle? { ScratchpadRichShortcut.blockStyle(forLinePrefix: prefix) }
        expect(style("#")?.kind == .h1 && style("##")?.kind == .h2 && style("###")?.kind == .h3, "shortcut: headings")
        expect(style("-")?.kind == .bullet && style("*")?.kind == .bullet && style("+")?.kind == .bullet, "shortcut: bullets")
        expect(style("1.")?.kind == .numbered && style("1.")?.ordinal == nil, "shortcut: 1. starts a numbered list")
        expect(style("4.")?.ordinal == 4 && style("12.")?.ordinal == 12, "shortcut: another number keeps its start")
        expect(style("[]")?.kind == .task && style("[ ]")?.checked == false && style("[x]")?.checked == true, "shortcut: tasks")
        expect(style(">")?.kind == .quote && style(">")?.depth == 1, "shortcut: quote")
        for notAShortcut in ["", "####", "--", "a.", "1", "0.", "2024.", "1)", "-a", "#a", "x", "[", "[xx]", "1.5", ".", "٣."] {
            expect(style(notAShortcut) == nil, "shortcut: \(notAShortcut.debugDescription) is just text")
        }
    }

    private static func numbering(_ expect: (Bool, String) -> Void) {
        typealias S = Rich.BlockStyle
        let styles: [S] = [
            S(kind: .numbered), S(kind: .numbered), S(kind: .numbered, depth: 1), S(kind: .numbered, depth: 1),
            S(kind: .numbered), S(kind: .paragraph), S(kind: .numbered, ordinal: 5), S(kind: .bullet),
            S(kind: .numbered), S(kind: .numbered, depth: 1), S(kind: .bullet, depth: 1), S(kind: .numbered, depth: 1),
        ]
        let labels = Rich.numberLabels(for: styles)
        expect(labels == [1, 2, 1, 2, 3, nil, 5, nil, 1, 1, nil, 1], "numbering: runs restart after a break and per depth (\(labels))")
        expect(Rich.numberLabels(for: []).isEmpty, "numbering: nothing to number")
    }

    private static func formatState(_ expect: (Bool, String) -> Void) {
        var bold = Rich.Inline(); bold.bold = true; bold.color = .blue
        let rich = Rich(string: "word more\nline two", spans: [Rich.Span(start: 0, length: 4, inline: bold)],
                        blocks: [Rich.Block(start: 0, length: 9, style: .init(kind: .task, checked: false))])
        let on = ScratchpadRichFormatState(rich: rich, selection: NSRange(location: 0, length: 4), typing: nil)
        expect(on.bold && on.task && on.color == .blue && !on.italic && !on.heading && on.highlight == nil, "state: bold blue task")
        let off = ScratchpadRichFormatState(rich: rich, selection: NSRange(location: 10, length: 0), typing: nil)
        expect(!off.bold && !off.task && off.color == nil, "state: plain second line")
        var typing = Rich.Inline(); typing.italic = true
        let typed = ScratchpadRichFormatState(rich: rich, selection: NSRange(location: 10, length: 0), typing: typing)
        expect(typed.italic && !typed.bold, "state: an empty selection shows the typing style")
        let both = ScratchpadRichFormatState(rich: rich, selection: NSRange(location: 0, length: 14), typing: nil)
        expect(!both.bold && !both.task, "state: a selection over a plain line shows the shared marks only")
    }

    private static func strings(_ expect: (Bool, String) -> Void) {
        let english = FeatureStrings.scratchpad(.enUS)
        expect(english.textFormatCaption.lowercased().contains("markdown") && english.textFormatCaption.lowercased().contains("highlight"),
               "strings: the caption says Markdown drops colours and highlights")
        for color in ScratchpadTextColor.allCases { expect(!english.name(of: color).isEmpty, "strings: a name for \(color.rawValue)") }
        for highlight in ScratchpadHighlight.allCases { expect(!english.name(of: highlight).isEmpty, "strings: a name for \(highlight.rawValue)") }
        let marks: [ScratchpadRichMark] = [.bold, .italic, .underline, .strike, .code, .link(nil), .color(nil), .highlight(nil),
                                           .heading, .bullet, .numbered, .task, .quote, .clear]
        expect(Set(marks.map { english.label(for: $0) }).count == marks.count, "strings: every bar button has its own label")
        expect(ScratchpadTextFormat.sanitized(nil) == .rich && ScratchpadTextFormat.sanitized("markdown") == .markdown
               && ScratchpadTextFormat.sanitized("junk") == .rich, "setting: rich is the default and junk reads as rich")
    }
}
