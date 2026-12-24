// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield: the live half. APP-ONLY. It hides and unhides apps, runs the chosen shortcuts, owns the shortcut key,
// the desktop cover and the menu bar shield that shows while it is on. Every decision is `LuskoShareShieldEngine`'s.

import AppKit
import Combine

extension LuskoShareShieldFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoShareShieldService.shared.sync() }
    }
}

@MainActor
final class LuskoShareShieldService: NSObject, ObservableObject {
    static let shared = LuskoShareShieldService()

    @Published private(set) var isOn = false
    @Published private(set) var problem: LuskoShareShieldEngine.Problem?
    /// True when the last `sync` could not register the combination, because another app has it.
    @Published private(set) var shortcutTaken = false

    private let hotkey = QuickToolHotkey(id: LuskoShareShieldDefaults.hotkeyID)
    private let system = LuskoShareShieldMac()
    private lazy var engine: LuskoShareShieldEngine = {
        let store = LuskoShareShieldJournalStore(
            file: LuskoConfigPaths.containerURL.appendingPathComponent("share-shield/journal.json"))
        let engine = LuskoShareShieldEngine(store: store, system: system, ownPID: getpid())
        engine.onChange = { [weak self] in MainActor.assumeIsolated { self?.publish() } }
        return engine
    }()
    private var statusItem: NSStatusItem?

    private override init() {
        super.init()
        hotkey.onPress = { MainActor.assumeIsolated { LuskoShareShieldService.shared.toggle() } }
    }

    func sync() {
        let isInstalled = AppFeature.shareShield.isAvailable
        if !isInstalled { engine.turnOff() }
        LuskoShareShieldPlacement.placeOnFirstInstall(isInstalled: isInstalled)
        shortcutTaken = !hotkey.sync(enabled: isInstalled && LuskoShareShieldDefaults.hotkeyEnabled(),
                                     shortcut: LuskoShareShieldDefaults.hotkey(),
                                     storageKey: LuskoShareShieldDefaults.hotkeyShortcutKey)
    }

    func toggle() {
        if engine.isOn {
            engine.turnOff()
        } else if AppFeature.shareShield.isAvailable {
            engine.turnOn(LuskoShareShieldSettings.read())
        }
    }

    /// At launch, installed or not: whatever a run that crashed left behind is put back.
    func recover() {
        engine.recover { pid in
            guard let other = NSRunningApplication(processIdentifier: pid) else { return false }
            return other.bundleIdentifier == Bundle.main.bundleIdentifier
        }
    }

    func restoreForTermination() {
        engine.restoreForTermination()
    }

    private func publish() {
        isOn = engine.isOn
        problem = engine.problem
        showStatusItem(isOn)
    }

    // MARK: The shield in the menu bar

    private func showStatusItem(_ shown: Bool) {
        guard shown else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let words = LuskoShareShieldStrings.current
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: words.isOn)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.title = " " + words.isOn
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = words.statusTooltip
        item.button?.setAccessibilityLabel(words.statusTooltip)
        item.button?.setAccessibilityIdentifier("shareShield.status")
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        statusItem = item
    }

    @objc private func statusClicked() {
        engine.turnOff()
    }
}

/// The real Mac behind the engine.
final class LuskoShareShieldMac: LuskoShareShieldSystem {
    /// How long quitting waits for the off shortcut; the next launch runs it again if this was not enough.
    private static let quitLimit: TimeInterval = 8

    private let shortcuts = LuskoShareShieldShortcutRunner()
    @MainActor private lazy var cover = LuskoShareShieldCover()

    func runningApps() -> [LuskoShareShieldRunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { running in
            guard let bundleID = running.bundleIdentifier, !running.isTerminated else { return nil }
            return LuskoShareShieldRunningApp(
                app: LuskoShareShieldApp(pid: running.processIdentifier, bundleID: bundleID, launched: running.launchDate),
                isHidden: running.isHidden)
        }
    }

    func hide(_ app: LuskoShareShieldApp) { NSRunningApplication(processIdentifier: app.pid)?.hide() }
    func unhide(_ app: LuskoShareShieldApp) { NSRunningApplication(processIdentifier: app.pid)?.unhide() }
    func coverDesktop() { MainActor.assumeIsolated { cover.show() } }
    func uncoverDesktop() { MainActor.assumeIsolated { cover.hide() } }

    func runShortcut(_ id: String, completion: @escaping (Bool) -> Void) {
        shortcuts.run(id, completion: completion)
    }

    func runShortcutAndWait(_ id: String) -> Bool {
        shortcuts.runAndWait(id, limit: Self.quitLimit)
    }
}
