// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The pieces the Capture+ editor window is built from (docs/design/apps,
// Capture+): the title bar's button groups, the floating bar's pills and round
// buttons. All colour is `LuskoTheme`, so the window follows light and dark.

import AppKit
import SwiftUI

extension View {
    /// A pill on the floating bar: Lusko's surface, its line and a soft lift off the canvas.
    func luskoFloatingPill() -> some View {
        modifier(LuskoFloatingPill())
    }

    /// A group of title bar buttons on one rounded tile (tools, the canvas group, a style chip).
    func luskoToolGroup(radius: CGFloat = 10) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(LuskoTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    /// A round button on the floating bar.
    func luskoRoundButton(side: CGFloat = 34) -> some View {
        modifier(LuskoRoundButton(side: side))
    }
}

private struct LuskoFloatingPill: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(Capsule(style: .continuous).fill(LuskoTheme.surface))
            .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
            .shadow(color: LuskoTheme.cardShadow.opacity(LuskoTheme.cardShadowOpacity(scheme) * 1.6), radius: 10, y: 3)
    }
}

private struct LuskoRoundButton: ViewModifier {
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(LuskoTheme.ink2)
            .frame(width: side, height: side)
            .background(Circle().fill(hovering ? LuskoTheme.well : LuskoTheme.surface))
            .overlay(Circle().strokeBorder(LuskoTheme.line, lineWidth: 1))
            .shadow(color: LuskoTheme.cardShadow.opacity(LuskoTheme.cardShadowOpacity(scheme) * 1.6), radius: 8, y: 2)
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// The title bar's empty stretches: they move the window, and a double-click does what the user's
/// Dock setting says (zoom, minimise or nothing), as any title bar does. The editor window is not
/// movable by its background because drags on the canvas edit annotations, so the bar says so itself.
struct LuskoWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "None": break
                case "Minimize": window.performMiniaturize(nil)
                default: window.performZoom(nil)
                }
                return
            }
            window.performDrag(with: event)
        }
    }
}

/// A title bar icon button: 30 pt, warm ink, a wash on hover, amber when on.
struct LuskoCaptureBarButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, isOn: isOn)
    }

    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(isOn ? LuskoTheme.accentInk : LuskoTheme.ink2)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isOn ? LuskoTheme.accentSoft : (hovering || configuration.isPressed ? LuskoTheme.well : .clear)))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}
