// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The SwiftUI half of the scratchpad colour choice: the swatch grid shared by
// Settings and the pad's own colour menu, the pad fill, and the appearance hook
// for the AppKit text view. Not compiled by the test runner (`Surface/`); the
// pure rules are in `../LuskoPadColor.swift`.

import AppKit
import SwiftUI

extension Color {
    init(_ rgb: LuskoPadRGB) {
        self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255, opacity: 1)
    }
}

/// One round swatch: the fill, edged in its own text colour as the pad itself is,
/// so white reads on the light menu and charcoal on the dark one; the amber ring
/// when it is the pad's colour and a quiet ring under the pointer. Default is
/// drawn half light, half dark, because it follows the system rather than being
/// one colour.
struct LuskoPadSwatch: View {
    let color: LuskoPadColor
    var size: CGFloat = 22
    var isCurrent = false
    var isHovered = false

    var body: some View {
        ZStack {
            if let fill = color.fill {
                Circle().fill(Color(fill))
            } else {
                Circle().fill(LinearGradient(
                    stops: [.init(color: Color(LuskoPadRGB(hex: 0xF5F5F7)), location: 0.5),
                            .init(color: Color(LuskoPadRGB(hex: 0x2A2A2C)), location: 0.5)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            Circle().strokeBorder(color.textColor.map { Color($0).opacity(0.3) } ?? LuskoTheme.line, lineWidth: 1)
            if isCurrent {
                Circle().strokeBorder(LuskoTheme.accent, lineWidth: 2).padding(-4)
            } else if isHovered {
                Circle().strokeBorder(LuskoTheme.line, lineWidth: 1.5).padding(-4)
            }
        }
        .frame(width: size, height: size)
        .padding(4)
        .contentShape(Circle())
    }
}

/// Every preset as a swatch, one row per tone (`LuskoPadColor.menuRows`), so the
/// colours sort themselves into soft, bright and dark without a label. Settings
/// leads the first row with Default; the pad's menu gives Default its own line.
struct LuskoPadSwatchGrid: View {
    @Binding var selection: String
    /// The swatch under the pointer, for a name beside the grid.
    @Binding var hovered: LuskoPadColor?
    var swatchSize: CGFloat = 22
    var leadsWithDefault = false
    var onPick: (() -> Void)?

    private var current: LuskoPadColor { LuskoPadColor.sanitized(selection) }

    private var rows: [[LuskoPadColor]] {
        var rows = LuskoPadColor.menuRows
        if leadsWithDefault { rows[0].insert(.standard, at: 0) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 2) {
                    ForEach(row, id: \.self) { color in
                        Button {
                            selection = color.rawValue
                            onPick?()
                        } label: {
                            LuskoPadSwatch(color: color, size: swatchSize,
                                           isCurrent: color == current, isHovered: color == hovered)
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = color } else if hovered == color { hovered = nil }
                        }
                        .help(color.title)
                        .accessibilityLabel(color.title)
                        .accessibilityAddTraits(color == current ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// Settings > Quick Tools > Scratchpad: the name of the chosen (or pointed-at)
/// colour, the grid and the one rule about the opacity slider.
struct LuskoPadColorSettingsRow: View {
    @Binding var selection: String
    @State private var hovered: LuskoPadColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Pad colour")
                Spacer()
                Text((hovered ?? LuskoPadColor.sanitized(selection)).title).foregroundStyle(.secondary)
            }
            LuskoPadSwatchGrid(selection: $selection, hovered: $hovered,
                               swatchSize: 18, leadsWithDefault: true)
            Text("Colours are solid. The opacity slider below applies to Default only.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// The pad's colour menu: every colour in the grid, the name of the one under the
/// pointer (or the pad's own) in the header, and Default on its own line below.
/// solar.io, 2026-12-11: more colours, all of them one click from the pad.
struct LuskoPadColorMenu: View {
    @Binding var selection: String
    var onPick: (() -> Void)?
    @State private var hovered: LuskoPadColor?

    private var current: LuskoPadColor { LuskoPadColor.sanitized(selection) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pad colour")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted)
                Spacer(minLength: 12)
                Text((hovered ?? current).title)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoTheme.ink2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            LuskoPadSwatchGrid(selection: $selection, hovered: $hovered, onPick: onPick)
            Rectangle().fill(LuskoTheme.hairline).frame(height: 1)
                .padding(.horizontal, 4)
            Button {
                selection = LuskoPadColor.standard.rawValue
                onPick?()
            } label: {
                HStack(spacing: 6) {
                    LuskoPadSwatch(color: .standard, size: 18, isCurrent: current == .standard,
                                   isHovered: hovered == .standard)
                    Text("Default")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LuskoTheme.ink)
                    Text("follows light and dark")
                        .font(.system(size: 11))
                        .foregroundStyle(LuskoTheme.muted)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { hovered = .standard } else if hovered == .standard { hovered = nil }
            }
            .accessibilityLabel("Default, follows light and dark")
            .accessibilityAddTraits(current == .standard ? .isSelected : [])
        }
        .padding(10)
        .fixedSize()
        .luskoChrome()
    }
}

/// The pad's own one-click chooser: a palette button that opens the colour menu.
struct LuskoPadColorButton: View {
    @Binding var selection: String
    var tint: Color = LuskoTheme.muted
    @State private var isShowing = false

    var body: some View {
        Button { isShowing.toggle() } label: {
            Image(systemName: "paintpalette")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .help("Pad colour")
        .accessibilityLabel("Pad colour")
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            LuskoPadColorMenu(selection: $selection) { isShowing = false }
                .presentationBackground(LuskoTheme.surface)
        }
        // Opening a popover makes the pad's panel lose focus, which would count
        // as a click outside and close the pad under the chooser.
        .onChange(of: isShowing) { _, showing in
            ScratchpadService.shared.setModalInteractionActive(showing)
        }
    }
}


/// The pad background: the chosen paper, or Lusko's own surface for Default.
/// LUSKO: apps design, a solid sheet rather than frosted glass. The opacity
/// slider still thins the Default page, down to the system's HUD behind it.
struct LuskoPadBackground: View {
    let color: LuskoPadColor
    let sliderOpacity: Double
    var dockSide = LuskoPadDock.off

    var body: some View {
        ZStack {
            if color.fillOpacity(slider: sliderOpacity) < 1 {
                HUDBackdrop(cornerRadius: LuskoPadSheetShape.radius)
                    // Docked, its two outer corners sit past the screen's edge.
                    .padding(.leading, dockSide == .left ? -LuskoPadSheetShape.radius : 0)
                    .padding(.trailing, dockSide == .right ? -LuskoPadSheetShape.radius : 0)
            }
            if let fill = color.fill {
                Color(fill).opacity(color.fillOpacity(slider: sliderOpacity))
            } else {
                LuskoTheme.surface.opacity(sliderOpacity)
            }
        }
    }
}

extension LuskoPadColor {
    /// The pad's text and icon colours on its fill; Default takes Lusko's ink.
    var chromeInk: Color { textColor.map { Color($0) } ?? LuskoTheme.ink }
    var chromeMuted: Color { secondaryTextColor.map { Color($0) } ?? LuskoTheme.muted }

    /// The editor's text: Lusko's warm ink, cream in the dark appearance. The
    /// pad pins the appearance for a chosen paper, so this one colour suits all.
    static let editorText = NSColor(name: nil) { appearance in
        let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? lightText : darkText
        return NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255, blue: CGFloat(rgb.b) / 255, alpha: 1)
    }
}

extension View {
    /// Draws the pad's chrome (secondary text, icons, the text view's caret and
    /// selection) in the appearance that suits the chosen fill. The standard
    /// look is left alone.
    @ViewBuilder
    func luskoPadAppearance(_ color: LuskoPadColor) -> some View {
        if let dark = color.forcesDarkAppearance {
            environment(\.colorScheme, dark ? .dark : .light)
        } else {
            self
        }
    }
}

extension PlainTextEditor {
    /// Pins the AppKit text view to a light or dark appearance (nil follows the system).
    func luskoAppearance(_ color: LuskoPadColor) -> PlainTextEditor {
        var copy = self
        copy.appearance = color.forcesDarkAppearance.map { NSAppearance(named: $0 ? .darkAqua : .aqua) } ?? nil
        return copy
    }
}
