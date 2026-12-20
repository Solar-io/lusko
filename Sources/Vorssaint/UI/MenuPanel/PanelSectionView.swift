// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// LUSKO: the body of `MenuPanelView.section(for:)`, moved out unchanged so the
// panel, the dropdown's drill-in and an own-icon popover all render the very
// same section. Each section self-hides when it has nothing to show, honouring
// its "show in panel" switch.

import SwiftUI

struct PanelSectionView: View {
    let id: PanelSectionID
    var collapsible = true
    /// Non-nil when the section is drawn inside the Dynamic Island.
    var notchSize: CGSize? = nil
    /// Opens the Connected devices detail. The panel navigates; a host with
    /// nowhere to navigate leaves the default and the row does nothing.
    var showConnectedDevices: () -> Void = {}
    /// Starts cleaning mode. The default closes the popover first, as the
    /// panel's own footer does.
    var startCleaning: () -> Void = PanelSectionView.defaultStartCleaning

    @ObservedObject private var panelFocus = MenuPanelFocus.shared
    @AppStorage(DefaultsKey.monitorShowMixer) private var showMixer = true
    @AppStorage(DefaultsKey.monitorShowSystem) private var showSystem = true
    @AppStorage(DefaultsKey.monitorShowNetwork) private var showNetwork = true
    @AppStorage(DefaultsKey.monitorShowDisk) private var showDisk = true
    @AppStorage(DefaultsKey.monitorShowPower) private var showPower = true
    @AppStorage(DefaultsKey.panelShowFanControl) private var showFanControl = true
    @AppStorage(DefaultsKey.panelShowBrightness) private var showBrightness = true
    @AppStorage(DefaultsKey.panelShowWallpaper) private var showWallpaper = true

    static func defaultStartCleaning() {
        appDelegate()?.closePopover()
        CleaningModeManager.shared.activate()
    }

    var body: some View {
        section
    }

    @ViewBuilder
    private var section: some View {
        switch id {
        case .keepAwake: KeepAwakeCard(collapsible: collapsible)
        case .brightness: if showBrightness { BrightnessSection(collapsible: collapsible) }
        case .mixer: if showMixer { mixerOrPrioritySection }
        case .system:
            if showSystem {
                SystemSection(collapsible: collapsible, showConnectedDevices: showConnectedDevices)
            }
        case .network: if showNetwork { NetworkSection(collapsible: collapsible) }
        case .disk: if showDisk { DiskSection(collapsible: collapsible) }
        case .power: if showPower { PowerSection(collapsible: collapsible) }
        case .fanControl:
            // The popover retains its host after closing; detach the curve editor
            // so cooling heartbeats cannot keep laying out an unseen panel.
            if showFanControl, notchSize != nil || panelFocus.popoverIsVisible {
                FanControlSection(collapsible: collapsible)
            }
        case .utilities: UtilitiesSection(collapsible: collapsible, startCleaning: startCleaning)
        case .controls: QuickControlsSection(collapsible: collapsible)
        case .toggles: QuickTogglesSection(collapsible: collapsible)
        case .wallpaper: if showWallpaper { WallpaperSection(collapsible: collapsible) }
        // LUSKO: one arm for every Lusko panel section, present and future.
        default: LuskoRegistry.panelView(sectionID: id.rawValue, collapsible: collapsible)
        }
    }

    /// Shows the full mixer when installed, or the priority lists on their own.
    @ViewBuilder
    private var mixerOrPrioritySection: some View {
        if AppFeature.mixer.isAvailable {
            MixerSection(collapsible: collapsible)
        } else {
            AudioPrioritySection(collapsible: collapsible)
        }
    }
}
