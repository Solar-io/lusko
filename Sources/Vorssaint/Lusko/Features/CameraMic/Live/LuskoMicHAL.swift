// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The mic half's CoreAudio adapter (docs/lusko/WPE-CAMERA-MIC.md §4.6,
// §4.7, §5.2), and the mute gate.
//
// APP-ONLY. Implements `LuskoMicHALPort`:
//
//   * the input list — devices with input streams; our own virtual devices
//     removed with upstream's `MicMuteSupport.isOwnDevice(name:)`; transport
//     type `kAudioDeviceTransportTypeVirtual` labelled
//   * default input get/set (`kAudioHardwarePropertyDefaultInputDevice`)
//   * input volume — element selection is upstream's
//     (`AudioInputDeviceManager.swift:634-659`): the main element when it is
//     settable, else every settable channel
//   * the device's own taper: `kAudioDevicePropertyVolumeScalarToDecibels`,
//     `…DecibelsToScalar`, `…VolumeRangeDecibels` (§4.8 level suggestion)
//   * listeners on the system object (devices, default input) and on the
//     pinned device's volume, all delivered on main; plus wake through
//     NSWorkspace. `stopListening` removes every one of them (T7: feature off
//     means 0 HAL listeners).
//
// `LuskoLiveMuteGate` is the only door a level write goes through:
// `MicMuteService.shared.withUnmutedInput(lifetime:)` with the CURRENT
// `inputVolumeAdjustmentLifetime`, which is nil — so nothing is written —
// while upstream's mic mute is on (§4.7, R8, live phase L11).

import AppKit
import CoreAudio
import Foundation

final class LuskoLiveMuteGate: LuskoMuteGate {
    func withUnmutedInput(_ write: () -> Void) -> Bool {
        guard let lifetime = MicMuteService.shared.inputVolumeAdjustmentLifetime else { return false }
        var ran = false
        MicMuteService.shared.withUnmutedInput(lifetime: lifetime) {
            ran = true
            write()
        }
        return ran
    }
}

final class LuskoMicHAL: LuskoMicHALPort {
    private var handler: ((LuskoMicHALEvent) -> Void)?
    private var systemBlocks: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
    private var volumeListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var wakeObservers: [NSObjectProtocol] = []

    /// How many HAL listeners are registered right now (L5/T7 evidence).
    var listenerCount: Int { systemBlocks.count + volumeListeners.count }

    // MARK: Listening

