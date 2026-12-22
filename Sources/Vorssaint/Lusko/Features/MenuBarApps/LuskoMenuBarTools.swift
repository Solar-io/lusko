// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko's OWN tools as menu bar icons, next to the arbitrary apps of
// `LuskoMenuBarAppsModel`. Foundation-only decisions; `Live/` carries them out.
//
// ENTRY IDS. The persisted list (`DefaultsKey.luskoMenuBarApps`) holds strings.
// An app entry is a bundle identifier or an absolute path; a tool entry is
// `tool:<id>`. A bundle id is letters, digits, `-` and `.` and a path starts
// with `/`, so neither can ever spell `tool:` and every entry stored before
// tools existed stays an app entry.
//
// DATA-DRIVEN. The catalog is built from `LuskoNavCatalog`: every item that
// supports an Own icon is a tool, so a new item needs no row here. The tool id
// is the id an older build used for the item's icon (its panel section id when
// it has one, the item id otherwise), so every `tool:<id>` entry already stored
// still resolves. A panel section whose item cannot have an Own icon any more
// (the monitor's Processes, Lusko Config) stays resolvable as a LEGACY-ONLY
// tool: drawn and addressable, never offered for adding.
//
// CLICKS by kind: an app opens or focuses its window; a utility with a panel
// section shows it in a small popover; any other utility toggles on and off
// with the icon dimmed while off.

import Foundation

enum LuskoMenuBarTools {
    static let prefix = "tool:"

    static func entry(forToolID id: String) -> String { prefix + id }

