// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's sliders and filters: straighten and tilt, light and color, and the filters on the person's own picture. They
// are all one setting (`LuskoEditFileSettings`), shown while it moves and put into the picture when it rests. The few that
// most pictures need come first; the rest open in place. APP-ONLY.

import SwiftUI

/// Straighten and tilt, below the crop's own buttons, so plain cropping stays as short as it was.
struct LuskoEditFileLeanControls: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings
    @State private var showsMore = false

    private var lean: LuskoEditFileLean { session.settings.lean }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LuskoEditFileSlider(session: session, title: words.straighten, shown: words.degrees(lean.degrees),
                                position: LuskoEditFileLean.position(of: lean.degrees)) {
                $0.lean.degrees = LuskoEditFileLean.degrees(at: $1)
            }
            LuskoEditFileMore(words: words, isOpen: $showsMore, isNormal: lean.isNeutral) {
                var wanted = session.settings
                wanted.lean = LuskoEditFileLean()
                session.choose(wanted)
            } rest: {
                tilt(words.tiltUpDown, \.upDown)
                tilt(words.tiltSideways, \.sideways)
            }
        }
        .onAppear { showsMore = lean.isTilted }
    }

    private func tilt(_ title: String, _ value: WritableKeyPath<LuskoEditFileLean, Double>) -> some View {
        LuskoEditFileSlider(session: session, title: title, position: lean[keyPath: value]) { $0.lean[keyPath: value] = $1 }
    }
}

struct LuskoEditFileLightControls: View {
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings
    @State private var showsMore = false

    private var light: LuskoEditFileLight { session.settings.light }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            slider(words.brightness, \.brightness)
            slider(words.contrast, \.contrast)
            slider(words.saturation, \.color)
            slider(words.warmth, \.warmth)
            LuskoEditFileMore(words: words, isOpen: $showsMore, isNormal: light.hasNeutralSliders) {
                var wanted = session.settings
                wanted.light = light.withNeutralSliders
                session.choose(wanted)
            } rest: {
                slider(words.highlights, \.highlights)
                slider(words.shadows, \.shadows)
                slider(words.tint, \.tint)
                slider(words.sharpness, \.sharpness, oneWay: true)
                slider(words.smoothing, \.smoothing, oneWay: true)
                slider(words.vignette, \.vignette, oneWay: true)
            }
        }
        // Nothing that is changing the picture stays out of sight.
        .onAppear {
            showsMore = [light.highlights, light.shadows, light.tint, light.sharpness, light.smoothing, light.vignette].contains { $0 != 0 }
        }
    }

    private func slider(_ title: String, _ value: WritableKeyPath<LuskoEditFileLight, Double>, oneWay: Bool = false) -> some View {
        LuskoEditFileSlider(session: session, title: title, position: light[keyPath: value], oneWay: oneWay) { $0.light[keyPath: value] = $1 }
    }
}

struct LuskoEditFileFilterControls: View {
    private static let strength = "strength"
    @ObservedObject var session: LuskoEditFileSession
    let words: LuskoEditFileStrings

    @Environment(\.luskoEditFileScroll) private var scroll

    private var light: LuskoEditFileLight { session.settings.light }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LuskoEditFileGrid(columns: 3, items: LuskoEditFileLook.allCases) { look in
                Button {
                    // The one already chosen keeps its strength.
                    guard look != light.look else { return }
                    var wanted = session.settings
                    wanted.light = light.with(look)
                    session.choose(wanted)
                } label: { Text(words.name(look)) }
                    .buttonStyle(LuskoEditFileLookStyle(picture: session.looks[look], isChosen: light.look == look))
            }
            if light.look != .none {
                LuskoEditFileSlider(session: session, title: words.strength, position: light.lookStrength, oneWay: true) {
                    $0.light.lookStrength = $1
                }
                .luskoRevealed(as: Self.strength)
            }
        }
        .onChange(of: light.look == .none) { _, none in if !none { scroll?.reveal(Self.strength) } }
    }
}

// MARK: - Pieces

/// A named slider with its number. It moves -1 to 1 around a middle where nothing is changed, or `oneWay` up from 0.
struct LuskoEditFileSlider: View {
    let session: LuskoEditFileSession
    let title: String
    /// Nil shows the position in hundredths.
    var shown: String?
    let position: Double
    var oneWay = false
    /// Puts a new position into the settings.
    let move: (inout LuskoEditFileSettings, Double) -> Void
    @State private var dragging = false

    private var figures: String {
        if let shown { return shown }
        let value = Int((position * 100).rounded())
        return value > 0 && !oneWay ? "+\(value)" : value < 0 ? "−\(-value)" : "\(value)"
    }

    var body: some View {
        LuskoEditFileNamedSlider(title: title, figures: figures, isNormal: position == 0) { slider }
    }

    private var value: Binding<Double> {
        Binding(get: { position }, set: {
            var wanted = session.settings
            // The middle is easy to come back to.
            move(&wanted, abs($0) < 0.02 ? 0 : (shown == nil ? ($0 * 100).rounded() / 100 : $0))
            session.slide(wanted, dragging: dragging)
        })
    }

    /// Filled from the middle, where nothing is changed, so 0 does not look half on. Before macOS 26 it has no fill.
    @ViewBuilder
    private var slider: some View {
        let edited: (Bool) -> Void = { editing in
            dragging = editing
            if !editing { session.settle() }
        }
        if oneWay {
            Slider(value: value, in: 0...1, onEditingChanged: edited)
        } else if #available(macOS 26.0, *) {
            Slider(value: value, in: -1...1, neutralValue: 0, label: { EmptyView() }, onEditingChanged: edited)
        } else {
            Slider(value: value, in: -1...1, onEditingChanged: edited).tint(LuskoTheme.line)
        }
    }
}

