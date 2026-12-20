// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. UVC control requests over IOKit (docs/lusko/WPE-CAMERA-MIC.md §2, §5.2).
//
// APP-ONLY (`Live/`): build.sh's test glob does not descend here, so nothing in
// the test binary links IOKit's USB plug-in API.
//
// The path is the one both prior-art projects use, rewritten here rather than
// vendored (§2):
//
//   IOUSBDevice (matched by idVendor/idProduct[/locationID])
//     -> IOCreatePlugInInterfaceForService(device user client)
//     -> QueryInterface(IOUSBDeviceInterface)
//          GetConfigurationDescriptorPtr(0)   -> the VC block, ids, fixture
//          CreateInterfaceIterator(class 14, subclass 1)
//     -> IOCreatePlugInInterfaceForService(interface user client)
//     -> QueryInterface(IOUSBInterfaceInterface)
//          USBInterfaceOpen — success, or kIOReturnExclusiveAccess TOLERATED
//          (uvc-util's rule, UVCController.m:1305-1318: the system's video
//          driver normally holds the interface, and pipe-0 control requests
//          still work through it)
//          ControlRequest(pipe 0, …)
//
// The plug-in UUIDs are C macros Swift does not import, so they are spelled out
// with CFUUIDGetConstantUUIDWithBytes using the bytes from IOUSBLib.h /
// IOCFPlugIn.h (identical to CameraController's Helpers/LibConstants.swift).
//
// Spike S1 (§8) is what proves this works from a Developer ID signed,
// hardened-runtime binary. `Tools/lusko-uvc-dump.swift` drives it.

import Foundation
import IOKit
import IOKit.usb

enum LuskoUVCIOKitUUIDs {
    /// kIOUSBDeviceUserClientTypeID — 9dc7b780-9ec0-11d4-a54f-000a27052861
    static let deviceUserClient = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4,
        0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)!
    /// kIOUSBInterfaceUserClientTypeID — 2d9786c6-9ef3-11d4-ad51-000a27052861
    static let interfaceUserClient = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x2D, 0x97, 0x86, 0xC6, 0x9E, 0xF3, 0x11, 0xD4,
        0xAD, 0x51, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)!
    /// kIOCFPlugInInterfaceID — c244e858-109c-11d4-91d4-0050e4c6426f
    static let plugIn = CFUUIDGetConstantUUIDWithBytes(
        nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
        0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F)!
    /// kIOUSBDeviceInterfaceID — 5c8187d0-9ef3-11d4-8b45-000a27052861
    static let deviceInterface = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x5C, 0x81, 0x87, 0xD0, 0x9E, 0xF3, 0x11, 0xD4,
        0x8B, 0x45, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)!
    /// kIOUSBInterfaceInterfaceID — 73c97ae8-9ef3-11d4-b1d0-000a27052861
    static let interfaceInterface = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x73, 0xC9, 0x7A, 0xE8, 0x9E, 0xF3, 0x11, 0xD4,
        0xB1, 0xD0, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)!
}

/// `iokit_common_err(0x2c5)` — the macro does not import into Swift.
let luskoIOReturnExclusiveAccess = Int32(bitPattern: 0xE000_02C5)

final class LuskoUVCIOKitTransport: LuskoUVCTransport {
    typealias PlugInRef = UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>
    typealias DeviceRef = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>>
    typealias InterfaceRef = UnsafeMutablePointer<UnsafeMutablePointer<IOUSBInterfaceInterface>>

    let vendorID: Int
    let productID: Int
    let locationID: Int?
    let interfaceNumber: UInt8
    /// The whole configuration descriptor (configuration 0), as the device
    /// reported it. The fixture is cut from this.
    let configurationDescriptor: [UInt8]
    let videoControl: LuskoUVCVideoControlInfo

