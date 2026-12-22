// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The two large text surfaces Prompt and Workbench share, and the small pieces around them. APP-ONLY.
//
// Both are `NSTextView`, for reasons that show up in use. The prompt editor needs a cursor to insert `{source}` at, smart quotes off (his text goes out as he
// typed it) and real undo. The request view holds what was sent, often hundreds of kilobytes: a SwiftUI `Text` of that size stalls the window, where a
// text view lays out only what is on screen and gives Find for free.

import AppKit
import SwiftUI

extension FilerTheme {
    static let nsT1 = LuskoTheme.inkNS
    static let nsAcct = LuskoTheme.accentInkNS
    static let nsSel = LuskoTheme.accentSoftNS
}

/// The prompt editor. `{source}` and `{output}` stand out wherever they are, because those two are filled in and everything else goes as written.
struct FilerPromptTextView: NSViewRepresentable {
    @Binding var text: String
    /// Set this to put text in at the cursor. It clears itself.
    @Binding var insertion: String?
    var identifier: String
    var label: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = Coordinator.font
        view.textColor = FilerTheme.nsT1
        view.insertionPointColor = FilerTheme.nsAcct
        view.textContainerInset = NSSize(width: 10, height: 12)
        view.defaultParagraphStyle = Coordinator.paragraph
        view.typingAttributes = Coordinator.typing
        // His words go out as he typed them.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(label)
        view.string = text
        context.coordinator.view = view
        context.coordinator.mark()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if view.string != text {
            view.string = text
            view.typingAttributes = Coordinator.typing
            context.coordinator.mark()
        }
        if let insertion {
            view.window?.makeFirstResponder(view)
            view.insertText(insertion, replacementRange: view.selectedRange())
            DispatchQueue.main.async { self.insertion = nil }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FilerPromptTextView
        weak var view: NSTextView?

        static let font = NSFont.systemFont(ofSize: 13)
        static let paragraph: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4
            return style
        }()
        static let typing: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: FilerTheme.nsT1, .paragraphStyle: paragraph]
        private static let token = try? NSRegularExpression(pattern: #"\{source\}|\{output\}"#)

        init(_ parent: FilerPromptTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            mark()
        }

        /// Temporary attributes: they colour what is on screen and are not part of the text, so undo and copying never see them.
        func mark() {
            guard let view, let manager = view.layoutManager else { return }
            let whole = NSRange(location: 0, length: (view.string as NSString).length)
            manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
            manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
            for match in Self.token?.matches(in: view.string, range: whole) ?? [] {
                manager.addTemporaryAttribute(.foregroundColor, value: FilerTheme.nsAcct, forCharacterRange: match.range)
                manager.addTemporaryAttribute(.backgroundColor, value: FilerTheme.nsSel, forCharacterRange: match.range)
            }
        }
    }
}

/// Read-only text of any size: what was sent, what came back. Monospaced, because this is the raw thing and its shape matters. Cmd-F finds in it.
struct FilerCodeTextView: NSViewRepresentable {
    var text: String
    var identifier: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.textColor = FilerTheme.nsT1
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.layoutManager?.allowsNonContiguousLayout = true
        view.setAccessibilityIdentifier(identifier)
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.scroll(.zero)
    }
}

/// A status in a thin outline: short capitals, the colour on the text and border only, so it reads at a glance and never fills a row with colour.
struct FilerStatusTag: View {
    enum Tone { case neutral, accent, warn }

    let text: String
    var tone = Tone.neutral

    private var color: Color {
        switch tone {
        case .neutral: return FilerTheme.t2
        case .accent: return FilerTheme.acct
        case .warn: return FilerTheme.warn
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(height: 16)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color.opacity(0.55), lineWidth: 1))
    }
}

/// A pop-up in the same shape as a folder chip.
struct FilerMenuChip<Content: View>: View {
    let text: String
    var identifier: String
    var label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 5) {
                Text(text).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3)
            }
            .foregroundStyle(FilerTheme.t1)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.ctl))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// The editor with what belongs to it: the two placeholders to drop in, and how long the text is. The Prompt page and Workbench's sheet both use it.
struct FilerPromptEditor: View {
    enum Stage: String, CaseIterable {
        case organizing, reading

        var label: String { self == .organizing ? LuskoToolWords.text("Organizing") : LuskoToolWords.text("Reading") }
        /// What editing this one costs, which is the reason they are two.
        var note: String {
            self == .organizing ? LuskoToolWords.text("Sent once, with the whole set. Editing it costs one request.") : LuskoToolWords.text("Sent with each file. Editing it reads every file again.")
        }
        var frame: FilerRequestFrame.Stage { self == .organizing ? .organize : .read }
    }

    @Binding var text: String
    let stage: Stage
    @State private var insertion: String?

    var body: some View {
        VStack(spacing: 8) {
            FilerPromptTextView(text: $text, insertion: $insertion, identifier: FilerIdentifiers.promptEditor, label: String(format: LuskoToolWords.text("%@ prompt"), stage.label))
                .id(stage)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
            HStack(spacing: 6) {
                if stage == .organizing {
                    Text(LuskoToolWords.text("Insert")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                    token(FilerRequestFrame.sourcePlaceholder, help: LuskoToolWords.text("Filled with the source folder's name, never its path."))
                    token(FilerRequestFrame.outputPlaceholder, help: LuskoToolWords.text("Filled with the output folder's name, never its path."))
                }
                Spacer(minLength: 0)
                Text(Self.count(text))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(FilerTheme.t3)
                    .accessibilityIdentifier(FilerIdentifiers.promptCount)
            }
        }
    }

    static func count(_ text: String) -> String {
        String(format: LuskoToolWords.text("%@, about %@"), "\(FilerBenchLook.plural(text.count, "character"))", "\(FilerBenchLook.plural(FilerPromptText.estimatedTokens(text), "token"))")
    }

    private func token(_ word: String, help: String) -> some View {
        Button { insertion = word } label: { FilerChip(text: word, outlined: true) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(String(format: LuskoToolWords.text("Insert %@"), "\(word)"))
            .accessibilityIdentifier(FilerIdentifiers.promptToken(word.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))))
    }
}
