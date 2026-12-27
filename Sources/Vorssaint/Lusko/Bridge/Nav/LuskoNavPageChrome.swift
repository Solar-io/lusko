// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The header every item page gets (opt-1 utility page of the IA mockups):
// where it sits, its star, its icon, title and description, the on/off switch
// for a utility, Open for an app, a status line and the menu bar choice. The
// page's own settings follow in a centred column. Uninstall lives in the gear
// menu at the top right, where it is out of the way of everyday use.
//
// Upstream pages keep their content as it is; only their surroundings change.
// Their Forms are told to drop their own ground so the warm page shows through.

import SwiftUI

struct LuskoNavPageChrome<Content: View>: View {
    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var l10n = L10n.shared
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            if router.page == .features || router.destination == LuskoNavRoute.mouseOverview {
                content
            } else if case .mixer(let pageID) = router.page, pageID == LuskoNavRoute.gearPageID {
                content
            } else if let item = LuskoNavRoute.item(for: router.destination, sidebarFeature: router.sidebarFeature) {
                VStack(spacing: 0) {
                    LuskoNavPageHeader(item: item)
                    content
                        .frame(maxWidth: item.kind == .utility ? LuskoTheme.utilityColumnWidth + 60 : 920)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            } else {
                VStack(spacing: 0) {
                    LuskoGearSubpageHeader(title: gearTitle)
                    content
                        .frame(maxWidth: LuskoTheme.utilityColumnWidth + 100)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LuskoTheme.window)
    }

    private var gearTitle: String {
        LuskoNavDirectory.gearPages(l10n.s, language: l10n.language)
            .first { $0.destination == router.destination }?.title
            ?? LuskoNavDirectory.gearPages(l10n.s, language: l10n.language)
                .first { $0.destination.page == router.destination.page }?.title
            ?? ""
    }
}

// MARK: - Item header

struct LuskoNavPageHeader: View {
    let item: LuskoNavItem
    @ObservedObject private var state = LuskoNavState.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var superKey = SuperKeyService.shared
    @ObservedObject private var bluetooth = BluetoothSleepService.shared
    private let padPlace = LuskoPadPlaceReader()
    @State private var confirmingUninstall = false
    @State private var switchOn = false
    /// Time Zones works on demand, except for the clock it may keep in the menu bar.
    @State private var clockSentence: String?

    /// The Scratchpad opens where its page says, so its header follows that choice.
    private var isScratchpad: Bool { item.id == AppFeature.scratchpad.rawValue }
    private var installed: Bool { LuskoNavModel.isInstalled(item, isAvailable: LuskoNavFeatures.isAvailable) }
    private var words: LuskoSettingsStrings { .for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            topBar
            titleRow
            if installed { statusGroup }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
        .frame(maxWidth: .infinity)
        .onAppear(perform: readState)
        .onChange(of: item.id) { _, _ in readState() }
        .onChange(of: l10n.language) { _, _ in readState() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in readState() }
        .alert(words.format(words.uninstallConfirmFormat, item.title), isPresented: $confirmingUninstall) {
            Button(words.uninstall, role: .destructive) {
                withAnimation(.easeOut(duration: 0.2)) { LuskoNavFeatures.uninstall(item) }
            }
            Button(words.cancel, role: .cancel) {}
        } message: {
            Text(words.uninstallMessage)
        }
    }

    private func readState() {
        let on = LuskoNavFeatures.switchState(for: item) ?? false
        if on != switchOn { switchOn = on }
        let clock = item.id == LuskoTimeZonesFeature.id
            ? LuskoTimeZonesSettings.runningSentence(language: l10n.language) : nil
        if clock != clockSentence { clockSentence = clock }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Text(item.category.title)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            Text(item.title)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .lineLimit(1)
            Spacer(minLength: 8)
            let favorite = state.isFavorite(item.id)
            Button {
                state.toggleFavorite(item.id)
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
            }
            .buttonStyle(LuskoRoundIconButtonStyle(active: favorite))
            .help(favorite ? words.removeFromFavorites : words.addToFavorites)
            .accessibilityLabel(favorite ? words.removeFromFavorites : words.addToFavorites)
            if installed { gearMenu }
        }
        .frame(height: 32)
        .accessibilityElement(children: .contain)
    }

