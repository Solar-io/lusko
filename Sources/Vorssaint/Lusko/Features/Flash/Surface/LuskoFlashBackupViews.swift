// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.7 + I8.3. The Back up screen, PRESENTATIONAL: drive -> save as (folder, name, format, Shrink, what happens
// to the drive afterwards, and the space check) -> confirm -> progress -> result. It draws a `BackupFlowState`; every
// decision (rows, status line, cancel sentence, result and its buttons) comes from `LuskoFlashBackupFlow.swift`.
// APP-ONLY (compiled by the app and by the fixture renderer).

import SwiftUI

struct LuskoFlashBackupActions {
    var refresh: () -> Void = {}
    var select: (String?) -> Void = { _ in }
    var next: () -> Void = {}
    var backToDrive: () -> Void = {}
    var chooseFolder: () -> Void = {}
    var setName: (String) -> Void = { _ in }
    var setFormat: (BackupArchiveFormat) -> Void = { _ in }
    var setShrink: (Bool) -> Void = { _ in }
    var setAfterwards: (BackupAfterwards) -> Void = { _ in }
    var confirm: () -> Void = {}
    var backFromConfirm: () -> Void = {}
    var start: () -> Void = {}
    var cancel: () -> Void = {}
    var perform: (BackupResultAction) -> Void = { _ in }
}

struct LuskoFlashBackupSections: View {
    let state: BackupFlowState
    let free: UInt64?
    var actions = LuskoFlashBackupActions()
    var presentsConfirmSheet = true

    var body: some View {
        Group {
            Section { FlashStepHeader(titles: FlashScreenCopy.backupStepTitles, marks: marks) }
            Section {
                switch state.step {
                case .drive: driveCard
                case .saveAs, .confirm: saveAsCard
                case .progress: progressCard
                case .result: resultCard
                }
            }
        }
        .sheet(isPresented: Binding(get: { presentsConfirmSheet && state.step == .confirm },
                                    set: { if !$0 { actions.backFromConfirm() } })) {
            LuskoFlashBackupConfirmSheet(state: state, actions: actions)
        }
    }

    private var marks: [FlashStepMark] {
        let current: Int
        switch state.step {
        case .drive: current = 0
        case .saveAs: current = 1
        case .confirm: current = 2
        case .progress, .result: current = 3
        }
        return (0..<4).map { index in
            if index == 3, state.step == .result, let result = state.result {
                if case .completed = result { return .done }
                return .failed
            }
            return index < current ? .done : (index == current ? .active : .pending)
        }
    }

    // MARK: drive

