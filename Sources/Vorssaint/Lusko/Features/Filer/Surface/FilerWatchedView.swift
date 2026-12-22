// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Watched folders (docs/lusko/filer-design/Watched.dc.html) and the Add Folder flow (docs/lusko/WPN-FILER-REBUILD.md Slice 2). APP-ONLY.
// Every control has a stable `filer.*` identifier. Nothing here reads a file's content: Add Folder COUNTS, and says plainly that nothing
// is sent anywhere. Each folder runs a template, chosen here, and carries its Auto switch at the foot of its row (`FilerAutoStrip`).

import AppKit
import SwiftUI

// MARK: - header actions

struct FilerWatchedActions: View {
    @ObservedObject var service: FilerService
    @ObservedObject var add: FilerAddFlow

    var body: some View {
        HStack(spacing: 8) {
            if !service.snapshot.folders.isEmpty {
                Button(service.snapshot.paused ? FilerStrings.resumeAll : FilerStrings.pauseAll) {
                    service.setAllPaused(!service.snapshot.paused)
                }
                .buttonStyle(FilerPillButtonStyle())
                .accessibilityIdentifier(FilerIdentifiers.watchedPauseAll)
            }
            Button {
                add.begin(service: service)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                    Text(FilerStrings.addFolder)
                }
            }
            .buttonStyle(FilerPillButtonStyle())
            .accessibilityIdentifier(FilerIdentifiers.watchedAdd)
        }
    }
}

struct FilerPillButtonStyle: ButtonStyle {
    var prominent = false
    /// The board's `.btn.sm`: 24 high, 12 point.
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, prominent: prominent, small: small)
    }

    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let small: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: small ? 12 : 12.5, weight: .semibold))
                .foregroundStyle(prominent ? FilerTheme.onAcc : FilerTheme.t1)
                .lineLimit(1)
                .padding(.horizontal, small ? 11 : 14)
                .frame(height: small ? 26 : 30)
                // Lusko's pill: amber for the one action that matters, a card with a hairline for the rest.
                .background(Capsule().fill(prominent ? FilerTheme.acc : (configuration.isPressed || hovering ? FilerTheme.hov : FilerTheme.card)))
                .overlay(Capsule().strokeBorder(prominent ? Color.clear : FilerTheme.line, lineWidth: 1))
                .brightness(prominent && hovering && enabled ? 0.04 : 0)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Capsule())
                .contentShape(.focusEffect, Capsule())
                .onHover { hovering = $0 && enabled }
        }
    }
}

// MARK: - the list

struct FilerWatchedView: View {
    @ObservedObject var service: FilerService

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(service.snapshot.folders.enumerated()), id: \.element.id) { index, folder in
                        FilerFolderRow(folder: folder, service: service)
                        if index < service.snapshot.folders.count - 1 { Divider().overlay(FilerTheme.hair) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FilerTheme.card))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(FilerIdentifiers.watchedList)

                if let history = service.history { FilerWatchedActivity(history: history, service: service) }
            }
            .padding(16)
        }
    }
}

private struct FilerFolderRow: View {
    let folder: FilerFolderStatus
    @ObservedObject var service: FilerService

    private var name: String { FilerFolderPolicy.displayName(for: folder.path) }

    private var templateName: String {
        service.config.folder(id: folder.id).flatMap { FilerTemplatePolicy.template(for: $0, in: service.config) }.map { LuskoToolWords.shownName($0.name) } ?? LuskoToolWords.text("No template")
    }

    private var stateLine: String {
        if let problem = folder.problem, !folder.watching { return problem }
        if folder.paused { return LuskoToolWords.text("Paused") }
        if folder.scanning { return folder.scanned > 0 ? String(format: LuskoToolWords.text("Looking at the files: %@ so far"), "\(folder.scanned.formatted())") : LuskoToolWords.text("Looking at the files") }
        return LuskoToolWords.text("Watching")
    }

