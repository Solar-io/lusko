// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What a format-bar button does to a rich note, as a pure function: the note
// and the selection in, the new note out. The editor only applies the result,
// so every rule here is testable without a view.

import Foundation

enum ScratchpadRichMark: Equatable {
    case bold, italic, underline, strike, code
    /// nil removes the link. Anything but http, https or mailto is refused.
    case link(String?)
    /// nil is "default colour".
    case color(ScratchpadTextColor?)
    /// nil is "no highlight".
    case highlight(ScratchpadHighlight?)
    /// Cycles h1, h2, h3, plain, going by the first selected line.
    case heading
    case bullet, numbered, task, quote, codeBlock
    /// Removes every inline mark in the selection and the block style of its lines.
    case clear
}

struct ScratchpadRichEdit: Equatable {
    var rich: ScratchpadRichText
    var selection: NSRange
    /// With an empty selection, what text typed next should look like.
    var typing: ScratchpadRichText.Inline?
}

extension ScratchpadRichText {
    // MARK: Lines

    /// UTF-16 start and end (before the newline) of every line.
    var lineRanges: [(start: Int, end: Int)] {
        let units = Array(string.utf16)
        var result: [(Int, Int)] = []
        var start = 0
        for (index, unit) in units.enumerated() where unit == 10 {
            result.append((start, index))
            start = index + 1
        }
        result.append((start, units.count))
        return result
    }

    /// One style per line; a code block's lines are each `.code`.
    var lineStyles: [BlockStyle] {
        let lines = lineRanges
        var styles = [BlockStyle](repeating: .paragraph, count: lines.count)
        for block in blocks {
            for (index, line) in lines.enumerated() where line.start >= block.start && line.start <= block.end {
                styles[index] = block.style
            }
        }
        return styles
    }

    /// The note with each line given the style in `styles` (same count as lines).
    func withLineStyles(_ styles: [BlockStyle]) -> ScratchpadRichText {
        let lines = lineRanges
        guard styles.count == lines.count else { return self }
        var result: [Block] = []
        for (index, style) in styles.enumerated() where style.kind != .paragraph {
            let line = lines[index]
            if style.kind == .code, var last = result.last, last.kind == .code, last.end + 1 == line.start {
                last.length = line.end - last.start
                result[result.count - 1] = last
            } else {
                result.append(Block(start: line.start, length: line.end - line.start, style: style))
            }
        }
        var next = self
        next.blocks = result
        return next.sanitized()
    }

    /// Indexes of the lines a selection touches.
    func lineIndexes(for selection: NSRange) -> ClosedRange<Int> {
        let lines = lineRanges
        let count = utf16Count
        let location = min(max(selection.location, 0), count)
        let end = min(max(selection.location + max(selection.length, 0), location), count)
        var first = 0, last = lines.count - 1
        for (index, line) in lines.enumerated() where location >= line.start && location <= line.end { first = index; break }
        for (index, line) in lines.enumerated().reversed() where end >= line.start && end <= line.end { last = index; break }
        // A selection that ends right after a newline does not touch the next line.
        if end > location, last > first, end == lines[last].start { last -= 1 }
        return first...max(first, last)
    }

    // MARK: Reading the state

    /// The marks shared by every character of the selection, or those of the
    /// character before the caret when nothing is selected. For the format bar.
    func inline(over selection: NSRange) -> Inline {
        let count = utf16Count
        guard count > 0 else { return .plain }
        let location = min(max(selection.location, 0), count)
        let range: Range<Int>
        if selection.length > 0 {
            range = location..<min(location + selection.length, count)
        } else {
            let before = max(location - 1, 0)
            range = before..<min(before + 1, count)
        }
        guard !range.isEmpty else { return .plain }
        var shared: Inline?
        var cursor = range.lowerBound
        let ordered = spans.sorted { $0.start < $1.start }
        for span in ordered where span.end > cursor && span.start < range.upperBound {
            if span.start > cursor { return .plain }          // a plain gap in the selection
            shared = shared.map { Self.intersect($0, span.inline) } ?? span.inline
            cursor = max(cursor, span.end)
            if cursor >= range.upperBound { break }
        }
        if cursor < range.upperBound { return .plain }
        return shared ?? .plain
    }

