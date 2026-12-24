// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Converter in the Command Bar: a "Convert Files…" row, and "Convert…" among a found file's actions (⌘K). Nothing shows
// while the tool is off. APP-ONLY.

import AppKit

@MainActor
enum LuskoConvertCommandBar {
    static let rowID = "action.convert.files"

    static func entries() -> [CommandBarEntry] {
        guard AppFeature.convert.isAvailable else { return [] }
        let words = LuskoConvertStrings.current
        return [CommandBarEntry(
            id: rowID, title: words.barTitle, subtitle: words.barSubtitle,
            // English words too, so "open converter" and "compress pdf" find it in any language.
            keywords: "\(words.title) converter open convert compress shrink merge pdf mp4 mp3 heic jpeg",
            icon: .symbol(LuskoConvertFeature.descriptor.symbolName),
            run: { _ in MainActor.assumeIsolated { openWithFinderSelection() } })]
    }

    /// With Finder in front, its selected files come along; macOS asks once whether Lusko may read them. Otherwise, or with
    /// nothing selected, the window just opens.
    private static func openWithFinderSelection() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return open([]) }
        DispatchQueue.global(qos: .userInitiated).async {
            let urls = FinderBridge.selectionURLs()
            DispatchQueue.main.async { MainActor.assumeIsolated { open(urls) } }
        }
    }

    /// Whether a row's file gets the action.
    static func takes(_ path: String?) -> Bool {
        guard AppFeature.convert.isAvailable, let path else { return false }
        return LuskoConvertKind.takes(URL(fileURLWithPath: path))
    }

    static func open(_ urls: [URL]) {
        // The bar closes first, so the window lands in front of it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated { LuskoConvertService.shared.open(urls: urls) }
        }
    }
}
