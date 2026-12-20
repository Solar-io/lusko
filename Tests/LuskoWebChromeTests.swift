// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The installed-app title bar (`LuskoWebChrome.swift`): which colour it paints,
// which text colour reads on it, which of a page's icons it shows, and the
// per-record cache. Expected values are hardcoded from the real sites the
// portal ships seeds for (Solve publishes #FDFCF9 light / #1E1E2E dark and a
// manifest with 16, 32, 192 and 512 px icons, fetched 2026-11-03).

import AppKit
import Foundation

enum LuskoWebChromeTests {
    static func run(_ suite: TestSuite) {
        colours(suite)
        resolution(suite)
        iconPicking(suite)
        cache(suite)
        windowChrome(suite)
    }

    private static func colours(_ suite: TestSuite) {
        let navy = LuskoWebRGB(hex: "#1E1E2E")
        suite.expect(navy?.hex == "#1E1E2E", "hex round-trips: \(String(describing: navy?.hex))")
        suite.expect(LuskoWebRGB(hex: "1E1E2E") == navy, "a hex without # parses")
        suite.expect(LuskoWebRGB(hex: "#12345") == nil, "a five-digit hex is refused")
        suite.expect(LuskoWebRGB(hex: "rebeccapurple") == nil, "a colour name is refused")

        suite.expect(navy?.wantsDarkForeground == false, "Solve dark (#1E1E2E) takes light text")
        suite.expect(LuskoWebRGB(hex: "#FDFCF9")?.wantsDarkForeground == true, "Solve light (#FDFCF9) takes dark text")
        // Mid greys are where it flips: #707070 is 4.95:1 against white and
        // 4.24:1 against black, so light text; #808080 is 3.95:1 against white
        // and 5.32:1 against black, so dark text.
        suite.expect(LuskoWebRGB(hex: "#707070")?.wantsDarkForeground == false, "#707070 takes light text")
        suite.expect(LuskoWebRGB(hex: "#808080")?.wantsDarkForeground == true, "#808080 takes dark text")
        let ratio = LuskoWebRGB.white.contrast(with: .black)
        suite.expect(abs(ratio - 21) < 0.001, "white on black is 21:1: \(ratio)")

        suite.expect(LuskoWebRGB(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.3)) == nil,
                     "a mostly transparent theme colour is ignored")
        suite.expect(LuskoWebRGB(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))?.hex == "#FF0000",
                     "an opaque NSColor converts")
        suite.expect(LuskoWebRGB(nil) == nil, "no colour is no colour")
    }

    private static func resolution(_ suite: TestSuite) {
        let theme = LuskoWebRGB(hex: "#1E1E2E")!
        let cached = LuskoWebRGB(hex: "#FDFCF9")!

        let live = LuskoWebChromeStyle.resolve(themeColor: theme, cachedThemeColor: cached, pageIsShowing: true)
        suite.expect(live == LuskoWebChromeStyle(background: theme, source: .themeColor),
                     "a showing page's theme colour wins over the cache: \(live)")
        suite.expect(!live.showsSeparator, "a theme colour bar is seamless")

        let none = LuskoWebChromeStyle.resolve(themeColor: nil, cachedThemeColor: cached, pageIsShowing: true)
        suite.expect(none == .system, "a showing page with no theme colour gets system chrome, not a stale cache: \(none)")
        suite.expect(none.showsSeparator && none.wantsDarkForeground == nil,
                     "system chrome has a hairline and follows the system appearance")

        let cold = LuskoWebChromeStyle.resolve(themeColor: nil, cachedThemeColor: cached, pageIsShowing: false)
        suite.expect(cold == LuskoWebChromeStyle(background: cached, source: .themeColor),
                     "while loading, the cached colour is used so the bar does not flash: \(cold)")

        let fresh = LuskoWebChromeStyle.resolve(themeColor: nil, cachedThemeColor: nil, pageIsShowing: false)
        suite.expect(fresh == .system, "first ever load is system chrome: \(fresh)")
    }

    private static func iconPicking(_ suite: TestSuite) {
        let base = URL(string: "https://example.test/solve/")!
        // Solve's real declarations: three <link> icons, the apple-touch icon
        // and four manifest icons, two of which are "any maskable".
        let solve: [LuskoWebIconCandidate] = [
            .init(href: "https://example.test/solve/favicon.ico", type: "image/x-icon", origin: .icon),
            .init(href: "https://example.test/solve/favicon-32.png", sizes: "32x32", type: "image/png", origin: .icon),
            .init(href: "https://example.test/solve/favicon-16.png", sizes: "16x16", type: "image/png", origin: .icon),
            .init(href: "https://example.test/solve/apple-touch-icon.png", sizes: "180x180", origin: .appleTouch),
            .init(href: "https://example.test/solve/favicon-16.png", sizes: "16x16", type: "image/png", origin: .manifest),
            .init(href: "https://example.test/solve/favicon-32.png", sizes: "32x32", type: "image/png", origin: .manifest),
            .init(href: "https://example.test/solve/logo-192.png", sizes: "192x192", type: "image/png",
                  origin: .manifest, purpose: "any maskable"),
            .init(href: "https://example.test/solve/logo-512.png", sizes: "512x512", type: "image/png",
                  origin: .manifest, purpose: "any maskable"),
        ]
        let pick = LuskoWebIconPicker.best(solve, base: base)
        suite.expect(pick?.absoluteString == "https://example.test/solve/apple-touch-icon.png",
                     "Solve: 180 px apple-touch beats the 192 px manifest icon (closer to 64): \(String(describing: pick))")

        let maskableOnly: [LuskoWebIconCandidate] = [
            .init(href: "big.png", sizes: "512x512", origin: .manifest, purpose: "maskable"),
            .init(href: "small.png", sizes: "32x32", origin: .icon),
        ]
        suite.expect(LuskoWebIconPicker.best(maskableOnly, base: base)?.absoluteString
                        == "https://example.test/solve/small.png",
                     "a maskable-only icon is skipped and a relative href resolves against the page")

        let svgOnly = [LuskoWebIconCandidate(href: "icon.svg", sizes: "any", type: "image/svg+xml", origin: .icon)]
        suite.expect(LuskoWebIconPicker.best(svgOnly, base: base) == nil, "SVG is not used")
        suite.expect(LuskoWebIconPicker.best([], base: base) == nil, "no icons, no pick")

        let tie: [LuskoWebIconCandidate] = [
            .init(href: "touch.png", sizes: "64x64", origin: .appleTouch),
            .init(href: "link.png", sizes: "64x64", origin: .icon),
            .init(href: "manifest.png", sizes: "64x64", origin: .manifest, purpose: "any"),
        ]
        suite.expect(LuskoWebIconPicker.best(tie, base: base)?.lastPathComponent == "manifest.png",
                     "at equal size the manifest icon wins")
        suite.expect(LuskoWebIconCandidate(href: "x", sizes: "16x16 48x48", origin: .icon).largestEdge == 48,
                     "multiple sizes take the largest")
    }

    private static func cache(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.mixer-webportal-chrome.\(UUID().uuidString)"
        guard let scratch = UserDefaults(suiteName: domain) else {
            suite.expect(false, "a scratch defaults domain could be created")
            return
        }
        defer { scratch.removePersistentDomain(forName: domain) }

        let cache = LuskoWebChromeCache(defaults: scratch, recordID: "web.solve")
        suite.expect(cache.themeColor(dark: false) == nil && cache.icon == nil, "an empty cache is empty")

        cache.storeThemeColor(LuskoWebRGB(hex: "#FDFCF9"), dark: false)
        cache.storeThemeColor(LuskoWebRGB(hex: "#1E1E2E"), dark: true)
        suite.expect(cache.themeColor(dark: false)?.hex == "#FDFCF9", "light theme colour is kept")
        suite.expect(cache.themeColor(dark: true)?.hex == "#1E1E2E", "dark theme colour is kept separately")
        suite.expect(scratch.string(forKey: "mixer.webPortal.web.solve.themeColor.dark") == "#1E1E2E",
                     "the key is namespaced under mixer.webPortal")

        cache.storeThemeColor(nil, dark: true)
        suite.expect(cache.themeColor(dark: true) == nil && cache.themeColor(dark: false) != nil,
                     "a page that drops its theme colour clears only that appearance")

        cache.storeIcon(Data([1, 2, 3]))
        suite.expect(cache.icon == Data([1, 2, 3]), "a small icon is cached")
        cache.storeIcon(Data(count: LuskoWebChromeCache.maxIconBytes + 1))
        suite.expect(cache.icon == Data([1, 2, 3]), "an oversized icon is not cached")

        let other = LuskoWebChromeCache(defaults: scratch, recordID: "web.thunk")
        suite.expect(other.themeColor(dark: false) == nil && other.icon == nil, "records do not share a cache")
    }

    /// The window really gets the installed-app chrome, and clicks in the
    /// title bar band reach the content view (where the bar's buttons are)
    /// rather than AppKit's title bar.
    private static func windowChrome(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            let plain = window.frame.height - window.contentLayoutRect.height
            LuskoWebWindowController.applyInstalledAppChrome(to: window)
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            window.contentView = content
            window.layoutIfNeeded()

            suite.expect(window.titlebarAppearsTransparent && window.titleVisibility == .hidden,
                         "the title bar is transparent and its text hidden")
            let bar = window.frame.height - window.contentLayoutRect.height
            suite.expect(bar > plain, "the compact toolbar makes the title bar taller: \(plain) -> \(bar)")

            guard let frameView = content.superview else {
                suite.expect(false, "the content view has a frame view")
                return
            }
            let point = NSPoint(x: 300, y: window.frame.height - bar / 2)
            let hit = frameView.hitTest(frameView.convert(point, from: nil))
            suite.expect(hit === content, "a click in the title bar band reaches the content view: \(String(describing: hit))")
        }
    }
}
