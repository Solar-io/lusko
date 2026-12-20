// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §2.3, §2.4, §2.5). The members that upstream's four one-line delegations call, and the
// closures behind them. Foundation only, TEST-LINKED, and it names nothing but `ClipboardHistoryEntry`: two of the lines sit inside methods that
// `Tests/generate_sources.py` copies verbatim into fixtures, so this file has to compile in the test binary without the store or SwiftUI.
//
//   line 1  toggleHistoryWindow   -> `LuskoClipBridge.toggle()`   true means the organizer handled it
//   line 2  showHistoryWindow     -> `LuskoClipBridge.show()`     true means the organizer handled it
//   line 3  trimToLimit           -> `LuskoClipBridge.noteTrim`   what the cap is about to drop (so it is not read as a delete)
//   line 4  clearRecent           -> `LuskoClipBridge.noteClear`  what the person confirmed clearing
//
// EVERY ROUTE IS NIL UNLESS THE FEATURE IS INSTALLED AND ITS STORE OPENED. With a nil route lines 1 to 3 do nothing and the shortcut opens
// upstream's window, so uninstalling is upstream's own code path with nothing to undo, and a store that fails to open can never leave a dead
// shortcut (§2.4). Line 4 still runs when uninstalled: it keeps the cutoff so the next open applies it (§2.5).

import Foundation

/// What the service wires in once its store is open.
struct LuskoClipRoutes {
    var toggle: (() -> Bool)?
    var show: (() -> Bool)?
    /// Upstream's cap is about to drop these entries from its own list.
    var trim: (([UUID]) -> Void)?
    /// The person confirmed a Clear; everything unprotected at or before this instant goes.
    var clear: ((Date) -> Void)?
    /// QR: reads the formatting of an accepted copy (`LuskoClipBridgeRich.swift`). Nil when the feature keeps no formatting.
    var rich: LuskoClipRichCapture?

    init(toggle: (() -> Bool)? = nil, show: (() -> Bool)? = nil, trim: (([UUID]) -> Void)? = nil, clear: ((Date) -> Void)? = nil,
         rich: LuskoClipRichCapture? = nil) {
        self.toggle = toggle
        self.show = show
        self.trim = trim
        self.clear = clear
        self.rich = rich
    }
}

enum LuskoClipBridge {
    private static let lock = NSLock()
    private static var routes: LuskoClipRoutes?

    /// Tests swap these; the app uses the defaults.
    static var defaults: UserDefaults = .standard
    static var databaseExists: () -> Bool = {
        var info = stat()
        return lstat(LuskoClipPaths.live.database.path, &info) == 0
    }

    static var current: LuskoClipRoutes? {
        lock.lock(); defer { lock.unlock() }
        return routes
    }

    static var isEngaged: Bool { current != nil }

    static func install(_ new: LuskoClipRoutes) {
        lock.lock(); routes = new; lock.unlock()
    }

    /// Every closure back to nil: upstream's own behaviour, exactly.
    static func disengage() {
        lock.lock(); routes = nil; lock.unlock()
        disarm()
    }

    /// Opens the store, and only if that worked installs the routes. A failure leaves every route nil and hands the error back, so the shortcut
    /// keeps opening upstream's window (§2.4: a store failure can never leave a dead shortcut).
    @discardableResult
    static func engage<Opened>(opening: () throws -> Opened, routes build: (Opened) -> LuskoClipRoutes) -> Error? {
        do {
            let opened = try opening()
            install(build(opened))
            return nil
        } catch {
            disengage()
            return error
        }
    }

    // MARK: The four lines

    /// Line 1. True when the organizer opened or closed; false hands the key to upstream's window.
    static func toggle() -> Bool {
        guard LuskoClipDefaults.opensWithShortcut(defaults), let route = current?.toggle else { return false }
        return route()
    }

    /// Line 2.
    static func show() -> Bool {
        guard LuskoClipDefaults.opensWithShortcut(defaults), let route = current?.show else { return false }
        return route()
    }

    /// Line 3: the lists before and after the cap. What left is the cap's, not the person's.
    static func noteTrim(before: [ClipboardHistoryEntry], after: [ClipboardHistoryEntry]) {
        guard let route = current?.trim else { return }
        let kept = Set(after.map(\.id))
        let dropped = before.map(\.id).filter { !kept.contains($0) }
        if !dropped.isEmpty { route(dropped) }
    }

    /// Line 4: the cutoff is the newest `copiedAt` among the entries the confirmation counted, so "anything copied after this" survives (§6.3).
    static func noteClear(_ confirmed: [UUID: Date]) {
        guard let cutoff = confirmed.values.max() else { return }
        if let route = current?.clear {
            route(cutoff)
            return
        }
        // No route: uninstalled, or still opening. Keep the cutoff, but only when there is a database for it to apply to.
        guard databaseExists() else { return }
        let existing = defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double ?? 0
        defaults.set(max(existing, cutoff.timeIntervalSince1970), forKey: LuskoClipDefaults.pendingClearBeforeKey)
    }

    /// The Clear waiting for the next open. It is READ here and stays stored until `finishPendingClear` says it was carried out: a cutoff taken first and
    /// lost on the way would be a Clear the person confirmed that never happened.
    static func pendingClear() -> Date? {
        guard let seconds = defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// The stored Clear was applied: forget it. A cutoff that moved on since stays for the next open.
    static func finishPendingClear(_ applied: Date) {
        guard let seconds = defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) as? Double, seconds == applied.timeIntervalSince1970 else { return }
        defaults.removeObject(forKey: LuskoClipDefaults.pendingClearBeforeKey)
    }
}
