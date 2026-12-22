// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor: the tab strip, each tab's content and the window. APP-ONLY
// (SwiftUI). The tab rules are `LuskoMonitorTabs`, tested; this file only draws.
//
// Each tab reuses the card the old dropdown already had, so a person's own
// arrangement of it (hidden rows, block order, graphs) carries over: CPU is the
// System card, Disk, Network and Battery are their sections, Processes is the
// Processes module. Memory, GPU and Devices use the per-metric detail a menu
// bar readout already opened.
//
// The window is one `LuskoAppWindow` with the id `systemMonitor`, and it keeps
// the Processes window's saved frame (build plan decision 5). Since the apps
// redesign (docs/design/apps, option A) each window tab is a card wall, the
// number now on the left and its history as coloured bars on the right
// (`LuskoMonitorWallTabs`).

import AppKit
import SwiftUI

enum LuskoMonitorInstall {
    static func isInstalled(_ feature: String) -> Bool {
        AppFeature(rawValue: feature)?.isAvailable ?? false
    }

    static func tabs(_ surface: LuskoMonitorTabs.Surface) -> [LuskoMonitorTab] {
        LuskoMonitorTabs.tabs(for: surface, isInstalled: isInstalled)
    }
}

// MARK: - Tab content

struct LuskoMonitorTabContent: View {
    let tab: LuskoMonitorTab
    /// The System card's Connected devices row.
    var showDevices: () -> Void = {}

    var body: some View {
        switch tab {
        case .cpu: SystemSection(collapsible: false, showConnectedDevices: showDevices)
        case .memory: MetricDetailView(kind: .memory)
        case .disk: DiskSection(collapsible: false)
        case .network: NetworkSection(collapsible: false)
        case .battery: PowerSection(collapsible: false)
        case .processes: LuskoProcessesRootView()
        case .gpu: MetricDetailView(kind: .gpu)
        case .fans: FanControlSection(collapsible: false)
        case .devices: MetricDetailView(kind: .connectedDevices)
        }
    }
}

// MARK: - Window

/// The window's state. Sampling runs while the window is open; the Processes
/// module samples only while its tab is the one showing.
@MainActor
final class LuskoSystemMonitorWindowModel: ObservableObject {
    static let shared = LuskoSystemMonitorWindowModel()

    @Published private(set) var selected: String?
    @Published private(set) var isOpen = false
    private var holdsProcesses = false

    private init() {
        selected = LuskoMonitorTabs.savedTab(.window)
    }

    func tab(in tabs: [LuskoMonitorTab]) -> LuskoMonitorTab? {
        LuskoMonitorTabs.resolve(selected, in: tabs)
    }

    func select(_ tab: LuskoMonitorTab) {
        selected = tab.rawValue
        LuskoMonitorTabs.save(tab, for: .window)
        syncProcesses()
    }

    func opened() {
        guard !isOpen else { return }
        isOpen = true
        SystemMonitor.shared.panelDidAppear()
        syncProcesses()
    }

    func closed() {
        guard isOpen else { return }
        isOpen = false
        SystemMonitor.shared.panelDidDisappear()
        syncProcesses()
    }

    /// The Processes module was uninstalled and dropped every viewer itself.
    func processesStopped() {
        holdsProcesses = false
    }

    /// Re-checked when a tab is installed or removed under an open window.
    func syncProcesses() {
        let wants = isOpen && tab(in: LuskoMonitorInstall.tabs(.window)) == .processes && AppFeature.processes.isAvailable
        guard wants != holdsProcesses else { return }
        holdsProcesses = wants
        if wants { LuskoProcessesService.shared.begin() } else { LuskoProcessesService.shared.end() }
    }
}

struct LuskoSystemMonitorWindowView: View {
    @ObservedObject private var model = LuskoSystemMonitorWindowModel.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @State private var width = LuskoProcessesWindowRules.defaultSize.width

    var body: some View {
        let tabs = LuskoMonitorInstall.tabs(.window)
        let current = model.tab(in: tabs)
        Group {
            if let current {
                LuskoMonitorWindowTab(tab: current,
                                      openProcesses: tabs.contains(.processes) ? { model.select(.processes) } : nil,
                                      showDevices: { if tabs.contains(.devices) { model.select(.devices) } })
                    .id(current)
            } else {
                Text("Nothing to monitor. Install CPU, Memory or another monitor tab from Additional applications.")
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, newWidth in width = newWidth }
        })
        .toolbar {
            LuskoMonitorToolbar(tabs: tabs, current: current,
                                style: LuskoMonitorTabStyle.fitting(tabCount: tabs.count, windowWidth: width)) {
                model.select($0)
            }
        }
        .background(LuskoMonitorWindowHooks())
        .onAppear { LuskoMonitorLive.shared.show(current) }
        .onDisappear { LuskoMonitorLive.shared.show(nil) }
        .onChange(of: current) { _, tab in LuskoMonitorLive.shared.show(tab) }
        .onChange(of: features.revision) { _, _ in model.syncProcesses() }
        .accessibilityIdentifier("systemMonitor.window.content")
    }
}

