// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The live state the sidebar and the page header share: Favorites, which
// installed utilities are switched off, and the item the window last showed.
// Re-read when defaults change, published only when something visible moved,
// so a busy defaults domain does not redraw the sidebar.

import Combine
import SwiftUI

@MainActor
final class LuskoNavState: ObservableObject {
    static let shared = LuskoNavState()

    @Published private(set) var favorites: [String]
    /// Installed items whose switch is off ("Off" at the end of their row).
    @Published private(set) var switchedOff: Set<String>
    /// A sidebar section to open, asked for by adding an item on the
    /// Additional applications page. A new value each time, so asking twice
    /// for the same section still opens it.
    @Published private(set) var revealRequest: (sectionID: Int, token: UUID)?

    private var observer: AnyCancellable?

    func revealSection(of item: LuskoNavItem) {
        guard let id = LuskoNavModel.sidebarSectionID(for: item.category) else { return }
        revealRequest = (id, UUID())
    }

    /// Browse all, from a search that found nothing: every category opens
    /// when the sidebar comes back. Kept until the sidebar takes it, because
    /// the sidebar is rebuilt as the search clears.
    @Published private(set) var expandAllPending = false

    func requestExpandAll() { expandAllPending = true }

    /// True once, for the sidebar that opens every category.
    func takeExpandAll() -> Bool {
        guard expandAllPending else { return false }
        expandAllPending = false
        return true
    }

    private init() {
        favorites = UserDefaults.standard.stringArray(forKey: LuskoNavDefaults.favorites) ?? []
        switchedOff = Self.readSwitchedOff()
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        let stored = UserDefaults.standard.stringArray(forKey: LuskoNavDefaults.favorites) ?? []
        if stored != favorites { favorites = stored }
        let off = Self.readSwitchedOff()
        if off != switchedOff { switchedOff = off }
    }

    // MARK: Favorites

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    func visibleFavorites() -> [LuskoNavItem] {
        LuskoNavModel.visibleFavorites(stored: favorites, isAvailable: LuskoNavFeatures.isAvailable)
    }

    func toggleFavorite(_ id: String) {
        store(LuskoNavModel.toggledFavorite(id, stored: favorites))
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        let visible = visibleFavorites().map(\.id)
        store(LuskoNavModel.movedFavorites(stored: favorites, visible: visible, from: source, to: destination))
    }

    func nudgeFavorite(_ id: String, by step: Int) {
        let visible = visibleFavorites().map(\.id)
        store(LuskoNavModel.nudgedFavorite(id, by: step, stored: favorites, visible: visible))
    }

    private func store(_ ids: [String]) {
        LuskoNavDefaults.setFavoriteIDs(ids)
        favorites = UserDefaults.standard.stringArray(forKey: LuskoNavDefaults.favorites) ?? []
    }

    // MARK: Last item

    func noteShown(_ item: LuskoNavItem?) {
        guard let item, item.category != .gear else { return }
        if UserDefaults.standard.string(forKey: LuskoNavDefaults.lastItem) != item.id {
            UserDefaults.standard.set(item.id, forKey: LuskoNavDefaults.lastItem)
        }
    }

    private static func readSwitchedOff() -> Set<String> {
        var off = Set<String>()
        for item in LuskoNavCatalog.all where item.kind == .utility {
            guard LuskoNavModel.isInstalled(item, isAvailable: LuskoNavFeatures.isAvailable),
                  let state = LuskoNavFeatures.switchState(for: item), !state else { continue }
            off.insert(item.id)
        }
        return off
    }
}

/// The feature layer, as the nav sees it.
enum LuskoNavFeatures {
    static func isAvailable(_ id: String) -> Bool { AppFeature(rawValue: id)?.isAvailable ?? false }

    static func isSupported(_ id: String) -> Bool {
        guard let feature = AppFeature(rawValue: id) else { return false }
        return feature.isHardwareSupported || feature.isAvailable
    }

    static func isBeta(_ id: String) -> Bool { AppFeature(rawValue: id)?.isBeta ?? false }

