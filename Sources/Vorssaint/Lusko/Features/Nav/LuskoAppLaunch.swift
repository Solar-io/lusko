// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Open this item": the one door every surface calls. The sidebar's Open
// button, a menu row, an own menu bar icon and `mixer://open/tool/<id>` all ask
// `canOpen(id)` and call `open(id)`, so none of them depends on how an app is
// shown. The app window track registers each item's action at start-up;
// until it does, nothing can open and the callers simply hide their button.
//
// Foundation-only. Actions run where they are called from; a registered
// action that touches AppKit must hop to the main actor itself.

import Foundation

enum LuskoAppLaunch {
    /// What opening does, for callers that word a button ("Open", "Start").
    enum Opening: Equatable {
        /// A window of its own, created or brought forward.
        case window
        /// An overlay started from the item (Measure).
        case overlay
    }

    struct Action {
        let opening: Opening
        /// False while the item cannot open right now (not installed, say).
        let isAvailable: () -> Bool
        let perform: () -> Void

        init(opening: Opening = .window, isAvailable: @escaping () -> Bool = { true },
             perform: @escaping () -> Void) {
            self.opening = opening
            self.isAvailable = isAvailable
            self.perform = perform
        }
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var actions: [String: Action] = [:]

    /// Registers (or replaces) an item's open action.
    static func register(_ id: String, _ action: Action) {
        lock.lock()
        actions[id] = action
        lock.unlock()
    }

    static func unregister(_ id: String) {
        lock.lock()
        actions.removeValue(forKey: id)
        lock.unlock()
    }

    private static func action(for id: String) -> Action? {
        lock.lock()
        defer { lock.unlock() }
        return actions[id]
    }

    static func opening(for id: String) -> Opening? { action(for: id)?.opening }

    static func canOpen(_ id: String) -> Bool { action(for: id)?.isAvailable() ?? false }

    /// Opens the item. Returns false, doing nothing, when it cannot open.
    @discardableResult
    static func open(_ id: String) -> Bool {
        guard let action = action(for: id), action.isAvailable() else { return false }
        action.perform()
        return true
    }

    /// The page's status sentence for an app: what opening it does. A window only where one appears.
    static func openingSentence(_ opening: Opening?) -> String {
        switch opening {
        case .window:
            return "Opens in its own window. Double-click it in the sidebar to open it."
        case .overlay:
            return "Starts on screen, with no window of its own. Press Start, or double-click it in the sidebar."
        case nil:
            return "Its settings are below."
        }
    }
}

/// What "Start" on Capture+ does. It drives upstream's Screenshot tool, which the Essentials preset does not
/// install, and the capture service returns without a word when that tool is missing: so Start did nothing
/// at all. With the tool missing the person is told and offered Add Screenshot instead.
enum LuskoCaptureStart {
    enum Plan: Equatable {
        case capture
        case offerScreenshot
    }

    static func plan(screenshotInstalled: Bool) -> Plan {
        screenshotInstalled ? .capture : .offerScreenshot
    }

    static let alertTitle = "Capture+ needs the Screenshot tool"
    static let alertBody = "Capture+ takes its pictures with Screenshot, which is not added to Lusko yet. Add it and the capture starts right away."
    static let addButton = "Add Screenshot"
    static let cancelButton = "Not Now"
}
