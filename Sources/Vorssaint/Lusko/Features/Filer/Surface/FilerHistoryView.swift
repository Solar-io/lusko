// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// History (docs/lusko/filer-design/History.dc.html; docs/lusko/WPN-FILER-REBUILD.md Slice 5). APP-ONLY. It draws `FilerHistoryModel`. Runs by day on the left; the run on the right, with
// every file's two places the way Preview shows them. A file that cannot be put back says why, in the band and on its row, and offers Show. Undo Run and Redo ask the service, which
// owns the mover: nothing on this page moves a file. The board's per-file Undo is not here: the engine undoes a run at a time.

import SwiftUI

struct FilerHistoryView: View {
    @ObservedObject var history: FilerHistoryModel
    @ObservedObject var service: FilerService

    var body: some View {
        Group {
            if history.isEmpty {
                VStack(spacing: 0) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle().fill(FilerTheme.hair).frame(height: 1)
                    Text(FilerPage.history.emptyDetail)
                        .font(.system(size: 13))
                        .foregroundStyle(FilerTheme.t2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier(FilerPage.history.emptyID)
                    FilerStatusLine(service: service)
                }
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            title.frame(maxWidth: .infinity, alignment: .leading)
                            FilerHistoryList(history: history)
                        }
                        .frame(width: FilerHistoryLook.listWidth(pageWidth: proxy.size.width))
                        FilerHistoryDetail(history: history, service: service)
                            .frame(maxWidth: .infinity)
                            .background(FilerTheme.pane)
                            .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                    }
                }
            }
        }
        .onAppear { history.reload() }
    }

    private var title: some View {
        Text(FilerPage.history.title)
            .font(.system(size: 15, weight: .semibold))
            .accessibilityIdentifier(FilerIdentifiers.title)
            .padding(.horizontal, 14)
            .frame(height: 52)
    }
}

// MARK: - the runs

private struct FilerHistoryList: View {
    @ObservedObject var history: FilerHistoryModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(history.days) { day in
                    Text(day.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FilerTheme.t2)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.runs) { run in
                        FilerHistoryRunRow(run: run, selected: history.selectedID == run.id) { history.select(run.id) }
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .up { history.selectNeighbour(-1) }
            if direction == .down { history.selectNeighbour(1) }
        }
        .accessibilityIdentifier("filer.history.list")
    }
}

private struct FilerHistoryRunRow: View {
    let run: FilerHistoryRun
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(run.title).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(run.time).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).fixedSize()
                }
                HStack(alignment: .center, spacing: 6) {
                    Text(run.listLine).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if run.kind == "automatic" { FilerStatusTag(text: LuskoToolWords.text("AUTO")) }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(run.title), \(run.summary), \(run.time)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filer.history.run.\(run.id)")
    }
}

// MARK: - one run

private struct FilerHistoryDetail: View {
    @ObservedObject var history: FilerHistoryModel
    @ObservedObject var service: FilerService

    var body: some View {
        VStack(spacing: 0) {
            if let run = history.selected {
                header(run)
                Rectangle().fill(FilerTheme.hair).frame(height: 1)
                if let banner = FilerHistoryLook.blockedBanner(lines: history.lines) { blockedBand(banner) }
                if let notice = history.notice {
                    FilerInlineNotice(text: notice, identifier: "filer.history.notice")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }
                FilerHistoryFiles(history: history)
            } else {
                Text(LuskoToolWords.text("Choose a run.")).font(.system(size: 13)).foregroundStyle(FilerTheme.t2).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FilerStatusLine(service: service)
        }
    }

    private func header(_ run: FilerHistoryRun) -> some View {
        let undoable = FilerHistoryLook.canUndo(lines: history.lines)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(run.title).font(.system(size: 15, weight: .semibold)).filerLines(20, size: 15).lineLimit(1).truncationMode(.tail)
                    .accessibilityIdentifier("filer.history.selected")
                Text(run.detail).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if FilerHistoryLook.canRedo(lines: history.lines) {
                Button { history.redo(run.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.uturn.forward").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                        Text(LuskoToolWords.text("Redo"))
                    }
                }
                .buttonStyle(FilerPillButtonStyle())
                .disabled(history.busy)
                .help(LuskoToolWords.text("Moves the files this run put back again, checking each one first."))
                .accessibilityIdentifier("filer.history.redo.\(run.id)")
            }
            Button { history.undo(run.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                    Text(history.busy ? LuskoToolWords.text("Working…") : FilerHistoryLook.undoLabel(lines: history.lines, run: run))
                }
            }
            .buttonStyle(FilerPillButtonStyle())
            .disabled(history.busy || !undoable)
            .help(FilerHistoryLook.undoHelp(isCopy: history.lines.contains { $0.op == "copy" }, hasNotes: history.lines.contains(where: \.isNote)))
            .accessibilityIdentifier("filer.history.undo.\(run.id)")
        }
        .padding(.horizontal, 16)
        .frame(height: 68)
    }

