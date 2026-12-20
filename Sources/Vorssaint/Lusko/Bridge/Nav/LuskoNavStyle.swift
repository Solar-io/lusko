// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The pieces the nav, the page header and the Available page draw with: a few
// small components. Their colours are `LuskoTheme`'s.

import AppKit
import SwiftUI

/// A status in a thin outline: short, uppercase, the colour on text and border
/// only (the style guide, section 6).
struct LuskoNavTag: View {
    enum Tone { case accent, ok, warn, muted }
    let text: String
    var tone: Tone = .accent

    private var color: Color {
        switch tone {
        case .accent: return LuskoTheme.accentInk
        case .ok: return LuskoTheme.ok
        case .warn: return LuskoTheme.warn
        case .muted: return LuskoTheme.muted
        }
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .tracking(0.6)
            .lineLimit(1)
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color, lineWidth: 1))
            .fixedSize()
    }
}

/// The mockups' round button: outlined on the surface, or amber when it is the
/// one thing to do. Keyboard focus draws an amber ring, not the system's blue one.
struct LuskoPillButtonStyle: PrimitiveButtonStyle {
    var prominent = false
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(LuskoPillButtonFace(prominent: prominent, small: small))
            .luskoFocusRing(Capsule(style: .continuous))
    }
}

private struct LuskoPillButtonFace: ButtonStyle {
    var prominent = false
    var small = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 11.5 : 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, small ? 11 : 14)
            .frame(height: small ? 24 : 28)
            .foregroundStyle(prominent ? LuskoTheme.onAccent : LuskoTheme.ink)
            .background(Capsule(style: .continuous).fill(prominent ? LuskoTheme.accent : LuskoTheme.surface))
            .overlay(Capsule(style: .continuous)
                .strokeBorder(prominent ? Color.clear : LuskoTheme.line, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

/// A small round icon button (the star, the page's gear), with an amber focus ring.
struct LuskoRoundIconButtonStyle: PrimitiveButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(LuskoRoundIconButtonFace(active: active))
            .luskoFocusRing(Circle())
    }
}

/// The round icon button's look on its own, for a `Menu` (a menu takes a `ButtonStyle`, not a primitive
/// one). Put `.luskoFocusRing(Circle())` on the menu with it.
struct LuskoRoundIconButtonFace: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(active ? LuskoTheme.accentInk : LuskoTheme.muted)
            .frame(width: 28, height: 28)
            .background(Circle().fill(configuration.isPressed ? LuskoTheme.well : Color.clear))
            .contentShape(Circle())
    }
}

/// A group of rows: a muted heading above a rounded surface with hairlines.
struct LuskoNavGroup<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.muted)
                    Spacer(minLength: 8)
                    trailing
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 0) { content }
                .luskoCardBackground()
        }
    }
}

struct LuskoHairline: View {
    var inset: CGFloat = 0
    var body: some View {
        Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.leading, inset)
    }
}

/// A utility's page icon: the bare glyph in a thin circle (an app gets its
/// amber tile instead, `LuskoAppTile`).
struct LuskoCircledGlyph: View {
    let symbolName: String
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size * 0.44))
            .foregroundStyle(LuskoTheme.ink2)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(LuskoTheme.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The large icon on a page header and an Available card.
struct LuskoNavLargeIcon: View {
    let item: LuskoNavItem
    var size: CGFloat = 44

    var body: some View {
        if item.kind == .utility {
            LuskoCircledGlyph(symbolName: item.symbolName, size: size)
        } else {
            LuskoAppTile(symbolName: item.symbolName, size: size)
        }
    }
}

/// Equal columns, as many as fit at `minimum` wide, rows as tall as their
/// tallest card: LazyVGrid's adaptive layout without the laziness. Available
/// scrolls to a row inside a card far down the page, and a lazy grid has not
/// made that card yet, so the scroll found nothing.
struct LuskoAdaptiveGrid: Layout {
    var minimum: CGFloat
    var spacing: CGFloat = 10

    private struct Rows {
        let columnCount: Int
        let columnWidth: CGFloat
        let heights: [CGFloat]
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> Rows {
        let count = max(1, Int((width + spacing) / (minimum + spacing)))
        let columnWidth = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        let proposal = ProposedViewSize(width: columnWidth, height: nil)
        let heights = stride(from: 0, to: subviews.count, by: count).map { start in
            subviews[start..<min(start + count, subviews.count)]
                .map { $0.sizeThatFits(proposal).height }.max() ?? 0
        }
        return Rows(columnCount: count, columnWidth: columnWidth, heights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimum
        let layout = rows(subviews, width: width)
        let height = layout.heights.reduce(0, +) + spacing * CGFloat(max(0, layout.heights.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in layout.heights.enumerated() {
            for column in 0..<layout.columnCount {
                let index = row * layout.columnCount + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (layout.columnWidth + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: layout.columnWidth, height: height))
            }
            y += height + spacing
        }
    }
}

// MARK: - The utility column

/// The centred column a utility page's settings sit in (the opt-1 utility mockup): the page
/// header above has the switch, the status line and the menu bar choice; this holds what
/// is left, as groups.
struct LuskoUtilityColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: LuskoTheme.utilityColumnWidth, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
        }
    }
}

/// One titled group of controls in the column. Native rows (toggles, pickers, fields) keep
/// their own label and control alignment, so no setting changes shape; only the card does.
struct LuskoColumnSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        LuskoNavGroup(title) {
            Form { content }
                .formStyle(.columns)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A group whose content draws its own rows (a card per account, a banner).
struct LuskoColumnCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LuskoNavGroup("") {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
