// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Putting several pictures into one, in the drop window: how they lie, the room between them and the colour behind, with
// the result in sight. It then opens in the editor like any picture. APP-ONLY.

import SwiftUI

struct LuskoEditFileCombineView: View {
    let choice: LuskoEditFileCombineChoice
    let words: LuskoEditFileStrings
    @ObservedObject private var service = LuskoEditFileService.shared
    @State private var options = LuskoEditFileCombine()

    private var preview: CGImage? {
        guard let layout = options.layout(choice.sizes) else { return nil }
        let scale = min(1, 900 / Double(max(layout.canvas.width, layout.canvas.height)))
        return options.drawn(layout, scale: scale) { choice.thumbnails[$0] }
    }

    private var other: Binding<Color> {
        Binding(get: { options.background.map { Color(cgColor: $0.cgColor) } ?? .white }, set: { color in
            guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            options.background = LuskoEditFileColor(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
        })
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                LuskoTheme.sunk
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
            .accessibilityLabel(words.pictureCount(choice.urls.count))
            HStack(spacing: 8) {
                ForEach(LuskoEditFileCombine.Arrangement.allCases, id: \.self) { arrangement in
                    Button { options.arrangement = arrangement } label: { Text(words.name(arrangement)) }
                        .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(options.arrangement == arrangement), height: 40))
                }
            }
            HStack(spacing: 8) {
                label(words.spacing)
                ForEach(LuskoEditFileCombine.Spacing.allCases, id: \.self) { spacing in
                    Button { options.spacing = spacing } label: { Text(words.name(spacing)) }
                        .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(options.spacing == spacing), height: 36, padding: 4))
                }
            }
            HStack(spacing: 8) {
                label(words.backgroundColor)
                swatch(words.white, .white)
                swatch(words.black, LuskoEditFileColor(red: 0, green: 0, blue: 0))
                swatch(words.seeThroughColor, nil)
                ColorPicker(words.otherColor, selection: other, supportsOpacity: false)
                    .labelsHidden()
                    .help(words.otherColor)
                    .frame(width: 44)
            }
            HStack(spacing: 8) {
                Button(words.cancel) { service.forgetCombining() }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 44))
                Button(service.opening > 0 ? words.opening : words.makePicture) { service.combine(choice.urls, options) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .primary, height: 44))
                    .disabled(service.opening > 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .padding(.top, 6)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(LuskoTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: 80, alignment: .leading)
    }

    private func swatch(_ title: String, _ color: LuskoEditFileColor?) -> some View {
        Button { options.background = color } label: { Text(title) }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(options.background == color), height: 36, padding: 4))
    }
}