    private var driveCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(LuskoToolWords.text("Choose the drive to back up")).font(.system(size: 13, weight: .semibold))
                Spacer()
                if state.scanning { ProgressView().controlSize(.mini) }
                Button(LuskoFlashStrings.refresh, action: actions.refresh).controlSize(.small)
            }
            Text(LuskoToolWords.text("Every byte of the drive is read into an image file on this Mac. The drive itself is never changed, so a locked SD card works too."))
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message = state.rowsMessage {
                FlashNoticeRow(notice: FlashNotice(kind: .unsupportedDrive, severity: .blocking, title: LuskoToolWords.text("No drives offered"), detail: message))
            } else if state.rows.isEmpty {
                Text(LuskoFlashStrings.noDrives).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    ForEach(state.rows) { row in
                        LuskoFlashDriveRow(row: row, mark: !row.isSelectable ? .blocked : (state.selected == row.id ? .chosen : .open),
                                           radio: true, action: { actions.select(state.selected == row.id ? nil : row.id) })
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(LuskoToolWords.text("Continue"), action: actions.next)
                    .buttonStyle(.luskoProminent).controlSize(.large)
                    .disabled(!state.canContinueFromDrive)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: save as

    private var saveAsCard: some View {
        let line = BackupPreflightCopy.line(state.preflight, freeBytes: free, shrinkWanted: state.shrinkEffective)
        return VStack(alignment: .leading, spacing: 14) {
            if let source = state.source {
                HStack(spacing: 10) {
                    FlashTile(symbol: flashDriveSymbol(source.facts))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text("\(source.sizeText) · \(source.facts.bsdName)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(LuskoToolWords.text("Change drive"), action: actions.backToDrive).controlSize(.small)
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow(alignment: .firstTextBaseline) {
                    label(LuskoToolWords.text("Save in"))
                    HStack(spacing: 8) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(folderText).font(.system(size: 12.5)).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 6)
                        Button(LuskoToolWords.text("Choose…"), action: actions.chooseFolder).controlSize(.small)
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    label(LuskoToolWords.text("Name"))
                    VStack(alignment: .leading, spacing: 3) {
                        TextField(LuskoToolWords.text("Name"), text: Binding(get: { state.name }, set: actions.setName), prompt: Text(LuskoToolWords.text("Name of the backup")))
                            .labelsHidden().textFieldStyle(.roundedBorder).autocorrectionDisabled().multilineTextAlignment(.leading)
                        if let problem = state.nameProblem {
                            Text(problem).font(.system(size: 11)).foregroundStyle(LuskoFlashPalette.critical)
                        }
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    label(LuskoToolWords.text("Format"))
                    Picker(LuskoToolWords.text("Format"), selection: Binding(get: { state.format }, set: actions.setFormat)) {
                        ForEach(Array(BackupFormatMenu.groups.enumerated()), id: \.offset) { index, group in
                            if index > 0 { Divider() }
                            ForEach(group, id: \.self) { Text(BackupFormatMenu.title($0)).tag($0) }
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                GridRow(alignment: .firstTextBaseline) {
                    label(LuskoToolWords.text("Saved as"))
                    Text(state.nameProblem == nil ? state.fileName : "–").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 3) {
                Toggle(LuskoToolWords.text("Shrink Linux partitions"), isOn: Binding(get: { state.shrinkEffective }, set: actions.setShrink))
                    .toggleStyle(.switch).disabled(!state.shrinkAvailable)
                Text(state.shrinkAvailable
                     ? LuskoToolWords.text("Leaves out the free space inside the last ext2, ext3 or ext4 partition, so a 64 GB card with 6 GB used gives an image of about 6 GB. Any other layout (btrfs, NOOBS, encrypted) is saved whole, and the result says why.")
                     : FlashImageToolMath.unavailable)
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(LuskoToolWords.text("Afterwards")).font(.system(size: 13))
                Spacer()
                Picker(LuskoToolWords.text("Afterwards"), selection: Binding(get: { state.afterwards }, set: actions.setAfterwards)) {
                    Text(LuskoToolWords.text("Mount the drive again")).tag(BackupAfterwards.mount)
                    Text(LuskoToolWords.text("Eject the drive")).tag(BackupAfterwards.eject)
                    Text(LuskoToolWords.text("Leave it unmounted")).tag(BackupAfterwards.nothing)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            if state.checkingPreflight && state.preflight == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.mini); Text(LuskoToolWords.text("Checking the space…")).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            } else if let line {
                FlashStatusLine(tone: line.tone == .ok ? .ok : (line.tone == .caution ? .caution : .blocking), text: line.text)
            }
            HStack {
                Spacer()
                Button(LuskoToolWords.text("Back Up…"), action: actions.confirm)
                    .buttonStyle(.luskoProminent).controlSize(.large)
                    .disabled(!state.canStart)
            }
        }
        .padding(.vertical, 4)
    }

    private var folderText: String {
        guard let folder = state.folder else { return LuskoToolWords.text("No folder chosen") }
        let home = NSHomeDirectory()
        return folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).gridColumnAlignment(.leading).frame(minWidth: 70, alignment: .leading)
    }

    // MARK: progress

    private var progressCard: some View {
        let progress = state.progress
        let rows = BackupStageRows.rows(stage: progress?.stage ?? .preflight, shrink: state.shrinkEffective, format: state.format)
        let line = BackupStageRows.line(progress, rate: state.rate)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                FlashTile(symbol: "square.and.arrow.down.on.square")
                VStack(alignment: .leading, spacing: 2) {
                    Text(BackupStageRows.status(progress, cancelling: state.cancelling)).font(.system(size: 14, weight: .semibold))
                    Text("\(state.source?.label ?? LuskoToolWords.text("The drive")) → \(state.fileName)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }
            if let progress, progress.stage != .preflight, !(progress.stage == .reading && progress.bytesDone == 0) {
                ProgressView(value: progress.overall).progressViewStyle(.linear)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(line.isEmpty ? " " : line).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1)
            FlashPhaseList(rows: rows.map { ($0.title, $0.state) })
            HStack {
                Button(LuskoFlashStrings.cancel, action: actions.cancel).disabled(state.cancelling)
                Spacer()
            }
            Text(BackupStageRows.cancelNote(progress?.stage)).font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    // MARK: result

    @ViewBuilder private var resultCard: some View {
        if let result = state.result {
            let summary = BackupResultSummary.make(result)
            VStack(spacing: 12) {
                FlashResultHeader(tone: summary.tone, title: summary.title, detail: summary.detail)
                if !summary.notices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) { ForEach(summary.notices) { FlashNoticeRow(notice: $0) } }
                        .frame(maxWidth: 520, alignment: .leading)
                }
                if !summary.facts.isEmpty {
                    FlashInset {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                            ForEach(summary.facts) { fact in
                                GridRow(alignment: .firstTextBaseline) {
                                    Text(fact.label).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                    Text(fact.value)
                                        .font(fact.technical ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 520)
                }
                HStack(spacing: 8) {
                    ForEach(Array(summary.actions.enumerated()), id: \.offset) { index, action in
                        button(action, primary: index == 0)
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder private func button(_ action: BackupResultAction, primary: Bool) -> some View {
        let title: String = {
            switch action {
            case .showInFinder: return LuskoToolWords.text("Show in Finder")
            case .restoreThis: return LuskoToolWords.text("Restore this backup…")
            case .forceUnmountRetry: return LuskoToolWords.text("Force unmount and retry")
            case .withoutShrinkRetry: return LuskoToolWords.text("Back up without shrinking")
            case .backUpAnother: return LuskoToolWords.text("Back up another")
            case .startOver: return LuskoFlashStrings.startOver
            }
        }()
        if primary {
            Button(title) { actions.perform(action) }.buttonStyle(.luskoProminent)
        } else {
            Button(title) { actions.perform(action) }
        }
    }
}

// MARK: - Confirm sheet (untyped: nothing on the drive is changed)

struct LuskoFlashBackupConfirmSheet: View {
    let state: BackupFlowState
    var actions = LuskoFlashBackupActions()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                FlashTile(symbol: "square.and.arrow.down.on.square", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: LuskoToolWords.text("Back up %@?"), state.source?.name ?? LuskoToolWords.text("this drive"))).font(.system(size: 16, weight: .semibold))
                    Text(String(format: LuskoToolWords.text("Lusko reads the whole drive into %@. Nothing on the drive is changed."), state.fileName))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let row = state.source {
                FlashInset {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            FlashTile(symbol: flashDriveSymbol(row.facts), size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.name).font(.system(size: 13, weight: .semibold))
                                Text("\(row.sizeText) · \(row.facts.bsdName)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                        }
                        if !row.volumes.isEmpty {
                            Text(LuskoToolWords.text("Unmounted while it is read")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            ForEach(Array(row.volumes.enumerated()), id: \.offset) { _, volume in
                                HStack(spacing: 6) {
                                    Image(systemName: "internaldrive").font(.system(size: 11)).foregroundStyle(.secondary)
                                    Text(volume.name).font(.system(size: 12))
                                    Text(volume.mountPoint).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                fact(LuskoToolWords.text("Format"), BackupFormatMenu.title(state.format))
                fact(LuskoToolWords.text("Shrink"), state.shrinkEffective ? LuskoToolWords.text("On") : LuskoToolWords.text("Off"))
                fact(LuskoToolWords.text("Afterwards"), state.afterwards == .mount ? LuskoToolWords.text("Mount the drive again") : (state.afterwards == .eject ? LuskoToolWords.text("Eject the drive") : LuskoToolWords.text("Leave it unmounted")))
            }
            Text(LuskoFlashStrings.adminNote).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(LuskoFlashStrings.back, action: actions.backFromConfirm).keyboardShortcut(.cancelAction)
                Button(LuskoToolWords.text("Back Up"), action: actions.start).buttonStyle(.luskoProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
            Text(value).font(.system(size: 11.5))
        }
    }
}
