// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Lusko menu bar dropdown (IA track C). It replaces the strip of fifteen
// icons with a list:
//
//   - System Monitor on top, as six small cards: each number over its recent
//     history as bars (docs/design/apps). Open, or a card, opens the System
//     Monitor window (there is no second, in-dropdown monitor view).
//   - One row per item set to "In Lusko menu" (`mixer.menuItems`): a status dot,
//     the name and what it is doing, on one line. An app opens its window, an
//     item with a card drills into that card, a plain utility has a switch.
//   - Then the menu's own rows: Open Lusko, Edit this menu (reorders, removes
//     and adds rows), updates, feedback in a beta, Quit.
//
// Rules live in `LuskoMenuRows` and `LuskoMonitorTabs` (Foundation, tested).
// `MenuPanelView` shows this when it is not inside the Dynamic Island, which
// keeps its own icon strip in v1 (open question 3). The menu bar readouts are
// separate status items and do not change; clicking one lands here, on the
// matching tab.

import AppKit
import Combine
import SwiftUI

// MARK: - State

enum LuskoMenuMode: Equatable {
    case list
    /// A panel section, by `PanelSectionID` raw value, for the item `itemID`.
    case section(String, itemID: String)
    case tool(LuskoMenuTool)
    case edit
}

/// What the dropdown shows, kept outside the view so `MenuPanelView` can ask
/// what to sample and so a readout click can route here.
@MainActor
final class LuskoMenuState: ObservableObject {
    static let shared = LuskoMenuState()

    @Published var mode: LuskoMenuMode = .list
    /// `mixer.menuItems` and the own-icon list, re-read when defaults change.
    @Published private(set) var stored: [String] = []
    @Published private(set) var ownIcons: [String] = []
    private var lastRequestSerial: Int?
    private var defaultsObserver: AnyCancellable?
    private var focusObserver: AnyCancellable?

    private init() {
        reload()
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
        // Routed as the request is made, not when the view next draws: a
        // readout click sets the request and shows the popover in one go.
        focusObserver = MenuPanelFocus.shared.$request
            .receive(on: RunLoop.main)
            .sink { [weak self] request in self?.apply(request) }
    }

    private func reload() {
        let rows = UserDefaults.standard.stringArray(forKey: LuskoNavDefaults.menuItems) ?? []
        let icons = LuskoMenuPlacement.ownIconIDs()
        if rows != stored { stored = rows }
        if icons != ownIcons { ownIcons = icons }
    }

    static let summaryNeeds = SystemMonitorPanelNeeds(network: true, disk: true, cpu: true, memory: true, battery: true)

    var showsMonitorCard: Bool {
        LuskoMenuRows.showsMonitor(stored: stored, isFeatureInstalled: LuskoMonitorInstall.isInstalled)
    }

    var rowIDs: [String] {
        LuskoMenuRows.rowIDs(stored: stored, isFeatureInstalled: LuskoMonitorInstall.isInstalled,
                             canRun: LuskoBuildAvailability.canRunHere)
    }

    /// What the dropdown samples right now. Nothing unless numbers are on screen.
    var monitorNeeds: SystemMonitorPanelNeeds {
        switch mode {
        case .list: return showsMonitorCard ? Self.summaryNeeds : .none
        case .section, .tool, .edit: return .none
        }
    }

    func syncSampling() {
        SystemMonitor.shared.setMenuPanelNeeds(monitorNeeds)
    }

    // MARK: Navigation

    func go(_ next: LuskoMenuMode) {
        guard next != mode else { return }
        mode = next
        syncSampling()
    }

    /// System Monitor is one window; the dropdown only links to it. `tab` is the card clicked, nil for Open.
    func openMonitor(_ tab: LuskoMonitorTab? = nil) {
        appDelegate()?.closePopover()
        LuskoSystemMonitorWindow.show(tab: LuskoMonitorTabs.landing(for: tab, in: LuskoMonitorInstall.tabs(.window)))
    }

    func back() { go(.list) }

    /// A focus request from the app: the Lusko icon (normal), a menu bar
    /// readout (metric) or a deep link to a section.
    func apply(_ request: MenuPanelFocusRequest?) {
        guard let request, request.serial != lastRequestSerial else { return }
        lastRequestSerial = request.serial
        switch request.target {
        case .normal:
            go(.list)
        case .section(let id):
            route(sectionID: id.rawValue)
        }
    }

    private func route(sectionID: String) {
        let monitorTabs: [String: LuskoMonitorTab] = [
            "system": .cpu, "network": .network, "disk": .disk, "power": .battery, "fanControl": .fans,
            LuskoPanelSections.sectionID(for: "processes"): .processes,
        ]
        if let tab = monitorTabs[sectionID] {
            openMonitor(tab)
            return
        }
        let owner = LuskoNavCatalog.all.first { LuskoMenuRows.panelSectionID(for: $0.id) == sectionID }
        go(.section(sectionID, itemID: owner?.id ?? sectionID))
    }

    // MARK: Editing

    func move(visible: [String], from source: IndexSet, to destination: Int) {
        let next = LuskoMenuRows.reordered(stored: stored, visible: visible, from: source, to: destination)
        UserDefaults.standard.set(next, forKey: LuskoNavDefaults.menuItems)
        reload()
    }

    func set(_ mode: LuskoMenuPlacementMode, for itemID: String) {
        LuskoMenuPlacement.set(mode, for: itemID)
        reload()
        syncSampling()
    }
}

// MARK: - The dropdown

