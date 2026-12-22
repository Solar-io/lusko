// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Workbench and Preview both show of a plan (docs/lusko/WPN-FILER-REBUILD.md §0.5, §0.8): the tree it proposes, every level with its count, and the run's notes.
// APP-ONLY. They are drawn from rows and hold nothing of their own, so what they say is what the rows say.

import AppKit
import SwiftUI

/// His FOLDER LAYOUT, in a form that folds.
struct FilerTreePane: View {
    let rows: [FilerBenchRow]
    let outputName: String
    /// The name of each place, by key. With more than one, the tree starts at the places.
    var placeNames: [String: String] = [:]
    let selectedID: Int64?
    /// For a narrow pane beside a table that already says what each file was.
    var namesOnly = false
    @Binding var folded: Set<String>
    let select: (Int64) -> Void

    private var placed: Int { rows.filter(\.isPlaced).count }
    private var waiting: Int { rows.filter(\.waits).count }

    var body: some View {
        let lines = FilerRunTree.lines(rows, folded: folded, placeNames: placeNames)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                Text(outputName.isEmpty ? LuskoToolWords.text("Output") : outputName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(FilerBenchLook.plural(placed, "file")).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).fixedSize().accessibilityIdentifier(FilerIdentifiers.treeCount)
                Spacer(minLength: 0)
                Button(folded.isEmpty ? LuskoToolWords.text("Fold All") : LuskoToolWords.text("Unfold All")) { folded = folded.isEmpty ? FilerRunTree.allFolders(rows, placeNames: placeNames) : [] }
                    .buttonStyle(FilerLinkButtonStyle())
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        switch line {
                        case .folder(let path, let name, let depth, let files, let isFolded):
                            Button {
                                if isFolded { folded.remove(path) } else { folded.insert(path) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isFolded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).frame(width: 10)
                                    Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                                    Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                    Text("\(files)").font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3)
                                    Spacer(minLength: 0)
                                }
                                .padding(.leading, 10 + CGFloat(depth) * 16)
                                .padding(.trailing, 10)
                                .frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: LuskoToolWords.text("%@, %@ files"), "\(name)", "\(files)"))
                            .accessibilityValue(isFolded ? LuskoToolWords.text("Closed") : LuskoToolWords.sense("Open", "state"))
                        case .file(let row, let depth):
                            Button { select(row.id) } label: {
                                HStack(spacing: 6) {
                                    Text(row.newName).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                                    if row.isRenamed, !namesOnly {
                                        Text(String(format: LuskoToolWords.text("was %@"), "\(row.name)")).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.leading, 30 + CGFloat(depth) * 16)
                                .padding(.trailing, 6)
                                .frame(height: 22)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(row.id == selectedID ? FilerTheme.sel : .clear))
                                .contentShape(Rectangle())
                                .padding(.horizontal, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if waiting > 0 {
                        Text(String(format: LuskoToolWords.text("%@ not in the tree, waiting for you."), "\(FilerBenchLook.plural(waiting, "file"))"))
                            .font(.system(size: 12))
                            .foregroundStyle(FilerTheme.warn)
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }
}

/// The run's summary and items worth attention, and the mapping text.
struct FilerNotesPane: View {
    let notes: FilerPlanNotes
    let mapping: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                block(LuskoToolWords.text("Summary")) {
                    Text(notes.summary.isEmpty ? LuskoToolWords.text("The reply held no summary.") : notes.summary)
                        .font(.system(size: 13))
                        .filerLines(19, size: 13)
                        .foregroundStyle(notes.summary.isEmpty ? FilerTheme.t3 : FilerTheme.t1)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                block(LuskoToolWords.text("Items worth attention")) {
                    if notes.attention.isEmpty {
                        Text(LuskoToolWords.text("Nothing was flagged.")).font(.system(size: 13)).foregroundStyle(FilerTheme.t3)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(notes.attention.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Circle().fill(FilerTheme.warn).frame(width: 5, height: 5).offset(y: -2)
                                    Text(item).font(.system(size: 13)).filerLines(19, size: 13).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                if let mapping {
                    Button(LuskoToolWords.text("Copy Mapping Text")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(mapping, forType: .string)
                    }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .help(LuskoToolWords.text("mapping.txt as the apply step will write it. Nothing is written now."))
                    .accessibilityIdentifier("filer.bench.copyMapping")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            FilerInspectorLabel(title)
            content()
        }
    }
}