    var supportedControlNames: Set<String>? { Set(videoControl.supportedControlNames) }
    /// What `USBInterfaceOpen` returned: 0 (we opened it and will close it),
    /// `kIOReturnExclusiveAccess` (the system driver holds it; tolerated), or
    /// another code (recorded, requests are still attempted, as CameraController
    /// does on macOS 12+ without opening at all).
    let openResult: Int32

    private let interface: InterfaceRef

    /// Opens the first UVC camera matching `vendorID:productID` (and
    /// `locationID`, when given, to break a tie between identical cameras).
    init(vendorID: Int, productID: Int, locationID: Int? = nil) throws {
        self.vendorID = vendorID
        self.productID = productID

        let service = try Self.findDevice(vendorID: vendorID, productID: productID,
                                          locationID: locationID)
        defer { IOObjectRelease(service.service) }
        self.locationID = service.locationID

        let device: DeviceRef = try Self.queryInterface(
            service: service.service, userClient: LuskoUVCIOKitUUIDs.deviceUserClient,
            interfaceID: LuskoUVCIOKitUUIDs.deviceInterface, what: "device")
        defer { _ = device.pointee.pointee.Release(device) }

        // Configuration descriptor 0 -> the VC block and its ids.
        var configPtr: IOUSBConfigurationDescriptorPtr?
        let configRC = device.pointee.pointee.GetConfigurationDescriptorPtr(device, 0, &configPtr)
        guard configRC == kIOReturnSuccess, let config = configPtr else {
            throw LuskoUVCError.transport(operation: "GetConfigurationDescriptorPtr", code: configRC)
        }
        let total = Int(UInt16(littleEndian: config.pointee.wTotalLength))
        let bytes = Array(UnsafeRawBufferPointer(start: UnsafeRawPointer(config), count: total))
        configurationDescriptor = bytes
        videoControl = try LuskoUVCDescriptors.videoControl(inConfiguration: bytes)

        // The VideoControl interface itself.
        var request = IOUSBFindInterfaceRequest(
            bInterfaceClass: UInt16(LuskoUVCDescriptors.videoClass),
            bInterfaceSubClass: UInt16(LuskoUVCDescriptors.videoControlSubclass),
            bInterfaceProtocol: 0xFFFF,       // kIOUSBFindInterfaceDontCare
            bAlternateSetting: 0xFFFF)
        var iterator: io_iterator_t = 0
        let iterRC = device.pointee.pointee.CreateInterfaceIterator(device, &request, &iterator)
        guard iterRC == kIOReturnSuccess else {
            throw LuskoUVCError.transport(operation: "CreateInterfaceIterator", code: iterRC)
        }
        defer { IOObjectRelease(iterator) }
        let interfaceService = IOIteratorNext(iterator)
        guard interfaceService != 0 else {
            throw LuskoUVCError.deviceNotFound("no VideoControl interface on "
                + String(format: "0x%04x:0x%04x", vendorID, productID))
        }
        defer { IOObjectRelease(interfaceService) }

        let interface: InterfaceRef = try Self.queryInterface(
            service: interfaceService, userClient: LuskoUVCIOKitUUIDs.interfaceUserClient,
            interfaceID: LuskoUVCIOKitUUIDs.interfaceInterface, what: "interface")
        self.interface = interface

        var number: UInt8 = 0
        let numberRC = interface.pointee.pointee.GetInterfaceNumber(interface, &number)
        guard numberRC == kIOReturnSuccess else {
            _ = interface.pointee.pointee.Release(interface)
            throw LuskoUVCError.transport(operation: "GetInterfaceNumber", code: numberRC)
        }
        interfaceNumber = number

        openResult = interface.pointee.pointee.USBInterfaceOpen(interface)
    }

    deinit {
        if openResult == kIOReturnSuccess {
            _ = interface.pointee.pointee.USBInterfaceClose(interface)
        }
        _ = interface.pointee.pointee.Release(interface)
    }

    func entityID(_ unit: LuskoUVCUnitKind) -> UInt8? {
        switch unit {
        case .cameraTerminal: return videoControl.cameraTerminalID
        case .processingUnit: return videoControl.processingUnitID
        }
    }

