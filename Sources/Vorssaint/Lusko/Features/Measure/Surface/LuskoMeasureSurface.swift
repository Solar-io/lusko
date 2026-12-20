// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1. The `LuskoSettingsSurface` conformance: the claim in the
// descriptor made good (docs/lusko/MEASURE.md §6). The test glob does not descend
// into `Surface/` and this needs `Lusko/Bridge`, which the test binary does not
// link, so the claim is checked where it can be: `--config-validate` in the real
// app. M2 adds the `LuskoPanelSurface` conformance here.

import SwiftUI

extension LuskoMeasureFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoMeasureSettingsPage())
    }
}

/// The menu panel section, and so the free menu bar tool: one button and the units.
extension LuskoMeasureFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoMeasurePanelSection())
    }
}

struct LuskoMeasurePanelSection: View {
    @ObservedObject private var service = LuskoMeasureService.shared
    @AppStorage(LuskoMeasureDefaults.unitsKey) private var units = LuskoRulerUnits.logical.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                service.toggle()
            } label: {
                Label(LuskoMeasureStrings.measureScreen, systemImage: "ruler")
                    .frame(maxWidth: .infinity)
            }
            .disabled(service.isMeasuring)
            Picker(LuskoMeasureStrings.panelUnits, selection: $units) {
                Text(LuskoMeasureStrings.logicalUnits).tag(LuskoRulerUnits.logical.rawValue)
                Text(LuskoMeasureStrings.physicalUnits).tag(LuskoRulerUnits.physical.rawValue)
            }
            .pickerStyle(.segmented)
        }
    }
}

struct LuskoMeasureSettingsPage: View {
    @ObservedObject private var service = LuskoMeasureService.shared
    @AppStorage(LuskoMeasureDefaults.hotkeyEnabledKey) private var hotkeyEnabled = true
    @AppStorage(LuskoMeasureDefaults.hotkeyShortcutKey) private var shortcutRaw = LuskoMeasureDefaults.defaultHotkey.storageValue
    @AppStorage(LuskoMeasureDefaults.sensitivityKey) private var sensitivity = LuskoRulerSensitivity.default
    @AppStorage(LuskoMeasureDefaults.unitsKey) private var units = LuskoRulerUnits.logical.rawValue
    @AppStorage(LuskoMeasureDefaults.lineColorKey) private var lineHex = LuskoMeasureAppearance.defaultLineHex
    @AppStorage(LuskoMeasureDefaults.labelColorKey) private var labelHex = LuskoMeasureAppearance.defaultLabelHex
    @AppStorage(LuskoMeasureDefaults.showUnitsKey) private var showUnits = true
    @AppStorage(LuskoMeasureDefaults.freezeKey) private var freeze = true
    @AppStorage(LuskoMeasureDefaults.savePaddingKey) private var savePadding = LuskoMeasureSave.defaultPadding
    @AppStorage(LuskoMeasureDefaults.saveOneXKey) private var saveOneX = false
    @AppStorage(LuskoMeasureDefaults.backgroundKey) private var backgroundMode = true
    @AppStorage(LuskoMeasureDefaults.restoreSessionKey) private var restoreSession = false
    @State private var conflict: String?

