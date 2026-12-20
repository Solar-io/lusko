// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The menu bar icon (decision 12 is not confirmed, so it stays): Open Filer and Ready to review (N). The Pause and Undo entries belonged to the old
// Organizer engine and went with it (Slice 12); Filer's pause and Undo are in its window. APP-ONLY.
//
// Like the pinned web apps' icons it is made here, not through `StatusItemController` (no upstream edit). It exists only
// while Organizer is installed AND the person turned the icon on (OFF by default), so uninstalling removes it. On macOS 26
// a status item is hosted by ControlCenter, so its presence cannot be probed from this process; this is compile-checked
// only and listed as UNTESTED in WPN-ORGANIZER.md.

import AppKit

@MainActor
final class LuskoOrganizerStatusItem: NSObject, NSMenuDelegate {
    static let shared = LuskoOrganizerStatusItem()

    private var item: NSStatusItem?

    func sync() {
        // Menu-bar-only mode means the menu bar is the way in, so it always has an icon.
        let wanted = LuskoOrganizerMenuBar.statusItemWanted(
            installed: AppFeature.folderRules.isAvailable, iconSetting: UserDefaults.standard.bool(forKey: LuskoOrganizerDefaults.menuBarItemKey),
            menuBarOnly: UserDefaults.standard.bool(forKey: LuskoOrganizerDefaults.menuBarOnlyKey))
        if wanted, item == nil {
            let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            created.autosaveName = "cloud.noet.lusko.organizer"
            created.isVisible = true
            let image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Filer")
            image?.isTemplate = true
            created.button?.image = image
            created.button?.toolTip = "Filer"
            let menu = NSMenu()
            menu.delegate = self
            created.menu = menu
            item = created
            refreshBadge()
        } else if !wanted, let existing = item {
            NSStatusBar.system.removeStatusItem(existing)
            item = nil
        }
    }

    /// The number of files waiting for review, next to the icon (" 7", up to " 99+"). Counts only.
    func refreshBadge() {
        guard let button = item?.button else { return }
        button.title = LuskoOrganizerMenuBar.badge(ready: FilerService.shared.inbox?.total ?? 0)
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
    }

    // The menu is rebuilt every time it opens, so the counts are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = NSMenuItem(title: "Open Filer", action: #selector(openOrganizer), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let ready = FilerService.shared.inbox?.total ?? 0
        if ready > 0 {
            let review = NSMenuItem(title: "Ready to review (\(ready))", action: #selector(openOrganizer), keyEquivalent: "")
            review.target = self
            menu.addItem(review)
        }
    }

    @objc private func openOrganizer() { FilerFeature.openWindow() }
}