/// The title bar, as the window's toolbar: the app's tile and name after the traffic lights, the tabs in the middle,
/// the gear on the right. Real toolbar items, because AppKit keeps the clicks in a toolbar's bar for itself: drawn
/// under it (an earlier try), the tabs never switched. Each stands on the bar itself, without the glass capsule
/// macOS 26 would put around it.
private struct LuskoMonitorToolbar: ToolbarContent {
    let tabs: [LuskoMonitorTab]
    let current: LuskoMonitorTab?
    let style: LuskoMonitorTabStyle
    let select: (LuskoMonitorTab) -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                LuskoAppTile(symbolName: "chart.xyaxis.line", size: 22)
                Text(LuskoSystemMonitorWindow.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            .fixedSize()
            .padding(.leading, 4)
        }
        .onTheBar()
        if let current {
            ToolbarItem(placement: .principal) {
                LuskoMonitorTabBar(tabs: tabs, selection: current, style: style, select: select)
            }
            .onTheBar()
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                LuskoAppWindow.openItemPage(LuskoSystemMonitorWindow.id)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("Settings")
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("app.\(LuskoSystemMonitorWindow.id).window.gear")
        }
        .onTheBar()
    }
}

private extension ToolbarContent {
    /// From macOS 26 the system puts a glass capsule around each toolbar item; these stand on the bar, as drawn.
    @ToolbarContentBuilder
    func onTheBar() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// One tab of the window: a card wall, the Processes table, or an optional tab's own card.
private struct LuskoMonitorWindowTab: View {
    let tab: LuskoMonitorTab
    let openProcesses: (() -> Void)?
    let showDevices: () -> Void

    var body: some View {
        switch tab {
        case .cpu: LuskoMonitorCPUWall(openProcesses: openProcesses)
        case .memory: LuskoMonitorMemoryWall()
        case .disk: LuskoMonitorDiskWall()
        case .network: LuskoMonitorNetworkTab()
        case .battery: LuskoMonitorBatteryWall()
        case .processes: LuskoProcessesRootView()
        case .gpu, .fans, .devices:
            LuskoMonitorWallPage { _ in
                LuskoMonitorWallHeader(title: tab.title, sentence: "") { LuskoMonitorCadence() }
                LuskoMonitorTabContent(tab: tab, showDevices: showDevices)
                    .frame(maxWidth: 640, alignment: .leading)
            }
        }
    }
}

/// The window's own AppKit hooks: a unified toolbar with no line under it, and the monitor held for as long as this
/// window is open. `LuskoAppWindow` drops the spec's begin and end for a window that owns no service
/// (`LuskoAppWindowRules.serviceHooks`), so `opened()` never ran: with no menu bar readouts the window sat on one
/// sample, its bars frozen. The window, not SwiftUI's appear and disappear (a retained hierarchy outlives its window,
/// see `WindowVisibilityReader`), says when it is open.
private struct LuskoMonitorWindowHooks: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ nsView: Probe, context: Context) {}
    static func dismantleNSView(_ nsView: Probe, coordinator: ()) { nsView.stopObserving() }

    final class Probe: NSView {
        private var closeObserver: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard let window else { return }
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                                   object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stopObserving()
                    LuskoSystemMonitorWindowModel.shared.closed()
                    LuskoMonitorLive.shared.show(nil)
                }
            }
            // After this pass: opening starts services that publish, and SwiftUI is mid-update here.
            DispatchQueue.main.async { LuskoSystemMonitorWindowModel.shared.opened() }
        }

        func stopObserving() {
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            closeObserver = nil
        }
    }
}

enum LuskoSystemMonitorWindow {
    static let id = LuskoMenuRows.monitorID
    static var title: String { LuskoMenuStrings.current.systemMonitor }

    @MainActor
    static var spec: LuskoAppWindowSpec {
        LuskoAppWindowSpec(id: id,
                           title: title,
                           defaultSize: LuskoProcessesWindowRules.defaultSize,
                           minimumSize: LuskoProcessesWindowRules.minimumSize,
                           frameName: LuskoProcessesWindowRules.frameName,
                           content: { AnyView(LuskoSystemMonitorWindowView()) },
                           begin: { LuskoSystemMonitorWindowModel.shared.opened() },
                           end: { LuskoSystemMonitorWindowModel.shared.closed() },
                           // The gear sits in the window's own 52 pt title bar, beside the tabs.
                           showsGear: false)
    }

    /// Opens the window, on `tab` when given, or brings it forward.
    @MainActor
    static func show(tab: LuskoMonitorTab? = nil) {
        guard LuskoMonitorTabs.hasAnyTab(isInstalled: LuskoMonitorInstall.isInstalled) else { return }
        if let tab { LuskoSystemMonitorWindowModel.shared.select(tab) }
        LuskoAppWindow.controller(for: spec).show()
    }

    /// Registers the item's Open action, so the nav page, an icon and a
    /// `mixer://` link can open it the way they open any app.
    static func registerLaunch() {
        LuskoAppLaunch.register(id, .init(opening: .window,
                                          isAvailable: { LuskoMonitorTabs.hasAnyTab(isInstalled: LuskoMonitorInstall.isInstalled) },
                                          perform: { DispatchQueue.main.async { MainActor.assumeIsolated { show() } } }))
    }
}
