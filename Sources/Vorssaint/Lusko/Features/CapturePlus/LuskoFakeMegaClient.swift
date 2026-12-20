// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. Adapted from Dash (projects/dash/Dash/Core/Mega/FakeMegaClient.swift
// @ 17e5ec3), same owner, trimmed to the subset in `LuskoMegaClient`.
//
// TEST-LINKED. An in-memory MEGA account that behaves the way the real one was
// MEASURED to behave: login without a code answers -26 when the account has
// 2FA, a wrong code answers -5, an upload waits for the restore gate, and a
// cancel that arrives as the transfer completes still completes it. It exists
// so the sign-in, session and send logic can be proven without a network.

import Foundation

final class LuskoFakeMegaClient: LuskoMegaClient, @unchecked Sendable {
    struct LoginCall: Equatable { var email: String; var password: String; var pin: String? }
    struct UploadCall: Equatable { var name: String; var parent: UInt64; var hadThumbnail: Bool; var hadPreview: Bool }

    // Configuration (set before use).
    var email = "tester@example.com"
    var password = "right-password"
    /// nil = the account has no 2FA.
    var pin: String? = "123456"
    var sessionToken = "FAKE-SESSION-TOKEN-1"
    var linkToReturn = "https://mega.nz/file/AbCd1234#KeyKey_-9"
    var networkUp = true
    /// Error to answer `resume` with instead of signing in (nil = succeed).
    var resumeError: LuskoMegaError?
    var uploadError: LuskoMegaError?
    /// Upload waits until `releaseUpload()` or cancellation.
    var holdUpload = false
    /// A cancel that arrives while held still lets the transfer complete.
    var completeDespiteCancel = false
    /// How long `createFolder` takes (MEGA holds the first node change after a cold sign-in).
    var createFolderDelay: TimeInterval = 0
    /// When false, the gate stays closed until a test calls `simulateNodesCurrent`.
    var opensGateOnSignIn = true

    let gate = LuskoMegaTransferGate()

    private let lock = NSLock()
    private var signedInEmail: String?
    private var nextHandle: UInt64 = 100
    private var folders: [LuskoMegaFolder] = []
    private var files: [String: Set<String>] = [:]   // parent handle -> names (keyed by decimal string)
    private var released = false

    // Observations.
    private(set) var loginCalls: [LoginCall] = []
    private(set) var resumeTokens: [String] = []
    private(set) var logoutCalls = 0
    private(set) var uploads: [UploadCall] = []
    private(set) var exportedNodes: [UInt64] = []
    private(set) var tokenFired = false
    private(set) var startedUploads = 0
    private(set) var cancelledTags: [Int] = []
    /// POSIX permission bits of the local file and its directory, seen at upload time.
    private(set) var observedModes: [(file: Int, directory: Int)] = []
    private(set) var observedBytes: [Int] = []

