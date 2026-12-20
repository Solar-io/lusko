// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. "An app started the camera" (docs/lusko/WPE-CAMERA-MIC.md §4.4).
//
// APP-ONLY. A CoreMediaIO `kCMIODevicePropertyDeviceIsRunningSomewhere`
// listener on each BOUND camera's CMIO device, firing on 0 → 1. Some UVC
// cameras reset processing-unit values when a stream starts, and that is
// invisible to the USB and wake triggers. Live phase L4 records whether this
// camera needs it (the log says `verified` after `attempts=1` with nothing
// drifted, or that it corrected a drift).
//
// The CMIO device is found through `AVCaptureDevice`: its `modelID` carries the
// USB ids (`LuskoCameraIdentity.usbIDs(fromModelID:)`), and its `uniqueID`
// equals the CMIO device's `kCMIODevicePropertyDeviceUID`. Only cameras the
// USB watcher reported are listened to; at rest a listener costs nothing.

import AVFoundation
import CoreMediaIO
import Foundation

final class LuskoCMIOStreamWatcher: LuskoCameraEventSource {
    private struct Listener {
        let identity: LuskoCameraIdentity
        let block: CMIOObjectPropertyListenerBlock
        var running: Bool
    }

    private var handler: ((LuskoCameraEvent) -> Void)?
    private var listeners: [CMIOObjectID: Listener] = [:]

    var registrationCount: Int { listeners.count }

    func start(_ handler: @escaping (LuskoCameraEvent) -> Void) {
        self.handler = handler
    }

    func stop() {
        for id in Array(listeners.keys) { remove(id) }
        handler = nil
    }

    func watch(_ cameras: Set<LuskoCameraIdentity>) {
        guard handler != nil else { return }
        var wanted: [CMIOObjectID: LuskoCameraIdentity] = [:]
        if !cameras.isEmpty {
            let uids = Self.cmioDevicesByUID()
            let devices = Self.captureDevices()
            let described = devices.map { device in
                "\(device.localizedName)|\(device.modelID)|\(device.uniqueID)|cmio=\(uids[device.uniqueID].map(String.init) ?? "none")"
            }
            LuskoCameraMicLive.log("cmio watch cameras=\(cameras.map(\.key).sorted()) "
                + "cmio-devices=\(uids.count) capture-devices=\(described)")
            for device in devices {
                guard let ids = LuskoCameraIdentity.usbIDs(fromModelID: device.modelID),
                      let identity = cameras.first(where: { $0.vendorID == ids.vendor && $0.productID == ids.product }),
                      let cmio = uids[device.uniqueID] else { continue }
                wanted[cmio] = identity
            }
        }
        for id in listeners.keys where wanted[id] == nil { remove(id) }
        for (id, identity) in wanted where listeners[id] == nil { add(id, identity) }
        LuskoCameraMicLive.log("cmio listeners=\(listeners.count)")
    }

    // MARK: Listeners

    private static var runningAddress: CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private func add(_ id: CMIOObjectID, _ identity: LuskoCameraIdentity) {
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.changed(id)
        }
        var address = Self.runningAddress
        guard CMIOObjectAddPropertyListenerBlock(id, &address, DispatchQueue.main, block) == noErr else { return }
        listeners[id] = Listener(identity: identity, block: block, running: Self.isRunning(id))
    }

    private func remove(_ id: CMIOObjectID) {
        guard let listener = listeners.removeValue(forKey: id) else { return }
        var address = Self.runningAddress
        CMIOObjectRemovePropertyListenerBlock(id, &address, DispatchQueue.main, listener.block)
    }

    private func changed(_ id: CMIOObjectID) {
        guard var listener = listeners[id] else { return }
        let running = Self.isRunning(id)
        let started = running && !listener.running
        LuskoCameraMicLive.log("cmio device=\(id) running=\(running) was=\(listener.running)")
        listener.running = running
        listeners[id] = listener
        if started { handler?(.streamStarted(listener.identity)) }
    }

    // MARK: CoreMediaIO reads

    static func isRunning(_ id: CMIOObjectID) -> Bool {
        var address = runningAddress
        var value: UInt32 = 0
        var used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value)
        return status == noErr && value != 0
    }

    static func captureDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video,
                                         position: .unspecified).devices
    }

    /// Every CMIO device, keyed by its UID (= `AVCaptureDevice.uniqueID`).
    static func cmioDevicesByUID() -> [String: CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [:] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [:] }
        var out: [String: CMIOObjectID] = [:]
        for id in ids {
            var uidAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var uid: Unmanaged<CFString>?
            var uidUsed: UInt32 = 0
            let status = CMIOObjectGetPropertyData(id, &uidAddress, 0, nil,
                                                   UInt32(MemoryLayout<Unmanaged<CFString>?>.size),
                                                   &uidUsed, &uid)
            if status == noErr, let value = uid?.takeRetainedValue() {
                out[value as String] = id
            }
        }
        return out
    }
}
