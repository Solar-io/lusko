// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 and R8 (docs/lusko/WPQ-CLIPBOARD.md §3.5, §10.2; docs/lusko/WPR-CLIPBOARD-PANEL.md §3.8). What the preview card shows: the whole of an item, fetched on
// demand. APP-ONLY. `LuskoClipPreviewCard` is the card around it.
//
// Text goes through one read-only text view, because a body can be a million characters, which SwiftUI's `Text` cannot lay out. Formatted text is RTF already
// parsed off the main thread, passed through `LuskoClipRichLegibility` for the appearance it is drawn in; HTML never reaches here (§3.5). Links in it go nowhere.

import AppKit
import SwiftUI

/// The whole of an item: a picture, a list of files, a colour, a link or a text, inside the card's own inset and in the panel's words.
struct LuskoClipPreviewContent: View {
    let item: LuskoClipItem
    let rich: LuskoClipRichPreview?
    let gone: Bool
    let tokens: [String]
    let imageURL: URL?

    var body: some View {
        switch item.row.kind {
        case .image:
            if let imageURL {
                ClipboardThumbnailImage(source: .file(path: imageURL.path, maxPixelSize: 900), aspectRatio: aspect(item.row))
                    .clipShape(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.panelRule, lineWidth: 1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .files:
            LuskoClipFileList(paths: item.filePaths, gone: gone)
        case .text:
            if item.row.column == "color", let color = LuskoClipColorParser.swatch(item.body ?? item.row.preview) {
                colorPreview(color, text: item.body ?? item.row.preview)
            } else if item.row.column == "link" {
                linkPreview
            } else {
                textPreview
            }
        }
    }

    private func aspect(_ row: LuskoClipRow) -> CGFloat? {
        guard let width = row.imageWidth, let height = row.imageHeight, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }

    @ViewBuilder
    private var textPreview: some View {
        // The text view brings its own margin, so it runs to the card's edge and its words line up with the inset.
        let inset = LuskoClipPreviewMetrics.inset - 5
        if case .formatted(let text)? = rich {
            LuskoClipTextPane(content: .formatted(text), identity: item.row.id, tokens: tokens, inset: inset)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if case .plainMarked? = rich {
                    Text(LuskoClipStrings.formattedMark)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoClipTheme.secondary)
                        .padding(.horizontal, LuskoClipPreviewMetrics.inset)
                        .padding(.bottom, 4)
                }
                LuskoClipTextPane(content: .plain(item.body ?? "", code: item.row.column == "code"), identity: item.row.id, tokens: tokens, inset: inset)
            }
        }
    }

    private func colorPreview(_ color: ColorValue, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                // Alpha shows on a checker, as it does on the row (gaps file §4.4).
                if color.alpha < 1 { LuskoClipChecker() }
                Rectangle().fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
            }
            .clipShape(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.panelRule, lineWidth: 1))
            .frame(maxHeight: LuskoClipPreviewMetrics.swatchHeight)
            // The panel's colours are sans, as on the page (G30).
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoClipTheme.ink)
                .lineLimit(3)
                .textSelection(.enabled)
        }
    }

    private var linkPreview: some View {
        // What paste sends, not the original under the cleaned path: it says the same as the row (R1, G51).
        let cleaning = LuskoClipDefaults.cleanLinks()
        let rules = LuskoClipLinkPaste.currentRules()
        let link = LuskoClipRowFormat.link(item.row, address: LuskoClipLinkPaste.shown(row: item.row, enabled: cleaning, rules: rules))
        let sent = item.body.map { cleaning ? LuskoClipLinkPaste.text($0, rules: rules) : $0 }
        return ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(link.host).font(.system(size: 17, weight: .medium)).foregroundStyle(LuskoClipTheme.ink)
                Text(link.path.isEmpty ? (item.row.cleanURL ?? "") : link.path)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoClipTheme.link)
                    .textSelection(.enabled)
                if let body = sent, body.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") {
                    Text(body).font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary).textSelection(.enabled).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What a colour with alpha is seen against.
