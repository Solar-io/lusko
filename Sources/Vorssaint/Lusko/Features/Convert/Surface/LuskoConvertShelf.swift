// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Convert…" on the Shelf: a menu item on a file and a button in the footer. Each is one line in the Shelf's files; nothing
// shows while the tool is off. Both only open the Converter with the files, which stay on the Shelf as they are. APP-ONLY.

import AppKit
import SwiftUI

enum LuskoConvertShelf {
    @MainActor
    static func addItem(to menu: NSMenu, for urls: [URL]) {
        guard AppFeature.convert.isAvailable, urls.contains(where: LuskoConvertKind.takes) else { return }
        let words = LuskoConvertStrings.current
        let item = LuskoConvertShelfMenuItem(title: words.convertItem, action: #selector(LuskoConvertShelfMenuItem.convert),
                                             keyEquivalent: "")
        item.target = item
        item.urls = urls
        item.toolTip = words.shelfHelp
        menu.addItem(item)
    }
}

private final class LuskoConvertShelfMenuItem: NSMenuItem {
    var urls: [URL] = []

    @objc func convert() { MainActor.assumeIsolated { LuskoConvertService.shared.open(urls: urls) } }
}

/// Converts what is selected on the Shelf, or all of it, like the Shelf's own share button beside it.
struct LuskoConvertShelfButton<Face: View>: View {
    let isEnabled: Bool
    let urls: () -> [URL]
    @ViewBuilder let face: (_ hovered: Bool) -> Face
    @State private var hovering = false

    var body: some View {
        if AppFeature.convert.isAvailable {
            let hovered = hovering && isEnabled
            Button { LuskoConvertService.shared.open(urls: urls()) } label: { face(hovered) }
                .buttonStyle(.plain)
                .foregroundStyle(hovered ? Color.accentColor : Color.secondary)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
                .disabled(!isEnabled)
                .help(LuskoConvertStrings.current.shelfHelp)
                .accessibilityLabel(LuskoConvertStrings.current.convertItem)
        }
    }
}
