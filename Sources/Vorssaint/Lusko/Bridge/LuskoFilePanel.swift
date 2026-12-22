// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AppKit

extension NSSavePanel {
    /// Opens attached to the window in use. A panel begun on its own can come up behind the Settings window, where the
    /// button or menu that opened it looks as if it did nothing.
    func beginOnKeyWindow(_ handler: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            beginSheetModal(for: window, completionHandler: handler)
        } else {
            begin(completionHandler: handler)
        }
    }
}