    private var gearMenu: some View {
        Menu {
            if item.members.count > 1 {
                Section(item.kind == .monitor ? words.tabs : words.extensions) {
                    ForEach(item.members.filter { $0 != item.primary || item.kind == .monitor }
                        .filter(LuskoNavFeatures.isSupported), id: \.self) { member in
                        Toggle(LuskoNavFeatures.title(ofFeature: member), isOn: Binding(
                            get: { LuskoNavFeatures.isAvailable(member) },
                            set: { LuskoNavFeatures.setMember(member, installed: $0) }))
                    }
                }
                Divider()
            }
            Button(words.format(words.uninstallItemMenuFormat, item.title), role: .destructive) { confirmingUninstall = true }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(LuskoRoundIconButtonFace())
        .luskoFocusRing(Circle())
        .fixedSize()
        .help(words.format(words.itemOptionsFormat, item.title))
        .accessibilityLabel(words.format(words.itemOptionsFormat, item.title))
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 14) {
            LuskoNavLargeIcon(item: item, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    if item.isApp { LuskoNavTag(text: words.tagApp) }
                    if LuskoNavFeatures.isBeta(item.primary) { LuskoNavTag(text: words.tagBeta, tone: .warn) }
                }
                let summary = isScratchpad ? padPlace.place.summary(FeatureStrings.scratchpad(l10n.language))
                    : LuskoNavFeatures.summary(of: item)
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.muted)
                        // Whole text: the privacy sentence is the last one and must never be cut.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            primaryControl
        }
    }

    @ViewBuilder
    private var primaryControl: some View {
        if !installed {
            Button(words.install) { LuskoNavFeatures.install(item) }
                .buttonStyle(LuskoPillButtonStyle(prominent: true))
        } else if LuskoNavFeatures.switchKey(for: item) != nil {
            Toggle(isOn: Binding(get: { switchOn }, set: { on in
                switchOn = on
                LuskoNavFeatures.setSwitch(on, for: item)
            })) {
                Text(item.title)
            }
            .toggleStyle(LuskoSwitchStyle())
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(words.format(words.itemOnFormat, item.title))
        } else if LuskoAppLaunch.canOpen(item.id) {
            Button(LuskoAppLaunch.opening(for: item.id) == .overlay ? words.start : words.open) {
                LuskoAppLaunch.open(item.id)
            }
            .buttonStyle(LuskoPillButtonStyle(prominent: true))
            .accessibilityLabel(words.format(words.openItemFormat, item.title))
        }
    }

    private var statusGroup: some View {
        LuskoNavGroup("") {
            HStack(spacing: 10) {
                Image(systemName: statusSymbol.name)
                    .font(.system(size: 14))
                    .foregroundStyle(statusSymbol.color)
                    .accessibilityHidden(true)
                Text(statusText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if !item.supportedPlacements.isEmpty {
                LuskoHairline()
                LuskoMenuPlacementPicker(itemID: item.id)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }
        }
    }

    /// Cloud Mount in a build without its `lusko-rclone` helper: the page banner says
    /// it cannot run, so the status line must not say "Ready".
    private var unavailableInBuild: Bool {
        !LuskoBuildAvailability.canRunHere(item.id)
    }

    /// A grant the tool needs and does not have. Only the two macOS lets an app read back.
    private var missesPermission: Bool {
        let needed = AppFeature(rawValue: item.primary)?.permissions ?? []
        return (needed.contains(.accessibility) && !permissions.accessibility)
            || (needed.contains(.screenRecording) && !permissions.screenRecording)
    }

    private var notReady: Bool {
        LuskoNavHealth.isNotReady(itemID: item.id, missesPermission: missesPermission,
                                  superKeyFailure: superKey.mappingFailure,
                                  bluetoothRefused: bluetooth.accessRefused)
    }

    private var statusSymbol: (name: String, color: Color) {
        if item.kind == .utility, let on = LuskoNavFeatures.switchState(for: item), !on {
            return ("pause.circle", LuskoTheme.muted)
        }
        if unavailableInBuild { return ("exclamationmark.triangle", LuskoTheme.warn) }
        if notReady { return ("exclamationmark.triangle", LuskoTheme.warn) }
        if isScratchpad { return (padPlace.place.symbolName, LuskoTheme.accentInk) }
        if item.isApp { return ("macwindow", LuskoTheme.accentInk) }
        return ("checkmark.circle", LuskoTheme.ok)
    }

    /// One plain sentence or two: what state it is in, what it keeps running,
    /// what it needs.
    private var statusText: String {
        let needs = LuskoNavFeatures.needsText(for: item)
        let needsSentence = needs == words.noPermissions ? "" : " \(needs)."
        if unavailableInBuild { return words.statusUnavailable }
        if notReady, LuskoNavFeatures.switchState(for: item) != false {
            return LuskoNavHealth.notReadyText(LuskoToolWords.text("Not ready."), needsSentence: needsSentence,
                                               missesPermission: missesPermission)
        }
        switch item.kind {
        case .monitor:
            return words.statusMonitor + needsSentence
        case .app:
            if isScratchpad { return padPlace.place.openingSentence(language: l10n.language) + needsSentence }
            let opens = LuskoAppLaunch.openingSentence(
                LuskoAppLaunch.canOpen(item.id) ? LuskoAppLaunch.opening(for: item.id) : nil, language: l10n.language)
            return opens + needsSentence
        case .utility:
            let energy = LuskoNavFeatures.energyText(for: item)
            if let on = LuskoNavFeatures.switchState(for: item) {
                if on { return words.format(words.statusOnFormat, energy) + needsSentence }
                // With several switches on the page there is none up here
                // (it would have to pick which ones to turn back on).
                return (LuskoNavFeatures.switchKey(for: item) == nil
                    ? words.statusOffBelow
                    : words.statusOffSwitch) + needsSentence
            }
            return (clockSentence ?? words.statusReady) + needsSentence
        }
    }
}

// MARK: - Pages under the gear

struct LuskoGearSubpageHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Button(LuskoNavCategory.gear.title) { SettingsRouter.shared.request(LuskoNavRoute.gear) }
                .buttonStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.accentInk)
            if !title.isEmpty {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(LuskoTheme.muted)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink2)
            }
            Spacer()
        }
        .frame(height: 32)
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
        .frame(maxWidth: .infinity)
    }
}

