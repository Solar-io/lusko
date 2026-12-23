// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The box a text mark is typed in on the editor's canvas. APP-ONLY.
//
// Upstream typed text marks in a one-line SwiftUI TextField, which has no way to
// start a second line. This is a plain text view instead: Return finishes the text
// as it always did, Escape too, and Shift-Return (or Option-Return) puts a line
// break where the caret is. The box grows with the text, line by line, and the
// renderer already draws and measures text over several lines, so what is typed
// here is what the canvas and the exported image show. The key decisions are in
// `LuskoInlineTextKeys` (tested).

import AppKit
import SwiftUI

struct LuskoInlineTextEditor: NSViewRepresentable {
    @Binding var text: String
    /// What the box opens with: the mark's text, before the binding has caught up.
    let initialText: String
    let font: NSFont
    let textColor: NSColor
    var alignment = LuskoMarkLook.Alignment.left
    /// Called with the text as typed when Return or Escape finishes it.
    let onFinish: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> LuskoInlineTextView {
        let view = LuskoInlineTextView(frame: .zero)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = .zero
        // SwiftUI sizes the view from `sizeThatFits`; the text itself never wraps.
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        if let container = view.textContainer {
            container.lineFragmentPadding = 0
            container.widthTracksTextView = false
            container.heightTracksTextView = false
            // Lines set centred or right need the box's own width to be set in.
            container.widthTracksTextView = alignment != .left
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                             height: CGFloat.greatestFiniteMagnitude)
        }
        view.delegate = context.coordinator
        style(view)
        view.string = initialText
        context.coordinator.seenText = text
        return view
    }

    func updateNSView(_ view: LuskoInlineTextView, context: Context) {
        context.coordinator.parent = self
        style(view)
        // Only a change made outside the box is pushed in; a binding that has not yet
        // caught up with the mark's text must not wipe what the box opened with.
        if text != context.coordinator.seenText {
            context.coordinator.seenText = text
            if view.string != text { view.string = text }
        }
    }

    /// The caller sizes the box from the text (`LuskoInlineTextBox`); the view fills it.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LuskoInlineTextView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 130, height: font.pointSize * 1.25))
    }

    private func style(_ view: LuskoInlineTextView) {
        if view.font != font { view.font = font }
        if view.textColor != textColor { view.textColor = textColor }
        let set: NSTextAlignment = alignment == .center ? .center : alignment == .right ? .right : .left
        if view.alignment != set { view.alignment = set }
        view.insertionPointColor = textColor
        view.typingAttributes = [.font: font, .foregroundColor: textColor]
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LuskoInlineTextEditor
        /// The binding's value the box last knew about.
        var seenText = ""

        init(_ parent: LuskoInlineTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            seenText = view.string
            parent.text = view.string
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            switch LuskoInlineTextKeys.action(for: commandSelector, shift: shift) {
            case .newLine:
                textView.insertText("\n", replacementRange: textView.selectedRange())
                return true
            case .commit:
                seenText = textView.string
                parent.text = textView.string
                parent.onFinish(textView.string)
                return true
            case .passThrough:
                return false
            }
        }
    }
}

final class LuskoInlineTextView: NSTextView {
    private var focusedOnce = false

    /// Typing starts at once, with what is already there selected, as the field it
    /// replaced did.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !focusedOnce else { return }
        focusedOnce = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.selectAll(nil)
        }
    }
}
