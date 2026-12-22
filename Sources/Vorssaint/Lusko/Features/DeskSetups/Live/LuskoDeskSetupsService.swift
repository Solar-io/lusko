// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The one owner of Desk setups' runtime state: saving, restoring and the shortcuts. APP-ONLY. The decisions are
// `LuskoDeskRestoreSession` and `LuskoDeskPlacement`; windows are moved by Window layout's mover.
//
// This file is also `LuskoDeskSetupsFeature`'s `sync()` witness, so `LuskoRegistry.bindings` reaches it.

import AppKit
@preconcurrency import ApplicationServices

extension LuskoDeskSetupsFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoDeskSetupsService.shared.sync() }
    }
}

@MainActor
final class LuskoDeskSetupsService: ObservableObject {
    static let shared = LuskoDeskSetupsService()

    @Published private(set) var setups: [LuskoDeskSetup] = []
    /// The note of the last restore that left something behind, by setup id.
    @Published private(set) var notes: [String: String] = [:]

    private let store = LuskoDeskSetupsStore()
    private let reader = DispatchQueue(label: "cloud.noet.lusko.deskSetups", qos: .userInitiated)
    private var session: LuskoDeskRestoreSession?
    /// Bumped to drop the restore in progress.
    private var generation = 0

    /// A move waiting to be checked, by the window's index in the setup.
    private struct Unchecked {
        let window: AXUIElement
        let frame: LuskoDeskRect
        let since: TimeInterval
        var retried = false
    }

    private var unchecked: [Int: Unchecked] = [:]

    private init() {}

    private var isInstalled: Bool { AppFeature.deskSetups.isAvailable }
    private var strings: LuskoDeskSetupsStrings { .current }

    func sync() {
        setups = store.load()
        if !isInstalled { cancel() }
        LuskoDeskSetupsHotkeyDriver.shared.sync(setups: isInstalled ? setups : [])
    }

    private func cancel() {
        generation += 1
        session = nil
        unchecked = [:]
    }

    // MARK: - Editing

    /// Saves the windows on screen as a new setup, or over `replacing`.
    func saveCurrent(replacing: String? = nil) {
        guard isInstalled, askForAccessibility() else { return }
        let apps = LuskoDeskSystem.apps()
        let monitors = LuskoDeskSystem.monitors()
        reader.async { [weak self] in
            let reading = LuskoDeskSystem.read(apps, visibleOnly: true, visibleSpaces: nil)
            DispatchQueue.main.async {
                self?.finishSave(reading.windows, monitors: monitors, replacing: replacing)
            }
        }
    }

    private func finishSave(_ live: [LuskoDeskLiveWindow], monitors: [LuskoDeskMonitor], replacing: String?) {
        let windows = LuskoDeskPlacement.capture(live, monitors: monitors)
        guard !windows.isEmpty else { return note(strings.nothingToSave) }
        var all = store.load()
        let name: String
        if let replacing {
            guard let index = all.firstIndex(where: { $0.id == replacing }) else { return }
            all[index].monitors = monitors
            all[index].windows = windows
            name = all[index].name
            notes[replacing] = nil
        } else {
            guard all.count < LuskoDeskSetupsDefaults.maximumSetups else { return note(strings.full) }
            name = LuskoDeskSetupsStore.nextName(all, name: strings.defaultName)
            let first = LuskoDeskSetupsDefaults.firstShortcut
            let shortcut = all.isEmpty && conflict(for: first, excluding: nil) == nil ? first.storageValue : nil
            all.append(LuskoDeskSetup(id: UUID().uuidString, name: name, shortcut: shortcut,
                                      monitors: monitors, windows: windows))
        }
        guard persist(all) else { return note(strings.saveFailed) }
        note(strings.saved(name))
    }

    @discardableResult
    private func persist(_ all: [LuskoDeskSetup]) -> Bool {
        guard store.save(all) else { return false }
        sync()
        return true
    }

    func rename(_ id: String, to name: String) {
        var all = store.load()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = all.firstIndex(where: { $0.id == id }),
              all[index].name != trimmed else { return }
        all[index].name = trimmed
        persist(all)
    }

    func delete(_ id: String) {
        cancel()
        notes[id] = nil
        persist(store.load().filter { $0.id != id })
    }

