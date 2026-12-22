// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the card and the mini player are made of: the colours a cover lends them, the cover itself, the transport
// buttons, the position bar, and the words for when there is no song. APP-ONLY.

import AppKit
import SwiftUI

/// The colours of the card and the mini player. With a cover they come from it (the Player window's own rule, which
/// keeps the words readable on any colour); without one they are the theme's.
struct LuskoNowPlayingLook: Equatable {
    let ground: Color
    let ink: Color
    let ink2: Color
    /// The play button.
    let disc: Color
    let discInk: Color

    /// A wash for a hovered button, a switched-on one, and the position bar's track.
    let well: Color

    @MainActor
    static func make(_ average: LuskoPlayerTint.RGB?, _ scheme: ColorScheme) -> LuskoNowPlayingLook {
        guard let average else {
            return LuskoNowPlayingLook(ground: LuskoTheme.window, ink: LuskoTheme.ink, ink2: LuskoTheme.ink2,
                                       disc: LuskoTheme.accent(for: scheme), discInk: LuskoTheme.onAccent(for: scheme),
                                       well: LuskoTheme.well)
        }
        let tint = LuskoPlayerTint.derive(from: average, dark: scheme == .dark)
        return LuskoNowPlayingLook(ground: Color(tint.background), ink: Color(tint.ink), ink2: Color(tint.secondaryInk),
                                   disc: Color(tint.ink), discInk: Color(tint.background), well: Color(tint.ink).opacity(0.12))
    }
}

/// The cover, or a note where there is none.
struct LuskoNowPlayingCoverView: View {
    let cover: LuskoNowPlayingCover?
    let look: LuskoNowPlayingLook
    let side: CGFloat
    var radius: CGFloat = 12

    var body: some View {
        ZStack {
            Rectangle().fill(look.well)
            if let cover {
                Image(nsImage: cover.image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .transition(.opacity)
                    .id(ObjectIdentifier(cover.image))
            } else {
                Image(systemName: "music.note").font(.system(size: side * 0.26, weight: .regular)).foregroundStyle(look.ink2.opacity(0.55))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: cover)
        .accessibilityHidden(true)
    }
}

/// A round control. The whole circle takes the click.
struct LuskoNowPlayingButton: View {
    enum Role { case play, step, toggle(Bool) }

    let symbol: String
    let label: String
    let role: Role
    let size: CGFloat
    let look: LuskoNowPlayingLook
    var enabled = true
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOn: Bool { if case .toggle(true) = role { return true } else { return false } }
    private var isPlay: Bool { if case .play = role { return true } else { return false } }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * (isPlay ? 0.4 : 0.42), weight: isPlay ? .bold : .semibold))
                .foregroundStyle(isPlay ? look.discInk : isStep || isOn ? look.ink : look.ink2)
                // The triangle's weight sits left of its box.
                .offset(x: symbol == "play.fill" ? size * 0.03 : 0)
                .frame(width: size, height: size)
                .background(Circle().fill(isPlay ? look.disc : hovered || isOn ? look.well : .clear))
                .contentShape(Circle())
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .buttonStyle(LuskoNowPlayingPress(still: reduceMotion))
        .luskoFocusRing(Circle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var isStep: Bool { if case .step = role { return true } else { return false } }
}

private struct LuskoNowPlayingPress: ButtonStyle {
    let still: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The one thing to do in a notice. The mini player's window is never the active one, where the system greys its own
/// prominent button until it looks switched off.
struct LuskoNowPlayingFilled: ButtonStyle {
    static let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    var height: CGFloat = 36
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = Self.shape
        configuration.label
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.onAccent(for: scheme))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(shape.fill(LuskoTheme.accent(for: scheme)))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(shape)
    }
}

/// Previous, play and next, with shuffle and repeat beside them when the player has them.
struct LuskoNowPlayingTransport: View {
    let reading: LuskoNowPlayingReading
    let look: LuskoNowPlayingLook
    var play: CGFloat = 56
    var step: CGFloat = 44
    var modes: CGFloat? = 38
    let words: LuskoNowPlayingStrings
    let send: (LuskoNowPlayingCommand) -> Void

    private func has(_ control: LuskoNowPlayingReading.Control) -> Bool { reading.controls.contains(control) }

    var body: some View {
        HStack(spacing: 0) {
            // One of the two alone keeps the other's room, so play stays in the middle.
            if let modes, has(.shuffle) || has(.repeats) {
                shuffle(modes)
                Spacer(minLength: 0)
            }
            HStack(spacing: play * 0.14) {
                if has(.previous) {
                    LuskoNowPlayingButton(symbol: "backward.fill", label: words.previous, role: .step, size: step, look: look) { send(.previous) }
                }
                LuskoNowPlayingButton(symbol: reading.isPlaying ? "pause.fill" : "play.fill",
                                      label: reading.isPlaying ? words.pause : words.play, role: .play, size: play, look: look,
                                      enabled: has(.playPause)) { send(.playPause) }
                if has(.next) {
                    LuskoNowPlayingButton(symbol: "forward.fill", label: words.next, role: .step, size: step, look: look) { send(.next) }
                }
            }
            if let modes, has(.shuffle) || has(.repeats) {
                Spacer(minLength: 0)
                repeats(modes)
            }
        }
    }