    private var lastLine: String {
        guard let latest = folder.latestAdded else { return LuskoToolWords.text("No files yet") }
        return FilerStrings.lastFile(latest)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "folder")
                    .font(.system(size: 16))
                    .foregroundStyle(FilerTheme.t2)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.ctl))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name).font(.system(size: 13, weight: .semibold))
                        Text(folder.path).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.middle)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: folder.paused ? "pause.fill" : "eye").font(.system(size: 10)).accessibilityHidden(true)
                        Text(stateLine)
                            .fontWeight(folder.paused ? .semibold : .regular)
                            .foregroundStyle(folder.paused || (folder.problem != nil && !folder.watching) ? FilerTheme.warn : FilerTheme.t2)
                            .accessibilityIdentifier(FilerIdentifiers.folderStatus(folder.id))
                        Text("·")
                        Text(lastLine).lineLimit(1)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    Text(FilerStrings.filesInLibrary(folder.files))
                        .font(.system(size: 12))
                        .foregroundStyle(FilerTheme.t3)
                        .accessibilityIdentifier(FilerIdentifiers.folderFiles(folder.id))
                    if let problem = folder.problem, folder.watching {
                        Text(problem).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).fixedSize(horizontal: false, vertical: true)
                        Button(LuskoToolWords.text("Look Again")) { service.rescan(id: folder.id) }
                            .buttonStyle(FilerLinkButtonStyle())
                            .accessibilityIdentifier(FilerIdentifiers.folderAgain(folder.id))
                    }
                    if let stopped = service.stoppedRuns[folder.id] {
                        HStack(spacing: 6) {
                            Text(stopped.headline).font(.system(size: 12)).foregroundStyle(FilerTheme.t2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Button(LuskoToolWords.text("Continue…")) { service.openStoppedRun(folderID: folder.id) }
                                .buttonStyle(FilerLinkButtonStyle())
                                .help(LuskoToolWords.text("Opens the run in Preview, with what is left to do."))
                                .accessibilityIdentifier("filer.folder.\(folder.id).continue")
                        }
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    FilerMenuChip(text: templateName, identifier: FilerIdentifiers.folderTemplate(folder.id), label: String(format: LuskoToolWords.text("Template for %@"), "\(name)")) {
                        ForEach(service.config.templates) { template in
                            Button(LuskoToolWords.shownName(template.name)) { service.setFolderTemplate(id: folder.id, template: template.id) }
                        }
                    }
                    .frame(width: 150)
                    .help(LuskoToolWords.text("What this folder runs with. Change it on Templates."))
                    Button(LuskoToolWords.text("Run Now")) { service.runNow(folderID: folder.id) }
                        .buttonStyle(FilerPillButtonStyle(prominent: true))
                        .help(LuskoToolWords.text("Plans a sample of this folder in Preview. Nothing moves."))
                        .accessibilityIdentifier(FilerIdentifiers.folderRun(folder.id))
                    Button(folder.paused ? LuskoToolWords.text("Resume") : LuskoToolWords.text("Pause")) {
                        service.setFolderPaused(id: folder.id, paused: !(service.config.folder(id: folder.id)?.paused ?? false))
                    }
                    .buttonStyle(FilerPillButtonStyle())
                    .disabled(service.snapshot.paused)
                    .accessibilityIdentifier(FilerIdentifiers.folderPause(folder.id))
                }
                // The buttons keep their words in a small window. The path gives up the room.
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            FilerAutoStrip(folderID: folder.id, folderName: name, service: service)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.folder(folder.id))
    }
}

/// The last few runs, each a way into History. Counts only: what happened to each file is on that page.
private struct FilerWatchedActivity: View {
    @ObservedObject var history: FilerHistoryModel
    @ObservedObject var service: FilerService

    var body: some View {
        let runs = Array(history.runs.prefix(6))
        HStack(alignment: .firstTextBaseline) {
            Text(LuskoToolWords.text("Latest activity"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FilerTheme.t2)
            Spacer(minLength: 0)
            if !runs.isEmpty {
                Button(LuskoToolWords.text("See All in History")) { service.openHistory(run: nil) }
                    .buttonStyle(FilerLinkButtonStyle())
                    .accessibilityIdentifier("filer.watched.allHistory")
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 6)
        .padding(.horizontal, 2)
        Group {
            if runs.isEmpty {
                Text(FilerStrings.noWatchedActivity)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t2)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
                        FilerWatchedActivityRow(run: run) { service.openHistory(run: run.id) }
                        if index < runs.count - 1 { Divider().overlay(FilerTheme.hair).padding(.leading, 14) }
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FilerTheme.card))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.watchedActivity)
        .onAppear { history.reload() }
    }
}

private struct FilerWatchedActivityRow: View {
    let run: FilerHistoryRun
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(run.shortWhen).font(.system(size: 12)).monospacedDigit().foregroundStyle(FilerTheme.t3).frame(width: 64, alignment: .leading)
                Text(run.title).font(.system(size: 12.5)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if run.kind == "automatic" { FilerStatusTag(text: LuskoToolWords.text("AUTO")) }
                if let tag = run.tag { FilerStatusTag(text: tag) }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(FilerTheme.t3).accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(hovering ? FilerTheme.hov : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(run.title), \(run.summary)")
        .accessibilityIdentifier("filer.watched.activity.\(run.id)")
    }
}

// MARK: - Add Folder

/// The Add Folder flow: choose (an open panel as a sheet, or the developer hand-over), count, confirm, add.
@MainActor
final class FilerAddFlow: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var preview: FilerAddPreview?
    @Published private(set) var counting = false
    @Published private(set) var addError: String?
    /// The "Also propose places for the files here" tick. Unticked; stored with the folder, not acted on before Inbox exists.
    @Published var proposeExisting = false
    private var chosen: String?
    private var counted: Task<Void, Never>?

