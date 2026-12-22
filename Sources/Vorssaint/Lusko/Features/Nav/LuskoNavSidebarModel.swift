// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the sidebar and the Available page show, as plain answers over the nav
// catalog: which items are installed, which are not, what Favorites holds and
// where the window opens. Foundation-only so the test binary drives the shipped
// rules (Track A of the IA restructure; the views live in Lusko/Bridge/Nav).
//
// INSTALLED. An item is installed when its primary feature is, except System
// Monitor, which counts as installed while any of its tabs is. An extension or
// tab of an installed item that is itself not installed is an ADD-ON: the
// Available page offers it under its parent, because nothing else can install
// it once the Features hub is gone.
//
// FAVORITES. The stored list keeps every id it was given. An uninstalled
// favourite is hidden, not dropped, so it is back in its place, starred, the
// moment it is reinstalled (BUILD_PLAN decision 4). Reordering moves only the
// visible ones and leaves hidden ones in their slots.

import Foundation

enum LuskoNavModel {
    typealias IsAvailable = (String) -> Bool

    // MARK: Installed and available

    static func isInstalled(_ item: LuskoNavItem, isAvailable: IsAvailable) -> Bool {
        if item.kind == .monitor { return item.members.contains(where: isAvailable) }
        return isAvailable(item.primary)
    }

    /// Installed items under each of the ten categories, catalog order, empty
    /// categories left out. Lusko Config (the gear) is never listed.
    static func installedSections(isAvailable: IsAvailable)
        -> [(category: LuskoNavCategory, items: [LuskoNavItem])] {
        LuskoNavCategory.navigable.compactMap { category in
            let items = LuskoNavCatalog.items(in: category).filter { isInstalled($0, isAvailable: isAvailable) }
            return items.isEmpty ? nil : (category, items)
        }
    }

    /// Items that are not installed, by category. The Available page lists
    /// exactly these (plus add-ons of installed items, below).
    ///
    /// `keeping` holds what was just added on this visit: those rows stay where
    /// they were, turned into an "Added" row with Open and Undo, so the row
    /// under the pointer never becomes the next item's + (Astra tzqz7).
    static func availableSections(isAvailable: IsAvailable, keeping: Set<String> = [])
        -> [(category: LuskoNavCategory, items: [LuskoNavItem])] {
        LuskoNavCategory.navigable.compactMap { category in
            let items = LuskoNavCatalog.items(in: category).filter {
                !isInstalled($0, isAvailable: isAvailable) || keeping.contains($0.id)
            }
            return items.isEmpty ? nil : (category, items)
        }
    }

    static func availableCount(isAvailable: IsAvailable) -> Int {
        availableSections(isAvailable: isAvailable).reduce(0) { $0 + $1.items.count }
    }

    /// Members of installed multi-feature items that are not installed yet:
    /// System Monitor's tabs and the Dynamic Island's extensions.
    /// `keeping`, as for `availableSections`: members just added stay in place.
    /// A parent added on this visit is still listed under its category, so its
    /// add-ons wait until the next visit rather than appearing beside it.
    static func addOns(isAvailable: IsAvailable, keeping: Set<String> = [])
        -> [(parent: LuskoNavItem, members: [String])] {
        LuskoNavCatalog.all.compactMap { item in
            guard item.members.count > 1, isInstalled(item, isAvailable: isAvailable),
                  !keeping.contains(item.id) else { return nil }
            let missing = item.members.filter { !isAvailable($0) || keeping.contains($0) }
            return missing.isEmpty ? nil : (item, missing)
        }
    }

    /// The sidebar section an item is listed under once installed, so adding
    /// it can open that section instead of leaving it collapsed.
    static func sidebarSectionID(for category: LuskoNavCategory) -> Int? {
        LuskoNavCategory.navigable.firstIndex(of: category).map { 200 + $0 }
    }

    /// What Install installs for an item. One feature for most; the Dynamic
    /// Island installs only itself (its first install brings its starter
    /// extensions through `FeatureRuntime`); System Monitor installs every tab
    /// that is not a beta, the betas staying one click away as add-ons.
    static func installFeatures(for item: LuskoNavItem, isBeta: (String) -> Bool) -> [String] {
        guard item.kind == .monitor else { return [item.primary] }
        return item.members.filter { !isBeta($0) }
    }

    /// What Uninstall removes. The Dynamic Island leaves its extensions
    /// installed (they do nothing without it and come back with it), so a
    /// reinstall restores the island exactly as it was. System Monitor removes
    /// every tab that is installed.
    static func uninstallFeatures(for item: LuskoNavItem, isAvailable: IsAvailable) -> [String] {
        guard item.kind == .monitor else { return [item.primary] }
        return item.members.filter(isAvailable)
    }

    // MARK: Favorites

    /// Favourites that are shown: stored order, installed only.
    static func visibleFavorites(stored: [String], isAvailable: IsAvailable) -> [LuskoNavItem] {
        stored.compactMap { LuskoNavCatalog.item(forID: $0) }
            .filter { $0.category != .gear && isInstalled($0, isAvailable: isAvailable) }
    }

    static func isFavorite(_ id: String, stored: [String]) -> Bool { stored.contains(id) }

    /// Adds at the end, or removes. Removing an id drops it from the stored
    /// list; uninstalling never does.
    static func toggledFavorite(_ id: String, stored: [String]) -> [String] {
        stored.contains(id) ? stored.filter { $0 != id } : stored + [id]
    }

    /// Moves visible favourites (indices into the visible list, as `onMove`
    /// reports them) and puts them back into the slots visible ones held, so a
    /// hidden favourite keeps its place.
    static func movedFavorites(stored: [String], visible: [String],
                               from source: IndexSet, to destination: Int) -> [String] {
        var reordered = visible
        let moving = source.sorted().map { reordered[$0] }
        for index in source.sorted(by: >) { reordered.remove(at: index) }
        let before = source.filter { $0 < destination }.count
        let insertAt = max(0, min(reordered.count, destination - before))
        reordered.insert(contentsOf: moving, at: insertAt)
        let visibleSet = Set(visible)
        var queue = reordered[...]
        return stored.map { id in
            guard visibleSet.contains(id), let next = queue.popFirst() else { return id }
            return next
        }
    }

    /// One step up or down among the visible favourites: the keyboard and menu
    /// alternative to dragging.
    static func nudgedFavorite(_ id: String, by step: Int, stored: [String], visible: [String]) -> [String] {
        guard let index = visible.firstIndex(of: id) else { return stored }
        let target = index + step
        guard visible.indices.contains(target) else { return stored }
        // `onMove` destinations count the slot after the target when moving down.
        return movedFavorites(stored: stored, visible: visible, from: IndexSet(integer: index),
                              to: step > 0 ? target + 1 : target)
    }

    // MARK: Where the window opens

    /// The item the window shows when it opens with nowhere asked for: the
    /// last item if it is still installed, else the first favourite, else nil
    /// (the Lusko settings page).
    static func openingItemID(lastItem: String?, favorites: [String], isAvailable: IsAvailable) -> String? {
        if let lastItem, let item = LuskoNavCatalog.item(forID: lastItem), item.category != .gear,
           isInstalled(item, isAvailable: isAvailable) {
            return item.id
        }
        return visibleFavorites(stored: favorites, isAvailable: isAvailable).first?.id
    }
}
