// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The installed-web-app look (solar.io, 2026-11-03): a web app's window should look
// like the same site installed as a PWA in Brave. The title bar takes the site's
// own colour, shows the app's name and icon, and Lusko's browser controls stay
// small and quiet so the page is what you see.
//
// This file is the part that can be tested without WebKit: the colour the bar
// paints and the text colour that reads on it, which of a page's icons to use,
// and the per-record cache that stops a cold window flashing grey before the
// page has said what colour it is.
//
// Where the colour comes from:
//   1. `<meta name="theme-color">` (`WKWebView.themeColor`). This is what a PWA
//      uses, and it can differ for light and dark (Solve publishes both).
//   2. Otherwise the standard window colours with a hairline under the bar,
//      which is what an installed PWA without a theme colour gets too.
//
// The page's background (`underPageBackgroundColor`, Safari's toolbar tint)
// was tried as a middle step and dropped: for a page that sets no background
// WebKit reports the APPEARANCE default, so a light-only site in dark mode
// got a near-black bar over a white page (measured on iana.org, 2026-11-03).

import AppKit
import Foundation

/// An sRGB colour, as three 0…1 components. Codable so it can be cached.
struct LuskoWebRGB: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    /// `#RRGGBB` or `RRGGBB`. Anything else is nil.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// nil for a colour with no sRGB form or one that is mostly transparent:
    /// a translucent theme colour would show whatever is behind the window.
    init?(_ color: NSColor?) {
        guard let color, let srgb = color.usingColorSpace(.sRGB),
              srgb.alphaComponent > 0.5 else { return nil }
        self.init(red: Double(srgb.redComponent),
                  green: Double(srgb.greenComponent),
                  blue: Double(srgb.blueComponent))
    }

    var hex: String {
        String(format: "#%02X%02X%02X",
               Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    /// WCAG 2 relative luminance.
    var relativeLuminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG contrast ratio against another colour (1…21).
    func contrast(with other: LuskoWebRGB) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static let white = LuskoWebRGB(red: 1, green: 1, blue: 1)
    static let black = LuskoWebRGB(red: 0, green: 0, blue: 0)

    /// True when dark text reads better on this colour than light text does.
    var wantsDarkForeground: Bool { contrast(with: .black) >= contrast(with: .white) }
}

/// What the title bar paints, and why.
struct LuskoWebChromeStyle: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// The page's `theme-color`. Seamless, no separator.
        case themeColor
        /// No theme colour: system window colours and a hairline.
        case system
    }

    /// nil means the system window background.
    let background: LuskoWebRGB?
    let source: Source

    var showsSeparator: Bool { source != .themeColor }

    /// nil means follow the system appearance (dark or light text).
    var wantsDarkForeground: Bool? { background?.wantsDarkForeground }

    static let system = LuskoWebChromeStyle(background: nil, source: .system)

    /// The precedence in the header comment, as one pure function.
    ///
    /// - `pageIsShowing`: false while Lusko's own loading, failure or blocked
    ///   view covers the page. The bar then uses the cached theme colour if
    ///   there is one (so a cold launch does not flash grey) and otherwise the
    ///   system colours.
    static func resolve(themeColor: LuskoWebRGB?,
                        cachedThemeColor: LuskoWebRGB?,
                        pageIsShowing: Bool) -> LuskoWebChromeStyle {
        if pageIsShowing {
            if let themeColor { return .init(background: themeColor, source: .themeColor) }
            return .system
        }
        if let cachedThemeColor { return .init(background: cachedThemeColor, source: .themeColor) }
        return .system
    }
}

// MARK: - The app icon

/// One icon a page declares, from `<link rel=…icon…>` or its web app manifest.
struct LuskoWebIconCandidate: Codable, Equatable, Sendable {
    enum Origin: String, Codable, Sendable {
        case manifest, icon, appleTouch
    }

    var href: String
    /// The `sizes` attribute verbatim ("32x32", "192x192 512x512", "any").
    var sizes: String
    var type: String
    var origin: Origin
    /// The manifest `purpose` ("any", "maskable", "any maskable"). Empty for links.
    var purpose: String

    init(href: String, sizes: String = "", type: String = "", origin: Origin, purpose: String = "") {
        self.href = href
        self.sizes = sizes
        self.type = type
        self.origin = origin
        self.purpose = purpose
    }

    /// The largest declared edge, or nil when none is stated. "any" (an SVG)
    /// counts as large.
    var largestEdge: Int? {
        let tokens = sizes.lowercased().split(separator: " ")
        if tokens.contains("any") { return 1024 }
        let edges = tokens.compactMap { token -> Int? in
            let parts = token.split(separator: "x")
            guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]) else { return nil }
            return min(width, height)
        }
        return edges.max()
    }

    var isSVG: Bool {
        type.lowercased().contains("svg") || href.lowercased().hasSuffix(".svg")
    }
}

enum LuskoWebIconPicker {
    /// The bar draws the icon at 16 pt, so 32 px is the least that is sharp on
    /// a Retina screen and 64 px leaves room for the menu bar and larger UI.
    static let idealEdge = 64

