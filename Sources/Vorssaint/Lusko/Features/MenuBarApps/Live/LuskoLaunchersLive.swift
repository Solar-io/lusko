// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Launchers in the menu bar, carried out: one `NSStatusItem` per launcher in
// `DefaultsKey.luskoMenuBarLaunchers`. A single launcher runs its item on click;
// a menu launcher pops up a menu of its items. Started and stopped by
// `LuskoMenuBarApps` so the app delegate needs no extra line.
// APP-ONLY (Live/ is not in the test build); the decisions are in
// `LuskoLauncherModel` and `LuskoLauncherRunner`, which are.

import AppKit

@MainActor
final class LuskoLaunchers {
    static let shared = LuskoLaunchers()

    private var lastApplied: String?
    private lazy var items = LuskoStatusItemSet<LuskoLauncherItemView>(
        make: { LuskoLauncherItemView(slot: $0) },
        update: { handle, _ in handle.refresh() },
        remove: { $0.dispose() })

    // MARK: Storage

    static func storedList() -> [LuskoLauncher] {
        LuskoLauncherModel.decode(UserDefaults.standard.string(forKey: DefaultsKey.luskoMenuBarLaunchers))
    }

    static func store(_ list: [LuskoLauncher]) {
        UserDefaults.standard.set(LuskoLauncherModel.encode(list), forKey: DefaultsKey.luskoMenuBarLaunchers)
        shared.reconcile()
    }

    static func launcher(id: String) -> LuskoLauncher? {
        storedList().first { $0.id.uuidString == id }
    }

    /// Saves a new order. macOS remembers each icon's position by autosave
    /// name, so forget those and rebuild the icons in the new order.
    static func reorder(_ list: [LuskoLauncher]) {
        for slot in LuskoLauncherModel.slots(for: list) {
            UserDefaults.standard.removeObject(
                forKey: StatusItemPlacementSupport.preferredPositionKey(for: slot.autosaveName))
        }
        shared.items.removeAll()
        store(list)
    }

    // MARK: Reconcile

    func reconcile() {
        let json = UserDefaults.standard.string(forKey: DefaultsKey.luskoMenuBarLaunchers)
        lastApplied = json
        items.apply(wanted: LuskoLauncherModel.slots(for: Self.storedList()))
    }

    /// Cheap enough to call on every defaults change.
    func reconcileIfChanged() {
        guard UserDefaults.standard.string(forKey: DefaultsKey.luskoMenuBarLaunchers) != lastApplied else { return }
        reconcile()
    }

    func stop() {
        lastApplied = nil
        items.removeAll()
    }
}

/// Icons for launchers and items, shared with the Settings card.
@MainActor
enum LuskoLauncherArt {
    static func image(for icon: LuskoLauncherIcon, item: LuskoLauncherItem? = nil,
                      size: CGFloat, template: Bool) -> NSImage? {
        let result: NSImage?
        switch icon.style {
        case .symbol:
            result = NSImage(systemSymbolName: icon.value, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "questionmark.square", accessibilityDescription: nil)
        case .image:
            result = NSImage(contentsOfFile: (icon.value as NSString).expandingTildeInPath)
        case .appIcon:
            result = item.flatMap(targetIcon)
        }
        guard let image = result?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: size, height: size)
        image.isTemplate = template && icon.style == .symbol
        return image
    }

    /// The target's own Finder icon (an app, file or folder).
    static func targetIcon(_ item: LuskoLauncherItem) -> NSImage? {
        switch item.kind {
        case .app:
            if item.target.hasPrefix("/") { return NSWorkspace.shared.icon(forFile: item.target) }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.target) else { return nil }
            return NSWorkspace.shared.icon(forFile: url.path)
        case .file, .folder, .scriptFile:
            return NSWorkspace.shared.icon(forFile: (item.target as NSString).expandingTildeInPath)
        case .url, .shell, .appleScript:
            return nil
        }
    }
}

