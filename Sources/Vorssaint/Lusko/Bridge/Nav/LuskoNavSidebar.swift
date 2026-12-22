// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Settings sidebar, opt-1 of the IA mockups: Favorites (star a row, drag to
// reorder), the installed items under their ten categories, and, pinned to the
// foot, Additional applications and the Lusko settings gear.
//
// Rows draw their own selection (the soft amber wash, an app's tile turning
// solid) rather than the List's, so they are plain buttons inside upstream's
// sidebar List, and SettingsView gives that List no selection outside search.
// The List itself, its search field and its search results stay
// upstream's. A single click shows the item's page; a double click opens an
// app's window (BUILD_PLAN decision 1).

import SwiftUI

struct LuskoNavSidebarRows: View {
    /// The installed sections from `SettingsDirectory.sidebarSections`.
    let sections: [SettingsSidebarSection]

    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var state = LuskoNavState.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var expanded: Set<Int> = []
    @State private var hovered: String?
    /// The favourite row last clicked, so the selection shows on that row
    /// rather than under its category.
    @State private var pickedFavorite: String?

    private static var restoredOnce = false

    private var words: LuskoSettingsStrings { .for(l10n.language) }

    private var currentItem: LuskoNavItem? {
        LuskoNavRoute.item(for: router.destination, sidebarFeature: router.sidebarFeature)
    }

    var body: some View {
        let favorites = state.visibleFavorites()
        let current = currentItem
        let favoriteSelected = current.flatMap { item in pickedFavorite == item.id ? item.id : nil }

        Section {
            if favorites.isEmpty {
                Text(words.favoritesEmpty)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.leading, 6)
                    .frame(height: 24)
            } else {
                ForEach(favorites) { item in
                    itemRow(item, indented: false, inFavorites: true,
                            selected: favoriteSelected == item.id)
                        .id("favorite." + item.id)
                }
                .onMove { source, destination in state.moveFavorites(from: source, to: destination) }
            }
        } header: {
            Text(words.favorites)
        }

