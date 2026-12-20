// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. The runtime owner of the MEGA destination: one lazily built
// client (the SDK is not started at launch; docs/lusko/WPG-SHOTTR.md §5.3.6),
// the Keychain store, the sign-in / sign-out / folder calls the Settings sheet
// uses, and the Send path with its progress and Cancel.
//
// APP-ONLY. All logic worth testing lives in the pure `LuskoMega*` files; this
// file wires them to the Keychain, the SDK client, AppKit and the config.

import AppKit

/// What the progress panel shows while a MEGA send runs.
struct LuskoMegaStatus: Equatable {
    var text: String
    var canCancel: Bool
}

@MainActor
final class LuskoMegaService: ObservableObject {
    static let shared = LuskoMegaService()

    /// Non-nil while a MEGA send is running (the progress panel observes it).
    @Published private(set) var status: LuskoMegaStatus? {
        didSet { LuskoMegaProgressPanelController.shared.update(status) }
    }
    /// Accounts that have a stored session. Refreshed on sign-in, sign-out and `sync()`.
    @Published private(set) var accountsWithSession: Set<String> = []

    private var activeSend: Task<Void, Never>?
    private var warmUpScheduled = false
    let store: LuskoMegaSessionStoring
    /// The one owner of the account in this process (WP-H M1): the one client, the sign-in flow and the consumer registry.
    let owner: LuskoMegaAccount

    static var isDeveloperBuild: Bool {
        #if VORSSAINT_DEVELOPMENT
        return true
        #else
        return false
        #endif
    }

