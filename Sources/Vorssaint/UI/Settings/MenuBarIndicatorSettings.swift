// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The shared indicator color, the label switch and one style picker per
/// reading, each beside a sample drawn by the real menu bar renderer.
struct MenuBarIndicatorSettingsCard: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @AppStorage(DefaultsKey.menuBarIndicatorColor) private var color = MenuBarIndicatorColor.defaultValue.rawValue
    @AppStorage(DefaultsKey.menuBarIndicatorLabels) private var showsLabels = true
    @AppStorage(DefaultsKey.menuBarMetricAppearance) private var appearance = "values"
    @AppStorage(DefaultsKey.menuBarUsageBarNormalColor) private var normalColor = MenuBarUsageBarSupport.defaultNormalColor
    @AppStorage(DefaultsKey.menuBarUsageBarElevatedColor) private var elevatedColor = MenuBarUsageBarSupport.defaultElevatedColor
    @AppStorage(DefaultsKey.menuBarUsageBarCriticalColor) private var criticalColor = MenuBarUsageBarSupport.defaultCriticalColor
    @AppStorage(DefaultsKey.menuBarUsageBarMediumThreshold) private var mediumThreshold = MenuBarUsageBarSupport.defaultMediumThreshold
    @AppStorage(DefaultsKey.menuBarUsageBarHighThreshold) private var highThreshold = MenuBarUsageBarSupport.defaultHighThreshold
    @AppStorage(DefaultsKey.menuBarNetworkUploadFirst) private var uploadFirst = false
    @AppStorage(DefaultsKey.menuBarMemoryStyle) private var memoryStyle = "percent"
    @AppStorage(DiskMenuBarStyle.defaultsKey) private var diskStyle = DiskMenuBarStyle.percent
    @AppStorage(DefaultsKey.networkSpeedUnit) private var networkSpeedUnit = NetworkSpeedUnit.bytes
    @AppStorage(DefaultsKey.menuBarMetricSpacing) private var spacing = "compact"

    private var strings: MenuBarIndicatorStrings { FeatureStrings.menuBarIndicators(l10n.language) }

    private var selectedColor: MenuBarIndicatorColor {
        MenuBarIndicatorColor(rawValue: Defaults.sanitizedMenuBarIndicatorColor(color)) ?? .defaultValue
    }

    /// Everything the samples depend on besides their own style, so a
    /// change anywhere above redraws them.
    private var sampleRevision: String {
        [color, "\(showsLabels)", appearance, normalColor, elevatedColor, criticalColor,
         "\(mediumThreshold)", "\(highThreshold)", "\(uploadFirst)", memoryStyle, diskStyle.rawValue,
         networkSpeedUnit.rawValue, spacing, l10n.language.rawValue].joined(separator: "|")
    }

    private var readings: [MenuBarIndicatorReading] {
        MenuBarIndicatorReading.allCases.filter { reading in
            guard let metric = MenuBarMetric(rawValue: reading.rawValue) else { return false }
            return metric.feature.isAvailable && metric.isAvailableOnCurrentHardware
        }
    }

    var body: some View {
        SettingsCard(title: strings.title) {
            Text(strings.caption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsRow(symbol: "paintpalette", title: strings.color, caption: strings.colorCaption) {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(MenuBarIndicatorColor.allCases, id: \.self) { option in
                            swatch(option)
                        }
                    }
                    Text(strings.colorName(selectedColor))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if selectedColor == .byLoad {
                MenuBarUsageBarSettings(strings: FeatureStrings.menuBarAppearance(l10n.language),
                                        title: strings.loadColors)
                    .padding(.leading, settingsRowTextInset)
            }
            SettingsRow(symbol: "textformat.size.smaller", title: strings.labels, caption: strings.labelsCaption) {
                Toggle(strings.labels, isOn: $showsLabels).labelsHidden()
            }

            Divider()

            ForEach(readings) { reading in
                MenuBarIndicatorStyleRow(reading: reading, strings: strings, revision: sampleRevision)
            }
        }
        .onAppear {
            color = Defaults.sanitizedMenuBarIndicatorColor(color)
        }
    }

    private func swatch(_ option: MenuBarIndicatorColor) -> some View {
        let selected = option == selectedColor
        let name = strings.colorName(option)
        return Button {
            color = option.rawValue
        } label: {
            swatchFill(option)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                .padding(3)
                .overlay {
                    Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func swatchFill(_ option: MenuBarIndicatorColor) -> some View {
        switch option {
        case .monochrome:
            Circle().fill(LinearGradient(stops: [.init(color: .black, location: 0.5),
                                                 .init(color: .white, location: 0.5)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
        case .byLoad:
            let load = MenuBarIndicatorSupport.loadPalette()
            Circle().fill(AngularGradient(stops: [
                .init(color: Self.color(load.normal), location: 0),
                .init(color: Self.color(load.normal), location: 0.34),
                .init(color: Self.color(load.elevated), location: 0.34),
                .init(color: Self.color(load.elevated), location: 0.67),
                .init(color: Self.color(load.critical), location: 0.67),
                .init(color: Self.color(load.critical), location: 1),
            ], center: .center, angle: .degrees(-90)))
        default:
            Circle().fill(Self.color(option.hex ?? "#000000"))
        }
    }

    static func color(_ hex: String) -> Color {
        let rgb = MenuBarUsageBarSupport.rgb(for: hex, fallback: MenuBarUsageBarSupport.defaultNormalColor)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

/// One reading: its name, a sample of the picked style on a dark menu bar,
/// and the style menu.
private struct MenuBarIndicatorStyleRow: View {
    @ObservedObject private var l10n = L10n.shared
    let reading: MenuBarIndicatorReading
    let strings: MenuBarIndicatorStrings
    let revision: String
    @AppStorage private var style: String

    init(reading: MenuBarIndicatorReading, strings: MenuBarIndicatorStrings, revision: String) {
        self.reading = reading
        self.strings = strings
        self.revision = revision
        _style = AppStorage(wrappedValue: MenuBarIndicatorStyle.automatic.rawValue, reading.styleDefaultsKey)
    }

    private var metric: MenuBarMetric? { MenuBarMetric(rawValue: reading.rawValue) }

    private var selection: Binding<String> {
        Binding(get: { Defaults.sanitizedMenuBarIndicatorStyle(style, reading: reading) },
                set: { style = Defaults.sanitizedMenuBarIndicatorStyle($0, reading: reading) })
    }

    var body: some View {
        let _ = revision
        let _ = style
        let title = metric?.title(l10n.s) ?? reading.label
        SettingsRow(symbol: metric?.symbolName ?? "gauge", title: title) {
            HStack(spacing: 10) {
                sample
                Picker(title, selection: selection) {
                    ForEach(reading.styles, id: \.self) { option in
                        Text(name(for: option)).tag(option.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                // One slot width for every row, so the samples line up in a
                // column whatever each reading offers; the menu itself
                // keeps to the card's trailing edge.
                .frame(width: 160, alignment: .trailing)
            }
        }
    }

    /// Default names what it currently draws, so it never reads as blank.
    private func name(for option: MenuBarIndicatorStyle) -> String {
        guard option == .automatic, !reading.isRate else { return strings.styleName(option) }
        let appearanceStrings = FeatureStrings.menuBarAppearance(l10n.language)
        let shared = Defaults.sanitizedMenuBarMetricAppearance(
            UserDefaults.standard.string(forKey: DefaultsKey.menuBarMetricAppearance) ?? "") == "bars"
            ? appearanceStrings.bars : appearanceStrings.values
        return "\(strings.defaultStyle) (\(shared))"
    }

    @ViewBuilder
    private var sample: some View {
        Group {
            if let metric, let image = MenuBarRenderer.settingsSample(for: metric) {
                Image(nsImage: image)
                    .interpolation(.high)
            } else {
                Color.clear.frame(width: 20, height: 20)
            }
        }
        .frame(minWidth: 64, minHeight: 28)
        .padding(.horizontal, 8)
        .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }
}
