// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (gaps file §3.5, §4.6). The floating bar of a multi-selection, in the hint pill's place. A batch stays inside one column, so the bar observes
// that one list; it stays until Esc or its ×. Paste is unformatted, as S5 recommends. APP-ONLY.

import SwiftUI

struct LuskoClipBatchBar: View {
    @ObservedObject var pager: LuskoClipColumnPager
    let model: LuskoClipBrowserModel

    var body: some View {
        if !pager.batch.isEmpty {
            HStack(spacing: 2) {
                Text(LuskoClipStrings.batchCount(pager.batch.count))
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(LuskoClipTheme.secondary)
                    .padding(.leading, 12)
                    .padding(.trailing, 6)
                    .fixedSize()
                action(LuskoClipStrings.batchPaste) { model.paste(plain: true) }
                action(LuskoClipStrings.batchCopy) { model.perform(.copyOnly) }
                action(LuskoClipStrings.batchPin) { model.perform(.pin) }
                action(LuskoClipStrings.batchFile) { model.perform(.fileSelection) }
                action(LuskoClipStrings.batchDelete) { model.perform(.delete) }
                Button { pager.batch = [] } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LuskoClipTheme.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(LuskoClipStrings.batchClear)
                .accessibilityLabel(LuskoClipStrings.batchClear)
            }
            .padding(.horizontal, 4)
            .frame(height: 36)
            .background(LuskoClipTheme.panelSolid, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(LuskoClipTheme.panelRule, lineWidth: 1))
            .fixedSize()
        }
    }

    private func action(_ title: String, run: @escaping () -> Void) -> some View {
        LuskoClipBatchButton(title: title, run: run)
    }
}

private struct LuskoClipBatchButton: View {
    let title: String
    let run: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: run) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(LuskoClipTheme.ink)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(hovered ? LuskoClipTheme.panelWell : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
