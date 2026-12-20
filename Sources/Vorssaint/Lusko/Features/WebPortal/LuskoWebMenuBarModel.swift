// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A pinned web app's own menu bar icon, as DATA (WPD-PANEL §8.2, WPC as-built).
//
// Foundation-only and test-linked: what an item shows, what a click does and
// what the right-click menu contains are decided here, so they can be proven
// without a menu bar. `Live/LuskoWebMenuBarLive.swift` carries the decisions out
// with AppKit.

import Foundation

enum LuskoWebMenuBarModel {
    /// What an item falls back to when its record names no usable symbol.
    static let fallbackSymbol = "globe"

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

    // MARK: Click routing

    enum Click: Equatable {
        case left
        case right
        /// Control-click: macOS treats it as a right click.
        case controlLeft
    }

    enum Action: Equatable {
        case togglePopover
        case showMenu
        /// The app already has a window open: one web view can be hosted in
        /// one place, so a click brings that window forward instead of
        /// stealing the view into a popover.
        case focusWindow
    }

    static func route(_ click: Click, windowIsOpen: Bool) -> Action {
        switch click {
        case .right, .controlLeft: return .showMenu
        case .left: return windowIsOpen ? .focusWindow : .togglePopover
        }
    }

    // MARK: Right-click menu

    struct EnvironmentChoice: Equatable {
        let id: String
        let name: String
        let isSelected: Bool
    }

    enum MenuEntry: Equatable {
        case reload
        case openInWindow
        /// Present only when the record has more than one environment.
        case environments([EnvironmentChoice])
        case openInDefaultBrowser
        case separator
        case quit

        var title: String? {
            switch self {
            case .reload: return LuskoWebStrings.menuReload
            case .openInWindow: return LuskoWebStrings.menuOpenInWindow
            case .environments: return LuskoWebStrings.menuEnvironment
            case .openInDefaultBrowser: return LuskoWebStrings.menuOpenInDefaultBrowser
            case .quit: return LuskoWebStrings.menuQuit
            case .separator: return nil
            }
        }
    }

    static func menu(for record: LuskoWebAppRecord,
                     selectedEnvironmentID: String) -> [MenuEntry] {
        var entries: [MenuEntry] = [.reload, .openInWindow]
        if record.environments.count > 1 {
            entries.append(.environments(record.environments.map {
                EnvironmentChoice(id: $0.id, name: $0.name,
                                  isSelected: $0.id == selectedEnvironmentID)
            }))
        }
        entries += [.openInDefaultBrowser, .separator, .quit]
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
