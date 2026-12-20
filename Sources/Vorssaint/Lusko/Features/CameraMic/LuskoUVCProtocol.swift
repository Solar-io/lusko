// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The USB Video Class wire format, with no I/O in it
// (docs/lusko/WPE-CAMERA-MIC.md §2, §5.1).
//
// Everything here is pure so the test binary can pin it byte for byte (T1, T2).
// The IOKit half that actually sends these packets is
// `Live/LuskoUVCIOKitTransport.swift`, which is app-only.
//
// References: USB Device Class Definition for Video Devices 1.1, §4.2 (request
// layout), Table A-8 (request codes), Tables A-12 / A-13 (CT / PU selectors).
// The type spellings (U1, S2, B, M1 …) are uvc-util's (jtfrey/uvc-util@8110da70,
// MIT), so a value can be copied straight between `uvc-util` output and our
// config file.
//
// ONE RULE MATTERS MORE THAN THE REST: nothing in this file turns a failure into
// a number. A decode of the wrong number of bytes THROWS; it never returns 0.
// Auto white balance OFF is the value 0, so an API that answered "0" on error
// would report "auto-WB is off, verified" for a camera sitting in auto
// (§2, reason 2). That is the defect this layer exists not to have.

import Foundation

// MARK: - Request codes (UVC 1.1 Table A-8)

enum LuskoUVCRequestCode: UInt8, CaseIterable, Sendable {
    case setCur = 0x01
    case getCur = 0x81
    case getMin = 0x82
    case getMax = 0x83
    case getRes = 0x84
    case getLen = 0x85
    case getInfo = 0x86
    case getDef = 0x87

    /// Host-to-device. Only SET_CUR writes; every GET_* reads.
    var isWrite: Bool { self == .setCur }

    /// The spelling uvc-util and the UVC spec use, for logs and the dump tool.
    var name: String {
        switch self {
        case .setCur: return "SET_CUR"
        case .getCur: return "GET_CUR"
        case .getMin: return "GET_MIN"
        case .getMax: return "GET_MAX"
        case .getRes: return "GET_RES"
        case .getLen: return "GET_LEN"
        case .getInfo: return "GET_INFO"
        case .getDef: return "GET_DEF"
        }
    }
}

// MARK: - Units

/// Which VideoControl entity a control lives on. Its numeric id differs per
/// camera and comes from the descriptor walk, never from a constant.
enum LuskoUVCUnitKind: String, Sendable {
    case cameraTerminal = "CT"
    case processingUnit = "PU"
}

// MARK: - The setup packet (UVC 1.1 §4.2.1)

/// The eight-byte control-transfer setup for one class-specific request.
///
/// * `bmRequestType` — 0x21 for SET (host-to-device | class | interface),
///   0xA1 for GET (device-to-host | class | interface).
/// * `wValue` — control selector in the HIGH byte, low byte 0.
/// * `wIndex` — entity (unit or terminal) id in the HIGH byte, VideoControl
///   interface number in the LOW byte. Swapping those two bytes still produces a
///   well-formed request; it just addresses the wrong thing (mutation M-E1).
struct LuskoUVCSetupPacket: Equatable, Sendable {
    let bmRequestType: UInt8
    let bRequest: UInt8
    let wValue: UInt16
    let wIndex: UInt16
    let wLength: UInt16

    static let requestTypeSet: UInt8 = 0x21
    static let requestTypeGet: UInt8 = 0xA1

    init(request: LuskoUVCRequestCode,
         selector: UInt8,
         entityID: UInt8,
         interfaceNumber: UInt8,
         length: Int) {
        bmRequestType = request.isWrite ? Self.requestTypeSet : Self.requestTypeGet
        bRequest = request.rawValue
        wValue = UInt16(selector) << 8
        wIndex = (UInt16(entityID) << 8) | UInt16(interfaceNumber)
        wLength = UInt16(clamping: length)
    }
}

// MARK: - Value layouts

/// One primitive field of a control's payload, as uvc-util spells it.
enum LuskoUVCFieldType: String, Sendable {
    case u1 = "U1", s1 = "S1"
    case u2 = "U2", s2 = "S2"
    case u4 = "U4", s4 = "S4"
    /// Boolean, one byte. 0 = false, anything else = true on read; we write 0/1.
    case boolean = "B"
    /// One-byte bitmap (e.g. auto-exposure mode: 1 manual, 2 auto,
    /// 4 shutter priority, 8 aperture priority).
    case bitmap1 = "M1"

    var byteCount: Int {
        switch self {
        case .u1, .s1, .boolean, .bitmap1: return 1
        case .u2, .s2: return 2
        case .u4, .s4: return 4
        }
    }

    var isSigned: Bool {
        switch self {
        case .s1, .s2, .s4: return true
        default: return false
        }
    }

    /// The range a component of this type can hold on the wire.
    var representableRange: ClosedRange<Int> {
        switch self {
        case .u1, .bitmap1: return 0...Int(UInt8.max)
        case .boolean: return 0...1
        case .s1: return Int(Int8.min)...Int(Int8.max)
        case .u2: return 0...Int(UInt16.max)
        case .s2: return Int(Int16.min)...Int(Int16.max)
        case .u4: return 0...Int(UInt32.max)
        case .s4: return Int(Int32.min)...Int(Int32.max)
        }
    }
}

