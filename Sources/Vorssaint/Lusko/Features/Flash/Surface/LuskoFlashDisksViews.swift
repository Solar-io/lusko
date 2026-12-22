// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 + I8.3. The Disks page, PRESENTATIONAL: one card per disk (model, size, bus, table, partitions, and the
// unprivileged Mount / Unmount / Eject buttons, or the reason there are none), then the two image tools
// "Shrink an .img" and "Expand an .img". Decisions come from `LuskoFlashDisks.swift` and `LuskoFlashImageTools.swift`.
// APP-ONLY (compiled by the app and by the fixture renderer).

import SwiftUI

struct LuskoFlashDisksActions {
    var refresh: () -> Void = {}
    var perform: (FlashDiskAction, String) -> Void = { _, _ in }
    var openTool: (FlashImageToolKind) -> Void = { _ in }
    var closeTool: () -> Void = {}
    var chooseInput: () -> Void = {}
    var chooseOutput: () -> Void = {}
    var setTarget: (String) -> Void = { _ in }
    var startTool: () -> Void = {}
    var cancelTool: () -> Void = {}
    var toolAgain: () -> Void = {}
    var reveal: (String) -> Void = { _ in }
}

struct LuskoFlashDisksSections: View {
    let disks: FlashDisksState
    let tool: FlashImageToolState
    var actions = LuskoFlashDisksActions()

