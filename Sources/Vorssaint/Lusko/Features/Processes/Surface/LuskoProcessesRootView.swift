// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor's Processes tab (docs/lusko/PROCESSES_MODULE_PLAN.md §7, restyled to the apps card wall in
// docs/design/apps). APP-ONLY. It sits under System Monitor's own title bar, on Lusko's window colour. Two pages:
// Processes (how many are running, the memory split, filters, the grouped table, the inspector, and the actions for
// the selected row in a footer) and Launch items (what is installed to start on its own, with turn off and remove for your own LaunchAgents).

import AppKit
import SwiftUI

enum LuskoProcessesSelection: Hashable {
    case group(String)
    case process(LuskoProcessIdentity)
}

struct LuskoProcessesRootView: View {
    @ObservedObject private var service = LuskoProcessesService.shared
    @AppStorage(LuskoProcessesDefaults.flatKey) private var flat = false
    @State private var tab = Tab.processes
    @State private var query = LuskoProcessesQuery()
    @State private var expanded: Set<String> = []
    @State private var seededExpansion = false
    @State private var selection: LuskoProcessesSelection?
    @State private var inspectorHidden = false
    @State private var banner: String?
    @State private var pendingKill: PendingKill?

    enum Tab: String, CaseIterable, Identifiable {
        case processes, launchItems
        var id: String { rawValue }
        var title: String { self == .processes ? LuskoProcessesStrings.tabProcesses : LuskoProcessesStrings.tabLaunchItems }
    }

    struct PendingKill: Identifiable {
        let id = UUID()
        let name: String
        let members: [LuskoProcessMember]
        let keepsAlive: Bool
        let crossesUsers: Bool
        var memory: UInt64 { members.reduce(0) { $0 &+ ($1.facts.footprintBytes ?? 0) } }
    }

    private var snapshot: LuskoProcessesSnapshot { service.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 12)
            ZStack(alignment: .top) {
                Group {
                    switch tab {
                    case .processes: processesPage
                    case .launchItems:
                        LuskoLaunchItemsView(items: service.launchItems, loaded: service.launchItemsRead, search: query.search)
                    }
                }
                if let banner {
                    Text(banner)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LuskoTheme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(LuskoTheme.surface))
                        .overlay(Capsule().strokeBorder(LuskoTheme.line, lineWidth: 1))
                        .padding(.top, 8)
                        .transition(.opacity)
                        .accessibilityIdentifier("processes.banner")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(LuskoTheme.ink)
        .onAppear { seedExpansion() }
        .alert(pendingKill.map { LuskoProcessesStrings.confirmTitle($0.name, count: $0.members.count) } ?? "",
               isPresented: Binding(get: { pendingKill != nil }, set: { if !$0 { pendingKill = nil } }),
               presenting: pendingKill) { kill in
            Button(LuskoProcessesStrings.forceKill, role: .destructive) { perform(kill) }
            Button(LuskoProcessesStrings.cancel, role: .cancel) {}
        } message: { kill in
            Text(confirmMessage(kill))
        }
    }

    // MARK: Header

