// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Now Playing's one settings page: pick how it looks in the menu bar from pictures of the real thing, float the mini
// player, and say which players it may use. The tool's own on and off switch is the page's header. APP-ONLY.

import SwiftUI

extension LuskoNowPlayingFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView { AnyView(LuskoNowPlayingSettingsPage()) }
}

struct LuskoNowPlayingSettingsPage: View {
    @ObservedObject private var service = LuskoNowPlayingService.shared
    @ObservedObject private var l10n = L10n.shared

    private var words: LuskoNowPlayingStrings { LuskoNowPlayingStrings(language: l10n.language) }
    private var options: LuskoNowPlayingOptions { service.options }

    private func choice<T>(_ path: WritableKeyPath<LuskoNowPlayingOptions, T>) -> Binding<T> {
        Binding(get: { service.options[keyPath: path] }, set: { value in service.update { $0[keyPath: path] = value } })
    }

    var body: some View {
        Form {
            menuBar
            desktop
            players
        }
        .formStyle(.mixer)
        .disabled(!options.enabled)
        .onAppear { service.beginWatching(page: true) }
        .onDisappear { service.endWatching(page: true) }
    }

    // MARK: In the menu bar

    private var menuBar: some View {
        Section {
            Toggle(words.showInMenuBar, isOn: choice(\.showInMenuBar))
            if options.showInMenuBar {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow { tile(.card); tile(.text) }
                    GridRow { tile(.art); tile(.buttons) }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(words.menuBarStyle)
                if options.style == .text {
                    Picker(words.textFields, selection: choice(\.textFields)) {
                        ForEach(LuskoNowPlayingTextFields.allCases, id: \.self) { Text(words.name($0)).tag($0) }
                    }
                }
                if options.style == .buttons { Toggle(words.buttonsTitle, isOn: choice(\.buttonsTitle)) }
                if options.style == .text || options.style == .buttons && options.buttonsTitle {
                    LabeledContent(words.textLength) {
                        LuskoSegmented(options: LuskoNowPlayingTextLength.allCases, selection: choice(\.textLength)) { words.name($0) }
                    }
                }
            } else if !options.miniPlayer {
                Text(words.nothingShown).font(.system(size: 12)).foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(words.menuBarSection)
        } footer: {
            if options.showInMenuBar { Text(words.everyStyleOpensTheCard) }
        }
    }

    private func tile(_ style: LuskoNowPlayingStyle) -> some View {
        LuskoNowPlayingStyleTile(style: style, selected: options.style == style, words: words) {
            service.update { $0.style = style }
        }
    }

    // MARK: On the desktop

    private var desktop: some View {
        Section(words.desktopSection) {
            Toggle(isOn: choice(\.miniPlayer)) {
                HStack(spacing: 14) {
                    LuskoNowPlayingMiniPicture()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(words.miniPlayer)
                        Text(words.miniNote).font(.caption).foregroundStyle(LuskoTheme.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
            if options.miniPlayer {
                LabeledContent(words.miniSize) {
                    LuskoSegmented(options: LuskoNowPlayingMiniSize.allCases, selection: choice(\.miniSize)) { words.name($0) }
                }
            }
        }
    }

    // MARK: Players

    private var players: some View {
        Section {
            player(.music, choice(\.music))
            player(.spotify, choice(\.spotify))
            if options.music, options.spotify {
                Picker(words.whenBothPlay, selection: choice(\.preference)) {
                    ForEach(LuskoNowPlayingPreference.allCases, id: \.self) { Text(words.name($0)).tag($0) }
                }
            }
            Toggle(isOn: choice(\.covers)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.covers)
                    Text(words.coversNote).font(.caption).foregroundStyle(LuskoTheme.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text(words.playersSection)
        }
    }

    private func player(_ app: LuskoNowPlayingApp, _ isOn: Binding<Bool>) -> some View {
        let status = service.statuses.first { $0.app == app }
        return HStack(spacing: 10) {
            LuskoNowPlayingAppIcon(app: app, side: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                if isOn.wrappedValue, let line = line(status) {
                    Text(line.text).font(.caption).foregroundStyle(line.color)
                }
            }
            Spacer(minLength: 8)
            if isOn.wrappedValue, status?.running == true {
                if service.asking == app {
                    ProgressView().controlSize(.small)
                } else if status?.access == .ask {
                    Button(words.allow) { service.askForAccess(to: app) }.buttonStyle(.luskoProminent)
                } else if status?.access == .denied {
                    Button(words.openSystemSettings) { Permissions.shared.openAutomationSettings() }
                }
            }
            // The page's switches draw their label themselves, hidden or not, and the name is on the left already.
            Toggle(isOn: isOn) { EmptyView() }.fixedSize().accessibilityLabel(app.name)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    private func line(_ status: LuskoNowPlayingStatus?) -> (text: String, color: Color)? {
        guard let status else { return nil }
        guard status.installed else { return (words.notInstalled, LuskoTheme.muted) }
        guard status.running else { return (words.notOpen, LuskoTheme.muted) }
        switch status.access {
        case .granted: return (words.allowed, LuskoTheme.ok)
        case .ask: return (words.needsYourOK, LuskoTheme.warn)
        case .denied: return (words.blocked, LuskoTheme.bad)
        case .unknown: return nil
        }
    }
}

/// One menu bar style: a strip of menu bar with the real item in it, its name and a line about it.
private struct LuskoNowPlayingStyleTile: View {
    let style: LuskoNowPlayingStyle
    let selected: Bool
    let words: LuskoNowPlayingStrings
    let choose: () -> Void

    @ObservedObject private var service = LuskoNowPlayingService.shared
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                // An overlay, so a long song never makes its column wider than the other.
                LuskoTheme.sunk
                    .frame(height: 40)
                    .overlay { GeometryReader { picture($0.size.width - 12).frame(width: $0.size.width, height: 40) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 14)).foregroundStyle(selected ? LuskoTheme.accent : LuskoTheme.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(words.name(style)).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                        Text(words.note(style)).font(.system(size: 11)).foregroundStyle(LuskoTheme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 3)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(shape.fill(selected ? LuskoTheme.accentSoft : .clear))
            .overlay(shape.strokeBorder(selected ? LuskoTheme.accent : LuskoTheme.line, lineWidth: selected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .luskoFocusRing(shape)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(words.name(style))
        .accessibilityHint(words.note(style))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func picture(_ room: CGFloat) -> some View {
        var options = service.options
        options.style = style
        let playing = service.state.track != nil
        let state = playing ? service.state : LuskoNowPlayingExample.state
        let cover = playing ? service.cover?.image : LuskoNowPlayingExample.cover
        let bar = LuskoNowPlayingBar.make(state, options: options, words: words, room: room, measure: LuskoNowPlayingBarImage.measure)
        return Image(nsImage: LuskoNowPlayingBarImage.image(bar, cover: options.covers ? cover : nil))
            .foregroundStyle(LuskoTheme.ink)
            .accessibilityHidden(true)
    }
}

/// The mini player in miniature.
private struct LuskoNowPlayingMiniPicture: View {
    @ObservedObject private var service = LuskoNowPlayingService.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let playing = service.state.track != nil && service.cover != nil
        let cover = playing ? service.cover?.image ?? LuskoNowPlayingExample.cover : LuskoNowPlayingExample.cover
        let look = LuskoNowPlayingLook.make(playing ? service.cover?.average : LuskoNowPlayingExample.average, scheme)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        VStack(spacing: 0) {
            Image(nsImage: cover).resizable().aspectRatio(contentMode: .fill).frame(width: 54, height: 54).clipped()
            HStack(spacing: 6) {
                Image(systemName: "backward.fill")
                Image(systemName: "play.fill").font(.system(size: 10))
                Image(systemName: "forward.fill")
            }
            .font(.system(size: 7)).foregroundStyle(look.ink).frame(width: 54, height: 21)
        }
        .background(look.ground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LuskoTheme.line, lineWidth: 1))
        .shadow(color: LuskoTheme.cardShadow.opacity(LuskoTheme.cardShadowOpacity(scheme) * 2), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

/// The song the pictures show while nothing is playing, with a cover drawn here: a moon over water.
@MainActor
enum LuskoNowPlayingExample {
    static let state = LuskoNowPlayingState.track(LuskoNowPlayingReading(
        app: .music, playback: .playing,
        track: LuskoNowPlayingTrack(id: "example", title: "Clair de Lune", artist: "Claude Debussy", album: nil, duration: 300, coverAddress: nil),
        position: 90, sampledAt: .distantPast, shuffle: nil, repeatMode: nil, controls: [.playPause, .next, .previous, .seek]))

    static let average = LuskoPlayerArtworkColour.average(of: cover)

    static let cover = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { room in
        NSGradient(starting: NSColor(srgbRed: 0.05, green: 0.17, blue: 0.22, alpha: 1),
                   ending: NSColor(srgbRed: 0.13, green: 0.36, blue: 0.40, alpha: 1))?.draw(in: room, angle: 90)
        let moon = NSColor(srgbRed: 0.98, green: 0.93, blue: 0.79, alpha: 1)
        moon.setFill()
        NSBezierPath(ovalIn: NSRect(x: 40, y: 58, width: 40, height: 40)).fill()
        for (index, width) in [44.0, 30, 18, 8].enumerated() {
            moon.withAlphaComponent(0.75 - 0.15 * Double(index)).setFill()
            NSBezierPath(roundedRect: NSRect(x: 60 - width / 2, y: 40 - Double(index) * 9, width: width, height: 3.5), xRadius: 1.75, yRadius: 1.75).fill()
        }
        return true
    }
}
