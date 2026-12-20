// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A lone modifier (right Command, left Option, fn...) as a shortcut: what is stored and shown, how a shortcut field records
// one, and how the hold-to-talk trigger tells a deliberate hold from a chord. Flags are the real device-dependent bits an
// event carries (HARDCODED: right Command 0x10, left Command 0x8, left Option 0x20, right Option 0x40, left Shift 0x2,
// right Shift 0x4, fn 0x800000), and expected values are literals. What no test here can do: press a real key (see the report).

import Foundation

enum LuskoModifierKeyTests {
    static let caseNames = ["testStorageParsingAndDisplay", "testALoneModifierIsRecordedAndChordsAreNot", "testTheTriggerHoldsAndCancelsChords"]

    // Key codes: right Command 54, left Command 55, left Shift 56, left Option 58, right Shift 60, right Option 61, fn 63.
    static let rCmd: UInt64 = 0x10, lCmd: UInt64 = 0x8, lOpt: UInt64 = 0x20, rOpt: UInt64 = 0x40, lShift: UInt64 = 0x2, fn: UInt64 = 0x80_0000

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoModifierKeyTests"
        suite.run("\(t).testStorageParsingAndDisplay") { storage(suite) }
        suite.run("\(t).testALoneModifierIsRecordedAndChordsAreNot") { recording(suite) }
        suite.run("\(t).testTheTriggerHoldsAndCancelsChords") { trigger(suite) }
        return caseNames.count
    }

    private static func storage(_ suite: TestSuite) {
        let n = "LuskoModifierKeyTests.testStorageParsingAndDisplay"
        let right = GlobalShortcut(modifierStorageValue: "modifier:54")
        suite.expect(right?.modifierKey == .rightCommand && right?.keyCode == 54 && right?.modifiers.isEmpty == true, "\(n): modifier:54 is right Command: \(String(describing: right))")
        suite.expect(right?.modifierAwareDisplayString == "Right ⌘", "\(n): shown as Right ⌘: \(right?.modifierAwareDisplayString ?? "nil")")
        let shown = [("modifier:55", "Left ⌘"), ("modifier:61", "Right ⌥"), ("modifier:58", "Left ⌥"), ("modifier:60", "Right ⇧"),
                     ("modifier:56", "Left ⇧"), ("modifier:59", "Left ⌃"), ("modifier:62", "Right ⌃"), ("modifier:63", "fn")]
        for (raw, label) in shown {
            suite.expect(GlobalShortcut(modifierStorageValue: raw)?.modifierAwareDisplayString == label, "\(n): \(raw) reads \(label)")
        }
        suite.expect(right?.modifierAwareStorageValue == "modifier:54", "\(n): it round-trips as modifier:54")
        suite.expect(GlobalShortcut(modifierStorageValue: "modifier:54") != GlobalShortcut(modifierStorageValue: "modifier:61"), "\(n): left and right are different shortcuts")
        // Saved chords keep loading and keep their text.
        let saved = GlobalShortcut(modifierStorageValue: "control+option:2")
        suite.expect(saved == GlobalShortcut(keyCode: 2, modifiers: [.control, .option]) && saved?.modifierKey == nil
                        && saved?.modifierAwareStorageValue == "control+option:2" && saved?.modifierAwareDisplayString == "⌃⌥D",
                     "\(n): control+option:2 still loads as Control-Option-D: \(saved?.modifierAwareDisplayString ?? "nil")")
        // Garbage, and every other shortcut field, which must not accept the new text.
        suite.expect(GlobalShortcut(modifierStorageValue: "modifier:8") == nil && GlobalShortcut(modifierStorageValue: "modifier:") == nil
                        && GlobalShortcut(modifierStorageValue: "modifier:57") == nil && GlobalShortcut(modifierStorageValue: "modifier:abc") == nil,
                     "\(n): a non-modifier key code, caps lock and junk are refused")
        suite.expect(GlobalShortcut(storageValue: "modifier:54") == nil, "\(n): the ordinary parser (every other shortcut field) refuses it and falls back to its default")
        suite.expect(GlobalShortcut(keyCode: 54, modifiers: []).isValid == false, "\(n): a bare modifier key code is not a valid ordinary shortcut")
    }

    private static func recording(_ suite: TestSuite) {
        let n = "LuskoModifierKeyTests.testALoneModifierIsRecordedAndChordsAreNot"
        var r = ModifierKeyRecording()
        suite.expect(r.flagsChanged(keyCode: 54, rawFlags: rCmd) == nil, "\(n): pressing right Command records nothing yet")
        suite.expect(r.flagsChanged(keyCode: 54, rawFlags: 0) == .rightCommand, "\(n): letting go records Right Command")

        r = ModifierKeyRecording()
        _ = r.flagsChanged(keyCode: 55, rawFlags: lCmd)
        suite.expect(r.flagsChanged(keyCode: 55, rawFlags: 0) == .leftCommand, "\(n): left Command is told from right")
        _ = r.flagsChanged(keyCode: 61, rawFlags: rOpt)
        suite.expect(r.flagsChanged(keyCode: 61, rawFlags: 0) == .rightOption, "\(n): the recorder starts again: right Option")
        _ = r.flagsChanged(keyCode: 63, rawFlags: fn)
        suite.expect(r.flagsChanged(keyCode: 63, rawFlags: 0) == .function, "\(n): fn alone records fn")

        // Right Command, then C (a chord): nothing is recorded, even after both come up.
        r = ModifierKeyRecording()
        _ = r.flagsChanged(keyCode: 54, rawFlags: rCmd)
        r.keyPressed()
        suite.expect(r.flagsChanged(keyCode: 54, rawFlags: 0) == nil, "\(n): right Command + C records no lone modifier")
        // A key typed first with nothing held does not spoil the next lone press.
        r.keyPressed()
        _ = r.flagsChanged(keyCode: 54, rawFlags: rCmd)
        suite.expect(r.flagsChanged(keyCode: 54, rawFlags: 0) == .rightCommand, "\(n): a plain key earlier does not poison the next press")

        // Two modifiers: a chord, whichever comes up first.
        r = ModifierKeyRecording()
        _ = r.flagsChanged(keyCode: 54, rawFlags: rCmd)
        _ = r.flagsChanged(keyCode: 58, rawFlags: rCmd | lOpt)
        suite.expect(r.flagsChanged(keyCode: 58, rawFlags: rCmd) == nil && r.flagsChanged(keyCode: 54, rawFlags: 0) == nil,
                     "\(n): right Command + left Option records no lone modifier")
        // Both Commands held, one released: still a chord.
        r = ModifierKeyRecording()
        _ = r.flagsChanged(keyCode: 54, rawFlags: rCmd)
        _ = r.flagsChanged(keyCode: 55, rawFlags: rCmd | lCmd)
        _ = r.flagsChanged(keyCode: 55, rawFlags: rCmd)
        suite.expect(r.flagsChanged(keyCode: 54, rawFlags: 0) == nil, "\(n): two Commands is a chord")
        // Caps lock (key code 57) is not a modifier shortcut.
        r = ModifierKeyRecording()
        suite.expect(r.flagsChanged(keyCode: 57, rawFlags: 0) == nil, "\(n): caps lock never records")
    }

    private static func trigger(_ suite: TestSuite) {
        let n = "LuskoModifierKeyTests.testTheTriggerHoldsAndCancelsChords"
        // Hold: press, wait out the delay, release.
        var t = ModifierKeyTrigger(key: .rightCommand)
        suite.expect(ModifierKeyTrigger.activationDelay == 0.2, "\(n): a press counts after 0.2 s")
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: rCmd) == nil && t.isArmed, "\(n): the press only arms")
        suite.expect(t.activate() == .press, "\(n): held past the delay it presses")
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: 0) == .release, "\(n): letting go releases (the recording ends)")
        suite.expect(t.activate() == nil, "\(n): a late timer after the release does nothing")

        // Right Command + C before the delay: nothing at all.
        t = ModifierKeyTrigger(key: .rightCommand)
        _ = t.flagsChanged(keyCode: 54, rawFlags: rCmd)
        suite.expect(t.otherInput() == nil && !t.isArmed && t.activate() == nil, "\(n): a key inside the delay spoils the press, nothing starts")
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: 0) == nil, "\(n): and the release after it is silent (no tap either)")

        // Right Command held long enough, THEN C: the recording is cancelled, the release is not a release.
        t = ModifierKeyTrigger(key: .rightCommand)
        _ = t.flagsChanged(keyCode: 54, rawFlags: rCmd)
        _ = t.activate()
        suite.expect(t.otherInput() == .cancel, "\(n): a key after the press became active cancels the recording")
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: 0) == nil, "\(n): letting go afterwards releases nothing, so nothing is pasted")
        // The next clean hold works again.
        _ = t.flagsChanged(keyCode: 54, rawFlags: rCmd)
        suite.expect(t.activate() == .press && t.flagsChanged(keyCode: 54, rawFlags: 0) == .release, "\(n): the next hold starts clean")

        // A second modifier while active cancels too; one already held means it never arms.
        t = ModifierKeyTrigger(key: .rightCommand)
        _ = t.flagsChanged(keyCode: 54, rawFlags: rCmd)
        _ = t.activate()
        suite.expect(t.flagsChanged(keyCode: 61, rawFlags: rCmd | rOpt) == .cancel, "\(n): right Option joining cancels")
        t = ModifierKeyTrigger(key: .rightCommand)
        suite.expect(t.flagsChanged(keyCode: 56, rawFlags: lShift) == .none, "\(n): left Shift alone is not our key")
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: lShift | rCmd) == nil && !t.isArmed && t.activate() == nil,
                     "\(n): right Command pressed while Shift is held never arms")

        // Left and right are different: left Command does nothing for a right-Command trigger.
        t = ModifierKeyTrigger(key: .rightCommand)
        suite.expect(t.flagsChanged(keyCode: 55, rawFlags: lCmd) == nil && !t.isArmed, "\(n): left Command does not arm a right-Command trigger")
        // The mirror: left Command trigger, right Command pressed while left is held is a chord.
        var left = ModifierKeyTrigger(key: .leftCommand)
        _ = left.flagsChanged(keyCode: 55, rawFlags: lCmd)
        _ = left.activate()
        suite.expect(left.flagsChanged(keyCode: 54, rawFlags: lCmd | rCmd) == .cancel, "\(n): right Command joining a held left Command cancels")

        // A tap: down and up inside the delay.
        t = ModifierKeyTrigger(key: .rightCommand)
        _ = t.flagsChanged(keyCode: 54, rawFlags: rCmd)
        suite.expect(t.flagsChanged(keyCode: 54, rawFlags: 0) == .tap && t.activate() == nil, "\(n): a quick tap is a tap, and never a press")
        // A lost release: the next press closes the old hold first.
        t = ModifierKeyTrigger(key: .function)
        _ = t.flagsChanged(keyCode: 63, rawFlags: fn)
        _ = t.activate()
        suite.expect(t.flagsChanged(keyCode: 63, rawFlags: fn) == .release, "\(n): fn pressed again with no release in between ends the old hold")
    }
}