    func startListening(_ handler: @escaping (LuskoMicHALEvent) -> Void) {
        guard systemBlocks.isEmpty else { return }
        self.handler = handler
        for (selector, event) in [(kAudioHardwarePropertyDevices, LuskoMicHALEvent.devicesChanged),
                                  (kAudioHardwarePropertyDefaultInputDevice, .defaultInputChanged)] {
            var address = Self.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.handler?(event) }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                                   DispatchQueue.main, block) == noErr {
                systemBlocks.append((selector, block))
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        wakeObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                queue: .main) { [weak self] _ in self?.handler?(.wake) })
    }

    func stopListening() {
        for (selector, block) in systemBlocks {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                                   DispatchQueue.main, block)
        }
        systemBlocks.removeAll()
        watchVolume(uid: nil)
        let center = NSWorkspace.shared.notificationCenter
        wakeObservers.forEach(center.removeObserver)
        wakeObservers.removeAll()
        handler = nil
    }

    func watchVolume(uid: String?) {
        for (device, address, block) in volumeListeners {
            var copy = address
            AudioObjectRemovePropertyListenerBlock(device, &copy, DispatchQueue.main, block)
        }
        volumeListeners.removeAll()
        guard let uid, let device = Self.deviceID(uid: uid) else { return }
        for element in Self.volumeElements(device, settableOnly: false) {
            var address = Self.address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput,
                                       element: element)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, let scalar = self.inputVolume(uid: uid) else { return }
                self.handler?(.volumeChanged(uid: uid, scalar: scalar))
            }
            if AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, block) == noErr {
                volumeListeners.append((device, address, block))
            }
        }
    }

    // MARK: Devices

    func inputDevices() -> [LuskoMicDevice] {
        Self.allDevices().compactMap { device -> LuskoMicDevice? in
            guard Self.hasInput(device), let uid = Self.string(device, kAudioDevicePropertyDeviceUID),
                  let name = Self.string(device, kAudioObjectPropertyName),
                  !MicMuteSupport.isOwnDevice(name: name) else { return nil }
            let transport: UInt32 = Self.scalar(device, kAudioDevicePropertyTransportType) ?? 0
            return LuskoMicDevice(uid: uid, name: name, isVirtual: transport == kAudioDeviceTransportTypeVirtual)
        }
    }

    func defaultInputUID() -> String? {
        guard let device: AudioObjectID = Self.scalar(AudioObjectID(kAudioObjectSystemObject),
                                                      kAudioHardwarePropertyDefaultInputDevice),
              device != 0 else { return nil }
        return Self.string(device, kAudioDevicePropertyDeviceUID)
    }

    func setDefaultInput(uid: String) -> Bool {
        guard var device = Self.deviceID(uid: uid) else { return false }
        var address = Self.address(kAudioHardwarePropertyDefaultInputDevice)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                          UInt32(MemoryLayout<AudioObjectID>.size), &device) == noErr
    }

    // MARK: Volume

    func inputVolume(uid: String) -> Double? {
        guard let device = Self.deviceID(uid: uid) else { return nil }
        let values = Self.volumeElements(device, settableOnly: false).compactMap { element -> Float32? in
            Self.scalar(device, kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput,
                        element: element)
        }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    func setInputVolume(uid: String, scalar: Double) -> Bool {
        guard let device = Self.deviceID(uid: uid) else { return false }
        let elements = Self.volumeElements(device, settableOnly: true)
        guard !elements.isEmpty else { return false }
        var ok = true
        for element in elements {
            var value = Float32(min(max(scalar, 0), 1))
            var address = Self.address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput,
                                       element: element)
            ok = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size),
                                            &value) == noErr && ok
        }
        return ok
    }

    func decibelTransform(uid: String) -> LuskoMicCheckAnalysis.DecibelTransform? {
        guard let device = Self.deviceID(uid: uid),
              let element = Self.volumeElements(device, settableOnly: false).first else { return nil }
        let transform = Taper(device: device, element: element)
        return transform.decibels(forScalar: 0.5) == nil ? nil : transform
    }

    /// The device's own scalar↔dB mapping on one element.
    struct Taper: LuskoMicCheckAnalysis.DecibelTransform {
        let device: AudioObjectID
        let element: AudioObjectPropertyElement

        private func translate(_ selector: AudioObjectPropertySelector, _ input: Double) -> Double? {
            var value = Float32(input)
            var size = UInt32(MemoryLayout<Float32>.size)
            var address = LuskoMicHAL.address(selector, scope: kAudioObjectPropertyScopeInput, element: element)
            guard AudioObjectHasProperty(device, &address),
                  AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
            return Double(value)
        }

        func decibels(forScalar scalar: Double) -> Double? {
            translate(kAudioDevicePropertyVolumeScalarToDecibels, scalar)
        }

        func scalar(forDecibels decibels: Double) -> Double? {
            translate(kAudioDevicePropertyVolumeDecibelsToScalar, decibels)
        }

        var decibelRange: ClosedRange<Double>? {
            var range = AudioValueRange()
            var size = UInt32(MemoryLayout<AudioValueRange>.size)
            var address = LuskoMicHAL.address(kAudioDevicePropertyVolumeRangeDecibels,
                                              scope: kAudioObjectPropertyScopeInput, element: element)
            guard AudioObjectHasProperty(device, &address),
                  AudioObjectGetPropertyData(device, &address, 0, nil, &size, &range) == noErr,
                  range.mMinimum <= range.mMaximum else { return nil }
            return range.mMinimum...range.mMaximum
        }
    }

    // MARK: HAL helpers

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func scalar<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                          element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> T? {
        var address = address(selector, scope: scope, element: element)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.load(as: T.self)
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() else { return nil }
        return string as String
    }

    static func allDevices() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    static func deviceID(uid: String) -> AudioObjectID? {
        allDevices().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    /// Upstream's element rule: the main element if it has a (settable) input
    /// volume, else every channel that does.
    static func volumeElements(_ device: AudioObjectID, settableOnly: Bool) -> [AudioObjectPropertyElement] {
        func usable(_ element: AudioObjectPropertyElement) -> Bool {
            var address = address(kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeInput,
                                  element: element)
            guard AudioObjectHasProperty(device, &address) else { return false }
            guard settableOnly else { return true }
            var settable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
        }
        if usable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return (1...8).map { AudioObjectPropertyElement($0) }.filter(usable)
    }
}