    /// The board's band: how many stay, in one sentence, before the rows that say why.
    private func blockedBand(_ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(FilerTheme.warn).accessibilityHidden(true)
            Text(words).font(.system(size: 12.5)).filerLines(17, size: 12.5).foregroundStyle(FilerTheme.t1).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("filer.history.blockedBanner")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(FilerTheme.warnbg))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}

// MARK: - the files

private struct FilerHistoryFiles: View {
    @ObservedObject var history: FilerHistoryModel
    @State private var foldersOpen = false

    var body: some View {
        GeometryReader { proxy in
            let inputWidth = min(max((proxy.size.width - 150) * 0.42, 120), 290)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(history.lines) { line in
                        FilerHistoryFileRow(line: line, inputWidth: inputWidth) { history.show(line) }
                            .equatable()
                    }
                    if !history.emptyFolders.isEmpty { emptyFolders }
                }
                .padding(.top, 6)
                .padding(.bottom, 10)
            }
            .accessibilityIdentifier("filer.history.files")
        }
    }

    /// Decision 18: what a run made and Undo left, listed on request so a tidy-up can start here.
    private var emptyFolders: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { foldersOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: foldersOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).frame(width: 10).accessibilityHidden(true)
                    Text(FilerHistoryLook.emptyFoldersLine(history.emptyFolders.count)).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(foldersOpen ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
            .accessibilityIdentifier("filer.history.emptyFolders")
            if foldersOpen {
                ForEach(history.emptyFolders) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(FilerTheme.t3).accessibilityHidden(true)
                        Text(folder.shown).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 0)
                        Button(LuskoToolWords.text("Show")) { history.show(folder) }
                            .buttonStyle(FilerLinkButtonStyle())
                            .accessibilityLabel(String(format: LuskoToolWords.text("Show %@ in Finder"), "\(folder.shown)"))
                    }
                    .padding(.leading, 16)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

/// One file: where it was, where it went, and what is true of it now. Its description sits beneath, as in Preview's reason line.
private struct FilerHistoryFileRow: View, Equatable {
    let line: FilerHistoryLine
    let inputWidth: CGFloat
    let show: () -> Void

    static func == (a: FilerHistoryFileRow, b: FilerHistoryFileRow) -> Bool { a.line == b.line && a.inputWidth == b.inputWidth }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            FilerFileTile(ext: line.ext)
            VStack(alignment: .leading, spacing: 3) {
                if line.hasOnePlace {
                    Text(line.fromName).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                    Text(line.fromFolder).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.head)
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line.fromName).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                            Text(line.fromFolder).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.head)
                        }
                        .frame(width: inputWidth, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium)).foregroundStyle(FilerTheme.t3).padding(.top, 3).accessibilityHidden(true)
                        target.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !line.description.isEmpty {
                    Text(line.description).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                if let blocked = line.blocked {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).accessibilityHidden(true)
                        Text(blocked).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(FilerTheme.warn)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("filer.history.blocked.\(line.id)")
                } else if !line.note.isEmpty, line.state != "failed" || line.isNote {
                    Text(line.note).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                trailing
                if let tag = line.tag { FilerStatusTag(text: tag, tone: line.state == "failed" ? .warn : .neutral) }
            }
            .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(FilerTheme.hair).frame(height: 1).padding(.leading, 54).padding(.trailing, 16) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var target: some View {
        if line.state == "failed" {
            Text(line.note.isEmpty ? LuskoToolWords.text("It did not move.") : line.note).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.toName).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                Text(line.toFolder).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(1).truncationMode(.head)
            }
        }
    }

    /// A file that cannot go back gets a real button, as on the board: looking for it is the next thing to do. Elsewhere Show stays out of the way.
    @ViewBuilder private var trailing: some View {
        if line.blocked != nil {
            Button(LuskoToolWords.text("Show"), action: show)
                .buttonStyle(FilerPillButtonStyle(small: true))
                .accessibilityLabel(String(format: LuskoToolWords.text("Show %@ in Finder"), "\(line.toName)"))
                .accessibilityIdentifier("filer.history.show.\(line.id)")
        } else if line.showable {
            Button(LuskoToolWords.text("Show"), action: show)
                .buttonStyle(FilerLinkButtonStyle())
                .accessibilityLabel(String(format: LuskoToolWords.text("Show %@ in Finder"), "\(line.fromName)"))
                .accessibilityIdentifier("filer.history.show.\(line.id)")
        }
    }
}
