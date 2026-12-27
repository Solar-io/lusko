// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the Settings page and its sheets (WPO-OTP §7.2). APP-ONLY (Surface/). Every decision is in
// `LuskoOTPSettingsModel`; this file only draws it.
//
// The page has two cards. Accounts first, because that is why someone comes here: the list in the panel's order
// (drag to reorder), each row with its edit and delete buttons, and "Add account…" as the last row. Then Lock.
// No codes and no keys appear anywhere on the page. Parameters show only where they differ from the usual
// SHA-1, 6 digits, 30 s, so an unusual account stands out instead of every row repeating the same line.
//
// Adding is one sheet that walks from a choice (scan, paste, type) to a review of what was found. The panel's
// "Add account" opens the page on that sheet (`LuskoOTPSettingsRequest`).

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LuskoOTPSettingsPage: View {
    @StateObject private var model: LuskoOTPSettingsModel
    private let navigation: LuskoOTPNavigation
    private let drivesLifecycle: Bool
    @State private var dragging: String?
    @State private var dropTarget: String?

    init(model: @autoclosure @escaping () -> LuskoOTPSettingsModel, navigation: LuskoOTPNavigation,
         drivesLifecycle: Bool = true) {
        _model = StateObject(wrappedValue: model())
        self.navigation = navigation
        self.drivesLifecycle = drivesLifecycle
    }

    var body: some View {
        Form {
            accountsSection
            lockSection
        }
        .formStyle(.mixer)
        .onAppear {
            guard drivesLifecycle else { return }
            model.reload()
            if LuskoOTPSettingsRequest.shared.takeAddSheetRequest() { model.openAdd() }
        }
        .onDisappear { if drivesLifecycle { model.disappear() } }
        .onReceive(Timer.publish(every: 1, tolerance: 0.2, on: .main, in: .common).autoconnect()) { _ in
            if drivesLifecycle { model.tick() }
        }
        .onReceive(NotificationCenter.default.publisher(for: LuskoOTPSettingsRequest.didRequestAddSheet)) { _ in
            if LuskoOTPSettingsRequest.shared.takeAddSheetRequest() { model.openAdd() }
        }
        .sheet(item: sheet) { which in
            Group {
                switch which {
                case .add: LuskoOTPAddSheet(model: model, navigation: navigation)
                case .export: LuskoOTPExportSheet(model: model)
                case .edit(let account):
                    LuskoOTPEditSheet(account: account, error: model.editError, busy: model.authorizing,
                                      save: model.saveEdit, cancel: { model.editing = nil })
                case .delete(let account):
                    LuskoOTPDeleteSheet(account: account, confirm: model.confirmDelete,
                                        cancel: { model.confirmingDelete = nil })
                }
            }
            .luskoChrome()
        }
    }

    // MARK: Sheets

    enum Sheet: Identifiable, Equatable {
        case add
        case export
        case edit(LuskoOTPAccount)
        case delete(LuskoOTPAccount)

        var id: String {
            switch self {
            case .add: return "add"
            case .export: return "export"
            case .edit(let account): return "edit." + account.id
            case .delete(let account): return "delete." + account.id
            }
        }
    }

    private var sheet: Binding<Sheet?> {
        Binding(get: {
            if model.addStep != nil { return .add }
            if model.exporting { return .export }
            if let account = model.editing { return .edit(account) }
            if let account = model.confirmingDelete { return .delete(account) }
            return nil
        }, set: { value in
            guard value == nil else { return }
            if model.addStep != nil { model.cancelAdd() }
            model.cancelExport()
            model.editing = nil
            model.confirmingDelete = nil
        })
    }

    // MARK: Accounts

    private var accountsSection: some View {
        Section {
            switch model.listState {
            case .locked:
                lockedRow
            case .denied, .failed:
                keychainRow
            case .loaded:
                if model.accounts.isEmpty {
                    Text(LuskoOTPStrings.accountsEmpty)
                        .font(.system(size: 13))
                        .foregroundStyle(LuskoTheme.muted)
                } else {
                    ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                        accountRow(account, index: index)
                    }
                }
            }
            addRow
        } header: {
            Text(LuskoOTPStrings.accountsHeader)
        } footer: {
            // "Drag to reorder" only when there is a list to drag.
            Text(model.listState == .loaded && model.accounts.count > 1
                 ? LuskoOTPStrings.accountsFooterReorder : LuskoOTPStrings.accountsFooter)
        }
    }

    /// The lock is on and nothing is unlocked: no name, no count, the same as the panel.
    private var lockedRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.accentInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(LuskoTheme.accentSoft))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoOTPStrings.accountsLocked)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                Text(model.unavailableReason ?? LuskoOTPStrings.accountsLockedDetail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.unavailableReason == nil {
                Button(LuskoOTPStrings.unlockButton, action: model.unlock)
                    .buttonStyle(.luskoProminent)
                    .controlSize(.small)
                    .disabled(model.authorizing)
                    .accessibilityIdentifier("otp.settings.unlock")
            }
        }
    }

    private var keychainRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(LuskoTheme.warn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(LuskoOTPStrings.keychainDeniedTitle).font(.system(size: 13, weight: .medium))
                Text({
                    if case .failed(let status) = model.listState { return LuskoOTPStrings.keychainErrorBody(status) }
                    return LuskoOTPStrings.keychainDeniedBody
                }())
                .font(.caption)
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(LuskoOTPStrings.retry, action: model.reload).controlSize(.small)
        }
    }

    private func accountRow(_ account: LuskoOTPAccount, index: Int) -> some View {
        let unusual = LuskoOTPParameterSummary.unusual(account.parameters)
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted.opacity(model.accounts.count > 1 ? 1 : 0.4))
                .frame(width: 16, height: 26)
                .contentShape(Rectangle())
                .onDrag {
                    dragging = account.id
                    return NSItemProvider(object: account.id as NSString)
                }
                .help(LuskoOTPStrings.dragToReorder)
                .accessibilityHidden(true)
            LuskoOTPMonogram(account: account, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                if account.isUnnamed {
                    Text(LuskoOTPStrings.unnamedDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.warn)
                } else if let subtitle = account.displaySubtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !unusual.isEmpty {
                Text(unusual.joined(separator: " · "))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(spacing: 2) {
                LuskoOTPIconButton(symbol: "pencil", label: LuskoOTPStrings.editLabel(account.displayTitle)) {
                    model.beginEdit(account)
                }
                LuskoOTPIconButton(symbol: "trash", label: LuskoOTPStrings.deleteLabel(account.displayTitle)) {
                    model.askDelete(account)
                }
            }
            .disabled(model.authorizing)
        }
        .overlay(alignment: dropEdge(onto: account.id, index: index)) {
            if dropTarget == account.id, dragging != account.id {
                Capsule().fill(LuskoTheme.accent).frame(height: 2).offset(y: dropEdge(onto: account.id, index: index) == .top ? -9 : 9)
            }
        }
        .onDrop(of: [UTType.plainText], delegate: LuskoOTPAccountDrop(
            target: account.id, accounts: model.accounts.map(\.id), dragging: $dragging, dropTarget: $dropTarget,
            move: model.move(from:to:)))
        .contextMenu {
            Button(LuskoOTPStrings.moveUp) { model.move(account.id, by: -1) }.disabled(index == 0)
            Button(LuskoOTPStrings.moveDown) { model.move(account.id, by: 1) }.disabled(index == model.accounts.count - 1)
            Divider()
            Button(LuskoOTPStrings.edit) { model.beginEdit(account) }
            Button(LuskoOTPStrings.delete, role: .destructive) { model.askDelete(account) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel([account.displayTitle, account.displaySubtitle].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction(named: LuskoOTPStrings.moveUp) { model.move(account.id, by: -1) }
        .accessibilityAction(named: LuskoOTPStrings.moveDown) { model.move(account.id, by: 1) }
    }

    /// The line sits where the row will land: above the target when moving up, below it when moving down.
    private func dropEdge(onto id: String, index: Int) -> Alignment {
        guard let dragging, let from = model.accounts.firstIndex(where: { $0.id == dragging }) else { return .top }
        return from > index ? .top : .bottom
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Button(action: model.openAdd) {
                Label(LuskoOTPStrings.addAccountEllipsis, systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("otp.settings.add")
            if model.listState == .loaded, !model.accounts.isEmpty {
                Button(LuskoOTPStrings.exportEllipsis, action: model.askExport)
                    .controlSize(.small)
                    .accessibilityIdentifier("otp.settings.export")
            }
            Spacer(minLength: 8)
            if let notice = model.notice {
                Label(notice.text, systemImage: notice.good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(notice.good ? LuskoTheme.ok : LuskoTheme.bad)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Lock

    private var lockSection: some View {
        Section {
            Toggle(isOn: Binding(get: { model.lock.requireUnlock }, set: { model.setRequireUnlock($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoOTPStrings.requireUnlock)
                    Text(LuskoOTPStrings.requireUnlockDetail).font(.caption).foregroundStyle(LuskoTheme.muted)
                }
            }
            .disabled(model.authorizing)
            .accessibilityIdentifier("otp.settings.requireUnlock")
            LabeledContent(LuskoOTPStrings.stayUnlocked) {
                LuskoSegmented(options: LuskoOTPLockWindow.choices.map(\.stored),
                               selection: Binding(get: { model.lock.window.stored },
                                                  set: { model.setWindow(LuskoOTPLockWindow(stored: $0)) }),
                               title: { $0 == 0 ? LuskoOTPStrings.everyTime : LuskoOTPStrings.minutes($0) })
            }
            .disabled(!model.lock.requireUnlock || model.authorizing)
            .accessibilityIdentifier("otp.settings.window")
            if let reason = model.unavailableReason {
                Label(LuskoOTPStrings.lockUnavailable(reason), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(LuskoOTPStrings.lockHeader)
        } footer: {
            Text(LuskoOTPStrings.lockFooter)
        }
    }
}

/// A drop on a row moves the dragged account to that row's place: the same move as Move Up and Move Down.
private struct LuskoOTPAccountDrop: DropDelegate {
    let target: String
    let accounts: [String]
    @Binding var dragging: String?
    @Binding var dropTarget: String?
    let move: (Int, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }
    func dropEntered(info: DropInfo) { dropTarget = target }
    func dropExited(info: DropInfo) { if dropTarget == target { dropTarget = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = nil; dropTarget = nil }
        guard let dragging, let from = accounts.firstIndex(of: dragging), let to = accounts.firstIndex(of: target),
              from != to else { return false }
        move(from, to > from ? to + 1 : to)
        return true
    }
}

// MARK: - Sheet parts

/// A sheet's title, with an optional way back to the previous step.
struct LuskoOTPSheetTitle: View {
    let title: String
    var subtitle: String?
    var back: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let back {
                Button(action: back) {
                    Label(LuskoOTPStrings.back, systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LuskoTheme.accentInk)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 2)
            }
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rows on one card, divided by hairlines: the same shape as a Lusko form section. macOS 14 has no way to walk a
/// view builder's rows, so there the rows sit on the card without the hairlines, as `LuskoFormStyle` falls back too.
struct LuskoOTPCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if #available(macOS 15, *) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(LuskoTheme.hairline).frame(height: 1).padding(.horizontal, 12)
                        }
                        cell(row)
                    }
                }
            } else {
                cell(content)
            }
        }
        .luskoCardBackground()
    }

    private func cell(_ row: some View) -> some View {
        row
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A label on the left, a control on the right.
struct LuskoOTPFieldRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(LuskoTheme.ink)
                .frame(width: 104, alignment: .leading)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A text field drawn as a Lusko well with the amber focus ring.
struct LuskoOTPWell: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(shape.fill(LuskoTheme.well))
            .overlay(shape.strokeBorder(LuskoTheme.hairline, lineWidth: 1))
            .luskoFocusRing(shape)
    }
}

/// A one-line status under a field: green when good, red when not.
struct LuskoOTPStatusLine: View {
    let text: String
    let good: Bool

    var body: some View {
        Label(text, systemImage: good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(good ? LuskoTheme.ok : LuskoTheme.bad)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Cancel on the left of the primary action, at the bottom right of a sheet.
struct LuskoOTPSheetButtons: View {
    let primary: String
    var primaryEnabled = true
    var destructive = false
    let cancel: () -> Void
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            Button(LuskoOTPStrings.cancel, action: cancel)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
            Button(primary, role: destructive ? .destructive : nil, action: action)
                .buttonStyle(.luskoProminent)
                .controlSize(.large)
                .tint(destructive ? LuskoTheme.bad : nil)
                .keyboardShortcut(.defaultAction)
                .disabled(!primaryEnabled)
        }
    }
}

/// The three parameters, as segments.
struct LuskoOTPParametersEditor: View {
    @Binding var parameters: LuskoOTPParameters

    var body: some View {
        LuskoOTPCard {
            LuskoOTPFieldRow(label: LuskoOTPStrings.algorithm) {
                LuskoSegmented(options: LuskoOTPAlgorithm.allCases, selection: $parameters.algorithm,
                               title: LuskoOTPStrings.algorithmName)
            }
            LuskoOTPFieldRow(label: LuskoOTPStrings.digits) {
                LuskoSegmented(options: LuskoOTPParameters.allowedDigits, selection: $parameters.digits,
                               title: { "\($0)" })
            }
            LuskoOTPFieldRow(label: LuskoOTPStrings.period) {
                LuskoSegmented(options: LuskoOTPParameters.allowedPeriods, selection: $parameters.period,
                               title: LuskoOTPStrings.periodValue)
            }
        }
    }
}

// MARK: - Add

struct LuskoOTPAddSheet: View {
    @ObservedObject var model: LuskoOTPSettingsModel
    let navigation: LuskoOTPNavigation

    var body: some View {
        Group {
            switch model.addStep {
            case .choose, .none: choose
            case .paste: paste
            case .manual: manual
            case .file: file
            case .review: LuskoOTPReviewView(model: model)
            }
        }
        .padding(22)
        .frame(width: 480, alignment: .topLeading)
        .background(LuskoTheme.window)
    }

    // MARK: Choose

    private var choose: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.addTitle, subtitle: LuskoOTPStrings.addIntro)
            LuskoOTPCard {
                option("qrcode.viewfinder", LuskoOTPStrings.scanTitle, LuskoOTPStrings.scanDetail,
                       busy: model.scanning, id: "otp.add.scan", action: model.scan)
                option("link", LuskoOTPStrings.pasteTitle, LuskoOTPStrings.pasteDetail, id: "otp.add.paste") {
                    model.choose(.paste)
                }
                option("keyboard", LuskoOTPStrings.manualTitle, LuskoOTPStrings.manualDetail, id: "otp.add.manual") {
                    model.choose(.manual)
                }
                option("lock.doc", LuskoOTPStrings.fileTitle, LuskoOTPStrings.fileDetail, id: "otp.add.file",
                       action: pickExport)
            }
            if let problem = model.scanProblem, let text = LuskoOTPSettingsModel.text(for: problem) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    LuskoOTPStatusLine(text: text, good: false)
                    Spacer(minLength: 8)
                    if problem == .needsScreenRecording {
                        Button(LuskoOTPStrings.openScreenRecording, action: navigation.openScreenRecordingSettings)
                            .controlSize(.small)
                    }
                }
            }
            if let error = model.addError {
                LuskoOTPStatusLine(text: error, good: false)
            }
            HStack {
                Spacer()
                Button(LuskoOTPStrings.cancel, action: model.cancelAdd)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func option(_ symbol: String, _ title: String, _ detail: String, busy: Bool = false, id: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LuskoTheme.accentSoft))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(LuskoTheme.ink)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LuskoTheme.muted)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.scanning)
        .accessibilityIdentifier(id)
    }

    // MARK: Export file

    private func pickExport() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        model.openExport(size <= LuskoOTPExport.maxBytes ? try? Data(contentsOf: url) : nil)
    }

    private var file: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.filePassphraseTitle, subtitle: LuskoOTPStrings.fileDetail)
            SecureField(LuskoOTPStrings.exportFieldLabel, text: $model.filePassphrase)
                .textFieldStyle(.roundedBorder)
                .onSubmit(model.submitFilePassphrase)
            if let error = model.addError {
                LuskoOTPStatusLine(text: error, good: false)
            }
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.fileOpen, primaryEnabled: !model.filePassphrase.isEmpty,
                                 cancel: model.cancelAdd, action: model.submitFilePassphrase)
        }
    }

    // MARK: Paste

    private var paste: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.pasteTitle, subtitle: LuskoOTPStrings.pasteDetail,
                               back: model.back)
            VStack(alignment: .leading, spacing: 8) {
                LuskoOTPCard {
                    LuskoOTPFieldRow(label: LuskoOTPStrings.pasteFieldLabel) {
                        SecureField(LuskoOTPStrings.pastePlaceholder, text: $model.pasteText)
                            .modifier(LuskoOTPWell())
                            .onSubmit(model.submitPaste)
                            .accessibilityIdentifier("otp.add.pasteField")
                    }
                }
                Text(LuskoOTPStrings.pasteNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 4)
                if let error = model.addError {
                    LuskoOTPStatusLine(text: error, good: false).padding(.horizontal, 4)
                }
            }
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.continueButton,
                                 primaryEnabled: !model.pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                 cancel: model.cancelAdd, action: model.submitPaste)
        }
    }

    // MARK: Manual

    @State var showsAdvanced = false

    private var manual: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.manualTitle, subtitle: LuskoOTPStrings.manualDetail,
                               back: { model.choose(.choose) })
            VStack(alignment: .leading, spacing: 8) {
                LuskoOTPCard {
                    LuskoOTPFieldRow(label: LuskoOTPStrings.issuer) {
                        TextField(LuskoOTPStrings.issuerPlaceholder, text: $model.manualIssuer).modifier(LuskoOTPWell())
                    }
                    LuskoOTPFieldRow(label: LuskoOTPStrings.account) {
                        TextField(LuskoOTPStrings.accountPlaceholder, text: $model.manualAccount).modifier(LuskoOTPWell())
                    }
                    LuskoOTPFieldRow(label: LuskoOTPStrings.key) {
                        SecureField(LuskoOTPStrings.keyPlaceholder, text: $model.manualKey)
                            .modifier(LuskoOTPWell())
                            .onSubmit(model.submitManual)
                            .accessibilityIdentifier("otp.add.keyField")
                    }
                }
                if let line = LuskoOTPStrings.keyCheck(model.keyCheck) {
                    LuskoOTPStatusLine(text: line, good: model.keyCheck == .valid).padding(.horizontal, 4)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { showsAdvanced.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(showsAdvanced ? 90 : 0))
                        Text(LuskoOTPStrings.advanced).font(.system(size: 13, weight: .semibold))
                        if !showsAdvanced, !LuskoOTPParameterSummary.unusual(model.manualParameters).isEmpty {
                            Text(LuskoOTPParameterSummary.unusual(model.manualParameters).joined(separator: " · "))
                                .font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                        }
                    }
                    .foregroundStyle(LuskoTheme.ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(showsAdvanced ? .isSelected : [])
                if showsAdvanced {
                    LuskoOTPParametersEditor(parameters: $model.manualParameters)
                    Text(LuskoOTPStrings.advancedNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .padding(.horizontal, 4)
                }
            }
            if let error = model.addError, model.manualReady {
                LuskoOTPStatusLine(text: error, good: false)
            }
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.continueButton, primaryEnabled: model.manualReady,
                                 cancel: model.cancelAdd, action: model.submitManual)
        }
    }
}