/// A control's payload: one or more named little-endian fields in order.
struct LuskoUVCLayout: Equatable, Sendable {
    struct Field: Equatable, Sendable {
        let name: String
        let type: LuskoUVCFieldType
    }

    let fields: [Field]

    static func single(_ type: LuskoUVCFieldType) -> LuskoUVCLayout {
        LuskoUVCLayout(fields: [Field(name: "value", type: type)])
    }

    var byteCount: Int { fields.reduce(0) { $0 + $1.type.byteCount } }

    /// uvc-util's own spelling: `{U2}`, `{S4 pan; S4 tilt}`.
    var typeDescription: String {
        if fields.count == 1 { return "{\(fields[0].type.rawValue)}" }
        return "{" + fields.map { "\($0.type.rawValue) \($0.name)" }
            .joined(separator: "; ") + "}"
    }
}

/// A decoded control value: one integer per layout field, in layout order.
/// A single-value control has exactly one component.
struct LuskoUVCValue: Equatable, Hashable, Sendable, CustomStringConvertible {
    var components: [Int]

    init(_ components: [Int]) { self.components = components }
    init(_ scalar: Int) { self.components = [scalar] }

    /// The value of a single-component control, or nil for a multi-field one.
    var scalar: Int? { components.count == 1 ? components[0] : nil }

    var description: String {
        components.count == 1 ? "\(components[0])"
            : "{" + components.map(String.init).joined(separator: ", ") + "}"
    }
}

// MARK: - Errors

enum LuskoUVCError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The payload had the wrong number of bytes for the layout. This is what a
    /// short or failed read becomes — never a zero.
    case wrongLength(expected: Int, got: Int)
    /// The value has a different number of components than the layout.
    case componentCount(expected: Int, got: Int)
    /// A component does not fit its wire type.
    case outOfRange(field: String, type: LuskoUVCFieldType, value: Int)
    /// No catalog entry has this name.
    case unknownControl(String)
    /// The camera does not implement this control (descriptor bit clear or
    /// GET_INFO said so).
    case unsupported(String)
    /// No matching camera, or no VideoControl interface on it.
    case deviceNotFound(String)
    /// The descriptor did not yield the entity this control lives on.
    case entityMissing(LuskoUVCUnitKind)
    /// IOKit refused. `code` is the raw `kern_return_t` / `IOReturn`.
    case transport(operation: String, code: Int32)

    var description: String {
        switch self {
        case let .wrongLength(expected, got):
            return "expected \(expected) byte(s), got \(got)"
        case let .componentCount(expected, got):
            return "expected \(expected) component(s), got \(got)"
        case let .outOfRange(field, type, value):
            return "\(value) does not fit \(field) (\(type.rawValue))"
        case let .unknownControl(name):
            return "no UVC control named \"\(name)\""
        case let .unsupported(name):
            return "the camera does not implement \"\(name)\""
        case let .deviceNotFound(detail):
            return "camera not found: \(detail)"
        case let .entityMissing(kind):
            return "the camera's descriptor has no \(kind.rawValue)"
        case let .transport(operation, code):
            return "\(operation) failed: IOReturn 0x\(String(UInt32(bitPattern: code), radix: 16))"
        }
    }
}

// MARK: - Little-endian codec

enum LuskoUVCCodec {
    /// Encodes `value` into exactly `layout.byteCount` bytes, little-endian.
    /// Throws rather than truncating: a value that does not fit is a bug in the
    /// caller (or a bad preset), and a silently wrapped write is the worst way
    /// to find out.
    static func encode(_ value: LuskoUVCValue, layout: LuskoUVCLayout) throws -> [UInt8] {
        guard value.components.count == layout.fields.count else {
            throw LuskoUVCError.componentCount(expected: layout.fields.count,
                                               got: value.components.count)
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(layout.byteCount)
        for (field, component) in zip(layout.fields, value.components) {
            guard field.type.representableRange.contains(component) else {
                throw LuskoUVCError.outOfRange(field: field.name, type: field.type,
                                               value: component)
            }
            // Two's complement for the signed types falls out of the bit
            // pattern; truncating to the field width is safe because the range
            // check above already proved the value fits.
            let pattern = UInt64(bitPattern: Int64(component))
            for index in 0..<field.type.byteCount {
                bytes.append(UInt8(truncatingIfNeeded: pattern >> (8 * UInt64(index))))
            }
        }
        return bytes
    }

    /// Decodes exactly `layout.byteCount` bytes. Any other length throws.
    static func decode(_ bytes: [UInt8], layout: LuskoUVCLayout) throws -> LuskoUVCValue {
        guard bytes.count == layout.byteCount else {
            throw LuskoUVCError.wrongLength(expected: layout.byteCount, got: bytes.count)
        }
        var components: [Int] = []
        var offset = 0
        for field in layout.fields {
            let width = field.type.byteCount
            var raw: UInt64 = 0
            for index in 0..<width {
                raw |= UInt64(bytes[offset + index]) << (8 * UInt64(index))
            }
            offset += width
            components.append(field.type.isSigned
                                ? signExtend(raw, width: width)
                                : Int(raw))
        }
        return LuskoUVCValue(components)
    }

    /// Sign-extends the low `width` bytes of `raw`.
    private static func signExtend(_ raw: UInt64, width: Int) -> Int {
        let shift = UInt64(64 - 8 * width)
        return Int(Int64(bitPattern: raw << shift) >> Int64(shift))
    }

    /// Lower-case space-separated hex, for logs, the dump tool and fixtures.
    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}
