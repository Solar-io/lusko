// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances for the Jiggler: the claims in its descriptor
// made good. APP-ONLY (the test glob does not descend into `Surface/`).

import SwiftUI

extension LuskoJigglerFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoJigglerSettingsPage())
    }
}

/// The menu panel section, and so the quick on/off from the menu bar: both switches, nothing else to open first.
extension LuskoJigglerFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoJigglerPanelSection())
    }
}

/// Accessibility is how macOS lets a process post input events. Said plainly, with the way to fix it.
struct LuskoJigglerAccessibilityNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(LuskoJigglerStrings.needsAccessibility, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button(LuskoJigglerStrings.grantAccessibility) {
                Permissions.shared.requestAccessibility()
                Permissions.shared.openAccessibilitySettings()
            }
            .controlSize(.small)
            .accessibilityIdentifier("jiggler.grantAccessibility")
        }
    }
}

struct LuskoJigglerPanelSection: View {
    @ObservedObject private var service = LuskoJigglerService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(LuskoJigglerDefaults.mouseEnabledKey) private var mouseOn = false
    @AppStorage(LuskoJigglerDefaults.keyEnabledKey) private var keyOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(LuskoJigglerStrings.mouse, isOn: $mouseOn)
                .accessibilityIdentifier("jiggler.panel.mouse")
            Toggle(LuskoJigglerStrings.keyboard, isOn: $keyOn)
                .accessibilityIdentifier("jiggler.panel.key")
            if (mouseOn || keyOn) && !permissions.accessibility {
                LuskoJigglerAccessibilityNotice()
            }
        }
    }
}

struct LuskoJigglerSettingsPage: View {
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(LuskoJigglerDefaults.mouseEnabledKey) private var mouseOn = false
    @AppStorage(LuskoJigglerDefaults.mouseIntervalKey) private var mouseInterval = LuskoJigglerDefaults.defaultInterval
    @AppStorage(LuskoJigglerDefaults.keyEnabledKey) private var keyOn = false
    @AppStorage(LuskoJigglerDefaults.keyIntervalKey) private var keyInterval = LuskoJigglerDefaults.defaultInterval
    @AppStorage(LuskoJigglerDefaults.keyCodeKey) private var keyCode = LuskoJigglerKey.default.code
    @AppStorage(LuskoJigglerDefaults.onlyWhileIdleKey) private var onlyWhileIdle = false

    var body: some View {
        Form {
            Section {
                Text(LuskoJigglerStrings.summary).font(.caption).foregroundStyle(.secondary)
                if (mouseOn || keyOn) && !permissions.accessibility {
                    LuskoJigglerAccessibilityNotice()
                }
            } header: {
                Text(LuskoJigglerStrings.title)
            }
            Section {
                Toggle(isOn: $mouseOn) { labelled(LuskoJigglerStrings.mouse, LuskoJigglerStrings.mouseDetail) }
                    .accessibilityIdentifier("jiggler.settings.mouse")
                intervalPicker($mouseInterval, id: "jiggler.settings.mouseInterval").disabled(!mouseOn)
            }
            Section {
                Toggle(isOn: $keyOn) { labelled(LuskoJigglerStrings.keyboard, LuskoJigglerStrings.keyboardDetail) }
                    .accessibilityIdentifier("jiggler.settings.key")
                Picker(LuskoJigglerStrings.key, selection: $keyCode) {
                    ForEach(LuskoJigglerKey.choices) { Text($0.name).tag($0.code) }
                }
                .accessibilityIdentifier("jiggler.settings.keyCode")
                Text(LuskoJigglerStrings.keyDetail).font(.caption).foregroundStyle(.secondary)
                intervalPicker($keyInterval, id: "jiggler.settings.keyInterval").disabled(!keyOn)
            }
            Section {
                Toggle(isOn: $onlyWhileIdle) {
                    labelled(LuskoJigglerStrings.onlyWhileIdle, LuskoJigglerStrings.onlyWhileIdleDetail)
                }
                .accessibilityIdentifier("jiggler.settings.idleOnly")
            }
        }
        .formStyle(.mixer)
    }

    private func intervalPicker(_ selection: Binding<Int>, id: String) -> some View {
        Picker(LuskoJigglerStrings.interval, selection: selection) {
            ForEach(LuskoJigglerDefaults.intervalChoices, id: \.self) { Text(LuskoJigglerStrings.seconds($0)).tag($0) }
        }
        .accessibilityIdentifier(id)
    }

    private func labelled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}
