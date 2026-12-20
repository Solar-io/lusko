// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 7, decision 1). PURE and TEST-LINKED. What a Strike hotkey IS, how it
// is stored, and whether two of Strike's own bindings collide. Three actions can be bound:
//
//   fix     the existing Manual fix (default Control-Option-Command-V, `mixer.writer.hotkey`)
//   rewrite the Manual rewrite of the selection, else the paragraph, else the whole field (default Control-Option-Command-R)
//   toggle  Strike on or off
//   accept  accept the pending rewrite offer (decision 9; default Option-Tab). Registered ONLY while an offer is pending.
//
// Each binding is a CHORD (a key combination, recorded with the shortcut recorder) or a DOUBLE TAP of one modifier (Shift+Shift,
// Control+Control, Option+Option, Command+Command), or none. Storage: a chord is its `GlobalShortcut.storageValue`; a double tap is
// "double:<modifier>"; none is "". Garbage in storage reads as none, never as a crash.
//
// Conflicts checked here: two of Strike's own actions on the same chord or the same double tap. A chord that another app or upstream
// already uses is caught by `GlobalShortcutRole.conflict` at record time and by the Carbon registration (`registrationFailed`).

import Foundation

enum LuskoWriterHotkeyAction: String, CaseIterable, Equatable {
    case fix, rewrite, toggle, accept
}

enum LuskoWriterHotkeyBinding: Equatable {
    case none
    case chord(GlobalShortcut)
    case doubleTap(LuskoWriterDoubleTapModifier)

    static let doubleTapPrefix = "double:"

    init(storage raw: String?) {
        guard let raw, !raw.isEmpty else { self = .none; return }
        if raw.hasPrefix(Self.doubleTapPrefix) {
            if let modifier = LuskoWriterDoubleTapModifier(rawValue: String(raw.dropFirst(Self.doubleTapPrefix.count))) {
                self = .doubleTap(modifier)
            } else {
                self = .none
            }
            return
        }
        if let shortcut = GlobalShortcut(storageValue: raw) { self = .chord(shortcut) } else { self = .none }
    }

    var storageValue: String {
        switch self {
        case .none: return ""
        case .chord(let shortcut): return shortcut.storageValue
        case .doubleTap(let modifier): return Self.doubleTapPrefix + modifier.rawValue
        }
    }

    /// The Trigger popup's tag for this binding.
    var kindTag: String {
        switch self {
        case .none: return Self.noneTag
        case .chord: return Self.chordTag
        case .doubleTap(let modifier): return Self.doubleTapPrefix + modifier.rawValue
        }
    }

    static let chordTag = "chord"
    static let noneTag = "none"

    /// The Trigger popup, in the order it shows.
    static let kindChoices: [(tag: String, title: String)] = [
        (chordTag, LuskoWriterStrings.hotkeyKindChord),
        (doubleTapPrefix + LuskoWriterDoubleTapModifier.shift.rawValue, LuskoWriterStrings.hotkeyKindDoubleShift),
        (doubleTapPrefix + LuskoWriterDoubleTapModifier.control.rawValue, LuskoWriterStrings.hotkeyKindDoubleControl),
        (doubleTapPrefix + LuskoWriterDoubleTapModifier.option.rawValue, LuskoWriterStrings.hotkeyKindDoubleOption),
        (doubleTapPrefix + LuskoWriterDoubleTapModifier.command.rawValue, LuskoWriterStrings.hotkeyKindDoubleCommand),
        (noneTag, LuskoWriterStrings.hotkeyKindNone),
    ]

    /// What the Keys column shows for a double tap.
    var doubleTapGlyph: String? {
        guard case .doubleTap(let modifier) = self else { return nil }
        switch modifier {
        case .shift: return "\u{21E7} \u{21E7}"
        case .control: return "\u{2303} \u{2303}"
        case .option: return "\u{2325} \u{2325}"
        case .command: return "\u{2318} \u{2318}"
        }
    }
}

