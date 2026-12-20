// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The two ports the mic half writes through
// (docs/lusko/WPE-CAMERA-MIC.md §4.2, §4.6, §4.7).
//
// `LuskoMicHALPort` is CoreAudio: the input list, the default input, input
// volume, the device's own scalar↔dB taper and the listeners. The live
// adapter is `Live/LuskoMicHAL.swift`; tests use a fake.
//
// `LuskoMuteGate` is the ONLY way a level write reaches the HAL. Upstream's mic
// mute silences a device without a mute switch by setting its volume to 0
// (`MicMuteService.swift:6-14`), so a level write that bypassed the gate would
// unmute the owner mid-call. The live gate is
// `MicMuteService.shared.withUnmutedInput(lifetime:)`; it refuses — writes
// nothing — while muted (T17, M-E18). `MicMuteService` is not in the test
// binary, which is why it is reached through this protocol.

import Foundation

struct LuskoMicDevice: Equatable, Sendable, Identifiable {
    let uid: String
    let name: String
    /// `kAudioDeviceTransportTypeVirtual` (BlackHole-based, Teams, Camo…).
    /// Listed, labelled, never hidden: the owner may have a reason.
    let isVirtual: Bool
    var id: String { uid }
}

enum LuskoMicHALEvent: Equatable, Sendable {
    /// `kAudioHardwarePropertyDevices` changed.
    case devicesChanged
    /// `kAudioHardwarePropertyDefaultInputDevice` changed.
    case defaultInputChanged
    /// The watched device's input `kAudioDevicePropertyVolumeScalar` changed.
    case volumeChanged(uid: String, scalar: Double)
    case wake
}

protocol LuskoMicHALPort: AnyObject {
    /// Input-capable devices, our own virtual devices already removed
    /// (`MicMuteSupport.isOwnDevice`).
    func inputDevices() -> [LuskoMicDevice]
    func defaultInputUID() -> String?
    @discardableResult
    func setDefaultInput(uid: String) -> Bool
    /// The device's input volume, 0…1, or nil when it has none.
    func inputVolume(uid: String) -> Double?
    /// RAW write. Only `LuskoMicLevelHold` calls this, and only inside
    /// `LuskoMuteGate.withUnmutedInput`.
    @discardableResult
    func setInputVolume(uid: String, scalar: Double) -> Bool
    /// The device's own taper, or nil when it publishes none.
    func decibelTransform(uid: String) -> LuskoMicCheckAnalysis.DecibelTransform?
    /// Registers the global listeners (devices, default input) and wake.
    func startListening(_ handler: @escaping (LuskoMicHALEvent) -> Void)
    func stopListening()
    /// Moves the volume listener to `uid` (nil removes it).
    func watchVolume(uid: String?)
}

protocol LuskoMuteGate: AnyObject {
    /// Runs `write` only while the mic is unmuted. Returns whether it ran.
    @discardableResult
    func withUnmutedInput(_ write: () -> Void) -> Bool
}
