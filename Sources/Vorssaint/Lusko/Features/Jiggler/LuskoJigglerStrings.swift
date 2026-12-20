// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Jiggler's user-visible strings. English only, like every Lusko module.

import Foundation

enum LuskoJigglerStrings {
    static let title = "Jiggler"
    static let summary = "Keeps your Mac and your chat status awake by nudging the pointer or tapping a harmless key now and then. The mouse and the keyboard each have their own switch and interval."

    static let mouse = "Mouse jiggle"
    static let mouseDetail = "Moves the pointer one pixel and back."
    static let keyboard = "Keyboard jiggle"
    static let keyboardDetail = "Taps one key. It types nothing into a document."
    static let key = "Key"
    static let keyDetail = "F13 to F20 do not exist on a Mac keyboard and do nothing, so they are safe. F15 is the default. Shift, Control and Option type nothing on their own."
    static let interval = "Every"
    static let onlyWhileIdle = "Only while I am idle"
    static let onlyWhileIdleDetail = "Jiggles only after you have not touched the mouse or keyboard for a whole interval, so it never fights you."

    static let needsAccessibility = "Accessibility is off. The jiggler cannot move the pointer or press a key until you allow Lusko in System Settings, Privacy and Security, Accessibility."
    static let grantAccessibility = "Allow Accessibility"
    static let needsAccessibilityShort = "Needs Accessibility"

    static func seconds(_ value: Int) -> String {
        if value < 60 { return "\(value) seconds" }
        let minutes = value / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    // MARK: Command bar

    static func turnOn(_ kind: LuskoJigglerKind) -> String { "Turn on \(kind == .mouse ? "mouse jiggle" : "keyboard jiggle")" }
    static func turnOff(_ kind: LuskoJigglerKind) -> String { "Turn off \(kind == .mouse ? "mouse jiggle" : "keyboard jiggle")" }
}
