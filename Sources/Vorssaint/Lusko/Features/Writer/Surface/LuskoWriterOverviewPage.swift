// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Strike window's first page (docs/lusko/WPW-WRITER.md §8): is Strike working, what does it do in the app you came from, what did it
// last fix, and is anything wrong. It reads `LuskoWriterPanelModel`, the same model as the dropdown, so the two never disagree.
//
// There is no Undo here, on purpose. Undo needs the app the fix was made in to be in front, and with this window in front it never is,
// so the fix card only says where Undo lives. The app shown is `service.externalApp`, the app the person was last in, never Lusko.

import AppKit
import SwiftUI

struct LuskoWriterOverviewPage: View {
    @ObservedObject private var service = LuskoWriterService.shared
    /// The Logs row: a save is running, and what the last one did (the zip it made, or why it could not).
    @State private var savingLogs = false
    @State private var logsResult: Result<LuskoWriterLogExport.Saved, LuskoWriterLogExport.Failure>?

    var body: some View {
        // Once a second, so a grant of Accessibility or the end of a pause shows without anything else changing here.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            content(service.panelModel())
        }
        .onAppear { service.sync() }
    }

    private func content(_ model: LuskoWriterPanelModel) -> some View {
        LuskoWriterPageColumn {
            topRow(model)
            if service.strikeAvailability == .notDownloaded { downloadCard }
            fixCard(model)
            if let notice = service.panelNotice { LuskoWriterCaption(notice).padding(.horizontal, 2) }
            health(model)
            LuskoAIModelLineView(tool: .strike, identifier: "strike.model")
            if let card = model.hostTypingCard { LuskoWriterHostTypingCard(card: card) }
        }
    }

    // MARK: the model it cannot work without

    private var downloadCard: some View {
        LuskoWriterGroup {
            HStack(spacing: 12) {
                Text(String(format: LuskoToolWords.text("Strike needs a %@ download before its model can fix anything."),
                            ByteCountFormatter.string(fromByteCount: service.manifest.sizeBytes, countStyle: .file)))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if service.isDownloading {
                    ProgressView().controlSize(.small)
                } else {
                    Button(LuskoWriterStrings.modelDownload) { service.startDownload() }.buttonStyle(.luskoProminent)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    // MARK: the headline

    /// The headline beside the app card, or above it where the window is too narrow for the two.
    @ViewBuilder
    private func topRow(_ model: LuskoWriterPanelModel) -> some View {
        if let app = service.externalApp {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    hero(model).frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity, alignment: .leading)
                    appCard(model, app: app).frame(width: 292)
                }
                VStack(alignment: .leading, spacing: 14) {
                    hero(model)
                    appCard(model, app: app)
                }
            }
        } else {
            hero(model)
        }
    }

    private func hero(_ model: LuskoWriterPanelModel) -> some View {
        HStack(spacing: 14) {
            Image(systemName: model.tone.symbol)
                .font(.system(size: 26))
                .foregroundStyle(model.tone.tint)
                .frame(width: 52, height: 52)
                .background(model.tone.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.headline).font(.system(size: 22, weight: .semibold)).lineLimit(2)
                if let detail = model.overviewDetail {
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if model.tone == .needsAccess {
                    Button(LuskoWriterStrings.openSystemSettings) { Permissions.shared.openAccessibilitySettings() }
                        .buttonStyle(.luskoProminent)
                        .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 2)
    }

    // MARK: the app you came from

    private func appCard(_ model: LuskoWriterPanelModel, app: (bundleID: String, name: String)) -> some View {
        LuskoWriterGroup {
            HStack(spacing: 14) {
                LuskoWriterAppIcon(pattern: app.bundleID)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).lineLimit(1)
                    LuskoWriterCaption(LuskoWriterStrings.overviewLastUsedApp)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if let mode = model.mode, !model.modeChoices.isEmpty {
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.overviewMode) {
                    Picker(LuskoWriterStrings.overviewMode, selection: Binding(get: { mode }, set: { service.setMode($0, for: app.bundleID) })) {
                        ForEach(model.modeChoices, id: \.rawValue) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 138)
                }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.overviewProfile) {
                    LuskoWriterProfilePicker(bundleID: app.bundleID, width: 138).id(app.bundleID)
                }
            } else if let note = model.modeNote {
                LuskoWriterRowDivider()
                LuskoWriterCaption(note).padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    // MARK: the last fix

    private func fixCard(_ model: LuskoWriterPanelModel) -> some View {
        LuskoWriterGroup {
            VStack(alignment: .leading, spacing: 10) {
                if let fix = model.lastFix {
                    HStack(spacing: 8) {
                        Text(LuskoWriterStrings.panelLastFix).fontWeight(.semibold)
                        if let kind = fix.kind { LuskoWriterFixKindChip(title: kind) }
                        Spacer(minLength: 8)
                        LuskoWriterCaption(fix.appName)
                    }
                    LuskoWriterFixLines(parts: fix.parts, labelWidth: 52, labelFont: .strikeCaption, textFont: .system(size: 16))
                    HStack(spacing: 12) {
                        LuskoWriterAddWordButton(words: fix.addWords)
                        Spacer(minLength: 8)
                        LuskoWriterCaption(LuskoWriterStrings.overviewUndoLine(fix.appName))
                    }
                } else {
                    LuskoWriterCaption(LuskoWriterStrings.overviewNoFix)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    // MARK: health

    private func health(_ model: LuskoWriterPanelModel) -> some View {
        LuskoWriterSection(title: LuskoWriterStrings.overviewHealth) {
            LuskoWriterGroup {
                LuskoWriterRow(title: LuskoWriterStrings.healthAccessibility) { accessibility(model) }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.engineHeader) {
                    Text(service.engineText).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                if let line = LuskoWriterStrings.modelStatusLine(service.modelStatus) {
                    LuskoWriterRowDivider()
                    LuskoWriterRow(title: LuskoWriterStrings.modelRowHeader) {
                        Text(line).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                }
                LuskoWriterRowDivider()
                LuskoWriterRow(title: LuskoWriterStrings.healthLogs, detail: logsDetail) {
                    Button(LuskoWriterStrings.healthLogsSave) { saveLogs() }.controlSize(.small).disabled(savingLogs)
                }
            }
            if let failure = logsFailure { LuskoWriterWarningText(failure).padding(.horizontal, 2).textSelection(.enabled) }
        }
    }

    // MARK: logs

    private var logsDetail: String {
        if case .success(let saved)? = logsResult { return LuskoWriterStrings.healthLogsSaved(saved.url.lastPathComponent) }
        return LuskoWriterStrings.healthLogsDetail
    }

    private var logsFailure: String? {
        guard case .failure(let failure)? = logsResult else { return nil }
        switch failure {
        case .nothingToSave: return LuskoWriterStrings.healthLogsNone
        case .couldNotSave(let reason): return LuskoWriterStrings.healthLogsFailed(reason)
        }
    }

    /// Zips Strike's support files to the Desktop off the main thread, then shows the zip in Finder.
    private func saveLogs() {
        savingLogs = true
        let folder = LuskoWriterService.writerDirectory
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        let version = LuskoWriterLogExport.currentVersionText()
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LuskoWriterLogExport.export(from: folder, to: desktop, versionText: version)
            }.value
            savingLogs = false
            logsResult = result
            if case .success(let saved) = result { NSWorkspace.shared.activateFileViewerSelecting([saved.url]) }
        }
    }

    @ViewBuilder
    private func accessibility(_ model: LuskoWriterPanelModel) -> some View {
        if AXIsProcessTrusted() {
            Label(LuskoWriterStrings.healthAllowed, systemImage: "checkmark").foregroundStyle(LuskoWriterInk.positive)
        } else {
            Text(LuskoWriterStrings.healthNotAllowed).foregroundStyle(LuskoWriterInk.warning)
            Button(LuskoWriterStrings.openSystemSettings) { Permissions.shared.openAccessibilitySettings() }.controlSize(.small)
        }
    }
}
