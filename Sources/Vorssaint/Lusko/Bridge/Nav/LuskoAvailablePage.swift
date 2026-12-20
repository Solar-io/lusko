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

    private var hub: FeatureHubStrings { FeatureStrings.hub(l10n.language) }

    var body: some View {
        let sections = LuskoNavModel.availableSections(isAvailable: LuskoNavFeatures.isAvailable)
        let addOns = LuskoNavModel.addOns(isAvailable: LuskoNavFeatures.isAvailable)
            .map { ($0.parent, $0.members.filter(LuskoNavFeatures.isSupported)) }
            .filter { !$0.1.isEmpty }
        let count = sections.reduce(0) { $0 + $1.items.count }

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(count: count)
                    if features.needsRestartToUnload { restartNotice.padding(.top, 14) }

                    sectionTitle("Start with a bundle", caption: "several tools in one click")
                    LuskoAdaptiveGrid(minimum: 200) {
                        ForEach(FeaturePreset.allCases) { preset in bundleCard(preset) }
                    }

                    sectionTitle("Everything else, by category",
                                 caption: "the + adds it to that category in the sidebar")
                    if sections.isEmpty && addOns.isEmpty {
                        Text("Everything is installed.")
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
                                categoryCard(title: parent.kind == .monitor ? "\(parent.title) tabs"
                                                                             : "\(parent.title) extensions") {
                                    ForEach(members, id: \.self) { member in memberRow(member, parent: parent) }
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
            Text(count == 1 ? "1 thing you can add" : "\(count) things you can add")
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
            HStack(alignment: .center, spacing: 8) {
                if plan.adds.isEmpty && plan.removes.isEmpty {
                    Text("All installed")
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                    Spacer(minLength: 4)
                    LuskoNavTag(text: "Done", tone: .ok)
                } else if preset == .battery {
                    Text(plan.removes.isEmpty
                         ? "Adds \(plan.adds.count)"
                         : "Uninstalls \(plan.removes.count) others")
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(hub.presetApplyButton) { confirmingBattery = true }
                        .buttonStyle(LuskoPillButtonStyle(small: true))
                } else {
                    Text("Adds \(plan.adds.count): " + ListFormatter.localizedString(byJoining: titles))
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Add \(plan.adds.count)") {
                        withAnimation(.easeOut(duration: 0.22)) {
                            FeatureRuntime.shared.setAvailable(plan.adds, true)
                        }
                    }
                    .buttonStyle(LuskoPillButtonStyle(small: true))
                    .accessibilityLabel("Add \(plan.adds.count) from \(presetName(preset))")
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

    private func itemRow(_ item: LuskoNavItem) -> some View {
        let supported = LuskoNavModel.installFeatures(for: item, isBeta: LuskoNavFeatures.isBeta)
            .contains(where: LuskoNavFeatures.isSupported)
        let reason = AppFeature(rawValue: item.primary)?.installBlockedReason
        return availableRow(id: item.id, title: item.title, icon: LuskoNavIcon(item: item),
                            tag: item.isApp ? LuskoNavTag(text: "App")
                                 : (LuskoNavFeatures.isBeta(item.primary) ? LuskoNavTag(text: "Beta", tone: .warn) : nil),
                            help: LuskoNavFeatures.summary(of: item) + "\n" + LuskoNavFeatures.needsText(for: item),
                            blockedReason: supported ? nil : (reason ?? "Not available on this Mac")) {
            LuskoNavFeatures.install(item)
        }
    }

    private func memberRow(_ member: String, parent: LuskoNavItem) -> some View {
        let feature = AppFeature(rawValue: member)
        let icon = LuskoUtilityGlyph(symbolName: feature?.symbolName ?? parent.symbolName)
        return availableRow(id: member, title: LuskoNavFeatures.title(ofFeature: member), icon: icon,
                            tag: LuskoNavFeatures.isBeta(member) ? LuskoNavTag(text: "Beta", tone: .warn) : nil,
                            help: feature?.hubDescription(hub) ?? "",
                            blockedReason: nil) {
            LuskoNavFeatures.installMember(member)
        }
    }

    private func availableRow<Icon: View>(id: String, title: String, icon: Icon, tag: LuskoNavTag?,
                                          help: String, blockedReason: String?,
                                          install: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            icon
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(blockedReason == nil ? LuskoTheme.ink : LuskoTheme.muted)
                // The name wraps rather than truncating, and outranks the badge for space.
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if let tag { tag }
            Spacer(minLength: 4)
            if let blockedReason {
                Text("Not on this Mac")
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
                .help("Install \(title)")
                .accessibilityLabel("Install \(title)")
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
