// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The formatting row, written once for both pads. The floating pad and the
/// island draw their controls differently and nothing else about the row
/// differs, so the appearance is a parameter and the row itself is shared:
/// a mark added here shows up in both, labelled and ordered the same way.
///
/// The row never scrolls: when it does not fit it drops to a shorter form
/// (the line styles fold into one menu, then everything but bold and italic),
/// so no horizontal scroller can appear under it.
struct ScratchpadFormatBar: View {
    enum Style {
        /// A window, on the system's own material.
        case pad
        /// The island, white on dark chrome.
        case island

        var buttonSize: CGFloat { self == .pad ? 26 : 28 }
        var cornerRadius: CGFloat { self == .pad ? 6 : 9 }
        var isDark: Bool { self == .island }
    }

    let style: Style
    /// The island edits through its own text view; the floating pad lets the
    /// service find the one belonging to its panel.
    var editor: NSTextView?
    var luskoTint: Color?  // LUSKO: the pad's bottom bar draws its marks in the paper's own ink
    /// The palette surface of the pad the bar sits on, for the colour swatches.
    var surface: ScratchpadRichSurface = .light

    @ObservedObject private var service = ScratchpadService.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.luskoScratchpadTextFormat) private var storedFormat = ScratchpadTextFormat.defaultsValue

    private var text: ScratchpadFeatureStrings { FeatureStrings.scratchpad(l10n.language) }
    private var tint: Color { luskoTint ?? (style.isDark ? .white.opacity(0.55) : .secondary) }  // LUSKO: tint seam
    private var isRich: Bool { ScratchpadTextFormat.sanitized(storedFormat) == .rich }

    var body: some View {
        if isRich { richBar } else { markdownBar }
    }

    // MARK: Markdown

    private var markdownBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                ForEach(ScratchpadMark.allCases, id: \.self) { markButton($0) }
            }
            HStack(spacing: 4) {
                ForEach(Array(ScratchpadMark.allCases.prefix(3)), id: \.self) { markButton($0) }
                Menu {
                    ForEach(Array(ScratchpadMark.allCases.dropFirst(3)), id: \.self) { mark in
                        Button(text.label(for: mark)) { service.apply(mark, through: editor) }
                    }
                } label: { moreLabel }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize()
            }
        }
    }

    private func markButton(_ mark: ScratchpadMark) -> some View {
        Button { service.apply(mark, through: editor) } label: {
            Group {
                // A letter where one says the thing better than any glyph: every
                // symbol for a heading reads as font size instead.
                if let glyph = mark.glyph {
                    Text(verbatim: glyph).font(.system(size: 13, weight: .semibold))
                } else {
                    Image(systemName: mark.symbol).font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(tint)
            .frame(width: style.buttonSize, height: style.buttonSize)
            .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(text.label(for: mark))
        .accessibilityLabel(text.label(for: mark))
    }

    // MARK: Rich

    private var richEditor: RichPadTextView? { editor as? RichPadTextView }
    private var state: ScratchpadRichFormatState { service.richState }

    private func perform(_ mark: ScratchpadRichMark) {
        service.applyRich(mark, through: richEditor)
    }

    private var richBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                inlineButtons
                divider
                lineButtons
                divider
                colorMenus
                clearButton
            }
            HStack(spacing: 2) {
                inlineButtons
                divider
                Menu { lineMenuItems } label: { menuLabel("paragraph", text.markHeading) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize()
                colorMenus
                clearButton
            }
            HStack(spacing: 2) {
                markToggle(.bold, "bold", active: state.bold)
                markToggle(.italic, "italic", active: state.italic)
                Menu {
                    Section { lineMenuItems }
                    Section {
                        Button(text.label(for: ScratchpadRichMark.underline)) { perform(.underline) }
                        Button(text.label(for: ScratchpadRichMark.strike)) { perform(.strike) }
                        Button(text.label(for: ScratchpadRichMark.code)) { perform(.code) }
                        Button(text.label(for: ScratchpadRichMark.link(nil))) { perform(.link(nil)) }
                    }
                    Section {
                        Menu(text.markTextColor) { colorItems }
                        Menu(text.markHighlight) { highlightItems }
                        Button(text.markClearFormatting) { perform(.clear) }
                    }
                } label: { moreLabel }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize()
            }
        }
    }

    private var inlineButtons: some View {
        HStack(spacing: 2) {
            markToggle(.bold, "bold", active: state.bold)
            markToggle(.italic, "italic", active: state.italic)
            markToggle(.underline, "underline", active: state.underline)
            markToggle(.strike, "strikethrough", active: state.strike)
            markToggle(.code, "chevron.left.slash.chevron.right", active: state.code)
            markToggle(.link(nil), "link", active: state.link)
        }
    }

    private var lineButtons: some View {
        HStack(spacing: 2) {
            markToggle(ScratchpadRichMark.heading, nil, glyph: "H", active: state.heading)
            markToggle(.bullet, "list.bullet", active: state.bullet)
            markToggle(.numbered, "list.number", active: state.numbered)
            markToggle(.task, "checklist", active: state.task)
            markToggle(.quote, "text.quote", active: state.quote)
        }
    }

    @ViewBuilder private var lineMenuItems: some View {
        Button(text.label(for: ScratchpadRichMark.heading)) { perform(.heading) }
        Button(text.label(for: ScratchpadRichMark.bullet)) { perform(.bullet) }
        Button(text.label(for: ScratchpadRichMark.numbered)) { perform(.numbered) }
        Button(text.label(for: ScratchpadRichMark.task)) { perform(.task) }
        Button(text.label(for: ScratchpadRichMark.quote)) { perform(.quote) }
    }

    private var colorMenus: some View {
        HStack(spacing: 2) {
            Menu { colorItems } label: {
                swatchLabel(glyph: "A", color: state.color.map { Color($0.rgb(on: surface).nsColor) })
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize()
            .help(text.markTextColor).accessibilityLabel(text.markTextColor)
            Menu { highlightItems } label: {
                swatchLabel(symbol: "highlighter", color: state.highlight.map { Color($0.rgb(on: surface).nsColor) })
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize()
            .help(text.markHighlight).accessibilityLabel(text.markHighlight)
        }
    }

    @ViewBuilder private var colorItems: some View {
        Button { perform(.color(nil)) } label: { swatchItem(text.colorDefault, rgb: nil, selected: state.color == nil) }
        ForEach(ScratchpadTextColor.allCases, id: \.self) { color in
            Button { perform(.color(color)) } label: {
                swatchItem(text.name(of: color), rgb: color.rgb(on: surface), selected: state.color == color)
            }
        }
    }

    @ViewBuilder private var highlightItems: some View {
        Button { perform(.highlight(nil)) } label: { swatchItem(text.highlightNone, rgb: nil, selected: state.highlight == nil) }
        ForEach(ScratchpadHighlight.allCases, id: \.self) { highlight in
            Button { perform(.highlight(highlight)) } label: {
                swatchItem(text.name(of: highlight), rgb: highlight.rgb(on: surface), selected: state.highlight == highlight)
            }
        }
    }

    private var clearButton: some View {
        Button { perform(.clear) } label: {
            Image(systemName: "eraser").font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: buttonSize, height: style.buttonSize)
                .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(text.markClearFormatting)
        .accessibilityLabel(text.markClearFormatting)
    }

    private var buttonSize: CGFloat { style == .pad ? 24 : 26 }

    private var divider: some View {
        Rectangle().fill(tint.opacity(0.25)).frame(width: 1, height: 14).padding(.horizontal, 3)
    }

    private func markToggle(_ mark: ScratchpadRichMark, _ symbol: String?, glyph: String? = nil, active: Bool) -> some View {
        Button { perform(mark) } label: {
            Group {
                if let glyph {
                    Text(verbatim: glyph).font(.system(size: 13, weight: .semibold))
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                }
            }
            .foregroundStyle(active ? activeTint : tint)
            .frame(width: buttonSize, height: style.buttonSize)
            .background {
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .fill(activeTint.opacity(active ? 0.18 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(text.label(for: mark))
        .accessibilityLabel(text.label(for: mark))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// The pressed look: the paper's own ink, a little stronger than the rest.
    private var activeTint: Color { luskoTint.map { $0 } ?? (style.isDark ? .white : .primary) }

    private var moreLabel: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: buttonSize, height: style.buttonSize)
            .contentShape(Rectangle())
    }

    private func menuLabel(_ symbol: String, _ title: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: buttonSize, height: style.buttonSize)
            .contentShape(Rectangle())
            .help(title)
    }

    /// A letter or symbol over a bar in the colour in force.
    private func swatchLabel(glyph: String? = nil, symbol: String? = nil, color: Color?) -> some View {
        VStack(spacing: 1.5) {
            Group {
                if let glyph { Text(verbatim: glyph).font(.system(size: 13, weight: .semibold)) }
                else if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            }
            .foregroundStyle(tint)
            Capsule().fill(color ?? tint.opacity(0.35)).frame(width: 13, height: 3)
        }
        .frame(width: buttonSize, height: style.buttonSize)
        .contentShape(Rectangle())
    }

    private func swatchItem(_ title: String, rgb: LuskoPadRGB?, selected: Bool) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(nsImage: Self.swatch(rgb, selected: selected))
        }
    }

    /// A small coloured disc for a menu row, ringed when it is the one in force.
    private static func swatch(_ rgb: LuskoPadRGB?, selected: Bool) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            let disc = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            if let rgb {
                rgb.nsColor.setFill()
                disc.fill()
            } else {
                NSColor.secondaryLabelColor.setStroke()
                disc.lineWidth = 1
                disc.stroke()
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: rect.minX + 3, y: rect.minY + 3))
                slash.line(to: NSPoint(x: rect.maxX - 3, y: rect.maxY - 3))
                slash.lineWidth = 1
                slash.stroke()
            }
            if selected {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
                ring.lineWidth = 1.5
                NSColor.labelColor.setStroke()
                ring.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
