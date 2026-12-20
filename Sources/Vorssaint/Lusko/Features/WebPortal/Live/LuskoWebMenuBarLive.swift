// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A pinned web app's own menu bar icon, like MenuBarX: one `NSStatusItem` per
// record with `showInMenuBar`, left click toggles a transient popover hosting
// the app's EXISTING session, right click opens a small menu. APP-ONLY (Live/
// is not in the test build); every decision it makes is in
// `LuskoWebMenuBarModel` and `LuskoStatusItemSet`, which are.
//
// Driven from `LuskoStatusItemPlan.wanted()`, reconciled whenever the portal's
// session set changes (add / remove / toggle a record, config reload, feature
// installed or uninstalled). No upstream file is edited: `sync()` below is the
// feature's binding, reached through `LuskoRegistry.bindings`.

import AppKit
import SwiftUI

extension LuskoWebPortalFeature {
    static func sync() {
        // `FeatureRuntime` is "main thread only, like the services it drives"
        // (`App/FeatureRuntime.swift:10-11`).
        MainActor.assumeIsolated {
            LuskoWebPortalService.shared.syncWithPreferences()
            LuskoWebMenuBar.shared.start()
            // Launcher apps were removed; trash any left by an older build, once.
            LuskoLauncherCleanup.runAtLaunch()
        }
    }
}

@MainActor
final class LuskoWebMenuBar {
    static let shared = LuskoWebMenuBar()

    private var observer: (any NSObjectProtocol)?
    private lazy var items = LuskoStatusItemSet<LuskoWebStatusItem>(
        make: { LuskoWebStatusItem(slot: $0) },
        update: { $0.refresh(slot: $1) },
        remove: { $0.dispose() })

    /// Idempotent. The first call subscribes; every call reconciles.
    func start() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: LuskoWebPortalService.sessionsDidChange,
                object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reconcile() }
                }
        }
        reconcile()
    }

    func reconcile() {
        let service = LuskoWebPortalService.shared
        // A stopped portal contributes nothing, whatever the config says:
        // uninstalling takes every icon with it.
        let wanted = service.isRunning
            ? LuskoWebMenuBarModel.portalSlots(LuskoStatusItemPlan.wanted())
                .filter { service.session(for: $0.instanceID) != nil }
            : []
        items.apply(wanted: wanted)
    }
}

/// One live icon: the `NSStatusItem`, its popover and its menu.
@MainActor
final class LuskoWebStatusItem: NSObject, NSWindowDelegate {
    private var slot: LuskoStatusItemSlot
    private var statusItem: NSStatusItem?
    private var panel: LuskoWebMenuBarPanel?
    /// When the panel last closed because it lost key. The status-item click
    /// that caused that resign arrives next; it must not reopen the panel.
    private var resignClosedAt: Date?

    private var recordID: String { slot.instanceID }
    private var session: LuskoWebSession? {
        LuskoWebPortalService.shared.session(for: recordID)
    }

    init(slot: LuskoStatusItemSlot) {
        self.slot = slot
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = slot.autosaveName
        item.isVisible = true
        if let button = item.button {
            button.identifier = NSUserInterfaceItemIdentifier(slot.buttonIdentifier)
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        refresh(slot: slot)
    }

    func refresh(slot: LuskoStatusItemSlot) {
        self.slot = slot
        guard let button = statusItem?.button else { return }
        let symbol = LuskoWebMenuBarModel.symbol(for: slot.symbolName) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: slot.title)
        image?.isTemplate = true
        button.image = image
        button.toolTip = slot.title
    }

    func dispose() {
        closePopover()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let click: LuskoWebMenuBarModel.Click
        if event?.type == .rightMouseUp {
            click = .right
        } else if event?.modifierFlags.contains(.control) == true {
            click = .controlLeft
        } else {
            click = .left
        }
        switch LuskoWebMenuBarModel.route(click, windowIsOpen: LuskoWebWindows.isOpen(recordID)) {
        case .togglePopover: togglePopover(from: sender)
        case .focusWindow:
            if let session { LuskoWebWindows.open(session) }
        case .showMenu: showMenu(from: sender)
        }
    }