    init() {
        folders = [LuskoMegaFolder(handle: 1, name: "Cloud Drive", path: "/")]
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    var loggedInAccount: String? { locked { signedInEmail } }
    var folderPaths: [String] { locked { folders.map(\.path) } }

    func releaseUpload() { locked { released = true } }

    func simulateNodesCurrent(resumed: [LuskoMegaTransferGate.Resumed]) {
        let stale = gate.nodesCurrent(resumed: resumed)
        locked { cancelledTags.append(contentsOf: stale) }
    }

    func addFolder(path: String) {
        locked {
            if folders.contains(where: { $0.path == path }) { return }
            nextHandle += 1
            folders.append(LuskoMegaFolder(handle: nextHandle, name: (path as NSString).lastPathComponent, path: path))
        }
    }

    func addFile(named name: String, inFolder handle: UInt64) {
        _ = locked { files["\(handle)", default: []].insert(name) }
    }

    // MARK: Auth

    private func signIn() {
        locked { signedInEmail = email }
        gate.reset()
        if opensGateOnSignIn { _ = gate.nodesCurrent(resumed: []) }
    }

    func login(email: String, password: String, pin: String?) async throws -> LuskoMegaSession {
        locked { loginCalls.append(LoginCall(email: email, password: password, pin: pin)) }
        // The real SDK's logger echoes request text through the same funnel; a test
        // proves the funnel scrubs what the flow registered as secret.
        LuskoCapturePlusLog.line("sdk: login request for \(email) password=\(password) pin \(pin ?? "-") raw \(password)")
        guard locked({ networkUp }) else { throw LuskoMegaError.network }
        guard email.lowercased() == self.email, password == self.password else {
            throw LuskoMegaErrorMapper.map(code: -9, context: pin == nil ? .login : .loginWithPIN)
        }
        if let required = self.pin {
            guard let pin else { throw LuskoMegaErrorMapper.map(code: -26, context: .login) }
            guard pin == required else { throw LuskoMegaErrorMapper.map(code: -5, context: .loginWithPIN) }
        }
        signIn()
        return LuskoMegaSession(token: sessionToken, email: self.email)
    }

    func resume(sessionToken: String) async throws -> LuskoMegaSession {
        locked { resumeTokens.append(sessionToken) }
        guard locked({ networkUp }) else { throw LuskoMegaError.network }
        if let resumeError { throw resumeError }
        guard sessionToken == self.sessionToken else { throw LuskoMegaErrorMapper.map(code: -15, context: .resume) }
        signIn()
        return LuskoMegaSession(token: self.sessionToken, email: email)
    }

    func logout() async {
        locked { logoutCalls += 1; signedInEmail = nil }
        gate.reset()
    }

    func accountEmail() async -> String? { loggedInAccount }

    // MARK: Folders

    func rootFolder() async throws -> LuskoMegaFolder { locked { folders[0] } }

    func childFolders(of parent: UInt64) async throws -> [LuskoMegaFolder] {
        let parentPath = locked { folders.first { $0.handle == parent }?.path }
        guard let parentPath else { throw LuskoMegaError.folderGone }
        return locked {
            folders.filter { candidate in
                candidate.path != "/" && (candidate.path as NSString).deletingLastPathComponent
                    == (parentPath == "/" ? "/" : parentPath)
            }
        }
    }

    func folder(handle: UInt64) async throws -> LuskoMegaFolder? { locked { folders.first { $0.handle == handle } } }
    func folder(path: String) async throws -> LuskoMegaFolder? { locked { folders.first { $0.path == path } } }

    func createFolder(named name: String, in parent: UInt64) async throws -> LuskoMegaFolder {
        if createFolderDelay > 0 { try await Task.sleep(nanoseconds: UInt64(createFolderDelay * 1_000_000_000)) }
        return try locked {
            guard let parentFolder = folders.first(where: { $0.handle == parent }) else { throw LuskoMegaError.folderGone }
            nextHandle += 1
            let path = parentFolder.path == "/" ? "/\(name)" : "\(parentFolder.path)/\(name)"
            let created = LuskoMegaFolder(handle: nextHandle, name: name, path: path)
            folders.append(created)
            return created
        }
    }

    func fileExists(named name: String, in parent: UInt64) async throws -> Bool {
        locked { files["\(parent)", default: []].contains(name) }
    }

    // MARK: Upload

    func waitUntilReady() async throws {
        try await gate.waitUntilOpen()
    }

    func upload(_ request: LuskoMegaUploadRequest,
                progress: @escaping @Sendable (Double) -> Void) async throws -> LuskoMegaUploadResult {
        if Task.isCancelled { throw LuskoMegaError.cancelled }
        try await gate.waitUntilOpen()
        if let uploadError { throw uploadError }
        locked {
            startedUploads += 1
            uploads.append(UploadCall(name: request.fileName, parent: request.parent,
                                      hadThumbnail: request.thumbnail != nil, hadPreview: request.preview != nil))
        }
        let mode = { (url: URL) -> Int in
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? -1
        }
        let bytes = ((try? Data(contentsOf: request.localFile))?.count) ?? -1
        locked {
            observedModes.append((mode(request.localFile), mode(request.localFile.deletingLastPathComponent())))
            observedBytes.append(bytes)
        }
        progress(0.5)
        if holdUpload {
            await withTaskCancellationHandler {
                while !locked({ released }) { try? await Task.sleep(nanoseconds: 2_000_000) }
            } onCancel: {
                locked { tokenFired = true; released = true }
            }
            if Task.isCancelled && !completeDespiteCancel { throw LuskoMegaError.cancelled }
        }
        progress(1)
        return locked {
            nextHandle += 1
            files["\(request.parent)", default: []].insert(request.fileName)
            return LuskoMegaUploadResult(node: nextHandle)
        }
    }

    func exportLink(node: UInt64) async throws -> String {
        locked { exportedNodes.append(node) }
        return linkToReturn
    }
}
