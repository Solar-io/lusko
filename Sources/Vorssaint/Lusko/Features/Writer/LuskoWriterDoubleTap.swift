// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 7, decision 1): the double-tap modifier recogniser. Shift+Shift,
// Control+Control, Option+Option and Command+Command can fire a hotkey. PURE and TEST-LINKED: no clock, no event tap. The caller feeds
// it flags changes and key-downs with the time of each event, so a test can run it with any clock.
//
// Rules (a "tap" is one solo press and release of one modifier):
//   * a press counts only when no other modifier and no key was down during it; a key typed while the modifier is held spoils it
//     (Shift+A is typing, not a tap), and a second modifier joining it is a chord;
//   * a press held longer than `maxHold` is a hold (typing capitals), not a tap;
//   * the second tap must PRESS within `window` seconds of the first tap's release; it fires when that second tap is released;
//   * a fire clears the state, so three taps fire once (the third starts a fresh first tap);
//   * a tap of a different modifier, or a key, in between clears the first tap.
//
// Nothing here logs or stores anything.

import Foundation

enum LuskoWriterDoubleTapModifier: String, CaseIterable, Codable, Equatable {
    case shift, control, option, command
}

struct LuskoWriterDoubleTapRecogniser {
    /// The default window (the maintainer's section 7 decision: 300 ms). Tunable through settings.
    static let defaultWindow: TimeInterval = 0.300
    /// The longest a solo press may last and still be a tap. Not in the plan: a typical tap is well under this, and a held Shift
    /// (capitals while typing) is well over it.
    static let defaultMaxHold: TimeInterval = 0.250
    static let windowRange: ClosedRange<TimeInterval> = 0.15...0.60

    let window: TimeInterval
    let maxHold: TimeInterval

    /// Modifiers held right now.
    private var held = Set<LuskoWriterDoubleTapModifier>()
    /// A solo press in progress: the one modifier held alone, and when it went down. Nil once anything else happened.
    private var press: (modifier: LuskoWriterDoubleTapModifier, at: TimeInterval)?
    /// The last completed tap, waiting for a second one.
    private var firstTap: (modifier: LuskoWriterDoubleTapModifier, releasedAt: TimeInterval)?

    init(window: TimeInterval = defaultWindow, maxHold: TimeInterval = defaultMaxHold) {
        self.window = min(max(window, Self.windowRange.lowerBound), Self.windowRange.upperBound)
        self.maxHold = maxHold
    }

    /// A flags-changed event: `down` is the full set of modifiers held after the event. Returns the modifier whose double tap
    /// just completed, if any.
    @discardableResult
    mutating func flagsChanged(down: Set<LuskoWriterDoubleTapModifier>, at time: TimeInterval) -> LuskoWriterDoubleTapModifier? {
        let pressed = down.subtracting(held)
        let released = held.subtracting(down)
        held = down

        // A press while another modifier is already held, or two at once, is a chord: nothing it started can be a tap.
        if !pressed.isEmpty, pressed.count > 1 || !held.subtracting(pressed).isEmpty {
            press = nil
            firstTap = nil
            return nil
        }
        if let only = pressed.first {
            // A new solo press. A waiting tap of another modifier is abandoned.
            if let waiting = firstTap, waiting.modifier != only { firstTap = nil }
            press = (only, time)
            return nil
        }
        guard !released.isEmpty else { return nil }
        // Releasing while another modifier stays down: a chord, not a tap.
        guard down.isEmpty, let started = press, released.contains(started.modifier) else {
            press = nil
            firstTap = nil
            return nil
        }
        press = nil
        // A hold never counts, and it also spoils any tap waiting for a partner.
        guard time - started.at <= maxHold else {
            firstTap = nil
            return nil
        }
        if let waiting = firstTap, waiting.modifier == started.modifier, started.at - waiting.releasedAt <= window,
           started.at >= waiting.releasedAt {
            firstTap = nil
            return started.modifier
        }
        firstTap = (started.modifier, time)
        return nil
    }

    /// A key went down (any key that is not a modifier). It spoils a press in progress and any waiting tap.
    mutating func keyDown() {
        press = nil
        firstTap = nil
    }
}
