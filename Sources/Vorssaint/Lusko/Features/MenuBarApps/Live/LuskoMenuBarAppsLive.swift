// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Apps in the menu bar, carried out: one `NSStatusItem` per entry in
// `DefaultsKey.luskoMenuBarApps`, showing the app's own icon. Left click
// launches the app or brings it forward; right click opens a small menu.
// A Lusko item's icon follows its kind: an app opens its window, a utility with
// a panel section shows it in a popover, any other utility toggles and dims
// while it is off.
// APP-ONLY (Live/ is not in the test build); every decision it makes is in
// `LuskoMenuBarAppsModel` and `LuskoStatusItemSet`, which are.
//
// Autosave names come from the shared slot (`mixer.status.menubar.app/<id>`),
// so macOS remembers each icon's position per app. Like the web app items,
// visibility is not forced off anywhere: if macOS withholds the app's status
// items (System Settings > Menu Bar), it withholds these with the rest.

import AppKit
import SwiftUI

@MainActor
final class LuskoMenuBarApps {
    static let shared = LuskoMenuBarApps()

    private var observer: (any NSObjectProtocol)?
    private var lastApplied: [String]?
    private lazy var items = LuskoStatusItemSet<LuskoMenuBarAppItem>(
        make: { LuskoMenuBarAppItem(slot: $0, identity: LuskoMenuBarApps.identity(for: $0)) },
        update: { item, _ in item.refresh() },
        remove: { $0.dispose() })