    /// On or off for a utility with enable keys (any key on counts as on);
    /// nil for one that works on demand.
    static func switchState(for item: LuskoNavItem) -> Bool? {
        guard let keys = AppFeature(rawValue: item.primary)?.enabledKeys, !keys.isEmpty else { return nil }
        return keys.contains { UserDefaults.standard.bool(forKey: $0) }
    }

    /// The header switch exists only where one key IS the feature. A feature
    /// with several keys (dock clicks, quit protection) is set on its page, so
    /// switching it off and on again can never lose which of them were on.
    static func switchKey(for item: LuskoNavItem) -> String? {
        guard item.kind == .utility, let keys = AppFeature(rawValue: item.primary)?.enabledKeys,
              keys.count == 1 else { return nil }
        return keys[0]
    }

    @MainActor
    static func setSwitch(_ on: Bool, for item: LuskoNavItem) {
        guard let key = switchKey(for: item), let feature = AppFeature(rawValue: item.primary) else { return }
        UserDefaults.standard.set(on, forKey: key)
        FeatureRuntime.shared.sync([feature])
    }

    @MainActor
    static func install(_ item: LuskoNavItem) {
        let features = LuskoNavModel.installFeatures(for: item, isBeta: isBeta)
            .filter(isSupported).compactMap(AppFeature.init(rawValue:))
        FeatureRuntime.shared.setAvailable(features, true)
    }

    @MainActor
    static func installMember(_ id: String) {
        guard let feature = AppFeature(rawValue: id) else { return }
        FeatureRuntime.shared.setAvailable([feature], true)
    }

    /// One click from nothing to AI Agents on screen: adds what is missing and turns on what is off.
    @MainActor
    static func addAgents() {
        let missing = [AppFeature.notch, .notchAgents].filter { !$0.isAvailable }
        if !missing.isEmpty { FeatureRuntime.shared.setAvailable(missing, true) }
        NotchAgentSupport.switchOn()
        NotchService.shared.syncWithPreferences()
    }

    @MainActor
    static func uninstall(_ item: LuskoNavItem) {
        let features = LuskoNavModel.uninstallFeatures(for: item, isAvailable: isAvailable)
            .compactMap(AppFeature.init(rawValue:))
        FeatureRuntime.shared.setAvailable(features, false)
    }

    @MainActor
    static func setMember(_ id: String, installed: Bool) {
        guard let feature = AppFeature(rawValue: id) else { return }
        FeatureRuntime.shared.setAvailable([feature], installed)
    }

    /// The localized name and description upstream already shows for a feature.
    static func title(ofFeature id: String) -> String {
        guard let feature = AppFeature(rawValue: id) else { return id }
        if let item = LuskoNavCatalog.item(forID: id), item.members.count == 1 { return item.title }
        return feature.hubTitle(L10n.shared.s, hub: FeatureStrings.hub(L10n.shared.language))
    }

    static func summary(of item: LuskoNavItem) -> String {
        if item.kind == .monitor {
            return LuskoSettingsStrings.current.monitorSummary
        }
        guard let feature = AppFeature(rawValue: item.primary) else { return "" }
        return feature.hubDescription(FeatureStrings.hub(L10n.shared.language))
    }

    static func needsText(for item: LuskoNavItem) -> String {
        let hub = FeatureStrings.hub(L10n.shared.language)
        let permissions = item.members.compactMap(AppFeature.init(rawValue:))
            .filter { $0.rawValue == item.primary || item.kind == .monitor }
            .flatMap(\.permissions)
        var seen = Set<AppPermission>()
        let names = permissions.filter { seen.insert($0).inserted }.map { $0.name(hub) }
        let words = LuskoSettingsStrings.current
        guard !names.isEmpty else { return words.noPermissions }
        return String(format: words.needsFormat, LuskoLocale.list(names))
    }

    static func energyText(for item: LuskoNavItem) -> String {
        guard let feature = AppFeature(rawValue: item.primary) else { return "" }
        let hub = FeatureStrings.hub(L10n.shared.language)
        switch feature.energyProfile {
        case .idle: return hub.energyIdle
        case .mouse: return hub.energyMouse
        case .pointer: return hub.energyPointer
        case .keyboard: return hub.energyKeyboard
        case .inputs: return hub.energyInputs
        case .periodic: return hub.energyPeriodic
        }
    }
}
