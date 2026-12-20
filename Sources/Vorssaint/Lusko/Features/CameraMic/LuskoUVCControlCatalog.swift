// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The UVC controls Camera & Mic reads and writes
// (docs/lusko/WPE-CAMERA-MIC.md §1.1, §5.1).
//
// The control names, selectors and payload layouts are taken from uvc-util's
// `UVCControllerControls` table and its name mapping:
//
//     jtfrey/uvc-util@8110da70, src/UVCController.m:297-336
//     Copyright (c) 2016 Jeffrey Frey. MIT License:
//     Permission is hereby granted, free of charge, to any person obtaining a
//     copy of this software and associated documentation files (the
//     "Software"), to deal in the Software without restriction, including
//     without limitation the rights to use, copy, modify, merge, publish,
//     distribute, sublicense, and/or sell copies of the Software, and to permit
//     persons to whom the Software is furnished to do so, subject to the
//     following conditions: The above copyright notice and this permission
//     notice shall be included in all copies or substantial portions of the
//     Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
//
// Using uvc-util's names is deliberate: they are what the owner measured his
// camera with, so a value copies straight between `uvc-util` and config.json.
//
// The `bmControls` bit index of each control is from UVC 1.1 §3.7.2.3 (camera
// terminal) and §3.7.2.5 (processing unit). Seven of the seventeen sit past the
// first byte, which is exactly what a one-byte parse misses (§2, reason 3).

import Foundation

struct LuskoUVCControl: Equatable, Sendable {
    /// uvc-util's name, e.g. `white-balance-temp`. Persisted in presets.
    let name: String
    let unit: LuskoUVCUnitKind
    /// The control selector (UVC 1.1 Table A-12 for CT, A-13 for PU).
    let selector: UInt8
    let layout: LuskoUVCLayout
    /// Bit index in the entity's `bmControls` that says "implemented".
    let bmControlsBit: Int
    /// For a manual control: the auto control that overrides it.
    let autoControl: String?
    /// For an auto control: the manual control it overrides.
    let manualControl: String?
    /// For an auto control: the value that means "auto OFF". 0 for the boolean
    /// autos; 1 (manual mode) for `auto-exposure-mode`'s bitmap.
    let autoOffValue: Int?

    var isAuto: Bool { manualControl != nil }

    /// Whether GET_MIN / GET_MAX / GET_RES mean anything for this control.
    /// False for the auto controls and any boolean or bitmap payload: on the
    /// owner's camera GET_MIN/GET_MAX of all three autos, and GET_RES of
    /// auto-white-balance-temp, STALL the pipe (0xe000404f, §14), so asking
    /// costs a stalled request and answers nothing.
    var hasNumericRange: Bool {
        !isAuto && layout.fields.allSatisfy { $0.type != .boolean && $0.type != .bitmap1 }
    }

    /// True when `value` switches this auto control ON. Only meaningful when
    /// `isAuto`.
    func isAutoOn(_ value: LuskoUVCValue) -> Bool {
        guard let off = autoOffValue, let scalar = value.scalar else { return false }
        return scalar != off
    }
}

enum LuskoUVCControlCatalog {
    /// The seventeen controls the owner's iContact Camera Pro implements
    /// (§1.1), in the order uvc-util lists its table: camera terminal first,
    /// then processing unit, each by selector.
    static let all: [LuskoUVCControl] = [
        // Camera terminal (UVC 1.1 Table A-12)
        manualOrAuto("auto-exposure-mode", .cameraTerminal, 0x02, .single(.bitmap1), bit: 1,
                     manual: "exposure-time-abs", off: 1),
        manualOrAuto("exposure-time-abs", .cameraTerminal, 0x04, .single(.u4), bit: 3,
                     auto: "auto-exposure-mode"),
        manualOrAuto("focus-abs", .cameraTerminal, 0x06, .single(.u2), bit: 5,
                     auto: "auto-focus"),
        manualOrAuto("auto-focus", .cameraTerminal, 0x08, .single(.boolean), bit: 17,
                     manual: "focus-abs", off: 0),
        plain("zoom-abs", .cameraTerminal, 0x0B, .single(.u2), bit: 9),
        plain("pan-tilt-abs", .cameraTerminal, 0x0D,
              LuskoUVCLayout(fields: [.init(name: "pan", type: .s4),
                                      .init(name: "tilt", type: .s4)]), bit: 11),
        plain("roll-abs", .cameraTerminal, 0x0F, .single(.s2), bit: 13),
        // Processing unit (UVC 1.1 Table A-13)
        plain("backlight-compensation", .processingUnit, 0x01, .single(.u2), bit: 8),
        plain("brightness", .processingUnit, 0x02, .single(.s2), bit: 0),
        plain("contrast", .processingUnit, 0x03, .single(.u2), bit: 1),
        plain("power-line-frequency", .processingUnit, 0x05, .single(.u1), bit: 10),
        plain("hue", .processingUnit, 0x06, .single(.s2), bit: 2),
        plain("saturation", .processingUnit, 0x07, .single(.u2), bit: 3),
        plain("sharpness", .processingUnit, 0x08, .single(.u2), bit: 4),
        plain("gamma", .processingUnit, 0x09, .single(.u2), bit: 5),
        manualOrAuto("white-balance-temp", .processingUnit, 0x0A, .single(.u2), bit: 6,
                     auto: "auto-white-balance-temp"),
        manualOrAuto("auto-white-balance-temp", .processingUnit, 0x0B, .single(.boolean), bit: 12,
                     manual: "white-balance-temp", off: 0),
    ]

    private static let byName: [String: LuskoUVCControl] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    static func control(named name: String) -> LuskoUVCControl? { byName[name] }

    static func require(_ name: String) throws -> LuskoUVCControl {
        guard let control = byName[name] else { throw LuskoUVCError.unknownControl(name) }
        return control
    }

    /// Every name, sorted — the form T3 compares a descriptor parse against.
    static var sortedNames: [String] { all.map(\.name).sorted() }

    // MARK: Builders

    private static func plain(_ name: String, _ unit: LuskoUVCUnitKind, _ selector: UInt8,
                              _ layout: LuskoUVCLayout, bit: Int) -> LuskoUVCControl {
        LuskoUVCControl(name: name, unit: unit, selector: selector, layout: layout,
                        bmControlsBit: bit, autoControl: nil, manualControl: nil,
                        autoOffValue: nil)
    }

    private static func manualOrAuto(_ name: String, _ unit: LuskoUVCUnitKind, _ selector: UInt8,
                                     _ layout: LuskoUVCLayout, bit: Int,
                                     auto: String? = nil, manual: String? = nil,
                                     off: Int? = nil) -> LuskoUVCControl {
        LuskoUVCControl(name: name, unit: unit, selector: selector, layout: layout,
                        bmControlsBit: bit, autoControl: auto, manualControl: manual,
                        autoOffValue: off)
    }
}