    /// Who else holds `shortcut`, or nil.
    func conflict(for shortcut: GlobalShortcut, excluding id: String?) -> String? {
        if let role = GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) {
            return role.title(L10n.shared.s)
        }
        if let window = WindowLayoutService.shared.shortcutConflictTitle(shortcut) { return window }
        if let setup = LuskoDeskSetupsStore.holder(of: shortcut, in: store.load(), excluding: id) { return setup.name }
        return LuskoShortcutOwners.holder(of: shortcut, deskSetups: [])
    }

    func setShortcut(_ shortcut: GlobalShortcut?, for id: String) {
        var all = store.load()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].shortcut = shortcut?.storageValue
        persist(all)
    }

    // MARK: - Restoring

    func restore(_ id: String) {
        // Pressed again while the same setup is still coming back.
        if session?.setup.id == id { return }
        guard isInstalled, askForAccessibility(), let setup = store.load().first(where: { $0.id == id }) else { return }
        cancel()
        // The monitor list is read at the press.
        let apps = LuskoDeskSystem.apps()
        let session = LuskoDeskRestoreSession(
            setup: setup, monitors: LuskoDeskSystem.monitors(), running: Set(apps.map(\.bundleID)),
            launching: Set(apps.filter(\.isLaunching).map(\.bundleID)),
            openClosedApps: LuskoDeskSetupsDefaults.openClosedApps(), now: ProcessInfo.processInfo.systemUptime)
        self.session = session
        notes[id] = nil
        let wanted = Set(setup.windows.map(\.app))
        for app in NSWorkspace.shared.runningApplications
        where app.isHidden && wanted.contains(app.bundleIdentifier ?? "") {
            app.unhide()
        }
        for app in session.appsToOpen { open(app, generation: generation) }
        tick(generation: generation)
    }

    /// Only what Launch Services knows by bundle id: a path from the file (an imported backup) is never opened.
    private func open(_ bundleID: String, generation: Int) {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
            session?.couldNotOpen(bundleID)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        workspace.openApplication(at: url, configuration: configuration) { [weak self] app, _ in
            guard app == nil else { return }
            DispatchQueue.main.async {
                guard self?.generation == generation else { return }
                self?.session?.couldNotOpen(bundleID)
            }
        }
    }

    /// Every half second until each window is accounted for and each move has been checked.
    private func tick(generation: Int) {
        guard generation == self.generation, let session else { return }
        checkMoves()
        guard self.session?.isFinished == false else {
            if unchecked.isEmpty { return finish() }
            return next(generation: generation)
        }
        let wanted = Set(session.setup.windows.map(\.app))
        let apps = LuskoDeskSystem.apps().filter { wanted.contains($0.bundleID) }
        let spaces = SpaceWindowBridge.topology()?.visibleSpaces
        reader.async { [weak self] in
            let reading = LuskoDeskSystem.read(apps, visibleOnly: false, visibleSpaces: spaces)
            DispatchQueue.main.async {
                self?.apply(reading, generation: generation)
            }
        }
    }

    private func next(generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.tick(generation: generation)
        }
    }

    private func apply(_ reading: LuskoDeskReading, generation: Int) {
        guard generation == self.generation, session != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let seen = LuskoDeskRestoreSession.Seen(windows: reading.windows, monitors: LuskoDeskSystem.monitors(),
                                                appsElsewhere: reading.appsElsewhere)
        for move in session?.step(seen, now: now) ?? [] {
            guard let element = reading.elements[move.window.key] else { continue }
            if reading.minimized.contains(move.window.key) {
                AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            let target = WindowLayoutFrame(origin: CGPoint(x: move.frame.x, y: move.frame.y),
                                           size: CGSize(width: move.frame.width, height: move.frame.height))
            if WindowLayoutService.shared.place(element, at: target, windowKey: move.window.key) {
                unchecked[move.index] = Unchecked(window: element, frame: move.frame, since: now)
            } else {
                session?.refused(move.index)
            }
        }
        next(generation: generation)
    }

    /// A second after a move, late enough for the mover's own retries and for an app restoring its own frames:
    /// a window that is not where it was sent (a minimum size, or a slow app) gets its frame once more.
    /// Each window is checked right after its own move, so one the person drags later is left alone.
    private func checkMoves() {
        let time = ProcessInfo.processInfo.systemUptime
        for (index, move) in unchecked where time - move.since >= 1 {
            unchecked[index] = nil
            guard let now = LuskoDeskSystem.frame(move.window) else { continue }
            let off = max(abs(now.x - move.frame.x), abs(now.y - move.frame.y))
            guard off > 2 else { continue }
            guard move.retried else {
                var size = CGSize(width: move.frame.width, height: move.frame.height)
                var point = CGPoint(x: move.frame.x, y: move.frame.y)
                if let value = AXValueCreate(.cgSize, &size) {
                    AXUIElementSetAttributeValue(move.window, kAXSizeAttribute as CFString, value)
                }
                if let value = AXValueCreate(.cgPoint, &point) {
                    AXUIElementSetAttributeValue(move.window, kAXPositionAttribute as CFString, value)
                }
                unchecked[index] = Unchecked(window: move.window, frame: move.frame, since: time - 0.5,
                                             retried: true)
                continue
            }
            // macOS nudges windows a few points (under the menu bar, say); only a window far off did not move.
            if off > 40 { session?.refused(index) }
        }
    }

    private func finish() {
        guard let session else { return }
        self.session = nil
        if let text = strings.note(session.outcomes) {
            notes[session.setup.id] = text
            note(text)
        }
    }

    private func note(_ message: String) {
        QuickToolHUD.show(icon: LuskoDeskSetupsFeature.descriptor.symbolName, message: message)
    }

    private func askForAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        note(strings.needsAccessibilityShort)
        Permissions.shared.requestAccessibility()
        Permissions.shared.openAccessibilitySettings()
        return false
    }
}
