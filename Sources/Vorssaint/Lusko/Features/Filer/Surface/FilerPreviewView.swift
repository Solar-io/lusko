// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Preview (docs/lusko/filer-design/Preview.dc.html; docs/lusko/WPN-FILER-REBUILD.md §0.5). APP-ONLY. It draws `FilerPreviewModel`. Every file's input and output before
// anything happens: where it is, where it would go, why. Ticks and hand edits are stored with the run. NOTHING ON THIS PAGE MOVES A FILE: Apply hands the ticked rows to the
// service through the model, and a text scan keeps this page free of anything that could.

import SwiftUI

struct FilerPreviewView: View {
    @ObservedObject var preview: FilerPreviewModel
    @ObservedObject var service: FilerService
    @State private var paneOpen = false

    var body: some View {
        GeometryReader { proxy in
            let overlay = FilerWindowRules.previewPaneIsOverlay(windowWidth: proxy.size.width + FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
            VStack(spacing: 0) {
                header(overlay: overlay)
                Rectangle().fill(FilerTheme.hair).frame(height: 1)
                if preview.stale, !preview.isRunning { staleBanner }
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        FilerPreviewMiddle(preview: preview)
                        FilerPreviewFoot(preview: preview)
                        FilerStatusLine(service: service, override: preview.isRunning ? "Preview is running. Nothing moves." : nil)
                    }
                    .frame(maxWidth: .infinity)
                    if !overlay {
                        FilerPreviewSide(preview: preview)
                            .frame(width: 300)
                            .background(FilerTheme.pane)
                            .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if overlay, paneOpen {
                    FilerPreviewSide(preview: preview)
                        .frame(width: 300)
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
        .sheet(isPresented: $preview.confirming) { FilerPreviewConfirm(preview: preview) }
    }

    private func header(overlay: Bool) -> some View {
        HStack(spacing: 8) {
            Text(FilerPage.preview.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            Text(preview.sourceWords)
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t2)
                .lineLimit(2)
                .truncationMode(.tail)
                .accessibilityIdentifier(FilerIdentifiers.subtitle)
            Spacer(minLength: 8)
            if !preview.folders.isEmpty {
                FilerMenuChip(text: preview.folder.map { FilerFolderPolicy.displayName(for: $0.path) } ?? "Choose a folder", identifier: FilerIdentifiers.previewFolder, label: "Folder") {
                    ForEach(preview.folders) { folder in
                        Button(FilerFolderPolicy.displayName(for: folder.path)) { preview.open(folderID: folder.id, ask: false) }
                    }
                }
                .frame(width: 132)
                .disabled(preview.isRunning)
            }
            if preview.folderID != nil, !preview.listed.isEmpty {
                FilerSegmented(items: [.init(value: FilerRunScope.sample, label: FilerPreviewLook.sampleLabel(preview.sampleSize), enabled: !preview.isRunning, identifier: FilerIdentifiers.previewScope(FilerRunScope.sample.rawValue)),
                                       .init(value: FilerRunScope.all, label: FilerPreviewLook.allLabel(preview.listed.count), enabled: !preview.isRunning, identifier: FilerIdentifiers.previewScope(FilerRunScope.all.rawValue))],
                               selected: preview.scope, label: "How much of the folder", pad: 9) { preview.scope = $0 }
            }
            if preview.runs.count > 1 { runsMenu }
            if overlay {
                Button { paneOpen.toggle() } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .foregroundStyle(paneOpen ? FilerTheme.acct : FilerTheme.t1)
                        .frame(width: 30, height: 28)
                        .background(Capsule().fill(paneOpen ? FilerTheme.sel : FilerTheme.ctl))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Show or hide the tree and notes")
                .accessibilityLabel("Show or hide the tree and notes")
                .accessibilityIdentifier(FilerIdentifiers.previewPane)
            }
            if preview.isRunning {
                Button("Stop") { preview.stop() }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(".", modifiers: .command)
                    .accessibilityIdentifier(FilerIdentifiers.previewStop)
            } else if preview.source != .nothing {
                // Continue is the way on from a stopped run, so Run Again steps back beside it.
                Button(runWords) { preview.runPressed() }
                    .buttonStyle(FilerPillButtonStyle(prominent: preview.stopped == nil))
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Reads what it must and plans the result. Nothing moves.")
                    .accessibilityIdentifier(FilerIdentifiers.previewRun)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    private var runWords: String {
        if case .workbench = preview.source { return "Back to Workbench" }
        return preview.run == nil ? "Run" : "Run Again"
    }

    private var runsMenu: some View {
        Menu {
            ForEach(preview.runs, id: \.id) { run in
                Button(FilerBenchWords.runLine(run)) { preview.show(run.id) }
            }
        } label: {
            Text(preview.run.map { "Run \($0.id)" } ?? "Runs").font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(FilerPillButtonStyle())
        .fixedSize()
        .disabled(preview.isRunning)
        .accessibilityLabel("Kept runs")
        .accessibilityIdentifier(FilerIdentifiers.previewRuns)
    }

    /// The plan on screen is not what a run now would make. Said once, at the top, with the way out.
    private var staleBanner: some View {
        let bench: Bool = { if case .workbench = preview.source { return true }; return false }()
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(FilerTheme.warn).accessibilityHidden(true)
            Text(bench ? FilerPreviewLook.staleBench : FilerPreviewLook.stale)
                .font(.system(size: 12.5))
                .foregroundStyle(FilerTheme.t1)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(FilerIdentifiers.previewStale)
            Spacer(minLength: 8)
            Button(bench ? "Back to Workbench" : "Run Again") { preview.runPressed() }
                .buttonStyle(FilerPillButtonStyle(small: true))
                .accessibilityIdentifier(FilerIdentifiers.previewStaleRun)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(FilerTheme.warnbg)
        .overlay(alignment: .bottom) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }
}

// MARK: - the middle

private struct FilerPreviewMiddle: View {
    @ObservedObject var preview: FilerPreviewModel

    var body: some View {
        VStack(spacing: 0) {
            band
            if let notice = preview.notice {
                FilerInlineNotice(text: notice, identifier: FilerIdentifiers.previewNotice)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            if !preview.rows.isEmpty {
                if finished { filterBar }
                Rectangle().fill(FilerTheme.hair).frame(height: 1)
                FilerPreviewList(preview: preview)
            } else if preview.isRunning || preview.run != nil {
                Spacer(minLength: 0)
            } else {
                Text(emptyWords)
                    .font(.system(size: 13))
                    .foregroundStyle(FilerTheme.t2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier(FilerPage.preview.emptyID)
            }
        }
    }

    private var emptyWords: String {
        if let problem = preview.problem { return problem }
        if preview.source == .nothing { return FilerPreviewLook.empty }
        return "Press Run to read a sample and plan where each file would go."
    }

    private var finished: Bool { !preview.isRunning && preview.run?.state == "done" }

    @ViewBuilder private var band: some View {
        if preview.isRunning {
            FilerPreviewProgress(preview: preview)
        } else if let run = preview.run, run.state != "done" {
            FilerStoppedBand(run: run, stopped: preview.stopped, headlineID: FilerIdentifiers.previewHeadline, noticeID: FilerIdentifiers.previewNotice, continueID: "filer.preview.continue") { preview.continuePressed() }
        } else if !preview.rows.isEmpty, let run = preview.run {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(FilerBenchLook.headline(preview.rows))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityIdentifier(FilerIdentifiers.previewHeadline)
                    Spacer(minLength: 0)
                    Text(FilerBenchWords.stats(run)).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).fixedSize()
                }
                if let coverage = FilerPreviewLook.coverage(run: run, listed: preview.listed.count) {
                    Text(coverage).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).accessibilityIdentifier(FilerIdentifiers.previewCoverage)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var folderWords: String {
        guard let folder = preview.filter.folder else { return "All folders" }
        return folder.isEmpty ? "Top of the output" : folder
    }

    private var filterBar: some View {
        let shown = preview.shownRows.filter(\.isPlaced)
        let allTicked = !shown.isEmpty && shown.allSatisfy(\.ticked)
        return HStack(spacing: 8) {
            FilerCheckbox(on: allTicked, label: "Tick every file shown", identifier: FilerIdentifiers.previewTickAll) { preview.setAllShown(on: !allTicked) }
                .padding(.leading, 2)
            FilerMenuChip(text: folderWords, identifier: FilerIdentifiers.previewFilterFolder, label: "Show one folder") {
                Button("All Folders") { preview.filter.folder = nil }
                Divider()
                ForEach(FilerPreviewFilter.folders(preview.rows), id: \.folder) { item in
                    Button("\(item.folder.isEmpty ? "Top of the output" : item.folder) (\(item.files))") { preview.filter.folder = item.folder }
                }
            }
            .frame(maxWidth: 170)
            FilerSegmented(items: FilerPreviewFilter.choices(preview.rows).map {
                .init(value: $0.id, label: $0.id == FilerPreviewFilter.everything ? $0.label : "\($0.label) \($0.count)", identifier: FilerIdentifiers.previewFilter($0.id))
            }, selected: preview.filter.action, label: "Which files", pad: 8) { preview.filter.action = $0 }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}

/// Live progress, the way Workbench says it.
private struct FilerPreviewProgress: View {
    @ObservedObject var preview: FilerPreviewModel

    private var line: String {
        switch preview.phase {
        case .idle: return ""
        case .listing: return "Listing the files"
        case .reading(let done, let total): return "Reading \(done.formatted()) of \(FilerBenchLook.plural(total, "file"))"
        case .organizing: return "Organizing \(FilerBenchLook.plural(preview.rows.count, "file"))"
        }
    }

    private var fraction: Double? {
        if case .reading(let done, let total) = preview.phase, total > 0 { return Double(done) / Double(total) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(line).font(.system(size: 13, weight: .semibold)).lineLimit(1).accessibilityIdentifier(FilerIdentifiers.previewProgress)
                Spacer(minLength: 0)
                if let started = preview.startedAt {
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

// MARK: - the rows

private struct FilerPreviewList: View {
    @ObservedObject var preview: FilerPreviewModel

    var body: some View {
        let rows = preview.shownRows
        if rows.isEmpty {
            Text("No file matches. Show all folders to see the rest.")
                .font(.system(size: 13))
                .foregroundStyle(FilerTheme.t2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { proxy in
                let inputWidth = min(max(proxy.size.width * 0.36, 150), 320)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            VStack(spacing: 0) {
                                FilerPreviewRow(row: row, inputWidth: inputWidth, open: preview.expandedID == row.id, running: preview.isRunning,
                                                tick: { preview.setTicked(row.id, on: !row.ticked) }, expand: { preview.toggleExpanded(row.id) })
                                    .equatable()
                                if preview.expandedID == row.id { FilerPreviewDetail(row: row, preview: preview) }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier(FilerIdentifiers.previewList)
            }
        }
    }
}

/// One file: a tick, where it is now, where it would go, and the reason beneath. A row is an equatable value, so a tick redraws one line.
private struct FilerPreviewRow: View, Equatable {
    let row: FilerBenchRow
    let inputWidth: CGFloat
    let open: Bool
    let running: Bool
    let tick: () -> Void
    let expand: () -> Void
    @State private var hovering = false

    static func == (a: FilerPreviewRow, b: FilerPreviewRow) -> Bool { a.row == b.row && a.inputWidth == b.inputWidth && a.open == b.open && a.running == b.running }

    private var fromWords: String { row.fromFolder.isEmpty ? "Top of the folder" : row.fromFolder }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            FilerCheckbox(on: row.ticked && row.isPlaced && !row.moved, label: "Include \(row.name)", identifier: FilerIdentifiers.previewRowBox(row.id), action: tick)
                .disabled(!row.isPlaced || row.moved)
                .opacity(row.isPlaced && !row.moved ? 1 : 0.35)
                .padding(.top, 2)
            Button(action: expand) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                            Text(fromWords).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.head)
                        }
                        .frame(width: inputWidth, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium)).foregroundStyle(FilerTheme.t3).padding(.top, 3).accessibilityHidden(true)
                        target.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).padding(.top, 4).accessibilityHidden(true)
                    }
                    if row.planned, !row.why.isEmpty || hasTags {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.why).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 0)
                            tags
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibleWords)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityIdentifier(FilerIdentifiers.previewRow(row.id))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(open ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
        .onHover { hovering = $0 }
    }

    private var accessibleWords: String {
        if row.isPlaced { return "\(row.name) goes to \(row.folder.isEmpty ? "the top" : row.folder) as \(row.newName). \(row.why)" }
        return row.planned ? "\(row.name) waits. \(row.waitWords)" : "\(row.name). \(row.readWords)"
    }

    private var hasTags: Bool { row.waits || row.handEdited || row.moved || (row.isPlaced && row.newFolder) || !row.extras.isEmpty }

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

    private var tags: some View {
        HStack(spacing: 4) {
            if row.waits { FilerStatusTag(text: "WAITS", tone: .warn) }
            if row.moved { FilerStatusTag(text: "APPLIED") }
            if row.isPlaced, row.newFolder { FilerStatusTag(text: "NEW FOLDER") }
            if row.handEdited { FilerStatusTag(text: "EDITED", tone: .accent) }
            ForEach(row.extras, id: \.kind) { extra in FilerStatusTag(text: extra.tag, tone: .accent).help(extra.line) }
        }
    }
}

/// What Filer read, why, and the place to change it. A hand edit goes through the same check as a reply, and a refusal stands here.
private struct FilerPreviewDetail: View {
    let row: FilerBenchRow
    @ObservedObject var preview: FilerPreviewModel
    @State private var name = ""
    @State private var folder = ""
    @State private var place = ""

    private var changed: Bool { name != (row.isPlaced ? row.newName : row.name) || folder != row.folder || place != startPlace }
    private var startPlace: String { row.place.isEmpty ? (preview.placeChoices.first?.key ?? "") : row.place }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !row.summary.isEmpty { fact("Filer read", row.summary) }
            if !row.why.isEmpty { fact("Why", row.why) }
            if !row.date.isEmpty { fact("Best date", row.date) }
            ForEach(row.extras, id: \.kind) { extra in fact(String(extra.tag.prefix(1)) + extra.tag.dropFirst().lowercased(), extra.line) }
            if !preview.isRunning, preview.run?.state == "done" {
                VStack(alignment: .leading, spacing: 6) {
                    field("Name", text: $name, identifier: FilerIdentifiers.previewEditName(row.id))
                    field("Folder", text: $folder, identifier: FilerIdentifiers.previewEditFolder(row.id))
                    if preview.placeChoices.count > 1 {
                        HStack(spacing: 8) {
                            label("Place")
                            FilerMenuChip(text: preview.placeChoices.first { $0.key == place }?.label ?? place, identifier: FilerIdentifiers.previewEditPlace(row.id), label: "Place") {
                                ForEach(preview.placeChoices, id: \.key) { choice in
                                    Button(choice.label) { place = choice.key }
                                }
                            }
                            .frame(maxWidth: 240)
                        }
                    }
                    HStack(spacing: 8) {
                        if let problem = preview.editProblems[row.id] { FilerInlineNotice(text: problem, identifier: FilerIdentifiers.previewEditProblem(row.id)) }
                        Spacer(minLength: 0)
                        Button("Save Change") { preview.edit(row.id, place: place, folder: folder, name: name) }
                            .buttonStyle(FilerPillButtonStyle(small: true))
                            .disabled(!changed)
                            .accessibilityIdentifier(FilerIdentifiers.previewEditSave(row.id))
                    }
                }
            }
        }
        .padding(.leading, 30)
        .padding(.trailing, 10)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
        .onChange(of: row) { _, _ in load() }
    }

    private func load() {
        name = row.isPlaced ? row.newName : row.name
        folder = row.folder
        place = startPlace
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).frame(width: 52, alignment: .leading)
    }

    private func fact(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).frame(width: 64, alignment: .leading)
            Text(text).font(.system(size: 12.5)).filerLines(17, size: 12.5).foregroundStyle(FilerTheme.t1).lineLimit(8).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ title: String, text: Binding<String>, identifier: String) -> some View {
        HStack(spacing: 8) {
            label(title)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
                .onSubmit { if changed { preview.edit(row.id, place: place, folder: folder, name: name) } }
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - the foot

/// Apply: moves or copies the ticked rows, to exactly the folders shown. The page asks its model, which hands the rows to the service; nothing here touches a file.
private struct FilerPreviewFoot: View {
    @ObservedObject var preview: FilerPreviewModel

    private var allOffered: Bool { preview.folderID != nil && preview.run?.scope == FilerRunScope.sample.rawValue && preview.listed.count > (Int(preview.run?.fileCount ?? "") ?? 0) }

    var body: some View {
        if preview.run?.state == "done", !preview.isRunning {
            HStack(spacing: 10) {
                Text(preview.applyNote ?? (preview.stale ? FilerPreviewLook.applyStale : FilerPreviewLook.applyNote))
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    .lineLimit(2)
                    .accessibilityIdentifier(FilerIdentifiers.previewApplyNote)
                Spacer(minLength: 0)
                if allOffered {
                    Button(FilerPreviewLook.previewAll(preview.listed.count)) { preview.previewAll() }
                        .buttonStyle(FilerPillButtonStyle())
                        .accessibilityIdentifier(FilerIdentifiers.previewAll)
                }
                Button(preview.applying ? "Applying…" : FilerPreviewLook.apply(preview.tickedCount)) { preview.applyPressed() }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .disabled(!preview.canApply)
                    .help(preview.stale ? FilerPreviewLook.applyStale : FilerPreviewLook.applyNote)
                    .accessibilityIdentifier(FilerIdentifiers.previewApply)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
        }
    }
}

// MARK: - the side

private struct FilerPreviewSide: View {
    @ObservedObject var preview: FilerPreviewModel

    private func words(_ side: FilerPreviewModel.Side) -> String {
        if side == .tree { return "Tree" }
        return preview.attentionCount > 0 ? "Notes (\(preview.attentionCount))" : "Notes"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                FilerSegmented(items: FilerPreviewModel.Side.allCases.map { .init(value: $0, label: words($0), identifier: FilerIdentifiers.previewSide($0.rawValue)) }, selected: preview.side, label: "Tree or notes", pad: 11) { preview.side = $0 }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            Rectangle().fill(FilerTheme.hair).frame(height: 1)
            Group {
                if preview.run?.state != "done" {
                    Text(preview.isRunning ? "The plan appears here when the run ends." : "No plan yet.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(FilerTheme.t2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if preview.side == .tree {
                    FilerTreePane(rows: preview.rows, outputName: preview.outputName, placeNames: Dictionary(preview.placeChoices.map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first }),
                                  selectedID: preview.expandedID, namesOnly: true, folded: $preview.foldedFolders) { preview.toggleExpanded($0) }
                } else {
                    FilerNotesPane(notes: preview.run?.notes ?? FilerPlanNotes(), mapping: preview.mappingText)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tree and notes")
        .accessibilityIdentifier(FilerIdentifiers.previewPane + ".content")
    }
}

// MARK: - the sheet

/// "Count and provider first": what goes, to whom, and about what it costs, before anything is sent.
private struct FilerPreviewConfirm: View {
    @ObservedObject var preview: FilerPreviewModel

    private var title: String {
        if let id = preview.continuing { return "Continue run \(id)?" }
        return preview.scope == .sample ? "Run this sample?" : "Run every file?"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(preview.estimate.line).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(FilerIdentifiers.previewEstimate)
            VStack(alignment: .leading, spacing: 5) {
                line("Provider: \(preview.confirmProvider).")
                line(preview.confirmPictures)
                line(preview.confirmWeb)
                line("Nothing moves. You see every file's new place here first.")
            }
            HStack {
                Spacer()
                Button("Cancel") { preview.confirming = false }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(FilerIdentifiers.previewConfirmCancel)
                Button(preview.continuing == nil ? "Run" : "Continue") { preview.confirmRun() }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(FilerIdentifiers.previewConfirmRun)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 440)
        .background(FilerTheme.win)
        .accessibilityIdentifier(FilerIdentifiers.previewConfirm)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
    }
}
