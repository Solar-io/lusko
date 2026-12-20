// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Reads the system default output device through CoreAudio and the AVPlayer's own state, and
// fills the snapshot the "Audio status" readout formats. APP-ONLY (Live/ is not in the test build).
// Read-only: nothing here writes a device property.

import AVFoundation
import CoreAudio
import Foundation

enum LuskoPlayerAudioProbe {
    @MainActor
    static func snapshot(of player: AVPlayer, streamURL: URL?) -> LuskoPlayerAudioSnapshot {
        LuskoPlayerAudioSnapshot(player: playerState(player), device: defaultOutputDevice(),
                                 streamURL: streamURL?.absoluteString)
    }

    // MARK: - AVPlayer

    @MainActor
    static func playerState(_ player: AVPlayer) -> LuskoPlayerAudioPlayerState {
        let control: String
        switch player.timeControlStatus {
        case .playing: control = "playing"
        case .paused: control = "paused"
        case .waitingToPlayAtSpecifiedRate: control = "waiting"
        @unknown default: control = "unknown"
        }
        let status: String
        switch player.currentItem?.status {
        case nil: status = "none"
        case .some(.unknown): status = "unknown"
        case .some(.readyToPlay): status = "readyToPlay"
        case .some(.failed): status = "failed"
        @unknown default: status = "unknown"
        }
        return LuskoPlayerAudioPlayerState(
            timeControl: control, rate: player.rate, volume: player.volume, isMuted: player.isMuted,
            itemStatus: status, itemError: player.currentItem?.error?.localizedDescription,
            waitingReason: player.reasonForWaitingToPlay?.rawValue)
    }

    // MARK: - CoreAudio

    static func defaultOutputDevice() -> LuskoPlayerAudioDeviceState? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr, device != kAudioObjectUnknown else {
            return nil
        }
        return LuskoPlayerAudioDeviceState(
            name: string(device, kAudioObjectPropertyName),
            uid: string(device, kAudioDevicePropertyDeviceUID),
            volume: volume(of: device),
            mute: mute(of: device),
            isAlive: flag(device, kAudioDevicePropertyDeviceIsAlive),
            isRunning: flag(device, kAudioDevicePropertyDeviceIsRunningSomewhere))
    }

    private static func outputAddress(_ selector: AudioObjectPropertySelector,
                                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput,
                                      element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = outputAddress(selector, scope: kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool? {
        var address = outputAddress(selector, scope: kAudioObjectPropertyScopeGlobal)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    /// The virtual main volume covers devices that expose only per-channel controls. A device with
    /// none of the three (HDMI and TV outputs usually) has no volume of its own.
    private static func volume(of device: AudioObjectID) -> LuskoPlayerAudioDeviceState.Volume {
        let candidates: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
        ]
        var sawControl = false
        for (selector, element) in candidates {
            var address = outputAddress(selector, element: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            sawControl = true
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr {
                return .scalar(value)
            }
        }
        return sawControl ? .unreadable : .noControl
    }

    private static func mute(of device: AudioObjectID) -> LuskoPlayerAudioDeviceState.Mute {
        for element in [kAudioObjectPropertyElementMain, 1] as [AudioObjectPropertyElement] {
            var address = outputAddress(kAudioDevicePropertyMute, element: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr {
                return value != 0 ? .muted : .unmuted
            }
        }
        return .noControl
    }
}