    /// The tool id inside an entry, or nil when the entry is an app.
    static func toolID(fromEntry entry: String) -> String? {
        guard entry.hasPrefix(prefix) else { return nil }
        let id = String(entry.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    static func isToolEntry(_ entry: String) -> Bool { toolID(fromEntry: entry) != nil }

    enum Behavior: Equatable {
        /// Click toggles the standalone pad, whatever the island setting says.
        case scratchpad
        /// Click toggles a small panel hosting the feature's panel section.
        case panelSection(featureID: String, panelSectionID: String)
        /// Click opens or focuses the item's window (`LuskoAppLaunch`).
        case openApp(itemID: String)
        /// Click switches the feature on or off; the icon dims while it is off.
        case toggle(featureID: String)
    }

    struct PanelRef: Equatable {
        let featureID: String
        let panelSectionID: String
    }

    struct Tool: Equatable, Identifiable {
        let id: String
        let title: String
        let symbolName: String
        let behavior: Behavior
        /// The `AppFeature` raw value that has to be available for the icon
        /// to be drawn.
        let featureID: String
        /// The nav item this icon stands for, when there is one.
        var itemID: String? = nil
        /// The panel section the item can show, used as the fallback when an
        /// app's window cannot open.
        var panel: PanelRef? = nil
        /// Resolves and draws, but is not offered for adding.
        var legacyOnly = false

        var entry: String { LuskoMenuBarTools.entry(forToolID: id) }
    }

    static let scratchpadID = "scratchpad"

    /// Upstream panel sections that belong to one item. They are SwiftUI views
    /// in the app target, so only their ids live here.
    static let upstreamSectionIDs: [String: String] = [
        "keepAwake": "keepAwake", "brightness": "brightness", "mixer": "mixer",
        "wallpaper": "wallpaper", "quickToggles": "toggles",
    ]

    /// One tool per item that supports an Own icon, in nav order, then the
    /// legacy-only tools of panel sections no item claimed an icon for.
    static func catalog(sections: [LuskoPanelSection] = LuskoPanelSections.all) -> [Tool] {
        var tools: [Tool] = []
        func has(_ id: String) -> Bool { tools.contains { $0.id == id } }

        for item in LuskoNavCatalog.all
        where item.supportedPlacements.contains(.ownIcon) && item.id != LuskoMenuPlacement.playerID {
            let section = sections.first { item.members.contains($0.featureID) }
            let id = section?.panelSectionID ?? item.id
            guard !has(id) else { continue }
            var panel: PanelRef?
            if let section {
                panel = PanelRef(featureID: section.featureID, panelSectionID: section.panelSectionID)
            } else if let upstream = upstreamSectionIDs[item.id] {
                panel = PanelRef(featureID: item.primary, panelSectionID: upstream)
            }
            let behavior: Behavior
            if item.id == scratchpadID {
                behavior = .scratchpad
            } else if item.isApp {
                behavior = .openApp(itemID: item.id)
            } else if let panel {
                behavior = .panelSection(featureID: panel.featureID, panelSectionID: panel.panelSectionID)
            } else {
                behavior = .toggle(featureID: item.primary)
            }
            tools.append(Tool(id: id, title: item.title, symbolName: item.symbolName, behavior: behavior,
                              featureID: item.primary, itemID: item.id, panel: panel))
        }
        for section in sections where !has(section.panelSectionID) {
            tools.append(Tool(id: section.panelSectionID, title: section.title, symbolName: section.symbolName,
                              behavior: .panelSection(featureID: section.featureID,
                                                      panelSectionID: section.panelSectionID),
                              featureID: section.featureID,
                              itemID: LuskoNavCatalog.item(forLegacyToolID: section.panelSectionID)?.id,
                              legacyOnly: true))
        }
        return tools
    }

    /// The tool a list entry names. Nil for an app entry or an unknown tool id.
    static func tool(forEntry entry: String,
                     sections: [LuskoPanelSection] = LuskoPanelSections.all) -> Tool? {
        guard let id = toolID(fromEntry: entry) else { return nil }
        return catalog(sections: sections).first { $0.id == id }
    }

    /// Tools not yet in `list` and whose feature is available: what the Add UI offers.
    static func addable(to list: [String],
                        sections: [LuskoPanelSection] = LuskoPanelSections.all,
                        featureAvailable: (String) -> Bool) -> [Tool] {
        catalog(sections: sections).filter {
            !$0.legacyOnly && !list.contains($0.entry) && featureAvailable($0.featureID)
        }
    }

    /// Whether a tool entry should currently be DRAWN: known and its feature
    /// available. A tool that is not is skipped, not erased, so uninstalling
    /// the Downloader and reinstalling it keeps the user's icon.
    static func isDrawable(entry: String,
                           sections: [LuskoPanelSection] = LuskoPanelSections.all,
                           featureAvailable: (String) -> Bool) -> Bool {
        guard let tool = tool(forEntry: entry, sections: sections) else { return false }
        return featureAvailable(tool.featureID)
    }

    // MARK: Clicks

    enum ToolAction: Equatable { case toggle, showMenu }

    static func route(_ click: LuskoMenuBarAppsModel.Click) -> ToolAction {
        switch click {
        case .left: return .toggle
        case .right, .controlLeft: return .showMenu
        }
    }

    /// The right-click menu: Open, Settings, the placement modes the item
    /// supports (the current one ticked), Remove.
    static func menu(for tool: Tool, current: LuskoMenuPlacementMode? = nil) -> [LuskoMenuBarAppsModel.MenuEntry] {
        var entries: [LuskoMenuBarAppsModel.MenuEntry] = [.open(title: "Open \(tool.title)"), .settings, .separator]
        let modes = tool.itemID.flatMap { LuskoNavCatalog.item(forID: $0)?.supportedPlacements } ?? []
        if !modes.isEmpty {
            entries.append(.header("Show in menu bar"))
            for mode in modes { entries.append(.placement(mode, isCurrent: mode == (current ?? .ownIcon))) }
            entries.append(.separator)
        }
        entries.append(.removeFromMenuBar)
        return entries
    }

    // MARK: Toggle

    /// What a click on a toggle icon writes: when any of the feature's switches
    /// is on, every one that is on goes off; otherwise the first goes on.
    /// Empty when the feature has no switch (it works on demand).
    static func toggledValues(keys: [String], isOn: (String) -> Bool) -> [String: Bool] {
        guard let first = keys.first else { return [:] }
        let on = keys.filter(isOn)
        if on.isEmpty { return [first: true] }
        return Dictionary(uniqueKeysWithValues: on.map { ($0, false) })
    }

    /// Whether the feature is engaged. Nil when it has no switch, so the icon
    /// is never dimmed for something that cannot be off.
    static func isEngaged(keys: [String], isOn: (String) -> Bool) -> Bool? {
        keys.isEmpty ? nil : keys.contains(where: isOn)
    }
}

/// What the scratchpad's entry points do about the island.
enum LuskoScratchpadRouting {
    /// The island is tried only when the caller allows it AND the user has not
    /// asked for the pad to always be its own window, or docked it.
    static func triesIsland(callerAllows: Bool, opensStandalone: Bool, isDocked: Bool = false) -> Bool {
        callerAllows && !opensStandalone && !isDocked
    }

    enum Toggle: Equatable { case hide, show, ignore }

    /// The menu bar icon's click. A pad that closes on outside clicks has
    /// already hidden itself by the time the click on the icon arrives, so a
    /// hide moments ago means this click was the one that closed it.
    static func iconToggle(isVisible: Bool, hasKey: Bool,
                           secondsSinceHidden: TimeInterval?) -> Toggle {
        if isVisible && hasKey { return .hide }
        if !isVisible, let seconds = secondsSinceHidden, seconds >= 0, seconds < 0.3 { return .ignore }
        return .show
    }
}
