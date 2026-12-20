// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1b. One Send to MEGA (docs/lusko/WPG-SHOTTR.md §5.3.6, §5.4,
// MC7, MC8, MC11, MC15).
//
// TEST-LINKED and PURE: it sees only `LuskoMegaClient`. In order:
//
//   1. signed in? If not, resume from the stored session (a dead one is
//      deleted by the login flow);
//   2. THE ACCOUNT MUST BE THE DESTINATION'S (T5). A session for another
//      account refuses the send before any byte moves;
//   3. the folder, by handle (or the default path, created on first use). A
//      folder that is gone is reported, never replaced by another;
//   4. a name no file in that folder already has (MEGA versions a same-named
//      upload over the old file; Lusko never overwrites);
//   5. the capture is written to a 0700 temp directory (file 0600) that is
//      removed on every exit path, and uploaded;
//   6. A CANCEL ENDS IT. The Task is checked before the link is made, so a
//      cancel that arrives as the transfer completes still never exports;
//   7. THE LINK IS MADE ONLY WHEN THE DESTINATION'S SWITCH IS ON AND THE USER
//      HAS CONFIRMED ONCE (T6), and is placed in the outcome only if it is a
//      well-formed `https://mega.nz/file/<id>#<key>`.

import Foundation

/// What the UI shows while a send runs.
enum LuskoMegaProgress: Equatable, Sendable {
    case connecting
    /// A step before the first byte (creating the folder, waiting for the SDK to
    /// settle) is taking long: MEGA holds the first node change after a cold
    /// sign-in for minutes (Dash: 161 to 241 s). Shown as "Finishing on MEGA..."
    /// and cancellable; nothing has been uploaded.
    case settling
    case uploading(Double)
    /// All bytes sent; MEGA has not yet confirmed the node. After a cold sign-in
    /// this can take minutes (Dash measured 161 to 241 s).
    case finishing
    case linking
}

struct LuskoMegaSendResult: Sendable {
    var outcome: LuskoSendOutcome
    /// The destination with anything learned during the send (the folder handle
    /// after first use, the link confirmation), for the caller to persist.
    var updated: LuskoMegaDestination?
}

final class LuskoMegaSendFlow: @unchecked Sendable {
    private let client: LuskoMegaClient
    private let login: LuskoMegaLoginFlow
    private let tempRoot: URL
    /// A step that takes longer than this reports `.settling`.
    private let settleNoticeAfter: TimeInterval

    init(client: LuskoMegaClient, login: LuskoMegaLoginFlow, tempRoot: URL, settleNoticeAfter: TimeInterval = 3) {
        self.client = client
        self.login = login
        self.tempRoot = tempRoot
        self.settleNoticeAfter = settleNoticeAfter
    }

    /// Runs `operation`; if it is still running after `settleNoticeAfter`
    /// seconds, reports `.settling` once. Cancelling the caller cancels it.
    private func withSettlingNotice<T: Sendable>(_ progress: @escaping @Sendable (LuskoMegaProgress) -> Void,
                                                 _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let notice = Task {
            try? await Task.sleep(nanoseconds: UInt64(settleNoticeAfter * 1_000_000_000))
            if !Task.isCancelled { progress(.settling) }
        }
        defer { notice.cancel() }
        return try await operation()
    }

    func send(data: Data, preferredName: String, destination: LuskoMegaDestination,
              confirmLink: @escaping @Sendable () async -> Bool,
              progress: @escaping @Sendable (LuskoMegaProgress) -> Void) async -> LuskoMegaSendResult {
        do {
            return try await perform(data: data, preferredName: preferredName, destination: destination,
                                     confirmLink: confirmLink, progress: progress)
        } catch let error as LuskoMegaError {
            LuskoCapturePlusLog.line("mega send failed: \(error)")
            return LuskoMegaSendResult(outcome: .failed(.mega(error)), updated: nil)
        } catch is CancellationError {
            return LuskoMegaSendResult(outcome: .failed(.mega(.cancelled)), updated: nil)
        } catch {
            return LuskoMegaSendResult(outcome: .failed(.mega(.server(code: -1))), updated: nil)
        }
    }

