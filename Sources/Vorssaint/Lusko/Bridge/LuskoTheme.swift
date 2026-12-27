// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The one palette every Lusko surface draws from: the main window (sidebar and
// pages), the app windows, the menu bar dropdown and System Monitor. By default
// that is Lusko's own theme: warm cream in light, warm near-black in dark, amber
// as the only accent, cards that sit on the ground with a soft shadow rather than
// a grey box with a hard edge. Values started from the docs/design/ia mockups
// (`--m-*`) and were warmed so no surface reads as grey next to another
// (2026-11-20: "I don't want gray").
//
// The person can pick another theme for light and another for dark (Settings,
// General, Appearance). Each token below is a dynamic colour that reads the theme
// in force when it is drawn (`LuskoThemeSelection`, Lusko/LuskoThemes.swift, where
// the values and their contrast rule live), so the ~90 files that draw with these
// tokens never change; `LuskoThemeController` redraws the open windows on a switch.
//
// Views take colours from here, never from the system: `NSColor` versions are
// below for the AppKit windows, and `luskoChrome()` points SwiftUI's accent and
// tint at these tokens for everything a Lusko surface hosts, upstream pages
// included.
//
// Lusko's amber is one hue at two strengths. Dark mode uses the bright amber of the
// mockups. Light mode uses a deeper amber: system controls draw their labels in
// the tint (a bordered button's text) and white on it (a prominent button, the
// selected segment), and the bright amber gives about 2:1 for both on cream. The
// deeper one gives 4.5:1 for both. Every other theme is held to the same 4.5:1.

import AppKit
import SwiftUI

enum LuskoTheme {
    /// A colour that reads `token` from the theme in force for the appearance it is drawn in.
    private static func dynamicNS(alpha: CGFloat = 1, _ token: @escaping @Sendable (LuskoPalette) -> UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: token(LuskoThemeSelection.palette(dark: isDark)), alpha: alpha)
        }
    }

    private static func dynamic(_ token: @escaping @Sendable (LuskoPalette) -> UInt32) -> Color {
        Color(nsColor: dynamicNS(token))
    }

    // MARK: Accent (the theme's one accent)

    /// Fills: switches, the selected segment, progress, the prominent button.
    static let accent = dynamic { $0.accent }
    /// A soft wash of the accent: the app tile, the selected row and tab.
    static let accentSoft = dynamic { $0.accentSoft }
    /// Accent text and glyphs on `accentSoft` or the page (4.5:1 on both).
    static let accentInk = dynamic { $0.accentInk }
    /// Text and glyphs on a solid `accent` (or status) fill: white on Lusko's deep light amber, ink on the bright dark one.
    static let onAccent = dynamic { $0.onAccent }

    /// `accent` for one appearance, as a plain colour. SwiftUI hands `tint` to AppKit-backed controls
    /// (progress bars, switches) already resolved, so an appearance-following colour there keeps the
    /// old appearance's value, or falls back to the system blue, after a live light/dark switch.
    /// Callers re-read it on a theme switch by observing `LuskoThemeController`.
    static func accent(for scheme: ColorScheme) -> Color {
        Color(nsColor: NSColor(rgb: LuskoThemeSelection.palette(dark: scheme == .dark).accent))
    }

    static func onAccent(for scheme: ColorScheme) -> Color {
        Color(nsColor: NSColor(rgb: LuskoThemeSelection.palette(dark: scheme == .dark).onAccent))
    }

    // MARK: Grounds and surfaces

    /// The page ground of every window and the dropdown: warm cream / warm near-black in Lusko's theme.
    static let window = dynamic { $0.window }
    /// Cards and groups. They lift off `window` with `cardShadow`.
    static let surface = dynamic { $0.surface }
    /// One step below the ground: the sidebar, tab tracks, tiles inside a card.
    static let sunk = dynamic { $0.sunk }
    /// Wells: the search field, the hovered row, the off switch.
    static let well = dynamic { $0.well }
    /// The one separator: between rows and around a card.
    static let hairline = dynamic { $0.hairline }
    /// A stronger line for outlines that must read on their own (a pill button, a dashed drop zone).
    static let line = dynamic { $0.line }
    /// The card's soft shadow.
    static let cardShadow = dynamic { $0.cardShadow }

    static func cardShadowOpacity(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.32 : 0.07 }

    // MARK: Text

    static let ink = dynamic { $0.ink }
    static let ink2 = dynamic { $0.ink2 }
    static let muted = dynamic { $0.muted }

    // MARK: Status (only where it means something)

    static let ok = dynamic { $0.ok }
    static let warn = dynamic { $0.warn }
    static let bad = dynamic { $0.bad }

    // MARK: AppKit

    /// `window` for an `NSWindow`'s background, so its title bar and toolbar sit on the same ground as its content.
    static let windowNS = dynamicNS { $0.window }
    static let mutedNS = dynamicNS { $0.muted }
    static let accentNS = dynamicNS { $0.accent }
    /// For text views and attributed strings in AppKit (Filer's prompt and request views).
    static let inkNS = dynamicNS { $0.ink }
    static let accentInkNS = dynamicNS { $0.accentInk }
    static let accentSoftNS = dynamicNS { $0.accentSoft }

    static let groupRadius: CGFloat = 12
    static let cardRadius: CGFloat = 14
    static let rowRadius: CGFloat = 8

    // MARK: Metrics

    /// The centred settings column of a utility page.
    static let utilityColumnWidth: CGFloat = 600
    /// Narrower columns, such as the Available page.
    static let narrowColumnWidth: CGFloat = 560
    static let tileSize: CGFloat = 22
    static let tileRadius: CGFloat = 6
    static let largeTileSize: CGFloat = 34
    static let largeTileRadius: CGFloat = 9
}