    private static func intersect(_ a: Inline, _ b: Inline) -> Inline {
        Inline(bold: a.bold && b.bold, italic: a.italic && b.italic, underline: a.underline && b.underline,
               strike: a.strike && b.strike, code: a.code && b.code,
               link: a.link == b.link ? a.link : nil,
               color: a.color == b.color ? a.color : nil,
               highlight: a.highlight == b.highlight ? a.highlight : nil)
    }

    // MARK: Applying a mark

    /// `typing` is the editor's current typing attributes, used only when the
    /// selection is empty.
    func applying(_ mark: ScratchpadRichMark, selection: NSRange,
                  typing: Inline? = nil) -> ScratchpadRichEdit {
        let rich = self.sanitized()
        let count = rich.utf16Count
        let clamped = NSRange(location: min(max(selection.location, 0), count),
                              length: min(max(selection.length, 0), count - min(max(selection.location, 0), count)))
        func unchanged() -> ScratchpadRichEdit { .init(rich: rich, selection: clamped, typing: typing) }

        switch mark {
        case .heading, .bullet, .numbered, .task, .quote, .codeBlock:
            return .init(rich: rich.applyingBlockMark(mark, selection: clamped), selection: clamped, typing: typing)

        case .clear:
            var next = rich
            if clamped.length > 0 { next = next.settingInline(over: clamped) { $0 = .plain } }
            var styles = next.lineStyles
            for index in next.lineIndexes(for: clamped) { styles[index] = .paragraph }
            return .init(rich: next.withLineStyles(styles), selection: clamped, typing: clamped.length == 0 ? .plain : typing)

        case .link(let raw):
            guard clamped.length > 0 else { return unchanged() }
            if raw != nil, ScratchpadRichText.sanitizedLink(raw) == nil { return unchanged() }
            let link = ScratchpadRichText.sanitizedLink(raw)
            return .init(rich: rich.settingInline(over: clamped) { $0.link = link }, selection: clamped, typing: typing)

        case .color(let color):
            if clamped.length == 0 {
                var inline = typing ?? rich.inline(over: clamped)
                inline.color = color
                return .init(rich: rich, selection: clamped, typing: inline)
            }
            return .init(rich: rich.settingInline(over: clamped) { $0.color = color }, selection: clamped, typing: typing)

        case .highlight(let highlight):
            if clamped.length == 0 {
                var inline = typing ?? rich.inline(over: clamped)
                inline.highlight = highlight
                return .init(rich: rich, selection: clamped, typing: inline)
            }
            return .init(rich: rich.settingInline(over: clamped) { $0.highlight = highlight }, selection: clamped, typing: typing)

        case .bold, .italic, .underline, .strike, .code:
            let keyPath: WritableKeyPath<Inline, Bool>
            switch mark {
            case .bold: keyPath = \.bold
            case .italic: keyPath = \.italic
            case .underline: keyPath = \.underline
            case .strike: keyPath = \.strike
            default: keyPath = \.code
            }
            if clamped.length == 0 {
                var inline = typing ?? rich.inline(over: clamped)
                inline[keyPath: keyPath].toggle()
                return .init(rich: rich, selection: clamped, typing: inline)
            }
            let allOn = rich.inline(over: clamped)[keyPath: keyPath]
            return .init(rich: rich.settingInline(over: clamped) { $0[keyPath: keyPath] = !allOn },
                         selection: clamped, typing: typing)
        }
    }

