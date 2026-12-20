// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The port every camera write goes through
// (docs/lusko/WPE-CAMERA-MIC.md §4.2, §5.1).
//
// A conformer supplies ONE primitive — send a setup packet, get bytes back —
// plus the addressing it learned from the camera's descriptor. Everything typed
// (get/set/range/info) is built on that primitive here, in test-linked code, so
// the IOKit adapter (`Live/LuskoUVCIOKitTransport.swift`) and the fakes the
// coordinator tests use share the same encode/decode path, and neither can
// quietly turn a failed read into a 0.

import Foundation

protocol LuskoUVCTransport: AnyObject {
    /// The VideoControl interface's `bInterfaceNumber` (the low byte of wIndex).
    var interfaceNumber: UInt8 { get }

    /// The camera terminal / processing unit id from the descriptor, or nil
    /// when the camera has none.
    func entityID(_ unit: LuskoUVCUnitKind) -> UInt8?

    /// Sends one class-specific control request on the default pipe.
    ///
    /// For a GET, returns exactly the bytes the device sent (which may be FEWER
    /// than `packet.wLength`; the typed layer below treats that as an error).
    /// For SET_CUR, `payload` is the data stage and the return value is empty.
    /// Throws `LuskoUVCError.transport` when IOKit refuses.
    func perform(_ packet: LuskoUVCSetupPacket, payload: [UInt8]?) throws -> [UInt8]

    /// The names of the controls this camera supports (catalog ∩ advertised,
    /// `LuskoUVCVideoControlInfo.supportedControlNames`), or nil when the
    /// conformer has no descriptor to say. Nil means "assume the catalog".
    var supportedControlNames: Set<String>? { get }
}

/// What GET_MIN / GET_MAX / GET_RES / GET_DEF report for a control.
struct LuskoUVCControlRange: Equatable, Sendable {
    let minimum: LuskoUVCValue
    let maximum: LuskoUVCValue
    let resolution: LuskoUVCValue
    let defaultValue: LuskoUVCValue
}

extension LuskoUVCTransport {
    var supportedControlNames: Set<String>? { nil }

    /// The packet for `code` on `control`, addressed with this camera's ids.
    func packet(_ code: LuskoUVCRequestCode, _ control: LuskoUVCControl,
                length: Int) throws -> LuskoUVCSetupPacket {
        guard let entity = entityID(control.unit) else {
            throw LuskoUVCError.entityMissing(control.unit)
        }
        return LuskoUVCSetupPacket(request: code, selector: control.selector,
                                   entityID: entity, interfaceNumber: interfaceNumber,
                                   length: length)
    }

    /// GET_CUR (or another GET_*) decoded through the control's layout. A
    /// short read throws `wrongLength`.
    func get(_ control: LuskoUVCControl,
             _ code: LuskoUVCRequestCode = .getCur) throws -> LuskoUVCValue {
        guard !code.isWrite else { throw LuskoUVCError.unsupported("\(code.name) is not a read") }
        let bytes = try perform(packet(code, control, length: control.layout.byteCount),
                                payload: nil)
        return try LuskoUVCCodec.decode(bytes, layout: control.layout)
    }

    /// SET_CUR. Encoding refuses a value that does not fit before anything is
    /// sent. A successful SET is NOT a verified one; callers read back.
    func set(_ control: LuskoUVCControl, _ value: LuskoUVCValue) throws {
        let bytes = try LuskoUVCCodec.encode(value, layout: control.layout)
        _ = try perform(packet(.setCur, control, length: bytes.count), payload: bytes)
    }

    func range(_ control: LuskoUVCControl) throws -> LuskoUVCControlRange {
        LuskoUVCControlRange(minimum: try get(control, .getMin),
                             maximum: try get(control, .getMax),
                             resolution: try get(control, .getRes),
                             defaultValue: try get(control, .getDef))
    }

    /// `range(_:)` for a control that has one; nil — and NOTHING SENT — for an
    /// auto or boolean/bitmap control (`LuskoUVCControl.hasNumericRange`).
    /// Range lookup is optional by design: the plan clamps only what it can.
    func rangeIfNumeric(_ control: LuskoUVCControl) throws -> LuskoUVCControlRange? {
        guard control.hasNumericRange else { return nil }
        return try range(control)
    }

    /// GET_INFO's one-byte capability bitmap (UVC 1.1 §4.1.2: D0 GET
    /// supported, D1 SET supported, D2 disabled due to automatic mode, …).
    func info(_ control: LuskoUVCControl) throws -> UInt8 {
        let bytes = try perform(packet(.getInfo, control, length: 1), payload: nil)
        guard bytes.count == 1 else {
            throw LuskoUVCError.wrongLength(expected: 1, got: bytes.count)
        }
        return bytes[0]
    }
}
