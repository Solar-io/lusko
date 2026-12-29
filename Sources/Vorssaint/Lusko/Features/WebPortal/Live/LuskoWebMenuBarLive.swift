// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A site's own menu bar icon and the one place the site opens: a panel that drops from that icon
// (WEB-PORTAL-REDESIGN §0, solar.io 2026-12-20: "the only 'window' ... is one attached to the menubar tied to the icon.
// Each site has its own window."). One `NSStatusItem` per site set to Own icon; a site in Lusko's menu, or off the
// menu bar, opens the same panel under Lusko's own icon. There is no free-standing site window and no rail.
// APP-ONLY (Live/ is not in the test build); every decision it makes is in `LuskoWebMenuBarModel` and
// `LuskoStatusItemSet`, which are.
//
// Driven from `LuskoStatusItemPlan.wanted()`, reconciled whenever the portal's session set changes (add / remove /
// edit a site, config reload, feature installed or uninstalled).

import AppKit
import SwiftUI

extension LuskoWebPortalFeature {
    static func sync() {
        // `FeatureRuntime` is "main thread only, like the services it drives"
        // (`App/FeatureRuntime.swift:10-11`).
        MainActor.assumeIsolated {
            // §7.3: Web Portal's own globe (Own icon or a Lusko-menu row) goes; each site is its own icon now.
            clearPortalPlacement(in: .standard)
            let service = LuskoWebPortalService.shared
            service.showSettingsPage = { LuskoAppWindow.openItemPage(LuskoWebPortalFeature.descriptor.id) }
            service.syncWithPreferences()
            LuskoWebMenuBar.shared.start()
            LuskoWebPanels.start()
            LuskoWebPanels.reopenPinnedAtLaunch()
            // Launcher apps were removed; trash any left by an older build, once.
            LuskoLauncherCleanup.runAtLaunch()
        }
    }
}

// MARK: - Icons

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

    /// The screen frame of a site's own icon, when it has one.
    func iconFrame(for recordID: String) -> CGRect? {
        items.handles.values.first { $0.recordID == recordID }?.buttonFrame
    }

    /// Redraws one site's icon (its logo may have arrived) without a reconcile.
    func refreshIcon(for recordID: String) {
        items.handles.values.first { $0.recordID == recordID }?.refreshImage()
    }
}

/// One live icon: the `NSStatusItem` and its menu. The panel belongs to `LuskoWebPanels`.
@MainActor
final class LuskoWebStatusItem: NSObject {
    private var slot: LuskoStatusItemSlot
    private var statusItem: NSStatusItem?

    var recordID: String { slot.instanceID }
    private var session: LuskoWebSession? {
        LuskoWebPortalService.shared.session(for: recordID)
    }

