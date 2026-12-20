// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes window, Launch items page (2026-11-05): everything installed to start on its own, running or
// not, each with its job file and the app that owns it. Phase 2 adds Disable, Enable and Remove for items in
// the user's own LaunchAgents folder (see LuskoLaunchItemPlan.swift); everything else stays read-only. APP-ONLY. The page's title is in the Processes tab's header; this draws the rest as one card of
// System Monitor's wall (docs/design/apps).

import AppKit
import SwiftUI

struct LuskoLaunchItemsView: View {
    let items: [LuskoLaunchItem]
    let loaded: Bool
    let search: String
    @State private var notRunningOnly = false

    private var visible: [LuskoLaunchItem] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return items.filter { item in
            (!notRunningOnly || !item.isRunning)
                && (needle.isEmpty || item.label.lowercased().contains(needle) || item.plistPath.lowercased().contains(needle)
                    || (item.ownerApp?.lowercased().contains(needle) ?? false)
                    || (item.program?.lowercased().contains(needle) ?? false))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoProcessesStrings.launchItemsSubtitle)
                    .font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LuskoProcessesStrings.launchItemsLimit)
                    .font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("processes.launchItems.limit")
            }
            HStack {
                Button { notRunningOnly.toggle() } label: {
                    Text(LuskoProcessesStrings.showOnlyNotRunning)
                        .font(.system(size: 12, weight: notRunningOnly ? .semibold : .medium))
                        .foregroundStyle(notRunningOnly ? LuskoTheme.accentInk : LuskoTheme.ink2)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Capsule(style: .continuous).fill(notRunningOnly ? LuskoTheme.accentSoft : LuskoTheme.well))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(notRunningOnly ? .isSelected : [])
                .accessibilityIdentifier("processes.launchItems.notRunning")
                Spacer()
                if loaded {
                    Text("\(visible.count) of \(items.count)")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(LuskoTheme.muted)
                }
            }
            Group {
                if !loaded {
                    Text(LuskoProcessesStrings.loading).foregroundStyle(LuskoTheme.ink2)
                } else if visible.isEmpty {
                    Text(LuskoProcessesStrings.launchItemsEmpty).foregroundStyle(LuskoTheme.ink2)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visible) { LaunchItemRow(item: $0) }
                        }
                    }
                    .accessibilityIdentifier("processes.launchItems.list")
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .luskoCardBackground()
            .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }
}

private struct LaunchItemRow: View {
    let item: LuskoLaunchItem
    @State private var hovering = false
    @State private var busy = false
    @State private var error: String?

    private var refusal: LuskoLaunchItemRefusal? {
        if case .failure(let reason) = LuskoLaunchItemActions.plan(.disable, for: item) { return reason }
        return nil
    }

    private func pill(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(Capsule(style: .continuous).fill(LuskoTheme.surface))
                .overlay(Capsule(style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("processes.launchItem.\(id).\(item.label)")
    }

    /// Always asks first, showing the label and the file.
    private func confirm(_ action: LuskoLaunchItemAction) {
        guard case .success(let plan) = LuskoLaunchItemActions.plan(action, for: item) else { return }
        let alert = NSAlert()
        alert.messageText = LuskoProcessesStrings.confirmTitle(action, label: plan.label)
        alert.informativeText = LuskoProcessesStrings.confirmBody(action, path: plan.plistPath)
        alert.alertStyle = action == .remove ? .warning : .informational
        alert.addButton(withTitle: action == .remove ? LuskoProcessesStrings.removeItem
                        : action == .enable ? LuskoProcessesStrings.enableItem : LuskoProcessesStrings.disableItem)
        alert.addButton(withTitle: LuskoProcessesStrings.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true
        error = nil
        LuskoLaunchItemActions.run(plan) { message in
            busy = false
            error = message
            LuskoProcessesService.shared.refreshNow()
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.label).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                    if item.launchdDisabled { LuskoStatusTag(text: LuskoProcessesStrings.disabledTag, tone: .muted) }
                    LuskoStatusTag(text: item.isRunning ? LuskoProcessesStrings.running : LuskoProcessesStrings.notRunning,
                                   tone: item.isRunning ? .ok : .muted)
                    if item.programMissing {
                        LuskoStatusTag(text: LuskoProcessesStrings.programMissing, tone: .warn)
                            .help(LuskoProcessesStrings.programMissingHelp)
                    }
                }
                Text(item.ownerApp.map(LuskoProcessesStrings.owner) ?? LuskoProcessesStrings.ownerUnknown)
                    .font(.system(size: 12)).foregroundStyle(LuskoTheme.ink2)
                Text(item.plistPath).font(.system(size: 11, design: .monospaced)).foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if let program = item.program {
                    Text(program).font(.system(size: 11, design: .monospaced)).foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                Text(scopeTitle).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                HStack(spacing: 4) {
                    if item.runAtLoad { tag(LuskoProcessesStrings.startsAtLogin) }
                    if item.keepAlive { tag(LuskoProcessesStrings.restartsIfQuit) }
                }
                HStack(spacing: 6) {
                    pill(LuskoProcessesStrings.revealJob, id: "reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.plistPath)])
                    }
                    if refusal == nil {
                        if item.launchdDisabled {
                            pill(LuskoProcessesStrings.enableItem, id: "enable") { confirm(.enable) }
                        } else {
                            pill(LuskoProcessesStrings.disableItem, id: "disable") { confirm(.disable) }
                        }
                        pill(LuskoProcessesStrings.removeItem, id: "remove") { confirm(.remove) }
                    }
                }
                .disabled(busy)
                if let refusal {
                    Text(LuskoProcessesStrings.refusalText(refusal))
                        .font(.system(size: 11)).foregroundStyle(LuskoTheme.muted)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing)
                        .accessibilityIdentifier("processes.launchItem.refusal")
                }
                if let error {
                    Text(error)
                        .font(.system(size: 11)).foregroundStyle(LuskoTheme.bad)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 320, alignment: .trailing)
                        .accessibilityIdentifier("processes.launchItem.error")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(hovering ? LuskoTheme.chartTrack : .clear)
        .onHover { hovering = $0 }
        .overlay(alignment: .bottom) { LuskoHairline() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("processes.launchItem.\(item.label)")
    }

    private var scopeTitle: String {
        switch item.scope {
        case .yourAgents: return LuskoProcessesStrings.scopeYours
        case .allUsersAgents: return LuskoProcessesStrings.scopeAllAgents
        case .allUsersDaemons: return LuskoProcessesStrings.scopeAllDaemons
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(LuskoTheme.ink2)
            .padding(.horizontal, 7).frame(height: 18)
            .background(Capsule(style: .continuous).fill(LuskoTheme.well))
    }
}
