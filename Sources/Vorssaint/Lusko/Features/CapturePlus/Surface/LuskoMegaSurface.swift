// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. The MEGA sign-in sheet, the folder picker and the upload
// progress panel (docs/lusko/WPG-SHOTTR.md §5.3.6). APP-ONLY.
//
// The password and the 2FA code live in `LuskoMegaSetupModel` only, are
// handed to `LuskoMegaService.signIn` (which hands them to the SDK and nowhere
// else), and are cleared when the sheet closes, whatever happened.

import SwiftUI

// MARK: - Sheet model

@MainActor
final class LuskoMegaSetupModel: ObservableObject {
    enum Mode: Equatable {
        case add
        case signInOnly(account: String)
        case repick(destinationID: String, account: String)
    }
    enum Stage { case credentials, loadingFolders, folders }

    let mode: Mode
    @Published var stage: Stage = .credentials
    @Published var email = ""
    @Published var password = ""
    @Published var code = ""
    @Published var needsCode = false
    @Published var busy = false
    @Published var message: String?
    @Published var current: LuskoMegaFolder?
    @Published var children: [LuskoMegaFolder] = []
    @Published var newFolderName = ""
    @Published var creatingFolder = false
    private var trail: [LuskoMegaFolder] = []
    private var account = ""
    private let service = LuskoMegaService.shared

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .add: break
        case .signInOnly(let account), .repick(_, let account):
            email = account
            self.account = account
        }
    }

    var canGoUp: Bool { !trail.isEmpty }
    var replacesSessionNote: String? { nil }

    func clearSecrets() {
        password = ""
        code = ""
    }

    /// `.repick` with a stored session goes straight to the folders; without
    /// one it shows the sign-in form for that account.
    func startPicking() async {
        guard case .repick(_, let account) = mode, service.accountsWithSession.contains(account) else { return }
        stage = .loadingFolders
        switch await service.ensureSignedIn(account: account) {
        case .success: await loadRoot()
        case .failure(let error):
            stage = .credentials
            message = LuskoCapturePlusStrings.megaReason(error)
        }
    }

    func signIn() async {
        guard !busy else { return }
        busy = true
        message = nil
        let step = await service.signIn(email: email, password: password,
                                        code: needsCode ? code : nil)
        busy = false
        switch step {
        case .signedIn(let signedInEmail):
            account = signedInEmail
            clearSecrets()
            await loadRoot()
        case .needsCode:
            needsCode = true
            message = LuskoCapturePlusStrings.megaCodeNeeded
        case .wrongCode:
            code = ""
            message = LuskoCapturePlusStrings.wrongCodeInline
        case .wrongPassword:
            clearSecrets()
            needsCode = false
            message = LuskoCapturePlusStrings.wrongPasswordInline
        case .failed(let error):
            clearSecrets()
            needsCode = false
            message = LuskoCapturePlusStrings.megaReason(error).prefix(1).uppercased()
                + LuskoCapturePlusStrings.megaReason(error).dropFirst()
        }
    }

    private func loadRoot() async {
        if case .signInOnly = mode {
            stage = .credentials
            return
        }
        stage = .loadingFolders
        do {
            let root = try await service.rootFolder()
            trail = []
            try await open(root)
            stage = .folders
        } catch let error as LuskoMegaError {
            stage = .credentials
            message = LuskoCapturePlusStrings.megaReason(error)
        } catch {
            stage = .credentials
            message = LuskoCapturePlusStrings.megaReason(.server(code: -1))
        }
    }

    private func open(_ folder: LuskoMegaFolder) async throws {
        children = try await service.childFolders(of: folder.handle)
        current = folder
    }

    func enter(_ folder: LuskoMegaFolder) async {
        guard let here = current else { return }
        do {
            try await open(folder)
            trail.append(here)
        } catch let error as LuskoMegaError { message = LuskoCapturePlusStrings.megaReason(error) } catch { message = LuskoCapturePlusStrings.megaReason(.server(code: -1)) }
    }

    func goUp() async {
        guard let parent = trail.last else { return }
        do {
            try await open(parent)
            trail.removeLast()
        } catch let error as LuskoMegaError { message = LuskoCapturePlusStrings.megaReason(error) } catch { message = LuskoCapturePlusStrings.megaReason(.server(code: -1)) }
    }

    func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty, let here = current else { return }
        do {
            _ = try await service.createFolder(named: name, in: here.handle)
            newFolderName = ""
            creatingFolder = false
            try await open(here)
        } catch let error as LuskoMegaError { message = LuskoCapturePlusStrings.megaReason(error) } catch {}
    }

    /// `folder` nil = the default folder, created when first needed.
    func choose(_ folder: LuskoMegaFolder?) {
        switch mode {
        case .add:
            service.addDestination(account: account, folder: folder)
        case .repick(let id, _):
            if let folder { LuskoCapturePlusService.shared.replaceMegaFolder(id: id, with: folder) }
        case .signInOnly:
            break
        }
    }
}