private extension NSColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: - The chrome seam

private struct LuskoSurfacesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside a Lusko surface. Upstream's panel card (`panelCard()`) reads it to draw on
    /// `LuskoTheme.surface` instead of its translucent glass fill.
    var luskoSurfaces: Bool {
        get { self[LuskoSurfacesKey.self] }
        set { self[LuskoSurfacesKey.self] = newValue }
    }
}

extension View {
    /// Everything a Lusko surface hosts takes Lusko's colours: `Color.accentColor` and `.tint` (switches,
    /// checkboxes, sliders, the selected segment, progress, links, button labels) are the theme's accent,
    /// `.background` is the theme's ground, and upstream's panel cards draw as Lusko cards. Upstream pages keep their code;
    /// this is applied once where they enter Lusko's windows and dropdown.
    func luskoChrome() -> some View {
        modifier(LuskoChrome())
    }

    /// A Lusko card's ground: `surface`, the separator around it and the soft shadow that lifts it off the page.
    func luskoCardBackground(radius: CGFloat = LuskoTheme.groupRadius, fill: Color = LuskoTheme.surface) -> some View {
        modifier(LuskoCardBackground(radius: radius, fill: fill))
    }
}

private struct LuskoChrome: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    /// Observed so a theme switch hands the new accent to the tint, which AppKit controls take resolved.
    @ObservedObject private var themes = LuskoThemeController.shared

    func body(content: Content) -> some View {
        let accent = LuskoTheme.accent(for: colorScheme)
        // `accentColor(_:)` is the one modifier that also re-resolves `Color.accentColor` in the subtree,
        // and on macOS 26 switches, checkboxes and segments follow `tint(_:)` only: both are needed.
        content
            .accentColor(accent)
            .tint(accent)
            .backgroundStyle(LuskoTheme.window)
            .environment(\.luskoSurfaces, true)
    }
}

/// The system's prominent button with a label that stays legible on amber: macOS draws it white, which
/// is about 2:1 on the bright dark-mode amber. Same shape, size and control size as `.borderedProminent`.
struct LuskoProminentButtonStyle: PrimitiveButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var themes = LuskoThemeController.shared  // the label colour follows a theme switch
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlActiveState) private var activeState

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            // Disabled, or in a window of an app in the background, the system greys the fill and picks the
            // label colour itself; a forced white would vanish on that grey.
            if isEnabled, activeState != .inactive {
                configuration.label.foregroundStyle(LuskoTheme.onAccent(for: colorScheme))
            } else {
                configuration.label
            }
        }
        .buttonStyle(.borderedProminent)
    }
}

extension PrimitiveButtonStyle where Self == LuskoProminentButtonStyle {
    /// `.borderedProminent` with Lusko's label colour (`LuskoProminentButtonStyle`).
    static var luskoProminent: LuskoProminentButtonStyle { LuskoProminentButtonStyle() }
}

/// The seam for upstream's neutral washes (`Color.primary` at a few percent: a tile, a bar's track, a
/// tag). Outside Mixer they are unchanged. Inside a Lusko surface they are the palette's own steps, `sunk`
/// for a tile and `well` for a track or a small control, so none of them reads grey on the cream.
struct LuskoWash: ShapeStyle {
    let opacity: Double

    init(_ opacity: Double) {
        self.opacity = opacity
    }

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        guard environment.luskoSurfaces else { return Color.primary.opacity(opacity).resolve(in: environment) }
        return (opacity < 0.07 ? LuskoTheme.sunk : LuskoTheme.well).resolve(in: environment)
    }
}