/// The last step of every way in: what was found, what is already there, what was left out and why, each with a
/// tick for whether Add includes it. Accounts already in Lusko start unticked. Keys never appear.
struct LuskoOTPReviewView: View {
    @ObservedObject var model: LuskoOTPSettingsModel

    var body: some View {
        let review = model.review ?? LuskoOTPImportReview()
        let selected = review.selectedDrafts.count
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.foundTitle(review.rows.count + review.skipped.count),
                               subtitle: LuskoOTPStrings.reviewIntro)
            if let size = review.batchSize, !review.missingBatches.isEmpty {
                batchLine(review, size: size)
            }
            ScrollView {
                LuskoOTPCard {
                    ForEach(review.rows) { row in
                        LuskoOTPReviewRow(row: row) { model.setSelected($0, id: row.id) }
                    }
                    ForEach(Array(review.skipped.enumerated()), id: \.offset) { _, entry in
                        LuskoOTPSkippedRow(entry: entry)
                    }
                }
                .padding(2)
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
            if let error = model.addError { LuskoOTPStatusLine(text: error, good: false) }
            if let problem = model.scanProblem, let text = LuskoOTPSettingsModel.text(for: problem) {
                LuskoOTPStatusLine(text: text, good: false)
            }
            if !review.rows.isEmpty, review.rows.allSatisfy(\.isDuplicate), selected == 0 {
                Text(LuskoOTPStrings.nothingNew)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.muted)
                HStack {
                    Spacer()
                    Button(LuskoOTPStrings.done, action: model.cancelAdd)
                        .buttonStyle(.luskoProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                LuskoOTPSheetButtons(primary: LuskoOTPStrings.addCount(selected), primaryEnabled: selected > 0,
                                     cancel: model.cancelAdd, action: model.commit)
            }
        }
    }

