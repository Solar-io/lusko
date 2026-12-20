// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 and R5 (docs/lusko/WPQ-CLIPBOARD.md §10.5, gaps file §4.6). The parts of the panel that are not a list: the banners, the drop highlight and what opens on
// top. APP-ONLY.

import SwiftUI

/// A line each for what needs the person, and nothing when all is well (§4.2, §8.5, §12.2).
struct LuskoClipBanners: View {
    @ObservedObject var state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ForEach(state.missing, id: \.self) { item in
            banner(LuskoClipStrings.missingLine(item)) {
                if item == .captureOff {
                    Button(LuskoClipStrings.turnOnCapture) { actions.turnOnCapture() }
                } else {
                    Button(LuskoClipStrings.openClipboardSettings) { actions.openClipboardSettings() }
                }
            }
        }
        if state.storeWasRebuilt {
            banner(LuskoClipStrings.storeUnreadableMoved) { EmptyView() }
        }
        if let problem = state.problem, problem.kind != .write {
            banner(LuskoClipStrings.problem(problem)) { EmptyView() }
        } else if state.writeFailures > 0 {
            banner(LuskoClipStrings.writeFailures(state.writeFailures)) { EmptyView() }
        }
        if let paused = state.aiPaused {
            banner(paused) {
                Button(LuskoClipStrings.aiTryAgain) { actions.suggest(rows: nil) }.disabled(state.aiRunning)
            }
        }
    }

    private func banner<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoClipTheme.amber)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoClipTheme.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action().controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(LuskoClipTheme.amber.opacity(scheme == .dark ? 0.10 : 0.08))
    }
}

/// Something from another app is over the window.
struct LuskoClipDropHighlight: View {
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .padding(4)
            Text(LuskoClipStrings.dropOnWindow(LuskoClipStrings.sidebarHistory))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoClipTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(LuskoClipTheme.raised, in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
        }
        .allowsHitTesting(false)
    }
}

/// The questions, the forms and the filing picker. These stay solid over the panel: they sit on top of live rows, and a form that lets them through cannot be read.
struct LuskoClipWindowLayers: View {
    @ObservedObject var model: LuskoClipBrowserModel

    /// Which layer is up. Only this fades: a form's own typing moves nothing here.
    private var layer: Int { model.confirmation != nil ? 1 : model.clearConfirmation != nil ? 2 : model.editor != nil ? 3 : model.picker != nil ? 4 : 0 }

    var body: some View {
        Group { current }
            .transition(.opacity)
            .animation(.easeOut(duration: LuskoClipMotion.hover), value: layer)
    }

    @ViewBuilder
    private var current: some View {
        if let confirmation = model.confirmation {
            LuskoClipOverlay(dismiss: { model.escape() }) {
                LuskoClipQuestion(title: LuskoClipStrings.deleteCollectionTitle(confirmation.name),
                                  message: LuskoClipStrings.deleteCollectionBody(onlyHere: confirmation.onlyHere),
                                  confirm: LuskoClipStrings.deleteCollection,
                                  onConfirm: { model.confirmDeleteCollection() }, onCancel: { model.escape() })
            }
        } else if let clear = model.clearConfirmation {
            LuskoClipOverlay(dismiss: { model.escape() }) {
                if let column = clear.column {
                    LuskoClipQuestion(title: LuskoClipStrings.clearColumnTitle(clear.deleted, column: column.title),
                                      message: LuskoClipStrings.clearColumnBody(keptInCollections: clear.keptInCollections, pinned: clear.pinned),
                                      confirm: LuskoClipStrings.clearColumnConfirm,
                                      onConfirm: { model.confirmClear() }, onCancel: { model.escape() })
                } else {
                    LuskoClipQuestion(title: LuskoClipStrings.clearTitle(clear.deleted),
                                      message: LuskoClipStrings.clearBody(keptInCollections: clear.keptInCollections, pinned: clear.pinned),
                                      confirm: LuskoClipStrings.clearConfirm,
                                      onConfirm: { model.confirmClear() }, onCancel: { model.escape() })
                }
            }
        } else if let editor = model.editor {
            LuskoClipOverlay(width: editor.showsText ? 460 : 380, dismiss: { model.escape() }) {
                LuskoClipForm(model: model, editor: editor)
            }
        } else if let picker = model.picker {
            LuskoClipOverlay(width: 340, nearTop: true, dismiss: { model.escape() }) {
                LuskoClipFilingPicker(model: model, picker: picker)
            }
        }
    }
}