/// Carries out an item. Anything that is not a script is handed to macOS;
/// a script runs off the main thread with a timeout.
@MainActor
enum LuskoLauncherActions {
    static func run(_ item: LuskoLauncherItem) {
        LuskoLauncherRunner.launch(item, store: LuskoLauncherApprovals.shared,
                                   confirm: { confirm(name: $0, command: $1) },
                                   perform: { perform($0, name: LuskoLauncherModel.displayName(of: item)) })
    }

    /// Shows the whole command; nothing runs unless the user says Run.
    private static func confirm(name: String, command: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Run \u{201C}\(name)\u{201D}?"
        alert.informativeText = "This item has not been run on this Mac yet (it may have come from an imported backup). It will run as you:"
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 140))
        text.string = command
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let scroll = NSScrollView(frame: text.frame)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func perform(_ plan: LuskoLauncherRunner.Plan, name: String) {
        switch plan {
        case .openApp(let identity):
            let url = LuskoMenuBarApps.url(for: identity)
            guard let url else { fail(name, "The app could not be found."); return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        case .open(let path):
            guard FileManager.default.fileExists(atPath: path) else { fail(name, "Nothing exists at \(path)."); return }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        case .process(let path, let arguments):
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = LuskoLauncherRunner.runProcess(path: path, arguments: arguments)
                guard let report = LuskoLauncherRunner.report(name: name, outcome) else { return }
                DispatchQueue.main.async { present(report.title, report.body) }
            }
        case .invalid(let reason):
            fail(name, reason)
        }
    }

    private static func fail(_ name: String, _ reason: String) {
        present("\(name) could not run", reason)
    }

    /// A small panel, not a notification: it cannot be lost to a denied
    /// notification permission or a Focus mode.
    static func present(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// One live icon.
@MainActor
final class LuskoLauncherItemView: NSObject {
    private let launcherID: String
    private var statusItem: NSStatusItem?

    init(slot: LuskoStatusItemSlot) {
        launcherID = slot.instanceID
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
        guard let button = statusItem?.button, let launcher = LuskoLaunchers.launcher(id: launcherID) else { return }
        button.image = LuskoLauncherArt.image(for: launcher.icon, item: launcher.items.first,
                                              size: 18, template: true)
        button.toolTip = launcher.name
    }

    func dispose() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let launcher = LuskoLaunchers.launcher(id: launcherID) else { return }
        let rightClick = NSApp.currentEvent?.type == .rightMouseUp
        switch LuskoLauncherModel.route(launcher) {
        // Right-click on a single launcher still opens its menu, so it can be managed.
        case .run(let item) where !rightClick: LuskoLauncherActions.run(item)
        case .run, .showMenu, .showEmptyHint: showMenu(launcher, from: sender)
        }
    }

    private func showMenu(_ launcher: LuskoLauncher, from button: NSStatusBarButton) {
        let menu = NSMenu()
        for item in launcher.items {
            let row = NSMenuItem(title: LuskoLauncherModel.displayName(of: item),
                                 action: #selector(runItem(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = item.id.uuidString
            row.image = LuskoLauncherArt.image(for: item.icon, item: item, size: 16, template: true)
            menu.addItem(row)
        }
        if launcher.items.isEmpty {
            let hint = NSMenuItem(title: "No items yet", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(.separator())
        let edit = NSMenuItem(title: "Edit Launchers\u{2026}", action: #selector(editLaunchers), keyEquivalent: "")
        edit.target = self
        menu.addItem(edit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func runItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let item = LuskoLaunchers.launcher(id: launcherID)?.items.first(where: { $0.id.uuidString == raw })
        else { return }
        LuskoLauncherActions.run(item)
    }

    @objc private func editLaunchers() {
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}

/// This Mac's approvals, in a key that is neither registered nor exported.
final class LuskoLauncherApprovals: LuskoLauncherRunner.ApprovalStore {
    static let shared = LuskoLauncherApprovals()
    var approved: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.luskoLauncherApprovals) ?? [])
    }
    func approve(_ fingerprint: String) {
        UserDefaults.standard.set(Array(approved.union([fingerprint])).sorted(),
                                  forKey: DefaultsKey.luskoLauncherApprovals)
    }
}