    /// Idempotent. The first call subscribes to preference changes (Settings,
    /// a backup import); every call reconciles.
    func start() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reconcileIfChanged()
                        self?.refreshDimming()
                        LuskoLaunchers.shared.reconcileIfChanged()
                    }
                }
        }
        reconcile()
        LuskoLaunchers.shared.reconcile()
    }

    func stop() {
        LuskoLaunchers.shared.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        lastApplied = nil
        items.removeAll()
    }

    // MARK: List

    static func storedList() -> [String] {
        UserDefaults.standard.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? []
    }

    static func store(_ list: [String]) {
        UserDefaults.standard.set(list, forKey: DefaultsKey.luskoMenuBarApps)
    }

    /// Gives a Lusko tool its own icon through the placement lists, so the item
    /// can never be in the Lusko menu as well.
    static func add(toolEntry entry: String) {
        if let tool = LuskoMenuBarTools.tool(forEntry: entry), let itemID = tool.itemID,
           LuskoMenuPlacement.set(.ownIcon, for: itemID) {
            shared.reconcile()
            return
        }
        store(LuskoMenuBarAppsModel.adding(entry, to: storedList()))
        shared.reconcile()
    }

    static func add(url: URL) {
        let identity = Bundle(url: url)?.bundleIdentifier ?? url.path
        store(LuskoMenuBarAppsModel.adding(identity, to: storedList()))
        shared.reconcile()
    }

    /// Saves a new order. macOS keeps each icon where it last sat, keyed by
    /// autosave name, so a bare reorder of the list would change nothing on
    /// screen: forget the remembered positions and rebuild the icons in the
    /// new order instead.
    static func reorder(_ list: [String]) {
        let slots = LuskoMenuBarAppsModel.slots(for: list) { $0 }
        for slot in slots {
            UserDefaults.standard.removeObject(
                forKey: StatusItemPlacementSupport.preferredPositionKey(for: slot.autosaveName))
        }
        shared.items.removeAll()
        store(list)
        shared.reconcile()
    }

    static func remove(_ identity: String) {
        // A Lusko item goes through the placement lists (Off), which also keeps
        // the older panel switch in step.
        if let itemID = tool(for: identity)?.itemID, LuskoMenuPlacement.set(.off, for: itemID) {
            shared.reconcile()
            return
        }
        store(LuskoMenuBarAppsModel.removing(identity, from: storedList()))
        shared.reconcile()
    }

    /// Where an entry's app is right now, or nil when it is gone.
    static func url(for identity: String) -> URL? {
        if identity.hasPrefix("/") {
            return FileManager.default.fileExists(atPath: identity)
                ? URL(fileURLWithPath: identity) : nil
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: identity)
    }

    static func runningApplication(for identity: String) -> NSRunningApplication? {
        if identity.hasPrefix("/") {
            return NSWorkspace.shared.runningApplications.first {
                $0.bundleURL?.path == identity
            }
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identity).first
    }

    /// Is the entry something to draw right now? An app that is gone, or a tool
    /// that is unknown or whose feature is not installed, is skipped (not erased).
    static func isPresent(_ identity: String) -> Bool {
        if LuskoMenuBarTools.isToolEntry(identity) {
            return LuskoMenuBarTools.isDrawable(entry: identity, featureAvailable: toolFeatureAvailable)
        }
        return url(for: identity) != nil
    }

    /// Installed, and runnable in this build (Cloud Mount without its helper draws no icon).
    static func toolFeatureAvailable(_ featureID: String) -> Bool {
        (AppFeature(rawValue: featureID)?.isAvailable ?? false) && LuskoBuildAvailability.canRunHere(featureID)
    }

    /// Keeps the toggle icons' dimming in step with their switches.
    private func refreshDimming() {
        for handle in items.handles.values { handle.refreshDimming() }
    }

    /// Opens the item's page in Lusko's sidebar, or Settings when the tool has no item.
    static func openSettings(for tool: LuskoMenuBarTools.Tool) {
        if LuskoNavRoute.openPage(forItemID: tool.featureID) { return }
        if let feature = AppFeature(rawValue: tool.featureID) {
            SettingsRouter.shared.request(feature.settingsDestination, targetFeature: feature)
        }
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    static func tool(for identity: String) -> LuskoMenuBarTools.Tool? {
        LuskoMenuBarTools.tool(forEntry: identity)
    }

    static func symbolName(for identity: String) -> String {
        tool(for: identity)?.symbolName ?? "app"
    }

    static func displayName(for identity: String) -> String {
        if LuskoMenuBarTools.isToolEntry(identity) {
            return tool(for: identity)?.title ?? identity
        }
        guard let url = url(for: identity) else { return identity }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }

    /// The slot's identity back from the list (the slot id is a lossy,
    /// path-safe spelling of it).
    private static func identity(for slot: LuskoStatusItemSlot) -> String {
        storedList().first { LuskoMenuBarAppsModel.instanceID(for: $0) == slot.instanceID }
            ?? slot.instanceID
    }

    // MARK: Reconcile

    /// What decides the icons: the list, without the tools that are not installed. Uninstalling a tool leaves the list
    /// as it was, so the list alone would keep its icon until the next launch.
    private static func drawable(_ list: [String]) -> [String] {
        list.filter { !LuskoMenuBarTools.isToolEntry($0) || isPresent($0) }
    }

    private func reconcileIfChanged() {
        guard Self.drawable(Self.storedList()) != lastApplied else { return }
        reconcile()
    }

    func reconcile() {
        let list = Self.storedList()
        lastApplied = Self.drawable(list)
        // Missing apps are skipped, not erased: an unmounted volume must not
        // cost the user their list. Settings shows them as "Not found".
        let present = LuskoMenuBarAppsModel.pruned(list) { Self.isPresent($0) }
        items.apply(wanted: LuskoMenuBarAppsModel.slots(for: present,
                                                        title: { Self.displayName(for: $0) },
                                                        symbol: { Self.symbolName(for: $0) }))
    }

    /// Is the point on the Scratchpad's own icon?
    func isOverScratchpadIcon(_ point: NSPoint) -> Bool {
        items.handles.values.contains { $0.isScratchpadIcon(at: point) }
    }

    // MARK: Add panel

    /// Choose one or more apps. The default location is /Applications.
    static func presentAddPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Apps to the Menu Bar"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { add(url: url) }
    }
}

