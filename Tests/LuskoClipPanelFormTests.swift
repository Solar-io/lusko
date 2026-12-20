// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R4 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.2, §3.11, S12): the panel form's pure half, run from `LuskoClipBrowserTests.run` because a new
// suite line in `Tests/MetricsTests.swift` would be an upstream marker. Expectations are hand-worked values. The mutation record is
// `Tests/LuskoClipBrowserMutations.sh` (RM22); each case is named for what it guards.

import AppKit
import Foundation

enum LuskoClipPanelFormTests {
    /// How many cases `register` starts, so the browser suite's count follows it.
    static let caseCount = 4

    static func register(_ named: (String, @escaping () -> Void) -> Void, _ suite: TestSuite) {
        named("ClipPanel.oldSizeKeyIgnored") { oldSizeKeyIgnored(suite) }
        named("ClipPanel.framesClampPerDisplay") { framesClampPerDisplay(suite) }
        named("ClipPanel.sizesAndBackdropResolve") { sizesAndBackdropResolve(suite) }
        named("ClipPanel.compositeContrast") { compositeContrast(suite) }
    }

    private static func scratch() -> (UserDefaults, () -> Void) {
        let name = "com.vorssaint.tests.mixer-clip-panel-form-\(UUID().uuidString)"
        // swiftlint:disable:next force_unwrapping
        let defaults = UserDefaults(suiteName: name)!
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    // RM22: what the old window left is not read, and is gone after the first open.
    private static func oldSizeKeyIgnored(_ suite: TestSuite) {
        let (defaults, done) = scratch()
        defer { done() }
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        defaults.set("700x500", forKey: "mixer.clip.windowSize")
        defaults.set("library", forKey: "mixer.clip.panelForm")
        defaults.set(false, forKey: "mixer.clip.previewOpen")
        let opened = LuskoClipPanelFrames.frame(display: 1, visible: visible, defaults: defaults)
        suite.expect(opened.size == CGSize(width: 1320, height: 600), "a shipped user's stored 700x500 does not size the panel, got \(opened.size)")
        suite.expect(defaults.object(forKey: "mixer.clip.windowSize") == nil, "and the old size key is removed on the first run")
        suite.expect(defaults.object(forKey: "mixer.clip.panelForm") == nil, "and so is the switch between the windows")
        suite.expect(defaults.object(forKey: "mixer.clip.previewOpen") == nil, "and the old pane's memory")
    }

    private static func framesClampPerDisplay(_ suite: TestSuite) {
        let (defaults, done) = scratch()
        defer { done() }
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // The first opening: 1320x600 centred, 40 above the middle.
        let first = LuskoClipPanelFrames.frame(display: 7, visible: visible, defaults: defaults)
        suite.expect(first == CGRect(x: 60, y: 190, width: 1320, height: 600), "the default frame on a 1440x900 display, got \(first)")
        // Each display keeps its own.
        LuskoClipPanelFrames.remember(CGRect(x: 100, y: 120, width: 800, height: 500), display: 1, defaults: defaults)
        LuskoClipPanelFrames.remember(CGRect(x: 300, y: 200, width: 900, height: 450), display: 2, defaults: defaults)
        suite.expect(LuskoClipPanelFrames.frame(display: 1, visible: visible, defaults: defaults) == CGRect(x: 100, y: 120, width: 800, height: 500), "display 1 gets its own frame")
        suite.expect(LuskoClipPanelFrames.frame(display: 2, visible: visible, defaults: defaults) == CGRect(x: 300, y: 200, width: 900, height: 450), "display 2 gets its own")
        // The old window's frames shared the map. They are not read, and the next write lets them go; a frame R4 stored is kept.
        defaults.set(#"{"5.library":[0,0,960,620],"5.columns":[20,30,900,500]}"#, forKey: "mixer.clip.panelFrames")
        suite.expect(LuskoClipPanelFrames.load(defaults).keys.sorted() == ["5.columns"], "a library frame is not read, got \(LuskoClipPanelFrames.load(defaults))")
        suite.expect(LuskoClipPanelFrames.frame(display: 5, visible: visible, defaults: defaults) == CGRect(x: 20, y: 30, width: 900, height: 500), "and a person's panel frame survives")
        // A frame that is off the display or too big is brought back inside the visible frame minus 32.
        LuskoClipPanelFrames.remember(CGRect(x: 5000, y: -400, width: 3000, height: 2000), display: 3, defaults: defaults)
        let clamped = LuskoClipPanelFrames.frame(display: 3, visible: visible, defaults: defaults)
        suite.expect(clamped == CGRect(x: 16, y: 16, width: 1408, height: 868), "a 3000x2000 frame far off the display becomes 1408x868 inside it, got \(clamped)")
        // A display with an offset origin (a second screen to the right).
        let right = CGRect(x: 1440, y: 100, width: 1000, height: 700)
        let small = LuskoClipPanelFrames.frame(display: 9, visible: right, defaults: defaults)
        suite.expect(small.size == CGSize(width: 968, height: 600) && small.minX >= 1456 && small.maxX <= 2424, "the default is cut to the display minus 32 and stays on it, got \(small)")
        // Too small to be a panel: not remembered.
        LuskoClipPanelFrames.remember(CGRect(x: 0, y: 0, width: 200, height: 300), display: 4, defaults: defaults)
        suite.expect(LuskoClipPanelFrames.load(defaults)["4.columns"] == nil, "a frame under the 240x320 minimum is not stored")
        suite.expect(LuskoClipPanelFrames.clamp(CGRect(x: 0, y: 0, width: 100, height: 100), to: visible).size == CGSize(width: 240, height: 320), "and one asked for under the minimum is raised to it")
    }

    private static func sizesAndBackdropResolve(_ suite: TestSuite) {
        suite.expect(LuskoClipPanelFrames.key == "mixer.clip.panelFrames", "the key")
        suite.expect(LuskoClipPanelFrames.legacyKeys == ["mixer.clip.windowSize", "mixer.clip.panelForm", "mixer.clip.previewOpen"], "what the old window left, by name")
        suite.expect(LuskoClipPanelFrames.defaultSize == CGSize(width: 1320, height: 600) && LuskoClipPanelFrames.minimumSize == CGSize(width: 240, height: 320), "the panel is 1320x600, down to 240x320")
        suite.expect(LuskoClipBackdropKind.resolve(frostedWanted: true, reduceTransparency: false) == .frosted, "frosted when asked and allowed")
        suite.expect(LuskoClipBackdropKind.resolve(frostedWanted: true, reduceTransparency: true) == .solid, "Reduce Transparency is solid whatever was asked")
        suite.expect(LuskoClipBackdropKind.resolve(frostedWanted: false, reduceTransparency: false) == .solid, "and solid is the case that can be asked for")
    }

    /// S12: every text token holds 4.5:1 over the fill at its alpha on what the material really gives over the worst desktops, plain and on a hover or selection fill,
    /// and over the solid fill. The material figures are read back from VM screenshots, not assumed (`LuskoClipPalette.panelMaterialOverWhite`). The last two
    /// expectations prove the check can fail: a thinner fill does not hold, and neither does this fill with no material under it, so the blur is load-bearing.
    private static func compositeContrast(_ suite: TestSuite) {
        typealias RGB = LuskoClipPalette.RGB
        suite.expect(LuskoClipPalette.panelFill == RGB(0x0D0D0C) && LuskoClipPalette.panelFillAlpha == 0.55 && LuskoClipPalette.panelSolidFill == RGB(0x141311), "the chosen fills")
        suite.expect(LuskoClipPalette.panelMaterialOverWhite == RGB(0x969798) && LuskoClipPalette.panelMaterialOverBlack == RGB(0x1A1C1E) && LuskoClipPalette.panelRaisedLift == 0.06, "the measured material")
        let texts = LuskoClipPalette.dark.texts
        suite.expect(texts.count == 6, "six text tokens")
        func grounds(alpha: Double, over backdrop: RGB) -> (ground: RGB, lifted: RGB) {
            let ground = LuskoClipPalette.composite(LuskoClipPalette.panelFill, alpha: alpha, over: backdrop)
            return (ground, ground.blended(toward: RGB(0xFFFFFF), by: LuskoClipPalette.panelRaisedLift))
        }
        var weakest = Double.infinity
        for (name, backdrop) in [("black", LuskoClipPalette.panelMaterialOverBlack), ("white", LuskoClipPalette.panelMaterialOverWhite)] {
            let (ground, lifted) = grounds(alpha: LuskoClipPalette.panelFillAlpha, over: backdrop)
            for text in texts {
                suite.expect(text.contrast(with: ground) >= 4.5, "\(text) on the frost over \(name) is \(text.contrast(with: ground)):1")
                suite.expect(text.contrast(with: lifted) >= 4.5, "\(text) on a fill on the frost over \(name) is \(text.contrast(with: lifted)):1")
                weakest = min(weakest, text.contrast(with: ground), text.contrast(with: lifted))
            }
        }
        suite.expect(weakest >= 4.5 && weakest < 4.7, "the fill is the thinnest that holds, so the worst case sits just over the line, got \(weakest):1")
        for text in texts {
            suite.expect(text.contrast(with: LuskoClipPalette.panelSolidFill) >= 4.5, "\(text) on the solid panel is \(text.contrast(with: LuskoClipPalette.panelSolidFill)):1")
        }
        let thin = grounds(alpha: 0.5, over: LuskoClipPalette.panelMaterialOverWhite).lifted
        suite.expect(texts.contains { $0.contrast(with: thin) < 4.5 }, "a 50% fill over white would NOT hold on a hover, so the check discriminates")
        let bare = grounds(alpha: LuskoClipPalette.panelFillAlpha, over: RGB(0xFFFFFF)).ground
        suite.expect(texts.contains { $0.contrast(with: bare) < 4.5 }, "this fill holds because of the material: over bare white it would not")
    }
}
