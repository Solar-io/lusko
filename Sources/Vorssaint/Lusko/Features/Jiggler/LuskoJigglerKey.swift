// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The keys the keyboard jiggler can tap. A short, deliberate list rather than any key: each one is harmless to
// press on its own, so the tap never types into a document.
//
// F13 to F20 are the default family: no Mac keyboard has them, no app binds them by default, and macOS ignores
// them, yet the system counts the press as input. F15 is the default (the key other jigglers settle on). Shift,
// Control and Option are modifiers: pressed alone they type nothing, and they are offered for the apps that
// listen for a real keyboard's keys only. A modifier is posted as a flags-changed event, which is how the
// system reports one.

import Foundation

struct LuskoJigglerKey: Equatable, Identifiable {
    /// The macOS virtual key code (Carbon `kVK_*`). Persisted.
    let code: Int
    let name: String
    /// The `CGEventFlags` raw value this key sets while held, or nil for a plain key.
    let modifierFlag: UInt64?

    var id: Int { code }
    var isModifier: Bool { modifierFlag != nil }

    static let choices: [LuskoJigglerKey] = [
        LuskoJigglerKey(code: 105, name: "F13", modifierFlag: nil),
        LuskoJigglerKey(code: 107, name: "F14", modifierFlag: nil),
        LuskoJigglerKey(code: 113, name: "F15", modifierFlag: nil),
        LuskoJigglerKey(code: 106, name: "F16", modifierFlag: nil),
        LuskoJigglerKey(code: 64, name: "F17", modifierFlag: nil),
        LuskoJigglerKey(code: 79, name: "F18", modifierFlag: nil),
        LuskoJigglerKey(code: 80, name: "F19", modifierFlag: nil),
        LuskoJigglerKey(code: 90, name: "F20", modifierFlag: nil),
        LuskoJigglerKey(code: 56, name: "Shift", modifierFlag: 0x0002_0000),
        LuskoJigglerKey(code: 59, name: "Control", modifierFlag: 0x0004_0000),
        LuskoJigglerKey(code: 58, name: "Option", modifierFlag: 0x0008_0000),
    ]

    static let `default` = choices[2]

    /// A stored code that is not one of the choices reads as F15.
    static func resolve(_ stored: Any?) -> LuskoJigglerKey {
        guard let code = stored as? Int, let key = choices.first(where: { $0.code == code }) else { return .default }
        return key
    }
}
