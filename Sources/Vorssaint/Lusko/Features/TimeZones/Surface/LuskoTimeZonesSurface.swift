// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: where its views meet the app. APP-ONLY. The settings page and the panel take the live model here, and the
// shortcut's recorder, which needs the app's event taps, is added to the page.

import SwiftUI

extension LuskoTimeZonesFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoTimeZonesSettingsPage(model: LuskoTimeZonesService.shared.model,
                                           openPanel: { LuskoTimeZonesPanelController.shared.toggle() }) { LuskoTimeZonesShortcutSection() }
            // The menu bar may be showing no time, and then nothing has kept the page's clock going.
            .onAppear { LuskoTimeZonesService.shared.refresh() })
    }
}

/// Its menu bar icon opens the panel itself (`LuskoTimeZonesPanelController`), so this body is only for a place that
/// asks for a section by its id.
extension LuskoTimeZonesFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoTimeZonesPanel(
            model: LuskoTimeZonesService.shared.model,
            copy: { done in LuskoTimeZonesService.shared.copyTimes(then: done) },
            openSettings: { _ = LuskoNavRoute.openPage(forItemID: LuskoTimeZonesFeature.id) }))
    }
}

/// The shortcut that opens the clocks from any app. Off until it is turned on.
private struct LuskoTimeZonesShortcutSection: View {
    @ObservedObject private var service = LuskoTimeZonesService.shared
    @AppStorage(LuskoTimeZonesDefaults.hotkeyEnabledKey) private var isOn = false
    @AppStorage(LuskoTimeZonesDefaults.hotkeyShortcutKey) private var stored = LuskoTimeZonesDefaults.defaultHotkey.storageValue
    @State private var problem: String?

    private let words = LuskoTimeZonesStrings.current

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.shortcutToggle).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink)
                    Text(words.shortcutDetail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                }
            }
            if isOn {
                HStack(spacing: 8) {
                    if let problem = problem ?? (service.shortcutTaken ? words.shortcutTaken : nil) {
                        Text(problem).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.bad)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    ShortcutRecorderButton(
                        shortcut: GlobalShortcut(storageValue: stored) ?? LuskoTimeZonesDefaults.defaultHotkey,
                        isEnabled: isOn,
                        waitingTitle: L10n.shared.s.shortcutPressKeys,
                        allowsModifierKey: false,
                        invalidAction: { problem = L10n.shared.s.shortcutInvalid },
                        captureAction: save)
                        .frame(width: 140)
                    Button(words.shortcutReset) { save(LuskoTimeZonesDefaults.defaultHotkey) }
                        .disabled(stored == LuskoTimeZonesDefaults.defaultHotkey.storageValue)
                }
            }
        } header: {
            Text(words.shortcutHeader)
        }
        .onChange(of: isOn) { service.sync() }
        .onChange(of: stored) { service.sync() }
    }

    private func save(_ shortcut: GlobalShortcut) {
        let holder = LuskoShortcutOwners.holder(of: shortcut)
        guard GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) == nil,
              holder == nil || holder == LuskoTimeZonesDefaults.shortcutOwnerTitle else {
            problem = words.shortcutConflict
            return
        }
        problem = nil
        stored = shortcut.storageValue
    }
}
