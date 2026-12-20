// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes window: the outline table (docs/lusko/PROCESSES_MODULE_PLAN.md §7). APP-ONLY. One row per group
// with every helper summed; a chevron lists its members. Drawn by hand over a lazy stack rather than SwiftUI's
// `Table`, which cannot expand rows on the deployment target. What to show comes from `LuskoProcessesListModel`;
// this file only draws it. Styled as one card of System Monitor's wall (docs/design/apps): a muted header, tight
// rows, and a blue bar beside each memory figure against the largest row.

import AppKit
import SwiftUI

struct LuskoProcessesTable: View {
    let groups: [LuskoProcessGroup]
    let flatRows: [LuskoProcessMember]
    let flat: Bool
    @Binding var query: LuskoProcessesQuery
    @Binding var expanded: Set<String>
    @Binding var selection: LuskoProcessesSelection?
    let totalMemory: UInt64
    let hasData: Bool
    /// Not enough width for every column (see `LuskoProcessesWindowRules.tableIsCompact`): drop the bar and the
    /// columns that matter least so the name keeps its room.
    var compact = false

    private enum Column {
        static let memory: CGFloat = 150
        /// Compact drops the 44-point bar and its gap, so the figure keeps its room and the name gets the rest.
        static let memoryCompact: CGFloat = 98
        static let cpu: CGFloat = 58
        static let gpu: CGFloat = 58
        static let share: CGFloat = 70
        static let processes: CGFloat = 84
        static let origin: CGFloat = 176
        static let user: CGFloat = 64
    }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            LuskoHairline()
            if !hasData {
                Text(LuskoProcessesStrings.loading)
                    .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if flat ? flatRows.isEmpty : groups.isEmpty {
                Text(LuskoProcessesStrings.nothingMatches)
                    .font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("processes.empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if flat {
                            let peak = flatRows.map { $0.facts.footprintBytes ?? 0 }.max() ?? 0
                            ForEach(flatRows) { member in
                                MemberRow(member: member, indented: false, compact: compact, totalMemory: totalMemory, peak: peak,
                                          selected: selection == .process(member.id)) { selection = .process(member.id) }
                            }
                        } else {
                            let peak = groups.map(\.footprintBytes).max() ?? 0
                            ForEach(groups) { group in
                                let open = isOpen(group)
                                GroupRow(group: group, expanded: open, compact: compact, totalMemory: totalMemory, peak: peak,
                                         selected: selection == .group(group.id),
                                         toggle: { toggle(group) }, select: { selection = .group(group.id) })
                                if open {
                                    ForEach(visibleMembers(of: group)) { member in
                                        MemberRow(member: member, indented: true, compact: compact, totalMemory: totalMemory, peak: peak,
                                                  selected: selection == .process(member.id)) { selection = .process(member.id) }
                                    }
                                }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("processes.table")
            }
        }
        .luskoCardBackground()
        .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
    }

    private var needle: String { query.search.trimmingCharacters(in: .whitespaces).lowercased() }

    /// While searching, a group kept only because a process inside it matched opens to show that process.
    private func isOpen(_ group: LuskoProcessGroup) -> Bool {
        expanded.contains(group.id) || (!needle.isEmpty && !group.name.lowercased().contains(needle))
    }

    private func visibleMembers(of group: LuskoProcessGroup) -> [LuskoProcessMember] {
        guard !needle.isEmpty, !group.name.lowercased().contains(needle) else { return group.members }
        return group.members.filter { LuskoProcessesListModel.matches($0, search: needle) }
    }

    private func toggle(_ group: LuskoProcessGroup) {
        if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(spacing: 10) {
            sortable(LuskoProcessesStrings.columnName, .name).frame(maxWidth: .infinity, alignment: .leading)
            sortable(LuskoProcessesStrings.columnMemory, .memory, alignment: .trailing).frame(width: compact ? Column.memoryCompact : Column.memory, alignment: .trailing)
            sortable(LuskoProcessesStrings.columnCPU, .cpu, alignment: .trailing).frame(width: Column.cpu, alignment: .trailing)
                .help(LuskoProcessesStrings.cpuHelp)
            sortable(LuskoProcessesStrings.columnGPU, .gpu, alignment: .trailing).frame(width: Column.gpu, alignment: .trailing)
                .help(LuskoProcessesStrings.gpuHelp)
            if !compact { Text(LuskoProcessesStrings.columnShare).frame(width: Column.share, alignment: .trailing) }
            if !flat {
                sortable(LuskoProcessesStrings.columnProcesses, .processes, alignment: .trailing)
                    .frame(width: Column.processes, alignment: .trailing)
            }
            Text(LuskoProcessesStrings.columnOrigin).frame(width: compact ? Column.origin - 36 : Column.origin, alignment: .leading)
            if !compact { Text(LuskoProcessesStrings.columnUser).frame(width: Column.user, alignment: .leading) }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(LuskoTheme.muted)
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    private func sortable(_ title: String, _ key: LuskoProcessSortKey, alignment: Alignment = .leading) -> some View {
        let active = query.sortKey == key
        return Button { query.toggleSort(key) } label: {
            HStack(spacing: 3) {
                if alignment == .trailing, active { arrow }
                Text(title)
                if alignment == .leading, active { arrow }
            }
            .foregroundStyle(active ? LuskoTheme.ink : LuskoTheme.muted)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("processes.sort.\(key.rawValue)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var arrow: some View {
        Image(systemName: query.ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
    }

    fileprivate static func widths(compact: Bool) -> (memory: CGFloat, cpu: CGFloat, gpu: CGFloat, share: CGFloat, processes: CGFloat, origin: CGFloat, user: CGFloat) {
        (compact ? Column.memoryCompact : Column.memory, Column.cpu, Column.gpu, Column.share, Column.processes, Column.origin, Column.user)
    }
}

// MARK: - Rows

private struct GroupRow: View {
    let group: LuskoProcessGroup
    let expanded: Bool
    let compact: Bool
    let totalMemory: UInt64
    let peak: UInt64
    let selected: Bool
    let toggle: () -> Void
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        let w = LuskoProcessesTable.widths(compact: compact)
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 16, height: 22)
                        .foregroundStyle(group.processCount > 1 ? LuskoTheme.ink2 : LuskoTheme.muted.opacity(0.4))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Collapse" : "Expand")
                .accessibilityIdentifier("processes.expand.\(group.id)")
                LuskoProcessIcon(path: group.bundlePath ?? group.lead?.facts.path, kind: group.kind)
                Text(group.name).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                if group.kind == .vendor {
                    Text("vendor").font(.system(size: 10.5)).foregroundStyle(LuskoTheme.muted)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MemoryCell(bytes: group.footprintBytes, approximate: group.hasApproximateMemory,
                       unreadable: group.unreadableCount == group.processCount, bold: true, peak: compact ? 0 : peak)
                .frame(width: w.memory, alignment: .trailing)
            PercentCell(value: group.hasCPUReading ? group.cpuPercent : nil).frame(width: w.cpu, alignment: .trailing)
            PercentCell(value: group.hasGPUReading ? group.gpuPercent : nil).frame(width: w.gpu, alignment: .trailing)
            if !compact { ShareCell(bytes: group.footprintBytes, total: totalMemory).frame(width: w.share, alignment: .trailing) }
            Text(LuskoProcessesStrings.processCountCell(group.processCount))
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(LuskoTheme.ink2)
                .frame(width: w.processes, alignment: .trailing)
            OriginCell(origin: group.origin).frame(width: compact ? w.origin - 36 : w.origin, alignment: .leading)
            if !compact { UserCell(uids: group.users).frame(width: w.user, alignment: .leading) }
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(selected ? LuskoTheme.accentSoft : (hovering ? LuskoTheme.chartTrack : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("processes.group.\(group.id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MemberRow: View {
    let member: LuskoProcessMember
    let indented: Bool
    let compact: Bool
    let totalMemory: UInt64
    let peak: UInt64
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        let w = LuskoProcessesTable.widths(compact: compact)
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                if indented { Color.clear.frame(width: 38) }
                Text(member.facts.name).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                Text(String(member.facts.pid)).font(.system(size: 11).monospacedDigit()).foregroundStyle(LuskoTheme.muted)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MemoryCell(bytes: member.facts.footprintBytes ?? 0, approximate: member.facts.footprintIsApproximate,
                       unreadable: member.facts.footprintBytes == nil, bold: false, peak: compact ? 0 : peak)
                .frame(width: w.memory, alignment: .trailing)
            PercentCell(value: member.facts.cpuPercent).frame(width: w.cpu, alignment: .trailing)
            PercentCell(value: member.facts.gpuPercent).frame(width: w.gpu, alignment: .trailing)
            if !compact { ShareCell(bytes: member.facts.footprintBytes ?? 0, total: totalMemory).frame(width: w.share, alignment: .trailing) }
            // The group table has a Processes column; a member row leaves it empty so the columns stay aligned.
            if indented { Color.clear.frame(width: w.processes, height: 1) }
            OriginCell(origin: member.origin).frame(width: compact ? w.origin - 36 : w.origin, alignment: .leading)
            if !compact { UserCell(uids: [member.facts.uid]).frame(width: w.user, alignment: .leading) }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(selected ? LuskoTheme.accentSoft : (hovering ? LuskoTheme.chartTrack : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("processes.process.\(member.facts.pid)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MemoryCell: View {
    let bytes: UInt64
    let approximate: Bool
    let unreadable: Bool
    let bold: Bool
    /// The largest row's memory: the bar's full width.
    var peak: UInt64 = 0

    var body: some View {
        let text = unreadable ? LuskoProcessesStrings.unreadableMemory
            : (approximate ? LuskoProcessesStrings.approximateMemory(MetricFormat.bytes(bytes)) : MetricFormat.bytes(bytes))
        HStack(spacing: 8) {
            if !unreadable, peak > 0 {
                LuskoMeter(fraction: Double(bytes) / Double(peak), color: LuskoTheme.seriesBlue, height: bold ? 5 : 4)
                    .frame(width: 44)
                    .opacity(bold ? 1 : 0.7)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.system(size: bold ? 12.5 : 12, weight: bold ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(unreadable ? LuskoTheme.muted : LuskoTheme.ink)
                .lineLimit(1)
                .frame(minWidth: 62, alignment: .trailing)
        }
    }
}

/// A CPU or GPU figure: one decimal, a dash when nothing has been read yet, muted at zero.
private struct PercentCell: View {
    let value: Double?

    var body: some View {
        Text(value.map { String(format: "%.1f%%", locale: MetricFormat.locale, $0) } ?? LuskoProcessesStrings.noReading)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle((value ?? 0) >= 0.05 ? LuskoTheme.ink : LuskoTheme.muted)
            .lineLimit(1)
    }
}

private struct ShareCell: View {
    let bytes: UInt64
    let total: UInt64

    var body: some View {
        let fraction = LuskoProcessesListModel.percentOfMemory(bytes, total: total)
        Text(fraction < 0.001 ? "<0.1%" : String(format: "%.1f%%", locale: MetricFormat.locale, fraction * 100))
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(LuskoTheme.ink2)
    }
}

private struct OriginCell: View {
    let origin: LuskoProcessOrigin

    var body: some View {
        HStack(spacing: 4) {
            Text(LuskoProcessesStrings.originShort(origin)).lineLimit(1)
            if origin.restartsIfQuit {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 9)).help(LuskoProcessesStrings.restartsIfQuit)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(origin.kind == .orphaned ? LuskoTheme.warn : LuskoTheme.ink2)
        .help(LuskoProcessesStrings.originSummary(origin))
    }
}

private struct UserCell: View {
    let uids: [UInt32]

    var body: some View {
        Text(label).font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2).lineLimit(1)
    }

    private var label: String {
        guard let first = uids.first else { return "" }
        let name: String
        if first == getuid() { name = LuskoProcessesStrings.youUser }
        else if first == 0 { name = LuskoProcessesStrings.rootUser }
        else { name = LuskoProcessesStrings.otherUser(first) }
        return uids.count > 1 ? name + "+" : name
    }
}

/// The app's icon for an app group, a generic symbol otherwise.
struct LuskoProcessIcon: View {
    let path: String?
    let kind: LuskoGroupKind

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    var body: some View {
        Group {
            if kind == .app, let path, let icon = Self.icon(path) {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(LuskoTheme.ink2)
            }
        }
        .frame(width: 20, height: 20)
    }

    private var symbol: String {
        switch kind {
        case .app: return "app"
        case .vendor: return "building.2"
        case .launchJob: return "gearshape.2"
        case .macOS: return "apple.logo"
        case .process: return "terminal"
        }
    }

    private static func icon(_ path: String) -> NSImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 20, height: 20)
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}
