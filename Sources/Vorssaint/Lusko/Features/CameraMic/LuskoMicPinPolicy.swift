// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Who enforces the pinned mic — never two writers
// (docs/lusko/WPE-CAMERA-MIC.md §4.6). Pure.
//
// The pin is upstream's own `DefaultsKey.preferredInputDevice`, so there is one
// source of truth that upstream's settings backup already covers. Whether
// Camera & Mic WRITES the default input depends on who else is running:
//
//   | input priority on (Audio device priority)  | `.priority` — we write nothing         |
//   | volume mixer installed                     | `.upstream` — AudioInputDeviceManager  |
//   |                                            |   enforces; we only set the key        |
//   | neither                                    | `.mixer` — our own listeners, deciding |
//   |                                            |   through upstream's pure resolver     |
//
// Calling `AudioInputDeviceManager.start()` ourselves is not an option: its
// next `syncWithPreferences` calls `stop()`, which RESTORES the original input
// — a fight (§4.6). Mutation M-E21 (always `.mixer`) is the two-writer bug T20
// exists to catch.

import Foundation

enum LuskoMicPinEnforcer: String, Equatable, Sendable {
    case upstream
    case priority
    case mixer = "mixer"
}

enum LuskoMicPinPolicy {
    static func enforcer(mixerAvailable: Bool, priorityInputActive: Bool) -> LuskoMicPinEnforcer {
        if priorityInputActive { return .priority }
        if mixerAvailable { return .upstream }
        return .mixer
    }

    /// The UID Camera & Mic should switch the default input to, or nil. Only
    /// ever non-nil when we are the enforcer, and only when upstream's
    /// resolver says the preferred device should be applied.
    static func switchTarget(enforcer: LuskoMicPinEnforcer,
                             preferredUID: String?,
                             availableUIDs: Set<String>,
                             currentUID: String?) -> String? {
        guard enforcer == .mixer else { return nil }
        let resolution = MixerRoutingSupport.resolveInputDevice(
            preferredUID: preferredUID,
            availableUIDs: availableUIDs,
            currentUID: currentUID)
        return resolution.shouldApplyPreferred ? resolution.effectiveUID : nil
    }

    /// Our own devices never reach the picker; virtual ones are labelled.
    static func pickerLabel(_ device: LuskoMicDevice) -> String {
        device.isVirtual ? "\(device.name) (\(LuskoCameraMicStrings.Mic.virtualTag))" : device.name
    }

    /// The sentence the page shows under the picker.
    static func ownershipNote(_ enforcer: LuskoMicPinEnforcer) -> String {
        switch enforcer {
        case .priority: return LuskoCameraMicStrings.Mic.ownerPriority
        case .upstream: return LuskoCameraMicStrings.Mic.ownerUpstream
        case .mixer: return LuskoCameraMicStrings.Mic.ownerLusko
        }
    }
}