    func perform(_ packet: LuskoUVCSetupPacket, payload: [UInt8]?) throws -> [UInt8] {
        var buffer = payload ?? [UInt8](repeating: 0, count: Int(packet.wLength))
        var done: UInt32 = 0
        let rc: IOReturn = buffer.withUnsafeMutableBytes { raw in
            var request = IOUSBDevRequest(bmRequestType: packet.bmRequestType,
                                          bRequest: packet.bRequest,
                                          wValue: packet.wValue,
                                          wIndex: packet.wIndex,
                                          wLength: packet.wLength,
                                          pData: raw.baseAddress,
                                          wLenDone: 0)
            let result = interface.pointee.pointee.ControlRequest(interface, 0, &request)
            done = request.wLenDone
            return result
        }
        let name = LuskoUVCRequestCode(rawValue: packet.bRequest)?.name
            ?? String(format: "request 0x%02X", packet.bRequest)
        guard rc == kIOReturnSuccess else {
            throw LuskoUVCError.transport(
                operation: name + String(format: " wValue=0x%04X wIndex=0x%04X",
                                         packet.wValue, packet.wIndex),
                code: rc)
        }
        if payload != nil { return [] }
        return Array(buffer.prefix(Int(min(done, UInt32(buffer.count)))))
    }

    // MARK: IOKit plumbing

    private struct FoundDevice {
        let service: io_service_t
        let locationID: Int?
    }

    private static func findDevice(vendorID: Int, productID: Int,
                                   locationID: Int?) throws -> FoundDevice {
        guard let matching = IOServiceMatching("IOUSBDevice") as NSMutableDictionary? else {
            throw LuskoUVCError.deviceNotFound("IOServiceMatching(IOUSBDevice) returned nil")
        }
        matching["idVendor"] = vendorID
        matching["idProduct"] = productID
        var iterator: io_iterator_t = 0
        let rc = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard rc == kIOReturnSuccess else {
            throw LuskoUVCError.transport(operation: "IOServiceGetMatchingServices", code: rc)
        }
        defer { IOObjectRelease(iterator) }
        while case let candidate = IOIteratorNext(iterator), candidate != 0 {
            let location = IORegistryEntryCreateCFProperty(
                candidate, "locationID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int
            if locationID == nil || location == locationID {
                return FoundDevice(service: candidate, locationID: location)
            }
            IOObjectRelease(candidate)
        }
        throw LuskoUVCError.deviceNotFound(String(format: "0x%04x:0x%04x", vendorID, productID)
            + (locationID.map { String(format: " at location 0x%08x", $0) } ?? ""))
    }

    /// Creates the plug-in for `service`, asks it for `interfaceID`, and
    /// releases the plug-in. The returned COM pointer is owned by the caller.
    private static func queryInterface<T>(service: io_service_t, userClient: CFUUID,
                                          interfaceID: CFUUID,
                                          what: String) throws -> UnsafeMutablePointer<UnsafeMutablePointer<T>> {
        var plugIn: PlugInRef?
        var score: Int32 = 0
        let rc = IOCreatePlugInInterfaceForService(service, userClient, LuskoUVCIOKitUUIDs.plugIn,
                                                   &plugIn, &score)
        guard rc == kIOReturnSuccess, let plugIn, let vtable = plugIn.pointee else {
            throw LuskoUVCError.transport(operation: "IOCreatePlugInInterfaceForService(\(what))",
                                          code: rc)
        }
        defer { _ = vtable.pointee.Release(plugIn) }
        var raw: LPVOID?
        let hr = vtable.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(interfaceID), &raw)
        guard hr == S_OK, let raw else {
            throw LuskoUVCError.transport(operation: "QueryInterface(\(what))", code: hr)
        }
        return raw.assumingMemoryBound(to: UnsafeMutablePointer<T>.self)
    }
}