    var buttonFrame: CGRect? { statusItem?.button?.window?.frame }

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
            button.imagePosition = .imageOnly
        }
        statusItem = item
        refresh(slot: slot)
    }

    func refresh(slot: LuskoStatusItemSlot) {
        self.slot = slot
        guard let button = statusItem?.button else { return }
        let name = session?.record.displayName ?? slot.title
        if let session {
            button.image = LuskoWebSiteIcon.menuBarImage(for: session)
        }
        button.toolTip = name
        button.setAccessibilityLabel(name)
    }

    func refreshImage() { refresh(slot: slot) }

    func dispose() {
        LuskoWebPanels.hide(recordID, refreshIcon: false)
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
        if click == .left {
            LuskoWebPanels.toggle(recordID, anchor: sender.window?.frame)
        } else {
            showMenu(from: sender)
        }
    }

    // MARK: Menu

    private func showMenu(from button: NSStatusBarButton) {
        guard let session else { return }
        let menu = NSMenu()
        let name = session.record.displayName
        for entry in LuskoWebMenuBarModel.menu(for: session.record,
                                               selectedEnvironmentID: session.selectedEnvironmentID) {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .environments(let choices):
                let parent = NSMenuItem(title: entry.title(siteName: name) ?? "", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for choice in choices {
                    let item = NSMenuItem(title: LuskoToolWords.shownName(choice.name),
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
                let item = NSMenuItem(title: entry.title(siteName: name) ?? "",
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
        case .open: return #selector(openSite)
        case .reload: return #selector(reload)
        case .openInBrowser: return #selector(openInBrowser)
        case .editInSettings: return #selector(editInSettings)
        case .environments, .separator: return nil
        }
    }

    @objc private func openSite() {
        LuskoWebPanels.show(recordID, anchor: buttonFrame)
    }

    @objc private func reload() {
        guard let session else { return }
        if let controller = session.controller as? LuskoWebViewController, controller.isWarm {
            controller.reload()
        } else {
            session.warm()
        }
    }

    @objc private func selectEnvironment(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        session?.selectEnvironment(id)
    }

    @objc private func openInBrowser() {
        guard let session else { return }
        let current = (session.controller as? LuskoWebViewController)?.currentURL
        guard let url = current ?? session.environment?.url else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func editInSettings() {
        LuskoWebPanels.hide(recordID)
        LuskoWebPortalService.shared.requestEdit(recordID)
    }
}

// MARK: - Panels

/// The one place a site opens. One panel per site, at most, hosting the site's existing session: no second
/// `WKWebView` and no second data store. Opening warms the session; closing hands the teardown to the site's own
/// "When closed" choice.
@MainActor
enum LuskoWebPanels {
    /// Posted when a panel opens or closes, so the settings page and Lusko's menu can show what is open.
    static let didChange = Notification.Name("cloud.noet.lusko.web-panels-changed")

    private static var panels: [String: LuskoWebSitePanel] = [:]
    /// When a panel last closed because it lost key. The icon click that caused that arrives next and must not
    /// reopen it.
    private static var resignClosedAt: [String: Date] = [:]
    private static var observer: (any NSObjectProtocol)?

    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: LuskoWebPortalService.sessionsDidChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { reconcile() }
            }
    }

    static var openRecordIDs: Set<String> { Set(panels.keys) }

    static func state(_ recordID: String) -> LuskoWebMenuBarModel.PanelState {
        guard let sitePanel = panels[recordID] else { return .closed }
        return LuskoWebMenuBarModel.panelState(isVisible: sitePanel.panel.isVisible,
                                               isKey: sitePanel.hasKey,
                                               isPinned: sitePanel.isPinned)
    }

    /// Every screen, main screen first, for `LuskoWebPanelPlacement`.
    fileprivate static var screens: [LuskoWebPanelPlacement.Screen] {
        NSScreen.screens.map { LuskoWebPanelPlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    /// A left click on the site's icon (or its row in Lusko's menu).
    static func toggle(_ recordID: String, anchor: CGRect?) {
        if let closed = resignClosedAt[recordID], Date().timeIntervalSince(closed) < 0.3 { return }
        switch LuskoWebMenuBarModel.route(.left, panel: state(recordID)) {
        case .open, .bringForward: show(recordID, anchor: anchor)
        case .hide: hide(recordID)
        case .showMenu: break
        }
    }

    /// Opens the site's panel, or brings it forward. With no anchor it drops from the site's own icon when it has
    /// one, otherwise from Lusko's icon.
    static func show(_ recordID: String, anchor: CGRect? = nil, activate: Bool = true) {
        guard let session = LuskoWebPortalService.shared.session(for: recordID) else { return }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        (session.controller as? LuskoWebViewController)?.retryIfUnreachable()
        if let existing = panels[recordID] {
            existing.panel.makeKeyAndOrderFront(nil)
            return
        }
        let icon = anchor ?? LuskoWebMenuBar.shared.iconFrame(for: recordID) ?? appDelegate()?.luskoStatusButtonFrame
        // The site's own size, shrunk to the screen when the screen is smaller. A pinned panel opens where it was
        // left, when that is still on a screen.
        let frame = LuskoWebMenuBarModel.openFrame(for: session.record, icon: icon, screens: screens)
        let sitePanel = LuskoWebSitePanel(session: session, frame: frame, anchor: icon)
        panels[recordID] = sitePanel
        if activate { sitePanel.panel.makeKeyAndOrderFront(nil) } else { sitePanel.panel.orderFrontRegardless() }
        LuskoWebPortalService.shared.rememberPanel(recordID, open: true)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    private static var didReopen = false

    /// Once per launch: the sites that were pinned and open when Lusko quit open again, without taking the keyboard
    /// from whatever the user is doing.
    static func reopenPinnedAtLaunch() {
        guard !didReopen, LuskoWebPortalService.shared.isRunning else { return }
        didReopen = true
        let ids = LuskoWebMenuBarModel.reopenAtLaunch(LuskoWebPortalService.shared.records)
        guard !ids.isEmpty else { return }
        // After the status items exist, so the fallback position can hang off the site's own icon.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for id in ids { show(id, activate: false) }
            }
        }
    }

    static func hide(_ recordID: String, refreshIcon: Bool = true) {
        guard let sitePanel = panels.removeValue(forKey: recordID) else { return }
        sitePanel.close()
        LuskoWebPortalService.shared.rememberPanel(recordID, open: false)
        // The page may have offered its logo meanwhile: the icon picks it up.
        if refreshIcon { LuskoWebMenuBar.shared.refreshIcon(for: recordID) }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    fileprivate static func resigned(_ recordID: String) {
        resignClosedAt[recordID] = Date()
        hide(recordID)
    }

    /// Panels whose site is gone (removed, or the portal uninstalled) close. The others follow their site's record: a
    /// new size, or Keep on top switched on or off (from Settings or from the panel itself).
    static func reconcile() {
        for (id, sitePanel) in panels {
            if LuskoWebPortalService.shared.session(for: id) == nil || !sitePanel.followRecord() {
                hide(id)
            }
        }
    }
}

@MainActor
private final class LuskoWebSitePanel: NSObject, NSWindowDelegate {
    let panel: LuskoWebMenuBarPanel
    private let session: LuskoWebSession
    /// The icon it dropped from, so a new size re-places it under the same icon.
    private let anchor: CGRect?
    private var shownSize: LuskoWebPanelSize
    private var shownPinned: Bool
    private var closed = false
    private var moveSave: DispatchWorkItem?

    init(session: LuskoWebSession, frame: CGRect, anchor: CGRect?) {
        self.session = session
        self.anchor = anchor
        shownSize = session.record.panelSize
        shownPinned = session.record.keepOnTop
        panel = LuskoWebMenuBarPanel(
            content: NSHostingView(rootView: LuskoWebPanelView(session: session, isDetached: false)),
            frame: frame)
        super.init()
        panel.delegate = self
        panel.setLayer(LuskoWebMenuBarModel.layer(isPinned: shownPinned))
        let id = session.record.id
        panel.onEscape = { LuskoWebPanels.hide(id) }
    }

    var isPinned: Bool { session.record.keepOnTop }

    /// The panel, or the sign-in sheet on it, has the keyboard.
    var hasKey: Bool { panel.isKeyWindow || panel.attachedSheet?.isKeyWindow == true }

    /// Applies an edited record. False when the panel should close: it was just unpinned while another window has the
    /// keyboard, which is where clicking away would have left an unpinned panel.
    func followRecord() -> Bool {
        let record = session.record
        if record.panelSize != shownSize {
            shownSize = record.panelSize
            let icon = anchor ?? LuskoWebMenuBar.shared.iconFrame(for: record.id)
            // A pinned panel keeps its top-left where the user put it.
            let moved = record.keepOnTop ? LuskoWebPanelPoint(CGPoint(x: panel.frame.minX, y: panel.frame.maxY)) : nil
            let frame = LuskoWebPanelPlacement.pinnedFrame(savedTopLeft: moved?.cgPoint, icon: icon,
                                                           screens: LuskoWebPanels.screens,
                                                           size: record.panelSize.size)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                panel.setFrame(frame, display: true)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(frame, display: true)
                }
            }
        }
        if record.keepOnTop != shownPinned {
            shownPinned = record.keepOnTop
            panel.setLayer(LuskoWebMenuBarModel.layer(isPinned: shownPinned))
            if !hasKey, LuskoWebMenuBarModel.closesWithoutKey(isPinned: shownPinned,
                                                             hasSheet: panel.attachedSheet != nil,
                                                             isHeld: LuskoMenuBarPanelHold.isHeld) {
                return false
            }
        }
        return true
    }

    func close() {
        guard !closed else { return }
        closed = true
        moveSave?.cancel()
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
        // Keep-loaded decides what happens to the web view (per site).
        session.windowDidDisappear()
    }

    /// A pinned panel dragged by its top bar: its position is saved once it has stopped moving.
    func windowDidMove(_ notification: Notification) {
        guard isPinned, !closed else { return }
        moveSave?.cancel()
        let id = session.record.id
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isPinned, !self.closed else { return }
                LuskoWebPortalService.shared.rememberPanel(
                    id, topLeft: CGPoint(x: self.panel.frame.minX, y: self.panel.frame.maxY))
            }
        }
        moveSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Kept on top, it stays when you click away. A sign-in sheet on the panel takes key; the panel stays.
        guard LuskoWebMenuBarModel.closesWithoutKey(isPinned: isPinned,
                                                    hasSheet: panel.attachedSheet != nil,
                                                    isHeld: LuskoMenuBarPanelHold.isHeld) else { return }
        LuskoWebPanels.resigned(session.record.id)
    }
}

