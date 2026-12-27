// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Color picker's own window: one button to pick, and every past color as a
// swatch that copies on click.

import SwiftUI

struct LuskoColorPickerView: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.colorPickerFormat) private var format = "hex"
    @AppStorage(DefaultsKey.colorPickerBareHex) private var bareHex = false
    @State private var colors = LuskoColorHistory().colors
    @State private var copied: String?
    @State private var confirmsClear = false

    private let history = LuskoColorHistory()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: pick) {
                Label(l10n.s.colorPickerPickNow, systemImage: "eyedropper")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.luskoProminent)
            .controlSize(.large)
            .accessibilityIdentifier("app.colorPicker.pick")

            Picker(l10n.s.colorPickerFormatLabel, selection: $format) {
                ForEach(ColorCopyFormat.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack {
                Text(LuskoColorPickerStrings.history)
                    .font(.headline)
                    .foregroundStyle(LuskoTheme.ink)
                Spacer()
                if !colors.isEmpty {
                    Button(LuskoColorPickerStrings.clearAll) { confirmsClear = true }
                        .accessibilityIdentifier("app.colorPicker.clear")
                }
            }

            if colors.isEmpty {
                Text(LuskoColorPickerStrings.empty)
                    .foregroundStyle(LuskoTheme.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        ForEach(colors, id: \.self) { entry in
                            LuskoColorSwatch(entry: entry,
                                             value: value(entry),
                                             isCopied: copied == entry,
                                             copy: { copy(entry) },
                                             remove: { history.remove(entry) })
                        }
                    }
                    .padding(2)
                }
                Text(LuskoColorPickerStrings.copyHint)
                    .font(.caption)
                    .foregroundStyle(LuskoTheme.ink2)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in colors = history.colors }
        .confirmationDialog(LuskoColorPickerStrings.clearTitle, isPresented: $confirmsClear) {
            Button(LuskoColorPickerStrings.clearAll, role: .destructive) { history.clear() }
        }
    }

    private func value(_ entry: String) -> String {
        LuskoColorHistory.value(entry, format: ColorCopyFormat.sanitized(format), bareHex: bareHex)
    }

    /// The window gets out of the way, so what it covers can be picked, and
    /// comes back with the new color in front.
    private func pick() {
        let window = LuskoAppWindow.existing("colorPicker")
        window?.hide()
        ColorSamplerService.shared.pick { window?.show() }
    }

    private func copy(_ entry: String) {
        ColorSamplerService.shared.copyText(value(entry))
        copied = entry
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if copied == entry { copied = nil }
        }
    }
}

private struct LuskoColorSwatch: View {
    let entry: String
    let value: String
    let isCopied: Bool
    let copy: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    private var color: Color {
        let parts = LuskoColorHistory.components(entry) ?? (0, 0, 0)
        return Color(.sRGB, red: parts.red, green: parts.green, blue: parts.blue)
    }

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 0) {
                color.frame(height: 68)
                Text(isCopied ? "✓ \(LuskoColorPickerStrings.copied)" : value)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(LuskoTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LuskoTheme.hairline))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.black.opacity(0.6)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .help(LuskoColorPickerStrings.remove)
                .accessibilityLabel("\(LuskoColorPickerStrings.remove) \(value)")
            }
        }
        .onHover { hovering = $0 }
        .contextMenu { Button(LuskoColorPickerStrings.remove, action: remove) }
        .help(value)
        .accessibilityIdentifier("app.colorPicker.swatch.\(entry)")
    }
}
