// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the live half. APP-ONLY. It owns the one model the panel and the settings page share, tells it when time
// passes or the Mac travels, and draws the menu bar clock. Every decision is the model's (test-linked).
//
// One timer, once a minute, aimed at the start of the next minute each time so it never drifts, and only while
// something shows a time: the menu bar text or the open panel. Sleep, a changed clock, a new time zone and a new
// 12 or 24 hour setting all redraw at once instead of waiting for it.

import AppKit
import Combine

extension LuskoTimeZonesFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoTimeZonesService.shared.sync() }
    }
}

@MainActor
final class LuskoTimeZonesService: ObservableObject {
    static let shared = LuskoTimeZonesService()

    let model = LuskoTimeZonesModel()

    /// Hot key ids are per-process; 3900 is Time Zones' (Ask AI 3800, Desk setups from 3700).
    private let hotkey = QuickToolHotkey(id: 3900)
    /// True when the last `sync` could not register the combination, because another app has it.
    @Published private(set) var shortcutTaken = false

    /// The icon Lusko's menu bar tools made for this one. They own it; this only draws in it.
    private(set) weak var statusItem: NSStatusItem?
    private var drawn: LuskoTimeZonesMenuBarText?
    private var timer: Timer?
    private var isPanelOpen = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var settingsSink: AnyCancellable?

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoTimeZonesPanelController.shared.toggle() } }
    }

    // MARK: Installed or not

    func sync() {
        let isInstalled = AppFeature.timeZones.isAvailable
        LuskoTimeZonesPlacement.placeOnFirstInstall(isInstalled: isInstalled)
        shortcutTaken = !hotkey.sync(enabled: isInstalled && LuskoTimeZonesDefaults.hotkeyEnabled(),
                                     shortcut: LuskoTimeZonesDefaults.hotkey(),
                                     storageKey: LuskoTimeZonesDefaults.hotkeyShortcutKey)
        if isInstalled {
            observe()
            refresh()
        } else {
            LuskoTimeZonesPanelController.shared.close()
            stopObserving()
        }
        schedule()
    }

    private func observe() {
        guard observers.isEmpty else { return }
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { body() }
            }))
        }
        let center = NotificationCenter.default
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { [weak self] in self?.refresh() }
        on(center, .NSSystemClockDidChange) { [weak self] in self?.refresh() }
        on(center, .NSSystemTimeZoneDidChange) { [weak self] in self?.refresh() }
        on(center, NSLocale.currentLocaleDidChangeNotification) { [weak self] in self?.refresh() }
        // A settings backup that was imported.
        on(center, UserDefaults.didChangeNotification) { [weak self] in self?.model.reload() }
        settingsSink = model.$settings.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.draw()
                self?.schedule()
            }
        }
    }

    private func stopObserving() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        settingsSink = nil
    }

    // MARK: Time

    /// Reads the clock, the zone and the language again.
    func refresh() {
        NSTimeZone.resetSystemTimeZone()
        model.update(now: Date(), home: .current, locale: .current)
        draw()
        schedule()
    }

    func panelChanged(isOpen: Bool) {
        isPanelOpen = isOpen
        if isOpen { refresh() } else { schedule() }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard !observers.isEmpty, isPanelOpen || (statusItem != nil && drawn != nil) else { return }
        let next = Timer(fire: LuskoClockTimes.nextMinute(after: Date()), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.update(now: Date())
                self?.draw()
                self?.schedule()
            }
        }
        // In every mode, so the clock keeps going while a menu is open or the slider is dragged.
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    // MARK: The menu bar

    /// The menu bar tools made or refreshed the icon.
    func adopt(_ item: NSStatusItem) {
        statusItem = item
        draw(always: true)
        schedule()
    }

    private func draw(always: Bool = false) {
        guard let button = statusItem?.button else { return }
        let text = LuskoTimeZonesMenuBarText.make(settings: model.settings, now: model.now, format: model.format)
        // The same image again would redraw the menu bar on every display for nothing.
        guard always || text != drawn else { return }
        drawn = text
        let title = LuskoTimeZonesStrings.current.title
        if let text {
            button.image = LuskoTimeZonesMenuBarImage.image(for: text)
            button.toolTip = text.spoken
            button.setAccessibilityLabel("\(title), \(text.spoken)")
        } else {
            let image = NSImage(systemSymbolName: LuskoTimeZonesFeature.descriptor.symbolName,
                                accessibilityDescription: title)
            image?.isTemplate = true
            button.image = image
            button.toolTip = title
            button.setAccessibilityLabel(title)
        }
    }

    // MARK: Copying

    /// Puts the times on the clipboard, on upstream's one pasteboard lane so a stuck clipboard cannot freeze Lusko.
    func copyTimes(then done: @escaping @MainActor () -> Void) {
        let text = model.copyText
        GeneralPasteboardAccess.shared.async({
            NSPasteboard.general.clearContents()
            NSPasteboard.general.declareVorssaintSource()
            return NSPasteboard.general.setString(text, forType: .string)
        }, then: { copied in
            MainActor.assumeIsolated { if copied { done() } else { NSSound.beep() } }
        })
    }
}
