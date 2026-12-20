// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes window: the inspector (docs/lusko/PROCESSES_MODULE_PLAN.md §7). APP-ONLY. For a selected group or
// process it says where the program is, who made it, why it was grouped here, and above all where it starts
// from, with the launchd job file one click away. Quit and Force kill sit in the tab's footer, under the table,
// so they stay in reach when the inspector is closed (docs/design/apps).

import AppKit
import SwiftUI

struct LuskoProcessesInspector: View {
    enum Subject {
        case group(LuskoProcessGroup)
        case process(LuskoProcessMember, in: LuskoProcessGroup)

        var name: String {
            switch self {
            case .group(let group): return group.name
            case .process(let member, _): return member.facts.name
            }
        }

        var members: [LuskoProcessMember] {
            switch self {
            case .group(let group): return group.members
            case .process(let member, _): return [member]
            }
        }
    }

    struct Actions {
        var canQuit: Bool
        var canKill: Bool
        var groupKill: Bool
        var quit: () -> Void
        var kill: () -> Void
    }

    let selected: Subject
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(LuskoProcessesStrings.inspectorTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(LuskoTheme.muted)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(LuskoTheme.muted)
                    .accessibilityLabel(LuskoProcessesStrings.closeInspector)
                    .help(LuskoProcessesStrings.closeInspector)
                    .accessibilityIdentifier("processes.inspector.close")
            }
            .padding(.horizontal, 16).frame(height: 40)
            LuskoHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selected {
                    case .group(let group): groupBody(group)
                    case .process(let member, let group): processBody(member, in: group)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .luskoCardBackground()
        .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("processes.inspector")
    }

    // MARK: Group

    @ViewBuilder
    private func groupBody(_ group: LuskoProcessGroup) -> some View {
        HStack(spacing: 10) {
            LuskoProcessIcon(path: group.bundlePath ?? group.lead?.facts.path, kind: group.kind)
            Text(group.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink).lineLimit(2)
        }
        field(LuskoProcessesStrings.fieldMemory,
              "\(MetricFormat.bytes(group.footprintBytes)) in \(group.processCount) \(group.processCount == 1 ? "process" : "processes")")
        field(LuskoProcessesStrings.fieldGrouping, LuskoProcessesStrings.ruleExplanation(group.rule))
        if let bundle = group.bundlePath { pathField(LuskoProcessesStrings.fieldBundle, bundle) }
        if let signer = group.lead?.facts.signature?.organization { field(LuskoProcessesStrings.fieldSigner, signer) }
        originFields(group.origin)
        if group.processCount > 1 {
            Text("The origin shown is the largest process's. Open the group and select a process to see its own.")
                .font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
        }
    }

    // MARK: Process

    @ViewBuilder
    private func processBody(_ member: LuskoProcessMember, in group: LuskoProcessGroup) -> some View {
        let facts = member.facts
        Text(facts.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(LuskoTheme.ink).lineLimit(2)
        field(LuskoProcessesStrings.fieldPid, "\(facts.pid)")
        field(LuskoProcessesStrings.fieldMemory,
              facts.footprintBytes.map { facts.footprintIsApproximate ? LuskoProcessesStrings.approximateMemory(MetricFormat.bytes($0)) : MetricFormat.bytes($0) }
                  ?? LuskoProcessesStrings.unreadableMemory)
        if let path = facts.path { pathField(LuskoProcessesStrings.fieldPath, path) }
        if let signer = facts.signature?.organization { field(LuskoProcessesStrings.fieldSigner, signer) }
        field(LuskoProcessesStrings.fieldGrouping, "\(group.name). \(LuskoProcessesStrings.ruleExplanation(group.rule))")
        originFields(member.origin)
        if let line = facts.commandLine, !line.isEmpty {
            field(LuskoProcessesStrings.fieldCommand, line, mono: true)
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func originFields(_ origin: LuskoProcessOrigin) -> some View {
        field(LuskoProcessesStrings.fieldOrigin, LuskoProcessesStrings.originSummary(origin))
        if origin.kind == .child, origin.parentChain.count > 1 {
            field(LuskoProcessesStrings.fieldParents, origin.parentChain.joined(separator: " ← "))
        }
        if let label = origin.label { field(LuskoProcessesStrings.fieldLabel, label, mono: true) }
        if let plist = origin.plistPath {
            pathField(LuskoProcessesStrings.fieldPlist, plist, revealTitle: LuskoProcessesStrings.revealJob)
            if let location = LuskoProcessesStrings.locationText(origin.location) {
                field(LuskoProcessesStrings.fieldLocation, location)
            }
        }
        if origin.startsAtLogin || origin.restartsIfQuit {
            HStack(spacing: 6) {
                if origin.startsAtLogin { badge(LuskoProcessesStrings.startsAtLogin) }
                if origin.restartsIfQuit { badge(LuskoProcessesStrings.restartsIfQuit) }
            }
        }
    }

    private func field(_ label: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            Text(value)
                .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pathField(_ label: String, _ path: String, revealTitle: String = LuskoProcessesStrings.revealInFinder) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            field(label, path, mono: true)
            HStack(spacing: 8) {
                Button(revealTitle) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                Button(LuskoProcessesStrings.copyPath) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            }
            .controlSize(.small)
            .disabled(!FileManager.default.fileExists(atPath: path))
        }
    }

    private func badge(_ text: String) -> some View {
        LuskoStatusTag(text: text, tone: .warn)
    }
}