/// What choosing a Trigger does. Nothing is stored for `record` or `refused`.
enum LuskoWriterHotkeyKindChange: Equatable {
    case bind(LuskoWriterHotkeyBinding)
    /// "Key combination" with no key to use: the recorder opens and the person presses one.
    case record
    case refused(String)
}

enum LuskoWriterHotkeyConflicts {
    /// The defaults: the existing fix hotkey, the new rewrite hotkey, and no toggle hotkey until the person picks one.
    static func defaults() -> [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding] {
        [.fix: .chord(LuskoWriterDefaults.defaultHotkey),
         .rewrite: .chord(LuskoWriterDefaults.defaultRewriteHotkey),
         .toggle: .none,
         .accept: .chord(LuskoWriterDefaults.defaultAcceptHotkey)]
    }

    /// Pairs of Strike's actions that would fire on the same key. Empty when every binding is distinct (or none).
    static func collisions(_ bindings: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding]) -> [(LuskoWriterHotkeyAction, LuskoWriterHotkeyAction)] {
        let ordered = LuskoWriterHotkeyAction.allCases
        var found: [(LuskoWriterHotkeyAction, LuskoWriterHotkeyAction)] = []
        for (i, a) in ordered.enumerated() {
            for b in ordered[(i + 1)...] {
                guard let x = bindings[a], let y = bindings[b], x != .none, x == y else { continue }
                found.append((a, b))
            }
        }
        return found
    }

    /// The message for the settings page: nil when the binding is fine for `action` given the others.
    static func collisionMessage(for action: LuskoWriterHotkeyAction, in bindings: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding]) -> String? {
        collisions(bindings).first { $0.0 == action || $0.1 == action } == nil ? nil : "Another Strike action already uses this key."
    }

    /// The chord an action starts from. Toggle has none: it ships with no hotkey, so there is no key to hand it.
    static func defaultChord(for action: LuskoWriterHotkeyAction) -> GlobalShortcut? {
        switch action {
        case .fix: return LuskoWriterDefaults.defaultHotkey
        case .rewrite: return LuskoWriterDefaults.defaultRewriteHotkey
        case .accept: return LuskoWriterDefaults.defaultAcceptHotkey
        case .toggle: return nil
        }
    }

    /// What choosing `tag` in the Trigger popup means for `action`. A chord the action already has stays. "Key combination" with no chord
    /// takes the action's own default when that key is free, and otherwise opens the recorder: it is the person's key to choose, and a
    /// default that another action holds must never read as a refusal.
    static func kindChange(tag: String, for action: LuskoWriterHotkeyAction,
                           in bindings: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding]) -> LuskoWriterHotkeyKindChange {
        var next = bindings
        if tag == LuskoWriterHotkeyBinding.chordTag {
            if let current = bindings[action], case .chord = current { return .bind(current) }
            guard let chord = defaultChord(for: action) else { return .record }
            next[action] = .chord(chord)
            return collisionMessage(for: action, in: next) == nil ? .bind(.chord(chord)) : .record
        }
        let wanted = tag == LuskoWriterHotkeyBinding.noneTag ? LuskoWriterHotkeyBinding.none : LuskoWriterHotkeyBinding(storage: tag)
        next[action] = wanted
        if let message = collisionMessage(for: action, in: next) { return .refused(message) }
        return .bind(wanted)
    }

    /// The actions a double tap can run all the time; `accept` joins only while an offer is pending (`LuskoWriterOfferKeyPlan`).
    static let doubleTapActions: [LuskoWriterHotkeyAction] = [.fix, .rewrite, .toggle]

    /// The double-tap window the settings page offers: 150 ms to 600 ms in 50 ms steps.
    static let windowSteps: [TimeInterval] = stride(from: 0.15, through: 0.60, by: 0.05).map { ($0 * 100).rounded() / 100 }
}