    /// The best icon to show, or nil when the page declares none — the caller
    /// then tries `/favicon.ico` and finally falls back to the record's symbol.
    ///
    /// SVG is skipped: `NSImage` cannot be relied on to decode it on macOS 14.
    /// A maskable-only manifest icon is skipped too, because it is designed to
    /// be cropped by a launcher and its safe zone looks shrunken in a bar.
    static func best(_ candidates: [LuskoWebIconCandidate], base: URL) -> URL? {
        let usable = candidates.filter { candidate in
            guard !candidate.isSVG, !candidate.href.isEmpty else { return false }
            if candidate.origin == .manifest {
                let purposes = candidate.purpose.lowercased().split(separator: " ")
                if !purposes.isEmpty, !purposes.contains("any") { return false }
            }
            return true
        }
        let ranked = usable.sorted { score($0) > score($1) }
        guard let pick = ranked.first else { return nil }
        return URL(string: pick.href, relativeTo: base)?.absoluteURL
    }

    /// Higher is better. Size dominates: the closest edge at or above the
    /// ideal wins, then anything smaller by how close it gets. A tie goes to a
    /// manifest icon (the app's own statement), then a plain icon link, then
    /// the apple-touch icon (often a full-bleed square with its own background).
    static func score(_ candidate: LuskoWebIconCandidate) -> Int {
        let edge = candidate.largestEdge ?? (candidate.origin == .appleTouch ? 180 : 16)
        let sizeScore: Int
        if edge >= idealEdge {
            sizeScore = 10_000 - min(edge - idealEdge, 2_000)
        } else {
            sizeScore = edge * 10
        }
        let originScore: Int
        switch candidate.origin {
        case .manifest:   originScore = 3
        case .icon:       originScore = 2
        case .appleTouch: originScore = 1
        }
        return sizeScore * 10 + originScore
    }

    /// Lists every icon the page declares, manifest included, as JSON. Runs in
    /// the page (`callAsyncJavaScript`), so it uses this environment's own
    /// cookies and data store and never a second network client.
    static let candidatesScript = """
        const out = [];
        for (const link of document.querySelectorAll('link[rel]')) {
          const rel = (link.getAttribute('rel') || '').toLowerCase().split(/\\s+/);
          const href = link.getAttribute('href');
          if (!href) continue;
          let origin = null;
          if (rel.includes('apple-touch-icon') || rel.includes('apple-touch-icon-precomposed')) origin = 'appleTouch';
          else if (rel.includes('icon')) origin = 'icon';
          if (!origin) continue;
          out.push({ href: link.href, sizes: link.getAttribute('sizes') || '', type: link.getAttribute('type') || '', origin, purpose: '' });
        }
        const manifest = document.querySelector('link[rel~="manifest"]');
        if (manifest && manifest.href) {
          try {
            const response = await fetch(manifest.href, { credentials: 'include' });
            const json = await response.json();
            for (const icon of (json.icons || [])) {
              if (!icon.src) continue;
              out.push({ href: new URL(icon.src, manifest.href).href, sizes: icon.sizes || '', type: icon.type || '', origin: 'manifest', purpose: icon.purpose || '' });
            }
          } catch (e) {}
        }
        return JSON.stringify(out);
        """

    /// Fetches one URL in the page and returns it base64-encoded, or null.
    /// Capped at 256 KB: an icon bigger than that is not an icon.
    static let fetchScript = """
        try {
          const response = await fetch(url, { credentials: 'include' });
          if (!response.ok) return null;
          const blob = await response.blob();
          if (blob.size === 0 || blob.size > 262144) return null;
          // Decode inside the sandboxed web process and hand Lusko only a PNG WebKit made.
          const bitmap = await createImageBitmap(blob);
          const side = 128;
          const canvas = new OffscreenCanvas(side, side);
          const scale = Math.min(side / bitmap.width, side / bitmap.height);
          const w = bitmap.width * scale, h = bitmap.height * scale;
          canvas.getContext('2d').drawImage(bitmap, (side - w) / 2, (side - h) / 2, w, h);
          const png = await canvas.convertToBlob({ type: 'image/png' });
          const bytes = new Uint8Array(await png.arrayBuffer());
          let binary = '';
          for (let i = 0; i < bytes.length; i += 8192) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
          }
          return btoa(binary);
        } catch (e) { return null; }
        """
}

// MARK: - The per-record cache

/// The last theme colour (one per appearance, because a site can publish one
/// for light and one for dark) and the last icon, so a cold window opens in
/// the right colour with the right icon before the page has loaded.
///
/// Lives in the session's own `UserDefaults`, under the portal's namespace.
struct LuskoWebChromeCache {
    let defaults: UserDefaults
    let recordID: String

    static func themeKey(_ recordID: String, dark: Bool) -> String {
        "\(LuskoWebPortalKeys.prefix).\(recordID).themeColor.\(dark ? "dark" : "light")"
    }

    static func iconKey(_ recordID: String) -> String {
        "\(LuskoWebPortalKeys.prefix).\(recordID).icon"
    }

    /// Icons above this are not cached (they are still shown).
    static let maxIconBytes = 96 * 1024

    func themeColor(dark: Bool) -> LuskoWebRGB? {
        defaults.string(forKey: Self.themeKey(recordID, dark: dark)).flatMap(LuskoWebRGB.init(hex:))
    }

    func storeThemeColor(_ color: LuskoWebRGB?, dark: Bool) {
        let key = Self.themeKey(recordID, dark: dark)
        if let color {
            if defaults.string(forKey: key) != color.hex { defaults.set(color.hex, forKey: key) }
        } else if defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }

    var icon: Data? { defaults.data(forKey: Self.iconKey(recordID)) }

    func storeIcon(_ data: Data) {
        guard data.count <= Self.maxIconBytes, defaults.data(forKey: Self.iconKey(recordID)) != data else { return }
        defaults.set(data, forKey: Self.iconKey(recordID))
    }
}