// MARK: - Sheet

struct LuskoMegaSetupSheet: View {
    @StateObject private var model: LuskoMegaSetupModel
    @Environment(\.dismiss) private var dismiss

    init(mode: LuskoMegaSetupModel.Mode) {
        _model = StateObject(wrappedValue: LuskoMegaSetupModel(mode: mode))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.stage {
            case .credentials: credentials
            case .loadingFolders:
                HStack { ProgressView().controlSize(.small); Text(LuskoCapturePlusStrings.megaLoadingFolders) }
            case .folders: folders
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task { await model.startPicking() }
        .onDisappear { model.clearSecrets() }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LuskoCapturePlusStrings.megaAdd).font(.headline)
            TextField(LuskoCapturePlusStrings.megaEmail, text: $model.email)
                .textContentType(.username)
                .disabled(model.busy || model.needsCode || isLockedAccount)
            SecureField(LuskoCapturePlusStrings.megaPassword, text: $model.password)
                .disabled(model.busy || model.needsCode)
            if model.needsCode {
                TextField(LuskoCapturePlusStrings.megaCode, text: $model.code)
                    .disabled(model.busy)
            }
            Text(LuskoCapturePlusStrings.megaKeychainNote).font(.caption).foregroundStyle(.secondary)
            HStack {
                if model.busy { ProgressView().controlSize(.small); Text(LuskoCapturePlusStrings.megaSigningIn).font(.caption) }
                Spacer()
                Button(LuskoCapturePlusStrings.megaCancel) { model.clearSecrets(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(LuskoCapturePlusStrings.megaSignIn) { Task { await model.signIn() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.busy || model.email.isEmpty || model.password.isEmpty
                              || (model.needsCode && model.code.count < 6))
            }
        }
    }

    private var isLockedAccount: Bool {
        if case .add = model.mode { return false }
        return true
    }

    @ViewBuilder
    private var folders: some View {
        Text(LuskoCapturePlusStrings.megaChooseFolder).font(.headline)
        HStack {
            Button(LuskoCapturePlusStrings.megaUp) { Task { await model.goUp() } }.disabled(!model.canGoUp)
            Text(model.current?.path ?? "/").font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(LuskoCapturePlusStrings.megaNewFolder) { model.creatingFolder = true }
        }
        if model.creatingFolder {
            HStack {
                TextField(LuskoCapturePlusStrings.megaNewFolderName, text: $model.newFolderName)
                    .onSubmit { Task { await model.createFolder() } }
                Button(LuskoCapturePlusStrings.megaNewFolder) { Task { await model.createFolder() } }
                    .disabled(model.newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        List(model.children, id: \.handle) { folder in
            Button { Task { await model.enter(folder) } } label: {
                HStack { Image(systemName: "folder"); Text(folder.name); Spacer() }
            }
            .buttonStyle(.plain)
        }
        .frame(height: 180)
        HStack {
            if case .add = model.mode {
                Button(LuskoCapturePlusStrings.megaUseDefaultFolder) { model.choose(nil); dismiss() }
            }
            Spacer()
            Button(LuskoCapturePlusStrings.megaCancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(LuskoCapturePlusStrings.megaUseThisFolder) {
                model.choose(model.current)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.current == nil || model.current?.path == "/")
        }
    }
}

// MARK: - Upload progress panel

@MainActor
final class LuskoMegaProgressPanelController {
    static let shared = LuskoMegaProgressPanelController()
    private var panel: NSPanel?

    func update(_ status: LuskoMegaStatus?) {
        guard status != nil else {
            panel?.orderOut(nil)
            return
        }
        if panel == nil {
            let host = NSHostingView(rootView: LuskoMegaProgressView())
            let created = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 44),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            created.contentView = host
            created.level = .floating
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.isReleasedWhenClosed = false
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = created
        }
        if let panel, let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 80))
            panel.orderFrontRegardless()
        }
    }
}

struct LuskoMegaProgressView: View {
    @ObservedObject private var service = LuskoMegaService.shared

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(service.status?.text ?? "").font(.callout)
            Spacer(minLength: 8)
            if service.status?.canCancel == true {
                Button(LuskoCapturePlusStrings.megaCancelButton) { service.cancelSend() }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(width: 330, height: 44)
        .luskoCardBackground(radius: 12)
    }
}
