// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The rich scratchpad editor: one NSTextView-backed editor shared by the
// floating pad and the island.
//
// What the editor holds. The text storage carries the model's own semantic
// attributes (`.scratchpadInline` per run, `.scratchpadBlock` per line, from
// `ScratchpadRichBridge.swift`) and nothing else that matters: fonts, colours,
// underline, links and indents are DERIVED from them by `RichEditorStyle` and
// are never read back. The note is read with `ScratchpadRichText(reading:)` and
// written with `attributedString(style:)`, and every colour comes from A's
// palette (`ScratchpadTextColor` / `ScratchpadHighlight`), so there is one
// palette and one attribute vocabulary. The pad's font setting and colour keep
// applying to existing text, and a link or colour that is not allowed in the
// model cannot reach the screen.
//
// Lines. A line's style is the style on its LAST character (its newline, or
// the final character of the last line). The styler stamps it over the whole
// line after every edit, so joining or splitting lines keeps one answer. An
// empty last line has no character to carry a style, so the view remembers it
// (`trailingBlock`) and hands it to `init(reading:lastLine:)`.

import AppKit
import Carbon.HIToolbox
import SwiftUI

extension LuskoPadRGB {
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
}

// MARK: - Display style

/// What turns semantic attributes into what is drawn.
struct RichEditorStyle: Equatable {
    typealias Inline = ScratchpadRichText.Inline
    typealias BlockStyle = ScratchpadRichText.BlockStyle

    var typeface = ScratchpadFont(family: ScratchpadFont.systemFamily, weight: .regular)
    var fontSize: CGFloat = PlainTextEditor.defaultFontSize
    /// The pad's own text colour, used for text with no colour of its own.
    var ink: NSColor = .textColor
    /// Dark pads and the island use the dark shades of the palette.
    var surface: ScratchpadRichSurface = .light

    static let headingScales: [CGFloat] = [1.6, 1.3, 1.12]
    static let indentStep: CGFloat = 22
    static let markerWidth: CGFloat = 20
    static let quoteStep: CGFloat = 14

    var baseFont: NSFont { typeface.nsFont(size: fontSize) }
    var linkColor: NSColor { surface.link.nsColor }
    var richStyle: ScratchpadRichStyle {
        var style = ScratchpadRichStyle(font: baseFont, surface: surface, ink: ink)
        style.headingScales = Self.headingScales
        return style
    }

