// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Finding the VideoControl block in a USB configuration descriptor and
// reading the entity ids out of it (docs/lusko/WPE-CAMERA-MIC.md §5.1).
//
// Step 3 (spike S1) needed the addressing: the VC interface number, the
// camera-terminal id and the processing-unit id. Step 4 (T3) adds the
// FULL-WIDTH `bmControls` of both entities and the supported-control rule.
//
// THE SUPPORTED-CONTROL RULE (§14, step-4 findings). A control is exposed only
// when it is in `LuskoUVCControlCatalog` AND its bit is set in its entity's
// `bmControls`. The owner's camera advertises camera-terminal bits the catalog
// does not carry (8, 12, 14 and the reserved 15), so "everything advertised"
// would offer controls nobody has a layout for, and "everything catalogued"
// would offer controls a different camera lacks. Advertised bits outside the
// catalog are kept, unexposed, in `advertisedOutsideCatalog` for the dump tool.
//
// References: USB 2.0 §9.6.5 (interface descriptor), UVC 1.1 §3.7.2 (VC
// interface header), §3.7.2.3 (camera terminal), §3.7.2.5 (processing unit).
// Every read is bounds-checked: a malformed descriptor yields an error, never
// an out-of-range index or a guessed id.

import Foundation

struct LuskoUVCVideoControlInfo: Equatable, Sendable {
    /// `bInterfaceNumber` of the VideoControl interface.
    let interfaceNumber: UInt8
    /// `bcdUVC`, e.g. 0x0100 for UVC 1.00.
    let uvcVersion: UInt16
    /// The class-specific VC block: the VC header plus every unit and terminal
    /// descriptor it covers (`wTotalLength` bytes starting at the header).
    let classSpecific: [UInt8]
    let cameraTerminalID: UInt8?
    let processingUnitID: UInt8?
    /// The camera terminal's `bmControls`, all `bControlSize` bytes of it.
    var cameraTerminalControls: [UInt8] = []
    /// The processing unit's `bmControls`, all `bControlSize` bytes of it.
    var processingUnitControls: [UInt8] = []

    /// `bmControls` of `unit`, little-endian: bit n is byte n/8, bit n%8.
    func controlBitmap(_ unit: LuskoUVCUnitKind) -> [UInt8] {
        unit == .cameraTerminal ? cameraTerminalControls : processingUnitControls
    }

    /// Every set bit of `unit`'s `bmControls`, ascending.
    func advertisedBits(_ unit: LuskoUVCUnitKind) -> [Int] {
        LuskoUVCDescriptors.setBits(controlBitmap(unit))
    }

    /// True when `control`'s entity exists and advertises its bit.
    func advertises(_ control: LuskoUVCControl) -> Bool {
        let present = control.unit == .cameraTerminal ? cameraTerminalID != nil
                                                      : processingUnitID != nil
        return present && advertisedBits(control.unit).contains(control.bmControlsBit)
    }

    /// The controls Camera & Mic exposes for this camera: catalog ∩ advertised,
    /// in catalog order.
    var supportedControls: [LuskoUVCControl] {
        LuskoUVCControlCatalog.all.filter(advertises)
    }

    /// `supportedControls` by name, sorted — the form T3 pins.
    var supportedControlNames: [String] { supportedControls.map(\.name).sorted() }

    /// Bits the camera advertises that no catalog control claims. Reported,
    /// never exposed.
    func advertisedOutsideCatalog(_ unit: LuskoUVCUnitKind) -> [Int] {
        let claimed = Set(LuskoUVCControlCatalog.all.filter { $0.unit == unit }.map(\.bmControlsBit))
        return advertisedBits(unit).filter { !claimed.contains($0) }
    }
}

enum LuskoUVCDescriptors {
    static let interfaceDescriptorType: UInt8 = 0x04
    static let csInterfaceType: UInt8 = 0x24
    static let videoClass: UInt8 = 0x0E
    static let videoControlSubclass: UInt8 = 0x01
    static let vcHeaderSubtype: UInt8 = 0x01
    static let vcInputTerminalSubtype: UInt8 = 0x02
    static let vcProcessingUnitSubtype: UInt8 = 0x05
    /// ITT_CAMERA (UVC 1.1 Table B-2).
    static let cameraTerminalType: UInt16 = 0x0201

    enum ParseError: Error, Equatable {
        case noVideoControlInterface
        case noVCHeader
        case truncated(at: Int)
    }

