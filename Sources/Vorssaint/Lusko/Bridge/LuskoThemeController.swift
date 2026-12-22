// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The live side of the colour themes (Lusko/LuskoThemes.swift holds the palettes and the rule they keep):
// the choice as Settings edits it, the redraw that makes a switch show at once in every open window, the
// command bar's own light or dark, and the pickers on the General and Command Bar pages.

import AppKit
import SwiftUI

/// The light theme, the dark theme and the command bar's appearance, as Settings edits them. A change is
/// saved, put in force for every `LuskoTheme` colour and shown in every open window, with no relaunch.
final class LuskoThemeController: ObservableObject {
    static let shared = LuskoThemeController()

    @Published private(set) var choice: LuskoThemeSelection.Choice

    private init() {
        choice = LuskoThemeSelection.current
    }

    var lightTheme: LuskoThemeID {
        get { choice.light }
        set { update { $0.light = LuskoThemeID.sanitizedLight(newValue.rawValue) } }
    }

    var darkTheme: LuskoThemeID {
        get { choice.dark }
        set { update { $0.dark = LuskoThemeID.sanitizedDark(newValue.rawValue) } }
    }

    var commandBarAppearance: LuskoCommandBarAppearance {
        get { choice.commandBar }
        set { update { $0.commandBar = newValue } }
    }

    // A restored settings backup relaunches the app, which reads the stored choice afresh.
    private func update(_ change: (inout LuskoThemeSelection.Choice) -> Void) {
        var next = choice
        change(&next)
        guard next != choice else { return }
        let themesChanged = next.light != choice.light || next.dark != choice.dark
        let barChanged = next.commandBar != choice.commandBar
        choice = next
        LuskoThemeSelection.setCurrent(next)
        LuskoThemeSelection.save(next, to: .standard)
        if barChanged { CommandBarService.shared.applyLuskoAppearance() }
        if themesChanged { Self.redrawWindows() }
    }

    /// Shows the theme in force in every window the app owns.
    ///
    /// The tokens are dynamic colours, so AppKit and SwiftUI read the new palette the next time they resolve
    /// them, but neither resolves a colour again until the window's appearance changes: a redraw alone keeps
    /// the old values (measured, macOS 27). So each window passes through the vibrant twin of its own
    /// appearance and straight back, with a layout pass in between that makes SwiftUI take the change. Both
    /// steps happen inside one turn of the run loop, before anything is committed to the screen, so the
    /// in-between state is never shown and no view loses its scroll position or state, as rebuilding the
    /// views would. Status bar windows keep the appearance the system gives them and are left alone.
    static func redrawWindows() {
        for window in NSApp.windows {
            guard let content = window.contentView,
                  !String(describing: type(of: window)).contains("StatusBar") else { continue }
            let original = window.appearance
            let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            window.appearance = NSAppearance(named: dark ? .vibrantDark : .vibrantLight)
            content.layoutSubtreeIfNeeded()
            window.appearance = original
            content.layoutSubtreeIfNeeded()
            content.needsDisplay = true
            window.invalidateShadow()
        }
    }
}

// MARK: - General page: the two theme pickers

/// The Light theme and Dark theme pickers, for the Appearance card on the General page. Each choice is a
/// small picture of the theme (its sidebar, page, a card and its accent) over the theme's name, so the
/// choice needs no reading; the row the app is showing right now says so.
struct LuskoThemePickers: View {
    @ObservedObject private var themes = LuskoThemeController.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme

    private var words: LuskoSettingsStrings { .for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            row(title: words.themeLightTitle, inUse: colorScheme == .light,
                choices: LuskoThemeID.lightChoices, dark: false, selection: $themes.lightTheme)
            row(title: words.themeDarkTitle, inUse: colorScheme == .dark,
                choices: LuskoThemeID.darkChoices, dark: true, selection: $themes.darkTheme)
            Text(words.themeCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(title: String, inUse: Bool, choices: [LuskoThemeID], dark: Bool,
                     selection: Binding<LuskoThemeID>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if inUse { LuskoOutlineTag(text: words.themeInUse.uppercased()) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 10, alignment: .top)],
                      alignment: .leading, spacing: 10) {
                ForEach(choices) { theme in
                    LuskoThemeChoice(theme: theme, dark: dark, selected: selection.wrappedValue == theme) {
                        selection.wrappedValue = theme
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// One theme to pick: its picture and its name.
private struct LuskoThemeChoice: View {
    let theme: LuskoThemeID
    let dark: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                LuskoThemeSwatch(palette: theme.palette(dark: dark))
                    .frame(height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : LuskoTheme.line, lineWidth: selected ? 2 : 1)
                    }
                Text(theme.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(5)
            .background(selected ? LuskoTheme.accentSoft : Color.clear,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .luskoFocusRing(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A theme in miniature: the sidebar, the page, a card with a title, a line of text and a switch in the
/// accent. Painted in the theme's own colours whatever is showing, because the colours are the subject.
struct LuskoThemeSwatch: View {
    let palette: LuskoPalette

    private func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
              blue: Double(rgb & 0xFF) / 255)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(color(palette.accentSoft)).frame(width: 18, height: 6)
                Capsule().fill(color(palette.muted).opacity(0.55)).frame(width: 14, height: 3)
                Capsule().fill(color(palette.muted).opacity(0.55)).frame(width: 16, height: 3)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 7)
            .frame(width: 28, alignment: .topLeading)
            .frame(maxHeight: .infinity)
            .background(color(palette.sunk))
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(color(palette.ink)).frame(width: 30, height: 4)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(color(palette.ink2)).frame(width: 24, height: 3)
                        Capsule().fill(color(palette.muted)).frame(width: 18, height: 3)
                    }
                    Spacer(minLength: 0)
                    Capsule().fill(color(palette.accent))
                        .frame(width: 16, height: 9)
                        .overlay(alignment: .trailing) {
                            Circle().fill(Color.white).frame(width: 7, height: 7).padding(1)
                        }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color(palette.surface)))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(color(palette.hairline), lineWidth: 1))
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(color(palette.window))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Command Bar page: the bar's own appearance

/// "Command bar appearance: Match app / Light / Dark", a row for the Command Bar page's first section.
struct LuskoCommandBarAppearanceSettings: View {
    @ObservedObject private var themes = LuskoThemeController.shared

    var body: some View {
        LabeledContent(LuskoStrings.commandBarAppearanceTitle) {
            LuskoSegmented(options: LuskoCommandBarAppearance.allCases, selection: $themes.commandBarAppearance,
                           title: \.title)
        }
        Text(LuskoStrings.commandBarAppearanceCaption)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The command bar in a theme

/// The bar's ground under a theme: the page colour, solid, with the theme's hairline around it.
struct LuskoCommandBarThemedBackdrop: View {
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LuskoTheme.window)
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(LuskoTheme.line, lineWidth: 1))
    }
}

extension View {
    /// The theme's ink and accent for the bar's text, chips, selection and controls, when `active`. One
    /// view either way, so turning it on or off never rebuilds the bar under the person's typing.
    func luskoCommandBarTheme(active: Bool, scheme: ColorScheme) -> some View {
        let accent: Color? = active ? LuskoTheme.accent(for: scheme) : nil
        return foregroundStyle(active ? AnyShapeStyle(LuskoTheme.ink) : AnyShapeStyle(.primary))
            .accentColor(accent)
            .tint(accent)
    }
}
