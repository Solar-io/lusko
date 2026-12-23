// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What opens under Edit File's Retouch and Background rows. Painting itself happens on the picture
// (LuskoEditFileBrushLayer.swift). APP-ONLY.

import SwiftUI

struct LuskoEditFileRetouchControls: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(words.erase).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                Text(words.eraseNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LuskoEditFileBrushSlider(brush: session.brush, words: words)
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.vertical, 2)
            Button { session.fixRedEyes() } label: { Label(words.redEyes, systemImage: "eye") }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .plain))
                .disabled(session.isWorking)
        }
    }
}

private struct LuskoEditFileBrushSlider: View {
    @ObservedObject var brush: LuskoEditFileBrush
    let words: LuskoEditFileStrings

    var body: some View {
        LuskoEditFileNamedSlider(title: words.brushSize, figures: "\(Int(brush.size))") {
            Slider(value: Binding(get: { LuskoEditFileBrush.position(of: brush.size) },
                                  set: { brush.size = LuskoEditFileBrush.size(at: $0) }), in: 0...1) { brush.isSizing = $0 }
        }
    }
}

struct LuskoEditFileBackgroundControls: View {
    private static let choices = "background"
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings
    let colors: ScreenshotFeatureStrings
    @Environment(\.luskoEditFileScroll) private var scroll

    private var background: LuskoEditFileBackground { session.settings.background }

    private func symbol(_ kind: LuskoEditFileBackground.Kind) -> String {
        switch kind {
        case .remove: return "scissors"
        case .blur: return "camera.aperture"
        case .color: return "paintpalette"
        case .picture: return "photo"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LuskoEditFileGrid(columns: 2, items: LuskoEditFileBackground.Kind.allCases) { kind in
                Button { session.changeBackground(kind) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: symbol(kind)).font(.system(size: 16, weight: .medium)).frame(height: 18)
                        Text(words.name(kind))
                    }
                }
                .buttonStyle(LuskoEditFileButtonStyle(kind: .choice(background.kind == kind), height: 60))
            }
            VStack(alignment: .leading, spacing: 10) {
                chosen
                Button(words.reset) { session.use(.kept) }
                    .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
                    .disabled(background == .kept)
            }
            .luskoRevealed(as: Self.choices)
        }
        .onChange(of: background.kind) { _, kind in if kind != nil { scroll?.reveal(Self.choices) } }
    }

    /// What can be set for the one that is chosen.
    @ViewBuilder
    private var chosen: some View {
        switch background {
        case .kept, .removed: EmptyView()
        case .blurred(let strength):
            LuskoEditFileSlider(session: session, title: words.strength, position: strength, oneWay: true) {
                $0.background = .blurred($1)
                session.lastBlur = $1
            }
        case .color(let color):
            LuskoEditFilePalette(chosen: ScreenshotSupport.ColorID.allCases.first { LuskoEditFileColor($0) == color },
                                 words: words, colors: colors) { session.use(LuskoEditFileColor($0)) }
            Button { session.pickColor() } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(cgColor: color.cgColor))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                        .frame(width: 26, height: 18)
                    Text(words.otherColor)
                }
            }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain))
        case .picture(let backdrop):
            Button { session.chooseBackdrop() } label: {
                HStack(spacing: 8) {
                    LuskoEditFileThumbnail(image: backdrop.image)
                        .frame(width: 42, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                    Text(words.otherPicture)
                }
            }
            .buttonStyle(LuskoEditFileButtonStyle(kind: .plain))
        }
    }
}

/// A picture made small once, not each time the column is drawn.
private struct LuskoEditFileThumbnail: View {
    let image: CGImage
    @State private var small: CGImage?

    var body: some View {
        Rectangle().fill(LuskoTheme.well)
            .overlay { if let small { Image(decorative: small, scale: 1).resizable().interpolation(.high).scaledToFill() } }
            .task(id: ObjectIdentifier(image)) {
                small = await Task.detached { [image] in LuskoEditFilePicture.preview(of: image, longestSide: 128) }.value
            }
    }
}