    /// A Google Authenticator export split over several QR codes: where this one sits, and a way to the next.
    private func batchLine(_ review: LuskoOTPImportReview, size: Int) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "square.stack")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LuskoTheme.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(LuskoOTPStrings.batchPosition(index: review.lastBatchIndex ?? 0, size: size))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                Text(LuskoOTPStrings.batchMore(review.missingBatches.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(LuskoOTPStrings.scanNext, action: model.scan)
                .controlSize(.small)
                .disabled(model.scanning)
            Button(LuskoOTPStrings.pasteNext) { model.choose(.paste) }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous).fill(LuskoTheme.accentSoft))
    }
}

/// One account found: a tick, its mark, its names, and "Already added" when Lusko has it.
struct LuskoOTPReviewRow: View {
    let row: LuskoOTPImportReview.Row
    let setSelected: (Bool) -> Void

    var body: some View {
        let account = LuskoOTPAccount(id: row.id.uuidString, issuer: row.draft.issuer,
                                      accountName: row.draft.accountName, parameters: row.draft.parameters,
                                      createdAt: .distantPast)
        let unusual = LuskoOTPParameterSummary.unusual(row.draft.parameters)
        Button { setSelected(!row.isSelected) } label: {
            HStack(spacing: 10) {
                LuskoOTPCheckbox(on: row.isSelected)
                LuskoOTPMonogram(account: account, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(row.isSelected ? LuskoTheme.ink : LuskoTheme.muted)
                        .lineLimit(1)
                    if let subtitle = account.displaySubtitle {
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !unusual.isEmpty {
                    Text(unusual.joined(separator: " · "))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize()
                }
                if row.isDuplicate { LuskoOTPTag(text: LuskoOTPStrings.alreadyAdded) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([LuskoOTPStrings.include(account.displayTitle), account.displaySubtitle,
                             row.isDuplicate ? LuskoOTPStrings.alreadyAdded : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(row.isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// An entry the import left out, with Track C's reason. It has no tick: there is nothing it could add.
struct LuskoOTPSkippedRow: View {
    let entry: LuskoOTPSkippedEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "minus.circle")
                .font(.system(size: 14))
                .foregroundStyle(LuskoTheme.muted)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.label.isEmpty ? LuskoOTPAccount.unnamed : entry.label)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
                Text(LuskoOTPStrings.skipReason(entry.reason))
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.warn)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 0)
        .accessibilityElement(children: .combine)
    }
}

/// A tick drawn from the palette: amber when on, a hairline square when off.
struct LuskoOTPCheckbox: View {
    let on: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            shape.fill(on ? LuskoTheme.accent : LuskoTheme.surface)
            shape.strokeBorder(on ? LuskoTheme.accent : LuskoTheme.line, lineWidth: 1)
            if on {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(LuskoTheme.surface)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

// MARK: - Edit and delete

struct LuskoOTPEditSheet: View {
    @State private var account: LuskoOTPAccount
    let error: String?
    /// Waiting for Touch ID or the password.
    let busy: Bool
    let save: (LuskoOTPAccount) -> Void
    let cancel: () -> Void

    init(account: LuskoOTPAccount, error: String?, busy: Bool = false, save: @escaping (LuskoOTPAccount) -> Void,
         cancel: @escaping () -> Void) {
        _account = State(initialValue: account)
        self.error = error
        self.busy = busy
        self.save = save
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.editTitle)
            LuskoOTPCard {
                LuskoOTPFieldRow(label: LuskoOTPStrings.issuer) {
                    TextField(LuskoOTPStrings.issuerPlaceholder, text: $account.issuer).modifier(LuskoOTPWell())
                }
                LuskoOTPFieldRow(label: LuskoOTPStrings.account) {
                    TextField(LuskoOTPStrings.accountPlaceholder, text: $account.accountName).modifier(LuskoOTPWell())
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(LuskoOTPStrings.advanced)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LuskoTheme.ink)
                    .padding(.horizontal, 4)
                LuskoOTPParametersEditor(parameters: $account.parameters)
                Text(LuskoOTPStrings.advancedNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 4)
            }
            if let error { LuskoOTPStatusLine(text: error, good: false) }
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.save, primaryEnabled: !busy && account.parameters.isValid,
                                 cancel: cancel) { save(account) }
        }
        .padding(22)
        .frame(width: 480, alignment: .topLeading)
        .background(LuskoTheme.window)
    }
}

/// Delete asks first and says what is at stake: the key cannot be shown or exported (WPO-OTP §1).
struct LuskoOTPDeleteSheet: View {
    let account: LuskoOTPAccount
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(LuskoTheme.bad)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(LuskoTheme.bad.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoOTPStrings.deleteTitle(account.displayTitle))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LuskoTheme.ink)
                    if let subtitle = account.displaySubtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
                    }
                }
            }
            Text(LuskoOTPStrings.deleteBody(account.displayTitle))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.delete, destructive: true, cancel: cancel, action: confirm)
                .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 420, alignment: .topLeading)
        .background(LuskoTheme.window)
    }
}

