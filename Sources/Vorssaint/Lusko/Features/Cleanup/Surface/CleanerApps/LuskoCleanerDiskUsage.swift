// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Disk Usage inside Cleaner: first the places to look through, each disk with how full it is, then the same charts, table
// and columns as the Disk Usage window, in Cleaner's colours. What the rules exclude is left out, and the screen says so.

import SwiftUI

struct LuskoCleanerDiskUsage: View {
    @ObservedObject private var model = LuskoDiskUsageModel.cleaner
    @EnvironmentObject private var store: LuskoCleanerStore

    var body: some View {
        Group {
            if model.root == nil { LuskoDiskPlaces(model: model) } else { LuskoDiskMap(model: model) }
        }
        // Rules changed since the scan: what they now exclude goes from the screen, what they no longer do comes back.
        .onAppear { if model.root != nil, model.rules != store.rules { model.rescan() } }
    }
}

/// Somewhere to look through.
private struct LuskoDiskPlace: Identifiable {
    let path: String
    let name: String
    let symbol: String
    var detail = ""
    /// For a disk.
    var used: Int64?
    var total: Int64?
    var id: String { path }

    static let dataVolume = "/System/Volumes/Data"

    /// The startup disk is looked through at its user data, where everything a person can change is.
    @MainActor static func disks(_ text: LuskoCleanerText) -> [LuskoDiskPlace] {
        LuskoDiskUsageModel.volumes().filter { $0.path != dataVolume }.compactMap { volume in
            let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
            let values = try? URL(fileURLWithPath: volume.path).resourceValues(forKeys: keys)
            let total = Int64(values?.volumeTotalCapacity ?? 0)
            // Disks that are not the startup disk report nothing for "important usage".
            let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
            let free = important > 0 ? important : Int64(values?.volumeAvailableCapacity ?? 0)
            let startup = volume.path == "/"
            return LuskoDiskPlace(
                path: startup && FileManager.default.fileExists(atPath: dataVolume) ? dataVolume : volume.path,
                name: volume.name, symbol: startup ? "internaldrive" : "externaldrive",
                detail: total > 0 ? text.fill(text.a.freeOf, text.size(free), text.size(total)) : "",
                used: total > 0 ? max(0, total - free) : nil, total: total > 0 ? total : nil)
        }
    }

    static func home(_ text: LuskoCleanerText) -> LuskoDiskPlace {
        LuskoDiskPlace(path: NSHomeDirectory(), name: text.a.homeFolder, symbol: "house", detail: NSHomeDirectory())
    }

    /// The name a place was picked by.
    @MainActor static func name(_ root: String, _ text: LuskoCleanerText) -> String {
        if root == NSHomeDirectory() { return text.a.homeFolder }
        return disks(text).first { $0.path == root }?.name ?? (root as NSString).lastPathComponent
    }
}

// MARK: - Picking a place

private struct LuskoDiskPlaces: View {
    @ObservedObject var model: LuskoDiskUsageModel
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @State private var disks: [LuskoDiskPlace] = []

    var body: some View {
        LuskoCleanerPage {
            LuskoCleanerTitle(name: text.s.diskUsage, symbol: "chart.pie")
        } top: {
            LuskoCleanerHeadline(text.a.diskHeadline)
            LuskoCleanerPara(text.a.diskPara)
        } content: {
            LuskoCleanerScroll {
                if model.rulesBroken {
                    LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: text.a.rulesBroken, tone: .warn) {
                        LuskoCleanerButton(text.s.seeRules, size: .small) { nav.go(.options, store: store) }
                    }
                }
                LuskoCleanerRows(data: disks + [.home(text)]) { place in
                    LuskoDiskPlaceRow(place: place) { model.scan(path: place.path) }
                }
                LuskoCleanerButton(text.a.chooseFolder, symbol: "folder") { model.chooseFolder() }
                if let error = model.error { LuskoCleanerNote(symbol: "exclamationmark.triangle", sentence: error, tone: .warn) }
            }
        }
        .onAppear { disks = LuskoDiskPlace.disks(text) }
    }
}

