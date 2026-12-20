// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/lusko/WPW-WRITER.md §8). The `LuskoPanelSurface` conformance, the claim in the descriptor's
// `panelSectionID` made good (the "page shipped dead" guard, `--config-validate`, fails in the real app if it goes missing), and
// the section itself: the dropdown's quick view of Strike. Whether it is on and what it does in the app you were just in, a quick mode
// and profile switch, Pause 1 h / Resume, the last fix with Undo and "Add to dictionary", the engine state, and two ways on: the Strike
// window (Today's record) and Strike's settings on its page in Lusko's window. All the words and decisions come from `LuskoWriterPanelModel` (pure, tested); this file only
// draws them in rounded cards.
//
// Undo here follows the Cmd-Z rules: it works only while nothing has been typed or clicked since the fix and the app the fix
// was made in is still in front. If opening the panel makes Lusko the frontmost app, the record is gone by design and the
// button stays disabled. The live check says whether that happens (UNTESTED where it was not run).

import AppKit
import SwiftUI

extension LuskoWriterFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoWriterPanelSection())
    }
}

struct LuskoWriterPanelSection: View {
    @ObservedObject private var service = LuskoWriterService.shared

    var body: some View {
        // Once a second, so Undo goes dark the moment its window closes and Resume turns into Pause when a pause ends.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            content(service.panelModel())
        }
        .onAppear { service.sync() }
    }

    @ViewBuilder
    private func content(_ model: LuskoWriterPanelModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            stateCard(model)
            if let fix = model.lastFix { fixCard(fix) }
            if let card = model.hostTypingCard { LuskoWriterHostTypingCard(card: card) }
            if let notice = service.panelNotice {
                LuskoWriterWarningText(notice).padding(.horizontal, 4)
            }
            LuskoWriterCaption(model.engineLine).padding(.horizontal, 4)
            openWindowButton
        }
    }

    // MARK: cards

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stateCard(_ model: LuskoWriterPanelModel) -> some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: model.tone.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(model.tone.tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.headline).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let detail = model.detail {
                        Text(detail).font(.strikeCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 6)
                if model.showsPause {
                    Button(model.pauseTitle) {
                        if model.isPaused { service.resume() } else { service.pause(minutes: 60) }
                    }
                    .controlSize(.small)
                }
            }
            if model.tone == .needsAccess {
                Button { Permissions.shared.openAccessibilitySettings() } label: {
                    Text(LuskoWriterStrings.openSystemSettings).frame(maxWidth: .infinity)
                }
                .buttonStyle(.luskoProminent)
                .controlSize(.small)
            }
            modeRows(model)
        }
    }

    @ViewBuilder
    private func modeRows(_ model: LuskoWriterPanelModel) -> some View {
        if model.showsModeRows, let mode = model.mode, let app = service.externalApp?.bundleID {
            Divider()
            HStack {
                Text(LuskoWriterStrings.panelModeLabel).font(.system(size: 12))
                Spacer()
                Picker(LuskoWriterStrings.panelModeLabel, selection: Binding(get: { mode }, set: { service.setMode($0, for: app) })) {
                    ForEach(model.modeChoices, id: \.rawValue) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 138)
            }
            HStack {
                Text(LuskoWriterStrings.profileAppLabel).font(.system(size: 12))
                Spacer()
                LuskoWriterProfilePicker(bundleID: app, width: 138).controlSize(.small).id(app)
            }
        } else if model.tone != .needsAccess, let note = model.modeNote {
            Divider()
            Text(note).font(.strikeCaption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fixCard(_ fix: LuskoWriterPanelModel.LastFixCard) -> some View {
        card {
            HStack(spacing: 6) {
                Text(LuskoWriterStrings.panelLastFix).font(.strikeCaption).foregroundStyle(.secondary)
                if let kind = fix.kind { LuskoWriterFixKindChip(title: kind) }
                Spacer(minLength: 6)
                Text(fix.appName).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            // Before and after live here and on the Overview, nowhere else: there is no before/after popup while typing (spec 3).
            LuskoWriterFixLines(parts: fix.parts, labelWidth: 46, labelFont: .system(size: 10), textFont: .system(size: 12))
            HStack(spacing: 8) {
                Button(LuskoWriterStrings.panelUndo) { service.undoLastFix() }
                    .controlSize(.small)
                    .disabled(!fix.canUndo)
                    .help(fix.canUndo ? "" : LuskoWriterStrings.panelUndoUnavailable)
                LuskoWriterAddWordButton(words: fix.addWords)
                Spacer(minLength: 0)
            }
        }
    }

    /// The app (Today's record, in its window) and its settings (Strike's page in Lusko's window), side by side: neither is behind
    /// the other.
    private var openWindowButton: some View {
        HStack(spacing: 6) {
            footerButton(LuskoWriterStrings.openStrike, symbol: "macwindow") { LuskoWriterFeature.openWindow() }
                .accessibilityIdentifier("strike.panel.open")
            footerButton(LuskoWriterStrings.panelSettings, symbol: "gearshape") { LuskoWriterFeature.openSettings() }
                .accessibilityLabel(LuskoWriterStrings.todaySettings)
                .accessibilityIdentifier("strike.panel.settings")
        }
    }

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Color.accentColor)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
