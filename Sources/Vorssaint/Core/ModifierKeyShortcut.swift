// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// LUSKO: a lone modifier (right Command, left Option, fn...) as a shortcut. PURE and TEST-LINKED: Foundation and Carbon key
// codes only, no event tap and no clock. The monitor in the app feeds it flags-changed events and key presses.
//
// A modifier shortcut is stored as "modifier:<key code>" (for example "modifier:54", right Command). That text is NOT
// understood by `GlobalShortcut(storageValue:)`, so every shortcut field that has not opted in reads it as garbage and falls
// back to its own default; only the callers that ask for `GlobalShortcut(modifierStorageValue:)` see it.

import Carbon.HIToolbox
import Foundation

/// One physical modifier key. Left and right are different keys with different key codes, and the event carries the
/// device-dependent flag bit of each, which is how a release of one is told from the other still being held.
enum ModifierKey: Int64, CaseIterable, Sendable {
    case rightCommand = 54
    case leftCommand = 55
    case leftShift = 56
    case leftOption = 58
    case leftControl = 59
    case rightShift = 60
    case rightOption = 61
    case rightControl = 62
    case function = 63

    /// The device-dependent bit (IOKit NX_DEVICE*KEYMASK) set in an event's flags while this very key is down. Fn has one
    /// bit only (the function flag), because it has no left or right.
    var deviceMask: UInt64 {
        switch self {
        case .leftControl: return 0x0000_0001
        case .leftShift: return 0x0000_0002
        case .rightShift: return 0x0000_0004
        case .leftCommand: return 0x0000_0008
        case .rightCommand: return 0x0000_0010
        case .leftOption: return 0x0000_0020
        case .rightOption: return 0x0000_0040
        case .rightControl: return 0x0000_2000
        case .function: return 0x0080_0000
        }
    }

    /// What it reads as in a shortcut field.
    var label: String {
        switch self {
        case .rightCommand: return "Right ⌘"
        case .leftCommand: return "Left ⌘"
        case .leftShift: return "Left ⇧"
        case .rightShift: return "Right ⇧"
        case .leftOption: return "Left ⌥"
        case .rightOption: return "Right ⌥"
        case .leftControl: return "Left ⌃"
        case .rightControl: return "Right ⌃"
        case .function: return "fn"
        }
    }

    /// Is this very key down according to an event's raw modifier flags.
    func isDown(in rawFlags: UInt64) -> Bool { rawFlags & deviceMask != 0 }
}

extension GlobalShortcut {
    static let modifierStoragePrefix = "modifier:"

    /// A shortcut that is one modifier key on its own. It carries no modifier flags of its own: the key code is the key.
    init(modifierKey: ModifierKey) {
        self.init(keyCode: modifierKey.rawValue, modifiers: [])
    }

    /// Reads either a modifier shortcut ("modifier:54") or an ordinary one. Callers that accept a lone modifier use this;
    /// everyone else keeps `init?(storageValue:)`, which rejects "modifier:...".
    init?(modifierStorageValue value: String) {
        if value.hasPrefix(Self.modifierStoragePrefix) {
            guard let code = Int64(value.dropFirst(Self.modifierStoragePrefix.count)),
                  let key = ModifierKey(rawValue: code) else { return nil }
            self.init(modifierKey: key)
        } else {
            self.init(storageValue: value)
        }
    }

    /// The lone modifier this shortcut is, nil for every ordinary shortcut. An ordinary shortcut never has a modifier
    /// key's code with no modifier flags (such a value is not valid), so this cannot misread a saved chord.
    var modifierKey: ModifierKey? {
        modifiers.isEmpty ? ModifierKey(rawValue: keyCode) : nil
    }

    /// Storage text that round-trips through `init?(modifierStorageValue:)`.
    var modifierAwareStorageValue: String {
        if let key = modifierKey { return Self.modifierStoragePrefix + String(key.rawValue) }
        return storageValue
    }

    /// Display text that also names a lone modifier.
    var modifierAwareDisplayString: String {
        modifierKey?.label ?? displayString
    }
}

/// Recording a lone modifier in a shortcut field: press ONE modifier, let go, and that key is the answer. Any key, a second
/// modifier, or a mouse press in between spoils it (that is a chord being typed, which records as a chord instead).
struct ModifierKeyRecording {
    private var candidate: ModifierKey?
    private var spoiled = false
    private var heldBefore = 0

    /// A key or mouse press arrived: whatever modifier is held is part of a chord.
    mutating func keyPressed() {
        candidate = nil
        spoiled = true
    }

    /// A flags-changed event. Returns the modifier once it has been pressed and released alone.
    mutating func flagsChanged(keyCode: Int64, rawFlags: UInt64) -> ModifierKey? {
        guard ModifierKey(rawValue: keyCode) != nil else { return nil }
        let heldNow = ModifierKey.allCases.filter { $0.isDown(in: rawFlags) }
        defer { heldBefore = heldNow.count }
        if heldNow.isEmpty {
            defer { candidate = nil; spoiled = false }
            return spoiled ? nil : candidate
        }
        if heldBefore == 0, heldNow.count == 1 {
            // A fresh solo press. A plain key typed earlier with nothing held does not spoil it.
            spoiled = false
            candidate = heldNow[0]
        } else if heldNow.count > 1 {
            candidate = nil
            spoiled = true
        }
        return nil
    }
}

/// Turns a lone modifier into press / release for hold-to-talk, and tells a chord from a deliberate hold.
///
///   * a press is only ARMED. It becomes active after `activationDelay` of the key being held alone (`activate()`, driven
///     by the monitor's timer); a key, mouse press or second modifier before that spoils it and nothing ever happens;
///   * once active it behaves like a held hotkey: `.release` when the key comes up. A key, click or second modifier
///     while it is active is a chord that started late: `.cancel`, and the release after it is ignored;
///   * pressed and released before it activated: `.tap` (the caller uses it to stop a toggled recording);
///   * a key already down with another modifier held never arms.
struct ModifierKeyTrigger {
    enum Output: Equatable { case press, release, cancel, tap }
    private enum Phase { case idle, armed, active, spoiled }

    static let activationDelay: TimeInterval = 0.2

    let key: ModifierKey
    private var phase: Phase = .idle

    init(key: ModifierKey) { self.key = key }

    /// True between the press and the activation: the monitor schedules `activate()` while this holds.
    var isArmed: Bool { phase == .armed }

    mutating func flagsChanged(keyCode: Int64, rawFlags: UInt64) -> Output? {
        if keyCode == key.rawValue {
            let others = ModifierKey.allCases.contains { $0 != key && $0.isDown(in: rawFlags) }
            if key.isDown(in: rawFlags) {
                let wasActive = phase == .active   // a release was lost; close it out first
                phase = others ? .spoiled : .armed
                return wasActive ? .release : nil
            }
            let before = phase
            phase = .idle
            switch before {
            case .armed: return .tap
            case .active: return .release
            case .idle, .spoiled: return nil
            }
        }
        // Some other modifier changed while ours is in play.
        return spoil()
    }

    /// A non-modifier key or a mouse button went down.
    mutating func otherInput() -> Output? { spoil() }

    /// The activation delay passed with the key still held alone.
    mutating func activate() -> Output? {
        guard phase == .armed else { return nil }
        phase = .active
        return .press
    }

    private mutating func spoil() -> Output? {
        switch phase {
        case .armed: phase = .spoiled; return nil
        case .active: phase = .spoiled; return .cancel
        case .idle, .spoiled: return nil
        }
    }
}