private struct LuskoClipChecker: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 8
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0...Int(size.height / step) {
                for column in 0...Int(size.width / step) where (row + column) % 2 == 0 {
                    context.fill(Path(CGRect(x: CGFloat(column) * step, y: CGFloat(row) * step, width: step, height: step)), with: .color(Color(white: 0.75)))
                }
            }
        }
    }
}

/// A file row's files, one line each, with a mark on those that have gone.
private struct LuskoClipFileList: View {
    let paths: [String]
    let gone: Bool
    /// Enough to see what it is. A hundred paths is what upstream's capture allows.
    private static let shown = 40

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(Array(paths.prefix(Self.shown)), id: \.self) { path in
                    line(path)
                }
            }
        }
    }

    private func line(_ path: String) -> some View {
        var info = stat()
        let missing = gone && lstat(path, &info) != 0
        return HStack(alignment: .top, spacing: 8) {
            Image(nsImage: ClipboardImageStore.fileIcon(atPath: path)).resizable().frame(width: 28, height: 28).opacity(missing ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text((path as NSString).lastPathComponent)
                        .font(.system(size: 13))
                        .foregroundStyle(missing ? LuskoClipTheme.secondary : LuskoClipTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if missing { LuskoClipTag(text: LuskoClipStrings.missingTag, tone: .amber).help(LuskoClipStrings.missingFile) }
                }
                Text((path as NSString).deletingLastPathComponent)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoClipTheme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }
}

/// The read-only text view: a body of any size, or formatted text. Selectable, and a link in it goes nowhere.
struct LuskoClipTextPane: NSViewRepresentable {
    enum Content {
        case plain(String, code: Bool)
        case formatted(NSAttributedString)

        var isFormatted: Bool {
            if case .formatted = self { return true }
            return false
        }
    }

    let content: Content
    let identity: String
    let tokens: [String]
    var inset: CGFloat = 9
    @Environment(\.colorScheme) private var scheme

    /// Matches are marked this far into a body: past it the mark would cost more than it shows.
    private static let markedCharacters = 64_000

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.importsGraphics = false
        view.isAutomaticLinkDetectionEnabled = false
        view.textContainerInset = NSSize(width: inset, height: 4)
        view.layoutManager?.allowsNonContiguousLayout = true
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let key = "\(identity)|\(content.isFormatted)|\(scheme == .dark)|\(tokens.joined(separator: " "))"
        guard context.coordinator.shown != key else { return }
        context.coordinator.shown = key
        view.linkTextAttributes = [.foregroundColor: NSColor.controlAccentColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.arrow]
        view.textStorage?.setAttributedString(attributed())
        view.scroll(.zero)
    }

    /// How tall the words are at this width. Measures the start of a text and no more: a body can be a million characters, and a card has room for a screen of it.
    static func height(of content: Content, width: CGFloat, dark: Bool) -> CGFloat {
        let shown = 4_000
        let text: NSAttributedString
        switch content {
        case .plain(let words, let code): text = plain(String(words.prefix(shown)), code: code, dark: dark)
        case .formatted(let words): text = words.length > shown ? words.attributedSubstring(from: NSRange(location: 0, length: shown)) : words
        }
        let room = NSSize(width: width, height: .greatestFiniteMagnitude)
        return ceil(text.boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 8
    }

    private static func plain(_ text: String, code: Bool, dark: Bool) -> NSMutableAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = code ? 2 : 3
        let font: NSFont = code ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        return NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: LuskoClipPalette.scheme(dark: dark).ink.color, .paragraphStyle: paragraph])
    }

    private func attributed() -> NSAttributedString {
        let dark = scheme == .dark
        let result: NSMutableAttributedString
        switch content {
        case .plain(let text, let code):
            result = Self.plain(text, code: code, dark: dark)
        case .formatted(let text):
            result = NSMutableAttributedString(attributedString: LuskoClipRichLegibility.adapted(text, dark: dark))
        }
        let visible = String(result.string.prefix(Self.markedCharacters))
        for range in ClipboardHistorySearch.highlightRanges(in: visible, tokens: tokens) {
            result.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(dark ? 0.42 : 0.24), range: NSRange(range, in: visible))
        }
        return result
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var shown: String?

        /// Handled, so the system never opens it: a link in a clip is not followed.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool { true }
    }
}
