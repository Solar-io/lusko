// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The decisions behind two small editor affordances, kept out of the views so the
// unit-test binary checks them (TEST-LINKED):
//
//   - where a control's tooltip goes (`LuskoHoverTipLayout`). The editor draws its
//     own tooltips on macOS 27, where SwiftUI's system tooltip bridge is switched
//     off (`screenshotSafeHelp`), so every icon still says what it does;
//   - what a key does inside a text mark being typed (`LuskoInlineTextKeys`):
//     Return finishes the text, as it always has, and Shift-Return starts a new line;
//   - how big the box that text is typed in is (`LuskoInlineTextBox`).

import AppKit

enum LuskoHoverTipLayout {
    /// Space between the control and its tip.
    static let gap: CGFloat = 6
    /// The tip never touches the screen's edge.
    static let margin: CGFloat = 4
    /// How long the pointer rests on a control before its tip shows.
    static let delay: TimeInterval = 0.55
    /// Within this long of a tip closing, the next control's tip shows at once, so
    /// running the pointer along the toolbar reads each name without waiting again.
    static let warmWindow: TimeInterval = 0.6

    /// The tip's frame in screen coordinates (origin bottom left, as AppKit's):
    /// centred under the control, moved sideways to stay on the visible screen, and
    /// above the control when there is no room below.
    static func frame(size: CGSize, anchor: CGRect, visible: CGRect) -> CGRect {
        let lowestX = visible.minX + margin
        let highestX = max(lowestX, visible.maxX - margin - size.width)
        let x = min(max(anchor.midX - size.width / 2, lowestX), highestX)
        var y = anchor.minY - gap - size.height
        if y < visible.minY + margin {
            y = anchor.maxY + gap
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// A tip's name and the keys in brackets after it ("Undo  (⌘Z)"), so the keys can
    /// be drawn quieter than the name. Text without a trailing bracket is all name.
    static func split(_ text: String) -> (title: String, shortcut: String?) {
        guard text.hasSuffix(")"), let open = text.range(of: "  (", options: .backwards) else {
            return (text, nil)
        }
        let title = String(text[..<open.lowerBound])
        let shortcut = String(text[open.upperBound..<text.index(before: text.endIndex)])
        guard !title.isEmpty, !shortcut.isEmpty else { return (text, nil) }
        return (title, shortcut)
    }
}

enum LuskoInlineTextKeys {
    enum Action: Equatable {
        /// Put a line break where the caret is.
        case newLine
        /// Finish the text, as Return and Escape always did.
        case commit
        /// Leave the key to the text view.
        case passThrough
    }

    /// What a command from the text being typed does. Return arrives as
    /// `insertNewline:` with or without Shift; Option-Return and Control-Return
    /// already mean a line break in every Mac text field, so they keep it.
    static func action(for selector: Selector, shift: Bool) -> Action {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            return shift ? .newLine : .commit
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertLineBreak(_:)):
            return .newLine
        case #selector(NSResponder.cancelOperation(_:)):
            return .commit
        default:
            return .passThrough
        }
    }
}

enum LuskoInlineTextBox {
    /// The box a text mark is typed in: as wide as its widest line, never narrower than
    /// `minWidth`, and one line tall per line, counting the empty line a trailing line
    /// break leaves for the caret. Measured from the string the way the renderer measures
    /// a mark (`ScreenshotRenderer.textBounds`), so the box hugs what will be drawn
    /// instead of running to the canvas edge.
    static func size(for text: String, font: NSFont, minWidth: CGFloat) -> CGSize {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let widest = lines.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        return CGSize(width: max(minWidth, ceil(widest) + 2),
                      height: ceil(lineHeight * CGFloat(max(1, lines.count))))
    }
}
