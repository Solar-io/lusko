// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A site's own menu bar icon, as DATA (WEB-PORTAL-REDESIGN §6.7, as amended by §0).
//
// Foundation-only and test-linked: what an item shows, what a click does and
// what the right-click menu contains are decided here, so they can be proven
// without a menu bar. `Live/LuskoWebMenuBarLive.swift` carries the decisions out
// with AppKit.
//
// A site has exactly one place it opens: a panel that drops from its own icon
// (or from Lusko's icon, for a site in Lusko's menu or off the menu bar). There
// is no site window (solar.io, 2026-12-20).

import Foundation

enum LuskoWebMenuBarModel {
    /// What an item falls back to when its record names no usable symbol.
    static let fallbackSymbol = LuskoWebAppRecord.defaultSymbolName

    /// The slots that belong to the web portal. `LuskoStatusItemPlan.wanted`
    /// covers every feature; this controller owns only its own.
    static func portalSlots(_ wanted: [LuskoStatusItemSlot]) -> [LuskoStatusItemSlot] {
        wanted.filter { $0.featureID == LuskoWebPortalFeature.descriptor.id }
    }

    /// `isValid` is the AppKit question "does this SF Symbol exist", injected so
    /// the fallback rule is testable without AppKit.
    static func symbol(for name: String, isValid: (String) -> Bool) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && isValid(trimmed) ? trimmed : fallbackSymbol
    }

    // MARK: Icon

    enum Icon: Equatable {
        /// The site's own logo, in colour.
        case logo
        /// A template tile with the site's initials.
        case letter(String)
        /// A symbol the config file names. It wins over the page's choice.
        case symbol(String)
    }

    /// A symbol named in the config file wins; then the logo when the site gave one and the row asks for it; then
    /// a letter.
    static func icon(for record: LuskoWebAppRecord, hasLogo: Bool, isValidSymbol: (String) -> Bool) -> Icon {
        let symbol = record.symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !symbol.isEmpty, symbol != LuskoWebAppRecord.defaultSymbolName, isValidSymbol(symbol) {
            return .symbol(symbol)
        }
        if record.iconStyle == .logo, hasLogo { return .logo }
        return .letter(LuskoWebTileLetters.letters(record.displayName))
    }

    // MARK: Click routing

    enum Click: Equatable {
        case left
        case right
        /// Control-click: macOS treats it as a right click.
        case controlLeft
    }

    enum PanelState: Equatable {
        case closed
        /// Open, but another window has the keyboard.
        case behind
        /// Open and in front.
        case front
    }

    enum Action: Equatable {
        case open
        case bringForward
        case hide
        case showMenu
    }

    /// Left click toggles the site's panel; right click (or Control-click) shows its menu.
    static func route(_ click: Click, panel: PanelState) -> Action {
        switch click {
        case .right, .controlLeft: return .showMenu
        case .left:
            switch panel {
            case .closed: return .open
            case .behind: return .bringForward
            case .front: return .hide
            }
        }
    }

    // MARK: Keep on top (solar.io, 2026-12-21)

    /// The state a click on the site's icon sees. A pinned panel that is showing counts as in front even while another
    /// app has the keyboard: it is already on top of everything, so the click closes it rather than only focusing it.
    static func panelState(isVisible: Bool, isKey: Bool, isPinned: Bool) -> PanelState {
        guard isVisible else { return .closed }
        return isKey || isPinned ? .front : .behind
    }

    /// Whether a panel without the keyboard closes. Unpinned it does, as a drop-down should when you click away;
    /// pinned it stays; and so does one with a sign-in sheet up or one held open by a system prompt.
    static func closesWithoutKey(isPinned: Bool, hasSheet: Bool, isHeld: Bool) -> Bool {
        !(isPinned || hasSheet || isHeld)
    }

    /// The panel's window layer.
    enum Layer: Equatable {
        /// Unpinned: above everything, like a menu, for the moment it is open.
        case dropDown
        /// Pinned: above every app's ordinary windows, also while Lusko isn't frontmost, but under menus, so a panel
        /// that stays open never covers another app's menu.
        case floating
    }

    static func layer(isPinned: Bool) -> Layer { isPinned ? .floating : .dropDown }

    // MARK: Pinned panels across launches

    /// Whether a site's panel reopens when Lusko launches: only one that was pinned and open when Lusko quit.
    static func reopensAtLaunch(_ record: LuskoWebAppRecord) -> Bool { record.keepOnTop && record.panelOpen }

    /// The sites to reopen at launch, in file order.
    static func reopenAtLaunch(_ records: [LuskoWebAppRecord]) -> [String] {
        records.filter(reopensAtLaunch).map(\.id)
    }

    /// Where a site's panel opens: a pinned one where it was left (if still on screen), any other under its icon.
    static func openFrame(for record: LuskoWebAppRecord, icon: CGRect?,
                          screens: [LuskoWebPanelPlacement.Screen]) -> CGRect {
        guard record.keepOnTop else {
            return LuskoWebPanelPlacement.frame(icon: icon, screens: screens, size: record.panelSize.size)
        }
        return LuskoWebPanelPlacement.pinnedFrame(savedTopLeft: record.panelTopLeft?.cgPoint, icon: icon,
                                                  screens: screens, size: record.panelSize.size)
    }

    // MARK: Right-click menu

    struct EnvironmentChoice: Equatable {
        let id: String
        let name: String
        let isSelected: Bool
    }

    enum MenuEntry: Equatable {
        case open
        case reload
        case openInBrowser
        /// Present only when the record has more than one environment.
        case environments([EnvironmentChoice])
        case separator
        case editInSettings

        func title(siteName: String) -> String? {
            switch self {
            case .open: return LuskoWebStrings.menuOpen(siteName)
            case .reload: return LuskoWebStrings.menuReload
            case .openInBrowser: return LuskoWebStrings.menuOpenInBrowser
            case .environments: return LuskoWebStrings.menuEnvironment
            case .editInSettings: return LuskoWebStrings.editInSettings(siteName)
            case .separator: return nil
            }
        }
    }

    static func menu(for record: LuskoWebAppRecord,
                     selectedEnvironmentID: String) -> [MenuEntry] {
        var entries: [MenuEntry] = [.open, .reload, .openInBrowser]
        if record.environments.count > 1 {
            entries.append(.environments(record.environments.map {
                EnvironmentChoice(id: $0.id, name: $0.name,
                                  isSelected: $0.id == selectedEnvironmentID)
            }))
        }
        entries += [.separator, .editInSettings]
        return entries
    }
}

/// The reconcile, carried out. Generic over what an item IS so a test can use a
/// fake handle; the app instantiates it with a real `NSStatusItem` wrapper.
@MainActor
final class LuskoStatusItemSet<Handle> {
    private(set) var handles: [String: Handle] = [:]
    private let make: (LuskoStatusItemSlot) -> Handle
    private let update: (Handle, LuskoStatusItemSlot) -> Void
    private let remove: (Handle) -> Void

    init(make: @escaping (LuskoStatusItemSlot) -> Handle,
         update: @escaping (Handle, LuskoStatusItemSlot) -> Void,
         remove: @escaping (Handle) -> Void) {
        self.make = make
        self.update = update
        self.remove = remove
    }

    var ids: Set<String> { Set(handles.keys) }

    func apply(wanted: [LuskoStatusItemSlot]) {
        let diff = LuskoStatusItemPlan.reconcile(existing: ids, wanted: wanted)
        for id in diff.remove {
            if let handle = handles.removeValue(forKey: id) { remove(handle) }
        }
        for slot in diff.create { handles[slot.id] = make(slot) }
        for slot in diff.update {
            if let handle = handles[slot.id] { update(handle, slot) }
        }
    }

    func removeAll() { apply(wanted: []) }
}
