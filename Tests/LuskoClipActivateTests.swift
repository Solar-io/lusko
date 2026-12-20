// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R14 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R14, S18, S19): the activation rule and the excluded URL matcher. Called from
// `LuskoClipMirrorTests.run`, so `./build.sh --test-suite=lusko-clip-mirror` runs it (a new suite line would be a delta marker). The capture
// level case, which runs upstream's real `captureIfChanged`, is in that file. Every expectation is a hand-worked value, not derived from the code.
// The mutation record is `Tests/LuskoClipMirrorMutations.sh` (R14-1 and R14-2).

import Foundation

enum LuskoClipActivateTests {
    /// Starts every case and returns how many it started, so the mirror suite can count them.
    static func run(_ suite: TestSuite) -> Int {
        var ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipActivation.keysAndDefaults") { keysAndDefaults(suite) }
        named("ClipActivation.refusesStrikeModifier") { refusesStrikeModifier(suite) }
        named("ClipActivation.readsStrikeFromDefaults") { readsStrikeFromDefaults(suite) }
        named("ClipExclusion.matcherRules") { matcherRules(suite) }
        named("ClipExclusion.listIsNormalised") { listIsNormalised(suite) }
        return ran
    }

    private static func scratch() -> UserDefaults { UserDefaults(suiteName: "com.vorssaint.tests.mixer-clip-activate-\(UUID().uuidString)")! }

    private static func keysAndDefaults(_ suite: TestSuite) {
        suite.expect(LuskoClipActivation.enabledKey == "mixer.clip.doubleTap.enabled", "the on/off key")
        suite.expect(LuskoClipActivation.modifierKey == "mixer.clip.doubleTap.modifier", "the modifier key")
        suite.expect(LuskoClipExclusionDefaults.excludedURLsKey == "mixer.clip.excludedURLs", "the excluded URL key")
        let defaults = scratch()
        suite.expect(!LuskoClipActivation.enabled(defaults), "double-tap is off until the person turns it on")
        suite.expect(LuskoClipActivation.modifier(defaults) == .command, "the modifier is Command when nothing is stored")
        suite.expect(LuskoClipActivation.decide(defaults) == .off, "nothing stored decides to listen to nothing")
        defaults.set("hyper", forKey: LuskoClipActivation.modifierKey)
        suite.expect(LuskoClipActivation.modifier(defaults) == .command, "an unknown stored modifier reads as Command")
        defaults.set("option", forKey: LuskoClipActivation.modifierKey)
        defaults.set(true, forKey: LuskoClipActivation.enabledKey)
        suite.expect(LuskoClipActivation.decide(defaults) == .listen(.option), "on with Option and no Strike claim listens for Option")
    }

    private static func refusesStrikeModifier(_ suite: TestSuite) {
        suite.expect(LuskoClipActivation.decide(enabled: true, modifier: .command, strike: []) == .listen(.command), "free modifier listens")
        suite.expect(LuskoClipActivation.decide(enabled: true, modifier: .command, strike: [.command]) == .refused(.command), "a modifier Strike uses is refused")
        suite.expect(LuskoClipActivation.decide(enabled: true, modifier: .shift, strike: [.command, .option]) == .listen(.shift), "Strike's other modifiers do not block this one")
        suite.expect(LuskoClipActivation.decide(enabled: false, modifier: .command, strike: [.command]) == .off, "off stays off, with no refusal shown")
        suite.expect(LuskoClipActivation.available(strike: [.shift, .option]) == [.control, .command], "the picker offers the modifiers Strike leaves, in order")
        suite.expect(LuskoClipActivation.refusal(for: .control) == "Strike already uses double Control. Pick another modifier, or change it in Strike.", "the refusal text")
    }

    private static func readsStrikeFromDefaults(_ suite: TestSuite) {
        let bindings: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding] = [
            .fix: .chord(LuskoWriterDefaults.defaultHotkey), .rewrite: .doubleTap(.shift), .toggle: .doubleTap(.option), .accept: .none]
        suite.expect(LuskoClipActivation.strikeModifiers(bindings) == [.shift, .option], "double taps count, chords and none do not")
        suite.expect(LuskoClipActivation.strikeModifiers(scratch()) == [], "Strike's defaults use no modifier")
        let defaults = scratch()
        defaults.set("double:control", forKey: LuskoWriterDefaults.toggleHotkeyKey)
        suite.expect(LuskoClipActivation.strikeModifiers(defaults) == [.control], "a stored Strike double tap is read from defaults")
        defaults.set(true, forKey: LuskoClipActivation.enabledKey)
        defaults.set("control", forKey: LuskoClipActivation.modifierKey)
        suite.expect(LuskoClipActivation.decide(defaults) == .refused(.control), "decided from the real stored Strike binding")
        defaults.set("shift", forKey: LuskoClipActivation.modifierKey)
        suite.expect(LuskoClipActivation.decide(defaults) == .listen(.shift), "another modifier is free")
    }

    private static func matcherRules(_ suite: TestSuite) {
        func hit(_ url: String, _ pattern: String) -> Bool { LuskoClipURLExclusion.matches(url: url, patterns: [pattern]) }
        suite.expect(hit("https://www.example.com/a", "example.com"), "a host covers its subdomains")
        suite.expect(hit("https://example.com", "example.com"), "a host covers itself")
        suite.expect(!hit("https://notexample.com/", "example.com"), "a longer host that merely ends in the text is not covered")
        suite.expect(!hit("https://example.com.evil.org/", "example.com"), "a host that merely starts with the text is not covered")
        suite.expect(hit("https://SUB.Example.COM/x", "*.example.com"), "case and a leading star do not matter")
        suite.expect(hit("https://example.com/account/2?x=1#top", "example.com/account"), "a path covers what is under it")
        suite.expect(!hit("https://example.com/accounts", "example.com/account"), "a path stops at a whole segment")
        suite.expect(!hit("https://example.com/", "example.com/account"), "the bare site is not under a path")
        suite.expect(hit("https://example.com/account", "https://example.com/account/"), "a scheme and trailing slash in the pattern are ignored")
        suite.expect(hit("http://example.com:8080/x", "example.com"), "a port in the address is ignored")
        suite.expect(hit("example.com/x", "example.com"), "an address with no scheme still matches")
        suite.expect(!hit("not a url", "example.com"), "text that is not an address never matches")
        suite.expect(!LuskoClipURLExclusion.matches(url: "https://example.com", patterns: []), "an empty list excludes nothing")
        suite.expect(LuskoClipURLExclusion.matches(url: "https://b.org", patterns: ["a.org", "b.org"]), "any pattern in the list can match")
    }

    private static func listIsNormalised(_ suite: TestSuite) {
        suite.expect(LuskoClipURLExclusion.normalised([" Example.com ", "example.com", "https://EXAMPLE.com/", "", "has space", "*.shop.org/Cart"]) == ["example.com", "shop.org/cart"],
                     "trimmed, lower-cased, de-duplicated, junk dropped")
        let many = (1...25).map { "site\($0).org" }
        suite.expect(LuskoClipURLExclusion.normalised(many).count == 20 && LuskoClipURLExclusion.normalised(many).last == "site20.org", "the list stops at 20")
        suite.expect(LuskoClipURLExclusion.maxPatterns == 20, "the cap is 20")
        let defaults = scratch()
        LuskoClipExclusionDefaults.setList(["Bank.example.com/Account", "bank.example.com/account"], defaults)
        suite.expect(LuskoClipExclusionDefaults.list(defaults) == ["bank.example.com/account"], "the list round-trips through defaults, normalised")
    }
}