        Section {
            ForEach(categorySections) { section in
                let isOpen = expanded.contains(section.id)
                let holdsSelection = current.map { item in
                    favoriteSelected == nil && section.items.contains { navItem(for: $0)?.id == item.id }
                } ?? false
                categoryRow(section, isOpen: isOpen, highlighted: holdsSelection && !isOpen)
                if isOpen {
                    ForEach(section.items) { sidebarItem in
                        if let item = navItem(for: sidebarItem) {
                            itemRow(item, indented: true, inFavorites: false,
                                    selected: holdsSelection && current?.id == item.id)
                                .id(sidebarItem.id)  // upstream's scroll-to-selection finds the row by this
                        }
                    }
                }
            }
        }
        .onAppear {
            restoreOnFirstOpen()
            revealCurrent()
            state.noteShown(currentItem)
            expandAllIfAsked()
        }
        .onChange(of: state.expandAllPending) { _, _ in expandAllIfAsked() }
        .onChange(of: router.requestID) { _, _ in
            if let current = currentItem, pickedFavorite != current.id { pickedFavorite = nil }
            revealCurrent()
            state.noteShown(currentItem)
        }
        // An item just added on Additional applications: open its section so it can be seen arriving.
        .onChange(of: state.revealRequest?.token) { _, _ in
            guard let id = state.revealRequest?.sectionID else { return }
            withAnimation(.easeOut(duration: 0.15)) { _ = expanded.insert(id) }
        }
    }

    // MARK: Data

    /// The ten category sections, without the hidden gear section.
    private var categorySections: [SettingsSidebarSection] {
        sections.filter { $0.id != LuskoNavDirectory.gearSectionID }
    }

    private func navItem(for sidebarItem: SettingsSidebarItem) -> LuskoNavItem? {
        LuskoNavRoute.item(for: sidebarItem)
    }

    /// Browse all from an empty search (`LuskoNavState.requestExpandAll`).
    private func expandAllIfAsked() {
        guard state.takeExpandAll() else { return }
        expanded = Set(categorySections.map(\.id))
    }

    private func revealCurrent() {
        guard pickedFavorite == nil, let current = currentItem,
              let section = categorySections.first(where: { section in
                  section.items.contains { navItem(for: $0)?.id == current.id }
              }) else { return }
        expanded.insert(section.id)
    }

    /// Opening the window with nowhere asked for shows the last item, else the
    /// first favourite, else Lusko settings. Once per launch.
    private func restoreOnFirstOpen() {
        guard !Self.restoredOnce else { return }
        Self.restoredOnce = true
        guard router.destination == FeatureSettingsDestination(.general), router.sidebarFeature == nil,
              !router.canGoBack() else { return }
        let target = LuskoNavModel.openingItemID(
            lastItem: UserDefaults.standard.string(forKey: LuskoNavDefaults.lastItem),
            favorites: state.favorites, isAvailable: LuskoNavFeatures.isAvailable)
        if let target, let item = LuskoNavCatalog.item(forID: target) {
            LuskoNavRoute.open(item, router: router)
        } else {
            router.request(LuskoNavRoute.gear, replacingVisit: true)
        }
    }

    // MARK: Rows

    private func categoryRow(_ section: SettingsSidebarSection, isOpen: Bool, highlighted: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                if isOpen { expanded.remove(section.id) } else { expanded.insert(section.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LuskoTheme.muted)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
                Text(section.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(highlighted ? LuskoTheme.ink : LuskoTheme.ink2)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(section.items.count)")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(LuskoTheme.muted)
            }
            .padding(.leading, 2)
            .padding(.trailing, 8)
            .frame(height: 26)
            .background(rowFill(selected: highlighted, hovered: hovered == "category.\(section.id)"))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? "category.\(section.id)" : (hovered == "category.\(section.id)" ? nil : hovered) }
        .accessibilityLabel(words.format(words.categoryCountFormat, section.title, section.items.count))
        .accessibilityValue(isOpen ? words.expanded : words.collapsed)
        .id("category.\(section.id)")
    }

    private func itemRow(_ item: LuskoNavItem, indented: Bool, inFavorites: Bool, selected: Bool) -> some View {
        let hoverID = (inFavorites ? "f." : "i.") + item.id
        let isHovered = hovered == hoverID
        let isFavorite = state.isFavorite(item.id)
        return Button {
            pickedFavorite = inFavorites ? item.id : nil
            LuskoNavRoute.open(item, router: router)
            LuskoNavDirectory.sidebarRequestID = router.requestID
        } label: {
            HStack(spacing: 9) {
                LuskoNavIcon(item: item, selected: selected)
                Text(item.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                trailing(for: item, hovered: isHovered, inFavorites: inFavorites, isFavorite: isFavorite)
            }
            .padding(.leading, indented ? 16 : 4)
            .padding(.trailing, 6)
            .frame(height: 28)
            .background(rowFill(selected: selected, hovered: isHovered))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if LuskoAppLaunch.canOpen(item.id) { LuskoAppLaunch.open(item.id) }
        })
        .onHover { inside in
            if inside { hovered = hoverID } else if hovered == hoverID { hovered = nil }
        }
        .help(item.title)
        .accessibilityLabel(item.kind == .utility ? item.title : words.format(words.itemAppFormat, item.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { contextMenu(for: item, inFavorites: inFavorites, isFavorite: isFavorite) }
    }

    @ViewBuilder
    private func trailing(for item: LuskoNavItem, hovered: Bool, inFavorites: Bool, isFavorite: Bool) -> some View {
        if hovered && !inFavorites {
            Button {
                state.toggleFavorite(item.id)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFavorite ? words.removeFromFavorites : words.addToFavorites)
            .accessibilityLabel(words.format(isFavorite ? words.removeItemFromFavoritesFormat : words.addItemToFavoritesFormat,
                                             item.title))
        } else if state.switchedOff.contains(item.id) {
            Text(words.off)
                .font(.system(size: 11.5))
                .foregroundStyle(LuskoTheme.muted)
        }
    }

    @ViewBuilder
    private func contextMenu(for item: LuskoNavItem, inFavorites: Bool, isFavorite: Bool) -> some View {
        if LuskoAppLaunch.canOpen(item.id) {
            Button(words.format(words.openItemFormat, item.title)) { LuskoAppLaunch.open(item.id) }
            Divider()
        }
        Button(isFavorite ? words.removeFromFavorites : words.addToFavorites) { state.toggleFavorite(item.id) }
        if inFavorites {
            let visible = state.visibleFavorites().map(\.id)
            Button(words.moveUp) { state.nudgeFavorite(item.id, by: -1) }
                .disabled(visible.first == item.id)
            Button(words.moveDown) { state.nudgeFavorite(item.id, by: 1) }
                .disabled(visible.last == item.id)
        }
    }

    private func rowFill(selected: Bool, hovered: Bool) -> some View {
        RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
            .fill(selected ? LuskoTheme.accentSoft : (hovered ? LuskoTheme.well : Color.clear))
    }
}

/// Additional applications and Lusko settings, pinned under the list.
/// Additional applications is how people find the tools they have not
/// installed, so it is a card of its own above the plain settings row: an amber
/// tile like the apps' above it, the name, and how many are left to add.
struct LuskoNavSidebarFooter: View {
    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var hovered: String?

    var body: some View {
        let count = LuskoNavModel.availableCount(isAvailable: LuskoNavFeatures.isAvailable)
        VStack(spacing: 6) {
            additionalAppsCard(count: count, selected: router.page == .features)
            footerRow(id: "gear", title: LuskoNavCategory.gear.title, symbol: "gearshape", trailing: nil,
                      selected: LuskoNavRoute.isGearDestination(router.destination)) {
                router.request(LuskoNavRoute.gear)
                LuskoNavDirectory.sidebarRequestID = router.requestID
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LuskoTheme.sunk.overlay(alignment: .top) { LuskoHairline().padding(.horizontal, 10) }
        }
    }

    /// Resting, it is a card on the sidebar; hovered, its edge darkens; selected, it takes the amber wash
    /// and its tile turns solid, as an app row does. Nothing left to add drops the count line.
    private func additionalAppsCard(count: Int, selected: Bool) -> some View {
        let strings = FeatureStrings.luskoNav(l10n.language)
        let caption = count > 0 ? strings.moreToAdd(count) : nil
        let isHovered = hovered == "available"
        let shape = RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous)
        return Button {
            router.request(LuskoNavRoute.available)
            LuskoNavDirectory.sidebarRequestID = router.requestID
        } label: {
            HStack(spacing: 10) {
                LuskoAppTile(symbolName: "plus", size: 26, selected: selected)
                VStack(alignment: .leading, spacing: 1) {
                    Text(strings.additionalApps)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .luskoCardBackground(radius: LuskoTheme.cardRadius, fill: selected ? LuskoTheme.accentSoft : LuskoTheme.surface)
            .overlay(shape.strokeBorder(isHovered && !selected ? LuskoTheme.line : Color.clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .luskoFocusRing(shape)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                if inside { hovered = "available" } else if hovered == "available" { hovered = nil }
            }
        }
        .help(caption.map { "\(strings.additionalApps): \($0)" } ?? strings.additionalApps)
        .accessibilityLabel(caption.map { "\(strings.additionalApps), \($0)" } ?? strings.additionalApps)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func footerRow(id: String, title: String, symbol: String, trailing: String?,
                           selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? LuskoTheme.accentInk : LuskoTheme.muted)
                    .frame(width: 22, height: 22)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(LuskoTheme.ink)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(LuskoTheme.muted)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                .fill(selected ? LuskoTheme.accentSoft : (hovered == id ? LuskoTheme.well : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .accessibilityLabel(trailing.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