    /// "412 running" and what the page shows, then the controls: search, the filter, Flat, refresh, and the switch
    /// to Launch items.
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 22, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(LuskoTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("processes.title")
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 13.5))
                            .foregroundStyle(LuskoTheme.ink2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                LuskoProcessesSegment(items: Tab.allCases.map { ($0, $0.title, $0.rawValue) }, selection: $tab)
                    .accessibilityIdentifier("processes.tabs")
            }
            HStack(spacing: 10) {
                searchField
                if tab == .processes {
                    LuskoProcessesSegment(items: LuskoProcessFilter.allCases.map { ($0, filterTitle($0), "filter.\($0.rawValue)") },
                                          selection: $query.filter)
                    Spacer(minLength: 8)
                    Button { flat.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: flat ? "list.bullet" : "list.bullet.indent").font(.system(size: 11, weight: .medium))
                            Text(LuskoProcessesStrings.flatToggle)
                        }
                        .font(.system(size: 12, weight: flat ? .semibold : .medium))
                        .foregroundStyle(flat ? LuskoTheme.accentInk : LuskoTheme.ink2)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(Capsule(style: .continuous).fill(flat ? LuskoTheme.accentSoft : LuskoTheme.well))
                        .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(LuskoProcessesStrings.flatHelp)
                    .accessibilityAddTraits(flat ? .isSelected : [])
                    .accessibilityIdentifier("processes.flat")
                    Button { service.refreshNow() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(LuskoTheme.ink2)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(LuskoTheme.well))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Refresh now")
                    .accessibilityLabel("Refresh now")
                    .accessibilityIdentifier("processes.refresh")
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var title: String {
        switch tab {
        case .launchItems: return LuskoProcessesStrings.launchItemsTitle
        case .processes:
            guard snapshot.takenAt != .distantPast else { return LuskoProcessesStrings.title }
            return LuskoMonitorSentence.running(snapshot.totals.processCount)
        }
    }

    private var subtitle: String? {
        guard tab == .processes, snapshot.takenAt != .distantPast else { return nil }
        var parts = ["\(snapshot.groups.count.formatted()) \(snapshot.groups.count == 1 ? "group" : "groups")"]
        if snapshot.totals.unreadableCount > 0 || snapshot.totals.approximateCount > 0 {
            parts = [LuskoProcessesStrings.processCountLine(snapshot.totals.processCount,
                                                            unreadable: snapshot.totals.unreadableCount,
                                                            approximate: snapshot.totals.approximateCount)]
        }
        parts.append("sorted by \(sortWord)")
        return parts.joined(separator: " · ")
    }

    private var sortWord: String {
        switch query.sortKey {
        case .name: return "name"
        case .memory: return "memory"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .processes: return "process count"
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
            TextField(LuskoProcessesStrings.searchPrompt, text: $query.search)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .accessibilityIdentifier("processes.search")
            if !query.search.isEmpty {
                Button { query.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(LuskoTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        // Wide enough for the whole prompt.
        .frame(width: 300, height: 28)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
    }

    // MARK: Processes page

    private var processesPage: some View {
        GeometryReader { geometry in
            let overlay = LuskoProcessesWindowRules.inspectorIsOverlay(windowWidth: geometry.size.width)
            let groups = LuskoProcessesListModel.visible(snapshot.groups, query: query)
            let flatRows = flat ? LuskoProcessesListModel.flatMembers(snapshot.groups, query: query) : []
            let selected = resolve(selection)
            VStack(spacing: 10) {
                ZStack(alignment: .trailing) {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 12) {
                            LuskoProcessesHeader(snapshot: snapshot)
                            LuskoProcessesTable(groups: groups, flatRows: flatRows, flat: flat,
                                                query: $query, expanded: $expanded, selection: $selection,
                                                totalMemory: snapshot.ledger?.totalBytes ?? ProcessInfo.processInfo.physicalMemory,
                                                hasData: snapshot.takenAt != .distantPast,
                                                compact: LuskoProcessesWindowRules.tableIsCompact(
                                                    pageWidth: geometry.size.width,
                                                    inspectorBeside: !overlay && selected != nil && !inspectorHidden))
                        }
                        if !overlay, let selected, !inspectorHidden {
                            LuskoProcessesInspector(selected: selected, onClose: { inspectorHidden = true })
                                .frame(width: LuskoProcessesWindowRules.inspectorWidth)
                        }
                    }
                    if overlay, let selected, !inspectorHidden {
                        LuskoProcessesInspector(selected: selected, onClose: { inspectorHidden = true })
                            .frame(width: LuskoProcessesWindowRules.inspectorWidth)
                            .shadow(color: LuskoTheme.cardShadow.opacity(0.35), radius: 14, x: -2, y: 4)
                    }
                }
                footer(selected)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            .onChange(of: selection) { inspectorHidden = false }
        }
    }

    /// What is selected, and what can be done to it.
    private func footer(_ selected: LuskoProcessesInspector.Subject?) -> some View {
        HStack(spacing: 8) {
            Group {
                if let selected {
                    Text(selectionLine(selected))
                } else {
                    Text(LuskoProcessesStrings.inspectorEmpty)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(LuskoTheme.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityIdentifier("processes.footer.selection")
            Spacer(minLength: 8)
            if let selected {
                let actions = actions(for: selected)
                if inspectorHidden {
                    footerButton(LuskoProcessesStrings.showInspector, id: "processes.inspector.show") { inspectorHidden = false }
                }
                if let path = revealPath(selected) {
                    footerButton(LuskoProcessesStrings.revealInFinder, id: "processes.action.reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                }
                if actions.canQuit {
                    footerButton(LuskoProcessesStrings.quit, id: "processes.action.quit", action: actions.quit)
                }
                footerButton(actions.groupKill ? LuskoProcessesStrings.forceKillGroup : LuskoProcessesStrings.forceKillProcess,
                             id: "processes.action.kill", destructive: true, action: actions.kill)
                    .disabled(!actions.canKill)
                    .opacity(actions.canKill ? 1 : 0.45)
                    .help(actions.canKill ? "" : actions.groupKill ? LuskoProcessesStrings.systemGroupHelp : LuskoProcessesStrings.protectedHelp)
            }
        }
        .frame(height: 30)
    }

    private func footerButton(_ title: String, id: String, destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(destructive ? LuskoTheme.bad : LuskoTheme.ink)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule(style: .continuous).fill(LuskoTheme.surface))
                .overlay(Capsule(style: .continuous)
                    .strokeBorder(destructive ? LuskoTheme.bad.opacity(0.55) : LuskoTheme.line, lineWidth: 1))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    /// "Safari selected · 12 processes · 1.8 GB".
    private func selectionLine(_ subject: LuskoProcessesInspector.Subject) -> String {
        switch subject {
        case .group(let group):
            let count = group.processCount == 1 ? "1 process" : "\(group.processCount) processes"
            return "\(group.name) selected · \(count) · \(MetricFormat.bytes(group.footprintBytes))"
        case .process(let member, _):
            let memory = member.facts.footprintBytes.map(MetricFormat.bytes) ?? LuskoProcessesStrings.unreadableMemory
            return "\(member.facts.name) selected · PID \(member.facts.pid) · \(memory)"
        }
    }

    private func revealPath(_ subject: LuskoProcessesInspector.Subject) -> String? {
        let path: String?
        switch subject {
        case .group(let group): path = group.bundlePath ?? group.lead?.facts.path
        case .process(let member, _): path = member.facts.path
        }
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    private func filterTitle(_ filter: LuskoProcessFilter) -> String {
        switch filter {
        case .all: return LuskoProcessesStrings.filterAll
        case .apps: return LuskoProcessesStrings.filterApps
        case .background: return LuskoProcessesStrings.filterBackground
        case .macOS: return LuskoProcessesStrings.filterMacOS
        }
    }

    // MARK: Selection and actions

    private func seedExpansion() {
        guard !seededExpansion else { return }
        seededExpansion = true
        if LuskoProcessesDefaults.expandMacOS() { expanded.insert("macos") }
    }

    private func resolve(_ selection: LuskoProcessesSelection?) -> LuskoProcessesInspector.Subject? {
        switch selection {
        case .group(let id)?:
            return snapshot.groups.first { $0.id == id }.map { .group($0) }
        case .process(let identity)?:
            for group in snapshot.groups {
                if let member = group.members.first(where: { $0.id == identity }) { return .process(member, in: group) }
            }
            return nil
        case nil:
            return nil
        }
    }

    private func actions(for subject: LuskoProcessesInspector.Subject) -> LuskoProcessesInspector.Actions {
        let members = subject.members
        let canQuit: Bool = {
            if case .group(let group) = subject, group.kind != .app { return false }
            return !LuskoProcessActions.runningApps(in: members).isEmpty
        }()
        let protectedAll = members.allSatisfy { LuskoProcessActions.isProtected($0.facts) }
        let keepsAlive = members.contains { $0.origin.restartsIfQuit }
        let crossesUsers = members.contains { $0.facts.uid != getuid() }
        var wholeMacOS = false
        if case .group(let group) = subject { wholeMacOS = !group.allowsGroupKill }
        return LuskoProcessesInspector.Actions(
            canQuit: canQuit, canKill: !protectedAll && !wholeMacOS, groupKill: members.count > 1,
            quit: {
                let count = LuskoProcessActions.quit(members)
                flash(count == 0 ? "Nothing to quit" : "Asked \(subject.name) to quit")
            },
            kill: {
                pendingKill = PendingKill(name: subject.name, members: members, keepsAlive: keepsAlive, crossesUsers: crossesUsers)
            })
    }

    private func confirmMessage(_ kill: PendingKill) -> String {
        var text = LuskoProcessesStrings.confirmBody(count: kill.members.count, memory: MetricFormat.bytes(kill.memory))
        if kill.keepsAlive { text += "\n\n" + LuskoProcessesStrings.restartWarning }
        if kill.crossesUsers { text += "\n\n" + LuskoProcessesStrings.adminWarning }
        return text
    }

    private func perform(_ kill: PendingKill) {
        LuskoProcessActions.forceKill(kill.members, displayName: kill.name) { outcome in
            flash(LuskoProcessesStrings.killResult(stopped: outcome.stopped, skippedStale: outcome.stale, skippedProtected: outcome.protected))
            service.refreshNow()
        }
    }

    private func flash(_ text: String) {
        withAnimation { banner = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            withAnimation { if banner == text { banner = nil } }
        }
    }
}

/// A pill segment like System Monitor's tabs, for the page switch and the filter.
struct LuskoProcessesSegment<Value: Hashable>: View {
    let items: [(value: Value, title: String, id: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let isOn = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: isOn ? .semibold : .medium))
                        .foregroundStyle(isOn ? LuskoTheme.ink : LuskoTheme.ink2)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background {
                            if isOn {
                                Capsule(style: .continuous)
                                    .fill(LuskoTheme.surface)
                                    .shadow(color: LuskoTheme.cardShadow.opacity(0.18), radius: 1.5, y: 1)
                                    .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("processes.\(item.id)")
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(LuskoTheme.well))
        .fixedSize()
    }
}
