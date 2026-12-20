// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. Adapted from Dash (projects/dash/Dash/Core/Mega/MegaSDKClient.swift
// and MegaSDKSupport.swift @ 17e5ec3), same owner; the SDK is BSD-2-Clause
// (Vendor/mega-sdk/LICENSE). Cut down to the subset a foreground screenshot
// send needs: login with an optional 2FA code, resume, logout, folder browse
// and create, one upload with progress and cancel, thumbnails, export.
// Dropped: background media upload, the photo journal reconciliation.
// Changed: `Synchronization.Mutex`/`Atomic` need macOS 15 and Lusko targets 14,
// so NSLock; the SDK logger goes through `LuskoCapturePlusLog` (redaction).
//
// APP-ONLY and compiled ONLY when the SDK is linked (`-D LUSKO_MEGA_SDK`,
// set by build.sh when Vendor/build-macos/.complete exists). The unit-test
// binary never links this file (it is under `Live/`, below the glob depth).
//
// Threading: per-call delegates arrive on the MAIN queue by default; they only
// resume a continuation. Transfers use ONE global delegate on `.globalUtility`,
// routed by `transfer.appData` ("mixer:<uuid>"). Nothing here blocks the main
// thread, and the SDK object is thread-safe.

#if LUSKO_MEGA_SDK
import Foundation
import MEGASdk
import Network

final class LuskoMegaSDKClient: LuskoMegaClient, LuskoMegaSessionProbing, @unchecked Sendable {
    private enum Phase { case signedOut, authenticating, ready }

    private final class CancelBox: @unchecked Sendable {
        let token = MEGACancelToken()
        func cancel() { token.cancel() }
    }

    private struct Tracked {
        var tag: Int?
        var cancel: CancelBox?
        var waiter: LuskoOneShot<LuskoMegaUploadResult>?
        var progress: (@Sendable (Double) -> Void)?
        var lastProgressAt: Date?
        var cancelled = false
    }

    let sdk: MEGASdk
    let basePath: URL
    let gate = LuskoMegaTransferGate()
    private let lock = NSLock()
    private var phase: Phase = .signedOut
    private var transfers: [UUID: Tracked] = [:]
    private let router = TransferRouter()
    private let pathMonitor = NWPathMonitor()
    private var networkUp = true
    /// The WebDAV server on this SDK (WP-H M2), created on first use. Untagged transfers go to it.
    private var webDavStorage: LuskoMegaSDKWebDavServer?

    init(basePath: URL, userAgent: String) {
        self.basePath = basePath
        try? FileManager.default.createDirectory(at: basePath, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // MEGA no longer issues app keys; the SDK ignores this argument.
        guard let sdk = MEGASdk(appKey: "", userAgent: userAgent, basePath: basePath.path) else {
            preconditionFailure("MEGASdk init returned nil")
        }
        self.sdk = sdk
        router.client = self
        LuskoMegaSDKLogger.shared.install(on: sdk, level: Self.logLevel)
        sdk.add(router as MEGATransferDelegate, queueType: .globalUtility)
        sdk.add(router as MEGAGlobalDelegate, queueType: .globalUtility)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            self?.setNetwork(path.status == .satisfied)
        }
        pathMonitor.start(queue: DispatchQueue(label: "cloud.noet.lusko.mega.path", qos: .utility))
    }

    deinit { pathMonitor.cancel() }

    static var logLevel: MEGALogLevel {
        if let raw = ProcessInfo.processInfo.environment["LUSKO_MEGA_LOG_LEVEL"], let n = Int(raw),
           let level = MEGALogLevel(rawValue: n) { return level }
        return .warning
    }

    private func setNetwork(_ up: Bool) { lock.lock(); networkUp = up; lock.unlock() }
    private func isNetworkUp() -> Bool { lock.lock(); defer { lock.unlock() }; return networkUp }
    private func setPhase(_ value: Phase) { lock.lock(); phase = value; lock.unlock() }
    private func currentPhase() -> Phase { lock.lock(); defer { lock.unlock() }; return phase }

