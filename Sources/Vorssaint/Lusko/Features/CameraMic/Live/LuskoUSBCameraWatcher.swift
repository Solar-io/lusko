// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. "A UVC camera arrived / went away" (docs/lusko/WPE-CAMERA-MIC.md §4.4).
//
// APP-ONLY. IOKit matching notifications on `IOUSBHostInterface` with
// bInterfaceClass 14 / bInterfaceSubClass 1 — the VideoControl interface — so
// any UVC camera is seen with no vendor list. Same pattern as upstream's
// `MiddleClickService.installHotplugObserver`, including its rule: DRAIN THE
// ITERATOR at registration or the notification never arms. The drain is also
// the launch case: cameras already attached are reported with
// `atRegistration: true`.
//
// Identity comes from the interface (or its parent `IOUSBHostDevice`):
// idVendor, idProduct, USB serial, locationID. A termination is matched by the
// interface's registry entry id captured at arrival, because the parent may be
// gone by then.
//
// At rest this owns one notification port and two iterators: no timer, no
// polling. `stop()` destroys all three (T7, mutation M-E7 / live phase L5).

import Foundation
import IOKit
import IOKit.usb

final class LuskoUSBCameraWatcher: LuskoCameraEventSource {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var handler: ((LuskoCameraEvent) -> Void)?
    private var known: [UInt64: LuskoCameraIdentity] = [:]

    var isRegistered: Bool { port != nil }

    func start(_ handler: @escaping (LuskoCameraEvent) -> Void) {
        guard port == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        self.port = port
        self.handler = handler
        let context = Unmanaged.passUnretained(self).toOpaque()

        for (notification, arrival) in [(kIOFirstMatchNotification, true), (kIOTerminatedNotification, false)] {
            let matching = IOServiceMatching("IOUSBHostInterface") as NSMutableDictionary
            matching["bInterfaceClass"] = LuskoUVCDescriptors.videoClass
            matching["bInterfaceSubClass"] = LuskoUVCDescriptors.videoControlSubclass
            var iterator: io_iterator_t = 0
            let callback: IOServiceMatchingCallback = arrival
                ? { context, iterator in
                    guard let context else { return }
                    Unmanaged<LuskoUSBCameraWatcher>.fromOpaque(context).takeUnretainedValue()
                        .drainArrivals(iterator, atRegistration: false)
                }
                : { context, iterator in
                    guard let context else { return }
                    Unmanaged<LuskoUSBCameraWatcher>.fromOpaque(context).takeUnretainedValue()
                        .drainRemovals(iterator)
                }
            let result = IOServiceAddMatchingNotification(port, notification, matching as CFDictionary,
                                                          callback, context, &iterator)
            guard result == KERN_SUCCESS else {
                if iterator != 0 { IOObjectRelease(iterator) }
                stop()
                return
            }
            iterators.append(iterator)
            // Drain now: arms the notification, and reports what is already here.
            if arrival { drainArrivals(iterator, atRegistration: true) } else { drainRemovals(iterator) }
        }
    }

    func stop() {
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let port { IONotificationPortDestroy(port) }
        port = nil
        handler = nil
        known.removeAll()
    }

    // MARK: Draining

    private func drainArrivals(_ iterator: io_iterator_t, atRegistration: Bool) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let (identity, name) = Self.identity(of: service) else { continue }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            known[entryID] = identity
            handler?(.arrived(identity, name: name, atRegistration: atRegistration))
        }
    }

    private func drainRemovals(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            if let identity = known.removeValue(forKey: entryID) {
                handler?(.removed(identity))
            }
        }
    }

    // MARK: Identity

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The interface's camera identity and a display name, from the interface
    /// and then its parent device.
    static func identity(of interface: io_service_t) -> (LuskoCameraIdentity, String)? {
        var parent: io_registry_entry_t = 0
        let hasParent = IORegistryEntryGetParentEntry(interface, kIOServicePlane, &parent) == KERN_SUCCESS
        defer { if hasParent { IOObjectRelease(parent) } }
        func read(_ key: String) -> Any? {
            property(interface, key) ?? (hasParent ? property(parent, key) : nil)
        }
        guard let vendor = (read("idVendor") as? NSNumber)?.uint16Value,
              let product = (read("idProduct") as? NSNumber)?.uint16Value else { return nil }
        let serial = (hasParent ? property(parent, "USB Serial Number") ?? property(parent, "kUSBSerialNumberString") : nil) as? String
        let location = (read("locationID") as? NSNumber)?.uint32Value
        var name = (hasParent ? property(parent, "USB Product Name") ?? property(parent, "kUSBProductString") : nil) as? String
        if name == nil, hasParent {
            var buffer = [CChar](repeating: 0, count: 128)
            if IORegistryEntryGetName(parent, &buffer) == KERN_SUCCESS {
                name = String(cString: buffer)
            }
        }
        return (LuskoCameraIdentity(vendorID: vendor, productID: product, serial: serial, locationID: location),
                name ?? "UVC Camera")
    }
}