struct LuskoMenuList: View {
    /// The usable height under the menu bar, from `MenuPanelView`.
    let maxHeight: CGFloat
    @ObservedObject private var state = LuskoMenuState.shared
    @ObservedObject private var panelFocus = MenuPanelFocus.shared
    @ObservedObject private var features = FeatureRuntime.shared
    /// The rows read `LuskoMenuStrings.current`; a new language redraws the whole menu (`.id` below).
    @ObservedObject private var l10n = L10n.shared
    @State private var contentHeight: CGFloat = 0
    @State private var topHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    static let width: CGFloat = 332
    static let innerWidth: CGFloat = 308
    /// The list reads as one menu, so its parts sit closer than a drilled-in card does.
    private var spacing: CGFloat { state.mode == .list ? 4 : 10 }
    private let padding: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            VStack(alignment: .leading, spacing: spacing) {
                UpdateBanner()
                header
            }
            .luskoMeasureHeight($topHeight)
            .luskoChrome()

            OverlayScrollView(measuredHeight: $contentHeight) {
                content
                    .frame(width: Self.innerWidth)
                    .modifier(LuskoMenuContentChrome(applies: !showsClipboard))
            }
            .frame(width: Self.innerWidth, height: scrollHeight)

            footer
                .luskoMeasureHeight($footerHeight)
                .luskoChrome()
        }
        .id(l10n.language)
        .padding(padding)
        .frame(width: Self.width, height: panelHeight, alignment: .top)
        .background(LuskoMenuGround(clipboard: showsClipboard))
        .onAppear {
            state.apply(panelFocus.request)
            state.syncSampling()
        }
        .onChange(of: panelFocus.request) { _, request in state.apply(request) }
        .onReceive(NotificationCenter.default.publisher(for: .menuPanelWillShow)) { _ in state.syncSampling() }
        .onChange(of: state.showsMonitorCard) { _, _ in state.syncSampling() }
        .accessibilityIdentifier("mixer.menu")
    }

    /// The clipboard keeps its own design (2026-11-20); see `LuskoMenuGround`.
    private var showsClipboard: Bool {
        state.mode == .tool(.clipboard)
    }

    // MARK: Height

    private var chrome: CGFloat { topHeight + footerHeight + spacing * 2 + padding * 2 }

    private var scrollHeight: CGFloat {
        let measured = contentHeight == 0 ? estimatedContentHeight : contentHeight
        return max(60, min(measured, maxHeight - chrome))
    }

    private var panelHeight: CGFloat { min(maxHeight, chrome + scrollHeight) }

    private var estimatedContentHeight: CGFloat {
        switch state.mode {
        case .list: return 190 + CGFloat(state.rowIDs.count + LuskoMenuWebSiteRows.sites().count) * 31
        case .section, .tool, .edit: return 320
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        switch state.mode {
        case .list:
            // The list opens on System Monitor's cards (docs/design/apps). Updates and feedback are rows of the
            // footer, as in a menu.
            EmptyView()
        case .section(_, let itemID):
            LuskoMenuNavHeader(title: LuskoNavCatalog.item(forID: itemID)?.title ?? "", back: state.back) { EmptyView() }
        case .tool:
            // The tool draws its own title and close button.
            EmptyView()
        case .edit:
            LuskoMenuNavHeader(title: LuskoMenuStrings.current.editMenu, back: state.back) {
                Button(LuskoMenuStrings.current.done, action: state.back)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .accessibilityIdentifier("mixer.menu.edit.done")
            }
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch state.mode {
        case .list:
            LuskoMenuRootList()
        case .section(let id, _):
            if let section = PanelSectionID(rawValue: id) {
                PanelSectionView(id: section, collapsible: false)
            }
        case .tool(let tool):
            LuskoMenuToolView(tool: tool, close: state.back)
        case .edit:
            LuskoMenuEditor()
        }
    }

    // MARK: Footer

    @ViewBuilder
    private var footer: some View {
        if state.mode == .list {
            LuskoMenuListFooter(openLusko: openLusko)
        } else {
            // A drilled-in card keeps the compact bar, so its own content has the room.
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                LuskoMenuFooterButton(title: LuskoMenuStrings.current.openLusko, systemImage: "macwindow", action: openLusko)
                    .accessibilityIdentifier("mixer.menu.openMixer")
                LuskoMenuIconButton(systemImage: "power", help: L10n.shared.s.panelQuit, bordered: true) {
                    NSApp.terminate(nil)
                }
                .accessibilityIdentifier("mixer.menu.quit")
            }
            .frame(height: 30)
        }
    }

    private func openLusko() {
        // The hosted tool's own page, or the general one.
        SettingsRouter.shared.page = PanelInteractionState.shared.hostedSettingsPage ?? .general
        appDelegate()?.openSettingsWindow()
        // The panel floats above every window, this one included.
        appDelegate()?.closePopover()
    }
}

/// The list's footer, as the last rows of a menu: Open Lusko, Edit this menu, updates, feedback in a beta, Quit.
private struct LuskoMenuListFooter: View {
    let openLusko: () -> Void
    @ObservedObject private var state = LuskoMenuState.shared
    @ObservedObject private var updater = LuskoUpdateService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let words = LuskoMenuStrings.for(l10n.language)
        VStack(alignment: .leading, spacing: 1) {
            LuskoHairline()
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
            LuskoMenuCommandRow(title: words.openLuskoMenuItem, shortcut: "⌘,", action: openLusko)
                .keyboardShortcut(",", modifiers: .command)
                .accessibilityIdentifier("mixer.menu.openMixer")
            LuskoMenuCommandRow(title: words.editThisMenu) { state.go(.edit) }
                .accessibilityIdentifier("mixer.menu.edit")
            #if !LUSKO_NO_RCLONE
            if let progress = updater.buttonProgress {
                HStack(spacing: 8) {
                    Text(words.updating)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.ink)
                    Spacer(minLength: 8)
                    ProgressView().controlSize(.mini)
                    Text(progress).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .accessibilityElement(children: .combine)
            } else {
                LuskoMenuCommandRow(title: words.checkForUpdates) { updater.updateNow() }
                    .accessibilityIdentifier("mixer.menu.update")
            }
            #endif
            if AppInfo.isBeta {
                LuskoMenuCommandRow(title: FeatureStrings.feedback(l10n.language).openButton + "…",
                                    tag: l10n.s.betaBadgeLabel) {
                    appDelegate()?.openFeedbackWindow()
                }
                .accessibilityIdentifier("mixer.menu.feedback")
            }
            LuskoMenuCommandRow(title: words.quitLusko, shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
                .accessibilityIdentifier("mixer.menu.quit")
        }
    }
}