    func begin(service: FilerService) {
        if let path = service.takeDevFolder() {
            choose(path: path, service: service)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = LuskoToolWords.text("Choose")
        panel.message = LuskoToolWords.text("Choose a folder for Filer to watch. Filer will list its files by name; it will not read or move them.")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.choose(path: url.path, service: service) }
        }
        // A sheet on the Filer window, never `runModal`.
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: handle) } else { panel.begin(completionHandler: handle) }
    }

    func choose(path: String, service: FilerService) {
        chosen = path
        preview = nil
        addError = nil
        proposeExisting = false
        counting = true
        isPresented = true
        counted?.cancel()
        counted = Task { [weak self] in
            let result = await service.preview(path: path)
            guard !Task.isCancelled else { return }
            self?.preview = result
            self?.counting = false
        }
    }

    func confirm(service: FilerService) {
        guard let chosen else { return }
        if let why = service.addFolder(path: chosen, proposeExisting: proposeExisting) {
            addError = why
        } else {
            dismiss()
        }
    }

    func dismiss() {
        counted?.cancel()
        isPresented = false
        preview = nil
        chosen = nil
        addError = nil
        counting = false
    }
}

struct FilerAddFolderSheet: View {
    @ObservedObject var flow: FilerAddFlow
    @ObservedObject var service: FilerService

    private var canAdd: Bool { !flow.counting && flow.preview?.refusal == nil && flow.preview?.stalled == nil && flow.preview != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FilerStrings.confirmTitle).font(.system(size: 15, weight: .semibold))
            if let preview = flow.preview {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(FilerTheme.t2)
                    Text(preview.name).font(.system(size: 13, weight: .semibold))
                    Text(preview.path).font(.system(size: 12)).foregroundStyle(FilerTheme.t3).lineLimit(1).truncationMode(.middle)
                }
            }
            if flow.counting {
                Text(LuskoToolWords.text("Counting the files...")).font(.system(size: 13)).foregroundStyle(FilerTheme.t2)
                    .accessibilityIdentifier(FilerIdentifiers.addCount)
            } else if let preview = flow.preview {
                if let refusal = preview.refusal {
                    Text(String(format: LuskoToolWords.text("Filer cannot watch this folder: %@."), "\(refusal)"))
                        .font(.system(size: 13)).foregroundStyle(FilerTheme.warn)
                        .accessibilityIdentifier(FilerIdentifiers.addError)
                } else if let stalled = preview.stalled {
                    Text(stalled)
                        .font(.system(size: 13)).foregroundStyle(FilerTheme.warn).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(FilerIdentifiers.addError)
                } else {
                    Text(FilerStrings.confirmCount(preview.count, capped: preview.capped, name: preview.name))
                        .font(.system(size: 13, weight: .medium))
                        .accessibilityIdentifier(FilerIdentifiers.addCount)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let preview = flow.preview, preview.refusal == nil, service.providerSummary.ready {
                    Text(FilerStrings.reads(preview.count, capped: preview.capped)).accessibilityIdentifier(FilerIdentifiers.addReads)
                }
                Text(service.providerSummary.line).accessibilityIdentifier(FilerIdentifiers.addProvider)
                Text(service.providerSummary.ready ? FilerStrings.confirmSentReading : FilerStrings.confirmSentNone).accessibilityIdentifier(FilerIdentifiers.addSent)
                if !service.providerSummary.ready {
                    Button(FilerStrings.setUpProvider) { flow.dismiss(); FilerFeature.openSettings() }
                        .buttonStyle(FilerPillButtonStyle())
                        .accessibilityIdentifier(FilerIdentifiers.addSetup)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(FilerTheme.t2)
            .fixedSize(horizontal: false, vertical: true)
            if let preview = flow.preview, preview.refusal == nil {
                Toggle(isOn: $flow.proposeExisting) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(FilerStrings.proposeTick) (\(preview.count.formatted()))").font(.system(size: 12.5))
                        Text(FilerStrings.proposeHelp).font(.system(size: 11)).foregroundStyle(FilerTheme.t3)
                    }
                }
                .toggleStyle(.checkbox)
                .accessibilityIdentifier(FilerIdentifiers.addPropose)
            }
            if let error = flow.addError {
                Text(error).font(.system(size: 12)).foregroundStyle(FilerTheme.warn).accessibilityIdentifier(FilerIdentifiers.addError)
            }
            HStack {
                Spacer()
                Button(LuskoToolWords.text("Cancel")) { flow.dismiss() }
                    .buttonStyle(FilerPillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(FilerIdentifiers.addCancel)
                Button(FilerStrings.addFolder) { flow.confirm(service: service) }
                    .buttonStyle(FilerPillButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
                    .accessibilityIdentifier(FilerIdentifiers.addConfirm)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(FilerTheme.win)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.addSheet)
    }
}