/// The export sheet: a passphrase twice, then where to save.
struct LuskoOTPExportSheet: View {
    @ObservedObject var model: LuskoOTPSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LuskoOTPSheetTitle(title: LuskoOTPStrings.exportTitle, subtitle: LuskoOTPStrings.exportIntro)
            SecureField(LuskoOTPStrings.exportFieldLabel, text: $model.exportPassphrase)
                .textFieldStyle(.roundedBorder)
            SecureField(LuskoOTPStrings.exportRepeatLabel, text: $model.exportRepeat)
                .textFieldStyle(.roundedBorder)
            if let error = model.exportError {
                LuskoOTPStatusLine(text: error, good: false)
            } else {
                Text(LuskoOTPStrings.exportHint).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted)
            }
            LuskoOTPSheetButtons(primary: LuskoOTPStrings.exportSave,
                                 primaryEnabled: model.exportReady && !model.authorizing,
                                 cancel: model.cancelExport, action: { model.export(to: Self.destination) })
        }
        .padding(22)
        .frame(width: 480, alignment: .topLeading)
        .background(LuskoTheme.window)
    }

    private static func destination() -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LuskoOTPExport.fileName
        NSApp.activate(ignoringOtherApps: true)  // the password prompt hands focus back to the app behind
        return panel.runModal() == .OK ? panel.url : nil
    }
}
