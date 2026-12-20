// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Workbench (docs/lusko/WPN-FILER-REBUILD.md §0.8). APP-ONLY. It draws `FilerWorkbenchModel`. NOTHING ON THIS PAGE MOVES A FILE: no type here holds a mover, and
// a text scan with a mutation keeps it so (`LuskoFilerWorkbenchTests.testWorkbenchHoldsNoMover`).
//
// Three panes. Left, the setup: files, output, prompt, models and every budget. Middle, the run: what happened in a sentence, then Files, Tree, Notes or
// Compare. Right, one file or the whole run: Record, Request, Reply and Cost. The loop this page exists for is read, edit, run, see what changed, so
// the prompt is one sheet away, a rerun that only reorganizes does not stop to ask, and every row says how it differs from the last run.

import AppKit
import SwiftUI

struct FilerWorkbenchView: View {
    @ObservedObject var bench: FilerWorkbenchModel
    @ObservedObject var service: FilerService
    @State private var setupHidden = false
    @State private var detailOpen = false
    @State private var editingPrompt = false
    @State private var savingTemplate = false
    @State private var savingVersion = false
    @State private var confirmingClear = false

    var body: some View {
        GeometryReader { proxy in
            let overlay = FilerWindowRules.benchDetailIsOverlay(windowWidth: proxy.size.width + FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
            VStack(spacing: 0) {
                header(overlay: overlay)
                Rectangle().fill(FilerTheme.hair).frame(height: 1)
                HStack(spacing: 0) {
                    if !setupHidden {
                        FilerBenchSetupPane(bench: bench, service: service, editingPrompt: $editingPrompt)
                            .frame(width: 256)
                            .background(FilerTheme.pane)
                            .overlay(alignment: .trailing) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                    }
                    VStack(spacing: 0) {
                        FilerBenchMiddle(bench: bench) { detailOpen = true }
                        FilerStatusLine(service: service, override: bench.isRunning ? "Workbench is running. Nothing moves." : nil)
                    }
                    .frame(maxWidth: .infinity)
                    if !overlay {
                        FilerBenchDetailPane(bench: bench)
                            .frame(width: 340)
                            .background(FilerTheme.pane)
                            .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if overlay, detailOpen {
                    FilerBenchDetailPane(bench: bench)
                        .frame(width: 340)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FilerTheme.pane))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
                        .padding(.top, 58)
                        .padding(.trailing, 10)
                        .padding(.bottom, 10)
                }
            }
        }
        .onAppear { bench.reloadVersions() }
        .sheet(isPresented: $bench.confirming) { FilerBenchConfirm(bench: bench, service: service) }
        .sheet(isPresented: $editingPrompt) { FilerBenchPromptSheet(bench: bench) }
        .sheet(isPresented: $savingTemplate) { FilerBenchSaveSheet(bench: bench, kind: .template) }
        .sheet(isPresented: $savingVersion) { FilerBenchSaveSheet(bench: bench, kind: .version) }
        .confirmationDialog("Clear test runs?", isPresented: $confirmingClear) {
            Button("Clear Test Runs", role: .destructive) { bench.clearRuns() }
        } message: {
            Text("Removes every kept request, reply and picture, and what was read from files outside your watched folders. Those files are read again next time. Your prompts stay.")
        }
    }

    private func header(overlay: Bool) -> some View {
        HStack(spacing: 8) {
            Text(FilerPage.workbench.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            Text("Nothing moves here.")
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t2)
                .lineLimit(1)
                .accessibilityIdentifier(FilerIdentifiers.subtitle)
            iconButton("sidebar.left", label: "Show or hide the setup", on: !setupHidden, identifier: "filer.bench.setupToggle") { setupHidden.toggle() }
            Spacer(minLength: 0)
            runsMenu
            saveMenu
            Button("Open in Preview") { if let run = bench.run { service.openInPreview(run: run.id) } }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(bench.isRunning || bench.run?.state != "done")
                .help("See this run's rows in Preview, with ticks and edits.")
                .accessibilityIdentifier(FilerIdentifiers.benchOpenPreview)
            if overlay {
                iconButton("sidebar.right", label: FilerStrings.showHideDetails, on: detailOpen, identifier: "filer.bench.detailToggle") { detailOpen.toggle() }
            }
            runButton
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    @ViewBuilder private var runButton: some View {
        if bench.isRunning {
            Button("Stop") { bench.stop() }
                .buttonStyle(FilerPillButtonStyle())
                .keyboardShortcut(".", modifiers: .command)
                .accessibilityIdentifier(FilerIdentifiers.benchStop)
        } else {
            // Continue is the way on from a stopped run, so Run Again steps back beside it.
            Button(bench.run == nil ? "Run" : "Run Again") { bench.runPressed() }
                .buttonStyle(FilerPillButtonStyle(prominent: bench.stopped == nil))
                .keyboardShortcut("r", modifiers: .command)
                .help("Reads what it must and plans the result. Nothing moves.")
                .accessibilityIdentifier(FilerIdentifiers.benchRun)
        }
    }

    private func iconButton(_ symbol: String, label: String, on: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(on ? FilerTheme.acct : FilerTheme.t1)
                .frame(width: 30, height: 28)
                .background(Capsule().fill(on ? FilerTheme.sel : FilerTheme.ctl))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "Open" : "Closed")
        .accessibilityIdentifier(identifier)
    }

    private var runsMenu: some View {
        Menu {
            ForEach(bench.runs, id: \.id) { run in
                Button(FilerBenchWords.runLine(run)) { bench.show(run.id) }
            }
            if !bench.runs.isEmpty { Divider() }
            Button("Use This Run’s Setup") { if let id = bench.run?.id { bench.useSetup(of: id) } }.disabled(bench.run == nil)
            Divider()
            Button("Clear Test Runs…") { confirmingClear = true }.disabled(bench.runs.isEmpty)
        } label: {
            Text(bench.run.map { "Run \($0.id)" } ?? "Runs").font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(FilerPillButtonStyle())
        .fixedSize()
        .disabled(bench.isRunning)
        .help("The last \(FilerWorkbench.keptRuns) runs are kept, with their exact requests and replies.")
        .accessibilityLabel("Kept runs")
        .accessibilityIdentifier(FilerIdentifiers.benchRuns)
    }

    private var saveMenu: some View {
        Menu("Save") {
            Button("Save as Template…") { savingTemplate = true }
            Button("Save Prompt as a Version…") { savingVersion = true }.disabled(!bench.promptIsEdited)
        }
        .menuStyle(.button)
        .buttonStyle(FilerPillButtonStyle())
        .fixedSize()
        .accessibilityLabel("Save")
        .accessibilityIdentifier(FilerIdentifiers.benchSave)
    }
}

enum FilerBenchWords {
    private static let time: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .short
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format
    }()

    static func runLine(_ run: FilerPlanRunInfo) -> String {
        var parts = ["Run \(run.id)", time.string(from: Date(timeIntervalSince1970: run.createdAt)), FilerBenchLook.plural(Int(run.fileCount) ?? 0, "file")]
        if let n = run.promptN { parts.append("version \(n)") } else { parts.append("edited prompt") }
        if !run.model.isEmpty { parts.append(run.model) }
        if run.state != "done" { parts.append(run.state) }
        return parts.joined(separator: " · ")
    }

    static func stats(_ run: FilerPlanRunInfo) -> String {
        "\(FilerBenchLook.duration(run.elapsed)) · \(run.tokensIn.formatted()) in · \(run.tokensOut.formatted()) out"
    }
}

// MARK: - the middle

private struct FilerBenchMiddle: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let opened: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            band
            if let notice = bench.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.benchNotice)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            if !bench.rows.isEmpty {
                viewBar
                Rectangle().fill(FilerTheme.hair).frame(height: 1)
                content
            } else if bench.isRunning || bench.run != nil {
                Spacer(minLength: 0)
            } else {
                Text(bench.blocked == nil ? "Press Run to read these files and plan the result." : "Choose a folder and an output, then Run.")
                    .font(.system(size: 13))
                    .foregroundStyle(FilerTheme.t2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier(FilerPage.workbench.emptyID)
            }
        }
    }

    @ViewBuilder private var band: some View {
        if bench.isRunning {
            FilerBenchProgress(bench: bench)
        } else if let run = bench.run, run.state != "done" {
            FilerStoppedBand(run: run, stopped: bench.stopped, headlineID: FilerIdentifiers.benchHeadline, noticeID: FilerIdentifiers.benchNotice, continueID: "filer.bench.continue") { bench.continuePressed() }
        } else if !bench.rows.isEmpty, let run = bench.run {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(FilerBenchLook.headline(bench.rows))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityIdentifier(FilerIdentifiers.benchHeadline)
                    Spacer(minLength: 0)
                    Text(FilerBenchWords.stats(run)).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).fixedSize()
                }
                if let line = FilerBenchLook.changes(bench.compare) {
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t2)
                        .lineLimit(1)
                        .accessibilityIdentifier(FilerIdentifiers.benchChanges)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A plan to look at: not while one is being made, and not from a run that ended early.
    private var finished: Bool { !bench.isRunning && bench.run?.state == "done" }

    private func label(_ view: FilerWorkbenchModel.Middle) -> String {
        switch view {
        case .notes where bench.attentionCount > 0: return "Notes (\(bench.attentionCount))"
        default: return view.label
        }
    }

    private var viewBar: some View {
        HStack(spacing: 10) {
            FilerSegmented(items: FilerWorkbenchModel.Middle.allCases.map {
                .init(value: $0, label: label($0), enabled: $0 == .files || finished, identifier: FilerIdentifiers.benchView($0.rawValue))
            }, selected: bench.middle, label: "What to show", pad: 10) { bench.middle = $0 }
            Spacer(minLength: 0)
            if bench.middle == .files, finished {
                FilerSegmented(items: FilerBenchFilter.allCases.map { .init(value: $0, label: $0.label, enabled: $0 != .changed || bench.compare != nil, identifier: "filer.bench.filter.\($0.rawValue)") },
                               selected: bench.filter, label: "Which files", pad: 9) { bench.filter = $0 }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var content: some View {
        switch bench.middle {
        case .files: FilerBenchFiles(bench: bench, opened: opened)
        case .tree:
            FilerTreePane(rows: bench.rows, outputName: bench.setup.outputName, selectedID: bench.selectedID, folded: $bench.foldedFolders) { id in
                bench.select(id)
                opened()
            }
        case .notes: FilerNotesPane(notes: bench.run?.notes ?? FilerPlanNotes(), mapping: bench.mappingText)
        case .compare: FilerBenchCompare(bench: bench, opened: opened)
        }
    }
}

/// Live progress: what is happening, how far, how long. The clock ticks only while a run does.
private struct FilerBenchProgress: View {
    @ObservedObject var bench: FilerWorkbenchModel

    private var line: String {
        switch bench.phase {
        case .idle: return ""
        case .listing: return "Listing the files"
        case .reading(let done, let total): return "Reading \(done.formatted()) of \(FilerBenchLook.plural(total, "file"))"
        case .organizing: return "Organizing \(FilerBenchLook.plural(bench.rows.count, "file")) with \(bench.setup.organizeModel)"
        }
    }

    private var fraction: Double? {
        if case .reading(let done, let total) = bench.phase, total > 0 { return Double(done) / Double(total) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1).accessibilityIdentifier(FilerIdentifiers.benchProgress)
                Spacer(minLength: 0)
                if let started = bench.startedAt {
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        Text(FilerBenchLook.duration(context.date.timeIntervalSince(started))).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
                    }
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(FilerTheme.ctl)
                    if let fraction {
                        Capsule().fill(FilerTheme.acc).frame(width: max(4, proxy.size.width * fraction)).animation(.easeOut(duration: 0.2), value: fraction)
                    } else {
                        Capsule().fill(FilerTheme.acc.opacity(0.45))
                    }
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - files

private struct FilerBenchFiles: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let opened: () -> Void

    var body: some View {
        let rows = bench.shownRows
        Group {
            if rows.isEmpty {
                Text(bench.filter == .waiting ? "No file is waiting." : "No file changed.")
                    .font(.system(size: 13))
                    .foregroundStyle(FilerTheme.t2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    // Where it is now takes a share of the width; where it would go gets the rest, because that is what is being read.
                    let inputWidth = min(max(proxy.size.width * 0.34, 150), 300)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                FilerBenchRowView(row: row, inputWidth: inputWidth, selected: row.id == bench.selectedID, running: bench.isRunning) {
                                    bench.select(row.id == bench.selectedID ? nil : row.id)
                                    if bench.selectedID != nil { opened() }
                                }
                                .equatable()
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                    }
                    .focusable(interactions: .edit)
                    .focusEffectDisabled()
                    .onMoveCommand { direction in
                        if direction == .up { bench.selectNeighbour(-1) }
                        if direction == .down { bench.selectNeighbour(1) }
                    }
                    .accessibilityIdentifier(FilerIdentifiers.benchList)
                }
            }
        }
    }
}

/// One file: where it is now on the left, where it would go on the right, the reason beneath. A row is an equatable value, so a finished read redraws one line.
private struct FilerBenchRowView: View, Equatable {
    let row: FilerBenchRow
    let inputWidth: CGFloat
    let selected: Bool
    let running: Bool
    let action: () -> Void
    @State private var hovering = false

    static func == (a: FilerBenchRowView, b: FilerBenchRowView) -> Bool { a.row == b.row && a.inputWidth == b.inputWidth && a.selected == b.selected && a.running == b.running }

    private var fromWords: String { row.fromFolder.isEmpty ? "Top of the folder" : row.fromFolder }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                        Text(fromWords).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.head)
                    }
                    .frame(width: inputWidth, alignment: .leading)
                    Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium)).foregroundStyle(FilerTheme.t3).padding(.top, 3).accessibilityHidden(true)
                    target.frame(maxWidth: .infinity, alignment: .leading)
                }
                if row.planned, !row.why.isEmpty || row.waits || !row.changes.isEmpty || !row.extras.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.why).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        tags
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleWords)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(FilerIdentifiers.benchRow(row.id))
    }

    private var accessibleWords: String {
        if row.isPlaced { return "\(row.name) goes to \(row.folder.isEmpty ? "the top" : row.folder) as \(row.newName). \(row.why)" }
        return row.planned ? "\(row.name) waits. \(row.waitWords)" : "\(row.name). \(row.readWords)"
    }

    @ViewBuilder private var target: some View {
        if row.isPlaced {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.newName).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                Text(row.folder.isEmpty ? "Top of the output" : row.folder).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.head)
            }
        } else if row.planned {
            Text(row.waitWords).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        } else {
            Text(row.read == .queued && !running ? "Not read" : row.readWords).font(.system(size: 12)).foregroundStyle(running ? FilerTheme.t3 : FilerTheme.t2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var tags: some View {
        HStack(spacing: 4) {
            if row.waits { FilerStatusTag(text: "WAITS", tone: .warn) }
            ForEach([FilerRunChange.added, .moved, .renamed, .reason].filter { row.changes.contains($0) }, id: \.self) { change in
                FilerStatusTag(text: change.tag, tone: .accent)
            }
            ForEach(row.extras, id: \.kind) { extra in FilerStatusTag(text: extra.tag, tone: .accent).help(extra.line) }
        }
    }
}

// MARK: - compare

private struct FilerBenchCompare: View {
    @ObservedObject var bench: FilerWorkbenchModel
    let opened: () -> Void

    var body: some View {
        if let compare = bench.compare {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text("Run \(compare.after) against").font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                        FilerMenuChip(text: "Run \(compare.before)", identifier: "filer.bench.compareTo", label: "Compare with") {
                            ForEach(bench.runs.filter { $0.id != compare.after && $0.state == "done" }, id: \.id) { run in
                                Button(FilerBenchWords.runLine(run)) { bench.setCompare(to: run.id) }
                            }
                        }
                        .frame(width: 96)
                        Spacer(minLength: 0)
                    }
                    numbers(compare)
                    totals(compare)
                    folders(compare)
                    if !compare.items.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            FilerInspectorLabel("Files that differ").padding(.bottom, 3)
                            ForEach(compare.items) { item in
                                Button {
                                    bench.select(item.fileID)
                                    opened()
                                } label: {
                                    FilerBenchCompareRow(item: item, selected: item.fileID == bench.selectedID)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        } else {
            Text("Run again to compare with this run.")
                .font(.system(size: 13))
                .foregroundStyle(FilerTheme.t2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func numbers(_ compare: FilerRunCompare) -> some View {
        let items: [(String, Int)] = [("Moved", compare.moved), ("Renamed", compare.renamed), ("New reason", compare.reasonChanged), ("Unchanged", compare.unchanged)] + (compare.added > 0 ? [("New files", compare.added)] : []) + (compare.removed > 0 ? [("Left out", compare.removed)] : [])
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.1.formatted()).font(.system(size: 24, weight: .light)).monospacedDigit()
                    Text(item.0).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func totals(_ compare: FilerRunCompare) -> some View {
        HStack(spacing: 18) {
            FilerBenchFact(label: "Tokens in", value: FilerBenchLook.delta(compare.tokensIn.before, compare.tokensIn.after))
            FilerBenchFact(label: "Tokens out", value: FilerBenchLook.delta(compare.tokensOut.before, compare.tokensOut.after))
            FilerBenchFact(label: "Time", value: "\(FilerBenchLook.duration(compare.seconds.after)), was \(FilerBenchLook.duration(compare.seconds.before))")
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func folders(_ compare: FilerRunCompare) -> some View {
        if !compare.newFolders.isEmpty || !compare.missingFolders.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !compare.newFolders.isEmpty { folderLine("New folders", compare.newFolders) }
                if !compare.missingFolders.isEmpty { folderLine("Folders gone", compare.missingFolders) }
            }
        }
    }

    private func folderLine(_ title: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            FilerInspectorLabel(title)
            Text(names.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(FilerTheme.t1).filerLines(17, size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct FilerBenchFact: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 12.5)).monospacedDigit().lineLimit(1)
            Text(label).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
        }
    }
}

private struct FilerBenchCompareRow: View {
    let item: FilerRunCompare.Item
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                ForEach([FilerRunChange.added, .moved, .renamed, .reason].filter { item.changes.contains($0) }, id: \.self) { FilerStatusTag(text: $0.tag, tone: .accent) }
            }
            if !item.before.isEmpty, item.before != item.after {
                Text(item.before).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).strikethrough().lineLimit(1).truncationMode(.head)
            }
            Text(item.after).font(.system(size: 12)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.head)
            if item.changes.contains(.reason) {
                Text(item.whyAfter).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: - sheets

/// "Count and provider first": what goes, to whom, and about what it costs, before anything is sent.
private struct FilerBenchConfirm: View {
    @ObservedObject var bench: FilerWorkbenchModel
    @ObservedObject var service: FilerService

    /// A run being carried on is set up as it was, whatever the pane says now.
    private var setup: FilerWorkbenchSetup { bench.continuing?.setup ?? bench.setup }

    private var providerWords: String {
        guard let provider = service.config.ai.provider(id: setup.providerID) else { return setup.providerID }
        return "\(provider.title) (\(provider.isLocal ? "on this Mac" : "a cloud service"))"
    }

    private var pictureWords: String {
        guard bench.mayUsePictures else { return "Pictures are not sent: this provider has no picture consent. Their text, read on this Mac, is." }
        return setup.sendPictures ? "Pictures, page images and video frames go to the provider." : "Pictures are not sent in this run."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(bench.continuing.map { "Continue run \($0.id)?" } ?? "Run this set?").font(.system(size: 15, weight: .semibold))
            Text(bench.estimate.line).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(FilerIdentifiers.benchEstimate)
            VStack(alignment: .leading, spacing: 5) {
                line("Provider: \(providerWords).")
                line(setup.read.namesOnly ? "Names and dates only: no file is opened, and no file content leaves this Mac." : pictureWords)
                line(setup.read.webTools || setup.organize.webTools ? "Web search and fetch are on." : "Web search and fetch are off.")
                line("Nothing moves. Exact requests and replies are kept for the last \(FilerWorkbench.keptRuns) runs.")
            }
            HStack {
                Spacer()
                Button("Cancel") { bench.confirming = false }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(FilerIdentifiers.benchConfirmCancel)
                Button(bench.continuing == nil ? "Run" : "Continue") { bench.confirmRun() }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(FilerIdentifiers.benchConfirmRun)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 440)
        .background(FilerTheme.win)
        .accessibilityIdentifier(FilerIdentifiers.benchConfirm)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
    }
}

/// Edit and run again without leaving the page. These are the setup's own texts; saving them as a version is a separate choice.
private struct FilerBenchPromptSheet: View {
    @ObservedObject var bench: FilerWorkbenchModel
    @Environment(\.dismiss) private var dismiss
    @State private var stage = FilerPromptEditor.Stage.organizing

    private var binding: Binding<String> {
        stage == .organizing ? Binding(get: { bench.setup.organizing }, set: { bench.setup.organizing = $0 }) : Binding(get: { bench.setup.reading }, set: { bench.setup.reading = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Edit prompt").font(.system(size: 15, weight: .semibold))
                FilerSegmented(items: FilerPromptEditor.Stage.allCases.map { .init(value: $0, label: $0.label, identifier: "\(FilerIdentifiers.promptTabs).\($0.rawValue)") }, selected: stage, label: "Which prompt") { stage = $0 }
                Spacer(minLength: 0)
            }
            Text(stage.note).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
            FilerPromptEditor(text: binding, stage: stage)
            HStack(spacing: 8) {
                Text("Used by the next run. Save it as a version when it is right.").font(.system(size: 12)).foregroundStyle(FilerTheme.t3)
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Done and Run") { dismiss(); DispatchQueue.main.async { bench.runPressed() } }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut("r", modifiers: .command)
                    .accessibilityIdentifier("filer.bench.editAndRun")
            }
        }
        .padding(16)
        .frame(width: 720, height: 520)
        .background(FilerTheme.win)
    }
}

private struct FilerBenchSaveSheet: View {
    enum Kind { case template, version }

    @ObservedObject var bench: FilerWorkbenchModel
    let kind: Kind
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var pin = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(kind == .template ? "Save as template" : "Save prompt as a version").font(.system(size: 15, weight: .semibold))
            Text(kind == .template ? "Keeps the prompt, models, budgets and output. The source is what you point a template at, so it is not saved." : "The prompt as this page has it becomes the next version.")
                .font(.system(size: 12.5))
                .foregroundStyle(FilerTheme.t2)
                .fixedSize(horizontal: false, vertical: true)
            TextField("", text: $text, prompt: Text(kind == .template ? "Template name" : "Note (optional)").foregroundStyle(FilerTheme.t3))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
                .onSubmit(save)
                .accessibilityIdentifier("filer.bench.saveField")
            if kind == .template, bench.setup.promptVersion != nil {
                HStack(spacing: 7) {
                    FilerCheckbox(on: pin, label: "Keep to this prompt version") { pin.toggle() }
                    Text("Keep to version \(bench.setup.promptVersion ?? 0) instead of following the latest").font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2)
                }
            }
            if let problem { FilerInlineNotice(text: problem) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(FilerPillButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(kind == .template && text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("filer.bench.saveConfirm")
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 400)
        .background(FilerTheme.win)
    }

    private func save() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .template:
            guard !words.isEmpty else { return }
            bench.saveTemplate(name: words, pinVersion: pin)
            dismiss()
        case .version:
            if let why = bench.savePromptVersion(note: words) { problem = why } else { dismiss() }
        }
    }
}