    private func requireNetwork() throws {
        // The SDK retries an offline request forever; report it at once instead.
        if !isNetworkUp() { throw LuskoMegaError.network }
    }

    private func requireReady() throws {
        guard case .ready = currentPhase() else { throw LuskoMegaError.notSignedIn }
    }

    // MARK: Auth

    func login(email: String, password: String, pin: String?) async throws -> LuskoMegaSession {
        try requireNetwork()
        beginAuthentication()
        do {
            if let pin {
                _ = try await perform(.loginWithPIN) { [sdk] d in
                    sdk.multiFactorAuthLogin(withEmail: email, password: password, pin: pin, delegate: d)
                }
            } else {
                _ = try await perform(.login) { [sdk] d in
                    sdk.login(withEmail: email, password: password, delegate: d)
                }
            }
            return try await finishAuthentication()
        } catch {
            failAuthentication()
            throw error
        }
    }

    func resume(sessionToken: String) async throws -> LuskoMegaSession {
        if case .ready = currentPhase(), let email = sdk.myEmail, sdk.dumpSession() == sessionToken {
            return LuskoMegaSession(token: sessionToken, email: email)
        }
        try requireNetwork()
        beginAuthentication()
        do {
            _ = try await perform(.resume) { [sdk] d in sdk.fastLogin(withSession: sessionToken, delegate: d) }
            return try await finishAuthentication()
        } catch {
            failAuthentication()
            throw error
        }
    }

    func logout() async {
        if case .signedOut = currentPhase() {} else {
            var done = false
            if isNetworkUp() {
                // Invalidates the session server-side; bounded so a dead network cannot hang sign-out.
                done = (try? await perform(.resume, timeout: .seconds(15)) { [sdk] d in sdk.logout(with: d) }) != nil
            }
            if !done {
                _ = try? await perform(.resume, timeout: .seconds(15)) { [sdk] d in sdk.localLogout(with: d) }
            }
        }
        let waiters: [LuskoOneShot<LuskoMegaUploadResult>] = {
            lock.lock(); defer { lock.unlock() }
            phase = .signedOut
            let pending = transfers.values.compactMap(\.waiter)
            transfers = [:]
            return pending
        }()
        gate.fail(LuskoMegaError.notSignedIn)
        gate.reset()
        waiters.forEach { $0.resume(.failure(LuskoMegaError.notSignedIn)) }
    }

    func accountEmail() async -> String? {
        guard case .ready = currentPhase() else { return nil }
        return sdk.myEmail
    }

    // MARK: Session health (WP-H/MEGA M4)

    /// `.expired` when the client was signed in and the SDK no longer is: MEGA answered -15 (ESID) and the
    /// SDK dropped the session on its own. `isLoggedIn` is the SDK's own answer and needs no request.
    func sessionState() -> LuskoMegaSessionState {
        switch currentPhase() {
        case .signedOut, .authenticating: return .signedOut
        case .ready: return sdk.isLoggedIn() == 0 ? .expired : .ok
        }
    }

    /// After wake or a network change (§3.4): the SDK retries what is waiting on a connection.
    func retryConnections() {
        sdk.retryPendingConnections()
    }

    private func beginAuthentication() {
        setPhase(.authenticating)
        gate.reset()
    }

    /// After login/fastLogin: fetch the node tree and capture the session. The
    /// upload gate opens later, on `EventNodesCurrent`.
    private func finishAuthentication() async throws -> LuskoMegaSession {
        _ = try await perform(.resume) { [sdk] d in sdk.fetchNodes(with: d) }
        guard let token = sdk.dumpSession(), let email = sdk.myEmail else {
            throw LuskoMegaError.server(code: -1)
        }
        setPhase(.ready)
        return LuskoMegaSession(token: token, email: email)
    }

    private func failAuthentication() {
        setPhase(.signedOut)
        gate.fail(LuskoMegaError.notSignedIn)
    }

    // MARK: Folders

