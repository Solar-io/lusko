// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Additional applications (opt-3 of the IA mockups, replacing the Features hub; "Available" until
// solar.io renamed it, 2026-12-12, and still `available` in the code): the three
// bundles first, then everything not installed, by category, each with its +.
// Tabs of System Monitor and extensions of the Dynamic Island that are not
// installed come last, under their parent. Install goes through
// `FeatureRuntime.setAvailable`, the hub's own path, so first-install enabling
// and permission prompts are unchanged.
//
// Bundles: Essentials and Windows ADD what they are missing. Battery and quiet
// keeps its old meaning (install these, uninstall the rest) behind the old
// confirmation, because a lean set is the whole point of it.

import SwiftUI

struct LuskoAvailablePage: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var router = SettingsRouter.shared
    @State private var confirmingBattery = false
    @State private var highlighted: String?
    @State private var hovered: String?
    /// Items and add-ons added on this visit. Their rows stay where they were as
    /// an "Added" row with Open and Undo (Astra tzqz7), until the page is left.
    @State private var added: [String] = []
    /// Arrived looking for AI Agents while they were not showing: their Add button leads the page.
    @State private var agentsAsked = false
    @State private var agentsAdded = false
    /// Arrived looking for something this Mac cannot run (Fan Control without fans): it has no row, so say why.
    @State private var blocked: AppFeature?

    private var hub: FeatureHubStrings { FeatureStrings.hub(l10n.language) }
    private var words: LuskoSettingsStrings { .for(l10n.language) }

    var body: some View {
        let keeping = Set(added)
        let sections = LuskoNavModel.availableSections(isAvailable: LuskoNavFeatures.isAvailable, keeping: keeping)
        let addOns = LuskoNavModel.addOns(isAvailable: LuskoNavFeatures.isAvailable, keeping: keeping)
            .map { ($0.parent, $0.members.filter { LuskoNavFeatures.isSupported($0) || keeping.contains($0) }) }
            .filter { !$0.1.isEmpty }
        let count = LuskoNavModel.availableCount(isAvailable: LuskoNavFeatures.isAvailable)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(count: count)
                    if features.needsRestartToUnload { restartNotice.padding(.top, 14) }
                    if agentsAsked { agentsCard.padding(.top, 14) }
                    if let blocked, let reason = blocked.installBlockedReason {
                        blockedCard(blocked, reason: reason).padding(.top, 14)
                    }

                    sectionTitle(words.bundlesTitle, caption: words.bundlesCaption)
                    LuskoAdaptiveGrid(minimum: 200) {
                        ForEach(FeaturePreset.allCases) { preset in bundleCard(preset) }
                    }

                    sectionTitle(words.categoriesTitle, caption: words.categoriesCaption)
                    if sections.isEmpty && addOns.isEmpty {
                        Text(words.everythingInstalled)
                            .font(.system(size: 12.5))
                            .foregroundStyle(LuskoTheme.muted)
                    } else {
                        LuskoAdaptiveGrid(minimum: 220) {
                            ForEach(sections, id: \.category) { section in
                                categoryCard(title: section.category.title) {
                                    ForEach(section.items) { item in itemRow(item) }
                                }
                            }
                            ForEach(addOns, id: \.0.id) { parent, members in
                                categoryCard(title: words.format(parent.kind == .monitor ? words.parentTabsFormat
                                                                                         : words.parentExtensionsFormat,
                                                                 parent.title)) {
                                    ForEach(members.filter { !agentsAsked || $0 != AppFeature.notchAgents.rawValue },
                                            id: \.self) { member in memberRow(member, parent: parent) }
                                }
                            }
                        }
                    }
                    Text(hub.footerNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 18)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .onAppear { takeFeatureTarget(proxy) }
            .onChange(of: router.requestID) { _, _ in takeFeatureTarget(proxy) }
            .onDisappear { added = []; agentsAsked = false; agentsAdded = false; blocked = nil }
        }
        .alert(hub.presetBatteryName, isPresented: $confirmingBattery) {
            Button(hub.presetConfirmApply) {
                withAnimation(.easeOut(duration: 0.22)) { FeatureRuntime.shared.apply(.battery) }
            }
            Button(hub.presetConfirmCancel, role: .cancel) {}
        } message: {
            Text(String(format: hub.presetConfirmFormat, hub.presetBatteryName))
        }
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(FeatureStrings.luskoNav(l10n.language).additionalApps)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            Text(count == 1 ? words.toAddOne : words.format(words.toAddFormat, count))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
        }
        .padding(.top, 16)
    }

    private func sectionTitle(_ title: String, caption: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            Text(caption)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
        }
        .padding(.top, 22)
        .padding(.bottom, 9)
        .padding(.horizontal, 2)
    }

    private var restartNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.clockwise.circle")
                .font(.system(size: 15))
                .foregroundStyle(LuskoTheme.accentInk)
                .accessibilityHidden(true)
            Text(hub.restartNote)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(hub.restartButton) { FeatureRuntime.shared.relaunchApp() }
                .buttonStyle(LuskoPillButtonStyle(small: true))
        }
        .padding(12)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    // MARK: AI Agents

    @ViewBuilder
    private var agentsCard: some View {
        let feature = AppFeature.notchAgents
        let id = feature.rawValue
        let island = LuskoNavFeatures.title(ofFeature: AppFeature.notch.rawValue)
        HStack(spacing: 12) {
            LuskoUtilityGlyph(symbolName: feature.symbolName)
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoNavFeatures.title(ofFeature: id))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(agentsAdded ? words.format(words.addedToFormat, island) : feature.hubDescription(hub))
                    .font(.system(size: 12))
                    .foregroundStyle(agentsAdded ? LuskoTheme.ok : LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if agentsAdded {
                Button(words.open) { router.request(feature.settingsDestination, targetFeature: feature) }
                    .buttonStyle(LuskoPillButtonStyle(small: true))
                    .fixedSize()
                    .accessibilityIdentifier("lusko.available.open.\(id)")
            } else {
                Button(l10n.s.urlCleanerRulesAddButton) {
                    LuskoNavFeatures.addAgents()
                    agentsAdded = true
                }
                .buttonStyle(.luskoProminent)
                .fixedSize()
                .disabled(!LuskoNavFeatures.isSupported(AppFeature.notch.rawValue))
                .accessibilityIdentifier("lusko.available.add.\(id)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
        .id(Self.agentsCardID)
    }

    private static let agentsCardID = "agentsCard"

    // MARK: Not on this Mac

    private func blockedCard(_ feature: AppFeature, reason: String) -> some View {
        HStack(spacing: 12) {
            LuskoUtilityGlyph(symbolName: feature.symbolName)
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoNavFeatures.title(ofFeature: feature.rawValue))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lusko.available.blocked.\(feature.rawValue)")
        .id(Self.blockedCardID)
    }

    private static let blockedCardID = "blockedCard"

    // MARK: Bundles

    private struct BundlePlan {
        var adds: [AppFeature]
        var removes: [AppFeature]
    }

    private func plan(for preset: FeaturePreset) -> BundlePlan {
        let installed = Set(AppFeature.allCases.filter(\.isAvailable))
        if preset == .battery {
            let result = LuskoPresetPolicy.selection(for: preset.features)
            return BundlePlan(adds: AppFeature.allCases.filter { result.contains($0) && !installed.contains($0)
                                                                   && $0.isHardwareSupported },
                              removes: AppFeature.allCases.filter { installed.contains($0) && !result.contains($0) })
        }
        return BundlePlan(adds: AppFeature.allCases.filter { preset.features.contains($0) && !installed.contains($0)
                                                               && $0.isHardwareSupported },
                          removes: [])
    }

    private func presetName(_ preset: FeaturePreset) -> String {
        switch preset {
        case .essential: return hub.presetEssentialName
        case .windows: return hub.presetWindowsName
        case .battery: return hub.presetBatteryName
        }
    }

    private func presetDescription(_ preset: FeaturePreset) -> String {
        switch preset {
        case .essential: return hub.presetEssentialDesc
        case .windows: return hub.presetWindowsDesc
        case .battery: return hub.presetBatteryDesc
        }
    }

    private func bundleCard(_ preset: FeaturePreset) -> some View {
        let plan = plan(for: preset)
        let titles = plan.adds.map { LuskoNavFeatures.title(ofFeature: $0.rawValue) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(presetName(preset))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            Text(presetDescription(preset))
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if plan.adds.isEmpty && plan.removes.isEmpty {
                HStack(alignment: .center, spacing: 8) {
                    Text(words.allInstalled)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                    Spacer(minLength: 4)
                    LuskoNavTag(text: words.done, tone: .ok)
                }
            } else if preset == .battery {
                HStack(alignment: .center, spacing: 8) {
                    Text(plan.removes.isEmpty
                         ? words.format(words.addsFormat, plan.adds.count)
                         : words.format(words.uninstallsOthersFormat, plan.removes.count))
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(hub.presetApplyButton) { confirmingBattery = true }
                        .buttonStyle(LuskoPillButtonStyle(small: true))
                        .fixedSize()
                }
            } else {
                // The list gets the card's full width and the button its own line: side by side in the
                // two-column grid, German names broke mid-word and "5 hinzufügen" truncated (VM, 772 wide).
                Text(words.format(words.addsListFormat, plan.adds.count, LuskoLocale.list(titles, language: l10n.language)))
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    Button(words.format(words.addCountFormat, plan.adds.count)) {
                        withAnimation(.easeOut(duration: 0.22)) {
                            FeatureRuntime.shared.setAvailable(plan.adds, true)
                        }
                    }
                    .buttonStyle(LuskoPillButtonStyle(small: true))
                    .fixedSize()
                    .accessibilityLabel(words.format(words.addFromBundleFormat, plan.adds.count, presetName(preset)))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 128, maxHeight: .infinity, alignment: .topLeading)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    // MARK: Category cards

    private func categoryCard<Rows: View>(title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(LuskoTheme.muted)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            rows()
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .luskoCardBackground(radius: LuskoTheme.cardRadius)
    }

    @ViewBuilder
    private func itemRow(_ item: LuskoNavItem) -> some View {
        if added.contains(item.id), LuskoNavModel.isInstalled(item, isAvailable: LuskoNavFeatures.isAvailable) {
            addedRow(id: item.id, title: item.title, icon: LuskoNavIcon(item: item),
                     where: words.format(words.addedToSidebarFormat, item.category.title),
                     short: words.format(words.addedToFormat, item.category.title),
                     open: { LuskoNavRoute.open(item) },
                     undo: { LuskoNavFeatures.uninstall(item) })
        } else {
            let supported = LuskoNavModel.installFeatures(for: item, isBeta: LuskoNavFeatures.isBeta)
                .contains(where: LuskoNavFeatures.isSupported)
            let reason = AppFeature(rawValue: item.primary)?.installBlockedReason
            availableRow(id: item.id, title: item.title, icon: LuskoNavIcon(item: item),
                         tag: item.isApp ? LuskoNavTag(text: words.tagApp)
                              : (LuskoNavFeatures.isBeta(item.primary) ? LuskoNavTag(text: words.tagBeta, tone: .warn) : nil),
                         help: LuskoNavFeatures.summary(of: item) + "\n" + LuskoNavFeatures.needsText(for: item),
                         blockedReason: supported ? nil : (reason ?? words.notAvailableOnMac)) {
                LuskoNavFeatures.install(item)
                added.append(item.id)
                LuskoNavState.shared.revealSection(of: item)
            }
        }
    }

    @ViewBuilder
    private func memberRow(_ member: String, parent: LuskoNavItem) -> some View {
        let feature = AppFeature(rawValue: member)
        let icon = LuskoUtilityGlyph(symbolName: feature?.symbolName ?? parent.symbolName)
        if added.contains(member), LuskoNavFeatures.isAvailable(member) {
            addedRow(id: member, title: LuskoNavFeatures.title(ofFeature: member), icon: icon,
                     where: words.format(words.addedToFormat, parent.title),
                     short: words.format(words.addedToFormat, parent.title),
                     open: {
                         if let feature, feature == .notchAgents {
                             router.request(feature.settingsDestination, targetFeature: feature)
                         } else {
                             LuskoNavRoute.open(parent)
                         }
                     },
                     undo: { LuskoNavFeatures.setMember(member, installed: false) })
        } else {
            availableRow(id: member, title: LuskoNavFeatures.title(ofFeature: member), icon: icon,
                         tag: LuskoNavFeatures.isBeta(member) ? LuskoNavTag(text: words.tagBeta, tone: .warn) : nil,
                         help: feature?.hubDescription(hub) ?? "",
                         blockedReason: nil) {
                LuskoNavFeatures.installMember(member)
                added.append(member)
                LuskoNavState.shared.revealSection(of: parent)
            }
        }
    }

    /// What a row turns into once its + is pressed: in the same place, Open where the + was, so nothing slides under
    /// the pointer, with where it went and the two things to do next. Undo puts the + back.
    /// One line where the card is wide enough; in the narrow two-column grid the name keeps the first line with Open
    /// and the location and Undo take a second, rather than the buttons wrapping (seen on the VM at 772 wide).
    private func addedRow<Icon: View>(id: String, title: String, icon: Icon, where location: String, short: String,
                                      open: @escaping () -> Void, undo: @escaping () -> Void) -> some View {
        let name = Text(title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(LuskoTheme.ink)
            .lineLimit(1)
        let undoButton = Button(words.undo) {
            withAnimation(.easeOut(duration: 0.18)) {
                undo()
                added.removeAll { $0 == id }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(LuskoTheme.muted)
        .lineLimit(1)
        .fixedSize()
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .help(words.format(words.uninstallAgainFormat, title))
        .accessibilityIdentifier("lusko.available.undo.\(id)")
        let openButton = Button(words.open, action: open)
            .buttonStyle(LuskoPillButtonStyle(small: true))
            .fixedSize()
            .help(words.format(words.showWithSettingsFormat, title))
            .accessibilityIdentifier("lusko.available.open.\(id)")
        func addedLine(_ words: String) -> some View {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .accessibilityHidden(true)
                Text(words).lineLimit(1)
            }
            .font(.system(size: 11))
            .foregroundStyle(LuskoTheme.ok)
            .help(location)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    name.fixedSize()
                    addedLine(location).fixedSize()
                }
                Spacer(minLength: 4)
                undoButton
                openButton
            }
            HStack(alignment: .top, spacing: 9) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        name
                        Spacer(minLength: 4)
                        openButton
                    }
                    HStack(spacing: 6) {
                        // The category is the card's own heading, so the bare word does where the full line would cut.
                        ViewThatFits(in: .horizontal) {
                            addedLine(short).fixedSize()
                            addedLine(words.addedWord)
                        }
                        Spacer(minLength: 4)
                        undoButton
                    }
                }
            }
            .padding(.vertical, 3)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LuskoTheme.ok.opacity(0.08))
            .padding(.horizontal, 4))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words.format(words.addedFormat, title))
        .id(id)
    }

    private func availableRow<Icon: View>(id: String, title: String, icon: Icon, tag: LuskoNavTag?,
                                          help: String, blockedReason: String?,
                                          install: @escaping () -> Void) -> some View {
        let name = Text(title)
            .font(.system(size: 12.5))
            .foregroundStyle(blockedReason == nil ? LuskoTheme.ink : LuskoTheme.muted)
        return HStack(spacing: 9) {
            icon
            // Name and badge share a line when they fit; otherwise the badge drops under the name, so a long
            // German compound ("Zwischenablage-Verlauf") wraps at its hyphen instead of mid-word (VM, 772 wide).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    name.lineLimit(1).fixedSize()
                    if let tag { tag }
                }
                VStack(alignment: .leading, spacing: 3) {
                    name
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let tag { tag }
                }
                .padding(.vertical, 3)
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            if let blockedReason {
                Text(words.notOnThisMac)
                    .font(.system(size: 11))
                    .foregroundStyle(LuskoTheme.muted)
                    .help(blockedReason)
            } else {
                Button {
                    withAnimation(.easeOut(duration: 0.22)) { install() }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(LuskoTheme.accentInk)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(hovered == id ? LuskoTheme.accentSoft : Color.clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(words.format(words.installItemFormat, title))
                .accessibilityLabel(words.format(words.installItemFormat, title))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(highlighted == id ? LuskoTheme.accent : Color.clear, lineWidth: 1.5)
            .padding(.horizontal, 4))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .help(help)
        .id(id)
    }

    // MARK: Arriving from search

    /// A search or "show in Features" for a feature lands here. An installed
    /// one goes to its page; one that is not is shown and outlined here.
    private func takeFeatureTarget(_ proxy: ScrollViewProxy) {
        guard let target = router.pendingFeatureTarget else { return }
        router.consumeFeatureTarget(id: target.id)
        blocked = target.feature.installBlockedReason == nil ? nil : target.feature
        if blocked != nil {
            DispatchQueue.main.async {
                withAnimation(scrollRevealAnimation(.easeInOut(duration: 0.2))) {
                    proxy.scrollTo(Self.blockedCardID, anchor: .top)
                }
            }
            return
        }
        if target.feature == .notchAgents, !NotchAgentSupport.isEnabled() {
            agentsAsked = true
            agentsAdded = false
            DispatchQueue.main.async {
                withAnimation(scrollRevealAnimation(.easeInOut(duration: 0.2))) {
                    proxy.scrollTo(Self.agentsCardID, anchor: .top)
                }
            }
            return
        }
        guard let item = LuskoNavCatalog.item(forFeature: target.feature.rawValue) else { return }
        let rowID: String
        if LuskoNavModel.isInstalled(item, isAvailable: LuskoNavFeatures.isAvailable) {
            if item.members.count > 1, !target.feature.isAvailable {
                rowID = target.feature.rawValue
            } else {
                DispatchQueue.main.async { LuskoNavRoute.open(item) }
                return
            }
        } else {
            rowID = item.id
        }
        highlighted = rowID
        DispatchQueue.main.async {
            withAnimation(scrollRevealAnimation(.easeInOut(duration: 0.2))) { proxy.scrollTo(rowID, anchor: .center) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if highlighted == rowID { withAnimation(.easeOut(duration: 0.3)) { highlighted = nil } }
        }
    }
}