/// One live icon.
@MainActor
final class LuskoMenuBarAppItem: NSObject, NSWindowDelegate {
    private let identity: String
    private var statusItem: NSStatusItem?
    /// Tool entries with a panel section: the panel shown under the icon.
    private var panel: LuskoWebMenuBarPanel?
    private var resignClosedAt: Date?

    init(slot: LuskoStatusItemSlot, identity: String) {
        self.identity = identity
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
        refresh()
    }

    func refresh() {
        guard let button = statusItem?.button else { return }
        let name = LuskoMenuBarApps.displayName(for: identity)
        // Time Zones draws the time itself, and keeps drawing it each minute.
        if let statusItem, LuskoMenuBarApps.tool(for: identity)?.featureID == LuskoTimeZonesFeature.id {
            LuskoTimeZonesService.shared.adopt(statusItem)
            return
        }
        // Share Files shows uploads there and takes dropped files.
        if let statusItem, LuskoMenuBarApps.tool(for: identity)?.featureID == LuskoShareFilesFeature.id {
            LuskoShareMenuBar.shared.adopt(statusItem)
            return
        }
        if LuskoMenuBarTools.isToolEntry(identity) {
            if let symbol = LuskoMenuBarApps.tool(for: identity)?.symbolName,
               let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name) {
                image.isTemplate = true
                button.image = image
            }
            button.toolTip = name
            refreshDimming()
            return
        }
        if let url = LuskoMenuBarApps.url(for: identity),
           let icon = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = false
            button.image = icon
        }
        button.toolTip = name
    }

    /// A toggle icon is dimmed while its feature is off.
    func refreshDimming() {
        guard let button = statusItem?.button,
              let tool = LuskoMenuBarApps.tool(for: identity),
              case .toggle(let featureID) = tool.behavior else { return }
        let engaged = LuskoMenuBarTools.isEngaged(keys: Self.switchKeys(featureID)) {
            UserDefaults.standard.bool(forKey: $0)
        }
        let dim = engaged == false
        if button.appearsDisabled != dim { button.appearsDisabled = dim }
    }

    private static func switchKeys(_ featureID: String) -> [String] {
        AppFeature(rawValue: featureID)?.enabledKeys ?? []
    }

    func isScratchpadIcon(at point: NSPoint) -> Bool {
        guard case .scratchpad? = LuskoMenuBarApps.tool(for: identity)?.behavior,
              let statusItem, statusItem.isVisible else { return false }
        return statusItem.button?.window?.frame.contains(point) == true
    }

    func dispose() {
        closePanel()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let click: LuskoMenuBarAppsModel.Click
        if event?.type == .rightMouseUp {
            click = .right
        } else if event?.modifierFlags.contains(.control) == true {
            click = .controlLeft
        } else {
            click = .left
        }
        if let tool = LuskoMenuBarApps.tool(for: identity) {
            switch LuskoMenuBarTools.route(click) {
            case .toggle: performTool(tool, from: sender)
            case .showMenu: showToolMenu(tool, from: sender)
            }
            return
        }
        let running = LuskoMenuBarApps.runningApplication(for: identity)
        switch LuskoMenuBarAppsModel.route(click, isRunning: running != nil) {
        case .launch: launch()
        case .activate: bringForward(running)
        case .showMenu: showMenu(from: sender, isRunning: running != nil)
        }
    }

    // MARK: Tools

    /// What a click on a tool icon does, by the tool's behavior.
    private func performTool(_ tool: LuskoMenuBarTools.Tool, from button: NSStatusBarButton) {
        switch tool.behavior {
        case .scratchpad, .panelSection:
            toggleTool(tool, from: button)
        case .openApp(let itemID):
            if LuskoAppLaunch.open(itemID) { return }
            // No window to open (not registered yet): the item's panel, else its page.
            if tool.panel != nil { toggleTool(tool, from: button) } else { LuskoMenuBarApps.openSettings(for: tool) }
        case .toggle(let featureID):
            let keys = Self.switchKeys(featureID)
            let changes = LuskoMenuBarTools.toggledValues(keys: keys) { UserDefaults.standard.bool(forKey: $0) }
            if changes.isEmpty {
                // Works on demand, so there is no switch to flip: show its page.
                LuskoMenuBarApps.openSettings(for: tool)
            } else {
                for (key, value) in changes { UserDefaults.standard.set(value, forKey: key) }
                refreshDimming()
            }
        }
    }

    private func toggleTool(_ tool: LuskoMenuBarTools.Tool, from button: NSStatusBarButton) {
        let section: LuskoMenuBarTools.PanelRef
        switch tool.behavior {
        case .scratchpad:
            ScratchpadService.shared.toggleFromMenuBar()
            return
        case .panelSection(LuskoTimeZonesFeature.id, _):
            // Its panel is as tall as its cities and opens from a shortcut too.
            LuskoTimeZonesPanelController.shared.toggle()
            return
        case .panelSection(LuskoShareFilesFeature.id, _):
            LuskoShareMenuBar.shared.toggle()
            return
        case .panelSection(let featureID, let panelSectionID):
            section = .init(featureID: featureID, panelSectionID: panelSectionID)
        case .openApp, .toggle:
            guard let fallback = tool.panel else { return }
            section = fallback
        }
        do {
            let panelSectionID = section.panelSectionID
            if panel != nil { closePanel(); return }
            // Clicking the icon while the panel is open first makes the panel
            // lose key (closing it), then delivers the click.
            if let closed = resignClosedAt, Date().timeIntervalSince(closed) < 0.3 { return }
            let content: AnyView
            if LuskoPanelSections.all.contains(where: { $0.panelSectionID == panelSectionID }),
               let surface = LuskoRegistry.panelSurface(forID: section.featureID) {
                content = surface.panelBody(panelSectionID: panelSectionID)
            } else if let upstream = LuskoOwnIconSection(rawValue: panelSectionID) {
                // The upstream sections hide themselves behind their old "show in
                // the panel" switch, which an Own icon turns off; draw the card.
                content = upstream.body
            } else {
                return
            }
            let size = CGSize(width: 380, height: 520)
            let screens = NSScreen.screens.map {
                LuskoWebPanelPlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame)
            }
            let frame = LuskoWebPanelPlacement.frame(icon: button.window?.frame, screens: screens, size: size)
            let body = ScrollView {
                content
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            let panel = LuskoWebMenuBarPanel(content: NSHostingView(rootView: body), frame: frame)
            panel.delegate = self
            panel.onEscape = { [weak self] in self?.closePanel() }
            self.panel = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func closePanel() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let resigned = notification.object as? NSPanel, resigned === panel else { return }
        // A section asked to stay open while it shows a system dialog (One-time codes' Touch ID or password
        // prompt). Keep the panel, and take key back when the dialog is done, unless the panel was closed meanwhile.
        if LuskoMenuBarPanelHold.isHeld {
            LuskoMenuBarPanelHold.whenReleased { [weak self, weak resigned] in
                guard let self, let resigned, resigned === self.panel, !resigned.isKeyWindow else { return }
                NSApp.activate(ignoringOtherApps: true)
                resigned.makeKeyAndOrderFront(nil)
            }
            return
        }
        resignClosedAt = Date()
        closePanel()
    }

    private func showToolMenu(_ tool: LuskoMenuBarTools.Tool, from button: NSStatusBarButton) {
        let menu = NSMenu()
        let current = tool.itemID.map { LuskoMenuPlacement.mode(for: $0) }
        for entry in LuskoMenuBarTools.menu(for: tool, current: current) {
            switch entry {
            case .separator: menu.addItem(.separator())
            case .open: menu.addItem(menuItem(entry, #selector(openTool)))
            case .settings: menu.addItem(menuItem(entry, #selector(openToolSettings)))
            case .header:
                let header = NSMenuItem(title: entry.title ?? "", action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
            case .placement(let mode, let isCurrent):
                let row = menuItem(entry, #selector(choosePlacement(_:)))
                row.representedObject = mode.rawValue
                row.state = isCurrent ? .on : .off
                menu.addItem(row)
            case .removeFromMenuBar: menu.addItem(menuItem(entry, #selector(removeFromMenuBar)))
            case .addApp, .showInFinder: break
            }
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openTool() {
        guard let tool = LuskoMenuBarApps.tool(for: identity), let button = statusItem?.button else { return }
        // Open opens, whatever the icon's click does (a toggle icon's click flips the switch).
        if case .toggle = tool.behavior { LuskoMenuBarApps.openSettings(for: tool); return }
        performTool(tool, from: button)
    }

    @objc private func openToolSettings() {
        guard let tool = LuskoMenuBarApps.tool(for: identity) else { return }
        LuskoMenuBarApps.openSettings(for: tool)
    }

    @objc private func choosePlacement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = LuskoMenuPlacementMode(rawValue: raw),
              let itemID = LuskoMenuBarApps.tool(for: identity)?.itemID else { return }
        // Deferred: choosing another mode tears this icon down.
        DispatchQueue.main.async {
            _ = LuskoMenuPlacement.set(mode, for: itemID)
            LuskoMenuBarApps.shared.reconcile()
        }
    }

    private func launch() {
        guard let url = LuskoMenuBarApps.url(for: identity) else { return }
        NSWorkspace.shared.openApplication(at: url,
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    private func bringForward(_ app: NSRunningApplication?) {
        guard let app else { launch(); return }
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
    }

    private func showMenu(from button: NSStatusBarButton, isRunning: Bool) {
        let menu = NSMenu()
        for entry in LuskoMenuBarAppsModel.menu(isRunning: isRunning) {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .open:
                menu.addItem(menuItem(entry, #selector(openApp)))
            case .showInFinder:
                menu.addItem(menuItem(entry, #selector(showInFinder)))
            case .removeFromMenuBar:
                menu.addItem(menuItem(entry, #selector(removeFromMenuBar)))
            case .addApp:
                menu.addItem(menuItem(entry, #selector(addApp)))
            case .settings, .header, .placement:
                break
            }
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func menuItem(_ entry: LuskoMenuBarAppsModel.MenuEntry, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: entry.title ?? "", action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openApp() {
        bringForward(LuskoMenuBarApps.runningApplication(for: identity))
    }

    @objc private func showInFinder() {
        guard let url = LuskoMenuBarApps.url(for: identity) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func removeFromMenuBar() {
        // Deferred: this item is torn down by the removal.
        let identity = identity
        DispatchQueue.main.async { LuskoMenuBarApps.remove(identity) }
    }

    @objc private func addApp() {
        DispatchQueue.main.async { LuskoMenuBarApps.presentAddPanel() }
    }
}

/// The upstream panel sections a tool icon can show in its popover, drawn as the
/// bare card. They are not `PanelSectionView`, which hides each of these behind
/// its "show in the panel" switch: an Own icon turns that switch off.
@MainActor
private enum LuskoOwnIconSection: String {
    case keepAwake, brightness, mixer = "mixer", wallpaper, toggles

    var body: AnyView {
        switch self {
        case .keepAwake: return AnyView(KeepAwakeCard(collapsible: false))
        case .brightness: return AnyView(BrightnessSection(collapsible: false))
        case .mixer:
            return AnyView(Group {
                if AppFeature.mixer.isAvailable { MixerSection(collapsible: false) }
                else { AudioPrioritySection(collapsible: false) }
            })
        case .wallpaper: return AnyView(WallpaperSection(collapsible: false))
        case .toggles: return AnyView(QuickTogglesSection(collapsible: false))
        }
    }
}
