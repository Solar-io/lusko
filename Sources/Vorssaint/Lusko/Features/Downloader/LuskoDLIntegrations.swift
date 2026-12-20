// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D6 hookup. The Settings page's "Browser extension" and "Clipboard" sections as a model:
// what the page shows (the pairing token, whether the clipboard watcher is on) and what its
// buttons do (copy, make a new token, switch the watcher). The live pieces (token file,
// UserDefaults, NSPasteboard, the controller's `sync()`) arrive as closures in `Backend`, so
// the behaviour is testable without them.
//
// TEST-LINKED. No AppKit.

import Combine
import Foundation

enum LuskoDLIntegrationStrings {
    static let extensionSection = "Browser extension"
    static let extensionFootnote = "Making a new token signs out every browser that used the old one."
    static let tokenLabel = "Token"
    static let copied = "Copied"
    static let clipboardSection = "Clipboard"
    static let clipboardFootnote = "Off by default. When on, Lusko notices a copied link to a supported video site and offers to download it. Nothing is read from the clipboard while this is off."
}

final class LuskoDLIntegrationsModel: ObservableObject {
    struct Backend {
        var loadToken: () -> String
        var resetToken: () -> String
        var copy: (String) -> Void
        var loadClipboard: () -> LuskoDLClipboardSettings
        var saveClipboard: (LuskoDLClipboardSettings) -> Void
        /// Called after the clipboard setting is saved, so the poller starts or stops.
        var syncClipboard: () -> Void
    }

    @Published private(set) var token: String
    @Published private(set) var clipboardEnabled: Bool
    @Published private(set) var justCopied = false
    private let backend: Backend

    init(backend: Backend) {
        self.backend = backend
        token = backend.loadToken()
        clipboardEnabled = backend.loadClipboard().enabled
    }

    /// The token shortened for display (the Copy button carries the whole thing).
    var displayToken: String {
        guard token.count > 16 else { return token }
        return String(token.prefix(8)) + "\u{2026}" + String(token.suffix(8))
    }

    func copyToken() {
        backend.copy(token)
        justCopied = true
    }

    func resetToken() {
        token = backend.resetToken()
        justCopied = false
    }

    /// Saves only `enabled`; the mode and the site list the owner may have are kept.
    func setClipboardEnabled(_ on: Bool) {
        var settings = backend.loadClipboard()
        settings.enabled = on
        backend.saveClipboard(settings)
        backend.syncClipboard()
        clipboardEnabled = on
    }

    /// For previews and the renderer: fixed values, no storage.
    static func preview(token: String, clipboardEnabled: Bool) -> LuskoDLIntegrationsModel {
        var stored = LuskoDLClipboardSettings()
        stored.enabled = clipboardEnabled
        return LuskoDLIntegrationsModel(backend: Backend(
            loadToken: { token }, resetToken: { token }, copy: { _ in },
            loadClipboard: { stored }, saveClipboard: { stored = $0 }, syncClipboard: {}))
    }
}