    func rootFolder() async throws -> LuskoMegaFolder {
        try requireReady()
        guard let root = sdk.rootNode else { throw LuskoMegaError.notSignedIn }
        return makeFolder(root, path: "/")
    }

    func childFolders(of parent: UInt64) async throws -> [LuskoMegaFolder] {
        try requireReady()
        guard let node = sdk.node(forHandle: parent), node.isFolder() || node.type == .root else {
            throw LuskoMegaError.folderGone
        }
        let list = sdk.children(forParent: node, order: MEGASortOrderType.defaultAsc.rawValue)
        var folders: [LuskoMegaFolder] = []
        for i in 0..<list.size {
            guard let child = list.node(at: i), child.isFolder() else { continue }
            folders.append(makeFolder(child, path: nil))
        }
        return folders.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func folder(handle: UInt64) async throws -> LuskoMegaFolder? {
        try requireReady()
        return liveFolderNode(handle: handle).map { makeFolder($0, path: nil) }
    }

    func folder(path: String) async throws -> LuskoMegaFolder? {
        try requireReady()
        if path == "/" { return try await rootFolder() }
        guard let node = sdk.node(forPath: path), node.isFolder(), !sdk.isNode(inRubbish: node) else { return nil }
        return makeFolder(node, path: nil)
    }

    func createFolder(named name: String, in parent: UInt64) async throws -> LuskoMegaFolder {
        try requireReady()
        guard let parentNode = sdk.node(forHandle: parent) else { throw LuskoMegaError.folderGone }
        let handle = try await perform(.folder) { [sdk] d in
            sdk.createFolder(withName: name, parent: parentNode, delegate: d)
        } extract: { $0.nodeHandle }
        guard let node = sdk.node(forHandle: handle) else { throw LuskoMegaError.folderGone }
        return makeFolder(node, path: nil)
    }

    func fileExists(named name: String, in parent: UInt64) async throws -> Bool {
        try requireReady()
        guard let parentNode = sdk.node(forHandle: parent) else { throw LuskoMegaError.folderGone }
        if let existing = sdk.childNode(forParent: parentNode, name: name), !sdk.isNode(inRubbish: existing) {
            return true
        }
        return false
    }

    /// A folder node that still exists outside the Rubbish Bin.
    private func liveFolderNode(handle: UInt64) -> MEGANode? {
        guard let node = sdk.node(forHandle: handle) else { return nil }
        if node.type == .root { return node }
        guard node.isFolder(), !sdk.isNode(inRubbish: node) else { return nil }
        return node
    }

    private func makeFolder(_ node: MEGANode, path: String?) -> LuskoMegaFolder {
        let resolvedPath = path ?? sdk.nodePath(for: node) ?? "/"
        let name = node.type == .root ? "Cloud Drive" : (node.name ?? "")
        return LuskoMegaFolder(handle: node.handle, name: name, path: resolvedPath)
    }

    // MARK: Upload

    func waitUntilReady() async throws {
        try requireReady()
        try await gate.waitUntilOpen()
    }

    func upload(_ request: LuskoMegaUploadRequest,
                progress: @escaping @Sendable (Double) -> Void) async throws -> LuskoMegaUploadResult {
        if Task.isCancelled { throw LuskoMegaError.cancelled }
        try requireReady()
        // No upload before the SDK has re-queued its persisted transfers
        // (EventNodesCurrent); this is also where a cold first sign-in waits.
        try await gate.waitUntilOpen()
        if Task.isCancelled { throw LuskoMegaError.cancelled }
        guard let parent = liveFolderNode(handle: request.parent) else { throw LuskoMegaError.folderGone }
        if sdk.accessLevel(for: parent).rawValue < MEGAShareType.accessReadWrite.rawValue {
            throw LuskoMegaError.folderNotWritable
        }
        guard FileManager.default.fileExists(atPath: request.localFile.path) else {
            throw LuskoMegaError.localFileMissing
        }

        let appData = LuskoMegaAppData.make(request.id)
        let finished: LuskoMegaUploadResult = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<LuskoMegaUploadResult, Error>) in
                let shot = LuskoOneShot(continuation)
                let box = CancelBox()
                lock.lock()
                transfers[request.id] = Tracked(cancel: box, waiter: shot, progress: progress)
                lock.unlock()
                let options = MEGAUploadOptions(fileName: request.fileName,
                                                mtime: Int64(Date().timeIntervalSince1970), appData: appData)
                sdk.startUpload(withLocalPath: request.localFile.path, parent: parent,
                                cancelToken: box.token, options: options)
                // onCancel already ran if the task was cancelled before the waiter existed.
                if Task.isCancelled { cancelTransfer(id: request.id) }
            }
        } onCancel: {
            self.cancelTransfer(id: request.id)
        }

        // The node exists on MEGA. Attach the thumbnail and preview; a failure
        // here never fails the send.
        if let node = sdk.node(forHandle: finished.node) {
            await attach(to: node, request: request)
        }
        return finished
    }

    func exportLink(node handle: UInt64) async throws -> String {
        try requireReady()
        guard let node = sdk.node(forHandle: handle) else { throw LuskoMegaError.folderGone }
        let link: String? = try await perform(.upload) { [sdk] d in sdk.export(node, delegate: d) } extract: { $0.link }
        guard let link else { throw LuskoMegaError.linkInvalid }
        return link
    }

    private func attach(to node: MEGANode, request: LuskoMegaUploadRequest) async {
        if !node.hasThumbnail(), let file = request.thumbnail {
            do {
                _ = try await perform(.upload) { [sdk] d in sdk.setThumbnailNode(node, sourceFilePath: file.path, delegate: d) }
            } catch {
                LuskoCapturePlusLog.line("mega thumbnail attach failed: \(error)")
            }
        }
        if !node.hasPreview(), let file = request.preview {
            do {
                _ = try await perform(.upload) { [sdk] d in sdk.setPreviewNode(node, sourceFilePath: file.path, delegate: d) }
            } catch {
                LuskoCapturePlusLog.line("mega preview attach failed: \(error)")
            }
        }
    }

    private func cancelTransfer(id: UUID) {
        let (tag, box, waiter): (Int?, CancelBox?, LuskoOneShot<LuskoMegaUploadResult>?) = {
            lock.lock(); defer { lock.unlock() }
            guard var tracked = transfers[id] else { return (nil, nil, nil) }
            tracked.cancelled = true
            let waiter = tracked.waiter
            tracked.waiter = nil
            tracked.progress = nil
            transfers[id] = tracked
            return (tracked.tag, tracked.cancel, waiter)
        }()
        box?.cancel()
        if let tag { sdk.cancelTransfer(byTag: tag) }
        waiter?.resume(.failure(LuskoMegaError.cancelled))
    }

    // MARK: WebDAV server (WP-H M2)

    /// The WebDAV server that runs on this client's SDK. One per process, like the SDK itself.
    var webDavServer: LuskoMegaWebDavServing {
        lock.lock(); defer { lock.unlock() }
        if let webDavStorage { return webDavStorage }
        let created = LuskoMegaSDKWebDavServer(sdk: sdk)
        webDavStorage = created
        return created
    }

    // MARK: Transfer routing (called by TransferRouter)

    /// A transfer with no `mixer:` tag: the SDK's own server work (its PUT and GET).
    fileprivate func foreignTransfer(_ event: LuskoMegaWebDavTally.Event) {
        let server: LuskoMegaSDKWebDavServer? = {
            lock.lock(); defer { lock.unlock() }
            return webDavStorage
        }()
        server?.receive(event)
    }

    fileprivate func nodesCurrent() {
        guard !gate.isOpen, !{ lock.lock(); defer { lock.unlock() }; if case .signedOut = phase { return true }; return false }() else { return }
        var resumed: [LuskoMegaTransferGate.Resumed] = []
        let list = sdk.uploadTransfers
        for i in 0..<list.size {
            guard let transfer = list.transfer(at: i), !transfer.isFinished else { continue }
            resumed.append(LuskoMegaTransferGate.Resumed(tag: transfer.tag, appData: transfer.appData))
        }
        // Resumed `mixer:` transfers are cancelled, never completed.
        for tag in gate.nodesCurrent(resumed: resumed) { sdk.cancelTransfer(byTag: tag) }
        LuskoCapturePlusLog.line("mega node tree current; cancelled stale transfers: \(LuskoMegaTransferGate.staleTags(in: resumed).count)")
    }

    fileprivate func transferStarted(id: UUID, tag: Int) {
        let cancelNow: Bool = {
            lock.lock(); defer { lock.unlock() }
            guard var tracked = transfers[id] else { return false }
            tracked.tag = tag
            transfers[id] = tracked
            return tracked.cancelled
        }()
        if cancelNow { sdk.cancelTransfer(byTag: tag) }
    }

    fileprivate func transferProgress(id: UUID, transferred: Int64, total: Int64) {
        guard total > 0 else { return }
        let fraction = min(1, max(0, Double(transferred) / Double(total)))
        let now = Date()
        let callback: (@Sendable (Double) -> Void)? = {
            lock.lock(); defer { lock.unlock() }
            guard var tracked = transfers[id], let progress = tracked.progress else { return nil }
            if let last = tracked.lastProgressAt, now.timeIntervalSince(last) < 0.1, fraction < 1 { return nil }
            tracked.lastProgressAt = now
            transfers[id] = tracked
            return progress
        }()
        callback?(fraction)
    }

    fileprivate func transferFinished(id: UUID, node: UInt64, code: Int) {
        let waiter: LuskoOneShot<LuskoMegaUploadResult>? = {
            lock.lock(); defer { lock.unlock() }
            return transfers.removeValue(forKey: id)?.waiter
        }()
        if code == 0 {
            waiter?.resume(.success(LuskoMegaUploadResult(node: node)))
        } else if code == MEGAErrorType.apiEIncomplete.rawValue {
            waiter?.resume(.failure(LuskoMegaError.cancelled))   // EINCOMPLETE = a cancelled transfer
        } else {
            waiter?.resume(.failure(LuskoMegaErrorMapper.map(code: code, context: .upload)))
        }
    }

    /// Temporary errors are retried by the SDK; the ones that will not heal by
    /// retrying (quota, block, session) end the attempt.
    fileprivate func transferTemporaryError(id: UUID, code: Int) {
        let mapped = LuskoMegaErrorMapper.map(code: code, context: .upload)
        switch mapped {
        case .overQuota, .accountBlocked, .sessionExpired: break
        default: return
        }
        let (tag, waiter): (Int?, LuskoOneShot<LuskoMegaUploadResult>?) = {
            lock.lock(); defer { lock.unlock() }
            guard var tracked = transfers[id] else { return (nil, nil) }
            let waiter = tracked.waiter
            tracked.waiter = nil
            tracked.progress = nil
            tracked.cancelled = true
            transfers[id] = tracked
            return (tracked.tag, waiter)
        }()
        if let tag { sdk.cancelTransfer(byTag: tag) }
        waiter?.resume(.failure(mapped))
    }

    // MARK: Request bridging

    private func perform(_ context: LuskoMegaCallContext, timeout: Duration? = nil,
                         _ start: (MEGARequestDelegate) -> Void) async throws {
        _ = try await perform(context, timeout: timeout, start, extract: { _ in 0 })
    }

    /// Runs one SDK request and returns a Sendable value extracted from its
    /// MEGARequest. Resumed exactly once (finish, or the optional timeout).
    private func perform<T: Sendable>(_ context: LuskoMegaCallContext, timeout: Duration? = nil,
                                      _ start: (MEGARequestDelegate) -> Void,
                                      extract: @escaping @Sendable (MEGARequest) -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let shot = LuskoOneShot(continuation)
            let delegate = LuskoMegaRequestDelegate { request, code in
                if code == 0 {
                    shot.resume(.success(extract(request)))
                } else {
                    shot.resume(.failure(LuskoMegaErrorMapper.map(code: code, context: context)))
                }
            }
            if let timeout {
                Task {
                    try? await Task.sleep(for: timeout)
                    shot.resume(.failure(LuskoMegaError.network))
                }
            }
            start(delegate)
        }
    }
}