    var body: some View {
        Group {
            // An open tool is what the owner is doing now: it goes above the disk list, not below it.
            if tool.kind != nil { Section(LuskoToolWords.text("Image tools")) { toolCard } }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline).font(.system(size: 13, weight: .semibold))
                        Text(LuskoToolWords.text("Mount, unmount and eject without an administrator password. Internal disks are shown read-only."))
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if disks.scanning { ProgressView().controlSize(.mini) }
                    Button(LuskoFlashStrings.refresh, action: actions.refresh).controlSize(.small)
                }
                if let line = disks.lastResult {
                    FlashStatusLine(tone: line.contains(LuskoToolWords.text("could not")) ? .caution : .ok, text: line)
                }
                if let message = disks.message {
                    FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No disks shown"), detail: message))
                }
            }
            // Drives, disk images and internal disks under their own headings: a Cryptex or a .dmg is not a drive.
            if disks.message == nil {
                ForEach(FlashDisksPanel.groups(disks.cards), id: \.group) { entry in
                    Section {
                        if entry.cards.isEmpty, let line = entry.group.emptyLine {
                            Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                                .accessibilityIdentifier("flash.disks.\(entry.group.rawValue).empty")
                        }
                        ForEach(entry.cards) { card in diskCard(card) }
                    } header: {
                        Text(entry.group.title)
                            .accessibilityIdentifier("flash.disks.\(entry.group.rawValue)")
                    }
                }
            }
            if tool.kind == nil { Section(LuskoToolWords.text("Image tools")) { toolCard } }
        }
    }

    private var headline: String {
        disks.cards.isEmpty && disks.message != nil ? LuskoToolWords.text("Disks") : FlashDisksPanel.headline(disks.cards)
    }

    // MARK: disk card

    private func diskCard(_ card: FlashDiskCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FlashTile(symbol: flashDriveSymbol(card.facts), tint: card.actions.isEmpty ? LuskoTheme.muted : nil)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(card.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        // The section heading already says "Disk images".
                        ForEach(card.tags.filter { $0 != .diskImage }, id: \.self) { tag in FlashTag(text: tag.text, color: tagColor(tag)) }
                    }
                    Text(card.subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if disks.working == card.id { ProgressView().controlSize(.small) }
            }
            if !card.partitions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(card.partitions.enumerated()), id: \.offset) { index, part in
                        if index > 0 { Divider() }
                        partitionRow(part, card: card)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LuskoTheme.sunk))
            } else if !card.volumes.isEmpty {
                Text(card.volumes.map(\.name).joined(separator: ", ")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if let reason = card.lockedReason {
                    Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(reason).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    ForEach(FlashDiskAction.allCases, id: \.self) { action in
                        Button(action.title) { actions.perform(action, card.id) }
                            .controlSize(.small)
                            .disabled(!card.actions.contains(action) || disks.working != nil)
                    }
                }
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }

    private func partitionRow(_ part: FlashDiskPartition, card: FlashDiskCard) -> some View {
        let mount = part.mountPoint ?? card.volumes.first { $0.name == part.name }?.mountPoint
        return HStack(spacing: 10) {
            Text(part.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).frame(minWidth: 120, alignment: .leading)
            Text(FlashDisksPanel.readableContent(part.content)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 120, alignment: .leading)
            Text(FlashFormat.bytes(part.sizeBytes)).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            Spacer(minLength: 8)
            Text(mount ?? LuskoToolWords.text("Not mounted")).font(.system(size: 11)).foregroundStyle(LuskoTheme.muted.opacity(mount == nil ? 0.8 : 1))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.vertical, 5)
    }

    private func tagColor(_ tag: FlashDiskTag) -> Color {
        switch tag {
        case .system, .locked: return LuskoFlashPalette.caution
        case .inUse: return .accentColor
        case .internal, .diskImage, .macOSImage: return .secondary
        }
    }

    // MARK: image tools

    @ViewBuilder private var toolCard: some View {
        if let kind = tool.kind {
            LuskoFlashImageToolCard(kind: kind, tool: tool, actions: actions)
        } else {
            toolRow(.shrink, symbol: "arrow.down.right.and.arrow.up.left", title: LuskoToolWords.text("Shrink an .img"),
                    detail: LuskoToolWords.text("Makes a smaller copy with the last Linux partition shrunk to what it uses. The original file is not changed."))
            toolRow(.expand, symbol: "arrow.up.left.and.arrow.down.right", title: LuskoToolWords.text("Expand an .img"),
                    detail: LuskoToolWords.text("Makes a larger copy with the last Linux partition grown to a size you choose. The original file is not changed."))
            if !tool.available {
                Text(FlashImageToolMath.unavailable).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func toolRow(_ kind: FlashImageToolKind, symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            FlashTile(symbol: symbol, tint: tool.available ? nil : LuskoTheme.muted, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(LuskoToolWords.text("Choose image…")) { actions.openTool(kind); actions.chooseInput() }
                .controlSize(.small).disabled(!tool.available)
        }
        .padding(.vertical, 2)
    }
}

struct LuskoFlashImageToolCard: View {
    let kind: FlashImageToolKind
    let tool: FlashImageToolState
    var actions = LuskoFlashDisksActions()

    private var noun: String { kind == .shrink ? LuskoToolWords.text("Shrink") : LuskoToolWords.text("Expand") }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FlashTile(symbol: kind == .shrink ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: LuskoToolWords.text("%@ an .img"), "\(noun)")).font(.system(size: 13, weight: .semibold))
                    Text(LuskoToolWords.text("No drive and no administrator password: it works on a copy of the file."))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if !tool.running { Button(LuskoToolWords.text("Close"), action: actions.closeTool).controlSize(.small) }
            }
            if let result = tool.result {
                resultBlock(result)
            } else if tool.running {
                progressBlock
            } else {
                formBlock
            }
        }
        .padding(.vertical, 4)
    }

    private var formBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow(alignment: .firstTextBaseline) {
                    Text(LuskoToolWords.text("Image")).font(.system(size: 13)).frame(minWidth: 70, alignment: .leading)
                    HStack(spacing: 8) {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                        if let input = tool.inputPath {
                            Text((input as NSString).lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                            Text(FlashFormat.bytes(tool.inputBytes)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        } else {
                            Text(LuskoToolWords.text("No image chosen")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        Button(LuskoToolWords.text("Choose…"), action: actions.chooseInput).controlSize(.small)
                    }
                }
                if kind == .expand {
                    GridRow(alignment: .firstTextBaseline) {
                        Text(LuskoToolWords.text("New size")).font(.system(size: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                TextField(LuskoToolWords.text("New size"), text: Binding(get: { tool.targetText }, set: actions.setTarget), prompt: Text("16"))
                                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                                Text("GB").font(.system(size: 12.5)).foregroundStyle(.secondary)
                            }
                            if tool.inputPath != nil, case .failure(let problem) = tool.target {
                                Text(problem.message).font(.system(size: 11)).foregroundStyle(LuskoFlashPalette.critical)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(LuskoToolWords.text("Usually the size of the card it will go on.")).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text(LuskoToolWords.text("Save as")).font(.system(size: 13))
                    HStack(spacing: 8) {
                        Text(tool.outputPath.map { ($0 as NSString).lastPathComponent } ?? "–")
                            .font(.system(size: 12.5)).foregroundStyle(tool.outputPath == nil ? .secondary : .primary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Button(LuskoToolWords.text("Change…"), action: actions.chooseOutput).controlSize(.small).disabled(tool.inputPath == nil)
                    }
                }
            }
            if let problem = tool.inputProblem {
                FlashStatusLine(tone: .blocking, text: problem)
            }
            if kind == .shrink {
                Text(LuskoToolWords.text("Only the last partition can shrink, and only ext2, ext3 or ext4. btrfs, XFS, encrypted and NOOBS layouts are refused with the reason."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(kind == .shrink ? LuskoToolWords.text("Shrink") : LuskoToolWords.text("Expand"), action: actions.startTool)
                    .buttonStyle(.luskoProminent).controlSize(.large).disabled(!tool.canStart)
            }
        }
    }

    private var progressBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: tool.fraction).progressViewStyle(.linear)
            Text(tool.detail ?? "\(Int((tool.fraction * 100).rounded()))%").font(.system(size: 11.5)).foregroundStyle(.secondary)
                .monospacedDigit().lineLimit(1)
            FlashPhaseList(rows: FlashImageToolMath.rows(kind: kind, phase: tool.phase, finished: false))
            HStack {
                Button(LuskoFlashStrings.cancel, action: actions.cancelTool).disabled(tool.cancelling)
                Spacer()
            }
            Text(LuskoToolWords.text("Cancel deletes the unfinished copy. The original file is never changed."))
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private func resultBlock(_ result: FlashImageToolResult) -> some View {
        VStack(spacing: 12) {
            FlashResultHeader(tone: result.tone, title: result.title, detail: result.detail)
            HStack(spacing: 8) {
                if let output = result.outputPath {
                    Button(LuskoToolWords.text("Show in Finder")) { actions.reveal(output) }.buttonStyle(.luskoProminent)
                }
                Button(kind == .shrink ? LuskoToolWords.text("Shrink another") : LuskoToolWords.text("Expand another"), action: actions.toolAgain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}