/// One plain menu row: a title, then a shortcut or a tag on the right. Hover fills it with the accent.
private struct LuskoMenuCommandRow: View {
    let title: String
    var shortcut: String? = nil
    var tag: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(hovering ? LuskoTheme.onAccent : LuskoTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let tag {
                    Text(tag.uppercased())
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundStyle(hovering ? LuskoTheme.onAccent : LuskoTheme.accentInk)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(hovering ? LuskoTheme.onAccent : LuskoTheme.accentInk, lineWidth: 1))
                }
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 12))
                        .foregroundStyle(hovering ? LuskoTheme.onAccent.opacity(0.85) : LuskoTheme.muted)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                .fill(hovering ? LuskoTheme.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

// MARK: - Headers

private struct LuskoMenuNavHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 6) {
            Button(action: back) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Lusko").font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(LuskoTheme.accentInk)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            .help(LuskoMenuStrings.current.back)
            .accessibilityLabel(LuskoMenuStrings.current.back)
            .accessibilityIdentifier("mixer.menu.back")

            Spacer(minLength: 4)
            VStack(spacing: 0) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)

            trailing()
                .frame(minWidth: 52, alignment: .trailing)
        }
        .frame(height: 28)
    }
}

// MARK: - Root list

/// The list: System Monitor's six cards, then one row per item, as a menu (docs/design/apps).
private struct LuskoMenuRootList: View {
    @ObservedObject private var state = LuskoMenuState.shared
    @ObservedObject private var features = FeatureRuntime.shared

    var body: some View {
        let rows = state.rowIDs
        let sites = LuskoMenuWebSiteRows.sites()
        VStack(alignment: .leading, spacing: 8) {
            if state.showsMonitorCard {
                LuskoMenuMonitorCards()
            }
            if !sites.isEmpty {
                // Web Portal sites set to "In Lusko menu" (WEB-PORTAL-REDESIGN §6.8).
                LuskoMenuWebSiteRows(sites: sites)
            }
            if rows.isEmpty && !sites.isEmpty {
                EmptyView()
            } else if rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.showsMonitorCard ? LuskoMenuStrings.current.nothingElse : LuskoMenuStrings.current.nothingAtAll)
                        .font(.system(size: 12))
                        .foregroundStyle(LuskoTheme.muted)
                    Button(LuskoMenuStrings.current.addItems) { state.go(.edit) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LuskoTheme.accentInk)
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
            } else {
                if state.showsMonitorCard {
                    LuskoHairline().padding(.horizontal, 6)
                }
                VStack(spacing: 1) {
                    ForEach(rows, id: \.self) { id in
                        LuskoMenuRow(itemID: id)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(LuskoMenuStrings.current.inThisMenu)
            }
        }
    }
}

// MARK: - Web Portal sites

/// One row per Web Portal site set to "In Lusko menu": its dot (filled while its panel is open), its logo, its name,
/// then ↗. A click does what a click on its own icon would: the site's panel, here dropping from Lusko's icon.
private struct LuskoMenuWebSiteRows: View {
    let sites: [LuskoWebSession]

    @MainActor
    static func sites() -> [LuskoWebSession] {
        LuskoWebPortalService.shared.orderedSessions.filter { $0.record.menuBar == .menu }
    }