// MARK: - Delegates

/// One-shot request delegate. The binding retains it until the request finishes.
private final class LuskoMegaRequestDelegate: NSObject, MEGARequestDelegate, @unchecked Sendable {
    typealias Finish = @Sendable (_ request: MEGARequest, _ code: Int) -> Void
    private let onFinish: Finish
    init(onFinish: @escaping Finish) { self.onFinish = onFinish }

    func onRequestFinish(_ api: MEGASdk, request: MEGARequest, error: MEGAError) {
        onFinish(request, error.type.rawValue)
    }
}

/// Single transfer delegate (routed by appData) and global delegate
/// (`EventNodesCurrent`), registered with `.globalUtility`.
private final class TransferRouter: NSObject, MEGATransferDelegate, MEGAGlobalDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private weak var clientRef: LuskoMegaSDKClient?

    var client: LuskoMegaSDKClient? {
        get { lock.lock(); defer { lock.unlock() }; return clientRef }
        set { lock.lock(); clientRef = newValue; lock.unlock() }
    }

    func onTransferStart(_ api: MEGASdk, transfer: MEGATransfer) {
        guard let id = LuskoMegaAppData.parse(transfer.appData) else {
            client?.foreignTransfer(.started(tag: transfer.tag, isUpload: transfer.type == .upload))
            return
        }
        guard transfer.type == .upload else { return }
        client?.transferStarted(id: id, tag: transfer.tag)
    }

    func onTransferUpdate(_ api: MEGASdk, transfer: MEGATransfer) {
        guard transfer.type == .upload, let id = LuskoMegaAppData.parse(transfer.appData) else { return }
        client?.transferProgress(id: id, transferred: transfer.transferredBytes, total: transfer.totalBytes)
    }

    func onTransferFinish(_ api: MEGASdk, transfer: MEGATransfer, error: MEGAError) {
        guard let id = LuskoMegaAppData.parse(transfer.appData) else {
            client?.foreignTransfer(.finished(tag: transfer.tag, isUpload: transfer.type == .upload,
                                              code: error.type.rawValue))
            return
        }
        guard transfer.type == .upload else { return }
        client?.transferFinished(id: id, node: transfer.nodeHandle, code: error.type.rawValue)
    }

    func onTransferTemporaryError(_ api: MEGASdk, transfer: MEGATransfer, error: MEGAError) {
        guard let id = LuskoMegaAppData.parse(transfer.appData) else {
            client?.foreignTransfer(.temporaryError(tag: transfer.tag, isUpload: transfer.type == .upload,
                                                    code: error.type.rawValue))
            return
        }
        guard transfer.type == .upload else { return }
        client?.transferTemporaryError(id: id, code: error.type.rawValue)
    }

    func onEvent(_ api: MEGASdk, event: MEGAEvent) {
        if event.type == .nodesCurrent { client?.nodesCurrent() }
    }
}

/// Routes SDK log lines through the redacting funnel. The SDK logger is
/// process-global, so it is registered once.
final class LuskoMegaSDKLogger: NSObject, MEGALoggerDelegate, @unchecked Sendable {
    static let shared = LuskoMegaSDKLogger()
    private let lock = NSLock()
    private var installed = false

    func install(on sdk: MEGASdk, level: MEGALogLevel) {
        lock.lock()
        let first = !installed
        installed = true
        lock.unlock()
        guard first else { return }
        MEGASdk.setLogLevel(level)
        sdk.add(self)
    }

    func log(withTime time: String, logLevel: MEGALogLevel, source: String, message: String) {
        LuskoCapturePlusLog.line("sdk[\(logLevel.rawValue)]: \(message)")
    }
}
#endif