    func font(inline: Inline?, block: BlockStyle?) -> NSFont {
        let level = block?.kind.headingLevel
        let size = level.map { fontSize * Self.headingScales[$0 - 1] } ?? fontSize
        let bold = inline?.bold == true || level != nil
        var font: NSFont
        if inline?.code == true || block?.kind == .code {
            font = NSFont.monospacedSystemFont(ofSize: size * 0.95, weight: bold ? .bold : .regular)
        } else {
            font = typeface.nsFont(size: size, weight: bold ? .bold : nil)
        }
        if inline?.italic == true { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    /// The display attributes for a run, and the display keys it must not have.
    func display(inline: Inline?, block: BlockStyle?) -> (set: [NSAttributedString.Key: Any], remove: [NSAttributedString.Key]) {
        var set: [NSAttributedString.Key: Any] = [.font: font(inline: inline, block: block)]
        var remove: [NSAttributedString.Key] = []

        // A link only ever shows if the model would have kept it.
        let link = ScratchpadRichText.sanitizedLink(inline?.link).flatMap { URL(string: $0) }
        var foreground = inline?.color.map { $0.rgb(on: surface).nsColor } ?? ink
        if link != nil { foreground = linkColor }
        if block?.kind == .quote { foreground = foreground.withAlphaComponent(0.8) }
        if block?.kind == .task, block?.checked == true { foreground = foreground.withAlphaComponent(0.55) }
        set[.foregroundColor] = foreground

        if let highlight = inline?.highlight { set[.backgroundColor] = highlight.rgb(on: surface).nsColor }
        else { remove.append(.backgroundColor) }
        if inline?.underline == true || link != nil { set[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        else { remove.append(.underlineStyle) }
        if inline?.strike == true { set[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        else { remove.append(.strikethroughStyle) }
        if let link { set[.link] = link } else { remove.append(.link) }
        return (set, remove)
    }

    func paragraphStyle(for block: BlockStyle?) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        guard let block else { return paragraph }
        switch block.kind {
        case .bullet, .numbered, .task:
            let lead = CGFloat(block.depth) * Self.indentStep + Self.markerWidth
            paragraph.firstLineHeadIndent = lead
            paragraph.headIndent = lead
            paragraph.paragraphSpacing = 1
        case .quote:
            let lead = CGFloat(max(block.depth, 1)) * Self.quoteStep + 4
            paragraph.firstLineHeadIndent = lead
            paragraph.headIndent = lead
        case .code:
            paragraph.firstLineHeadIndent = 8
            paragraph.headIndent = 8
        case .h1, .h2, .h3:
            paragraph.paragraphSpacingBefore = fontSize * 0.35
            paragraph.paragraphSpacing = fontSize * 0.1
        case .paragraph:
            break
        }
        return paragraph
    }

    /// Re-derives the display attributes of the paragraphs `range` touches,
    /// and makes each line carry one block style (the one on its last
    /// character). Attribute-only: callers do not mark the document dirty or
    /// register undo.
    func restyle(_ storage: NSTextStorage, range: NSRange, batch: Bool = true) {
        let length = storage.length
        guard length > 0 else { return }
        let start = min(max(range.location, 0), length)
        let end = min(max(NSMaxRange(range), start), length)
        let text = storage.string as NSString
        let paragraphs = text.paragraphRange(for: NSRange(location: min(start, length - 1), length: max(end - start, 0)))
        if batch { storage.beginEditing() }
        var location = paragraphs.location
        while location < NSMaxRange(paragraphs) {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            guard paragraph.length > 0 else { break }
            location = NSMaxRange(paragraph)
            let box = storage.attribute(.scratchpadBlock, at: NSMaxRange(paragraph) - 1, effectiveRange: nil) as? ScratchpadBlockBox
            if let box { storage.addAttribute(.scratchpadBlock, value: box, range: paragraph) }
            else { storage.removeAttribute(.scratchpadBlock, range: paragraph) }
            let block = box?.style
            storage.addAttribute(.paragraphStyle, value: paragraphStyle(for: block), range: paragraph)

            var runs: [(NSRange, Inline?)] = []
            storage.enumerateAttribute(.scratchpadInline, in: paragraph, options: []) { value, run, _ in
                runs.append((run, (value as? ScratchpadInlineBox)?.inline))
            }
            for (run, inline) in runs {
                let derived = display(inline: inline, block: block)
                storage.addAttributes(derived.set, range: run)
                for key in derived.remove { storage.removeAttribute(key, range: run) }
            }
        }
        if batch { storage.endEditing() }
    }
}

// MARK: - Paste

/// Reads what another app put on the pasteboard. Only RTF and HTML are taken as
/// rich text, RTFD and images never; HTML is scrubbed to formatting tags first
/// so the importer has nothing to fetch.
enum RichPasteSanitizer {
    /// Nil when the pasteboard has no rich text (the caller then pastes plain
    /// text literally).
    static func attributedString(from pasteboard: NSPasteboard) -> NSAttributedString? {
        let types = pasteboard.types ?? []
        if types.contains(.rtf), let data = pasteboard.data(forType: .rtf),
           let text = NSAttributedString(rtf: data, documentAttributes: nil), text.length > 0 {
            return text
        }
        if types.contains(.html), let data = pasteboard.data(forType: .html),
           let markup = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
           let text = attributedString(fromHTML: markup), text.length > 0 {
            return text
        }
        return nil
    }

    /// Scrubbed, then imported. The scrub removes every element and attribute
    /// that could name a resource (`img`, `link`, `script`, `iframe`, `object`,
    /// `embed`, `src`, `srcset`, CSS `url(...)`), so nothing is fetched.
    static func attributedString(fromHTML markup: String) -> NSAttributedString? {
        guard let clean = RichHTMLSanitizer.sanitize(markup), let data = clean.data(using: .utf8) else { return nil }
        return try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
    }
}

// MARK: - Copy

enum RichCopyExport {
    /// The note as it should leave the pad: the palette's light-surface shades,
    /// no ink of its own (default text carries no colour, so it reads as dark
    /// on a white page), and visible list markers, since the pad draws those.
    static func attributed(_ rich: ScratchpadRichText, fontSize: CGFloat = 13) -> NSAttributedString {
        let rich = rich.sanitized()
        let base = NSFont.systemFont(ofSize: fontSize)
        let rendered = rich.attributedString(style: ScratchpadRichStyle(font: base, surface: .light, ink: .black))
        let lines = rich.lineRanges
        let styles = rich.lineStyles
        let labels = ScratchpadRichText.numberLabels(for: styles)
        let ns = rich.string as NSString
        let out = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            var end = line.end
            if end < ns.length { end += 1 }
            let piece = rendered.attributedSubstring(from: NSRange(location: line.start, length: end - line.start))
            if let marker = marker(styles[index], label: labels[index]) {
                out.append(NSAttributedString(string: marker, attributes: [.font: base]))
            }
            out.append(piece)
        }
        let full = NSRange(location: 0, length: out.length)
        // Default ink and every semantic key out; colour tokens keep theirs.
        var plainRuns: [NSRange] = []
        out.enumerateAttribute(.scratchpadInline, in: full, options: []) { value, range, _ in
            if (value as? ScratchpadInlineBox)?.inline.color == nil { plainRuns.append(range) }
        }
        for range in plainRuns { out.removeAttribute(.foregroundColor, range: range) }
        out.removeAttribute(.scratchpadInline, range: full)
        out.removeAttribute(.scratchpadBlock, range: full)
        return out
    }

    private static func marker(_ style: ScratchpadRichText.BlockStyle, label: Int?) -> String? {
        let indent = String(repeating: "    ", count: style.depth)
        switch style.kind {
        case .bullet: return indent + "\u{2022} "
        case .numbered: return indent + "\(label ?? 1). "
        case .task: return indent + (style.checked ? "\u{2611} " : "\u{2610} ")
        default: return nil
        }
    }

    /// The text with list markers and no Markdown syntax.
    static func plain(_ rich: ScratchpadRichText) -> String {
        attributed(rich).string
    }

    static func rtf(_ rich: ScratchpadRichText) -> Data? {
        let out = attributed(rich)
        return try? out.data(from: NSRange(location: 0, length: out.length),
                             documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// RTF plus the plain string.
    @discardableResult
    static func write(_ rich: ScratchpadRichText, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.declareTypes([.rtf, .string], owner: nil)
        var ok = pasteboard.setString(plain(rich), forType: .string)
        if let data = rtf(rich) { ok = pasteboard.setData(data, forType: .rtf) && ok }
        return ok
    }
}

// MARK: - Shortcuts

enum RichEditorShortcut {
    enum Action: Equatable {
        case mark(ScratchpadRichMark)
        case requestLink
        case pasteAsPlainText
    }

    static func action(charactersIgnoringModifiers: String?, commandOnly: Bool,
                       shift: Bool = false, option: Bool = false) -> Action? {
        guard let key = charactersIgnoringModifiers?.lowercased() else { return nil }
        if key == "v", shift, option { return .pasteAsPlainText }
        guard commandOnly, !shift, !option else { return nil }
        switch key {
        case "b": return .mark(.bold)
        case "i": return .mark(.italic)
        case "u": return .mark(.underline)
        case "k": return .requestLink
        default: return nil
        }
    }
}

struct RichLinkRequest {
    var range: NSRange
    var selectedText: String
    var existingLink: String?
}

// MARK: - Layout (list markers, quote bars, code bands)

/// Draws what the paragraph styles only make room for. The markers are never
/// characters of the note, so the string stays exactly what was typed.
final class RichPadLayoutManager: NSLayoutManager {
    weak var owner: RichPadTextView?

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let owner, let storage = textStorage else { return }
        let ink = owner.style.ink
        enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, container, glyphRange, _ in
            let index = self.characterIndexForGlyph(at: glyphRange.location)
            guard index < storage.length,
                  let block = (storage.attribute(.scratchpadBlock, at: index, effectiveRange: nil) as? ScratchpadBlockBox)?.style
            else { return }
            switch block.kind {
            case .code:
                ink.withAlphaComponent(0.08).setFill()
                NSBezierPath(rect: NSRect(x: origin.x + rect.minX + 2, y: origin.y + rect.minY,
                                          width: max(rect.width - 4, 0), height: rect.height)).fill()
            case .quote:
                ink.withAlphaComponent(0.4).setFill()
                for level in 0..<max(block.depth, 1) {
                    let x = origin.x + rect.minX + container.lineFragmentPadding + CGFloat(level) * RichEditorStyle.quoteStep + 1
                    NSBezierPath(rect: NSRect(x: x, y: origin.y + rect.minY, width: 3, height: rect.height)).fill()
                }
            default:
                break
            }
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let owner, let storage = textStorage else { return }
        let text = storage.string as NSString
        enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, container, glyphRange, _ in
            let index = self.characterIndexForGlyph(at: glyphRange.location)
            guard index < storage.length, index == 0 || text.character(at: index - 1) == 10,
                  let block = (storage.attribute(.scratchpadBlock, at: index, effectiveRange: nil) as? ScratchpadBlockBox)?.style,
                  block.kind.isList
            else { return }
            let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? owner.style.baseFont
            let indent = (storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
            let start = origin.x + rect.minX + container.lineFragmentPadding + indent
            let baseline = origin.y + rect.minY + self.location(forGlyphAt: glyphRange.location).y
            self.drawMarker(block, label: owner.numberLabel(forParagraphAt: index), font: font,
                            textStart: start, baseline: baseline, style: owner.style)
        }
        // The empty last line has no glyph; it draws from the remembered style.
        let extra = extraLineFragmentRect
        if extra.height > 0, let block = owner.trailingBlock, block.kind.isList, owner.endsInEmptyLine {
            let font = owner.style.baseFont
            let indent = owner.style.paragraphStyle(for: block).firstLineHeadIndent
            let container = extraLineFragmentTextContainer
            let start = origin.x + extra.minX + (container?.lineFragmentPadding ?? 0) + indent
            let lineHeight = font.ascender - font.descender + font.leading
            let baseline = origin.y + extra.minY + (extra.height - lineHeight) / 2 + font.ascender
            drawMarker(block, label: owner.numberLabel(forParagraphAt: storage.length), font: font,
                       textStart: start, baseline: baseline, style: owner.style)
        }
    }

    private func drawMarker(_ block: ScratchpadRichText.BlockStyle, label: Int?, font: NSFont,
                            textStart: CGFloat, baseline: CGFloat, style: RichEditorStyle) {
        let color = style.ink.withAlphaComponent(0.75)
        let gap: CGFloat = 5
        switch block.kind {
        case .bullet:
            let glyphs = ["\u{2022}", "\u{25E6}", "\u{25AA}"]
            draw(glyphs[block.depth % glyphs.count], rightEdge: textStart - gap, baseline: baseline, font: font, color: color)
        case .numbered:
            draw("\(label ?? 1).", rightEdge: textStart - gap, baseline: baseline, font: font, color: color)
        case .task:
            let size = font.pointSize * 0.92
            let box = NSRect(x: textStart - gap - size, y: baseline - size * 0.88, width: size, height: size)
            let circle = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            circle.lineWidth = 1.5
            if block.checked {
                ScratchpadTextColor.green.rgb(on: style.surface).nsColor.setFill()
                circle.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: box.minX + size * 0.28, y: box.minY + size * 0.52))
                tick.line(to: NSPoint(x: box.minX + size * 0.44, y: box.minY + size * 0.68))
                tick.line(to: NSPoint(x: box.minX + size * 0.74, y: box.minY + size * 0.34))
                tick.lineWidth = 1.6
                tick.lineCapStyle = .round
                tick.lineJoinStyle = .round
                (style.surface == .dark ? NSColor.black : NSColor.white).setStroke()
                tick.stroke()
            } else {
                color.setStroke()
                circle.stroke()
            }
        default:
            break
        }
    }

    private func draw(_ marker: String, rightEdge: CGFloat, baseline: CGFloat, font: NSFont, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let width = (marker as NSString).size(withAttributes: attributes).width
        (marker as NSString).draw(at: NSPoint(x: rightEdge - width, y: baseline - font.ascender), withAttributes: attributes)
    }
}

// MARK: - Text view

final class RichPadTextView: NSTextView, NSTextStorageDelegate {
    typealias Inline = ScratchpadRichText.Inline
    typealias BlockStyle = ScratchpadRichText.BlockStyle

    var style = RichEditorStyle() {
        didSet {
            guard style != oldValue else { return }
            applyStyle()
        }
    }
    /// Cmd-K and the bar's link button. Without a handler the shortcut removes
    /// an existing link, or links the selection to a URL on the clipboard.
    var onLinkRequest: ((RichLinkRequest) -> Void)?
    /// The marks in force at the selection, for the format bar. Called after
    /// the selection or the text changes.
    var onStateChange: ((ScratchpadRichFormatState) -> Void)?

    /// The style of an empty last line, which has no character to carry it.
    private(set) var trailingBlock: BlockStyle?
    private var endedWithNewline = false
    private var isRestyling = false
    private var isLoading = false
    private var stateScheduled = false
    private var numberCache: [Int: Int]?

    // MARK: Setup

    /// The editor in its scroll view, on the TextKit 1 stack built by hand so
    /// the layout manager can draw the list markers and quote bars.
    static func makeScrollView(style: RichEditorStyle) -> (NSScrollView, RichPadTextView) {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        let storage = NSTextStorage()
        let layout = RichPadLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = PlainTextEditor.lineFragmentPadding
        layout.addTextContainer(container)
        let textView = RichPadTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), textContainer: container)
        layout.owner = textView
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        textView.style = style
        textView.configure()
        return (scroll, textView)
    }

    func configure() {
        isRichText = true
        importsGraphics = false
        allowsImageEditing = false
        usesFontPanel = false
        allowsUndo = true
        drawsBackground = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        textStorage?.delegate = self
        applyStyle()
    }

    /// Restyles everything, e.g. after a font, size or pad-colour change. No
    /// undo entry, and the owner sees no text change.
    func applyStyle() {
        guard let storage = textStorage else { return }
        insertionPointColor = style.ink
        linkTextAttributes = [.foregroundColor: style.linkColor,
                              .underlineStyle: NSUnderlineStyle.single.rawValue,
                              .cursor: NSCursor.pointingHand]
        isRestyling = true
        style.restyle(storage, range: NSRange(location: 0, length: storage.length))
        isRestyling = false
        setTypingInline(typingInline)
        needsDisplay = true
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        numberCache = nil
        guard !isRestyling else { return }
        isRestyling = true
        style.restyle(textStorage, range: editedRange, batch: false)
        isRestyling = false
    }

    // MARK: Model

    /// The note as the editor holds it.
    var richContent: ScratchpadRichText {
        guard let storage = textStorage else { return ScratchpadRichText() }
        return ScratchpadRichText(reading: storage, lastLine: endsInEmptyLine ? trailingBlock : nil)
    }

    var endsInEmptyLine: Bool { string.isEmpty || string.hasSuffix("\n") }

    /// Replaces the whole note. The model sanitizes it on the way in (links,
    /// ranges, kinds), so nothing the model would not keep can be shown.
    func load(_ source: ScratchpadRichText) {
        guard let storage = textStorage else { return }
        let rich = source.sanitized()
        let selection = selectedRange()
        isLoading = true
        storage.setAttributedString(rich.attributedString(style: style.richStyle))
        isLoading = false
        trailingBlock = rich.utf16Count == 0 || rich.string.hasSuffix("\n") ? rich.lineStyles.last.flatMap { $0.kind == .paragraph ? nil : $0 } : nil
        endedWithNewline = endsInEmptyLine
        let location = min(selection.location, storage.length)
        setSelectedRange(NSRange(location: location, length: min(selection.length, storage.length - location)))
        setTypingInline(typingInline)
        syncTypingBlock()
        undoManager?.removeAllActions()
        scheduleState()
    }

    var typingInline: Inline? {
        (typingAttributes[.scratchpadInline] as? ScratchpadInlineBox)?.inline
    }

    func setTypingInline(_ inline: Inline?) {
        var attributes = typingAttributes
        let live = inline.flatMap { $0.isPlain ? nil : $0 }
        attributes[.scratchpadInline] = live.map { ScratchpadInlineBox($0) }
        let block = (attributes[.scratchpadBlock] as? ScratchpadBlockBox)?.style
        let derived = style.display(inline: live, block: block)
        for key in derived.remove { attributes[key] = nil }
        for (key, value) in derived.set { attributes[key] = value }
        typingAttributes = attributes
    }

    /// At an empty last line the typing style is the remembered one, not what
    /// AppKit copies from the newline before it.
    private func syncTypingBlock() {
        guard endsInEmptyLine, selectedRange().location == (string as NSString).length else { return }
        var attributes = typingAttributes
        attributes[.scratchpadBlock] = trailingBlock.map { ScratchpadBlockBox($0) }
        attributes[.paragraphStyle] = style.paragraphStyle(for: trailingBlock)
        typingAttributes = attributes
    }

    // MARK: Lines

    private func paragraphRange(at location: Int) -> NSRange {
        let length = (string as NSString).length
        return (string as NSString).paragraphRange(for: NSRange(location: min(max(location, 0), length), length: 0))
    }

    /// The style of the line holding `location`.
    func lineBlock(at location: Int) -> BlockStyle {
        let paragraph = paragraphRange(at: location)
        guard paragraph.length > 0, let storage = textStorage else { return trailingBlock ?? .paragraph }
        return (storage.attribute(.scratchpadBlock, at: NSMaxRange(paragraph) - 1, effectiveRange: nil) as? ScratchpadBlockBox)?.style ?? .paragraph
    }

    private func lineIsEmpty(at location: Int) -> Bool {
        let paragraph = paragraphRange(at: location)
        let ns = string as NSString
        let contents = paragraph.length > 0 && ns.character(at: NSMaxRange(paragraph) - 1) == 10 ? paragraph.length - 1 : paragraph.length
        return contents == 0
    }

    /// Gives the line holding `location` a style, as one undo step.
    func setLineBlock(_ block: BlockStyle, at location: Int) {
        guard isEditable, let storage = textStorage else { return }
        let paragraph = paragraphRange(at: location)
        let stored: BlockStyle? = block.kind == .paragraph ? nil : block
        if paragraph.length == 0 {
            trailingBlock = stored
            syncTypingBlock()
            needsDisplay = true
            scheduleState()
            return
        }
        guard shouldChangeText(in: paragraph, replacementString: nil) else { return }
        if let stored { storage.addAttribute(.scratchpadBlock, value: ScratchpadBlockBox(stored), range: paragraph) }
        else { storage.removeAttribute(.scratchpadBlock, range: paragraph) }
        didChangeText()
    }

    /// The number the numbered line starting at `location` shows.
    func numberLabel(forParagraphAt location: Int) -> Int? {
        if numberCache == nil, let storage = textStorage {
            var starts: [Int] = []
            var styles: [BlockStyle] = []
            let text = storage.string as NSString
            var position = 0
            while position < text.length {
                let paragraph = text.paragraphRange(for: NSRange(location: position, length: 0))
                starts.append(paragraph.location)
                let box = storage.attribute(.scratchpadBlock, at: NSMaxRange(paragraph) - 1, effectiveRange: nil) as? ScratchpadBlockBox
                styles.append(box?.style ?? .paragraph)
                position = NSMaxRange(paragraph)
            }
            if endsInEmptyLine, text.length > 0 || trailingBlock != nil {
                starts.append(text.length)
                styles.append(trailingBlock ?? .paragraph)
            }
            let labels = ScratchpadRichText.numberLabels(for: styles)
            var cache: [Int: Int] = [:]
            for (index, label) in labels.enumerated() { if let label { cache[starts[index]] = label } }
            numberCache = cache
        }
        return numberCache?[location]
    }

    // MARK: Edits from the bar and the keyboard

    /// Applies a mark through the model's own rules, then writes only the
    /// semantic attributes of the lines or characters it touched, as one undo
    /// step. The string is never touched.
    func apply(_ mark: ScratchpadRichMark) {
        guard isEditable, let storage = textStorage else { return }
        if hasMarkedText() { unmarkText() }
        let selection = selectedRange()
        let current = richContent
        let edit = current.applying(mark, selection: selection, typing: typingInline ?? .plain)
        guard edit.rich.string == current.string else { return }

        let text = string as NSString
        var target = selection
        switch mark {
        case .heading, .bullet, .numbered, .task, .quote, .codeBlock, .clear:
            target = text.paragraphRange(for: selection)
        default:
            break
        }
        if target.length > 0, edit.rich != current, shouldChangeText(in: target, replacementString: nil) {
            copySemantics(from: edit.rich, in: target, storage: storage)
            didChangeText()
        }
        if endsInEmptyLine {
            let last = edit.rich.lineStyles.last
            trailingBlock = last.flatMap { $0.kind == .paragraph ? nil : $0 }
        }
        if selection.length == 0 { setTypingInline(edit.typing) }
        syncTypingBlock()
        setSelectedRange(selection)
        needsDisplay = true
        scheduleState()
    }

    /// Copies the model's semantic attributes for `range` onto the storage.
    private func copySemantics(from rich: ScratchpadRichText, in range: NSRange, storage: NSTextStorage) {
        let rendered = rich.attributedString(style: style.richStyle)
        guard rendered.length == storage.length else { return }
        storage.beginEditing()
        for key in [NSAttributedString.Key.scratchpadInline, .scratchpadBlock] {
            rendered.enumerateAttribute(key, in: range, options: []) { value, run, _ in
                if let value { storage.addAttribute(key, value: value, range: run) }
                else { storage.removeAttribute(key, range: run) }
            }
        }
        storage.endEditing()
    }

    // MARK: Typing behaviour

    override func insertNewline(_ sender: Any?) {
        guard isEditable, !hasMarkedText() else { super.insertNewline(sender); return }
        let selection = selectedRange()
        let before = lineBlock(at: selection.location)
        // Return on an empty list item, quote or code line leaves it.
        if selection.length == 0, before.kind != .paragraph, before.kind.headingLevel == nil,
           lineIsEmpty(at: selection.location) {
            setLineBlock(.paragraph, at: selection.location)
            return
        }
        super.insertNewline(sender)
        let caret = selectedRange().location
        guard lineIsEmpty(at: caret) else { return }
        var next = before
        switch before.kind {
        case .h1, .h2, .h3: next = .paragraph
        case .task: next = BlockStyle(kind: .task, depth: before.depth)
        case .numbered: next = BlockStyle(kind: .numbered, depth: before.depth)
        default: break
        }
        if next != lineBlock(at: caret) { setLineBlock(next, at: caret) }
    }

    /// Backspace at the start of a styled line takes the style off first.
    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        if isEditable, !hasMarkedText(), selection.length == 0,
           selection.location == paragraphRange(at: selection.location).location,
           lineBlock(at: selection.location).kind != .paragraph {
            setLineBlock(.paragraph, at: selection.location)
            return
        }
        super.deleteBackward(sender)
    }

