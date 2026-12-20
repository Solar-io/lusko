// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (gaps file §4.3). Tab View's pills: one for each column on screen, then Collections, which is the keyboard's last stop as well. The model's
// focus is what is selected, so the keys and the pointer cannot disagree about which list is showing. APP-ONLY.

import SwiftUI

struct LuskoClipTabBar: View {
    @ObservedObject var model: LuskoClipBrowserModel
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(model.onScreenColumns, id: \.rawValue) { column in
                    pill(column.title, selected: model.focus == .list && model.focusedColumn == column) { model.select(column: column) }
                }
                pill(LuskoClipStrings.collectionsHeading, selected: model.focus == .sidebar) { model.perform(.focusCollections) }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 44)
        .overlay(alignment: .trailing) {
            if model.focus == .list, LuskoClipViewMode.switchable(model.focusedColumn) {
                LuskoClipViewToggle(mode: model.viewMode(model.focusedColumn)) { model.toggleViewMode(model.focusedColumn) }
                    .padding(.trailing, 12)
            }
        }
        .background { LuskoClipDragRegion() }
    }

    private func pill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13 * LuskoClipAppearance.textScale(raw: textScale), weight: .bold))
                .foregroundStyle(selected ? LuskoClipTheme.ink : LuskoClipTheme.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? LuskoClipTheme.panelWell : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
