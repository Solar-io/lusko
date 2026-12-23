// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the side panel shows for a selected title card or still: the words, the colour behind them and how long it lasts.

import SwiftUI

struct RecorderCardPanel: View {
    @ObservedObject var model: RecorderEditorModel
    let index: Int
    let clip: RecorderClip
    @ObservedObject private var l10n = L10n.shared
    /// Typing is one step of undo, from the field taking the focus to losing it.
    @FocusState private var typing: Bool

    private var strings: LuskoTimelineStrings { LuskoTimelineStrings.for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if clip.kind == .card {
                Text(strings.cardText).font(.system(size: 11))
                TextField(strings.cardText, text: Binding(get: { clip.text ?? "" },
                                                          set: { model.setCard(clip.id, text: $0) }), axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    .onChange(of: typing) { _, focused in
                        if focused { model.beginDrag() } else { model.endDrag() }
                    }
                    .onDisappear { if typing { model.endDrag() } }
                Text(strings.cardBackground).font(.system(size: 11))
                HStack(spacing: 4) {
                    ForEach(RecorderTextOverlay.Palette.allCases, id: \.self) { palette in
                        swatch(palette)
                    }
                }
            }
            Text(strings.cardLength).font(.system(size: 11))
            HStack(spacing: 6) {
                ForEach([2.0, 3, 5, 10], id: \.self) { seconds in
                    Button { model.setCardLength(index, to: seconds) } label: {
                        Text("\(Int(seconds)) s").frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func swatch(_ palette: RecorderTextOverlay.Palette) -> some View {
        let color = palette.components
        let chosen = (clip.background ?? .black) == palette
        return Button { model.setCard(clip.id, background: palette) } label: {
            Circle()
                .fill(Color(red: color.red, green: color.green, blue: color.blue))
                .overlay { Circle().strokeBorder(chosen ? Color.accentColor : Color.white.opacity(0.3),
                                                 lineWidth: chosen ? 3 : 1) }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .screenshotSafeHelp(strings.cardColor(palette))
        .accessibilityLabel(strings.cardColor(palette))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