/// The page under the gear: everything about Lusko itself, then Permissions.
struct LuskoGearPage: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var hovered: SettingsSidebarItem.ID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    LuskoCircledGlyph(symbolName: "gearshape", size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LuskoNavCategory.gear.title)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(LuskoTheme.ink)
                        Text(LuskoSettingsStrings.for(l10n.language).gearCaption)
                            .font(.system(size: 12.5))
                            .foregroundStyle(LuskoTheme.muted)
                    }
                }
                .padding(.top, 10)

                LuskoNavGroup(LuskoSettingsStrings.for(l10n.language).gearGroup) {
                    let pages = LuskoNavDirectory.gearPages(l10n.s, language: l10n.language)
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        if index > 0 { LuskoHairline(inset: 46) }
                        Button {
                            SettingsRouter.shared.request(page.destination)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: page.icon)
                                    .font(.system(size: 14))
                                    .foregroundStyle(LuskoTheme.muted)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(page.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(LuskoTheme.ink)
                                    Text(page.caption)
                                        .font(.system(size: 12))
                                        .foregroundStyle(LuskoTheme.muted)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(LuskoTheme.muted)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 48)
                            .background(hovered == page.id ? LuskoTheme.well.opacity(0.6) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = page.id } else if hovered == page.id { hovered = nil }
                        }
                    }
                }

                LuskoNavGroup(FeatureStrings.hub(l10n.language).tabPermissions) {
                    PermissionsPortalSections(hub: FeatureStrings.hub(l10n.language))
                        .padding(14)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
            .frame(maxWidth: .infinity)
        }
    }
}

/// An item with nothing else to set: the header says it all.
struct LuskoNavItemOnlyPage: View {
    let itemID: String
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let words = LuskoSettingsStrings.for(l10n.language)
        VStack {
            Text(words.format(words.nothingElseFormat, LuskoNavCatalog.item(forID: itemID)?.title ?? itemID))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.muted)
                .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// An app with nothing to set (Renamer, Disk Usage): what it does with your files, in one card. Open is the header's, so the page does
/// not repeat it.
struct LuskoAppNotePage: View {
    let note: String
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LuskoNavGroup(LuskoSettingsStrings.for(l10n.language).howItWorks) {
                Text(note)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .frame(maxWidth: LuskoTheme.utilityColumnWidth + 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension LuskoNavRoute {
    /// The view for a `.mixer(pageID)` route: the nav's own pages, else the
    /// registry's.
    @MainActor
    @ViewBuilder
    static func view(pageID: String) -> some View {
        if pageID == gearPageID {
            LuskoGearPage()
        } else if pageID == aiModelsPageID {
            LuskoAIModelsPage()
        } else if pageID == neverLearnPageID {
            LuskoNeverLearnPage()
        } else if pageID.hasPrefix(itemPagePrefix) {
            LuskoNavItemOnlyPage(itemID: String(pageID.dropFirst(itemPagePrefix.count)))
        } else {
            LuskoRegistry.settingsView(pageID: pageID)
        }
    }
}
