// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The buttons Share Files is built from. APP-ONLY (Surface/). Everything that can be clicked is at least 28 points high,
// most of it 32, and a bare symbol always has a tooltip.

import SwiftUI

/// A bare symbol with a soft well under the pointer.
struct LuskoShareIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 32
    var tint: Color = LuskoTheme.ink2
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(shape.fill(hovering ? LuskoTheme.well : .clear))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// An outlined button with words.
struct LuskoSharePill: View {
    let title: String
    var height: CGFloat = 32
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                .padding(.horizontal, 13).frame(height: height)
                .background(shape.fill(hovering ? LuskoTheme.well : LuskoTheme.surface))
                .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 1))
                .contentShape(shape)
                .fixedSize()
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
    }
}

/// The one filled button on a card.
struct LuskoShareFilled: ButtonStyle {
    var fill: Color?
    var height: CGFloat = 36
    var isWide = true
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.onAccent(for: scheme))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: height, maxHeight: height)
            .background(shape.fill(fill ?? LuskoTheme.accent(for: scheme)))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(shape)
    }
}

/// A value that opens a menu: its words and a small chevron.
struct LuskoShareMenu<Items: View>: View {
    let title: String
    let label: String
    var color = LuskoTheme.ink
    @ViewBuilder let items: () -> Items
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Menu(content: items) {
            HStack(spacing: 4) {
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(LuskoTheme.muted)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 6).frame(height: 28)
            .background(shape.fill(hovering ? LuskoTheme.well : .clear))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .luskoFocusRing(shape)
        .accessibilityLabel(label)
    }
}

struct LuskoShareTightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