    var body: some View {
        VStack(spacing: 1) {
            ForEach(sites, id: \.record.id) { session in
                LuskoMenuWebSiteRow(session: session)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoMenuStrings.current.sites)
    }
}

private struct LuskoMenuWebSiteRow: View {
    let session: LuskoWebSession
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let lit = hovering || focused
        let isOpen = LuskoWebPanels.openRecordIDs.contains(session.record.id)
        Button {
            let id = session.record.id
            appDelegate()?.closePopover()
            LuskoWebPanels.toggle(id, anchor: nil)
        } label: {
            HStack(spacing: 8) {
                LuskoMenuStatusDot(dot: isOpen ? .on : .idle, inverted: lit)
                LuskoWebSiteLogo(session: session, size: 18)
                Text(session.record.displayName)
                    .font(.system(size: 12.5))
                    .foregroundStyle(lit ? LuskoTheme.onAccent : LuskoTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let unread = LuskoWebUnread.count(
                    fromTitle: (session.controller as? LuskoWebViewController)?.pageTitle) {
                    Text(LuskoWebUnread.badge(unread))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(lit ? LuskoTheme.onAccent.opacity(0.85) : LuskoTheme.muted)
                }
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(lit ? LuskoTheme.onAccent : LuskoTheme.muted)
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityIdentifier("mixer.menu.site.\(session.record.id)")
        .accessibilityHint(LuskoMenuStrings.current.opensUnderMenuBar)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
            .fill(lit ? LuskoTheme.accent : Color.clear))
        .onHover { hovering = $0 }
    }
}

// MARK: - System Monitor cards

/// System Monitor at the top of the list: its name with Open, then six small cards, each the number now over its
/// recent history as bars. Open, or a card, opens the System Monitor window, on that card's tab.
private struct LuskoMenuMonitorCards: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var processes = LuskoProcessesService.shared
    @ObservedObject private var state = LuskoMenuState.shared
    @AppStorage(DefaultsKey.networkSpeedUnit) private var speedUnit = NetworkSpeedUnit.bytes
    @State private var hoveringOpen = false
    @FocusState private var openFocused: Bool

    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6),
                           GridItem(.flexible(), spacing: 6)]

    var body: some View {
        let tabs = LuskoMonitorInstall.tabs(.menu)
        VStack(alignment: .leading, spacing: 8) {
            Button { state.openMonitor() } label: {
                HStack(spacing: 8) {
                    LuskoAppTile(symbolName: "chart.xyaxis.line", size: 18)
                    Text(LuskoSystemMonitorWindow.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                    Spacer(minLength: 0)
                    HStack(spacing: 2) {
                        Text(LuskoMenuStrings.current.open)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(hoveringOpen || openFocused ? LuskoTheme.accentInk : LuskoTheme.muted)
                }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                    .fill(openFocused ? LuskoTheme.well : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Keyboard focus shows as the hover does, in the theme, instead of the system's blue ring.
            .focused($openFocused)
            .focusEffectDisabled()
            .onHover { hoveringOpen = $0 }
            .accessibilityLabel(String(format: LuskoMenuStrings.current.monitorLabelFormat, tabs.count))
            .accessibilityHint(LuskoMenuStrings.current.monitorHint)
            .accessibilityIdentifier("mixer.menu.monitor")

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(tabs) { tab in
                    let card = card(for: tab)
                    LuskoMenuMetricCard(tab: tab, readout: card.readout, bars: card.bars, color: card.color) {
                        state.openMonitor(tab)
                    }
                }
            }
        }
        .onAppear {
            processes.sampleForPanel()
            LuskoMenuProcessCount.note(processes.snapshot)
        }
        // A libproc-only sample, at most every five seconds (the service's own guard).
        .onReceive(monitor.$snapshot) { _ in processes.sampleForPanel() }
        .onReceive(processes.$snapshot) { LuskoMenuProcessCount.note($0) }
    }

    /// The number, its history as 0...1 bars, and its chart colour.
    private func card(for tab: LuskoMonitorTab) -> (readout: LuskoMonitorReadout?, bars: [Double], color: Color) {
        let snapshot = monitor.snapshot
        let slots = LuskoMenuMetricCard.slots
        switch tab {
        case .cpu:
            return (LuskoMonitorFormat.percentSplit(snapshot.cpuUsage),
                    LuskoMonitorHistory.bars(snapshot.cpuHistory, count: slots), LuskoTheme.seriesAmber)
        case .memory:
            let used = snapshot.memoryUsed.flatMap { used in
                snapshot.memoryTotal.flatMap { $0 > 0 ? Double(used) / Double($0) : nil }
            }
            return (LuskoMonitorFormat.percentSplit(used),
                    LuskoMonitorHistory.bars(snapshot.memoryHistory, count: slots), LuskoTheme.seriesBlue)
        case .disk:
            // The startup disk, as the Dynamic Island and the alerts read it; the bars are its activity.
            let devices = snapshot.disk?.devices ?? []
            let disk = devices.first(where: { $0.mountPath == "/" }) ?? devices.first
            let activity = zip(snapshot.diskReadHistory, snapshot.diskWriteHistory).map { $0 + $1 }
            return (LuskoMonitorFormat.diskFull(freeBytes: disk?.freeBytes, totalBytes: disk?.totalBytes),
                    Self.normalised(LuskoMonitorHistory.bars(activity, count: slots), floor: 1_000_000),
                    LuskoTheme.seriesTeal)
        case .network:
            let down = snapshot.netDownHistory
            return (LuskoMonitorFormat.network(downBytesPerSec: snapshot.netDownBytesPerSec,
                                               recentPeak: down.max() ?? 0, inBits: speedUnit == .bits),
                    Self.normalised(LuskoMonitorHistory.bars(down, count: slots), floor: 50_000),
                    LuskoTheme.seriesTeal)
        case .battery:
            let hasBattery = PowerSampler.hasInternalBattery
            let readout = hasBattery
                ? LuskoMonitorFormat.percentSplit(snapshot.power?.chargePercent.map { Double($0) / 100 })
                : LuskoMonitorFormat.battery(percent: nil, hasBattery: false)
            return (readout, hasBattery ? LuskoMonitorHistory.bars(snapshot.batteryHistory, count: slots) : [],
                    LuskoTheme.seriesTeal)
        case .processes:
            let counts = LuskoMenuProcessCount.history.values
            let peak = (counts.max() ?? 0) * 1.15
            return (LuskoMonitorFormat.processCount(LuskoMenuProcessCount.latest),
                    LuskoMonitorHistory.bars(counts, count: slots).map { peak > 0 ? $0 / peak : 0 },
                    LuskoTheme.seriesCoral)
        case .gpu, .fans, .devices:
            return (nil, [], LuskoTheme.seriesAmber)
        }
    }

    /// Rates against the busiest moment shown, never below `floor`, so a quiet minute stays low.
    private static func normalised(_ values: [Double], floor: Double) -> [Double] {
        let top = LuskoMonitorHistory.scale(values, floor: floor)
        return values.map { $0 / top }
    }
}

/// How many processes were running at each of the Processes module's light samples, for the Processes card.
@MainActor
enum LuskoMenuProcessCount {
    private(set) static var history = LuskoMonitorRing(capacity: LuskoMenuMetricCard.slots * 2)
    private(set) static var latest: Int?
    private static var lastTakenAt: Date = .distantPast

    static func note(_ snapshot: LuskoProcessesSnapshot) {
        guard snapshot.takenAt != .distantPast, snapshot.takenAt != lastTakenAt else { return }
        lastTakenAt = snapshot.takenAt
        latest = snapshot.totals.processCount
        history.append(Double(snapshot.totals.processCount))
    }
}

/// One small card: the tab's name, the number with its unit, twelve bars of history.
private struct LuskoMenuMetricCard: View {
    static let slots = 12
    let tab: LuskoMonitorTab
    let readout: LuskoMonitorReadout?
    let bars: [Double]
    let color: Color
    let open: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let lit = hovering || focused
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: tab.symbolName).font(.system(size: 9.5, weight: .semibold))
                    Text(tab.title).lineLimit(1)
                }
                .font(.system(size: 11))
                .foregroundStyle(LuskoTheme.muted)
                Group {
                    if let readout {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(readout.value)
                                .font(.system(size: 19, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(LuskoTheme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if !readout.unit.isEmpty {
                                Text(readout.unit)
                                    .font(.system(size: 11))
                                    .foregroundStyle(LuskoTheme.muted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                    } else {
                        Text(LuskoMenuStrings.current.measuring)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LuskoTheme.muted)
                    }
                }
                .frame(height: 24, alignment: .bottomLeading)
                LuskoBarHistory(values: bars, slots: Self.slots, maxValue: 1, color: color, gap: 2, radius: 1.5,
                                height: 22)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(lit ? LuskoTheme.well : LuskoTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(lit ? LuskoTheme.line : LuskoTheme.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(String(format: LuskoMenuStrings.current.openTabFormat, tab.title))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(readout?.spoken ?? LuskoMenuStrings.current.measuring)
        .accessibilityHint(String(format: LuskoMenuStrings.current.opensTabFormat, tab.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("mixer.menu.monitor.\(tab.rawValue)")
    }
}

// MARK: - Rows

/// What a row's dot says: busy right now (amber), on and steady (green), or idle (an empty ring).
enum LuskoMenuRowDot: Equatable {
    case active, on, idle
}

struct LuskoMenuRowStatusValue: Equatable {
    var dot: LuskoMenuRowDot = .idle
    var detail: String?
}

/// One item: its dot, its icon and name, what it is doing on the right, then a chevron (opens here), an arrow
/// (opens a window) or a switch. Hover fills the row with the accent, as a menu does.
private struct LuskoMenuRow: View {
    let itemID: String
    @ObservedObject private var state = LuskoMenuState.shared
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if let item = LuskoNavCatalog.item(forID: itemID) {
            let action = LuskoMenuRows.action(for: itemID, canOpen: LuskoAppLaunch.canOpen)
            let hasSwitch = LuskoMenuRows.hasInlineSwitch(itemID, action: action)
            // A row with a switch keeps a quiet hover, so the switch stays readable. Keyboard focus lights the row
            // as the pointer does, the way a menu shows its selected item.
            let lit = hovering || focused
            let filled = lit && !hasSwitch
            LuskoMenuRowLive(itemID: itemID, isToggle: hasSwitch) { status in
                HStack(spacing: 8) {
                    Button { perform(action, item: item) } label: {
                        HStack(spacing: 8) {
                            LuskoMenuStatusDot(dot: status.dot, inverted: filled)
                            LuskoNavIcon(item: item, size: 18)
                            Text(item.title)
                                .font(.system(size: 12.5))
                                .foregroundStyle(filled ? LuskoTheme.onAccent : LuskoTheme.ink)
                                .lineLimit(1)
                                // The detail's flexible frame would otherwise take width the name needs.
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            if let detail = status.detail {
                                Text(detail)
                                    .font(.system(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(filled ? LuskoTheme.onAccent.opacity(0.85) : LuskoTheme.muted)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: 150, alignment: .trailing)
                                    .accessibilityIdentifier("mixer.menu.row.\(itemID).detail")
                            }
                            if !hasSwitch { trailingGlyph(action, filled: filled) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focused($focused)
                    .focusEffectDisabled()
                    .accessibilityIdentifier("mixer.menu.row.\(itemID)")
                    .accessibilityValue(status.detail ?? "")
                    .accessibilityHint(hint(action))

                    if hasSwitch {
                        LuskoMenuRowSwitch(itemID: itemID, title: item.title)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                    .fill(filled ? LuskoTheme.accent : (lit ? LuskoTheme.well : Color.clear)))
                .onHover { hovering = $0 }
            }
        }
    }

    @ViewBuilder
    private func trailingGlyph(_ action: LuskoMenuRowAction, filled: Bool) -> some View {
        switch action {
        case .section, .tool:
            glyph("chevron.right", filled: filled)
        case .openApp, .settings:
            glyph("arrow.up.forward", filled: filled)
        case .perform, .toggle:
            EmptyView()
        }
    }

    private func glyph(_ name: String, filled: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(filled ? LuskoTheme.onAccent : LuskoTheme.muted)
            .frame(width: 10)
            .accessibilityHidden(true)
    }

    private func hint(_ action: LuskoMenuRowAction) -> String {
        let words = LuskoMenuStrings.current
        switch action {
        case .openApp: return words.hintOpensWindow
        case .section, .tool: return words.hintShowsHere
        case .perform: return words.hintStarts
        case .toggle: return words.hintToggles
        case .settings: return words.hintOpensPage
        }
    }

    private func perform(_ action: LuskoMenuRowAction, item: LuskoNavItem) {
        switch action {
        case .openApp:
            appDelegate()?.closePopover()
            LuskoAppLaunch.open(item.id)
        case .section(let id):
            state.go(.section(id, itemID: item.id))
        case .tool(let tool):
            state.go(.tool(tool))
        case .perform:
            LuskoMenuActions.run(item.id)
        case .toggle:
            LuskoMenuToggle.set(!LuskoMenuToggle.isOn(item.id), for: item.id)
        case .settings:
            appDelegate()?.closePopover()
            LuskoAppWindow.openItemPage(item.id)
        }
    }
}

private struct LuskoMenuStatusDot: View {
    let dot: LuskoMenuRowDot
    /// On the accent hover fill.
    let inverted: Bool

    var body: some View {
        Group {
            switch dot {
            case .active:
                Circle().fill(inverted ? LuskoTheme.onAccent : LuskoTheme.accent)
            case .on:
                Circle().fill(inverted ? LuskoTheme.onAccent : LuskoTheme.ok)
            case .idle:
                Circle().strokeBorder(inverted ? LuskoTheme.onAccent.opacity(0.7) : LuskoTheme.line, lineWidth: 1.5)
            }
        }
        .frame(width: 7, height: 7)
        .frame(width: 8)
        .accessibilityHidden(true)
    }
}

/// Watches what the item is doing and hands the row its dot and its words. Nothing to say: an idle ring and no
/// words.
private struct LuskoMenuRowLive<Content: View>: View {
    let itemID: String
    let isToggle: Bool
    @ViewBuilder let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        switch itemID {
        case "downloader": LuskoMenuDownloaderLive(content: content)
        case "cloudMount": LuskoMenuCloudMountLive(content: content)
        case "clipboardHistory": LuskoMenuClipboardLive(content: content)
        case "keepAwake": LuskoMenuKeepAwakeLive(content: content)
        case "screenRecorder": LuskoMenuRecorderLive(content: content)
        default:
            if isToggle {
                LuskoMenuToggleLive(itemID: itemID, content: content)
            } else {
                content(LuskoMenuRowStatusValue())
            }
        }
    }
}

private struct LuskoMenuDownloaderLive<Content: View>: View {
    @ObservedObject private var service = LuskoDLService.shared
    let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        let active = service.jobs.filter { $0.state.isActive }
        let queued = service.jobs.filter { $0.state == .queued }.count
        let words = LuskoMenuStrings.current
        var parts: [String] = []
        if !active.isEmpty { parts.append(String(format: words.downloadingFormat, active.count)) }
        if let fraction = Self.progress(of: active) { parts.append("\(Int((fraction * 100).rounded()))%") }
        if queued > 0 { parts.append(String(format: words.queuedFormat, queued)) }
        return content(LuskoMenuRowStatusValue(dot: parts.isEmpty ? .idle : .active,
                                               detail: parts.isEmpty ? nil : parts.joined(separator: " · ")))
    }

    private static func progress(of jobs: [LuskoDLJob]) -> Double? {
        let sized = jobs.compactMap { job -> (Double, Double)? in
            guard let progress = job.progress, let total = progress.totalBytes, total > 0 else { return nil }
            return (Double(progress.downloadedBytes), Double(total))
        }
        guard !sized.isEmpty else { return nil }
        let done = sized.reduce(0) { $0 + $1.0 }
        let total = sized.reduce(0) { $0 + $1.1 }
        return min(1, done / total)
    }
}

private struct LuskoMenuCloudMountLive<Content: View>: View {
    @ObservedObject private var service = LuskoCloudMountService.shared
    let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        let mounted = service.snapshots.values.filter { $0.status == .mounted }.count
        let uploads = service.snapshots.values.reduce(0) { $0 + $1.pendingUploads }
        let words = LuskoMenuStrings.current
        let mountedText = String(format: words.mountedFormat, mounted)
        if mounted > 0, service.networkOffline {
            return content(LuskoMenuRowStatusValue(dot: .on, detail: "\(mountedText) · \(words.offline)"))
        }
        let uploading = uploads == 1 ? words.uploadingOne : String(format: words.uploadingFormat, uploads)
        let parts = [mounted == 0 ? nil : mountedText, uploads == 0 ? nil : uploading].compactMap { $0 }
        let dot: LuskoMenuRowDot = uploads > 0 ? .active : (mounted > 0 ? .on : .idle)
        return content(LuskoMenuRowStatusValue(dot: dot, detail: parts.isEmpty ? nil : parts.joined(separator: " · ")))
    }
}

private struct LuskoMenuClipboardLive<Content: View>: View {
    @ObservedObject private var service = ClipboardHistoryService.shared
    @AppStorage(DefaultsKey.clipboardHistoryEnabled) private var enabled = false
    let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        let words = LuskoMenuStrings.current
        guard enabled else { return content(LuskoMenuRowStatusValue(dot: .idle, detail: words.off)) }
        let count = service.entries.count
        let items = count == 1 ? words.clipboardOne : String(format: words.clipboardFormat, count.formatted())
        return content(LuskoMenuRowStatusValue(dot: .on, detail: count == 0 ? nil : items))
    }
}

private struct LuskoMenuKeepAwakeLive<Content: View>: View {
    @ObservedObject private var manager = KeepAwakeManager.shared
    let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        let words = LuskoMenuStrings.current
        guard manager.isActive else { return content(LuskoMenuRowStatusValue(dot: .idle, detail: words.off)) }
        let detail = manager.endDate.map {
            String(format: words.onUntilFormat, $0.formatted(date: .omitted, time: .shortened))
        } ?? words.on
        return content(LuskoMenuRowStatusValue(dot: .on, detail: detail))
    }
}

private struct LuskoMenuRecorderLive<Content: View>: View {
    @ObservedObject private var recorder = ScreenRecorderService.shared
    let content: (LuskoMenuRowStatusValue) -> Content

    var body: some View {
        content(recorder.isRecording ? LuskoMenuRowStatusValue(dot: .active, detail: LuskoMenuStrings.current.recording)
                                     : LuskoMenuRowStatusValue())
    }
}

/// A plain utility with a switch: green while it is on.
private struct LuskoMenuToggleLive<Content: View>: View {
    let itemID: String
    let content: (LuskoMenuRowStatusValue) -> Content
    /// Bumped when defaults change, so a switch flipped elsewhere follows.
    @State private var revision = 0

    var body: some View {
        let _ = revision
        content(LuskoMenuRowStatusValue(dot: LuskoMenuToggle.isOn(itemID) ? .on : .idle))
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: RunLoop.main)) { _ in revision += 1 }
    }
}

/// The inline switch: Keep awake's own toggle, or a plain utility's enable key.
private struct LuskoMenuRowSwitch: View {
    let itemID: String
    let title: String
    @ObservedObject private var keepAwake = KeepAwakeManager.shared
    /// Bumped when defaults change, so a switch flipped elsewhere follows.
    @State private var revision = 0

    private var isOn: Bool { itemID == "keepAwake" ? keepAwake.isActive : LuskoMenuToggle.isOn(itemID) }

    var body: some View {
        let _ = revision
        Toggle("", isOn: Binding(get: { isOn }, set: { on in
            if itemID == "keepAwake" {
                if on != keepAwake.isActive { keepAwake.toggle() }
            } else {
                LuskoMenuToggle.set(on, for: itemID)
            }
            revision += 1
        }))
        .toggleStyle(LuskoSwitchStyle())
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityIdentifier("mixer.menu.switch.\(itemID)")
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in revision += 1 }
    }
}

/// A plain utility's on/off: its feature's enable keys (`AppFeature.enabledKeys`),
/// then the same re-sync the hub runs, and the Accessibility prompt when the
/// feature needs it, as its Controls tile did.
@MainActor
enum LuskoMenuToggle {
    static func isOn(_ itemID: String) -> Bool {
        guard let feature = feature(itemID) else { return false }
        return feature.enabledKeys.contains { UserDefaults.standard.bool(forKey: $0) }
    }

    static func set(_ on: Bool, for itemID: String) {
        guard let feature = feature(itemID), let first = feature.enabledKeys.first else { return }
        if on {
            UserDefaults.standard.set(true, forKey: first)
        } else {
            for key in feature.enabledKeys { UserDefaults.standard.set(false, forKey: key) }
        }
        FeatureRuntime.shared.sync([feature])
        if on, feature.permissions.contains(.accessibility), !Permissions.shared.accessibility {
            Permissions.shared.requestAccessibility()
            Permissions.shared.openAccessibilitySettings()
        }
    }

    private static func feature(_ itemID: String) -> AppFeature? {
        LuskoNavCatalog.item(forID: itemID).flatMap { AppFeature(rawValue: $0.primary) }
    }
}

/// What a Utilities tile did when clicked: close the menu, then run.
@MainActor
enum LuskoMenuActions {
    static func run(_ itemID: String) {
        if itemID == "cleaningMode" {
            PanelSectionView.defaultStartCleaning()
            return
        }
        appDelegate()?.closePopover()
        // The same pauses the Utilities tiles used, so the menu is gone first.
        let captures: Set<String> = ["screenshot", "screenOCR", "screenRecorder"]
        DispatchQueue.main.asyncAfter(deadline: .now() + (captures.contains(itemID) ? 0.2 : 0.15)) {
            switch itemID {
            case "screenshot": ScreenshotService.shared.capture()
            case "screenOCR": ScreenTextService.shared.capture()
            case "screenRecorder": ScreenRecorderService.shared.toggle()
            case "colorPicker": ColorSamplerService.shared.pick()
            case "cameraPreview": CameraPreviewService.shared.show()
            case "scratchpad": ScratchpadService.shared.show()
            case "quickLauncher": QuickLauncherService.shared.show()
            case "commandBar": CommandBarService.shared.show()
            case "askAI": LuskoAskAIService.shared.startFromMenu()
            default: break
            }
        }
    }
}

// MARK: - Hosted tools

/// A tool the old Utilities grid opened in the panel, with the same popover
/// rules: it keeps the menu open while it works (Homebrew excepted), and Open
/// Lusko goes to its page.
private struct LuskoMenuToolView: View {
    let tool: LuskoMenuTool
    let close: () -> Void

    var body: some View {
        toolBody
            .onAppear {
                PanelInteractionState.shared.viewKeepsPopoverOpen = tool != .homebrew
                PanelInteractionState.shared.hostedSettingsPage = settingsPage
            }
            .onDisappear {
                PanelInteractionState.shared.viewKeepsPopoverOpen = false
                PanelInteractionState.shared.hostedSettingsPage = nil
            }
    }

    @ViewBuilder
    private var toolBody: some View {
        switch tool {
        case .clipboard: PanelClipboardView(onClose: close)
        case .uninstaller: PanelUninstallerView(onClose: close)
        case .cleaner: PanelCleanerView(onClose: close)
        case .urlCleaner: PanelURLCleanerView(onClose: close)
        case .homebrew: PanelHomebrewView(onClose: close)
        case .media: PanelMediaView(onClose: close)
        case .windowLayout: PanelWindowLayoutView(onClose: close)
        case .appUpdates: PanelAppUpdatesView(onClose: close)
        }
    }

    private var settingsPage: SettingsPage {
        switch tool {
        case .clipboard: return .clipboard
        case .uninstaller: return .uninstaller
        case .cleaner: return .cleaner
        case .urlCleaner: return .urlCleaner
        case .homebrew: return .homebrew
        case .media: return .media
        case .windowLayout: return .windowLayout
        case .appUpdates: return .appUpdates
        }
    }
}

// MARK: - Edit menu

/// Reorder by dragging (or the Move up / Move down actions), remove with the
/// minus, add from the list below. System Monitor always sits on top.
private struct LuskoMenuEditor: View {
    @ObservedObject private var state = LuskoMenuState.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @State private var dragging: String?

    var body: some View {
        let rows = state.rowIDs
        let addable = LuskoMenuRows.addable(stored: state.stored, ownIcons: state.ownIcons,
                                            isFeatureInstalled: LuskoMonitorInstall.isInstalled,
                                            canRun: LuskoBuildAvailability.canRunHere)
        let words = LuskoMenuStrings.current
        VStack(alignment: .leading, spacing: 12) {
            group(title: words.inThisMenu) {
                if state.showsMonitorCard {
                    editRow(LuskoMenuRows.monitorID, movable: false, rows: rows)
                }
                ForEach(rows, id: \.self) { id in
                    editRow(id, movable: true, rows: rows)
                }
                if rows.isEmpty && !state.showsMonitorCard {
                    Text(words.nothingYet)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(10)
                }
            }
            if !addable.isEmpty {
                group(title: words.addToThisMenu) {
                    ForEach(addable, id: \.self) { id in
                        addRow(id)
                    }
                }
            }
            Text(words.ownIconNote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    private func group<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .luskoCardBackground()
        }
    }

    @ViewBuilder
    private func editRow(_ id: String, movable: Bool, rows: [String]) -> some View {
        if let item = LuskoNavCatalog.item(forID: id) {
            let row = HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(movable ? 1 : 0)
                    .accessibilityHidden(true)
                LuskoNavIcon(item: item, size: 20)
                Text(item.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if !movable {
                    Text(LuskoMenuStrings.current.alwaysFirst).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    state.set(.off, for: id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(LuskoTheme.bad)
                }
                .buttonStyle(.plain)
                .help(LuskoMenuStrings.current.removeFromMenu)
                .accessibilityLabel(String(format: LuskoMenuStrings.current.removeItemFromMenuFormat, item.title))
                .accessibilityIdentifier("mixer.menu.edit.remove.\(id)")
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mixer.menu.edit.row.\(id)")

            if movable, let index = rows.firstIndex(of: id) {
                row
                    .opacity(dragging == id ? 0.4 : 1)
                    .onDrag {
                        dragging = id
                        return NSItemProvider(object: id as NSString)
                    }
                    .onDrop(of: [.text], delegate: LuskoMenuDropDelegate(target: id, rows: rows, dragging: $dragging))
                    .accessibilityAction(named: LuskoMenuStrings.current.moveUp) {
                        if index > 0 { state.move(visible: rows, from: IndexSet(integer: index), to: index - 1) }
                    }
                    .accessibilityAction(named: LuskoMenuStrings.current.moveDown) {
                        if index < rows.count - 1 { state.move(visible: rows, from: IndexSet(integer: index), to: index + 2) }
                    }
            } else {
                row
            }
        }
    }

    @ViewBuilder
    private func addRow(_ id: String) -> some View {
        if let item = LuskoNavCatalog.item(forID: id) {
            Button {
                state.set(.inMenu, for: id)
            } label: {
                HStack(spacing: 10) {
                    LuskoNavIcon(item: item, size: 20)
                    Text(item.title).font(.system(size: 12.5)).lineLimit(1).foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(LuskoTheme.ok)
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: LuskoMenuStrings.current.addItemToMenuFormat, item.title))
            .accessibilityIdentifier("mixer.menu.edit.add.\(id)")
        }
    }
}

private struct LuskoMenuDropDelegate: DropDelegate {
    let target: String
    let rows: [String]
    @Binding var dragging: String?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = rows.firstIndex(of: dragging),
              let to = rows.firstIndex(of: target) else { return }
        MainActor.assumeIsolated {
            LuskoMenuState.shared.move(visible: rows, from: IndexSet(integer: from), to: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - Small controls

private struct LuskoMenuIconButton: View {
    let systemImage: String
    let help: String
    var bordered = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(bordered ? LuskoTheme.surface : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(bordered ? LuskoTheme.line : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(LuskoTheme.muted)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct LuskoMenuFooterButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LuskoTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(LuskoTheme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(LuskoTheme.ink)
        .help(title)
    }
}

// MARK: - Ground

/// The dropdown's ground: Lusko's warm `window`, under the popover's arrow too. On macOS 26 the popover
/// hosts full-size content, so the colour bleeds into the arrow and the balloon clips it. Before 26 the
/// content is inset and a filled rectangle would leave the system material at the corners and a second
/// outline (upstream #2225), so those systems keep the popover's own material under Lusko's cards.
///
/// The clipboard panel is the exception: the maintainer asked that the clipboard's design stay as it is
/// (2026-11-20), so it keeps upstream's glass ground, and its content skips `luskoChrome()`
/// (`LuskoMenuContentChrome`).
private struct LuskoMenuGround: View {
    let clipboard: Bool

    var body: some View {
        if clipboard {
            Color.clear.panelGlassSurface()
        } else if PanelSurface.popoverHostsFullSizeContent {
            Rectangle().fill(LuskoTheme.window).ignoresSafeArea()
        } else {
            Color.clear
        }
    }
}

/// Lusko's palette for the dropdown's content, except the clipboard panel, which keeps its own
/// design: upstream's cards and accent (see `LuskoMenuGround`).
private struct LuskoMenuContentChrome: ViewModifier {
    let applies: Bool

    func body(content: Content) -> some View {
        if applies {
            content.luskoChrome()
        } else {
            content
        }
    }
}

// MARK: - Measuring

private extension View {
    /// Reports this view's laid-out height, so the dropdown can size itself.
    func luskoMeasureHeight(_ height: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.height } action: { value in
            guard abs(value - height.wrappedValue) > 0.5 else { return }
            height.wrappedValue = value
        }
    }
}
