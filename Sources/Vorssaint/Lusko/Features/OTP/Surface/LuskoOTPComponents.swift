// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the small pieces the panel and the Settings page share. APP-ONLY (Surface/), drawn from
// LuskoTheme only, so the renderer (Tools/lusko-otp-render.sh) compiles them as they ship.
//
// The look: Lusko's cream and warm near-black grounds, one amber accent, cards that lift with a soft shadow, big
// light-weight numbers with tabular figures (the System Monitor style), and status colours only where they mean
// something: amber-orange when a code is about to change, green for "Copied", red for delete.

import SwiftUI

/// One letter on a warm tile: the account's mark. No favicons and no network (WPO-OTP §1).
struct LuskoOTPMonogram: View {
    let account: LuskoOTPAccount
    var size: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Text(account.monogram)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(account.isUnnamed ? LuskoTheme.muted : LuskoTheme.ink2)
            .frame(width: size, height: size)
            .background(shape.fill(LuskoTheme.sunk))
            .overlay(shape.strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Time left on a code: a thin ring that empties, with the seconds beside it when there is room. Turns to the
/// warning colour in the last five seconds, when a copied code may expire before it is pasted.
struct LuskoOTPCountdown: View {
    let secondsLeft: Int
    let period: Int
    var size: CGFloat = 16
    var showsLabel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expiring: Bool { secondsLeft <= LuskoOTPPanelModel.expiringSeconds }
    private var fraction: CGFloat { period > 0 ? CGFloat(secondsLeft) / CGFloat(period) : 0 }
    private var tint: Color { expiring ? LuskoTheme.warn : LuskoTheme.accent }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().stroke(LuskoTheme.chartTrackStrong, lineWidth: size > 14 ? 2.5 : 2)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: size > 14 ? 2.5 : 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // Runs down smoothly between ticks; jumps back to full when the code changes.
                    .animation(reduceMotion || secondsLeft == period ? nil : .linear(duration: 1), value: secondsLeft)
            }
            .frame(width: size, height: size)
            if showsLabel {
                Text(LuskoOTPStrings.secondsLeft(secondsLeft))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(expiring ? LuskoTheme.warn : LuskoTheme.muted)
                    .frame(minWidth: 30, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LuskoOTPStrings.secondsLeftSpoken(secondsLeft))
    }
}

/// A short status in an outline: text and border in the status colour, no fill (the style guide §6).
struct LuskoOTPTag: View {
    let text: String
    var color: Color = LuskoTheme.muted

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(color.opacity(0.7), lineWidth: 1))
            .fixedSize()
    }
}

/// A bare glyph button that shows a soft well on hover: the panel footer's add and settings buttons.
struct LuskoOTPIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? LuskoTheme.ink2 : LuskoTheme.muted)
                .frame(width: 26, height: 26)
                .background(Circle().fill(hovering ? LuskoTheme.well : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .luskoFocusRing(Circle())
        .help(label)
        .accessibilityLabel(label)
    }
}