/// A slider's name and number, above it.
struct LuskoEditFileNamedSlider<Control: View>: View {
    let title: String
    let figures: String
    var isNormal = false
    @ViewBuilder let slider: () -> Control

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 8)
                Text(verbatim: figures).foregroundStyle(isNormal ? LuskoTheme.muted : LuskoTheme.ink).monospacedDigit()
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            slider()
                .labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue(Text(verbatim: figures))
                .frame(height: 26)
        }
    }
}

/// Opens the rarer sliders right below, and puts all of them back.
private struct LuskoEditFileMore<Rest: View>: View {
    let words: LuskoEditFileStrings
    @Binding var isOpen: Bool
    let isNormal: Bool
    let reset: () -> Void
    @ViewBuilder let rest: () -> Rest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.luskoEditFileScroll) private var scroll

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            buttons
            if isOpen { rest() }
        }
        .luskoRevealed(as: "more")
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button {
                let opens = !isOpen
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { isOpen = opens }
                if opens { scroll?.reveal("more") }
            } label: {
                HStack(spacing: 6) {
                    Text(isOpen ? words.less : words.more)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
            }
            .accessibilityLabel(isOpen ? words.less : words.more)
            Button(words.reset, action: reset).disabled(isNormal)
        }
        .buttonStyle(LuskoEditFileButtonStyle(kind: .plain, height: 40))
    }
}

/// A filter: the person's own picture under it, and its name.
private struct LuskoEditFileLookStyle: ButtonStyle {
    let picture: CGImage?
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: LuskoEditFileLookStyle
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
            VStack(spacing: 4) {
                // The picture fills whatever room the column gives, and never asks for its own.
                Rectangle().fill(LuskoTheme.well)
                    .overlay { if let picture = style.picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high).scaledToFill() } }
                    .frame(height: 58)
                    .clipShape(shape)
                    .overlay(shape.fill(Color.black.opacity(configuration.isPressed ? 0.18 : 0)))
                    .overlay(shape.strokeBorder(style.isChosen ? LuskoTheme.accent : hovering ? LuskoTheme.muted : LuskoTheme.line,
                                                lineWidth: style.isChosen ? 2.5 : 1))
                configuration.label
                    .font(.system(size: 11.5, weight: style.isChosen ? .semibold : .medium))
                    .foregroundStyle(style.isChosen ? LuskoTheme.accentInk : LuskoTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
            .luskoFocusRing(shape)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(style.isChosen ? .isSelected : [])
        }
    }
}

/// Shows the picture as it was opened for as long as it is pressed, with the mouse or with the space bar. Its words give way
/// to the icon alone when the window is narrow.
struct LuskoEditFileOriginalButton: View {
    @ObservedObject var session: LuskoEditFileSession
    @ObservedObject var model: ScreenshotEditorModel
    let words: LuskoEditFileStrings
    @FocusState private var hasFocus: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            button { Label(words.holdOriginal, systemImage: "eye") }
            button(padding: 0) { Image(systemName: "eye").frame(width: 36, height: 36) }
        }
        .disabled(!session.isChanged)
        .help(LuskoCaptureEditorStrings.withShortcut(words.holdOriginal, "O"))
        .onChange(of: hasFocus) { session.originalHasFocus = $1 }
        .accessibilityRepresentation {
            // Holding a button is no use to VoiceOver: for it this is a switch.
            Toggle(words.showOriginal, isOn: Binding(get: { session.isComparing }, set: { session.compare($0) }))
                .disabled(!session.isChanged)
        }
    }

    private func button(padding: CGFloat = 12, _ label: () -> some View) -> some View {
        Button(action: {}, label: label)
            .buttonStyle(Hold(padding: padding) { session.compare($0) })
            .focused($hasFocus)
    }

    private struct Hold: ButtonStyle {
        let padding: CGFloat
        let held: (Bool) -> Void

        func makeBody(configuration: Configuration) -> some View {
            LuskoEditFileButtonStyle(kind: .bare, height: 36, fills: false, padding: padding).makeBody(configuration: configuration)
                .onChange(of: configuration.isPressed) { _, pressed in held(pressed) }
        }
    }
}

// MARK: - Staying in sight

/// Scrolls the column to what has just opened in it, which in a low window would be below the edge.
@MainActor
final class LuskoEditFileScroll {
    var scroller: ScrollViewProxy?
    var animates = true
    /// The height of the column that is in sight.
    var room: CGFloat = 0
    fileprivate var heights: [AnyHashable: CGFloat] = [:]

    /// All of it when there is room, else from its top.
    func reveal(_ name: AnyHashable) {
        // Once it has its height.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            withAnimation(animates ? .easeOut(duration: 0.18) : nil) {
                scroller?.scrollTo(name, anchor: heights[name, default: 0] > room ? .top : nil)
            }
        }
    }
}

private struct LuskoEditFileScrollKey: EnvironmentKey {
    static let defaultValue: LuskoEditFileScroll? = nil
}

extension EnvironmentValues {
    var luskoEditFileScroll: LuskoEditFileScroll? {
        get { self[LuskoEditFileScrollKey.self] }
        set { self[LuskoEditFileScrollKey.self] = newValue }
    }
}

private struct LuskoEditFileRevealed: ViewModifier {
    let name: AnyHashable
    @Environment(\.luskoEditFileScroll) private var scroll

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scroll?.heights[name] = $0 }
            .id(name)
    }
}

extension View {
    /// Names something in the column that `LuskoEditFileScroll` can bring into sight.
    func luskoRevealed<Name: Hashable>(as name: Name) -> some View { modifier(LuskoEditFileRevealed(name: name)) }
}