    /// A colour picker over a stored `#RRGGBB`: garbage in the store reads as the default.
    private func colorBinding(_ hex: Binding<String>, fallback: String) -> Binding<Color> {
        Binding(
            get: {
                let c = LuskoMeasureAppearance.color(hex: hex.wrappedValue, fallback: fallback)
                return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
            },
            set: { new in
                let ns = NSColor(new).usingColorSpace(.sRGB) ?? .black
                hex.wrappedValue = LuskoMeasureColor(r: Double(ns.redComponent), g: Double(ns.greenComponent),
                                                     b: Double(ns.blueComponent)).hex
            })
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { hotkeyEnabled },
                                     set: { hotkeyEnabled = $0; service.sync() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.hotkeyToggle)
                        Text(LuskoMeasureStrings.hotkeyDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if hotkeyEnabled {
                    HStack {
                        Spacer()
                        ShortcutRecorderButton(
                            shortcut: GlobalShortcut(storageValue: shortcutRaw) ?? LuskoMeasureDefaults.defaultHotkey,
                            isEnabled: true,
                            waitingTitle: L10n.shared.s.shortcutPressKeys,
                            invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                            captureAction: save)
                            .frame(width: 140)
                        Button(L10n.shared.s.shortcutReset) {
                            shortcutRaw = LuskoMeasureDefaults.defaultHotkey.storageValue
                            conflict = nil
                            service.sync()
                        }
                    }
                    if let conflict {
                        Text(conflict).font(.caption).foregroundStyle(.orange)
                    } else if LuskoMeasureHotkeyDriver.shared.registrationFailed {
                        Text(LuskoMeasureStrings.hotkeyRegistrationFailed).font(.caption).foregroundStyle(.orange)
                    }
                }
                Button(LuskoMeasureStrings.measureNow) { service.toggle() }
                    .disabled(service.isMeasuring)
            } header: {
                Text(LuskoMeasureStrings.shortcutHeader)
            }

            Section {
                HStack {
                    Text(LuskoMeasureStrings.sensitivity)
                    Slider(value: Binding(get: { Double(sensitivity) },
                                          set: { sensitivity = LuskoRulerSensitivity.clamped(Int($0.rounded())) }),
                           in: 0...100)
                    Text("\(sensitivity)").monospacedDigit().frame(width: 30, alignment: .trailing)
                }
                Text(LuskoMeasureStrings.sensitivityHint).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(LuskoMeasureStrings.detectionHeader)
            }

            Section {
                Picker(LuskoMeasureStrings.units, selection: $units) {
                    Text(LuskoMeasureStrings.logicalUnits).tag(LuskoRulerUnits.logical.rawValue)
                    Text(LuskoMeasureStrings.physicalUnits).tag(LuskoRulerUnits.physical.rawValue)
                }
                Text(LuskoMeasureStrings.unitsNote).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(LuskoMeasureStrings.unitsHeader)
            }

            Section {
                ColorPicker(LuskoMeasureStrings.lineColor,
                            selection: colorBinding($lineHex, fallback: LuskoMeasureAppearance.defaultLineHex),
                            supportsOpacity: false)
                ColorPicker(LuskoMeasureStrings.labelColor,
                            selection: colorBinding($labelHex, fallback: LuskoMeasureAppearance.defaultLabelHex),
                            supportsOpacity: false)
                Toggle(isOn: $showUnits) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.showUnits)
                        Text(LuskoMeasureStrings.showUnitsDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button(LuskoMeasureStrings.resetAppearance) {
                    lineHex = LuskoMeasureAppearance.defaultLineHex
                    labelHex = LuskoMeasureAppearance.defaultLabelHex
                }
            } header: {
                Text(LuskoMeasureStrings.appearanceHeader)
            }

            Section {
                Toggle(isOn: $freeze) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.freeze)
                        Text(LuskoMeasureStrings.freezeDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(LuskoMeasureStrings.modeHeader)
            }

            Section {
                HStack {
                    Text(LuskoMeasureStrings.savePadding)
                    Slider(value: Binding(get: { Double(savePadding) },
                                          set: { savePadding = LuskoMeasureSave.clampedPadding(Int($0.rounded())) }),
                           in: 0...Double(LuskoMeasureSave.maxPadding))
                    Text("\(savePadding) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                Toggle(isOn: $saveOneX) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.saveOneX)
                        Text(LuskoMeasureStrings.saveOneXDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(LuskoMeasureStrings.savePaddingDetail).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(LuskoMeasureStrings.imageHeader)
            }

            Section {
                Toggle(isOn: $backgroundMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.backgroundToggle)
                        Text(LuskoMeasureStrings.backgroundDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $restoreSession) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoMeasureStrings.restoreToggle)
                        Text(LuskoMeasureStrings.restoreDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if service.backgroundCount > 0 {
                    HStack {
                        Text(LuskoMeasureStrings.backgroundCount(service.backgroundCount))
                        Spacer()
                        Button(LuskoMeasureStrings.clearBackground) { service.clearBackground() }
                    }
                }
            } header: {
                Text(LuskoMeasureStrings.backgroundHeader)
            }

            Section {
                Text(LuskoMeasureStrings.keyHelp).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.mixer)
    }

    private func save(_ shortcut: GlobalShortcut) {
        // Roles Lusko and upstream already know; this hotkey is not one of them.
        if let other = GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) {
            conflict = String(format: L10n.shared.s.shortcutConflictFormat, other.title(L10n.shared.s))
            return
        }
        conflict = nil
        shortcutRaw = shortcut.storageValue
        service.sync()
    }
}
