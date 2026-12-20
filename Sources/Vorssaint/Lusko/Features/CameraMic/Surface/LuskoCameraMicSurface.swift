// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances — the
// CLAIMS in the descriptor's `settingsPageID` and `panelSectionID` made good.
//
// Same split as `WebPortal/Surface/`: build.sh's test glob
// (`Features/*/*.swift`) does not descend into `Surface/`, and these
// conformances need `Lusko/Bridge`, which the test binary does not link. So the
// claims are checked where they can be — `--config-validate` in the real app.
// Delete either conformance and the unit suite stays green while
// `--config-validate` exits 1 naming "cameraMic" (mutations M-E24, M-E25).
//
// The Settings page is ONE page (§5.3) composed of the camera, Fix my color,
// microphone and mic-check sections. The panel body is
// `LuskoCameraMicPanelView` (owner decision Q5: one "Camera & Mic" section).

import SwiftUI

extension LuskoCameraMicFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoCameraMicSettingsPage())
    }
}

extension LuskoCameraMicFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoCameraMicPanelView())
    }
}

/// The whole Settings page.
struct LuskoCameraMicSettingsPage: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared

    var body: some View {
        // The switch is the page header's (same key, same write); the groups follow.
        LuskoUtilityColumn {
            LuskoCameraSettingsView()
            LuskoFixColorView()
            LuskoMicSettingsView()
            LuskoMicCheckView()
        }
        .onAppear { live.sync() }
        .onDisappear { LuskoMicCapture.shared.stopMeter() }
    }
}

/// The Q6 enable key's switch. Same key and the same write path as upstream's
/// Command Bar row "Turn on/off Camera & Mic" (`toggle.cameraMic`): set the key,
/// then `FeatureRuntime.shared.sync([.cameraMic])`.
struct LuskoCaptureToggle: View {
    let compact: Bool
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @AppStorage(LuskoCameraMicKeys.captureEnabled) private var enabled = false

    var body: some View {
        let binding = Binding(get: { enabled }, set: { live.setCaptureEnabled($0) })
        if compact {
            Toggle(LuskoCameraMicStrings.captureToggle, isOn: binding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11))
        } else {
            Toggle(isOn: binding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCameraMicStrings.captureToggle)
                    Text(LuskoCameraMicStrings.captureToggleDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
        }
    }
}

/// A horizontal level bar, −60…0 dBFS, peak tick.
struct LuskoLevelBar: View {
    let rms: Double
    let peak: Double

    private func fraction(_ db: Double) -> CGFloat { CGFloat(min(max((db + 60) / 60, 0), 1)) }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(LuskoTheme.well)
                RoundedRectangle(cornerRadius: 2)
                    .fill(peak > -1 ? Color.red : rms > -24 ? Color.green : Color.accentColor)
                    .frame(width: geometry.size.width * fraction(rms))
                Rectangle().fill(Color.primary.opacity(0.7))
                    .frame(width: 1.5)
                    .offset(x: geometry.size.width * fraction(peak))
            }
        }
        .frame(height: 6)
    }
}
