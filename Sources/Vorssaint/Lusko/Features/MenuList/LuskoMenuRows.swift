// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Lusko dropdown's rows, as data: which rows show, in what order, and what
// a click on each one does. Foundation-only, so the test binary drives the
// shipped code (`LuskoMonitorTests`). The view is `Lusko/Bridge/Menu/LuskoMenuList`.
//
// ORDER is `mixer.menuItems`. System Monitor is not a row: when it is in the
// list it is the card at the top, wherever the list has it. A row whose item is
// uninstalled or unknown is skipped and kept, so it comes back where it was
// when the item is installed again (build plan decision 4).

import Foundation

/// What clicking a row does.
enum LuskoMenuRowAction: Equatable {
    /// An app with a registered window: open it (`LuskoAppLaunch`).
    case openApp
    /// Drill into a panel section, by `PanelSectionID` raw value.
    case section(String)
    /// Drill into a tool the old Utilities grid hosted in the panel.
    case tool(LuskoMenuTool)
    /// Run it once and close the menu, as its Utilities tile did.
    case perform
    /// A plain utility: the row's switch turns it on and off.
    case toggle
    /// Nothing to do in the menu: open its page in Lusko.
    case settings
}

/// The tools the old Utilities grid opened inside the panel.
enum LuskoMenuTool: String, CaseIterable, Equatable {
    case clipboard, uninstaller, cleaner, urlCleaner, homebrew, media, windowLayout, appUpdates

    var itemID: String {
        switch self {
        case .clipboard: return "clipboardHistory"
        case .uninstaller: return "uninstaller"
        case .cleaner: return "cleaner"
        case .urlCleaner: return "urlCleaner"
        case .homebrew: return "homebrew"
        case .media: return "mediaTools"
        case .windowLayout: return "windowLayout"
        case .appUpdates: return "appUpdates"
        }
    }

    static func forItem(_ id: String) -> LuskoMenuTool? { allCases.first { $0.itemID == id } }
}

enum LuskoMenuRows {
    static let monitorID = LuskoMenuPlacement.LegacyMap.monitorID

    /// Utilities-grid tiles that ran something and closed the panel.
    static let performItems: Set<String> = ["screenshot", "screenOCR", "screenRecorder", "colorPicker", "cameraPreview",
                                            "scratchpad", "quickLauncher", "commandBar", "cleaningMode", "askAI"]

    /// Upstream sections that are one item each.
    private static let upstreamSections: [String: String] = [
        "keepAwake": "keepAwake", "brightness": "brightness", "mixer": "mixer", "audioPriority": "mixer",
        "quickToggles": "toggles", "wallpaper": "wallpaper",
    ]

    // MARK: Which rows

    /// Whether an item counts as installed. Most items follow their primary
    /// feature. System Monitor is there while any of its tabs is; the Volume
    /// mixer section also stands for Audio priority alone, as the old one did.
    static func isInstalled(_ itemID: String, isFeatureInstalled: (String) -> Bool) -> Bool {
        if itemID == monitorID { return LuskoMonitorTabs.hasAnyTab(isInstalled: isFeatureInstalled) }
        guard let item = LuskoNavCatalog.item(forID: itemID) else { return false }
        return isFeatureInstalled(item.primary)
    }

    /// The rows under the System Monitor card, in stored order. `canRun` is
    /// `LuskoBuildAvailability`: an item this build cannot run is skipped and
    /// kept, like an uninstalled one, so its page can say Off truthfully.
    static func rowIDs(stored: [String], isFeatureInstalled: (String) -> Bool,
                       canRun: (String) -> Bool = { _ in true }) -> [String] {
        var seen = Set<String>()
        return stored.filter { id in
            guard id != monitorID, seen.insert(id).inserted,
                  LuskoNavCatalog.item(forID: id)?.supportedPlacements.contains(.inMenu) == true,
                  canRun(id) else { return false }
            return isInstalled(id, isFeatureInstalled: isFeatureInstalled)
        }
    }

    /// Whether the System Monitor card shows.
    static func showsMonitor(stored: [String], isFeatureInstalled: (String) -> Bool) -> Bool {
        stored.contains(monitorID) && isInstalled(monitorID, isFeatureInstalled: isFeatureInstalled)
    }

    /// Items that could be added to the menu: installed, menu-capable, in
    /// neither list. Catalog order.
    static func addable(stored: [String], ownIcons: [String], isFeatureInstalled: (String) -> Bool,
                        canRun: (String) -> Bool = { _ in true }) -> [String] {
        LuskoNavCatalog.all.compactMap { item in
            guard item.supportedPlacements.contains(.inMenu), !stored.contains(item.id), !ownIcons.contains(item.id),
                  canRun(item.id),
                  isInstalled(item.id, isFeatureInstalled: isFeatureInstalled) else { return nil }
            return item.id
        }
    }

    // MARK: Reordering

    /// Moves rows the way `List.onMove` describes, over the rows the user can
    /// see, and writes them back into the stored list. Entries the user cannot
    /// see (System Monitor, uninstalled or unknown items) keep their slots.
    static func reordered(stored: [String], visible: [String], from source: IndexSet, to destination: Int) -> [String] {
        var moved = visible
        let picked = source.sorted().filter { moved.indices.contains($0) }.map { visible[$0] }
        for index in source.sorted(by: >) where moved.indices.contains(index) { moved.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        let insertAt = max(0, min(moved.count, destination - before))
        moved.insert(contentsOf: picked, at: insertAt)

        let visibleSet = Set(visible)
        var next = moved.makeIterator()
        return stored.map { id in visibleSet.contains(id) ? (next.next() ?? id) : id }
    }

    // MARK: What a click does

    /// Apps with a panel of their own in the menu: a number, a button and the ways into the window.
    static let panelApps: Set<String> = [LuskoMenuTool.cleaner.itemID]

    /// `canOpen` is `LuskoAppLaunch.canOpen`: once an app registers a window,
    /// its row opens that window instead of drilling in.
    static func action(for itemID: String, canOpen: (String) -> Bool) -> LuskoMenuRowAction {
        guard let item = LuskoNavCatalog.item(forID: itemID) else { return .settings }
        if item.isApp, canOpen(itemID), !panelApps.contains(itemID) { return .openApp }
        if let section = panelSectionID(for: itemID) { return .section(section) }
        if let tool = LuskoMenuTool.forItem(itemID) { return .tool(tool) }
        if performItems.contains(itemID) { return .perform }
        if canOpen(itemID) { return .openApp }
        if let feature = AppFeature(rawValue: item.primary), !feature.enabledKeys.isEmpty { return .toggle }
        return .settings
    }

    /// The panel section a row drills into, if it has one.
    static func panelSectionID(for itemID: String) -> String? {
        if let upstream = upstreamSections[itemID] { return upstream }
        guard itemID != monitorID, let item = LuskoNavCatalog.item(forID: itemID) else { return nil }
        return LuskoPanelSections.all.first { item.members.contains($0.featureID) }?.id
    }

    /// Rows that show a switch beside their chevron: Keep awake, whose card
    /// also holds the timers.
    static func hasInlineSwitch(_ itemID: String, action: LuskoMenuRowAction) -> Bool {
        action == .toggle || itemID == "keepAwake"
    }
}