    override func insertTab(_ sender: Any?) {
        let block = lineBlock(at: selectedRange().location)
        guard isEditable, block.kind.isList, block.depth < ScratchpadRichText.maximumDepth else {
            if block.kind.isList { return }
            super.insertTab(sender)
            return
        }
        var deeper = block
        deeper.depth += 1
        setLineBlock(deeper, at: selectedRange().location)
    }

    override func insertBacktab(_ sender: Any?) {
        let block = lineBlock(at: selectedRange().location)
        guard isEditable, block.kind.isList else { super.insertBacktab(sender); return }
        guard block.depth > 0 else { return }
        var shallower = block
        shallower.depth -= 1
        setLineBlock(shallower, at: selectedRange().location)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string
        if typed == " ", replacementRange.location == NSNotFound, !hasMarkedText(), applyLineShortcut() { return }
        stopLinkContinuation()
        super.insertText(string, replacementRange: replacementRange)
    }

    /// `# `, `## `, `### `, `- `, `* `, `+ `, `1. `, `[] `, `[ ] `, `> ` at the
    /// start of a plain line turn into the format. One undo step restores the
    /// typed characters.
    private func applyLineShortcut() -> Bool {
        guard isEditable, let storage = textStorage else { return false }
        let selection = selectedRange()
        guard selection.length == 0 else { return false }
        let paragraph = paragraphRange(at: selection.location)
        let prefixRange = NSRange(location: paragraph.location, length: selection.location - paragraph.location)
        guard prefixRange.length > 0, lineBlock(at: selection.location).kind == .paragraph,
              let block = ScratchpadRichShortcut.blockStyle(forLinePrefix: (string as NSString).substring(with: prefixRange))
        else { return false }
        guard shouldChangeText(in: prefixRange, replacementString: "") else { return false }
        storage.replaceCharacters(in: prefixRange, with: "")
        let line = paragraphRange(at: prefixRange.location)
        if line.length > 0 { storage.addAttribute(.scratchpadBlock, value: ScratchpadBlockBox(block), range: line) }
        didChangeText()
        // didChangeText forgets the style of a line that became empty, so set it after.
        if line.length == 0 { trailingBlock = block }
        syncTypingBlock()
        return true
    }