    /// Whether a mark is on for a selection, so the bar can show it pressed.
    func isActive(_ mark: ScratchpadRichMark, selection: NSRange, typing: Inline? = nil) -> Bool {
        let inline = (selection.length == 0 ? typing : nil) ?? self.inline(over: selection)
        let styles = lineStyles
        let lines = lineIndexes(for: selection)
        func all(_ kind: Kind) -> Bool { lines.allSatisfy { styles[$0].kind == kind } }
        switch mark {
        case .bold: return inline.bold
        case .italic: return inline.italic
        case .underline: return inline.underline
        case .strike: return inline.strike
        case .code: return inline.code
        case .link: return inline.link != nil
        case .color(let color): return inline.color == color
        case .highlight(let highlight): return inline.highlight == highlight
        case .heading: return lines.allSatisfy { styles[$0].kind.headingLevel != nil }
        case .bullet: return all(.bullet)
        case .numbered: return all(.numbered)
        case .task: return all(.task)
        case .quote: return all(.quote)
        case .codeBlock: return all(.code)
        case .clear: return false
        }
    }

    /// Sets or clears one attribute over a range, keeping the rest. Plain
    /// characters between spans get spans of their own first.
    func settingInline(over range: NSRange, _ change: (inout Inline) -> Void) -> ScratchpadRichText {
        let count = utf16Count
        let start = min(max(range.location, 0), count)
        let end = min(start + max(range.length, 0), count)
        guard end > start else { return self }
        let canonical = self.sanitized().spans
        var points = Set([start, end])
        for span in canonical {
            if span.start > start, span.start < end { points.insert(span.start) }
            if span.end > start, span.end < end { points.insert(span.end) }
        }
        let ordered = points.sorted()
        var kept: [Span] = []
        for span in canonical {
            // Spans outside the range stay; the overlap is rebuilt piece by piece.
            if span.end <= start || span.start >= end { kept.append(span); continue }
            if span.start < start { kept.append(Span(start: span.start, length: start - span.start, inline: span.inline)) }
            if span.end > end { kept.append(Span(start: end, length: span.end - end, inline: span.inline)) }
        }
        for (index, point) in ordered.enumerated() where index + 1 < ordered.count {
            let upper = ordered[index + 1]
            var inline = canonical.first { $0.start <= point && $0.end >= upper }?.inline ?? Inline()
            change(&inline)
            kept.append(Span(start: point, length: upper - point, inline: inline))
        }
        var next = self
        next.spans = kept
        return next.sanitized()
    }

    /// A task box click: flips the checked state of the task line starting at `lineStart`.
    func togglingTask(atLineStart lineStart: Int) -> ScratchpadRichText? {
        let lines = lineRanges
        guard let index = lines.firstIndex(where: { $0.start == lineStart }) else { return nil }
        var styles = lineStyles
        guard styles[index].kind == .task else { return nil }
        styles[index].checked.toggle()
        return withLineStyles(styles)
    }

    fileprivate func applyingBlockMark(_ mark: ScratchpadRichMark, selection: NSRange) -> ScratchpadRichText {
        var styles = lineStyles
        let range = lineIndexes(for: selection)
        func target(_ kind: Kind) -> BlockStyle {
            var style = BlockStyle(kind: kind)
            if kind == .quote { style.depth = 1 }
            return style
        }
        switch mark {
        case .heading:
            let order: [Kind] = [.h1, .h2, .h3]
            let current = styles[range.lowerBound].kind
            let next: Kind = order.firstIndex(of: current).map { $0 + 1 < order.count ? order[$0 + 1] : .paragraph } ?? .h1
            for index in range where styles[index].kind != .code { styles[index] = next == .paragraph ? .paragraph : target(next) }
        case .bullet, .numbered, .task, .quote, .codeBlock:
            let kind: Kind
            switch mark {
            case .bullet: kind = .bullet
            case .numbered: kind = .numbered
            case .task: kind = .task
            case .quote: kind = .quote
            default: kind = .code
            }
            let allAlready = range.allSatisfy { styles[$0].kind == kind }
            for index in range {
                if allAlready { styles[index] = .paragraph; continue }
                var style = target(kind)
                if kind.isList, styles[index].kind.isList { style.depth = styles[index].depth }
                if kind == .numbered, styles[index].kind == .numbered { style.ordinal = styles[index].ordinal }
                styles[index] = style
            }
        default:
            break
        }
        return withLineStyles(styles)
    }
}