private struct LuskoDiskPlaceRow: View {
    let place: LuskoDiskPlace
    let action: () -> Void
    @Environment(\.cleanerNarrow) private var narrow
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                LuskoCleanerIcon(name: place.symbol, size: 22).foregroundStyle(LuskoTheme.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: place.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
                    Text(verbatim: place.detail).font(.system(size: 13)).foregroundStyle(LuskoTheme.muted).monospacedDigit()
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let used = place.used, let total = place.total {
                    let part = min(1, Double(used) / Double(total))
                    Capsule(style: .circular).fill(LuskoTheme.well).frame(width: narrow ? 160 : 260, height: 14)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(part > 0.9 ? LuskoCleanerInk.badFill : LuskoTheme.accent)
                                .frame(width: (narrow ? 160 : 260) * part)
                        }
                        .clipShape(Capsule(style: .circular))
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(LuskoTheme.muted)
            }
            .padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 68)
            .background(hovered ? LuskoTheme.well.opacity(0.45) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cleanerFocusRing(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovered = $0 }
        .accessibilityLabel([place.name, place.detail].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

// MARK: - Where the space went

private struct LuskoDiskMap: View {
    @ObservedObject var model: LuskoDiskUsageModel
    @EnvironmentObject private var store: LuskoCleanerStore
    @EnvironmentObject private var nav: LuskoCleanerNav
    @Environment(\.cleanerText) private var text
    @Environment(\.cleanerNarrow) private var narrow

    private static let tint = LuskoDiskUsageTint(
        fills: LuskoCleanerInk.ages, inks: LuskoCleanerInk.ageTexts, rest: LuskoCleanerInk.used, restInk: LuskoTheme.ink,
        edge: LuskoTheme.surface, picked: LuskoTheme.ink)

    private var place: String { LuskoDiskPlace.name(model.root ?? "", text) }

    var body: some View {
        let node = model.drillNode
        LuskoCleanerPage {
            LuskoCleanerTitle(name: text.s.diskUsage, symbol: "chart.pie")
        } top: {
            LuskoCleanerTotal(bytes: node?.bytes ?? 0,
                              line: text.counted(text.a.diskIn, node?.files ?? 0, model.drill.isEmpty ? place : LuskoDU.baseName(model.drill)))
            if let result = model.result, result.leftOut > 0 {
                HStack(spacing: 8) {
                    LuskoCleanerFine(text.counted(text.a.leftOut, result.leftOut))
                    LuskoCleanerLink(text.s.seeRules, size: 13) { nav.go(.options, store: store) }
                }
                .padding(.top, 4)
            }
        } tools: {
            LuskoCleanerSegments(options: LuskoDUViewMode.allCases, selection: model.mode, label: text.s.diskUsage, title: name) { model.mode = $0 }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                way
                if model.mode == .columns {
                    LuskoDiskUsageColumnsView(model: model).cleanerFramed()
                } else {
                    HStack(spacing: 14) {
                        LuskoDiskUsageChartView(model: model, tint: Self.tint).padding(12).frame(minWidth: narrow ? 220 : 300).cleanerFramed()
                        GeometryReader { space in
                            LuskoDiskUsageTableView(model: model, roomy: true, showsFiles: space.size.width >= 400)
                        }
                        .frame(minWidth: 300, maxWidth: 480).cleanerFramed()
                    }
                }
            }
            .padding(.horizontal, narrow ? 22 : 32).padding(.bottom, 16)
        } bar: {
            if let item = model.selectedItem, item.isReal {
                Group {
                    // Why it stayed, until something else is picked.
                    if let message = model.message, model.messageIsError {
                        Text(verbatim: message).font(.system(size: 13)).foregroundStyle(LuskoTheme.bad).lineLimit(2)
                    } else {
                        LuskoCleanerSentence(text.pair("**\(item.name)**", text.size(item.bytes)))
                            .font(.system(size: 14)).foregroundStyle(LuskoTheme.ink2).monospacedDigit().lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LuskoCleanerButton(text.s.showInFinder) { model.reveal(item) }
                LuskoCleanerButton(L10n.shared.s.uninstallerRemove, symbol: "trash") { model.confirmAndTrash(item) }
            } else {
                let closed = !model.isRunning && !(model.result?.notOpened.isEmpty ?? true)
                Text(verbatim: line(closed: closed)).font(.system(size: 13))
                    .foregroundStyle(model.message != nil && model.messageIsError ? LuskoTheme.bad : LuskoTheme.muted).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .help(model.statusLine)
                if closed, !Permissions.shared.fullDiskAccess {
                    LuskoCleanerButton(L10n.shared.s.uninstallerFDAGrant) { Permissions.shared.requestFullDiskAccess() }
                }
                if model.isRunning {
                    LuskoCleanerSpinner(side: 16)
                    LuskoCleanerButton(text.s.stopHere) { model.stop() }
                } else {
                    LuskoCleanerButton(text.s.scanAgain) { model.rescan() }
                }
            }
        }
        .onChange(of: model.selection) { _, picked in if picked != nil { model.clearMessage() } }
    }

    /// What the scan is doing, or what its total does not hold. A complete one has nothing to add.
    private func line(closed: Bool) -> String {
        if let message = model.message { return message }
        if model.isRunning { return text.s.lookingNow }
        if model.error != nil || model.result?.truncated ?? true { return model.statusLine }
        return closed ? text.a.notCounted : ""
    }

    private func name(_ mode: LuskoDUViewMode) -> String {
        switch mode {
        case .ring: return text.a.ring
        case .treemap: return text.a.map
        case .columns: return text.a.columns
        }
    }

    /// Where in the disk this is, and the way back.
    private var way: some View {
        let parts = model.drill.split(separator: "/").map(String.init)
        return HStack(spacing: 2) {
            step("chevron.left", LuskoDiskUsageStrings.back, model.history.canBack) { model.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            step("chevron.right", LuskoDiskUsageStrings.forward, model.history.canForward) { model.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    LuskoCleanerLink(text.a.places, size: 13) { model.close() }
                    crumb(place, last: parts.isEmpty) { model.drillInto("") }
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        crumb(part, last: index == parts.count - 1) { model.drillInto(parts.prefix(index + 1).joined(separator: "/")) }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
        }
        .frame(height: 34)
    }

    private func step(_ symbol: String, _ label: String, _ can: Bool, action: @escaping () -> Void) -> some View {
        LuskoCleanerRound(symbol: symbol, label: label, action: action).disabled(!can).opacity(can ? 1 : 0.35)
    }

    @ViewBuilder
    private func crumb(_ name: String, last: Bool, action: @escaping () -> Void) -> some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(LuskoTheme.muted).accessibilityHidden(true)
        if last {
            Text(verbatim: name).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoTheme.ink)
        } else {
            LuskoCleanerLink(name, size: 13, action: action)
        }
    }
}

private extension View {
    /// Fills its place on a card, with nothing standing over the card's corners.
    func cleanerFramed() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.cardRadius, style: .continuous))
            .cleanerCard()
    }
}