/// The borderless, rounded, shadowed panel a site (or a menu bar tool) lives in. Not an `NSPopover`: its anchor
/// comes from the status button, which macOS 26 hosts out of process, and that anchor is unreliable. Positioned by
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

    /// A site panel's layer follows Keep on top (`LuskoWebMenuBarModel.layer`).
    func setLayer(_ layer: LuskoWebMenuBarModel.Layer) {
        switch layer {
        case .dropDown: level = .popUpMenu
        case .floating: level = .floating
        }
    }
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

// MARK: - Site icon images

/// A site's icon as an image: its logo in colour, a template letter tile, or a symbol from the config file
/// (`LuskoWebMenuBarModel.icon`).
@MainActor
enum LuskoWebSiteIcon {
    static func choice(for session: LuskoWebSession) -> LuskoWebMenuBarModel.Icon {
        LuskoWebMenuBarModel.icon(for: session.record, hasLogo: logo(for: session) != nil) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
    }

    static func logo(for session: LuskoWebSession) -> NSImage? {
        let data = (session.controller as? LuskoWebViewController)?.iconData ?? session.chromeCache.icon
        return data.flatMap(NSImage.init(data:)).flatMap { $0.isValid ? $0 : nil }
    }

    static func menuBarImage(for session: LuskoWebSession) -> NSImage? {
        let side: CGFloat = 18
        switch choice(for: session) {
        case .logo:
            guard let logo = logo(for: session) else { return nil }
            let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).addClip()
                logo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            image.isTemplate = false
            image.accessibilityDescription = session.record.displayName
            return image
        case .letter(let letters):
            let image = letterTile(letters, side: side)
            image.accessibilityDescription = session.record.displayName
            return image
        case .symbol(let name):
            let image = NSImage(systemSymbolName: name, accessibilityDescription: session.record.displayName)
            image?.isTemplate = true
            return image
        }
    }

    /// A rounded tile with the letters knocked out, as a template image so the menu bar tints it.
    static func letterTile(_ letters: String, side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let tile = rect.insetBy(dx: 1, dy: 1)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: tile, xRadius: 4, yRadius: 4).fill()
            let font = NSFont.systemFont(ofSize: letters.count > 1 ? side * 0.42 : side * 0.56, weight: .bold)
            let text = NSAttributedString(string: letters.uppercased(), attributes: [
                .font: font, .foregroundColor: NSColor.black,
            ])
            let size = text.size()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            text.draw(at: NSPoint(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2))
            return true
        }
        image.isTemplate = true
        return image
    }
}
