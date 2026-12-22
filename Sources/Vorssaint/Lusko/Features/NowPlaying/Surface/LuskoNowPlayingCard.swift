// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The card every menu bar style opens: the cover, the song, the position and the controls, on a ground dyed by the
// cover. With no song it is a short notice with the one thing to do. APP-ONLY.

import SwiftUI

struct LuskoNowPlayingCard: View {
    @ObservedObject private var service = LuskoNowPlayingService.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var scheme
    var close: () -> Void = {}

    static let width: CGFloat = 304
    private static let margin: CGFloat = 16
    private static var side: CGFloat { width - margin * 2 }

    private var words: LuskoNowPlayingStrings { LuskoNowPlayingStrings(language: l10n.language) }

    var body: some View {
        let look = LuskoNowPlayingLook.make(service.state.track == nil ? nil : service.cover?.average, scheme)
        VStack(alignment: .leading, spacing: 0) {
            if let reading = service.state.reading, let track = reading.track {
                song(reading, track, look)
            } else if let notice = LuskoNowPlayingNotice(service.state, words: words) {
                message(notice)
            }
            footer(look)
        }
        .padding(Self.margin)
        .frame(width: Self.width)
        .background(look.ground)
        .animation(.easeOut(duration: 0.3), value: look)
        .luskoChrome()
        .onAppear { service.beginWatching() }
        .onDisappear { service.endWatching() }
    }

    // MARK: A song

    @ViewBuilder
    private func song(_ reading: LuskoNowPlayingReading, _ track: LuskoNowPlayingTrack, _ look: LuskoNowPlayingLook) -> some View {
        if service.options.covers {
            Button { service.open(reading.app); close() } label: {
                LuskoNowPlayingCoverView(cover: service.cover, look: look, side: Self.side)
            }
            .buttonStyle(.plain)
            .help(words.show(reading.app))
            .accessibilityLabel(words.show(reading.app))
            .padding(.bottom, 14)
        }
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(look.ink).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let artist = track.artist {
                Text(artist).font(.system(size: 13, weight: .medium)).foregroundStyle(look.ink).lineLimit(1)
            }
            if let album = track.album, album != track.title {
                Text(album).font(.system(size: 12)).foregroundStyle(look.ink2).lineLimit(1)
            }
        }
        .textSelection(.disabled)
        .help([track.title, track.artist, track.album].compactMap { $0 }.joined(separator: "\n"))
        LuskoNowPlayingScrubber(reading: reading, look: look, words: words) { service.send(.seek($0)) }
            .padding(.top, 8)
        LuskoNowPlayingTransport(reading: reading, look: look, words: words, send: service.send)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }

    // MARK: No song

    private func message(_ notice: LuskoNowPlayingNotice) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if notice.apps.count == 1 {
                LuskoNowPlayingAppIcon(app: notice.apps[0], side: 48).padding(.bottom, 10)
            }
            Text(notice.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(notice.body).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            VStack(spacing: 8) {
                ForEach(Array(notice.steps.enumerated()), id: \.offset) { _, step in
                    button(step, in: notice)
                }
            }
            .padding(.top, 14)
        }
    }

    @ViewBuilder
    private func button(_ step: LuskoNowPlayingNotice.Step, in notice: LuskoNowPlayingNotice) -> some View {
        // With one player its icon is above already, so its button is a plain one.
        if case .open(let app) = step, notice.apps.count > 1 {
            LuskoNowPlayingRowButton(action: { notice.perform(step, service: service) }) {
                LuskoNowPlayingAppIcon(app: app, side: 28)
                Text(notice.label(step, words: words)).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 0)
            }
        } else if case .allow(let app) = step, service.asking == app {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(words.waiting).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        } else {
            Button {
                // macOS's question takes the click that closes this card, so the answer brings the card back.
                notice.perform(step, service: service, answered: { LuskoNowPlayingMenuBar.shared.openCard() })
                if step == .systemSettings || step == .settings { close() }
            } label: {
                Text(notice.label(step, words: words))
            }
            .buttonStyle(LuskoNowPlayingFilled())
            .luskoFocusRing(LuskoNowPlayingFilled.shape)
        }
    }

    // MARK: The foot

    private func footer(_ look: LuskoNowPlayingLook) -> some View {
        VStack(spacing: 10) {
            Rectangle().fill(look.ink.opacity(0.1)).frame(height: 1)
            HStack(spacing: 2) {
                if service.openApps.count > 1 {
                    ForEach(service.openApps, id: \.self) { source($0, look) }
                } else if let app = service.state.app {
                    Button { service.open(app); close() } label: { name(app, look, shown: true) }
                        .buttonStyle(.plain).luskoFocusRing(Capsule())
                        .help(words.show(app)).accessibilityLabel(words.show(app))
                }
                Spacer(minLength: 4)
                LuskoNowPlayingButton(symbol: "pip", label: service.options.miniPlayer ? words.hideMini : words.showMini,
                                      role: .toggle(service.options.miniPlayer), size: 32, look: look) {
                    service.update { $0.miniPlayer.toggle() }
                }
                LuskoNowPlayingButton(symbol: "gearshape", label: words.settings, role: .toggle(false), size: 32, look: look) {
                    close()
                    LuskoNowPlayingPage.open()
                }
            }
        }
        .padding(.top, 14)
        .padding(.bottom, -6)
    }

    /// Both players are open: pick which one the card shows and controls.
    private func source(_ app: LuskoNowPlayingApp, _ look: LuskoNowPlayingLook) -> some View {
        let shown = app == service.state.app
        return Button { service.pin(app) } label: { name(app, look, shown: shown).background(Capsule().fill(shown ? look.well : .clear)) }
            .buttonStyle(.plain)
            .luskoFocusRing(Capsule())
            .help(app.name)
            .accessibilityLabel(app.name)
            .accessibilityHint(words.player)
            .accessibilityAddTraits(shown ? .isSelected : [])
    }

    private func name(_ app: LuskoNowPlayingApp, _ look: LuskoNowPlayingLook, shown: Bool) -> some View {
        HStack(spacing: 5) {
            LuskoNowPlayingAppIcon(app: app, side: 18)
            Text(app.name).font(.system(size: 12, weight: shown ? .semibold : .regular)).foregroundStyle(shown ? look.ink : look.ink2)
                .lineLimit(1)
        }
        .padding(.leading, 6).padding(.trailing, 9)
        .frame(height: 32)
        .contentShape(Capsule())
    }
}

/// A wide row that is one button.
struct LuskoNowPlayingRowButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) { content }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(shape.fill(hovered ? LuskoTheme.accentSoft : LuskoTheme.surface))
                .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .luskoFocusRing(shape)
        .onHover { hovered = $0 }
    }
}
