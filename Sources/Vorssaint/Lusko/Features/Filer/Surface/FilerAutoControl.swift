// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// A folder's Auto switch (docs/lusko/WPN-FILER-REBUILD.md §0.7, Slice 6). APP-ONLY. One switch per folder, off by default, at the foot of its row on Watched. Turning it on shows what will
// happen first: which template, which prompt version (the folder keeps running that version until it is updated), where files go, the hourly limit and what still waits. A folder
// that stopped at its limit, or whose prompt has moved on, says so in a band with the one thing to do about it. The page asks the service; nothing here moves a file.

import SwiftUI

struct FilerAutoStrip: View {
    let folderID: String
    let folderName: String
    @ObservedObject var service: FilerService
    @State private var asking = false

    var body: some View {
        let summary = service.autoSummary(folderID: folderID)
        let standing = service.autoStanding(folderID: folderID, summary: summary)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                FilerSwitch(on: standing.isOn, label: String(format: LuskoToolWords.text("Auto for %@"), "\(folderName)"), identifier: "filer.folder.\(folderID).auto") {
                    if standing.isOn { service.setAuto(folderID: folderID, on: false) } else { asking = true }
                }
                Text(LuskoToolWords.text("Auto"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(standing.isOn ? FilerTheme.acct : FilerTheme.t1)
                    .accessibilityHidden(true)
                Text(FilerAutoLook.line(standing, mode: summary?.mode ?? "copies", places: summary?.placeNames ?? []))
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("filer.folder.\(folderID).mode")
                Spacer(minLength: 8)
                if standing.isOn, let hourly = FilerAutoLook.hourly(moved: service.autoMovesThisHour(folderID: folderID), limit: summary?.perHour ?? 100) {
                    Text(hourly).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).lineLimit(1).fixedSize()
                        .accessibilityIdentifier("filer.folder.\(folderID).hourly")
                }
                Button(FilerStrings.stopWatching) { service.removeFolder(id: folderID) }
                    .buttonStyle(FilerLinkButtonStyle())
                    .fixedSize()
                    .accessibilityIdentifier(FilerIdentifiers.folderRemove(folderID))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 36)
            if let words = FilerAutoLook.band(standing) { band(words, standing: standing) }
        }
        .background(FilerTheme.pane)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
        .sheet(isPresented: $asking) { FilerAutoSheet(folderID: folderID, service: service, isPresented: $asking) }
    }

    /// One band, one action. A stop is a warning; a newer prompt is only news.
    private func band(_ words: String, standing: FilerAutoStanding) -> some View {
        let stopped: Bool = { if case .stopped = standing { return true }; return false }()
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: stopped ? "exclamationmark.triangle" : "arrow.up.circle")
                .font(.system(size: 12))
                .foregroundStyle(stopped ? FilerTheme.warn : FilerTheme.acct)
                .accessibilityHidden(true)
            Text(words)
                .font(.system(size: 12.5))
                .filerLines(17, size: 12.5)
                .foregroundStyle(FilerTheme.t1)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("filer.folder.\(folderID).autoBand")
            Spacer(minLength: 8)
            if stopped {
                Button(LuskoToolWords.text("Resume Auto")) { service.resumeAuto(folderID: folderID) }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .help(FilerAutoLook.resumeHelp)
                    .accessibilityIdentifier("filer.folder.\(folderID).autoResume")
            } else {
                Button(LuskoToolWords.text("Update to the Newest Prompt")) { service.updateAutoVersion(folderID: folderID) }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .help(FilerAutoLook.updateHelp)
                    .accessibilityIdentifier("filer.folder.\(folderID).autoUpdate")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(stopped ? FilerTheme.warnbg : FilerTheme.sel)
    }
}

private struct FilerAutoSheet: View {
    let folderID: String
    @ObservedObject var service: FilerService
    @Binding var isPresented: Bool
    @State private var existing = false

    var body: some View {
        let summary = service.autoSummary(folderID: folderID)
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: LuskoToolWords.text("Turn on Auto for %@?"), summary?.folderName ?? LuskoToolWords.text("this folder")))
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier("filer.auto.title")
            if let summary {
                Text(FilerAutoLook.sentence(folder: summary.folderName, mode: summary.mode, places: summary.placeNames, perHour: summary.perHour))
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("filer.auto.sentence")
                VStack(alignment: .leading, spacing: 7) {
                    fact(LuskoToolWords.text("Template"), LuskoToolWords.shownName(summary.templateName))
                    fact(LuskoToolWords.text("Prompt"), FilerAutoLook.promptWords(summary.promptVersion), note: LuskoToolWords.text("Editing the prompt later changes nothing here until you update this folder."))
                    fact(LuskoToolWords.text("Files go to"), summary.placeNames.isEmpty ? LuskoToolWords.text("No place yet") : summary.placeNames.joined(separator: ", "))
                    fact(LuskoToolWords.text("Limit"), String(format: LuskoToolWords.text("%@ files an hour"), "\(summary.perHour.formatted())"), note: LuskoToolWords.text("After that this folder stops until you resume it."))
                    if let notes = FilerAutoLook.notes(makesNotes: summary.makesNotes, autoNotes: summary.autoNotes) { fact(LuskoToolWords.text("synced notes"), notes.text, note: notes.note) }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 3) {
                    Text(LuskoToolWords.text("Still waits for you in Inbox")).font(.system(size: 12, weight: .semibold)).foregroundStyle(FilerTheme.t2).padding(.bottom, 1)
                    ForEach(FilerAutoLook.waits(makesNotes: summary.makesNotes, autoNotes: summary.autoNotes), id: \.self) { Text($0).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true) }
                    Text(LuskoToolWords.text("Nothing is replaced, and History can undo every run.")).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t2).padding(.top, 6)
                }
                Toggle(isOn: $existing) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(LuskoToolWords.text("Also file the files already in this folder")).font(.system(size: 12.5))
                        Text(LuskoToolWords.text("Off, Auto handles only files that arrive from now on.")).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
                    }
                }
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("filer.auto.existing")
                if let refusal = summary.refusal {
                    FilerInlineNotice(text: refusal, identifier: "filer.auto.refusal")
                }
            }
            HStack(spacing: 8) {
                if summary?.refusal != nil {
                    Button(LuskoToolWords.text("Open Templates")) {
                        isPresented = false
                        FilerNavigation.shared.page = .templates
                    }
                    .buttonStyle(FilerPillButtonStyle())
                    .accessibilityIdentifier("filer.auto.templates")
                }
                Spacer()
                Button(LuskoToolWords.text("Cancel")) { isPresented = false }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("filer.auto.cancel")
                Button(LuskoToolWords.text("Turn On Auto")) {
                    service.setAuto(folderID: folderID, on: true, existing: existing)
                    isPresented = false
                }
                .buttonStyle(FilerPillButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(summary?.refusal != nil)
                .accessibilityIdentifier("filer.auto.confirm")
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 460)
        .background(FilerTheme.win)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filer.auto.sheet")
    }

    private func fact(_ head: String, _ text: String, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(head).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).frame(width: 76, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(FilerTheme.t1).fixedSize(horizontal: false, vertical: true)
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}
