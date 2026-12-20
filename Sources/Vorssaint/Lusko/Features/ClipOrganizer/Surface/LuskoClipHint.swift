// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (gaps file §4.6, G08, G67). The hint pill that replaces the old status strip: at the bottom middle of the panel. Work in progress
// holds it, with a thin bar when the work can say how far along it is; a line leaves when the model clears it (`statusLifetime`). It has no timer of its own: a task or onAppear on a
// view that is empty at the time never runs, which is how a refusal once never showed. APP-ONLY: what it says comes from the model and the window state.

import SwiftUI

struct LuskoClipHint: View {
    @ObservedObject var model: LuskoClipBrowserModel
    @ObservedObject var state: LuskoClipWindowState

    private var line: String? {
        if let status = model.status { return status }
        if state.aiRunning { return LuskoClipStrings.suggesting }
        if state.importing { return LuskoClipStrings.importing }
        return nil
    }

    var body: some View {
        Group {
            if let text = line {
                VStack(spacing: 0) {
                    // The whole line, wrapped: a refusal gives its reason in a sentence or two, and a cut-off reason is no reason.
                    Text(text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(LuskoClipTheme.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                    if let progress = model.addProgress, progress.total > 0 {
                        ProgressView(value: Double(progress.done), total: Double(progress.total))
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .tint(Color.accentColor)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 3)
                    }
                }
                .frame(minHeight: 30)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: model.addProgress == nil && text.count < 48, vertical: true)
                .background(LuskoClipTheme.panelSolid, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(LuskoClipTheme.panelRule, lineWidth: 1))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.easeOut(duration: LuskoClipMotion.column), value: line)
    }
}