private struct LuskoCardBackground: ViewModifier {
    let radius: CGFloat
    let fill: Color
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .shadow(color: LuskoTheme.cardShadow.opacity(LuskoTheme.cardShadowOpacity(colorScheme)),
                        radius: colorScheme == .dark ? 6 : 8, y: colorScheme == .dark ? 2 : 3))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }
}

/// An app's icon: a glyph on the amber tile. `selected` fills the tile solid.
struct LuskoAppTile: View {
    let symbolName: String
    var size: CGFloat = LuskoTheme.tileSize
    var selected = false

    var body: some View {
        let radius = size >= LuskoTheme.largeTileSize ? LuskoTheme.largeTileRadius : LuskoTheme.tileRadius
        Image(systemName: symbolName)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(selected ? LuskoTheme.onAccent : LuskoTheme.accentInk)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(selected ? LuskoTheme.accent : LuskoTheme.accentSoft))
            .accessibilityHidden(true)
    }
}

/// A utility's icon: the bare glyph, no tile.
struct LuskoUtilityGlyph: View {
    let symbolName: String
    var size: CGFloat = LuskoTheme.tileSize
    var selected = false

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size * 0.7))
            .foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.muted)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The right icon for an item: tile for apps and the monitor, bare glyph for utilities.
struct LuskoNavIcon: View {
    let item: LuskoNavItem
    var size: CGFloat = LuskoTheme.tileSize
    var selected = false

    var body: some View {
        if item.kind == .utility {
            LuskoUtilityGlyph(symbolName: item.symbolName, size: size, selected: selected)
        } else {
            LuskoAppTile(symbolName: item.symbolName, size: size, selected: selected)
        }
    }
}

// MARK: - Focus

/// Keyboard focus on Lusko's own controls: an amber ring in the control's shape instead of the system's
/// blue one, which follows the Mac's accent and drew blue around amber switches and the page's star.
private struct LuskoFocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    @FocusState private var focused: Bool
    @Environment(\.luskoFocusRingHidden) private var hidden

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .focused($focused)
            .overlay(shape.inset(by: -2.5).stroke(LuskoTheme.accent, lineWidth: 2)
                .opacity(focused && !hidden ? 1 : 0).allowsHitTesting(false))
    }
}

private struct LuskoFocusRingHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the person is using the mouse: the ring would stay on whatever had focus when the window opened.
    var luskoFocusRingHidden: Bool {
        get { self[LuskoFocusRingHiddenKey.self] }
        set { self[LuskoFocusRingHiddenKey.self] = newValue }
    }
}

/// Shows focus rings only once a key moves the focus, and hides them again at the next click.
private struct LuskoFocusRingForKeyboard: ViewModifier {
    @State private var keys = false
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .environment(\.luskoFocusRingHidden, !keys)
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
                    // 48 is Tab.
                    if event.type == .leftMouseDown { if keys { keys = false } } else if event.keyCode == 48, !keys { keys = true }
                    return event
                }
            }
            .onDisappear {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
            }
    }
}

extension View {
    /// An amber focus ring around a Lusko control, in `shape` (`LuskoFocusRing`).
    func luskoFocusRing<S: InsettableShape>(_ shape: S) -> some View {
        modifier(LuskoFocusRing(shape: shape))
    }

    /// For a whole window: focus rings appear with Tab and go with a click.
    func luskoFocusRingForKeyboard() -> some View { modifier(LuskoFocusRingForKeyboard()) }
}

/// The amber switch every Lusko page uses, so the header switch and the settings
/// rows below it match the mockups and not the system accent.
struct LuskoSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 8)
            Button {
                configuration.isOn.toggle()
            } label: {
                Capsule(style: .continuous)
                    .fill(configuration.isOn ? LuskoTheme.accent : LuskoTheme.well)
                    .overlay(Capsule(style: .continuous)
                        .strokeBorder(configuration.isOn ? Color.clear : LuskoTheme.line, lineWidth: 1))
                    .frame(width: 38, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(Color.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                            .frame(width: 18, height: 18).padding(2)
                    }
                    .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .luskoFocusRing(Capsule(style: .continuous))
            .accessibilityValue(configuration.isOn ? "on" : "off")
            .accessibilityAddTraits(.isToggle)
        }
    }
}