    private func perform(data: Data, preferredName: String, destination: LuskoMegaDestination,
                         confirmLink: @escaping @Sendable () async -> Bool,
                         progress: @escaping @Sendable (LuskoMegaProgress) -> Void) async throws -> LuskoMegaSendResult {
        progress(.connecting)
        var updated = destination

        // 1 + 2. Signed in, as the right account.
        var signedInAs = await client.accountEmail()
        if signedInAs == nil {
            switch await login.resume(account: destination.account) {
            case .success(let email): signedInAs = email
            case .failure(let error): throw error
            }
        }
        guard let signedInAs, LuskoMegaKeychainSpec.account(forEmail: signedInAs) == destination.account else {
            throw LuskoMegaError.otherAccount
        }
        try checkCancelled()

        // 3. Folder.
        let folder = try await withSettlingNotice(progress) { try await self.resolveFolder(destination) }
        updated.folderHandle = folder.handle
        updated.folderPath = folder.path
        try checkCancelled()

        // 4. A free name.
        let name = LuskoSendNaming.sanitized(preferredName, fallbackStem: "Screenshot",
                                             fileExtension: LuskoSendNaming.outputExtension(of: preferredName))
        let remoteName = try await freeName(name, in: folder.handle)

        // 4b. After a cold sign-in the first upload waits minutes for MEGA to
        // settle the account. Say so, and stay cancellable.
        try await withSettlingNotice(progress) { try await self.client.waitUntilReady() }
        try checkCancelled()

        // 5. Temp copy, upload.
        let workDirectory = try makeWorkDirectory()
        defer { try? FileManager.default.removeItem(at: workDirectory) }
        let file = workDirectory.appendingPathComponent(remoteName)
        try Self.writePrivateFile(data, to: file)
        var thumbnailURL: URL?
        var previewURL: URL?
        if let pair = LuskoMegaThumbnails.make(from: data) {
            let thumb = workDirectory.appendingPathComponent("thumb.jpg")
            let preview = workDirectory.appendingPathComponent("preview.jpg")
            if (try? Self.writePrivateFile(pair.thumbnail, to: thumb)) != nil { thumbnailURL = thumb }
            if (try? Self.writePrivateFile(pair.preview, to: preview)) != nil { previewURL = preview }
        }
        let request = LuskoMegaUploadRequest(id: UUID(), localFile: file, fileName: remoteName,
                                             parent: folder.handle, thumbnail: thumbnailURL, preview: previewURL)
        let uploaded = try await client.upload(request) { fraction in
            progress(fraction >= 1 ? .finishing : .uploading(fraction))
        }

        // 6. Cancel ends it, even when the transfer finished first.
        try checkCancelled()

        // 7. The link.
        guard destination.exportLink else {
            return LuskoMegaSendResult(outcome: .uploaded(folderPath: folder.path, link: nil), updated: updated)
        }
        if !destination.linkConfirmed {
            guard await confirmLink() else {
                return LuskoMegaSendResult(outcome: .uploaded(folderPath: folder.path, link: nil), updated: updated)
            }
            updated.linkConfirmed = true
        }
        try checkCancelled()
        progress(.linking)
        let link = try await client.exportLink(node: uploaded.node)
        guard LuskoMegaLink.isValidFileLink(link) else { throw LuskoMegaError.linkInvalid }
        return LuskoMegaSendResult(outcome: .uploaded(folderPath: folder.path, link: link), updated: updated)
    }

    private func checkCancelled() throws {
        if Task.isCancelled { throw LuskoMegaError.cancelled }
    }

    // MARK: Folder and name

    private func resolveFolder(_ destination: LuskoMegaDestination) async throws -> LuskoMegaFolder {
        if let handle = destination.folderHandle {
            guard let folder = try await client.folder(handle: handle) else { throw LuskoMegaError.folderGone }
            return folder
        }
        // Never picked: the default folder, created on first use.
        if let existing = try await client.folder(path: destination.folderPath) { return existing }
        var current = try await client.rootFolder()
        for component in destination.folderPath.split(separator: "/").map(String.init) {
            let path = current.path == "/" ? "/\(component)" : "\(current.path)/\(component)"
            if let existing = try await client.folder(path: path) {
                current = existing
            } else {
                current = try await client.createFolder(named: component, in: current.handle)
            }
        }
        return current
    }

    /// `name`, or `stem 2.png`, `stem 3.png` ... when the folder already has it.
    private func freeName(_ name: String, in parent: UInt64) async throws -> String {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for counter in 1...999 {
            let candidate = counter == 1 ? name : (ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)")
            if try await !client.fileExists(named: candidate, in: parent) { return candidate }
        }
        throw LuskoMegaError.server(code: -1)
    }

    // MARK: Temp files

    private func makeWorkDirectory() throws -> URL {
        let root = tempRoot.appendingPathComponent("lusko-send", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return directory
    }

    static func writePrivateFile(_ data: Data, to url: URL) throws {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw LuskoMegaError.localFileMissing }
        defer { close(descriptor) }
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = raw.count
            while remaining > 0 {
                let written = write(descriptor, pointer, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                pointer += written
                remaining -= written
            }
            return true
        }
        guard ok else { throw LuskoMegaError.localFileMissing }
    }
}

/// The async-sink conformance: one destination, one confirmation closure, and
/// the destination as updated by the last send.
final class LuskoMegaSink: LuskoAsyncDestinationSink, @unchecked Sendable {
    private let flow: LuskoMegaSendFlow
    private let destination: LuskoMegaDestination
    private let confirmLink: @Sendable () async -> Bool
    private let lock = NSLock()
    private var latest: LuskoMegaDestination?

    init(flow: LuskoMegaSendFlow, destination: LuskoMegaDestination,
         confirmLink: @escaping @Sendable () async -> Bool) {
        self.flow = flow
        self.destination = destination
        self.confirmLink = confirmLink
    }

    private func remember(_ destination: LuskoMegaDestination?) {
        lock.lock(); latest = destination; lock.unlock()
    }

    var updatedDestination: LuskoMegaDestination? {
        lock.lock(); defer { lock.unlock() }
        return latest
    }

    func send(data: Data, preferredName: String,
              progress: @escaping @Sendable (LuskoMegaProgress) -> Void) async -> LuskoSendOutcome {
        let result = await flow.send(data: data, preferredName: preferredName, destination: destination,
                                     confirmLink: confirmLink, progress: progress)
        remember(result.updated)
        return result.outcome
    }
}