    @ViewBuilder
    private func shuffle(_ size: CGFloat) -> some View {
        if has(.shuffle), let on = reading.shuffle {
            LuskoNowPlayingButton(symbol: "shuffle", label: words.shuffle(on), role: .toggle(on), size: size, look: look) {
                send(.shuffle(!on))
            }
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    @ViewBuilder
    private func repeats(_ size: CGFloat) -> some View {
        if has(.repeats), let mode = reading.repeatMode {
            LuskoNowPlayingButton(symbol: mode == .one ? "repeat.1" : "repeat", label: words.repeats(mode), role: .toggle(mode != .off),
                                  size: size, look: look) { send(.repeats(mode.next(for: reading.app))) }
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }
}

/// Where the song is. Dragging moves it; the player is told once, on release.
struct LuskoNowPlayingScrubber: View {
    let reading: LuskoNowPlayingReading
    let look: LuskoNowPlayingLook
    let words: LuskoNowPlayingStrings
    let seek: (Double) -> Void

    @State private var dragged: Double?
    @State private var hovered = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: reading.isPlaying ? 0.5 : 60)) { moment in
            let position = dragged ?? reading.position(at: moment.date)
            VStack(spacing: 3) {
                if let duration = reading.track?.duration, let position { bar(position, duration) }
                HStack {
                    if let position { Text(LuskoNowPlayingClock.text(position)) }
                    Spacer()
                    if let duration = reading.track?.duration { Text(LuskoNowPlayingClock.text(duration)) }
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(look.ink2)
            }
        }
    }

    private var canSeek: Bool { reading.controls.contains(.seek) }

    private func bar(_ position: Double, _ duration: Double) -> some View {
        GeometryReader { room in
            let width = room.size.width, at = width * min(1, max(0, position / duration))
            ZStack(alignment: .leading) {
                Capsule().fill(look.well).frame(height: 5)
                Capsule().fill(look.ink).frame(width: max(5, at), height: 5)
                if canSeek {
                    Circle().fill(look.ink).frame(width: 13, height: 13)
                        .offset(x: min(max(0, at - 6.5), width - 13))
                        .scaleEffect(dragged != nil || hovered ? 1.15 : 1)
                }
            }
            .frame(height: room.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged = duration * min(1, max(0, $0.location.x / width)) }
                .onEnded { _ in
                    if let dragged { seek(dragged) }
                    dragged = nil
                }, including: canSeek ? .all : .none)
            .onHover { hovered = $0 && canSeek }
        }
        .frame(height: 22)
        // Tab reaches it; a click on it does not leave a ring behind.
        .focusable(canSeek, interactions: .activate)
        .luskoFocusRing(Capsule())
        .onKeyPress(.leftArrow) { move(-5, position, duration) }
        .onKeyPress(.rightArrow) { move(5, position, duration) }
        .accessibilityElement()
        .accessibilityLabel(words.position)
        .accessibilityValue("\(LuskoNowPlayingClock.text(position)) / \(LuskoNowPlayingClock.text(duration))")
        .accessibilityAdjustableAction { _ = move($0 == .increment ? 5 : -5, position, duration) }
    }

    private func move(_ seconds: Double, _ position: Double, _ duration: Double) -> KeyPress.Result {
        guard canSeek else { return .ignored }
        seek(max(0, min(duration, position + seconds)))
        return .handled
    }
}

/// A player's own icon.
@MainActor
enum LuskoNowPlayingIcon {
    private static var known: [LuskoNowPlayingApp: NSImage] = [:]

    static func image(_ app: LuskoNowPlayingApp) -> NSImage? {
        if let image = known[app] { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        known[app] = image
        return image
    }
}

struct LuskoNowPlayingAppIcon: View {
    let app: LuskoNowPlayingApp
    let side: CGFloat

    var body: some View {
        Group {
            if let image = LuskoNowPlayingIcon.image(app) {
                Image(nsImage: image).resizable()
            } else {
                Image(systemName: "music.note").font(.system(size: side * 0.5, weight: .medium)).foregroundStyle(LuskoTheme.muted)
                    .frame(width: side, height: side)
                    .background(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous).fill(LuskoTheme.well))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The states without a song, said once for the card and the mini player: what is the matter, and the one thing to do.
struct LuskoNowPlayingNotice {
    enum Step: Equatable { case open(LuskoNowPlayingApp), allow(LuskoNowPlayingApp), systemSettings, play, settings }

    let apps: [LuskoNowPlayingApp]
    let title: String
    let body: String
    let steps: [Step]

    init?(_ state: LuskoNowPlayingState, words: LuskoNowPlayingStrings) {
        switch state {
        case .track: return nil
        case .noPlayers: (apps, title, body, steps) = ([], words.noPlayersTitle, words.noPlayersBody, [.settings])
        case .closed(let found):
            (apps, title, body) = (found, words.closedTitle(found), words.closedBody(found))
            steps = found.isEmpty ? [.settings] : found.map { .open($0) }
        case .ask(let app): (apps, title, body, steps) = ([app], words.askTitle, words.askBody(app), [.allow(app)])
        case .blocked(let app): (apps, title, body, steps) = ([app], words.blockedTitle(app), words.blockedBody(app), [.systemSettings])
        case .idle(let app): (apps, title, body, steps) = ([app], words.idleTitle, words.idleBody(app), [.play])
        }
    }

    func label(_ step: Step, words: LuskoNowPlayingStrings) -> String {
        switch step {
        case .open(let app): return words.open(app)
        case .allow: return words.allow
        case .systemSettings: return words.openSystemSettings
        case .play: return words.play
        case .settings: return words.settingsMenu
        }
    }

    @MainActor
    func perform(_ step: Step, service: LuskoNowPlayingService, answered: (() -> Void)? = nil) {
        switch step {
        case .open(let app): service.open(app)
        case .allow(let app): service.askForAccess(to: app, then: answered)
        case .systemSettings: Permissions.shared.openAutomationSettings()
        case .play: service.send(.playPause)
        case .settings: LuskoNowPlayingPage.open()
        }
    }
}