/// The three-way (or two-way) amber segmented control: the selected segment is
/// solid amber, the track a well.
struct LuskoSegmented<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    /// More where the control is the main thing to click, as a panel's tabs are.
    var verticalPadding: CGFloat = 4
    let title: (Value) -> String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(textColor(selected: selected))
                        .padding(.horizontal, 10).padding(.vertical, verticalPadding)
                        .background(Capsule(style: .continuous).fill(fillColor(selected: selected)))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .luskoFocusRing(Capsule(style: .continuous))
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    // Plain buttons with their own colours do not dim when disabled. Locked, the choice drops the accent for a
    // neutral fill and stays readable; the other options fade.
    private func textColor(selected: Bool) -> Color {
        if selected { return isEnabled ? LuskoTheme.onAccent : LuskoTheme.ink2 }
        return isEnabled ? LuskoTheme.ink2 : LuskoTheme.muted
    }

    private func fillColor(selected: Bool) -> Color {
        guard selected else { return .clear }
        return isEnabled ? LuskoTheme.accent : LuskoTheme.line
    }
}

// MARK: - Forms

/// A settings form whose sections are Lusko cards. macOS draws a `.grouped` form's section box in a system grey
/// that no modifier recolours (`listRowBackground`, `backgroundStyle`, `foregroundStyle` and `tint` all leave it),
/// so on macOS 15 and later, inside a Lusko surface, this style lays the form out itself: each section's header,
/// its rows on a `surface` card divided by hairlines, then its footer. The rows keep the grouped form's shape
/// (label on the left, control on the right) through the row styles below. Anywhere else it is `.grouped`.
struct LuskoFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        LuskoFormBody(configuration: configuration)
    }
}

extension FormStyle where Self == LuskoFormStyle {
    /// `.grouped` with Lusko cards for its sections (`LuskoFormStyle`).
    static var mixer: LuskoFormStyle { LuskoFormStyle() }
}

private struct LuskoFormBody: View {
    let configuration: FormStyleConfiguration
    @Environment(\.luskoSurfaces) private var luskoSurfaces

    var body: some View {
        if #available(macOS 15, *), luskoSurfaces {
            LuskoCardForm(content: configuration.content)
        } else {
            Form(configuration).formStyle(.grouped)
        }
    }
}

@available(macOS 15, *)
private struct LuskoCardForm<Content: View>: View {
    let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(sections: content) { section in
                    LuskoFormCard(section: section)
                }
            }
            .padding(20)
        }
        .labeledContentStyle(LuskoFormRowStyle())
        .toggleStyle(LuskoSwitchStyle())
        .textFieldStyle(LuskoFieldStyle())
    }
}

/// A form's text field as a Lusko well: the `well` ground and hairline of the sidebar's search field, and the
/// amber focus ring, where the system bezel would draw a cool slate field (dark) and a blue ring. Fields that
/// set their own style (`.roundedBorder`, `.plain`) keep it.
private struct LuskoFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        LuskoField(field: configuration)
    }
}

private struct LuskoField<Field: View>: View {
    let field: Field

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        field
            .textFieldStyle(.plain)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(shape.fill(LuskoTheme.well))
            .overlay(shape.strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .luskoFocusRing(shape)
    }
}

@available(macOS 15, *)
private struct LuskoFormCard: View {
    let section: SectionConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !section.header.isEmpty {
                section.header
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .padding(.horizontal, 4)
            }
            if !section.content.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(section.content) { row in
                        if row.id != section.content.first?.id {
                            Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.horizontal, 10)
                        }
                        row
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    }
                }
                .luskoCardBackground()
            }
            if !section.footer.isEmpty {
                section.footer
                    .font(.caption)
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A form row: the label on the left, the control or value on the right, as in a grouped form. Pickers drop
/// their bezel there, as they do in a grouped form.
private struct LuskoFormRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            configuration.content
                .multilineTextAlignment(.trailing)
                .buttonStyle(.borderless)
        }
    }
}

// MARK: - Chart series

/// The four chart colours of the app-window mockups (docs/design/apps, `--m-s1`...`--m-s4`), checked there for
/// lightness, colour blindness and contrast on both grounds. Amber, teal, coral and blue in Lusko's theme, each a
/// little different per appearance so a bar reads the same weight on cream and on near-black; another theme fills
/// the same four roles from its own palette. Charts only: status keeps `ok`, `warn` and `bad`, and controls keep
/// `accent`.
extension LuskoTheme {
    static let seriesAmber = dynamic { $0.seriesAmber }
    static let seriesTeal = dynamic { $0.seriesTeal }
    static let seriesCoral = dynamic { $0.seriesCoral }
    static let seriesBlue = dynamic { $0.seriesBlue }
    /// The empty column a bar grows in.
    static let chartTrack = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(rgb: LuskoThemeSelection.palette(dark: isDark).chartTrack, alpha: isDark ? 0.05 : 0.055)
    })
    /// A track that must read on its own: a meter's empty part, a ring's unfilled arc.
    static let chartTrackStrong = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(rgb: LuskoThemeSelection.palette(dark: isDark).chartTrack, alpha: isDark ? 0.09 : 0.08)
    })
}