    // MARK: Panel

    private func togglePopover(from button: NSStatusBarButton) {
        if panel != nil { closePopover(); return }
        // Clicking the icon while the panel is open first makes the panel lose
        // key (closing it), then delivers the click: without this the click
        // would reopen what it just closed.
        if let closed = resignClosedAt, Date().timeIntervalSince(closed) < 0.3 { return }
        guard let session else { return }
        let screens = NSScreen.screens.map {
            LuskoWebPanelPlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let frame = LuskoWebPanelPlacement.frame(icon: button.window?.frame, screens: screens)
        // The SAME session as the window and the panel: no second WKWebView or
        // data store for this environment. Appearing warms it, disappearing
        // hands the teardown to the record's own keep-warm policy.
        let panel = LuskoWebMenuBarPanel(
            content: NSHostingView(rootView: LuskoWebPanelView(session: session, isDetached: false)),
            frame: frame)
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.closePopover() }
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func closePopover() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
        // Keep-warm decides what happens to the web view; a window that opened
        // meanwhile still owns the session's visibility.
        if !LuskoWebWindows.isOpen(recordID) { session?.windowDidDisappear() }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        resignClosedAt = Date()
        closePopover()
    }

    // MARK: Menu

    private func showMenu(from button: NSStatusBarButton) {
        guard let session else { return }
        closePopover()
        let menu = NSMenu()
        for entry in LuskoWebMenuBarModel.menu(for: session.record,
                                               selectedEnvironmentID: session.selectedEnvironmentID) {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .environments(let choices):
                let parent = NSMenuItem(title: entry.title ?? "", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for choice in choices {
                    let item = NSMenuItem(title: choice.name,
                                          action: #selector(selectEnvironment(_:)),
                                          keyEquivalent: "")
                    item.target = self
                    item.representedObject = choice.id
                    item.state = choice.isSelected ? .on : .off
                    sub.addItem(item)
                }
                parent.submenu = sub
                menu.addItem(parent)
            default:
                let item = NSMenuItem(title: entry.title ?? "",
                                      action: selector(for: entry), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func selector(for entry: LuskoWebMenuBarModel.MenuEntry) -> Selector? {
        switch entry {
        case .reload: return #selector(reload)
        case .openInWindow: return #selector(openInWindow)
        case .openInDefaultBrowser: return #selector(openInDefaultBrowser)
        case .quit: return #selector(quit)
        case .environments, .separator: return nil
        }
    }

    @objc private func reload() {
        guard let session else { return }
        if let controller = session.controller as? LuskoWebViewController, controller.isWarm {
            controller.reload()
        } else {
            session.warm()
        }
    }

    @objc private func openInWindow() {
        guard let session else { return }
        closePopover()
        LuskoWebWindows.open(session)
    }

    @objc private func selectEnvironment(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        session?.selectEnvironment(id)
    }

    @objc private func openInDefaultBrowser() {
        guard let url = session?.environment?.url else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

/// The borderless, rounded, shadowed panel a web app lives in. Not an
/// `NSPopover`: its anchor comes from the status button, which macOS 26 hosts
/// out of process, and that anchor is unreliable. Positioned by
/// `LuskoWebPanelPlacement`.
final class LuskoWebMenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(content: NSView, frame: CGRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let card = LuskoWebCardView(frame: NSRect(origin: .zero, size: frame.size))
        card.autoresizingMask = [.width, .height]
        content.frame = card.bounds
        content.autoresizingMask = [.width, .height]
        card.addSubview(content)
        contentView = card
    }

    // A borderless panel refuses key by default, and the web view needs it for
    // the keyboard.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// Rounded dark/light-following card; no vibrancy.
private final class LuskoWebCardView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = LuskoTheme.windowNS.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}
