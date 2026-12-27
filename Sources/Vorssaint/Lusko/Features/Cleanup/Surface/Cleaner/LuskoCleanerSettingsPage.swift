// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner outside its window: the short page in Settings, whose header has the Open button, and the panel in the menu bar
// dropdown and the quick launcher. Both only lead to the window. Nothing is scanned or cleaned from here.

import SwiftUI

/// What can be set up, how it stands, and the way to it. The setting itself is in the window, in one place.
struct LuskoCleanerSettingsPage: View {
    var body: some View {
        ScrollView {
            LuskoCleanerWindow.shared.rooted(LuskoCleanerSettingsRows())
                .frame(maxWidth: LuskoTheme.utilityColumnWidth)
                .padding(.horizontal, 24).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct LuskoCleanerSettingsRows: View {
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var settings: LuskoCleanerSettings
    @EnvironmentObject private var whatsApp: LuskoCleanerWhatsApp
    @Environment(\.cleanerText) private var text

    var body: some View {
        let s = text.s
        LuskoNavGroup("") {
            row("clock", s.schedule, s.scheduleTitle, value: text.schedule(settings.schedule), .schedule)
            LuskoHairline()
            row("slider.horizontal.3", s.options, s.rulesTitle, .options)
            LuskoHairline()
            row("message", s.whatsApp, "", value: whatsApp.rules.on ? s.on : s.off, .whatsApp)
            LuskoHairline()
            row("arrow.uturn.backward", s.undo, s.undoTitle, value: store.passes.isEmpty ? "" : text.number(store.passes.count), .undo)
        }
    }

    private func row(_ symbol: String, _ name: String, _ detail: String, value: String = "", _ route: LuskoCleanerRoute) -> some View {
        Button { LuskoCleanerWindow.shared.open(route) } label: {
            HStack(spacing: 13) {
                LuskoCleanerIcon(name: symbol, size: 18).foregroundStyle(LuskoTheme.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.muted)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 12)
                Text(verbatim: value).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2).monospacedDigit().lineLimit(1).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel([name, detail, value].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The panel with a way back, for the menu bar dropdown and the quick launcher.
struct PanelCleanerView: View {
    var onClose: () -> Void
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        LuskoCleanerWindow.shared.panel()
            .overlay(alignment: .topTrailing) {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.s.menuClose)
                .offset(x: 6, y: -5)
            }
            .padding(2)
    }
}