    /// The SDK's node cache and transfer queue; stable so later launches are fast.
    static var basePath: URL {
        LuskoConfigPaths.containerURL.appendingPathComponent("MEGA", isDirectory: true)
    }

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "Lusko/\(version) (macOS)"
    }

    private init() {
        let store = LuskoKeychainSessionStore(service: LuskoMegaKeychainSpec.service(developerBuild: Self.isDeveloperBuild))
        self.store = store
        let basePath = Self.basePath
        let userAgent = Self.userAgent
        owner = LuskoMegaAccount(store: store, basePath: basePath, makeClient: {
            LuskoMegaClientFactory.make(basePath: basePath, userAgent: userAgent)
        })
    }

    var sdkLinked: Bool { LuskoMegaClientFactory.sdkLinked }

    /// The WebDAV server on the owner's SDK client (WP-H M2). nil in a build without the SDK.
    func webDavServer() -> LuskoMegaWebDavServing? {
        #if LUSKO_MEGA_SDK
        return (owner.liveClient() as? LuskoMegaSDKClient)?.webDavServer
        #else
        return nil
        #endif
    }

    func refreshSessions() {
        let accounts = LuskoCapturePlusService.shared.config.destinations.compactMap { destination -> String? in
            if case .mega(let mega) = destination { return mega.account }
            return nil
        }
        // Capture+ holds a claim on each account its destinations use (it never blocks sign-out).
        owner.replaceClaims(of: .capturePlus, accounts: Set(accounts))
        // Reads the Keychain only; it never builds the SDK client.
        var found: Set<String> = []
        for account in Set(accounts) where owner.hasStoredSession(account: account) { found.insert(account) }
        accountsWithSession = found
    }

    // MARK: Warm-up

    /// 30 s after launch, when a MEGA destination exists, resume the session so
    /// the first Send is warm. Never signs in anything new.
    func scheduleWarmUp() {
        guard sdkLinked, !warmUpScheduled else { return }
        warmUpScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            await self?.warmUp()
        }
    }

    private func warmUp() async {
        let config = LuskoCapturePlusService.shared.config
        guard LuskoCapturePlusService.shared.isInstalled,
              let account = config.destinations.compactMap({ destination -> String? in
                  if case .mega(let mega) = destination { return mega.account }
                  return nil
              }).first else { return }
        _ = await owner.warmUp(account: account)
    }

    // MARK: Sign-in sheet

    func signIn(email: String, password: String, code: String?) async -> LuskoMegaLoginStep {
        guard sdkLinked else { return .failed(.sdkNotLinked) }
        // One SDK session at a time, and never out from under a mount (the owner decides).
        let outcome = await owner.signIn(email: email, password: password, code: code)
        refreshSessions()
        LuskoCapturePlusService.shared.touch()
        switch outcome {
        case .step(let step): return step
        case .otherAccount: return .failed(.otherAccount)
        }
    }

    /// Resumes the stored session when the SDK is signed out.
    func ensureSignedIn(account: String) async -> Result<Void, LuskoMegaError> {
        let result = await owner.ensureSignedIn(account: account)
        if case .failure = result { refreshSessions() }
        return result
    }

    /// Signs the account out. A live Cloud Mount on it unmounts first, and a refusal keeps the session.
    @discardableResult
    func signOut(account: String) async -> LuskoMegaAccountSignOut {
        let outcome = await owner.signOut(account: account)
        refreshSessions()
        LuskoCapturePlusService.shared.touch()
        return outcome
    }

    /// Capture+ was just uninstalled: offer to remove the MEGA sign-in (the
    /// Keychain item and the SDK cache) with a confirmation. Keeping it leaves
    /// the destinations in the config, so installing again resumes.
    func offerSessionRemovalAfterUninstall() {
        refreshSessions()
        // A Cloud Mount that uses an account keeps its sign-in.
        let accounts = accountsWithSession.filter { owner.canRemoveSessionAfterUninstall(account: $0) }
        guard !accounts.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = LuskoCapturePlusStrings.megaUninstallTitle
        alert.informativeText = LuskoCapturePlusStrings.megaUninstallBody
        alert.addButton(withTitle: LuskoCapturePlusStrings.megaUninstallRemove)
        alert.addButton(withTitle: LuskoCapturePlusStrings.megaUninstallKeep)
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { for account in accounts { await signOut(account: account) } }
    }

    func rootFolder() async throws -> LuskoMegaFolder { try await owner.liveClient().rootFolder() }
    func childFolders(of parent: UInt64) async throws -> [LuskoMegaFolder] { try await owner.liveClient().childFolders(of: parent) }
    func createFolder(named name: String, in parent: UInt64) async throws -> LuskoMegaFolder {
        try await owner.liveClient().createFolder(named: name, in: parent)
    }

    /// Adds a MEGA destination for the account that just signed in.
    func addDestination(account: String, folder: LuskoMegaFolder?, exportLink: Bool = true) {
        LuskoCapturePlusService.shared.addMega(account: account, folder: folder, exportLink: exportLink)
        refreshSessions()
    }

    // MARK: Send

    func cancelSend() {
        activeSend?.cancel()
    }

    /// Sends `imageData` (PNG or JPEG) to a MEGA destination. Reports through the HUD; the image is
    /// never removed from the clipboard, and on a failure nothing is copied.
    func send(imageData: Data, name: String, to mega: LuskoMegaDestination,
              onFinish: @escaping (LuskoSendOutcome, LuskoMegaDestination?) -> Void) {
        guard activeSend == nil else {
            NSSound.beep()
            QuickToolHUD.show(icon: "exclamationmark.triangle", message: "A MEGA upload is already running")
            onFinish(.failed(.mega(.transient)), nil)
            return
        }
        let flow = LuskoMegaSendFlow(client: owner.liveClient(), login: owner.loginFlow(),
                                     tempRoot: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
        let sink = LuskoMegaSink(flow: flow, destination: mega, confirmLink: { await MainActor.run { Self.askLinkConfirmation() } })
        status = LuskoMegaStatus(text: LuskoCapturePlusStrings.megaConnecting, canCancel: true)
        activeSend = Task { [weak self] in
            let outcome = await sink.send(data: imageData, preferredName: name) { progress in
                Task { @MainActor in self?.apply(progress) }
            }
            await MainActor.run {
                guard let self else { return }
                self.status = nil
                self.activeSend = nil
                onFinish(outcome, sink.updatedDestination)
                if case .failed(.mega(.sessionExpired)) = outcome { self.refreshSessions() }
            }
        }
    }

    private func apply(_ progress: LuskoMegaProgress) {
        guard activeSend != nil else { return }
        switch progress {
        case .connecting: status = LuskoMegaStatus(text: LuskoCapturePlusStrings.megaConnecting, canCancel: true)
        case .uploading(let fraction):
            status = LuskoMegaStatus(text: String(format: LuskoCapturePlusStrings.megaUploadingFormat,
                                                  Int((fraction * 100).rounded())), canCancel: true)
        case .settling: status = LuskoMegaStatus(text: LuskoCapturePlusStrings.megaFinishing, canCancel: true)
        case .finishing: status = LuskoMegaStatus(text: LuskoCapturePlusStrings.megaFinishing, canCancel: true)
        case .linking: status = LuskoMegaStatus(text: LuskoCapturePlusStrings.megaLinking, canCancel: false)
        }
    }

    /// The first public link per destination asks once (T6).
    private static func askLinkConfirmation() -> Bool {
        let alert = NSAlert()
        alert.messageText = LuskoCapturePlusStrings.megaConfirmTitle
        alert.informativeText = LuskoCapturePlusStrings.megaConfirmBody
        alert.addButton(withTitle: LuskoCapturePlusStrings.megaConfirmCreate)
        alert.addButton(withTitle: LuskoCapturePlusStrings.megaConfirmSkip)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