    /// Walks a full configuration descriptor (as `GetConfigurationDescriptorPtr`
    /// returns it) to the first VideoControl interface and its class-specific
    /// block.
    static func videoControl(inConfiguration bytes: [UInt8]) throws -> LuskoUVCVideoControlInfo {
        var offset = 0
        while offset + 2 <= bytes.count {
            let length = Int(bytes[offset])
            guard length >= 2, offset + length <= bytes.count else {
                throw ParseError.truncated(at: offset)
            }
            if bytes[offset + 1] == interfaceDescriptorType, length >= 9,
               bytes[offset + 5] == videoClass, bytes[offset + 6] == videoControlSubclass {
                let interfaceNumber = bytes[offset + 2]
                let header = offset + length
                guard header + 7 <= bytes.count,
                      bytes[header + 1] == csInterfaceType,
                      bytes[header + 2] == vcHeaderSubtype else {
                    throw ParseError.noVCHeader
                }
                let total = Int(bytes[header + 5]) | Int(bytes[header + 6]) << 8
                guard total >= Int(bytes[header]), header + total <= bytes.count else {
                    throw ParseError.truncated(at: header)
                }
                return try parseClassSpecific(Array(bytes[header..<(header + total)]),
                                              interfaceNumber: interfaceNumber)
            }
            offset += length
        }
        throw ParseError.noVideoControlInterface
    }

    /// Parses a class-specific VC block that starts with the VC header.
    static func parseClassSpecific(_ block: [UInt8],
                                   interfaceNumber: UInt8) throws -> LuskoUVCVideoControlInfo {
        guard block.count >= 7, block[1] == csInterfaceType, block[2] == vcHeaderSubtype else {
            throw ParseError.noVCHeader
        }
        let version = UInt16(block[3]) | UInt16(block[4]) << 8
        var cameraTerminal: UInt8?
        var processingUnit: UInt8?
        var cameraControls: [UInt8] = []
        var processingControls: [UInt8] = []
        var offset = 0
        while offset + 3 <= block.count {
            let length = Int(block[offset])
            guard length >= 3, offset + length <= block.count else {
                throw ParseError.truncated(at: offset)
            }
            if block[offset + 1] == csInterfaceType {
                switch block[offset + 2] {
                case vcInputTerminalSubtype where length >= 6:
                    let terminalType = UInt16(block[offset + 4]) | UInt16(block[offset + 5]) << 8
                    if terminalType == cameraTerminalType, cameraTerminal == nil {
                        cameraTerminal = block[offset + 3]
                        // UVC 1.1 §3.7.2.3: bControlSize at 14, bmControls at 15.
                        cameraControls = try bitmap(in: block, descriptor: offset,
                                                    length: length, sizeAt: 14)
                    }
                case vcProcessingUnitSubtype where length >= 4:
                    if processingUnit == nil {
                        processingUnit = block[offset + 3]
                        // UVC 1.1 §3.7.2.5: bControlSize at 7, bmControls at 8.
                        processingControls = try bitmap(in: block, descriptor: offset,
                                                        length: length, sizeAt: 7)
                    }
                default:
                    break
                }
            }
            offset += length
        }
        return LuskoUVCVideoControlInfo(interfaceNumber: interfaceNumber,
                                        uvcVersion: version,
                                        classSpecific: block,
                                        cameraTerminalID: cameraTerminal,
                                        processingUnitID: processingUnit,
                                        cameraTerminalControls: cameraControls,
                                        processingUnitControls: processingControls)
    }

    /// Reads `bControlSize` at `sizeAt` within one descriptor and returns the
    /// `bmControls` bytes that follow it — ALL of them. Reading only the first
    /// byte is CameraController's limitation (§2, reason 3; mutation M-E3).
    /// A size that runs past the descriptor throws.
    static func bitmap(in block: [UInt8], descriptor offset: Int, length: Int,
                       sizeAt: Int) throws -> [UInt8] {
        guard sizeAt < length else { throw ParseError.truncated(at: offset) }
        let size = Int(block[offset + sizeAt])
        let start = offset + sizeAt + 1
        guard sizeAt + 1 + size <= length else { throw ParseError.truncated(at: offset) }
        return Array(block[start..<(start + size)])
    }

    /// Set bit indices of a little-endian bitmap, ascending.
    static func setBits(_ bytes: [UInt8]) -> [Int] {
        var bits: [Int] = []
        for (index, byte) in bytes.enumerated() {
            for bit in 0..<8 where byte & (1 << bit) != 0 {
                bits.append(index * 8 + bit)
            }
        }
        return bits
    }
}
