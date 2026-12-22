// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The floating mini player, drawn like a record sleeve: the cover from edge to edge, how far the song is as a line under
// it, then the song and its buttons. The buttons are always there; only the close button waits for the pointer, and the
// right-click menu has it too. APP-ONLY.

import SwiftUI

struct LuskoNowPlayingMini: View {
    @ObservedObject private var service = LuskoNowPlayingService.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    private var words: LuskoNowPlayingStrings { LuskoNowPlayingStrings(language: l10n.language) }

    var body: some View {
        let size = service.options.miniSize
        let look = LuskoNowPlayingLook.make(service.state.track == nil ? nil : service.cover?.average, scheme)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack(alignment: .topTrailing) {
            if let reading = service.state.reading, let track = reading.track {
                sleeve(reading, track, look, side: size.side)
            } else if let notice = LuskoNowPlayingNotice(service.state, words: words) {
                message(notice, small: size == .small)
            }
            closeButton
        }
        .frame(width: size.size.width, height: size.size.height)
        .background(look.ground)
        .animation(.easeOut(duration: 0.3), value: look)
        .clipShape(shape)
        .overlay(shape.strokeBorder(look.ink.opacity(0.16), lineWidth: 1))
        .contentShape(shape)
        .onHover { hovered = $0 }
        .contextMenu { menu }
        .luskoChrome()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words.described(service.state))
    }

    // MARK: A song

    private func sleeve(_ reading: LuskoNowPlayingReading, _ track: LuskoNowPlayingTrack, _ look: LuskoNowPlayingLook,
                        side: Double) -> some View {
        VStack(spacing: 0) {
            LuskoNowPlayingCoverView(cover: service.options.covers ? service.cover : nil, look: look, side: side, radius: 0)
            progress(reading, look)
            VStack(spacing: 1) {
                Text(track.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.ink)
                Text(track.artist ?? reading.app.name).font(.system(size: 12)).foregroundStyle(look.ink2)
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .help([track.title, track.artist, track.album].compactMap { $0 }.joined(separator: "\n"))
            Spacer(minLength: 0)
            LuskoNowPlayingTransport(reading: reading, look: look, play: 40, step: 40, modes: nil, words: words, send: service.send)
                .padding(.bottom, 9)
        }
    }

    private func progress(_ reading: LuskoNowPlayingReading, _ look: LuskoNowPlayingLook) -> some View {
        TimelineView(.periodic(from: .now, by: reading.isPlaying ? 1 : 60)) { moment in
            GeometryReader { room in
                ZStack(alignment: .leading) {
                    Rectangle().fill(look.well)
                    Rectangle().fill(look.ink).frame(width: room.size.width * (reading.fraction(at: moment.date) ?? 0))
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    // MARK: No song

    private func message(_ notice: LuskoNowPlayingNotice, small: Bool) -> some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            if !notice.apps.isEmpty {
                HStack(spacing: 6) { ForEach(notice.apps, id: \.self) { LuskoNowPlayingAppIcon(app: $0, side: small ? 34 : 44) } }
            }
            Text(notice.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
            Text(notice.body).font(.system(size: small ? 11 : 12)).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(Array(notice.steps.enumerated()), id: \.offset) { _, step in
                if case .allow(let app) = step, service.asking == app {
                    ProgressView().controlSize(.small).frame(height: small ? 32 : 36)
                } else {
                    Button { notice.perform(step, service: service) } label: {
                        Text(notice.label(step, words: words))
                    }
                    .buttonStyle(LuskoNowPlayingFilled(height: small ? 32 : 36))
                    .luskoFocusRing(LuskoNowPlayingFilled.shape)
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(small ? 12 : 16)
    }

    // MARK: Around it

    private var closeButton: some View {
        Button { service.update { $0.miniPlayer = false } } label: {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(.black.opacity(0.6)))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(words.hideMini)
        .accessibilityLabel(words.hideMini)
        .opacity(hovered ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: hovered)
    }

    @ViewBuilder
    private var menu: some View {
        if let app = service.state.app { Button(words.show(app)) { service.open(app) } }
        Picker(words.miniSize, selection: Binding(get: { service.options.miniSize }, set: { size in service.update { $0.miniSize = size } })) {
            ForEach(LuskoNowPlayingMiniSize.allCases, id: \.self) { Text(words.name($0)).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Button(words.settingsMenu) { LuskoNowPlayingPage.open() }
        Button(words.hideMini) { service.update { $0.miniPlayer = false } }
    }
}