    /// Text typed right after a link does not become part of it.
    private func stopLinkContinuation() {
        guard let storage = textStorage, selectedRange().length == 0, var inline = typingInline, inline.link != nil else { return }
        let location = selectedRange().location
        var following: String?
        if location < storage.length {
            following = (storage.attribute(.scratchpadInline, at: location, effectiveRange: nil) as? ScratchpadInlineBox)?.inline.link
        }
        guard following != inline.link else { return }
        inline.link = nil
        setTypingInline(inline)
    }

    // MARK: Paste

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.rtf, .html, .string] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.rtf, .html, .string] }

    override func paste(_ sender: Any?) { _ = pasteRich(from: .general) }
    override func pasteAsRichText(_ sender: Any?) { _ = pasteRich(from: .general) }

    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable, let text = NSPasteboard.general.string(forType: .string) else { return }
        insertText(text, replacementRange: selectedRange())
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        pasteRich(from: pboard)
    }

    /// Rich text goes through the model's normaliser (links limited to http,
    /// https and mailto, attachments, fonts and sizes dropped, colours snapped
    /// to the palette); anything else pastes as the plain text it is.
    @discardableResult
    func pasteRich(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable, let storage = textStorage else { return false }
        let range = selectedRange()
        if let source = RichPasteSanitizer.attributedString(from: pasteboard) {
            let rich = ScratchpadRichText(normalizing: source)
            if !rich.string.isEmpty {
                let rendered = rich.attributedString(style: style.richStyle)
                guard shouldChangeText(in: range, replacementString: rendered.string) else { return false }
                storage.replaceCharacters(in: range, with: rendered)
                let end = range.location + rendered.length
                // A pasted heading or list item that fills an empty line keeps its style.
                if let last = rich.lineStyles.last, last.kind != .paragraph {
                    let line = paragraphRange(at: end)
                    let remainder = NSRange(location: end, length: NSMaxRange(line) - end)
                    let rest = (string as NSString).substring(with: remainder).trimmingCharacters(in: .newlines)
                    if rest.isEmpty, line.length > 0 {
                        storage.addAttribute(.scratchpadBlock, value: ScratchpadBlockBox(last), range: line)
                    }
                }
                didChangeText()
                setSelectedRange(NSRange(location: end, length: 0))
                return true
            }
        }
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return false }
        insertText(text, replacementRange: range)
        return true
    }

    // MARK: Copy

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let storage = textStorage, selectedRange().length > 0 else { return false }
        let piece = storage.attributedSubstring(from: selectedRange())
        return RichCopyExport.write(ScratchpadRichText(reading: piece), to: pboard)
    }

    // MARK: Shortcuts and clicks

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, !hasMarkedText() else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let action = RichEditorShortcut.action(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            commandOnly: flags == .command,
            shift: flags.contains(.shift),
            option: flags.contains(.option))
        switch action {
        case .mark(let mark): apply(mark); return true
        case .requestLink: requestLink(); return true
        case .pasteAsPlainText where flags == [.command, .shift, .option]: pasteAsPlainText(nil); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    func requestLink() {
        let range = selectedRange()
        let existing = richContent.inline(over: range).link
        if let onLinkRequest {
            onLinkRequest(RichLinkRequest(range: range, selectedText: (string as NSString).substring(with: range),
                                          existingLink: existing))
        } else if existing != nil {
            apply(.link(nil))
        } else if let text = NSPasteboard.general.string(forType: .string),
                  ScratchpadRichText.sanitizedLink(text) != nil {
            apply(.link(text))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let location = taskMarkerLocation(at: point) {
            var block = lineBlock(at: location)
            block.checked.toggle()
            breakUndoCoalescing()
            setLineBlock(block, at: location)
            return
        }
        if event.modifierFlags.contains(.command), let url = linkURL(at: point) {
            NSWorkspace.shared.open(url)
            return
        }
        super.mouseDown(with: event)
    }

    private func containerPoint(_ point: NSPoint) -> NSPoint {
        NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
    }

    /// The start of the task line whose checkbox is under `point`.
    private func taskMarkerLocation(at point: NSPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let local = containerPoint(point)
        let glyph = layout.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard local.y >= fragment.minY, local.y <= fragment.maxY else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let firstGlyph = layout.glyphIndexForCharacter(at: paragraph.location)
        guard layout.lineFragmentRect(forGlyphAt: firstGlyph, effectiveRange: nil) == fragment,
              lineBlock(at: paragraph.location).kind == .task else { return nil }
        let indent = (storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
        let start = container.lineFragmentPadding + indent
        guard local.x >= start - RichEditorStyle.markerWidth - 4, local.x <= start else { return nil }
        return paragraph.location
    }

    private func linkURL(at point: NSPoint) -> URL? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let local = containerPoint(point)
        var fraction: CGFloat = 0
        let index = layout.characterIndex(for: local, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        guard index < storage.length,
              let link = (storage.attribute(.scratchpadInline, at: index, effectiveRange: nil) as? ScratchpadInlineBox)?.inline.link,
              ScratchpadRichText.sanitizedLink(link) != nil else { return nil }
        return URL(string: link)
    }

    // MARK: State for the bar

    override func didChangeText() {
        super.didChangeText()
        let ends = endsInEmptyLine
        // A last line that became empty by deleting its text is a plain line.
        if ends, (!endedWithNewline && !isLoading) || string.isEmpty { trailingBlock = nil }
        endedWithNewline = ends
        syncTypingBlock()
        scheduleState()
    }

    func selectionDidChange() {
        syncTypingBlock()
        scheduleState()
    }

    private func scheduleState() {
        guard onStateChange != nil, !stateScheduled else { return }
        stateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateScheduled = false
            self.onStateChange?(ScratchpadRichFormatState(rich: self.richContent,
                                                          selection: self.selectedRange(),
                                                          typing: self.typingInline))
        }
    }
}

// MARK: - Representable

/// The rich pad editor. `rich` is the note; the editor publishes every change.
struct RichTextEditor: NSViewRepresentable {
    @Binding var rich: ScratchpadRichText
    var fontSize: CGFloat = PlainTextEditor.defaultFontSize
    var typeface = ScratchpadFont(family: ScratchpadFont.systemFamily, weight: .regular)
    /// The pad's text colour, and the palette surface it sits on (island: dark).
    var ink: NSColor = .textColor
    var surface: ScratchpadRichSurface = .light
    var textContainerInset: NSSize?
    var usesFindBar = false
    var onCommandReturn: (() -> Void)?
    var isActive = true
    var appearance: NSAppearance?
    var onLinkRequest: ((RichLinkRequest) -> Void)?
    var onStateChange: ((ScratchpadRichFormatState) -> Void)?
    /// Handed the text view once; the owner keeps it to apply marks.
    var onCreate: ((RichPadTextView) -> Void)?

    private var currentStyle: RichEditorStyle {
        RichEditorStyle(typeface: typeface, fontSize: fontSize, ink: ink, surface: surface)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, textView) = RichPadTextView.makeScrollView(style: currentStyle)
        if usesFindBar {
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
        }
        if let textContainerInset { textView.textContainerInset = textContainerInset }
        textView.onLinkRequest = onLinkRequest
        textView.onStateChange = onStateChange
        textView.load(rich)
        textView.delegate = context.coordinator
        context.coordinator.lastPublished = textView.richContent
        context.coordinator.onCommandReturn = onCommandReturn
        context.coordinator.installMonitor(for: textView)
        onCreate?(textView)
        return scroll
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? RichPadTextView else { return }
        if nsView.appearance !== appearance { nsView.appearance = appearance }
        context.coordinator.onCommandReturn = onCommandReturn
        textView.onLinkRequest = onLinkRequest
        textView.onStateChange = onStateChange
        if nsView.isHidden == isActive { nsView.isHidden = !isActive }
        textView.style = currentStyle
        guard !textView.hasMarkedText() else { return }
        let incoming = rich.sanitized()
        guard incoming != context.coordinator.lastPublished else { return }
        context.coordinator.isApplyingExternal = true
        textView.load(incoming)
        context.coordinator.isApplyingExternal = false
        context.coordinator.lastPublished = textView.richContent
    }

    func makeCoordinator() -> Coordinator { Coordinator(rich: $rich) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let rich: Binding<ScratchpadRichText>
        var lastPublished = ScratchpadRichText()
        var isApplyingExternal = false
        var onCommandReturn: (() -> Void)?
        private weak var textView: RichPadTextView?
        private var monitor: Any?

        init(rich: Binding<ScratchpadRichText>) { self.rich = rich }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingExternal, let view = notification.object as? RichPadTextView else { return }
            let published = view.richContent
            lastPublished = published
            rich.wrappedValue = published
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? RichPadTextView)?.selectionDidChange()
        }

        /// Only the links the model allows are ever opened.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let raw = (link as? URL)?.absoluteString ?? (link as? String)
            guard let safe = ScratchpadRichText.sanitizedLink(raw), let url = URL(string: safe) else { return true }
            NSWorkspace.shared.open(url)
            return true
        }

        /// Cmd-Return and Option-Up/Down, as in `PlainTextEditor`.
        func installMonitor(for view: RichPadTextView) {
            textView = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let view = self.textView,
                      event.window === view.window, view.window?.firstResponder === view,
                      !view.hasMarkedText() else { return event }
                let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
                let code = Int(event.keyCode)
                if flags == .command, [kVK_Return, kVK_ANSI_KeypadEnter].contains(code), let onCommandReturn = self.onCommandReturn {
                    onCommandReturn()
                    return nil
                }
                guard flags == .option else { return event }
                switch code {
                case kVK_UpArrow: return view.moveLines(.up) ? nil : event
                case kVK_DownArrow: return view.moveLines(.down) ? nil : event
                default: return event
                }
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

extension RichPadTextView {
    /// Option-Up/Down: the line (or lines) under the selection trade places
    /// with the neighbour, keeping their formatting.
    func moveLines(_ direction: PlainTextLineMover.Direction) -> Bool {
        guard isEditable, let storage = textStorage else { return false }
        let before = selectedRange()
        guard let result = PlainTextLineMover.moving(direction, in: string, selection: before) else { return false }
        let full = string as NSString
        let block = full.lineRange(for: before)
        let neighbour = direction == .up
            ? full.lineRange(for: NSRange(location: block.location - 1, length: 0))
            : full.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
        let span = NSUnionRange(neighbour, block)
        let replacement = (result.text as NSString).substring(with: span)
        if replacement != full.substring(with: span) {
            let first = direction == .up ? block : neighbour
            let second = direction == .up ? neighbour : block
            let rebuilt = NSMutableAttributedString()
            rebuilt.append(storage.attributedSubstring(from: first))
            rebuilt.append(storage.attributedSubstring(from: second))
            // The last line has no terminator of its own, so the swap moves one
            // newline; the mover already worked that out in `replacement`.
            let attributed: NSAttributedString = rebuilt.string == replacement
                ? rebuilt
                : NSAttributedString(string: replacement, attributes: storage.attributes(at: span.location, effectiveRange: nil))
            breakUndoCoalescing()
            guard shouldChangeText(in: span, replacementString: replacement) else { return false }
            storage.replaceCharacters(in: span, with: attributed)
            didChangeText()
        }
        setSelectedRange(result.selection)
        scrollRangeToVisible(result.selection)
        return true
    }
}
